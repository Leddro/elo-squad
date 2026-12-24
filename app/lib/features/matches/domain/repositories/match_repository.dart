import '../entities/match_detail.dart';
import '../entities/match_history.dart';

/// Contrato do histórico de partidas, no padrão FONTE ÚNICA DA VERDADE
/// (single source of truth): a tela só LÊ do banco local, e a rede só ESCREVE
/// no banco.
///
///   proxy ──refresh/loadMore──▶ banco local ──watchHistory──▶ tela
///
/// Por isso [refresh] e [loadMore] devolvem `Future<void>`: o resultado não
/// volta por eles, e sim pelo [watchHistory], que emite de novo a cada escrita.
/// Sem internet, a tela continua mostrando o que já estava salvo.
abstract interface class MatchRepository {
  /// O histórico salvo de [puuid]. Emite na hora e a cada mudança no banco.
  ///
  /// Com [limit], devolve só as [limit] partidas mais recentes e marca
  /// [MatchHistory.hasMoreCached] se houver mais salvas: a rolagem infinita
  /// lê o cache aos poucos, sem montar o histórico inteiro de uma vez.
  Stream<MatchHistory> watchHistory(String puuid, {int? limit});

  /// Busca as partidas mais recentes no proxy e grava no banco.
  ///
  /// Lança SOMENTE `Failure` (`core/error`). Se falhar, o que já estava
  /// salvo continua lá.
  Future<void> refresh(String puuid);

  /// Busca a próxima página (partidas mais antigas) e grava no banco.
  /// Não faz nada se o histórico já acabou ou se nunca houve um [refresh].
  ///
  /// Lança SOMENTE `Failure` (`core/error`).
  Future<void> loadMore(String puuid);

  /// O placar da partida, com todos os jogadores. Vem direto do proxy, sem
  /// passar pelo banco: só interessa a quem abriu a partida.
  ///
  /// Lança SOMENTE `Failure` (`core/error`).
  Future<MatchDetail> detail(String puuid, String matchId);
}
