// The driver's navigation route reaches the panel's trip map (owner
// 2026-12-14, "quiero ver la ruta exacta que está haciendo, cómo le aparece
// a él en el mapa de navegación"). The reporter must never touch the
// navigation: it returns at once, never throws, coalesces bursts and sends
// a route once.
import 'dart:io';
import 'dart:math' as math;

import 'package:cruise_app/models/lat_lng.dart';
import 'package:cruise_app/services/nav_route_reporter.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> _settle([int ms = 0]) =>
    Future<void>.delayed(Duration(milliseconds: ms));

/// A dense curvy road: [n] points along a quarter circle of ~2 km.
List<LatLng> _curve(int n, {double lat0 = 25.98, double lng0 = -80.15}) => [
      for (var i = 0; i < n; i++)
        LatLng(
          lat0 + 0.018 * math.sin(i / (n - 1) * math.pi / 2),
          lng0 + 0.018 * (1 - math.cos(i / (n - 1) * math.pi / 2)),
        ),
    ];

void main() {
  late List<(int, Map<String, dynamic>)> sent;

  setUp(() {
    NavRouteReporter.resetForTest();
    NavRouteReporter.minGap = const Duration(milliseconds: 150);
    NavRouteReporter.retryDelay = const Duration(milliseconds: 60);
    sent = [];
    NavRouteReporter.sender = (tripId, body) async {
      sent.add((tripId, body));
      return (status: 200, stored: true);
    };
  });

  tearDown(NavRouteReporter.resetForTest);

  group('simplify', () {
    test('keeps both ends and at most 600 points', () {
      final pts = _curve(9000);
      final out = NavRouteReporter.simplify(pts);
      expect(out.length, lessThanOrEqualTo(600));
      expect(out.length, greaterThanOrEqualTo(2));
      double r6(double v) => (v * 1e6).round() / 1e6;
      expect(out.first, [r6(pts.first.longitude), r6(pts.first.latitude)]);
      expect(out.last, [r6(pts.last.longitude), r6(pts.last.latitude)]);
      // 6 decimals at most.
      for (final c in out) {
        expect((c[0] * 1e6).roundToDouble(), closeTo(c[0] * 1e6, 1e-6));
      }
    });

    test('a zigzag that cannot fit is still capped with its ends', () {
      final pts = [
        for (var i = 0; i < 4000; i++)
          LatLng(26.0 + i * 0.0002, -80.1 + (i.isEven ? 0 : 0.002)),
      ];
      final out = NavRouteReporter.simplify(pts);
      expect(out.length, lessThanOrEqualTo(600));
      expect(out.first, [-80.1, 26.0]);
      expect(out.last[1], closeTo(26.0 + 3999 * 0.0002, 1e-6));
    });

    test('a straight dense street becomes its two ends', () {
      final pts = [
        for (var i = 0; i <= 200; i++) LatLng(26.0 + i * 0.00001, -80.1),
      ];
      expect(NavRouteReporter.simplify(pts), [
        [-80.1, 26.0],
        [-80.1, 26.002],
      ]);
    });

    test('keeps the corner of a turn and the far end of a U-turn', () {
      final corner = <LatLng>[
        for (var i = 0; i <= 50; i++) LatLng(26.0, -80.1 + i * 0.0001),
        for (var i = 1; i <= 50; i++) LatLng(26.0 + i * 0.0001, -80.095),
      ];
      final out = NavRouteReporter.simplify(corner);
      expect(out.length, 3);
      expect(out[1], [-80.095, 26.0]);

      final uturn = <LatLng>[
        for (var i = 0; i <= 50; i++) LatLng(26.0, -80.1 + i * 0.0001),
        for (var i = 49; i >= 0; i--) LatLng(26.00005, -80.1 + i * 0.0001),
      ];
      final u = NavRouteReporter.simplify(uturn);
      expect(u.any((c) => c[0] == -80.095), isTrue);
    });

    test('invalid points are dropped; nothing usable = nothing', () {
      expect(
          NavRouteReporter.simplify([
            const LatLng(double.nan, -80.1),
            const LatLng(26.0, -80.1),
          ]),
          isEmpty);
      expect(
          NavRouteReporter.simplify(
              [const LatLng(26.0, -80.1), const LatLng(26.0, -80.1)]),
          isEmpty);
      final out = NavRouteReporter.simplify([
        const LatLng(26.0, -80.1),
        const LatLng(95.0, -80.1),
        const LatLng(26.001, -80.1),
      ]);
      expect(out, [
        [-80.1, 26.0],
        [-80.1, 26.001],
      ]);
    });
  });

  group('report', () {
    test('sends the body the server expects, off the caller path', () async {
      NavRouteReporter.report(
          tripId: 42,
          leg: 'pickup',
          points: _curve(300),
          etaSeconds: 420,
          meters: 2800);
      // Nothing happens inside the call itself.
      expect(sent, isEmpty);
      await _settle(20);
      expect(sent.length, 1);
      final (tripId, body) = sent.single;
      expect(tripId, 42);
      expect(body['leg'], 'pickup');
      expect(body['eta_s'], 420);
      expect(body['meters'], 2800);
      final coords = body['coords'] as List;
      expect(coords.length, inInclusiveRange(2, 600));
      expect((coords.first as List).length, 2);
    });

    test('the same route is sent once', () async {
      final pts = _curve(300);
      NavRouteReporter.report(tripId: 7, leg: 'pickup', points: pts);
      await _settle(20);
      NavRouteReporter.report(tripId: 7, leg: 'pickup', points: List.of(pts));
      await _settle(250);
      expect(sent.length, 1);
      // Its minutes, once known, go once more; the other leg is its own.
      NavRouteReporter.report(
          tripId: 7, leg: 'pickup', points: pts, etaSeconds: 300);
      await _settle(250);
      NavRouteReporter.report(
          tripId: 7, leg: 'pickup', points: pts, etaSeconds: 310);
      await _settle(250);
      expect(sent.length, 2);
      NavRouteReporter.report(tripId: 7, leg: 'dropoff', points: pts);
      await _settle(250);
      expect(sent.length, 3);
    });

    test('a burst is coalesced: the latest wins after the gap', () async {
      NavRouteReporter.report(tripId: 9, leg: 'pickup', points: _curve(100));
      await _settle(10);
      NavRouteReporter.report(
          tripId: 9, leg: 'pickup', points: _curve(100, lat0: 25.90));
      NavRouteReporter.report(
          tripId: 9, leg: 'pickup', points: _curve(100, lat0: 25.80));
      await _settle(20);
      expect(sent.length, 1); // still inside the gap
      await _settle(250);
      expect(sent.length, 2);
      final coords = sent.last.$2['coords'] as List;
      expect((coords.first as List)[1], closeTo(25.80, 1e-6));
    });

    test('never throws, even when the API throws; retries, then stops',
        () async {
      var calls = 0;
      NavRouteReporter.sender = (tripId, body) async {
        calls++;
        throw const SocketException('no network');
      };
      expect(
          () => NavRouteReporter.report(
              tripId: 3, leg: 'dropoff', points: _curve(50)),
          returnsNormally);
      await _settle(800);
      expect(calls, 3); // first try + two retries, then it gives up

      calls = 0;
      NavRouteReporter.sender = (tripId, body) => throw StateError('sync');
      expect(
          () => NavRouteReporter.report(
              tripId: 4, leg: 'dropoff', points: _curve(50)),
          returnsNormally);
      await _settle(800);
      expect(calls, 0);
    });

    test('a refusal (403/409/422) is final, not retried', () async {
      var calls = 0;
      NavRouteReporter.sender = (tripId, body) async {
        calls++;
        return (status: 409, stored: false);
      };
      NavRouteReporter.report(tripId: 5, leg: 'pickup', points: _curve(50));
      await _settle(600);
      expect(calls, 1);
    });

    test('nothing for a heat zone, a bad leg or a single point', () async {
      NavRouteReporter.report(tripId: 0, leg: 'pickup', points: _curve(50));
      NavRouteReporter.report(tripId: 1, leg: 'stop', points: _curve(50));
      NavRouteReporter.report(
          tripId: 1, leg: 'pickup', points: [const LatLng(26, -80)]);
      await _settle(50);
      expect(sent, isEmpty);
    });
  });

  test('the navigation calls the reporter without awaiting it', () {
    final src =
        File('lib/screens/driver/driver_nav_view.dart').readAsStringSync();
    expect(src.contains('NavRouteReporter.report('), isTrue);
    expect(RegExp(r'await\s+NavRouteReporter').hasMatch(src), isFalse);
    expect(RegExp(r'await\s+_reportNavRoute').hasMatch(src), isFalse);
    // Every place the line changes: the prefetched seed, every fetch that
    // lands, and the leg flip / new stop or destination.
    expect(RegExp(r'_reportNavRoute\(').allMatches(src).length,
        greaterThanOrEqualTo(4)); // the definition + 3 call sites
    // A heat-zone drive is not a trip: nothing is sent.
    expect(
        src.contains(
            'if (_zone || widget.tripId <= 0 || _routePts.length < 2) return;'),
        isTrue);
    final rep = File('lib/services/nav_route_reporter.dart').readAsStringSync();
    expect(rep.contains('Timer.run('), isTrue);
    expect(RegExp(r'(?<!debug)print\(').hasMatch(rep), isFalse);
  });

  test('the route upload respects the circuit breaker but never feeds it', () {
    // A panel-only extra must not open the breaker the driver's status,
    // location and accept calls go through (2026-12-14 review).
    final api = File('lib/services/api_service.dart').readAsStringSync().replaceAll('\r\n', '\n');
    final start = api.indexOf('postNavRoute(');
    expect(start, greaterThan(0));
    final end = api.indexOf('\n  }\n', start);
    final body = api.substring(start, end);
    expect(body.contains('_breaker.allowRequest()'), isTrue);
    expect(body.contains('recordResult'), isFalse);
  });
}
