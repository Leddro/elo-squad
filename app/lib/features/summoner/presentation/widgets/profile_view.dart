import 'package:material_ui/material_ui.dart';

import '../../../../core/presentation/formatters.dart';
import '../../../../core/presentation/theme/brand_colors.dart';
import '../../../../core/presentation/widgets/hextech_decor.dart';
import '../../../../core/presentation/widgets/network_avatar.dart';
import '../../domain/entities/mastery.dart';
import '../../domain/entities/ranked.dart';
import '../../domain/entities/summoner_profile.dart';
import '../formatters.dart';
import 'rank_emblem.dart';

/// O perfil carregado. Recebe a ENTIDADE pronta: não sabe nada de Riverpod,
/// Dio ou carregamento. Widgets assim ("burros", só exibem) são fáceis de
/// reaproveitar e de testar.
///
/// Não rola sozinho: é um pedaço da rolagem da ProfilePage, junto com o
/// histórico de partidas.
class ProfileView extends StatelessWidget {
  const ProfileView({super.key, required this.profile, this.headerAction});

  final SummonerProfile profile;

  /// Fica embaixo do nome, no cabeçalho (ex.: o botão "Atualizar" da home).
  final Widget? headerAction;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Header(profile: profile, action: headerAction),
        const SizedBox(height: 20),
        const HextechHeading('Ranqueado'),
        _RankedSection(ranked: profile.ranked),
        const SizedBox(height: 20),
        const HextechHeading('Campeões mais jogados'),
        _MasteriesSection(masteries: profile.topMasteries),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.profile, this.action});

  final SummonerProfile profile;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return HextechCard(
      padding: const EdgeInsets.fromLTRB(14, 16, 16, 16),
      child: Row(
        children: [
          HextechDial(
            size: 100,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: BrandColors.gold,
              ),
              child: NetworkAvatar(url: profile.profileIconUrl, size: 72),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(profile.riotId.toString(), style: text.titleLarge),
                const SizedBox(height: 4),
                _LevelBadge(level: profile.level),
                const SizedBox(height: 4),
                Text(
                  'Atualizado ${formatTimeAgo(profile.fetchedAt, now: DateTime.now())}',
                  style: text.bodySmall,
                ),
                if (action case final action?) ...[
                  const SizedBox(height: 10),
                  action,
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "Nível 347" num selo chanfrado dourado.
class _LevelBadge extends StatelessWidget {
  const _LevelBadge({required this.level});

  final int level;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(
      color: BrandColors.gold.withValues(alpha: 0.12),
      shape: const BeveledRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(4)),
        side: BorderSide(color: BrandColors.goldDark),
      ),
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Text(
        'Nível $level',
        style: const TextStyle(
          color: BrandColors.gold,
          fontWeight: FontWeight.w600,
          fontSize: 13,
        ),
      ),
    ),
  );
}

/// Aviso de seção que falhou (resposta parcial do proxy).
class _UnavailableNotice extends StatelessWidget {
  const _UnavailableNotice(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: const Icon(Icons.cloud_off),
      title: Text(message),
      subtitle: const Text('Atualize para tentar de novo.'),
    ),
  );
}

class _RankedSection extends StatelessWidget {
  const _RankedSection({required this.ranked});

  final Ranked? ranked;

  @override
  Widget build(BuildContext context) {
    // Os dois "nulls" diferentes, cada um com a sua tela:
    final ranked = this.ranked;
    if (ranked == null) {
      return const _UnavailableNotice('Ranqueado indisponível no momento');
    }
    // IntrinsicHeight + stretch: os dois cards ficam da mesma altura, mesmo
    // quando uma das filas está sem ranque (menos linhas de texto).
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _RankedCard(queue: 'Solo/Duo', entry: ranked.solo),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _RankedCard(queue: 'Flex', entry: ranked.flex),
          ),
        ],
      ),
    );
  }
}

class _RankedCard extends StatelessWidget {
  const _RankedCard({required this.queue, required this.entry});

  final String queue;
  final RankedEntry? entry;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final entry = this.entry;
    return HextechCard(
      glow: tierColor(entry?.tier),
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 14),
      child: Column(
        children: [
          Text(
            queue.toUpperCase(),
            style: const TextStyle(
              fontSize: 12,
              letterSpacing: 1.4,
              fontWeight: FontWeight.w700,
              color: BrandColors.gold,
            ),
          ),
          const SizedBox(height: 6),
          RankEmblem(tier: entry?.tier, size: 76),
          const SizedBox(height: 6),
          if (entry == null)
            Text('Sem ranque', style: text.titleMedium)
          else ...[
            Text(
              rankLabel(entry),
              style: text.titleMedium,
              textAlign: TextAlign.center,
            ),
            Text('${entry.lp} PDL'),
            Text(
              '${entry.wins}V ${entry.losses}D · ${formatWinRate(entry.winRate)}',
              style: text.bodySmall,
            ),
          ],
        ],
      ),
    );
  }
}

class _MasteriesSection extends StatelessWidget {
  const _MasteriesSection({required this.masteries});

  final List<Mastery>? masteries;

  @override
  Widget build(BuildContext context) {
    final masteries = this.masteries;
    if (masteries == null) {
      return const _UnavailableNotice('Maestrias indisponíveis no momento');
    }
    if (masteries.isEmpty) {
      return const Text('Nenhuma maestria ainda.');
    }
    return Card(
      child: Column(
        children: [
          for (final mastery in masteries)
            ListTile(
              leading: NetworkAvatar(
                url: mastery.championIconUrl,
                size: 40,
                fallbackIcon: Icons.shield,
              ),
              title: Text(
                mastery.championName ?? 'Campeão #${mastery.championId}',
              ),
              subtitle: Text(
                'Nível ${mastery.level} · ${formatThousands(mastery.points)} pontos',
              ),
            ),
        ],
      ),
    );
  }
}
