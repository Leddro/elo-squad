import 'package:freezed_annotation/freezed_annotation.dart';

part 'science.freezed.dart';

/// As Ciências do patch: builds incomuns de monochamps de elite que ganham.
@freezed
abstract class SciencesBoard with _$SciencesBoard {
  const factory SciencesBoard({
    required String patch, // "16.23"
    required DateTime updatedAt,
    required List<ScienceBuild> builds, // da melhor para a pior
  }) = _SciencesBoard;
}

@freezed
abstract class ScienceBuild with _$ScienceBuild {
  const factory ScienceBuild({
    /// Estável entre publicações (campeão, rota e 2 primeiros itens): a tela
    /// de detalhe abre por ele.
    required String id,
    required String title, // "Malphite AP no Mid"
    required String championName,
    required String? championIconUrl,
    required ScienceRole role,

    /// Os itens principais (até 3), na ordem de compra e sem botas: são eles
    /// que valem no bônus do squad.
    required List<ScienceItem> items,
    required ScienceItem? boots,
    required String skills, // habilidade de cada nível: "QEWQQRQEQ..."
    required String maxOrder, // "Q > E > W"
    @Default(ScienceTier.c) ScienceTier tier,
    @Default(0) int games, // partidas da build entre os monochamps
    @Default(0) double winRate, // 0 a 1, da build
    @Default(0) double pickRate, // 0 a 1, do campeão nesta rota no elo alto
    @Default(0) double banRate, // 0 a 1, do campeão no elo alto
    /// Quem criou (Ciência tirada de vídeo); null = a coleta automática.
    String? source,
    String? videoUrl,
    @Default(WinRateBasis.build) WinRateBasis winRateBasis,

    /// Runa principal mais usada na build (vem antes da página completa).
    ScienceRune? keystone,

    /// Página de runas mais usada na build; null enquanto a coleta não juntou.
    RunePage? runes,

    /// Sugestão do 4º item em diante, uma posição por entrada. Vazia em
    /// publicações antigas ou enquanto a coleta não juntou partidas longas.
    @Default([]) List<NextItemSlot> nextItems,
  }) = _ScienceBuild;
}

/// Uma posição da build depois dos itens principais (o 4º, o 5º...): o item
/// mais comprado ali e as alternativas.
@freezed
abstract class NextItemSlot with _$NextItemSlot {
  const NextItemSlot._();

  const factory NextItemSlot({
    required int games, // partidas que chegaram a esta posição
    required List<ItemOption> options, // do mais comprado ao menos
  }) = _NextItemSlot;

  ItemOption get main => options.first;
  List<ItemOption> get alternatives => options.skip(1).toList();
}

@freezed
abstract class ItemOption with _$ItemOption {
  const factory ItemOption({
    required ScienceItem item,
    required int games, // partidas em que foi comprado nesta posição
  }) = _ItemOption;
}

@freezed
abstract class ScienceRune with _$ScienceRune {
  const factory ScienceRune({
    required int id,
    required String name,
    required String? iconUrl,
  }) = _ScienceRune;
}

/// Página de runas: árvore principal (4, a 1ª é a principal), secundária (2)
/// e os 3 fragmentos.
@freezed
abstract class RunePage with _$RunePage {
  const factory RunePage({
    required ScienceRune primaryStyle,
    required List<ScienceRune> primary,
    required ScienceRune secondaryStyle,
    required List<ScienceRune> secondary,
    required List<ScienceRune> shards,
    @Default(0) int games, // partidas da build com esta página
  }) = _RunePage;
}

/// Tier da Ciência, do melhor (S) para o pior (D).
enum ScienceTier {
  s('S'),
  a('A'),
  b('B'),
  c('C'),
  d('D');

  const ScienceTier(this.label);

  final String label;

  static ScienceTier fromLabel(String? value) =>
      values.firstWhere((t) => t.label == value, orElse: () => c);
}

@freezed
abstract class ScienceItem with _$ScienceItem {
  const factory ScienceItem({
    required int id,
    required String name,
    required String? iconUrl,
  }) = _ScienceItem;
}

enum ScienceRole {
  top('Top'),
  jungle('Selva'),
  middle('Mid'),
  bottom('Bot'),
  utility('Suporte');

  const ScienceRole(this.label);

  /// Nome da rota: vai no Tooltip e na leitura de tela (o app mostra o ícone).
  final String label;

  /// Ícone da rota como no cliente do jogo (Community Dragon).
  String get iconUrl =>
      'https://raw.communitydragon.org/latest/plugins/rcp-fe-lol-clash/'
      'global/default/assets/images/position-selector/positions/'
      'icon-position-$name.png';

  /// "MIDDLE" (formato da Riot) → [ScienceRole.middle].
  static ScienceRole? fromRiot(String value) => switch (value) {
    'TOP' => top,
    'JUNGLE' => jungle,
    'MIDDLE' => middle,
    'BOTTOM' => bottom,
    'UTILITY' => utility,
    _ => null,
  };
}

/// De onde vem a taxa de vitória mostrada.
enum WinRateBasis {
  /// Partidas com esta build.
  build,

  /// Partidas de quem é especialista nesta build.
  specialist,

  /// Partidas do campeão (a build ainda tem poucas).
  champion,

  /// O que o vídeo informa.
  video,

  /// Sem dados ainda.
  none;

  static WinRateBasis fromWire(String? value) =>
      values.where((b) => b.name == value).firstOrNull ?? build;
}
