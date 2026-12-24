import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/presentation/failure_messages.dart';
import '../../../../core/presentation/formatters.dart';
import '../../../../core/presentation/share_image.dart';
import '../../../../core/presentation/theme/brand_colors.dart';
import '../../../../core/presentation/widgets/hextech_decor.dart';
import '../../../../core/presentation/widgets/network_avatar.dart';
import '../../../squads/domain/entities/squad.dart';
import '../../../squads/presentation/providers/squad_providers.dart';
import '../../../squads/presentation/widgets/ranking_section.dart'
    show dayMonth;
import '../../domain/entities/squad_life.dart';
import '../providers/squad_life_providers.dart';
import '../widgets/life_format.dart';

/// Retrospectiva do mês ou do ano, em telas que passam para o lado (como
/// "stories"). Cada tela pode ser compartilhada como imagem.
class WrappedPage extends ConsumerStatefulWidget {
  const WrappedPage({super.key, required this.squadId, required this.period});

  final String squadId;

  /// "2026-12" (mês) ou "2026" (ano).
  final String period;

  @override
  ConsumerState<WrappedPage> createState() => _WrappedPageState();
}

class _WrappedPageState extends ConsumerState<WrappedPage> {
  final _keys = <int, GlobalKey>{};
  var _page = 0;

  GlobalKey _keyFor(int index) => _keys.putIfAbsent(index, GlobalKey.new);

  Future<void> _share(Squad squad, Wrapped wrapped) async {
    final png = await captureBoundary(_keyFor(_page));
    if (png == null) return;
    await ref.read(shareImageProvider)(
      png,
      'Retrospectiva de ${wrapped.label} do ${squad.name} no Elo Squad',
    );
  }

  @override
  Widget build(BuildContext context) {
    final squad = ref.watch(squadProvider(widget.squadId)).value;
    final wrapped = ref.watch(
      wrappedProvider((squadId: widget.squadId, period: widget.period)),
    );
    final loaded = wrapped.value;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Retrospectiva'),
        actions: [
          if (squad != null && loaded != null)
            IconButton(
              tooltip: 'Compartilhar esta tela',
              icon: const Icon(Icons.share),
              onPressed: () => _share(squad, loaded),
            ),
        ],
      ),
      body: HextechBackdrop(
        child: switch ((squad, wrapped)) {
          (final squad?, AsyncValue(:final value?)) => _slides(squad, value),
          (_, AsyncValue(:final error?)) => _error(error),
          _ => const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 16),
                Text('Montando a retrospectiva…'),
              ],
            ),
          ),
        },
      ),
    );
  }

  Widget _error(Object error) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(shortFailureMessage(error), textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => ref.invalidate(
              wrappedProvider((squadId: widget.squadId, period: widget.period)),
            ),
            icon: const Icon(Icons.refresh),
            label: const Text('Tentar de novo'),
          ),
        ],
      ),
    ),
  );

  Widget _slides(Squad squad, Wrapped wrapped) {
    final members = wrapped.members.where((m) => m.games > 0).toList();
    final slides = <Widget>[
      _IntroSlide(squad: squad, wrapped: wrapped, period: widget.period),
      if (wrapped.squad.games > 0) _SquadSlide(squad: squad, wrapped: wrapped),
      for (final m in members) _MemberSlide(squad: squad, member: m),
    ];
    return Column(
      children: [
        Expanded(
          child: PageView.builder(
            itemCount: slides.length,
            onPageChanged: (page) => setState(() => _page = page),
            itemBuilder: (_, i) => Padding(
              padding: const EdgeInsets.all(16),
              child: RepaintBoundary(key: _keyFor(i), child: slides[i]),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < slides.length; i++)
                Container(
                  width: 8,
                  height: 8,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: i == _page ? BrandColors.gold : BrandColors.goldDark,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _Slide extends StatelessWidget {
  const _Slide({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => HextechCard(
    padding: const EdgeInsets.all(24),
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    ),
  );
}

class _Big extends StatelessWidget {
  const _Big(this.value, this.label);

  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          value,
          style: const TextStyle(
            fontFamily: 'Cardo',
            fontSize: 34,
            fontWeight: FontWeight.w700,
            color: BrandColors.gold,
          ),
        ),
        Text(label),
      ],
    ),
  );
}

class _IntroSlide extends StatelessWidget {
  const _IntroSlide({
    required this.squad,
    required this.wrapped,
    required this.period,
  });

  final Squad squad;
  final Wrapped wrapped;
  final String period;

  @override
  Widget build(BuildContext context) {
    final s = wrapped.squad;
    final text = Theme.of(context).textTheme;
    final since = wrapped.trackedSince;
    final tracking = trackingIn(period, since);
    return _Slide(
      children: [
        Text(squad.name.toUpperCase(), style: text.labelLarge),
        Text(
          wrapped.label,
          style: const TextStyle(
            fontFamily: 'Cardo',
            fontSize: 30,
            fontWeight: FontWeight.w700,
            color: BrandColors.goldLight,
          ),
        ),
        const SizedBox(height: 16),
        if (since != null && tracking == Tracking.notYet)
          Text(
            'O app guarda as partidas do squad desde ${dayMonth(since)}. '
            'Antes disso, não dá para saber quem jogou.',
          )
        else if (s.games == 0)
          const Text('Ninguém jogou ranqueada neste período. Bora mudar isso?')
        else ...[
          _Big('${s.games}', 'partidas ranqueadas somando todo mundo'),
          _Big(
            formatPercent(s.wins / s.games),
            '${plural(s.wins, 'vitória', 'vitórias')} e '
            '${plural(s.games - s.wins, 'derrota', 'derrotas')}',
          ),
          _Big(formatMinutes(s.minutes), 'de jogo, somando todo mundo'),
          if (since != null && tracking == Tracking.partial)
            Text(
              'Conta as partidas guardadas pelo app, desde '
              '${dayMonth(since)}.',
              style: text.bodySmall,
            ),
          const SizedBox(height: 8),
          Text('Arraste para o lado →', style: text.bodySmall),
        ],
      ],
    );
  }
}

class _SquadSlide extends StatelessWidget {
  const _SquadSlide({required this.squad, required this.wrapped});

  final Squad squad;
  final Wrapped wrapped;

  @override
  Widget build(BuildContext context) {
    final s = wrapped.squad;
    final duo = s.bestDuo;
    return _Slide(
      children: [
        const HextechHeading('O squad'),
        if (s.mvpUid case final mvp?)
          _Big(memberName(squad, mvp), 'MVP: mais pontos na liga'),
        if (s.topChampion case final champ?)
          _Big(
            champ.name,
            'campeão mais jogado (${plural(champ.games, 'partida', 'partidas')})',
          ),
        if (duo != null)
          _Big(
            '${memberName(squad, duo.a)} + ${memberName(squad, duo.b)}',
            'melhor dupla: ${plural(duo.wins, 'vitória', 'vitórias')} em '
                '${duo.games} partidas',
          ),
        _Big('${s.pentas}', s.pentas == 1 ? 'pentakill' : 'pentakills'),
      ],
    );
  }
}

class _MemberSlide extends StatelessWidget {
  const _MemberSlide({required this.squad, required this.member});

  final Squad squad;
  final WrappedMember member;

  @override
  Widget build(BuildContext context) {
    final m = member;
    final text = Theme.of(context).textTheme;
    final best = m.bestGame;
    return _Slide(
      children: [
        Row(
          children: [
            NetworkAvatar(
              url: memberOf(squad, m.uid)?.profileIconUrl,
              size: 48,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(memberName(squad, m.uid), style: text.headlineSmall),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _Big(
          '${m.games}',
          'partidas · ${formatPercent(m.wins / m.games)} de vitórias',
        ),
        _Big(
          formatValue(double.parse(m.kda.toStringAsFixed(2))),
          'KDA (${m.kills}/${m.deaths}/${m.assists})',
        ),
        _Big(
          formatMinutes(m.minutes),
          'de jogo · ${m.leaguePoints} pts na liga',
        ),
        if (m.champions.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('Mais jogados', style: text.labelLarge),
          Text(
            m.champions
                .take(3)
                .map((c) => '${c.name} (${c.games})')
                .join(' · '),
          ),
        ],
        if (best != null) ...[
          const SizedBox(height: 12),
          Text('Melhor partida', style: text.labelLarge),
          Text(
            '${best.championName} ${best.kda} · ${best.win ? 'vitória' : 'derrota'}',
          ),
        ],
        if (m.funFact case final fact?) ...[
          const SizedBox(height: 16),
          Text(
            fact,
            style: text.titleMedium?.copyWith(color: BrandColors.cyan),
          ),
        ],
      ],
    );
  }
}
