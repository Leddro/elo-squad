"""Leituras do Firestore por coleta das Ciências (a cota gratuita é de 50 mil
por dia para o projeto inteiro). Usa o Firestore falso, que cobra como o real."""

import asyncio
import copy
import functools
import json
import random
import zlib
from collections import Counter
from datetime import timedelta
from typing import Any

from app.science.aggregate import Aggregator, BuildStats, ChampionStats
from app.science.packing import pack
from app.science.patch_diff import PatchChanges
from app.science.riot import PLATFORMS
from app.science.scoring import ROLE_NAMES, ROLE_SLOTS
from app.science.store import CHUNKS, CURRENT_SCIENCES, STATS, FirestoreScienceStore, chunk_packs
from fake_firestore import FakeFirestore
from fake_science_store import InMemoryScienceStore
from test_science import MALPHITE, NOW, PAGE, SKILLS, ap_mid, baseline, collect

PATCHES = ["16.23", "16.22"]
REGIONS = sorted(set(PLATFORMS.values()))
ROLES = ["TOP", "JUNGLE", "MIDDLE", "BOTTOM", "UTILITY"]


def big_aggregate(patch: str, champions: int = 170, builds: int = 60, seed: int = 0) -> Aggregator:
    """Uma coleta do tamanho real: todos os campeões, dezenas de builds cada."""
    rnd = random.Random(seed)
    agg = Aggregator()
    for cid in range(1, champions + 1):
        c = ChampionStats(patch, cid, 1000, 500, Counter({"TOP": 600, "MIDDLE": 400}),
                          Counter({rnd.randrange(1000, 9000): rnd.randrange(1, 500) for _ in range(120)}), 50)
        agg.champions[c.key] = c
        for _ in range(builds):
            games = rnd.randrange(1, 30)
            b = BuildStats(
                patch, cid, rnd.choice(ROLES), (rnd.randrange(3000, 8000), rnd.randrange(3000, 8000)),
                games, games // 2,
                Counter({rnd.randrange(3000, 8000): 1 for _ in range(5)}), Counter({3020: games}),
                Counter({"".join(rnd.choice("QWER") for _ in range(18)): 1 for _ in range(10)}),
                Counter({8229: games}), Counter({f"{PAGE}{i}": 1 for i in range(10)}),
            )
            agg.builds[b.key] = b
    agg.ban_matches[patch] = 3000
    return agg


async def simulate_run(store: Any, agg: Aggregator) -> None:
    """As chamadas ao store de uma coleta (collect.run) nas 12 plataformas."""
    await store.migrate_builds(PATCHES)
    for platform in PLATFORMS:
        await store.get_progress(platform)
    for region in REGIONS:
        await store.get_seen(region)
    for platform in PLATFORMS:
        await store.get_monochamps(platform)
    await store.save_aggregates(agg, NOW, {p: {} for p in PLATFORMS}, {r: {} for r in REGIONS})
    await store.save_patch_changes(PATCHES[0], PatchChanges())
    await store.list_builds(PATCHES)
    await store.list_champions(PATCHES)
    await store.ban_matches(PATCHES)
    await store.publish({"patch": PATCHES[0], "updatedAt": NOW, "builds": []})


@functools.cache
def _seeded_docs() -> dict[str, dict[str, Any]]:
    db = FakeFirestore()

    async def seed() -> None:
        store = FirestoreScienceStore(db)
        for n, patch in enumerate(PATCHES):
            await store.save_aggregates(big_aggregate(patch, seed=n), NOW, {}, {})

    asyncio.run(seed())
    return db.docs


def seeded_db() -> FakeFirestore:
    """Dois patches inteiros já gravados por coletas anteriores."""
    db = FakeFirestore()
    db.docs = copy.deepcopy(_seeded_docs())
    return db


def test_coleta_le_poucos_documentos_mesmo_com_todos_os_campeoes() -> None:
    db = seeded_db()
    chunks = sum(len(db.docs[f"{STATS}/{p}"]["chunks"]) for p in PATCHES)
    db.reads = 0

    # Coleta nova que soma builds de TODOS os campeões do patch atual.
    asyncio.run(simulate_run(FirestoreScienceStore(db), big_aggregate(PATCHES[0], builds=20, seed=9)))

    # 1 por patch + os blocos, cada plataforma (progresso e monochamps), cada
    # região (partidas vistas) e a consulta que poda o histórico. Antes eram
    # ~1 por campeão em cada coleção (~880 no tamanho real).
    assert db.reads == len(PATCHES) + chunks + 2 * len(PLATFORMS) + len(REGIONS) + 1
    assert db.reads < 50


def test_publicar_sem_coletar_le_cada_patch_uma_vez() -> None:
    db = seeded_db()
    chunks = sum(len(db.docs[f"{STATS}/{p}"]["chunks"]) for p in PATCHES)
    db.reads = 0
    store = FirestoreScienceStore(db)

    async def publish_reads() -> None:
        await store.list_builds(PATCHES)
        await store.list_champions(PATCHES)
        await store.ban_matches(PATCHES)

    asyncio.run(publish_reads())
    assert db.reads == store.reads == len(PATCHES) + chunks


def test_dados_gravados_voltam_iguais() -> None:
    agg = big_aggregate(PATCHES[0], champions=5, builds=10)
    db = FakeFirestore()
    asyncio.run(FirestoreScienceStore(db).save_aggregates(agg, NOW, {}, {}))
    store = FirestoreScienceStore(db)

    builds = asyncio.run(store.list_builds([PATCHES[0]]))
    champions = asyncio.run(store.list_champions([PATCHES[0]]))

    assert sorted(builds, key=lambda b: b.key) == sorted(agg.builds.values(), key=lambda b: b.key)
    assert sorted(champions, key=lambda c: c.key) == sorted(agg.champions.values(), key=lambda c: c.key)
    assert asyncio.run(store.ban_matches([PATCHES[0]])) == 3000


def test_campeao_so_banido_nao_perde_rotas_nem_itens() -> None:
    db = FakeFirestore()
    first = Aggregator()
    first.champions[baseline().key] = baseline()
    asyncio.run(FirestoreScienceStore(db).save_aggregates(first, NOW, {}, {}))
    banned = Aggregator()
    banned.add_bans("16.23", {MALPHITE})
    asyncio.run(FirestoreScienceStore(db).save_aggregates(banned, NOW, {}, {}))

    [champion] = asyncio.run(FirestoreScienceStore(db).list_champions(["16.23"]))
    assert champion.roles == baseline().roles and champion.items == baseline().items
    assert champion.bans == 1


def test_nova_geracao_apaga_os_blocos_antigos() -> None:
    db = FakeFirestore()
    agg = Aggregator()
    agg.builds["a"] = ap_mid(4, 3)
    asyncio.run(FirestoreScienceStore(db).save_aggregates(agg, NOW, {}, {}))
    asyncio.run(FirestoreScienceStore(db).save_aggregates(agg, NOW, {}, {}))

    stats = db.docs[f"{STATS}/16.23"]
    assert stats["generation"] == 2 and stats["chunks"] == ["16.23_2_0"]
    assert [p for p in db.docs if p.startswith(f"{CHUNKS}/")] == [f"{CHUNKS}/16.23_2_0"]
    [build] = asyncio.run(FirestoreScienceStore(db).list_builds(["16.23"]))
    assert (build.games, build.wins) == (8, 6)


def test_blocos_respeitam_o_limite_do_documento() -> None:
    packs = {cid: bytes(400) for cid in range(10)}
    chunks = chunk_packs(packs, limit=1000)
    assert [sorted(c) for c in chunks] == [["0", "1"], ["2", "3"], ["4", "5"], ["6", "7"], ["8", "9"]]
    assert chunk_packs({}) == []


def legacy_db() -> FakeFirestore:
    """O formato de antes: um documento por campeão para a base e para as builds."""
    db = FakeFirestore()
    b = baseline()
    db.docs[f"scienceChampions/{b.key}"] = {
        "patch": b.patch, "championId": b.champion_id, "games": b.games, "wins": b.wins,
        "roles": dict(b.roles), "items": {str(k): v for k, v in b.items.items()}, "bans": 0,
    }
    db.docs["scienceBuildPacks/16.23_54"] = {"patch": "16.23", "championId": MALPHITE, "data": pack([ap_mid(4, 3)])}
    db.docs["scienceMeta/buildPacks"] = {"migrated": True}
    return db


def test_formato_antigo_e_convertido_e_publica_o_mesmo() -> None:
    memory = InMemoryScienceStore()
    memory.champions["16.23_54"] = baseline()
    memory.builds["seed"] = ap_mid(4, 3)
    collect(memory)

    db = legacy_db()
    collect(FirestoreScienceStore(db))  # type: ignore[arg-type]

    assert db.docs["sciences/current"] == memory.published
    full = db.docs["sciences/all"]
    assert {**full, "builds": json.loads(zlib.decompress(full["builds"]))} == memory.published
    assert f"{STATS}/16.23" in db.docs and f"{STATS}/16.22" in db.docs
    db.reads = 0
    again = collect(FirestoreScienceStore(db))  # type: ignore[arg-type]
    assert again.matches == 0
    chunks = sum(len(db.docs[f"{STATS}/{p}"]["chunks"]) for p in PATCHES)
    assert chunks == 1  # só o 16.23 tem builds
    assert db.reads == 2 + chunks + 1 + 1 + 1 + 1  # patches, blocos, progresso, vistas, monochamps, histórico


def test_formato_de_uma_build_por_documento_tambem_converte() -> None:
    db = FakeFirestore()
    db.docs["scienceBuilds/x"] = {
        "patch": "16.23", "championId": MALPHITE, "role": "MIDDLE", "core": [3089, 3157], "games": 4, "wins": 3,
        "thirds": {"6653": 4}, "boots": {"3020": 4}, "skills": {SKILLS: 4},
    }

    [build] = asyncio.run(FirestoreScienceStore(db).list_builds(["16.23"]))

    assert build == ap_mid(4, 3)


def test_publicacao_cheia_cabe_nos_documentos() -> None:
    """500 Ciências completas: todas em sciences/all e as melhores em sciences/current."""
    memory = InMemoryScienceStore()
    memory.champions["16.23_54"] = baseline()
    memory.builds["seed"] = ap_mid(12, 9)
    collect(memory)
    assert memory.published is not None
    [build] = memory.published["builds"]
    rnd = random.Random(0)

    def piece() -> dict[str, Any]:
        n = rnd.randrange(1000, 9000)
        return {"id": n, "name": f"Item de nome comprido {n}", "count": 1, "games": rnd.randrange(99),
                "iconUrl": f"https://ddragon.leagueoflegends.com/cdn/16.23.1/img/item/{n}.png"}

    def loadout() -> dict[str, Any]:
        return {"games": 9, "unusual": False,
                "options": [{"items": [piece(), piece()], "games": rnd.randrange(99), "wins": 3} for _ in range(3)]}

    builds = [
        build | {"id": str(n), "title": f"Campeão {n} AP no Mid", "items": [piece() for _ in range(3)],
                 "nextItems": [{"games": 9, "options": [piece() for _ in range(3)]} for _ in range(3)],
                 "spells": loadout(), "starters": loadout(), "winRate": rnd.random()}
        for n in range(ROLE_SLOTS * len(ROLE_NAMES))
    ]
    db = FakeFirestore()
    asyncio.run(FirestoreScienceStore(db).publish({"patch": "16.23", "updatedAt": NOW, "builds": builds}))

    limit = 1_048_576
    full, current = db.docs["sciences/all"], db.docs["sciences/current"]
    assert json.loads(zlib.decompress(full["builds"])) == builds and len(full["builds"]) < limit / 2
    assert current["builds"] == builds[:CURRENT_SCIENCES]
    assert len(json.dumps(current["builds"], ensure_ascii=False).encode()) < limit * 0.9
    [history] = [d for p, d in db.docs.items() if p.startswith("scienceHistory/")]
    assert len(history["builds"]) == ROLE_SLOTS * len(ROLE_NAMES)  # o bônus vale para todas
    assert len(json.dumps(history["builds"], ensure_ascii=False).encode()) < limit / 2


def test_historico_antigo_e_podado_ao_publicar() -> None:
    db = FakeFirestore()
    store = FirestoreScienceStore(db)
    asyncio.run(store.publish({"patch": "16.23", "updatedAt": NOW - timedelta(days=50), "builds": []}))
    asyncio.run(store.publish({"patch": "16.23", "updatedAt": NOW, "builds": []}))
    assert sorted(p for p in db.docs if p.startswith("scienceHistory/")) == [f"scienceHistory/{NOW:%Y%m%dT%H%M}"]
