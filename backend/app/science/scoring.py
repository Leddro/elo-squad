"""Quais builds viram Ciência, em que ordem, e o título de cada uma.

Ciência = build das partidas de elite que é INCOMUM (rota fora do padrão do
campeão, ou sem nenhum dos itens principais dele NAQUELA rota) e que alguém joga
de verdade:
tem um especialista (repete a build) ou um mínimo de partidas. O especialista só
ajuda a entrar: a taxa de vitória e o tier saem de TODAS as partidas da build.

Quem está GANHANDO MUITO (`is_strong`) tem dois direitos a mais:
  - entra mesmo já um pouco popular (rota secundária ou item em até 30% das
    partidas) ou só pelos feitiços raros: build forte se espalha, e sumir da
    lista por isso esconderia a mecânica do momento;
  - vai na frente quando não cabem todas.
Cada rota tem as suas vagas (`_choose`), e uma ideia nova passa na frente de uma
variação do que o campeão já faz ali: quem abre a lista de Suporte quer ver a
Camille, não a terceira ordem de itens da Janna.
E a mesma ideia com os itens em ordens diferentes conta junto (`_style_pools`):
Pistola > Rabadon e Rabadon > Pistola são o mesmo AP.
"""

import logging
import math
from collections import Counter
from dataclasses import dataclass, field, replace

from app.science.aggregate import BuildStats, ChampionStats
from app.science.items import ItemCatalog
from app.science.patch_diff import PatchChanges

logger = logging.getLogger(__name__)

MIN_GAMES = 8                # partidas mínimas da build sem especialista
MIN_CHAMPION_GAMES = 30      # abaixo disso não dá para dizer o que é "comum" no campeão
OFF_ROLE_SHARE = 0.15        # rota em menos de 15% das partidas do campeão
OFF_BUILD_SHARE = 0.15       # item em menos de 15% das partidas do campeão na rota
STAPLE_SHARE = 0.30          # item em 30% ou mais: é principal, e a build que o tem não é incomum
SECOND_ROLE_SHARE = 0.30     # rota secundária: a build forte ainda conta como fora do padrão
STRONG_MIN_GAMES = 20        # "forte" pede amostra: 20+ partidas...
STRONG_WIN_RATE = 0.50       # ...e o winrate pessimista (Wilson) acima disso
MIN_STYLE_GAMES = 12         # partidas somadas do mesmo estilo em ordens de compra diferentes
MIN_LEADER_GAMES = 3         # a ordem que representa o estilo se repete pelo menos isso
RARE_SPELLS_SHARE = 0.10     # feitiços em menos de 10% das partidas do campeão na rota
RARE_STARTER_SHARE = 0.10
MIN_LOADOUT_GAMES = 30       # partidas com feitiços/iniciais para dizer o que é raro
PATCH_WEIGHT = 0.01          # por ponto de buff/nerf
MAX_PATCH_BONUS = 0.05
MAX_PER_ROLE = 3             # por campeão em cada rota: as do Varus Bot não tomam a vaga das do Top
MAX_PER_STYLE = 2            # do mesmo campeão, rota e estilo (ordens trocadas não tomam a vaga de outra ideia)
MAX_SCIENCES = 500
ROLE_SLOTS = 100             # vagas de cada rota; o que uma não usa sobra para as outras

ROLE_NAMES = {"TOP": "Top", "JUNGLE": "Selva", "MIDDLE": "Mid", "BOTTOM": "Bot", "UTILITY": "Suporte"}
_ROLE_PHRASE = {"TOP": "no Top", "JUNGLE": "na Selva", "MIDDLE": "no Mid", "BOTTOM": "no Bot", "UTILITY": "de Suporte"}


MAX_OPTIONS = 3  # por posição depois do 3º item: a mais comprada e até 2 alternativas


@dataclass(frozen=True, slots=True)
class NextSlot:
    """O que a build compra numa posição depois dos 3 itens principais."""
    games: int                      # partidas que chegaram a essa posição
    options: list[tuple[int, int]]  # (item, partidas), do mais comprado ao menos


@dataclass(frozen=True, slots=True)
class Loadout:
    """Os feitiços ou os itens iniciais da build: a escolha mais usada e as alternativas."""
    games: int                           # partidas com essa informação
    options: list[tuple[str, int, int]]  # (chave, partidas, vitórias), da mais usada à menos
    unusual: bool                        # a mais usada é rara no campeão nesta rota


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
    win_rate_basis: str = "build"  # build | style (várias ordens somadas)
    keystone: int | None = None   # runa principal mais usada na build
    runes: str | None = None      # página de runas mais usada (runes.page_key)
    runes_games: int = 0          # partidas da build com essa página
    next_items: list[NextSlot] = field(default_factory=list)  # sugestão do 4º item em diante
    spells: Loadout | None = None    # None enquanto a coleta não juntou
    starters: Loadout | None = None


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


def is_strong(games: int, wins: int) -> bool:
    """Ganha mais do que perde com folga para não ser sorte: ~70% em 20 partidas,
    ~57% em 150."""
    return games >= STRONG_MIN_GAMES and wilson_lower_bound(wins, games) >= STRONG_WIN_RATE


@dataclass(slots=True)
class RoleBase:
    """O que é comum no campeão NESTA rota, somando todas as builds dele nela. Cada
    rota tem a sua base: o Varus Bot não diz o que é comum no Varus Top."""
    games: int = 0
    items: Counter[int] = field(default_factory=Counter)  # partidas em que o item foi comprado
    spells: Counter[str] = field(default_factory=Counter)
    starters: Counter[str] = field(default_factory=Counter)
    styles: Counter[str | None] = field(default_factory=Counter)  # partidas de cada estilo (AP, Tanque...)

    @property
    def main_style(self) -> str | None:
        return self.styles.most_common(1)[0][0] if self.styles else None


def _role_bases(builds: list[BuildStats], catalog: ItemCatalog) -> dict[tuple[int, str], RoleBase]:
    bases: dict[tuple[int, str], RoleBase] = {}
    for b in builds:
        base = bases.setdefault((b.champion_id, b.role), RoleBase())
        base.games += b.games
        for item_id in b.core:
            base.items[item_id] += b.games
        for counter in (b.thirds, *b.later):
            base.items.update(counter)
        base.spells.update(b.spells)
        base.starters.update(b.starters)
        base.styles[catalog.archetype(list(b.core))] += b.games
    return bases


def _uncommon(build: BuildStats, champ: ChampionStats, base: RoleBase, strong: bool) -> bool:
    """A build foge do padrão do campeão? Para a forte, o corte é mais largo."""
    role_share = champ.roles[build.role] / champ.sample
    if role_share < (SECOND_ROLE_SHARE if strong else OFF_ROLE_SHARE):
        return True
    if base.games < MIN_CHAMPION_GAMES:
        return False  # poucas partidas na rota para dizer o que é comum nela
    # Algum item raro e NENHUM dos principais: trocar só o 2º item da build
    # principal é adaptação à partida, não Ciência.
    shares = [base.items[i] / base.games for i in build.core]
    return max(shares) < STAPLE_SHARE and (strong or min(shares) < OFF_BUILD_SHARE)


def _style_pools(rejected: list[BuildStats], catalog: ItemCatalog) -> list[BuildStats]:
    """Builds incomuns com poucas partidas cada uma, somadas por campeão, rota e
    estilo (AP, Tanque...). Quem representa é a ordem mais jogada: os itens são
    os dela; partidas, runas, feitiços e o resto, do estilo inteiro. Só entra
    se o estilo ganha pelo menos metade das partidas."""
    groups: dict[tuple[int, str, str], list[BuildStats]] = {}
    for b in rejected:
        if style := catalog.archetype(list(b.core)):
            groups.setdefault((b.champion_id, b.role, style), []).append(b)
    pools: list[BuildStats] = []
    for group in groups.values():
        leader = max(group, key=lambda b: (b.games, b.wins, b.core))
        if len(group) < 2 or leader.games < MIN_LEADER_GAMES:
            continue
        pool = BuildStats(leader.patch, leader.champion_id, leader.role, leader.core)
        for b in group:
            pool.merge(b)
        # A sequência de itens é a de quem comprou nessa ordem.
        pool.thirds, pool.later = leader.thirds, leader.later
        if pool.games >= MIN_STYLE_GAMES and pool.wins * 2 >= pool.games:
            pools.append(pool)
    return pools


def _loadout(games: Counter[str], wins: Counter[str], base: Counter[str], rare: float) -> Loadout | None:
    if not games:
        return None
    options = [(key, n, wins[key]) for key, n in games.most_common(MAX_OPTIONS)]
    total = sum(base.values())
    return Loadout(sum(games.values()), options,
                   total >= MIN_LOADOUT_GAMES and base[options[0][0]] / total < rare)


@dataclass(frozen=True, slots=True)
class Candidate:
    """Uma build que passou na regra e disputa vaga na lista."""
    science: Science
    style: str | None
    strong: bool
    new_idea: bool  # campeão fora da rota dele, ou estilo que não é o padrão dele ali
    weight: int     # partidas, com as de especialistas valendo por duas

    @property
    def role(self) -> tuple[int, str]:
        return self.science.champion_id, self.science.role


def _choose(candidates: list[Candidate], catalog: ItemCatalog) -> list[Science]:
    """Quem fica com as vagas. Em cada rota: as fortes; depois as ideias novas, uma
    vez cada antes de repetir campeão e estilo; por último, as variações do padrão.
    Empate: as mais jogadas. A partida de um especialista vale por duas: mostra que
    alguém insiste na ideia, sem deixar 7 partidas de uma pessoa passarem na frente
    de 60 de muita gente."""
    by_weight = sorted(candidates, key=lambda c: (c.strong, c.weight, c.science.score), reverse=True)
    seen: set[tuple[int, str, str | None]] = set()
    ranked: list[tuple[tuple[bool, bool, bool], Candidate]] = []
    for c in by_weight:
        idea = (*c.role, c.style)
        ranked.append(((c.strong, c.new_idea, idea not in seen), c))
        seen.add(idea)
    ranked.sort(key=lambda r: r[0], reverse=True)  # estável: mantém a ordem por partidas
    queue = [c for _, c in ranked]

    picked: list[Science] = []
    used: Counter[str] = Counter()
    per_role: Counter[tuple[int, str]] = Counter()
    per_style: Counter[tuple[int, str, str | None]] = Counter()
    titles: set[str] = set()
    for slots in (ROLE_SLOTS, MAX_SCIENCES):  # a segunda volta reparte as vagas que sobraram
        waiting: list[Candidate] = []
        for c in queue:
            idea = (*c.role, c.style)
            if per_role[c.role] >= MAX_PER_ROLE or per_style[idea] >= MAX_PER_STYLE:
                continue
            if used[c.science.role] >= slots or len(picked) == MAX_SCIENCES:
                waiting.append(c)
                continue
            science = _unique_title(c.science, titles, catalog)
            titles.add(science.title)
            used[science.role] += 1
            per_role[c.role] += 1
            per_style[idea] += 1
            picked.append(science)
        queue = waiting
    return picked


def _unique_title(science: Science, titles: set[str], catalog: ItemCatalog) -> Science:
    """Mesmo título no mesmo campeão: diferencia por um dos itens."""
    base_title = science.title
    for item_id in science.items:
        if science.title not in titles:
            break
        it = catalog.get(item_id)
        science = replace(science, title=f"{base_title} · {it.name if it else item_id}")
    return science


def _log_roles(
    merged: list[BuildStats], champions: dict[int, ChampionStats], candidates: list[Candidate], picked: list[Science],
) -> None:
    """Uma linha por rota: é onde se vê se alguma está ficando para trás, e por quê
    (partidas sem 2 itens completos não têm build, e isso pesa no Suporte)."""
    for role, name in ROLE_NAMES.items():
        games = sum(c.roles[role] for c in champions.values())
        with_build = sum(b.games for b in merged if b.role == role)
        mine = [s for s in picked if s.role == role]
        logger.info(
            "%s: %d partidas, %d com build; %d builds passaram na regra (%d ideias novas), "
            "%d publicadas de %d campeões",
            name, games, with_build, sum(c.science.role == role for c in candidates),
            sum(c.science.role == role and c.new_idea for c in candidates),
            len(mine), len({s.champion_id for s in mine}),
        )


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
    merged = _merge_by_build(builds)
    bases = _role_bases(merged, catalog)

    accepted: list[tuple[BuildStats, bool]] = []  # (build, é a soma de um estilo)
    few_games: list[BuildStats] = []
    for build in merged:
        champ = by_champion.get(build.champion_id)
        if champ is None or champ.sample < MIN_CHAMPION_GAMES:
            continue
        base = bases[build.champion_id, build.role]
        if not _uncommon(build, champ, base, is_strong(build.games, build.wins)):
            spells = _loadout(build.spells, build.spell_wins, base.spells, RARE_SPELLS_SHARE)
            # Itens do dia a dia com feitiços raros: outra ideia de jogo, se for forte.
            # A força é a das partidas COM os feitiços, não a da build toda.
            if not (spells and spells.unusual and is_strong(*spells.options[0][1:])):
                continue
        if build.games >= MIN_GAMES or build.specialists()[0]:
            accepted.append((build, False))
        else:
            few_games.append(build)
    covered = {(b.champion_id, b.role, catalog.archetype(list(b.core))) for b, _ in accepted}
    accepted += [
        (pool, True) for pool in _style_pools(few_games, catalog)
        if (pool.champion_id, pool.role, catalog.archetype(list(pool.core))) not in covered
    ]

    candidates: list[Candidate] = []
    for build, is_style in accepted:
        champ = by_champion[build.champion_id]
        role_share = champ.roles[build.role] / champ.sample
        items = list(build.core)
        if build.thirds:
            items.append(build.thirds.most_common(1)[0][0])
        skills = _typical_skills(build.skills)
        base = bases[build.champion_id, build.role]
        science = Science(
            champion_id=build.champion_id,
            role=build.role,
            title=_title(champion_names.get(build.champion_id, "?"), catalog.archetype(items), build.role,
                         role_share < SECOND_ROLE_SHARE, catalog, items),
            items=items,
            boots=build.boots.most_common(1)[0][0] if build.boots else None,
            skills=skills,
            max_order=max_order(skills),
            games=build.games,
            wins=build.wins,
            win_rate_basis="style" if is_style else "build",
            score=wilson_lower_bound(build.wins, build.games) + _patch_bonus(build, items, changes),
            pick_rate=role_share * champ.games / base_matches,
            ban_rate=champ.bans / ban_matches if ban_matches else 0.0,
            keystone=build.keystones.most_common(1)[0][0] if build.keystones else None,
            runes=page[0] if (page := _top(build.runes)) else None,
            runes_games=page[1] if page else 0,
            next_items=_next_items(build, items) if len(items) == 3 else [],
            spells=_loadout(build.spells, build.spell_wins, base.spells, RARE_SPELLS_SHARE),
            starters=_loadout(build.starters, build.starter_wins, base.starters, RARE_STARTER_SHARE),
        )
        style = catalog.archetype(list(build.core))
        candidates.append(Candidate(
            science, style,
            strong=is_strong(build.games, build.wins),
            new_idea=role_share < SECOND_ROLE_SHARE or (style is not None and style != base.main_style),
            weight=build.games + build.specialists()[0],
        ))

    picked = _choose(candidates, catalog)
    logger.info(
        "Ciências: %d builds passaram na regra (%d fortes, %d estilos somados), %d publicadas",
        len(candidates), sum(c.strong for c in candidates), sum(s for _, s in accepted), len(picked),
    )
    _log_roles(merged, by_champion, candidates, picked)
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
