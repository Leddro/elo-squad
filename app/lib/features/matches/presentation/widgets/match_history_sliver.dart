import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/presentation/failure_messages.dart';
import '../../../../core/presentation/formatters.dart';
import '../../../../core/presentation/widgets/hextech_decor.dart';
import '../../../../core/router/app_router.dart';
import '../../domain/entities/match_history.dart';
import '../providers/match_history_providers.dart';
import 'match_tile.dart';

/// A seção "Partidas recentes", feita para ficar DENTRO de uma rolagem maior
/// (o CustomScrollView da tela de perfil ou da home).
///
/// SLIVER: um pedaço de uma área rolável. Uma lista comum (ListView) dentro de
/// outra rolagem teria de construir TODOS os itens de uma vez; um sliver deixa
/// a rolagem de fora construir só os itens perto da tela (lazy).
///
/// Dois modos, por [fetchOnOpen]:
/// - true (perfil buscado): abrir já atualiza a primeira página
///   (stale-while-revalidate) e a rolagem busca páginas antigas sozinha.
/// - false (home): só lê o cache. Quem atualiza é o botão "Atualizar" da
///   tela; no fim do cache, buscar partidas mais antigas é um toque do
///   usuário, nunca a rolagem.
class MatchHistorySliver extends ConsumerWidget {
  const MatchHistorySliver({
    super.key,
    required this.puuid,
    this.fetchOnOpen = true,
  });

  final String puuid;
  final bool fetchOnOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(matchHistoryProvider(puuid));
    // Observar o refresh também o DISPARA: por isso a home nem olha para ele.
    final refresh = fetchOnOpen
        ? ref.watch(matchRefreshProvider(puuid))
        : const AsyncData<void>(null);
    final loadMore = ref.watch(matchLoadMoreProvider(puuid));

    // SliverMainAxisGroup: junta vários slivers (título + lista) num só.
    return SliverMainAxisGroup(
      slivers: [
        const SliverToBoxAdapter(child: HextechHeading('Partidas recentes')),
        ...switch (history) {
          AsyncValue(:final value?) => _loaded(ref, value, refresh, loadMore),
          // Erro ao LER o banco local (raro): tenta abrir o Stream de novo.
          AsyncValue(:final error?) => [
            SliverToBoxAdapter(
              child: _ErrorCard(
                message: shortFailureMessage(error),
                onRetry: () => ref.invalidate(matchHistoryProvider(puuid)),
              ),
            ),
          ],
          _ => const [SliverToBoxAdapter(child: MatchListSkeleton())],
        },
      ],
    );
  }

  List<Widget> _loaded(
    WidgetRef ref,
    MatchHistory history,
    AsyncValue<void> refresh,
    AsyncValue<void> loadMore,
  ) {
    final refreshError = refresh.isLoading ? null : refresh.error;

    // Nada salvo ainda.
    if (history.neverLoaded) {
      return [
        SliverToBoxAdapter(
          child: !fetchOnOpen
              // Home: nada é buscado sozinho; explica como trazer.
              ? const _NothingSavedYet()
              : refreshError == null
              ? const MatchListSkeleton()
              : _ErrorCard(
                  message: shortFailureMessage(refreshError),
                  onRetry: () => ref.invalidate(matchRefreshProvider(puuid)),
                ),
        ),
      ];
    }

    final matches = history.matches;
    return [
      // Tem cache, mas a atualização falhou: mostra o cache e avisa.
      if (refreshError != null)
        SliverToBoxAdapter(
          child: _StaleNotice(
            message: shortFailureMessage(refreshError),
            savedAt: history.refreshedAt!,
          ),
        ),
      if (matches.isEmpty)
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text('Nenhuma partida recente.'),
          ),
        )
      else
        // builder: só constrói os itens perto da tela. O ÚLTIMO item é o
        // rodapé (+1), que pede mais partidas quando é construído.
        //
        // A cada leva nova, o rodapé vai para um índice novo (e a chave dele
        // muda), então o sentinela nasce de novo e dispara. (Limite
        // conhecido: se uma página do proxy trouxer só partidas repetidas, a
        // contagem não muda e o indicador fica girando até o usuário rolar.
        // Disparar a cada redesenho seria pior: viraria um loop de
        // requisições.)
        SliverList.builder(
          itemCount: matches.length + 1,
          itemBuilder: (context, index) => index < matches.length
              ? MatchTile(
                  match: matches[index],
                  onTap: () => context.pushNamed(
                    Routes.match,
                    pathParameters: {
                      'puuid': puuid,
                      'matchId': matches[index].matchId,
                    },
                  ),
                )
              : _footer(ref, history, loadMore),
        ),
    ];
  }

  Widget _footer(
    WidgetRef ref,
    MatchHistory history,
    AsyncValue<void> loadMore,
  ) {
    final count = history.matches.length;
    // 1. Ainda há partidas no aparelho: mostra mais, sem rede.
    if (history.hasMoreCached) {
      return _LoadMoreSentinel(
        key: ValueKey(('cache', count)),
        onVisible: () => ref.read(matchWindowProvider(puuid).notifier).grow(),
      );
    }
    void fetchOlder() =>
        ref.read(matchLoadMoreProvider(puuid).notifier).loadMore();

    // 2. Acabou o cache e o histórico também: fim.
    if (!history.hasMore) return const _EndOfHistory();

    // 3. Acabou o cache, mas há partidas mais antigas no proxy.
    // Falhou: espera o usuário pedir. Tentar sozinho, num 429, viraria um
    // loop de requisições piorando o próprio rate limit.
    if (loadMore case AsyncValue(:final error?, isLoading: false)) {
      return _LoadMoreError(
        message: shortFailureMessage(error),
        onRetry: fetchOlder,
      );
    }
    // Rolagem automática: o MESMO sentinela (mesma chave) continua na tela
    // enquanto carrega. Trocá-lo por outro widget e voltar faria um
    // sentinela novo disparar de novo pela mesma página.
    if (fetchOnOpen) {
      return _LoadMoreSentinel(
        key: ValueKey(('proxy', count)),
        onVisible: fetchOlder,
      );
    }
    if (loadMore.isLoading) return const _FooterSpinner();
    return _FetchOlderButton(onPressed: fetchOlder);
  }
}

/// Home sem nada salvo: diz o que fazer, em vez de buscar sozinha.
class _NothingSavedYet extends StatelessWidget {
  const _NothingSavedYet();

  @override
  Widget build(BuildContext context) => const Card(
    child: ListTile(
      leading: Icon(Icons.history_toggle_off),
      title: Text('Nenhuma partida salva neste aparelho.'),
      subtitle: Text('Toque em Atualizar para buscar as suas partidas.'),
    ),
  );
}

class _EndOfHistory extends StatelessWidget {
  const _EndOfHistory();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(16),
    child: Center(child: Text('Fim do histórico')),
  );
}

class _FooterSpinner extends StatelessWidget {
  const _FooterSpinner();

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(16),
    child: Center(child: CircularProgressIndicator()),
  );
}

/// Fim do cache na home: buscar partidas mais antigas é um pedido explícito.
class _FetchOlderButton extends StatelessWidget {
  const _FetchOlderButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    child: Center(
      child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.expand_more),
        label: const Text('Buscar partidas mais antigas'),
      ),
    ),
  );
}

class _LoadMoreError extends StatelessWidget {
  const _LoadMoreError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(8),
    child: Column(
      children: [
        Text(message, textAlign: TextAlign.center),
        TextButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh),
          label: const Text('Tentar de novo'),
        ),
      ],
    ),
  );
}

/// SENTINELA da rolagem infinita: um item que, ao ser construído (ou seja,
/// quando o usuário rola até perto do fim), pede mais partidas: do cache
/// (cresce a janela) ou do proxy (próxima página).
///
/// Funciona também quando a lista é curta e nem dá para rolar: o sentinela já
/// nasce visível e dispara sozinho.
class _LoadMoreSentinel extends StatefulWidget {
  const _LoadMoreSentinel({super.key, required this.onVisible});

  final VoidCallback onVisible;

  @override
  State<_LoadMoreSentinel> createState() => _LoadMoreSentinelState();
}

class _LoadMoreSentinelState extends State<_LoadMoreSentinel> {
  @override
  void initState() {
    super.initState();
    // Depois do frame: mudar o estado de um provider DURANTE a construção
    // dos widgets é proibido (o Riverpod lança erro).
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onVisible();
    });
  }

  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(16),
    child: Center(child: CircularProgressIndicator()),
  );
}

/// "Mostrando partidas salvas": o cache está na tela, mas está velho.
class _StaleNotice extends StatelessWidget {
  const _StaleNotice({required this.message, required this.savedAt});

  final String message;
  final DateTime savedAt;

  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      leading: const Icon(Icons.cloud_off),
      title: Text(message),
      subtitle: Text(
        'Mostrando as partidas salvas '
        '${formatTimeAgo(savedAt, now: DateTime.now())}. '
        'Puxe a tela para tentar de novo.',
      ),
    ),
  );
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 8),
          FilledButton.tonalIcon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('Tentar de novo'),
          ),
        ],
      ),
    ),
  );
}

/// Esqueleto da lista: retângulos no lugar das partidas, enquanto a primeira
/// página não chega. Estático (sem animação) de propósito: é rápido e não
/// atrapalha os testes.
class MatchListSkeleton extends StatelessWidget {
  const MatchListSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.surfaceContainerHighest;
    return Semantics(
      label: 'Carregando partidas',
      child: Column(
        children: [
          for (var i = 0; i < 3; i++)
            Container(
              height: 84,
              margin: const EdgeInsets.symmetric(vertical: 4),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(12),
              ),
            ),
        ],
      ),
    );
  }
}
