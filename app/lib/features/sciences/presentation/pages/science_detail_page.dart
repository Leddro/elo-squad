import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/presentation/failure_messages.dart';
import '../../../../core/presentation/widgets/network_avatar.dart';
import '../../domain/entities/science.dart';
import '../providers/science_providers.dart';
import '../widgets/role_icon.dart';
import '../widgets/science_card.dart';

/// A build completa de uma Ciência, para o jogador copiar: runas, itens na
/// ordem e habilidades. Lê a mesma publicação da lista, em tempo real.
class ScienceDetailPage extends ConsumerWidget {
  const ScienceDetailPage({super.key, required this.scienceId});

  final String scienceId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final board = ref.watch(sciencesProvider);
    final science = board.value?.builds
        .where((b) => b.id == scienceId)
        .firstOrNull;
    return Scaffold(
      appBar: AppBar(title: const Text('Build')),
      body: switch (board) {
        AsyncValue(value: _?) when science != null => _BuildView(
          science: science,
        ),
        AsyncValue(value: _?) || AsyncData() => const _Message(
          'Esta Ciência saiu da lista na última atualização.',
        ),
        AsyncError(:final error) => _Message(shortFailureMessage(error)),
        _ => const Center(child: CircularProgressIndicator()),
      },
    );
  }
}

class _BuildView extends StatelessWidget {
  const _BuildView({required this.science});

  final ScienceBuild science;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            NetworkAvatar(
              url: science.championIconUrl,
              size: 64,
              fallbackIcon: Icons.shield,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Text(science.title, style: text.titleLarge),
                  Row(
                    spacing: 6,
                    children: [
                      RoleIcon(role: science.role, size: 18),
                      Flexible(
                        child: Text(
                          science.championName,
                          style: text.bodyMedium,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            TierBadge(tier: science.tier),
          ],
        ),
        const SizedBox(height: 16),
        ScienceRates(science: science),
        _Section(
          title: 'Runas',
          child: _Runes(science: science),
        ),
        _Section(
          title: 'Itens na ordem',
          child: _Items(science: science),
        ),
        if (science.skills.isNotEmpty)
          _Section(
            title: 'Habilidades · ${science.maxOrder}',
            child: SkillOrder(skills: science.skills),
          ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        child,
      ],
    ),
  );
}

class _Runes extends StatelessWidget {
  const _Runes({required this.science});

  final ScienceBuild science;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final page = science.runes;
    if (page == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 8,
        children: [
          if (science.keystone case final keystone?)
            _RuneRow(rune: keystone, size: 44, emphasis: true),
          Text(
            'A página completa aparece quando a coleta juntar partidas '
            'desta build com as runas.',
            style: text.bodySmall,
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        _StyleHeader(style: page.primaryStyle),
        for (final (i, rune) in page.primary.indexed)
          _RuneRow(rune: rune, size: i == 0 ? 44 : 32, emphasis: i == 0),
        const SizedBox(height: 8),
        _StyleHeader(style: page.secondaryStyle),
        for (final rune in page.secondary) _RuneRow(rune: rune, size: 32),
        const SizedBox(height: 8),
        Text('Fragmentos', style: text.labelMedium),
        for (final shard in page.shards) _RuneRow(rune: shard, size: 24),
        if (science.games > 0) ...[
          const SizedBox(height: 4),
          Text(
            'Página usada em ${page.games} de ${science.games} partidas '
            'desta build.',
            style: text.bodySmall,
          ),
        ],
      ],
    );
  }
}

class _StyleHeader extends StatelessWidget {
  const _StyleHeader({required this.style});

  final ScienceRune style;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 8,
    children: [
      RuneIcon(rune: style, size: 22),
      Text(style.name, style: Theme.of(context).textTheme.labelLarge),
    ],
  );
}

class _RuneRow extends StatelessWidget {
  const _RuneRow({
    required this.rune,
    required this.size,
    this.emphasis = false,
  });

  final ScienceRune rune;
  final double size;
  final bool emphasis;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Row(
        spacing: 12,
        children: [
          RuneIcon(rune: rune, size: size),
          Expanded(
            child: Text(
              rune.name,
              style: emphasis ? text.titleSmall : text.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

class _Items extends StatelessWidget {
  const _Items({required this.science});

  final ScienceBuild science;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget row(String order, ScienceItem item) => Row(
      spacing: 12,
      children: [
        SizedBox(width: 44, child: Text(order, style: text.labelMedium)),
        ScienceItemIcon(item: item, size: 40),
        Expanded(child: Text(item.name, style: text.bodyMedium)),
      ],
    );
    return Column(
      spacing: 8,
      children: [
        for (final (i, item) in science.items.indexed) row('${i + 1}º', item),
        if (science.boots case final boots?) row('Botas', boots),
      ],
    );
  }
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
