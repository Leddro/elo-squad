import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/presentation/theme/brand_colors.dart';
import '../../../../core/presentation/widgets/hextech_decor.dart';
import '../../../squads/domain/entities/squad.dart';
import '../../../squads/domain/entities/squad_ranking.dart';
import '../../../squads/presentation/providers/squad_providers.dart';
import '../../domain/entities/squad_life.dart';
import '../providers/squad_life_providers.dart';
import 'life_format.dart';

/// Desafio, meta do mês e medalhas: o que dá sabor ao período, embaixo do ranking.
class PeriodCards extends ConsumerWidget {
  const PeriodCards({super.key, required this.squad});

  final Squad squad;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ranking = ref.watch(latestRankingProvider(squad.id)).value;
    final life = ref.watch(squadLifeProvider(squad.id)).value;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (ranking?.challenge case final challenge?) ...[
          ChallengeCard(squad: squad, challenge: challenge),
          const SizedBox(height: 24),
        ],
        if (life?.goal case final goal?) ...[
          GoalCard(goal: goal),
          const SizedBox(height: 24),
        ],
        if (ranking != null && ranking.achievements.isNotEmpty) ...[
          AchievementsCard(squad: squad, achievements: ranking.achievements),
          const SizedBox(height: 24),
        ],
      ],
    );
  }
}

class ChallengeCard extends StatelessWidget {
  const ChallengeCard({
    super.key,
    required this.squad,
    required this.challenge,
  });

  final Squad squad;
  final Challenge challenge;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final winner = challenge.winnerUid;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const HextechHeading('Desafio do período'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.flag_outlined, color: BrandColors.gold),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(challenge.title, style: text.titleMedium),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(challenge.description, style: text.bodySmall),
                Text(
                  winner == null
                      ? 'Quem vencer ganha o título “${challenge.crown}” '
                            'por 7 dias.'
                      : '${memberName(squad, winner)} venceu e ganhou o '
                            'título “${challenge.crown}”.',
                  style: text.bodySmall?.copyWith(color: BrandColors.gold),
                ),
                const SizedBox(height: 8),
                if (challenge.standings.isEmpty)
                  const Text('Ninguém jogou o mínimo ainda.')
                else
                  for (final (i, s) in challenge.standings.take(5).indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          SizedBox(width: 28, child: Text('${i + 1}º')),
                          Expanded(child: Text(memberName(squad, s.uid))),
                          Text(
                            '${formatValue(s.value)} ${challenge.unit}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          SizedBox(
                            width: 56,
                            child: Text(
                              ' · ${s.games}p',
                              textAlign: TextAlign.end,
                              style: text.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class GoalCard extends StatelessWidget {
  const GoalCard({super.key, required this.goal});

  final Goal goal;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final done = goal.reachedAt != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HextechHeading('Meta de ${seasonLabel(goal.season).split(' ').first}'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  done
                      ? 'Meta cumprida! O squad ganhou um emblema.'
                      : 'O squad inteiro soma ${goal.target} vitórias no mês '
                            '(Solo/Duo e Flex).',
                  style: text.bodyMedium,
                ),
                const SizedBox(height: 12),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: goal.progress,
                    minHeight: 10,
                    color: done ? BrandColors.cyan : BrandColors.gold,
                    backgroundColor: BrandColors.navyLight,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '${goal.wins} de ${goal.target} vitórias',
                  style: text.labelMedium,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class AchievementsCard extends StatelessWidget {
  const AchievementsCard({
    super.key,
    required this.squad,
    required this.achievements,
  });

  final Squad squad;
  final List<Achievement> achievements;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const HextechHeading('Medalhas do período'),
      Card(
        child: Column(
          children: [
            for (final a in achievements)
              ListTile(
                dense: true,
                leading: Icon(achievementIcon(a.key), color: BrandColors.gold),
                title: Text('${a.title} · ${memberName(squad, a.uid)}'),
                subtitle: Text(a.detail),
              ),
          ],
        ),
      ),
    ],
  );
}
