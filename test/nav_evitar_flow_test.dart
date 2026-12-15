import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/map/flat_map_projection.dart';
import 'package:cruise_app/map/nav_evitar.dart';
import 'package:cruise_app/map/nav_incidents.dart';
import 'package:cruise_app/map/nav_off_route.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:cruise_app/screens/driver/nav_incident_faces.dart';
import 'package:cruise_app/screens/driver/nav_trip_panel.dart';
import 'package:cruise_app/services/directions_service.dart';
import 'package:cruise_app/utils/route_splice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

/// "Evitar" (owner 2026-12-14, videos YMCx5PLTySpygTJKRV4LCJ): ask before
/// changing, change fast with the route already stored, and give the old
/// route back when the driver keeps to it.
RouteResult _route(List<LatLng> pts, int secs, {List<NavStep> steps = const []}) =>
    RouteResult(
      points: pts,
      distanceText: '',
      distanceMeters: 0,
      durationText: '',
      startAddress: '',
      endAddress: '',
      durationSeconds: secs,
      steps: steps,
    );

/// [m] metres north / east of a corner in Hallandale.
const _lat0 = 25.9850;
const _lng0 = -80.1500;
LatLng _p(double north, double east) => LatLng(
      _lat0 + north / 110540.0,
      _lng0 + east / (111320.0 * 0.89887), // cos(25.985°)
    );

class _Clock {
  DateTime now = DateTime(2026, 12, 14, 9);
  DateTime call() => now;
}

/// The navigation's side of the flow, as the view runs it: the way around
/// is fetched only when [NavEvitar.shouldRequest] says so.
class _Nav {
  _Nav(this.evitar, this.alt);
  final NavEvitar<String> evitar;
  final RouteResult? alt;
  int fetches = 0;

  void incidentAhead(String id, {required int etaSecs}) {
    if (!evitar.shouldRequest(id)) return;
    evitar.markRequested(id);
    fetches++;
    evitar.offerIfFaster(id, alt, currentEtaSecs: etaSecs);
  }
}

void main() {
  // The old route: straight north 600 m. The way around: 200 m north,
  // then east (Gire a la derecha hacia NE 12th Ave).
  final oldLine = [_p(-100, 0), _p(200, 0), _p(600, 0)];
  final newLine = [_p(-100, 0), _p(200, 0), _p(200, 300), _p(600, 300)];

  group('the offer', () {
    test('only when the way around saves at least a minute', () {
      final e = NavEvitar<String>();
      expect(e.offerIfFaster('a', _route(newLine, 560), currentEtaSecs: 600),
          isFalse); // 40 s
      expect(e.offerFor('a'), isNull);
      expect(e.offerIfFaster('a', _route(newLine, 480), currentEtaSecs: 600),
          isTrue);
      expect(e.savingSecs('a'), 120);
      expect(NavEvitar.savingMinutes(120), 2);
      expect(NavEvitar.savingMinutes(61), 1);
      // No minutes to compare with, or no route: nothing offered.
      expect(e.offerIfFaster('b', _route(newLine, 480), currentEtaSecs: 0),
          isFalse);
      expect(e.offerIfFaster('c', null, currentEtaSecs: 600), isFalse);
      expect(e.ask('b'), isFalse); // no Evitar without a stored way
    });

    test('asked once per incident (cached)', () {
      final nav = _Nav(NavEvitar<String>(), _route(newLine, 480));
      for (var i = 0; i < 5; i++) {
        nav.incidentAhead('a', etaSecs: 600);
      }
      expect(nav.fetches, 1);
      nav.incidentAhead('b', etaSecs: 600);
      expect(nav.fetches, 2);
    });
  });

  group('the question', () {
    test('"Seguir igual" by itself after 10 s; never asked again', () {
      final clock = _Clock();
      final e = NavEvitar<String>(clock: clock.call);
      e.offerIfFaster('a', _route(newLine, 480), currentEtaSecs: 600);
      expect(e.ask('a'), isTrue);
      expect(e.askingId, 'a');
      expect(e.askRemaining(), 1.0);
      clock.now = clock.now.add(const Duration(seconds: 5));
      expect(e.askRemaining(), closeTo(0.5, 1e-9));
      expect(e.askExpired(), isFalse);
      clock.now = clock.now.add(const Duration(seconds: 5));
      expect(e.askExpired(), isTrue);
      e.keep();
      expect(e.asking, isFalse);
      expect(e.isDone('a'), isTrue);
      expect(e.doneIds, contains('a'));
      // No re-prompt: no request, no offer, no question for it again.
      expect(e.shouldRequest('a'), isFalse);
      expect(e.offerIfFaster('a', _route(newLine, 100), currentEtaSecs: 600),
          isFalse);
      expect(e.ask('a'), isFalse);
    });

    test('"Cambiar ruta" hands back the STORED route — no request', () {
      final nav = _Nav(NavEvitar<String>(), _route(newLine, 480));
      nav.incidentAhead('a', etaSecs: 600);
      final stored = nav.evitar.offerFor('a');
      expect(nav.evitar.ask('a'), isTrue);
      final changed = nav.evitar.change();
      expect(identical(changed, stored), isTrue);
      expect(nav.fetches, 1);
      nav.incidentAhead('a', etaSecs: 600);
      expect(nav.fetches, 1);
      expect(nav.evitar.isDone('a'), isTrue);
      expect(nav.evitar.change(), isNull); // nothing asked any more
    });
  });

  group('back to the old route', () {
    // The car went straight on past the corner, 25 m north of it.
    final car = _p(225, 0);
    double way(List<LatLng> line) {
      final seg = RouteSplice.closestSegmentIndex(line, car);
      final on = RouteSplice.projectOnSegment(car, line[seg], line[seg + 1]);
      return NavOffRoute.routeWayAt(line, on)!;
    }

    test('kept to the old road → the old route comes back, no re-prompt',
        () {
      final clock = _Clock();
      final e = NavEvitar<String>(clock: clock.call);
      e.offerIfFaster('a', _route(newLine, 480), currentEtaSecs: 600);
      e.ask('a');
      e.change();
      e.rememberPrevious('OLD ROUTE', incidentId: 'a');
      expect(e.hasPrevious, isTrue);
      final distNew = RouteSplice.distanceToPolylineM(newLine, car);
      final distOld = RouteSplice.distanceToPolylineM(oldLine, car);
      expect(distNew, greaterThan(18));
      expect(distOld, lessThan(1));
      expect(
        NavEvitar.backToOld(
          distNewM: distNew,
          course: 0,
          wayNew: way(newLine),
          speedMps: 10,
          accuracyM: 5,
          distOldM: distOld,
          wayOld: way(oldLine),
        ),
        isTrue,
      );
      expect(e.previousFor, 'a');
      expect(e.takePrevious(), 'OLD ROUTE');
      expect(e.hasPrevious, isFalse);
      expect(e.takePrevious(), isNull);
      // Never offered again for that incident.
      expect(e.shouldRequest('a'), isFalse);
      expect(e.ask('a'), isFalse);
    });

    test('not when it is on neither line, slow, or going the new way', () {
      // 40 m west of both: the normal off-route reroute decides.
      final away = _p(225, -40);
      expect(
        NavEvitar.backToOld(
          distNewM: RouteSplice.distanceToPolylineM(newLine, away),
          course: 0,
          wayNew: 90,
          speedMps: 10,
          distOldM: RouteSplice.distanceToPolylineM(oldLine, away),
          wayOld: 0,
        ),
        isFalse,
      );
      // Crawling.
      expect(
        NavEvitar.backToOld(
            distNewM: 25,
            course: 0,
            wayNew: 90,
            speedMps: 1,
            distOldM: 0,
            wayOld: 0),
        isFalse,
      );
      // On the old line but going against it.
      expect(
        NavEvitar.backToOld(
            distNewM: 25,
            course: 180,
            wayNew: 90,
            speedMps: 10,
            distOldM: 0,
            wayOld: 0),
        isFalse,
      );
      // Still close to the new line (GPS wander): not left.
      expect(
        NavEvitar.backToOld(
            distNewM: 10,
            course: 0,
            wayNew: 90,
            speedMps: 10,
            distOldM: 0,
            wayOld: 0),
        isFalse,
      );
      // A bad fix never decides.
      expect(
        NavEvitar.backToOld(
            distNewM: 25,
            course: 0,
            wayNew: 90,
            speedMps: 10,
            accuracyM: 40,
            distOldM: 0,
            wayOld: 0),
        isFalse,
      );
    });

    test('the old route is kept 15 min at most, and a new plan drops it', () {
      final clock = _Clock();
      final e = NavEvitar<String>(clock: clock.call);
      e.rememberPrevious('OLD', incidentId: 'a');
      clock.now = clock.now.add(const Duration(minutes: 16));
      expect(e.hasPrevious, isFalse);
      e.rememberPrevious('OLD', incidentId: 'b');
      e.offerIfFaster('c', _route(newLine, 480), currentEtaSecs: 600);
      e.markRequested('c');
      e.dismiss('d');
      e.resetFlow();
      expect(e.hasPrevious, isFalse);
      expect(e.offerFor('c'), isNull);
      expect(e.shouldRequest('c'), isTrue); // measured again on the new plan
      expect(e.isDone('d'), isTrue); // done stays done
    });
  });

  test('the turns restart at the car on a route joined part way', () {
    NavStep st(String name, LatLng at) => NavStep(
          maneuverType: 'turn',
          modifier: 'right',
          location: at,
          name: name,
          distanceMeters: 100,
          durationSeconds: 10,
          instruction: name,
        );
    final steps = [
      st('depart', newLine[0]),
      st('NE 10th Ave', _p(50, 0)),
      st('NE 12th Ave', newLine[1]),
      st('Gulfstream Way', newLine[2]),
    ];
    // The car is 120 m along: past "NE 10th Ave", before the right turn.
    final cut = NavEvitar.stepsFrom(steps, newLine, 220);
    expect(cut.map((s) => s.name), ['NE 10th Ave', 'NE 12th Ave', 'Gulfstream Way']);
    final p = NavProgress(cut);
    expect(p.current?.name, 'NE 12th Ave');
    // At the start nothing is cut.
    expect(NavEvitar.stepsFrom(steps, newLine, 0), steps);
  });

  group('the preview camera', () {
    final pts = [_p(0, 0), _p(800, 300), _p(400, 900)];

    test('north-up it is exactly the overview fit', () {
      final a = NavEvitar.fitRotated(
        points: pts,
        viewportWidth: 390,
        viewportHeight: 844,
        bearing: 0,
        top: 200,
        left: 48,
        right: 48,
        bottom: 300,
      )!;
      final b = FlatMapProjection.fitFlat(
        points: pts,
        viewport: const Size(390, 844),
        top: 200,
        left: 48,
        right: 48,
        bottom: 300,
        maxZoom: 17,
      )!;
      expect(a.zoom, closeTo(b.zoom, 1e-9));
      expect(a.center.latitude, closeTo(b.center.latitude, 1e-9));
      expect(a.center.longitude, closeTo(b.center.longitude, 1e-9));
    });

    test('heading east, an east-west line fits like a north-south one', () {
      final ns = [_p(0, 0), _p(1000, 0)];
      final ew = [_p(0, 0), _p(0, 1000)];
      final north = NavEvitar.fitRotated(
          points: ns, viewportWidth: 390, viewportHeight: 844, bearing: 0)!;
      final east = NavEvitar.fitRotated(
          points: ew, viewportWidth: 390, viewportHeight: 844, bearing: 90)!;
      // (Same length within the 0.7 % of this test's flat-earth metres.)
      expect(east.zoom, closeTo(north.zoom, 0.03));
      // The centre is the middle of the line either way.
      expect(east.center.latitude, closeTo(_p(0, 500).latitude, 1e-6));
      expect(east.center.longitude, closeTo(_p(0, 500).longitude, 1e-6));
    });
  });

  group('the panel', () {
    final calls = <String>[];
    Widget host(Widget? notice) => MaterialApp(
          locale: const Locale('es'),
          localizationsDelegates: const [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [Locale('es'), Locale('en')],
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 844),
              padding: EdgeInsets.only(top: 47, bottom: 34),
            ),
            child: Scaffold(
              backgroundColor: const Color(0xFF0A1430),
              body: NavTripPanel(
                hintTripId: 1,
                etaLabel: '4 min · 1.3 mi',
                riderName: 'María Gómez',
                riderPhotoUrl: '',
                riderId: null,
                toPickup: false,
                pickupAddress: 'A',
                dropoffAddress: 'B',
                fare: 12,
                moving: true,
                stage: NavPanelStage.driving,
                onOpenChat: () {},
                onSupport: () {},
                onCancelTrip: () {},
                onArrived: () {},
                onSlidePickUp: () {},
                onSlideFinish: () {},
                notice: notice,
                onNoticeDismissed: () => calls.add('dismissed'),
              ),
            ),
          ),
        );

    testWidgets('the face becomes the card, Evitar answers, swipe puts it away',
        (tester) async {
      calls.clear();
      await tester.pumpWidget(host(null));
      await tester.pumpAndSettle();
      expect(find.text('4 min · 1.3 mi'), findsOneWidget);

      await tester.pumpWidget(host(NavIncidentFace(
        key: const ValueKey('nav-incident-a'),
        kind: NavIncidentKind.accident,
        title: 'Accidente a 0.1 mi',
        detail: '1 carril cerrado',
        avoidLabel: 'Evitar',
        avoidMinutes: 2,
        onAvoid: () => calls.add('avoid'),
      )));
      await tester.pumpAndSettle();
      expect(find.text('Accidente a 0.1 mi'), findsOneWidget);
      expect(find.text('4 min · 1.3 mi'), findsNothing);
      expect(find.text('−2 min'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('nav-incident-avoid')));
      expect(calls, ['avoid']);

      await tester.drag(find.text('Accidente a 0.1 mi'), const Offset(0, 120));
      await tester.pumpAndSettle();
      expect(calls, ['avoid', 'dismissed']);
    });

    testWidgets('the question: Seguir igual drains, both buttons answer',
        (tester) async {
      calls.clear();
      final drain = AnimationController(
          vsync: const TestVSync(), duration: const Duration(seconds: 10))
        ..value = 1;
      await tester.pumpWidget(host(NavEvitarAskFace(
        key: const ValueKey('nav-evitar-ask-a'),
        title: 'Ruta nueva · 8 min',
        sub: 'Ahorras 2 min · evita el accidente',
        keepLabel: 'Seguir igual',
        changeLabel: 'Cambiar ruta',
        remaining: drain,
        onKeep: () => calls.add('keep'),
        onChange: () => calls.add('change'),
      )));
      await tester.pumpAndSettle();
      expect(find.text('Ruta nueva · 8 min'), findsOneWidget);
      drain.value = 0.4;
      await tester.pump();
      final fill = tester.widget<FractionallySizedBox>(find.descendant(
          of: find.byKey(const ValueKey('nav-evitar-keep')),
          matching: find.byType(FractionallySizedBox)));
      expect(fill.widthFactor, closeTo(0.4, 1e-9));
      await tester.tap(find.text('Seguir igual'));
      await tester.tap(find.text('Cambiar ruta'));
      expect(calls, ['keep', 'change']);
      drain.dispose();
    });
  });
}
