// Owner 2026-12-26 (drawing res.html), "hay que modernizar lo de las
// reservas, cómo las ve el driver y cuando le abre el viaje en su app y si
// está lejos o cuándo debe conectarse": the five screens around a
// reservation the driver holds, from the real widgets.
//
//   1. the card of "Mis reservas", its four steps on one rail;
//   2. offline and his time is near: "Conéctate para conservar tu reserva";
//   3. online, waiting: "Te avisamos para salir a las…";
//   4. the offer to leave: "Es hora de salir";
//   5. the same offer when he would be late: "Estás lejos: sal ahora".
//
// Every time comes from ReservationGuide (the server's answer) and each
// screen redraws ITSELF when that answer changes — "sin necesidad de que
// cierre y abra nuevamente la app".
import 'dart:io';
import 'dart:typed_data';

import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/l10n/reservation_strings.dart';
import 'package:cruise_app/screens/driver/reservation_live_cards.dart';
import 'package:cruise_app/screens/driver/reservation_live_model.dart';
import 'package:cruise_app/services/reservation_guide.dart';
import 'package:cruise_app/widgets/airline_logo.dart';
import 'package:cruise_app/widgets/offer_countdown_ring.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

/// "10:30 AM" is drawn with a no-break space before AM/PM.
String nb(String t) =>
    t.replaceAll(' AM', '\u00A0AM').replaceAll(' PM', '\u00A0PM');

final _pickupAt = DateTime(2026, 12, 26, 11, 0);

Map<String, dynamic> _resv({
  DateTime? at,
  String status = 'scheduled_accepted',
  String pickup = '1601 Collins Ave, Miami Beach, FL 33139',
  String dropoff = 'Port Everglades · Terminal 21',
  String rider = 'Frances Smith',
}) =>
    {
      'id': 7,
      'status': status,
      'scheduled_at': (at ?? _pickupAt).toUtc().toIso8601String(),
      'fare': 46.20,
      'vehicle_type': 'standard',
      'pickup_address': pickup,
      'dropoff_address': dropoff,
      'rider_name': rider,
      'rider_rating': 4.9,
      'rider_photo_url': '',
    };

Map<String, dynamic> _offer({
  String pickup = '1601 Collins Ave, Miami Beach, FL 33139',
  String dropoff = 'Port Everglades · Terminal 21',
}) =>
    {
      ..._resv(pickup: pickup, dropoff: dropoff),
      'offer_id': 91,
      'trip_id': 7,
      'reservation_confirm': true,
      'reservation_pickup_at': _pickupAt.toUtc().toIso8601String(),
    };

void _guide({
  DateTime? at,
  int lead = 30,
  int? leave,
  int? drive,
  bool far = false,
  DateTime? taken,
}) {
  ReservationGuide.apply({
    'reservations': [
      {
        'trip_id': 7,
        'scheduled_at': (at ?? _pickupAt).toUtc().toIso8601String(),
        'go_online_lead_min': lead,
        'leave_lead_min': leave,
        'drive_min': drive,
        'arrive_early_min': 10,
        'far': far,
        'offer_earliest_min': 90,
        'offer_latest_min': 15,
        'taken_at': taken?.toUtc().toIso8601String(),
      }
    ],
  });
}

Future<void> _pump(
  WidgetTester tester,
  Widget child, {
  String lang = 'es',
  Size size = const Size(390, 844),
  bool sheet = true,
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    locale: Locale(lang),
    localizationsDelegates: const [
      S.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: const [Locale('es'), Locale('en')],
    theme: ThemeData(brightness: Brightness.dark),
    home: Scaffold(
      backgroundColor: const Color(0xFF14141A),
      body: sheet
          ? Stack(children: [
              Positioned(left: 0, right: 0, bottom: 0, child: child),
            ])
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20), child: child),
    ),
  ));
  await tester.pump(const Duration(milliseconds: 600));
}

void _at(DateTime now) => reservationNow = () => now;

int _ringSeconds(WidgetTester tester) => int.parse(tester
    .widget<Text>(find.descendant(
        of: find.byType(OfferCountdownRing), matching: find.byType(Text)))
    .data!);

void main() {
  setUp(() {
    ReservationGuide.reset();
    AirlineLogo.providerFor = (url) => MemoryImage(Uint8List.fromList(
        File('backend/static/airlines/${url.split('/').last}')
            .readAsBytesSync()));
  });
  tearDown(() {
    ReservationGuide.reset();
    reservationNow = DateTime.now;
    AirlineLogo.providerFor = (url) => NetworkImage(url);
  });

  // ── 1 ──────────────────────────────────────────────────────────────────
  group('1 · the card of "Mis reservas"', () {
    final tomorrow = DateTime(2026, 12, 27, 11, 0);

    testWidgets('when, how long is left, who rides, the pay and four steps',
        (tester) async {
      _at(DateTime(2026, 12, 26, 21, 48));
      _guide(at: tomorrow, taken: DateTime(2026, 12, 26, 16, 4));
      var details = 0;
      await _pump(
          tester,
          MyReservationCard(
              trip: _resv(at: tomorrow),
              onDetails: () => details++,
              onNavigate: () {}),
          sheet: false);

      expect(find.text('RESERVADO'), findsOneWidget);
      expect(find.text('Faltan 13 h 12 min'), findsOneWidget);
      expect(find.text(nb('Mañana · 11:00 AM')), findsOneWidget);
      expect(find.text('1601 Collins Ave'), findsNWidgets(2),
          reason: 'the rail and the pickup step');
      expect(find.text('Port Everglades · Terminal 21'), findsOneWidget);
      expect(find.text('Frances S.'), findsOneWidget);
      expect(find.text('4.9'), findsOneWidget);
      expect(find.text('Standard'), findsOneWidget);
      expect(find.text('\$46.20'), findsOneWidget);
      // The four steps.
      expect(find.text('Reservada'), findsOneWidget);
      expect(find.text(nb('La tomaste hoy a las 4:04 PM')), findsOneWidget);
      expect(find.text(nb('Conéctate antes de las 10:30 AM')), findsOneWidget);
      expect(
          find.text('Si no estás en línea a esa hora, la reserva pasa a otro '
              'conductor'),
          findsOneWidget);
      expect(find.text('10:30'), findsOneWidget);
      expect(find.text('Te avisamos cuando te toque salir'), findsOneWidget);
      expect(
          find.text('Entre las 9:30 y las 10:45, según qué tan lejos estés'),
          findsOneWidget);
      expect(find.text('Recogida'), findsOneWidget);
      expect(find.text('11:00'), findsOneWidget);
      // More than 3 h out the server has not measured his drive: no "~".
      expect(find.textContaining('~'), findsNothing);

      // One button; no dead "Avisarme antes" (no way to schedule it on
      // Android without a native change).
      expect(find.text('Avisarme antes'), findsNothing);
      await tester.tap(find.text('Ver detalles'));
      expect(details, 1);
    });

    testWidgets('the rail touches every dot: one line from dot to dot',
        (tester) async {
      _at(DateTime(2026, 12, 26, 21, 48));
      await _pump(
          tester,
          MyReservationCard(
              trip: _resv(at: tomorrow), onDetails: () {}, onNavigate: () {}),
          sheet: false);
      for (var i = 0; i < 3; i++) {
        final dot = tester.getRect(find.byKey(ValueKey('res-step-dot-$i')));
        final next =
            tester.getRect(find.byKey(ValueKey('res-step-dot-${i + 1}')));
        final line = tester.getRect(find.byKey(ValueKey('res-step-line-$i')));
        expect(line.top, closeTo(dot.bottom, 0.01),
            reason: 'step $i: no gap under the dot');
        expect(line.bottom, closeTo(next.top, 0.01),
            reason: 'step $i: reaches the next dot');
        expect(line.center.dx, closeTo(dot.center.dx, 0.01));
        expect(line.width, 2);
      }
      // Done steps are gold: the line under "Reservada".
      final first = tester.widget<Container>(
          find.byKey(const ValueKey('res-step-line-0')));
      expect(first.color, kResGold);
      final second = tester.widget<Container>(
          find.byKey(const ValueKey('res-step-line-1')));
      expect(second.color, isNot(kResGold));
    });

    testWidgets('the times follow the server WITHOUT the page rebuilding it',
        (tester) async {
      _at(DateTime(2026, 12, 26, 9, 0));
      _guide(leave: 27, drive: 17);
      await _pump(
          tester,
          MyReservationCard(
              trip: _resv(), onDetails: () {}, onNavigate: () {}),
          sheet: false);
      expect(find.text(nb('Conéctate antes de las 10:30 AM')), findsOneWidget);
      expect(find.text('~10:33'), findsOneWidget);
      expect(find.text('Faltan 2 h'), findsOneWidget);

      // He drove away: the next answer moves the times. Nothing pumps a
      // new widget — the card listens.
      _guide(lead: 52, leave: 52, drive: 42, far: true);
      await tester.pump();
      expect(find.text(nb('Conéctate antes de las 10:08 AM')), findsOneWidget);
      expect(find.text('10:08'), findsOneWidget);
      expect(find.text('~10:08'), findsOneWidget);
      expect(find.text(nb('Conéctate antes de las 10:30 AM')), findsNothing);

      // And the clock: the countdown moves by itself.
      _at(DateTime(2026, 12, 26, 9, 55));
      await tester.pump(const Duration(seconds: 21));
      expect(find.text('Faltan 1 h 5 min'), findsOneWidget);
    });

    testWidgets('past his time the step is done and the next one is his',
        (tester) async {
      _at(DateTime(2026, 12, 26, 10, 40));
      await _pump(
          tester,
          MyReservationCard(
              trip: _resv(), onDetails: () {}, onNavigate: () {}),
          sheet: false);
      expect(find.text('Faltan 20 min'), findsOneWidget);
      expect(find.text(nb('Hoy · 11:00 AM')), findsOneWidget);
      // Two done steps (their lines gold), "3" is the one he is on.
      for (final i in [0, 1]) {
        expect(
            tester
                .widget<Container>(find.byKey(ValueKey('res-step-line-$i')))
                .color,
            kResGold);
      }
      expect(find.text('3'), findsOneWidget);
      expect(find.text('2'), findsNothing);
    });

    testWidgets('a ride already on its way says so and navigates',
        (tester) async {
      _at(DateTime(2026, 12, 26, 10, 40));
      var nav = 0;
      await _pump(
          tester,
          MyReservationCard(
              trip: _resv(status: 'driver_en_route'),
              onDetails: () {},
              onNavigate: () => nav++),
          sheet: false);
      expect(find.text('EN CAMINO'), findsOneWidget);
      expect(find.text('RESERVADO'), findsNothing);
      expect(find.text('Confirmada: ve a la recogida'), findsOneWidget);
      await tester.tap(find.text('Navegar a la recogida'));
      expect(nav, 1);
    });

    testWidgets('an airport ride: ONE pill with the plane, the airline mark',
        (tester) async {
      _at(DateTime(2026, 12, 26, 9, 0));
      await _pump(
          tester,
          MyReservationCard(
              trip: {
                ..._resv(pickup: 'MIA · Miami Intl — Iberia'),
                'airport_code': 'MIA',
              },
              onDetails: () {},
              onNavigate: () {}),
          sheet: false);
      expect(find.text('RESERVADO'), findsOneWidget);
      expect(find.byIcon(Icons.flight_takeoff_rounded), findsOneWidget);
      expect(find.text('AEROPUERTO'), findsNothing,
          reason: 'never a second badge');
      expect(find.byType(AirlineLogo), findsOneWidget);
    });
  });

  // ── 2 ──────────────────────────────────────────────────────────────────
  group('2 · offline, his time is near', () {
    testWidgets('the minutes left, the reservation, connect and release',
        (tester) async {
      _at(DateTime(2026, 12, 26, 10, 16));
      var connect = 0, release = 0, open = 0;
      await _pump(
          tester,
          ReservationConnectSheet(
            reservation: _resv(),
            onConnect: () => connect++,
            onRelease: () => release++,
            onOpenReservation: () => open++,
            bottomInset: 34,
          ));
      expect(find.text('Conéctate para conservar tu reserva'), findsOneWidget);
      expect(find.text(nb('Tienes hasta las 10:30 AM · te quedan 14 min')),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('res-connect-ring')),
              matching: find.text('14')),
          findsOneWidget);
      expect(find.text('RESERVADO'), findsOneWidget);
      expect(find.text(nb('Hoy · 11:00 AM')), findsOneWidget);

      await tester.tap(find.byKey(ReservationConnectSheet.connectKey));
      await tester.tap(find.byKey(ReservationConnectSheet.releaseKey));
      await tester.tap(find.byKey(const ValueKey('res-sheet-card')));
      expect([connect, release, open], [1, 1, 1]);
      expect(find.text('Conectarme ahora'), findsOneWidget);
      expect(find.text('No podré hacerla · soltar reserva'), findsOneWidget);
    });

    testWidgets('the time is the server\'s and moves by itself',
        (tester) async {
      _at(DateTime(2026, 12, 26, 10, 16));
      await _pump(
          tester,
          ReservationConnectSheet(
              reservation: _resv(), onConnect: () {}, onRelease: () {}));
      // He is far: he has to be online earlier.
      _guide(lead: 40, leave: 40, drive: 30, far: true);
      await tester.pump();
      expect(find.text(nb('Tienes hasta las 10:20 AM · te quedan 4 min')),
          findsOneWidget);
      // The clock: one minute left, then past it (and still his).
      _at(DateTime(2026, 12, 26, 10, 19));
      await tester.pump(const Duration(seconds: 11));
      expect(find.text(nb('Tienes hasta las 10:20 AM · te queda 1 min')),
          findsOneWidget);
      _at(DateTime(2026, 12, 26, 10, 22));
      await tester.pump(const Duration(seconds: 11));
      expect(find.text(nb('Tu hora era las 10:20 AM · conéctate ya')),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('res-connect-ring')),
              matching: find.text('0')),
          findsOneWidget);
    });

    testWidgets('connecting: the button shows it and takes no second tap',
        (tester) async {
      _at(DateTime(2026, 12, 26, 10, 16));
      var connect = 0;
      await _pump(
          tester,
          ReservationConnectSheet(
              reservation: _resv(),
              onConnect: () => connect++,
              onRelease: () {},
              connecting: true));
      expect(find.text('Conectarme ahora'), findsNothing);
      await tester.tap(find.byKey(ReservationConnectSheet.connectKey));
      expect(connect, 0);
    });
  });

  // ── 3 ──────────────────────────────────────────────────────────────────
  group('3 · online, waiting for the offer to leave', () {
    testWidgets('when he is told to leave, how far he is, the three numbers',
        (tester) async {
      _at(DateTime(2026, 12, 26, 10, 11));
      _guide(leave: 27, drive: 17);
      var leave = 0, route = 0;
      await _pump(
          tester,
          ReservationWaitingSheet(
            reservation: _resv(),
            onLeaveNow: () => leave++,
            onSeeRoute: () => route++,
            bottomInset: 34,
          ));
      expect(find.text(nb('TU RESERVA · 11:00 AM')), findsOneWidget);
      expect(find.text('En línea'), findsOneWidget);
      expect(find.text(nb('Te avisamos para salir a las 10:33 AM')),
          findsOneWidget);
      expect(
          find.text('Estás a 17 min de la recogida. Si te alejas, te avisamos '
              'antes.'),
          findsOneWidget);
      expect(find.text('17 min'), findsOneWidget);
      expect(find.text('Hasta la recogida'), findsOneWidget);
      expect(find.text('10:33'), findsOneWidget);
      expect(find.text('Hora de salir'), findsOneWidget);
      expect(find.text('22 min'), findsOneWidget);
      expect(find.text('Faltan para salir'), findsOneWidget);

      await tester.tap(find.byKey(ReservationWaitingSheet.leaveKey));
      await tester.tap(find.byKey(ReservationWaitingSheet.routeKey));
      expect([leave, route], [1, 1]);
      expect(find.text('Salir ya'), findsOneWidget);
      expect(find.text('Ver ruta'), findsOneWidget);
    });

    testWidgets('he moved away: the sheet tells him earlier, by itself',
        (tester) async {
      _at(DateTime(2026, 12, 26, 10, 0));
      _guide(leave: 27, drive: 17);
      await _pump(
          tester,
          ReservationWaitingSheet(
              reservation: _resv(), onLeaveNow: () {}, onSeeRoute: () {}));
      expect(find.text('33 min'), findsOneWidget, reason: '10:33 − 10:00');
      final before = tester
          .widget<FractionallySizedBox>(
              find.byKey(ReservationWaitingSheet.barKey))
          .widthFactor!;

      _guide(lead: 45, leave: 45, drive: 35, far: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text(nb('Te avisamos para salir a las 10:15 AM')),
          findsOneWidget);
      expect(find.text('35 min'), findsOneWidget);
      expect(find.text('10:15'), findsOneWidget);
      expect(find.text('15 min'), findsOneWidget);
      final after = tester
          .widget<FractionallySizedBox>(
              find.byKey(ReservationWaitingSheet.barKey))
          .widthFactor!;
      expect(after, greaterThan(before),
          reason: 'closer to the time to leave');
    });

    testWidgets('his drive not measured yet: the deadline, no invented number',
        (tester) async {
      _at(DateTime(2026, 12, 26, 10, 5));
      await _pump(
          tester,
          ReservationWaitingSheet(
              reservation: _resv(), onLeaveNow: () {}, onSeeRoute: () {}));
      expect(find.text(nb('Te avisamos para salir a las 10:30 AM')),
          findsOneWidget);
      expect(find.text('—'), findsOneWidget);
      expect(find.text('25 min'), findsOneWidget);
      expect(find.textContaining('Estás a'), findsNothing);
    });

    testWidgets('the time to leave has come: the offer is a moment away',
        (tester) async {
      _at(DateTime(2026, 12, 26, 10, 34));
      _guide(leave: 27, drive: 17);
      await _pump(
          tester,
          ReservationWaitingSheet(
              reservation: _resv(), onLeaveNow: () {}, onSeeRoute: () {}));
      expect(find.text('Ya es hora de salir'), findsOneWidget);
      expect(find.text('Tu oferta para salir llega en un momento.'),
          findsOneWidget);
      expect(find.text('Ya'), findsOneWidget);
    });

    testWidgets('the route up: the button hides it; loading or starting, busy',
        (tester) async {
      _at(DateTime(2026, 12, 26, 10, 11));
      await _pump(
          tester,
          ReservationWaitingSheet(
              reservation: _resv(),
              onLeaveNow: () {},
              onSeeRoute: () {},
              routeShown: true));
      expect(find.text('Ocultar ruta'), findsOneWidget);
      expect(find.text('Ver ruta'), findsNothing);
      var taps = 0;
      await _pump(
          tester,
          ReservationWaitingSheet(
              reservation: _resv(),
              onLeaveNow: () => taps++,
              onSeeRoute: () => taps++,
              routeLoading: true,
              starting: true));
      await tester.tap(find.byKey(ReservationWaitingSheet.leaveKey));
      await tester.tap(find.byKey(ReservationWaitingSheet.routeKey));
      expect(taps, 0);
    });
  });

  // ── 2 ↔ 3 ─────────────────────────────────────────────────────────────
  testWidgets('going online crosses "connect" into "waiting": a fade and an '
      'eased height, one sheet', (tester) async {
    _at(DateTime(2026, 12, 26, 10, 16));
    _guide(leave: 27, drive: 17);
    Widget live(ReservationLiveKind kind) => ReservationLiveSheet(
          kind: kind,
          reservation: _resv(),
          onConnect: () {},
          onRelease: () {},
          onLeaveNow: () {},
          onSeeRoute: () {},
          bottomInset: 34,
        );
    await _pump(tester, live(ReservationLiveKind.connect));
    final h0 = tester.getSize(find.byType(ReservationSheetShell)).height;
    expect(find.text('Conectarme ahora'), findsOneWidget);

    await tester.pumpWidget(MaterialApp(
      locale: const Locale('es'),
      localizationsDelegates: const [
        S.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('es'), Locale('en')],
      theme: ThemeData(brightness: Brightness.dark),
      home: Scaffold(
        backgroundColor: const Color(0xFF14141A),
        body: Stack(children: [
          Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: live(ReservationLiveKind.waiting)),
        ]),
      ),
    ));
    // Mid-way both faces are on screen, crossing over, and the sheet is
    // between its two heights: nothing jumped.
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('Conectarme ahora'), findsOneWidget);
    expect(find.text('Salir ya'), findsOneWidget);
    final mid = tester.getSize(find.byType(ReservationSheetShell)).height;
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Conectarme ahora'), findsNothing);
    expect(find.text('Salir ya'), findsOneWidget);
    final h1 = tester.getSize(find.byType(ReservationSheetShell)).height;
    expect(h1, isNot(h0));
    expect(mid, isNot(h0));
    expect(mid, isNot(h1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a swipe down or the grabber puts the sheet away',
      (tester) async {
    _at(DateTime(2026, 12, 26, 10, 16));
    var closed = 0;
    await _pump(
        tester,
        ReservationConnectSheet(
            reservation: _resv(),
            onConnect: () {},
            onRelease: () {},
            onClose: () => closed++));
    await tester.tap(find.byKey(ReservationSheetShell.grabKey));
    expect(closed, 1);
    await tester.fling(find.text('Conéctate para conservar tu reserva'),
        const Offset(0, 200), 900);
    await tester.pump(const Duration(milliseconds: 400));
    expect(closed, 2);
  });

  // ── 4 / 5 ─────────────────────────────────────────────────────────────
  group('4 · the offer to leave', () {
    testWidgets('it is his reservation, with the pickup, his drive and when '
        'he gets there', (tester) async {
      _at(DateTime(2026, 12, 26, 10, 33));
      _guide(leave: 27, drive: 17);
      var accept = 0, release = 0;
      await _pump(
          tester,
          ReservationConfirmSheet(
            offer: _offer(),
            onAccept: () => accept++,
            onRelease: () => release++,
            onExpired: () {},
            bottomInset: 34,
          ));
      expect(find.text('TU RESERVA'), findsOneWidget);
      expect(find.text('Es hora de salir'), findsOneWidget);
      expect(find.text(nb('Recogida a las 11:00 AM · estás a 17 min')),
          findsOneWidget);
      expect(find.text('17 min'), findsOneWidget);
      expect(find.text('10:50'), findsOneWidget, reason: 'now + his drive');
      expect(find.text('Llegas'), findsOneWidget);
      expect(find.text('\$46.20'), findsOneWidget);
      expect(find.text('+ propinas'), findsOneWidget);
      expect(find.byKey(ReservationConfirmSheet.farKey), findsNothing);

      await tester.tap(find.byKey(ReservationConfirmSheet.acceptKey));
      await tester.tap(find.byKey(ReservationConfirmSheet.releaseKey));
      expect([accept, release], [1, 1]);
      expect(find.text('Aceptar y salir'), findsOneWidget);
      expect(find.text('No puedo ir · soltar reserva'), findsOneWidget);
    });

    testWidgets('the ring is the offer\'s own 20 seconds, counted in it',
        (tester) async {
      _at(DateTime(2026, 12, 26, 10, 33));
      var expired = 0;
      await _pump(
          tester,
          ReservationConfirmSheet(
              offer: _offer(),
              onAccept: () {},
              onRelease: () {},
              onExpired: () => expired++));
      final ring = tester
          .widget<OfferCountdownRing>(find.byType(OfferCountdownRing));
      expect(ring.seconds, kOfferCountdownSeconds);
      await tester.pump(const Duration(seconds: 8));
      expect(_ringSeconds(tester), inInclusiveRange(10, 12));
      expect(expired, 0);
      await tester.pump(const Duration(seconds: 13));
      expect(expired, 1, reason: 'silence releases it, once');
    });

    testWidgets('without the server\'s measure it uses the card\'s estimate',
        (tester) async {
      _at(DateTime(2026, 12, 26, 10, 33));
      await _pump(
          tester,
          ReservationConfirmSheet(
              offer: _offer(),
              fallbackDriveMinutes: 12,
              onAccept: () {},
              onRelease: () {},
              onExpired: () {}));
      expect(find.text(nb('Recogida a las 11:00 AM · estás a 12 min')),
          findsOneWidget);
      expect(find.text('10:45'), findsOneWidget);
    });
  });

  group('5 · he would be late: "Estás lejos: sal ahora"', () {
    testWidgets('later than 10 minutes before the pickup', (tester) async {
      _at(DateTime(2026, 12, 26, 10, 20));
      _guide(lead: 52, leave: 52, drive: 42, far: true);
      var release = 0;
      await _pump(
          tester,
          ReservationConfirmSheet(
              offer: _offer(),
              onAccept: () {},
              onRelease: () => release++,
              onExpired: () {},
              bottomInset: 34));
      expect(find.byKey(ReservationConfirmSheet.farKey), findsOneWidget);
      expect(find.text('Estás lejos: sal ahora'), findsOneWidget);
      expect(
          find.text(nb('A 42 min de la recogida · llegarías a las 11:02 AM')),
          findsOneWidget);
      expect(find.text('42 min'), findsOneWidget);
      expect(find.text('11:02'), findsOneWidget);
      expect(find.text('11:00'), findsOneWidget);
      expect(find.text('Recogida'), findsOneWidget);
      expect(find.text('+ propinas'), findsNothing);
      expect(find.text('Es hora de salir'), findsNothing);
      // The ring turns the warm red with it.
      expect(
          tester
              .widget<OfferCountdownRing>(find.byType(OfferCountdownRing))
              .color,
          kResFar);
      await tester.tap(find.text('No llego · soltar reserva'));
      expect(release, 1);
    });

    testWidgets('it turns into it mid-offer WITHOUT restarting the countdown',
        (tester) async {
      _at(DateTime(2026, 12, 26, 10, 33));
      _guide(leave: 27, drive: 17);
      var expired = 0;
      await _pump(
          tester,
          ReservationConfirmSheet(
              offer: _offer(),
              onAccept: () {},
              onRelease: () {},
              onExpired: () => expired++));
      await tester.pump(const Duration(seconds: 8));
      expect(find.text('Es hora de salir'), findsOneWidget);

      // Traffic grew: the server now says 30 minutes.
      _guide(lead: 40, leave: 40, drive: 30, far: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Estás lejos: sal ahora'), findsOneWidget);
      expect(find.text('Es hora de salir'), findsNothing);
      expect(_ringSeconds(tester), lessThan(13),
          reason: 'the same clock went on');
      await tester.pump(const Duration(seconds: 13));
      expect(expired, 1);
    });

    testWidgets('an offer exactly on time is NOT "far" (the minute tick)',
        (tester) async {
      // Leave time 10:33; the offer lands at 10:34 with the drive rounded.
      _at(DateTime(2026, 12, 26, 10, 34, 40));
      _guide(leave: 27, drive: 17);
      await _pump(
          tester,
          ReservationConfirmSheet(
              offer: _offer(),
              onAccept: () {},
              onRelease: () {},
              onExpired: () {}));
      expect(find.text('Es hora de salir'), findsOneWidget);
      expect(find.byKey(ReservationConfirmSheet.farKey), findsNothing);
    });
  });

  // ── Small phones, long words, both languages ──────────────────────────
  group('nothing is cut or overflows', () {
    const longPickup =
        'Miami International Airport, Concourse D, Departures Level, Miami';
    const longDrop =
        'Port Everglades Cruise Terminal 21, 2021 Eller Drive, Fort Lauderdale';
    const longName = 'Maximiliano Fernández-Castellanos de la Torre';

    for (final lang in ['es', 'en']) {
      for (final size in [const Size(360, 800), const Size(390, 844)]) {
        final tag = '$lang ${size.width.round()}×${size.height.round()}';

        testWidgets('the card · $tag', (tester) async {
          _at(DateTime(2026, 12, 26, 9, 0));
          _guide(
              leave: 90,
              drive: 80,
              lead: 90,
              far: true,
              taken: DateTime(2026, 12, 20, 9, 5));
          await _pump(
              tester,
              MyReservationCard(
                  trip: _resv(
                      pickup: longPickup, dropoff: longDrop, rider: longName),
                  stops: 2,
                  onDetails: () {},
                  onNavigate: () {}),
              lang: lang,
              size: size,
              sheet: false);
          expect(tester.takeException(), isNull);
        });

        testWidgets('the sheets · $tag', (tester) async {
          final r =
              _resv(pickup: longPickup, dropoff: longDrop, rider: longName);
          final o = _offer(pickup: longPickup, dropoff: longDrop);
          _guide(lead: 85, leave: 85, drive: 75, far: true);
          final sheets = <Widget>[
            ReservationConnectSheet(
                reservation: r,
                onConnect: () {},
                onRelease: () {},
                bottomInset: 48),
            ReservationWaitingSheet(
                reservation: r,
                onLeaveNow: () {},
                onSeeRoute: () {},
                routeShown: true,
                bottomInset: 48),
            ReservationConfirmSheet(
                offer: o,
                onAccept: () {},
                onRelease: () {},
                onExpired: () {},
                bottomInset: 48),
          ];
          // 9:30: on time; 10:00: late (the warm red look).
          for (final now in [
            DateTime(2026, 12, 26, 9, 30),
            DateTime(2026, 12, 26, 10, 0),
          ]) {
            _at(now);
            for (final sheet in sheets) {
              await _pump(tester, sheet, lang: lang, size: size);
              expect(tester.takeException(), isNull,
                  reason: '${sheet.runtimeType} at $now');
              // It fits: a sheet is open or closed, with no inner scroll,
              // and the map still shows above it.
              final h =
                  tester.getSize(find.byType(ReservationSheetShell)).height;
              expect(h, lessThan(size.height - 300),
                  reason: '${sheet.runtimeType} leaves the map showing');
              expect(find.byType(Scrollable), findsNothing);
              await tester.pumpWidget(const SizedBox());
            }
          }
        });
      }
    }
  });

  testWidgets('English', (tester) async {
    _at(DateTime(2026, 12, 26, 10, 11));
    _guide(leave: 27, drive: 17, taken: DateTime(2026, 12, 25, 16, 4));
    await _pump(
        tester,
        ReservationWaitingSheet(
            reservation: _resv(), onLeaveNow: () {}, onSeeRoute: () {}),
        lang: 'en');
    expect(find.text(nb('YOUR RESERVATION · 11:00 AM')), findsOneWidget);
    expect(
        find.text(nb("We'll tell you to leave at 10:33 AM")), findsOneWidget);
    expect(find.text('Leave now'), findsOneWidget);
    expect(find.text('See route'), findsOneWidget);

    await _pump(
        tester,
        MyReservationCard(trip: _resv(), onDetails: () {}, onNavigate: () {}),
        lang: 'en',
        sheet: false);
    expect(find.text('RESERVED'), findsOneWidget);
    expect(find.text('In 49 min'), findsOneWidget);
    expect(find.text(nb('You took it yesterday at 4:04 PM')), findsOneWidget);
    expect(find.text(nb('Go online by 10:30 AM')), findsOneWidget);
    expect(find.text('Between 9:30 and 10:45, depending on how far you are'),
        findsOneWidget);

    _at(DateTime(2026, 12, 26, 10, 20));
    _guide(lead: 52, leave: 52, drive: 42, far: true);
    await _pump(
        tester,
        ReservationConfirmSheet(
            offer: _offer(),
            onAccept: () {},
            onRelease: () {},
            onExpired: () {}),
        lang: 'en');
    expect(find.text("You're far: leave now"), findsOneWidget);
    expect(find.text(nb("42 min from the pickup · you'd arrive at 11:02 AM")),
        findsOneWidget);
    expect(find.text('Accept and go'), findsOneWidget);
    expect(find.text("I won't make it · release reservation"), findsOneWidget);
  });

  test('Spanish says "la 1:05" and "las 10:30"', () async {
    final es = await S.delegate.load(const Locale('es'));
    expect(es.resStepOnlineBy('1:05 PM'), 'Conéctate antes de la 1:05 PM');
    expect(es.resStepOnlineBy('10:30 AM'), 'Conéctate antes de las 10:30 AM');
    expect(es.resStepLeaveWindow('12:15', '1:30'),
        'Entre las 12:15 y la 1:30, según qué tan lejos estés');
    expect(es.resCardLeft('1 min'), 'Falta 1 min');
  });

  test('the bottom stays clear of the system bar', () {
    // iOS / tests: half the inset, never less than the drawing's 30 under
    // a button (17 under the 44-pt text link, whose words then sit at 30).
    expect(ReservationSheetShell.bottomPadding(0), 30);
    expect(ReservationSheetShell.bottomPadding(34), 31);
    expect(ReservationSheetShell.bottomPadding(0, endsWithLink: true), 17);
    expect(ReservationSheetShell.bottomPadding(34, endsWithLink: true), 17);
    // Android: the whole navigation bar (rule 77d) — read from the source,
    // the test host is not Android.
    final src = File('lib/screens/driver/reservation_live_cards.dart')
        .readAsStringSync();
    expect(src,
        contains('final clear = AppPlatform.isAndroid ? inset : inset * 0.5;'));
  });
}
