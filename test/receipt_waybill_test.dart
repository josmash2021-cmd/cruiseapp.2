import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/screens/driver/driver_trip_detail_screen.dart';
import 'package:cruise_app/screens/driver/waybill_screen.dart';
import 'package:cruise_app/screens/trip_receipt_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The new receipt and the per-trip Waybill (owner 2026-12-14, drawing
/// UYudYaqArtSnUrpsRJ3FRt): the rider's receipt prints the server's lines
/// and they add up to its total, the rider's Waybill never has the
/// driver's licence, the driver's trip page shows only what he earns (no
/// "Cruise commission" line) and every trip opens its own Waybill.

/// GET /trips/867/fare-breakdown as the server sends it (the drawing's VIP
/// trip: $10 promotion, a tip, 3 min of wait).
Map<String, dynamic> _breakdown() => {
      'trip_id': 867,
      'receipt_number': 'CR-00000867',
      'items': [
        _item('base_fare', 'Tarifa base', 'Base fare', 1400),
        _item('distance', 'Distancia', 'Distance', 6825, '7.8 mi'),
        _item('time', 'Tiempo', 'Time', 3100, '20 min'),
        _item('booking_fee', 'Tarifa de reserva', 'Booking fee', 545),
        _item('wait_time', 'Tiempo de espera', 'Wait time', 300, '3 min'),
        _item('promo', 'Promoción', 'Promotion', -1000),
        _item('tip', 'Propina', 'Tip', 2235),
      ],
      'total': 134.05,
      'total_cents': 13405,
      'is_final': true,
      'payment_method': 'Visa **** 4242',
      'distance_miles': 7.8,
      'duration_minutes': 20,
      'pickup_address': 'Brickell City Centre, 701 S Miami Ave, Miami, FL 33131',
      'dropoff_address': 'Lincoln Road, 1100 Lincoln Rd, Miami Beach, FL 33139',
      // The receipt keys (services/trip_receipt_context.py).
      'tier': 'vip',
      'trip_status': 'completed',
      'payment_status': 'paid',
      'pickup_lat': 25.7680,
      'pickup_lng': -80.1936,
      'dropoff_lat': 25.7907,
      'dropoff_lng': -80.1390,
      'stop_points': const [],
      'local_times': const {
        'requested': '2026-12-13T15:30:00',
        'pickup': '2026-12-13T15:42:00',
        'dropoff': '2026-12-13T16:02:00',
      },
      'driver': const {
        'name': 'Carlos M.',
        'photo_url': '',
        'rating': 4.9,
        'vehicle_make': 'Chevrolet',
        'vehicle_model': 'Suburban',
        'vehicle_color': 'Black',
        'plate': 'RBN K42',
        'plate_state': 'FL',
      },
      'my_rating': 5,
      'receipt_email_masked': 'maria•••@gmail.com',
    };

Map<String, dynamic> _item(String key, String es, String en, int cents, [String? detail]) => {
      'key': key,
      'label_es': es,
      'label_en': en,
      'detail': detail,
      'amount': cents / 100,
      'amount_cents': cents,
    };

/// The driver's history row (GET /drivers/{id}/trips — driver-visible).
Map<String, dynamic> _driverRow() => {
      'id': 867,
      'status': 'completed',
      'pickup_address': 'Brickell City Centre, 701 S Miami Ave, Miami, FL 33131',
      'dropoff_address': 'Lincoln Road, 1100 Lincoln Rd, Miami Beach, FL 33139',
      'pickup_lat': 25.7680,
      'pickup_lng': -80.1936,
      'dropoff_lat': 25.7907,
      'dropoff_lng': -80.1390,
      'fare': 131.88,
      'driver_earnings': 131.88,
      'driver_base_earnings': 109.53,
      'tip_amount': 22.35,
      'created_at': '2026-12-13T20:30:00+00:00',
    };

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  void phone(WidgetTester t) {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  Widget app(Widget home, {String lang = 'es'}) => MaterialApp(
        locale: Locale(lang),
        localizationsDelegates: const [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('es'), Locale('en')],
        home: home,
      );

  Future<void> scrollTo(WidgetTester t, Finder f) async {
    await t.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first);
    await t.pump();
  }

  testWidgets('rider receipt: every server line, adding up to the total', (t) async {
    phone(t);
    final b = _breakdown();
    final sum = (b['items'] as List).fold<int>(0, (a, i) => a + (i['amount_cents'] as int));
    expect(sum, b['total_cents'], reason: 'the fixture is the server contract (rule #56e)');

    await t.pumpWidget(app(TripReceiptScreen.forTrip(tripId: 867, initialBreakdown: b, loadNetwork: false)));
    await t.pump();

    expect(find.text('Recibo'), findsOneWidget);
    expect(find.text('Domingo 13 de diciembre, 2026'), findsOneWidget);
    expect(find.text('3:42 PM – 4:02 PM · VIP'), findsOneWidget, reason: 'VIP, never BLACK');
    expect(find.text('7.8 mi · 20 min'), findsOneWidget);
    expect(find.text('Brickell City Centre'), findsOneWidget);
    expect(find.text('701 S Miami Ave, Miami'), findsOneWidget);
    expect(find.text('\$134.05'), findsOneWidget);
    expect(find.text('Pagado'), findsOneWidget);
    expect(find.text('Ahorraste \$10.00 con tu promoción'), findsOneWidget);
    for (final line in const [
      ('Tarifa base', '\$14.00'),
      ('Distancia', '\$68.25'),
      ('Tiempo', '\$31.00'),
      ('Tarifa de reserva', '\$5.45'),
      ('Tiempo de espera', '\$3.00'),
      ('Promoción', '−\$10.00'),
      ('Propina', '\$22.35'),
    ]) {
      expect(find.textContaining(line.$1), findsWidgets, reason: line.$1);
      expect(find.text(line.$2), findsOneWidget, reason: line.$2);
    }
    expect(find.text('Pagado con Visa •••• 4242'), findsOneWidget);

    await scrollTo(t, find.text('Carlos M.'));
    // The app's one car line (vehicleCarLine ≡ the server's vehicle_car_line).
    expect(find.text('Chevrolet Suburban negro'), findsOneWidget);
    expect(find.text('Tu calificación'), findsOneWidget);
    await scrollTo(t, find.text('Waybill del viaje'));
    await scrollTo(t, find.text('Ayuda con este viaje'));
    expect(find.text('Descargar PDF'), findsOneWidget);
    expect(find.text('Enviar por correo'), findsOneWidget);
    expect(find.text('maria•••@gmail.com'), findsOneWidget);
    await scrollTo(t, find.text('Cruiseinride, Inc. · Recibo CR-00000867'));
  });

  testWidgets('during the trip: "En curso", no PDF or email yet', (t) async {
    phone(t);
    final b = _breakdown()
      ..['is_final'] = false
      ..['trip_status'] = 'in_trip'
      ..['payment_status'] = 'held';
    await t.pumpWidget(app(TripReceiptScreen.forTrip(tripId: 867, initialBreakdown: b, loadNetwork: false)));
    await t.pump();
    expect(find.text('En curso'), findsOneWidget);
    expect(find.text('Pagado'), findsNothing);
    await scrollTo(t, find.text('Ayuda con este viaje'));
    expect(find.text('Waybill del viaje'), findsOneWidget);
    expect(find.text('Descargar PDF'), findsNothing);
    expect(find.text('Enviar por correo'), findsNothing);
  });

  testWidgets('rider receipt in English', (t) async {
    phone(t);
    await t.pumpWidget(app(
      TripReceiptScreen.forTrip(tripId: 867, initialBreakdown: _breakdown(), loadNetwork: false),
      lang: 'en',
    ));
    await t.pump();
    expect(find.text('Receipt'), findsOneWidget);
    expect(find.text('Sunday, December 13, 2026'), findsOneWidget);
    expect(find.text('Paid'), findsOneWidget);
    expect(find.text('Base fare'), findsOneWidget);
    expect(find.text('You saved \$10.00 with your promotion'), findsOneWidget);
  });

  testWidgets('rider waybill: no licence row, the driver as "Carlos M."', (t) async {
    phone(t);
    await t.pumpWidget(app(const WaybillScreen(
      tripId: 867,
      showLicense: false,
      initial: {
        'enabled': true,
        'driver_name': 'Carlos M.',
        'driver_photo_url': '',
        'plate': 'FL RBN K42',
        'license': null,
        'vehicle': 'Black Chevrolet Suburban',
        'requested_via': 'Cruiseinride, Inc.',
        'trip': {
          'id': 867,
          'status': 'completed',
          'passenger_name': 'Maria G',
          'from': 'Brickell City Centre, 701 S Miami Ave, Miami, FL 33131',
          'to': 'Lincoln Road, 1100 Lincoln Rd, Miami Beach, FL 33139',
          'requested_at': 'Dec 13, 2026 · 3:42 PM',
          'completed_at': 'Dec 13, 2026 · 4:02 PM',
        },
      },
    )));
    await t.pump();
    expect(find.text('Drivers License'), findsNothing);
    expect(find.text('Not on file'), findsNothing);
    expect(find.text('Carlos M.'), findsOneWidget);
    expect(find.text('CM'), findsOneWidget, reason: 'initials in the corner without a photo');
    expect(find.text('Cruiseinride, Inc.'), findsOneWidget);
    expect(find.text('Completed · Dec 13, 2026 · 4:02 PM'), findsOneWidget);
    await t.pumpWidget(const SizedBox()); // stops the clock timers
  });

  testWidgets('a trip\'s waybill for its driver shows the licence map', (t) async {
    phone(t);
    await t.pumpWidget(app(const WaybillScreen(
      tripId: 867,
      initial: {
        'enabled': true,
        'driver_name': 'Carlos Mendoza',
        'driver_photo_url': '',
        'plate': 'FL RBN K42',
        'license': {'number': 'M253-118-79-402-0', 'state': 'FL'},
        'vehicle': 'Black Chevrolet Suburban',
        'requested_via': 'Cruiseinride, Inc.',
        'trip': {'id': 867, 'status': 'cancelled', 'passenger_name': 'Maria G',
          'from': 'A', 'to': 'B', 'requested_at': 'Dec 13, 2026 · 3:42 PM', 'completed_at': ''},
      },
    )));
    await t.pump();
    expect(find.text('Drivers License'), findsOneWidget);
    expect(find.text('FL M253-118-79-402-0'), findsOneWidget);
    expect(find.text('Cancelled'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('driver trip page: only what he earns, no commission line', (t) async {
    phone(t);
    await t.pumpWidget(app(DriverTripDetailScreen(
      trip: _driverRow(),
      initialBreakdown: _breakdown(),
      loadNetwork: false,
    )));
    await t.pump();
    expect(find.text('Detalle del viaje'), findsOneWidget);
    expect(find.text('3:42 PM – 4:02 PM · VIP · #867'), findsOneWidget);
    expect(find.text('Waybill'), findsOneWidget);
    await scrollTo(t, find.text('Ganancia del viaje'));
    expect(find.text('Ganaste'), findsOneWidget);
    expect(find.text('Completado'), findsOneWidget);
    expect(find.text('\$109.53'), findsOneWidget);
    expect(find.text('\$22.35'), findsOneWidget);
    expect(find.text('\$131.88'), findsNWidgets(2), reason: 'the big number and the Total line');
    expect(find.textContaining('Comisión'), findsNothing);
    expect(find.textContaining('Commission'), findsNothing);
    expect(find.textContaining('10 %'), findsNothing);
    // Never the rider's price on the driver's page.
    expect(find.text('\$134.05'), findsNothing);
    expect(find.text('Promoción'), findsNothing);
  });

  testWidgets('the waybill opens from each trip, with the right copy', (t) async {
    phone(t);
    await t.pumpWidget(app(TripReceiptScreen.forTrip(tripId: 867, initialBreakdown: _breakdown(), loadNetwork: false)));
    await t.pump();
    final row = find.byKey(const ValueKey('receipt-waybill'));
    await scrollTo(t, row);
    await t.tap(row);
    await t.pump();
    await t.pump(const Duration(milliseconds: 600)); // the slide-in
    var page = t.widget<WaybillScreen>(find.byType(WaybillScreen));
    expect(page.tripId, 867);
    expect(page.showLicense, isFalse, reason: 'the rider\'s copy never has the licence');
    await t.pumpWidget(const SizedBox());

    await t.pumpWidget(app(DriverTripDetailScreen(trip: _driverRow(), initialBreakdown: _breakdown(), loadNetwork: false)));
    await t.pump();
    await t.tap(find.byKey(const ValueKey('driver-trip-waybill')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 600)); // the slide-in
    page = t.widget<WaybillScreen>(find.byType(WaybillScreen));
    expect(page.tripId, 867);
    expect(page.showLicense, isTrue);
    await t.pumpWidget(const SizedBox());
  });
}
