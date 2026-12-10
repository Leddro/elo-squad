import 'package:elo_squad/features/sciences/domain/entities/science.dart';
import 'package:elo_squad/features/sciences/presentation/science_sorting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_science_repository.dart';
import '../../helpers/pump_app.dart';

ScienceBuild build(
  String title, {
  ScienceTier tier = ScienceTier.c,
  ScienceRole role = ScienceRole.middle,
  double winRate = 0.5,
  int games = 10,
  double pickRate = 0.01,
  double banRate = 0.01,
}) => ScienceBuild(
  id: title,
  title: title,
  championName: title,
  championIconUrl: null,
  role: role,
  items: const [],
  boots: null,
  skills: 'QWE',
  maxOrder: 'Q > W > E',
  tier: tier,
  games: games,
  winRate: winRate,
  pickRate: pickRate,
  banRate: banRate,
);

// Publicação na ordem do backend (da melhor nota para a pior).
final builds = [
  build('Ahri', tier: ScienceTier.s, winRate: 0.55, games: 30, banRate: 0.2),
  build('Jinx', tier: ScienceTier.a, role: ScienceRole.bottom, winRate: 0.70),
  build('Zed', tier: ScienceTier.a, winRate: 0.62, games: 45, pickRate: 0.09),
  build('Teemo', tier: ScienceTier.d, role: ScienceRole.top, winRate: 0.80),
];

List<String> titles(List<ScienceSection> sections) => [
  for (final s in sections)
    for (final b in s.builds) b.title,
];

void main() {
  group('arrangeSciences (função pura)', () {
    test('padrão: faixas do melhor tier para o pior', () {
      final sections = arrangeSciences(builds);

      expect(
        [for (final s in sections) s.tier],
        [ScienceTier.s, ScienceTier.a, ScienceTier.d],
      );
      // Empate (dois A): fica a ordem da publicação.
      expect(titles(sections), ['Ahri', 'Jinx', 'Zed', 'Teemo']);
    });

    test('pior tier primeiro: faixas invertidas', () {
      final sections = arrangeSciences(builds, sort: ScienceSort.tierWorst);

      expect(sections.first.tier, ScienceTier.d);
      expect(titles(sections), ['Teemo', 'Jinx', 'Zed', 'Ahri']);
    });

    test('por taxa de vitória: lista única, maior primeiro', () {
      final sections = arrangeSciences(builds, sort: ScienceSort.winRate);

      expect(sections, hasLength(1));
      expect(sections.single.tier, isNull);
      expect(titles(sections), ['Teemo', 'Jinx', 'Zed', 'Ahri']);
    });

    test('por partidas, pick rate e ban rate', () {
      expect(titles(arrangeSciences(builds, sort: ScienceSort.games)), [
        'Zed',
        'Ahri',
        'Jinx', // empate em 10: o melhor tier antes
        'Teemo',
      ]);
      expect(
        titles(arrangeSciences(builds, sort: ScienceSort.pickRate)).first,
        'Zed',
      );
      expect(
        titles(arrangeSciences(builds, sort: ScienceSort.banRate)).first,
        'Ahri',
      );
    });

    test('filtra por tier (vários) e por rota juntos', () {
      expect(titles(arrangeSciences(builds, tiers: {ScienceTier.a})), [
        'Jinx',
        'Zed',
      ]);
      expect(
        titles(
          arrangeSciences(
            builds,
            tiers: {ScienceTier.a, ScienceTier.d},
            role: ScienceRole.middle,
          ),
        ),
        ['Zed'],
      );
    });

    test('nada sobra: lista vazia, sem faixas', () {
      expect(arrangeSciences(builds, tiers: {ScienceTier.b}), isEmpty);
      expect(
        arrangeSciences(
          builds,
          tiers: {ScienceTier.b},
          sort: ScienceSort.winRate,
        ),
        isEmpty,
      );
    });
  });

  group('botão "Ordenar e filtrar"', () {
    final repository = FakeScienceRepository(
      board: SciencesBoard(
        patch: '16.24',
        updatedAt: DateTime.now(),
        builds: builds,
      ),
    );

    Future<void> openSciences(WidgetTester tester) async {
      await pumpApp(tester, sciences: repository);
      await tester.tap(find.text('Ciências'));
      await pumpFrames(tester);
    }

    Finder inSheet(Finder finder) =>
        find.descendant(of: find.byType(BottomSheet), matching: finder);

    Future<void> openSheet(WidgetTester tester) async {
      await tester.tap(find.byTooltip('Ordenar e filtrar'));
      await pumpFrames(tester);
    }

    Future<void> closeSheet(WidgetTester tester) async {
      await tester.tap(inSheet(find.text('Pronto')));
      await pumpFrames(tester);
    }

    double top(WidgetTester tester, String title) =>
        tester.getTopLeft(find.text(title).first).dy;

    testWidgets('ordenar por taxa de vitória: lista única, maior primeiro', (
      tester,
    ) async {
      await openSciences(tester);
      expect(find.text('Tier S'), findsOneWidget); // faixas no padrão

      await openSheet(tester);
      await tester.tap(inSheet(find.text('Maior taxa de vitória')));
      await pumpFrames(tester);
      await closeSheet(tester);

      expect(find.text('Tier S'), findsNothing); // sem faixas
      // Teemo (80%), Jinx (70%), Zed (62%)... (a Ahri, 55%, fica abaixo da
      // dobra e nem é construída).
      expect(top(tester, 'Teemo'), lessThan(top(tester, 'Jinx')));
      expect(top(tester, 'Jinx'), lessThan(top(tester, 'Zed')));
      expect(find.text('Maior taxa de vitória'), findsOneWidget); // resumo
    });

    testWidgets('filtrar por tier e limpar', (tester) async {
      await openSciences(tester);

      await openSheet(tester);
      await tester.tap(inSheet(find.text('Tier A')));
      await pumpFrames(tester);
      await closeSheet(tester);

      expect(find.text('Jinx'), findsWidgets);
      expect(find.text('Zed'), findsWidgets);
      expect(find.text('Ahri'), findsNothing);
      expect(find.text('Tiers A'), findsOneWidget); // resumo

      await tester.tap(find.text('Limpar'));
      await pumpFrames(tester);

      expect(find.text('Ahri'), findsWidgets);
      expect(find.text('Tiers A'), findsNothing);
    });

    testWidgets('filtro sem resultado: explica o que mudar', (tester) async {
      await openSciences(tester);

      await openSheet(tester);
      await tester.tap(inSheet(find.text('Tier B')));
      await pumpFrames(tester);
      await closeSheet(tester);

      expect(find.text('Nenhuma ciência com esses filtros'), findsOneWidget);
    });
  });
}
