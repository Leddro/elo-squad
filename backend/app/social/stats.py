"""Contas da vida do squad. Funções puras (sem rede nem banco): fáceis de testar.

Entrada comum: `games_by_uid` = partidas de cada membro (app/social/games.py),
da mais antiga para a mais nova.
"""

import hashlib
from collections import Counter
from collections.abc import Callable, Iterable
from dataclasses import dataclass
from datetime import datetime, timedelta

from app.ranking import BRT
from app.social.games import Game, between, counted
from app.social.models import (
    Achievement, ChallengeStanding, Challenge, ChampionCount, DuoStat, GameRef, Highlight, LeagueStanding, MonthStats,
)

GamesByUid = dict[str, list[Game]]

MONTHS = (
    "Janeiro", "Fevereiro", "Março", "Abril", "Maio", "Junho",
    "Julho", "Agosto", "Setembro", "Outubro", "Novembro", "Dezembro",
)


def game_ref(g: Game) -> GameRef:
    return GameRef(
        match_id=g.match_id, played_at=g.played_at, queue=g.queue, champion_name=g.champion, role=g.role,
        win=g.win, kills=g.kills, deaths=g.deaths, assists=g.assists, cs=g.cs, duration_s=g.duration_s,
    )


def kda_text(g: Game) -> str:
    return f"{g.champion} {g.kills}/{g.deaths}/{g.assists}"


def _mean(values: Iterable[float]) -> float:
    items = list(values)
    return sum(items) / len(items) if items else 0.0


def longest_streak(games: list[Game], win: bool) -> int:
    best = run = 0
    for g in counted(games):
        run = run + 1 if g.win == win else 0
        best = max(best, run)
    return best


def current_streak(games: list[Game]) -> tuple[bool, int] | None:
    """(vitória?, tamanho) da sequência que termina na partida mais nova."""
    played = counted(games)
    if not played:
        return None
    last = played[-1].win
    size = 0
    for g in reversed(played):
        if g.win != last:
            break
        size += 1
    return last, size


# ---------- Conquistas do período ----------

def _best_of[T](
    games_by_uid: GamesByUid, value: Callable[[list[Game]], T | None], *, lowest: bool = False,
) -> tuple[str, T] | None:
    """O membro com o maior (ou menor) valor. Empate: o primeiro na ordem do squad."""
    best: tuple[str, T] | None = None
    for uid, games in games_by_uid.items():
        v = value(games)
        if v is None:
            continue
        if best is None or (v < best[1] if lowest else v > best[1]):  # type: ignore[operator]
            best = (uid, v)
    return best


def achievements(games_by_uid: GamesByUid) -> list[Achievement]:
    played = {uid: counted(games) for uid, games in games_by_uid.items()}
    found: list[Achievement] = []

    for uid, games in played.items():
        if pentas := sum(g.pentas for g in games):
            champs = ", ".join(sorted({g.champion for g in games if g.pentas}))
            found.append(Achievement(uid=uid, key="penta", title="Pentakill",
                                     detail=f"{pentas}x · {champs}" if pentas > 1 else champs))

    carry = _best_of(played, lambda gs: max((g.kda for g in gs if g.win), default=None))
    if carry and carry[1] >= 6:
        game = max((g for g in played[carry[0]] if g.win), key=lambda g: g.kda)
        found.append(Achievement(uid=carry[0], key="carry", title="Carregou o time", detail=kda_text(game)))

    feeder = _best_of(played, lambda gs: _mean(g.deaths for g in gs) if len(gs) >= 3 else None)
    if feeder and feeder[1] >= 7:
        found.append(Achievement(uid=feeder[0], key="feeder", title="Feeder do período",
                                 detail=f"{feeder[1]:.1f} mortes por partida"))

    for uid, games in played.items():
        if (wins := longest_streak(games, True)) >= 5:
            found.append(Achievement(uid=uid, key="unstoppable", title="Imparável",
                                     detail=f"{wins} vitórias seguidas"))
        if (losses := longest_streak(games, False)) >= 5:
            found.append(Achievement(uid=uid, key="dark_times", title="Fase sombria",
                                     detail=f"{losses} derrotas seguidas"))
        if len(games) >= 6:
            champ, count = Counter(g.champion for g in games).most_common(1)[0]
            if count / len(games) >= 0.7:
                found.append(Achievement(uid=uid, key="one_trick", title=f"Só joga de {champ}",
                                         detail=f"{count} de {len(games)} partidas"))

    farmer = _best_of(played, lambda gs: (
        _mean(g.cs_per_min for g in gs if g.role != "UTILITY")
        if sum(1 for g in gs if g.role != "UTILITY") >= 3 else None))
    if farmer and farmer[1] >= 7:
        found.append(Achievement(uid=farmer[0], key="farmer", title="Fazendeiro",
                                 detail=f"{farmer[1]:.1f} CS por minuto"))

    seer = _best_of(played, lambda gs: _mean(g.vision_per_min for g in gs) if len(gs) >= 3 else None)
    if seer and seer[1] >= 1.5:
        found.append(Achievement(uid=seer[0], key="seer", title="Vidente",
                                 detail=f"{seer[1]:.1f} de visão por minuto"))

    grinder = _best_of(played, lambda gs: len(gs) or None)
    if grinder and grinder[1] >= 15:
        found.append(Achievement(uid=grinder[0], key="grinder", title="Viciado", detail=f"{grinder[1]} partidas"))
    return found


def highlights(games_by_uid: GamesByUid) -> list[Highlight]:
    """A melhor e a pior partida de cada um (a pior só com 2 ou mais)."""
    result = []
    for uid, games in games_by_uid.items():
        played = counted(games)
        if not played:
            continue
        best = max(played, key=lambda g: g.score)
        worst = min(played, key=lambda g: g.score) if len(played) >= 2 else None
        result.append(Highlight(uid=uid, games=len(played), best=game_ref(best),
                                worst=game_ref(worst) if worst else None))
    return result


# ---------- Desafio do período ----------

@dataclass(frozen=True, slots=True)
class ChallengeDef:
    key: str
    title: str
    description: str
    unit: str
    crown: str
    min_games: int
    value: Callable[[list[Game]], float]
    applies: Callable[[Game], bool] = lambda g: True
    lowest_wins: bool = False


CHALLENGES: tuple[ChallengeDef, ...] = (
    ChallengeDef("support_kda", "Melhor KDA de suporte", "KDA médio jogando de suporte (2+ partidas).",
                 "KDA", "Suporte de ouro", 2, lambda gs: _mean(g.kda for g in gs), lambda g: g.role == "UTILITY"),
    ChallengeDef("cs_min", "Maior farm por minuto", "CS por minuto, fora do suporte (3+ partidas).",
                 "CS/min", "Rei do farm", 3, lambda gs: _mean(g.cs_per_min for g in gs),
                 lambda g: g.role != "UTILITY"),
    ChallengeDef("vision", "Mais visão", "Placar de visão por minuto (3+ partidas).",
                 "visão/min", "Vidente", 3, lambda gs: _mean(g.vision_per_min for g in gs)),
    ChallengeDef("damage", "Mais dano", "Dano a campeões por minuto (3+ partidas).",
                 "dano/min", "Canhão", 3, lambda gs: _mean(g.damage_per_min for g in gs)),
    ChallengeDef("wins", "Mais vitórias", "Vitórias na Solo/Duo e na Flex.",
                 "vitórias", "Máquina de vitórias", 1, lambda gs: float(sum(1 for g in gs if g.win))),
    ChallengeDef("deaths", "Menos mortes", "Média de mortes por partida, quanto menos melhor (3+ partidas).",
                 "mortes", "Imortal", 3, lambda gs: _mean(g.deaths for g in gs), lowest_wins=True),
    ChallengeDef("kill_part", "Mais participação em abates", "Abates + assistências sobre os abates do time "
                 "(3+ partidas).", "% dos abates", "Onipresente", 3,
                 lambda gs: 100 * _mean(g.kill_participation for g in gs)),
)


def pick_challenge(squad_id: str, period_id: str) -> ChallengeDef:
    """Sorteio estável: o mesmo squad e período sempre dão o mesmo desafio."""
    digest = hashlib.sha256(f"{squad_id}:{period_id}".encode()).digest()
    return CHALLENGES[int.from_bytes(digest[:4], "big") % len(CHALLENGES)]


def challenge(defn: ChallengeDef, games_by_uid: GamesByUid, final: bool) -> Challenge:
    standings = []
    for uid, games in games_by_uid.items():
        eligible = [g for g in counted(games) if defn.applies(g)]
        if len(eligible) >= defn.min_games:
            standings.append(ChallengeStanding(uid=uid, value=round(defn.value(eligible), 2), games=len(eligible)))
    standings.sort(key=lambda s: s.value, reverse=not defn.lowest_wins)
    return Challenge(
        key=defn.key, title=defn.title, description=defn.description, unit=defn.unit, crown=defn.crown,
        min_games=defn.min_games, standings=standings,
        winner_uid=standings[0].uid if final and standings else None,
    )


# ---------- Duplas ----------

def duo_stats(games_by_uid: GamesByUid) -> list[DuoStat]:
    """Partidas em que duas pessoas do squad estavam no MESMO time.

    Não precisa saber o time: na mesma partida, quem tem o mesmo resultado
    (vitória ou derrota) jogou junto.
    """
    by_match: dict[str, list[tuple[str, bool]]] = {}
    for uid, games in games_by_uid.items():
        for g in counted(games):
            by_match.setdefault(g.match_id, []).append((uid, g.win))
    pairs: dict[tuple[str, str], list[int]] = {}
    for players in by_match.values():
        for i, (a, win_a) in enumerate(players):
            for b, win_b in players[i + 1:]:
                if win_a == win_b:
                    stat = pairs.setdefault(tuple(sorted((a, b))), [0, 0])  # type: ignore[arg-type]
                    stat[0] += 1
                    stat[1] += int(win_a)
    stats = [DuoStat(a=a, b=b, games=g, wins=w) for (a, b), (g, w) in pairs.items()]
    return sorted(stats, key=lambda d: (-d.games, -d.wins, d.a, d.b))


# ---------- Temporada (liga mensal) ----------

def season_of(moment: datetime) -> str:
    return f"{moment.astimezone(BRT):%Y-%m}"


def season_bounds(season: str) -> tuple[datetime, datetime]:
    year, month = (int(p) for p in season.split("-"))
    start = datetime(year, month, 1, tzinfo=BRT)
    end = datetime(year + 1, 1, 1, tzinfo=BRT) if month == 12 else datetime(year, month + 1, 1, tzinfo=BRT)
    return start, end


def previous_season(season: str) -> str:
    start, _ = season_bounds(season)
    return season_of(start - timedelta(hours=1))


def season_label(season: str) -> str:
    year, month = season.split("-")
    return f"{MONTHS[int(month) - 1]} de {year}"


def game_points(g: Game) -> int:
    """Pontos da liga por partida: vitória 3 (+1 com KDA 5+), derrota 0, pentakill +5."""
    if not g.counts:
        return 0
    return (3 + (1 if g.kda >= 5 else 0) if g.win else 0) + 5 * g.pentas


# Pontos extras da liga, gravados quando acontecem.
CHALLENGE_POINTS = 5
DUEL_POINTS = 3
PODIUM_POINTS = (5, 3, 2)


def league(games_by_uid: GamesByUid, season: str, extras: dict[str, int]) -> list[LeagueStanding]:
    start, end = season_bounds(season)
    standings = []
    for uid, games in games_by_uid.items():
        played = counted(between(games, start, end))
        standings.append(LeagueStanding(
            uid=uid, points=sum(game_points(g) for g in played) + extras.get(uid, 0),
            games=len(played), wins=sum(1 for g in played if g.win),
        ))
    return sorted(standings, key=lambda s: (-s.points, -s.wins, s.uid))


def goal_target(members: int) -> int:
    """Meta de vitórias do mês: 12 por membro, arredondada para cima de 10 em 10 (mínimo 20)."""
    return max(20, -(-members * 12 // 10) * 10)


# ---------- Resumo do mês e retrospectiva ----------

def month_stats(games: list[Game], league_points: int) -> MonthStats:
    played = counted(games)
    champions = Counter(g.champion for g in played).most_common(5)
    best = max(played, key=lambda g: g.score) if played else None
    return MonthStats(
        games=len(played), wins=sum(1 for g in played if g.win), kills=sum(g.kills for g in played),
        deaths=sum(g.deaths for g in played), assists=sum(g.assists for g in played),
        minutes=round(sum(g.duration_s for g in played) / 60), pentas=sum(g.pentas for g in played),
        league_points=league_points, champions=[ChampionCount(name=n, games=c) for n, c in champions],
        best_game=game_ref(best) if best else None,
    )


def merge_months(months: Iterable[MonthStats]) -> MonthStats:
    total = MonthStats()
    champions: Counter[str] = Counter()
    for m in months:
        total.games += m.games
        total.wins += m.wins
        total.kills += m.kills
        total.deaths += m.deaths
        total.assists += m.assists
        total.minutes += m.minutes
        total.pentas += m.pentas
        total.league_points += m.league_points
        champions.update({c.name: c.games for c in m.champions})
        if m.best_game and (total.best_game is None or _ref_score(m.best_game) > _ref_score(total.best_game)):
            total.best_game = m.best_game
    total.champions = [ChampionCount(name=n, games=c) for n, c in champions.most_common(5)]
    return total


def _ref_score(ref: GameRef) -> float:
    return (ref.kills + ref.assists) / max(ref.deaths, 1) + (2.0 if ref.win else 0.0)


def fun_fact(stats: MonthStats) -> str | None:
    if stats.pentas:
        return f"{stats.pentas} pentakill{'s' if stats.pentas > 1 else ''}. Lenda."
    if stats.games >= 5 and (kda := (stats.kills + stats.assists) / max(stats.deaths, 1)) >= 4:
        return f"KDA de {kda:.1f} no período. Nada mal."
    if stats.deaths >= 100:
        return f"{stats.deaths} mortes. A tela cinza já é de casa."
    if stats.minutes >= 20 * 60:
        return f"{stats.minutes // 60} horas de ranqueada. Tem certeza que dorme?"
    if stats.games >= 5 and stats.wins / stats.games >= 0.6:
        return f"Ganhou {round(100 * stats.wins / stats.games)}% das partidas."
    return None
