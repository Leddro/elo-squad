"""Vida do squad: contas puras, o job de hora em hora e as ações dos membros."""

from datetime import UTC, datetime, timedelta
from typing import Any

import httpx
import pytest
from fastapi.testclient import TestClient

from app.auth import AuthUser
from app.cache import TTLCache
from app.config import Settings
from app.ddragon import DataDragon
from app.errors import SquadActionError
from app.ranking_service import RankingService
from app.riot_client import RiotClient
from app.science.bonus import game_summary
from app.social import stats
from app.social.games import Game, games_from_log
from app.social.models import BetRequest, DuelRequest
from app.social.service import START_COINS, LifeService
from conftest import FakeRiot, auth
from fake_life_store import InMemoryLifeStore
from fake_store import InMemoryStore
from test_ranking import WEDNESDAY, FakeNotifier, Moment, league, run, squad_of
from test_ranking import moment, notifier  # noqa: F401  (fixtures)

MONDAY = datetime(2026, 11, 23, 3, 0, tzinfo=UTC)  # começo da semana 2026-W48


def rec(
    match_id: str, at: datetime, *, win: bool = True, champion_id: int = 62, kills: int = 5, deaths: int = 3,
    assists: int = 7, role: str = "MIDDLE", pentas: int = 0, queue: int = 420, cs: int = 200, duration: int = 1800,
    vision: int = 30, damage: int = 20000, team_kills: int = 25, remake: bool = False,
) -> dict[str, Any]:
    """Um registro do jeito que o bônus grava (scienceBonus/{puuid}.matches)."""
    return {
        "matchId": match_id, "playedAt": at, "bonus": 0, "queue": queue, "win": win, "remake": remake,
        "championId": champion_id, "championName": "MonkeyKing", "role": role, "kills": kills, "deaths": deaths,
        "assists": assists, "cs": cs, "durationS": duration, "vision": vision, "damage": damage, "pentas": pentas,
        "teamKills": team_kills,
    }


def games_of(*records: dict[str, Any]) -> list[Game]:
    return games_from_log({r["matchId"]: r for r in records})


def at(hours: float) -> datetime:
    return MONDAY + timedelta(hours=hours)


# ---------- Registro de partidas ----------

def test_resumo_da_partida_tem_o_que_o_squad_usa() -> None:
    info = {"queueId": 440, "gameDuration": 1500, "participants": [
        {"puuid": "eu", "teamId": 100, "win": True, "championId": 62, "championName": "MonkeyKing",
         "teamPosition": "JUNGLE", "kills": 8, "deaths": 2, "assists": 10, "totalMinionsKilled": 40,
         "neutralMinionsKilled": 120, "visionScore": 35, "totalDamageDealtToChampions": 18000, "pentaKills": 1},
        {"puuid": "aliado", "teamId": 100, "kills": 12},
        {"puuid": "inimigo", "teamId": 200, "kills": 30},
    ]}
    summary = game_summary(info, info["participants"][0])
    assert summary | {} == summary
    assert (summary["queue"], summary["win"], summary["remake"], summary["cs"]) == (440, True, False, 160)
    assert (summary["pentas"], summary["teamKills"], summary["role"]) == (1, 20, "JUNGLE")
    assert game_summary({**info, "gameDuration": 200}, info["participants"][0])["remake"] is True


def test_registro_antigo_sem_estatisticas_e_ignorado() -> None:
    log = {"BR1_1": {"matchId": "BR1_1", "playedAt": at(1), "bonus": 20}, "BR1_2": rec("BR1_2", at(2))}
    assert [g.match_id for g in games_from_log(log)] == ["BR1_2"]


# ---------- Contas puras ----------

def test_conquistas_do_periodo() -> None:
    a = games_of(
        rec("1", at(1), pentas=1), rec("2", at(2), kills=15, deaths=1, assists=10),
        *(rec(f"a{i}", at(3 + i)) for i in range(4)),
    )
    b = games_of(*(rec(f"b{i}", at(i), win=False, deaths=9, champion_id=157) for i in range(6)))
    found = {(x.uid, x.key) for x in stats.achievements({"a": a, "b": b})}
    assert ("a", "penta") in found and ("a", "carry") in found
    assert ("a", "unstoppable") in found  # 6 vitórias seguidas
    assert ("b", "feeder") in found and ("b", "dark_times") in found and ("b", "one_trick") in found


def test_mural_tem_a_melhor_e_a_pior_partida() -> None:
    games = games_of(rec("bom", at(1), kills=12, deaths=1), rec("ruim", at(2), win=False, deaths=10),
                     rec("meio", at(3)))
    [highlight] = stats.highlights({"a": games})
    assert highlight.best and highlight.best.match_id == "bom"
    assert highlight.worst and highlight.worst.match_id == "ruim"
    assert stats.highlights({"a": games[:1]})[0].worst is None


def test_desafio_e_estavel_e_respeita_o_minimo() -> None:
    assert stats.pick_challenge("s1", "2026-W48") == stats.pick_challenge("s1", "2026-W48")
    deaths = next(c for c in stats.CHALLENGES if c.key == "deaths")
    games = {
        "a": games_of(*(rec(f"a{i}", at(i), deaths=2) for i in range(3))),
        "b": games_of(*(rec(f"b{i}", at(i), deaths=6) for i in range(3))),
        "c": games_of(rec("c1", at(1), deaths=0)),  # só 1 partida: fora
    }
    result = stats.challenge(deaths, games, final=True)
    assert [s.uid for s in result.standings] == ["a", "b"]  # menos mortes vence
    assert result.winner_uid == "a"
    assert stats.challenge(deaths, games, final=False).winner_uid is None


def test_duplas_so_contam_quem_estava_no_mesmo_time() -> None:
    games = {
        "a": games_of(rec("juntos1", at(1)), rec("juntos2", at(2), win=False), rec("contra", at(3))),
        "b": games_of(rec("juntos1", at(1)), rec("juntos2", at(2), win=False), rec("contra", at(3), win=False)),
    }
    [duo] = stats.duo_stats(games)
    assert (duo.a, duo.b, duo.games, duo.wins) == ("a", "b", 2, 1)


def test_liga_pontua_vitoria_kda_e_penta_e_soma_os_extras() -> None:
    games = {"a": games_of(rec("1", at(1), kills=10, deaths=1), rec("2", at(2), win=False),
                           rec("3", at(3), pentas=1, deaths=5), rec("4", at(4), remake=True))}
    [standing] = stats.league(games, "2026-11", {"a": 5})
    assert standing.points == (3 + 1) + 0 + (3 + 5) + 0 + 5
    assert (standing.games, standing.wins) == (3, 2)


def test_temporada_e_meta() -> None:
    assert stats.season_of(datetime(2026, 12, 1, 2, 59, tzinfo=UTC)) == "2026-11"  # 23:59 BRT
    assert stats.season_label("2026-12") == "Dezembro de 2026"
    assert stats.previous_season("2026-01") == "2025-12"
    assert stats.goal_target(1) == 20 and stats.goal_target(5) == 60 and stats.goal_target(7) == 90


# ---------- Job (ranking + vida do squad) ----------

@pytest.fixture
def life(store: InMemoryStore, life_store: InMemoryLifeStore, riot: FakeRiot, notifier: FakeNotifier,
         moment: Moment) -> LifeService:
    http = httpx.AsyncClient(transport=httpx.MockTransport(riot))
    cache = TTLCache(clock=lambda: moment.now.timestamp())
    riot_client = RiotClient(http, "chave", "americas", "br1")
    ddragon = DataDragon(http, cache, "pt_BR", 3600)
    return LifeService(store, life_store, notifier, riot_client, cache, ddragon, clock=moment)


@pytest.fixture
def ranking_service(store: InMemoryStore, riot: FakeRiot, notifier: FakeNotifier, moment: Moment,
                    life: LifeService) -> RankingService:
    settings = Settings(riot_api_key="chave", _env_file=None)  # type: ignore[call-arg]
    http = httpx.AsyncClient(transport=httpx.MockTransport(riot))
    riot_client = RiotClient(http, "chave", settings.riot_region, settings.riot_platform)
    cache = TTLCache(clock=lambda: moment.now.timestamp())
    return RankingService(store, riot_client, cache, settings, notifier, clock=moment, life=life)


@pytest.fixture
def squad(store: InMemoryStore) -> None:
    store.squads["s1"] = squad_of("a", "b")


def log(store: InMemoryStore, puuid: str, *records: dict[str, Any]) -> None:
    store.match_logs.setdefault(puuid, {}).update({r["matchId"]: r for r in records})


@pytest.mark.usefixtures("squad")
def test_job_preenche_ranking_liga_meta_duplas_e_carteiras(
    ranking_service: RankingService, store: InMemoryStore, life_store: InMemoryLifeStore, moment: Moment,
) -> None:
    run(ranking_service.refresh())  # retrato do começo (quarta)
    log(store, "p-a", rec("BR1_1", WEDNESDAY + timedelta(hours=1)), rec("BR1_2", WEDNESDAY + timedelta(hours=2)))
    log(store, "p-b", rec("BR1_1", WEDNESDAY + timedelta(hours=1)))
    moment.now = WEDNESDAY + timedelta(hours=3)
    run(ranking_service.refresh())

    ranking = store.rankings[("s1", "2026-W48")]
    assert ranking.challenge is not None
    assert {h.uid for h in ranking.highlights} == {"a", "b"}
    assert ranking.highlights[0].best and ranking.highlights[0].best.champion_name == "Wukong"  # nome do Data Dragon

    state = life_store.states["s1"]
    assert state["season"] == "2026-11"
    assert state["wallets"] == {"a": START_COINS, "b": START_COINS}
    assert [(s["uid"], s["points"]) for s in state["league"]["standings"]] == [("a", 6), ("b", 3)]
    assert state["goal"] == {"season": "2026-11", "target": 30, "wins": 3, "reachedAt": None}
    assert state["duos"] == [{"a": "a", "b": "b", "games": 1, "wins": 1}]
    assert "BR1_1_a" in state["feedSeen"]
    assert [e["type"] for e in life_store.events("s1")] == ["duo"]


@pytest.mark.usefixtures("squad")
def test_ranking_desafio_e_mural_contam_as_mesmas_partidas(
    ranking_service: RankingService, store: InMemoryStore, riot: FakeRiot, moment: Moment,
) -> None:
    riot.league["p-a"] = league("GOLD", "II", 50, wins=10, losses=10)
    run(ranking_service.refresh())
    for i in range(3):
        log(store, "p-a", rec(f"BR1_{i}", WEDNESDAY + timedelta(hours=i + 1), queue=440 if i == 0 else 420))
    log(store, "p-a", rec("BR1_remake", WEDNESDAY + timedelta(hours=4), duration=200, remake=True))
    riot.league["p-a"] = league("GOLD", "II", 90, wins=12, losses=10)  # a Riot só conta a Solo/Duo
    moment.now = WEDNESDAY + timedelta(hours=5)
    run(ranking_service.refresh())

    ranking = store.rankings[("s1", "2026-W48")]
    [a] = [e for e in ranking.entries if e.uid == "a"]
    [highlight] = [h for h in ranking.highlights if h.uid == "a"]
    assert (a.games, a.solo_games) == (3, 2)
    assert highlight.games == 3


@pytest.mark.usefixtures("squad")
def test_guarda_desde_quando_ha_partidas_mesmo_que_o_registro_seja_podado(
    ranking_service: RankingService, store: InMemoryStore, life_store: InMemoryLifeStore, moment: Moment,
) -> None:
    run(ranking_service.refresh())
    assert "trackedSince" not in life_store.states["s1"]  # ninguém jogou ainda

    first = WEDNESDAY + timedelta(hours=1)
    log(store, "p-a", rec("BR1_1", first))
    moment.now = WEDNESDAY + timedelta(hours=2)
    run(ranking_service.refresh())
    store.match_logs["p-a"] = {"BR1_2": rec("BR1_2", WEDNESDAY + timedelta(hours=3))}
    moment.now = WEDNESDAY + timedelta(hours=4)
    run(ranking_service.refresh())

    assert life_store.states["s1"]["trackedSince"] == first


@pytest.mark.usefixtures("squad")
def test_primeira_rodada_nao_inunda_o_feed_com_o_que_ja_existia(
    ranking_service: RankingService, store: InMemoryStore, life_store: InMemoryLifeStore,
) -> None:
    log(store, "p-a", rec("BR1_1", WEDNESDAY - timedelta(hours=1), pentas=1))
    run(ranking_service.refresh())
    assert "BR1_1_a" in life_store.states["s1"]["feedSeen"]
    assert life_store.events("s1") == []


@pytest.mark.usefixtures("squad")
def test_feed_com_penta_dupla_e_sequencia_e_push_do_penta(
    ranking_service: RankingService, store: InMemoryStore, life_store: InMemoryLifeStore, moment: Moment,
    notifier: FakeNotifier,
) -> None:
    run(ranking_service.refresh())  # a primeira rodada liga o feed
    t = WEDNESDAY + timedelta(hours=1)
    log(store, "p-a", rec("BR1_10", t, pentas=1), rec("BR1_11", t + timedelta(hours=1)),
        rec("BR1_12", t + timedelta(hours=2)))
    log(store, "p-b", rec("BR1_12", t + timedelta(hours=2)))
    moment.now = WEDNESDAY + timedelta(hours=4)
    run(ranking_service.refresh())

    types = [e["type"] for e in life_store.events("s1")]
    assert sorted(types) == ["duo", "penta", "win_streak"]
    assert any("PENTAKILL" in n["title"] for n in notifier.sent)

    run(ranking_service.refresh())  # de novo: nada repetido
    assert len(life_store.events("s1")) == 3


@pytest.mark.usefixtures("squad")
def test_subiu_de_elo_vira_evento(
    ranking_service: RankingService, life_store: InMemoryLifeStore, riot: FakeRiot, moment: Moment,
) -> None:
    riot.league["p-a"] = league("GOLD", "II", 90)
    run(ranking_service.refresh())
    riot.league["p-a"] = league("GOLD", "I", 10)
    moment.now += timedelta(hours=1)
    run(ranking_service.refresh())
    [event] = life_store.events("s1")
    assert event["type"] == "promotion" and event["title"] == "a subiu para Ouro I"


@pytest.mark.usefixtures("squad")
def test_fechamento_poe_desafio_podio_e_medalhas_no_feed(
    ranking_service: RankingService, store: InMemoryStore, life_store: InMemoryLifeStore, riot: FakeRiot,
    moment: Moment,
) -> None:
    riot.league["p-a"] = league("GOLD", "II", 10)
    riot.league["p-b"] = league("GOLD", "II", 10)
    run(ranking_service.refresh())
    for i in range(3):
        log(store, "p-a", rec(f"BR1_a{i}", WEDNESDAY + timedelta(hours=i + 1), pentas=1 if i == 0 else 0,
                              role="UTILITY" if i < 2 else "MIDDLE"))
        log(store, "p-b", rec(f"BR1_b{i}", WEDNESDAY + timedelta(hours=i + 1), win=False, deaths=8,
                              role="UTILITY" if i < 2 else "MIDDLE"))
    riot.league["p-a"] = league("GOLD", "II", 60)
    moment.now = datetime(2026, 11, 30, 3, 5, tzinfo=UTC)  # segunda seguinte
    run(ranking_service.refresh())

    final = store.rankings[("s1", "2026-W48")]
    assert final.final and final.challenge and final.challenge.winner_uid
    winner = final.challenge.winner_uid
    types = {e["type"] for e in life_store.events("s1")}
    assert {"podium", "challenge", "achievement"} <= types
    state = life_store.states["s1"]
    assert state["titles"][winner]["text"] == final.challenge.crown
    assert state["leagueExtras"]["2026-11"]["a"] >= stats.PODIUM_POINTS[0]


@pytest.mark.usefixtures("squad")
def test_virada_do_mes_guarda_hall_da_fama_arquivo_e_mesada(
    ranking_service: RankingService, store: InMemoryStore, life_store: InMemoryLifeStore, moment: Moment,
) -> None:
    run(ranking_service.refresh())
    log(store, "p-a", rec("BR1_1", WEDNESDAY + timedelta(hours=1)))
    moment.now = WEDNESDAY + timedelta(hours=2)
    run(ranking_service.refresh())
    moment.now = datetime(2026, 12, 1, 4, tzinfo=UTC)  # 1º de dezembro, 01:00 BRT
    run(ranking_service.refresh())

    state = life_store.states["s1"]
    assert state["season"] == "2026-12"
    assert state["hallOfFame"] == [{"season": "2026-11", "uid": "a", "points": 3}]
    assert state["archive"]["2026-11"]["a"]["games"] == 1
    assert state["wallets"]["a"] == START_COINS + 300
    assert any(e["type"] == "season" for e in life_store.events("s1"))


# ---------- Duelos ----------

A, B = AuthUser(uid="a", name="A"), AuthUser(uid="b", name="B")


@pytest.mark.usefixtures("squad")
def test_duelo_do_desafio_ao_titulo(
    life: LifeService, ranking_service: RankingService, store: InMemoryStore, life_store: InMemoryLifeStore,
    moment: Moment, notifier: FakeNotifier,
) -> None:
    run(ranking_service.refresh())
    duel = run(life.create_duel(A, "s1", DuelRequest(opponent_uid="b", metric="wins", days=2)))
    assert notifier.sent[-1]["uids"] == ["b"]
    with pytest.raises(SquadActionError):  # só o desafiado responde
        run(life.answer_duel(A, "s1", duel.id, True))
    duel = run(life.answer_duel(B, "s1", duel.id, True))
    assert duel.status == "active" and duel.start_lp == {"a": 1454, "b": 1454}

    log(store, "p-a", rec("BR1_1", WEDNESDAY + timedelta(hours=1)), rec("BR1_2", WEDNESDAY + timedelta(hours=2)))
    log(store, "p-b", rec("BR1_3", WEDNESDAY + timedelta(hours=1), win=False))
    moment.now = WEDNESDAY + timedelta(hours=3)
    run(ranking_service.refresh())
    assert life_store.states["s1"]["duels"][duel.id]["progress"] == {"a": 2.0, "b": 0.0}

    moment.now = WEDNESDAY + timedelta(days=2, hours=1)
    run(ranking_service.refresh())
    done = life_store.states["s1"]["duels"][duel.id]
    assert (done["status"], done["winner"]) == ("done", "a")

    with pytest.raises(SquadActionError):  # quem perdeu não escolhe
        run(life.set_duel_title(B, "s1", duel.id, "Rei"))
    run(life.set_duel_title(A, "s1", duel.id, "Freguês"))
    assert life_store.states["s1"]["titles"]["b"]["text"] == "Freguês"
    with pytest.raises(SquadActionError):  # uma vez só
        run(life.set_duel_title(A, "s1", duel.id, "Outro"))


@pytest.mark.usefixtures("squad")
def test_duelo_sem_resposta_expira(life: LifeService, ranking_service: RankingService,
                                   life_store: InMemoryLifeStore, moment: Moment) -> None:
    duel = run(life.create_duel(A, "s1", DuelRequest(opponent_uid="b", metric="kda", days=1)))
    moment.now += timedelta(hours=25)
    run(ranking_service.refresh())
    assert life_store.states["s1"]["duels"][duel.id]["status"] == "expired"


# ---------- Ao vivo e apostas ----------

def live_game(puuid: str, started: datetime | None, queue: int = 420) -> dict[str, Any]:
    return {"gameId": 777, "platformId": "BR1", "gameQueueConfigId": queue,
            "gameStartTime": int(started.timestamp() * 1000) if started else 0,
            "participants": [{"puuid": puuid, "championId": 157}]}


@pytest.mark.usefixtures("squad")
def test_aposta_paga_o_dobro_na_vitoria(
    life: LifeService, ranking_service: RankingService, store: InMemoryStore, life_store: InMemoryLifeStore,
    riot: FakeRiot, moment: Moment,
) -> None:
    run(ranking_service.refresh())
    riot.live["p-b"] = live_game("p-b", moment.now - timedelta(minutes=3))

    [game] = run(life.live(A, "s1")).games
    assert (game.uid, game.match_id, game.champion_name, game.bets_open) == ("b", "BR1_777", "Yasuo", True)

    run(life.place_bet(A, "s1", BetRequest(target_uid="b", match_id="BR1_777", pick="win", amount=200)))
    assert life_store.states["s1"]["wallets"]["a"] == START_COINS - 200
    with pytest.raises(SquadActionError) as e:  # uma aposta por partida
        run(life.place_bet(A, "s1", BetRequest(target_uid="b", match_id="BR1_777", pick="loss", amount=10)))
    assert e.value.code == "NOT_ALLOWED"
    with pytest.raises(SquadActionError):  # em si mesmo, não
        run(life.place_bet(B, "s1", BetRequest(target_uid="b", match_id="BR1_777", pick="loss", amount=10)))

    log(store, "p-b", rec("BR1_777", moment.now - timedelta(minutes=3), champion_id=157))
    moment.now += timedelta(hours=1)
    run(ranking_service.refresh())
    assert life_store.states["s1"]["wallets"]["a"] == START_COINS + 200
    assert life_store.events("s1")[0]["type"] == "bet"


@pytest.mark.usefixtures("squad")
def test_apostas_fecham_com_10_minutos_e_sem_moedas(
    life: LifeService, riot: FakeRiot, moment: Moment, life_store: InMemoryLifeStore,
) -> None:
    riot.live["p-b"] = live_game("p-b", moment.now - timedelta(minutes=15))
    with pytest.raises(SquadActionError) as e:
        run(life.place_bet(A, "s1", BetRequest(target_uid="b", match_id="BR1_777", pick="win", amount=100)))
    assert e.value.code == "BETS_CLOSED"

    life_store.states["s1"] = {"wallets": {"a": 50}}
    riot.live["p-b"] = live_game("p-b", None)
    moment.now += timedelta(minutes=2)  # o cache do "ao vivo" dura 1 min
    with pytest.raises(SquadActionError) as e:
        run(life.place_bet(A, "s1", BetRequest(target_uid="b", match_id="BR1_777", pick="win", amount=100)))
    assert e.value.code == "NOT_ENOUGH_COINS"


@pytest.mark.usefixtures("squad")
def test_aposta_sem_partida_no_registro_devolve_depois_de_12h(
    life: LifeService, ranking_service: RankingService, riot: FakeRiot, moment: Moment,
    life_store: InMemoryLifeStore,
) -> None:
    run(ranking_service.refresh())
    riot.live["p-b"] = live_game("p-b", None, queue=440)
    run(life.place_bet(A, "s1", BetRequest(target_uid="b", match_id="BR1_777", pick="loss", amount=100)))
    moment.now += timedelta(hours=13)
    run(ranking_service.refresh())
    assert life_store.states["s1"]["wallets"]["a"] == START_COINS


# ---------- Rotas ----------

def test_rotas_de_reacao_comentario_e_chamada(
    client: TestClient, store: InMemoryStore, life_store: InMemoryLifeStore,
) -> None:
    store.squads["s1"] = squad_of("uid-1", "uid-2")
    life_store.feeds["s1"] = {"events": {"e1": {"id": "e1", "type": "penta", "at": WEDNESDAY, "uids": ["uid-2"],
                                                "title": "PENTAKILL"}}}

    assert client.post("/squads/s1/feed/e1/reactions", json={"reaction": "fire"}).status_code == 204
    assert life_store.feeds["s1"]["events"]["e1"]["reactions"]["fire"] == ["uid-1"]
    client.post("/squads/s1/feed/e1/reactions", json={"reaction": "fire"})  # de novo: tira
    assert life_store.feeds["s1"]["events"]["e1"]["reactions"]["fire"] == []
    assert client.post("/squads/s1/feed/e1/reactions", json={"reaction": "banana"}).status_code == 422

    response = client.post("/squads/s1/feed/e1/comments", json={"text": " que isso "})
    assert response.status_code == 201 and response.json()["text"] == "que isso"
    assert client.post("/squads/s1/feed/nada/comments", json={"text": "oi"}).json()["code"] == "ITEM_NOT_FOUND"

    assert client.post("/squads/s1/call", json={"mode": "flex"}).status_code == 204
    second = client.post("/squads/s1/call", json={"mode": "flex"})
    assert second.status_code == 409 and second.json()["code"] == "TOO_SOON"

    assert client.post("/squads/s1/feed/e1/reactions", json={"reaction": "fire"},
                       headers=auth("intruso")).json()["code"] == "SQUAD_NOT_FOUND"


def test_rota_ao_vivo_e_retrospectiva(client: TestClient, store: InMemoryStore, riot: FakeRiot) -> None:
    store.squads["s1"] = squad_of("uid-1", "uid-2")
    riot.live["p-uid-2"] = live_game("p-uid-2", None)
    live = client.get("/squads/s1/live").json()
    assert [g["uid"] for g in live["games"]] == ["uid-2"]

    now = datetime.now(UTC)
    log(store, "p-uid-1", rec("BR1_1", now - timedelta(minutes=50), pentas=1))
    log(store, "p-uid-2", rec("BR1_1", now - timedelta(minutes=50)))
    month = stats.season_of(now)
    wrapped = client.get(f"/squads/s1/wrapped?period={month}").json()
    assert wrapped["label"] == stats.season_label(month)
    assert wrapped["squad"]["games"] == 2 and wrapped["squad"]["pentas"] == 1
    assert wrapped["squad"]["topChampion"] == {"name": "Wukong", "games": 2}
    assert wrapped["members"][0]["funFact"] == "1 pentakill. Lenda."
    year = client.get(f"/squads/s1/wrapped?period={now.year}").json()
    assert year["label"] == str(now.year) and year["squad"]["games"] == 2
    assert year["squad"]["minutes"] == 60 and year["members"][0]["minutes"] == 30
    assert datetime.fromisoformat(year["trackedSince"]) == now - timedelta(minutes=50)
    assert client.get("/squads/s1/wrapped?period=dezembro").json()["code"] == "NOT_ALLOWED"


@pytest.mark.parametrize(("wins", "best"), [(1, None), (2, 2)])
def test_melhor_dupla_da_retrospectiva_ganha_pelo_menos_metade(
    client: TestClient, store: InMemoryStore, wins: int, best: int | None,
) -> None:
    store.squads["s1"] = squad_of("uid-1", "uid-2")
    now = datetime.now(UTC)
    for i in range(3):
        for uid in ("uid-1", "uid-2"):
            log(store, f"p-{uid}", rec(f"BR1_{i}", now - timedelta(minutes=50), win=i < wins))

    squad = client.get(f"/squads/s1/wrapped?period={now.year}").json()["squad"]

    assert (squad["bestDuo"] and squad["bestDuo"]["wins"]) == best
