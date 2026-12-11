import 'dart:io';

import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/screens/ride_booking_confirmed_screen.dart';
import 'package:cruise_app/utils/trip_notes.dart';
import 'package:cruise_app/widgets/map/anchored_pin.dart';
import 'package:cruise_app/widgets/reservation_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

// A reservation's page, alive (owner 2026-12-11, "si me gusta", drawing
// https://claude.ai/artifact/V4tCR3LP9QgMZht1fg39p2, then lighter): the map
// like choosing the car (pin B on its chevrons falling in, the thin gold →
// white line running), a countdown, the driver who took it, the note for the
// driver and a bar that drains until cancelling stops being free.

Map<String, dynamic> trip({
  required DateTime at,
  bool driver = false,
  String? notes,
  DateTime? created,
}) =>
    {
      'id': 990002,
      'status': driver ? 'scheduled_accepted' : 'scheduled',
      'scheduled_at': at.toUtc().toIso8601String(),
      if (created != null) 'created_at': created.toUtc().toIso8601String(),
      'pickup_address': '1761 E Hallandale Beach Blvd, Hallandale Beach, FL',
      'dropoff_address': '901 S Federal Hwy, Hallandale Beach, FL',
      'vehicle_type': 'Comfort',
      'fare': 22.40,
      'notes': notes,
      'driver_id': driver ? 3 : null,
      if (driver) ...{
        'driver_name': 'Jhon Martinez',
        'driver_rating': 4.9,
        'vehicle_make': 'Toyota',
        'vehicle_model': 'Camry',
        'vehicle_color': 'Gray',
        'vehicle_plate': 'QXR4821',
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

void main() {
  final es = S(const Locale('es'));
  final en = S(const Locale('en'));

  test('the countdown: days, hours, minutes — never "0 min"', () {
    expect(es.resvCountdown(const Duration(hours: 14, minutes: 20)),
        '14 h 20 min');
    expect(es.resvCountdown(const Duration(hours: 14, minutes: 19, seconds: 1)),
        '14 h 20 min');
    expect(es.resvCountdown(const Duration(minutes: 58)), '58 min');
    expect(es.resvCountdown(const Duration(seconds: 5)), '1 min');
    expect(es.resvCountdown(const Duration(hours: 3)), '3 h');
    expect(es.resvCountdown(const Duration(days: 2, hours: 4, minutes: 9)),
        '2 d 4 h');
    expect(en.resvCountdown(const Duration(days: 1)), '1 d');
  });

  test('Spanish says "la 1:13", "las 2:13"', () {
    expect(es.cancelFreeUntil('1:13 PM'), 'Cancela gratis hasta la 1:13 PM');
    expect(es.cancelFreeUntil('2:13 PM'), 'Cancela gratis hasta las 2:13 PM');
    expect(es.cancelFreeUntil('11:05 AM'), 'Cancela gratis hasta las 11:05 AM');
  });

  test("the rider's own note: no stop, flight, wait stamp or web line", () {
    expect(
        riderOwnNote('Stop: 12 Main St\nFlight: DL123\nEstoy en la puerta\n'
            'Wait started: 10:02'),
        'Estoy en la puerta');
    expect(riderOwnNote('Web booking — Ana'), '');
    expect(riderOwnNote(null), '');
  });

  testWidgets('no driver yet: countdown, searching, note, the bar',
      (t) async {
    final at = DateTime.now().add(const Duration(hours: 14, minutes: 20));
    await pumpPage(t, 'es', trip(at: at, notes: 'Flight: DL123'));
    expect(find.text('Faltan'), findsOneWidget);
    expect(find.byKey(const ValueKey('reservation-countdown')), findsOneWidget);
    // No steps: the page only lives until the driver heads out — then the
    // live trip opens by itself (owner 2026-12-11).
    for (final step in ['Reservada', 'En camino', 'Recogida']) {
      expect(find.text(step), findsNothing, reason: step);
    }
    expect(find.text('Buscando conductor'), findsOneWidget);
    expect(find.text('Te avisamos cuando alguien la tome'), findsOneWidget);
    // The flight is the booking's line, not a note the rider wrote.
    expect(find.text('Agregar nota para el conductor'), findsOneWidget);
    expect(find.textContaining('Cancela gratis hasta'), findsOneWidget);
    expect(find.byKey(const ValueKey('reservation-free-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('reservation-cancel')), findsOneWidget);
    expect(find.byKey(const ValueKey('reservation-policy')), findsOneWidget);
    expect(find.byKey(const ValueKey('reservation-back')), findsOneWidget);
    await leave(t);
  });

  testWidgets('a driver took it: photo, name, car + plate, when',
      (t) async {
    final at = DateTime.now().add(const Duration(hours: 14, minutes: 20));
    await pumpPage(t, 'es',
        trip(at: at, driver: true, notes: 'Estoy en la puerta principal'));
    expect(find.text('Buscando conductor'), findsNothing);
    expect(find.text('Jhon M.'), findsOneWidget);
    expect(find.text('Toyota Camry gris'), findsOneWidget);
    expect(find.text('QXR4821'), findsOneWidget);
    // A Florida driver's plate is drawn as a Florida plate (owner 2026-12-11).
    expect(find.text('FLORIDA'), findsOneWidget);
    // No "Sale a buscarte…" line (owner 2026-12-11, "quítalo").
    expect(find.textContaining('Sale a buscarte'), findsNothing);
    // The ✓ and the steps say it — no "Confirmado" word (owner: less).
    expect(find.text('Confirmado'), findsNothing);
    expect(find.text('Estoy en la puerta principal'), findsOneWidget);
    await leave(t);
  });

  testWidgets('in English', (t) async {
    final at = DateTime.now().add(const Duration(minutes: 50));
    await pumpPage(t, 'en', trip(at: at, driver: true));
    expect(find.text('Starts in'), findsOneWidget);
    expect(find.text('Gray Toyota Camry'), findsOneWidget);
    expect(find.text('Add note for driver'), findsOneWidget);
    expect(find.textContaining('Heads your way'), findsNothing);
    await leave(t);
  });

  testWidgets('pin B stands on its chevrons, its point at ChevronPin.tip',
      (t) async {
    await t.pumpWidget(const Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: ChevronPin(pin: SizedBox(width: 52, height: 48)),
      ),
    ));
    final box = t.getSize(find.byType(ChevronPin));
    expect(box, const Size(ChevronPin.width, ChevronPin.height));
    // The pin's bottom (its tip) stands 3 pt above the point.
    expect(ChevronPin.tip.dy - ChevronPin.pinBox, ChevronPin.gap);
    expect(ChevronPin.tip.dx, ChevronPin.width / 2);
  });

  test('the map is the ride-selection page\'s, drawn by this page', () {
    final src = File('lib/screens/ride_booking_confirmed_screen.dart')
        .readAsStringSync();
    // The thin gold → white style line, not the thick gold annotation.
    expect(src, contains('GradientRouteLine('));
    expect(src, isNot(contains('createPolylineAnnotationManager')));
    // Pin B as Flutter widgets placed with the map's own projection,
    // on the camera this page set.
    expect(src, contains('ChevronPin('));
    expect(src, contains('FlatMapProjection.fitFlat('));
    expect(src, contains('FlatMapProjection.screenOffsetFlat('));
    expect(src, isNot(contains('radius: 44')));
    expect(src, isNot(contains('CircularPinIcon.home')));
    // The order: pickup falls, the line runs, the drop-off falls.
    final intro = src.substring(src.indexOf('Future<void> _playIntro()'));
    final a = intro.indexOf('_dropPin(_pickupMotion');
    final b = intro.indexOf('_lineCtrl');
    final c = intro.indexOf('_dropPin(_dropoffMotion');
    expect(a, greaterThan(-1));
    expect(b, greaterThan(a));
    expect(c, greaterThan(b));
    // The note is saved for the driver through the server.
    expect(src, contains('PickupNoteSheet(initial: current)'));
    expect(src, contains('ApiService.setRiderNote(id, note)'));
  });
}
