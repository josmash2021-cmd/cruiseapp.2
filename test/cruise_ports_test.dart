import 'dart:io';
import 'dart:typed_data';

import 'package:cruise_app/data/airport_airlines.dart';
import 'package:cruise_app/data/cruise_ports.dart';
import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/screens/cruise_line_select_screen.dart';
import 'package:cruise_app/screens/driver/nav_trip_panel.dart';
import 'package:cruise_app/screens/driver/reservation_offer_card.dart';
import 'package:cruise_app/utils/place_label.dart';
import 'package:cruise_app/widgets/cruise_line_logo.dart';
import 'package:cruise_app/widgets/map/circular_pin_renderer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

/// Cruise ports like the airports (owner 2026-12-14, drawings
/// https://claude.ai/artifact/BT1ZYQ9U9JZ5Bx5qE686jx and the logos
/// https://claude.ai/artifact/Qe7fUpYhWSFffaWy7ttQtQ).

// A 1×1 transparent PNG.
final Uint8List _png = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0D, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

String _read(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');

const _carnivalE = 'PortMiami · Terminal E — Carnival Cruise Line';

void main() {
  final miami = cruisePortById('portmiami')!;
  final everglades = cruisePortById('port_everglades')!;

  group('the data', () {
    test('every cruise line has its logo file on the server', () {
      final missing = <String>[];
      for (final line in allCruiseLines) {
        final f = File('backend/static/cruise_lines/${line.key}.png');
        if (!f.existsSync()) missing.add(line.name);
      }
      expect(allCruiseLines.length, 8);
      expect(missing, isEmpty);
    });

    test('every terminal has a verified point or goes to the port entrance',
        () {
      for (final port in kCruisePorts) {
        expect(port.contains(port.entranceLat, port.entranceLng), isTrue,
            reason: '${port.name} entrance');
        final reachable = {
          for (final l in port.lines) ...l.terminals,
          ...port.otherTerminals,
        };
        expect(reachable, {for (final t in port.terminals) t.id},
            reason: 'every terminal is offered, nothing else');
        for (final t in port.terminals) {
          final p = port.dropPoint(t.id);
          if (t.hasPoint) {
            expect(port.contains(t.lat!, t.lng!), isTrue,
                reason: '${port.name} ${t.name} inside the port');
            expect((p.lat, p.lng), (t.lat, t.lng));
            expect(t.source, isNotEmpty, reason: 'where the point came from');
          } else {
            expect((p.lat, p.lng), (port.entranceLat, port.entranceLng),
                reason: '${t.name} without a point → main entrance');
          }
        }
        // "No lo sé" → the main entrance.
        final none = port.dropPoint(null);
        expect((none.lat, none.lng), (port.entranceLat, port.entranceLng));
      }
    });

    test('only the official terminals; G opens in 2027', () {
      expect(miami.terminal('G'), isNull);
      expect(miami.line('Carnival Cruise Line')!.terminals, ['D', 'E', 'F']);
      expect(miami.otherTerminals, ['C', 'J']);
      expect(everglades.otherTerminals, ['18', '19', '21', '26', '29']);
      expect(everglades.line('Celebrity Cruises')!.terminals, ['25']);
    });
  });

  group('the address', () {
    test('label round trip, airport format', () {
      final sel = CruisePortSelection(
          port: miami, line: 'Carnival Cruise Line', terminalId: 'E');
      expect(sel.label, _carnivalE);
      expect(sel.terminalName, 'Terminal E');
      final back = parseCruisePortLabel(_carnivalE)!;
      expect(back.port.id, 'portmiami');
      expect(back.terminalId, 'E');
      expect(back.line!.key, 'carnival');
      expect(back.waybillLine, 'PortMiami Terminal E (Carnival Cruise Line)');
      expect(
          CruisePortSelection(port: miami, line: 'Carnival Cruise Line').label,
          'PortMiami — Carnival Cruise Line');
      expect(CruisePortSelection(port: everglades, terminalId: '18').label,
          'Port Everglades · Terminal 18');
      expect(cruiseLineFromAddress(_carnivalE), 'Carnival Cruise Line');
      expect(cruiseLineFromAddress('Port Everglades · Terminal 18'), isNull);
    });

    test('an airport is not a port, a port is not an airport', () {
      const fll = 'FLL · Terminal 1 — United Airlines';
      expect(isCruisePortLabel(fll), isFalse);
      expect(airlineFromAddress(_carnivalE), isNull);
      expect(isCruisePortLabel('PortMiami · Terminal G — Royal Caribbean'),
          isFalse, reason: 'no such terminal');
      // The pin: an anchor, never the plane the word "Terminal" used to give.
      expect(detectCircularPinIcon(_carnivalE), CircularPinIcon.anchor);
      expect(detectCircularPinIcon(fll), CircularPinIcon.airplane);
      // The price: a port label never flags the ride as an airport one.
      final ctrl = _read('lib/state/rider_trip_controller.dart');
      expect(ctrl, contains('if (isCruisePortLabel(label)) return false;'));
      expect(
          ctrl.indexOf('if (isCruisePortLabel(label)) return false;'),
          lessThan(ctrl.indexOf("l.contains('terminal') ||")));
    });

    test('map labels: the terminal over the line', () {
      final l = mapLabelLines(_carnivalE);
      expect(l.title, 'PortMiami · Terminal E');
      expect(l.subtitle, 'Carnival Cruise Line');
      expect(l.named, isTrue);
      expect(mapLabelLines('Port Everglades · Terminal 18').subtitle,
          'Fort Lauderdale, FL');
    });

    test('a drop-off at the port, by its land or its name', () {
      expect(detectCruisePort('', lat: 25.776378, lng: -80.169884), miami);
      expect(detectCruisePort('', lat: 26.087074, lng: -80.114893),
          everglades);
      expect(detectCruisePort('Port of Miami, Miami, FL'), miami);
      expect(detectCruisePort('Port Everglades Cruise Terminal 18'),
          everglades);
      // Bayside (across the water) and FLL airport are not ports.
      expect(detectCruisePort('Bayside Marketplace', lat: 25.7785, lng: -80.1865),
          isNull);
      expect(detectCruisePort('FLL', lat: 26.072941, lng: -80.143389), isNull);
    });
  });

  group('screens', () {
    final asked = <String>[];
    setUp(() {
      asked.clear();
      CruiseLineLogo.providerFor = (url) {
        asked.add(url);
        return MemoryImage(_png);
      };
    });
    tearDown(() => CruiseLineLogo.providerFor = (url) => NetworkImage(url));

    Widget host(Widget child) => MaterialApp(
          locale: const Locale('es'),
          localizationsDelegates: const [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('es'), Locale('en')],
          home: child,
        );

    void phone(WidgetTester t) {
      t.view.physicalSize = const Size(390 * 3, 844 * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
    }

    Future<CruisePortSelection?> openPicker(
        WidgetTester t, CruisePort port, Future<void> Function() act) async {
      CruisePortSelection? got;
      var done = false;
      await t.pumpWidget(host(Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async {
                got = await showCruiseLineSelect(ctx, port);
                done = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      )));
      await t.pump();
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await act();
      await t.pumpAndSettle();
      expect(done, isTrue);
      return got;
    }

    testWidgets('the picker shows each line with its real logo', (t) async {
      phone(t);
      await t.pumpWidget(host(CruiseLineSelectScreen(port: miami)));
      await t.pump();
      expect(find.text('¿Con qué naviera viajas?'), findsOneWidget);
      expect(find.text('Navieras en PortMiami'), findsOneWidget);
      expect(find.text('Omitir'), findsOneWidget);
      final logos = t.widgetList<CruiseLineLogo>(find.byType(CruiseLineLogo));
      expect(logos.map((l) => l.line).toList(), [
        'Royal Caribbean',
        'Carnival Cruise Line',
        'Norwegian Cruise Line',
        'MSC Cruises',
        'Virgin Voyages',
      ]);
      expect(asked.map((u) => u.split('/static/').last).toList(), [
        'cruise_lines/royal_caribbean.png',
        'cruise_lines/carnival.png',
        'cruise_lines/norwegian.png',
        'cruise_lines/msc.png',
        'cruise_lines/virgin.png',
      ]);
      expect(find.text('Terminales D, E y F'), findsOneWidget);
      expect(find.text('Terminal AA'), findsOneWidget);
      expect(find.text('Otra naviera'), findsOneWidget);
      expect(find.text('Terminales C o J — mira tu pase'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('cruise-line-other')),
              matching: find.byType(CruiseAnchorTile)),
          findsOneWidget,
          reason: '"Otra naviera" wears the anchor');
      expect(t.takeException(), isNull);
    });

    testWidgets('Port Everglades: Celebrity, Disney, Princess', (t) async {
      phone(t);
      await t.pumpWidget(host(CruiseLineSelectScreen(port: everglades)));
      await t.pump();
      expect(
          t
              .widgetList<CruiseLineLogo>(find.byType(CruiseLineLogo))
              .map((l) => l.line),
          ['Celebrity Cruises', 'Disney Cruise Line', 'Princess Cruises']);
      expect(find.text('Terminal 25'), findsOneWidget);
      expect(find.text('Terminales 18, 19, 21, 26 o 29 — mira tu pase'),
          findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('one terminal: tapping the line is the answer', (t) async {
      phone(t);
      final got = await openPicker(t, miami, () async {
        await t.tap(find.byKey(const ValueKey('cruise-line-royal_caribbean')));
      });
      expect(got!.label, 'PortMiami · Terminal A — Royal Caribbean');
      expect(got.point, (lat: 25.772318, lng: -80.159037));
    });

    testWidgets('Carnival asks the terminal on the pass', (t) async {
      phone(t);
      final got = await openPicker(t, miami, () async {
        await t.tap(find.byKey(const ValueKey('cruise-line-carnival')));
        await t.pumpAndSettle();
        expect(
            find.text(
                'Carnival sale de 3 terminales. ¿Cuál dice tu pase de abordar?'),
            findsOneWidget);
        expect(find.text('Listo'), findsOneWidget, reason: 'nothing picked yet');
        await t.tap(find.byKey(const ValueKey('cruise-terminal-E')));
        await t.pump();
        expect(find.text('Listo · Terminal E'), findsOneWidget);
        await t.tap(find.byKey(const ValueKey('cruise-done')));
      });
      expect(got!.label, _carnivalE);
      expect(got.point, (lat: 25.777832, lng: -80.173694));
    });

    testWidgets('"No lo sé" → the port entrance, the line kept', (t) async {
      phone(t);
      final got = await openPicker(t, miami, () async {
        await t.tap(find.byKey(const ValueKey('cruise-line-carnival')));
        await t.pumpAndSettle();
        expect(find.text('No lo sé — déjame en la entrada de PortMiami'),
            findsOneWidget);
        await t.tap(find.byKey(const ValueKey('cruise-dont-know')));
      });
      expect(got!.label, 'PortMiami — Carnival Cruise Line');
      expect(got.point, (lat: miami.entranceLat, lng: miami.entranceLng));
    });

    testWidgets('Omitir leaves the address alone', (t) async {
      phone(t);
      final got = await openPicker(t, everglades, () async {
        await t.tap(find.byKey(const ValueKey('cruise-skip')));
      });
      expect(got, isNull);
    });

    Map<String, dynamic> trip(String dropoff) => {
          'id': 9,
          'fare': 41.20,
          'pickup_address': '1601 Collins Ave, Miami Beach, FL',
          'dropoff_address': dropoff,
          'pickup_lat': 25.7907,
          'pickup_lng': -80.1300,
          'dropoff_lat': 25.777832,
          'dropoff_lng': -80.173694,
          'duration_minutes': 18,
          'distance_miles': 9.4,
          'rider_name': 'Apple Carter',
          'rider_rating': 5.0,
          'is_airport': false,
        };

    testWidgets('driver reservation card: the line logo, never AIRPORT',
        (t) async {
      phone(t);
      await t.pumpWidget(host(Scaffold(
        body: Center(
          child: ReservationOfferCard(
              trip: trip(_carnivalE), whenLabel: 'Mañana · 5:30 AM'),
        ),
      )));
      await t.pump();
      expect(find.text(_carnivalE), findsOneWidget);
      expect(find.byIcon(Icons.flight_takeoff_rounded), findsNothing);
      expect(t.widget<CruiseLineLogo>(find.byType(CruiseLineLogo)).line,
          'Carnival Cruise Line');
      expect(t.takeException(), isNull);
    });

    testWidgets('driver navigation panel: the line logo on the drop-off',
        (t) async {
      phone(t);
      await t.pumpWidget(host(MediaQuery(
        data: const MediaQueryData(
          size: Size(390, 844),
          padding: EdgeInsets.only(top: 47, bottom: 34),
        ),
        child: Scaffold(
          backgroundColor: const Color(0xFF0A1430),
          body: Stack(children: [
            Positioned.fill(
              child: NavTripPanel(
                etaLabel: '12 min · 9.4 mi',
                riderName: 'William Smith',
                riderPhotoUrl: '',
                riderId: null,
                toPickup: false,
                pickupAddress: '1601 Collins Ave',
                dropoffAddress: _carnivalE,
                fare: 41.20,
                moving: false,
                stage: NavPanelStage.driving,
                onOpenChat: () {},
                onSupport: () {},
                onCancelTrip: () {},
                onArrived: () {},
                onSlidePickUp: () {},
                onSlideFinish: () {},
              ),
            ),
          ]),
        ),
      )));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.drag(find.text('12 min · 9.4 mi'), const Offset(0, -120));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      // The drawing: the terminal over the line.
      expect(find.text('PortMiami · Terminal E'), findsOneWidget);
      expect(find.text('Carnival Cruise Line'), findsOneWidget);
      expect(t.widget<CruiseLineLogo>(find.byType(CruiseLineLogo)).line,
          'Carnival Cruise Line');
      expect(t.takeException(), isNull);
    });
  });

  test('wired end to end', () {
    final flow = _read('lib/screens/schedule_flow_entry.dart');
    expect(flow, contains('cruiseSelection = await showCruiseLineSelect(context, port);'));
    expect(flow, contains('initialDropoffDetails: effectiveDropoff,'));
    expect(flow, contains('cruisePortSelection: cruiseSelection,'));
    final screen = _read('lib/screens/ride_request_screen.dart');
    expect(screen, contains('terminal: cruise.terminalName,'));
    expect(screen, contains('pickupZone: cruise.line,'));
    final offer = _read('lib/screens/driver/driver_online_widgets.dart');
    expect(offer, contains('? terminalMarkFor(dropoffAddr, size: 28)'));
    expect(offer, contains("key: ValueKey('offer-port-anchor'),"));
  });
}
