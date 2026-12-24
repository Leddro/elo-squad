import 'dart:async';

import 'package:elo_squad/features/squads/domain/entities/squad_ranking.dart';
import 'package:elo_squad/core/error/failure.dart';
import 'package:elo_squad/features/squads/presentation/pages/link_riot_id_page.dart';
import 'package:elo_squad/features/squads/presentation/pages/squad_detail_page.dart';
import 'package:elo_squad/features/summoner/domain/entities/ranked.dart';
import 'package:elo_squad/features/summoner/domain/entities/riot_id.dart';
import 'package:elo_squad/features/summoner/domain/entities/tier.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../helpers/fake_squad_repository.dart';
import '../../../helpers/pump_app.dart';
import 'ranking_and_push_test.dart' show ranking;

void main() {
  /// Sobe o app logado (como uid-1) e abre a aba Squads.
  Future<void> openSquadsTab(
    WidgetTester tester,
    FakeSquadRepository squads,
  ) async {
    await pumpApp(tester, squads: squads);
    await tester.tap(find.text('Squads'));
    await pumpFrames(tester);
  }

  testWidgets('sem Riot ID: pede o vínculo, e vincular volta à lista', (
    tester,
  ) async {
    RiotId? linked;
    final squads = FakeSquadRepository();
    squads.onLink = (riotId) async {
      linked = riotId;
      squads.setAccount(linkedAccount);
      return const RiotId('Fulano', 'BR1');
    };
    await openSquadsTab(tester, squads);
    expect(find.text('Vincule o seu Riot ID'), findsOneWidget);
    expect(find.text('Novo'), findsNothing); // sem Riot ID não cria squad

    await tester.tap(find.text('Vincular Riot ID'));
    await pumpFrames(tester);
    expect(find.byType(LinkRiotIdPage), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'fulano#br1');
    await tester.tap(find.text('Vincular'));
    await pumpFrames(tester);

    expect(linked, const RiotId('fulano', 'br1'));
    expect(find.byType(LinkRiotIdPage), findsNothing);
    expect(find.text('Riot ID vinculado: Fulano#BR1'), findsOneWidget);
    expect(find.textContaining('nenhum squad'), findsOneWidget);
  });

  testWidgets('Riot ID inválido: erro no campo, sem chamar o proxy', (
    tester,
  ) async {
    var calls = 0;
    final squads = FakeSquadRepository()
      ..onLink = (id) async {
        calls++;
        return id;
      };
    await openSquadsTab(tester, squads);
    await tester.tap(find.text('Vincular Riot ID'));
    await pumpFrames(tester);

    await tester.enterText(find.byType(TextField), 'semtag');
    await tester.tap(find.text('Vincular'));
    await pumpFrames(tester);

    expect(find.textContaining('nome#tag'), findsOneWidget);
    expect(calls, 0);
  });

  testWidgets('lista os squads e abre o detalhe com código e membros', (
    tester,
  ) async {
    await openSquadsTab(
      tester,
      FakeSquadRepository(account: linkedAccount, squads: [makeSquad()]),
    );
    expect(find.text('Os Brabos'), findsOneWidget);
    expect(find.text('2 membros'), findsOneWidget);

    await tester.tap(find.text('Os Brabos'));
    await pumpFrames(tester);
    await tester.tap(find.text('Abrir squad'));
    await pumpFrames(tester);

    expect(find.byType(SquadDetailPage), findsOneWidget);
    expect(find.text('ABC234'), findsOneWidget);
    expect(find.text('Fulano#BR1'), findsOneWidget);
    expect(find.text('Nome uid-1 · líder · você'), findsOneWidget);
    expect(find.text('Ciclano#BR1'), findsOneWidget);
  });

  testWidgets('criar um squad abre o squad novo', (tester) async {
    final squads = FakeSquadRepository(account: linkedAccount);
    String? createdName;
    squads.onCreate = (name) async {
      createdName = name;
      squads.setSquads([makeSquad(id: 'novo-id', name: name)]);
      return 'novo-id';
    };
    await openSquadsTab(tester, squads);

    await tester.tap(find.text('Novo'));
    await pumpFrames(tester);
    await tester.tap(find.text('Criar um squad'));
    await pumpFrames(tester);
    await tester.enterText(find.byType(TextField), 'Time da Madrugada');
    await tester.tap(find.text('Criar'));
    await pumpFrames(tester);

    expect(createdName, 'Time da Madrugada');
    expect(find.byType(SquadDetailPage), findsOneWidget);
    expect(find.text('Time da Madrugada'), findsWidgets); // título
  });

  testWidgets('código inválido: avisa e continua na lista', (tester) async {
    final squads = FakeSquadRepository(account: linkedAccount)
      ..onJoin = (_) async => throw const SquadFailure(SquadProblem.notFound);
    await openSquadsTab(tester, squads);

    await tester.tap(find.text('Novo'));
    await pumpFrames(tester);
    await tester.tap(find.text('Entrar com um código'));
    await pumpFrames(tester);
    await tester.enterText(find.byType(TextField), 'zzzzzz');
    await tester.tap(find.text('Entrar'));
    await pumpFrames(tester);

    expect(find.text('Código de convite inválido.'), findsOneWidget);
    expect(find.byType(SquadDetailPage), findsNothing);
  });

  testWidgets('sair do squad, confirmando, volta à lista', (tester) async {
    final squads = FakeSquadRepository(
      account: linkedAccount,
      squads: [makeSquad()],
    );
    await openSquadsTab(tester, squads);
    await tester.tap(find.text('Os Brabos'));
    await pumpFrames(tester);
    await tester.tap(find.text('Abrir squad'));
    await pumpFrames(tester);

    await tester.tap(find.byTooltip('Configurações'));
    await pumpFrames(tester);
    await tester.tap(find.text('Sair do squad'));
    await pumpFrames(tester);
    expect(find.text('Sair de Os Brabos?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Sair'));
    await pumpFrames(tester);

    expect(squads.leftSquads, ['squad-1']);
    expect(find.byType(SquadDetailPage), findsNothing);
  });

  testWidgets('tocar no squad desce os membros, do líder do ranking', (
    tester,
  ) async {
    final squads = FakeSquadRepository(
      account: linkedAccount,
      squads: [makeSquad()],
    );
    squads.rankings['squad-1'] = SquadRanking(
      periodId: '2026-W48',
      startsAt: DateTime.utc(2026, 11, 23),
      endsAt: DateTime.utc(2026, 11, 30),
      updatedAt: DateTime.now(),
      isFinal: false,
      entries: [
        for (final (uid, name, lp) in [
          ('uid-2', 'Ciclano', 40),
          ('uid-1', 'Fulano', -10),
        ])
          RankingEntry(
            uid: uid,
            displayName: null,
            riotId: RiotId(name, 'BR1'),
            profileIconUrl: null,
            current: null,
            lpDelta: lp,
            games: 3,
            points: lp,
          ),
      ],
    );
    await openSquadsTab(tester, squads);
    expect(find.text('Ciclano#BR1'), findsNothing);

    await tester.tap(find.text('Os Brabos'));
    await pumpFrames(tester);

    final first = tester.getTopLeft(find.text('Ciclano#BR1'));
    final second = tester.getTopLeft(find.text('Fulano#BR1'));
    expect(first.dy, lessThan(second.dy));
    expect(find.text('+40 pts'), findsOneWidget);
    expect(find.text('-10 pts'), findsOneWidget);
  });

  testWidgets('abrir o squad na lista atualiza o elo dos membros', (
    tester,
  ) async {
    final squads = FakeSquadRepository(
      account: linkedAccount,
      squads: [makeSquad()],
    );
    SquadRanking rankingAt(DateTime updatedAt, Division division) =>
        SquadRanking(
          periodId: '2026-W48',
          startsAt: DateTime.utc(2026, 11, 23),
          endsAt: DateTime.utc(2026, 11, 30),
          updatedAt: updatedAt,
          isFinal: false,
          entries: [
            RankingEntry(
              uid: 'uid-2',
              displayName: null,
              riotId: const RiotId('Ciclano', 'BR1'),
              profileIconUrl: null,
              current: RankedEntry(
                tier: Tier.gold,
                division: division,
                lp: 10,
                wins: 13,
                losses: 10,
              ),
              lpDelta: 0,
              games: 0,
            ),
          ],
        );
    squads.rankings['squad-1'] = rankingAt(
      DateTime.now().subtract(const Duration(hours: 4)),
      Division.ii,
    );
    final answer = Completer<void>();
    squads.onRefreshRanking = (_) => answer.future;

    await openSquadsTab(tester, squads);
    expect(squads.refreshedSquads, isEmpty); // fechado: não gasta requisição
    await tester.tap(find.text('Os Brabos'));
    await pumpFrames(tester);

    expect(squads.refreshedSquads, ['squad-1']);
    expect(find.text('Ouro II'), findsOneWidget); // o salvo aparece na hora
    expect(find.text('Elo atualizando…'), findsOneWidget);

    squads.setRanking('squad-1', rankingAt(DateTime.now(), Division.i));
    answer.complete();
    await pumpFrames(tester);
    expect(find.text('Ouro I'), findsOneWidget);
    expect(find.text('Elo atualizado agora mesmo'), findsOneWidget);
  });

  testWidgets('atualização falhou: fica o ranking salvo, sem aviso de erro', (
    tester,
  ) async {
    final squads = FakeSquadRepository(
      account: linkedAccount,
      squads: [makeSquad()],
    );
    squads.rankings['squad-1'] = ranking();
    squads.onRefreshRanking = (_) async => throw const NoConnectionFailure();

    await openSquadsTab(tester, squads);
    await tester.tap(find.text('Os Brabos'));
    await pumpFrames(tester);

    expect(find.text('Ouro I'), findsNWidgets(2));
    expect(find.text('Elo atualizado há 20 min'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  Future<void> openSettings(
    WidgetTester tester,
    FakeSquadRepository squads,
  ) async {
    await openSquadsTab(tester, squads);
    await tester.tap(find.text('Os Brabos'));
    await pumpFrames(tester);
    await tester.tap(find.text('Abrir squad'));
    await pumpFrames(tester);
    await tester.tap(find.byTooltip('Configurações'));
    await pumpFrames(tester);
  }

  testWidgets('escolher o tema (ícone) do squad', (tester) async {
    final squads = FakeSquadRepository(
      account: linkedAccount,
      squads: [makeSquad()],
    );
    await openSettings(tester, squads);
    await tester.tap(find.text('Tema'));
    await pumpFrames(tester);
    await tester.tap(find.byKey(const ValueKey('icon-castle')));
    await pumpFrames(tester);

    expect(squads.iconChanges, [('squad-1', 'castle')]);
  });

  testWidgets('líder remove um invocador', (tester) async {
    final squads = FakeSquadRepository(
      account: linkedAccount,
      squads: [makeSquad()],
    );
    await openSettings(tester, squads);
    await tester.tap(find.text('Remover invocadores'));
    await pumpFrames(tester);
    await tester.tap(find.text('Ciclano#BR1').last);
    await pumpFrames(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Remover'));
    await pumpFrames(tester);

    expect(squads.removedMembers, [('squad-1', 'uid-2')]);
  });

  testWidgets('quem não é líder não vê "Remover invocadores"', (tester) async {
    final squads = FakeSquadRepository(
      account: linkedAccount,
      squads: [makeSquad().copyWith(ownerUid: 'uid-2')],
    );
    await openSettings(tester, squads);
    expect(find.text('Remover invocadores'), findsNothing);
    expect(find.text('Sair do squad'), findsOneWidget);
  });

  testWidgets('líder troca nome e descrição; a descrição aparece no squad', (
    tester,
  ) async {
    final squads = FakeSquadRepository(
      account: linkedAccount,
      squads: [makeSquad().copyWith(description: 'Só ranked')],
    );
    await openSettings(tester, squads);
    await tester.tap(find.text('Nome e descrição'));
    await pumpFrames(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Nome do squad'),
      'Novos',
    );
    await tester.tap(find.text('Salvar'));
    await pumpFrames(tester);

    expect(squads.infoChanges, [('squad-1', 'Novos', 'Só ranked')]);
    expect(find.text('Só ranked'), findsOneWidget);
  });

  testWidgets('descrição não aparece na lista de squads', (tester) async {
    await openSquadsTab(
      tester,
      FakeSquadRepository(
        account: linkedAccount,
        squads: [makeSquad().copyWith(description: 'Só ranked')],
      ),
    );
    await tester.tap(find.text('Os Brabos'));
    await pumpFrames(tester);
    expect(find.text('Só ranked'), findsNothing);
  });

  testWidgets('primeiro acesso sem Riot ID abre a tela de vínculo', (
    tester,
  ) async {
    await pumpApp(tester, askRiotId: true);
    expect(find.text('Vincular Riot ID'), findsWidgets);
    expect(find.textContaining('Bem-vindo!'), findsOneWidget);
  });

  testWidgets('"Minha conta" mostra o Riot ID atual', (tester) async {
    await pumpApp(tester, squads: FakeSquadRepository(account: linkedAccount));
    await tester.tap(find.byTooltip('Minha conta'));
    await pumpFrames(tester);
    expect(find.widgetWithText(ListTile, 'Sua conta atual'), findsOneWidget);
    expect(find.widgetWithText(ListTile, 'Fulano#BR1'), findsOneWidget);
  });
}
