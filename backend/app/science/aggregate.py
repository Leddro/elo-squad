"""Contadores das builds e dos campeões (o que vai para o Firestore).

A coleta soma tudo em memória (Aggregator) e grava só no fim: as builds num bloco
por campeão (packing.py) e os campeões por incremento. Assim nenhuma partida bruta é
guardada, e as escritas ficam na cota gratuita do Firestore.
"""

from collections import Counter
from dataclasses import dataclass, field

from app.science.extract import BuildSample, ChampionGame


# Quem jogou a MESMA build tantas vezes (nos patches lidos) é especialista nela.
SPECIALIST_GAMES = 4
# Itens contados depois do 3º: o 4º, o 5º e o 6º (a sugestão do resto da build).
LATER_SLOTS = 3


def build_key(patch: str, champion_id: int, role: str, core: tuple[int, int]) -> str:
    """Uma "build" = campeão + rota + os 2 primeiros itens completos, por patch."""
    return f"{patch}_{champion_id}_{role}_{core[0]}_{core[1]}"


def champion_key(patch: str, champion_id: int) -> str:
    return f"{patch}_{champion_id}"


@dataclass(slots=True)
class BuildStats:
    patch: str
    champion_id: int
    role: str
    core: tuple[int, int]
    games: int = 0
    wins: int = 0
    thirds: Counter[int] = field(default_factory=Counter)    # 3º item completo
    boots: Counter[int] = field(default_factory=Counter)
    skills: Counter[str] = field(default_factory=Counter)    # ordem das habilidades
    keystones: Counter[int] = field(default_factory=Counter)
    runes: Counter[str] = field(default_factory=Counter)      # página de runas inteira
    players: Counter[str] = field(default_factory=Counter)      # partidas de cada jogador
    player_wins: Counter[str] = field(default_factory=Counter)  # vitórias de cada jogador
    # 4º, 5º e 6º item completo (um Counter por posição).
    later: list[Counter[int]] = field(default_factory=lambda: [Counter() for _ in range(LATER_SLOTS)])
    # Feitiços e itens iniciais: partidas e vitórias de cada escolha. Vazios nas
    # partidas lidas antes de 2026-12-23.
    spells: Counter[str] = field(default_factory=Counter)
    spell_wins: Counter[str] = field(default_factory=Counter)
    starters: Counter[str] = field(default_factory=Counter)
    starter_wins: Counter[str] = field(default_factory=Counter)

    @property
    def key(self) -> str:
        return build_key(self.patch, self.champion_id, self.role, self.core)

    def merge(self, other: "BuildStats") -> None:
        self.games += other.games
        self.wins += other.wins
        self.thirds.update(other.thirds)
        self.boots.update(other.boots)
        self.skills.update(other.skills)
        self.keystones.update(other.keystones)
        self.runes.update(other.runes)
        self.players.update(other.players)
        self.player_wins.update(other.player_wins)
        for mine, theirs in zip(self.later, other.later, strict=True):
            mine.update(theirs)
        self.spells.update(other.spells)
        self.spell_wins.update(other.spell_wins)
        self.starters.update(other.starters)
        self.starter_wins.update(other.starter_wins)

    def specialists(self) -> tuple[int, int]:
        """(partidas, vitórias) somando só quem é especialista nesta build."""
        who = [p for p, games in self.players.items() if games >= SPECIALIST_GAMES]
        return sum(self.players[p] for p in who), sum(self.player_wins[p] for p in who)


@dataclass(slots=True)
class ChampionStats:
    patch: str
    champion_id: int
    games: int = 0
    wins: int = 0
    roles: Counter[str] = field(default_factory=Counter)
    # Partidas em que o item estava no fim, somando as rotas. As Ciências não usam:
    # a frequência que vale é a da rota (scoring.RoleBase).
    items: Counter[int] = field(default_factory=Counter)
    bans: int = 0  # partidas em que foi banido

    @property
    def key(self) -> str:
        return champion_key(self.patch, self.champion_id)

    @property
    def sample(self) -> int:
        """Partidas com rota e itens registrados. É o denominador das frequências:
        em dados antigos, `roles` e `items` foram zerados sem zerar `games`."""
        return sum(self.roles.values())

    def merge(self, other: "ChampionStats") -> None:
        self.games += other.games
        self.wins += other.wins
        self.bans += other.bans
        self.roles.update(other.roles)
        self.items.update(other.items)


class Aggregator:
    def __init__(self) -> None:
        self.builds: dict[str, BuildStats] = {}
        self.champions: dict[str, ChampionStats] = {}
        self.ban_matches: Counter[str] = Counter()  # patch → partidas com os bans contados
        self.samples = 0

    def add_bans(self, patch: str, banned: set[int]) -> None:
        self.ban_matches[patch] += 1
        for champion_id in banned:
            key = champion_key(patch, champion_id)
            self.champions.setdefault(key, ChampionStats(patch, champion_id)).bans += 1

    def add_sample(self, s: BuildSample) -> None:
        core = (s.items[0], s.items[1])
        key = build_key(s.patch, s.champion_id, s.role, core)
        stats = self.builds.setdefault(key, BuildStats(s.patch, s.champion_id, s.role, core))
        stats.games += 1
        stats.wins += s.win
        if len(s.items) >= 3:
            stats.thirds[s.items[2]] += 1
        for slot, item_id in enumerate(s.items[3:3 + LATER_SLOTS]):
            stats.later[slot][item_id] += 1
        if s.boots is not None:
            stats.boots[s.boots] += 1
        if s.skills:
            stats.skills[s.skills] += 1
        if s.keystone is not None:
            stats.keystones[s.keystone] += 1
        if s.runes is not None:
            stats.runes[s.runes] += 1
        if s.player:
            stats.players[s.player] += 1
            stats.player_wins[s.player] += s.win
        if s.spells is not None:
            stats.spells[s.spells] += 1
            stats.spell_wins[s.spells] += s.win
        if s.starters is not None:
            stats.starters[s.starters] += 1
            stats.starter_wins[s.starters] += s.win
        self.samples += 1

    def add_champion_game(self, g: ChampionGame) -> None:
        key = champion_key(g.patch, g.champion_id)
        stats = self.champions.setdefault(key, ChampionStats(g.patch, g.champion_id))
        stats.games += 1
        stats.wins += g.win
        stats.roles[g.role] += 1
        stats.items.update(g.final_items)
