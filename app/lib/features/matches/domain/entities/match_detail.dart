import 'package:freezed_annotation/freezed_annotation.dart';

import '../../../sciences/domain/entities/science.dart' show ScienceRole;
import '../../../summoner/domain/entities/riot_id.dart';
import 'match_summary.dart';

part 'match_detail.freezed.dart';

/// O placar de uma partida: todos os jogadores, separados por time.
@freezed
abstract class MatchDetail with _$MatchDetail {
  const MatchDetail._();

  const factory MatchDetail({
    required String matchId,

    /// O time de quem foi buscado primeiro; na Arena, por colocação.
    required List<MatchTeam> teams,
  }) = _MatchDetail;

  /// O maior dano da partida: a barra de cada jogador é relativa a ele.
  int get topDamage => [
    for (final team in teams)
      for (final p in team.players) p.damage,
  ].fold(0, (top, damage) => damage > top ? damage : top);
}

@freezed
abstract class MatchTeam with _$MatchTeam {
  const factory MatchTeam({
    required MatchResult result,
    required int? placement, // só na Arena
    required int kills,
    required int gold,
    required List<MatchPlayer> players,
  }) = _MatchTeam;
}

@freezed
abstract class MatchPlayer with _$MatchPlayer {
  const MatchPlayer._();

  const factory MatchPlayer({
    /// null: a Riot não informou o nome (modo streamer).
    required RiotId? riotId,

    /// O dono do perfil de onde a partida foi aberta.
    required bool isMe,
    required String? championName,
    required String? championIconUrl,
    required ScienceRole? role, // null nos modos sem rotas
    required int level,
    required int kills,
    required int deaths,
    required int assists,
    required int cs,
    required int gold,
    required int damage, // a campeões
    required List<Item?> items, // sempre 6 posições; null = espaço vazio
    required Item? trinket,
  }) = _MatchPlayer;

  double get kda => (kills + assists) / (deaths == 0 ? 1 : deaths);
}
