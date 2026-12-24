"""Ciências: extração da build, agregação, pontuação, patch e a coleta inteira."""

import asyncio
import zlib
from collections import Counter
from dataclasses import replace
from datetime import UTC, datetime, timedelta
from typing import Any

import httpx

from app.errors import UpstreamError
from app.science.aggregate import Aggregator, BuildStats, ChampionStats
from app.science.collect import Progress, Report, StaticData, _harvest, harvest_order, is_monochamp, run
from app.science.extract import champion_games, extract_build, match_bans, starters_key
from app.science.items import ItemCatalog
from app.science.packing import merge_builds, pack, unpack
from app.science.patch_diff import PatchChanges, diff_champions, diff_items
from app.science.riot import MAX_RETRIES, RateLimiter, ScienceRiot
from app.science.scoring import (
    MAX_SCIENCES, ROLE_SLOTS, Loadout, Science, assign_tiers, is_strong, max_order, pick_sciences, wilson_lower_bound,
)
from app.science.store import Monochamp
from fake_science_store import InMemoryScienceStore

NOW = datetime(2026, 11, 26, 12, tzinfo=UTC)
MALPHITE, JINX = 54, 222


def item(name: str, gold: int, tags: list[str], depth: int = 3, **extra: Any) -> dict[str, Any]:
    return {"name": name, "gold": {"total": gold, "purchasable": True}, "tags": tags,
            "maps": {"11": True}, "depth": depth, "stats": {}, **extra}


ITEMS: dict[str, Any] = {
    "1001": item("Botas", 300, ["Boots"], depth=1, into=["3020"]),
    "3020": item("Sapatos do Feiticeiro", 1100, ["Boots", "MagicPenetration"], depth=2, **{"from": ["1001"]}),
    "3175": item("Sapatos Enfeitiçados", 1100, ["Boots"], depth=3, **{"from": ["3020"]}),
    "1052": item("Tomo Amplificador", 400, ["SpellDamage"], depth=1, into=["3089"]),
    "3089": item("Capuz da Morte", 3600, ["SpellDamage"]),
    "3157": item("Ampulheta de Zhonya", 3250, ["SpellDamage", "Armor"]),
    "6653": item("Tormento de Liandry", 3000, ["SpellDamage", "Health"]),
    "3031": item("Gume do Infinito", 3450, ["CriticalStrike", "Damage"]),
    "3068": item("Égide de Fogo Solar", 2700, ["Health", "Armor"]),
    "3075": item("Armadura de Espinhos", 2450, ["Armor", "Health"]),
    "2003": item("Poção de Vida", 50, ["Consumable"], depth=1),
}
CATALOG = ItemCatalog.from_ddragon(ITEMS)

# Página de runas como vem na match-v5: Cometa + Inspiração, fragmentos AP/AP/vida.
PERKS = {
    "statPerks": {"offense": 5008, "flex": 5008, "defense": 5001},
    "styles": [
        {"style": 8200, "selections": [{"perk": p} for p in (8229, 8226, 8210, 8237)]},
        {"style": 8300, "selections": [{"perk": p} for p in (8345, 8347)]},
    ],
}
PAGE = "8200-8229-8226-8210-8237_8300-8345-8347_5008-5008-5001"
SPELLS_JSON = {
    "SummonerFlash": {"key": "4", "name": "Flash", "image": {"full": "SummonerFlash.png"}},
    "SummonerTeleport": {"key": "12", "name": "Teleporte", "image": {"full": "SummonerTeleport.png"}},
}
RUNES_JSON = [
    {"id": 8200, "name": "Feitiçaria", "icon": "perk-images/Styles/7202_Sorcery.png", "slots": [
        {"runes": [{"id": 8229, "name": "Cometa Arcano", "icon": "perk-images/Styles/Sorcery/ArcaneComet/ArcaneComet.png"}]},
        {"runes": [{"id": 8226, "name": "Faixa de Fluxo de Mana", "icon": "a.png"}]},
        {"runes": [{"id": 8210, "name": "Transcendência", "icon": "b.png"}]},
        {"runes": [{"id": 8237, "name": "Chamuscar", "icon": "c.png"}]},
    ]},
    {"id": 8300, "name": "Inspiração", "icon": "perk-images/Styles/7203_Whimsy.png", "slots": [
        {"runes": [{"id": 8345, "name": "Entrega de Biscoitos", "icon": "d.png"},
                   {"id": 8347, "name": "Perspicácia Cósmica", "icon": "e.png"}]},
    ]},
]


def player(puuid: str, champion: int, role: str, win: bool, final: list[int], pid: int = 1) -> dict[str, Any]:
    finals = (final + [0] * 7)[:7]
    return {"puuid": puuid, "participantId": pid, "championId": champion, "teamPosition": role, "win": win,
            "gameEndedInEarlySurrender": False,
            "perks": PERKS, "summoner1Id": 12, "summoner2Id": 4,
            **{f"item{i}": finals[i] for i in range(7)}}


def make_match(
    match_id: str, players: list[dict[str, Any]], duration: int = 1800, start_ms: int = 0,
) -> dict[str, Any]:
    return {"metadata": {"matchId": match_id},
            "info": {"queueId": 420, "gameDuration": duration, "gameVersion": "16.23.840.1",
                     "gameStartTimestamp": start_ms, "participants": players}}


def make_timeline(puuid: str, purchases: list[int], skills: str, undo: int | None = None) -> dict[str, Any]:
    events: list[dict[str, Any]] = []
    t = 1000
    for item_id in purchases:
        events.append({"type": "ITEM_PURCHASED", "participantId": 1, "itemId": item_id, "timestamp": t})
        t += 1000
    if undo is not None:
        events.append({"type": "ITEM_UNDO", "participantId": 1, "beforeId": undo, "afterId": 0, "timestamp": t})
    for key in skills:
        t += 1000
        events.append({"type": "SKILL_LEVEL_UP", "participantId": 1, "skillSlot": "QWER".index(key) + 1,
                       "levelUpType": "NORMAL", "timestamp": t})
    # Evento de outro jogador: tem de ser ignorado.
    events.append({"type": "ITEM_PURCHASED", "participantId": 2, "itemId": 3031, "timestamp": 1500})
    return {"info": {"participants": [{"participantId": 1, "puuid": puuid}],
                     "frames": [{"events": events[: len(events) // 2]}, {"events": events[len(events) // 2:]}]}}


SKILLS = "QEWQQRQEQEREEWWRWW"
AP_PURCHASES = [2003, 1001, 1052, 3089, 3020, 3157, 3175, 6653]


# ---------- Itens ----------

def test_catalogo_separa_itens_completos_e_botas() -> None:
    assert CATALOG.is_completed(3089) and CATALOG.is_completed(3068)
    assert not CATALOG.is_completed(1052)   # componente
    assert not CATALOG.is_completed(2003)   # consumível
    assert not CATALOG.is_completed(3020)   # botas ficam à parte
    assert CATALOG.boots_tier2(3175) == 3020  # 3º nível vira o 2º


def test_tipo_da_build_pelos_atributos() -> None:
    assert CATALOG.archetype([3089, 3157]) == "AP"
    assert CATALOG.archetype([3068, 3075]) == "Tanque"
    assert CATALOG.archetype([3031, 3089]) == "Crítico"


# ---------- Extração ----------

def test_build_em_ordem_com_botas_habilidades_e_desfazer() -> None:
    match = make_match("BR1_1", [player("eu", MALPHITE, "MIDDLE", True, [3089, 3157, 6653])])
    timeline = make_timeline("eu", [*AP_PURCHASES, 3068], SKILLS, undo=3068)

    build = extract_build(match, timeline, "eu", CATALOG)

    assert build is not None
    assert build.items == (3089, 3157, 6653)  # a Égide foi desfeita
    assert build.boots == 3020
    assert build.skills == SKILLS
    assert (build.patch, build.role, build.win, build.keystone) == ("16.23", "MIDDLE", True, 8229)


def test_partida_curta_ou_com_um_item_nao_serve() -> None:
    curta = make_match("BR1_1", [player("eu", MALPHITE, "MIDDLE", True, [])], duration=600)
    assert extract_build(curta, make_timeline("eu", AP_PURCHASES, SKILLS), "eu", CATALOG) is None

    um_item = make_match("BR1_2", [player("eu", MALPHITE, "MIDDLE", True, [])])
    assert extract_build(um_item, make_timeline("eu", [3089], SKILLS), "eu", CATALOG) is None


def test_base_de_comparacao_conta_todos_os_jogadores() -> None:
    match = make_match("BR1_1", [
        player("a", MALPHITE, "TOP", True, [3068, 3075, 1052]),
        player("b", JINX, "BOTTOM", False, [3031], pid=2),
    ])
    games = champion_games(match, CATALOG)
    assert [(g.champion_id, g.role, g.final_items) for g in games] == [
        (MALPHITE, "TOP", frozenset({3068, 3075})), (JINX, "BOTTOM", frozenset({3031})),
    ]


# ---------- Pontuação ----------

def test_wilson_desconta_amostra_pequena() -> None:
    assert wilson_lower_bound(7, 8) < wilson_lower_bound(70, 80)
    assert wilson_lower_bound(0, 0) == 0


def test_ordem_de_maximizar_habilidades() -> None:
    assert max_order(SKILLS) == "Q > E > W"


def baseline(games: int = 100, top: int = 90, mid: int = 10) -> ChampionStats:
    return ChampionStats("16.23", MALPHITE, games, games // 2, Counter({"TOP": top, "MIDDLE": mid}),
                         Counter({3068: 80, 3075: 70, 3089: 12, 3157: 8}))


def ap_mid(games: int, wins: int, core: tuple[int, int] = (3089, 3157)) -> BuildStats:
    return BuildStats("16.23", MALPHITE, "MIDDLE", core, games, wins,
                      Counter({6653: games}), Counter({3020: games}), Counter({SKILLS: games}))


def test_ciencia_e_a_build_incomum_que_ganha() -> None:
    comum = BuildStats("16.23", MALPHITE, "TOP", (3068, 3075), 40, 30)
    sciences = pick_sciences([ap_mid(12, 9), comum], [baseline()], PatchChanges(), CATALOG,
                             {MALPHITE: "Malphite"})

    assert [s.title for s in sciences] == ["Malphite AP no Mid"]  # a build comum fica de fora
    [s] = sciences
    assert s.items == [3089, 3157, 6653] and s.boots == 3020 and s.max_order == "Q > E > W"


def test_tres_itens_principais_sem_botas_e_a_sugestao_do_resto() -> None:
    build = ap_mid(12, 9)
    build.thirds = Counter({6653: 4, 3068: 3, 3075: 3})  # 3º dividido: vale o mais comprado
    build.later = [Counter({3031: 6, 3068: 2}), Counter({3031: 3, 3075: 2, 6653: 1}), Counter()]
    [s] = pick_sciences([build], [baseline()], PatchChanges(), CATALOG, {MALPHITE: "Malphite"})

    assert s.items == [3089, 3157, 6653] and s.boots == 3020
    # 5º: o Gume já é o 4º e o Liandry é principal, então sobra a Armadura.
    assert [(slot.games, slot.options) for slot in s.next_items] == [(8, [(3031, 6), (3068, 2)]), (6, [(3075, 2)])]


def test_sem_terceiro_item_nao_ha_sugestao() -> None:
    build = ap_mid(12, 9)
    build.thirds = Counter()
    build.later[0][3031] = 5
    [s] = pick_sciences([build], [baseline()], PatchChanges(), CATALOG, {MALPHITE: "Malphite"})
    assert s.items == [3089, 3157] and s.next_items == []


def test_poucas_partidas_sem_especialista_nao_entra() -> None:
    names = {MALPHITE: "Malphite"}
    assert pick_sciences([ap_mid(5, 5)], [baseline()], PatchChanges(), CATALOG, names) == []


def test_build_que_perde_entra_so_muda_o_tier() -> None:
    builds = [ap_mid(20, 5), ap_mid(20, 15, core=(6653, 3157))]
    sciences = pick_sciences(builds, [baseline()], PatchChanges(), CATALOG, {MALPHITE: "Malphite"})

    assert [s.wins for s in sciences] == [15, 5]
    assert sciences[-1].tier == "D"
    assert len({s.title for s in sciences}) == 2


def test_especialista_ajuda_a_entrar_mas_a_taxa_e_de_todas_as_partidas() -> None:
    names = {MALPHITE: "Malphite"}
    build = ap_mid(6, 4)  # menos de 8 partidas: entra pelo especialista
    build.players = Counter({"especialista": 4, "curioso": 2})
    build.player_wins = Counter({"especialista": 4})

    [science] = pick_sciences([build], [baseline()], PatchChanges(), CATALOG, names)

    assert (science.games, science.wins, science.win_rate_basis) == (6, 4, "build")
    build.players = Counter({"a": 3, "b": 3})
    assert pick_sciences([build], [baseline()], PatchChanges(), CATALOG, names) == []


def test_build_comum_nao_entra_mesmo_ganhando_muito() -> None:
    names = {MALPHITE: "Malphite"}
    comum = BuildStats("16.23", MALPHITE, "TOP", (3068, 3075), 40, 30)  # rota e itens do dia a dia
    assert pick_sciences([comum], [baseline()], PatchChanges(), CATALOG, names) == []


def test_so_ciencias_de_verdade_sem_completar_a_lista() -> None:
    names = {MALPHITE: "Malphite"}
    comum = BuildStats("16.23", MALPHITE, "TOP", (3068, 3075), 40, 30)
    poucas = ap_mid(5, 5, core=(6653, 3157))
    builds = [ap_mid(12, 9), comum, poucas]

    [science] = pick_sciences(builds, [baseline()], PatchChanges(), CATALOG, names)

    assert science.items[:2] == [3089, 3157] and science.games == 12
    assert (science.source, science.win_rate_basis) == (None, "build")


def test_tier_pelo_win_pick_e_ban_rate() -> None:
    def science(games: int, wins: int, pick: float, ban: float) -> Science:
        return Science(MALPHITE, "MIDDLE", f"{wins}/{games}", [], None, "", "", games, wins, 0.0, pick, ban)

    ranked = assign_tiers([
        science(10, 5, 0.01, 0.0),   # ganha pouco
        science(40, 30, 0.08, 0.3),  # ganha muito, muito jogado e banido
        science(40, 30, 0.01, 0.0),  # ganha muito, pouco jogado
    ] + [science(20, 11, 0.02, 0.05) for _ in range(7)])

    assert [s.title for s in ranked[:2]] == ["30/40", "30/40"]
    assert ranked[0].pick_rate == 0.08 and ranked[0].tier == "S"
    assert ranked[-1].title == "5/10" and ranked[-1].tier == "D"
    assert [s.tier for s in ranked].count("S") == 1


def test_bans_da_partida() -> None:
    match = make_match("BR1_1", [])
    match["info"]["teams"] = [{"bans": [{"championId": MALPHITE}, {"championId": -1}]},
                              {"bans": [{"championId": JINX}]}]
    agg = Aggregator()
    bans = match_bans(match)
    assert bans == ("16.23", {MALPHITE, JINX})
    agg.add_bans(*bans)
    assert agg.ban_matches["16.23"] == 1 and agg.champions["16.23_54"].bans == 1


def test_buff_no_patch_sobe_a_ciencia() -> None:
    builds = [ap_mid(12, 9), ap_mid(12, 9, core=(6653, 3157))]
    names = {MALPHITE: "Malphite"}
    plain = pick_sciences(builds, [baseline()], PatchChanges(), CATALOG, names)
    buffed = pick_sciences(builds, [baseline()], PatchChanges(items={6653: 3}), CATALOG, names)

    assert buffed[0].items[0] == 6653
    assert buffed[0].score > plain[0].score


# ---------- Patch ----------

def test_diferenca_de_patch_detecta_buff_e_nerf() -> None:
    old = {"Malphite": {"key": "54", "stats": {"hp": 600}, "spells": [{"cooldown": [10, 9], "cost": [50, 50]}]}}
    new = {"Malphite": {"key": "54", "stats": {"hp": 620}, "spells": [{"cooldown": [9, 8], "cost": [50, 50]}]}}
    assert diff_champions(old, new) == {54: 2}  # mais vida + menos recarga

    old_items = {"3089": {"gold": {"total": 3600}, "stats": {"FlatMagicDamageMod": 140}}}
    new_items = {"3089": {"gold": {"total": 3800}, "stats": {"FlatMagicDamageMod": 140}}}
    assert diff_items(old_items, new_items) == {3089: -1}  # mais caro


# ---------- Limite da Riot ----------

def test_rate_limiter_espera_a_janela() -> None:
    now = [0.0]
    waits: list[float] = []

    async def sleep(s: float) -> None:
        waits.append(s)
        now[0] += s

    async def scenario() -> None:
        limiter = RateLimiter(((2, 1.0),), clock=lambda: now[0], sleep=sleep)
        for _ in range(3):
            await limiter.acquire()

    asyncio.run(scenario())
    assert len(waits) == 1 and 1.0 <= waits[0] < 1.1


def test_monochamp_pela_maestria() -> None:
    recent = int(NOW.timestamp() * 1000)
    assert is_monochamp([{"championId": 54, "championPoints": 500_000, "lastPlayTime": recent},
                         {"championId": 1, "championPoints": 100_000}], NOW)
    assert not is_monochamp([{"championId": 54, "championPoints": 500_000, "lastPlayTime": recent},
                             {"championId": 1, "championPoints": 300_000}], NOW)  # não é "mono"
    old = int((NOW - timedelta(days=60)).timestamp() * 1000)
    assert not is_monochamp([{"championId": 54, "championPoints": 500_000, "lastPlayTime": old}], NOW)


# ---------- A coleta inteira ----------

class FakeStatic(StaticData):
    def __init__(self) -> None:
        pass

    async def versions(self) -> list[str]:
        return ["16.23.1", "16.22.1"]

    async def items(self, version: str) -> dict[str, Any]:
        return ITEMS

    async def runes(self, version: str) -> list[dict[str, Any]]:
        return RUNES_JSON

    async def spells(self, version: str) -> dict[str, Any]:
        return SPELLS_JSON

    async def champions_full(self, version: str) -> dict[str, Any]:
        hp = 620 if version == "16.23.1" else 600
        return {"Malphite": {"key": "54", "id": "Malphite", "name": "Malphite", "stats": {"hp": hp}, "spells": []}}


def match_start(i: int) -> int:
    """BR1_0 começou 5 h antes de NOW, BR1_4 há 1 h (epoch s)."""
    return int(NOW.timestamp()) - (5 - i) * 3600


def riot_transport(
    key_ok: bool = True, empty_timeline: str | None = None, timeout_on: str | None = None,
) -> httpx.MockTransport:
    recent = int(NOW.timestamp() * 1000)

    def handler(request: httpx.Request) -> httpx.Response:
        path = request.url.path
        if timeout_on and timeout_on in path:
            raise httpx.ReadTimeout("", request=request)
        if "/velho/" in path:  # PUUID gerado por outra chave
            return httpx.Response(400)
        if not key_ok and "champion-mastery" in path:
            return httpx.Response(401)
        if "challengerleagues" in path:
            return httpx.Response(200, json={"entries": [{"puuid": "mono", "leaguePoints": 1000},
                                                         {"puuid": "varios", "leaguePoints": 900}]})
        if "grandmasterleagues" in path:
            return httpx.Response(200, json={"entries": []})
        if "champion-mastery" in path:
            if "/mono/" in path:
                return httpx.Response(200, json=[{"championId": MALPHITE, "championPoints": 600_000,
                                                  "lastPlayTime": recent},
                                                 {"championId": JINX, "championPoints": 20_000}])
            return httpx.Response(200, json=[{"championId": JINX, "championPoints": 300_000, "lastPlayTime": recent},
                                             {"championId": MALPHITE, "championPoints": 290_000}])
        if path.endswith("/ids"):
            assert request.url.params["queue"] == "420"
            since = int(request.url.params["startTime"])
            # 5 partidas, uma por hora até agora; a Riot manda da mais nova para a mais antiga
            return httpx.Response(200, json=[f"BR1_{i}" for i in reversed(range(5)) if match_start(i) >= since])
        if path.endswith("/timeline"):
            if empty_timeline and f"/{empty_timeline}/" in path:
                return httpx.Response(200, content=b"")  # a Riot às vezes manda 200 sem corpo
            return httpx.Response(200, json=make_timeline("mono", AP_PURCHASES, SKILLS))
        if "/lol/match/v5/matches/" in path:
            match_id = path.rsplit("/", 1)[1]
            return httpx.Response(200, json=make_match(match_id, [
                player("mono", MALPHITE, "MIDDLE", True, [3089, 3157, 6653]),
                player("outro", JINX, "BOTTOM", False, [3031], pid=2),
            ], start_ms=match_start(int(match_id.split("_")[1])) * 1000))
        return httpx.Response(404)

    return httpx.MockTransport(handler)


async def no_sleep(_: float) -> None:
    return None


def collect(
    store: InMemoryScienceStore, key_ok: bool = True, empty_timeline: str | None = None, timeout_on: str | None = None,
) -> Any:
    async def scenario() -> Any:
        async with httpx.AsyncClient(transport=riot_transport(key_ok, empty_timeline, timeout_on)) as http:
            riot = ScienceRiot(http, "RGAPI-teste", sleep=no_sleep)
            return await run(riot, store, FakeStatic(), NOW, 60, platforms={"br1": "americas"})

    return asyncio.run(scenario())


def test_coleta_encontra_o_monochamp_grava_e_publica() -> None:
    store = InMemoryScienceStore()
    # Dados de dias anteriores: a base do Malphite (top, tanque) e 4 partidas da build.
    store.champions["16.23_54"] = baseline()
    store.builds["seed"] = ap_mid(4, 3)

    report = collect(store)

    assert report.monochamps == 1 and store.monochamps["br1"][1] == [Monochamp("mono", MALPHITE)]
    assert (report.matches, report.samples) == (5, 5)
    assert store.cursor == NOW
    assert store.patches["16.23"].champions == {MALPHITE: 1}  # +20 de vida
    published = store.published
    assert published is not None and published["patch"] == "16.23"
    [build] = published["builds"]
    assert build["title"] == "Malphite AP no Mid"
    assert build["roleName"] == "Mid"
    assert [i["name"] for i in build["items"]] == ["Capuz da Morte", "Ampulheta de Zhonya", "Tormento de Liandry"]
    assert build["boots"]["name"] == "Sapatos do Feiticeiro"
    assert build["nextItems"] == []  # ninguém passou do 3º item
    assert build["skills"] == SKILLS and build["maxOrder"] == "Q > E > W"
    assert build["championIconUrl"].endswith("/img/champion/Malphite.png")
    assert build["id"] == f"{MALPHITE}_MIDDLE_3089_3157"
    assert build["keystone"]["name"] == "Cometa Arcano"
    # As 4 sementes antigas não têm feitiços nem itens iniciais.
    assert build["spells"]["games"] == 5 and build["spells"]["unusual"] is False
    [spells] = build["spells"]["options"]
    assert [s["name"] for s in spells["items"]] == ["Flash", "Teleporte"] and spells["wins"] == 5
    assert spells["items"][0]["iconUrl"].endswith("/cdn/16.23.1/img/spell/SummonerFlash.png")
    [starters] = build["starters"]["options"]  # as compras do teste cabem todas na janela da base
    assert {"name": "Poção de Vida", "count": 1}.items() <= starters["items"][-1].items()
    runes = build["runes"]
    assert runes["games"] == 5  # as 4 sementes antigas não tinham a página
    assert runes["primaryStyle"]["name"] == "Feitiçaria"
    assert [r["name"] for r in runes["primary"]] == ["Cometa Arcano", "Faixa de Fluxo de Mana", "Transcendência",
                                                     "Chamuscar"]
    assert [r["name"] for r in runes["secondary"]] == ["Entrega de Biscoitos", "Perspicácia Cósmica"]
    assert [r["name"] for r in runes["shards"]] == ["Força Adaptativa", "Força Adaptativa", "Escalamento de Vida"]
    assert runes["primary"][0]["iconUrl"].endswith("/cdn/img/perk-images/Styles/Sorcery/ArcaneComet/ArcaneComet.png")


def test_coleta_continua_de_onde_parou_sem_repetir() -> None:
    store = InMemoryScienceStore()
    store.progress["br1"] = dict.fromkeys(("mono", "varios"), match_start(2) + 1)  # já leu até a BR1_2

    first = collect(store)
    assert (first.matches, first.samples) == (2, 2)  # só BR1_3 e BR1_4
    assert store.progress["br1"]["mono"] == int(NOW.timestamp())
    assert set(store.seen["americas"]) == {"BR1_3", "BR1_4"}

    again = collect(store)
    assert (again.matches, again.samples) == (0, 0)


def test_resposta_vazia_da_riot_pula_a_partida_e_segue() -> None:
    store = InMemoryScienceStore()

    report = collect(store, empty_timeline="BR1_2")

    assert (report.matches, report.samples) == (5, 4)  # só a BR1_2 fica sem build
    assert len(report.errors) == 1 and "BR1_2" in report.errors[0]
    assert store.published is not None


def test_falha_de_rede_ganha_novas_tentativas() -> None:
    def ask(failures: int) -> tuple[Any, int]:
        left = [failures]

        def handler(request: httpx.Request) -> httpx.Response:
            if left[0]:
                left[0] -= 1
                raise httpx.ReadTimeout("", request=request)
            return httpx.Response(200, json=["BR1_1"])

        async def scenario() -> tuple[Any, int]:
            async with httpx.AsyncClient(transport=httpx.MockTransport(handler)) as http:
                riot = ScienceRiot(http, "RGAPI-teste", sleep=no_sleep)
                try:
                    return await riot.ranked_match_ids("americas", "eu", 0, 20), riot.calls
                except UpstreamError as e:
                    return e, riot.calls

        return asyncio.run(scenario())

    assert ask(failures=1) == (["BR1_1"], 2)
    error, calls = ask(failures=99)
    assert isinstance(error, UpstreamError) and "ReadTimeout" in str(error)
    assert calls == MAX_RETRIES + 1  # desiste: não fica preso num pedido


def test_jogador_que_falha_nao_derruba_a_coleta() -> None:
    store = InMemoryScienceStore()

    report = collect(store, timeout_on="/varios/ids")

    assert (report.matches, report.samples) == (5, 5)  # as do outro jogador
    assert len(report.errors) == 1
    assert store.published is not None
    assert set(store.progress["br1"]) == {"mono"}  # o que falhou é lido desde o começo na próxima


def test_sem_o_ranque_usa_os_monochamps_salvos() -> None:
    store = InMemoryScienceStore()
    antiga = (NOW - timedelta(days=30), [Monochamp("mono", MALPHITE)])  # já era hora de refazer
    store.monochamps["br1"] = antiga

    report = collect(store, timeout_on="/lol/league/")

    assert store.monochamps["br1"] == antiga
    assert report.samples == 5


def test_maestria_que_falha_deixa_a_lista_para_refazer() -> None:
    store = InMemoryScienceStore()
    report = collect(store, timeout_on="/by-puuid/varios/top")
    assert store.monochamps["br1"] == (None, [Monochamp("mono", MALPHITE)])
    assert report.samples == 5

    # Quem já estava na lista continua nela.
    store = InMemoryScienceStore()
    store.monochamps["br1"] = (NOW - timedelta(days=30), [Monochamp("varios", JINX)])
    collect(store, timeout_on="/by-puuid/varios/top")
    assert store.monochamps["br1"] == (None, [Monochamp("mono", MALPHITE), Monochamp("varios", JINX)])


def test_quem_esta_ha_mais_tempo_sem_ler_vem_primeiro() -> None:
    players = [Monochamp("lido", 1), Monochamp("nunca", 2), Monochamp("antigo", 3)]
    order = harvest_order(players, {"lido": 300, "antigo": 100})
    assert [m.puuid for m in order] == ["nunca", "antigo", "lido"]


def test_partida_ja_contada_nao_entra_de_novo_na_base() -> None:
    store = InMemoryScienceStore()
    store.seen["americas"] = {f"BR1_{i}": match_start(i) for i in range(5)}  # contadas por outro monochamp

    report = collect(store)

    assert (report.matches, report.samples) == (0, 0)


def test_le_tambem_o_desafiante_que_nao_e_monochamp() -> None:
    store = InMemoryScienceStore()
    report = collect(store)
    assert report.monochamps == 1
    assert set(store.progress["br1"]) == {"mono", "varios"}


def test_troca_de_chave_refaz_a_lista_de_monochamps() -> None:
    store = InMemoryScienceStore()
    store.monochamps["br1"] = (NOW, [Monochamp("velho", MALPHITE)])  # lista nova, mas de outra chave

    report = collect(store)

    assert store.monochamps["br1"][1] == [Monochamp("mono", MALPHITE)]
    assert report.samples == 5


def test_chave_recusada_para_mas_publica_o_que_tem() -> None:
    store = InMemoryScienceStore()
    store.champions["16.23_54"] = baseline()
    store.builds["seed"] = ap_mid(12, 9)

    report = collect(store, key_ok=False)

    assert report.key_rejected
    assert store.published is not None and len(store.published["builds"]) == 1


def test_agregador_soma_por_build() -> None:
    agg = Aggregator()
    match = make_match("BR1_1", [player("eu", MALPHITE, "MIDDLE", True, [])])
    sample = extract_build(match, make_timeline("eu", AP_PURCHASES, SKILLS), "eu", CATALOG)
    assert sample is not None
    agg.add_sample(sample)
    agg.add_sample(sample)

    [stats] = agg.builds.values()
    assert (stats.games, stats.wins, stats.thirds[6653], stats.boots[3020]) == (2, 2, 2, 2)
    assert stats.later == [Counter(), Counter(), Counter()]  # só 3 itens completos


def test_agregador_conta_do_quarto_ao_sexto_item() -> None:
    agg = Aggregator()
    match = make_match("BR1_1", [player("eu", MALPHITE, "MIDDLE", True, [])])
    compras = [*AP_PURCHASES, 3031, 3068, 3075]
    sample = extract_build(match, make_timeline("eu", compras, SKILLS), "eu", CATALOG)
    assert sample is not None and sample.items == (3089, 3157, 6653, 3031, 3068, 3075)
    agg.add_sample(sample)

    [stats] = agg.builds.values()
    assert stats.later == [Counter({3031: 1}), Counter({3068: 1}), Counter({3075: 1})]
    assert 3020 not in sample.items  # botas nunca entram na sequência


# ---------- Feitiços e itens iniciais ----------

def test_build_guarda_feiticos_e_itens_iniciais() -> None:
    match = make_match("BR1_1", [player("eu", MALPHITE, "MIDDLE", True, [])])
    sample = extract_build(match, make_timeline("eu", AP_PURCHASES, SKILLS), "eu", CATALOG)
    assert sample is not None
    assert sample.spells == "4-12"  # Teleporte + Flash = Flash + Teleporte

    agg = Aggregator()
    agg.add_sample(sample)
    agg.add_sample(replace(sample, win=False))
    [stats] = agg.builds.values()
    assert (stats.spells["4-12"], stats.spell_wins["4-12"]) == (2, 1)
    assert stats.starter_wins[sample.starters or ""] == 1


def test_itens_iniciais_sao_os_da_base() -> None:
    catalog = ItemCatalog.from_ddragon({
        **ITEMS, "1056": item("Anel de Doran", 400, ["SpellDamage"], depth=1),
        "3340": item("Amuleto", 0, ["Trinket"], depth=1),
    })
    base = [(10_000, 2003), (11_000, 1056), (12_000, 3340), (13_000, 2003)]
    assert starters_key([*base, (240_000, 1052)], catalog) == "1056-2003-2003"
    assert starters_key([(240_000, 1052)], catalog) is None


def test_item_inicial_vendido_na_base_nao_conta() -> None:
    timeline = make_timeline("eu", [1001, 2003], SKILLS)
    events = timeline["info"]["frames"][0]["events"]
    events.append({"type": "ITEM_SOLD", "participantId": 1, "itemId": 1001, "timestamp": 2500})
    events += [{"type": "ITEM_PURCHASED", "participantId": 1, "itemId": i, "timestamp": 900_000} for i in (3089, 3157)]
    match = make_match("BR1_1", [player("eu", MALPHITE, "MIDDLE", True, [])])
    sample = extract_build(match, timeline, "eu", CATALOG)
    assert sample is not None and sample.starters == "2003"


def test_feiticos_raros_na_rota_sao_marcados() -> None:
    build = ap_mid(12, 9)
    build.spells, build.spell_wins = Counter({"4-21": 9, "4-12": 3}), Counter({"4-21": 7, "4-12": 2})
    comum = BuildStats("16.23", MALPHITE, "MIDDLE", (3068, 3075), 200, 100, spells=Counter({"4-12": 200}))
    [s] = pick_sciences([build, comum], [baseline(mid=60)], PatchChanges(), CATALOG, {MALPHITE: "Malphite"})
    assert s.spells == Loadout(12, [("4-21", 9, 7), ("4-12", 3, 2)], unusual=True)
    assert s.starters is None  # a coleta ainda não juntou


def test_build_do_dia_a_dia_com_feiticos_raros_entra_se_for_forte() -> None:
    names = {MALPHITE: "Malphite"}
    comum = BuildStats("16.23", MALPHITE, "TOP", (3068, 3075), 900, 450, spells=Counter({"4-12": 900}))
    rara = BuildStats("16.23", MALPHITE, "TOP", (3075, 3068), 40, 30,
                      spells=Counter({"4-11": 40}), spell_wins=Counter({"4-11": 30}))
    [s] = pick_sciences([comum, rara], [baseline()], PatchChanges(), CATALOG, names)
    assert s.items == [3075, 3068] and s.spells is not None and s.spells.unusual
    rara.spell_wins = Counter({"4-11": 20})  # com esses feitiços, ganha só metade
    assert pick_sciences([comum, rara], [baseline()], PatchChanges(), CATALOG, names) == []


# ---------- Builds fortes fora do meta ----------

def test_forte_pede_amostra_e_folga() -> None:
    assert is_strong(20, 15) and is_strong(150, 87)
    assert not is_strong(10, 10)   # amostra pequena
    assert not is_strong(150, 78)  # 52%: pode ser sorte


def test_build_forte_em_rota_secundaria_entra() -> None:
    """Ex.: Sion na selva de tanque: os itens são os de sempre e a rota já passou dos 15%."""
    names = {MALPHITE: "Malphite"}
    base = baseline(top=78, mid=22)
    tanque = BuildStats("16.23", MALPHITE, "MIDDLE", (3068, 3075), 60, 40)
    [s] = pick_sciences([tanque], [base], PatchChanges(), CATALOG, names)
    assert s.title == "Malphite Tanque no Mid"
    tanque.wins = 31  # 52%: rota secundária comum
    assert pick_sciences([tanque], [base], PatchChanges(), CATALOG, names) == []


def tank_top(games: int) -> BuildStats:
    """O dia a dia do Malphite Top: é com isto que uma build de Top se compara."""
    return BuildStats("16.23", MALPHITE, "TOP", (3068, 3075), games, games // 2)


def test_build_forte_que_se_espalhou_continua_na_lista() -> None:
    names = {MALPHITE: "Malphite"}
    popular = BuildStats("16.23", MALPHITE, "TOP", (3089, 3157), 60, 42)
    comum = tank_top(240)  # os itens AP estão em 20% das partidas da rota
    assert len(pick_sciences([popular, comum], [baseline()], PatchChanges(), CATALOG, names)) == 1
    popular.wins = 31
    assert pick_sciences([popular, comum], [baseline()], PatchChanges(), CATALOG, names) == []


def test_o_que_se_faz_em_outra_rota_nao_conta() -> None:
    """Ex.: Varus Bot de Suserano não torna comum, nem dá vitórias, ao Varus Top de Suserano."""
    names = {MALPHITE: "Malphite"}
    base = ChampionStats("16.23", MALPHITE, 1000, 500, Counter({"MIDDLE": 600, "TOP": 400}))
    ap_no_mid = BuildStats("16.23", MALPHITE, "MIDDLE", (3089, 3157), 600, 400)
    ap_no_top = BuildStats("16.23", MALPHITE, "TOP", (3089, 3157), 30, 16)
    [s] = pick_sciences([ap_no_mid, ap_no_top, tank_top(370)], [base], PatchChanges(), CATALOG, names)
    # No Mid, AP é o padrão; no Top, é raro. E a taxa é só a das partidas do Top.
    assert (s.role, s.games, s.wins) == ("TOP", 30, 16)

    # O contrário também: raro no campeão inteiro, mas padrão na rota.
    base.roles = Counter({"MIDDLE": 200, "TOP": 800})
    ap_no_mid = replace(ap_no_mid, games=200, wins=100)
    assert pick_sciences([ap_no_mid, tank_top(800)], [base], PatchChanges(), CATALOG, names) == []


def test_mesma_ideia_em_ordens_diferentes_conta_junto() -> None:
    names = {MALPHITE: "Malphite"}
    ordens = [ap_mid(5, 4), ap_mid(4, 3, core=(3157, 3089)), ap_mid(4, 2, core=(6653, 3089))]
    ordens[1].thirds = Counter({3068: 4})
    [s] = pick_sciences(ordens, [baseline()], PatchChanges(), CATALOG, names)
    assert (s.games, s.wins, s.win_rate_basis) == (13, 9, "style")
    assert s.items == [3089, 3157, 6653]  # a sequência é a da ordem mais jogada

    perdendo = [ap_mid(5, 1), ap_mid(4, 1, core=(3157, 3089)), ap_mid(4, 2, core=(6653, 3089))]
    assert pick_sciences(perdendo, [baseline()], PatchChanges(), CATALOG, names) == []


def test_quando_nao_cabem_todas_a_forte_passa_na_frente_dos_especialistas() -> None:
    builds, bases = [], []
    for champion_id in range(1, MAX_SCIENCES + 1):  # lotação só com builds de especialistas
        b = replace(ap_mid(30, 12), champion_id=champion_id)
        b.players, b.player_wins = Counter({"mono": 30}), Counter({"mono": 12})
        builds.append(b)
        bases.append(replace(baseline(), champion_id=champion_id))
    # Moda nova: muita gente ganhando, ninguém ainda repetiu 4 vezes.
    builds.append(replace(ap_mid(25, 19), champion_id=999, players=Counter({f"p{i}": 1 for i in range(25)})))
    bases.append(replace(baseline(), champion_id=999))

    sciences = pick_sciences(builds, bases, PatchChanges(), CATALOG, {})
    assert len(sciences) == MAX_SCIENCES
    assert sciences[0].champion_id == 999


def test_cada_rota_tem_as_suas_vagas() -> None:
    """Ex.: Varus Top de Suserano não disputa vaga com as builds do Varus Bot."""
    base = ChampionStats("16.23", MALPHITE, 1000, 500, Counter({"TOP": 860, "MIDDLE": 70, "JUNGLE": 70}))
    outra_rota = [replace(ap_mid(100 + n, 50, core=core), role="JUNGLE")
                  for n, core in enumerate([(3089, 3157), (3068, 3075), (3031, 3075)])]
    sciences = pick_sciences([*outra_rota, ap_mid(63, 34)], [base], PatchChanges(), CATALOG, {})
    assert Counter(s.role for s in sciences) == {"JUNGLE": 3, "MIDDLE": 1}


def test_rota_cheia_nao_toma_as_vagas_das_outras() -> None:
    """Ex.: o Mid tem muito mais builds e mais partidas; a Camille Suporte aparece assim mesmo."""
    builds, bases = [], []
    for champion_id in range(1, MAX_SCIENCES + 51):
        builds.append(replace(ap_mid(60, 30), champion_id=champion_id))
        bases.append(replace(baseline(), champion_id=champion_id))
    for champion_id in range(1001, 1011):
        builds.append(replace(ap_mid(9, 4), champion_id=champion_id, role="UTILITY"))
        bases.append(ChampionStats("16.23", champion_id, 100, 50, Counter({"TOP": 92, "UTILITY": 8})))
    sciences = pick_sciences(builds, bases, PatchChanges(), CATALOG, {})
    # O que as outras rotas não usam volta para o Mid.
    assert Counter(s.role for s in sciences) == {"UTILITY": 10, "MIDDLE": MAX_SCIENCES - 10}


def test_na_mesma_rota_a_ideia_nova_vem_antes_da_variacao_e_da_repetida() -> None:
    catalog = ItemCatalog.from_ddragon({
        **ITEMS,
        "3742": item("Couraça do Defunto", 2900, ["Armor", "Health"]),
        "3143": item("Presságio de Randuin", 2700, ["Armor", "Health"]),
    })
    padrao = ChampionStats("16.23", 1, 1000, 500, Counter({"UTILITY": 1000}))
    comum = BuildStats("16.23", 1, "UTILITY", (3068, 3075), 900, 450)
    variacao = BuildStats("16.23", 1, "UTILITY", (3742, 3143), 90, 45)  # o tanque de sempre, com itens raros
    outro_estilo = BuildStats("16.23", 1, "UTILITY", (3089, 3157), 10, 5)
    com_vaga = pick_sciences([comum, variacao, outro_estilo], [padrao], PatchChanges(), catalog, {})
    assert {s.items[0] for s in com_vaga} == {3742, 3089}  # sobrando lugar, entram as duas

    lotacao, bases = [], [padrao]
    for champion_id in range(2, ROLE_SLOTS + 1):  # deslocados: uma ideia de cada, e a mesma em outra ordem
        lotacao += [replace(ap_mid(30, 15, core=core), champion_id=champion_id, role="UTILITY")
                    for core in [(3089, 3157), (3157, 3089)]]
        bases.append(ChampionStats("16.23", champion_id, 1000, 500, Counter({"TOP": 950, "UTILITY": 50})))
    # As outras rotas também estão cheias: não sobra vaga.
    for n, role in enumerate(["TOP", "JUNGLE", "MIDDLE", "BOTTOM"]):
        for champion_id in range(1000 * (n + 1), 1000 * (n + 1) + ROLE_SLOTS):
            lotacao.append(replace(ap_mid(40, 20), champion_id=champion_id, role=role))
            bases.append(ChampionStats("16.23", champion_id, 1000, 500, Counter({"UTILITY": 950, role: 50})))

    sciences = pick_sciences([comum, variacao, outro_estilo, *lotacao], bases, PatchChanges(), catalog, {})
    suporte = [s for s in sciences if s.role == "UTILITY"]
    assert len(sciences) == MAX_SCIENCES and len(suporte) == ROLE_SLOTS
    assert {s.champion_id for s in suporte} == set(range(1, ROLE_SLOTS + 1))  # um de cada antes de repetir
    [dele] = [s for s in suporte if s.champion_id == 1]
    assert dele.items[:2] == [3089, 3157]


def test_muita_gente_jogando_vale_mais_que_poucas_partidas_de_uma_pessoa() -> None:
    base = baseline()
    uma_pessoa = [replace(ap_mid(7, 2, core=core), players=Counter({"mono": 5}), player_wins=Counter({"mono": 2}))
                  for core in [(3157, 3089), (3157, 6653)]]
    moda = replace(ap_mid(63, 34), players=Counter({f"p{i}": 1 for i in range(63)}))
    sciences = pick_sciences([*uma_pessoa, moda], [base], PatchChanges(), CATALOG, {})
    assert (63, 34) in {(s.games, s.wins) for s in sciences}  # até 2 do mesmo estilo


def test_melhoria_do_ornn_nao_tira_o_item_da_lista() -> None:
    catalog = ItemCatalog.from_ddragon({
        **ITEMS,
        "3152": item("Cinturão-foguete", 2600, ["SpellDamage"], into=["7011"]),
        "7011": item("Cinturão do Ornn", 2600, ["SpellDamage"], depth=4, requiredAlly="Ornn"),
    })
    assert catalog.is_completed(3152)


# ---------- Runas ----------

def test_pagina_de_runas_vira_chave() -> None:
    from app.science.runes import page_key

    assert page_key(PERKS) == PAGE
    assert page_key({"styles": [{"style": 8200, "selections": [{"perk": 8229}]}]}) is None  # incompleta
    assert page_key(None) is None


def test_build_guarda_a_pagina_mais_usada() -> None:
    match = make_match("BR1_1", [player("eu", MALPHITE, "MIDDLE", True, [])])
    sample = extract_build(match, make_timeline("eu", AP_PURCHASES, SKILLS), "eu", CATALOG)
    assert sample is not None and sample.runes == PAGE

    agg = Aggregator()
    agg.add_sample(sample)
    agg.add_sample(sample)
    [stats] = agg.builds.values()
    assert stats.runes == Counter({PAGE: 2})


def test_catalogo_de_runas_monta_a_pagina() -> None:
    from app.science.runes import RuneCatalog

    page = RuneCatalog.from_ddragon(RUNES_JSON).page_json(PAGE, games=7)
    assert page is not None and page["games"] == 7
    assert page["secondaryStyle"]["name"] == "Inspiração"
    assert page["shards"][2]["iconUrl"].endswith("/statmods/statmodshealthplusicon.png")
    assert RuneCatalog.from_ddragon(RUNES_JSON).page_json("lixo", games=1) is None
    assert RuneCatalog.from_ddragon([]).get(9999).name == "9999"  # runa nova: não quebra


def test_trocar_so_um_item_da_build_principal_nao_e_ciencia() -> None:
    names = {MALPHITE: "Malphite"}
    # 3068 é item principal; 3157 é só uma adaptação à partida.
    adaptada = BuildStats("16.23", MALPHITE, "TOP", (3068, 3157), 40, 30)
    ap_top = BuildStats("16.23", MALPHITE, "TOP", (3089, 3157), 40, 30)
    comum = tank_top(400)
    assert pick_sciences([adaptada, comum], [baseline()], PatchChanges(), CATALOG, names) == []
    assert len(pick_sciences([ap_top, comum], [baseline()], PatchChanges(), CATALOG, names)) == 1


def test_base_zerada_pela_metade_nao_deixa_a_build_comum_parecer_rara() -> None:
    base = baseline()
    base.games = 2000  # só 100 partidas têm rota e itens registrados
    comum = BuildStats("16.23", MALPHITE, "TOP", (3068, 3075), 40, 30)
    assert pick_sciences([comum], [base], PatchChanges(), CATALOG, {MALPHITE: "Malphite"}) == []
    sem_base = ChampionStats("16.23", MALPHITE, 2000, 1000)
    assert pick_sciences([comum], [sem_base], PatchChanges(), CATALOG, {MALPHITE: "Malphite"}) == []


def test_item_que_evolui_conta_pela_compra() -> None:
    """O Manamune termina a partida como Muramana, mas a frequência é a das compras."""
    catalog = ItemCatalog.from_ddragon({
        **ITEMS,
        "3004": item("Manamune", 2900, ["Damage", "Mana"]),
        "3042": item("Muramana", 2900, ["Damage", "Mana"], specialRecipe=3004),
    })
    names = {MALPHITE: "Malphite"}
    build = BuildStats("16.23", MALPHITE, "TOP", (3004, 3089), 40, 30)
    assert pick_sciences([build], [baseline()], PatchChanges(), catalog, names) == []  # todo mundo compra
    assert len(pick_sciences([build, tank_top(400)], [baseline()], PatchChanges(), catalog, names)) == 1


def test_bloco_de_builds_guarda_e_soma() -> None:
    saved = BuildStats("16.23", MALPHITE, "MIDDLE", (3089, 3157), 4, 3, Counter({6653: 4}), Counter({3020: 4}),
                       Counter({SKILLS: 4}), Counter({8229: 4}), Counter({PAGE: 4}))
    saved.players, saved.player_wins = Counter({"abc": 4}), Counter({"abc": 3})
    saved.later = [Counter({3031: 3}), Counter({3068: 2}), Counter()]
    saved.spells, saved.spell_wins = Counter({"4-12": 3, "4-14": 1}), Counter({"4-12": 3, "4-14": 0})
    saved.starters, saved.starter_wins = Counter({"1056-2003-2003": 4}), Counter({"1056-2003-2003": 3})
    assert unpack("16.23", MALPHITE, pack([saved])) == [saved]
    antigo = zlib.compress(b'[["MIDDLE",3089,3157,4,3,{},{},{},{},{}]]')  # sem os jogadores
    assert unpack("16.23", MALPHITE, antigo)[0].players == Counter()
    sem_resto = zlib.compress(b'[["MIDDLE",3089,3157,4,3,{},{},{},{},{},{"abc":[4,3]}]]')  # sem o 4º ao 6º
    [build] = unpack("16.23", MALPHITE, sem_resto)
    assert build.players == Counter({"abc": 4}) and build.later == [Counter(), Counter(), Counter()]
    assert build.spells == Counter() and build.starters == Counter()  # antes de 2026-12-23

    outra = ap_mid(1, 0, core=(3157, 3089))
    merged = {b.core: b for b in merge_builds([saved], [ap_mid(2, 1), outra])}
    assert (merged[3089, 3157].games, merged[3089, 3157].wins) == (6, 4)
    assert merged[3157, 3089].games == 1


def test_coleta_conta_a_build_dos_outros_jogadores() -> None:
    class FakeRiot:
        async def ranked_match_ids(self, *_: Any) -> list[str]:
            return ["BR1_9"]

        async def match(self, *_: Any) -> dict[str, Any]:
            return make_match("BR1_9", [player("mono", MALPHITE, "MIDDLE", True, []),
                                        player("outro", JINX, "BOTTOM", False, [], pid=2)])

        async def timeline(self, *_: Any) -> dict[str, Any]:
            return make_timeline("outro", AP_PURCHASES, SKILLS)

    agg, report = Aggregator(), Report()
    progress = Progress(now=100, fallback=0, oldest=0)
    players = [Monochamp("mono", MALPHITE), Monochamp("outro", JINX)]  # os dois na mesma partida
    asyncio.run(_harvest(FakeRiot(), "americas", players, progress, agg, CATALOG, report, lambda: False))

    jinx = next(b for b in agg.builds.values() if b.champion_id == JINX)
    assert list(jinx.players.values()) == [1]
    assert jinx.core == (3089, 3157) and jinx.games == 1  # a partida repetida não conta duas vezes
    assert report.matches == 1
