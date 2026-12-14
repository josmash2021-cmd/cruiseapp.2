import 'dart:math' as math;

import '../models/lat_lng.dart';

/// Geometry helpers for Uber-style partial re-routing.
///
/// When the driver leaves the planned route, only the affected stretch of
/// the polyline should be redrawn: the part already driven keeps its usual
/// treatment (erased behind the car), and the part of the old route past
/// the point where the new route rejoins it stays untouched. This class
/// finds those two cut points and splices the polyline pieces together.
///
/// Pure maths, no Flutter — unit-tested in test/route_splice_test.dart.
class RouteSplice {
  RouteSplice._();

  /// Haversine distance in meters.
  static double haversineM(LatLng a, LatLng b) {
    const r = 6371000.0;
    final dLat = (b.latitude - a.latitude) * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(a.latitude * math.pi / 180) *
            math.cos(b.latitude * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return 2 * r * math.asin(math.sqrt(h));
  }

  /// Closest point to [p] on segment [a]→[b], equirectangular approximation
  /// (cosine-latitude corrected). Accurate to well under a meter at the
  /// distances a route polyline samples the road at.
  static LatLng projectOnSegment(LatLng p, LatLng a, LatLng b) {
    final cosLat = math.cos((a.latitude + b.latitude) / 2 * math.pi / 180);
    final dy = b.latitude - a.latitude;
    final dx = (b.longitude - a.longitude) * cosLat;
    final len2 = dx * dx + dy * dy;
    if (len2 < 1e-12) return a;
    final py = p.latitude - a.latitude;
    final px = (p.longitude - a.longitude) * cosLat;
    final t = ((px * dx + py * dy) / len2).clamp(0.0, 1.0);
    return LatLng(a.latitude + t * dy, a.longitude + t * (b.longitude - a.longitude));
  }

  /// Perpendicular distance from [p] to the closest point on [polyline],
  /// in meters. Segment-projection based — a vertex-only check overestimates
  /// the distance in the middle of long straight segments and would fire
  /// false off-route alerts there.
  static double distanceToPolylineM(List<LatLng> polyline, LatLng p) {
    if (polyline.isEmpty) return double.infinity;
    if (polyline.length == 1) return haversineM(p, polyline.first);
    var best = double.infinity;
    for (var i = 0; i + 1 < polyline.length; i++) {
      final d = haversineM(p, projectOnSegment(p, polyline[i], polyline[i + 1]));
      if (d < best) best = d;
    }
    return best;
  }

  /// Walks [meters] forward along [line] from the projection of [from] and
  /// returns that point with the bearing of the segment it lands on. Clamps
  /// at the end of the line. Null for a line with fewer than two points.
  /// Used to keep the nav arrow on the route through a tunnel (2026-10-29).
  static (LatLng, double)? pointAlong(
      List<LatLng> line, LatLng from, double meters) {
    if (line.length < 2) return null;
    var i = closestSegmentIndex(line, from);
    var p = projectOnSegment(from, line[i], line[i + 1]);
    var left = meters.isFinite && meters > 0 ? meters : 0.0;
    while (true) {
      final b = line[i + 1];
      final seg = haversineM(p, b);
      if (left <= seg || i + 2 >= line.length) {
        final t = seg <= 1e-6 ? 1.0 : (left / seg).clamp(0.0, 1.0);
        final pt = LatLng(p.latitude + (b.latitude - p.latitude) * t,
            p.longitude + (b.longitude - p.longitude) * t);
        return (pt, _bearingDeg(line[i], b));
      }
      left -= seg;
      p = b;
      i++;
    }
  }

  /// [pointAlong] the other way: [meters] BACK along [line] from the
  /// projection of [from], clamped at the start of the line. The nav aim
  /// measures its chord from here (2026-12-12): a window that starts behind
  /// the arrow averages the polyline's little kinks away.
  static LatLng? pointBehind(List<LatLng> line, LatLng from, double meters) {
    if (line.length < 2) return null;
    var i = closestSegmentIndex(line, from);
    var p = projectOnSegment(from, line[i], line[i + 1]);
    var left = meters.isFinite && meters > 0 ? meters : 0.0;
    while (true) {
      final a = line[i];
      final seg = haversineM(p, a);
      if (left <= seg || i == 0) {
        final t = seg <= 1e-6 ? 1.0 : (left / seg).clamp(0.0, 1.0);
        return LatLng(p.latitude + (a.latitude - p.latitude) * t,
            p.longitude + (a.longitude - p.longitude) * t);
      }
      left -= seg;
      p = a;
      i--;
    }
  }

  static double _bearingDeg(LatLng a, LatLng b) {
    final la = a.latitude * math.pi / 180, lb = b.latitude * math.pi / 180;
    final dl = (b.longitude - a.longitude) * math.pi / 180;
    final y = math.sin(dl) * math.cos(lb);
    final x = math.cos(la) * math.sin(lb) - math.sin(la) * math.cos(lb) * math.cos(dl);
    return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
  }

  /// Index i of the segment [i → i+1] of [polyline] whose projection is
  /// closest to [p]. This is the "deviation point": where the driver left
  /// the route.
  static int closestSegmentIndex(List<LatLng> polyline, LatLng p) {
    if (polyline.length < 2) return 0;
    var best = double.infinity;
    var bestIdx = 0;
    for (var i = 0; i + 1 < polyline.length; i++) {
      final d = haversineM(p, projectOnSegment(p, polyline[i], polyline[i + 1]));
      if (d < best) {
        best = d;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  /// Splice [newRoute] into [oldRoute] around the driver's deviation.
  ///
  /// The result is:
  ///   oldRoute[0 … deviation]          (already-driven head — the caller's
  ///                                    erase-behind-the-car keeps hiding it)
  /// + newRoute[0 … rejoin]             (the fresh path from the driver's
  ///                                    off-route position back to the plan)
  /// + oldRoute[rejoinSegment+1 … end]  (the untouched tail)
  ///
  /// The rejoin is the first point of [newRoute] that comes within
  /// [rejoinMeters] of the old route at or past the deviation segment. When
  /// no point qualifies — a genuinely different route — the new route
  /// replaces the old one wholesale, which is also the correct outcome.
  static List<LatLng> splice({
    required List<LatLng> oldRoute,
    required List<LatLng> newRoute,
    required LatLng driverPos,
    double rejoinMeters = 15.0,
    double maxHeadGapMeters = 300.0,
  }) {
    if (newRoute.length < 2) return List.of(oldRoute);
    if (oldRoute.length < 2) return List.of(newRoute);

    final devIdx = closestSegmentIndex(oldRoute, driverPos);

    // The spliced line jumps from the old route straight to
    // newRoute.first (the driver's position). At normal off-route
    // distances the erase-behind-the-car hides that connector; past a
    // few hundred meters (a GPS teleport, a route computed against a
    // stale driver position) the premise of a partial splice is broken
    // and the connector would paint as a long straight line across the
    // map. Replace wholesale then — a full repaint of the fresh road is
    // always correct and can never draw a connector. Legs with no erase
    // at all (the arriving approach) must not splice in the first
    // place; the caller replaces wholesale there.
    //
    // Measured from the driver's PROJECTION on the deviation segment —
    // the true off-route distance — not from the segment's start vertex,
    // which can sit hundreds of meters up the road on sparse polylines.
    final devProj = projectOnSegment(
        newRoute.first, oldRoute[devIdx], oldRoute[devIdx + 1]);
    if (haversineM(devProj, newRoute.first) > maxHeadGapMeters) {
      return List.of(newRoute);
    }

    for (var j = 0; j < newRoute.length; j++) {
      final np = newRoute[j];
      for (var k = devIdx; k + 1 < oldRoute.length; k++) {
        final proj = projectOnSegment(np, oldRoute[k], oldRoute[k + 1]);
        if (haversineM(np, proj) <= rejoinMeters) {
          return <LatLng>[
            ...oldRoute.sublist(0, devIdx + 1),
            ...newRoute.sublist(0, j + 1),
            ...oldRoute.sublist(k + 1),
          ];
        }
      }
    }
    // No rejoin within tolerance — replace completely.
    return List.of(newRoute);
  }
}
