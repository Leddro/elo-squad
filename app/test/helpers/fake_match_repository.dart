import 'dart:async';

import 'package:elo_squad/core/error/failure.dart';
import 'package:elo_squad/features/matches/domain/entities/match_detail.dart';
import 'package:elo_squad/features/matches/domain/entities/match_history.dart';
import 'package:elo_squad/features/matches/domain/repositories/match_repository.dart';

/// FAKE do repositório de partidas para testes de TELA: nada de banco nem
/// rede. O teste decide o que está "salvo" ([emit]) e o que o refresh e o
/// loadMore fazem (por padrão, terminam na hora sem erro).
class FakeMatchRepository implements MatchRepository {
  FakeMatchRepository([this._saved = MatchHistory.empty]);

  MatchHistory _saved;
  final _changes = StreamController<MatchHistory>.broadcast();

  Future<void> Function() onRefresh = () async {};
  Future<void> Function() onLoadMore = () async {};
  int refreshCalls = 0;
  int loadMoreCalls = 0;

  /// Simula uma escrita no banco: o Stream emite o novo histórico.
  void emit(MatchHistory history) {
    _saved = history;
    _changes.add(history);
  }

  /// Os limites pedidos a cada leitura (a rolagem infinita do cache).
  final limits = <int?>[];

  @override
  Stream<MatchHistory> watchHistory(String puuid, {int? limit}) async* {
    limits.add(limit);
    yield _window(_saved, limit); // emite na hora, como o drift
    yield* _changes.stream.map((history) => _window(history, limit));
  }

  /// Aplica o limite como o banco: as [limit] mais recentes + hasMoreCached.
  static MatchHistory _window(MatchHistory history, int? limit) {
    if (limit == null || history.matches.length <= limit) return history;
    return history.copyWith(
      matches: history.matches.sublist(0, limit),
      hasMoreCached: true,
    );
  }

  @override
  Future<void> refresh(String puuid) {
    refreshCalls++;
    return onRefresh();
  }

  @override
  Future<void> loadMore(String puuid) {
    loadMoreCalls++;
    return onLoadMore();
  }

  /// O placar de cada partida, por id. Sem ele: não encontrada.
  final details = <String, MatchDetail>{};
  Object? detailError;

  @override
  Future<MatchDetail> detail(String puuid, String matchId) async {
    if (detailError case final error?) throw error;
    return details[matchId] ?? (throw const NotFoundFailure());
  }
}
