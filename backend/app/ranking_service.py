"""Ranking de cada squad no período definido pelo líder (semana por padrão).

Pontos = PDL ganho na Solo/Duo + bônus das vitórias com Ciências.

Rodado por uma tarefa agendada (POST /jobs/refresh-rankings) e quando um membro
abre o squad (POST /squads/{id}/refresh):
atualiza o período em andamento, avisa promoções e, quando o período acaba,
fecha o resultado, dá os troféus do pódio e começa o próximo (se repetir).
"""

import asyncio
import logging
from collections.abc import Awaitable, Callable
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta

from app import mappers
from app.auth import AuthUser
from app.cache import TTLCache
from app.config import Settings
from app.errors import NotSquadOwnerError, RiotError, SquadNotFoundError
from app.models import (
    Podium, RankedEntry, RankingEntry, RankSnapshot, ScienceWin, Squad, SquadPeriod, SquadPeriodRequest, Trophy,
    WeeklyRanking,
)
from app.notifier import Notifier
from app.periods import custom_period, default_period, next_period, period_id, preset_period
from app.ranking import absolute_lp, rank_step
from app.riot_client import RiotClient
from app.social.games import SOLO, Game, counted, science_wins_from_log
from app.social.service import LifeService, period_extras
from app.store import Store

logger = logging.getLogger(__name__)

# Chamadas simultâneas à Riot (dev key: 20 por segundo).
_CONCURRENCY = 5
PODIUM_SIZE = 3
# Abrir o squad só refaz o ranking se ele tiver mais que isto.
MEMBER_REFRESH_EVERY = timedelta(minutes=10)

# Lê as partidas novas (o registro do bônus) destes PUUIDs; None = de todos.
Collect = Callable[[set[str] | None], Awaitable[int]]

_TIER_NAMES = {
    "IRON": "Ferro", "BRONZE": "Bronze", "SILVER": "Prata", "GOLD": "Ouro",
    "PLATINUM": "Platina", "EMERALD": "Esmeralda", "DIAMOND": "Diamante",
    "MASTER": "Mestre", "GRANDMASTER": "Grão-Mestre", "CHALLENGER": "Desafiante",
}


def rank_label(entry: RankedEntry) -> str:
    name = _TIER_NAMES[entry.tier]
    return name if entry.tier in ("MASTER", "GRANDMASTER", "CHALLENGER") else f"{name} {entry.division}"


@dataclass(frozen=True, slots=True)
class _Fetched:
    """Elo atual de cada PUUID. `failed`: a Riot não respondeu para esses."""
    current: dict[str, RankedEntry | None]
    failed: set[str]


def build_entries(
    squad: Squad,
    starts: dict[str, RankSnapshot],
    current: dict[str, RankedEntry | None],
    wins: dict[str, list[ScienceWin]] | None = None,
    period: SquadPeriod | None = None,
    games: dict[str, list[Game]] | None = None,
) -> list[RankingEntry]:
    """Monta e ORDENA o ranking: mais pontos primeiro; sem ranque por último.

    Vitória com Ciência só conta dentro do período e depois do retrato de
    quem entrou no meio dele.

    `games`: as partidas do período por uid, de onde sai a contagem (a mesma do
    desafio, do mural e das medalhas). Sem elas, vale a diferença de vitórias e
    derrotas da Solo/Duo na Riot.
    """
    entries = []
    for uid in squad.member_uids:
        member = squad.members[uid]
        now = current.get(member.puuid)
        snapshot = starts.get(member.puuid)
        start = snapshot.entry if snapshot else None
        both = now is not None and start is not None
        lp_delta = absolute_lp(now) - absolute_lp(start) if both else None  # type: ignore[arg-type]
        played = counted((games or {}).get(uid, []))
        league_games = (now.wins + now.losses) - (start.wins + start.losses) if both else 0  # type: ignore[union-attr]
        valid_wins = sorted(
            (w for w in (wins or {}).get(member.puuid, [])
             if snapshot is not None and w.played_at >= snapshot.taken_at
             and (period is None or period.starts_at <= w.played_at < period.ends_at)),
            key=lambda w: w.played_at,
        )
        bonus = sum(w.bonus for w in valid_wins)
        entries.append(RankingEntry(
            uid=uid, display_name=member.display_name, riot_id=member.riot_id,
            profile_icon_url=member.profile_icon_url, current=now, lp_delta=lp_delta,
            games=len(played) or league_games,
            solo_games=sum(1 for g in played if g.queue == SOLO) if played else None,
            bonus=bonus, points=lp_delta + bonus if lp_delta is not None else None, science_wins=valid_wins,
        ))
    return sorted(entries, key=lambda e: (e.points is None, -(e.points or 0), e.riot_id.game_name.casefold()))


def podium_of(ranking: WeeklyRanking) -> list[RankingEntry]:
    """Até 3 primeiros, só quem terminou com pontos positivos."""
    return [e for e in ranking.entries if e.points and e.points > 0][:PODIUM_SIZE]


class RankingService:
    def __init__(
        self,
        store: Store,
        riot: RiotClient,
        cache: TTLCache,
        settings: Settings,
        notifier: Notifier,
        clock: Callable[[], datetime] = lambda: datetime.now(UTC),
        life: LifeService | None = None,
    ) -> None:
        self._store = store
        self._riot = riot
        self._cache = cache
        self._s = settings
        self._notifier = notifier
        self._clock = clock
        self._life = life
        # Uma atualização por vez: duas juntas comparariam com o mesmo ranking
        # anterior e repetiriam os avisos e os eventos do feed.
        self._lock = asyncio.Lock()

    async def refresh(self, only: str | None = None, collect: Collect | None = None) -> int:
        """Atualiza o ranking de todos os squads (ou só de `only`), lendo antes
        as partidas novas com `collect`. Devolve quantos."""
        async with self._lock:
            await self._collect(collect, None)
            return await self._refresh(only)

    async def refresh_for_member(self, user: AuthUser, squad_id: str, collect: Collect | None = None) -> bool:
        """Um membro abriu o squad: atualiza só ele, se o ranking estiver velho.
        Devolve se atualizou."""
        async with self._lock:
            # Tudo dentro da trava: quem esperou por outra atualização já acha o ranking novo.
            squad = await self._store.get_squad(squad_id)
            if squad is None or user.uid not in squad.member_uids:
                raise SquadNotFoundError()
            if squad.period is not None:
                latest = await self._store.get_ranking(squad_id, period_id(squad.period))
                closed = latest is not None and latest.final and not squad.period.repeat
                if closed or (latest is not None and self._clock() - latest.updated_at < MEMBER_REFRESH_EVERY):
                    return False
            await self._collect(collect, {m.puuid for m in squad.members.values()})
            await self._refresh(squad_id)
            return True

    @staticmethod
    async def _collect(collect: Collect | None, puuids: set[str] | None) -> None:
        if collect is None:
            return
        try:
            await collect(puuids)
        except Exception:  # o ranking (PDL) atualiza mesmo se o bônus falhar
            logger.exception("Bônus das Ciências falhou")

    async def _refresh(self, only: str | None) -> int:
        """Todos os squads, ou só `only`.

        Pode rodar de novo sem estragos (a tarefa agendada tenta outra vez se
        a resposta não chegar): período já fechado é pulado, e o retrato do
        começo não é sobrescrito.
        """
        now = self._clock()
        if only is None:
            squads = await self._store.list_squads()
        else:
            squad = await self._store.get_squad(only)
            squads = [(only, squad)] if squad is not None else []
        puuids = self._puuids(squads)
        fetched = await self._fetch(puuids)
        # Um documento por jogador (o registro do bônus): vitórias com Ciência
        # para os pontos e as partidas para a vida do squad.
        logs = await self._store.get_match_logs(puuids)
        wins = {p: w for p, log in logs.items() if (w := science_wins_from_log(log))}
        games = await self._life.games(logs) if self._life else {}

        for squad_id, squad in squads:
            period = squad.period
            if period is None:
                period = default_period(now)
                await self._store.save_period(squad_id, period)
            while now >= period.ends_at:
                await self._close(squad_id, squad, period, fetched, wins, games, now)
                if not period.repeat:
                    break
                period = next_period(period)
                await self._store.save_period(squad_id, period)
            if now >= period.ends_at or now < period.starts_at:
                continue  # acabou sem repetir, ou ainda não começou

            pid = period_id(period)
            starts = await self._starts(pid, squad, fetched, now)
            previous = await self._store.get_ranking(squad_id, pid)
            in_period = self._in_period(squad, period, starts, games)
            ranking = WeeklyRanking(
                period_id=pid, starts_at=period.starts_at, ends_at=period.ends_at, updated_at=now, final=False,
                entries=build_entries(
                    squad, starts, self._with_fallback(fetched, previous, squad), wins, period, in_period,
                ),
                **self._extras(squad_id, pid, in_period, final=False),
            )
            await self._store.save_ranking(squad_id, ranking)
            await self._notify_promotions(squad_id, squad, previous, ranking)
            if self._life is not None:
                try:
                    await self._life.after_refresh(squad_id, squad, ranking, previous, self._by_uid(squad, games), now)
                except Exception:  # a vida do squad nunca derruba o ranking
                    logger.exception("Vida do squad %s falhou", squad_id)
        return len(squads)

    @staticmethod
    def _by_uid(squad: Squad, games: dict[str, list[Game]]) -> dict[str, list[Game]]:
        return {uid: games.get(m.puuid, []) for uid, m in squad.members.items() if uid in squad.member_uids}

    def _in_period(
        self, squad: Squad, period: SquadPeriod, starts: dict[str, RankSnapshot], games: dict[str, list[Game]],
    ) -> dict[str, list[Game]]:
        """As partidas do período por uid, depois do retrato de quem entrou no
        meio (a mesma regra das vitórias com Ciência)."""
        in_period: dict[str, list[Game]] = {}
        for uid, member_games in self._by_uid(squad, games).items():
            snapshot = starts.get(squad.members[uid].puuid)
            since = max(period.starts_at, snapshot.taken_at) if snapshot else period.ends_at
            in_period[uid] = [g for g in member_games if since <= g.played_at < period.ends_at]
        return in_period

    def _extras(
        self, squad_id: str, pid: str, in_period: dict[str, list[Game]], final: bool,
    ) -> dict[str, object]:
        """Medalhas, mural e desafio do período."""
        return period_extras(squad_id, pid, in_period, final) if self._life is not None else {}

    async def close_week(self) -> int:
        """Compatibilidade com a tarefa antiga: o fechamento agora é no refresh."""
        return await self.refresh()

    async def set_period(self, user: AuthUser, squad_id: str, request: SquadPeriodRequest) -> SquadPeriod:
        """O líder define o período. O período em andamento acaba SEM troféus."""
        squad = await self._store.get_squad(squad_id)
        if squad is None or user.uid not in squad.member_uids:
            raise SquadNotFoundError()
        if squad.owner_uid != user.uid:
            raise NotSquadOwnerError()
        now = self._clock()
        if request.length == "custom":
            if request.starts_at is None or request.ends_at is None:
                raise ValueError("informe o começo e o fim")
            period = custom_period(request.starts_at, request.ends_at, now, request.repeat)
        else:
            period = preset_period(request.length, now, request.repeat)

        old = squad.period
        if old is not None and old.starts_at <= now < old.ends_at and period_id(old) != period_id(period):
            previous = await self._store.get_ranking(squad_id, period_id(old))
            if previous is not None and not previous.final:
                await self._store.delete_ranking(squad_id, period_id(old))
        await self._store.save_period(squad_id, period)
        await self.refresh(only=squad_id)
        return period

    async def _close(
        self, squad_id: str, squad: Squad, period: SquadPeriod, fetched: _Fetched,
        wins: dict[str, list[ScienceWin]], games: dict[str, list[Game]], now: datetime,
    ) -> None:
        pid = period_id(period)
        previous = await self._store.get_ranking(squad_id, pid)
        if previous is not None and previous.final:
            return  # já fechado (e o pódio já dado)
        # Quem entrou sem retrato fica com delta 0 (o elo de agora).
        starts = await self._starts(pid, squad, fetched, now)
        in_period = self._in_period(squad, period, starts, games)
        ranking = WeeklyRanking(
            period_id=pid, starts_at=period.starts_at, ends_at=period.ends_at, updated_at=now, final=True,
            entries=build_entries(
                squad, starts, self._with_fallback(fetched, previous, squad), wins, period, in_period,
            ),
            **self._extras(squad_id, pid, in_period, final=True),
        )
        await self._store.save_ranking(squad_id, ranking)
        top = podium_of(ranking)
        if top:
            await self._store.add_podium(
                squad_id,
                Podium(period_id=pid, starts_at=period.starts_at, ends_at=period.ends_at,
                       places=[e.uid for e in top], points=[e.points or 0 for e in top]),
                {e.uid: Trophy(squad_id=squad_id, squad_name=squad.name, period_id=pid, ends_at=period.ends_at,
                               place=i + 1, points=e.points or 0) for i, e in enumerate(top)},
            )
        await self._notify_winner(squad_id, squad, ranking)
        if self._life is not None:
            try:
                await self._life.after_close(squad_id, squad, ranking, now)
            except Exception:
                logger.exception("Fechamento da vida do squad %s falhou", squad_id)

    # ---------- Riot ----------

    @staticmethod
    def _puuids(squads: list[tuple[str, Squad]]) -> list[str]:
        return sorted({m.puuid for _, squad in squads for m in squad.members.values()})

    async def _fetch(self, puuids: list[str]) -> _Fetched:
        semaphore = asyncio.Semaphore(_CONCURRENCY)
        current: dict[str, RankedEntry | None] = {}
        failed: set[str] = set()

        async def one(puuid: str) -> None:
            async with semaphore:
                try:
                    # Mesma chave de cache da busca de perfil: reaproveita.
                    raw = await self._cache.get_or_set(
                        f"ranked:{puuid}", self._s.ttl_ranked_s, lambda: self._riot.get_league_entries(puuid),
                    )
                    current[puuid] = mappers.to_ranked(raw.value).solo
                except RiotError as e:
                    logger.warning("Ranking: sem elo de %s (%s)", puuid, e)
                    failed.add(puuid)

        await asyncio.gather(*(one(p) for p in puuids))
        return _Fetched(current, failed)

    async def _starts(self, pid: str, squad: Squad, fetched: _Fetched, now: datetime) -> dict[str, RankSnapshot]:
        """Retratos do começo do período. Quem não tem (entrou no meio) ganha
        um retrato agora: começa do zero, sem contar o que fez antes.

        Quem começou sem ranque passa a contar do primeiro elo que aparecer
        (fim das partidas de posicionamento); sem isso, ficaria sem pontos até
        o período acabar. O `taken_at` não muda: as Ciências já feitas valem."""
        puuids = [m.puuid for m in squad.members.values() if m.puuid in fetched.current]
        starts = await self._store.get_snapshots(pid, puuids)
        missing = {
            p: RankSnapshot(entry=fetched.current[p], taken_at=now)
            for p in puuids if p not in starts and p not in fetched.failed
        }
        placed = {
            p: snapshot.model_copy(update={"entry": fetched.current[p]})
            for p, snapshot in starts.items() if snapshot.entry is None and fetched.current.get(p) is not None
        }
        if changed := missing | placed:
            await self._store.save_snapshots(pid, changed)
            starts.update(changed)
        return starts

    @staticmethod
    def _with_fallback(
        fetched: _Fetched, previous: WeeklyRanking | None, squad: Squad,
    ) -> dict[str, RankedEntry | None]:
        """Se a Riot falhou para alguém, mantém o elo da atualização anterior
        (em vez de tirá-lo do ranking por um erro passageiro)."""
        current = dict(fetched.current)
        old = {e.uid: e.current for e in previous.entries} if previous else {}
        for uid, member in squad.members.items():
            if member.puuid in fetched.failed and uid in old:
                current[member.puuid] = old[uid]
        return current

    # ---------- Notificações ----------

    async def _notify_promotions(
        self, squad_id: str, squad: Squad, previous: WeeklyRanking | None, ranking: WeeklyRanking,
    ) -> None:
        if previous is None:
            return  # primeira atualização do período: não há com o que comparar
        before = {e.uid: e.current for e in previous.entries}
        for entry in ranking.entries:
            old = before.get(entry.uid)
            if entry.current and old and rank_step(entry.current) > rank_step(old):
                others = [uid for uid in squad.member_uids if uid != entry.uid]
                await self._notifier.notify(
                    others,
                    title=f"{entry.riot_id.game_name} subiu de elo!",
                    body=f"{entry.riot_id.game_name}#{entry.riot_id.tag_line} agora é "
                         f"{rank_label(entry.current)} ({squad.name}).",
                    data={"type": "promotion", "uid": entry.uid, "squadId": squad_id},
                )

    async def _notify_winner(self, squad_id: str, squad: Squad, ranking: WeeklyRanking) -> None:
        top = podium_of(ranking)
        if not top:
            return  # ninguém fez pontos: sem campeão
        winner = top[0]
        science = f" ({winner.bonus} das Ciências)" if winner.bonus else ""
        await self._notifier.notify(
            squad.member_uids,
            title=f"🏆 Campeão do período em {squad.name}",
            body=f"{winner.riot_id.game_name}#{winner.riot_id.tag_line} venceu com {winner.points} pontos{science}.",
            data={"type": "weekly_winner", "squadId": squad_id, "periodId": ranking.period_id},
        )
