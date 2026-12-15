import 'dart:math' as math;

import '../models/lat_lng.dart';
import '../utils/route_splice.dart';
import 'nav_incidents.dart';

/// What the navigation marks on the route besides lights, stops and
/// incidents (owner 2026-12-15, "como Google/Lyft"): where it crosses a
/// railway, and road works. Drawn in the traffic-light badge family
/// (navy disc, white ring — [NavSignBadge.paintHazard]).
enum NavHazardKind { railCrossing, construction }

/// One hazard placed on the route: [at] ON the line, [s] metres along it
/// (haversine, the units of `_trimS` and the signs).
class NavHazard {
  const NavHazard({required this.kind, required this.at, required this.s});

  final NavHazardKind kind;
  final LatLng at;
  final double s;

  @override
  String toString() => 'NavHazard(${kind.name} @ ${s.toStringAsFixed(1)} m)';
}

/// Pure placement rules (no map, no Flutter) — unit-tested in
/// test/nav_hazards_test.dart with real Mapbox answers.
class NavHazards {
  NavHazards._();

  /// A Mapbox intersection flag sits on the route's own geometry; past this
  /// far off the drawn line it belongs to another path.
  static const double directionsSnapM = 15;

  /// How far off the drawn line a tile feature may touch it and still be
  /// the route's own (the signs' rule, `_kSignOnRouteM`): a level crossing
  /// is a node ON the road the car drives.
  static const double tileOnRouteM = 4;

  /// One badge per crossing: Mapbox flags BOTH tracks of a double line
  /// (Hallandale Beach Blvd, live 2026-12-15: two nodes 4 m apart).
  static const double railDedupeM = 30;

  /// One cone per works zone: a construction road is split at every tile
  /// edge, and an incident and the tile often mark the same works.
  static const double constructionDedupeM = 80;

  /// A cone right by an incident badge (a works lane closure is already an
  /// orange incident, a works closure a red one) would stack on it.
  static const double nearIncidentM = 40;

  /// Past its spot by this much the car has passed it (the signs' 5 m).
  static const double passedM = 5;

  /// Tiles are read only this far ahead of the car.
  static const double tileAheadM = 3000;

  // ── From the route answer ───────────────────────────────────────────

  /// Every intersection Mapbox flags `railway_crossing: true` (verified
  /// live 2026-12-15 on `driving-traffic` with steps=true), in route order,
  /// one per crossing ([railDedupeM]).
  static List<LatLng> railCrossingsFromMapboxRoute(Map route) {
    final out = <LatLng>[];
    try {
      for (final leg in route['legs'] as List? ?? const []) {
        if (leg is! Map) continue;
        for (final st in leg['steps'] as List? ?? const []) {
          if (st is! Map) continue;
          for (final i in st['intersections'] as List? ?? const []) {
            if (i is! Map || i['railway_crossing'] != true) continue;
            final loc = i['location'];
            if (loc is! List || loc.length < 2) continue;
            final lon = (loc[0] as num?)?.toDouble();
            final lat = (loc[1] as num?)?.toDouble();
            if (lat == null || lon == null || !lat.isFinite || !lon.isFinite) {
              continue;
            }
            final at = LatLng(lat, lon);
            if (out.any((e) => RouteSplice.haversineM(e, at) < railDedupeM)) {
              continue;
            }
            out.add(at);
          }
        }
      }
    } catch (_) {}
    return out;
  }

  /// Metres from the start of [pts] to every vertex.
  static List<double> cumulative(List<LatLng> pts) {
    final cum = List<double>.filled(pts.length, 0);
    for (var i = 1; i < pts.length; i++) {
      cum[i] = cum[i - 1] + RouteSplice.haversineM(pts[i - 1], pts[i]);
    }
    return cum;
  }

  /// [p] on the route (segments [fromSeg]..[toSeg]): the projected point
  /// and its metres along, or null past [maxM] off the line.
  static NavHazard? snap(
    NavHazardKind kind,
    List<LatLng> route,
    List<double> cum,
    LatLng p, {
    required double maxM,
    int fromSeg = 0,
    int? toSeg,
  }) {
    if (route.length < 2 || cum.length != route.length) return null;
    final last = math.min(toSeg ?? route.length - 2, route.length - 2);
    var best = double.infinity;
    LatLng? bestP;
    var bestS = 0.0;
    for (var i = math.max(0, fromSeg); i <= last; i++) {
      final proj = RouteSplice.projectOnSegment(p, route[i], route[i + 1]);
      final d = RouteSplice.haversineM(proj, p);
      if (d < best) {
        best = d;
        bestP = proj;
        bestS = cum[i] + RouteSplice.haversineM(route[i], proj);
      }
    }
    if (bestP == null || best > maxM) return null;
    return NavHazard(kind: kind, at: bestP, s: bestS);
  }

  /// A plain open construction notice — not a closure (that is a red
  /// incident with its card) and not a lane closure the incident badge
  /// already marks.
  static bool isWorksNotice(NavIncident i) =>
      i.kind == null && i.type == 'construction';

  /// The hazards of one route answer on the line drawn ([route], its
  /// metres [cum]): the railway crossings Mapbox flags and the open works
  /// notices among the [incidents] already placed on that line. Route
  /// order, deduped, none by a shown incident badge.
  static List<NavHazard> forRoute({
    required List<LatLng> route,
    required List<double> cum,
    required List<LatLng> rails,
    required Iterable<NavIncident> incidents,
  }) {
    if (route.length < 2) return const [];
    final fresh = <NavHazard>[
      for (final r in rails)
        if (snap(NavHazardKind.railCrossing, route, cum, r,
                maxM: directionsSnapM)
            case final h?)
          h,
      for (final i in incidents)
        if (isWorksNotice(i))
          NavHazard(kind: NavHazardKind.construction, at: i.at, s: i.s),
    ];
    return merge(const [], fresh, incidents: incidents);
  }

  // ── From the map's own tiles ────────────────────────────────────────

  /// Queried Mapbox Streets v8 `road` features → hazards on the route:
  /// `level_crossing` points ON the line ([tileOnRouteM]) and roads under
  /// `construction` (lines) that touch it, placed where they touch.
  /// Only the stretch from [fromS] to [fromS] + [aheadM] is searched.
  static List<NavHazard> fromTiles(
    Iterable<Map<String?, Object?>?> features, {
    required List<LatLng> route,
    required List<double> cum,
    required double fromS,
    double aheadM = tileAheadM,
  }) {
    if (route.length < 2 || cum.length != route.length) return const [];
    final win = _window(cum, fromS, fromS + aheadM);
    if (win == null) return const [];
    final box = _bbox(route, win.$1, win.$2 + 1, padM: 30);
    final out = <NavHazard>[];
    for (final f in features) {
      if (f == null) continue;
      final props = f['properties'];
      final geom = f['geometry'];
      if (props is! Map || geom is! Map) continue;
      final cls = props['class'];
      final type = geom['type'];
      if (cls == 'level_crossing' && type == 'Point') {
        final p = _pos(geom['coordinates']);
        if (p == null || !box.contains(p)) continue;
        final h = snap(NavHazardKind.railCrossing, route, cum, p,
            maxM: tileOnRouteM, fromSeg: win.$1, toSeg: win.$2);
        if (h != null && h.s >= fromS - passedM) out.add(h);
      } else if (cls == 'construction') {
        for (final line in _lines(type, geom['coordinates'])) {
          final h = _touch(line, route, cum, win, box);
          if (h != null && h.s >= fromS - passedM) out.add(h);
        }
      }
    }
    out.sort((a, b) => a.s.compareTo(b.s));
    return out;
  }

  /// Where a construction line first touches the route window: its points
  /// sampled every ~3 m, the nearest one within [tileOnRouteM].
  static NavHazard? _touch(List<LatLng> line, List<LatLng> route,
      List<double> cum, (int, int) win, _Box box) {
    NavHazard? best;
    var bestD = double.infinity;
    for (var i = 0; i < line.length; i++) {
      final a = line[i];
      final b = i + 1 < line.length ? line[i + 1] : null;
      final n = b == null
          ? 1
          : math.max(1, (RouteSplice.haversineM(a, b) / 3).ceil());
      for (var k = 0; k < n; k++) {
        final t = k / n;
        final p = b == null
            ? a
            : LatLng(a.latitude + (b.latitude - a.latitude) * t,
                a.longitude + (b.longitude - a.longitude) * t);
        if (!box.contains(p)) continue;
        final h = snap(NavHazardKind.construction, route, cum, p,
            maxM: tileOnRouteM, fromSeg: win.$1, toSeg: win.$2);
        if (h == null) continue;
        final d = RouteSplice.haversineM(h.at, p);
        // The nearest contact; on a tie the one first along the route.
        if (d < bestD - 0.5 || (d < bestD + 0.5 && best != null && h.s < best.s)) {
          bestD = d;
          best = h;
        }
      }
    }
    return best;
  }

  // ── The set ─────────────────────────────────────────────────────────

  /// [existing] plus the [fresh] ones that are not already there (by kind:
  /// [railDedupeM] / [constructionDedupeM]) and not by a shown incident
  /// badge ([nearIncidentM]); route order.
  static List<NavHazard> merge(
    List<NavHazard> existing,
    Iterable<NavHazard> fresh, {
    Iterable<NavIncident> incidents = const [],
  }) {
    final shown = [
      for (final i in incidents)
        if (i.shown) i.at,
    ];
    final out = List<NavHazard>.of(existing);
    final sorted = List<NavHazard>.of(fresh)..sort((a, b) => a.s.compareTo(b.s));
    for (final h in sorted) {
      final r = h.kind == NavHazardKind.railCrossing
          ? railDedupeM
          : constructionDedupeM;
      if (out.any((e) =>
          e.kind == h.kind && RouteSplice.haversineM(e.at, h.at) < r)) {
        continue;
      }
      if (h.kind == NavHazardKind.construction &&
          shown.any((p) => RouteSplice.haversineM(p, h.at) < nearIncidentM)) {
        continue;
      }
      out.add(h);
    }
    out.sort((a, b) => a.s.compareTo(b.s));
    return out;
  }

  /// The ones the car has not passed ([trimS] = the erase cursor).
  static List<NavHazard> ahead(Iterable<NavHazard> list, double trimS) => [
        for (final h in list)
          if (h.s >= trimS - passedM) h,
      ];

  // ── Geometry helpers ────────────────────────────────────────────────

  /// Segment indices covering metres [s0]..[s1]; null when empty.
  static (int, int)? _window(List<double> cum, double s0, double s1) {
    if (cum.length < 2) return null;
    var i0 = 0;
    while (i0 < cum.length - 2 && cum[i0 + 1] < s0) {
      i0++;
    }
    var i1 = i0;
    while (i1 < cum.length - 2 && cum[i1 + 1] < s1) {
      i1++;
    }
    return (i0, i1);
  }

  static _Box _bbox(List<LatLng> pts, int from, int to, {double padM = 0}) {
    var s = 90.0, n = -90.0, w = 180.0, e = -180.0;
    for (var i = from; i <= math.min(to, pts.length - 1); i++) {
      final p = pts[i];
      s = math.min(s, p.latitude);
      n = math.max(n, p.latitude);
      w = math.min(w, p.longitude);
      e = math.max(e, p.longitude);
    }
    final dLat = padM / 110540.0;
    final dLng = padM / (111320.0 * math.cos(((s + n) / 2) * math.pi / 180));
    return _Box(s - dLat, n + dLat, w - dLng, e + dLng);
  }

  static LatLng? _pos(Object? c) {
    if (c is! List || c.length < 2) return null;
    final lon = c[0], lat = c[1];
    if (lon is! num || lat is! num) return null;
    final la = lat.toDouble(), lo = lon.toDouble();
    if (!la.isFinite || !lo.isFinite) return null;
    return LatLng(la, lo);
  }

  static List<List<LatLng>> _lines(Object? type, Object? coords) {
    List<LatLng> one(Object? raw) => [
          if (raw is List)
            for (final c in raw)
              if (_pos(c) case final p?) p,
        ];
    if (type == 'LineString') {
      final l = one(coords);
      return l.isEmpty ? const [] : [l];
    }
    if (type == 'MultiLineString' && coords is List) {
      return [
        for (final raw in coords)
          if (one(raw) case final l when l.isNotEmpty) l,
      ];
    }
    return const [];
  }
}

class _Box {
  const _Box(this.s, this.n, this.w, this.e);
  final double s, n, w, e;
  bool contains(LatLng p) =>
      p.latitude >= s && p.latitude <= n && p.longitude >= w && p.longitude <= e;
}
