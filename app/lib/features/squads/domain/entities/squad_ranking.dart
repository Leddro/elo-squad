import 'package:freezed_annotation/freezed_annotation.dart';

import '../../../sciences/domain/entities/science.dart';
import '../../../summoner/domain/entities/ranked.dart';
import '../../../summoner/domain/entities/riot_id.dart';

part 'squad_ranking.freezed.dart';

/// O ranking de um squad num período: PDL ganho na Solo/Duo + bônus das
/// vitórias com Ciências.
@freezed
abstract class SquadRanking with _$SquadRanking {
  const factory SquadRanking({
    required String periodId,
    required DateTime startsAt,
    required DateTime endsAt,
    required DateTime updatedAt,

    /// true quando o período já acabou (resultado final).
    required bool isFinal,

    /// Do maior para o menor número de pontos; sem ranque no fim.
    required List<RankingEntry> entries,

    /// Medalhas automáticas do período (ex.: "Pentakill", "Feeder do período").
    @Default([]) List<Achievement> achievements,

    /// Mural: a melhor e a pior partida de cada um.
    @Default([]) List<Highlight> highlights,

    /// O desafio sorteado para o período (null em rankings antigos).
    Challenge? challenge,
  }) = _SquadRanking;
}

/// Uma partida resumida (mural, retrospectiva).
@freezed
abstract class GameRef with _$GameRef {
  const GameRef._();

  const factory GameRef({
    required String matchId,
    required DateTime playedAt,
    required int queue,
    required String championName,
    required String role,
    required bool win,
    required int kills,
    required int deaths,
    required int assists,
    required int cs,
    required int durationSeconds,
  }) = _GameRef;

  String get kda => '$kills/$deaths/$assists';

  String get queueLabel => switch (queue) {
    420 => 'Solo/Duo',
    440 => 'Flex',
    _ => 'Ranqueada',
  };
}

@freezed
abstract class Achievement with _$Achievement {
  const factory Achievement({
    required String uid,

    /// Chave estável ("penta", "feeder"...): o app escolhe o ícone por ela.
    required String key,
    required String title,
    required String detail,
  }) = _Achievement;
}

@freezed
abstract class Highlight with _$Highlight {
  const factory Highlight({
    required String uid,
    required int games,
    required GameRef? best,

    /// null com menos de 2 partidas.
    required GameRef? worst,
  }) = _Highlight;
}

@freezed
abstract class ChallengeStanding with _$ChallengeStanding {
  const factory ChallengeStanding({
    required String uid,
    required double value,
    required int games,
  }) = _ChallengeStanding;
}

/// Desafio do período (ex.: "Maior farm por minuto").
@freezed
abstract class Challenge with _$Challenge {
  const factory Challenge({
    required String key,
    required String title,
    required String description,

    /// Unidade do valor ("KDA", "CS/min"...).
    required String unit,

    /// Título temporário de quem vence (ex.: "Rei do farm").
    required String crown,
    required int minGames,

    /// Do melhor para o pior; só quem jogou o mínimo.
    required List<ChallengeStanding> standings,

    /// Só no resultado final.
    String? winnerUid,
  }) = _Challenge;
}

@freezed
abstract class RankingEntry with _$RankingEntry {
  const factory RankingEntry({
    required String uid,
    required String? displayName,
    required RiotId riotId,
    required String? profileIconUrl,

    /// Elo atual (null = sem ranque na Solo/Duo).
    required RankedEntry? current,

    /// PDL ganho no período (null = sem ranque no começo ou agora).
    required int? lpDelta,

    /// Partidas ranqueadas no período: Solo/Duo e Flex.
    required int games,

    /// Só as da Solo/Duo, que valem PDL (null em rankings antigos).
    int? soloGames,

    /// Pontos extras das vitórias com Ciências.
    @Default(0) int bonus,

    /// PDL + bônus (null = sem ranque).
    int? points,

    @Default([]) List<ScienceWin> scienceWins,
  }) = _RankingEntry;
}

/// Uma vitória com Ciência que valeu pontos extras.
@freezed
abstract class ScienceWin with _$ScienceWin {
  const ScienceWin._();

  const factory ScienceWin({
    required String matchId,
    required DateTime playedAt,
    required String championName,
    required String title,
    required String tier,
    required int bonus,

    /// Id da Ciência publicada; null nos registros até 2026-12-24.
    String? scienceId,
    String? championIconUrl,

    /// Itens completos comprados na partida, em ordem (sem as botas).
    @Default([]) List<ScienceItem> items,
    ScienceItem? boots,
  }) = _ScienceWin;

  /// A Ciência jogada, se ainda estiver na lista. Registro antigo não tem o
  /// id: vale o título, que não se repete na mesma publicação.
  ScienceBuild? scienceIn(SciencesBoard? board) => board?.builds
      .where((b) => scienceId == null ? b.title == title : b.id == scienceId)
      .firstOrNull;

  /// A foto do campeão; em registro antigo, a de qualquer Ciência dele.
  String? iconUrlIn(SciencesBoard? board) =>
      championIconUrl ??
      board?.builds
          .where((b) => b.championName == championName)
          .firstOrNull
          ?.championIconUrl;
}
