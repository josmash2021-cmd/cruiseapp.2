// Inicio's mini map: the gold dot marks the rider's exact fix (owner
// 2026-12-13: "no está marcando el dot dorado en la ubicación exacta que
// realmente está"). The camera holds the fix at the card's centre, so the
// dot's centre must be the card's centre. It used to be the bottom of a
// Center(Column[tag, dot]) and sat ~16 px (~35 m) south of the fix.
import 'dart:io';

import 'package:cruise_app/widgets/gold_location_dot.dart';
import 'package:cruise_app/widgets/home_you_marker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _pump(WidgetTester tester, Size card) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            key: const Key('card'),
            width: card.width,
            height: card.height,
            child: const HomeYouMarker(label: 'Tú', bearing: 0),
          ),
        ),
      ),
    ),
  );
}

void main() {
  for (final card in const [Size(358, 220), Size(320, 190), Size(600, 260)]) {
    testWidgets('the dot is centred on the fix in a ${card.width}x${card.height} card',
        (tester) async {
      await _pump(tester, card);
      final cardRect = tester.getRect(find.byKey(const Key('card')));
      final dotRect = tester.getRect(find.byType(GoldLocationDotOverlay));
      expect((dotRect.center - cardRect.center).distance, lessThan(0.01));
    });
  }

  testWidgets('the tag hangs above the dot and never moves it', (tester) async {
    await _pump(tester, const Size(358, 220));
    final cardRect = tester.getRect(find.byKey(const Key('card')));
    final tagRect = tester.getRect(find.text('Tú'));
    // The whole tag is above the dot's centre.
    expect(tagRect.bottom, lessThan(cardRect.center.dy));
  });

  test('Inicio draws the marker, and both GPS streams use the rider settings', () {
    final widgets = File('lib/screens/home_screen_widgets.dart').readAsStringSync();
    expect(widgets, contains('HomeYouMarker('));
    final controller = File('lib/screens/home_screen_controller.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    final start = controller.indexOf('void _refreshGpsInBackground()');
    final body = controller.substring(start, controller.indexOf('\n  }\n', start));
    // Inicio's own settings (2026-12-25, lighter on the GPS) — still built
    // on riderLocationSettings, never a bare LocationSettings (Android
    // would floor it at one fix per 5 s).
    expect(body, contains('locationSettings: _homeLocationSettings()'));
    final home = File('lib/screens/home_screen.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    final at = home.indexOf('LocationSettings _homeLocationSettings()');
    expect(at, isNot(-1));
    expect(home.substring(at, home.indexOf(';', at)),
        contains('riderLocationSettings('));
    expect(body, contains('accuracyM: p.accuracy'));
  });
}
