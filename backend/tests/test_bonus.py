"""Bônus dos squads: vitória com Ciência (campeão, rota e 3 primeiros itens)."""

import asyncio
from datetime import UTC, datetime, timedelta
from typing import Any

from app.science.bonus import BONUS, FirestoreBonusStore, Images, Publication, ScienceRef, matching_science, run
from app.science.extract import extract_build
from app.social.games import science_wins_from_log
from fake_firestore import FakeFirestore
from test_science import AP_PURCHASES, CATALOG, MALPHITE, SKILLS, make_match, make_timeline, player

PLAYED = datetime(2026, 11, 27, 20, tzinfo=UTC)
MALPHITE_AP = ScienceRef(MALPHITE, "Malphite", "MIDDLE", "Malphite AP no Mid", "D", (3089, 3157, 6653))


def publication(at: datetime, *sciences: ScienceRef) -> Publication:
    return Publication(published_at=at, sciences=list(sciences))


def sample(purchases: list[int] = AP_PURCHASES, role: str = "MIDDLE") -> Any:
    match = make_match("BR1_1", [player("eu", MALPHITE, role, True, [3089, 3157, 6653])])
    return extract_build(match, make_timeline("eu", purchases, SKILLS), "eu", CATALOG)


def test_mesma_ciencia_com_os_3_itens_na_ordem() -> None:
    history = [publication(PLAYED - timedelta(hours=3), MALPHITE_AP)]
    assert matching_science(sample(), PLAYED, history) == MALPHITE_AP


def test_itens_fora_de_ordem_ou_outra_rota_nao_valem() -> None:
    history = [publication(PLAYED - timedelta(hours=3), MALPHITE_AP)]
    swapped = [2003, 1001, 1052, 3157, 3020, 3089, 6653]  # Zhonya antes do Capuz
    assert matching_science(sample(swapped), PLAYED, history) is None
    assert matching_science(sample(role="TOP"), PLAYED, history) is None


def test_so_vale_a_ciencia_publicada_ate_24h_antes() -> None:
    depois = [publication(PLAYED + timedelta(hours=1), MALPHITE_AP)]
    velha = [publication(PLAYED - timedelta(hours=30), MALPHITE_AP)]
    assert matching_science(sample(), PLAYED, depois) is None
    assert matching_science(sample(), PLAYED, velha) is None


def test_tier_pior_da_bonus_maior() -> None:
    assert BONUS["D"] > BONUS["C"] > BONUS["B"] > BONUS["A"] > BONUS["S"] > 0
    assert BONUS["D"] == 20  # o dobro de uma vitória típica de 20 PDL


class FakeRiot:
    def __init__(self, matches: dict[str, tuple[dict[str, Any], dict[str, Any]]]) -> None:
        self.matches = matches
        self.timelines = 0

    async def ranked_match_ids(self, region: str, puuid: str, start_time: int, count: int, queue: Any = 420) -> list[str]:
        return list(self.matches)

    async def match(self, region: str, match_id: str) -> dict[str, Any]:
        return self.matches[match_id][0]

    async def timeline(self, region: str, match_id: str) -> dict[str, Any]:
        self.timelines += 1
        return self.matches[match_id][1]


class FakeStore:
    def __init__(self) -> None:
        self.saved: dict[str, dict[str, Any]] = {}
        self.history_reads = 0
        self.history_since: datetime | None = None

    async def active_targets(self, now: datetime) -> dict[str, datetime]:
        return {"eu": PLAYED - timedelta(days=1)}

    async def history(self, since: datetime) -> list[Publication]:
        self.history_reads += 1
        self.history_since = since
        return [publication(PLAYED - timedelta(hours=2), MALPHITE_AP)]

    async def known_matches(self, puuid: str) -> set[str]:
        return {"BR1_velha"}

    async def save_matches(self, puuid: str, matches: dict[str, dict[str, Any]], now: datetime) -> None:
        self.saved.update(matches)


def test_rodada_grava_a_vitoria_com_bonus_e_ignora_as_conhecidas() -> None:
    start = int(PLAYED.timestamp() * 1000)
    timeline = make_timeline("eu", AP_PURCHASES, SKILLS)
    riot = FakeRiot({
        "BR1_win": (make_match("BR1_win", [player("eu", MALPHITE, "MIDDLE", True, [])], start_ms=start), timeline),
        "BR1_loss": (make_match("BR1_loss", [player("eu", MALPHITE, "MIDDLE", False, [])], start_ms=start), timeline),
        "BR1_velha": ({}, {}),
    })
    store = FakeStore()

    wins = asyncio.run(run(riot, store, CATALOG, "americas", PLAYED + timedelta(hours=1)))  # type: ignore[arg-type]

    assert wins == 1
    assert store.saved["BR1_win"]["bonus"] == 20 and store.saved["BR1_win"]["tier"] == "D"
    assert store.saved["BR1_loss"]["bonus"] == 0
    assert "BR1_velha" not in store.saved
    assert riot.timelines == 1  # linha do tempo só da vitória
    # Só as publicações que podiam valer para a partida, não as do período inteiro.
    assert (store.history_reads, store.history_since) == (1, PLAYED - timedelta(hours=24))


def test_rodada_de_um_squad_so_confere_os_jogadores_dele() -> None:
    riot = FakeRiot({"BR1_loss": (
        make_match("BR1_loss", [player("eu", MALPHITE, "MIDDLE", False, [])], start_ms=int(PLAYED.timestamp() * 1000)),
        {},
    )})
    store = FakeStore()

    def check(only: set[str]) -> None:
        asyncio.run(run(
            riot, store, CATALOG, "americas", PLAYED + timedelta(hours=1), only=only,  # type: ignore[arg-type]
        ))

    check({"outro"})
    assert store.saved == {}
    check({"eu", "outro"})
    assert set(store.saved) == {"BR1_loss"}


def test_vitoria_guarda_a_build_jogada_para_o_app() -> None:
    timeline = make_timeline("eu", AP_PURCHASES, SKILLS)
    match = make_match("BR1_win", [player("eu", MALPHITE, "MIDDLE", True, [])], start_ms=int(PLAYED.timestamp() * 1000))
    store = FakeStore()

    asyncio.run(run(
        FakeRiot({"BR1_win": (match, timeline)}), store, CATALOG, "americas",  # type: ignore[arg-type]
        PLAYED + timedelta(hours=1), Images("16.23.1", {MALPHITE: "Malphite"}),
    ))

    [win] = science_wins_from_log(store.saved)
    assert win.science_id == f"{MALPHITE}_MIDDLE_3089_3157"  # o mesmo id da publicação
    assert win.champion_icon_url == "https://ddragon.leagueoflegends.com/cdn/16.23.1/img/champion/Malphite.png"
    assert [i.id for i in win.items][:3] == [3089, 3157, 6653]
    assert win.items[0].icon_url == "https://ddragon.leagueoflegends.com/cdn/16.23.1/img/item/3089.png"
    assert win.boots is not None and win.boots.id == 3020


def test_vitoria_antiga_sem_itens_e_lida_de_novo_uma_vez() -> None:
    async def scenario() -> tuple[set[str], set[str], dict[str, Any]]:
        db = FakeFirestore()
        store = FirestoreBonusStore(db)
        base = {"playedAt": PLAYED, "kills": 7, "championName": "Malphite"}
        await db.collection("scienceBonus").document("eu").set({"matches": {
            "BR1_win": base | {"matchId": "BR1_win", "bonus": 12, "title": "AP", "tier": "B"},
            "BR1_loss": base | {"matchId": "BR1_loss", "bonus": 0},
        }})
        before = await store.known_matches("eu")
        # Relida, mas a Ciência não foi achada de novo: vale o que já estava.
        await store.save_matches("eu", {"BR1_win": base | {"matchId": "BR1_win", "bonus": 0}}, PLAYED)
        snap = await db.collection("scienceBonus").document("eu").get()
        return before, await store.known_matches("eu"), snap.to_dict()["matches"]["BR1_win"]

    before, after, saved = asyncio.run(scenario())

    assert before == {"BR1_loss"}
    assert after == {"BR1_loss", "BR1_win"}
    assert (saved["bonus"], saved["title"], saved["items"]) == (12, "AP", [])


def test_varias_vitorias_leem_o_historico_uma_vez() -> None:
    timeline = make_timeline("eu", AP_PURCHASES, SKILLS)
    riot = FakeRiot({  # da mais nova para a mais antiga, como a Riot manda
        f"BR1_{h}": (make_match(f"BR1_{h}", [player("eu", MALPHITE, "MIDDLE", True, [])],
                                start_ms=int((PLAYED - timedelta(hours=h)).timestamp() * 1000)), timeline)
        for h in (0, 1, 2)
    })
    store = FakeStore()

    asyncio.run(run(riot, store, CATALOG, "americas", PLAYED + timedelta(hours=1)))  # type: ignore[arg-type]

    assert len(store.saved) == 3
    assert (store.history_reads, store.history_since) == (1, PLAYED - timedelta(hours=26))


def test_rodada_sem_vitoria_nova_nao_le_o_historico() -> None:
    # O histórico tem uma publicação a cada 3 h do período: lido só se precisar.
    start = int(PLAYED.timestamp() * 1000)
    timeline = make_timeline("eu", AP_PURCHASES, SKILLS)
    riot = FakeRiot({
        "BR1_loss": (make_match("BR1_loss", [player("eu", MALPHITE, "MIDDLE", False, [])], start_ms=start), timeline),
        "BR1_velha": ({}, {}),
    })
    store = FakeStore()

    wins = asyncio.run(run(riot, store, CATALOG, "americas", PLAYED + timedelta(hours=1)))  # type: ignore[arg-type]

    assert wins == 0 and store.saved["BR1_loss"]["bonus"] == 0
    assert store.history_reads == 0


def test_rodada_guarda_o_resumo_e_a_flex_nao_baixa_a_linha_do_tempo() -> None:
    start = int(PLAYED.timestamp() * 1000)
    timeline = make_timeline("eu", AP_PURCHASES, SKILLS)
    flex = make_match("BR1_flex", [player("eu", MALPHITE, "TOP", True, [])], start_ms=start)
    flex["info"]["queueId"] = 440
    riot = FakeRiot({"BR1_flex": (flex, timeline)})
    store = FakeStore()

    asyncio.run(run(riot, store, CATALOG, "americas", PLAYED + timedelta(hours=1)))  # type: ignore[arg-type]

    saved = store.saved["BR1_flex"]
    assert (saved["queue"], saved["win"], saved["role"], saved["bonus"]) == (440, True, "TOP", 0)
    assert riot.timelines == 0


def test_registro_antigo_e_lido_de_novo_sem_perder_o_bonus() -> None:
    # Antes da vida do squad o registro só tinha o bônus: sem o resumo, a
    # partida não entra nas duplas nem no mural.
    async def scenario() -> tuple[set[str], dict[str, Any], set[str]]:
        db = FakeFirestore()
        store = FirestoreBonusStore(db)
        old = {"matchId": "BR1_a", "playedAt": PLAYED, "bonus": 12, "championName": "Malphite", "title": "AP", "tier": "B"}
        await db.collection("scienceBonus").document("eu").set({"matches": {"BR1_a": old}})
        before = await store.known_matches("eu")
        await store.save_matches(
            "eu", {"BR1_a": {"matchId": "BR1_a", "playedAt": PLAYED, "bonus": 0, "championName": "x", "kills": 7}}, PLAYED,
        )
        snap = await db.collection("scienceBonus").document("eu").get()
        return before, snap.to_dict()["matches"]["BR1_a"], await store.known_matches("eu")

    before, saved, after = asyncio.run(scenario())

    assert before == set()
    assert (saved["kills"], saved["bonus"], saved["tier"], saved["championName"]) == (7, 12, "B", "Malphite")
    assert after == {"BR1_a"}
