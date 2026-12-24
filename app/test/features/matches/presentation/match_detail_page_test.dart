import 'package:elo_squad/core/error/failure.dart';
import 'package:elo_squad/features/matches/domain/entities/match_detail.dart';
import 'package:elo_squad/features/matches/domain/entities/match_history.dart';
import 'package:elo_squad/features/matches/domain/entities/match_summary.dart';
import 'package:elo_squad/features/matches/presentation/widgets/match_tile.dart';
import 'package:elo_squad/features/sciences/domain/entities/science.dart'
    show ScienceRole;
import 'package:elo_squad/features/summoner/domain/entities/riot_id.dart';
import 'package:elo_squad/features/summoner/presentation/pages/home_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../helpers/fake_match_repository.dart';
import '../../../helpers/fake_squad_repository.dart';
import '../../../helpers/matches.dart';
import '../../../helpers/pump_app.dart';

MatchPlayer player(
  String? name,
  ScienceRole role, {
  bool isMe = false,
  int damage = 12000,
}) => MatchPlayer(
  riotId: name == null ? null : RiotId(name, 'BR1'),
  isMe: isMe,
  championName: 'Wukong',
  championIconUrl: null,
  role: role,
  level: 16,
  kills: 8,
  deaths: 2,
  assists: 11,
  cs: 187,
  gold: 12300,
  damage: damage,
  items: List.filled(6, null),
  trinket: null,
);

final detail = MatchDetail(
  matchId: 'BR1_3',
  teams: [
    MatchTeam(
      result: MatchResult.win,
      placement: null,
      kills: 34,
      gold: 62100,
      players: [
        player('Parceiro', ScienceRole.top),
        player('Fulano', ScienceRole.jungle, isMe: true, damage: 24000),
      ],
    ),
    MatchTeam(
      result: MatchResult.loss,
      placement: null,
      kills: 1,
      gold: 48000,
      players: [player(null, ScienceRole.top)],
    ),
  ],
);

void main() {
  late FakeMatchRepository matches;

  setUp(
    () => matches = FakeMatchRepository(
      MatchHistory(
        matches: pageOf([3, 2, 1]),
        hasMore: false,
        refreshedAt: DateTime.now(),
      ),
    ),
  );

  /// Abre a partida mais recente da home.
  Future<void> openMatch(WidgetTester tester) async {
    await pumpApp(
      tester,
      squads: FakeSquadRepository(account: linkedAccount),
      matches: matches,
    );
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
    await tester.tap(find.byType(MatchTile).first);
    await pumpFrames(tester);
  }

  testWidgets('tocar na partida abre o placar com os dois times', (
    tester,
  ) async {
    matches.details['BR1_3'] = detail;

    await openMatch(tester);

    expect(find.text('Partida'), findsOneWidget);
    expect(find.byType(MatchTile), findsOneWidget); // o resumo já salvo
    expect(find.text('VITÓRIA'), findsOneWidget);
    expect(find.text('34 abates · 62.100 de ouro'), findsOneWidget);
    expect(find.text('Fulano'), findsOneWidget);
    expect(find.text('24.000 de dano'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('DERROTA'), 200);
    expect(find.text('1 abate · 48.000 de ouro'), findsOneWidget);
    // Sem o nome (modo streamer): o campeão.
    await tester.scrollUntilVisible(find.text('Wukong'), 100);
  });

  testWidgets('placar falhou: mantém o resumo e deixa tentar de novo', (
    tester,
  ) async {
    matches.detailError = const NoConnectionFailure();

    await openMatch(tester);
    expect(find.byType(MatchTile), findsOneWidget);
    expect(find.textContaining('Não deu para carregar'), findsOneWidget);

    matches
      ..detailError = null
      ..details['BR1_3'] = detail;
    await tester.tap(find.text('Tentar de novo'));
    await pumpFrames(tester);
    expect(find.text('VITÓRIA'), findsOneWidget);
  });
}
