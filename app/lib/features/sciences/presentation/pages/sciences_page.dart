import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/presentation/failure_messages.dart';
import '../../../../core/presentation/formatters.dart';
import '../../../../core/presentation/theme/brand_colors.dart';
import '../../../../core/presentation/widgets/hextech_decor.dart';
import '../../domain/entities/science.dart';
import '../providers/science_providers.dart';
import '../science_sorting.dart';
import '../widgets/role_icon.dart';
import '../widgets/science_card.dart';

/// Aba Ciências: builds incomuns de monochamps de elite que estão ganhando.
class SciencesPage extends ConsumerWidget {
  const SciencesPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final board = ref.watch(sciencesProvider);
    final role = ref.watch(scienceRoleFilterProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Ciências'),
        actions: [
          if (board case AsyncValue(value: SciencesBoard(:final builds))
              when builds.isNotEmpty)
            const _SortButton(),
        ],
        bottom: switch (board) {
          AsyncValue(value: final SciencesBoard value) => PreferredSize(
            preferredSize: const Size.fromHeight(20),
            child: Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'Patch ${value.patch} · atualizado '
                '${formatTimeAgo(value.updatedAt, now: DateTime.now())}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
          _ => null,
        },
      ),
      body: HextechBackdrop(
        child: switch (board) {
          AsyncValue(value: final SciencesBoard value)
              when value.builds.isNotEmpty =>
            _BuildList(builds: value.builds, role: role),
          AsyncValue(hasValue: true) => const _Message(
            icon: Icons.science_outlined,
            title: 'Nenhuma ciência ainda',
            body:
                'As builds aparecem depois de alguns dias de coleta de '
                'partidas dos monochamps de elite.',
          ),
          AsyncValue(:final error?) => _Message(
            icon: Icons.cloud_off,
            title: shortFailureMessage(error),
            body: 'Tente de novo em instantes.',
          ),
          _ => const Center(child: CircularProgressIndicator()),
        },
      ),
    );
  }
}

class _BuildList extends ConsumerWidget {
  const _BuildList({required this.builds, required this.role});

  final List<ScienceBuild> builds;
  final ScienceRole? role;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sort = ref.watch(scienceSortProvider);
    final tiers = ref.watch(scienceTierFilterProvider);
    final sections = arrangeSciences(
      builds,
      role: role,
      tiers: tiers,
      sort: sort,
    );
    final filter = ref.read(scienceRoleFilterProvider.notifier);
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
            child: Row(
              spacing: 8,
              children: [
                ChoiceChip(
                  label: const Text('Todas'),
                  selected: role == null,
                  onSelected: (_) => filter.select(null),
                ),
                for (final r in ScienceRole.values)
                  ChoiceChip(
                    label: RoleIcon(role: r),
                    showCheckmark: false,
                    selected: role == r,
                    onSelected: (_) => filter.select(r),
                  ),
              ],
            ),
          ),
        ),
        if (sort != ScienceSort.tierBest || tiers.isNotEmpty)
          SliverToBoxAdapter(
            child: _ActiveChoices(sort: sort, tiers: tiers),
          ),
        if (sections.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: tiers.isEmpty
                ? const _Message(
                    icon: Icons.filter_alt_off,
                    title: 'Nenhuma ciência nesta rota',
                    body: 'Tente outra rota ou "Todas".',
                  )
                : const _Message(
                    icon: Icons.filter_alt_off,
                    title: 'Nenhuma ciência com esses filtros',
                    body: 'Mude a rota ou os tiers em "Ordenar e filtrar".',
                  ),
          )
        else
          for (final (:tier, :builds) in sections) ...[
            if (tier != null)
              SliverToBoxAdapter(child: _TierHeader(tier: tier)),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(8, tier == null ? 8 : 0, 8, 0),
              sliver: SliverList.builder(
                itemCount: builds.length,
                itemBuilder: (_, i) => ScienceCard(science: builds[i]),
              ),
            ),
          ],
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );
  }
}

/// Cabeçalho de cada faixa: "Tier S" com a cor do tier e uma linha.
class _TierHeader extends StatelessWidget {
  const _TierHeader({required this.tier});

  final ScienceTier tier;

  @override
  Widget build(BuildContext context) {
    final color = TierBadge.colorOf(tier);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        spacing: 10,
        children: [
          TierBadge(tier: tier, size: 24),
          Text(
            'Tier ${tier.label}',
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(color: color),
          ),
          Expanded(child: Divider(color: color.withValues(alpha: 0.4))),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.title, required this.body});

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 56, color: Theme.of(context).colorScheme.outline),
          const SizedBox(height: 12),
          Text(
            title,
            style: Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 4),
          Text(body, textAlign: TextAlign.center),
        ],
      ),
    ),
  );
}

/// Botão "Ordenar e filtrar" da AppBar. A bolinha ciano avisa que a lista
/// não está na ordem padrão ou está filtrada por tier.
class _SortButton extends ConsumerWidget {
  const _SortButton();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final changed =
        ref.watch(scienceSortProvider) != ScienceSort.tierBest ||
        ref.watch(scienceTierFilterProvider).isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: IconButton(
        tooltip: 'Ordenar e filtrar',
        icon: Badge(
          isLabelVisible: changed,
          smallSize: 8,
          backgroundColor: BrandColors.cyan,
          child: const Icon(Icons.sort),
        ),
        onPressed: () => showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          isScrollControlled: true,
          builder: (_) => const _SortSheet(),
        ),
      ),
    );
  }
}

/// A folha de "Ordenar e filtrar". Cada toque vale na hora: a lista atrás
/// já muda, e o "Pronto" só fecha.
class _SortSheet extends ConsumerWidget {
  const _SortSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sort = ref.watch(scienceSortProvider);
    final tiers = ref.watch(scienceTierFilterProvider);
    final sortChoice = ref.read(scienceSortProvider.notifier);
    final tierFilter = ref.read(scienceTierFilterProvider.notifier);

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const HextechHeading('Ordenar por'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final option in ScienceSort.values)
                  ChoiceChip(
                    label: Text(option.label),
                    selected: sort == option,
                    onSelected: (_) => sortChoice.select(option),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            const HextechHeading('Mostrar só os tiers'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final tier in ScienceTier.values)
                  FilterChip(
                    avatar: TierBadge(tier: tier, size: 20),
                    label: Text('Tier ${tier.label}'),
                    showCheckmark: false,
                    selected: tiers.contains(tier),
                    onSelected: (_) => tierFilter.toggle(tier),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              tiers.isEmpty
                  ? 'Nenhum marcado: mostra todos.'
                  : 'Só os tiers marcados aparecem.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                TextButton(
                  onPressed: () {
                    sortChoice.select(ScienceSort.tierBest);
                    tierFilter.clear();
                  },
                  child: const Text('Limpar'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Pronto'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Resumo do que está valendo, quando não é o padrão, com o "Limpar" à mão.
class _ActiveChoices extends ConsumerWidget {
  const _ActiveChoices({required this.sort, required this.tiers});

  final ScienceSort sort;
  final Set<ScienceTier> tiers;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final parts = [
      if (sort != ScienceSort.tierBest) sort.label,
      if (tiers.isNotEmpty)
        'Tiers ${[for (final t in ScienceTier.values)
          if (tiers.contains(t)) t.label].join(', ')}',
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 0),
      child: Row(
        children: [
          const Icon(Icons.tune, size: 16, color: BrandColors.gold),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              parts.join(' · '),
              style: Theme.of(context).textTheme.bodySmall,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton(
            onPressed: () {
              ref
                  .read(scienceSortProvider.notifier)
                  .select(ScienceSort.tierBest);
              ref.read(scienceTierFilterProvider.notifier).clear();
            },
            child: const Text('Limpar'),
          ),
        ],
      ),
    );
  }
}
