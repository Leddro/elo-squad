import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:dio/dio.dart';

import '../../../../core/network/json.dart';

/// Leituras em tempo real: squads/{id}/life/state e squads/{id}/life/feed.
/// Documento que ainda não existe chega como mapa vazio.
final class SquadLifeFirestoreDataSource {
  const SquadLifeFirestoreDataSource(this._db);

  final FirebaseFirestore _db;

  Stream<Json> _watch(String squadId, String doc) => _db
      .collection('squads')
      .doc(squadId)
      .collection('life')
      .doc(doc)
      .snapshots()
      .map((snap) => snap.data() ?? const <String, dynamic>{});

  Stream<Json> watchState(String squadId) => _watch(squadId, 'state');

  Stream<Json> watchFeed(String squadId) => _watch(squadId, 'feed');
}

/// Ações pelo proxy.
final class SquadLifeRemoteDataSource {
  const SquadLifeRemoteDataSource(this._dio);

  final Dio _dio;

  String _squad(String squadId) => '/squads/${Uri.encodeComponent(squadId)}';

  Future<void> react(String squadId, String eventId, String reaction) =>
      _dio.post<void>(
        '${_squad(squadId)}/feed/${Uri.encodeComponent(eventId)}/reactions',
        data: {'reaction': reaction},
      );

  Future<void> comment(String squadId, String eventId, String text) =>
      _dio.post<void>(
        '${_squad(squadId)}/feed/${Uri.encodeComponent(eventId)}/comments',
        data: {'text': text},
      );

  Future<void> createDuel(
    String squadId, {
    required String opponentUid,
    required String metric,
    required int days,
  }) => _dio.post<void>(
    '${_squad(squadId)}/duels',
    data: {'opponentUid': opponentUid, 'metric': metric, 'days': days},
  );

  Future<void> answerDuel(String squadId, String duelId, bool accept) =>
      _dio.post<void>(
        '${_squad(squadId)}/duels/${Uri.encodeComponent(duelId)}/answer',
        data: {'accept': accept},
      );

  Future<void> setDuelTitle(String squadId, String duelId, String text) =>
      _dio.put<void>(
        '${_squad(squadId)}/duels/${Uri.encodeComponent(duelId)}/title',
        data: {'text': text},
      );

  Future<List<Json>> live(String squadId) async {
    final response = await _dio.get<Json>('${_squad(squadId)}/live');
    return [
      for (final game in response.data!['games'] as List)
        Map<String, dynamic>.from(game as Map),
    ];
  }

  Future<void> placeBet(
    String squadId, {
    required String targetUid,
    required String matchId,
    required String pick,
    required int amount,
  }) => _dio.post<void>(
    '${_squad(squadId)}/bets',
    data: {
      'targetUid': targetUid,
      'matchId': matchId,
      'pick': pick,
      'amount': amount,
    },
  );

  Future<void> call(String squadId, String mode) =>
      _dio.post<void>('${_squad(squadId)}/call', data: {'mode': mode});

  Future<Json> wrapped(String squadId, String period) async {
    final response = await _dio.get<Json>(
      '${_squad(squadId)}/wrapped',
      queryParameters: {'period': period},
    );
    return response.data!;
  }
}
