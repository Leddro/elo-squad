"""Persistência das Ciências no Firestore.

  scienceMonochamps/{plataforma}   lista de monochamps (refeita a cada 7 dias)
  scienceMeta/collector            última coleta (ponto de partida de quem não tem progresso)
  scienceProgress/{plataforma}     até onde as partidas de cada monochamp foram lidas
  scienceSeen/{região}             partidas já contadas na base (não contar duas vezes)
  scienceStats/{patch}             base de comparação de todos os campeões (comprimida),
                                   partidas com bans contados e a lista de blocos de builds
  scienceBuildChunks/{patch}_{geração}_{n}   builds de vários campeões, cada um
                                   comprimido à parte (ver packing.py)
  sciencePatches/{patch}           buffs e nerfs detectados (uso interno)
  sciences/all                     o que o app mostra: todas as Ciências, comprimidas
  sciences/current                 as melhores, sem compressão, para os apps de antes
                                   de `sciences/all`. Só esta coleção é legível pelo app.

Cota: o plano gratuito tem 50 mil leituras por dia para o projeto inteiro
(ranking, app e Ciências), e cada documento lido conta uma. Por isso os dados
de um patch ficam em poucos documentos grandes: a coleta lê cada patch uma vez
só (1 leitura + 1 por bloco) e publica a partir do que já está na memória.
"""

import json
import logging
import zlib
from collections import Counter
from dataclasses import dataclass, field
from datetime import datetime
from typing import Any, Protocol

from app.science.aggregate import Aggregator, BuildStats, ChampionStats
from app.science.packing import merge_builds, pack, unpack
from app.science.patch_diff import PatchChanges

logger = logging.getLogger(__name__)

MONOCHAMPS = "scienceMonochamps"
META = "scienceMeta"
STATS = "scienceStats"
CHUNKS = "scienceBuildChunks"
PATCHES = "sciencePatches"
PUBLISHED = "sciences"
PROGRESS = "scienceProgress"  # scienceProgress/{plataforma}: até onde cada monochamp foi lido
SEEN = "scienceSeen"          # scienceSeen/{região}: partidas já contadas (últimos 7 dias)
HISTORY = "scienceHistory"    # scienceHistory/{AAAAMMDDTHHMM}: cada publicação (para o bônus dos squads)
HISTORY_DAYS = 40
# Formatos antigos (um documento por campeão ou por build), lidos uma vez só
# para converter: podem ser apagados quando o patch deles sair dos 2 lidos.
LEGACY_PACKS = "scienceBuildPacks"
LEGACY_BUILDS = "scienceBuilds"
LEGACY_CHAMPIONS = "scienceChampions"
LEGACY_TOTALS = "scienceTotals"
# O documento do Firestore vai até 1 MiB; cada campeão já cabe em 900 kB (packing.py).
MAX_CHUNK_BYTES = 1_000_000
# Quantas vão em sciences/current: ~6,5 kB cada uma, sem compressão.
CURRENT_SCIENCES = 120


@dataclass(frozen=True, slots=True)
class Monochamp:
    puuid: str
    champion_id: int


class ScienceStore(Protocol):
    async def get_monochamps(self, platform: str) -> tuple[datetime | None, list[Monochamp]]: ...

    async def save_monochamps(self, platform: str, at: datetime | None, players: list[Monochamp]) -> None: ...

    async def get_cursor(self) -> datetime | None: ...

    async def get_progress(self, platform: str) -> dict[str, int]:
        """puuid → até quando (epoch s) as partidas dele já foram lidas."""
        ...

    async def get_seen(self, region: str) -> dict[str, int]:
        """Partidas já contadas na base de comparação (id → início, epoch s)."""
        ...

    async def save_aggregates(
        self, agg: Aggregator, cursor: datetime,
        progress: dict[str, dict[str, int]], seen: dict[str, dict[str, int]],
    ) -> None:
        """Soma os contadores e, só depois de tudo gravado, o progresso."""
        ...

    async def migrate_builds(self, patches: list[str]) -> None:
        """Converte o formato antigo dos patches (uma vez só por patch)."""
        ...

    async def list_builds(self, patches: list[str]) -> list[BuildStats]: ...

    async def list_champions(self, patches: list[str]) -> list[ChampionStats]: ...

    async def ban_matches(self, patches: list[str]) -> int:
        """Partidas em que os bans foram contados (denominador da taxa de ban)."""
        ...

    async def save_patch_changes(self, patch: str, changes: PatchChanges) -> None: ...

    async def publish(self, document: dict[str, Any]) -> None: ...


def _encode(data: Any) -> bytes:
    return zlib.compress(json.dumps(data, separators=(",", ":")).encode(), 9)


def _decode(data: bytes) -> Any:
    return json.loads(zlib.decompress(data))


def _champion_row(c: ChampionStats) -> list[Any]:
    return [c.games, c.wins, dict(c.roles), {str(k): v for k, v in c.items.items()}, c.bans]


def _champion_from_row(patch: str, champion_id: int, row: list[Any]) -> ChampionStats:
    games, wins, roles, items, bans = row
    return ChampionStats(patch, champion_id, games, wins, Counter(roles),
                         Counter({int(k): v for k, v in items.items()}), bans)


def chunk_packs(packs: dict[int, bytes], limit: int = MAX_CHUNK_BYTES) -> list[dict[str, bytes]]:
    """Junta os blocos dos campeões em documentos de até `limit` bytes."""
    chunks: list[dict[str, bytes]] = []
    size = limit
    for champion_id in sorted(packs):
        data = packs[champion_id]
        cost = len(data) + 32  # nome do campo e sobra do documento
        if size + cost > limit:
            chunks.append({})
            size = 0
        chunks[-1][str(champion_id)] = data
        size += cost
    return chunks


@dataclass(slots=True)
class PatchData:
    """Tudo o que a coleta guarda de um patch, já lido para a memória."""
    patch: str
    champions: dict[int, ChampionStats] = field(default_factory=dict)
    packs: dict[int, bytes] = field(default_factory=dict)  # campeão → builds (packing.pack)
    ban_matches: int = 0
    generation: int = 0
    chunks: list[str] = field(default_factory=list)
    legacy: bool = False  # veio do formato antigo: precisa ser gravado no novo


class FirestoreScienceStore:
    def __init__(self, db: Any) -> None:  # google.cloud.firestore.AsyncClient
        self._db = db
        self._patches: dict[str, PatchData] = {}
        self._legacy_packs: bool | None = None
        self.reads = 0  # documentos lidos (o que a cota do Firestore cobra)

    # ----- Leituras (todas contadas) -----

    async def _get(self, ref: Any) -> Any:
        self.reads += 1
        return await ref.get()

    async def _get_all(self, refs: list[Any]) -> list[Any]:
        self.reads += len(refs)
        return [snap async for snap in self._db.get_all(refs)] if refs else []

    async def _stream(self, query: Any) -> list[Any]:
        snaps = [snap async for snap in query.stream()]
        self.reads += max(1, len(snaps))  # consulta vazia também cobra uma leitura
        return snaps

    # ----- Monochamps, progresso e partidas vistas -----

    async def get_monochamps(self, platform: str) -> tuple[datetime | None, list[Monochamp]]:
        snap = await self._get(self._db.collection(MONOCHAMPS).document(platform))
        if not snap.exists:
            return None, []
        data = snap.to_dict()
        return data.get("updatedAt"), [Monochamp(p["puuid"], p["championId"]) for p in data.get("players", [])]

    async def save_monochamps(self, platform: str, at: datetime | None, players: list[Monochamp]) -> None:
        await self._db.collection(MONOCHAMPS).document(platform).set({
            "updatedAt": at, "players": [{"puuid": p.puuid, "championId": p.champion_id} for p in players],
        })

    async def get_cursor(self) -> datetime | None:
        snap = await self._get(self._db.collection(META).document("collector"))
        return snap.to_dict().get("cursor") if snap.exists else None

    async def get_progress(self, platform: str) -> dict[str, int]:
        snap = await self._get(self._db.collection(PROGRESS).document(platform))
        return dict(snap.to_dict().get("since", {})) if snap.exists else {}

    async def get_seen(self, region: str) -> dict[str, int]:
        snap = await self._get(self._db.collection(SEEN).document(region))
        if not snap.exists:
            return {}
        doc = snap.to_dict()
        return _decode(doc["data"]) if "data" in doc else dict(doc.get("matches", {}))

    # ----- Dados de cada patch: lidos uma vez por execução -----

    async def _patch(self, patch: str) -> PatchData:
        if patch in self._patches:
            return self._patches[patch]
        snap = await self._get(self._db.collection(STATS).document(patch))
        if snap.exists:
            doc = snap.to_dict()
            data = PatchData(
                patch,
                champions={int(k): _champion_from_row(patch, int(k), row)
                           for k, row in _decode(doc["champions"]).items()},
                ban_matches=doc.get("banMatches", 0),
                generation=doc.get("generation", 0),
                chunks=list(doc.get("chunks", [])),
            )
            refs = [self._db.collection(CHUNKS).document(c) for c in data.chunks]
            for chunk in await self._get_all(refs):
                if chunk.exists:
                    data.packs |= {int(k): v for k, v in chunk.to_dict()["packs"].items()}
        else:
            data = await self._legacy(patch)
        self._patches[patch] = data
        return data

    async def _legacy(self, patch: str) -> PatchData:
        """O patch ainda está no formato antigo: lê tudo dele (uma vez só)."""
        from google.cloud.firestore_v1.base_query import FieldFilter

        data = PatchData(patch, legacy=True)
        same_patch = FieldFilter("patch", "==", patch)
        for snap in await self._stream(self._db.collection(LEGACY_CHAMPIONS).where(filter=same_patch)):
            d = snap.to_dict()
            data.champions[d["championId"]] = ChampionStats(
                patch, d["championId"], d.get("games", 0), d.get("wins", 0),
                Counter(d.get("roles", {})), Counter({int(k): v for k, v in d.get("items", {}).items()}),
                d.get("bans", 0),
            )
        totals = await self._get(self._db.collection(LEGACY_TOTALS).document(patch))
        data.ban_matches = totals.to_dict().get("banMatches", 0) if totals.exists else 0
        if self._legacy_packs is None:
            self._legacy_packs = (await self._get(self._db.collection(META).document("buildPacks"))).exists
        if self._legacy_packs:
            for snap in await self._stream(self._db.collection(LEGACY_PACKS).where(filter=same_patch)):
                d = snap.to_dict()
                data.packs[d["championId"]] = d["data"]
        else:  # um documento por build, de antes dos blocos por campeão
            def ints(raw: dict[str, int]) -> Counter[int]:
                return Counter({int(k): v for k, v in raw.items()})

            groups: dict[int, list[BuildStats]] = {}
            for snap in await self._stream(self._db.collection(LEGACY_BUILDS).where(filter=same_patch)):
                d = snap.to_dict()
                groups.setdefault(d["championId"], []).append(BuildStats(
                    patch, d["championId"], d["role"], (d["core"][0], d["core"][1]),
                    d.get("games", 0), d.get("wins", 0), ints(d.get("thirds", {})), ints(d.get("boots", {})),
                    Counter(d.get("skills", {})), ints(d.get("keystones", {})), Counter(d.get("runes", {})),
                ))
            data.packs = {cid: pack(builds) for cid, builds in groups.items()}
        logger.info("%s: convertido do formato antigo (%d campeões)", patch, len(data.champions))
        return data

    async def _write(self, data: PatchData) -> None:
        """Grava os blocos numa geração nova e só então troca o ponteiro em
        scienceStats: se cair no meio, a leitura continua vendo a geração anterior."""
        generation = data.generation + 1
        ids = []
        for n, packs in enumerate(chunk_packs(data.packs)):
            chunk_id = f"{data.patch}_{generation}_{n}"
            await self._db.collection(CHUNKS).document(chunk_id).set({"patch": data.patch, "packs": packs})
            ids.append(chunk_id)
        await self._db.collection(STATS).document(data.patch).set({
            "patch": data.patch,
            "champions": _encode({str(cid): _champion_row(c) for cid, c in data.champions.items()}),
            "banMatches": data.ban_matches,
            "generation": generation,
            "chunks": ids,
        })
        for old in set(data.chunks) - set(ids):
            await self._db.collection(CHUNKS).document(old).delete()
        data.generation, data.chunks, data.legacy = generation, ids, False

    async def migrate_builds(self, patches: list[str]) -> None:
        for patch in patches:
            data = await self._patch(patch)
            if data.legacy:
                await self._write(data)

    async def save_aggregates(
        self, agg: Aggregator, cursor: datetime,
        progress: dict[str, dict[str, int]], seen: dict[str, dict[str, int]],
    ) -> None:
        """Soma os contadores aos dados do patch (já na memória) e regrava; só
        depois de tudo gravado, o progresso. Só uma coleta roda por vez
        (concurrency do workflow), então ler, somar e regravar não tem disputa."""
        builds: dict[tuple[str, int], list[BuildStats]] = {}
        for b in agg.builds.values():
            builds.setdefault((b.patch, b.champion_id), []).append(b)
        patches = {c.patch for c in agg.champions.values()} | {p for p, _ in builds} | set(agg.ban_matches)
        for patch in sorted(patches):
            data = await self._patch(patch)
            for c in agg.champions.values():
                if c.patch == patch:
                    data.champions.setdefault(c.champion_id, ChampionStats(patch, c.champion_id)).merge(c)
            data.ban_matches += agg.ban_matches.get(patch, 0)
            for (build_patch, champion_id), new in builds.items():
                if build_patch == patch:
                    saved = unpack(patch, champion_id, data.packs[champion_id]) if champion_id in data.packs else []
                    data.packs[champion_id] = pack(merge_builds(saved, new))
            await self._write(data)
        # set sem merge: substitui o mapa inteiro (já vem podado pela coleta)
        for platform, since in progress.items():
            await self._db.collection(PROGRESS).document(platform).set({"since": since})
        for region, matches in seen.items():
            # Comprimido: um mapa passaria do limite de índices por documento.
            await self._db.collection(SEEN).document(region).set({"data": _encode(matches)})
        await self._db.collection(META).document("collector").set({"cursor": cursor}, merge=True)

    async def list_builds(self, patches: list[str]) -> list[BuildStats]:
        out: list[BuildStats] = []
        for patch in patches:
            data = await self._patch(patch)
            for champion_id, packed in data.packs.items():
                out += unpack(patch, champion_id, packed)
        return out

    async def list_champions(self, patches: list[str]) -> list[ChampionStats]:
        return [c for patch in patches for c in (await self._patch(patch)).champions.values()]

    async def ban_matches(self, patches: list[str]) -> int:
        return sum([(await self._patch(patch)).ban_matches for patch in patches])

    async def save_patch_changes(self, patch: str, changes: PatchChanges) -> None:
        await self._db.collection(PATCHES).document(patch).set({
            "champions": {str(k): v for k, v in changes.champions.items()},
            "items": {str(k): v for k, v in changes.items.items()},
        })

    async def publish(self, document: dict[str, Any]) -> None:
        """Publica (os dois formatos juntos, num lote) e guarda uma cópia enxuta no
        histórico: o bônus dos squads confere a Ciência que valia na hora da partida."""
        from datetime import timedelta

        from google.cloud.firestore_v1.base_query import FieldFilter

        builds, at = document["builds"], document["updatedAt"]
        published = self._db.collection(PUBLISHED)
        batch = self._db.batch()
        batch.set(published.document("all"), {**document, "builds": _encode(builds)})
        batch.set(published.document("current"), {**document, "builds": builds[:CURRENT_SCIENCES]})
        batch.set(self._db.collection(HISTORY).document(f"{at:%Y%m%dT%H%M}"), history_entry(document))
        await batch.commit()
        old = self._db.collection(HISTORY).where(
            filter=FieldFilter("publishedAt", "<", at - timedelta(days=HISTORY_DAYS)),
        )
        for snap in await self._stream(old):
            await snap.reference.delete()


def history_entry(document: dict[str, Any]) -> dict[str, Any]:
    """O que o bônus precisa de cada Ciência: campeão, rota, itens e tier."""
    return {
        "publishedAt": document["updatedAt"],
        "builds": [
            {"championId": b["championId"], "championName": b["championName"], "role": b["role"],
             "title": b["title"], "tier": b.get("tier", "C"), "items": [i["id"] for i in b["items"]]}
            for b in document["builds"]
        ],
    }
