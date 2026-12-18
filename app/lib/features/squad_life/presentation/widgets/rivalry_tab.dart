import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/presentation/failure_messages.dart';
import '../../../../core/presentation/formatters.dart';
import '../../../../core/presentation/run_action.dart';
import '../../../../core/presentation/theme/brand_colors.dart';
import '../../../../core/presentation/widgets/hextech_decor.dart';
import '../../../../core/presentation/widgets/network_avatar.dart';
import '../../../squads/domain/entities/squad.dart';
import '../../data/squad_life_data_providers.dart';
import '../../domain/entities/squad_life.dart';
import '../../domain/repositories/squad_life_repository.dart';
import '../providers/squad_life_providers.dart';
import 'life_format.dart';

/// Jogando agora (com apostas e o botão de chamar), duelos e apostas.
class RivalryTab extends ConsumerWidget {
  const RivalryTab({super.key, required this.squad, required this.uid});

  final Squad squad;
  final String? uid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final life =
        ref.watch(squadLifeProvider(squad.id)).value ?? SquadLife.empty;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        LiveSection(squad: squad, uid: uid, life: life),
        const SizedBox(height: 24),
        DuelsSection(squad: squad, uid: uid, life: life),
        const SizedBox(height: 24),
        BetsSection(squad: squad, uid: uid, life: life),
      ],
    );
  }
}

// ---------------- Jogando agora ----------------

class LiveSection extends ConsumerWidget {
  const LiveSection({
    super.key,
    required this.squad,
    required this.uid,
    required this.life,
  });

  final Squad squad;
  final String? uid;
  final SquadLife life;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final live = ref.watch(squadLiveProvider(squad.id));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HextechHeading(
          'Jogando agora',
          trailing: IconButton(
            tooltip: 'Atualizar',
            icon: const Icon(Icons.refresh, color: BrandColors.gold),
            onPressed: () => ref.invalidate(squadLiveProvider(squad.id)),
          ),
        ),
        Card(
          child: switch (live) {
            AsyncValue(isLoading: true) => const Padding(
              padding: EdgeInsets.all(16),
              child: Center(child: CircularProgressIndicator()),
            ),
            AsyncValue(:final value?) when value.isEmpty => const ListTile(
              leading: Icon(Icons.bedtime_outlined),
              title: Text('Ninguém em partida agora.'),
              subtitle: Text('Que tal chamar o pessoal?'),
            ),
            AsyncValue(:final value?) => Column(
              children: [
                for (final game in value)
                  _LiveTile(squad: squad, uid: uid, life: life, game: game),
              ],
            ),
            AsyncValue(:final error?) => ListTile(
              leading: const Icon(Icons.cloud_off),
              title: Text(shortFailureMessage(error)),
            ),
            _ => const SizedBox.shrink(),
          },
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: () => _call(context, ref),
          icon: const Icon(Icons.campaign_outlined),
          label: const Text('Chamar o squad pra jogar'),
        ),
      ],
    );
  }

  Future<void> _call(BuildContext context, WidgetRef ref) async {
    final mode = await showModalBottomSheet<CallMode>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text('Chamar pra quê? Todo mundo recebe uma notificação.'),
            ),
            for (final mode in CallMode.values)
              ListTile(
                leading: const Icon(Icons.sports_esports_outlined),
                title: Text(mode.label),
                onTap: () => Navigator.pop(sheetContext, mode),
              ),
          ],
        ),
      ),
    );
    if (mode == null || !context.mounted) return;
    final done = await runAction(context, () async {
      await ref.read(squadLifeRepositoryProvider).call(squad.id, mode);
      return true;
    });
    if (done == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Chamado! O squad foi avisado.')),
      );
    }
  }
}

class _LiveTile extends ConsumerWidget {
  const _LiveTile({
    required this.squad,
    required this.uid,
    required this.life,
    required this.game,
  });

  final Squad squad;
  final String? uid;
  final SquadLife life;
  final LiveGame game;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final started = game.startedAt;
    final minutes = started == null
        ? 'carregando'
        : '${DateTime.now().difference(started).inMinutes} min';
    final canBet = game.betsOpen && game.uid != uid;
    return ListTile(
      leading: NetworkAvatar(
        url: memberOf(squad, game.uid)?.profileIconUrl,
        size: 40,
      ),
      title: Text(memberName(squad, game.uid)),
      subtitle: Text(
        '${game.championName ?? '?'} · ${game.queueLabel} · $minutes',
      ),
      trailing: canBet
          ? OutlinedButton(
              onPressed: () => _bet(context, ref),
              child: const Text('Apostar'),
            )
          : null,
    );
  }

  Future<void> _bet(BuildContext context, WidgetRef ref) async {
    final choice = await showDialog<(BetPick, int)>(
      context: context,
      builder: (_) => BetDialog(
        name: memberName(squad, game.uid),
        champion: game.championName,
        balance: life.walletOf(uid ?? ''),
      ),
    );
    if (choice == null || !context.mounted) return;
    final done = await runAction(context, () async {
      await ref
          .read(squadLifeRepositoryProvider)
          .placeBet(
            squad.id,
            targetUid: game.uid,
            matchId: game.matchId,
            pick: choice.$1,
            amount: choice.$2,
          );
      return true;
    });
    if (done == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Aposta feita! O resultado sai até 1 h depois do jogo.',
          ),
        ),
      );
    }
  }
}

/// Escolhe o palpite (vitória ou derrota) e o valor. Devolve null se cancelou.
class BetDialog extends StatefulWidget {
  const BetDialog({
    super.key,
    required this.name,
    required this.champion,
    required this.balance,
  });

  final String name;
  final String? champion;
  final int balance;

  @override
  State<BetDialog> createState() => _BetDialogState();
}

class _BetDialogState extends State<BetDialog> {
  var _pick = BetPick.win;
  late final _amount = TextEditingController(
    text: '${widget.balance.clamp(0, 100)}',
  );
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  void _confirm() {
    final amount = int.tryParse(_amount.text) ?? 0;
    if (amount < 10 || amount > 500) {
      setState(() => _error = 'De 10 a 500 moedas.');
      return;
    }
    if (amount > widget.balance) {
      setState(() => _error = 'Você só tem ${widget.balance} moedas.');
      return;
    }
    Navigator.pop(context, (_pick, amount));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('${widget.name} ganha essa?'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.champion case final champion?) Text('Jogando de $champion.'),
        const SizedBox(height: 12),
        SegmentedButton<BetPick>(
          segments: const [
            ButtonSegment(value: BetPick.win, label: Text('Ganha')),
            ButtonSegment(value: BetPick.loss, label: Text('Perde')),
          ],
          selected: {_pick},
          onSelectionChanged: (s) => setState(() => _pick = s.single),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _amount,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: 'Moedas (você tem ${widget.balance})',
            helperText: 'Acertou: recebe o dobro. Remake: devolve.',
            errorText: _error,
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(onPressed: _confirm, child: const Text('Apostar')),
    ],
  );
}

// ---------------- Duelos ----------------

class DuelsSection extends ConsumerWidget {
  const DuelsSection({
    super.key,
    required this.squad,
    required this.uid,
    required this.life,
  });

  final Squad squad;
  final String? uid;
  final SquadLife life;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final duels = life.duels
        .where((d) => d.status != DuelStatus.expired)
        .take(10)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HextechHeading(
          'Duelos',
          trailing: TextButton.icon(
            onPressed: squad.members.length < 2
                ? null
                : () => _newDuel(context, ref),
            icon: const Icon(Icons.add),
            label: const Text('Desafiar'),
          ),
        ),
        if (duels.isEmpty)
          const Card(
            child: ListTile(
              leading: Icon(Icons.sports_kabaddi_outlined),
              title: Text('Nenhum duelo ainda.'),
              subtitle: Text(
                'Desafie um amigo: quem fizer mais vitórias, PDL, KDA ou farm '
                'até o prazo vence, e escolhe um título para quem perdeu.',
              ),
            ),
          )
        else
          Card(
            child: Column(
              children: [
                for (final duel in duels)
                  DuelTile(squad: squad, uid: uid, duel: duel),
              ],
            ),
          ),
      ],
    );
  }

  Future<void> _newDuel(BuildContext context, WidgetRef ref) async {
    final choice = await showDialog<(String, DuelMetric, int)>(
      context: context,
      builder: (_) => NewDuelDialog(
        rivals: [
          for (final m in squad.members)
            if (m.uid != uid) m,
        ],
      ),
    );
    if (choice == null || !context.mounted) return;
    await runAction(
      context,
      () => ref
          .read(squadLifeRepositoryProvider)
          .createDuel(
            squad.id,
            opponentUid: choice.$1,
            metric: choice.$2,
            days: choice.$3,
          ),
    );
  }
}

class DuelTile extends ConsumerWidget {
  const DuelTile({
    super.key,
    required this.squad,
    required this.uid,
    required this.duel,
  });

  final Squad squad;
  final String? uid;
  final Duel duel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = memberName(squad, duel.challenger);
    final b = memberName(squad, duel.opponent);
    final score =
        '${duelScore(duel.metric, duel.progress[duel.challenger])} × '
        '${duelScore(duel.metric, duel.progress[duel.opponent])}';
    final ends = duel.endsAt;
    final (subtitle, trailing) = switch (duel.status) {
      DuelStatus.pending when duel.opponent == uid => (
        '${duel.metric.label} em ${duel.days} dias. Aceita?',
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Recusar',
              icon: const Icon(Icons.close, color: BrandColors.red),
              onPressed: () => _answer(context, ref, accept: false),
            ),
            IconButton(
              tooltip: 'Aceitar',
              icon: const Icon(Icons.check, color: BrandColors.cyan),
              onPressed: () => _answer(context, ref, accept: true),
            ),
          ],
        ),
      ),
      DuelStatus.pending => (
        '${duel.metric.label} em ${duel.days} dias · esperando $b',
        null,
      ),
      DuelStatus.active => (
        '${duel.metric.label} · $score'
            '${ends == null ? '' : ' · até ${_dayMonth(ends)}'}',
        null,
      ),
      DuelStatus.done when duel.winner == uid && !duel.titleSet => (
        'Você venceu ($score). Escolha o título de '
            '${memberName(squad, duel.rivalOf(uid!))}!',
        FilledButton.tonal(
          onPressed: () => _title(context, ref),
          child: const Text('Título'),
        ),
      ),
      DuelStatus.done => (
        duel.winner == null
            ? 'Empate · $score'
            : '${memberName(squad, duel.winner!)} venceu · $score',
        null,
      ),
      DuelStatus.declined => ('Recusado', null),
      DuelStatus.expired => ('Expirou', null),
    };
    return ListTile(
      leading: const Icon(
        Icons.sports_kabaddi_outlined,
        color: BrandColors.gold,
      ),
      title: Text('$a × $b'),
      subtitle: Text(subtitle),
      trailing: trailing,
    );
  }

  static String _dayMonth(DateTime date) {
    final local = date.toLocal();
    return '${local.day.toString().padLeft(2, '0')}/'
        '${local.month.toString().padLeft(2, '0')}';
  }

  Future<void> _answer(
    BuildContext context,
    WidgetRef ref, {
    required bool accept,
  }) => runAction(
    context,
    () => ref
        .read(squadLifeRepositoryProvider)
        .answerDuel(squad.id, duel.id, accept: accept),
  );

  Future<void> _title(BuildContext context, WidgetRef ref) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) =>
          TitleDialog(loser: memberName(squad, duel.rivalOf(uid ?? ''))),
    );
    if (text == null || !context.mounted) return;
    await runAction(
      context,
      () => ref
          .read(squadLifeRepositoryProvider)
          .setDuelTitle(squad.id, duel.id, text),
    );
  }
}

/// Adversário, métrica e prazo. Devolve (uid, métrica, dias) ou null.
class NewDuelDialog extends StatefulWidget {
  const NewDuelDialog({super.key, required this.rivals});

  final List<SquadMember> rivals;

  @override
  State<NewDuelDialog> createState() => _NewDuelDialogState();
}

class _NewDuelDialogState extends State<NewDuelDialog> {
  late String _rival = widget.rivals.first.uid;
  var _metric = DuelMetric.wins;
  var _days = 3;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Novo duelo'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: _rival,
          decoration: const InputDecoration(labelText: 'Contra'),
          items: [
            for (final m in widget.rivals)
              DropdownMenuItem(
                value: m.uid,
                child: Text(m.riotId.gameName, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) => setState(() => _rival = v ?? _rival),
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<DuelMetric>(
          isExpanded: true,
          initialValue: _metric,
          decoration: const InputDecoration(labelText: 'Quem fizer mais'),
          items: [
            for (final m in DuelMetric.values)
              DropdownMenuItem(
                value: m,
                child: Text(m.label, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) => setState(() => _metric = v ?? _metric),
        ),
        const SizedBox(height: 12),
        Text('Prazo: $_days ${_days == 1 ? 'dia' : 'dias'}'),
        Slider(
          value: _days.toDouble(),
          min: 1,
          max: 14,
          divisions: 13,
          label: '$_days',
          onChanged: (v) => setState(() => _days = v.round()),
        ),
        Text(
          'Vale Solo/Duo e Flex. Quem ganhar escolhe um título para quem '
          'perder, por 7 dias.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (_rival, _metric, _days)),
        child: const Text('Desafiar'),
      ),
    ],
  );
}

/// O título que o vencedor dá a quem perdeu. Devolve o texto ou null.
class TitleDialog extends StatefulWidget {
  const TitleDialog({super.key, required this.loser});

  final String loser;

  @override
  State<TitleDialog> createState() => _TitleDialogState();
}

class _TitleDialogState extends State<TitleDialog> {
  final _text = TextEditingController();
  static const _ideas = [
    'Freguês',
    'Saco de pancada',
    'Mão de alface',
    'Pé frio',
  ];

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Título de ${widget.loser}'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _text,
          maxLength: 24,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Vale por 7 dias'),
        ),
        Wrap(
          spacing: 6,
          children: [
            for (final idea in _ideas)
              ActionChip(label: Text(idea), onPressed: () => _text.text = idea),
          ],
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () {
          final text = _text.text.trim();
          if (text.isNotEmpty) Navigator.pop(context, text);
        },
        child: const Text('Dar o título'),
      ),
    ],
  );
}

// ---------------- Apostas ----------------

class BetsSection extends StatelessWidget {
  const BetsSection({
    super.key,
    required this.squad,
    required this.uid,
    required this.life,
  });

  final Squad squad;
  final String? uid;
  final SquadLife life;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final ranking = [
      for (final m in squad.members) (m.uid, life.walletOf(m.uid)),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    final bets = life.bets.take(10).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const HextechHeading('Apostas'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Suas moedas: ${formatThousands(life.walletOf(uid ?? ''))}',
                  style: text.titleMedium,
                ),
                Text(
                  'Moeda de mentira, só para a zoeira. Aposte quando alguém '
                  'estiver nos 10 primeiros minutos de uma ranqueada. Todo mês '
                  'chega uma mesada de 300.',
                  style: text.bodySmall,
                ),
                const SizedBox(height: 12),
                Text('Melhores apostadores', style: text.labelLarge),
                for (final (i, (memberUid, coins)) in ranking.take(5).indexed)
                  Row(
                    children: [
                      SizedBox(width: 28, child: Text('${i + 1}º')),
                      Expanded(child: Text(memberName(squad, memberUid))),
                      Text(formatThousands(coins)),
                    ],
                  ),
              ],
            ),
          ),
        ),
        if (bets.isNotEmpty)
          Card(
            child: Column(
              children: [
                for (final bet in bets)
                  ListTile(
                    dense: true,
                    leading: Icon(switch (bet.status) {
                      BetStatus.open => Icons.hourglass_top,
                      BetStatus.won => Icons.trending_up,
                      BetStatus.lost => Icons.trending_down,
                      BetStatus.refunded => Icons.undo,
                    }, color: BrandColors.gold),
                    title: Text(
                      '${memberName(squad, bet.bettor)}: ${bet.amount} em '
                      '${bet.pick == BetPick.win ? 'vitória' : 'derrota'} de '
                      '${memberName(squad, bet.target)}',
                    ),
                    subtitle: Text(
                      '${bet.championName} · ${switch (bet.status) {
                        BetStatus.open => 'esperando o resultado',
                        BetStatus.won => 'acertou (+${bet.amount * 2})',
                        BetStatus.lost => 'errou',
                        BetStatus.refunded => 'devolvida',
                      }}',
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}
