import 'package:cloud_firestore/cloud_firestore.dart' show DocumentReference;
import 'package:dio/dio.dart';
import 'package:elo_squad/core/error/failure.dart';
import 'package:elo_squad/features/squad_life/data/datasources/squad_life_data_sources.dart';
import 'package:elo_squad/features/squad_life/data/repositories/squad_life_repository_impl.dart';
import 'package:elo_squad/features/squad_life/domain/entities/squad_life.dart';
import 'package:elo_squad/features/squads/data/models/ranking_dtos.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../helpers/fake_http.dart';

// Os documentos têm o formato que o proxy grava (app/social no backend).

final day = DateTime.utc(2026, 12, 18, 15);

Map<String, dynamic> stateDoc() => {
  'season': '2026-12',
  'league': {
    'season': '2026-12',
    'standings': [
      {'uid': 'a', 'points': 12, 'games': 5, 'wins': 4},
    ],
  },
  'goal': {'season': '2026-12', 'target': 30, 'wins': 12, 'reachedAt': null},
  'duos': [
    {'a': 'a', 'b': 'b', 'games': 5, 'wins': 4},
    {'a': 'a', 'b': 'c', 'games': 4, 'wins': 1},
    {'a': 'b', 'b': 'c', 'games': 1, 'wins': 0},
  ],
  'hallOfFame': [
    {'season': '2026-11', 'uid': 'b', 'points': 40},
  ],
  'badges': [
    {
      'season': '2026-11',
      'key': 'goal',
      'title': 'Meta de novembro',
      'earnedAt': day,
    },
  ],
  'wallets': {'a': 800, 'b': 1300},
  'duels': {
    'd1': {
      'id': 'd1',
      'challenger': 'a',
      'opponent': 'b',
      'metric': 'kda',
      'days': 3,
      'status': 'active',
      'createdAt': day,
      'startsAt': day,
      'endsAt': day.add(const Duration(days: 3)),
      'startLp': {'a': 1454, 'b': null},
      'progress': {'a': 3.5, 'b': null},
      'winner': null,
      'titleSet': false,
    },
  },
  'bets': {
    'x1': {
      'id': 'x1',
      'bettor': 'a',
      'target': 'b',
      'matchId': 'BR1_777',
      'championName': 'Yasuo',
      'pick': 'loss',
      'amount': 200,
      'placedAt': day,
      'status': 'open',
      'settledAt': null,
    },
  },
  'titles': {
    'b': {
      'text': 'Freguês',
      'by': 'a',
      'reason': 'Perdeu o duelo',
      'until': day.add(const Duration(days: 7)),
    },
    'c': {
      'text': 'Vencido',
      'by': null,
      'reason': '',
      'until': day.subtract(const Duration(days: 1)),
    },
  },
  'trackedSince': day,
  // Campos internos do proxy: o app ignora.
  'feedSeen': {'BR1_1_a': day},
  'feedIndex': {'e1': day},
};

void main() {
  late FakeFirebaseFirestore db;
  late FakeHttpAdapter adapter;
  late SquadLifeRepositoryImpl repository;

  setUp(() {
    db = FakeFirebaseFirestore();
    adapter = FakeHttpAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'http://proxy.test'))
      ..httpClientAdapter = adapter;
    repository = SquadLifeRepositoryImpl(
      SquadLifeFirestoreDataSource(db),
      SquadLifeRemoteDataSource(dio),
    );
  });

  DocumentRefs life(String doc) =>
      db.collection('squads').doc('s1').collection('life').doc(doc);

  test('sem documento: vida vazia e feed vazio', () async {
    expect(await repository.watchLife('s1').first, SquadLife.empty);
    expect(await repository.watchFeed('s1').first, isEmpty);
  });

  test('estado: liga, meta, duplas, duelos, apostas e títulos', () async {
    await life('state').set(stateDoc());

    final state = await repository.watchLife('s1').first;

    expect(state.league.single.points, 12);
    expect(state.goal!.progress, closeTo(0.4, 0.001));
    expect(state.goldenDuo, const DuoStat(a: 'a', b: 'b', games: 5, wins: 4));
    expect(state.cursedDuo, const DuoStat(a: 'a', b: 'c', games: 4, wins: 1));
    expect(state.hallOfFame.single.uid, 'b');
    expect(state.badges.single.earnedAt, day);
    expect(state.walletOf('a'), 800);
    expect(state.walletOf('novo'), startCoins);
    final duel = state.duels.single;
    expect((duel.metric, duel.status), (DuelMetric.kda, DuelStatus.active));
    expect(duel.progress, {'a': 3.5, 'b': null});
    expect(state.bets.single.pick, BetPick.loss);
    expect(state.titleOf('b', day)!.text, 'Freguês');
    expect(state.titleOf('c', day), isNull); // vencido
    expect(state.trackedSince, day);
  });

  test('a única dupla do squad só é de ouro se ganhar', () {
    const losing = SquadLife(
      duos: [DuoStat(a: 'a', b: 'b', games: 3, wins: 1)],
    );
    expect(losing.goldenDuo, isNull);
    expect(losing.cursedDuo, losing.duos.single);

    const winning = SquadLife(
      duos: [DuoStat(a: 'a', b: 'b', games: 4, wins: 2)],
    );
    expect(winning.goldenDuo, winning.duos.single);
    expect(winning.cursedDuo, isNull);
  });

  test('feed: mais novo primeiro, reações e comentários', () async {
    await life('feed').set({
      'events': {
        'velho': {
          'id': 'velho',
          'type': 'win_streak',
          'at': day.subtract(const Duration(hours: 2)),
          'uids': ['a'],
          'title': 'a está com 3 vitórias seguidas',
          'body': '',
        },
        'novo': {
          'id': 'novo',
          'type': 'penta',
          'at': day,
          'uids': ['b'],
          'title': 'PENTAKILL de b!',
          'body': 'Yasuo 22/3/5',
          'reactions': {
            'fire': ['a', 'c'],
            'skull': <String>[],
            'banana': ['a'], // reação que o app não conhece: ignorada
          },
          'comments': [
            {'id': 'c1', 'uid': 'a', 'text': 'monstro', 'at': day},
          ],
        },
        'futuro': {
          'id': 'futuro',
          'type': 'tipo_novo',
          'at': day.subtract(const Duration(days: 1)),
          'uids': <String>[],
          'title': 'Algo novo',
        },
      },
    });

    final feed = await repository.watchFeed('s1').first;

    expect([for (final e in feed) e.id], ['novo', 'velho', 'futuro']);
    expect(feed[0].type, FeedType.penta);
    expect(feed[0].reactions, {
      Reaction.fire: ['a', 'c'],
    });
    expect(feed[0].reacted(Reaction.fire, 'a'), isTrue);
    expect(feed[0].comments.single.text, 'monstro');
    expect(feed[1].type, FeedType.winStreak);
    expect(feed[2].type, FeedType.other);
  });

  test('ações vão para as rotas do proxy', () async {
    adapter.respond = (options) => switch (options.path) {
      '/squads/s1/live' => jsonResponse({
        'games': [
          {
            'uid': 'b',
            'matchId': 'BR1_777',
            'queue': 420,
            'queueLabel': 'Solo/Duo',
            'championName': 'Yasuo',
            'startedAt': null,
            'betsOpen': true,
          },
        ],
        'checkedAt': '2026-12-18T15:00:00Z',
      }),
      '/squads/s1/bets' => jsonResponse({
        'code': 'NOT_ENOUGH_COINS',
        'message': '',
      }, status: 409),
      _ => jsonResponse({}, status: 204),
    };

    await repository.react('s1', 'e1', Reaction.skull);
    expect(adapter.requests.last.data, {'reaction': 'skull'});
    expect(adapter.requests.last.path, '/squads/s1/feed/e1/reactions');

    final [game] = await repository.live('s1');
    expect((game.uid, game.betsOpen, game.startedAt), ('b', true, null));

    await expectLater(
      repository.placeBet(
        's1',
        targetUid: 'b',
        matchId: 'BR1_777',
        pick: BetPick.win,
        amount: 900,
      ),
      throwsA(
        isA<SquadFailure>().having(
          (f) => f.problem,
          'problem',
          SquadProblem.notEnoughCoins,
        ),
      ),
    );
  });

  test('retrospectiva do proxy', () async {
    adapter.respond = (_) => jsonResponse({
      'label': 'Dezembro de 2026',
      'squad': {
        'games': 10,
        'wins': 6,
        'hours': 12.7,
        'minutes': 762,
        'pentas': 1,
        'topChampion': {'name': 'Wukong', 'games': 4},
        'bestDuo': {'a': 'a', 'b': 'b', 'games': 3, 'wins': 3},
        'mvpUid': 'a',
      },
      'members': [
        {
          'uid': 'a',
          'games': 10,
          'wins': 6,
          'kills': 50,
          'deaths': 20,
          'assists': 70,
          'hours': 5.5,
          'pentas': 1,
          'leaguePoints': 25,
          'champions': [
            {'name': 'Wukong', 'games': 4},
          ],
          'bestGame': {
            'matchId': 'BR1_1',
            'playedAt': '2026-12-10T20:00:00Z',
            'queue': 420,
            'championName': 'Wukong',
            'role': 'JUNGLE',
            'win': true,
            'kills': 12,
            'deaths': 1,
            'assists': 9,
            'cs': 180,
            'durationS': 1700,
          },
          'funFact': '1 pentakill. Lenda.',
        },
      ],
      'trackedSince': '2026-12-18T15:00:00Z',
    });

    final wrapped = await repository.wrapped('s1', '2026-12');

    expect(adapter.requests.single.queryParameters, {'period': '2026-12'});
    expect(wrapped.squad.topChampion!.name, 'Wukong');
    expect(wrapped.squad.minutes, 762);
    expect(wrapped.members.single.minutes, 330); // servidor antigo: só horas
    expect(wrapped.trackedSince, day);
    expect(wrapped.members.single.kda, 6);
    expect(wrapped.members.single.bestGame!.kda, '12/1/9');
  });

  test('ranking com desafio, mural e medalhas', () {
    final dto = SquadRankingDto.fromJson({
      'periodId': '2026-W51',
      'startsAt': day,
      'endsAt': day,
      'updatedAt': day,
      'final': false,
      'entries': <Object>[],
      'achievements': [
        {'uid': 'a', 'key': 'penta', 'title': 'Pentakill', 'detail': 'Yasuo'},
      ],
      'highlights': [
        {'uid': 'a', 'games': 1, 'best': null, 'worst': null},
      ],
      'challenge': {
        'key': 'wins',
        'title': 'Mais vitórias',
        'description': '',
        'unit': 'vitórias',
        'crown': 'Máquina de vitórias',
        'minGames': 1,
        'standings': [
          {'uid': 'a', 'value': 3, 'games': 4},
        ],
        'winnerUid': null,
      },
    });

    final ranking = dto.toEntity();

    expect(ranking.achievements.single.key, 'penta');
    expect(ranking.highlights.single.best, isNull);
    expect(ranking.challenge!.standings.single.value, 3.0);
  });
}

typedef DocumentRefs = DocumentReference<Map<String, dynamic>>;
