import 'package:freezed_annotation/freezed_annotation.dart';

import '../../../squads/domain/entities/squad_ranking.dart';

part 'squad_life.freezed.dart';

/// Moedas de quem ainda não apostou (o proxy cria a carteira com isso).
const startCoins = 1000;

/// O documento squads/{id}/life/state: tudo que o squad vive além do ranking.
@freezed
abstract class SquadLife with _$SquadLife {
  const SquadLife._();

  const factory SquadLife({
    /// Temporada da liga ("2026-12").
    String? season,
    @Default([]) List<LeagueStanding> league,
    Goal? goal,
    @Default([]) List<DuoStat> duos,

    /// Do campeão mais antigo ao mais recente.
    @Default([]) List<HallOfFameEntry> hallOfFame,
    @Default([]) List<SquadBadge> badges,

    /// uid → moedas.
    @Default({}) Map<String, int> wallets,

    /// Mais recentes primeiro.
    @Default([]) List<Duel> duels,

    /// Mais recentes primeiro.
    @Default([]) List<Bet> bets,

    /// uid → título temporário (pode estar vencido: use [titleOf]).
    @Default({}) Map<String, SquadTitle> titles,

    /// A partida mais antiga que o app guardou do squad (null = não se sabe).
    DateTime? trackedSince,
  }) = _SquadLife;

  static const empty = SquadLife();

  int walletOf(String uid) => wallets[uid] ?? startCoins;

  SquadTitle? titleOf(String uid, DateTime now) {
    final title = titles[uid];
    return title != null && title.until.isAfter(now) ? title : null;
  }

  /// Melhor dupla (3+ partidas juntos): a maior taxa de vitória, de 50% para
  /// cima. Ser a única dupla do squad não basta.
  DuoStat? get goldenDuo =>
      _byWinRate.where((d) => d.winRate >= 0.5).lastOrNull;

  /// Pior dupla (3+ partidas juntos): a menor taxa, abaixo de 50%.
  DuoStat? get cursedDuo =>
      _byWinRate.where((d) => d.winRate < 0.5).firstOrNull;

  List<DuoStat> get _byWinRate =>
      duos.where((d) => d.games >= 3).toList()..sort((a, b) {
        final byRate = a.winRate.compareTo(b.winRate);
        return byRate != 0 ? byRate : a.games.compareTo(b.games);
      });
}

@freezed
abstract class LeagueStanding with _$LeagueStanding {
  const factory LeagueStanding({
    required String uid,
    required int points,
    required int games,
    required int wins,
  }) = _LeagueStanding;
}

/// Meta coletiva do mês: o squad inteiro soma vitórias.
@freezed
abstract class Goal with _$Goal {
  const Goal._();

  const factory Goal({
    required String season,
    required int target,
    required int wins,
    DateTime? reachedAt,
  }) = _Goal;

  double get progress => target == 0 ? 0 : (wins / target).clamp(0, 1);
}

@freezed
abstract class DuoStat with _$DuoStat {
  const DuoStat._();

  const factory DuoStat({
    required String a,
    required String b,
    required int games,
    required int wins,
  }) = _DuoStat;

  double get winRate => games == 0 ? 0 : wins / games;
}

@freezed
abstract class HallOfFameEntry with _$HallOfFameEntry {
  const factory HallOfFameEntry({
    required String season,
    required String uid,
    required int points,
  }) = _HallOfFameEntry;
}

@freezed
abstract class SquadBadge with _$SquadBadge {
  const factory SquadBadge({
    required String season,
    required String key,
    required String title,
    required DateTime earnedAt,
  }) = _SquadBadge;
}

@freezed
abstract class SquadTitle with _$SquadTitle {
  const factory SquadTitle({
    required String text,

    /// Quem deu; null = o próprio app (desafio do período).
    required String? by,
    required String reason,
    required DateTime until,
  }) = _SquadTitle;
}

enum DuelMetric {
  wins('wins', 'Vitórias', 'vitórias'),
  lp('lp', 'PDL ganho', 'PDL'),
  kda('kda', 'KDA médio', 'KDA'),
  cs('cs', 'Farm por minuto', 'CS/min');

  const DuelMetric(this.wire, this.label, this.unit);

  final String wire;
  final String label;
  final String unit;

  static DuelMetric fromWire(String value) =>
      values.firstWhere((m) => m.wire == value, orElse: () => wins);
}

enum DuelStatus {
  pending,
  active,
  declined,
  expired,
  done;

  static DuelStatus fromWire(String value) =>
      values.firstWhere((s) => s.name == value, orElse: () => expired);
}

@freezed
abstract class Duel with _$Duel {
  const Duel._();

  const factory Duel({
    required String id,
    required String challenger,
    required String opponent,
    required DuelMetric metric,
    required int days,
    required DuelStatus status,
    required DateTime createdAt,
    DateTime? startsAt,
    DateTime? endsAt,

    /// uid → placar atual (null = ainda sem valor).
    @Default({}) Map<String, double?> progress,

    /// Só quando acabou; null = empate.
    String? winner,
    @Default(false) bool titleSet,
  }) = _Duel;

  bool involves(String uid) => uid == challenger || uid == opponent;

  String rivalOf(String uid) => uid == challenger ? opponent : challenger;
}

enum BetPick { win, loss }

enum BetStatus {
  open,
  won,
  lost,
  refunded;

  static BetStatus fromWire(String value) =>
      values.firstWhere((s) => s.name == value, orElse: () => refunded);
}

@freezed
abstract class Bet with _$Bet {
  const factory Bet({
    required String id,
    required String bettor,
    required String target,
    required String matchId,
    required String championName,
    required BetPick pick,
    required int amount,
    required DateTime placedAt,
    required BetStatus status,
    DateTime? settledAt,
  }) = _Bet;
}

/// Tipos de acontecimento do feed (o app escolhe o ícone por eles).
enum FeedType {
  promotion,
  demotion,
  winStreak,
  lossStreak,
  penta,
  carry,
  feeder,
  newChampion,
  duo,
  achievement,
  challenge,
  podium,
  duel,
  bet,
  goal,
  season,
  call,
  other;

  /// "win_streak" → winStreak.
  static FeedType fromWire(String value) {
    final camel = value.replaceAllMapped(
      RegExp('_([a-z])'),
      (m) => m.group(1)!.toUpperCase(),
    );
    return values.firstWhere((t) => t.name == camel, orElse: () => other);
  }
}

/// As reações do feed, na ordem em que aparecem.
enum Reaction {
  fire('fire', '🔥'),
  laugh('laugh', '😂'),
  skull('skull', '💀'),
  clap('clap', '👏'),
  cry('cry', '😭'),
  goat('goat', '🐐');

  const Reaction(this.wire, this.emoji);

  final String wire;
  final String emoji;
}

@freezed
abstract class FeedComment with _$FeedComment {
  const factory FeedComment({
    required String id,
    required String uid,
    required String text,
    required DateTime at,
  }) = _FeedComment;
}

@freezed
abstract class FeedEvent with _$FeedEvent {
  const FeedEvent._();

  const factory FeedEvent({
    required String id,
    required FeedType type,
    required DateTime at,

    /// Quem protagonizou (o primeiro dá o ícone).
    required List<String> uids,
    required String title,
    @Default('') String body,

    /// Reação → uids de quem reagiu.
    @Default({}) Map<Reaction, List<String>> reactions,

    /// Do mais antigo ao mais novo.
    @Default([]) List<FeedComment> comments,
  }) = _FeedEvent;

  bool reacted(Reaction reaction, String uid) =>
      reactions[reaction]?.contains(uid) ?? false;
}

/// Alguém do squad numa partida agora.
@freezed
abstract class LiveGame with _$LiveGame {
  const factory LiveGame({
    required String uid,
    required String matchId,
    required String queueLabel,
    required String? championName,

    /// null: ainda na tela de carregamento.
    required DateTime? startedAt,

    /// Ranqueada e com menos de 10 min.
    required bool betsOpen,
  }) = _LiveGame;
}

@freezed
abstract class ChampionCount with _$ChampionCount {
  const factory ChampionCount({required String name, required int games}) =
      _ChampionCount;
}

/// Retrospectiva do mês ou do ano.
@freezed
abstract class Wrapped with _$Wrapped {
  const factory Wrapped({
    required String label,
    required WrappedSquad squad,

    /// Mais partidas primeiro.
    required List<WrappedMember> members,

    /// A partida mais antiga que o app guardou do squad (null = não se sabe).
    DateTime? trackedSince,
  }) = _Wrapped;
}

@freezed
abstract class WrappedSquad with _$WrappedSquad {
  const factory WrappedSquad({
    required int games,
    required int wins,
    required int minutes,
    required int pentas,
    required ChampionCount? topChampion,
    required DuoStat? bestDuo,
    required String? mvpUid,
  }) = _WrappedSquad;
}

@freezed
abstract class WrappedMember with _$WrappedMember {
  const WrappedMember._();

  const factory WrappedMember({
    required String uid,
    required int games,
    required int wins,
    required int kills,
    required int deaths,
    required int assists,
    required int minutes,
    required int pentas,
    required int leaguePoints,
    required List<ChampionCount> champions,
    required GameRef? bestGame,
    required String? funFact,
  }) = _WrappedMember;

  double get kda => (kills + assists) / (deaths == 0 ? 1 : deaths);
}
