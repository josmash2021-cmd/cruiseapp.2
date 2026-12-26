import 'dart:io';
import 'dart:math' as math;

import 'package:cruise_app/map/route_fillet.dart';
import 'package:cruise_app/map/route_follower.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:cruise_app/utils/route_splice.dart';
import 'package:flutter_test/flutter_test.dart';

/// Owner 2026-12-14, drawing https://claude.ai/artifact/6dK7Fr3QhmqTdpcF6dg4Yg
/// ("la flecha recorre la esquina en una curva suave sobre la línea y apunta
/// siempre hacia donde avanza"): the arrow used to point down the new street
/// ~15 m before the corner (a chord to 2 s ahead) while it still moved along
/// the old one — it slid sideways. Now its heading is the tangent of the
/// follower's rounded path, the corners are rounded 12 m before to 12 m
/// after, and the line draws that same curve.
void main() {
  // Real Mapbox geometry: westbound on E Hallandale Beach Blvd past NE 12th
  // Ave, left onto Gulfstream Way (heading 270° → 180°, a 90° turn split
  // over two vertices) — the corner of the approved video.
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

  double arc(double from, double to) {
    var d = (to - from) % 360;
    if (d > 180) d -= 360;
    if (d < -180) d += 360;
    return d;
  }

  double bearingOf(LatLng a, LatLng b) {
    final dx = (b.longitude - a.longitude) *
        111320 *
        math.cos(a.latitude * math.pi / 180);
    final dy = (b.latitude - a.latitude) * 110540;
    return (math.atan2(dx, dy) * 180 / math.pi + 360) % 360;
  }

  test('the driver turns a crisp corner (4 m each side); the rider keeps 8 m', () {
    expect(FilletedRoute.navReachM, 4);
    expect(RouteFollower().cornerReachM, 8, reason: 'regla #63 unchanged');
    final drawn = FilletedRoute.of(route);
    // The corner of Gulfstream Way: the line leaves the raw vertex by at
    // most ~0.35·d, and the curve starts no farther than 12 m before it.
    final vertex = route[13];
    var nearest = double.infinity;
    for (final p in drawn.points) {
      nearest = math.min(nearest, RouteSplice.haversineM(p, vertex));
    }
    expect(nearest, greaterThan(0.5), reason: 'the tip is rounded');
    expect(nearest, lessThan(5.0), reason: 'and stays in the lane');
    for (final p in drawn.points) {
      expect(RouteSplice.distanceToPolylineM(route, p), lessThan(4.5));
    }
    // The raw route's metres survive the rounding: the ends and every cut.
    expect(drawn.rawS.first, 0);
    expect(drawn.rawS.last, closeTo(DestBuilding_lengthM(route), 0.01));
    final cut = drawn.sliceRaw(100, 300);
    expect(RouteSplice.haversineM(cut.first, drawn.pointAtRaw(100)!),
        lessThan(0.01));
    expect(RouteSplice.haversineM(cut.last, drawn.pointAtRaw(300)!),
        lessThan(0.01));
  });

  test('through the 90° corner the arrow points where it moves, on the line',
      () {
    var clock = DateTime(2026, 12, 14, 12);
    final f = RouteFollower(
        clock: () => clock,
        sameClock: true,
        cornerReachM: FilletedRoute.navReachM);
    f.setRoute(route);
    // The line the nav draws, computed on its own by the shared helper.
    final line = FilletedRoute.of(route).points;
    expect(f.route.points.length, line.length,
        reason: 'the follower rides the very geometry the line draws');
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
    var worst = 0.0, worstOff = 0.0, oldWorst = 0.0;
    var minHeading = 360.0, maxHeading = 0.0;
    while (s < 320) {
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
      if (prev != null && t > 3 && RouteSplice.haversineM(prev, here) > 0.02) {
        final motion = bearingOf(prev, here);
        final lead = arc(motion, f.bearing).abs();
        worst = math.max(worst, lead);
        minHeading = math.min(minHeading, f.bearing);
        maxHeading = math.max(maxHeading, f.bearing);
        worstOff =
            math.max(worstOff, RouteSplice.distanceToPolylineM(line, here));
        // What the old aim did here: the chord from 0.8 s behind the arrow
        // to 2 s ahead of it, along the raw route.
        final speed = v(s);
        final ahead = (speed * 2.0).clamp(18.0, 55.0).toDouble();
        final back = (speed * 0.8).clamp(6.0, 18.0).toDouble();
        final front = RouteSplice.pointAlong(route, here, ahead);
        final rear = RouteSplice.pointBehind(route, here, back) ?? here;
        if (front != null) {
          oldWorst = math.max(
              oldWorst, arc(motion, bearingOf(rear, front.$1)).abs());
        }
      }
      prev = here;
      s += v(s) * dt;
      t += dt;
    }
    expect(maxHeading - minHeading, greaterThan(80),
        reason: 'the drive really went through the corner');
    expect(worst, lessThan(10),
        reason: 'the heading never leads (or lags) the motion by more than '
            '~10° through the corner (worst ${worst.toStringAsFixed(1)}°)');
    expect(worstOff, lessThan(1.0),
        reason: 'the arrow stays on the drawn, rounded line '
            '(worst ${worstOff.toStringAsFixed(2)} m)');
    expect(oldWorst, greaterThan(15),
        reason: 'the old 2 s chord pointed down the new street early '
            '(${oldWorst.toStringAsFixed(1)}°) — this is what slid');
  });

  test('the nav draws the arrow heading and the line from the follower', () {
    final v = File('lib/screens/driver/driver_nav_view.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(
        v,
        contains('RouteFollower(sameClock: true, '
            'cornerReachM: FilletedRoute.navReachM)'));
    final aim =
        v.substring(v.indexOf('double? _navAimBearing(LatLng onLine) {'));
    expect(aim.substring(0, 400), contains('return _follower.bearing;'));
    expect(aim.substring(0, 400), isNot(contains('pointAlong')),
        reason: 'no chord to a point ahead: it led the corner');
    expect(v, contains('_followerSteers && _follower.active ? '
        '_follower.bearing : _dot.bearing'));
    expect(v, contains('bearing: _followCamBearing(_arrowBearing),'),
        reason: 'the camera copies the drawn heading: the arrow points up');
    // The line is the follower's own rounded geometry.
    expect(v, contains('return _follower.route;'));
    final draw = v.substring(v.indexOf('Future<void> _drawRoute() async {'));
    expect(draw.substring(0, 1200), contains('_drawnSlice(0, _drawEndS)'));
    final trim = v.substring(v.indexOf('void _trimRouteTo(LatLng pos) {'));
    expect(trim.substring(0, 2400),
        contains('_replaceRouteGeometry(_drawnSlice(s, _drawEndS))'));
    final frame = v.substring(v.indexOf('  void _onDotFrame() {'));
    expect(frame.indexOf('_stepArrowHeading();'),
        lessThan(frame.indexOf('_chaseFrame(dt);')),
        reason: 'the heading steps before the camera writes the frame');
  });
}

// DestBuilding's own length (haversine), the raw route's metres.
// ignore: non_constant_identifier_names
double DestBuilding_lengthM(List<LatLng> pts) {
  var m = 0.0;
  for (var i = 0; i + 1 < pts.length; i++) {
    m += RouteSplice.haversineM(pts[i], pts[i + 1]);
  }
  return m;
}
