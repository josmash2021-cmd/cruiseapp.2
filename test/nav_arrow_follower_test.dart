import 'dart:io';
import 'dart:math' as math;

import 'package:cruise_app/map/route_follower.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:cruise_app/utils/route_splice.dart';
import 'package:flutter_test/flutter_test.dart';

/// Owner 2026-12-11: "quiero que sea smooth y fluido no delay". Recorded on
/// the real nav view (1 Hz fixes, real time): at the Gulfstream Way corner
/// the camera fell to 1 m/s with the car at 6, then surged to 11 — the dot's
/// straight-line guess overshot the vertex and its projection sat pinned
/// there. The arrow now rides the route with the rider's RouteFollower.
void main() {
  // Real Mapbox geometry: westbound on E Hallandale Beach Blvd, left onto
  // Gulfstream Way.
  const route = [
    LatLng(25.98585, -80.136099),
    LatLng(25.985847, -80.136289),
    LatLng(25.98584, -80.13666),
    LatLng(25.985838, -80.136748),
    LatLng(25.985835, -80.136941),
    LatLng(25.985831, -80.137163),
    LatLng(25.98583, -80.137236),
    LatLng(25.985827, -80.137424),
    LatLng(25.985822, -80.137713),
    LatLng(25.985822, -80.137762),
    LatLng(25.985821, -80.137788),
    LatLng(25.985819, -80.13782),
    LatLng(25.985818, -80.137899),
    LatLng(25.985811, -80.138353),
    LatLng(25.985644, -80.138457),
    LatLng(25.985438, -80.138458),
    LatLng(25.98526, -80.138499),
    LatLng(25.984847, -80.138671),
    LatLng(25.984617, -80.138786),
    LatLng(25.984495, -80.138873),
    LatLng(25.984317, -80.139036),
    LatLng(25.984231, -80.13914),
    LatLng(25.983757, -80.139902),
  ];

  test('through the corner the arrow neither stalls nor surges', () {
    var clock = DateTime(2026, 12, 11, 12);
    final f = RouteFollower(clock: () => clock);
    f.setRoute(route);
    // 11 m/s, braking to 6 for the turn (the corner is ~226 m in), then
    // accelerating again — one fix a second, like the phone.
    const corner = 226.0;
    double v(double s) {
      if (s < corner - 50) return 11;
      if (s < corner) return 11 - 5 * (s - (corner - 50)) / 50;
      if (s < corner + 20) return 6;
      if (s < corner + 94) return 6 + 5 * (s - (corner + 20)) / 74;
      return 11;
    }

    var s = 150.0;
    var nextFix = 0.0;
    var t = 0.0;
    const dt = 1 / 60;
    LatLng? prev;
    final speeds = <(double, double, double)>[]; // (s, drawn m/s, true m/s)
    while (s < 330) {
      if (t >= nextFix - 1e-9) {
        final p = RouteSplice.pointAlong(route, route.first, s)!.$1;
        f.onFix(p.latitude, p.longitude,
            speedMps: v(s),
            timestampMs: clock.millisecondsSinceEpoch.toDouble());
        nextFix += 1;
      }
      clock = clock.add(const Duration(microseconds: 16667));
      f.tick(dt);
      final here = f.position!;
      if (prev != null && t > 3) {
        final m = RouteSplice.haversineM(prev, here);
        speeds.add((s, m / dt, v(s)));
        expect(RouteSplice.distanceToPolylineM(route, here), lessThan(3.5),
            reason: 'on the street: a rounded corner stays inside the lane');
      }
      prev = here;
      s += v(s) * dt;
      t += dt;
    }
    // Over 0.25 s windows, like the recording of the real view.
    final window = (0.25 / dt).round();
    for (var i = window; i < speeds.length; i += window) {
      final chunk = speeds.sublist(i - window, i);
      final drawn = chunk.map((e) => e.$2).reduce((a, b) => a + b) / window;
      final truth = chunk.map((e) => e.$3).reduce((a, b) => a + b) / window;
      expect(drawn, greaterThan(truth * 0.6),
          reason: 'no stall at s=${chunk.first.$1.round()} m '
              '(${drawn.toStringAsFixed(1)} vs ${truth.toStringAsFixed(1)} m/s)');
      expect(drawn, lessThan(truth * 1.45),
          reason: 'no surge at s=${chunk.first.$1.round()} m');
    }
    expect(speeds.map((e) => e.$2).reduce(math.max), lessThan(15));
  });

  test('the nav view draws the arrow with the follower on the route', () {
    final v = File('lib/screens/driver/driver_nav_view.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    final frame = v.substring(v.indexOf('  void _onDotFrame() {'));
    expect(frame.substring(0, 500), contains('_follower.tick(dt);'));
    expect(frame.substring(0, 500).indexOf('_follower.tick(dt);'),
        lessThan(frame.indexOf('_chaseFrame(dt);')),
        reason: 'the follower steps before the camera writes the frame');
    expect(v, contains('final projected = _followedPos ?? snapped;'),
        reason: 'never re-snapped to the polyline (the vertex pin)');
    expect(v, contains('_follower.onFix(fixLL.latitude, fixLL.longitude,'));
    expect(v, contains('_follower.leaveRoute();'),
        reason: 'off the line the dot draws the car');
    expect(v, contains('speedMps: _tunnelSpeed,\n          timestampMs:'),
        reason: 'tunnel mode feeds it too');
  });
}
