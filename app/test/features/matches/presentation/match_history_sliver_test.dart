import 'dart:async';

import 'package:elo_squad/core/error/failure.dart';
import 'package:elo_squad/features/matches/data/match_data_providers.dart';
import 'package:elo_squad/features/matches/domain/entities/match_history.dart';
import 'package:elo_squad/features/matches/domain/entities/match_summary.dart';
import 'package:elo_squad/features/matches/presentation/widgets/match_history_sliver.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../helpers/fake_match_repository.dart';
import '../../../helpers/matches.dart';

import 'package:elo_squad/features/matches/presentation/providers/match_history_providers.dart';

void main() {
  late FakeMatchRepository repository;

  MatchHistory saved(List<MatchSummary> matches, {bool hasMore = true}) =>
      MatchHistory(
        matches: matches,
        hasMore: hasMore,
        refreshedAt: DateTime.now().subtract(const Duration(hours: 2)),
      );

  /// Nunca termina: simula uma requisição em andamento.
  Future<void> pending() => Completer<void>().future;

  Future<void> pumpSection(
    WidgetTester tester, {
    bool fetchOnOpen = true,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [matchRepositoryProvider.overrideWithValue(repository)],
        child: MaterialApp(
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                MatchHistorySliver(
                  puuid: 'puuid-123',
                  fetchOnOpen: fetchOnOpen,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    // Alguns frames: o Stream emite, o refresh responde, o sentinela dispara.
    // (Sem pumpAndSettle: o indicador de carregamento gira para sempre.)
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
  }

  testWidgets('cache aparece na hora, enquanto o refresh ainda roda', (
    tester,
  ) async {
    repository = FakeMatchRepository(saved(pageOf([2, 1])))
      ..onRefresh = pending;

    await pumpSection(tester);

    expect(find.textContaining('Vitória'), findsNWidgets(2));
    expect(repository.refreshCalls, 1); // abrir a tela já atualiza
  });

  testWidgets('quando o refresh grava, a lista troca sozinha (Stream)', (
    tester,
  ) async {
    repository = FakeMatchRepository(saved([makeMatch(1)]))
      ..onRefresh = pending;
    await pumpSection(tester);

    repository.emit(saved(pageOf([3, 2, 1])));
    await tester.pump();

    expect(find.textContaining('Vitória'), findsNWidgets(3));
  });

  testWidgets('nunca buscado e refresh em andamento: esqueleto', (
    tester,
  ) async {
    repository = FakeMatchRepository()..onRefresh = pending;

    await pumpSection(tester);

    expect(find.bySemanticsLabel('Carregando partidas'), findsOneWidget);
  });

  testWidgets('nunca buscado e refresh falhou: mensagem e "tentar de novo"', (
    tester,
  ) async {
    repository = FakeMatchRepository()
      ..onRefresh = () async => throw const NoConnectionFailure();

    await pumpSection(tester);
    expect(find.text('Sem conexão. Verifique sua internet.'), findsOneWidget);

    await tester.tap(find.text('Tentar de novo'));
    await tester.pump();

    expect(repository.refreshCalls, 2);
  });

  testWidgets('com cache e refresh falhou: mantém a lista e avisa', (
    tester,
  ) async {
    repository = FakeMatchRepository(saved(pageOf([2, 1])))
      ..onRefresh = () async => throw const NoConnectionFailure();

    await pumpSection(tester);

    expect(
      find.textContaining('Vitória'),
      findsNWidgets(2),
    ); // o cache continua
    expect(find.textContaining('Mostrando as partidas salvas'), findsOneWidget);
  });

  testWidgets('buscado e sem partidas: mensagem de lista vazia', (
    tester,
  ) async {
    repository = FakeMatchRepository(saved([], hasMore: false));

    await pumpSection(tester);

    expect(find.text('Nenhuma partida recente.'), findsOneWidget);
  });

  group('rolagem infinita', () {
    testWidgets('chegar ao fim da lista pede a próxima página UMA vez', (
      tester,
    ) async {
      repository = FakeMatchRepository(saved(pageOf([3, 2, 1])));

      await pumpSection(tester);

      expect(repository.loadMoreCalls, 1);
    });

    testWidgets('última página: não pede mais e mostra o fim', (tester) async {
      repository = FakeMatchRepository(
        saved(pageOf([3, 2, 1]), hasMore: false),
      );

      await pumpSection(tester);

      expect(repository.loadMoreCalls, 0);
      expect(find.text('Fim do histórico'), findsOneWidget);
    });

    testWidgets('página nova chegou: o sentinela dispara de novo', (
      tester,
    ) async {
      repository = FakeMatchRepository(saved(pageOf([6, 5, 4])));
      await pumpSection(tester);
      expect(repository.loadMoreCalls, 1);

      repository.emit(saved(pageOf([6, 5, 4, 3, 2, 1])));
      for (var i = 0; i < 3; i++) {
        await tester.pump();
      }

      expect(repository.loadMoreCalls, 2);
    });

    testWidgets('falhou: botão de tentar de novo, sem repetir sozinho', (
      tester,
    ) async {
      repository = FakeMatchRepository(saved(pageOf([3, 2, 1])))
        ..onLoadMore = () async =>
            throw const RateLimitedFailure(retryAfter: Duration(seconds: 2));

      await pumpSection(tester);
      await tester.pump();

      expect(find.text('Muitas requisições. Aguarde 2s.'), findsOneWidget);
      expect(repository.loadMoreCalls, 1); // não entrou em loop

      await tester.tap(find.text('Tentar de novo'));
      await tester.pump();

      expect(repository.loadMoreCalls, 2);
    });
  });

  testWidgets('partida da Arena mostra a colocação, KDA e duração', (
    tester,
  ) async {
    final arena = makeMatch(1, kills: 6).copyWith(
      queue: QueueType.arena,
      result: MatchResult.loss,
      placement: 5,
      deaths: 4,
      assists: 3,
      duration: const Duration(minutes: 20),
    );
    repository = FakeMatchRepository(saved([arena], hasMore: false));

    await pumpSection(tester);

    expect(find.textContaining('5º lugar'), findsOneWidget);
    expect(find.textContaining('Arena'), findsOneWidget);
    expect(find.text('6/4/3 · KDA 2,3 · 180 CS'), findsOneWidget);
    expect(find.text('20:00'), findsOneWidget);
  });

  group('janela do cache (rolagem infinita sem rede)', () {
    testWidgets('lê só as 20 mais recentes do banco no começo', (tester) async {
      repository = FakeMatchRepository(saved(pageOf(range(45))));

      await pumpSection(tester);

      expect(repository.limits.first, MatchWindow.step);
    });

    testWidgets('rolar até o fim da janela: lê mais do cache, sem rede', (
      tester,
    ) async {
      repository = FakeMatchRepository(saved(pageOf(range(25))));
      await pumpSection(tester, fetchOnOpen: false);
      expect(repository.limits, [MatchWindow.step]);

      // Rola até o rodapé das 20 primeiras: o sentinela nasce e pede mais.
      for (var i = 0; i < 6; i++) {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -800));
        await tester.pump();
      }
      await tester.pump();

      expect(repository.limits, [MatchWindow.step, MatchWindow.step * 2]);
      expect(repository.loadMoreCalls, 0);
      expect(repository.refreshCalls, 0);

      // As 25 salvas cabem na janela nova: no fim, o botão para a rede.
      await tester.scrollUntilVisible(
        find.text('Buscar partidas mais antigas'),
        300,
      );
      expect(repository.loadMoreCalls, 0);
    });
  });

  group('home (fetchOnOpen: false): só o cache, rede só no toque', () {
    testWidgets('abrir NÃO atualiza nem busca páginas', (tester) async {
      repository = FakeMatchRepository(saved(pageOf([3, 2, 1])));

      await pumpSection(tester, fetchOnOpen: false);

      expect(find.textContaining('Vitória'), findsNWidgets(3));
      expect(repository.refreshCalls, 0);
      expect(repository.loadMoreCalls, 0);
    });

    testWidgets('nada salvo: explica como trazer, sem esqueleto', (
      tester,
    ) async {
      repository = FakeMatchRepository();

      await pumpSection(tester, fetchOnOpen: false);

      expect(
        find.text('Nenhuma partida salva neste aparelho.'),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Carregando partidas'), findsNothing);
      expect(repository.refreshCalls, 0);
    });

    testWidgets('fim do cache: botão busca as mais antigas, UMA vez', (
      tester,
    ) async {
      repository = FakeMatchRepository(saved(pageOf([3, 2, 1])))
        ..onLoadMore = pending;

      await pumpSection(tester, fetchOnOpen: false);
      await tester.tap(find.text('Buscar partidas mais antigas'));
      await tester.pump();

      expect(repository.loadMoreCalls, 1);
      // Carregando: o botão some (não dá para pedir duas vezes).
      expect(find.text('Buscar partidas mais antigas'), findsNothing);
    });

    testWidgets('histórico acabou: sem botão, mostra o fim', (tester) async {
      repository = FakeMatchRepository(
        saved(pageOf([3, 2, 1]), hasMore: false),
      );

      await pumpSection(tester, fetchOnOpen: false);

      expect(find.text('Buscar partidas mais antigas'), findsNothing);
      expect(find.text('Fim do histórico'), findsOneWidget);
    });
  });
}

/// [n] partidas, da mais nova para a mais antiga.
List<int> range(int n) => [for (var i = n; i >= 1; i--) i];
