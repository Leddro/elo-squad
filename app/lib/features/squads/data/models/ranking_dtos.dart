import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

import '../../../../core/network/json.dart';
// Sem `show`: o código gerado também usa os $...CopyWith desses DTOs.
import '../../../sciences/data/models/science_dtos.dart';
import '../../../summoner/data/models/summoner_profile_dto.dart';
import '../../domain/entities/squad_ranking.dart';

part 'ranking_dtos.freezed.dart';
part 'ranking_dtos.g.dart';

/// Datas do Firestore chegam como `Timestamp`, e não como texto ISO.
class TimestampConverter implements JsonConverter<DateTime, Object> {
  const TimestampConverter();

  @override
  DateTime fromJson(Object json) => switch (json) {
    Timestamp() => json.toDate().toUtc(),
    DateTime() => json.toUtc(),
    String() => DateTime.parse(json).toUtc(),
    _ => throw FormatException('Data inválida: $json'),
  };

  @override
  Object toJson(DateTime date) => Timestamp.fromDate(date);
}

/// Documento squads/{id}/rankings/{periodId}, gravado pelo proxy.
@freezed
abstract class SquadRankingDto with _$SquadRankingDto {
  const SquadRankingDto._();

  const factory SquadRankingDto({
    required String periodId,
    @TimestampConverter() required DateTime startsAt,
    @TimestampConverter() required DateTime endsAt,
    @TimestampConverter() required DateTime updatedAt,
    required bool finalResult,
    required List<RankingEntryDto> entries,
    @Default([]) List<AchievementDto> achievements,
    @Default([]) List<HighlightDto> highlights,
    ChallengeDto? challenge,
  }) = _SquadRankingDto;

  /// O campo no JSON chama `final` (palavra reservada no Dart): renomeado aqui.
  factory SquadRankingDto.fromJson(Json json) =>
      _$SquadRankingDtoFromJson({...json, 'finalResult': json['final']});

  SquadRanking toEntity() => SquadRanking(
    periodId: periodId,
    startsAt: startsAt,
    endsAt: endsAt,
    updatedAt: updatedAt,
    isFinal: finalResult,
    entries: [for (final e in entries) e.toEntity()],
    achievements: [for (final a in achievements) a.toEntity()],
    highlights: [for (final h in highlights) h.toEntity()],
    challenge: challenge?.toEntity(),
  );
}

@freezed
abstract class GameRefDto with _$GameRefDto {
  const GameRefDto._();

  const factory GameRefDto({
    required String matchId,
    @TimestampConverter() required DateTime playedAt,
    required int queue,
    required String championName,
    required String role,
    required bool win,
    required int kills,
    required int deaths,
    required int assists,
    required int cs,
    required int durationS,
  }) = _GameRefDto;

  factory GameRefDto.fromJson(Json json) => _$GameRefDtoFromJson(json);

  GameRef toEntity() => GameRef(
    matchId: matchId,
    playedAt: playedAt,
    queue: queue,
    championName: championName,
    role: role,
    win: win,
    kills: kills,
    deaths: deaths,
    assists: assists,
    cs: cs,
    durationSeconds: durationS,
  );
}

@freezed
abstract class AchievementDto with _$AchievementDto {
  const AchievementDto._();

  const factory AchievementDto({
    required String uid,
    required String key,
    required String title,
    required String detail,
  }) = _AchievementDto;

  factory AchievementDto.fromJson(Json json) => _$AchievementDtoFromJson(json);

  Achievement toEntity() =>
      Achievement(uid: uid, key: key, title: title, detail: detail);
}

@freezed
abstract class HighlightDto with _$HighlightDto {
  const HighlightDto._();

  const factory HighlightDto({
    required String uid,
    required int games,
    GameRefDto? best,
    GameRefDto? worst,
  }) = _HighlightDto;

  factory HighlightDto.fromJson(Json json) => _$HighlightDtoFromJson(json);

  Highlight toEntity() => Highlight(
    uid: uid,
    games: games,
    best: best?.toEntity(),
    worst: worst?.toEntity(),
  );
}

@freezed
abstract class ChallengeStandingDto with _$ChallengeStandingDto {
  const ChallengeStandingDto._();

  const factory ChallengeStandingDto({
    required String uid,
    required double value,
    required int games,
  }) = _ChallengeStandingDto;

  factory ChallengeStandingDto.fromJson(Json json) =>
      _$ChallengeStandingDtoFromJson(json);

  ChallengeStanding toEntity() =>
      ChallengeStanding(uid: uid, value: value, games: games);
}

@freezed
abstract class ChallengeDto with _$ChallengeDto {
  const ChallengeDto._();

  const factory ChallengeDto({
    required String key,
    required String title,
    required String description,
    required String unit,
    required String crown,
    required int minGames,
    required List<ChallengeStandingDto> standings,
    String? winnerUid,
  }) = _ChallengeDto;

  factory ChallengeDto.fromJson(Json json) => _$ChallengeDtoFromJson(json);

  Challenge toEntity() => Challenge(
    key: key,
    title: title,
    description: description,
    unit: unit,
    crown: crown,
    minGames: minGames,
    standings: [for (final s in standings) s.toEntity()],
    winnerUid: winnerUid,
  );
}

@freezed
abstract class RankingEntryDto with _$RankingEntryDto {
  const RankingEntryDto._();

  const factory RankingEntryDto({
    required String uid,
    String? displayName,
    required RiotIdDto riotId,
    String? profileIconUrl,
    RankedEntryDto? current,
    int? lpDelta,
    required int games,
    int? soloGames,
    @Default(0) int bonus,
    int? points,
    @Default([]) List<ScienceWinDto> scienceWins,
  }) = _RankingEntryDto;

  factory RankingEntryDto.fromJson(Json json) =>
      _$RankingEntryDtoFromJson(json);

  RankingEntry toEntity() => RankingEntry(
    uid: uid,
    displayName: displayName,
    riotId: riotId.toEntity(),
    profileIconUrl: profileIconUrl,
    current: current?.toEntity(),
    lpDelta: lpDelta,
    games: games,
    soloGames: soloGames,
    bonus: bonus,
    // Documento antigo (sem pontos): os pontos são o PDL.
    points: points ?? lpDelta,
    scienceWins: [for (final w in scienceWins) w.toEntity()],
  );
}

@freezed
abstract class ScienceWinDto with _$ScienceWinDto {
  const ScienceWinDto._();

  const factory ScienceWinDto({
    required String matchId,
    @TimestampConverter() required DateTime playedAt,
    required String championName,
    required String title,
    required String tier,
    required int bonus,
    String? scienceId,
    String? championIconUrl,
    @Default([]) List<ScienceItemDto> items,
    ScienceItemDto? boots,
  }) = _ScienceWinDto;

  factory ScienceWinDto.fromJson(Json json) => _$ScienceWinDtoFromJson(json);

  ScienceWin toEntity() => ScienceWin(
    matchId: matchId,
    playedAt: playedAt,
    championName: championName,
    title: title,
    tier: tier,
    bonus: bonus,
    scienceId: scienceId,
    championIconUrl: championIconUrl,
    items: [for (final i in items) i.toEntity()],
    boots: boots?.toEntity(),
  );
}
