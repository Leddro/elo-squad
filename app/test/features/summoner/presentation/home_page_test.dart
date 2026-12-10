import 'dart:async';

import 'package:elo_squad/core/error/failure.dart';
import 'package:elo_squad/features/matches/domain/entities/match_history.dart';
import 'package:elo_squad/features/matches/presentation/widgets/match_tile.dart';
import 'package:elo_squad/features/summoner/presentation/widgets/profile_view.dart';
import 'package:elo_squad/features/summoner/presentation/widgets/rank_emblem.dart';

import '../../../helpers/fake_match_repository.dart';
import '../../../helpers/fake_squad_repository.dart';
import '../../../helpers/fake_summoner_repository.dart';
import '../../../helpers/matches.dart';

import 'package:elo_squad/features/summoner/domain/entities/profile_result.dart';
import 'package:elo_squad/features/summoner/domain/entities/tier.dart';
import 'package:elo_squad/features/summoner/domain/repositories/summoner_repository.dart';
import 'package:elo_squad/features/summoner/presentation/pages/home_page.dart';
import 'package:elo_squad/features/summoner/presentation/pages/profile_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mocktail/mocktail.dart';

import '../../../helpers/pump_app.dart';
import '../../../helpers/profiles.dart';

class MockSummonerRepository extends Mock implements SummonerRepository {}

void main() {
  late MockSummonerRepository repository;

  // `any()` precisa de um valor "reserva" do tipo para montar o matcher.
  // Tipos nativos (int, String) já vêm registrados; tipos nossos, não.
  setUpAll(() => registerFallbackValue(fulano));

  setUp(() {
    repository = MockSummonerRepository();
    when(() => repository.getProfile(fulano))
        .thenAnswer((_) async => ProfileResult(profile: makeProfile()));
  });

  Future<void> pumpHome(WidgetTester tester) =>
      pumpApp(tester, summoner: repository);

  Future<void> search(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(TextField), text);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await pumpFrames(tester);
  }

  testWidgets('Riot ID inválido: erro no campo e NENHUMA requisição', (
    tester,
  ) async {
    await pumpHome(tester);

    await search(tester, 'Fulano');

    expect(
      find.text('Use o formato nome#tag. Exemplo: Fulano#BR1'),
      findsOneWidget,
    );
    expect(find.byType(ProfilePage), findsNothing);
    verifyNever(() => repository.getProfile(any()));
  });

  testWidgets('Riot ID válido: abre o perfil', (tester) async {
    await pumpHome(tester);

    await search(tester, 'Fulano#BR1');

    expect(find.byType(ProfilePage), findsOneWidget);
    expect(find.text('Ouro II'), findsOneWidget);
  });

  testWidgets('voltar do perfil mantém o texto digitado', (tester) async {
    await pumpHome(tester);
    await search(tester, 'Fulano#BR1');

    await tester.pageBack();
    await pumpFrames(tester);

    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byType(ProfilePage), findsNothing);
    // Lê o CONTEÚDO do campo. find.text('Fulano#BR1') seria ambíguo: o
    // hintText "Fulano#BR1" fica na árvore (invisível) mesmo com o campo cheio.
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'Fulano#BR1');
  });

  group('home do dono da conta: só o cache; rede só no "Atualizar"', () {
    late FakeSummonerRepository summoner;
    late FakeMatchRepository matches;

    setUp(() {
      summoner = FakeSummonerRepository();
      matches = FakeMatchRepository(
        MatchHistory(
          matches: pageOf([3, 2, 1]),
          hasMore: true,
          refreshedAt: DateTime.now().subtract(const Duration(hours: 1)),
        ),
      );
    });

    Future<void> pumpLinked(WidgetTester tester) => pumpApp(
      tester,
      squads: FakeSquadRepository(account: linkedAccount),
      summoner: summoner,
      matches: matches,
    );

    testWidgets('abrir mostra perfil e partidas salvos, SEM requisição', (
      tester,
    ) async {
      await pumpLinked(tester);

      expect(find.byType(ProfileView), findsOneWidget);
      expect(find.text('Ouro II'), findsOneWidget);
      // As partidas ficam embaixo do perfil, na mesma rolagem.
      await tester.drag(
        find
            .descendant(
              of: find.byType(HomePage),
              matching: find.byType(Scrollable),
            )
            .first,
        const Offset(0, -500),
      );
      await tester.pump();
      expect(find.byType(MatchTile), findsWidgets);
      expect(find.text('Ver partidas'), findsNothing); // já estão na home
      expect(summoner.getProfileCalls, 0);
      expect(matches.refreshCalls, 0);
      expect(matches.loadMoreCalls, 0);
    });

    testWidgets('"Atualizar" busca o perfil e as partidas', (tester) async {
      await pumpLinked(tester);

      await tester.tap(find.text('Atualizar'));
      await pumpFrames(tester);

      expect(summoner.getProfileCalls, 1);
      expect(matches.refreshCalls, 1);
    });

    testWidgets('atualizando: botão desligado, sem pedido duplicado', (
      tester,
    ) async {
      final pending = Completer<ProfileResult>();
      summoner.onGetProfile = () => pending.future;
      await pumpLinked(tester);

      await tester.tap(find.text('Atualizar'));
      await tester.pump();
      expect(find.text('Atualizando…'), findsOneWidget);
      await tester.tap(find.text('Atualizando…'));
      await tester.pump();

      expect(summoner.getProfileCalls, 1);
      pending.complete(ProfileResult(profile: makeProfile()));
      await pumpFrames(tester);
      expect(find.text('Atualizar'), findsOneWidget);
    });

    testWidgets('falhou: mantém o que estava salvo e avisa', (tester) async {
      summoner.onGetProfile = () async => ProfileResult(
        profile: makeProfile(),
        staleBecause: const NoConnectionFailure(),
      );
      await pumpLinked(tester);

      await tester.tap(find.text('Atualizar'));
      await pumpFrames(tester);

      expect(
        find.text(
          'Não foi possível atualizar. Sem conexão. Verifique sua internet.',
        ),
        findsOneWidget,
      );
      expect(find.byType(ProfileView), findsOneWidget);
    });

    testWidgets('partidas falharam: avisa, e o perfil novo fica salvo', (
      tester,
    ) async {
      matches.onRefresh = () async =>
          throw const RateLimitedFailure(retryAfter: Duration(seconds: 3));
      await pumpLinked(tester);

      await tester.tap(find.text('Atualizar'));
      await pumpFrames(tester);

      expect(
        find.text(
          'Não foi possível atualizar. Muitas requisições. Aguarde 3s.',
        ),
        findsOneWidget,
      );
      expect(summoner.getProfileCalls, 1);
      expect(find.byType(ProfileView), findsOneWidget);
    });

    testWidgets('nada salvo: convida a atualizar; o toque traz o perfil', (
      tester,
    ) async {
      summoner = FakeSummonerRepository(hasSaved: false);
      matches = FakeMatchRepository();
      await pumpLinked(tester);

      expect(find.textContaining('Nada salvo neste aparelho'), findsOneWidget);
      expect(find.byType(ProfileView), findsNothing);
      expect(summoner.getProfileCalls, 0);

      await tester.tap(find.text('Atualizar'));
      await pumpFrames(tester);

      expect(find.byType(ProfileView), findsOneWidget);
      // Sem PUUID salvo, as partidas vêm depois do perfil.
      expect(matches.refreshCalls, 1);
    });
  });

  testWidgets('Solo/Duo e Flex mostram o emblema do elo', (tester) async {
    await pumpApp(
      tester,
      squads: FakeSquadRepository(account: linkedAccount),
      summoner: FakeSummonerRepository(),
    );

    expect(find.bySemanticsLabel('Emblema Ouro'), findsOneWidget);
    expect(find.bySemanticsLabel('Emblema Sem ranque'), findsOneWidget);
    // Sem internet (no teste, toda imagem da rede falha): o brasão próprio.
    expect(find.byType(RankCrest), findsWidgets);
  });

  test('URL do emblema no Community Dragon, pelo nome do tier', () {
    expect(
      rankEmblemUrl(Tier.grandmaster),
      'https://raw.communitydragon.org/latest/plugins/rcp-fe-lol-static-assets/'
      'global/default/images/ranked-emblem/emblem-grandmaster.png',
    );
  });
}
