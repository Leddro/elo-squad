import 'package:elo_squad/core/presentation/widgets/elo_squad_logo.dart';
import 'package:elo_squad/core/presentation/widgets/hextech_decor.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/fake_squad_repository.dart';
import '../../helpers/pump_app.dart';

void main() {
  testWidgets('Início, Ciências e Squads usam o fundo hextech', (tester) async {
    await pumpApp(tester, squads: FakeSquadRepository(account: linkedAccount));
    expect(find.byType(HextechBackdrop), findsOneWidget);

    for (final tab in ['Ciências', 'Squads']) {
      await tester.tap(find.text(tab));
      await pumpFrames(tester);
      expect(find.byType(HextechBackdrop), findsOneWidget, reason: tab);
    }
  });

  testWidgets('o fundo não tem o brasão como marca d\'água', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: HextechBackdrop(child: SizedBox.expand()),
      ),
    );

    expect(find.byType(EloSquadEmblem), findsNothing);
  });
}
