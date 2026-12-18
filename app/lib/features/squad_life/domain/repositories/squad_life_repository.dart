import '../entities/squad_life.dart';

/// Para que modo o membro chama o squad.
enum CallMode {
  duo('duo', 'Duo'),
  flex('flex', 'Flex'),
  aram('aram', 'ARAM'),
  normal('normal', 'Normal');

  const CallMode(this.wire, this.label);

  final String wire;
  final String label;
}

/// A vida do squad: LEITURAS em tempo real do Firestore (life/state e
/// life/feed) e AÇÕES pelo proxy, que valida as regras (moedas, prazos...).
///
/// Lança e emite SOMENTE `Failure` (`core/error`).
abstract interface class SquadLifeRepository {
  /// Liga, meta, duplas, duelos, apostas e títulos. Vazio até a 1ª atualização.
  Stream<SquadLife> watchLife(String squadId);

  /// Acontecimentos do squad, do mais novo ao mais velho.
  Stream<List<FeedEvent>> watchFeed(String squadId);

  /// Liga ou desliga a reação.
  Future<void> react(String squadId, String eventId, Reaction reaction);

  Future<void> comment(String squadId, String eventId, String text);

  Future<void> createDuel(
    String squadId, {
    required String opponentUid,
    required DuelMetric metric,
    required int days,
  });

  Future<void> answerDuel(
    String squadId,
    String duelId, {
    required bool accept,
  });

  /// Quem ganhou o duelo escolhe o título de quem perdeu.
  Future<void> setDuelTitle(String squadId, String duelId, String text);

  /// Quem do squad está numa partida agora (consulta a Riot pelo proxy).
  Future<List<LiveGame>> live(String squadId);

  Future<void> placeBet(
    String squadId, {
    required String targetUid,
    required String matchId,
    required BetPick pick,
    required int amount,
  });

  /// Push para os outros membros + evento no feed.
  Future<void> call(String squadId, CallMode mode);

  /// [period]: "2026-12" (um mês) ou "2026" (o ano).
  Future<Wrapped> wrapped(String squadId, String period);
}
