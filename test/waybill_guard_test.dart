import 'dart:io';

import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/screens/driver/nav_trip_panel.dart';
import 'package:cruise_app/screens/driver/waybill_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The driver's Waybill (owner 2026-12-14, "como el de Lyft, que diga
/// waybill"): reachable from the navigation panel driving (⋮ options) and
/// parked (the whole trip), Lyft's fields in English, and only when the
/// server gives the driver one (Florida for now).
void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  void phone(WidgetTester t) {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  Widget app(Widget home) => MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: const [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('es'), Locale('en')],
        home: home,
      );

  Widget panel({required bool moving, VoidCallback? onWaybill}) => app(MediaQuery(
        data: const MediaQueryData(size: Size(390, 844), padding: EdgeInsets.only(top: 47, bottom: 34)),
        child: Scaffold(
          body: NavTripPanel(
            etaLabel: '7 min · 2.9 mi',
            riderName: 'Maria Gomez',
            riderPhotoUrl: '',
            riderId: null,
            toPickup: false,
            pickupAddress: '1601 Collins Ave',
            dropoffAddress: 'PortMiami Terminal A',
            fare: 38.4,
            moving: moving,
            stage: NavPanelStage.driving,
            onOpenChat: () {},
            onSupport: () {},
            onCancelTrip: () {},
            onArrived: () {},
            onSlidePickUp: () {},
            onSlideFinish: () {},
            onToggleReceiving: () {},
            onToggleLastTrip: () {},
            onWaybill: onWaybill,
          ),
        ),
      ));

  Future<void> settle(WidgetTester t) async {
    await t.pump();
    await t.pump(const Duration(seconds: 1));
  }

  testWidgets('driving: Waybill is the first trip option and opens it', (t) async {
    phone(t);
    var opened = 0;
    await t.pumpWidget(panel(moving: true, onWaybill: () => opened++));
    await settle(t);
    await t.tap(find.byIcon(Icons.more_vert_rounded));
    await settle(t);
    final waybill = t.getRect(find.text('Waybill'));
    expect(waybill.top, lessThan(t.getRect(find.text('Cancelar viaje actual')).top));
    // The X sits clear of the title (it covered "viaje" until
    // 2026-12-14): the header row spans the panel, so the X rides its edge.
    final x = t.getRect(find.byIcon(Icons.close_rounded).first);
    expect(x.center.dx, greaterThan(330));
    final src = File('lib/screens/driver/nav_trip_panel.dart').readAsStringSync().replaceAll('\r\n', '\n');
    expect(src, contains('height: 66,\n            width: double.infinity,'));
    await t.tap(find.text('Waybill'));
    expect(opened, 1);
  });

  testWidgets('parked: the whole trip has the Waybill row', (t) async {
    phone(t);
    var opened = 0;
    await t.pumpWidget(panel(moving: false, onWaybill: () => opened++));
    await settle(t);
    await t.drag(find.text('7 min · 2.9 mi'), const Offset(0, -160));
    await settle(t);
    expect(find.text('Viaje actual'), findsOneWidget);
    final row = find.byKey(const ValueKey('nav-panel-waybill'));
    await t.ensureVisible(row);
    await t.tap(row);
    expect(opened, 1);
  });

  testWidgets('no Waybill (not Florida): no row anywhere', (t) async {
    phone(t);
    await t.pumpWidget(panel(moving: true));
    await settle(t);
    await t.tap(find.byIcon(Icons.more_vert_rounded));
    await settle(t);
    expect(find.text('Waybill'), findsNothing);
  });

  testWidgets('the page has Lyft\'s fields, in English', (t) async {
    phone(t);
    await t.pumpWidget(app(const WaybillScreen(initial: {
      'enabled': true,
      'driver_name': 'Yohender Martinez',
      'driver_photo_url': '',
      'plate': 'FL RBN K42',
      'license': 'FL M246-213-46-000-0',
      'vehicle': 'Black Toyota Highlander',
      'requested_via': 'Cruiseinride, Inc.',
      'trip': {
        'id': 900,
        'status': 'in_progress',
        'passenger_name': 'Maria G',
        'from': '1601 Collins Ave, Miami Beach, FL 33139',
        'to': 'PortMiami Terminal A',
        'requested_at': 'Dec 14, 2026 · 7:12 PM',
        'completed_at': '',
      },
    })));
    await t.pump();
    for (final label in const [
      'Waybill', 'Driver’s Name', 'Plate #', 'Drivers License', 'Vehicle',
      'Requested Via', 'Passenger Name', 'From', 'To', 'Requested At',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(find.text('FL M246-213-46-000-0'), findsOneWidget);
    expect(find.text('Cruiseinride, Inc.'), findsOneWidget);
    expect(find.text('In progress'), findsOneWidget);
    expect(find.textContaining('Live · '), findsOneWidget);
    await t.pumpWidget(const SizedBox()); // stops the clock timers
  });

  test('the live clock line', () {
    expect(WaybillScreenClock.line(DateTime(2026, 12, 14, 19, 42, 16)),
        'Mon, Dec 14, 2026 · 7:42:16 PM');
    expect(WaybillScreenClock.line(DateTime(2026, 12, 15, 0, 5, 9)),
        'Tue, Dec 15, 2026 · 12:05:09 AM');
  });

  test('the menu and the trip screen only show the row when enabled', () {
    final menu = File('lib/screens/driver/driver_menu_screen.dart').readAsStringSync();
    expect(menu, contains("data['enabled'] == true"));
    expect(menu, contains('if (_waybill != null)'));
    final trip = File('lib/screens/driver/driver_trip_accept_screen.dart').readAsStringSync();
    expect(trip, contains('onWaybill: _waybill == null ? null : _openWaybill'));
  });
}
