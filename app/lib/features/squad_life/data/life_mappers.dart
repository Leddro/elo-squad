import '../../../core/network/json.dart';
import '../../squads/data/models/ranking_dtos.dart';
import '../domain/entities/squad_life.dart';

/// Tradução Firestore/proxy → entidades, escrita à mão (camada anticorrupção).
///
/// Por que não DTOs gerados como no ranking? Estes documentos são MAPAS
/// (duelos, apostas, eventos por id) que o proxy atualiza campo a campo, e o
/// app só lê. Funções pequenas e tolerantes (campo faltando = padrão) evitam
/// que um documento a meio caminho derrube a tela inteira.

DateTime _date(Object? value) => const TimestampConverter().fromJson(value!);

DateTime? _dateOrNull(Object? value) => value == null ? null : _date(value);

int _int(Object? value) => (value as num?)?.toInt() ?? 0;

Json _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const <String, dynamic>{};

List<Json> _list(Object? value) =>
    value is List ? [for (final v in value) _map(v)] : const [];

SquadLife squadLifeFromJson(Json json) {
  final duels = [
    for (final d in _map(json['duels']).values) duelFromJson(_map(d)),
  ]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  final bets = [for (final b in _map(json['bets']).values) betFromJson(_map(b))]
    ..sort((a, b) => b.placedAt.compareTo(a.placedAt));
  final goal = json['goal'];
  return SquadLife(
    season: json['season'] as String?,
    league: [
      for (final s in _list(_map(json['league'])['standings']))
        LeagueStanding(
          uid: s['uid'] as String,
          points: _int(s['points']),
          games: _int(s['games']),
          wins: _int(s['wins']),
        ),
    ],
    goal: goal == null
        ? null
        : Goal(
            season: _map(goal)['season'] as String,
            target: _int(_map(goal)['target']),
            wins: _int(_map(goal)['wins']),
            reachedAt: _dateOrNull(_map(goal)['reachedAt']),
          ),
    duos: [for (final d in _list(json['duos'])) duoFromJson(d)],
    hallOfFame: [
      for (final h in _list(json['hallOfFame']))
        HallOfFameEntry(
          season: h['season'] as String,
          uid: h['uid'] as String,
          points: _int(h['points']),
        ),
    ],
    badges: [
      for (final b in _list(json['badges']))
        SquadBadge(
          season: b['season'] as String,
          key: b['key'] as String,
          title: b['title'] as String,
          earnedAt: _date(b['earnedAt']),
        ),
    ],
    wallets: {
      for (final MapEntry(:key, :value) in _map(json['wallets']).entries)
        key: _int(value),
    },
    duels: duels,
    bets: bets,
    titles: {
      for (final MapEntry(:key, :value) in _map(json['titles']).entries)
        key: SquadTitle(
          text: _map(value)['text'] as String,
          by: _map(value)['by'] as String?,
          reason: (_map(value)['reason'] as String?) ?? '',
          until: _date(_map(value)['until']),
        ),
    },
    trackedSince: _dateOrNull(json['trackedSince']),
  );
}

DuoStat duoFromJson(Json d) => DuoStat(
  a: d['a'] as String,
  b: d['b'] as String,
  games: _int(d['games']),
  wins: _int(d['wins']),
);

Duel duelFromJson(Json d) => Duel(
  id: d['id'] as String,
  challenger: d['challenger'] as String,
  opponent: d['opponent'] as String,
  metric: DuelMetric.fromWire(d['metric'] as String),
  days: _int(d['days']),
  status: DuelStatus.fromWire(d['status'] as String),
  createdAt: _date(d['createdAt']),
  startsAt: _dateOrNull(d['startsAt']),
  endsAt: _dateOrNull(d['endsAt']),
  progress: {
    for (final MapEntry(:key, :value) in _map(d['progress']).entries)
      key: (value as num?)?.toDouble(),
  },
  winner: d['winner'] as String?,
  titleSet: d['titleSet'] == true,
);

Bet betFromJson(Json b) => Bet(
  id: b['id'] as String,
  bettor: b['bettor'] as String,
  target: b['target'] as String,
  matchId: b['matchId'] as String,
  championName: (b['championName'] as String?) ?? '?',
  pick: b['pick'] == 'loss' ? BetPick.loss : BetPick.win,
  amount: _int(b['amount']),
  placedAt: _date(b['placedAt']),
  status: BetStatus.fromWire((b['status'] as String?) ?? 'open'),
  settledAt: _dateOrNull(b['settledAt']),
);

/// O documento life/feed: {"events": {id: evento}} → lista, mais novo primeiro.
List<FeedEvent> feedFromJson(Json json) =>
    [for (final e in _map(json['events']).values) feedEventFromJson(_map(e))]
      ..sort((a, b) => b.at.compareTo(a.at));

FeedEvent feedEventFromJson(Json e) {
  final reactions = _map(e['reactions']);
  return FeedEvent(
    id: e['id'] as String,
    type: FeedType.fromWire(e['type'] as String),
    at: _date(e['at']),
    uids: [for (final uid in (e['uids'] as List? ?? const [])) uid as String],
    title: e['title'] as String,
    body: (e['body'] as String?) ?? '',
    reactions: {
      for (final reaction in Reaction.values)
        if (reactions[reaction.wire] case final List uids when uids.isNotEmpty)
          reaction: [for (final uid in uids) uid as String],
    },
    comments: [
      for (final c in _list(e['comments']))
        FeedComment(
          id: c['id'] as String,
          uid: c['uid'] as String,
          text: c['text'] as String,
          at: _date(c['at']),
        ),
    ]..sort((a, b) => a.at.compareTo(b.at)),
  );
}

LiveGame liveGameFromJson(Json g) => LiveGame(
  uid: g['uid'] as String,
  matchId: g['matchId'] as String,
  queueLabel: g['queueLabel'] as String,
  championName: g['championName'] as String?,
  startedAt: _dateOrNull(g['startedAt']),
  betsOpen: g['betsOpen'] == true,
);

ChampionCount _champion(Json c) =>
    ChampionCount(name: c['name'] as String, games: _int(c['games']));

/// Servidor antigo só manda as horas, com uma casa decimal.
int _minutes(Json stats) => stats['minutes'] == null
    ? (((stats['hours'] as num?) ?? 0) * 60).round()
    : _int(stats['minutes']);

Wrapped wrappedFromJson(Json json) {
  final squad = _map(json['squad']);
  return Wrapped(
    label: json['label'] as String,
    squad: WrappedSquad(
      games: _int(squad['games']),
      wins: _int(squad['wins']),
      minutes: _minutes(squad),
      pentas: _int(squad['pentas']),
      topChampion: squad['topChampion'] == null
          ? null
          : _champion(_map(squad['topChampion'])),
      bestDuo: squad['bestDuo'] == null
          ? null
          : duoFromJson(_map(squad['bestDuo'])),
      mvpUid: squad['mvpUid'] as String?,
    ),
    members: [
      for (final m in _list(json['members']))
        WrappedMember(
          uid: m['uid'] as String,
          games: _int(m['games']),
          wins: _int(m['wins']),
          kills: _int(m['kills']),
          deaths: _int(m['deaths']),
          assists: _int(m['assists']),
          minutes: _minutes(m),
          pentas: _int(m['pentas']),
          leaguePoints: _int(m['leaguePoints']),
          champions: [for (final c in _list(m['champions'])) _champion(c)],
          bestGame: m['bestGame'] == null
              ? null
              : GameRefDto.fromJson(_map(m['bestGame'])).toEntity(),
          funFact: m['funFact'] as String?,
        ),
    ],
    trackedSince: _dateOrNull(json['trackedSince']),
  );
}
