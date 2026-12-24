import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/presentation/share_image.dart';
import '../../../../core/presentation/theme/brand_colors.dart';
import '../../../../core/presentation/widgets/hextech_decor.dart';
import '../../../../core/presentation/widgets/network_avatar.dart';
import '../../../../core/router/app_router.dart';
import '../../../squads/domain/entities/squad.dart';
import '../../../squads/domain/entities/squad_ranking.dart';
import '../../../squads/presentation/providers/squad_providers.dart';
import '../../domain/entities/squad_life.dart';
import '../providers/squad_life_providers.dart';
import 'life_format.dart';

/// Liga do mês e Hall da Fama, duplas, mural e retrospectiva.
class StatsTab extends ConsumerWidget {
  const StatsTab({super.key, required this.squad});

  final Squad squad;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final life =
        ref.watch(squadLifeProvider(squad.id)).value ?? SquadLife.empty;
    final ranking = ref.watch(latestRankingProvider(squad.id)).value;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        WrappedButtons(squad: squad, trackedSince: life.trackedSince),
        const SizedBox(height: 24),
        LeagueSection(squad: squad, life: life),
        const SizedBox(height: 24),
        DuosSection(squad: squad, life: life),
        const SizedBox(height: 24),
        HighlightsSection(squad: squad, highlights: ranking?.highlights ?? []),
      ],
    );
  }
}

class WrappedButtons extends StatelessWidget {
  const WrappedButtons({super.key, required this.squad, this.trackedSince});

  final Squad squad;

  /// Desde quando há partidas guardadas: mês anterior a isso não tem botão.
  final DateTime? trackedSince;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final current = seasonOf(now);
    final previous = previousSeason(current);
    final options = [
      (current, 'Este mês'),
      if (trackingIn(previous, trackedSince) != Tracking.notYet)
        (previous, seasonLabel(previous)),
      (current.split('-').first, 'O ano de ${current.split('-').first}'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const HextechHeading('Retrospectiva'),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (period, label) in options)
              ActionChip(
                avatar: const Icon(Icons.auto_stories_outlined, size: 18),
                label: Text(label),
                onPressed: () => context.pushNamed(
                  Routes.wrapped,
                  pathParameters: {'squadId': squad.id, 'period': period},
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class LeagueSection extends StatelessWidget {
  const LeagueSection({super.key, required this.squad, required this.life});

  final Squad squad;
  final SquadLife life;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final season = life.season;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HextechHeading(
          season == null ? 'Liga do mês' : 'Liga de ${seasonLabel(season)}',
        ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Vitória 3 pts (+1 com KDA 5+), pentakill +5, desafio do '
                  'período +5, duelo +3 e pódio do período +5/+3/+2. Quem '
                  'terminar o mês na frente entra no Hall da Fama.',
                  style: text.bodySmall,
                ),
                const SizedBox(height: 8),
                if (life.league.isEmpty)
                  const Text(
                    'A liga começa na próxima atualização (de hora em hora).',
                  )
                else
                  for (final (i, s) in life.league.indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 3),
                      child: Row(
                        children: [
                          SizedBox(width: 28, child: Text('${i + 1}º')),
                          Expanded(
                            child: Text(
                              [
                                memberName(squad, s.uid),
                                ?titleLine(life, s.uid),
                              ].join(' '),
                            ),
                          ),
                          Text(
                            '${s.wins}V ${s.games - s.wins}D  ',
                            style: text.bodySmall,
                          ),
                          Text(
                            '${s.points} pts',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
        if (life.hallOfFame.isNotEmpty || life.badges.isNotEmpty) ...[
          const SizedBox(height: 24),
          const HextechHeading('Hall da Fama'),
          Card(
            child: Column(
              children: [
                for (final entry in life.hallOfFame.reversed)
                  ListTile(
                    dense: true,
                    leading: const Icon(
                      Icons.workspace_premium_outlined,
                      color: BrandColors.gold,
                    ),
                    title: Text(memberName(squad, entry.uid)),
                    subtitle: Text(
                      'Campeão de ${seasonLabel(entry.season)} · '
                      '${entry.points} pts',
                    ),
                  ),
                for (final badge in life.badges.reversed)
                  ListTile(
                    dense: true,
                    leading: const Icon(
                      Icons.track_changes,
                      color: BrandColors.cyan,
                    ),
                    title: Text(badge.title),
                    subtitle: Text(
                      'Emblema do squad · ${seasonLabel(badge.season)}',
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class DuosSection extends StatelessWidget {
  const DuosSection({super.key, required this.squad, required this.life});

  final Squad squad;
  final SquadLife life;

  String _pair(DuoStat d) =>
      '${memberName(squad, d.a)} + ${memberName(squad, d.b)}';

  String _record(DuoStat d) =>
      '${d.wins}V ${d.games - d.wins}D · ${formatPercent(d.winRate)}';

  @override
  Widget build(BuildContext context) {
    final golden = life.goldenDuo;
    final cursed = life.cursedDuo;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const HextechHeading('Duplas'),
        Card(
          child: life.duos.isEmpty
              ? const ListTile(
                  leading: Icon(Icons.people_alt_outlined),
                  title: Text('Ninguém jogou junto ainda.'),
                  subtitle: Text(
                    'Partidas ranqueadas (Solo/Duo ou Flex) de duas pessoas do '
                    'squad no mesmo time entram aqui.',
                  ),
                )
              : Column(
                  children: [
                    if (golden != null)
                      ListTile(
                        leading: const Icon(
                          Icons.favorite,
                          color: BrandColors.cyan,
                        ),
                        title: Text('Dupla de ouro: ${_pair(golden)}'),
                        subtitle: Text(_record(golden)),
                      ),
                    if (cursed != null)
                      ListTile(
                        leading: const Icon(
                          Icons.heart_broken,
                          color: BrandColors.red,
                        ),
                        title: Text('Dupla maldita: ${_pair(cursed)}'),
                        subtitle: Text(_record(cursed)),
                      ),
                    for (final duo
                        in life.duos
                            .where((d) => d != golden && d != cursed)
                            .take(10))
                      ListTile(
                        dense: true,
                        title: Text(_pair(duo)),
                        trailing: Text(_record(duo)),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}

/// Mural: a melhor e a pior partida de cada um no período, com um botão
/// para mandar o card como imagem (WhatsApp etc.).
class HighlightsSection extends StatelessWidget {
  const HighlightsSection({
    super.key,
    required this.squad,
    required this.highlights,
  });

  final Squad squad;
  final List<Highlight> highlights;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const HextechHeading('Mural do período'),
      if (highlights.isEmpty)
        const Card(
          child: ListTile(
            leading: Icon(Icons.photo_album_outlined),
            title: Text('Sem partidas no período ainda.'),
          ),
        )
      else
        for (final h in highlights) ...[
          HighlightCard(squad: squad, highlight: h),
          const SizedBox(height: 12),
        ],
    ],
  );
}

class HighlightCard extends ConsumerStatefulWidget {
  const HighlightCard({
    super.key,
    required this.squad,
    required this.highlight,
  });

  final Squad squad;
  final Highlight highlight;

  @override
  ConsumerState<HighlightCard> createState() => _HighlightCardState();
}

class _HighlightCardState extends ConsumerState<HighlightCard> {
  final _boundary = GlobalKey();

  Future<void> _share() async {
    final png = await captureBoundary(_boundary);
    if (png == null) return;
    final h = widget.highlight;
    final name = memberName(widget.squad, h.uid);
    final best = h.best;
    final text = best == null
        ? '$name no ${widget.squad.name}'
        : 'Melhor partida de $name no ${widget.squad.name}: '
              '${best.championName} ${best.kda}';
    await ref.read(shareImageProvider)(png, text);
  }

  @override
  Widget build(BuildContext context) {
    final h = widget.highlight;
    final member = memberOf(widget.squad, h.uid);
    final text = Theme.of(context).textTheme;
    return Stack(
      children: [
        RepaintBoundary(
          key: _boundary,
          child: HextechCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    NetworkAvatar(url: member?.profileIconUrl, size: 40),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            memberName(widget.squad, h.uid),
                            style: text.titleMedium,
                          ),
                          Text(
                            '${h.games} partidas · ${widget.squad.name}',
                            style: text.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (h.best case final best?)
                  _GameLine(label: 'Melhor', game: best, good: true),
                if (h.worst case final worst?)
                  _GameLine(label: 'Pior', game: worst, good: false),
              ],
            ),
          ),
        ),
        Positioned(
          top: 4,
          right: 4,
          child: IconButton(
            tooltip: 'Compartilhar',
            icon: const Icon(Icons.share, color: BrandColors.gold),
            onPressed: _share,
          ),
        ),
      ],
    );
  }
}

class _GameLine extends StatelessWidget {
  const _GameLine({
    required this.label,
    required this.game,
    required this.good,
  });

  final String label;
  final GameRef game;
  final bool good;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Icon(
          good ? Icons.star : Icons.sentiment_very_dissatisfied,
          size: 18,
          color: good ? BrandColors.gold : BrandColors.red,
        ),
        const SizedBox(width: 8),
        SizedBox(width: 52, child: Text(label)),
        Expanded(
          child: Text(
            '${game.championName} · ${game.kda} · ${game.cs} CS',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        Text(game.win ? 'V' : 'D'),
      ],
    ),
  );
}
