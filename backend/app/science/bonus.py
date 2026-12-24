"""Bônus dos squads: vitórias na Solo/Duo jogando uma Ciência.

Para cada membro de squad com período em andamento, lê as partidas ranqueadas
novas (Solo/Duo e Flex) e guarda um resumo de cada uma (campeão, KDA, farm...),
que alimenta o feed, as conquistas e os desafios do squad (app/social). Na
Solo/Duo, confere também se a vitória foi com uma Ciência publicada até 24 h
antes da partida:
mesmo campeão, mesma rota e os 3 primeiros itens na mesma ordem. Quanto pior o
tier da Ciência, maior o bônus. O resultado fica em scienceBonus/{puuid}, que o
ranking (proxy) soma aos pontos.

Rodado pelo GitHub Actions a cada hora, antes da atualização do ranking:
    uv run python -m app.science.bonus
"""

import argparse
import asyncio
import logging
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta
from typing import Any, Protocol

import httpx

from app.ddragon import champion_icon_url, item_icon_url
from app.science.collect import StaticData, science_id
from app.science.extract import RANKED_SOLO, BuildSample, extract_build
from app.science.items import ItemCatalog
from app.errors import UpstreamError
from app.science.riot import ScienceRiot

logger = logging.getLogger(__name__)

# 20 PDL (uma vitória típica) × (multiplicador − 1): S vale ×1,2 e D vale ×2.
BONUS = {"S": 4, "A": 8, "B": 12, "C": 16, "D": 20}
MATCH_ITEMS = 3
VALID_FOR = timedelta(hours=24)  # a Ciência vale até 24 h depois de sair da lista
MATCHES_PER_RUN = 20
KEEP = timedelta(days=100)
BONUS_FIELDS = ("championName", "title", "tier", "bonus")


@dataclass(frozen=True, slots=True)
class ScienceRef:
    champion_id: int
    champion_name: str
    role: str
    title: str
    tier: str
    items: tuple[int, ...]  # os primeiros (até 3), na ordem


@dataclass(frozen=True, slots=True)
class Images:
    """O que falta para montar as URLs das imagens (Data Dragon)."""
    version: str | None = None
    champions: dict[int, str] = field(default_factory=dict)  # championId → arquivo

    def champion(self, champion_id: int) -> str | None:
        image = self.champions.get(champion_id)
        return champion_icon_url(self.version, image) if self.version and image else None

    def item(self, item_id: int) -> str | None:
        return item_icon_url(self.version, item_id) if self.version else None


@dataclass(frozen=True, slots=True)
class Publication:
    published_at: datetime
    sciences: list[ScienceRef]

    @staticmethod
    def from_doc(doc: dict[str, Any]) -> "Publication":
        return Publication(
            published_at=doc["publishedAt"],
            sciences=[
                ScienceRef(b["championId"], b["championName"], b["role"], b["title"], b["tier"],
                           tuple(b["items"][:MATCH_ITEMS]))
                for b in doc["builds"]
            ],
        )


def matching_science(sample: BuildSample, played_at: datetime, history: list[Publication]) -> ScienceRef | None:
    """A Ciência que a partida seguiu, entre as publicadas nas 24 h antes dela."""
    for pub in sorted(history, key=lambda p: p.published_at, reverse=True):
        if pub.published_at > played_at:
            continue
        if played_at - pub.published_at > VALID_FOR:
            break
        for sci in pub.sciences:
            if (sci.champion_id, sci.role) == (sample.champion_id, sample.role) and sci.items \
                    and sample.items[:len(sci.items)] == sci.items:
                return sci
    return None


REMAKE_S = 5 * 60  # partida encerrada antes disso não conta como vitória nem derrota


def game_summary(info: dict[str, Any], player: dict[str, Any]) -> dict[str, Any]:
    """O resumo da partida que o squad usa (app/social/games.py lê de volta).

    ~200 bytes por partida: o documento do jogador guarda 100 dias.
    """
    duration = int(info.get("gameDuration", 0))
    team_kills = sum(p.get("kills", 0) for p in info["participants"] if p.get("teamId") == player.get("teamId"))
    return {
        "queue": info.get("queueId", 0),
        "win": bool(player.get("win")),
        "remake": duration < REMAKE_S or bool(player.get("gameEndedInEarlySurrender")),
        "championId": player.get("championId", 0),
        "championName": player.get("championName", ""),
        "role": player.get("teamPosition") or "",
        "kills": player.get("kills", 0),
        "deaths": player.get("deaths", 0),
        "assists": player.get("assists", 0),
        "cs": player.get("totalMinionsKilled", 0) + player.get("neutralMinionsKilled", 0),
        "durationS": duration,
        "vision": player.get("visionScore", 0),
        "damage": player.get("totalDamageDealtToChampions", 0),
        "pentas": player.get("pentaKills", 0),
        "teamKills": team_kills,
    }


def played_build(sample: BuildSample, sci: ScienceRef, catalog: ItemCatalog, images: Images) -> dict[str, Any]:
    """O que o app mostra da vitória: o campeão e os itens que o jogador comprou."""

    def item(item_id: int) -> dict[str, Any]:
        it = catalog.get(item_id)
        return {"id": item_id, "name": it.name if it else str(item_id), "iconUrl": images.item(item_id)}

    return {
        "scienceId": science_id(sci.champion_id, sci.role, sci.items) if len(sci.items) >= 2 else None,
        "championIconUrl": images.champion(sci.champion_id),
        "items": [item(i) for i in sample.items],
        "boots": item(sample.boots) if sample.boots else None,
    }


class BonusStore(Protocol):
    async def active_targets(self, now: datetime) -> dict[str, datetime]:
        """PUUID → começo do período mais antigo em andamento entre os squads dele."""
        ...

    async def history(self, since: datetime) -> list[Publication]: ...

    async def known_matches(self, puuid: str) -> set[str]: ...

    async def save_matches(self, puuid: str, matches: dict[str, dict[str, Any]], now: datetime) -> None: ...


async def check_player(
    riot: ScienceRiot, region: str, puuid: str, since: datetime,
    history: Callable[[datetime], Awaitable[list[Publication]]], catalog: ItemCatalog, known: set[str],
    images: Images = Images(),
) -> dict[str, dict[str, Any]]:
    """Partidas novas do jogador → registro de cada uma (bônus 0 se não valeu).
    O histórico só é pedido quando há uma vitória para conferir. Da partida mais
    antiga para a mais nova: o histórico pedido para a primeira serve às outras."""
    ids = await riot.ranked_match_ids(region, puuid, int(since.timestamp()), MATCHES_PER_RUN, queue=None)
    found: dict[str, dict[str, Any]] = {}
    for match_id in reversed(ids):
        if match_id in known:
            continue
        match = await riot.match(region, match_id)
        info = match["info"]
        played_at = datetime.fromtimestamp(info["gameStartTimestamp"] / 1000, UTC)
        record: dict[str, Any] = {"matchId": match_id, "playedAt": played_at, "bonus": 0}
        player = next((p for p in info["participants"] if p["puuid"] == puuid), None)
        if player is not None:
            record |= game_summary(info, player)
        if player is not None and player.get("win") and info.get("queueId") == RANKED_SOLO:
            # A linha do tempo (ordem dos itens) só para as vitórias.
            sample = extract_build(match, await riot.timeline(region, match_id), puuid, catalog)
            sci = matching_science(sample, played_at, await history(played_at)) if sample else None
            if sample is not None and sci is not None:
                record |= {"championName": sci.champion_name, "title": sci.title, "tier": sci.tier,
                           "bonus": BONUS.get(sci.tier, 0), **played_build(sample, sci, catalog, images)}
        found[match_id] = record
    return found


async def run(
    riot: ScienceRiot, store: BonusStore, catalog: ItemCatalog, region: str, now: datetime,
    images: Images = Images(), only: set[str] | None = None,
) -> int:
    """Devolve quantas vitórias com Ciência foram achadas nesta rodada.
    `only`: confere só estes jogadores (PUUIDs), quando um squad é aberto."""
    targets = await store.active_targets(now)
    if only is not None:
        targets = {puuid: since for puuid, since in targets.items() if puuid in only}
    if not targets:
        return 0
    loaded: list[Publication] = []
    loaded_since: datetime | None = None

    async def history(played_at: datetime) -> list[Publication]:
        # O histórico tem uma publicação (centenas de Ciências) a cada 3 h: lido
        # só quando há vitória nova, e só das 24 h antes dela em diante.
        nonlocal loaded, loaded_since
        since = played_at - VALID_FOR
        if loaded_since is None or since < loaded_since:
            loaded, loaded_since = await store.history(since), since
        return loaded

    wins = 0
    for puuid, since in targets.items():
        try:
            known = await store.known_matches(puuid)
            found = await check_player(riot, region, puuid, since, history, catalog, known, images)
        except UpstreamError as e:
            logger.warning("Bônus: Riot indisponível para %s (%s)", puuid, e)
            continue
        if found:
            await store.save_matches(puuid, found, now)
            wins += sum(1 for r in found.values() if r["bonus"])
    return wins


class FirestoreBonusStore:
    COLLECTION = "scienceBonus"

    def __init__(self, db: Any) -> None:
        self._db = db

    async def active_targets(self, now: datetime) -> dict[str, datetime]:
        from app.models import Squad
        from app.periods import default_period

        targets: dict[str, datetime] = {}
        async for doc in self._db.collection("squads").stream():
            squad = Squad.model_validate(doc.to_dict())
            period = squad.period or default_period(now)
            # Folga de 2 h depois do fim: o fechamento do ranking roda de hora em hora.
            if not period.starts_at <= now < period.ends_at + timedelta(hours=2):
                continue
            for member in squad.members.values():
                if member.puuid not in targets or period.starts_at < targets[member.puuid]:
                    targets[member.puuid] = period.starts_at
        return targets

    async def history(self, since: datetime) -> list[Publication]:
        from google.cloud.firestore_v1.base_query import FieldFilter

        query = self._db.collection("scienceHistory").where(filter=FieldFilter("publishedAt", ">=", since))
        return [Publication.from_doc(snap.to_dict()) async for snap in query.stream()]

    async def known_matches(self, puuid: str) -> set[str]:
        snap = await self._db.collection(self.COLLECTION).document(puuid).get()
        matches = (snap.to_dict() or {}).get("matches", {}) if snap.exists else {}
        # Registro antigo (só com o bônus, sem o resumo) conta como não lido: a
        # partida é baixada de novo e passa a valer para duplas, mural e liga.
        # O mesmo para a vitória com Ciência guardada antes de os itens existirem.
        return {k for k, v in matches.items() if "kills" in v and ("items" in v or not v.get("bonus"))}

    async def save_matches(self, puuid: str, matches: dict[str, dict[str, Any]], now: datetime) -> None:
        ref = self._db.collection(self.COLLECTION).document(puuid)
        snap = await ref.get()
        kept = {
            k: v for k, v in ((snap.to_dict() or {}).get("matches", {}) if snap.exists else {}).items()
            if v["playedAt"] >= now - KEEP
        }
        # Bônus já dado não muda quando um registro antigo é lido de novo. "items"
        # fica sempre gravado: sem ele, a partida seria baixada em toda rodada.
        new = {
            k: {"items": []} | v | {f: kept[k][f] for f in BONUS_FIELDS if f in kept[k]}
            if kept.get(k, {}).get("bonus") else v
            for k, v in matches.items()
        }
        await ref.set({"matches": kept | new})


async def run_with(http: httpx.AsyncClient, settings: Any, db: Any, only: set[str] | None = None) -> int:
    """Uma rodada com as dependências de verdade (proxy ou linha de comando)."""
    static = StaticData(http)
    version = (await static.versions())[0]
    catalog = ItemCatalog.from_ddragon(await static.items(version))
    images = Images(version, await static.champion_images(version))
    riot = ScienceRiot(http, settings.riot_api_key.get_secret_value())
    wins = await run(riot, FirestoreBonusStore(db), catalog, settings.riot_region, datetime.now(UTC), images, only)
    logger.info("Bônus: %d vitórias com Ciência · pedidos %d", wins, riot.calls)
    return wins


async def _main() -> int:
    from firebase_admin import firestore_async

    from app.config import get_settings
    from app.main import _firebase

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    logging.getLogger("httpx").setLevel(logging.WARNING)
    settings = get_settings()
    fb_app, *_ = _firebase(settings)
    async with httpx.AsyncClient(timeout=20) as http:
        await run_with(http, settings, firestore_async.client(fb_app))
    return 0


if __name__ == "__main__":
    argparse.ArgumentParser(description="Bônus das Ciências nos squads").parse_args()
    raise SystemExit(asyncio.run(_main()))
