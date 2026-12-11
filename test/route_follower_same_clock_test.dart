import 'dart:math' as math;

import 'package:cruise_app/map/route_follower.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:cruise_app/utils/route_splice.dart';
import 'package:flutter_test/flutter_test.dart';

const route = [
  LatLng(25.98585, -80.136099), LatLng(25.985847, -80.136289), LatLng(25.98584, -80.13666),
  LatLng(25.985838, -80.136748), LatLng(25.985835, -80.136941), LatLng(25.985831, -80.137163),
  LatLng(25.98583, -80.137236), LatLng(25.985827, -80.137424), LatLng(25.985822, -80.137713),
  LatLng(25.985822, -80.137762), LatLng(25.985821, -80.137788), LatLng(25.985819, -80.13782),
  LatLng(25.985818, -80.137899), LatLng(25.985811, -80.138353), LatLng(25.985644, -80.138457),
  LatLng(25.985438, -80.138458), LatLng(25.98526, -80.138499), LatLng(25.984847, -80.138671),
  LatLng(25.984617, -80.138786), LatLng(25.984495, -80.138873), LatLng(25.984317, -80.139036),
  LatLng(25.984231, -80.13914), LatLng(25.983757, -80.139902),
];

/// Owner 2026-12-11: "un conductor reportó que había como delay". A phone
/// hands a GPS fix over a few tenths of a second after measuring it; the
/// driver's arrow (RouteFollower with sameClock) counts that age exactly
/// and its guess eases only the silence after the fix ARRIVED — measured on
/// the real nav view the arrow ran 5.3 m (0.6 s) behind the car before.
/// Same drive as the nav: 11 m/s, braking to 6 for the Gulfstream Way
/// corner, GPS ±1.5 m, one fix a second.
(double, double) drive({required bool same, required double lat}) {
  late double gapMean, accMean;
  {
    {
      {
        final rnd = math.Random(7);
        var clock = DateTime(2026, 12, 11, 12);
        final f = RouteFollower(clock: () => clock, sameClock: same);
        f.setRoute(route);
        const corner = 226.0;
        double v(double s) {
          if (s < corner - 50) return 11;
          if (s < corner) return 11 - 5 * (s - (corner - 50)) / 50;
          if (s < corner + 20) return 6;
          if (s < corner + 94) return 6 + 5 * (s - (corner + 20)) / 74;
          return 11;
        }
        var s = 100.0, t = 0.0, nextFix = 0.0;
        const dt = 1 / 60;
        final pending = <(double, LatLng, double, double)>[]; // deliverAt, pos, speed, captureMs
        LatLng? prev; final sp = <double>[]; final lags = <double>[];
        while (s < 420) {
          if (t >= nextFix - 1e-9) {
            final p = RouteSplice.pointAlong(route, route.first, s)!.$1;
            final k = math.cos(p.latitude * math.pi / 180);
            final n = LatLng(p.latitude + (rnd.nextDouble() * 3 - 1.5) / 110540,
                p.longitude + (rnd.nextDouble() * 3 - 1.5) / (111320 * k));
            pending.add((t + lat, n, v(s), clock.millisecondsSinceEpoch.toDouble()));
            nextFix += 1;
          }
          while (pending.isNotEmpty && pending.first.$1 <= t + 1e-9) {
            final q = pending.removeAt(0);
            f.onFix(q.$2.latitude, q.$2.longitude, speedMps: q.$3, timestampMs: q.$4);
          }
          clock = clock.add(const Duration(microseconds: 16667));
          f.tick(dt);
          final here = f.position;
          if (here != null) {
            if (prev != null && t > 4 && (s < 205 || s > 250)) sp.add(RouteSplice.haversineM(prev, here) / dt);
            if (t > 4 && (s < 205 || s > 250)) {
              final truth = RouteSplice.pointAlong(route, route.first, s)!.$1;
              lags.add(RouteSplice.haversineM(truth, here));
            }
            prev = here;
          }
          s += v(s) * dt; t += dt;
        }
        // accel over 0.25 s windows
        const w = 15; final vs = <double>[];
        for (var i = w; i < sp.length; i += w) { vs.add(sp.sublist(i - w, i).reduce((a, b) => a + b) / w); }
        final acc = [for (var i = 1; i < vs.length; i++) (vs[i] - vs[i - 1]).abs() / 0.25];
        gapMean = lags.reduce((a, b) => a + b) / lags.length;
        accMean = acc.reduce((a, b) => a + b) / acc.length;
      }
    }
  }
  return (gapMean, accMean);
}

void main() {
  test('the driver\'s arrow sits on the car though fixes arrive 0.6 s late', () {
    final (gap, acc) = drive(same: true, lat: 0.6);
    expect(gap, lessThan(1.2), reason: 'metres between arrow and car');
    final (_, accNoDelay) = drive(same: true, lat: 0.0);
    expect(acc, lessThan(accNoDelay * 2 + 0.5),
        reason: 'no once-a-second surge: as smooth as with no delay');
  });

  test('the old estimate (the rider\'s, another phone\'s clock) lags it', () {
    final (gap, _) = drive(same: false, lat: 0.6);
    expect(gap, greaterThan(3), reason: 'what the driver felt as delay');
  });
}
