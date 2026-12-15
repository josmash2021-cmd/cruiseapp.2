import '../models/lat_lng.dart';
import '../utils/route_splice.dart';

/// The incidents the navigation marks on the route (owner 2026-12-14,
/// drawings https://claude.ai/artifact/6WHpcmTZgxWTJwFsyTaLet and
/// https://claude.ai/artifact/UGbzFQrRvTbcPANofmB7e7): the ones that stop
/// or slow the car where it drives. Congestion, construction notices,
/// weather and the rest still ride the route ([NavIncident.kind] null) but
/// get no badge and no card — an open construction notice is drawn as the
/// cone of the sign family instead ([NavIncident.construction], owner
/// 2026-12-15, lib/map/nav_hazards.dart).
///
/// [constructionClosure] (owner 2026-12-15): the road is closed BY works —
/// a `road_closure` whose sub-type or text says construction, or a
/// `construction` notice with `closed: true`. It stops the car like any
/// closure (card, "Evitar"), with its own red works badge.
enum NavIncidentKind {
  accident,
  roadClosure,
  laneRestriction,
  disabledVehicle,
  constructionClosure,
}

/// One Mapbox incident on the route, placed along it.
///
/// Mapbox `driving-traffic` answers them in every route the app already
/// asks for (`routes[].legs[].incidents`, verified live 2026-12-14: "I-95
/// N/B: express lane closed…") — no extra parameter, no extra cost. Each
/// carries the index of its first and last point in its LEG's geometry
/// (checked on a two-leg route: the index restarts at every leg).
class NavIncident {
  const NavIncident({
    required this.id,
    required this.type,
    required this.kind,
    required this.at,
    required this.s,
    required this.endS,
    this.description = '',
    this.impact = '',
    this.lanesBlocked,
    this.closed = false,
    this.lengthM,
    this.roadName = '',
    this.construction = false,
  });

  final String id;

  /// Mapbox's own type ('accident', 'congestion', 'lane_restriction', …).
  final String type;

  /// What the navigation draws for it; null = nothing.
  final NavIncidentKind? kind;

  /// Where it starts, on the route line.
  final LatLng at;

  /// Metres along the route from its first point to [at], and to its end.
  final double s;
  final double endS;

  final String description;
  final String impact;

  /// Lanes it closes, when Mapbox says (`num_lanes_blocked`, else the
  /// length of `lanes_blocked`). Null = not said.
  final int? lanesBlocked;

  /// The road is closed there (`closed`).
  final bool closed;

  /// How long the incident is, metres (`length`), when said.
  final double? lengthM;

  /// The first `affected_road_names` entry ("I 95 North"), or ''.
  final String roadName;

  /// Road works cause it: type `construction`, or a sub-type / text that
  /// says so (Mapbox answers a works lane closure as `lane_restriction`
  /// with `sub_type: CONSTRUCTION`, live 2026-12-15).
  final bool construction;

  /// It gets a badge on the map and a card in the panel.
  bool get shown => kind != null;

  /// The same incident placed on another line (the drawn one kept by a
  /// background fill, or the next leg's copy).
  NavIncident placedAt(LatLng at, double s) => NavIncident(
        id: id,
        type: type,
        kind: kind,
        at: at,
        s: s,
        endS: s + (endS - this.s).clamp(0.0, double.infinity),
        description: description,
        impact: impact,
        lanesBlocked: lanesBlocked,
        closed: closed,
        lengthM: lengthM,
        roadName: roadName,
        construction: construction,
      );
}

class NavIncidents {
  NavIncidents._();

  /// The card shows the nearest one within this far ahead along the route.
  static const double cardRangeM = 2000;

  /// Past its start by this much the car has passed it: badge and card go.
  static const double passedM = 10;

  /// A mapped point outside the incident's own box by more than this
  /// (~200 m) means the index was read against the wrong line: dropped.
  static const double _bboxSlackDeg = 0.002;

  static NavIncidentKind? kindOf(String type) => switch (type) {
        'accident' => NavIncidentKind.accident,
        'road_closure' => NavIncidentKind.roadClosure,
        'lane_restriction' => NavIncidentKind.laneRestriction,
        'disabled_vehicle' => NavIncidentKind.disabledVehicle,
        _ => null,
      };

  /// [kindOf] with the works rule: a closure caused by construction, or a
  /// construction notice that closes the road, is [constructionClosure].
  /// An open construction notice stays null (the cone, not a card).
  static NavIncidentKind? kindFor(String type,
      {bool closed = false, bool construction = false}) {
    if (type == 'road_closure' && construction) {
      return NavIncidentKind.constructionClosure;
    }
    if (type == 'construction' && closed) {
      return NavIncidentKind.constructionClosure;
    }
    return kindOf(type);
  }

  static final RegExp _worksWords =
      RegExp(r'construction|road ?works?|work zone|obras', caseSensitive: false);

  /// Road works cause the incident ([NavIncident.construction]).
  static bool isConstruction(Map raw) {
    final type = (raw['type'] ?? '').toString();
    if (type == 'construction') return true;
    for (final k in const ['sub_type', 'sub_type_description']) {
      final v = raw[k];
      if (v is String && _worksWords.hasMatch(v)) return true;
    }
    // Only a closure reads its text: a lane restriction or an accident
    // "near the construction" is not caused by it.
    if (type == 'road_closure') {
      for (final k in const ['description', 'long_description']) {
        final v = raw[k];
        if (v is String && _worksWords.hasMatch(v)) return true;
      }
    }
    return false;
  }

  /// Every incident of one Mapbox route object (`geometries=geojson`,
  /// `overview=full`), with its place along the route's overview line —
  /// the same vertices, in the same metres, as the step geometry the
  /// navigation draws. Never throws: anything it cannot place is left out.
  static List<NavIncident> fromMapboxRoute(Map<String, dynamic> route) {
    try {
      final coords = route['geometry']?['coordinates'] as List?;
      final legs = route['legs'] as List?;
      if (coords == null || coords.length < 2 || legs == null) return const [];
      final line = <LatLng>[];
      for (final c in coords) {
        if (c is! List || c.length < 2) return const [];
        line.add(LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()));
      }
      // Metres from the start to every vertex.
      final cum = List<double>.filled(line.length, 0);
      for (var i = 1; i < line.length; i++) {
        cum[i] = cum[i - 1] + RouteSplice.haversineM(line[i - 1], line[i]);
      }
      final out = <NavIncident>[];
      final seen = <String>{};
      int? offset = 0;
      for (final legRaw in legs) {
        final leg = legRaw is Map ? legRaw : const {};
        final base = offset;
        final incidents = leg['incidents'];
        if (base != null && incidents is List) {
          for (final raw in incidents) {
            if (raw is! Map) continue;
            final inc = _one(raw, base, line, cum);
            if (inc == null || !seen.add(inc.id)) continue;
            out.add(inc);
          }
        }
        // The next leg's indices start after this leg's segments: the one
        // count every annotation list carries. Without one the later legs'
        // indices cannot be placed — they are left out.
        final n = _legSegments(leg);
        offset = (base == null || n == null) ? null : base + n;
      }
      out.sort((a, b) => a.s.compareTo(b.s));
      return out;
    } catch (_) {
      return const [];
    }
  }

  static int? _legSegments(Map leg) {
    final ann = leg['annotation'];
    if (ann is! Map) return null;
    for (final v in ann.values) {
      if (v is List) return v.length;
    }
    return null;
  }

  static NavIncident? _one(
      Map raw, int base, List<LatLng> line, List<double> cum) {
    final startIdx = raw['geometry_index_start'];
    if (startIdx is! num) return null;
    final i0 = base + startIdx.toInt();
    if (i0 < 0 || i0 >= line.length) return null;
    final endIdx = raw['geometry_index_end'];
    final i1 = endIdx is num
        ? (base + endIdx.toInt()).clamp(i0, line.length - 1)
        : i0;
    final at = line[i0];
    // Its own box, when given, must hold the point it was mapped to.
    final south = raw['south'], north = raw['north'];
    final west = raw['west'], east = raw['east'];
    if (south is num && north is num && west is num && east is num) {
      if (at.latitude < south - _bboxSlackDeg ||
          at.latitude > north + _bboxSlackDeg ||
          at.longitude < west - _bboxSlackDeg ||
          at.longitude > east + _bboxSlackDeg) {
        return null;
      }
    }
    final type = (raw['type'] ?? '').toString();
    final id = (raw['id'] ?? '').toString();
    int? lanes;
    final nlb = raw['num_lanes_blocked'];
    if (nlb is num && nlb > 0) {
      lanes = nlb.toInt();
    } else {
      final lb = raw['lanes_blocked'];
      if (lb is List && lb.isNotEmpty) lanes = lb.length;
    }
    final names = raw['affected_road_names'];
    final len = raw['length'];
    final closed = raw['closed'] == true;
    final works = isConstruction(raw);
    return NavIncident(
      id: id.isEmpty ? '$type@${at.latitude},${at.longitude}' : id,
      type: type,
      kind: kindFor(type, closed: closed, construction: works),
      at: at,
      s: cum[i0],
      endS: cum[i1],
      description: (raw['description'] ?? '').toString(),
      impact: (raw['impact'] ?? '').toString(),
      lanesBlocked: lanes,
      closed: closed,
      lengthM: len is num && len > 0 ? len.toDouble() : null,
      roadName: names is List && names.isNotEmpty ? names.first.toString() : '',
      construction: works,
    );
  }

  /// The car has gone past it.
  static bool passed(NavIncident i, double carS) => carS > i.s + passedM;

  /// The shown incidents still ahead of [carS] (badges on the map).
  static List<NavIncident> ahead(Iterable<NavIncident> list, double carS) => [
        for (final i in list)
          if (i.shown && !passed(i, carS)) i,
      ];

  /// The nearest shown incident ahead within [rangeM] along the route,
  /// skipping [skip] (dismissed ids) — the panel's card.
  static NavIncident? nearestAhead(
    Iterable<NavIncident> list,
    double carS, {
    double rangeM = cardRangeM,
    Set<String> skip = const {},
  }) {
    NavIncident? best;
    for (final i in list) {
      if (!i.shown || skip.contains(i.id) || passed(i, carS)) continue;
      if (i.s - carS > rangeM) continue;
      if (best == null || i.s < best.s) best = i;
    }
    return best;
  }
}
