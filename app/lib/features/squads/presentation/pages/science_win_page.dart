import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/presentation/failure_messages.dart';
import '../../../../core/presentation/theme/brand_colors.dart';
import '../../../../core/presentation/widgets/hextech.dart';
import '../../../../core/presentation/widgets/network_avatar.dart';
import '../../../sciences/domain/entities/science.dart';
import '../../../sciences/presentation/pages/science_detail_page.dart';
import '../../../sciences/presentation/providers/science_providers.dart';
import '../../../sciences/presentation/widgets/science_card.dart';
import '../../domain/entities/squad_ranking.dart';
import '../providers/squad_providers.dart';
import '../widgets/ranking_section.dart';

/// A build de uma vitória com Ciência de alguém do squad: os itens daquela
/// partida e, embaixo, a build publicada (runas, habilidades, próximos itens).
class ScienceWinPage extends ConsumerWidget {
  const ScienceWinPage({
    super.key,
    required this.squadId,
    required this.uid,
    required this.matchId,
  });

  final String squadId;
  final String uid;
  final String matchId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ranking = ref.watch(latestRankingProvider(squadId));
    final entry = ranking.value?.entries.where((e) => e.uid == uid).firstOrNull;
    final win = entry?.scienceWins
        .where((w) => w.matchId == matchId)
        .firstOrNull;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          entry == null ? 'Build' : 'Build de ${entry.riotId.gameName}',
        ),
      ),
      body: switch (ranking) {
        _ when entry != null && win != null => _WinView(
          win: win,
          board: ref.watch(sciencesProvider),
        ),
        AsyncValue(hasValue: true) => const _Message(
          'Esta partida não está mais no ranking do período.',
        ),
        AsyncValue(:final error?) => _Message(shortFailureMessage(error)),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _WinView extends StatelessWidget {
  const _WinView({required this.win, required this.board});

  final ScienceWin win;
  final AsyncValue<SciencesBoard?> board;

  @override
  Widget build(BuildContext context) {
    final science = win.scienceIn(board.value);
    final played = HextechPanel(
      title: 'Nesta partida',
      subtitle: [
        'Vitória em ${dayMonthTime(win.playedAt)} · Tier ${win.tier} · '
            '+${win.bonus} pts',
        if (science != null && science.tier.label != win.tier)
          'Hoje esta build está no Tier ${science.tier.label}.',
      ].join('\n'),
      child: _PlayedItems(win: win),
    );
    if (science != null) {
      return ScienceBuildView(
        science: science,
        played: played,
        playedTier: ScienceTier.fromLabel(win.tier),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        ListTile(
          leading: NetworkAvatar(
            url: win.iconUrlIn(board.value),
            size: 56,
            fallbackIcon: Icons.shield,
          ),
          title: Text(
            win.title,
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          subtitle: Text(win.championName),
        ),
        const SizedBox(height: 12),
        played,
        const SizedBox(height: 12),
        switch (board) {
          AsyncValue(hasValue: true) => const _Message(
            'Esta Ciência saiu da lista: runas e habilidades não estão mais '
            'disponíveis.',
          ),
          AsyncValue(:final error?) => _Message(shortFailureMessage(error)),
          _ => const Center(child: CircularProgressIndicator()),
        },
      ],
    );
  }
}

/// Os itens completos na ordem em que foram comprados, e as botas.
class _PlayedItems extends StatelessWidget {
  const _PlayedItems({required this.win});

  final ScienceWin win;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    if (win.items.isEmpty) {
      return Text(
        'Os itens desta partida não foram guardados.',
        style: text.bodySmall,
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 12,
      children: [
        Text('Itens, na ordem de compra', style: text.labelMedium),
        for (final (i, item) in win.items.indexed)
          _ItemRow(label: '${i + 1}º', item: item),
        if (win.boots case final boots?) _ItemRow(label: 'Botas', item: boots),
      ],
    );
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.label, required this.item});

  final String label;
  final ScienceItem item;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(
        width: 48,
        child: Text(
          label,
          style: const TextStyle(
            fontFamily: 'Cardo',
            fontWeight: FontWeight.w700,
            fontSize: 15,
            color: BrandColors.gold,
          ),
        ),
      ),
      HextechFrame(child: ScienceItemIcon(item: item, size: 40)),
      const SizedBox(width: 12),
      Expanded(
        child: Text(item.name, style: Theme.of(context).textTheme.bodyMedium),
      ),
    ],
  );
}

class _Message extends StatelessWidget {
  const _Message(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(message, textAlign: TextAlign.center),
    ),
  );
}
