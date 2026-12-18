"""O registro de partidas de cada jogador, lido de volta como objetos.

O bônus (app/science/bonus.py, `game_summary`) grava um resumo por partida
ranqueada; aqui ele vira `Game`, com as contas que o resto do pacote usa.
Registros antigos (só com o bônus, sem estatísticas) são ignorados.
"""

from collections.abc import Iterable
from dataclasses import dataclass
from datetime import datetime
from typing import Any

from app.models import ScienceWin

SOLO, FLEX = 420, 440
QUEUE_LABELS = {SOLO: "Solo/Duo", FLEX: "Flex"}


@dataclass(frozen=True, slots=True)
class Game:
    match_id: str
    played_at: datetime
    queue: int
    win: bool
    remake: bool
    champion_id: int
    champion: str
    role: str
    kills: int
    deaths: int
    assists: int
    cs: int
    duration_s: int
    vision: int
    damage: int
    pentas: int
    team_kills: int

    @property
    def minutes(self) -> float:
        return max(self.duration_s, 60) / 60

    @property
    def kda(self) -> float:
        return (self.kills + self.assists) / max(self.deaths, 1)

    @property
    def cs_per_min(self) -> float:
        return self.cs / self.minutes

    @property
    def vision_per_min(self) -> float:
        return self.vision / self.minutes

    @property
    def damage_per_min(self) -> float:
        return self.damage / self.minutes

    @property
    def kill_participation(self) -> float:
        return (self.kills + self.assists) / max(self.team_kills, 1)

    @property
    def score(self) -> float:
        """Nota da partida, para achar a melhor e a pior: KDA + vitória."""
        return self.kda + (2.0 if self.win else 0.0) + 0.5 * self.pentas

    @property
    def counts(self) -> bool:
        """Remake não é vitória nem derrota."""
        return not self.remake


def game_from_record(record: dict[str, Any]) -> Game | None:
    if "kills" not in record:  # registro antigo, só com o bônus
        return None
    return Game(
        match_id=record["matchId"], played_at=record["playedAt"], queue=record.get("queue", SOLO),
        win=bool(record.get("win")), remake=bool(record.get("remake")),
        champion_id=record.get("championId", 0), champion=record.get("championName", "") or "?",
        role=record.get("role", ""), kills=record.get("kills", 0), deaths=record.get("deaths", 0),
        assists=record.get("assists", 0), cs=record.get("cs", 0), duration_s=record.get("durationS", 0),
        vision=record.get("vision", 0), damage=record.get("damage", 0), pentas=record.get("pentas", 0),
        team_kills=record.get("teamKills", 0),
    )


def games_from_log(log: dict[str, dict[str, Any]]) -> list[Game]:
    """Da mais antiga para a mais nova."""
    games = [g for g in (game_from_record(r) for r in log.values()) if g is not None]
    return sorted(games, key=lambda g: g.played_at)


def science_wins_from_log(log: dict[str, dict[str, Any]]) -> list[ScienceWin]:
    return [ScienceWin.model_validate(r) for r in log.values() if r.get("bonus")]


def between(games: Iterable[Game], start: datetime, end: datetime) -> list[Game]:
    return [g for g in games if start <= g.played_at < end]


def counted(games: Iterable[Game]) -> list[Game]:
    return [g for g in games if g.counts]
