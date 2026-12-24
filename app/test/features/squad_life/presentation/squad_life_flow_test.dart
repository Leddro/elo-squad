import 'dart:typed_data';

import 'package:elo_squad/core/error/failure.dart';
import 'package:elo_squad/core/presentation/share_image.dart';
import 'package:elo_squad/features/squad_life/domain/entities/squad_life.dart';
import 'package:elo_squad/features/squad_life/presentation/widgets/feed_tab.dart';
import 'package:elo_squad/features/squad_life/presentation/widgets/life_format.dart';
import 'package:elo_squad/features/squad_life/presentation/widgets/rivalry_tab.dart';
import 'package:elo_squad/features/squad_life/presentation/widgets/stats_tab.dart';
import 'package:elo_squad/features/squads/domain/entities/squad_ranking.dart';
import 'package:elo_squad/features/squads/presentation/widgets/ranking_section.dart'
    show dayMonth;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../helpers/fake_squad_life_repository.dart';
import '../../../helpers/fake_squad_repository.dart';
import '../../../helpers/pump_app.dart';
import '../../squads/presentation/ranking_and_push_test.dart' show ranking;

final now = DateTime.now().toUtc();

FeedEvent event({
  String id = 'e1',
  FeedType type = FeedType.penta,
  Map<Reaction, List<String>> reactions = const {},
}) => FeedEvent(
  id: id,
  type: type,
  at: now.subtract(const Duration(minutes: 5)),
  uids: const ['uid-2'],
  title: 'PENTAKILL de Ciclano!',
  body: 'Yasuo 22/3/5',
  reactions: reactions,
);

Duel duel({
  String id = 'd1',
  DuelStatus status = DuelStatus.pending,
  String challenger = 'uid-2',
  String opponent = 'uid-1',
  String? winner,
}) => Duel(
  id: id,
  challenger: challenger,
  opponent: opponent,
  metric: DuelMetric.wins,
  days: 3,
  status: status,
  createdAt: now,
  startsAt: now,
  endsAt: now.add(const Duration(days: 3)),
  progress: const {'uid-1': 2, 'uid-2': 1},
  winner: winner,
);

void main() {
  Future<FakeSquadLifeRepository> openSquad(
    WidgetTester tester, {
    FakeSquadLifeRepository? life,
    FakeSquadRepository? squads,
    List<dynamic> overrides = const [],
  }) async {
    final fake = life ?? FakeSquadLifeRepository();
    await pumpApp(
      tester,
      squads:
          squads ??
          FakeSquadRepository(account: linkedAccount, squads: [makeSquad()]),
      life: fake,
      overrides: [...overrides.cast()],
    );
    await tester.tap(find.text('Squads'));
    await pumpFrames(tester);
    await tester.tap(find.text('Os Brabos'));
    await pumpFrames(tester);
    await tester.tap(find.text('Abrir squad'));
    await pumpFrames(tester);
    return fake;
  }

  Future<void> openTab(WidgetTester tester, String label) async {
    await tester.tap(find.text(label));
    await pumpFrames(tester);
  }

  Future<void> scrollTo(WidgetTester tester, Finder finder, Type tab) =>
      tester.scrollUntilVisible(
        finder,
        200,
        scrollable: find
            .descendant(of: find.byType(tab), matching: find.byType(Scrollable))
            .first,
      );

  testWidgets('página do squad em abas, com o desafio e a meta no ranking', (
    tester,
  ) async {
    final squads =
        FakeSquadRepository(account: linkedAccount, squads: [makeSquad()])
          ..rankings['squad-1'] = ranking().copyWith(
            challenge: const Challenge(
              key: 'cs_min',
              title: 'Maior farm por minuto',
              description: 'CS por minuto.',
              unit: 'CS/min',
              crown: 'Rei do farm',
              minGames: 3,
              standings: [
                ChallengeStanding(uid: 'uid-2', value: 8.25, games: 4),
              ],
            ),
          );
    await openSquad(
      tester,
      squads: squads,
      life: FakeSquadLifeRepository(
        life: const SquadLife(
          goal: Goal(season: '2026-12', target: 30, wins: 12),
        ),
      ),
    );

    for (final tab in ['Ranking', 'Feed', 'Rivalidade', 'Liga']) {
      expect(find.text(tab), findsOneWidget);
    }
    final list = find
        .byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Maior farm por minuto'),
      200,
      scrollable: list,
    );
    expect(find.text('8,25 CS/min'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('12 de 30 vitórias'),
      200,
      scrollable: list,
    );
  });

  testWidgets('feed: reagir e comentar', (tester) async {
    final life = await openSquad(
      tester,
      life: FakeSquadLifeRepository(
        feed: [
          event(
            reactions: {
              Reaction.laugh: ['uid-2'],
            },
          ),
        ],
      ),
    );
    await openTab(tester, 'Feed');

    expect(find.text('PENTAKILL de Ciclano!'), findsOneWidget);
    expect(find.text('😂 1'), findsOneWidget);
    await tester.tap(find.text('🔥'));
    await pumpFrames(tester);
    expect(life.actions, ['react e1 fire']);

    await tester.tap(find.text('Comentar'));
    await pumpFrames(tester);
    await tester.enterText(find.byType(TextField), 'monstro');
    await tester.tap(find.byTooltip('Enviar'));
    await pumpFrames(tester);
    expect(life.actions.last, 'comment e1 monstro');
  });

  testWidgets('feed vazio explica o que vai aparecer', (tester) async {
    await openSquad(tester);
    await openTab(tester, 'Feed');
    expect(find.byType(FeedTab), findsOneWidget);
    expect(find.textContaining('Nada por aqui ainda.'), findsOneWidget);
  });

  testWidgets('rivalidade: aceitar duelo, apostar e chamar o squad', (
    tester,
  ) async {
    final life = await openSquad(
      tester,
      life: FakeSquadLifeRepository(
        life: SquadLife(duels: [duel()]),
        liveGames: [
          LiveGame(
            uid: 'uid-2',
            matchId: 'BR1_777',
            queueLabel: 'Solo/Duo',
            championName: 'Yasuo',
            startedAt: now.subtract(const Duration(minutes: 4)),
            betsOpen: true,
          ),
        ],
      ),
    );
    await openTab(tester, 'Rivalidade');

    expect(find.text('Ciclano'), findsOneWidget);
    expect(find.text('Yasuo · Solo/Duo · 4 min'), findsOneWidget);

    await tester.tap(find.text('Apostar'));
    await pumpFrames(tester);
    await tester.tap(find.text('Perde'));
    await tester.enterText(find.byType(TextField), '150');
    await tester.tap(find.widgetWithText(FilledButton, 'Apostar'));
    await pumpFrames(tester);
    expect(life.actions, ['bet uid-2 BR1_777 loss 150']);

    await tester.tap(find.text('Chamar o squad pra jogar'));
    await pumpFrames(tester);
    await tester.tap(find.text('Flex'));
    await pumpFrames(tester);
    expect(life.actions.last, 'call flex');

    await scrollTo(tester, find.byTooltip('Aceitar'), RivalryTab);
    await tester.tap(find.byTooltip('Aceitar'));
    await pumpFrames(tester);
    expect(life.actions.last, 'answer d1 true');
  });

  testWidgets('aposta maior que a carteira é barrada no app', (tester) async {
    final life = await openSquad(
      tester,
      life: FakeSquadLifeRepository(
        life: const SquadLife(wallets: {'uid-1': 50}),
        liveGames: const [
          LiveGame(
            uid: 'uid-2',
            matchId: 'BR1_777',
            queueLabel: 'Flex',
            championName: null,
            startedAt: null,
            betsOpen: true,
          ),
        ],
      ),
    );
    await openTab(tester, 'Rivalidade');
    await tester.tap(find.text('Apostar'));
    await pumpFrames(tester);
    await tester.enterText(find.byType(TextField), '100');
    await tester.tap(find.widgetWithText(FilledButton, 'Apostar'));
    await pumpFrames(tester);
    expect(find.text('Você só tem 50 moedas.'), findsOneWidget);
    expect(life.actions, isEmpty);
  });

  testWidgets('desafiar para um duelo e dar o título depois de vencer', (
    tester,
  ) async {
    final life = await openSquad(
      tester,
      life: FakeSquadLifeRepository(
        life: SquadLife(
          duels: [
            duel(
              id: 'd2',
              status: DuelStatus.done,
              challenger: 'uid-1',
              opponent: 'uid-2',
              winner: 'uid-1',
            ),
          ],
        ),
      ),
    );
    await openTab(tester, 'Rivalidade');

    await scrollTo(tester, find.text('Desafiar'), RivalryTab);
    await tester.tap(find.text('Desafiar'));
    await pumpFrames(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Desafiar'));
    await pumpFrames(tester);
    expect(life.actions, ['duel uid-2 wins 3']);

    await scrollTo(tester, find.text('Título'), RivalryTab);
    await tester.tap(find.text('Título'));
    await pumpFrames(tester);
    await tester.tap(find.text('Freguês'));
    await tester.tap(find.text('Dar o título'));
    await pumpFrames(tester);
    expect(life.actions.last, 'title d2 Freguês');
  });

  testWidgets('liga: classificação com título, duplas e mural compartilhável', (
    tester,
  ) async {
    final shared = <String>[];
    final squads =
        FakeSquadRepository(
            account: linkedAccount,
            squads: [
              makeSquad(
                members: [
                  makeMember('uid-1'),
                  makeMember('uid-2', name: 'Ciclano'),
                  makeMember('uid-3', name: 'Beltrano'),
                ],
              ),
            ],
          )
          ..rankings['squad-1'] = ranking().copyWith(
            highlights: [
              Highlight(
                uid: 'uid-2',
                games: 3,
                best: GameRef(
                  matchId: 'BR1_1',
                  playedAt: now,
                  queue: 420,
                  championName: 'Yasuo',
                  role: 'MIDDLE',
                  win: true,
                  kills: 12,
                  deaths: 1,
                  assists: 8,
                  cs: 210,
                  durationSeconds: 1800,
                ),
                worst: null,
              ),
            ],
          );
    await openSquad(
      tester,
      squads: squads,
      life: FakeSquadLifeRepository(
        life: SquadLife(
          season: '2026-12',
          league: const [
            LeagueStanding(uid: 'uid-2', points: 14, games: 5, wins: 4),
            LeagueStanding(uid: 'uid-1', points: 3, games: 2, wins: 1),
          ],
          duos: const [
            DuoStat(a: 'uid-1', b: 'uid-2', games: 4, wins: 3),
            DuoStat(a: 'uid-1', b: 'uid-3', games: 3, wins: 1),
            DuoStat(a: 'uid-2', b: 'uid-3', games: 2, wins: 2),
          ],
          titles: {
            'uid-2': SquadTitle(
              text: 'Rei do farm',
              by: null,
              reason: '',
              until: now.add(const Duration(days: 3)),
            ),
          },
        ),
      ),
      overrides: [
        shareImageProvider.overrideWithValue(
          (Uint8List png, String text) async => shared.add(text),
        ),
      ],
    );
    await openTab(tester, 'Liga');

    expect(find.text('LIGA DE DEZEMBRO DE 2026'), findsOneWidget);
    expect(find.text('Ciclano “Rei do farm”'), findsOneWidget);
    expect(find.text('14 pts'), findsOneWidget);
    await scrollTo(
      tester,
      find.text('Dupla de ouro: Fulano + Ciclano'),
      StatsTab,
    );
    expect(find.text('Dupla maldita: Fulano + Beltrano'), findsOneWidget);
    // As destacadas não aparecem de novo na lista.
    expect(find.text('Fulano + Ciclano'), findsNothing);
    expect(find.text('Fulano + Beltrano'), findsNothing);
    expect(find.text('Ciclano + Beltrano'), findsOneWidget);
    await scrollTo(tester, find.text('Yasuo · 12/1/8 · 210 CS'), StatsTab);

    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Compartilhar'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await pumpFrames(tester);
    expect(shared, ['Melhor partida de Ciclano no Os Brabos: Yasuo 12/1/8']);
  });

  testWidgets('retrospectiva abre em telas', (tester) async {
    await openSquad(
      tester,
      life: FakeSquadLifeRepository(
        wrappedResult: const Wrapped(
          label: 'Dezembro de 2026',
          squad: WrappedSquad(
            games: 10,
            wins: 6,
            minutes: 330,
            pentas: 1,
            topChampion: ChampionCount(name: 'Wukong', games: 4),
            bestDuo: null,
            mvpUid: 'uid-2',
          ),
          members: [
            WrappedMember(
              uid: 'uid-2',
              games: 10,
              wins: 6,
              kills: 50,
              deaths: 20,
              assists: 70,
              minutes: 330,
              pentas: 1,
              leaguePoints: 25,
              champions: [ChampionCount(name: 'Wukong', games: 4)],
              bestGame: null,
              funFact: '1 pentakill. Lenda.',
            ),
          ],
        ),
      ),
    );
    await openTab(tester, 'Liga');
    await tester.tap(find.text('Este mês'));
    await pumpFrames(tester);

    expect(find.text('Dezembro de 2026'), findsOneWidget);
    expect(find.text('60%'), findsOneWidget);
    expect(find.text('5 h 30 min'), findsOneWidget);

    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await pumpFrames(tester);
    expect(find.text('Wukong'), findsOneWidget);
    expect(find.text('MVP: mais pontos na liga'), findsOneWidget);

    await tester.drag(find.byType(PageView), const Offset(-500, 0));
    await pumpFrames(tester);
    expect(find.text('1 pentakill. Lenda.'), findsOneWidget);
  });

  testWidgets('mês anterior ao registro das partidas não tem botão', (
    tester,
  ) async {
    await openSquad(
      tester,
      life: FakeSquadLifeRepository(
        life: SquadLife(trackedSince: DateTime.now()),
      ),
    );
    await openTab(tester, 'Liga');

    final previous = previousSeason(seasonOf(DateTime.now()));
    expect(find.text('Este mês'), findsOneWidget);
    expect(find.text(seasonLabel(previous)), findsNothing);
  });

  testWidgets('retrospectiva diz desde quando há partidas guardadas', (
    tester,
  ) async {
    final since = DateTime.now();
    await openSquad(
      tester,
      life: FakeSquadLifeRepository(
        wrappedResult: Wrapped(
          label: 'Mês',
          squad: const WrappedSquad(
            games: 1,
            wins: 1,
            minutes: 30,
            pentas: 0,
            topChampion: null,
            bestDuo: null,
            mvpUid: null,
          ),
          members: const [],
          trackedSince: since,
        ),
      ),
    );
    await openTab(tester, 'Liga');

    // Mês inteiro antes do registro: não diz que ninguém jogou.
    final previous = previousSeason(seasonOf(since));
    await tester.tap(find.text(seasonLabel(previous)));
    await pumpFrames(tester);
    expect(
      find.textContaining('partidas do squad desde ${dayMonth(since)}'),
      findsOneWidget,
    );
    await tester.pageBack();
    await pumpFrames(tester);

    await tester.tap(find.text('Este mês'));
    await pumpFrames(tester);
    expect(find.text('1 vitória e 0 derrotas'), findsOneWidget);
    expect(
      find.textContaining('guardadas pelo app, desde ${dayMonth(since)}'),
      findsOneWidget,
    );
  });

  testWidgets('retrospectiva mostra o erro quando o servidor falha', (
    tester,
  ) async {
    await openSquad(
      tester,
      life: FakeSquadLifeRepository()
        ..wrappedError = const UnexpectedFailure('HTTP 404'),
    );
    await openTab(tester, 'Liga');
    await tester.tap(find.text('Este mês'));
    await pumpFrames(tester);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Tentar de novo'), findsOneWidget);
  });
}
