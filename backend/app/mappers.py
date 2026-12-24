"""Camada anticorrupção: JSON da Riot (nomes deles) → modelos do contrato (nomes nossos).

Se a Riot renomear um campo, só este arquivo muda. O app nem fica sabendo.
"""

from dataclasses import dataclass
from datetime import UTC, datetime
from typing import Any

from app.ddragon import Champion, StaticData, champion_icon_url, item_icon_url
from app.models import (
    Item, Mastery, MatchDetail, MatchPlayer, MatchResult, MatchSummary, MatchTeam, QueueType, Ranked, RankedEntry,
    RiotId,
)

QUEUE_SOLO = "RANKED_SOLO_5x5"
QUEUE_FLEX = "RANKED_FLEX_SR"


def to_riot_id(account: dict[str, Any]) -> RiotId:
    # Usa a grafia oficial da Riot: quem buscou "fulano#br1" recebe "Fulano#BR1".
    return RiotId(game_name=account["gameName"], tag_line=account["tagLine"])


def to_ranked(entries: list[dict[str, Any]]) -> Ranked:
    by_queue = {e["queueType"]: e for e in entries}
    return Ranked(solo=_to_entry(by_queue.get(QUEUE_SOLO)), flex=_to_entry(by_queue.get(QUEUE_FLEX)))


def _to_entry(raw: dict[str, Any] | None) -> RankedEntry | None:
    if raw is None:
        return None
    return RankedEntry(
        tier=raw["tier"],
        division=raw["rank"],
        lp=raw["leaguePoints"],
        wins=raw["wins"],
        losses=raw["losses"],
    )


def to_masteries(
    raw: list[dict[str, Any]], champions: dict[int, Champion], version: str | None
) -> list[Mastery]:
    return [_to_mastery(m, champions.get(m["championId"]), version) for m in raw]


def _to_mastery(raw: dict[str, Any], champion: Champion | None, version: str | None) -> Mastery:
    return Mastery(
        champion_id=raw["championId"],
        champion_name=champion.name if champion else None,
        champion_icon_url=champion_icon_url(version, champion.image_id) if champion and version else None,
        level=raw["championLevel"],
        points=raw["championPoints"],
    )


# ---------- Partidas (match-v5) ----------

# queueId da Riot → fila nossa. Lista oficial: static.developer.riotgames.com/docs/lol/queues.json
_QUEUES: dict[int, QueueType] = {
    420: "RANKED_SOLO",
    440: "RANKED_FLEX",
    400: "NORMAL",  # escolha alternada
    430: "NORMAL",  # escolha às cegas
    480: "NORMAL",  # Swiftplay
    490: "NORMAL",  # Quickplay
    450: "ARAM",
    2400: "ARAM",   # ARAM: Mayhem
    1700: "ARENA",
    1710: "ARENA",
}


@dataclass(frozen=True, slots=True)
class ParticipantStats:
    champion_id: int
    kills: int
    deaths: int
    assists: int
    cs: int
    items: tuple[int, ...]  # 7 posições (item0..item6), 0 = vazio
    win: bool
    placement: int          # Arena: 1 a 8. Outros modos: 0
    # O que só o placar da partida mostra.
    game_name: str = ""
    tag_line: str = ""
    team_id: int = 0        # 100 (azul) ou 200 (vermelho)
    role: str = ""
    level: int = 0
    gold: int = 0
    damage: int = 0


@dataclass(frozen=True, slots=True)
class MatchRecord:
    """A partida reduzida ao que usamos: ~1% dos ~78 KB do JSON da Riot.

    É ISTO que vai para o cache, não o JSON cru. Guarda os 10 jogadores (por PUUID)
    para reaproveitar a mesma entrada quando dois amigos jogaram juntos.
    """
    match_id: str
    queue_id: int
    duration_seconds: int
    ended_at: datetime
    game_version: str
    remake: bool
    participants: dict[str, ParticipantStats]


def to_match_record(raw: dict[str, Any]) -> MatchRecord:
    info = raw["info"]
    players = info["participants"]
    return MatchRecord(
        match_id=raw["metadata"]["matchId"],
        queue_id=info["queueId"],
        duration_seconds=info["gameDuration"],  # em segundos (desde o patch 11.20)
        ended_at=datetime.fromtimestamp(info["gameEndTimestamp"] / 1000, tz=UTC),  # vem em ms
        game_version=info["gameVersion"],
        # Remake vale para a partida inteira: basta olhar o primeiro jogador.
        remake=bool(players and players[0].get("gameEndedInEarlySurrender", False)),
        participants={p["puuid"]: _to_stats(p) for p in players},
    )


def _to_stats(p: dict[str, Any]) -> ParticipantStats:
    return ParticipantStats(
        champion_id=p["championId"],
        kills=p["kills"],
        deaths=p["deaths"],
        assists=p["assists"],
        cs=p["totalMinionsKilled"] + p["neutralMinionsKilled"],
        items=tuple(p[f"item{i}"] for i in range(7)),
        win=p["win"],
        placement=p.get("placement", 0),
        game_name=p.get("riotIdGameName") or "",
        tag_line=p.get("riotIdTagline") or "",
        team_id=p.get("teamId", 0),
        role=p.get("teamPosition") or "",
        level=p.get("champLevel", 0),
        gold=p.get("goldEarned", 0),
        damage=p.get("totalDamageDealtToChampions", 0),
    )


def to_match_summary(record: MatchRecord, puuid: str, static: StaticData) -> MatchSummary:
    me = record.participants[puuid]  # o ID veio do histórico DESTE puuid: ele está na partida
    queue = _QUEUES.get(record.queue_id, "OTHER")
    champion = static.champions.get(me.champion_id)
    latest = static.latest
    items = _items(me, static.version_for_patch(record.game_version))

    return MatchSummary(
        match_id=record.match_id,
        queue=queue,
        result=_result(record.remake, me.win),
        placement=me.placement if queue == "ARENA" and me.placement > 0 else None,
        champion_id=me.champion_id,
        champion_name=champion.name if champion else None,
        champion_icon_url=champion_icon_url(latest, champion.image_id) if champion and latest else None,
        kills=me.kills,
        deaths=me.deaths,
        assists=me.assists,
        cs=me.cs,
        items=items[:6],
        trinket=items[6],
        duration_seconds=record.duration_seconds,
        played_at=record.ended_at,
    )


def _items(stats: ParticipantStats, version: str | None) -> list[Item | None]:
    """As 7 posições do inventário (a última é o amuleto); None = vazia."""
    return [
        Item(item_id=i, icon_url=item_icon_url(version, i) if version else None) if i else None for i in stats.items
    ]


_ROLE_ORDER = ("TOP", "JUNGLE", "MIDDLE", "BOTTOM", "UTILITY")


def to_match_detail(record: MatchRecord, puuid: str, static: StaticData) -> MatchDetail:
    arena = _QUEUES.get(record.queue_id) == "ARENA"
    item_version = static.version_for_patch(record.game_version)
    groups: dict[int, list[tuple[str, ParticipantStats]]] = {}
    for player_puuid, stats in record.participants.items():
        # Na Arena o teamId não separa os times: quem jogou junto divide a colocação.
        groups.setdefault(stats.placement if arena else stats.team_id, []).append((player_puuid, stats))

    def player(player_puuid: str, p: ParticipantStats) -> MatchPlayer:
        champion = static.champions.get(p.champion_id)
        items = _items(p, item_version)
        return MatchPlayer(
            riot_id=RiotId(game_name=p.game_name, tag_line=p.tag_line) if p.game_name else None,
            is_me=player_puuid == puuid,
            champion_name=champion.name if champion else None,
            champion_icon_url=(
                champion_icon_url(static.latest, champion.image_id) if champion and static.latest else None
            ),
            role=p.role, level=p.level, kills=p.kills, deaths=p.deaths, assists=p.assists, cs=p.cs,
            gold=p.gold, damage=p.damage, items=items[:6], trinket=items[6],
        )

    def team(placement: int, members: list[tuple[str, ParticipantStats]]) -> MatchTeam:
        ordered = sorted(
            members, key=lambda m: _ROLE_ORDER.index(m[1].role) if m[1].role in _ROLE_ORDER else len(_ROLE_ORDER),
        )
        return MatchTeam(
            result=_result(record.remake, members[0][1].win),
            placement=placement if arena and placement > 0 else None,
            kills=sum(p.kills for _, p in members), gold=sum(p.gold for _, p in members),
            players=[player(*m) for m in ordered],
        )

    def position(key: int) -> tuple[bool, int]:
        # Na Arena, por colocação; nos outros modos, o time de quem foi buscado primeiro.
        return (not arena and all(p != puuid for p, _ in groups[key]), key)

    return MatchDetail(
        match_id=record.match_id, teams=[team(key, groups[key]) for key in sorted(groups, key=position)],
    )


def _result(remake: bool, win: bool) -> MatchResult:
    if remake:
        return "REMAKE"
    return "WIN" if win else "LOSS"
