import 'dart:async';

import 'package:elo_squad/features/squad_life/domain/entities/squad_life.dart';
import 'package:elo_squad/features/squad_life/domain/repositories/squad_life_repository.dart';

/// FAKE da vida do squad para testes de TELA: o teste controla o estado, o
/// feed, quem está jogando e registra cada ação pedida.
class FakeSquadLifeRepository implements SquadLifeRepository {
  FakeSquadLifeRepository({
    SquadLife? life,
    List<FeedEvent> feed = const [],
    this.liveGames = const [],
    this.wrappedResult,
  }) : _life = life ?? SquadLife.empty,
       _feed = [...feed];

  SquadLife _life;
  List<FeedEvent> _feed;
  final _lifeChanges = StreamController<SquadLife>.broadcast();
  final _feedChanges = StreamController<List<FeedEvent>>.broadcast();

  List<LiveGame> liveGames;
  Wrapped? wrappedResult;

  /// Quando preenchido, `wrapped` falha com este erro.
  Object? wrappedError;

  /// Cada ação, como texto (ex.: "react e1 fire"), na ordem.
  final actions = <String>[];

  void setLife(SquadLife life) {
    _life = life;
    _lifeChanges.add(life);
  }

  void setFeed(List<FeedEvent> feed) {
    _feed = [...feed];
    _feedChanges.add(_feed);
  }

  @override
  Stream<SquadLife> watchLife(String squadId) async* {
    yield _life;
    yield* _lifeChanges.stream;
  }

  @override
  Stream<List<FeedEvent>> watchFeed(String squadId) async* {
    yield _feed;
    yield* _feedChanges.stream;
  }

  @override
  Future<void> react(String squadId, String eventId, Reaction reaction) async =>
      actions.add('react $eventId ${reaction.wire}');

  @override
  Future<void> comment(String squadId, String eventId, String text) async =>
      actions.add('comment $eventId $text');

  @override
  Future<void> createDuel(
    String squadId, {
    required String opponentUid,
    required DuelMetric metric,
    required int days,
  }) async => actions.add('duel $opponentUid ${metric.wire} $days');

  @override
  Future<void> answerDuel(
    String squadId,
    String duelId, {
    required bool accept,
  }) async => actions.add('answer $duelId $accept');

  @override
  Future<void> setDuelTitle(String squadId, String duelId, String text) async =>
      actions.add('title $duelId $text');

  @override
  Future<List<LiveGame>> live(String squadId) async => liveGames;

  @override
  Future<void> placeBet(
    String squadId, {
    required String targetUid,
    required String matchId,
    required BetPick pick,
    required int amount,
  }) async => actions.add('bet $targetUid $matchId ${pick.name} $amount');

  @override
  Future<void> call(String squadId, CallMode mode) async =>
      actions.add('call ${mode.wire}');

  @override
  Future<Wrapped> wrapped(String squadId, String period) async {
    if (wrappedError case final error?) throw error;
    return wrappedResult ??
        const Wrapped(
          label: 'Dezembro de 2026',
          squad: WrappedSquad(
            games: 0,
            wins: 0,
            minutes: 0,
            pentas: 0,
            topChampion: null,
            bestDuo: null,
            mvpUid: null,
          ),
          members: [],
        );
  }
}
