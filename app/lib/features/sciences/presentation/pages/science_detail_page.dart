import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/presentation/failure_messages.dart';
import '../../../../core/presentation/theme/brand_colors.dart';
import '../../../../core/presentation/widgets/hextech.dart';
import '../../domain/entities/science.dart';
import '../providers/science_providers.dart';
import '../widgets/role_icon.dart';
import '../widgets/science_card.dart';

String _share(int games, int total) =>
    total == 0 ? '' : '${(games * 100 / total).round()}%';

/// A build completa de uma Ciência, para o jogador copiar: os itens que
/// valem no squad, a sugestão do resto, runas e habilidades. Lê a mesma
/// publicação da lista, em tempo real.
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
        AsyncValue(value: _?) when science != null => ScienceBuildView(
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

/// O conteúdo da tela da build, também usado na vitória de um colega.
class ScienceBuildView extends StatelessWidget {
  const ScienceBuildView({
    super.key,
    required this.science,
    this.played,
    this.playedTier,
  });

  final ScienceBuild science;

  /// O que alguém do squad fez numa partida com esta build (logo após o topo).
  final Widget? played;

  /// O tier que valeu naquela partida. O topo mostra este, e não o de hoje: o
  /// tier muda a cada publicação, e dois na mesma tela confundem.
  final ScienceTier? playedTier;

  @override
  Widget build(BuildContext context) => ListView(
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
    children: [
      _Hero(science: science, tier: playedTier ?? science.tier),
      if (played case final played?) ...[const SizedBox(height: 12), played],
      if (science.spells != null || science.starters != null) ...[
        const SizedBox(height: 12),
        HextechPanel(
          title: 'Começo de jogo',
          child: _Opening(science: science),
        ),
      ],
      const SizedBox(height: 12),
      HextechPanel(
        title: 'Itens principais',
        child: _CoreItems(science: science),
      ),
      const SizedBox(height: 12),
      HextechPanel(
        title: 'Próximos itens',
        subtitle: 'O que a build compra depois, em cada posição.',
        child: _NextItems(science: science),
      ),
      const SizedBox(height: 12),
      HextechPanel(
        title: 'Runas',
        child: _Runes(science: science),
      ),
      if (science.skills.isNotEmpty) ...[
        const SizedBox(height: 12),
        HextechPanel(
          title: 'Habilidades',
          subtitle: 'Maximizar: ${science.maxOrder}',
          child: _SkillGrid(skills: science.skills),
        ),
      ],
    ],
  );
}

/// Topo: retrato do campeão na moldura dourada, título em serifa, rota, tier
/// e as taxas, sobre um fundo que escurece para baixo.
class _Hero extends StatelessWidget {
  const _Hero({required this.science, required this.tier});

  final ScienceBuild science;
  final ScienceTier tier;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF13233D), BrandColors.void0],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 20, 8, 4),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                HextechFrame(
                  highlight: true,
                  cut: 12,
                  child: _ChampionPortrait(
                    url: science.championIconUrl,
                    size: 76,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 6,
                    children: [
                      Text(science.title, style: text.headlineSmall),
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
                const SizedBox(width: 8),
                TierBadge(tier: tier, size: 40),
              ],
            ),
            const SizedBox(height: 16),
            const HextechRule(height: 10),
            const SizedBox(height: 12),
            ScienceRates(science: science),
            if (science.games > 0) ...[
              const SizedBox(height: 8),
              Text(
                ScienceRates.sampleOf(science),
                style: text.bodySmall,
                textAlign: TextAlign.center,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Retrato quadrado do campeão (a moldura chanfrada recorta os cantos).
class _ChampionPortrait extends StatelessWidget {
  const _ChampionPortrait({required this.url, required this.size});

  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final fallback = SizedBox.square(
      dimension: size,
      child: const Icon(Icons.shield, color: BrandColors.gold),
    );
    return url == null
        ? fallback
        : Image.network(
            url!,
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => fallback,
          );
  }
}

/// Feitiços e itens iniciais: a escolha mais usada, com a taxa de vitória, e
/// as alternativas.
class _Opening extends StatelessWidget {
  const _Opening({required this.science});

  final ScienceBuild science;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 16,
    children: [
      if (science.spells case final spells?)
        _LoadoutSection(
          title: 'Feitiços',
          loadout: spells,
          buildGames: science.games,
        ),
      if (science.starters case final starters?)
        _LoadoutSection(
          title: 'Itens iniciais',
          loadout: starters,
          buildGames: science.games,
        ),
    ],
  );
}

class _LoadoutSection extends StatelessWidget {
  const _LoadoutSection({
    required this.title,
    required this.loadout,
    required this.buildGames,
  });

  /// Com menos partidas que isto, a taxa de vitória é ruído (3 de 8 = 38%) e
  /// contradiz a da build, que soma todas.
  static const _minGamesForWinRate = 20;

  final String title;
  final Loadout loadout;

  /// Partidas da build; a coleta só tem os feitiços e os itens iniciais de
  /// uma parte delas (começou a guardá-los depois).
  final int buildGames;

  String _rates(LoadoutOption option) => [
    '${_share(option.games, loadout.games)} das partidas',
    if (option.games >= _minGamesForWinRate)
      '${(option.winRate * 100).round()}% de vitória',
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final names = [
      for (final p in loadout.main.pieces)
        p.count > 1 ? '${p.item.name} ×${p.count}' : p.item.name,
    ].join(' + ');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        Row(
          spacing: 8,
          children: [
            Text(title, style: text.labelMedium),
            if (loadout.unusual) const UnusualBadge(),
          ],
        ),
        LoadoutIcons(option: loadout.main, size: 40),
        Text(names, style: text.bodyMedium),
        Text(_rates(loadout.main), style: text.bodySmall),
        for (final option in loadout.alternatives)
          Row(
            spacing: 8,
            children: [
              Text('ou', style: text.labelSmall),
              LoadoutIcons(option: option, size: 24),
              Flexible(child: Text(_rates(option), style: text.labelSmall)),
            ],
          ),
        if (loadout.games < buildGames)
          Text(
            'Dado de ${loadout.games} das $buildGames partidas da build.',
            style: text.labelSmall,
          ),
      ],
    );
  }
}

/// Os itens que valem no bônus do squad, grandes e numerados. As botas
/// ficam à parte: todo campeão compra, então não contam.
class _CoreItems extends StatelessWidget {
  const _CoreItems({required this.science});

  final ScienceBuild science;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final count = science.items.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (i, item) in science.items.indexed) ...[
              if (i > 0)
                const Padding(
                  padding: EdgeInsets.only(top: 18),
                  child: Icon(
                    Icons.chevron_right,
                    size: 20,
                    color: BrandColors.goldDark,
                  ),
                ),
              Expanded(
                child: _ItemTile(order: '${i + 1}º', item: item),
              ),
            ],
          ],
        ),
        const SizedBox(height: 14),
        _Note(
          icon: Icons.military_tech,
          color: BrandColors.gold,
          text: count == 1
              ? 'Este item vale para o bônus do squad: mesmo campeão, rota '
                    'e item.'
              : 'Estes $count valem para o bônus do squad: mesmo campeão, '
                    'rota e itens nesta ordem.',
        ),
        if (science.boots case final boots?) ...[
          const SizedBox(height: 14),
          const Divider(height: 1),
          const SizedBox(height: 14),
          Row(
            children: [
              HextechFrame(child: ScienceItemIcon(item: boots, size: 36)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text('Botas', style: text.labelMedium),
                    Text(boots.name, style: text.bodyMedium),
                    Text(
                      'Fora da contagem: todo campeão compra.',
                      style: text.bodySmall,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile({required this.order, required this.item});

  final String order;
  final ScienceItem item;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      spacing: 6,
      children: [
        HextechFrame(
          highlight: true,
          child: ScienceItemIcon(item: item, size: 50),
        ),
        Text(
          order,
          style: const TextStyle(
            fontFamily: 'Cardo',
            fontWeight: FontWeight.w700,
            fontSize: 15,
            color: BrandColors.gold,
          ),
        ),
        Text(
          item.name,
          style: text.bodySmall?.copyWith(color: BrandColors.goldLight),
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ],
    );
  }
}

/// Do 4º item em diante: o mais comprado em cada posição e as alternativas,
/// com a fatia das partidas.
class _NextItems extends StatelessWidget {
  const _NextItems({required this.science});

  final ScienceBuild science;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    if (science.nextItems.isEmpty) {
      return Text(
        'A sugestão aparece quando a coleta juntar partidas desta build que '
        'passam do ${science.items.length}º item.',
        style: text.bodySmall,
      );
    }
    final first = science.items.length + 1;
    return Column(
      spacing: 14,
      children: [
        for (final (i, slot) in science.nextItems.indexed)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 34,
                child: Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    '${first + i}º',
                    style: const TextStyle(
                      fontFamily: 'Cardo',
                      fontWeight: FontWeight.w700,
                      fontSize: 15,
                      color: BrandColors.gold,
                    ),
                  ),
                ),
              ),
              HextechFrame(
                child: ScienceItemIcon(item: slot.main.item, size: 40),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(slot.main.item.name, style: text.bodyMedium),
                    Text(
                      '${_share(slot.main.games, slot.games)} das partidas',
                      style: text.bodySmall,
                    ),
                    if (slot.alternatives.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('ou', style: text.labelSmall),
                          for (final option in slot.alternatives)
                            _Alternative(
                              item: option.item,
                              share: _share(option.games, slot.games),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
      ],
    );
  }
}

class _Alternative extends StatelessWidget {
  const _Alternative({required this.item, required this.share});

  final ScienceItem item;
  final String share;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      HextechFrame(cut: 4, child: ScienceItemIcon(item: item, size: 24)),
      Text(share, style: Theme.of(context).textTheme.labelSmall),
    ],
  );
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.color, required this.text});

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(
      color: color.withValues(alpha: 0.10),
      shape: BeveledRectangleBorder(
        borderRadius: const BorderRadius.all(Radius.circular(6)),
        side: BorderSide(color: color.withValues(alpha: 0.5)),
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: Row(
        spacing: 8,
        children: [
          Icon(icon, size: 20, color: color),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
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
      Text(
        style.name,
        style: Theme.of(context).textTheme.labelLarge
            ?.copyWith(color: BrandColors.gold),
      ),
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
    final icon = RuneIcon(rune: rune, size: size);
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Row(
        spacing: 12,
        children: [
          if (emphasis)
            // A runa principal num anel dourado.
            DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: BrandColors.gold, width: 2),
                boxShadow: [
                  BoxShadow(
                    color: BrandColors.gold.withValues(alpha: 0.25),
                    blurRadius: 10,
                  ),
                ],
              ),
              child: Padding(padding: const EdgeInsets.all(2), child: icon),
            )
          else
            icon,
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

/// Grade de habilidades como no cliente: uma linha por tecla (Q, W, E, R) e
/// uma coluna por nível, com a casa do nível marcada.
class _SkillGrid extends StatelessWidget {
  const _SkillGrid({required this.skills});

  final String skills;

  @override
  Widget build(BuildContext context) {
    final levels = skills.split('');
    return LayoutBuilder(
      builder: (context, constraints) {
        const label = 22.0;
        const gap = 2.0;
        final cell = ((constraints.maxWidth - label) / 18 - gap).clamp(
          10.0,
          22.0,
        );
        return Column(
          spacing: gap,
          children: [
            for (final key in 'QWER'.split(''))
              Row(
                children: [
                  SizedBox(
                    width: label,
                    child: Text(
                      key,
                      style: TextStyle(
                        fontFamily: 'Cardo',
                        fontWeight: FontWeight.w700,
                        color: key == 'R' ? BrandColors.red : BrandColors.gold,
                      ),
                    ),
                  ),
                  for (final (i, upped) in levels.indexed)
                    Padding(
                      padding: const EdgeInsets.only(right: gap),
                      child: upped == key
                          ? Tooltip(
                              message: 'Nível ${i + 1}',
                              child: _SkillCell(
                                size: cell,
                                level: i + 1,
                                ultimate: key == 'R',
                              ),
                            )
                          : _SkillCell(size: cell),
                    ),
                ],
              ),
          ],
        );
      },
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

class _SkillCell extends StatelessWidget {
  const _SkillCell({required this.size, this.level, this.ultimate = false});

  final double size;
  final int? level; // null = casa vazia
  final bool ultimate;

  @override
  Widget build(BuildContext context) {
    final edge = ultimate ? BrandColors.red : BrandColors.gold;
    return Container(
      width: size,
      height: size + 4,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: level == null
            ? BrandColors.navyLight
            : (ultimate ? BrandColors.redDark : BrandColors.goldDark),
        border: level == null ? null : Border.all(color: edge),
      ),
      child: level == null
          ? null
          : Text(
              '$level',
              style: TextStyle(
                fontSize: size * 0.5,
                color: BrandColors.goldLight,
                fontWeight: FontWeight.w600,
              ),
            ),
    );
  }
}
