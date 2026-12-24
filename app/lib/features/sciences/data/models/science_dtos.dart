import 'package:freezed_annotation/freezed_annotation.dart';

import '../../../../core/network/json.dart';
import '../../../squads/data/models/ranking_dtos.dart' show TimestampConverter;
import '../../domain/entities/science.dart';

part 'science_dtos.freezed.dart';
part 'science_dtos.g.dart';

/// Documento sciences/all (ou sciences/current, o formato anterior), publicado
/// pela coleta (backend).
@freezed
abstract class SciencesBoardDto with _$SciencesBoardDto {
  const SciencesBoardDto._();

  const factory SciencesBoardDto({
    required String patch,
    @TimestampConverter() required DateTime updatedAt,
    required List<ScienceBuildDto> builds,
  }) = _SciencesBoardDto;

  factory SciencesBoardDto.fromJson(Json json) =>
      _$SciencesBoardDtoFromJson(json);

  SciencesBoard toEntity() => SciencesBoard(
    patch: patch,
    updatedAt: updatedAt,
    builds: [
      // Rota desconhecida (versão nova do backend): a build é ignorada.
      for (final b in builds) ?b.toEntity(),
    ],
  );
}

@freezed
abstract class ScienceBuildDto with _$ScienceBuildDto {
  const ScienceBuildDto._();

  const factory ScienceBuildDto({
    String? id, // publicações antigas não têm
    required String title,
    required String championName,
    required String? championIconUrl,
    required String role,
    required List<ScienceItemDto> items,
    required ScienceItemDto? boots,
    required String skills,
    required String maxOrder,
    // Opcionais: documentos publicados antes do tier não têm.
    String? tier,
    @Default(0) int games,
    @Default(0) double winRate,
    @Default(0) double pickRate,
    @Default(0) double banRate,
    String? source,
    String? videoUrl,
    String? winRateBasis,
    ScienceRuneDto? keystone,
    RunePageDto? runes,
    @Default([]) List<NextItemSlotDto> nextItems, // publicações antigas não têm
    LoadoutDto? spells,
    LoadoutDto? starters,
  }) = _ScienceBuildDto;

  factory ScienceBuildDto.fromJson(Json json) =>
      _$ScienceBuildDtoFromJson(json);

  ScienceBuild? toEntity() {
    final role = ScienceRole.fromRiot(this.role);
    if (role == null) return null;
    return ScienceBuild(
      id:
          id ??
          '$championName-${this.role}-${items.map((i) => i.id).join('-')}',
      title: title,
      championName: championName,
      championIconUrl: championIconUrl,
      role: role,
      items: [for (final i in items) i.toEntity()],
      boots: boots?.toEntity(),
      skills: skills,
      maxOrder: maxOrder,
      tier: ScienceTier.fromLabel(tier),
      games: games,
      winRate: winRate,
      pickRate: pickRate,
      banRate: banRate,
      source: source,
      videoUrl: videoUrl,
      winRateBasis: WinRateBasis.fromWire(winRateBasis),
      keystone: keystone?.toEntity(),
      runes: runes?.toEntity(),
      nextItems: [
        for (final slot in nextItems)
          if (slot.options.isNotEmpty) slot.toEntity(),
      ],
      spells: spells?.toEntity(),
      starters: starters?.toEntity(),
    );
  }
}

@freezed
abstract class LoadoutDto with _$LoadoutDto {
  const LoadoutDto._();

  const factory LoadoutDto({
    @Default(0) int games,
    @Default(false) bool unusual,
    @Default([]) List<LoadoutOptionDto> options,
  }) = _LoadoutDto;

  factory LoadoutDto.fromJson(Json json) => _$LoadoutDtoFromJson(json);

  /// Sem nenhuma opção, é como não ter a informação.
  Loadout? toEntity() => options.isEmpty
      ? null
      : Loadout(
          games: games,
          unusual: unusual,
          options: [for (final o in options) o.toEntity()],
        );
}

@freezed
abstract class LoadoutOptionDto with _$LoadoutOptionDto {
  const LoadoutOptionDto._();

  const factory LoadoutOptionDto({
    @Default([]) List<LoadoutPieceDto> items,
    @Default(0) int games,
    @Default(0) int wins,
  }) = _LoadoutOptionDto;

  factory LoadoutOptionDto.fromJson(Json json) =>
      _$LoadoutOptionDtoFromJson(json);

  LoadoutOption toEntity() => LoadoutOption(
    pieces: [for (final i in items) i.toEntity()],
    games: games,
    wins: wins,
  );
}

/// Feitiço ou item inicial (mesmo formato do item, mais `count`).
@freezed
abstract class LoadoutPieceDto with _$LoadoutPieceDto {
  const LoadoutPieceDto._();

  const factory LoadoutPieceDto({
    required int id,
    required String name,
    required String? iconUrl,
    @Default(1) int count,
  }) = _LoadoutPieceDto;

  factory LoadoutPieceDto.fromJson(Json json) =>
      _$LoadoutPieceDtoFromJson(json);

  LoadoutPiece toEntity() => LoadoutPiece(
    item: ScienceItem(id: id, name: name, iconUrl: iconUrl),
    count: count,
  );
}

@freezed
abstract class NextItemSlotDto with _$NextItemSlotDto {
  const NextItemSlotDto._();

  const factory NextItemSlotDto({
    @Default(0) int games,
    @Default([]) List<ItemOptionDto> options,
  }) = _NextItemSlotDto;

  factory NextItemSlotDto.fromJson(Json json) =>
      _$NextItemSlotDtoFromJson(json);

  NextItemSlot toEntity() => NextItemSlot(
    games: games,
    options: [for (final o in options) o.toEntity()],
  );
}

/// Item com as partidas em que foi comprado (mesmo formato do item, mais
/// `games`).
@freezed
abstract class ItemOptionDto with _$ItemOptionDto {
  const ItemOptionDto._();

  const factory ItemOptionDto({
    required int id,
    required String name,
    required String? iconUrl,
    @Default(0) int games,
  }) = _ItemOptionDto;

  factory ItemOptionDto.fromJson(Json json) => _$ItemOptionDtoFromJson(json);

  ItemOption toEntity() => ItemOption(
    item: ScienceItem(id: id, name: name, iconUrl: iconUrl),
    games: games,
  );
}

@freezed
abstract class ScienceItemDto with _$ScienceItemDto {
  const ScienceItemDto._();

  const factory ScienceItemDto({
    required int id,
    required String name,
    required String? iconUrl,
  }) = _ScienceItemDto;

  factory ScienceItemDto.fromJson(Json json) => _$ScienceItemDtoFromJson(json);

  ScienceItem toEntity() => ScienceItem(id: id, name: name, iconUrl: iconUrl);
}

@freezed
abstract class ScienceRuneDto with _$ScienceRuneDto {
  const ScienceRuneDto._();

  const factory ScienceRuneDto({
    required int id,
    required String name,
    required String? iconUrl,
  }) = _ScienceRuneDto;

  factory ScienceRuneDto.fromJson(Json json) => _$ScienceRuneDtoFromJson(json);

  ScienceRune toEntity() => ScienceRune(id: id, name: name, iconUrl: iconUrl);
}

@freezed
abstract class RunePageDto with _$RunePageDto {
  const RunePageDto._();

  const factory RunePageDto({
    required ScienceRuneDto primaryStyle,
    required List<ScienceRuneDto> primary,
    required ScienceRuneDto secondaryStyle,
    required List<ScienceRuneDto> secondary,
    required List<ScienceRuneDto> shards,
    @Default(0) int games,
  }) = _RunePageDto;

  factory RunePageDto.fromJson(Json json) => _$RunePageDtoFromJson(json);

  RunePage toEntity() => RunePage(
    primaryStyle: primaryStyle.toEntity(),
    primary: [for (final r in primary) r.toEntity()],
    secondaryStyle: secondaryStyle.toEntity(),
    secondary: [for (final r in secondary) r.toEntity()],
    shards: [for (final r in shards) r.toEntity()],
    games: games,
  );
}
