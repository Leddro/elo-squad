import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/presentation/theme/brand_colors.dart';
import '../../../../core/presentation/widgets/network_avatar.dart';
import '../../../../core/router/app_router.dart';
import '../../domain/entities/science.dart';
import 'role_icon.dart';

/// Uma Ciência: campeão, rota, título, itens em ordem e habilidades. Tocar
/// abre a build completa, com as runas.
class ScienceCard extends StatelessWidget {
  const ScienceCard({super.key, required this.science});

  final ScienceBuild science;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.pushNamed(
          Routes.science,
          pathParameters: {'scienceId': science.id},
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  NetworkAvatar(
                    url: science.championIconUrl,
                    size: 44,
                    fallbackIcon: Icons.shield,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(science.title, style: text.titleMedium),
                        Row(
                          spacing: 6,
                          children: [
                            RoleIcon(role: science.role, size: 16),
                            Flexible(
                              child: Text(
                                science.championName,
                                style: text.bodySmall,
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
              if (science.source case final source?) ...[
                const SizedBox(height: 8),
                ActionChip(
                  avatar: const Icon(Icons.play_circle_outline, size: 18),
                  label: Text('Vídeo do $source'),
                  onPressed: science.videoUrl == null
                      ? null
                      : () => launchUrl(
                          Uri.parse(science.videoUrl!),
                          mode: LaunchMode.externalApplication,
                        ),
                ),
              ],
              const SizedBox(height: 10),
              ScienceRates(science: science),
              if (science.spells != null || science.starters != null) ...[
                const SizedBox(height: 12),
                _OpeningRow(science: science),
              ],
              const SizedBox(height: 12),
              Text('Itens principais', style: text.labelMedium),
              const SizedBox(height: 4),
              _ItemSequence(items: science.items, boots: science.boots),
              if (science.skills.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Habilidades · ${science.maxOrder}',
                  style: text.labelMedium,
                ),
                const SizedBox(height: 4),
                SkillOrder(skills: science.skills),
              ],
              const SizedBox(height: 8),
              _OpenHint(keystone: science.keystone),
            ],
          ),
        ),
      ),
    );
  }
}

/// Como a build começa: os feitiços e os itens iniciais mais usados.
class _OpeningRow extends StatelessWidget {
  const _OpeningRow({required this.science});

  final ScienceBuild science;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget group(String label, Loadout loadout) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Text(label, style: text.labelMedium),
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 6,
          children: [
            LoadoutIcons(option: loadout.main, size: 28),
            if (loadout.unusual) const UnusualBadge(),
          ],
        ),
      ],
    );
    return Wrap(
      spacing: 24,
      runSpacing: 8,
      children: [
        if (science.spells case final spells?) group('Feitiços', spells),
        if (science.starters case final starters?)
          group('Itens iniciais', starters),
      ],
    );
  }
}

/// Ícones de uma escolha de feitiços ou de itens iniciais; "×2" quando o
/// mesmo item é comprado mais de uma vez.
class LoadoutIcons extends StatelessWidget {
  const LoadoutIcons({super.key, required this.option, required this.size});

  final LoadoutOption option;
  final double size;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 4,
    children: [
      for (final piece in option.pieces) ...[
        ScienceItemIcon(item: piece.item, size: size),
        if (piece.count > 1)
          Text(
            '×${piece.count}',
            style: Theme.of(context).textTheme.labelMedium,
          ),
      ],
    ],
  );
}

/// Marca a escolha que quase ninguém faz com o campeão nesta rota.
class UnusualBadge extends StatelessWidget {
  const UnusualBadge({super.key});

  @override
  Widget build(BuildContext context) => Tooltip(
    message: 'Menos de 10% das partidas do campeão nesta rota',
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: BrandColors.gold),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          'Raro',
          style: Theme.of(context).textTheme.labelSmall
              ?.copyWith(color: BrandColors.gold),
        ),
      ),
    ),
  );
}

/// Rodapé do card: a runa principal (se já houver) e o convite para abrir.
class _OpenHint extends StatelessWidget {
  const _OpenHint({required this.keystone});

  final ScienceRune? keystone;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final primary = Theme.of(context).colorScheme.primary;
    return Row(
      children: [
        if (keystone case final rune?) ...[
          RuneIcon(rune: rune, size: 24),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              rune.name,
              style: text.bodySmall,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ] else
          const Spacer(),
        Text('Ver build', style: text.labelMedium?.copyWith(color: primary)),
        Icon(Icons.chevron_right, size: 18, color: primary),
      ],
    );
  }
}

/// Ícone redondo de runa (ou de árvore/fragmento), com o nome no Tooltip.
class RuneIcon extends StatelessWidget {
  const RuneIcon({super.key, required this.rune, required this.size});

  final ScienceRune rune;
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: rune.name,
    child: Semantics(
      label: rune.name,
      child: NetworkAvatar(
        url: rune.iconUrl,
        size: size,
        fallbackIcon: Icons.auto_awesome,
      ),
    ),
  );
}

/// Win rate da build, pick rate e ban rate do campeão (rota) no elo alto.
class ScienceRates extends StatelessWidget {
  const ScienceRates({super.key, required this.science});

  final ScienceBuild science;

  /// De quantas partidas vem a taxa de vitória.
  static String sampleOf(ScienceBuild science) =>
      switch (science.winRateBasis) {
        WinRateBasis.build => '${science.games} partidas com esta build',
        WinRateBasis.specialist =>
          '${science.games} partidas de especialistas nesta build',
        WinRateBasis.style =>
          '${science.games} partidas deste estilo, somando as ordens de compra',
        WinRateBasis.champion =>
          '*Do campeão (${science.games} partidas): a build ainda tem poucas',
        WinRateBasis.video => 'Taxa informada no vídeo',
        WinRateBasis.none => 'Sem partidas com esta build ainda',
      };

  static String _percent(double value) =>
      '${(value * 100).toStringAsFixed(1).replaceAll('.', ',')}%';

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    Widget stat(String label, String value, {String? hint}) => Expanded(
      child: Tooltip(
        message: hint ?? label,
        child: Column(
          children: [
            Text(value, style: text.titleSmall),
            Text(label, style: text.labelSmall),
          ],
        ),
      ),
    );
    return Row(
      children: [
        stat(
          switch (science.winRateBasis) {
            WinRateBasis.champion => 'Win rate*',
            _ => 'Win rate',
          },
          science.winRateBasis == WinRateBasis.none
              ? '—'
              : _percent(science.winRate),
          hint: sampleOf(science),
        ),
        stat('Pick rate', _percent(science.pickRate)),
        stat('Ban rate', _percent(science.banRate)),
      ],
    );
  }
}

class _ItemSequence extends StatelessWidget {
  const _ItemSequence({required this.items, required this.boots});

  final List<ScienceItem> items;
  final ScienceItem? boots;

  @override
  Widget build(BuildContext context) {
    final arrow = Icon(
      Icons.chevron_right,
      size: 18,
      color: Theme.of(context).colorScheme.outline,
    );
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 2,
      runSpacing: 4,
      children: [
        for (final (i, item) in items.indexed) ...[
          if (i > 0) arrow,
          ScienceItemIcon(item: item),
        ],
        // Botas à parte: todo campeão compra, não são um dos itens principais.
        if (boots case final boots?) ...[
          Container(
            width: 1,
            height: 28,
            margin: const EdgeInsets.symmetric(horizontal: 10),
            color: Theme.of(context).colorScheme.outline,
          ),
          ScienceItemIcon(item: boots),
        ],
      ],
    );
  }
}

class ScienceItemIcon extends StatelessWidget {
  const ScienceItemIcon({super.key, required this.item, this.size = 36});

  final ScienceItem item;
  final double size;

  @override
  Widget build(BuildContext context) {
    final empty = Container(
      width: size,
      height: size,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: const Icon(Icons.inventory_2_outlined, size: 18),
    );
    return Tooltip(
      message: item.name,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: item.iconUrl == null
            ? empty
            : Image.network(
                item.iconUrl!,
                width: size,
                height: size,
                semanticLabel: item.name,
                errorBuilder: (_, _, _) => empty,
              ),
      ),
    );
  }
}

/// Uma casinha por nível (1 a 18) com a habilidade upada; R em destaque.
class SkillOrder extends StatelessWidget {
  const SkillOrder({super.key, required this.skills});

  final String skills;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Wrap(
      spacing: 3,
      runSpacing: 3,
      children: [
        for (final (i, key) in skills.split('').indexed)
          Tooltip(
            message: 'Nível ${i + 1}',
            child: Container(
              width: 18,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: key == 'R'
                    ? colors.primaryContainer
                    : colors.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                key,
                style: text.labelSmall?.copyWith(
                  fontWeight: key == 'R' ? FontWeight.bold : null,
                ),
              ),
            ),
          ),
      ],
    );
  }
}
