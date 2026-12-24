import 'package:material_ui/material_ui.dart';

import '../../../squads/domain/entities/squad.dart';
import '../../domain/entities/squad_life.dart';

/// Nome curto de um membro (o nome do Riot ID), ou "ex-membro".
String memberName(Squad squad, String uid) =>
    squad.members.where((m) => m.uid == uid).firstOrNull?.riotId.gameName ??
    'ex-membro';

SquadMember? memberOf(Squad squad, String uid) =>
    squad.members.where((m) => m.uid == uid).firstOrNull;

const _months = [
  'janeiro',
  'fevereiro',
  'março',
  'abril',
  'maio',
  'junho',
  'julho',
  'agosto',
  'setembro',
  'outubro',
  'novembro',
  'dezembro',
];

/// "2026-12" → "dezembro de 2026".
String seasonLabel(String season) {
  final [year, month] = season.split('-');
  return '${_months[int.parse(month) - 1]} de $year';
}

/// "2026-12" no horário de Brasília (UTC-3, como o proxy).
String seasonOf(DateTime moment) {
  final brt = moment.toUtc().subtract(const Duration(hours: 3));
  return '${brt.year}-${brt.month.toString().padLeft(2, '0')}';
}

String previousSeason(String season) {
  final [year, month] = season.split('-').map(int.parse).toList();
  return month == 1
      ? '${year - 1}-12'
      : '$year-${(month - 1).toString().padLeft(2, '0')}';
}

/// Se o app já guardava as partidas do squad num período.
enum Tracking {
  /// O registro começou depois do período.
  notYet,

  /// O registro começou no meio dele.
  partial,

  /// O período inteiro (ou não se sabe desde quando há registro).
  full,
}

/// [period]: "2026-12" (mês) ou "2026" (ano).
Tracking trackingIn(String period, DateTime? trackedSince) {
  if (trackedSince == null) return Tracking.full;
  final first = seasonOf(trackedSince).substring(0, period.length);
  return switch (first.compareTo(period)) {
    > 0 => Tracking.notYet,
    0 => Tracking.partial,
    _ => Tracking.full,
  };
}

/// 762 → "12 h 42 min"; 45 → "45 min"; 120 → "2 h".
String formatMinutes(int minutes) => [
  if (minutes >= 60) '${minutes ~/ 60} h',
  if (minutes < 60 || minutes % 60 > 0) '${minutes % 60} min',
].join(' ');

/// 3.0 → "3"; 7.456 → "7,46".
String formatValue(double value) {
  if (value == value.roundToDouble()) return value.toStringAsFixed(0);
  return value.toStringAsFixed(2).replaceAll('.', ',');
}

String formatPercent(double rate) => '${(rate * 100).round()}%';

IconData feedIcon(FeedType type) => switch (type) {
  FeedType.promotion => Icons.trending_up,
  FeedType.demotion => Icons.trending_down,
  FeedType.winStreak => Icons.local_fire_department,
  FeedType.lossStreak => Icons.thunderstorm_outlined,
  FeedType.penta => Icons.auto_awesome,
  FeedType.carry => Icons.fitness_center,
  FeedType.feeder => Icons.sentiment_very_dissatisfied,
  FeedType.newChampion => Icons.fiber_new_outlined,
  FeedType.duo => Icons.people_alt_outlined,
  FeedType.achievement => Icons.military_tech_outlined,
  FeedType.challenge => Icons.flag_outlined,
  FeedType.podium => Icons.emoji_events_outlined,
  FeedType.duel => Icons.sports_kabaddi_outlined,
  FeedType.bet => Icons.casino_outlined,
  FeedType.goal => Icons.track_changes,
  FeedType.season => Icons.workspace_premium_outlined,
  FeedType.call => Icons.campaign_outlined,
  FeedType.other => Icons.bolt,
};

IconData achievementIcon(String key) => switch (key) {
  'penta' => Icons.auto_awesome,
  'carry' => Icons.fitness_center,
  'feeder' => Icons.sentiment_very_dissatisfied,
  'unstoppable' => Icons.local_fire_department,
  'dark_times' => Icons.thunderstorm_outlined,
  'one_trick' => Icons.push_pin_outlined,
  'farmer' => Icons.agriculture_outlined,
  'seer' => Icons.visibility_outlined,
  'grinder' => Icons.hourglass_bottom,
  _ => Icons.military_tech_outlined,
};

/// Placar do duelo de um lado: "—" sem valor ainda.
String duelScore(DuelMetric metric, double? value) {
  if (value == null) return '—';
  return switch (metric) {
    DuelMetric.lp => '${value > 0 ? '+' : ''}${value.round()}',
    DuelMetric.wins => value.round().toString(),
    DuelMetric.kda || DuelMetric.cs => formatValue(value),
  };
}

/// Linha de "título" de um membro (ex.: "“Rei do farm”"), ou null.
String? titleLine(SquadLife life, String uid) {
  final title = life.titleOf(uid, DateTime.now());
  return title == null ? null : '“${title.text}”';
}
