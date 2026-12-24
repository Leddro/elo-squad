"""Coleta das Ciências (roda no GitHub Actions a cada 3 horas).

    uv run python -m app.science.collect --minutes 45

1. Monochamps: Desafiante e Grão-Mestre de cada plataforma cuja maestria
   no campeão principal é muito maior que no segundo (refeito a cada 7 dias).
2. Partidas: as ranqueadas de cada monochamp desde onde a leitura dele parou
   (quem está há mais tempo sem ler vem primeiro). Da partida sai a base de
   comparação e, da linha do tempo, a build: as duas dos 10 jogadores.
   Além dos monochamps, lê as partidas de todo o Desafiante: quem sobe com
   uma build nova muitas vezes tem pouca maestria no campeão.
3. Grava os contadores, compara o patch atual com o anterior e publica
   `sciences/all`.

Para quando o tempo acaba ou a chave da Riot é recusada; nos dois casos,
grava o que já coletou e publica. Um pedido que falha (rede, Riot fora do ar)
custa só aquele jogador ou aquela partida, não a coleta.
"""

import argparse
import asyncio
import logging
import random
import time
from collections import Counter
from collections.abc import Callable, Sequence
from dataclasses import dataclass, field
from datetime import UTC, datetime, timedelta
from typing import Any

import httpx

from app.errors import NotFoundError, UpstreamError
from app.science.aggregate import Aggregator
from app.science.extract import champion_games, extract_build, match_bans
from app.science.items import ItemCatalog
from app.science.patch_diff import PatchChanges, diff_champions, diff_items
from app.science.runes import RuneCatalog
from app.science.riot import PLATFORMS, BadRequestError, KeyRejectedError, ScienceRiot
from app.science.scoring import ROLE_NAMES, Loadout, pick_sciences
from app.science.spells import SpellCatalog
from app.science.store import Monochamp, ScienceStore

logger = logging.getLogger("science")

DDRAGON = "https://ddragon.leagueoflegends.com"
LANGUAGE = "pt_BR"
MONOCHAMPS_MAX_AGE = timedelta(days=7)
FIRST_LOOKBACK = timedelta(days=3)
MAX_LOOKBACK = timedelta(days=7)
MATCHES_PER_PLAYER = 20      # por coleta; com coletas frequentes, cobre todas as partidas
MIN_MASTERY = 200_000
MASTERY_RATIO = 2.5          # campeão principal com 2,5x os pontos do segundo
RECENT_PLAY = timedelta(days=30)
DISCOVERY_SHARE = 0.55       # parte do tempo que a busca de monochamps pode usar


@dataclass(slots=True)
class Report:
    monochamps: int = 0
    matches: int = 0
    samples: int = 0
    sciences: int = 0
    key_rejected: bool = False
    out_of_time: bool = False
    errors: list[str] = field(default_factory=list)


@dataclass(slots=True)
class Progress:
    """Até onde cada jogador já foi lido e quais partidas já entraram na base.
    Tempos em segundos (epoch), como o `startTime` da Riot."""
    now: int
    fallback: int                  # quem ainda não tem "lido até": os últimos FIRST_LOOKBACK
    oldest: int                    # nunca mais antigo que MAX_LOOKBACK
    since: dict[str, int] = field(default_factory=dict)             # puuid → lido até
    seen: dict[str, dict[str, int]] = field(default_factory=dict)  # região → partida → início


class Deadline:
    def __init__(self, seconds: float, clock: Callable[[], float] = time.monotonic) -> None:
        self._clock = clock
        self._end = clock() + seconds

    def passed(self, share: float = 1.0, total: float | None = None) -> bool:
        return self._clock() >= self._end if total is None else self._clock() >= self._end - total * (1 - share)


class StaticData:
    """Data Dragon (público, sem chave): versões, itens, campeões."""

    def __init__(self, http: httpx.AsyncClient) -> None:
        self._http = http

    async def _json(self, path: str) -> Any:
        response = await self._http.get(f"{DDRAGON}{path}")
        response.raise_for_status()
        return response.json()

    async def versions(self) -> list[str]:
        return await self._json("/api/versions.json")

    async def items(self, version: str) -> dict[str, Any]:
        return (await self._json(f"/cdn/{version}/data/{LANGUAGE}/item.json"))["data"]

    async def champions_full(self, version: str) -> dict[str, Any]:
        return (await self._json(f"/cdn/{version}/data/{LANGUAGE}/championFull.json"))["data"]

    async def champion_images(self, version: str) -> dict[int, str]:
        """championId → nome do arquivo da imagem (62 → "MonkeyKing")."""
        data = (await self._json(f"/cdn/{version}/data/{LANGUAGE}/champion.json"))["data"]
        return {int(c["key"]): c["id"] for c in data.values()}

    async def runes(self, version: str) -> list[dict[str, Any]]:
        return await self._json(f"/cdn/{version}/data/{LANGUAGE}/runesReforged.json")

    async def spells(self, version: str) -> dict[str, Any]:
        return (await self._json(f"/cdn/{version}/data/{LANGUAGE}/summoner.json"))["data"]


def is_monochamp(masteries: list[dict[str, Any]], now: datetime) -> bool:
    if not masteries:
        return False
    top = masteries[0]
    second = masteries[1]["championPoints"] if len(masteries) > 1 else 0
    last_play = datetime.fromtimestamp(top.get("lastPlayTime", 0) / 1000, UTC)
    return (
        top["championPoints"] >= MIN_MASTERY
        and top["championPoints"] >= MASTERY_RATIO * second
        and now - last_play <= RECENT_PLAY
    )


async def _ids_valid(riot: ScienceRiot, platform: str, players: list[Monochamp]) -> bool:
    """O PUUID é criptografado POR CHAVE: trocou a chave, a lista salva não vale
    mais (a Riot responde 400). Um pedido de teste evita perder a coleta."""
    try:
        await riot.top_masteries(platform, players[0].puuid, count=1)
    except NotFoundError:
        return True
    except BadRequestError:
        logger.warning("%s: PUUIDs salvos são de outra chave; refazendo a lista", platform)
        return False
    except KeyRejectedError:
        raise
    except UpstreamError as e:  # a falha não diz nada sobre a lista
        logger.warning("%s: não deu para testar os PUUIDs salvos (%s)", platform, type(e).__name__)
    return True


async def _discover(
    riot: ScienceRiot, store: ScienceStore, platform: str, now: datetime, stop: Callable[[], bool],
) -> list[Monochamp]:
    updated, players = await store.get_monochamps(platform)
    if updated is not None and now - updated < MONOCHAMPS_MAX_AGE and players and await _ids_valid(riot, platform, players):
        return players
    try:
        apex = await riot.apex_puuids(platform)
    except KeyRejectedError:
        raise
    except UpstreamError:
        logger.warning("%s: sem o ranque da Riot; usando os %d monochamps salvos", platform, len(players))
        return players
    saved = {m.puuid: m for m in players}
    found: list[Monochamp] = []
    complete = True
    for puuid in apex:
        if stop():
            complete = False
            break
        try:
            masteries = await riot.top_masteries(platform, puuid)
        except NotFoundError:
            continue
        except KeyRejectedError:
            raise
        except UpstreamError:
            complete = False
            if puuid in saved:  # sem resposta, vale o que já se sabia dele
                found.append(saved[puuid])
            continue
        if is_monochamp(masteries, now):
            found.append(Monochamp(puuid, masteries[0]["championId"]))
    # Incompleta (acabou o tempo ou faltou alguém): grava sem data, para refazer na próxima.
    await store.save_monochamps(platform, now if complete else None, found)
    logger.info("%s: %d monochamps%s", platform, len(found), "" if complete else " (parcial)")
    return found


async def _players(
    riot: ScienceRiot, store: ScienceStore, platform: str, now: datetime, stop: Callable[[], bool],
) -> list[Monochamp]:
    """De quem ler as partidas: os monochamps e o Desafiante (sem repetir)."""
    players = {m.puuid: m for m in await _discover(riot, store, platform, now, stop)}
    try:
        for puuid in await riot.challenger_puuids(platform):
            players.setdefault(puuid, Monochamp(puuid, 0))
    except KeyRejectedError:
        raise
    except UpstreamError as e:
        logger.warning("%s: sem a lista do Desafiante (%s)", platform, e)
    return list(players.values())


def harvest_order(players: list[Monochamp], since: dict[str, int]) -> list[Monochamp]:
    """Quem está há mais tempo sem ser lido vem primeiro (quem nunca foi, antes
    de todos). Empate: sorteio, para não favorecer uma plataforma."""
    shuffled = random.sample(players, len(players))
    return sorted(shuffled, key=lambda m: since.get(m.puuid, 0))


async def _harvest(
    riot: ScienceRiot,
    region: str,
    players: list[Monochamp],
    progress: Progress,
    agg: Aggregator,
    catalog: ItemCatalog,
    report: Report,
    stop: Callable[[], bool],
) -> None:
    """Continua de onde parou: cada jogador tem o seu "lido até" (`progress.since`),
    que avança partida a partida (da mais antiga para a mais nova). Se o tempo
    acaba no meio, a próxima coleta retoma dali, sem pular nem repetir."""
    seen = progress.seen.setdefault(region, {})
    for mono in harvest_order(players, progress.since):
        if stop():
            report.out_of_time = True
            return
        start_time = max(progress.since.get(mono.puuid, progress.fallback), progress.oldest)
        try:
            ids = await riot.ranked_match_ids(region, mono.puuid, start_time, MATCHES_PER_PLAYER)
        except (NotFoundError, BadRequestError):
            continue
        except KeyRejectedError:
            raise
        except UpstreamError as e:
            report.errors.append(str(e))
            continue  # o "lido até" dele não anda: a próxima coleta lê tudo
        for match_id in reversed(ids):  # a Riot manda da mais nova para a mais antiga
            if stop():
                report.out_of_time = True
                return
            if match_id in seen:  # já lida por outro monochamp da mesma partida
                progress.since[mono.puuid] = max(progress.since.get(mono.puuid, 0), seen[match_id] + 1)
                continue
            try:
                match = await riot.match(region, match_id)
                started = match["info"].get("gameStartTimestamp", 0) // 1000
                seen[match_id] = started or progress.now
                report.matches += 1
                for game in champion_games(match, catalog):
                    agg.add_champion_game(game)
                if bans := match_bans(match):
                    agg.add_bans(*bans)
                if started:
                    progress.since[mono.puuid] = started + 1
                timeline = await riot.timeline(region, match_id)
                samples = [extract_build(match, timeline, p["puuid"], catalog) for p in match["info"]["participants"]]
            except NotFoundError:
                continue
            except KeyRejectedError:
                raise
            except UpstreamError as e:
                report.errors.append(str(e))
                continue
            for sample in samples:
                if sample is not None:
                    agg.add_sample(sample)
        progress.since[mono.puuid] = progress.now  # leu tudo até agora


def _patch(version: str) -> str:
    return ".".join(version.split(".")[:2])


def science_id(champion_id: int, role: str, items: Sequence[int]) -> str:
    return f"{champion_id}_{role}_{items[0]}_{items[1]}"


async def publish(store: ScienceStore, static: StaticData, now: datetime) -> int:
    versions = await static.versions()
    current, previous = versions[0], versions[1]
    new_items, old_items = await static.items(current), await static.items(previous)
    new_champs, old_champs = await static.champions_full(current), await static.champions_full(previous)
    changes = PatchChanges(diff_champions(old_champs, new_champs), diff_items(old_items, new_items))
    await store.save_patch_changes(_patch(current), changes)

    catalog = ItemCatalog.from_ddragon(new_items)
    rune_catalog = RuneCatalog.from_ddragon(await static.runes(current))
    spell_catalog = SpellCatalog.from_ddragon(await static.spells(current), f"{DDRAGON}/cdn/{current}")
    by_id = {int(c["key"]): c for c in new_champs.values()}
    patches = [_patch(current), _patch(previous)]
    sciences = pick_sciences(
        await store.list_builds(patches), await store.list_champions(patches), changes, catalog,
        {cid: c["name"] for cid, c in by_id.items()},
        ban_matches=await store.ban_matches(patches),
    )

    def item(item_id: int) -> dict[str, Any]:
        it = catalog.get(item_id)
        return {"id": item_id, "name": it.name if it else str(item_id),
                "iconUrl": f"{DDRAGON}/cdn/{current}/img/item/{item_id}.png"}

    def spells_json(key: str) -> dict[str, Any]:
        return {"items": [{**spell_catalog.get(int(i)).to_json(), "count": 1} for i in key.split("-")]}

    def starters_json(key: str) -> dict[str, Any]:
        # "1055-2003-2003" → a poção uma vez só, com a quantidade.
        counts = Counter(int(i) for i in key.split("-"))
        return {"items": [{**item(i), "count": n} for i, n in counts.items()]}

    def loadout(data: Loadout | None, to_json: Callable[[str], dict[str, Any]]) -> dict[str, Any] | None:
        return data and {
            "games": data.games,
            "unusual": data.unusual,
            "options": [{**to_json(key), "games": games, "wins": wins} for key, games, wins in data.options],
        }

    await store.publish({
        "patch": _patch(current),
        "updatedAt": now,
        "builds": [
            {
                # Id estável da build (sem o patch): a tela de detalhe do app abre por ele.
                "id": science_id(s.champion_id, s.role, s.items),
                "championId": s.champion_id,
                "championName": by_id[s.champion_id]["name"] if s.champion_id in by_id else "?",
                "championIconUrl": (
                    f"{DDRAGON}/cdn/{current}/img/champion/{by_id[s.champion_id]['id']}.png"
                    if s.champion_id in by_id else None
                ),
                "role": s.role,
                "roleName": ROLE_NAMES[s.role],
                "title": s.title,
                # Os itens principais (sem botas): os que valem no bônus do squad.
                "items": [item(i) for i in s.items],
                "boots": item(s.boots) if s.boots else None,
                # Do 4º item em diante: a mais comprada em cada posição e as alternativas.
                "nextItems": [
                    {"games": slot.games, "options": [{**item(i), "games": n} for i, n in slot.options]}
                    for slot in s.next_items
                ],
                "spells": loadout(s.spells, spells_json),
                "starters": loadout(s.starters, starters_json),
                "skills": s.skills,
                "maxOrder": s.max_order,
                "games": s.games,
                "wins": s.wins,
                "tier": s.tier,
                "winRate": s.wins / s.games if s.games else 0.0,
                "pickRate": s.pick_rate,
                "banRate": s.ban_rate,
                "source": s.source,
                "videoUrl": s.video_url,
                "winRateBasis": s.win_rate_basis,
                "keystone": rune_catalog.get(s.keystone).to_json() if s.keystone else None,
                "runes": rune_catalog.page_json(s.runes, s.runes_games) if s.runes else None,
            }
            for s in sciences
        ],
    })
    # No log da coleta: é onde se confere se uma build entrou, sem abrir o app.
    logger.info("Publicadas: %s", " | ".join(
        f"{s.title} [{ROLE_NAMES[s.role]}] ({s.tier}, {s.wins}/{s.games})" for s in sciences
    ))
    return len(sciences)


async def run(
    riot: ScienceRiot,
    store: ScienceStore,
    static: StaticData,
    now: datetime,
    seconds: float,
    platforms: dict[str, str] = PLATFORMS,
    clock: Callable[[], float] = time.monotonic,
) -> Report:
    report = Report()
    deadline = Deadline(seconds, clock)
    catalog = ItemCatalog.from_ddragon(await static.items((await static.versions())[0]))
    agg = Aggregator()

    await store.migrate_builds([_patch(v) for v in (await static.versions())[:2]])
    oldest = int((now - MAX_LOOKBACK).timestamp())
    progress = Progress(
        now=int(now.timestamp()),
        fallback=int((now - FIRST_LOOKBACK).timestamp()),
        oldest=oldest,
    )
    by_region: dict[str, list[str]] = {}
    owners: dict[str, str] = {}  # puuid → plataforma (para gravar o progresso)
    for platform, region in platforms.items():
        by_region.setdefault(region, []).append(platform)
        saved = await store.get_progress(platform)
        progress.since.update(saved)
        owners.update(dict.fromkeys(saved, platform))
    for region in by_region:
        progress.seen[region] = await store.get_seen(region)

    def discovery_over() -> bool:
        return deadline.passed(DISCOVERY_SHARE, seconds)

    async def region_job(region: str, region_platforms: list[str]) -> None:
        # Cada região começa a ler partidas assim que as SUAS plataformas
        # terminam a busca de monochamps (sem esperar as outras regiões).
        found = await asyncio.gather(*(_players(riot, store, p, now, discovery_over) for p in region_platforms))
        for platform, group in zip(region_platforms, found, strict=True):
            owners.update({m.puuid: platform for m in group})
        players = [m for group in found for m in group]
        report.monochamps += sum(m.champion_id != 0 for m in players)
        logger.info("%s: %d jogadores", region, len(players))
        await _harvest(riot, region, players, progress, agg, catalog, report, deadline.passed)

    try:
        await asyncio.gather(*(region_job(r, ps) for r, ps in by_region.items()))
    except KeyRejectedError as e:
        logger.error("%s", e)
        report.key_rejected = True

    report.samples = agg.samples
    since_by_platform: dict[str, dict[str, int]] = {p: {} for p in platforms}
    for puuid, platform in owners.items():
        if progress.since.get(puuid, 0) >= oldest:  # mais velho que isso não importa mais
            since_by_platform[platform][puuid] = progress.since[puuid]
    seen = {r: {m: t for m, t in ids.items() if t >= oldest} for r, ids in progress.seen.items()}
    await store.save_aggregates(agg, now, since_by_platform, seen)
    report.sciences = await publish(store, static, now)
    return report


async def _main(minutes: float, only: list[str] | None, publish_only: bool = False) -> int:
    from app.config import get_settings
    from app.main import _firebase
    from app.science.store import FirestoreScienceStore

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    logging.getLogger("httpx").setLevel(logging.WARNING)  # um log por pedido é demais
    settings = get_settings()
    fb_app, *_ = _firebase(settings)
    from firebase_admin import firestore_async

    store = FirestoreScienceStore(firestore_async.client(fb_app))
    if publish_only:
        async with httpx.AsyncClient(timeout=20) as http:
            count = await publish(store, StaticData(http), datetime.now(UTC))
        logger.info("Publicado sem coletar: %d ciências · leituras do Firestore %d", count, store.reads)
        return 0
    async with httpx.AsyncClient(timeout=20) as http:
        riot = ScienceRiot(http, settings.riot_api_key.get_secret_value())
        platforms = {p: PLATFORMS[p] for p in only} if only else PLATFORMS
        report = await run(riot, store, StaticData(http), datetime.now(UTC), minutes * 60, platforms)
    logger.info(
        "Monochamps %d · partidas %d · builds %d · ciências %d · pedidos %d · leituras do Firestore %d%s%s",
        report.monochamps, report.matches, report.samples, report.sciences, riot.calls, store.reads,
        " · tempo esgotado" if report.out_of_time else "", f" · {len(report.errors)} erros" if report.errors else "",
    )
    if report.key_rejected:
        logger.error("A chave da Riot foi recusada: troque RIOT_API_KEY (dev key vence em 24 h).")
        return 1
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Coleta das Ciências")
    parser.add_argument("--minutes", type=float, default=45)
    parser.add_argument("--platforms", nargs="*", choices=sorted(PLATFORMS), help="padrão: todas")
    parser.add_argument("--publish-only", action="store_true", help="só refaz a publicação, sem chamar a Riot")
    args = parser.parse_args()
    raise SystemExit(asyncio.run(_main(args.minutes, args.platforms, args.publish_only)))
