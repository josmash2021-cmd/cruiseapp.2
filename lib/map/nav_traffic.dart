import 'dart:convert';
import 'dart:math' as math;

import '../models/lat_lng.dart';
import '../utils/route_splice.dart';
import 'nav_hazards.dart';

/// Traffic on the navigation's route (owner 2026-12-15, "como Google/
/// Lyft"): Mapbox `driving-traffic` answers `annotations=congestion` with
/// one level per segment of the OVERVIEW geometry — like `maxspeed`
/// ([SpeedLimits]) — `low`, `moderate`, `heavy`, `severe` or `unknown`
/// (verified live 2026-12-15: 1,110 levels for 1,111 points on I-95).
/// Moderate is drawn orange, heavy red, severe dark red, over the gold
/// line; low and unknown leave the gold→white line as it is.
enum CongestionLevel { low, moderate, heavy, severe }

/// One stretch of moderate-or-worse traffic, metres along a line.
class CongestionRun {
  const CongestionRun(this.s0, this.s1, this.level);

  final double s0;
  final double s1;
  final CongestionLevel level;

  double get length => s1 - s0;

  @override
  bool operator ==(Object other) =>
      other is CongestionRun &&
      other.s0 == s0 &&
      other.s1 == s1 &&
      other.level == level;

  @override
  int get hashCode => Object.hash(s0, s1, level);

  @override
  String toString() =>
      'CongestionRun(${level.name} ${s0.toStringAsFixed(1)}–${s1.toStringAsFixed(1)})';
}

/// A coloured part of the drawn line.
typedef CongestionPart = ({CongestionLevel level, List<LatLng> pts});

/// The congestion of one route answer: its overview [line], the metres to
/// every vertex ([cum]) and the [runs] worth colouring.
class RouteCongestion {
  const RouteCongestion(this.line, this.cum, this.runs);

  final List<LatLng> line;
  final List<double> cum;
  final List<CongestionRun> runs;

  static const RouteCongestion empty =
      RouteCongestion(<LatLng>[], <double>[], <CongestionRun>[]);

  bool get isEmpty => runs.isEmpty || line.length < 2;

  /// A stretch shorter than this is noise, never a colour.
  static const double minRunM = 5;

  /// The GeoJSON property of each coloured part.
  static const String levelProp = 'c';

  /// Orange / red / dark red (the incident badges' orange and red).
  static const String moderateColor = '#FF9F0A';
  static const String heavyColor = '#FF453A';
  static const String severeColor = '#A4161A';

  /// The layer's `line-color`: one colour per level.
  static const List<Object> colorExpression = [
    'match',
    ['get', levelProp],
    'severe',
    severeColor,
    'heavy',
    heavyColor,
    moderateColor,
  ];

  /// One annotation entry → its level; null = unknown. The word form
  /// (`congestion`) and the number (`congestion_numeric`, 0–100, Mapbox's
  /// own bands: < 40 low, < 60 moderate, < 80 heavy, else severe).
  static CongestionLevel? levelOf(Object? v) {
    if (v is String) {
      return switch (v) {
        'low' => CongestionLevel.low,
        'moderate' => CongestionLevel.moderate,
        'heavy' => CongestionLevel.heavy,
        'severe' => CongestionLevel.severe,
        _ => null,
      };
    }
    if (v is num && v.isFinite && v >= 0) {
      if (v < 40) return CongestionLevel.low;
      if (v < 60) return CongestionLevel.moderate;
      if (v < 80) return CongestionLevel.heavy;
      return CongestionLevel.severe;
    }
    return null;
  }

  /// From one Mapbox route object: every leg's levels joined (legs share
  /// their junction point, so there is one fewer than points — the same
  /// check as [SpeedLimits.fromMapboxRoute]). Empty when anything does not
  /// line up; never throws.
  static RouteCongestion fromMapboxRoute(Map route) {
    try {
      final coords = (route['geometry'] as Map?)?['coordinates'] as List?;
      final legs = route['legs'] as List?;
      if (coords == null || coords.length < 2 || legs == null) return empty;
      final levels = <CongestionLevel?>[];
      for (final leg in legs) {
        final ann = (leg as Map)['annotation'];
        if (ann is! Map) return empty;
        final words = ann['congestion'];
        final numbers = ann['congestion_numeric'];
        final list = words is List
            ? words
            : numbers is List
                ? numbers
                : null;
        if (list == null) return empty;
        levels.addAll(list.map(levelOf));
      }
      if (levels.length != coords.length - 1) return empty;
      final line = <LatLng>[
        for (final c in coords)
          LatLng(((c as List)[1] as num).toDouble(), (c[0] as num).toDouble()),
      ];
      final cum = NavHazards.cumulative(line);
      final runs = runsOf(cum, levels);
      if (runs.isEmpty) return empty;
      return RouteCongestion(line, cum, runs);
    } catch (_) {
      return empty;
    }
  }

  /// Consecutive segments of the same moderate-or-worse level, joined.
  static List<CongestionRun> runsOf(
      List<double> cum, List<CongestionLevel?> levels) {
    final out = <CongestionRun>[];
    CongestionLevel? cur;
    var start = 0.0;
    void close(double end) {
      final c = cur;
      if (c != null && c != CongestionLevel.low && end - start >= minRunM) {
        out.add(CongestionRun(start, end, c));
      }
    }

    for (var i = 0; i < levels.length && i + 1 < cum.length; i++) {
      final l = levels[i];
      if (l != cur) {
        close(cum[i]);
        cur = l;
        start = cum[i];
      }
    }
    close(cum[math.min(levels.length, cum.length - 1)]);
    return out;
  }

  /// The point of [line] at [s] metres.
  static LatLng pointAt(List<LatLng> line, List<double> cum, double s) {
    if (s <= 0) return line.first;
    if (s >= cum.last) return line.last;
    var lo = 0, hi = cum.length - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) >> 1;
      if (cum[mid] <= s) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    final seg = cum[hi] - cum[lo];
    final t = seg <= 0 ? 0.0 : (s - cum[lo]) / seg;
    final a = line[lo], b = line[hi];
    return LatLng(a.latitude + (b.latitude - a.latitude) * t,
        a.longitude + (b.longitude - a.longitude) * t);
  }

  /// How far off [pts] a run's end may land and still be the same road.
  static const double placeMaxM = 15;

  /// The [runs] on another line [pts] (the one the navigation draws), in
  /// ITS metres. The common case is the very answer's step geometry (same
  /// vertices: the same metres); a kept prefetch or an earlier start is
  /// re-found by projection near where it should be — never globally, so a
  /// road the route drives twice is not mixed up. A run whose ends are not
  /// on [pts] is left out (no colour beats a wrong one).
  List<CongestionRun> placeOn(List<LatLng> pts) {
    if (isEmpty || pts.length < 2) return const [];
    final cumP = NavHazards.cumulative(pts);
    // Where this answer's line starts on [pts] (a reroute from the car
    // starts part-way along a kept line).
    var off =
        _locate(pts, cumP, line.first, 0, window: double.infinity) ?? 0.0;
    final out = <CongestionRun>[];
    for (final r in runs) {
      final a = _locate(pts, cumP, pointAt(line, cum, r.s0), r.s0 + off);
      if (a == null) continue;
      off = a - r.s0; // drift corrected as we go
      final b = _locate(pts, cumP, pointAt(line, cum, r.s1), r.s1 + off);
      if (b == null || b - a < minRunM) continue;
      out.add(CongestionRun(a, b, r.level));
    }
    return out;
  }

  /// [p] on [pts] near [expect] metres (± [window], or 60 m + 3 %).
  static double? _locate(
      List<LatLng> pts, List<double> cum, LatLng p, double expect,
      {double? window}) {
    final w = window ?? 60 + expect.abs() * 0.03;
    final lo = expect - w, hi = expect + w;
    var best = double.infinity;
    double? bestS;
    // The first segment that can reach [lo] (binary search: a long route
    // has thousands of points and this runs twice per run).
    var start = 0, end = cum.length - 1;
    while (start < end) {
      final mid = (start + end) >> 1;
      if (cum[mid + 1] < lo) {
        start = mid + 1;
      } else {
        end = mid;
      }
    }
    for (var i = start; i + 1 < pts.length; i++) {
      if (cum[i] > hi) break;
      final proj = RouteSplice.projectOnSegment(p, pts[i], pts[i + 1]);
      final d = RouteSplice.haversineM(proj, p);
      if (d < best) {
        best = d;
        bestS = cum[i] + RouteSplice.haversineM(pts[i], proj);
      }
    }
    return best <= placeMaxM ? bestS : null;
  }

  /// The coloured parts between [from] and [to] (null = to the end),
  /// each cut from the DRAWN line by [slice] (raw metres → the rounded
  /// line's points, `_drawnSlice`), so the colour sits exactly on the
  /// gold line — its corners, its trim, its stop short of the building.
  static List<CongestionPart> visibleParts(
    List<CongestionRun> runs,
    double from,
    double? to,
    List<LatLng> Function(double from, double? to) slice,
  ) {
    final out = <CongestionPart>[];
    for (final r in runs) {
      if (r.s1 <= from) continue;
      if (to != null && r.s0 >= to) break;
      final a = math.max(r.s0, from);
      final b = to == null ? r.s1 : math.min(r.s1, to);
      if (b - a < 1) continue;
      final pts = slice(a, b);
      if (pts.length >= 2) out.add((level: r.level, pts: pts));
    }
    return out;
  }

  /// The parts as one GeoJSON FeatureCollection, level in [levelProp].
  static String geoJson(List<CongestionPart> parts) => jsonEncode({
        'type': 'FeatureCollection',
        'features': [
          for (final part in parts)
            {
              'type': 'Feature',
              'properties': {levelProp: part.level.name},
              'geometry': {
                'type': 'LineString',
                'coordinates': [
                  for (final p in part.pts)
                    if (p.latitude.isFinite && p.longitude.isFinite)
                      [p.longitude, p.latitude],
                ],
              },
            },
        ],
      });

  /// What is drawn changes only when a run starts or stops being cut by
  /// [from]/[to] or one is passed — so the source is written at the line's
  /// cadence while the car drives THROUGH traffic and not at all between
  /// runs.
  static String drawSignature(
      List<CongestionRun> runs, double from, double? to) {
    final b = StringBuffer();
    for (var i = 0; i < runs.length; i++) {
      final r = runs[i];
      if (r.s1 <= from) continue;
      if (to != null && r.s0 >= to) break;
      b.write(i);
      if (r.s0 < from) b.write('<${from.toStringAsFixed(1)}');
      if (to != null && r.s1 > to) b.write('>${to.toStringAsFixed(1)}');
      b.write(',');
    }
    return b.toString();
  }
}

/// What a Mapbox `driving-traffic` answer says about the road besides the
/// incidents: its traffic and its railway crossings. Google/OSRM routes
/// carry [empty].
class NavRouteTraffic {
  const NavRouteTraffic({
    this.congestion = RouteCongestion.empty,
    this.railCrossings = const <LatLng>[],
  });

  final RouteCongestion congestion;
  final List<LatLng> railCrossings;

  static const NavRouteTraffic empty = NavRouteTraffic();

  bool get isEmpty => congestion.isEmpty && railCrossings.isEmpty;

  /// Never throws: anything unreadable is simply not there.
  static NavRouteTraffic fromMapboxRoute(Map route) => NavRouteTraffic(
        congestion: RouteCongestion.fromMapboxRoute(route),
        railCrossings: NavHazards.railCrossingsFromMapboxRoute(route),
      );
}
