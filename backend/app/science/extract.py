"""Uma partida (match-v5 + timeline) → a build de UM jogador, e a base de comparação."""

import hashlib
from dataclasses import dataclass
from typing import Any

from app.science.items import ItemCatalog
from app.science.runes import page_key

RANKED_SOLO = 420
MIN_DURATION_S = 15 * 60  # partidas curtas (remake, rendição cedo) não dizem nada da build
ROLES = ("TOP", "JUNGLE", "MIDDLE", "BOTTOM", "UTILITY")
SKILL_KEYS = "QWER"
MAX_LEVEL = 18
# Compras até aqui são os itens iniciais (ninguém volta à base antes disso).
STARTER_WINDOW_MS = 75_000


@dataclass(frozen=True, slots=True)
class BuildSample:
    match_id: str
    patch: str               # "16.23"
    champion_id: int
    role: str                # um de ROLES
    win: bool
    items: tuple[int, ...]   # itens completos, na ordem da 1ª compra
    boots: int | None        # botas de 2º nível
    skills: str              # ordem das habilidades, ex.: "QEWQQRQEQEREEWWRWW"
    keystone: int | None
    runes: str | None = None  # página inteira (ver runes.page_key)
    player: str = ""          # quem jogou (ver player_key)
    spells: str | None = None    # feitiços de invocador, ex.: "4-12" (ver spells_key)
    starters: str | None = None  # itens iniciais, ex.: "1055-2003" (ver starters_key)


@dataclass(frozen=True, slots=True)
class ChampionGame:
    """Base de comparação: como QUALQUER jogador da partida jogou o campeão."""
    patch: str
    champion_id: int
    role: str
    win: bool
    final_items: frozenset[int]


def player_key(puuid: str) -> str:
    """Identificador curto: só para saber se é a mesma pessoa."""
    return hashlib.sha1(puuid.encode()).hexdigest()[:8]


def spells_key(player: dict[str, Any]) -> str | None:
    """Os dois feitiços em ordem de id: Flash no D ou no F é a mesma escolha."""
    ids = sorted(player.get(f"summoner{k}Id") or 0 for k in (1, 2))
    return f"{ids[0]}-{ids[1]}" if ids[0] > 0 else None


def starters_key(purchases: list[tuple[int, int]], catalog: ItemCatalog) -> str | None:
    """Itens comprados na base antes da primeira onda, do mais caro ao mais barato
    (a poção repetida aparece duas vezes). Os amuletos ficam de fora: são de graça."""
    bought = [it for t, i in purchases
              if t <= STARTER_WINDOW_MS and (it := catalog.get(i)) and "Trinket" not in it.tags]
    bought.sort(key=lambda it: (-it.gold, it.id))
    return "-".join(str(it.id) for it in bought) or None


def patch_of(game_version: str) -> str:
    """"16.23.840.6595" → "16.23"."""
    return ".".join(game_version.split(".")[:2])


def _usable(info: dict[str, Any]) -> bool:
    return info.get("queueId") == RANKED_SOLO and info.get("gameDuration", 0) >= MIN_DURATION_S


def extract_build(
    match: dict[str, Any], timeline: dict[str, Any], puuid: str, catalog: ItemCatalog,
) -> BuildSample | None:
    """None quando a partida não serve (fila errada, curta, sem rota, menos de 2 itens)."""
    info = match["info"]
    if not _usable(info):
        return None
    player = next((p for p in info["participants"] if p["puuid"] == puuid), None)
    if player is None or player.get("gameEndedInEarlySurrender") or player.get("teamPosition") not in ROLES:
        return None

    pid = next(
        (p["participantId"] for p in timeline["info"]["participants"] if p["puuid"] == puuid),
        player.get("participantId"),
    )
    events = sorted(
        (e for frame in timeline["info"]["frames"] for e in frame["events"] if e.get("participantId") == pid),
        key=lambda e: e["timestamp"],
    )

    purchases: list[tuple[int, int]] = []  # (momento, item)
    skills: list[str] = []
    for e in events:
        kind = e["type"]
        if kind == "ITEM_PURCHASED":
            purchases.append((e["timestamp"], e["itemId"]))
        elif kind == "ITEM_UNDO":
            # Desfez a compra: some a última compra desse item.
            before = e.get("beforeId")
            for i in range(len(purchases) - 1, -1, -1):
                if purchases[i][1] == before:
                    del purchases[i]
                    break
        elif kind == "ITEM_SOLD" and e["timestamp"] <= STARTER_WINDOW_MS:
            # Trocou o item inicial ainda na base.
            sold = next((i for i in range(len(purchases) - 1, -1, -1) if purchases[i][1] == e["itemId"]), None)
            if sold is not None:
                del purchases[sold]
        elif kind == "SKILL_LEVEL_UP" and e.get("levelUpType") == "NORMAL" and 1 <= e.get("skillSlot", 0) <= 4:
            skills.append(SKILL_KEYS[e["skillSlot"] - 1])

    items: list[int] = []
    boots: int | None = None
    for _, item_id in purchases:
        if catalog.is_completed(item_id):
            if item_id not in items:
                items.append(item_id)
        elif boots is None and (tier2 := catalog.boots_tier2(item_id)) is not None:
            boots = tier2
    if len(items) < 2:
        return None

    styles = player.get("perks", {}).get("styles", [])
    keystone = styles[0]["selections"][0]["perk"] if styles and styles[0].get("selections") else None
    return BuildSample(
        match_id=match["metadata"]["matchId"],
        patch=patch_of(info["gameVersion"]),
        champion_id=player["championId"],
        role=player["teamPosition"],
        win=bool(player["win"]),
        items=tuple(items),
        boots=boots,
        skills="".join(skills[:MAX_LEVEL]),
        keystone=keystone,
        runes=page_key(player.get("perks")),
        player=player_key(puuid),
        spells=spells_key(player),
        starters=starters_key(purchases, catalog),
    )


def match_bans(match: dict[str, Any]) -> tuple[str, set[int]] | None:
    """Patch e campeões banidos na partida (-1 = ninguém banido naquela vez)."""
    info = match["info"]
    if not _usable(info):
        return None
    banned = {b["championId"] for t in info.get("teams", []) for b in t.get("bans", []) if b.get("championId", -1) > 0}
    return patch_of(info["gameVersion"]), banned


def champion_games(match: dict[str, Any], catalog: ItemCatalog) -> list[ChampionGame]:
    """Os 10 jogadores da partida (não precisa da linha do tempo): rota e itens finais."""
    info = match["info"]
    if not _usable(info):
        return []
    patch = patch_of(info["gameVersion"])
    return [
        ChampionGame(
            patch=patch, champion_id=p["championId"], role=p["teamPosition"], win=bool(p["win"]),
            final_items=frozenset(i for k in range(6) if catalog.is_completed(i := p.get(f"item{k}", 0))),
        )
        for p in info["participants"]
        if p.get("teamPosition") in ROLES and not p.get("gameEndedInEarlySurrender")
    ]
