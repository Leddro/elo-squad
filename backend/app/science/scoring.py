"""Quais builds viram Ciência, em que ordem, e o título de cada uma.

Ciência = build das partidas de elite que é INCOMUM (rota fora do padrão do
campeão, ou sem nenhum dos itens principais dele) e que alguém joga de verdade:
tem um especialista (repete a build) ou um mínimo de partidas. A taxa de
vitória, de preferência a dos especialistas, NÃO decide quem entra: só o tier.
"""

import math
from collections import Counter
from dataclasses import dataclass, field, replace

from app.science.aggregate import BuildStats, ChampionStats
from app.science.items import ItemCatalog
from app.science.patch_diff import PatchChanges

MIN_GAMES = 8                # partidas mínimas da build sem especialista
MIN_CHAMPION_GAMES = 30      # abaixo disso não dá para dizer o que é "comum" no campeão
OFF_ROLE_SHARE = 0.15        # rota em menos de 15% das partidas do campeão
OFF_BUILD_SHARE = 0.15       # item em menos de 15% das partidas do campeão
STAPLE_SHARE = 0.30          # item em 30% ou mais: é principal, e a build que o tem não é incomum
PATCH_WEIGHT = 0.01          # por ponto de buff/nerf
MAX_PATCH_BONUS = 0.05
MAX_PER_CHAMPION = 3
MAX_SCIENCES = 120

ROLE_NAMES = {"TOP": "Top", "JUNGLE": "Selva", "MIDDLE": "Mid", "BOTTOM": "Bot", "UTILITY": "Suporte"}
_ROLE_PHRASE = {"TOP": "no Top", "JUNGLE": "na Selva", "MIDDLE": "no Mid", "BOTTOM": "no Bot", "UTILITY": "de Suporte"}


MAX_OPTIONS = 3  # por posição depois do 3º item: a mais comprada e até 2 alternativas


@dataclass(frozen=True, slots=True)
class NextSlot:
    """O que a build compra numa posição depois dos 3 itens principais."""
    games: int                      # partidas que chegaram a essa posição
    options: list[tuple[int, int]]  # (item, partidas), do mais comprado ao menos


@dataclass(frozen=True, slots=True)
class Science:
    champion_id: int
    role: str
    title: str
    # Os itens principais (3, ou 2 se ninguém chegou ao 3º), em ordem e sem
    # botas: são eles que valem no bônus do squad.
    items: list[int]
    boots: int | None
    skills: str             # habilidade de cada nível, ex.: "QEWQQRQEQ..."
    max_order: str          # ex.: "Q > E > W"
    games: int
    wins: int
    score: float
    pick_rate: float = 0.0  # partidas do campeão nesta rota / partidas da base
    ban_rate: float = 0.0   # partidas em que o campeão foi banido / partidas com bans contados
    tier: str = "C"
    # Campos do contrato que o app lê (eram das Ciências curadas de vídeo, que
    # saíram): toda Ciência vem da coleta e a taxa é sempre a da build.
    source: str | None = None
    video_url: str | None = None
    win_rate_basis: str = "build"  # build | specialist
    keystone: int | None = None   # runa principal mais usada na build
    runes: str | None = None      # página de runas mais usada (runes.page_key)
    runes_games: int = 0          # partidas da build com essa página
    next_items: list[NextSlot] = field(default_factory=list)  # sugestão do 4º item em diante


# Tier: posição relativa entre as Ciências publicadas, pela nota que junta
# win rate (o que mais pesa), pick rate e ban rate do campeão.
TIER_WEIGHTS = (0.6, 0.25, 0.15)  # win, pick, ban
TIER_CUTS = (("S", 0.10), ("A", 0.30), ("B", 0.60), ("C", 0.85), ("D", 1.0))  # fatia acumulada


def _z_scores(values: list[float]) -> list[float]:
    mean = sum(values) / len(values)
    sd = math.sqrt(sum((v - mean) ** 2 for v in values) / len(values))
    return [(v - mean) / sd if sd else 0.0 for v in values]


def assign_tiers(sciences: list[Science]) -> list[Science]:
    """Dá o tier (S a D) e ORDENA: melhor tier primeiro. O win rate entra pelo
    limite de Wilson, para 3 de 3 não valer mais que 30 de 40."""
    if not sciences:
        return []
    win = _z_scores([wilson_lower_bound(s.wins, s.games) for s in sciences])
    pick = _z_scores([s.pick_rate for s in sciences])
    ban = _z_scores([s.ban_rate for s in sciences])
    w_win, w_pick, w_ban = TIER_WEIGHTS
    notes = [w_win * a + w_pick * b + w_ban * c for a, b, c in zip(win, pick, ban, strict=True)]
    order = sorted(range(len(sciences)), key=lambda i: notes[i], reverse=True)
    ranked: list[Science] = []
    for position, i in enumerate(order):
        share = (position + 1) / len(order)
        tier = next(name for name, cut in TIER_CUTS if share <= cut)
        ranked.append(replace(sciences[i], tier=tier))
    return ranked


def wilson_lower_bound(wins: int, games: int, z: float = 1.645) -> float:
    """Winrate "pessimista" (90%): 7 de 8 vale menos que 70 de 80."""
    if games == 0:
        return 0.0
    p = wins / games
    denominator = 1 + z * z / games
    centre = p + z * z / (2 * games)
    margin = z * math.sqrt(p * (1 - p) / games + z * z / (4 * games * games))
    return (centre - margin) / denominator


def max_order(skills: str) -> str:
    """Em que ordem Q, W e E chegam ao máximo (5 pontos). Ex.: "Q > E > W"."""
    counts: Counter[str] = Counter()
    order: list[str] = []
    for key in skills:
        if key == "R":
            continue
        counts[key] += 1
        if counts[key] == 5:
            order.append(key)
    rest = sorted((k for k in "QWE" if k not in order), key=lambda k: -counts[k])
    return " > ".join(order + rest)


def _patch_bonus(build: BuildStats, items: list[int], changes: PatchChanges) -> float:
    points = changes.champions.get(build.champion_id, 0) + sum(changes.items.get(i, 0) for i in items)
    return max(-MAX_PATCH_BONUS, min(MAX_PATCH_BONUS, points * PATCH_WEIGHT))


def _merge_by_build(builds: list[BuildStats]) -> list[BuildStats]:
    """Soma os patches (ex.: o atual e o anterior) de cada build."""
    merged: dict[tuple[int, str, tuple[int, int]], BuildStats] = {}
    for b in builds:
        key = (b.champion_id, b.role, b.core)
        if key not in merged:
            merged[key] = BuildStats(b.patch, b.champion_id, b.role, b.core)
        merged[key].merge(b)
    return list(merged.values())


def _merge_by_champion(champions: list[ChampionStats]) -> dict[int, ChampionStats]:
    merged: dict[int, ChampionStats] = {}
    for c in champions:
        merged.setdefault(c.champion_id, ChampionStats(c.patch, c.champion_id)).merge(c)
    return merged


def _off_build(core: tuple[int, int], champ: ChampionStats, catalog: ItemCatalog) -> bool:
    """Algum item raro no campeão e NENHUM dos principais: trocar só o 2º item da
    build principal é adaptação à partida, não Ciência."""
    if any(catalog.evolves(i) for i in core):
        # A base conta os itens do FIM da partida, quando o Manamune já virou
        # Muramana: não dá para saber a frequência.
        return False
    shares = [champ.items[i] / champ.sample for i in core]
    return min(shares) < OFF_BUILD_SHARE and max(shares) < STAPLE_SHARE


def pick_sciences(
    builds: list[BuildStats],
    champions: list[ChampionStats],
    changes: PatchChanges,
    catalog: ItemCatalog,
    champion_names: dict[int, str],
    ban_matches: int = 0,
) -> list[Science]:
    """Só entram builds incomuns que alguém joga de verdade.
    Devolve já com tier e ordenada pelo tier (ver assign_tiers)."""
    by_champion = _merge_by_champion(champions)
    # Cada partida da base tem 10 jogadores (menos os sem rota, raros).
    base_matches = max(sum(c.games for c in by_champion.values()) / 10, 1)
    candidates: list[tuple[tuple[int, int, float], Science]] = []
    for build in _merge_by_build(builds):
        champ = by_champion.get(build.champion_id)
        special_games, special_wins = build.specialists()
        if not special_games and build.games < MIN_GAMES:
            continue
        if champ is None or champ.sample < MIN_CHAMPION_GAMES:
            continue
        off_role = champ.roles[build.role] / champ.sample < OFF_ROLE_SHARE
        if not (off_role or _off_build(build.core, champ, catalog)):
            continue

        items = list(build.core)
        if build.thirds:
            items.append(build.thirds.most_common(1)[0][0])
        skills = _typical_skills(build.skills)
        games, wins = (special_games, special_wins) if special_games else (build.games, build.wins)
        science = Science(
            champion_id=build.champion_id,
            role=build.role,
            title=_title(champion_names.get(build.champion_id, "?"), catalog.archetype(items), build.role,
                         off_role, catalog, items),
            items=items,
            boots=build.boots.most_common(1)[0][0] if build.boots else None,
            skills=skills,
            max_order=max_order(skills),
            games=games,
            wins=wins,
            win_rate_basis="specialist" if special_games else "build",
            score=wilson_lower_bound(wins, games) + _patch_bonus(build, items, changes),
            pick_rate=champ.roles[build.role] / champ.sample * champ.games / base_matches,
            ban_rate=champ.bans / ban_matches if ban_matches else 0.0,
            keystone=build.keystones.most_common(1)[0][0] if build.keystones else None,
            runes=page[0] if (page := _top(build.runes)) else None,
            runes_games=page[1] if page else 0,
            next_items=_next_items(build, items) if len(items) == 3 else [],
        )
        candidates.append(((special_games, build.games, science.score), science))

    # Se não couberem todas, ficam as mais jogadas (especialistas primeiro).
    candidates.sort(key=lambda c: c[0], reverse=True)
    picked: list[Science] = []
    per_champion: Counter[int] = Counter()
    titles: set[str] = set()
    for _, science in candidates:
        if per_champion[science.champion_id] >= MAX_PER_CHAMPION:
            continue
        base = science.title
        for item_id in science.items:  # mesmo título no mesmo campeão: diferencia por um dos itens
            if science.title not in titles:
                break
            it = catalog.get(item_id)
            science = _with_title(science, f"{base} · {it.name if it else item_id}")
        titles.add(science.title)
        per_champion[science.champion_id] += 1
        picked.append(science)
        if len(picked) == MAX_SCIENCES:
            break
    return assign_tiers(picked)


def _next_items(build: BuildStats, core: list[int]) -> list[NextSlot]:
    """A sugestão do 4º item em diante: em cada posição, os mais comprados que
    ainda não estão na sequência."""
    chosen = set(core)
    slots: list[NextSlot] = []
    for counter in build.later:
        options = [(i, n) for i, n in counter.most_common() if i not in chosen][:MAX_OPTIONS]
        if not options:
            break
        chosen.add(options[0][0])
        slots.append(NextSlot(sum(counter.values()), options))
    return slots


def _top(counter: Counter[str]) -> tuple[str, int] | None:
    return counter.most_common(1)[0] if counter else None


def _typical_skills(skills: Counter[str]) -> str:
    """A ordem mais comum entre as que vão mais longe (partidas mais longas)."""
    if not skills:
        return ""
    longest = max(len(s) for s in skills)
    pool = Counter({s: c for s, c in skills.items() if len(s) >= min(longest, 15)})
    return pool.most_common(1)[0][0]


def _title(
    champion: str, archetype: str | None, role: str, off_role: bool, catalog: ItemCatalog, items: list[int],
) -> str:
    """Ex.: "Malphite AP no Mid", "Jinx Letalidade", "Sona de Mandamento Imperial"."""
    title = f"{champion} {archetype}" if archetype else champion
    if off_role:
        return f"{title} {_ROLE_PHRASE[role]}"
    if archetype:
        return title
    first = catalog.get(items[0])
    return f"{champion} de {first.name}" if first else champion


def _with_title(s: Science, title: str) -> Science:
    return replace(s, title=title)
