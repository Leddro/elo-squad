import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/presentation/failure_messages.dart';
import '../../../../core/presentation/formatters.dart';
import '../../../../core/presentation/theme/brand_colors.dart';
import '../../../../core/presentation/widgets/hextech.dart';
import '../../../../core/presentation/widgets/hextech_decor.dart';
import '../../../../core/presentation/widgets/network_avatar.dart';
import '../../../sciences/presentation/widgets/role_icon.dart';
import '../../domain/entities/match_detail.dart';
import '../match_formatters.dart';
import '../providers/match_history_providers.dart';
import '../widgets/match_tile.dart';

/// Uma partida do histórico: o resumo de quem foi buscado (já salvo no
/// aparelho, aparece na hora) e o placar dos dois times, vindo do proxy.
class MatchDetailPage extends ConsumerWidget {
  const MatchDetailPage({
    super.key,
    required this.puuid,
    required this.matchId,
  });

  final String puuid;
  final String matchId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref
        .watch(matchHistoryProvider(puuid))
        .value
        ?.matches
        .where((m) => m.matchId == matchId)
        .firstOrNull;
    final provider = matchDetailProvider((puuid: puuid, matchId: matchId));
    final detail = ref.watch(provider);

    return Scaffold(
      appBar: AppBar(title: const Text('Partida')),
      body: HextechBackdrop(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
          children: [
            if (summary != null) MatchTile(match: summary),
            const SizedBox(height: 12),
            ...switch (detail) {
              AsyncValue(:final value?) => [
                for (final team in value.teams) ...[
                  _TeamPanel(team: team, topDamage: value.topDamage),
                  const SizedBox(height: 12),
                ],
              ],
              AsyncValue(:final error?, isLoading: false) => [
                _ErrorPanel(
                  message: shortFailureMessage(error),
                  onRetry: () => ref.invalidate(provider),
                ),
              ],
              _ => const [
                Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ],
            },
          ],
        ),
      ),
    );
  }
}

class _TeamPanel extends StatelessWidget {
  const _TeamPanel({required this.team, required this.topDamage});

  final MatchTeam team;
  final int topDamage;

  @override
  Widget build(BuildContext context) => HextechPanel(
    title: switch (team.placement) {
      final placement? => '$placementº lugar',
      null => resultLabel(team.result),
    },
    subtitle:
        '${plural(team.kills, 'abate', 'abates')} · '
        '${formatThousands(team.gold)} de ouro',
    child: Column(
      spacing: 14,
      children: [
        for (final player in team.players)
          _PlayerRow(player: player, topDamage: topDamage),
      ],
    ),
  );
}

class _PlayerRow extends StatelessWidget {
  const _PlayerRow({required this.player, required this.topDamage});

  final MatchPlayer player;
  final int topDamage;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final p = player;
    final champion = p.championName ?? 'Campeão';
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Column(
          spacing: 2,
          children: [
            Tooltip(
              message: champion,
              child: NetworkAvatar(
                url: p.championIconUrl,
                size: 40,
                fallbackIcon: Icons.shield,
              ),
            ),
            Text('Nv. ${p.level}', style: text.labelSmall),
          ],
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 4,
            children: [
              Row(
                spacing: 6,
                children: [
                  if (p.role case final role?) RoleIcon(role: role, size: 14),
                  Expanded(
                    child: Text(
                      p.riotId?.gameName ?? champion,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodyMedium?.copyWith(
                        // Quem foi buscado, em destaque.
                        color: p.isMe ? BrandColors.cyan : null,
                        fontWeight: p.isMe ? FontWeight.bold : null,
                      ),
                    ),
                  ),
                  Text(
                    '${p.kills}/${p.deaths}/${p.assists}',
                    style: text.titleSmall,
                  ),
                ],
              ),
              Text(
                'KDA ${formatKda(p.kda)} · ${p.cs} CS · '
                '${formatThousands(p.gold)} de ouro',
                style: text.bodySmall,
              ),
              _DamageBar(damage: p.damage, topDamage: topDamage),
              MatchItemsRow(items: p.items, trinket: p.trinket),
            ],
          ),
        ),
      ],
    );
  }
}

/// Dano a campeões, em relação ao maior da partida.
class _DamageBar extends StatelessWidget {
  const _DamageBar({required this.damage, required this.topDamage});

  final int damage;
  final int topDamage;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 8,
    children: [
      Expanded(
        child: LinearProgressIndicator(
          value: topDamage == 0 ? 0 : damage / topDamage,
          minHeight: 5,
          color: BrandColors.red,
          backgroundColor: BrandColors.navyLight,
          semanticsLabel: 'Dano a campeões',
        ),
      ),
      Text(
        '${formatThousands(damage)} de dano',
        style: Theme.of(context).textTheme.labelSmall,
      ),
    ],
  );
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => HextechCard(
    child: Column(
      children: [
        Text(
          'Não deu para carregar o placar. $message',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh),
          label: const Text('Tentar de novo'),
        ),
      ],
    ),
  );
}
