// The pickup pin sticks into the map (owner 2026-12-10, drawings
// https://claude.ai/artifact/GT93ReiigjUsQtzgYm5Pd1 and
// https://claude.ai/artifact/TbYGXDazi5Nn768gA5gWvQ): it arrives lifted,
// lands with its tip EXACTLY on the camera's focal point (the old drop curve
// left it 18 px — about 14 m — high until the first drag), and opens into
// two chevrons. A pin dropped on a roof goes to that building's door; only
// a real street point says «Recomendado».
import 'dart:io';

import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/screens/set_pickup_location_screen.dart';
import 'package:cruise_app/services/places_service.dart';
import 'package:cruise_app/widgets/map/anchored_pin.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _page() => MaterialApp(
      locale: const Locale('es'),
      localizationsDelegates: const [
        S.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('es'), Locale('en')],
      home: SetPickupLocationScreen(
        pickup: PlaceDetails(
            address: '1761 E Hallandale Beach Blvd', lat: 25.98705, lng: -80.130126),
        pickupLabel: '1761 E Hallandale Beach Blvd',
        dropoff: PlaceDetails(address: 'Gulfstream Park', lat: 25.9786, lng: -80.1396),
        dropoffLabel: 'Gulfstream Park',
        tierName: 'Comfort',
        priceText: r'$22.40',
        paymentLabel: 'Visa •••• 4242',
        isApplePay: false,
        onConfirm: (_, __) async => false,
      ),
    );

void main() {
  testWidgets('the pin arrives lifted and lands with its tip on the focal point',
      (t) async {
    // Wide enough for the sheet in the test font (it is laid out for
    // phones with real fonts).
    t.view.physicalSize = const Size(900 * 3, 1600 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(_page());
    await t.pump(const Duration(milliseconds: 100));

    AnchoredPin pin() => t.widget<AnchoredPin>(find.byType(AnchoredPin));
    expect(pin().lift, AnchoredPin.liftPx, reason: 'in the air until its spot is known');
    expect(pin().anchor, 0, reason: 'a round tip while it floats');

    // No map in a test: the fallback lands it where it is.
    await t.pump(const Duration(milliseconds: 1800));
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(pin().lift, 0);
    expect(pin().anchor, 1, reason: 'stuck into the map: the two chevrons');

    // The tip is the camera's focal point: centre x, 0.33 of the height.
    final tip = t.getTopLeft(find.byType(AnchoredPin)) + AnchoredPin.tip;
    expect(tip.dx, closeTo(450, 0.01));
    expect(tip.dy, closeTo(1600 * 0.33, 0.01));

    // Plain pin: nothing told it this is a door or a street point.
    expect(find.byKey(const ValueKey('pin')), findsOneWidget);
    expect(find.text('Recomendado'), findsNothing);

    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 2));
  });

  test('the rules: roof → door, door ≤ 25 m, street point → Recomendado, '
      'else the plain pin', () {
    final src = File('lib/screens/set_pickup_location_screen.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(src, contains('final roof = PlaceDoor.buildingAt(footprints, c);'));
    expect(src, contains('PlaceDoor.doorOf(ring: roof, near: c, roads: roads)'));
    expect(src, contains('_meters(center, placeDoor) <= _snapMeters'));
    expect(src, contains('kind = _PinKind.recommended;'));
    expect(src, isNot(contains('_setDroppedCircle')),
        reason: 'a free drop no longer leaves a circle that says Recomendado');
    // The name only while the pin is at the picked business's building or
    // door; another building takes the name the map writes on it.
    expect(src, contains('_pinName = nameAtPin('));
    final shared = File('lib/map/map_features.dart').readAsStringSync();
    expect(shared, contains('for (final poi in feats.pois)'));
  });
}
