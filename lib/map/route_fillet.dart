import 'dart:math' as math;

import '../models/lat_lng.dart';

/// A route with its corners rounded: the ONE geometry the driver's arrow
/// rides and the navigation line draws (owner 2026-12-14, drawing
/// https://claude.ai/artifact/6dK7Fr3QhmqTdpcF6dg4Yg: "la flecha recorre la
/// esquina en una curva suave sobre la línea… la línea dorada dibuja esa
/// misma curva"). Before, the arrow turned on a curve while the line kept
/// its sharp corner, so through every turn the arrow sat beside the line.
///
/// Each corner that turns [minTurnDegDefault]° or more becomes a quadratic
/// curve from `d` before it to `d` after it, the corner its control point,
/// `d` = min(reach, half of each segment beside it): inside the bend by at
/// most ~0.35·d, and never past the next corner's own curve.
///
/// Local metres around the route's first point (equirectangular), as the
/// rider's follower always used. Every point also carries the arc length of
/// the ORIGINAL route at it ([rawS], haversine metres: the units of
/// RouteSplice and DestBuilding), so the line is still cut where the raw
/// route was cut — the trim behind the car, the stop short of the building.
///
/// Pure (no Flutter, no map).
class FilletedRoute {
  FilletedRoute._(this.refLat, this.refLng, this.kx, this.xs, this.ys,
      this.s, this.rawS);

  /// How far before and after a corner the driver's navigation turns.
  /// 4 m: a crisp corner with only its tip rounded (owner 2026-12-25, on
  /// the drawing https://claude.ai/artifact/SP67Zmu6Kvx4Q6XE6Ni9bT: "no me
  /// gusta la curva… se ve muy curveada" — the 12 m of 2026-12-14 drew a
  /// wide curve that left the street at a tight corner). The arrow still
  /// rides this same line, so it never leaves it. The rider's car keeps its
  /// own 8 m (regla #63).
  static const double navReachM = 4;

  /// A turn under this many degrees keeps its vertex (a slight bend).
  static const double minTurnDegDefault = 8;

  /// Points per rounded corner, both ends included.
  static const int curveSteps = 8;

  /// Points closer than this to the previous one are dropped first.
  static const double dedupeM = 0.5;

  final double refLat, refLng, kx;

  /// The rounded line, local metres east / north of the first point.
  final List<double> xs, ys;

  /// Arc length along the rounded line, local metres.
  final List<double> s;

  /// Arc length of the ORIGINAL route at each rounded point, haversine
  /// metres — monotonic, exact at every kept vertex.
  final List<double> rawS;

  static final FilletedRoute empty =
      FilletedRoute._(0, 0, 1, const [], const [], const [], const []);

  bool get isEmpty => xs.length < 2;

  /// Length of the rounded line, local metres.
  double get length => s.isEmpty ? 0 : s.last;

  List<LatLng>? _points;

  /// The rounded line as coordinates.
  List<LatLng> get points => _points ??= [
        for (var i = 0; i < xs.length; i++) toLatLng(xs[i], ys[i]),
      ];

  LatLng toLatLng(double x, double y) =>
      LatLng(refLat + y / 110540.0, refLng + x / kx);

  /// Rounds [pts]. Non-finite points are skipped; fewer than two usable
  /// points give [empty].
  factory FilletedRoute.of(
    List<LatLng> pts, {
    double reachM = navReachM,
    double minTurnDeg = minTurnDegDefault,
  }) {
    final clean = <LatLng>[
      for (final p in pts)
        if (p.latitude.isFinite && p.longitude.isFinite) p,
    ];
    if (clean.length < 2) return empty;
    final refLat = clean.first.latitude;
    final refLng = clean.first.longitude;
    final kx = 111320.0 * math.cos(refLat * math.pi / 180);
    // The raw route's own arc length, like _routeSOf / DestBuilding.slice.
    final xs = <double>[], ys = <double>[], ks = <double>[];
    var cum = 0.0;
    for (var i = 0; i < clean.length; i++) {
      if (i > 0) cum += _haversineM(clean[i - 1], clean[i]);
      final p = clean[i];
      final x = (p.longitude - refLng) * kx;
      final y = (p.latitude - refLat) * 110540.0;
      if (xs.isNotEmpty &&
          math.sqrt(math.pow(x - xs.last, 2) + math.pow(y - ys.last, 2)) <
              dedupeM) {
        continue;
      }
      xs.add(x);
      ys.add(y);
      ks.add(cum);
    }
    if (xs.length < 2) return empty;
    final ox = <double>[xs.first], oy = <double>[ys.first];
    final os = <double>[ks.first];
    for (var i = 1; i + 1 < xs.length; i++) {
      final ax = xs[i] - xs[i - 1], ay = ys[i] - ys[i - 1];
      final bx = xs[i + 1] - xs[i], by = ys[i + 1] - ys[i];
      final la = math.sqrt(ax * ax + ay * ay);
      final lb = math.sqrt(bx * bx + by * by);
      final cos = ((ax * bx + ay * by) / (la * lb)).clamp(-1.0, 1.0);
      final turn = math.acos(cos) * 180 / math.pi;
      if (turn < minTurnDeg) {
        ox.add(xs[i]);
        oy.add(ys[i]);
        os.add(ks[i]);
        continue;
      }
      // A quadratic curve from `d` before the corner to `d` after it, the
      // corner its control point: inside the bend by at most ~0.35·d.
      final d = math.min(reachM, math.min(la, lb) / 2);
      final p0x = xs[i] - ax / la * d, p0y = ys[i] - ay / la * d;
      final p2x = xs[i] + bx / lb * d, p2y = ys[i] + by / lb * d;
      // The same `d` in the raw route's metres on each side.
      final dIn = d * (ks[i] - ks[i - 1]) / la;
      final dOut = d * (ks[i + 1] - ks[i]) / lb;
      for (var k = 0; k <= curveSteps; k++) {
        final t = k / curveSteps, m = 1 - t;
        ox.add(m * m * p0x + 2 * m * t * xs[i] + t * t * p2x);
        oy.add(m * m * p0y + 2 * m * t * ys[i] + t * t * p2y);
        os.add(ks[i] - dIn + (dIn + dOut) * t);
      }
    }
    ox.add(xs.last);
    oy.add(ys.last);
    os.add(ks.last);
    final s = <double>[0];
    for (var i = 1; i < ox.length; i++) {
      s.add(s.last +
          math.sqrt(math.pow(ox[i] - ox[i - 1], 2) +
              math.pow(oy[i] - oy[i - 1], 2)));
    }
    // Monotonic by construction; guard float noise so the searches hold.
    for (var i = 1; i < os.length; i++) {
      if (os[i] < os[i - 1]) os[i] = os[i - 1];
    }
    return FilletedRoute._(refLat, refLng, kx, ox, oy, s, os);
  }

  /// The rounded line between raw-route arc lengths [from] and [to] (null =
  /// to the end), ends interpolated. Empty when there is nothing between.
  List<LatLng> sliceRaw(double from, double? to) {
    if (isEmpty) return const [];
    final end = to ?? rawS.last;
    if (end <= from) return const [];
    final out = <LatLng>[];
    final a = math.max(from, rawS.first);
    final i0 = _firstAtOrAfter(a);
    if (i0 >= xs.length) return const [];
    if (i0 > 0 && rawS[i0] > a) {
      out.add(_lerpRaw(i0 - 1, i0, a));
    }
    for (var i = i0; i < xs.length; i++) {
      if (rawS[i] > end) {
        if (i > 0) out.add(_lerpRaw(i - 1, i, end));
        break;
      }
      out.add(toLatLng(xs[i], ys[i]));
    }
    return out.length >= 2 ? out : const [];
  }

  /// The point of the rounded line at raw-route arc length [raw] (clamped
  /// to its ends); null when empty.
  LatLng? pointAtRaw(double raw) {
    if (isEmpty) return null;
    if (raw <= rawS.first) return toLatLng(xs.first, ys.first);
    if (raw >= rawS.last) return toLatLng(xs.last, ys.last);
    final i = _firstAtOrAfter(raw);
    if (i <= 0) return toLatLng(xs.first, ys.first);
    return _lerpRaw(i - 1, i, raw);
  }

  /// The nearest point of the rounded line to [p]: its raw-route arc
  /// length, how far [p] is from it (local metres) and the point itself.
  ({double rawS, double distM, LatLng point})? project(LatLng p) {
    if (isEmpty || !p.latitude.isFinite || !p.longitude.isFinite) return null;
    final x = (p.longitude - refLng) * kx, y = (p.latitude - refLat) * 110540.0;
    var best = double.infinity;
    var bi = 0;
    var bt = 0.0;
    for (var i = 0; i + 1 < xs.length; i++) {
      final dx = xs[i + 1] - xs[i], dy = ys[i + 1] - ys[i];
      final l2 = dx * dx + dy * dy;
      final t = l2 == 0
          ? 0.0
          : (((x - xs[i]) * dx + (y - ys[i]) * dy) / l2).clamp(0.0, 1.0);
      final px = xs[i] + dx * t, py = ys[i] + dy * t;
      final d = (x - px) * (x - px) + (y - py) * (y - py);
      if (d < best) {
        best = d;
        bi = i;
        bt = t;
      }
    }
    final px = xs[bi] + (xs[bi + 1] - xs[bi]) * bt;
    final py = ys[bi] + (ys[bi + 1] - ys[bi]) * bt;
    return (
      rawS: rawS[bi] + (rawS[bi + 1] - rawS[bi]) * bt,
      distM: math.sqrt(best),
      point: toLatLng(px, py),
    );
  }

  /// The raw-route arc length at [lineM] haversine metres along [points]
  /// (what DestBuilding measures the rounded line in).
  double rawSAtLineM(double lineM) {
    if (isEmpty) return 0;
    final pts = points;
    var acc = 0.0;
    for (var i = 0; i + 1 < pts.length; i++) {
      final seg = _haversineM(pts[i], pts[i + 1]);
      if (acc + seg >= lineM) {
        final t = seg <= 0 ? 0.0 : ((lineM - acc) / seg).clamp(0.0, 1.0);
        return rawS[i] + (rawS[i + 1] - rawS[i]) * t;
      }
      acc += seg;
    }
    return rawS.last;
  }

  /// Index of the first point whose raw arc length is ≥ [raw].
  int _firstAtOrAfter(double raw) {
    var lo = 0, hi = rawS.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (rawS[mid] < raw) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  LatLng _lerpRaw(int a, int b, double raw) {
    final span = rawS[b] - rawS[a];
    final t = span <= 0 ? 0.0 : ((raw - rawS[a]) / span).clamp(0.0, 1.0);
    return toLatLng(xs[a] + (xs[b] - xs[a]) * t, ys[a] + (ys[b] - ys[a]) * t);
  }

  static double _haversineM(LatLng a, LatLng b) {
    const r = 6371000.0;
    final dLat = (b.latitude - a.latitude) * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final h = math.pow(math.sin(dLat / 2), 2) +
        math.cos(a.latitude * math.pi / 180) *
            math.cos(b.latitude * math.pi / 180) *
            math.pow(math.sin(dLng / 2), 2);
    return 2 * r * math.asin(math.sqrt(h));
  }
}
