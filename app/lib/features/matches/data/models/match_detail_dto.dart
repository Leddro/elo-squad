import 'package:freezed_annotation/freezed_annotation.dart';

import '../../../../core/network/json.dart';
import '../../../sciences/domain/entities/science.dart' show ScienceRole;
// Sem `show`: o código gerado também usa os $...CopyWith destes DTOs.
import '../../../summoner/data/models/summoner_profile_dto.dart';
import '../../domain/entities/match_detail.dart';
import 'match_page_dto.dart';

part 'match_detail_dto.freezed.dart';
part 'match_detail_dto.g.dart';

// DTOs da resposta de GET /matches/{puuid}/{matchId} (contrato do proxy).

@freezed
abstract class MatchDetailDto with _$MatchDetailDto {
  const MatchDetailDto._();

  const factory MatchDetailDto({
    required String matchId,
    required List<MatchTeamDto> teams,
  }) = _MatchDetailDto;

  factory MatchDetailDto.fromJson(Json json) => _$MatchDetailDtoFromJson(json);

  MatchDetail toEntity() => MatchDetail(
    matchId: matchId,
    teams: [for (final t in teams) t.toEntity()],
  );
}

@freezed
abstract class MatchTeamDto with _$MatchTeamDto {
  const MatchTeamDto._();

  const factory MatchTeamDto({
    required String result,
    required int? placement,
    required int kills,
    required int gold,
    required List<MatchPlayerDto> players,
  }) = _MatchTeamDto;

  factory MatchTeamDto.fromJson(Json json) => _$MatchTeamDtoFromJson(json);

  MatchTeam toEntity() => MatchTeam(
    result: matchResultFrom(result),
    placement: placement,
    kills: kills,
    gold: gold,
    players: [for (final p in players) p.toEntity()],
  );
}

@freezed
abstract class MatchPlayerDto with _$MatchPlayerDto {
  const MatchPlayerDto._();

  const factory MatchPlayerDto({
    required RiotIdDto? riotId,
    required bool isMe,
    required String? championName,
    required String? championIconUrl,
    required String role, // "UTILITY"; "" nos modos sem rotas
    required int level,
    required int kills,
    required int deaths,
    required int assists,
    required int cs,
    required int gold,
    required int damage,
    required List<ItemDto?> items,
    required ItemDto? trinket,
  }) = _MatchPlayerDto;

  factory MatchPlayerDto.fromJson(Json json) => _$MatchPlayerDtoFromJson(json);

  MatchPlayer toEntity() => MatchPlayer(
    riotId: riotId?.toEntity(),
    isMe: isMe,
    championName: championName,
    championIconUrl: championIconUrl,
    role: ScienceRole.fromRiot(role),
    level: level,
    kills: kills,
    deaths: deaths,
    assists: assists,
    cs: cs,
    gold: gold,
    damage: damage,
    items: items.map((i) => i?.toEntity()).toList(),
    trinket: trinket?.toEntity(),
  );
}
