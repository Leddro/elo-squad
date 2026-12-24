"""Contrato da vida do squad: o formato dos documentos que o app lê do Firestore
(camelCase) e das respostas das rotas novas.

Documentos (todos escritos só pelo proxy):
- squads/{id}/rankings/{periodId}: ganhou `achievements`, `highlights` e `challenge`.
- squads/{id}/life/state: liga, meta, duplas, duelos, apostas, títulos, Hall da Fama.
- squads/{id}/life/feed: os acontecimentos, com reações e comentários.
"""

from datetime import datetime
from typing import Literal

from pydantic import Field

from app.models import CamelModel

# ---------- Por período (dentro do documento do ranking) ----------


class GameRef(CamelModel):
    """Uma partida, resumida para o mural e o feed."""
    match_id: str
    played_at: datetime
    queue: int
    champion_name: str
    role: str
    win: bool
    kills: int
    deaths: int
    assists: int
    cs: int
    duration_s: int


class Achievement(CamelModel):
    """Medalha automática do período (ex.: "Pentakill", "Feeder do período")."""
    uid: str
    key: str
    title: str
    detail: str


class Highlight(CamelModel):
    """Mural: a melhor e a pior partida de cada um no período."""
    uid: str
    games: int
    best: GameRef | None
    worst: GameRef | None  # None com menos de 2 partidas


class ChallengeStanding(CamelModel):
    uid: str
    value: float
    games: int


class Challenge(CamelModel):
    """O desafio do período, sorteado entre os de CHALLENGES (social/stats.py)."""
    key: str
    title: str
    description: str
    unit: str  # "KDA", "CS/min"...
    crown: str  # título temporário de quem vence (ex.: "Rei do farm")
    min_games: int
    standings: list[ChallengeStanding]  # do melhor para o pior; só quem jogou o mínimo
    winner_uid: str | None = None  # só no resultado final


# ---------- squads/{id}/life/state ----------

class LeagueStanding(CamelModel):
    uid: str
    points: int
    games: int
    wins: int


class League(CamelModel):
    """Liga interna: uma temporada por mês (horário de Brasília)."""
    season: str  # "2026-12"
    standings: list[LeagueStanding]


class Goal(CamelModel):
    """Meta coletiva do mês: o squad inteiro soma vitórias."""
    season: str
    target: int
    wins: int
    reached_at: datetime | None = None


class DuoStat(CamelModel):
    """Duas pessoas do squad no mesmo time (Solo/Duo ou Flex)."""
    a: str
    b: str
    games: int
    wins: int


class HallOfFameEntry(CamelModel):
    season: str
    uid: str
    points: int


class Badge(CamelModel):
    """Emblema do squad (ex.: meta coletiva do mês cumprida)."""
    season: str
    key: str
    title: str
    earned_at: datetime


class ChampionCount(CamelModel):
    name: str
    games: int


class MonthStats(CamelModel):
    """Resumo do mês de cada um, guardado na virada da temporada: é o que a
    retrospectiva do ano soma (o registro de partidas só guarda 100 dias)."""
    games: int = 0
    wins: int = 0
    kills: int = 0
    deaths: int = 0
    assists: int = 0
    minutes: int = 0
    pentas: int = 0
    league_points: int = 0
    champions: list[ChampionCount] = Field(default_factory=list)  # até 5, mais jogados primeiro
    best_game: GameRef | None = None


DuelMetric = Literal["wins", "lp", "kda", "cs"]
DuelStatus = Literal["pending", "active", "declined", "expired", "done"]


class Duel(CamelModel):
    id: str
    challenger: str
    opponent: str
    metric: DuelMetric
    days: int
    status: DuelStatus
    created_at: datetime
    starts_at: datetime | None = None
    ends_at: datetime | None = None
    start_lp: dict[str, int | None] = Field(default_factory=dict)  # uid → PDL absoluto no aceite
    progress: dict[str, float | None] = Field(default_factory=dict)  # uid → valor atual
    winner: str | None = None  # None no fim = empate
    title_set: bool = False


BetPick = Literal["win", "loss"]
BetStatus = Literal["open", "won", "lost", "refunded"]


class Bet(CamelModel):
    id: str
    bettor: str
    target: str
    match_id: str  # "BR1_123": a partida que estava rolando
    champion_name: str
    pick: BetPick
    amount: int
    placed_at: datetime
    status: BetStatus = "open"
    settled_at: datetime | None = None


class SquadTitle(CamelModel):
    """Título temporário no perfil (escolhido por quem ganhou o duelo, ou
    automático para quem venceu o desafio do período)."""
    text: str
    by: str | None  # uid de quem deu; None = o próprio app
    reason: str
    until: datetime


# ---------- squads/{id}/life/feed ----------

FeedType = Literal[
    "promotion", "demotion", "win_streak", "loss_streak", "penta", "carry", "feeder", "new_champion",
    "duo", "achievement", "challenge", "podium", "duel", "bet", "goal", "season", "call",
]
REACTIONS = ("fire", "laugh", "skull", "clap", "cry", "goat")
Reaction = Literal["fire", "laugh", "skull", "clap", "cry", "goat"]


class Comment(CamelModel):
    id: str
    uid: str
    text: str
    at: datetime


class FeedEvent(CamelModel):
    id: str
    type: FeedType
    at: datetime
    uids: list[str]  # quem protagonizou (o app mostra o ícone do primeiro)
    title: str
    body: str = ""
    reactions: dict[str, list[str]] = Field(default_factory=dict)  # reação → uids
    comments: list[Comment] = Field(default_factory=list)


# ---------- Rotas ----------

class ReactRequest(CamelModel):
    reaction: Reaction


class CommentRequest(CamelModel):
    text: str = Field(min_length=1, max_length=140)


class DuelRequest(CamelModel):
    opponent_uid: str
    metric: DuelMetric
    days: int = Field(ge=1, le=14)


class DuelAnswerRequest(CamelModel):
    accept: bool


class DuelTitleRequest(CamelModel):
    text: str = Field(min_length=1, max_length=24)


class BetRequest(CamelModel):
    target_uid: str
    match_id: str
    pick: BetPick
    amount: int = Field(ge=10, le=500)


CallMode = Literal["duo", "flex", "aram", "normal"]


class CallRequest(CamelModel):
    mode: CallMode


class LiveGame(CamelModel):
    """Alguém do squad numa partida agora (spectator-v5)."""
    uid: str
    match_id: str
    queue: int
    queue_label: str
    champion_name: str | None
    started_at: datetime | None  # None: ainda na tela de carregamento
    bets_open: bool  # ranqueada e com menos de 10 min


class LiveResponse(CamelModel):
    games: list[LiveGame]
    checked_at: datetime


class WrappedMember(CamelModel):
    uid: str
    games: int
    wins: int
    kills: int
    deaths: int
    assists: int
    hours: float  # só para APKs antigos: o app usa os minutos
    minutes: int
    pentas: int
    league_points: int
    champions: list[ChampionCount]
    best_game: GameRef | None
    fun_fact: str | None


class WrappedSquad(CamelModel):
    games: int
    wins: int
    hours: float
    minutes: int
    pentas: int
    top_champion: ChampionCount | None
    best_duo: DuoStat | None
    mvp_uid: str | None


class Wrapped(CamelModel):
    """Retrospectiva do mês ou do ano."""
    label: str  # "Dezembro de 2026" ou "2026"
    squad: WrappedSquad
    members: list[WrappedMember]  # mais partidas primeiro
    # A partida mais antiga que o app guardou do squad (None = nenhuma): antes
    # dela, "ninguém jogou" quer dizer "não sabemos".
    tracked_since: datetime | None = None
