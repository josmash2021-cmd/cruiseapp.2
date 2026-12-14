import 'dart:io';

import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/l10n/vip_reservation_strings.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:cruise_app/screens/ride_booking_confirmed_screen.dart';
import 'package:cruise_app/widgets/license_plate.dart';
import 'package:cruise_app/widgets/map/anchored_pin.dart';
import 'package:cruise_app/widgets/reservation_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

// A VIP reservation's page in the VIP style (owner 2026-12-13, drawings v5
// https://claude.ai/artifact/SdPLv81TfmbVCEJErzngzC and v6
// https://claude.ai/artifact/BZhBjKyExyxkEc8ZTZZWM9): the page of any
// reservation (#108) — countdown, who is coming, note, free cancel, Cancelar
// reserva, Ver política — with "RESERVA VIP", the side SUV in a gold card,
// "Reservada" / "Chofer asignado", the car as "Negra · 2024" and the state's
// plate. Never "detalles dorados" (owner: no car has gold trim). Every other
// category keeps today's page.

Map<String, dynamic> trip({
  required DateTime at,
  String vehicleType = 'VIP',
  bool driver = false,
}) =>
    {
      'id': 990031,
      'status': driver ? 'scheduled_accepted' : 'scheduled',
      'scheduled_at': at.toUtc().toIso8601String(),
      'pickup_address': 'Brickell City Centre, 701 S Miami Ave, Miami, FL',
      'dropoff_address': 'Lincoln Road, 700 Lincoln Rd, Miami Beach, FL',
      'pickup_lat': 25.7670,
      'pickup_lng': -80.1932,
      'dropoff_lat': 25.7907,
      'dropoff_lng': -80.1340,
      'vehicle_type': vehicleType,
      'fare': 134.05,
      'notes': null,
      'driver_id': driver ? 77 : null,
      if (driver) ...{
        'driver_name': 'Carlos Mendoza',
        'driver_rating': 4.9,
        'vehicle_make': 'Chevrolet',
        'vehicle_model': 'Suburban',
        'vehicle_color': 'Black',
        'vehicle_year': '2024',
        'vehicle_plate': 'PTFJ39',
        'vehicle_plate_state': 'FL',
      },
    };

Future<void> pumpPage(WidgetTester t, String lang, Map<String, dynamic> m) async {
  // Wide: the test font draws every letter as a full block.
  t.view.physicalSize = const Size(900 * 3, 1600 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    locale: Locale(lang),
    localizationsDelegates: const [
      S.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: const [Locale('es'), Locale('en')],
    home: RideBookingConfirmedScreen.reservation(Reservation.fromTrip(m)!),
  ));
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> leave(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 1));
}

/// The x scale of a Transform.scale over the first pin, or null without
/// one. The page's map is a stand-in here; its pins are the page's own.
Future<double?> pinScale(WidgetTester t, DateTime at, String type) async {
  RideBookingConfirmedScreen.debugMapStandIn =
      (LatLng c, double z) => const ColoredBox(color: Colors.black);
  try {
    await pumpPage(t, 'es', trip(at: at, vehicleType: type));
    // The pins are rendered by the engine, off the frame clock: let it run
    // between frames (image, then PNG, then the pin falls).
    for (var i = 0; i < 12; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 60)));
      await t.pump(const Duration(milliseconds: 50));
    }
    final pin = find.byType(ChevronPin);
    expect(pin, findsWidgets, reason: type);
    final scaled = find.ancestor(
        of: pin.first,
        matching: find.byWidgetPredicate((w) =>
            w is Transform && (w.transform.storage[0] - 1).abs() > 0.01));
    final out = scaled.evaluate().isEmpty
        ? null
        : t.widget<Transform>(scaled.first).transform.storage[0];
    await leave(t);
    return out;
  } finally {
    RideBookingConfirmedScreen.debugMapStandIn = null;
  }
}

/// Nothing on screen says the car has gold details.
void expectNoGoldTrimWords(WidgetTester t) {
  for (final w in t.widgetList<Text>(find.byType(Text))) {
    final text = (w.data ?? w.textSpan?.toPlainText() ?? '').toLowerCase();
    expect(text.contains('dorados'), isFalse, reason: text);
    expect(text.contains('gold trim'), isFalse, reason: text);
    expect(text.contains('gold details'), isFalse, reason: text);
  }
}

/// The side SUV, not the top view.
void expectSideCar(WidgetTester t) {
  final car = t.widget<Image>(find.byKey(const ValueKey('vip-side-car')));
  expect(car.image, isA<AssetImage>());
  expect((car.image as AssetImage).assetName, 'assets/images/cruisert1.png');
  expect(kVipReservationSideCar, 'assets/images/cruisert1.png');
}

void main() {
  final es = S(const Locale('es'));
  final en = S(const Locale('en'));
  final at = DateTime.now().add(const Duration(hours: 14, minutes: 21));

  // FIRST in the file, both in one test: the map surface coordinator is a
  // singleton whose queue lives on the clock of the first test that used
  // it — a later test's page would wait on it forever.
  testWidgets('the pins: VIP smaller about their point, others full size',
      (t) async {
    expect(await pinScale(t, at, 'VIP'), closeTo(0.62, 0.001));
    expect(await pinScale(t, at, 'Comfort'), isNull);
  });

  test('the car line is the real color and year — feminine in Spanish', () {
    expect(es.vipCarDetails(color: 'Black', year: '2024'), 'Negra · 2024');
    expect(es.vipCarDetails(color: 'negro', year: '2023'), 'Negra · 2023');
    expect(es.vipCarDetails(color: 'White', year: ''), 'Blanca');
    expect(es.vipCarDetails(color: '', year: '2022'), '2022');
    expect(es.vipCarDetails(color: '', year: ''), '');
    expect(en.vipCarDetails(color: 'negro', year: '2024'), 'Black · 2024');
    // An unknown word stays as the driver typed it.
    expect(es.vipCarDetails(color: 'midnight', year: '2024'),
        'Midnight · 2024');
    expect(es.vipWhen(DateTime(2026, 12, 19, 15, 42)), 'Sáb 19 dic · 3:42 PM');
    expect(en.vipWhen(DateTime(2026, 12, 19, 15, 42)), 'Sat, Dec 19 · 3:42 PM');
    expect(es.vipFreeWait(10), '10 min de espera gratis');
  });

  test('no "detalles dorados" in the page or its strings', () {
    for (final f in [
      'lib/screens/ride_booking_confirmed_screen.dart',
      'lib/l10n/vip_reservation_strings.dart',
    ]) {
      final src = File(f).readAsStringSync().toLowerCase();
      expect(src.contains('detalles dorados'), isFalse, reason: f);
      expect(src.contains('gold trim'), isFalse, reason: f);
    }
  });

  testWidgets('VIP, waiting: Reservada, Buscando conductor, no plate',
      (t) async {
    await pumpPage(t, 'es', trip(at: at));
    expect(find.text('RESERVA VIP'), findsOneWidget);
    expect(find.text('Reservada'), findsOneWidget);
    expect(find.text('Chofer asignado'), findsNothing);
    expect(find.text('TU CHOFER VIP'), findsOneWidget);
    expect(find.text('Buscando conductor'), findsOneWidget);
    expect(find.text('Te avisamos en cuanto un chofer VIP tome tu reserva.'),
        findsOneWidget);
    expect(find.text('Chevy Suburban o Cadillac Escalade'), findsOneWidget);
    expectSideCar(t);
    expect(find.byType(LicensePlate), findsNothing);
    expect(find.text('10 min de espera gratis'), findsOneWidget);
    expect(find.text(r'$134.05'), findsOneWidget);
    expect(find.text('Cancelas gratis mientras no tengas chofer'),
        findsOneWidget);
    // No driver: free whatever the clock says, so no draining bar.
    expect(find.byKey(const ValueKey('reservation-free-bar')), findsNothing);
    // #108 stays: countdown, legs, note, cancel, policy, back.
    expect(find.textContaining('Faltan '), findsOneWidget);
    expect(find.byKey(const ValueKey('reservation-countdown')), findsOneWidget);
    expect(find.text('Brickell City Centre'), findsOneWidget);
    expect(find.text('Lincoln Road'), findsOneWidget);
    expect(find.text('Agregar nota para el conductor'), findsOneWidget);
    expect(find.byKey(const ValueKey('reservation-cancel')), findsOneWidget);
    expect(find.byKey(const ValueKey('reservation-policy')), findsOneWidget);
    expect(find.byKey(const ValueKey('reservation-back')), findsOneWidget);
    // Not the page of the other categories.
    expect(find.text('Te avisamos cuando alguien la tome'), findsNothing);
    expectNoGoldTrimWords(t);
    await leave(t);
  });

  testWidgets('VIP, with a chauffeur: Chofer asignado, car, year, plate',
      (t) async {
    await pumpPage(t, 'es', trip(at: at, driver: true));
    expect(find.text('Chofer asignado'), findsOneWidget);
    expect(find.text('Reservada'), findsNothing);
    expect(find.text('Buscando conductor'), findsNothing);
    expect(find.text('Carlos M.'), findsOneWidget);
    expect(find.text('4.9'), findsOneWidget);
    expect(find.text('Chevrolet Suburban'), findsOneWidget);
    expect(find.text('Negra · 2024'), findsOneWidget);
    expectSideCar(t);
    final plate = t.widget<LicensePlate>(find.byType(LicensePlate));
    expect(plate.plate, 'PTFJ39');
    expect(plate.state, 'FL');
    expect(find.text('FLORIDA'), findsOneWidget);
    expect(find.textContaining('Cancela gratis hasta'), findsOneWidget);
    expect(find.byKey(const ValueKey('reservation-free-bar')), findsOneWidget);
    expectNoGoldTrimWords(t);
    await leave(t);
  });

  testWidgets('the legacy "Black" name is VIP too', (t) async {
    await pumpPage(t, 'es', trip(at: at, vehicleType: 'Black'));
    expect(find.text('RESERVA VIP'), findsOneWidget);
    expectSideCar(t);
    await leave(t);
  });

  testWidgets('in English', (t) async {
    await pumpPage(t, 'en', trip(at: at, driver: true));
    expect(find.text('VIP RESERVATION'), findsOneWidget);
    expect(find.text('Chauffeur assigned'), findsOneWidget);
    expect(find.text('Black · 2024'), findsOneWidget);
    expect(find.text('10 min free wait'), findsOneWidget);
    expect(find.textContaining('Starts in '), findsOneWidget);
    await leave(t);
  });

  testWidgets('any other category keeps today\'s page', (t) async {
    await pumpPage(t, 'es', trip(at: at, vehicleType: 'Premium'));
    expect(find.text('RESERVA VIP'), findsNothing);
    expect(find.text('Reservada'), findsNothing);
    expect(find.byKey(const ValueKey('vip-side-car')), findsNothing);
    expect(find.textContaining('espera gratis'), findsNothing);
    expect(find.text('Buscando conductor'), findsOneWidget);
    expect(find.text('Te avisamos cuando alguien la tome'), findsOneWidget);
    expect(find.text('Faltan'), findsOneWidget);
    expect(find.textContaining('Cancela gratis hasta'), findsOneWidget);
    expect(find.byKey(const ValueKey('reservation-free-bar')), findsOneWidget);
    await leave(t);
  });

}
