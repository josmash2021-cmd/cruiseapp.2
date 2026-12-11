import 'package:cruise_app/widgets/license_plate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

// The driver's plate drawn as a plate (owner 2026-12-11, option B of
// https://claude.ai/artifact/Dzz6zYaoXoyrQh6Qvy1CSQ): a Florida plate for
// Florida drivers, an Alabama one for Alabama; any other state is plain.

Future<void> pumpPlate(WidgetTester t, String state) => t.pumpWidget(
      MaterialApp(
        home: Material(
          child: Center(
            child: LicensePlate(plate: 'qxr4821', state: state, label: 'PLACA'),
          ),
        ),
      ),
    );

void main() {
  testWidgets('Florida: its name and its own look', (t) async {
    await pumpPlate(t, 'fl');
    expect(find.text('FLORIDA'), findsOneWidget);
    expect(find.byKey(const ValueKey('license-plate-FLORIDA')), findsOneWidget);
    // The number as registered, in capitals.
    expect(find.text('QXR4821'), findsOneWidget);
  });

  testWidgets('Alabama: its name and its own look', (t) async {
    await pumpPlate(t, 'AL');
    expect(find.text('ALABAMA'), findsOneWidget);
    expect(find.byKey(const ValueKey('license-plate-ALABAMA')), findsOneWidget);
  });

  testWidgets('another state, or none: the plain plate', (t) async {
    for (final st in ['GA', '', 'Florida']) {
      await pumpPlate(t, st);
      expect(find.text('PLACA'), findsOneWidget, reason: st);
      expect(find.byKey(const ValueKey('license-plate-plain')), findsOneWidget);
    }
  });

  test('the state names a design only for FL and AL', () {
    expect(LicensePlate.stateTitle('FL'), 'FLORIDA');
    expect(LicensePlate.stateTitle('al'), 'ALABAMA');
    expect(LicensePlate.stateTitle('TX'), isNull);
  });
}
