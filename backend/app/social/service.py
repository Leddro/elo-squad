"""A vida do squad: o que o job de hora em hora atualiza e o que os membros fazem.

Job (chamado pelo RankingService, depois de gravar o ranking):
- `period_extras`: conquistas, mural e desafio do período (vão no documento do ranking);
- `after_refresh`: feed (sequências, pentakill, duplas, subiu de elo...), duelos,
  apostas, títulos, liga do mês, meta coletiva e sinergia de duplas;
- `after_close`: fechamento do período (pódio, desafio, medalhas no feed).

Membros (rotas em main.py): reagir e comentar no feed, duelar, apostar moedas
de mentira, ver quem está jogando agora, chamar o squad para jogar e a
retrospectiva do mês ou do ano.
"""

import asyncio
import logging
import re
import uuid
from collections import Counter
from collections.abc import Callable
from dataclasses import replace
from datetime import UTC, datetime, timedelta
from typing import Any

from app.auth import AuthUser
from app.cache import TTLCache
from app.ddragon import DataDragon
from app.errors import NotFoundError, RiotError, SquadActionError, SquadNotFoundError
from app.models import Squad, WeeklyRanking
from app.notifier import Notifier
from app.ranking import absolute_lp, rank_step
from app.riot_client import RiotClient
from app.social import stats
from app.social.games import FLEX, QUEUE_LABELS, SOLO, Game, between, counted, games_from_log
from app.social.models import (
    Badge, Bet, BetRequest, CallMode, Comment, Duel, DuelRequest, FeedEvent, Goal, HallOfFameEntry, League,
    LiveGame, LiveResponse, MonthStats, SquadTitle, Wrapped, WrappedMember, WrappedSquad,
)
from app.social.store import DELETE, ArrayAdd, ArrayRemove, Changes, Increment, LifeStore
from app.store import Store

logger = logging.getLogger(__name__)

START_COINS = 1000
MONTHLY_ALLOWANCE = 300  # mesada de cada virada de temporada
BET_WINDOW = timedelta(minutes=10)  # apostas fecham com 10 min de partida
BET_EXPIRES = timedelta(hours=12)  # partida que nunca apareceu no registro: devolve
MAX_OPEN_DUELS = 3
DUEL_ANSWER_TIME = timedelta(hours=24)
TITLE_DAYS = 7
CALL_COOLDOWN = timedelta(minutes=10)
FEED_KEEP = timedelta(days=30)
FEED_MAX = 80
SEEN_KEEP = timedelta(days=7)
NEW_GAME_WINDOW = timedelta(days=3)  # partida mais velha que isso não vira notícia
KEEP_SETTLED = timedelta(days=14)
LIVE_TTL_S = 60
WIN_STREAKS = (3, 5, 7, 10, 15)
LOSS_STREAKS = (4, 6, 8, 10)
MAX_COMMENTS = 30

CALL_LABELS: dict[str, str] = {"duo": "duo", "flex": "Flex", "aram": "ARAM", "normal": "normal"}
DUEL_METRICS: dict[str, str] = {"wins": "vitórias", "lp": "PDL ganho", "kda": "KDA médio", "cs": "CS/min"}

GamesByUid = dict[str, list[Game]]
Notification = tuple[list[str], str, str, dict[str, str]]


def _new_id() -> str:
    return uuid.uuid4().hex[:12]


def _name(squad: Squad, uid: str) -> str:
    member = squad.members.get(uid)
    return member.riot_id.game_name if member else "Alguém"


def _dump(model: Any) -> dict[str, Any]:
    return model.model_dump(by_alias=True)


def period_extras(squad_id: str, period_id: str, games_by_uid: GamesByUid, final: bool) -> dict[str, Any]:
    """Conquistas, mural e desafio do período (campos do WeeklyRanking)."""
    return {
        "achievements": stats.achievements(games_by_uid),
        "highlights": stats.highlights(games_by_uid),
        "challenge": stats.challenge(stats.pick_challenge(squad_id, period_id), games_by_uid, final),
    }


def first_game_at(games_by_uid: GamesByUid) -> datetime | None:
    return min((g.played_at for games in games_by_uid.values() for g in games), default=None)


def add_points(changes: Changes, season: str, uid: str, points: int) -> None:
    """Pontos extras da liga (soma com outros da mesma rodada)."""
    key = ("leagueExtras", season, uid)
    previous = changes.get(key)
    changes[key] = Increment(points + (previous.amount if isinstance(previous, Increment) else 0))


def wallet_of(state: dict[str, Any], uid: str) -> int:
    return int(state.get("wallets", {}).get(uid, START_COINS))


def duel_value(duel: Duel, uid: str, games: list[Game], current_lp: int | None) -> float | None:
    """Placar de um lado do duelo. None = ainda sem valor (ex.: KDA sem partidas)."""
    window = counted(between(games, duel.starts_at, duel.ends_at)) if duel.starts_at and duel.ends_at else []
    match duel.metric:
        case "wins":
            return float(sum(1 for g in window if g.win))
        case "lp":
            start = duel.start_lp.get(uid)
            return float(current_lp - start) if current_lp is not None and start is not None else None
        case "kda":
            return round(sum(g.kda for g in window) / len(window), 2) if window else None
        case "cs":
            lanes = [g for g in window if g.role != "UTILITY"]
            return round(sum(g.cs_per_min for g in lanes) / len(lanes), 2) if lanes else None
    return None


def duel_winner(duel: Duel) -> str | None:
    a, b = duel.progress.get(duel.challenger), duel.progress.get(duel.opponent)
    if a is None and b is None or a == b:
        return None
    if b is None or (a is not None and a > b):
        return duel.challenger
    return duel.opponent


class LifeService:
    def __init__(
        self,
        store: Store,
        life: LifeStore,
        notifier: Notifier,
        riot: RiotClient,
        cache: TTLCache,
        ddragon: DataDragon,
        clock: Callable[[], datetime] = lambda: datetime.now(UTC),
    ) -> None:
        self._store = store
        self._life = life
        self._notifier = notifier
        self._riot = riot
        self._cache = cache
        self._ddragon = ddragon
        self._clock = clock

    # ================= Job =================

    async def games(self, logs: dict[str, dict[str, dict[str, Any]]]) -> dict[str, list[Game]]:
        """PUUID → partidas, com o nome do campeão em português (Data Dragon)."""
        champions = (await self._ddragon.load()).champions
        result = {}
        for puuid, log in logs.items():
            games = games_from_log(log)
            result[puuid] = [
                replace(g, champion=champions[g.champion_id].name) if g.champion_id in champions else g
                for g in games
            ]
        return result

    async def after_close(self, squad_id: str, squad: Squad, ranking: WeeklyRanking, now: datetime) -> None:
        """Período encerrado: pódio, desafio e medalhas no feed; pontos da liga."""
        state_changes: Changes = {}
        events: list[FeedEvent] = []
        season = stats.season_of(now)

        podium = [e for e in ranking.entries if e.points and e.points > 0][:3]
        for place, entry in enumerate(podium):
            add_points(state_changes, season, entry.uid, stats.PODIUM_POINTS[place])
        if podium:
            places = " · ".join(f"{i + 1}º {_name(squad, e.uid)} ({e.points})" for i, e in enumerate(podium))
            events.append(self._event("podium", now, [e.uid for e in podium],
                                      f"{_name(squad, podium[0].uid)} venceu o período!", places))

        if ranking.challenge and ranking.challenge.winner_uid:
            winner = ranking.challenge.winner_uid
            best = ranking.challenge.standings[0]
            add_points(state_changes, season, winner, stats.CHALLENGE_POINTS)
            state_changes[("titles", winner)] = _dump(SquadTitle(
                text=ranking.challenge.crown, by=None, reason=f"Venceu o desafio “{ranking.challenge.title}”",
                until=now + timedelta(days=TITLE_DAYS),
            ))
            events.append(self._event(
                "challenge", now, [winner], f"{_name(squad, winner)} venceu o desafio “{ranking.challenge.title}”",
                f"{best.value:g} {ranking.challenge.unit} · ganhou o título “{ranking.challenge.crown}” por "
                f"{TITLE_DAYS} dias",
            ))

        if ranking.achievements:
            lines = " · ".join(f"{_name(squad, a.uid)}: {a.title}" for a in ranking.achievements)
            events.append(self._event("achievement", now, sorted({a.uid for a in ranking.achievements}),
                                      "Medalhas do período", lines))
        await self._write(squad_id, state_changes, events, {}, now)

    async def after_refresh(
        self, squad_id: str, squad: Squad, ranking: WeeklyRanking, previous: WeeklyRanking | None,
        all_games: GamesByUid, now: datetime,
    ) -> None:
        state = await self._life.get_state(squad_id)
        changes: Changes = {}
        events: list[FeedEvent] = []
        notes: list[Notification] = []

        for uid in squad.member_uids:  # carteira nova: moedas iniciais
            if uid not in state.get("wallets", {}):
                changes[("wallets", uid)] = START_COINS

        self._game_events(squad_id, squad, state, all_games, now, changes, events, notes)
        self._rank_events(squad, previous, ranking, now, events)
        current_lp = {e.uid: absolute_lp(e.current) if e.current else None for e in ranking.entries}
        self._duels(squad_id, squad, state, all_games, current_lp, now, changes, events, notes)
        self._bets(squad, state, all_games, now, changes, events)
        for uid, title in state.get("titles", {}).items():
            if SquadTitle.model_validate(title).until <= now:
                changes[("titles", uid)] = DELETE
        self._season(squad_id, squad, state, all_games, now, changes, events, notes)
        if "trackedSince" not in state and (first := first_game_at(all_games)) is not None:
            changes[("trackedSince",)] = first  # fixo: o registro só guarda 100 dias
        changes[("duos",)] = [_dump(d) for d in stats.duo_stats(all_games)[:30]]

        await self._write(squad_id, changes, events, state.get("feedIndex", {}), now)
        for uids, title, body, data in notes:
            await self._notifier.notify(uids, title=title, body=body, data=data)

    def _event(self, kind: str, at: datetime, uids: list[str], title: str, body: str = "") -> FeedEvent:
        return FeedEvent(id=_new_id(), type=kind, at=at, uids=uids, title=title, body=body)  # type: ignore[arg-type]

    async def _write(
        self, squad_id: str, changes: Changes, events: list[FeedEvent], index: dict[str, Any], now: datetime,
    ) -> None:
        """Grava o estado e os eventos novos, e poda o feed (mais velhos que 30
        dias ou além de 80). O índice id → data fica no estado: podar não exige
        ler o feed."""
        feed: Changes = {}
        for event in events:
            feed[("events", event.id)] = _dump(event)
            changes[("feedIndex", event.id)] = event.at
        dated = sorted([*index.items(), *((e.id, e.at) for e in events)], key=lambda kv: kv[1], reverse=True)
        for position, (event_id, at) in enumerate(dated):
            if position >= FEED_MAX or at < now - FEED_KEEP:
                feed[("events", event_id)] = DELETE
                changes[("feedIndex", event_id)] = DELETE
        if changes:
            changes[("updatedAt",)] = now
            await self._life.update_state(squad_id, changes)
        if feed:
            await self._life.update_feed(squad_id, feed)

    # ----- Feed a partir das partidas novas -----

    def _game_events(
        self, squad_id: str, squad: Squad, state: dict[str, Any], all_games: GamesByUid, now: datetime,
        changes: Changes, events: list[FeedEvent], notes: list[Notification],
    ) -> None:
        seen: dict[str, datetime] | None = state.get("feedSeen")
        fresh: dict[str, list[Game]] = {}
        for uid, games in all_games.items():
            for g in games:
                key = f"{g.match_id}_{uid}"
                if (seen and key in seen) or g.played_at < now - NEW_GAME_WINDOW:
                    continue
                changes[("feedSeen", key)] = g.played_at
                fresh.setdefault(uid, []).append(g)
        for key, at in (seen or {}).items():
            if at < now - SEEN_KEEP:
                changes[("feedSeen", key)] = DELETE
        if not state.get("feedStarted"):
            changes[("feedStarted",)] = True
            return  # primeira rodada: só marca o que já existia, sem inundar o feed

        by_match: dict[str, list[tuple[str, Game]]] = {}
        for uid, games in fresh.items():
            history = all_games[uid]
            for g in games:
                by_match.setdefault(g.match_id, []).append((uid, g))
                name = _name(squad, uid)
                if g.pentas:
                    events.append(self._event("penta", g.played_at, [uid], f"PENTAKILL de {name}!",
                                              stats.kda_text(g)))
                    notes.append(([u for u in squad.member_uids if u != uid], f"PENTAKILL de {name}!",
                                  f"{stats.kda_text(g)} ({squad.name})", {"type": "feed", "squadId": squad_id}))
                elif g.counts and g.win and g.kda >= 10 and g.kills + g.assists >= 15:
                    events.append(self._event("carry", g.played_at, [uid], f"{name} amassou de {g.champion}",
                                              f"{g.kills}/{g.deaths}/{g.assists}"))
                if g.counts and g.deaths >= 12:
                    events.append(self._event("feeder", g.played_at, [uid],
                                              f"{name} morreu {g.deaths} vezes de {g.champion}",
                                              f"{g.kills}/{g.deaths}/{g.assists} · {'vitória' if g.win else 'derrota'}"))
                before = [h for h in history if h.played_at < g.played_at]
                if len(before) >= 15 and all(h.champion_id != g.champion_id for h in before):
                    events.append(self._event("new_champion", g.played_at, [uid], f"{name} estreou de {g.champion}",
                                              f"{'Vitória' if g.win else 'Derrota'} · {g.kills}/{g.deaths}/{g.assists}"))
            streak = stats.current_streak(history)
            last = max(games, key=lambda g: g.played_at)
            if streak and last.counts:
                won, size = streak
                marks = WIN_STREAKS if won else LOSS_STREAKS
                if size in marks:
                    kind = "win_streak" if won else "loss_streak"
                    title = (f"{_name(squad, uid)} está com {size} vitórias seguidas" if won
                             else f"{_name(squad, uid)} perdeu {size} seguidas")
                    events.append(self._event(kind, last.played_at, [uid], title,
                                              "Alguém segura!" if won else "Força, guerreiro."))

        for players in by_match.values():
            together: dict[bool, list[tuple[str, Game]]] = {}
            for uid, g in players:
                if g.counts:
                    together.setdefault(g.win, []).append((uid, g))
            for won, side in together.items():
                if len(side) < 2:
                    continue
                names = " e ".join(_name(squad, uid) for uid, _ in side)
                champs = " + ".join(g.champion for _, g in side)
                title = f"{names} venceram juntos" if won else f"{names} afundaram juntos"
                events.append(self._event("duo", side[0][1].played_at, [uid for uid, _ in side], title,
                                          f"{champs} · {QUEUE_LABELS.get(side[0][1].queue, 'Ranqueada')}"))

    def _rank_events(
        self, squad: Squad, previous: WeeklyRanking | None, ranking: WeeklyRanking, now: datetime,
        events: list[FeedEvent],
    ) -> None:
        if previous is None or previous.period_id != ranking.period_id:
            return
        before = {e.uid: e.current for e in previous.entries}
        from app.ranking_service import rank_label  # evita import circular

        for entry in ranking.entries:
            old = before.get(entry.uid)
            if not (entry.current and old):
                continue
            if rank_step(entry.current) > rank_step(old):
                events.append(self._event("promotion", now, [entry.uid],
                                          f"{_name(squad, entry.uid)} subiu para {rank_label(entry.current)}",
                                          f"Era {rank_label(old)}"))
            elif rank_step(entry.current) < rank_step(old):
                events.append(self._event("demotion", now, [entry.uid],
                                          f"{_name(squad, entry.uid)} caiu para {rank_label(entry.current)}",
                                          f"Era {rank_label(old)}. F no chat."))

    # ----- Duelos -----

    def _duels(
        self, squad_id: str, squad: Squad, state: dict[str, Any], all_games: GamesByUid,
        current_lp: dict[str, int | None], now: datetime,
        changes: Changes, events: list[FeedEvent], notes: list[Notification],
    ) -> None:
        season = stats.season_of(now)
        for duel_id, raw in state.get("duels", {}).items():
            duel = Duel.model_validate(raw)
            if duel.challenger not in squad.members or duel.opponent not in squad.members:
                if duel.status in ("pending", "active"):
                    changes[("duels", duel_id, "status")] = "expired"
                continue
            if duel.status == "pending" and now - duel.created_at > DUEL_ANSWER_TIME:
                changes[("duels", duel_id, "status")] = "expired"
            elif duel.status == "active":
                progress = {uid: duel_value(duel, uid, all_games.get(uid, []), current_lp.get(uid))
                            for uid in (duel.challenger, duel.opponent)}
                changes[("duels", duel_id, "progress")] = progress
                if duel.ends_at and now >= duel.ends_at:
                    done = duel.model_copy(update={"progress": progress})
                    winner = duel_winner(done)
                    changes[("duels", duel_id, "status")] = "done"
                    changes[("duels", duel_id, "winner")] = winner
                    a, b = _name(squad, duel.challenger), _name(squad, duel.opponent)
                    label = DUEL_METRICS[duel.metric]
                    score = f"{progress[duel.challenger] or 0:g} × {progress[duel.opponent] or 0:g} ({label})"
                    if winner:
                        loser = duel.opponent if winner == duel.challenger else duel.challenger
                        add_points(changes, season, winner, stats.DUEL_POINTS)
                        title = f"{_name(squad, winner)} venceu o duelo contra {_name(squad, loser)}"
                        body = f"{score}. Quem ganhou escolhe um título para quem perdeu."
                    else:
                        title, body = f"Duelo {a} × {b} terminou empatado", score
                    events.append(self._event("duel", now, [duel.challenger, duel.opponent], title, body))
                    notes.append(([duel.challenger, duel.opponent], title, body,
                                  {"type": "duel", "squadId": squad_id}))
            elif duel.status in ("done", "declined", "expired"):
                end = duel.ends_at or duel.created_at
                if now - end > KEEP_SETTLED * 2:
                    changes[("duels", duel_id)] = DELETE

    # ----- Apostas -----

    def _bets(
        self, squad: Squad, state: dict[str, Any], all_games: GamesByUid, now: datetime,
        changes: Changes, events: list[FeedEvent],
    ) -> None:
        settled: dict[str, list[tuple[Bet, str]]] = {}
        for bet_id, raw in state.get("bets", {}).items():
            bet = Bet.model_validate(raw)
            if bet.status != "open":
                if bet.settled_at and now - bet.settled_at > KEEP_SETTLED:
                    changes[("bets", bet_id)] = DELETE
                continue
            game = next((g for g in all_games.get(bet.target, []) if g.match_id == bet.match_id), None)
            if game is None:
                if now - bet.placed_at > BET_EXPIRES:
                    self._settle(bet, "refunded", state, changes, now)
                continue
            if game.remake:
                status = "refunded"
            else:
                status = "won" if game.win == (bet.pick == "win") else "lost"
            self._settle(bet, status, state, changes, now)
            settled.setdefault(bet.match_id, []).append((bet, status))

        for bets in settled.values():
            target = bets[0][0].target
            game = next(g for g in all_games[target] if g.match_id == bets[0][0].match_id)
            parts = []
            for bet, status in bets:
                verb = {"won": f"levou {bet.amount * 2}", "lost": f"perdeu {bet.amount}",
                        "refunded": f"recebeu {bet.amount} de volta"}[status]
                parts.append(f"{_name(squad, bet.bettor)} {verb}")
            result = "remake" if game.remake else ("vitória" if game.win else "derrota")
            events.append(self._event(
                "bet", now, [target, *(b.bettor for b, _ in bets)],
                f"Apostas na partida de {_name(squad, target)} ({game.champion}): {result}",
                " · ".join(parts) + " moedas",
            ))

    def _settle(self, bet: Bet, status: str, state: dict[str, Any], changes: Changes, now: datetime) -> None:
        changes[("bets", bet.id, "status")] = status
        changes[("bets", bet.id, "settledAt")] = now
        payout = {"won": bet.amount * 2, "refunded": bet.amount}.get(status, 0)
        if payout:
            key = ("wallets", bet.bettor)
            previous = changes.get(key)
            if isinstance(previous, Increment):
                changes[key] = Increment(previous.amount + payout)
            elif isinstance(previous, int):
                changes[key] = previous + payout
            else:
                changes[key] = Increment(payout)

    # ----- Liga, meta e virada da temporada -----

    def _season(
        self, squad_id: str, squad: Squad, state: dict[str, Any], all_games: GamesByUid, now: datetime,
        changes: Changes, events: list[FeedEvent], notes: list[Notification],
    ) -> None:
        current = stats.season_of(now)
        stored = state.get("season")
        extras_all: dict[str, dict[str, int]] = state.get("leagueExtras", {})

        if stored and stored != current:
            standings = stats.league(all_games, stored, extras_all.get(stored, {}))
            start, end = stats.season_bounds(stored)
            points = {s.uid: s.points for s in standings}
            for uid in squad.member_uids:
                month = stats.month_stats(between(all_games.get(uid, []), start, end), points.get(uid, 0))
                changes[("archive", stored, uid)] = _dump(month)
                wallet = changes.get(("wallets", uid))
                if isinstance(wallet, int):
                    changes[("wallets", uid)] = wallet + MONTHLY_ALLOWANCE
                elif isinstance(wallet, Increment):
                    changes[("wallets", uid)] = Increment(wallet.amount + MONTHLY_ALLOWANCE)
                else:
                    changes[("wallets", uid)] = Increment(MONTHLY_ALLOWANCE)
            if standings and standings[0].points > 0:
                champ = standings[0]
                changes[("hallOfFame",)] = ArrayAdd((_dump(HallOfFameEntry(
                    season=stored, uid=champ.uid, points=champ.points)),))
                title = f"{_name(squad, champ.uid)} é o campeão da liga de {stats.season_label(stored)}"
                body = f"{champ.points} pontos em {champ.games} partidas. Entrou para o Hall da Fama."
                events.append(self._event("season", now, [champ.uid], title, body))
                notes.append((squad.member_uids, f"🏆 {title}", body, {"type": "season", "squadId": squad_id}))
            for old in extras_all:
                if old < stats.previous_season(stored):
                    changes[("leagueExtras", old)] = DELETE

        changes[("season",)] = current
        extras = dict(extras_all.get(current, {}))
        for (field, *rest), value in list(changes.items()):  # pontos desta rodada (duelos)
            if field == "leagueExtras" and rest[:1] == [current] and isinstance(value, Increment):
                extras[rest[1]] = extras.get(rest[1], 0) + value.amount
        standings = stats.league({uid: all_games.get(uid, []) for uid in squad.member_uids}, current, extras)
        changes[("league",)] = _dump(League(season=current, standings=standings))

        old_goal = state.get("goal") or {}
        target = old_goal.get("target") if old_goal.get("season") == current else None
        target = target or stats.goal_target(len(squad.member_uids))
        wins = sum(s.wins for s in standings)
        reached = old_goal.get("reachedAt") if old_goal.get("season") == current else None
        if reached is None and wins >= target:
            reached = now
            label = stats.season_label(current)
            changes[("badges",)] = ArrayAdd((_dump(Badge(
                season=current, key="goal", title=f"Meta de {label.split()[0].lower()}", earned_at=now)),))
            title = f"Meta do mês cumprida: {target} vitórias!"
            events.append(self._event("goal", now, list(squad.member_uids), title,
                                      f"O squad ganhou o emblema “Meta de {label.split()[0].lower()}”."))
            notes.append((squad.member_uids, f"🎯 {title}", f"{squad.name} ganhou um emblema novo.",
                          {"type": "goal", "squadId": squad_id}))
        changes[("goal",)] = _dump(Goal(season=current, target=target, wins=wins, reached_at=reached))

    # ================= Ações dos membros =================

    async def _squad_of(self, user: AuthUser, squad_id: str) -> Squad:
        squad = await self._store.get_squad(squad_id)
        if squad is None or user.uid not in squad.member_uids:
            raise SquadNotFoundError()
        return squad

    async def react(self, user: AuthUser, squad_id: str, event_id: str, reaction: str) -> None:
        """Liga ou desliga a reação (tocar de novo tira)."""
        await self._squad_of(user, squad_id)
        event = (await self._life.get_feed(squad_id)).get("events", {}).get(event_id)
        if event is None:
            raise SquadActionError("ITEM_NOT_FOUND")
        mine = user.uid in event.get("reactions", {}).get(reaction, [])
        op = ArrayRemove if mine else ArrayAdd
        await self._life.update_feed(squad_id, {("events", event_id, "reactions", reaction): op((user.uid,))})

    async def comment(self, user: AuthUser, squad_id: str, event_id: str, text: str) -> Comment:
        squad = await self._squad_of(user, squad_id)
        event = (await self._life.get_feed(squad_id)).get("events", {}).get(event_id)
        if event is None:
            raise SquadActionError("ITEM_NOT_FOUND")
        if len(event.get("comments", [])) >= MAX_COMMENTS:
            raise SquadActionError("NOT_ALLOWED")
        comment = Comment(id=_new_id(), uid=user.uid, text=text.strip(), at=self._clock())
        await self._life.update_feed(squad_id, {("events", event_id, "comments"): ArrayAdd((_dump(comment),))})
        others = [u for u in event.get("uids", []) if u != user.uid and u in squad.members]
        if others:
            await self._notifier.notify(
                others, title=f"{_name(squad, user.uid)} comentou: {event.get('title', '')}"[:120],
                body=comment.text, data={"type": "feed", "squadId": squad_id},
            )
        return comment

    async def create_duel(self, user: AuthUser, squad_id: str, request: DuelRequest) -> Duel:
        squad = await self._squad_of(user, squad_id)
        if request.opponent_uid == user.uid or request.opponent_uid not in squad.members:
            raise SquadActionError("NOT_ALLOWED")
        state = await self._life.get_state(squad_id)
        open_duels = [
            d for d in (Duel.model_validate(raw) for raw in state.get("duels", {}).values())
            if d.status in ("pending", "active") and user.uid in (d.challenger, d.opponent)
        ]
        if len(open_duels) >= MAX_OPEN_DUELS:
            raise SquadActionError("NOT_ALLOWED")
        now = self._clock()
        duel = Duel(id=_new_id(), challenger=user.uid, opponent=request.opponent_uid, metric=request.metric,
                    days=request.days, status="pending", created_at=now)
        title = f"{_name(squad, user.uid)} desafiou {_name(squad, request.opponent_uid)} para um duelo"
        body = f"{DUEL_METRICS[request.metric].capitalize()} em {request.days} dia{'s' if request.days > 1 else ''}"
        event = self._event("duel", now, [user.uid, request.opponent_uid], title, body)
        await self._write(squad_id, {("duels", duel.id): _dump(duel)}, [event], state.get("feedIndex", {}), now)
        await self._notifier.notify([request.opponent_uid], title=f"{_name(squad, user.uid)} te desafiou!",
                                    body=f"{body}. Aceita?", data={"type": "duel", "squadId": squad_id})
        return duel

    async def answer_duel(self, user: AuthUser, squad_id: str, duel_id: str, accept: bool) -> Duel:
        squad = await self._squad_of(user, squad_id)
        state = await self._life.get_state(squad_id)
        raw = state.get("duels", {}).get(duel_id)
        if raw is None:
            raise SquadActionError("ITEM_NOT_FOUND")
        duel = Duel.model_validate(raw)
        if duel.opponent != user.uid or duel.status != "pending":
            raise SquadActionError("NOT_ALLOWED")
        now = self._clock()
        if not accept:
            duel = duel.model_copy(update={"status": "declined"})
            await self._life.update_state(squad_id, {("duels", duel_id, "status"): "declined"})
            await self._notifier.notify([duel.challenger], title=f"{_name(squad, user.uid)} recusou o duelo",
                                        body="Arregou.", data={"type": "duel", "squadId": squad_id})
            return duel
        start_lp = await self._current_lp(squad_id, squad, [duel.challenger, duel.opponent])
        duel = duel.model_copy(update={
            "status": "active", "starts_at": now, "ends_at": now + timedelta(days=duel.days),
            "start_lp": start_lp, "progress": {duel.challenger: None, duel.opponent: None},
        })
        event = self._event("duel", now, [duel.challenger, duel.opponent],
                            f"{_name(squad, user.uid)} aceitou o duelo contra {_name(squad, duel.challenger)}",
                            f"{DUEL_METRICS[duel.metric].capitalize()} até {duel.ends_at:%d/%m}")
        await self._write(squad_id, {("duels", duel_id): _dump(duel)}, [event], state.get("feedIndex", {}), now)
        await self._notifier.notify([duel.challenger], title=f"{_name(squad, user.uid)} aceitou o duelo!",
                                    body="Valendo.", data={"type": "duel", "squadId": squad_id})
        return duel

    async def _current_lp(self, squad_id: str, squad: Squad, uids: list[str]) -> dict[str, int | None]:
        """PDL absoluto agora, do ranking mais recente (atualizado de hora em hora)."""
        from app.periods import default_period, period_id

        period = squad.period or default_period(self._clock())
        ranking = await self._store.get_ranking(squad_id, period_id(period))
        entries = {e.uid: e for e in ranking.entries} if ranking else {}
        return {uid: absolute_lp(entries[uid].current) if uid in entries and entries[uid].current else None
                for uid in uids}

    async def set_duel_title(self, user: AuthUser, squad_id: str, duel_id: str, text: str) -> SquadTitle:
        """Quem ganhou o duelo escolhe o título de quem perdeu (vale 7 dias)."""
        squad = await self._squad_of(user, squad_id)
        state = await self._life.get_state(squad_id)
        raw = state.get("duels", {}).get(duel_id)
        if raw is None:
            raise SquadActionError("ITEM_NOT_FOUND")
        duel = Duel.model_validate(raw)
        if duel.status != "done" or duel.winner != user.uid or duel.title_set:
            raise SquadActionError("NOT_ALLOWED")
        loser = duel.opponent if duel.winner == duel.challenger else duel.challenger
        now = self._clock()
        title = SquadTitle(text=re.sub(r"\s+", " ", text).strip(), by=user.uid,
                           reason=f"Perdeu o duelo para {_name(squad, user.uid)}",
                           until=now + timedelta(days=TITLE_DAYS))
        event = self._event("duel", now, [loser, user.uid],
                            f"{_name(squad, loser)} agora é “{title.text}”",
                            f"Título dado por {_name(squad, user.uid)} depois do duelo. Vale {TITLE_DAYS} dias.")
        await self._write(squad_id, {("titles", loser): _dump(title), ("duels", duel_id, "titleSet"): True},
                          [event], state.get("feedIndex", {}), now)
        await self._notifier.notify([loser], title=f"Você agora é “{title.text}”",
                                    body=f"Presente de {_name(squad, user.uid)} por {TITLE_DAYS} dias.",
                                    data={"type": "duel", "squadId": squad_id})
        return title

    # ----- Jogando agora -----

    async def _active_game(self, puuid: str) -> dict[str, Any] | None:
        async def fetch() -> dict[str, Any] | None:
            try:
                return await self._riot.get_active_game(puuid)
            except NotFoundError:
                return None  # não está em partida

        return (await self._cache.get_or_set(f"live:{puuid}", LIVE_TTL_S, fetch)).value

    async def _live_games(self, squad: Squad) -> list[tuple[LiveGame, dict[str, Any]]]:
        semaphore = asyncio.Semaphore(5)
        champions = (await self._ddragon.load()).champions
        now = self._clock()

        async def one(uid: str) -> tuple[LiveGame, dict[str, Any]] | None:
            member = squad.members[uid]
            async with semaphore:
                try:
                    raw = await self._active_game(member.puuid)
                except RiotError as e:
                    logger.warning("Ao vivo: sem resposta para %s (%s)", member.puuid, e)
                    return None
            if raw is None:
                return None
            me = next((p for p in raw.get("participants", []) if p.get("puuid") == member.puuid), {})
            champion = champions.get(me.get("championId", -1))
            started_ms = raw.get("gameStartTime") or 0
            started = datetime.fromtimestamp(started_ms / 1000, UTC) if started_ms else None
            queue = raw.get("gameQueueConfigId", 0)
            game = LiveGame(
                uid=uid, match_id=f"{raw.get('platformId', 'BR1')}_{raw.get('gameId')}", queue=queue,
                queue_label=QUEUE_LABELS.get(queue, "Outra fila"), champion_name=champion.name if champion else None,
                started_at=started,
                bets_open=queue in (SOLO, FLEX) and (started is None or now - started <= BET_WINDOW),
            )
            return game, raw

        found = await asyncio.gather(*(one(uid) for uid in squad.member_uids))
        return [f for f in found if f is not None]

    async def live(self, user: AuthUser, squad_id: str) -> LiveResponse:
        squad = await self._squad_of(user, squad_id)
        games = [g for g, _ in await self._live_games(squad)]
        return LiveResponse(games=games, checked_at=self._clock())

    async def place_bet(self, user: AuthUser, squad_id: str, request: BetRequest) -> Bet:
        squad = await self._squad_of(user, squad_id)
        if request.target_uid == user.uid or request.target_uid not in squad.members:
            raise SquadActionError("NOT_ALLOWED")
        live = {g.uid: (g, raw) for g, raw in await self._live_games(squad)}
        game, raw = live.get(request.target_uid, (None, {}))
        if game is None or game.match_id != request.match_id or not game.bets_open:
            raise SquadActionError("BETS_CLOSED")
        me = squad.members[user.uid]
        if any(p.get("puuid") == me.puuid for p in raw.get("participants", [])):
            raise SquadActionError("NOT_ALLOWED")  # está na mesma partida
        state = await self._life.get_state(squad_id)
        bets = [Bet.model_validate(b) for b in state.get("bets", {}).values()]
        if any(b.bettor == user.uid and b.match_id == request.match_id for b in bets):
            raise SquadActionError("NOT_ALLOWED")
        balance = wallet_of(state, user.uid)
        if request.amount > balance:
            raise SquadActionError("NOT_ENOUGH_COINS")
        now = self._clock()
        bet = Bet(id=_new_id(), bettor=user.uid, target=request.target_uid, match_id=request.match_id,
                  champion_name=game.champion_name or "?", pick=request.pick, amount=request.amount, placed_at=now)
        wallet = (Increment(-request.amount) if user.uid in state.get("wallets", {})
                  else START_COINS - request.amount)
        await self._life.update_state(squad_id, {("bets", bet.id): _dump(bet), ("wallets", user.uid): wallet})
        return bet

    async def call(self, user: AuthUser, squad_id: str, mode: CallMode) -> None:
        """Chama o squad para jogar: push para os outros + evento no feed."""
        squad = await self._squad_of(user, squad_id)
        state = await self._life.get_state(squad_id)
        now = self._clock()
        last = state.get("calls", {}).get(user.uid)
        if last is not None and now - last < CALL_COOLDOWN:
            raise SquadActionError("TOO_SOON")
        name = _name(squad, user.uid)
        title = f"{name} está chamando pra {CALL_LABELS[mode]}!"
        event = self._event("call", now, [user.uid], title, "Quem topa?")
        await self._write(squad_id, {("calls", user.uid): now}, [event], state.get("feedIndex", {}), now)
        others = [u for u in squad.member_uids if u != user.uid]
        await self._notifier.notify(others, title=title, body=f"Bora? ({squad.name})",
                                    data={"type": "call", "squadId": squad_id})

    # ----- Retrospectiva -----

    async def wrapped(self, user: AuthUser, squad_id: str, period: str) -> Wrapped:
        """`period`: "2026-12" (um mês) ou "2026" (o ano)."""
        squad = await self._squad_of(user, squad_id)
        if not re.fullmatch(r"\d{4}(-(0[1-9]|1[0-2]))?", period):
            raise SquadActionError("NOT_ALLOWED")
        state = await self._life.get_state(squad_id)
        puuids = {m.puuid: uid for uid, m in squad.members.items()}
        logs = await self._store.get_match_logs(list(puuids))
        by_puuid = await self.games(logs)
        all_games = {uid: by_puuid.get(p, []) for p, uid in puuids.items()}
        archive: dict[str, dict[str, Any]] = state.get("archive", {})
        extras: dict[str, dict[str, int]] = state.get("leagueExtras", {})
        current = stats.season_of(self._clock())

        if len(period) == 7:
            seasons, label = [period], stats.season_label(period)
        else:
            seasons = [f"{period}-{m:02d}" for m in range(1, 13) if f"{period}-{m:02d}" <= current]
            label = period

        per_uid: dict[str, list[MonthStats]] = {uid: [] for uid in squad.member_uids}
        ranges: list[tuple[datetime, datetime]] = []
        for season in seasons:
            start, end = stats.season_bounds(season)
            stored = archive.get(season)
            if stored:
                for uid in squad.member_uids:
                    if uid in stored:
                        per_uid[uid].append(MonthStats.model_validate(stored[uid]))
            else:
                standings = stats.league(all_games, season, extras.get(season, {}))
                points = {s.uid: s.points for s in standings}
                for uid in squad.member_uids:
                    per_uid[uid].append(stats.month_stats(between(all_games[uid], start, end), points.get(uid, 0)))
            ranges.append((start, end))

        members = []
        for uid, months in per_uid.items():
            total = stats.merge_months(months)
            members.append(WrappedMember(
                uid=uid, games=total.games, wins=total.wins, kills=total.kills, deaths=total.deaths,
                assists=total.assists, hours=round(total.minutes / 60, 1), minutes=total.minutes, pentas=total.pentas,
                league_points=total.league_points, champions=total.champions, best_game=total.best_game,
                fun_fact=stats.fun_fact(total),
            ))
        members.sort(key=lambda m: (-m.games, m.uid))

        champions: Counter[str] = Counter()
        for m in members:
            champions.update({c.name: c.games for c in m.champions})
        in_range = {uid: [g for g in games if any(s <= g.played_at < e for s, e in ranges)]
                    for uid, games in all_games.items()}
        # Só é "melhor dupla" quem ganha pelo menos metade: a única dupla do
        # squad não vira a melhor com 1 vitória em 3.
        duos = [d for d in stats.duo_stats(in_range) if d.games >= 3 and d.wins * 2 >= d.games]
        best_duo = max(duos, key=lambda d: (d.wins / d.games, d.games)) if duos else None
        active = [m for m in members if m.games]
        squad_stats = WrappedSquad(
            games=sum(m.games for m in members), wins=sum(m.wins for m in members),
            hours=round(sum(m.hours for m in members), 1), minutes=sum(m.minutes for m in members),
            pentas=sum(m.pentas for m in members),
            top_champion=stats.ChampionCount(name=champions.most_common(1)[0][0],
                                             games=champions.most_common(1)[0][1]) if champions else None,
            best_duo=best_duo,
            mvp_uid=max(active, key=lambda m: (m.league_points, m.wins)).uid if active else None,
        )
        return Wrapped(
            label=label, squad=squad_stats, members=members,
            tracked_since=state.get("trackedSince") or first_game_at(all_games),
        )
