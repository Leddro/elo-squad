import '../../../../core/error/firestore_failures.dart';
import '../../../../core/error/guard_failures.dart';
import '../../domain/entities/squad_life.dart';
import '../../domain/repositories/squad_life_repository.dart';
import '../datasources/squad_life_data_sources.dart';
import '../life_mappers.dart';

final class SquadLifeRepositoryImpl implements SquadLifeRepository {
  const SquadLifeRepositoryImpl(this._firestore, this._remote);

  final SquadLifeFirestoreDataSource _firestore;
  final SquadLifeRemoteDataSource _remote;

  @override
  Stream<SquadLife> watchLife(String squadId) => _firestore
      .watchState(squadId)
      .map<SquadLife?>(squadLifeFromJson)
      .transform(firestoreFailures(permissionDeniedAsNull: true))
      .map((life) => life ?? SquadLife.empty);

  @override
  Stream<List<FeedEvent>> watchFeed(String squadId) => _firestore
      .watchFeed(squadId)
      .map<List<FeedEvent>?>(feedFromJson)
      .transform(firestoreFailures(permissionDeniedAsNull: true))
      .map((feed) => feed ?? const []);

  @override
  Future<void> react(String squadId, String eventId, Reaction reaction) =>
      guardFailures(() => _remote.react(squadId, eventId, reaction.wire));

  @override
  Future<void> comment(String squadId, String eventId, String text) =>
      guardFailures(() => _remote.comment(squadId, eventId, text));

  @override
  Future<void> createDuel(
    String squadId, {
    required String opponentUid,
    required DuelMetric metric,
    required int days,
  }) => guardFailures(
    () => _remote.createDuel(
      squadId,
      opponentUid: opponentUid,
      metric: metric.wire,
      days: days,
    ),
  );

  @override
  Future<void> answerDuel(
    String squadId,
    String duelId, {
    required bool accept,
  }) => guardFailures(() => _remote.answerDuel(squadId, duelId, accept));

  @override
  Future<void> setDuelTitle(String squadId, String duelId, String text) =>
      guardFailures(() => _remote.setDuelTitle(squadId, duelId, text));

  @override
  Future<List<LiveGame>> live(String squadId) => guardFailures(
    () async => [
      for (final g in await _remote.live(squadId)) liveGameFromJson(g),
    ],
  );

  @override
  Future<void> placeBet(
    String squadId, {
    required String targetUid,
    required String matchId,
    required BetPick pick,
    required int amount,
  }) => guardFailures(
    () => _remote.placeBet(
      squadId,
      targetUid: targetUid,
      matchId: matchId,
      pick: pick.name,
      amount: amount,
    ),
  );

  @override
  Future<void> call(String squadId, CallMode mode) =>
      guardFailures(() => _remote.call(squadId, mode.wire));

  @override
  Future<Wrapped> wrapped(String squadId, String period) => guardFailures(
    () async => wrappedFromJson(await _remote.wrapped(squadId, period)),
  );
}
