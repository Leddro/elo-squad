import 'dart:convert';
import 'dart:io' show zlib;
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:elo_squad/core/error/failure.dart';
import 'package:elo_squad/features/sciences/data/repositories/science_repository_impl.dart';
import 'package:elo_squad/features/sciences/domain/entities/science.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_science_repository.dart';
import '../../helpers/pump_app.dart';

ScienceItem item(int id, String name) =>
    ScienceItem(id: id, name: name, iconUrl: null);

ScienceBuild science(
  String title,
  String champion,
  ScienceRole role, {
  ScienceTier tier = ScienceTier.c,
}) => ScienceBuild(
  id: '${champion}_${role.name}',
  title: title,
  championName: champion,
  championIconUrl: null,
  role: role,
  items: [item(3089, 'Capuz da Morte'), item(3157, 'Ampulheta de Zhonya')],
  boots: item(3020, 'Sapatos do Feiticeiro'),
  skills: 'QEWQQRQEQEREEWWRWW',
  maxOrder: 'Q > E > W',
  tier: tier,
  games: 12,
  winRate: 0.75,
  pickRate: 0.042,
  banRate: 0.31,
);

ScienceRune rune(int id, String name) =>
    ScienceRune(id: id, name: name, iconUrl: null);

final cometPage = RunePage(
  primaryStyle: rune(8200, 'Feitiçaria'),
  primary: [
    rune(8229, 'Cometa Arcano'),
    rune(8226, 'Faixa de Fluxo de Mana'),
    rune(8210, 'Transcendência'),
    rune(8237, 'Chamuscar'),
  ],
  secondaryStyle: rune(8300, 'Inspiração'),
  secondary: [
    rune(8345, 'Entrega de Biscoitos'),
    rune(8347, 'Perspicácia Cósmica'),
  ],
  shards: [
    rune(5008, 'Força Adaptativa'),
    rune(5008, 'Força Adaptativa'),
    rune(5001, 'Escalamento de Vida'),
  ],
  games: 9,
);

SciencesBoard board() => SciencesBoard(
  patch: '16.23',
  updatedAt: DateTime.now().subtract(const Duration(hours: 2)),
  builds: [
    science('Malphite AP no Mid', 'Malphite', ScienceRole.middle),
    science('Jinx Letalidade', 'Jinx', ScienceRole.bottom, tier: ScienceTier.s),
  ],
);

/// O chip do filtro da rota (o card também tem o ícone, com o mesmo Tooltip).
Finder roleChip(String label) =>
    find.ancestor(of: find.byTooltip(label), matching: find.byType(ChoiceChip));

void main() {
  Future<void> openSciences(
    WidgetTester tester,
    FakeScienceRepository sciences,
  ) async {
    await pumpApp(tester, sciences: sciences);
    await tester.tap(find.text('Ciências'));
    await pumpFrames(tester);
  }

  testWidgets('mostra título, campeão, rota, itens e habilidades', (
    tester,
  ) async {
    await openSciences(tester, FakeScienceRepository(board: board()));

    expect(
      find.textContaining('Patch 16.23 · atualizado há 2 h'),
      findsOneWidget,
    );
    expect(find.text('Malphite AP no Mid'), findsOneWidget);
    expect(find.text('Malphite'), findsOneWidget);
    // Rota pelo ícone (o nome só no Tooltip): no filtro e no card.
    expect(find.byTooltip('Mid'), findsNWidgets(2));
    expect(find.text('Mid'), findsNothing);
    expect(find.text('75,0%'), findsNWidgets(2));
    expect(find.text('4,2%'), findsNWidgets(2));
    expect(find.text('31,0%'), findsNWidgets(2));
    expect(find.text('Habilidades · Q > E > W'), findsNWidgets(2));
    expect(find.byTooltip('Capuz da Morte'), findsNWidgets(2));
    expect(find.byTooltip('Sapatos do Feiticeiro'), findsNWidgets(2));
    expect(find.byTooltip('Nível 18'), findsNWidgets(2));
  });

  testWidgets('filtro por rota', (tester) async {
    await openSciences(tester, FakeScienceRepository(board: board()));

    await tester.ensureVisible(roleChip('Bot'));
    await tester.tap(roleChip('Bot'));
    await pumpFrames(tester);
    expect(find.text('Jinx Letalidade'), findsOneWidget);
    expect(find.text('Malphite AP no Mid'), findsNothing);

    await tester.ensureVisible(roleChip('Top'));
    await tester.tap(roleChip('Top'));
    await pumpFrames(tester);
    expect(find.text('Nenhuma ciência nesta rota'), findsOneWidget);
  });

  testWidgets('organiza por tier: o melhor primeiro', (tester) async {
    await openSciences(tester, FakeScienceRepository(board: board()));

    expect(find.text('Tier S'), findsOneWidget);
    expect(find.text('Tier C'), findsOneWidget);
    expect(find.text('Tier A'), findsNothing);
    final jinx = tester.getTopLeft(find.text('Jinx Letalidade')).dy;
    final malphite = tester.getTopLeft(find.text('Malphite AP no Mid')).dy;
    expect(jinx, lessThan(malphite));
  });

  testWidgets('Ciência de vídeo: selo do criador e taxa do campeão', (
    tester,
  ) async {
    final video = science('Renekton Godzilla', 'Renekton', ScienceRole.top)
        .copyWith(
          source: 'Mylon',
          videoUrl: 'https://www.youtube.com/watch?v=rAOmPUoLzto',
          winRateBasis: WinRateBasis.champion,
          winRate: 0.52,
        );
    final board = SciencesBoard(
      patch: '16.23',
      updatedAt: DateTime.now(),
      builds: [video],
    );
    await openSciences(tester, FakeScienceRepository(board: board));

    expect(find.text('Vídeo do Mylon'), findsOneWidget);
    expect(find.text('Win rate*'), findsOneWidget);
    expect(find.text('52,0%'), findsOneWidget);
  });

  testWidgets('tocar na Ciência abre a build com as runas', (tester) async {
    final malphite = science(
      'Malphite AP no Mid',
      'Malphite',
      ScienceRole.middle,
    ).copyWith(keystone: rune(8229, 'Cometa Arcano'), runes: cometPage);
    await openSciences(
      tester,
      FakeScienceRepository(
        board: SciencesBoard(
          patch: '16.23',
          updatedAt: DateTime.now(),
          builds: [malphite],
        ),
      ),
    );
    expect(find.text('Cometa Arcano'), findsOneWidget); // rodapé do card

    await tester.tap(find.text('Ver build'));
    await pumpFrames(tester);

    expect(find.text('Build'), findsOneWidget);
    expect(find.text('Malphite AP no Mid'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Escalamento de Vida'), 200);
    expect(find.text('Feitiçaria'), findsOneWidget);
    expect(find.text('Cometa Arcano'), findsOneWidget);
    expect(find.text('Chamuscar'), findsOneWidget);
    expect(find.text('Inspiração'), findsOneWidget);
    expect(find.text('Perspicácia Cósmica'), findsOneWidget);
    expect(find.text('Força Adaptativa'), findsNWidgets(2));
    expect(find.text('Escalamento de Vida'), findsOneWidget);
    expect(
      find.text('Página usada em 9 de 12 partidas desta build.'),
      findsOneWidget,
    );
  });

  testWidgets(
    'build: 3 itens principais valem no squad, botas à parte e o resto sugerido',
    (tester) async {
      final malphite =
          science(
            'Malphite AP no Mid',
            'Malphite',
            ScienceRole.middle,
          ).copyWith(
            items: [
              item(3089, 'Capuz da Morte'),
              item(3157, 'Ampulheta de Zhonya'),
              item(6653, 'Tormento de Liandry'),
            ],
            nextItems: [
              NextItemSlot(
                games: 8,
                options: [
                  ItemOption(item: item(3135, 'Cajado do Vazio'), games: 6),
                  ItemOption(item: item(4645, 'Chama Sombria'), games: 2),
                ],
              ),
              NextItemSlot(
                games: 5,
                options: [
                  ItemOption(item: item(3102, 'Véu da Banshee'), games: 3),
                ],
              ),
            ],
          );
      await openSciences(
        tester,
        FakeScienceRepository(
          board: SciencesBoard(
            patch: '16.23',
            updatedAt: DateTime.now(),
            builds: [malphite],
          ),
        ),
      );
      await tester.tap(find.text('Ver build'));
      await pumpFrames(tester);

      expect(find.text('ITENS PRINCIPAIS'), findsOneWidget);
      for (final order in ['1º', '2º', '3º']) {
        expect(find.text(order), findsOneWidget);
      }
      expect(find.text('Tormento de Liandry'), findsOneWidget);
      expect(find.textContaining('Estes 3 valem para o bônus'), findsOneWidget);
      expect(find.text('Botas'), findsOneWidget);
      expect(find.text('Sapatos do Feiticeiro'), findsOneWidget);
      expect(find.textContaining('Fora da contagem'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('Véu da Banshee'), 200);
      expect(find.text('4º'), findsOneWidget);
      expect(find.text('Cajado do Vazio'), findsOneWidget);
      expect(find.text('75% das partidas'), findsOneWidget);
      expect(find.byTooltip('Chama Sombria'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
      expect(find.text('5º'), findsOneWidget);
      expect(find.text('60% das partidas'), findsOneWidget);
    },
  );

  testWidgets('feitiços e itens iniciais no card e na build', (tester) async {
    final malphite =
        science('Malphite AP no Mid', 'Malphite', ScienceRole.middle).copyWith(
          games: 60,
          spells: Loadout(
            games: 40,
            unusual: true,
            options: [
              LoadoutOption(
                pieces: [
                  LoadoutPiece(item: item(4, 'Flash')),
                  LoadoutPiece(item: item(21, 'Barreira')),
                ],
                games: 28,
                wins: 20,
              ),
              LoadoutOption(
                pieces: [
                  LoadoutPiece(item: item(4, 'Flash')),
                  LoadoutPiece(item: item(12, 'Teleporte')),
                ],
                games: 12,
                wins: 4,
              ),
            ],
          ),
          starters: Loadout(
            games: 10,
            unusual: false,
            options: [
              LoadoutOption(
                pieces: [
                  LoadoutPiece(item: item(1056, 'Anel de Doran')),
                  LoadoutPiece(item: item(2003, 'Poção de Vida'), count: 2),
                ],
                games: 10,
                wins: 6,
              ),
            ],
          ),
        );
    await openSciences(
      tester,
      FakeScienceRepository(
        board: SciencesBoard(
          patch: '16.24',
          updatedAt: DateTime.now(),
          builds: [malphite],
        ),
      ),
    );
    expect(find.text('Feitiços'), findsOneWidget);
    expect(find.byTooltip('Barreira'), findsOneWidget);
    expect(find.byTooltip('Teleporte'), findsNothing); // alternativa: só dentro
    expect(find.text('×2'), findsOneWidget);
    expect(find.text('Raro'), findsOneWidget); // só os feitiços são raros

    await tester.tap(find.text('Malphite AP no Mid'));
    await pumpFrames(tester);

    expect(find.text('COMEÇO DE JOGO'), findsOneWidget);
    expect(find.text('Flash + Barreira'), findsOneWidget);
    expect(find.text('70% das partidas · 71% de vitória'), findsOneWidget);
    expect(find.byTooltip('Teleporte'), findsOneWidget);
    expect(find.text('60 partidas com esta build'), findsOneWidget);
    // Só 12 partidas: a taxa de vitória seria ruído.
    expect(find.text('30% das partidas'), findsOneWidget);
    expect(find.text('Dado de 40 das 60 partidas da build.'), findsOneWidget);
    expect(find.text('Anel de Doran + Poção de Vida ×2'), findsOneWidget);
    expect(find.text('100% das partidas'), findsOneWidget);
    expect(find.text('Dado de 10 das 60 partidas da build.'), findsOneWidget);
  });

  testWidgets('build sem o resto ainda: explica', (tester) async {
    await openSciences(tester, FakeScienceRepository(board: board()));
    await tester.tap(find.text('Malphite AP no Mid'));
    await pumpFrames(tester);

    expect(find.textContaining('Estes 2 valem para o bônus'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('passam do 2º item'),
      200,
    );
  });

  testWidgets('sem a página completa: mostra a runa principal e explica', (
    tester,
  ) async {
    final malphite = science(
      'Malphite AP no Mid',
      'Malphite',
      ScienceRole.middle,
    ).copyWith(keystone: rune(8229, 'Cometa Arcano'));
    await openSciences(
      tester,
      FakeScienceRepository(
        board: SciencesBoard(
          patch: '16.23',
          updatedAt: DateTime.now(),
          builds: [malphite],
        ),
      ),
    );

    await tester.tap(find.text('Malphite AP no Mid'));
    await pumpFrames(tester);

    expect(find.text('Build'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Cometa Arcano'), 200);
    expect(find.text('Cometa Arcano'), findsOneWidget);
    expect(find.textContaining('A página completa aparece'), findsOneWidget);
  });

  testWidgets('sem nada publicado: explica', (tester) async {
    await openSciences(tester, FakeScienceRepository());
    expect(find.text('Nenhuma ciência ainda'), findsOneWidget);
  });

  testWidgets('erro: mensagem curta', (tester) async {
    await openSciences(
      tester,
      FakeScienceRepository(error: const NoConnectionFailure()),
    );
    expect(find.text('Sem conexão. Verifique sua internet.'), findsOneWidget);
  });

  test('sem sciences/all, lê sciences/current', () async {
    final db = FakeFirebaseFirestore();
    Map<String, Object?> buildJson(String role) => {
      'championId': 54,
      'championName': 'Malphite',
      'championIconUrl': 'https://x/Malphite.png',
      'role': role,
      'roleName': 'Mid',
      'title': 'Malphite AP no Mid',
      'items': [
        {'id': 3089, 'name': 'Capuz da Morte', 'iconUrl': 'https://x/3089.png'},
      ],
      'boots': null,
      'skills': 'QEW',
      'maxOrder': 'Q > E > W',
      'games': 12,
      'wins': 9,
      'tier': 'A',
      'winRate': 0.75,
      'pickRate': 0.04,
      'banRate': 0,
      'id': '54_${role}_3089_3157',
      'winRateBasis': 'style',
      'spells': {
        'games': 9,
        'unusual': true,
        'options': [
          {
            'items': [
              {'id': 4, 'name': 'Flash', 'iconUrl': null, 'count': 1},
              {'id': 21, 'name': 'Barreira', 'iconUrl': null, 'count': 1},
            ],
            'games': 8,
            'wins': 6,
          },
        ],
      },
      'starters': null,
      'nextItems': [
        {
          'games': 8,
          'options': [
            {
              'id': 3135,
              'name': 'Cajado do Vazio',
              'iconUrl': null,
              'games': 6,
            },
          ],
        },
        {'games': 0, 'options': <Object?>[]}, // vazia: ignorada
      ],
      'keystone': {'id': 8229, 'name': 'Cometa Arcano', 'iconUrl': null},
      'runes': {
        'primaryStyle': {
          'id': 8200,
          'name': 'Feitiçaria',
          'iconUrl': 'https://x/s.png',
        },
        'primary': [
          for (final id in [8229, 8226, 8210, 8237])
            {'id': id, 'name': 'r$id', 'iconUrl': null},
        ],
        'secondaryStyle': {'id': 8300, 'name': 'Inspiração', 'iconUrl': null},
        'secondary': [
          for (final id in [8345, 8347])
            {'id': id, 'name': 'r$id', 'iconUrl': null},
        ],
        'shards': [
          for (final id in [5008, 5008, 5001])
            {'id': id, 'name': 'f$id', 'iconUrl': null},
        ],
        'games': 7,
      },
    };
    await db.collection('sciences').doc('current').set({
      'patch': '16.23',
      'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 11, 26, 9)),
      'builds': [buildJson('MIDDLE'), buildJson('ARAM')],
    });

    final result = await ScienceRepositoryImpl(db).watchCurrent().first;

    expect(result!.patch, '16.23');
    expect(result.updatedAt, DateTime.utc(2026, 11, 26, 9));
    // Rota desconhecida é ignorada.
    expect(result.builds, hasLength(1));
    expect(result.builds.single.role, ScienceRole.middle);
    expect(result.builds.single.boots, isNull);
    expect(result.builds.single.tier, ScienceTier.a);
    expect(result.builds.single.winRate, 0.75);
    expect(result.builds.single.banRate, 0);
    final read = result.builds.single;
    expect(read.id, '54_MIDDLE_3089_3157');
    expect(read.keystone?.name, 'Cometa Arcano');
    expect(read.runes?.primaryStyle.name, 'Feitiçaria');
    expect(read.runes?.primary.map((r) => r.id), [8229, 8226, 8210, 8237]);
    expect(read.runes?.secondary, hasLength(2));
    expect(read.runes?.shards.last.id, 5001);
    expect(read.runes?.games, 7);
    expect(read.nextItems, hasLength(1));
    expect(read.nextItems.single.main.item.name, 'Cajado do Vazio');
    expect(read.nextItems.single.main.games, 6);
    expect(read.nextItems.single.games, 8);
    expect(read.winRateBasis, WinRateBasis.style);
    expect(read.spells?.unusual, isTrue);
    expect(read.spells?.main.pieces.map((p) => p.item.name), [
      'Flash',
      'Barreira',
    ]);
    expect(read.spells?.main.winRate, 0.75);
    expect(read.starters, isNull);
  });

  test(
    'publicação antiga, sem id nem runas: id montado e runas nulas',
    () async {
      final db = FakeFirebaseFirestore();
      await db.collection('sciences').doc('current').set({
        'patch': '16.23',
        'updatedAt': Timestamp.fromDate(DateTime.utc(2026, 11, 26, 9)),
        'builds': [
          {
            'championName': 'Malphite',
            'championIconUrl': null,
            'role': 'MIDDLE',
            'title': 'Malphite AP no Mid',
            'items': [
              {'id': 3089, 'name': 'Capuz da Morte', 'iconUrl': null},
              {'id': 3157, 'name': 'Ampulheta de Zhonya', 'iconUrl': null},
            ],
            'boots': null,
            'skills': '',
            'maxOrder': '',
          },
        ],
      });

      final build = (await ScienceRepositoryImpl(
        db,
      ).watchCurrent().first)!.builds.single;

      expect(build.id, 'Malphite-MIDDLE-3089-3157');
      expect(build.keystone, isNull);
      expect(build.runes, isNull);
      expect(build.nextItems, isEmpty);
      expect(build.spells, isNull);
      expect(build.starters, isNull);
    },
  );

  test('lê sciences/all, com as builds comprimidas', () async {
    final db = FakeFirebaseFirestore();
    final builds = [
      for (var i = 0; i < 300; i++)
        {
          'id': '$i',
          'championName': "Kai'Sa",
          'championIconUrl': null,
          'role': 'TOP',
          'title': 'Ciência nº $i',
          'items': <Object?>[],
          'boots': null,
          'skills': '',
          'maxOrder': '',
        },
    ];
    final updatedAt = Timestamp.fromDate(DateTime.utc(2026, 12, 24, 9));
    await db.collection('sciences').doc('all').set({
      'patch': '16.24',
      'updatedAt': updatedAt,
      'builds': Blob(
        Uint8List.fromList(zlib.encode(utf8.encode(jsonEncode(builds)))),
      ),
    });
    // A lista dos apps antigos fica de lado.
    await db.collection('sciences').doc('current').set({
      'patch': '16.24',
      'updatedAt': updatedAt,
      'builds': builds.take(1).toList(),
    });

    final board = (await ScienceRepositoryImpl(db).watchCurrent().first)!;

    expect(board.patch, '16.24');
    expect(board.updatedAt, DateTime.utc(2026, 12, 24, 9));
    expect(board.builds, hasLength(300));
    expect(board.builds.last.title, 'Ciência nº 299');
  });

  test('documento ausente: null', () async {
    final result = await ScienceRepositoryImpl(FakeFirebaseFirestore())
        .watchCurrent()
        .first;
    expect(result, isNull);
  });
}
