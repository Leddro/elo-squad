import 'package:elo_squad/features/squad_life/presentation/widgets/life_format.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('formatMinutes: horas e minutos, sem casas decimais', () {
    expect(formatMinutes(762), '12 h 42 min');
    expect(formatMinutes(120), '2 h');
    expect(formatMinutes(45), '45 min');
    expect(formatMinutes(0), '0 min');
  });

  test('trackingIn compara o período com o começo do registro', () {
    final since = DateTime.utc(2026, 12, 21, 15);
    expect(trackingIn('2026-11', since), Tracking.notYet);
    expect(trackingIn('2025', since), Tracking.notYet);
    expect(trackingIn('2026-12', since), Tracking.partial);
    expect(trackingIn('2026', since), Tracking.partial);
    expect(trackingIn('2027-01', since), Tracking.full);
    expect(trackingIn('2026-11', null), Tracking.full); // não se sabe
  });
}
