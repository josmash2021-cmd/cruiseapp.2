import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../map/nav_incidents.dart';
import '../map/nav_traffic.dart';
import '../map/speed_limits.dart';
import '../models/lat_lng.dart';
import '../config/mapbox_config.dart';
import 'api_service.dart';

class RouteResult {
  final List<LatLng> points;
  final String distanceText;
  final int distanceMeters;
  final String durationText;
  final String startAddress;
  final String endAddress;

  /// Route duration in seconds from the directions API (includes traffic when
  /// available). Null when the provider did not return a usable value.
  final int? durationSeconds;

  /// Turn-by-turn maneuvers, parsed from the Mapbox response (the only
  /// provider whose steps we decode — Google/OSRM paths leave this empty and
  /// the UI falls back to a generic "follow the route" banner).
  final List<NavStep> steps;

  const RouteResult({
    required this.points,
    required this.distanceText,
    required this.distanceMeters,
    required this.durationText,
    required this.startAddress,
    required this.endAddress,
    this.durationSeconds,
    this.steps = const [],
    this.furniture = const [],
    this.crossings = const [],
    this.estimated = false,
    this.speedLimits = SpeedLimits.empty,
    this.incidents = const [],
    this.traffic = NavRouteTraffic.empty,
  });

  /// The traffic on the route and its railway crossings (Mapbox
  /// `driving-traffic` `congestion` + intersections' `railway_crossing`,
  /// owner 2026-12-15) — the colours over the nav line and the crossbuck
  /// badges. Google/OSRM routes carry none.
  final NavRouteTraffic traffic;

  /// The posted speed limit along the route (Mapbox `maxspeed`; others and
  /// unknown streets = none) — the sign above the nav's mph box.
  final SpeedLimits speedLimits;

  /// The traffic incidents on the route (Mapbox `driving-traffic` legs'
  /// `incidents`, owner 2026-12-14), each placed along [points] in route
  /// order. Google/OSRM routes and other profiles carry none.
  final List<NavIncident> incidents;

  /// Every intersection the route passes through, in route order (Mapbox
  /// only): a stop sign only counts at or just before one of these, in the
  /// driver's direction — see [DirectionsService.parseTileSigns].
  final List<LatLng> crossings;

  /// Traffic lights / stop signs along the route, parsed from the Mapbox
  /// Directions intersections (the same data the Navigation SDK uses for
  /// its on-map icons). Google/OSRM routes carry none — an empty list.
  final List<NavFurniture> furniture;

  /// True only for the instant straight-line placeholder from
  /// [getEstimatedRoute]. The booking map used to tell it apart from the
  /// real route by point count (estimate=2, real≥3) — a stop makes the
  /// estimate 3 points too, and without this flag the placeholder got
  /// drawn as the FINAL route and the real road geometry never replaced
  /// it (user report: "los dibuja recto").
  final bool estimated;
}

/// A traffic signal or stop sign on the route. [isStopSign] false = traffic
/// light, true = stop sign (when both flags come set, the light wins).
typedef NavFurniture = ({LatLng at, bool isStopSign});

/// One turn-by-turn maneuver from a Mapbox Directions step.
///
/// One lane of the road just before a maneuver, left to right as the
/// driver sees them (Mapbox `intersections[0].lanes` of the step). [valid]
/// is true for a lane that makes the maneuver; [validIndication] says which
/// of its arrows is the one to follow ("right" on a "straight + right"
/// lane). Owner 2026-12-25: "que no se equivoquen de línea y salida".
class NavLane {
  const NavLane({
    required this.indications,
    required this.valid,
    this.validIndication = '',
  });

  final List<String> indications;
  final bool valid;
  final String validIndication;

  /// The arrow to draw in gold on a valid lane.
  String get goldIndication => validIndication.isNotEmpty
      ? validIndication
      : (indications.isNotEmpty ? indications.first : 'straight');

  /// Lanes of a Mapbox step, or none: anything malformed gives an empty
  /// list (the row simply does not show), never a throw.
  static List<NavLane> parse(Object? step) {
    try {
      if (step is! Map) return const [];
      final inter = step['intersections'];
      if (inter is! List || inter.isEmpty) return const [];
      final first = inter.first;
      if (first is! Map) return const [];
      final raw = first['lanes'];
      if (raw is! List || raw.isEmpty) return const [];
      final out = <NavLane>[];
      for (final l in raw) {
        if (l is! Map) return const [];
        final ind = l['indications'];
        final list = <String>[
          if (ind is List)
            for (final i in ind)
              if (i is String && i.isNotEmpty && i != 'none') i,
        ];
        out.add(NavLane(
          indications: list.isEmpty ? const ['straight'] : list,
          valid: l['valid'] == true,
          validIndication: l['valid_indication'] is String
              ? l['valid_indication'] as String
              : '',
        ));
      }
      // A row with no lane to take, or with every lane good, says nothing.
      final good = out.where((l) => l.valid).length;
      if (good == 0 || good == out.length || out.length > 7) return const [];
      return List.unmodifiable(out);
    } catch (_) {
      return const [];
    }
  }
}

/// The maneuver happens AT [location] and turns onto the street [name];
/// [distanceMeters]/[durationSeconds] measure the step that begins there.
/// Type and modifier travel separately (instead of a precomposed string)
/// so the nav bar can pick an icon without re-parsing text.
class NavStep {
  final String maneuverType; // 'turn', 'depart', 'arrive', 'roundabout', ...
  final String modifier;     // 'left', 'sharp right', 'uturn', '' ...
  final LatLng location;
  final String name;
  final double distanceMeters;
  final int durationSeconds;
  final String instruction;

  /// The freeway exit number from Mapbox's structured `maneuver.exit` — the
  /// exact one, not the regex-parsed one (user spec 2026-09-30: "Salida
  /// 155, el numero correcto"). Empty when the maneuver is not an exit or
  /// the provider carries none (Google/OSRM).
  final String exitNumber;

  /// The lanes at the maneuver (empty when the map has none there).
  final List<NavLane> lanes;

  /// What the road sign says at an exit or a fork ("Miami International
  /// Airport"), the first of Mapbox's `destinations`. Empty with none.
  final String destinations;

  const NavStep({
    required this.maneuverType,
    required this.modifier,
    required this.location,
    required this.name,
    required this.distanceMeters,
    required this.durationSeconds,
    required this.instruction,
    this.exitNumber = '',
    this.lanes = const [],
    this.destinations = '',
  });
}

/// Which maneuver the driver is heading for, and how far away it is.
///
/// Advance rule: the current maneuver is the first one not yet passed. It
/// counts as passed when the driver gets within 25 m of its location, or
/// ends up more than 40 m BEYOND it along the direction of travel (a turn
/// taken from the far lane never enters the 25 m ring, and without the
/// overshoot rule the bar would keep pointing back at it).
class NavProgress {
  NavProgress(List<NavStep> steps) : steps = List.unmodifiable(steps);

  final List<NavStep> steps;

  /// Index of the maneuver the driver is driving TOWARD. Starts at 1:
  /// step 0 is 'depart' at the origin, which is behind by definition.
  int _nextIdx = 1;

  static const _arriveRadiusM = 25.0;
  static const _overshootM = 40.0;

  NavStep? get current =>
      _nextIdx < steps.length ? steps[_nextIdx] : null;

  NavStep? get then =>
      _nextIdx + 1 < steps.length ? steps[_nextIdx + 1] : null;

  bool get hasSteps => steps.length > 1;

  double distanceToCurrentMeters(LatLng driverPos) {
    final step = current;
    if (step == null) return 0;
    return _haversineMeters(driverPos, step.location);
  }

  void update(LatLng driverPos) {
    while (_nextIdx < steps.length) {
      final loc = steps[_nextIdx].location;
      final d = _haversineMeters(driverPos, loc);
      if (d <= _arriveRadiusM) {
        _nextIdx++;
        continue;
      }
      if (d > _overshootM && _isBeyond(driverPos, _nextIdx)) {
        _nextIdx++;
        continue;
      }
      break;
    }
  }

  /// True when the driver is past the maneuver point, measured along the
  /// incoming travel direction (previous maneuver → this one). Equirectangular
  /// meters — plenty at this scale.
  bool _isBeyond(LatLng driverPos, int idx) {
    final loc = steps[idx].location;
    final prev = steps[idx - 1].location;
    final cosLat = math.cos(loc.latitude * math.pi / 180.0);
    final dirX = (loc.longitude - prev.longitude) * 111320.0 * cosLat;
    final dirY = (loc.latitude - prev.latitude) * 110540.0;
    final len = math.sqrt(dirX * dirX + dirY * dirY);
    if (len < 1e-6) return false;
    final toDriverX =
        (driverPos.longitude - loc.longitude) * 111320.0 * cosLat;
    final toDriverY = (driverPos.latitude - loc.latitude) * 110540.0;
    // Projection of (driver − maneuver) onto the travel direction: positive
    // and large means the point is already behind the car.
    return (toDriverX * dirX + toDriverY * dirY) / len > _overshootM;
  }

  static double _haversineMeters(LatLng a, LatLng b) {
    const r = 6371000.0;
    final dLat = (b.latitude - a.latitude) * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final s = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(a.latitude * math.pi / 180) *
            math.cos(b.latitude * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return r * 2 * math.atan2(math.sqrt(s), math.sqrt(1 - s));
  }
}


class DistanceEstimate {
  final double miles;
  final String durationText;

  const DistanceEstimate({required this.miles, required this.durationText});
}

/// One point of Google's traffic corridor (owner 2026-12-15): a place on
/// Google's fastest-with-traffic route, with the direction of travel there
/// ([bearing], so Mapbox never snaps it to the opposite carriageway) and
/// the [leg] it belongs to (0 = origin → first stop).
class CorridorVia {
  final LatLng at;
  final int? bearing;
  final int leg;
  const CorridorVia(this.at, {this.bearing, this.leg = 0});
}

/// Google's road choice for a driver navigation route, from
/// `POST /routing/traffic-corridor`: Mapbox draws the route through [via]
/// as SILENT waypoints. [distanceMeters]/[durationSeconds] are Google's,
/// used only to reject a Mapbox answer that went somewhere else.
class TrafficCorridor {
  final List<CorridorVia> via;
  final int? distanceMeters;
  final int? durationSeconds;
  const TrafficCorridor(
      {required this.via, this.distanceMeters, this.durationSeconds});

  /// The server's answer, or null when it is not usable.
  static TrafficCorridor? fromJson(Map<String, dynamic>? m) {
    if (m == null || m['available'] != true) return null;
    final raw = m['via'];
    if (raw is! List) return null;
    num? n(Object? x) => x is num && x.isFinite ? x : null;
    final via = <CorridorVia>[];
    for (final v in raw) {
      if (v is! Map) continue;
      final lat = n(v['lat'])?.toDouble();
      final lng = n(v['lng'])?.toDouble();
      if (lat == null || lng == null) continue;
      if (lat.abs() > 90 || lng.abs() > 180) continue;
      final leg = n(v['leg'])?.toInt() ?? 0;
      if (leg < 0) continue;
      via.add(CorridorVia(LatLng(lat, lng),
          bearing: n(v['bearing'])?.round(), leg: leg));
    }
    return TrafficCorridor(
      via: via,
      distanceMeters: n(m['distance_m'])?.toInt(),
      durationSeconds: n(m['duration_s'])?.toInt(),
    );
  }
}

class DirectionsService {
  final String apiKey;
  DirectionsService(this.apiKey);

  // ── Google traffic corridor (owner 2026-12-15) ─────────────────────────
  // Google's live traffic in Miami picks better roads than Mapbox's; Mapbox
  // keeps drawing the route (steps/voice, maxspeed, lights/stops,
  // incidents). Only the driver navigation opts in (getRoute
  // trafficCorridor: true) — one server call per route computation, never
  // for rider quotes. Until the owner enables the API on the server key the
  // server answers `available: false` and this stays off for 10 minutes.

  /// The server call (replaced in tests). Null = no answer in time.
  static Future<Map<String, dynamic>?> Function(Map<String, dynamic> body)
      corridorRequest = ApiService.trafficCorridor;

  static const corridorTimeout = Duration(milliseconds: 2500);

  /// Mapbox snaps a via point only to a road within this many metres
  /// (farther = NoSegment and the plain route instead).
  static const corridorViaRadiusM = 25;

  static DateTime? _corridorOffUntil;

  /// Tests: forget a remembered "off".
  @visibleForTesting
  static void resetCorridor() => _corridorOffUntil = null;

  /// Google's corridor from origin to destination (through [waypoints], the
  /// rider's stops), or null — unavailable, denied, slow or no via points.
  static Future<TrafficCorridor?> fetchTrafficCorridor({
    required LatLng origin,
    required LatLng destination,
    List<LatLng>? waypoints,
    double? headingDeg,
  }) async {
    final now = DateTime.now();
    final off = _corridorOffUntil;
    if (off != null && now.isBefore(off)) return null;
    Map<String, dynamic> pt(LatLng p) => {'lat': p.latitude, 'lng': p.longitude};
    Map<String, dynamic>? m;
    try {
      m = await corridorRequest({
        'origin': pt(origin),
        'destination': pt(destination),
        if (waypoints != null && waypoints.isNotEmpty)
          'waypoints': [for (final w in waypoints) pt(w)],
        if (headingDeg != null && headingDeg.isFinite) 'heading': headingDeg,
      }).timeout(corridorTimeout); // a late answer = TimeoutException → null
    } catch (_) {
      m = null;
    }
    if (m == null) {
      // A slow or unreachable server: a minute of plain Mapbox routes, so
      // the next reroutes never wait 2.5 s for nothing.
      _corridorOffUntil = now.add(const Duration(minutes: 1));
      return null;
    }
    if (m['available'] != true) {
      final reason = m['reason'];
      if (reason == 'denied' || reason == 'no_key') {
        _corridorOffUntil = now.add(const Duration(minutes: 10));
      } else if (reason == 'rate_limited' || reason == 'throttled') {
        _corridorOffUntil = now.add(const Duration(minutes: 1));
      }
      return null;
    }
    final c = TrafficCorridor.fromJson(m);
    return (c == null || c.via.isEmpty) ? null : c;
  }

  /// The Mapbox coordinate chain with Google's via points in route order:
  /// origin, leg-0 vias, stop 1, leg-1 vias, …, destination. [stopIdx] are
  /// the indices of the REAL points (origin, stops, destination) — the
  /// Mapbox `waypoints` list; every other coordinate is silent (no leg, no
  /// arrival step). [viaBearing] has one entry per coordinate (null for a
  /// real point).
  static ({List<LatLng> coords, List<int> stopIdx, List<int?> viaBearing})
      corridorChain({
    required LatLng origin,
    required LatLng destination,
    List<LatLng>? waypoints,
    required List<CorridorVia> via,
  }) {
    final stops = waypoints ?? const <LatLng>[];
    final coords = <LatLng>[origin];
    final stopIdx = <int>[0];
    final bearing = <int?>[null];
    for (var leg = 0; leg <= stops.length; leg++) {
      for (final v in via) {
        if (v.leg != leg) continue;
        coords.add(v.at);
        bearing.add(v.bearing);
      }
      coords.add(leg < stops.length ? stops[leg] : destination);
      stopIdx.add(coords.length - 1);
      bearing.add(null);
    }
    return (coords: coords, stopIdx: stopIdx, viaBearing: bearing);
  }

  /// `&waypoints=…&bearings=…&radiuses=…` for a corridor chain — every list
  /// as long as Mapbox requires: `waypoints` = the real points only,
  /// `bearings` and `radiuses` = one entry per coordinate. The origin keeps
  /// its own heading (±45°) when the car is moving; via points carry
  /// Google's direction of travel (±45°) and a 25 m snap radius.
  static String mapboxSilentViaParams(
    ({List<LatLng> coords, List<int> stopIdx, List<int?> viaBearing}) chain, {
    double? originHeadingDeg,
  }) {
    final n = chain.coords.length;
    final real = chain.stopIdx.toSet();
    final bearings = <String>[];
    final radiuses = <String>[];
    for (var i = 0; i < n; i++) {
      if (i == 0 && originHeadingDeg != null && originHeadingDeg.isFinite) {
        bearings.add('${((originHeadingDeg % 360) + 360).round() % 360},45');
      } else if (!real.contains(i) && chain.viaBearing[i] != null) {
        bearings.add('${((chain.viaBearing[i]! % 360) + 360) % 360},45');
      } else {
        bearings.add('');
      }
      radiuses.add(real.contains(i) ? 'unlimited' : '$corridorViaRadiusM');
    }
    final hasBearing = bearings.any((b) => b.isNotEmpty);
    return '&waypoints=${chain.stopIdx.join(';')}'
        '${hasBearing ? '&bearings=${bearings.join(';')}' : ''}'
        '&radiuses=${radiuses.join(';')}';
  }

  /// A Mapbox route drawn through Google's corridor is only used when it
  /// really is Google's road: no longer than Google's by more than 15 % +
  /// 300 m, not 50 % + 2 min slower, and no extra arrival (a via that
  /// became a stop). A via snapped onto the wrong road shows up as a loop —
  /// the plain Mapbox route then, as before.
  static bool corridorRouteAcceptable(RouteResult r, TrafficCorridor c,
      {int stops = 0}) {
    if (r.points.length < 2) return false;
    final gm = c.distanceMeters;
    if (gm != null && gm > 0 && r.distanceMeters > gm * 1.15 + 300) {
      return false;
    }
    final gs = c.durationSeconds;
    final ms = r.durationSeconds;
    if (gs != null && gs > 0 && ms != null && ms > gs * 1.5 + 120) {
      return false;
    }
    final arrivals = r.steps.where((s) => s.maneuverType == 'arrive').length;
    return arrivals <= stops + 1;
  }

  /// Mapbox through Google's corridor, or null (no corridor, Mapbox failed,
  /// or its answer went somewhere else) — the caller then does exactly what
  /// it did before the corridor existed.
  Future<RouteResult?> _corridorRoute({
    required LatLng origin,
    required LatLng destination,
    String? language,
    List<LatLng>? waypoints,
    double? originHeadingDeg,
    required Duration mapboxTimeout,
  }) async {
    final c = await fetchTrafficCorridor(
        origin: origin,
        destination: destination,
        waypoints: waypoints,
        headingDeg: originHeadingDeg);
    if (c == null) return null;
    // Mapbox takes 25 coordinates at most.
    if (2 + (waypoints?.length ?? 0) + c.via.length > 25) return null;
    final r = await _requestMapboxRoute(
            origin: origin,
            destination: destination,
            language: language,
            waypoints: waypoints,
            originHeadingDeg: originHeadingDeg,
            via: c.via)
        .timeout(mapboxTimeout, onTimeout: () => null);
    if (r == null) {
      debugPrint('[Route] corridor: Mapbox gave no route — plain route');
      return null;
    }
    if (!corridorRouteAcceptable(r, c, stops: waypoints?.length ?? 0)) {
      debugPrint('[Route] corridor: Mapbox ${r.distanceMeters} m / '
          '${r.durationSeconds} s vs Google ${c.distanceMeters} m / '
          '${c.durationSeconds} s — plain route');
      return null;
    }
    debugPrint('[Route] corridor: Google road, Mapbox drawn '
        '(${c.via.length} via, ${r.points.length} points)');
    return r;
  }

  /// True when [next] leaves [current]'s line anywhere by more than
  /// [toleranceM] — the same length does not mean the same road (a fresh
  /// plan on a parallel street must replace the drawn line, or its steps
  /// would name streets the line does not take).
  static bool routesDiverge(List<LatLng> current, List<LatLng> next,
      {double toleranceM = 40}) {
    if (current.length < 2 || next.length < 2) return true;
    const mLat = 110540.0;
    final mLng = 111320.0 * math.cos(current.first.latitude * math.pi / 180);
    // ≤ 200 samples of [next], about every 50 m.
    final samples = <LatLng>[];
    var acc = 0.0;
    samples.add(next.first);
    for (var i = 1; i < next.length; i++) {
      acc += _haversineMeters(next[i - 1], next[i]);
      if (acc >= 50) {
        samples.add(next[i]);
        acc = 0;
      }
    }
    samples.add(next.last);
    final stride = (samples.length / 200).ceil().clamp(1, 1 << 20);
    for (var k = 0; k < samples.length; k += stride) {
      final p = samples[k];
      var best = double.infinity;
      for (var i = 0; i + 1 < current.length && best > toleranceM; i++) {
        final ax = (current[i].longitude - p.longitude) * mLng;
        final ay = (current[i].latitude - p.latitude) * mLat;
        final bx = (current[i + 1].longitude - p.longitude) * mLng;
        final by = (current[i + 1].latitude - p.latitude) * mLat;
        final dx = bx - ax;
        final dy = by - ay;
        final len2 = dx * dx + dy * dy;
        var t = len2 < 1e-9 ? 0.0 : -(ax * dx + ay * dy) / len2;
        t = t.clamp(0.0, 1.0);
        final x = ax + dx * t;
        final y = ay + dy * t;
        final d = math.sqrt(x * x + y * y);
        if (d < best) best = d;
      }
      if (best > toleranceM) return true;
    }
    return false;
  }

  // In-memory route cache: same origin+destination = instant hit
  // LRU eviction: max 50 entries; oldest accessed entry is removed when full.
  static const _cacheMaxSize = 50;
  static final Map<String, RouteResult> _routeCache = {};
  static final Map<String, Map<String, DistanceEstimate>> _distanceCache = {};
  static const _cacheMaxAge = Duration(minutes: 5);
  static final Map<String, DateTime> _cacheTimes = {};
  /// Tracks last-access time for LRU eviction.
  static final Map<String, DateTime> _cacheAccessTimes = {};

  /// Clear all cached routes (call on logout or location change)
  static void clearCache() {
    _routeCache.clear();
    _distanceCache.clear();
    _cacheTimes.clear();
    _cacheAccessTimes.clear();
  }

  String _cacheKey(LatLng a, LatLng b, String profile,
          [String? language, List<LatLng>? waypoints]) =>
      '${profile}_${language ?? ''}_${a.latitude.toStringAsFixed(3)},${a.longitude.toStringAsFixed(3)}_'
      '${b.latitude.toStringAsFixed(3)},${b.longitude.toStringAsFixed(3)}'
      // A route with a stop is a different route — never serve the
      // stop-less cache entry to a booking that has one (or vice versa).
      '${waypoints == null || waypoints.isEmpty ? '' : '_via_${waypoints.map((w) => '${w.latitude.toStringAsFixed(3)},${w.longitude.toStringAsFixed(3)}').join(';')}'}';

  /// Mapbox `bearings`: the origin's heading ±45°, nothing for the other
  /// [coords] − 1 points ("270,45;;"). Empty without a usable heading.
  static String mapboxBearingsParam(double? headingDeg, int coords) {
    if (headingDeg == null || !headingDeg.isFinite || coords < 2) return '';
    final h = ((headingDeg % 360) + 360).round() % 360;
    return '&bearings=${['$h,45', for (var i = 1; i < coords; i++) ''].join(';')}';
  }

  bool _isCacheValid(String key) {
    final t = _cacheTimes[key];
    return t != null && DateTime.now().difference(t) < _cacheMaxAge;
  }

  Future<Map<String, DistanceEstimate>> getDistanceEstimates({
    required LatLng origin,
    required List<LatLng> destinations,
  }) async {
    if (destinations.isEmpty) return {};

    final destinationsParam = destinations
        .map((point) => '${point.latitude},${point.longitude}')
        .join('|');

    final uri =
        Uri.https('maps.googleapis.com', '/maps/api/distancematrix/json', {
          'origins': '${origin.latitude},${origin.longitude}',
          'destinations': destinationsParam,
          'mode': 'driving',
          'units': 'imperial',
          'key': apiKey,
        });

    final res = await http.get(uri).timeout(const Duration(seconds: 5));
    final data = jsonDecode(res.body);
    if (data['status'] != 'OK') return {};

    final rows = data['rows'] as List?;
    if (rows == null || rows.isEmpty) return {};

    final elements = rows.first['elements'] as List?;
    if (elements == null) return {};

    final result = <String, DistanceEstimate>{};
    for (var i = 0; i < destinations.length && i < elements.length; i++) {
      final element = elements[i];
      if (element['status'] != 'OK') continue;

      final meters = (element['distance']?['value'] as num?)?.toDouble();
      final durationText = element['duration']?['text']?.toString();
      if (meters == null || durationText == null || durationText.isEmpty) {
        continue;
      }

      result[_pointKey(destinations[i])] = DistanceEstimate(
        miles: meters / 1609.344,
        durationText: durationText,
      );
    }

    return result;
  }

  /// Get the raw Directions API response (for turn-by-turn parsing).
  /// Returns the full JSON map with 'status', 'routes', etc.
  Future<Map<String, dynamic>?> getRawDirectionsResponse({
    required LatLng origin,
    required LatLng destination,
  }) async {
    return _requestDirectionsWithFallbacks(
      origin: origin,
      destination: destination,
    );
  }

  /// Get raw OSRM response with steps for turn-by-turn fallback.
  Future<Map<String, dynamic>?> getRawOsrmResponse({
    required LatLng origin,
    required LatLng destination,
  }) async {
    try {
      final path =
          '/route/v1/driving/${origin.longitude},${origin.latitude};${destination.longitude},${destination.latitude}';
      final uri = Uri.https('router.project-osrm.org', path, {
        'overview': 'full',
        'alternatives': 'false',
        'steps': 'true',
        'geometries': 'polyline',
      });
      final res = await http.get(uri).timeout(const Duration(seconds: 6));
      final data = jsonDecode(res.body);
      if (data is! Map<String, dynamic>) return null;
      if (data['code']?.toString().toUpperCase() != 'OK') return null;
      return data;
    } catch (_) {
      return null;
    }
  }

  /// Get raw Mapbox response with steps for turn-by-turn fallback.
  Future<Map<String, dynamic>?> getRawMapboxResponse({
    required LatLng origin,
    required LatLng destination,
    String? language,
  }) async {
    try {
      final url = Uri.parse(
        'https://api.mapbox.com/directions/v5/mapbox/driving/'
        '${origin.longitude},${origin.latitude};${destination.longitude},${destination.latitude}'
        '?geometries=geojson&overview=full&steps=true&annotations=maxspeed'
        '${language != null ? '&language=$language' : ''}'
        '&access_token=${MapboxConfig.accessToken}',
      );
      final res = await http.get(url).timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body);
      if (data is! Map<String, dynamic>) return null;
      return data;
    } catch (_) {
      return null;
    }
  }

  /// Mapbox-only maneuvers for a route the parallel race already drew from
  /// another provider (user report 2026-09-17): Google/OSRM wins arrive with
  /// EMPTY steps and the nav bar falls back to a bare "Follow the route"
  /// forever. This fills just the steps — and the traffic-light/stop-sign
  /// furniture riding the same intersections (2026-09-19). Null on any
  /// failure — the caller keeps navigating with no steps.
  Future<
      ({
        List<NavStep> steps,
        List<NavFurniture> furniture,
        List<LatLng> crossings,
      })?> getSteps({
    required LatLng origin,
    required LatLng destination,
    String? language,
  }) async {
    final data = await getRawMapboxResponse(
        origin: origin, destination: destination, language: language);
    if (data == null) return null;
    final routes = data['routes'] as List?;
    if (routes == null || routes.isEmpty) return null;
    final route = routes[0] as Map<String, dynamic>;
    return (
      steps: _parseMapboxSteps(route),
      furniture: _parseMapboxFurniture(route),
      crossings: _parseMapboxCrossings(route),
    );
  }

  /// [profile] is the Mapbox/Google travel mode ('driving', 'walking', …).
  /// It is part of the cache key — a walking guide must never be served a
  /// cached driving route.
  Future<RouteResult?> getRoute({
    required LatLng origin,
    required LatLng destination,
    String profile = 'driving',
    // Fast lane (nav reroutes, user report 2026-09-19): the normal race
    // waits for ALL THREE providers (up to 8 s) even when one answered
    // long ago — far too slow when the driver is already mid-turn
    // off-route. fast=true asks Mapbox alone (5 s cap, same traffic-aware
    // profile) and only falls back to the full race on a miss.
    bool fast = false,
    // BCP-47 code for the maneuver instruction strings ('es', 'en'). Only
    // the nav view passes it; part of the cache key so a cached route in
    // one language never serves steps worded in another.
    String? language,
    // Intermediate stops, in visit order — the route then runs
    // origin → …waypoints → destination as one continuous line (booking
    // with a "+ stop"; every provider takes them in its coordinates chain).
    List<LatLng>? waypoints,
    // Which way the car is moving at [origin] (nav reroutes, owner
    // 2026-12-11 "como debería redireccionar"): Mapbox then starts the route
    // the way the car is going — on a two-way street without it the new
    // line could leave from BEHIND the car (a U-turn it never asked for)
    // and the driver was off route again at once. Mapbox only.
    double? originHeadingDeg,
    // Google's road choice with live traffic, drawn by Mapbox (owner
    // 2026-12-15). ONLY the driver navigation passes true — it costs a
    // Google call on the server. Without a corridor (API off, slow, or a
    // Mapbox answer that left it) everything below runs exactly as before.
    bool trafficCorridor = false,
  }) async {
    final useCorridor = trafficCorridor && profile == 'driving';
    // Check route cache first (instant return)
    final key = _cacheKey(origin, destination, profile, language, waypoints) +
        (originHeadingDeg == null || !originHeadingDeg.isFinite
            ? ''
            : '_h${((originHeadingDeg % 360) / 45).round() % 8}') +
        // A corridor route is a different route: never served to (or
        // from) a plain request.
        (useCorridor ? '_tc' : '');
    if (_routeCache.containsKey(key) && _isCacheValid(key)) {
      debugPrint('[Route] Cache hit for $key');
      _cacheAccessTimes[key] = DateTime.now(); // LRU: mark as recently used
      return _routeCache[key]!;
    }

    // Clean up old cache entries periodically (10% chance on each call)
    if (math.Random().nextDouble() < 0.1) {
      cleanupOldCache();
    }

    if (useCorridor) {
      final r = await _corridorRoute(
          origin: origin,
          destination: destination,
          language: language,
          waypoints: waypoints,
          originHeadingDeg: originHeadingDeg,
          mapboxTimeout: Duration(seconds: fast ? 5 : 6));
      if (r != null) {
        if (_routeCache.length >= _cacheMaxSize &&
            !_routeCache.containsKey(key)) {
          _evictOldestCacheEntry();
        }
        _routeCache[key] = r;
        _cacheTimes[key] = DateTime.now();
        _cacheAccessTimes[key] = DateTime.now();
        return r;
      }
    }

    if (fast) {
      final r = await _requestMapboxRoute(
              origin: origin,
              destination: destination,
              profile: profile,
              language: language,
              waypoints: waypoints,
              originHeadingDeg: originHeadingDeg)
          .timeout(const Duration(seconds: 5), onTimeout: () => null);
      if (r != null && r.points.length >= 2) {
        _routeCache[key] = r;
        _cacheTimes[key] = DateTime.now();
        _cacheAccessTimes[key] = DateTime.now();
        return r;
      }
      // A fast miss is not a dead end — fall through to the full race: a
      // reroute that arrives late still beats none.
    }

    debugPrint('[Route] Fetching route: origin=${origin.latitude},${origin.longitude} → dest=${destination.latitude},${destination.longitude}');

    // Retry logic: try up to 2 times with exponential backoff
    RouteResult? result;
    for (var attempt = 0; attempt < 2; attempt++) {
      if (attempt > 0) {
        // Exponential backoff: wait 500ms on retry
        await Future.delayed(Duration(milliseconds: 500 * attempt));
        debugPrint('[Route] Retry attempt ${attempt + 1}');
      }

      // Mapbox FIRST, alone (owner 2026-11-02, "minimizar los gastos al
      // máximo"): it wins whenever it answers — it aligns with the map tiles
      // and carries the turn steps, lights and stops — so racing Google and
      // OSRM beside it bought a Google traffic route that was thrown away on
      // nearly every call. Google and OSRM only run when Mapbox fails.
      var mapbox = await _requestMapboxRoute(
              origin: origin,
              destination: destination,
              profile: profile,
              language: language,
              waypoints: waypoints,
              originHeadingDeg: originHeadingDeg)
          .timeout(const Duration(seconds: 6), onTimeout: () => null);
      if (mapbox != null && mapbox.points.isEmpty) mapbox = null;
      RouteResult? google;
      RouteResult? osrm;
      if (mapbox == null) {
        final fallbacks = await Future.wait([
          _requestDirectionsWithFallbacks(
            origin: origin,
            destination: destination,
            profile: profile,
            waypoints: waypoints,
          ).then((data) {
            if (data == null) return null;
            return _parseGoogleRoute(data, origin, destination);
          }).timeout(const Duration(seconds: 6), onTimeout: () => null),
          _requestOsrmRoute(
                  origin: origin, destination: destination, profile: profile,
                  waypoints: waypoints)
              .timeout(const Duration(seconds: 6), onTimeout: () => null),
        ]);
        google = fallbacks[0];
        osrm = fallbacks[1];
      }
      // A provider that answered with no usable geometry FAILED — it must
      // not "win" over a real route from the next provider.
      if (mapbox != null && mapbox.points.isEmpty) mapbox = null;
      if (google != null && google.points.isEmpty) google = null;
      if (osrm != null && osrm.points.isEmpty) osrm = null;
      if (mapbox != null) {
        debugPrint('[Route] Using Mapbox provider (${mapbox.points.length} points)');
        result = mapbox;
      } else if (google != null) {
        debugPrint('[Route] Mapbox failed, using Google provider (${google.points.length} points)');
        result = google;
      } else if (osrm != null) {
        debugPrint('[Route] Mapbox+Google failed, using OSRM provider (${osrm.points.length} points)');
        result = osrm;
      }

      if (result != null) {
        debugPrint('[Route] Got route with ${result.points.length} points (attempt ${attempt + 1})');
        // LRU eviction: remove oldest entry when cache exceeds max size
        if (_routeCache.length >= _cacheMaxSize && !_routeCache.containsKey(key)) {
          _evictOldestCacheEntry();
        }
        _routeCache[key] = result;
        _cacheTimes[key] = DateTime.now();
        _cacheAccessTimes[key] = DateTime.now();
        return result;
      }
    }

    debugPrint('[Route] All providers failed after retries');
    return null;
  }

  /// Parse a Google Directions JSON response into a RouteResult.
  RouteResult? _parseGoogleRoute(
    Map<String, dynamic> data,
    LatLng origin,
    LatLng destination,
  ) {
    final routes = data['routes'] as List?;
    if (routes == null || routes.isEmpty) return null;

    Map<String, dynamic>? route;
    var bestDuration = 1 << 30;
    for (final candidate in routes) {
      if (candidate is! Map<String, dynamic>) continue;
      final candidateLegs = candidate['legs'] as List?;
      if (candidateLegs == null || candidateLegs.isEmpty) continue;

      var totalSeconds = 0;
      for (final leg in candidateLegs) {
        final trafficValue = leg['duration_in_traffic']?['value'];
        final normalValue = leg['duration']?['value'];
        totalSeconds += ((trafficValue ?? normalValue) as num?)?.toInt() ?? 0;
      }

      if (totalSeconds == 0) continue;
      if (totalSeconds < bestDuration) {
        bestDuration = totalSeconds;
        route = candidate;
      }
    }

    route ??= routes.first as Map<String, dynamic>;
    final legs = route['legs'] as List?;
    if (legs == null || legs.isEmpty) return null;

    final firstLeg = legs.first;
    final lastLeg = legs.last;

    var totalDistanceMeters = 0;
    var totalDurationSeconds = 0;
    for (final leg in legs) {
      totalDistanceMeters += (leg['distance']?['value'] as num?)?.toInt() ?? 0;
      totalDurationSeconds +=
          ((leg['duration_in_traffic']?['value'] ?? leg['duration']?['value'])
                  as num?)
              ?.toInt() ??
          0;
    }

    final distanceMeters = totalDistanceMeters;
    final distanceText = _metersToMilesText(distanceMeters);
    final durationText = _durationTextFromSeconds(totalDurationSeconds);
    final startAddress = firstLeg['start_address']?.toString() ?? '';
    final endAddress = lastLeg['end_address']?.toString() ?? '';

    final detailedPoints = <LatLng>[];
    for (final leg in legs) {
      final steps = (leg['steps'] as List?) ?? [];
      for (final step in steps) {
        final polyline = step['polyline'];
        final encoded = polyline?['points']?.toString();
        if (encoded == null || encoded.isEmpty) continue;
        detailedPoints.addAll(_decodePolyline(encoded));
      }
    }

    if (detailedPoints.isNotEmpty) {
      final validated = _validatePoints(detailedPoints);
      final anchored = _anchorRoutePoints(validated, origin, destination);
      debugPrint('[Route] Google steps → ${anchored.length} points. First: ${anchored.first} Last: ${anchored.last}');
      return RouteResult(
        points: anchored,
        distanceText: distanceText,
        distanceMeters: distanceMeters,
        durationText: durationText,
        startAddress: startAddress,
        endAddress: endAddress,
        durationSeconds: totalDurationSeconds > 0 ? totalDurationSeconds : null,
      );
    }

    final overview = route['overview_polyline'];
    final points = overview?['points']?.toString();
    if (points == null || points.isEmpty) return null;

    final decoded = _decodePolyline(points);
    final validated = _validatePoints(decoded);
    final anchored = _anchorRoutePoints(validated, origin, destination);
    // Guarded: `.first` on an empty list throws, and this list is empty
    // exactly when every point failed validation — the case worth logging.
    debugPrint(anchored.isEmpty
        ? '[Route] Google overview → 0 points (all filtered)'
        : '[Route] Google overview → ${anchored.length} points. '
            'First: ${anchored.first} Last: ${anchored.last}');

    return RouteResult(
      points: anchored,
      distanceText: distanceText,
      distanceMeters: distanceMeters,
      durationText: durationText,
      startAddress: startAddress,
      endAddress: endAddress,
      durationSeconds: totalDurationSeconds > 0 ? totalDurationSeconds : null,
    );
  }

  Future<RouteResult?> _requestOsrmRoute({
    required LatLng origin,
    required LatLng destination,
    String profile = 'driving',
    List<LatLng>? waypoints,
  }) async {
    try {
      // OSRM names its profiles car/bike/foot (the public demo server only
      // serves car data — a foot request simply fails and the other
      // providers answer instead).
      final osrmProfile = profile == 'walking' ? 'foot' : 'driving';
      final chain = [
        origin,
        ...?waypoints,
        destination,
      ].map((p) => '${p.longitude},${p.latitude}').join(';');
      final path = '/route/v1/$osrmProfile/$chain';
      final uri = Uri.https('router.project-osrm.org', path, {
        'overview': 'full',
        'alternatives': 'true',
        'steps': 'true',
        'geometries': 'polyline',
      });

      final res = await http.get(uri).timeout(const Duration(seconds: 6));
      final data = jsonDecode(res.body);
      if (data is! Map<String, dynamic>) return null;
      if (data['code']?.toString().toUpperCase() != 'OK') return null;

      final routes = data['routes'] as List?;
      if (routes == null || routes.isEmpty) return null;

      Map<String, dynamic>? bestRoute;
      var bestDuration = double.infinity;
      for (final item in routes) {
        if (item is! Map<String, dynamic>) continue;
        final duration = (item['duration'] as num?)?.toDouble();
        if (duration == null || duration <= 0) continue;
        if (duration < bestDuration) {
          bestDuration = duration;
          bestRoute = item;
        }
      }

      bestRoute ??= routes.first as Map<String, dynamic>;
      final durationSeconds = (bestRoute['duration'] as num?)?.toInt() ?? 0;
      final distanceMeters = (bestRoute['distance'] as num?)?.toInt() ?? 0;

      // Prefer step-level geometry — follows every road segment precisely
      final detailedPoints = <LatLng>[];
      final legs = bestRoute['legs'] as List?;
      if (legs != null) {
        for (final leg in legs) {
          final steps = (leg['steps'] as List?) ?? [];
          for (final step in steps) {
            detailedPoints.addAll(_pointsFromGeometry(step['geometry']));
          }
        }
      }

      List<LatLng> decoded;
      if (detailedPoints.length >= 2) {
        decoded = detailedPoints;
        debugPrint('[Route] OSRM steps → ${decoded.length} points');
      } else {
        decoded = _pointsFromGeometry(bestRoute['geometry']);
        if (decoded.isEmpty) return null;
        debugPrint('[Route] OSRM overview → ${decoded.length} points');
      }
      if (decoded.isEmpty) return null;

      final validated = _validatePoints(decoded);
      final anchored = _anchorRoutePoints(validated, origin, destination);
      return RouteResult(
        points: anchored,
        distanceText: _metersToMilesText(distanceMeters),
        distanceMeters: distanceMeters,
        durationText: _durationTextFromSeconds(durationSeconds),
        startAddress: '',
        endAddress: '',
        durationSeconds: durationSeconds > 0 ? durationSeconds : null,
      );
    } catch (_) {
      return null;
    }
  }

  Future<RouteResult?> _requestMapboxRoute({
    required LatLng origin,
    required LatLng destination,
    String profile = 'driving',
    String? language,
    List<LatLng>? waypoints,
    double? originHeadingDeg,
    List<LatLng> avoid = const [],
    // Google's corridor (owner 2026-12-15): silent via points between the
    // real points. Empty = the request is exactly the one before.
    List<CorridorVia> via = const [],
  }) async {
    try {
      // driving-traffic (user spec 2026-09-17): the plain 'driving' profile
      // answers free-flow durations — the ETA is a lie the moment there is
      // real traffic. driving-traffic returns the SAME geometry with
      // traffic-aware durations, so every ETA in the app (booking estimate,
      // pickup approach, on-trip) is real with or without traffic. maxspeed
      // stays a driving-only annotation — walking rejects it.
      final mbxProfile = profile == 'driving' ? 'driving-traffic' : profile;
      final url = mapboxRouteUri(
        mbxProfile: mbxProfile,
        origin: origin,
        destination: destination,
        waypoints: waypoints,
        language: language,
        maxspeed: profile == 'driving',
        originHeadingDeg: originHeadingDeg,
        avoid: avoid,
        via: via,
        token: MapboxConfig.accessToken,
      );
      debugPrint('[Route] Mapbox request URL: $url');
      final res = await http.get(url).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body);
      final routes = data['routes'] as List?;
      if (routes == null || routes.isEmpty) return null;

      final route = routes[0] as Map<String, dynamic>;
      final distanceMeters = (route['distance'] as num?)?.toInt() ?? 0;
      final durationSeconds = (route['duration'] as num?)?.toInt() ?? 0;

      // Prefer step-level geometry — follows every road segment precisely
      final detailedPoints = <LatLng>[];
      final legs = route['legs'] as List?;
      if (legs != null) {
        for (final leg in legs) {
          final steps = (leg['steps'] as List?) ?? [];
          for (final step in steps) {
            final stepCoords = step['geometry']?['coordinates'] as List?;
            if (stepCoords != null) {
              detailedPoints.addAll(stepCoords.map(
                (c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
              ));
            }
          }
        }
      }

      // Fall back to overview geometry if steps unavailable
      List<LatLng> points;
      if (detailedPoints.length >= 2) {
        points = detailedPoints;
        debugPrint('[Route] Mapbox steps → ${points.length} points');
      } else {
        final coords = route['geometry']?['coordinates'] as List?;
        if (coords == null || coords.isEmpty) return null;
        points = coords
            .map((c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()))
            .toList();
        debugPrint('[Route] Mapbox overview → ${points.length} points');
      }

      final validated = _validatePoints(points);
      final anchored = _anchorRoutePoints(validated, origin, destination);
      return RouteResult(
        points: anchored,
        distanceText: _metersToMilesText(distanceMeters),
        distanceMeters: distanceMeters,
        durationText: _durationTextFromSeconds(durationSeconds),
        startAddress: '',
        endAddress: '',
        durationSeconds: durationSeconds > 0 ? durationSeconds : null,
        steps: _parseMapboxSteps(route),
        furniture: _parseMapboxFurniture(route),
        crossings: _parseMapboxCrossings(route),
        speedLimits: SpeedLimits.fromMapboxRoute(route),
        incidents: NavIncidents.fromMapboxRoute(route),
        traffic: NavRouteTraffic.fromMapboxRoute(route),
      );
    } catch (_) {
      return null;
    }
  }

  /// The Mapbox Directions request. Without [via] it is byte for byte the
  /// request the app always sent; with it the via points ride between the
  /// real points as silent waypoints ([mapboxSilentViaParams]) — no extra
  /// legs, so each leg's incidents/annotations keep their indices (#130).
  static Uri mapboxRouteUri({
    required String mbxProfile,
    required LatLng origin,
    required LatLng destination,
    List<LatLng>? waypoints,
    String? language,
    bool maxspeed = true,
    double? originHeadingDeg,
    List<LatLng> avoid = const [],
    List<CorridorVia> via = const [],
    required String token,
  }) {
    final corridor = via.isEmpty
        ? null
        : corridorChain(
            origin: origin,
            destination: destination,
            waypoints: waypoints,
            via: via);
    final points = corridor?.coords ?? [origin, ...?waypoints, destination];
    final chain =
        points.map((p) => '${p.longitude},${p.latitude}').join(';');
    return Uri.parse(
      'https://api.mapbox.com/directions/v5/mapbox/$mbxProfile/'
      '$chain'
      '?geometries=geojson&overview=full&steps=true'
      // congestion (owner 2026-12-15): driving-traffic only, like maxspeed —
      // one level per overview segment, for the nav traffic colours.
      '${maxspeed ? '&annotations=maxspeed,congestion' : ''}'
      '${language != null ? '&language=$language' : ''}'
      '${corridor == null ? mapboxBearingsParam(originHeadingDeg, points.length) : mapboxSilentViaParams(corridor, originHeadingDeg: originHeadingDeg)}'
      '${mapboxExcludeParam(avoid)}'
      '&access_token=$token',
    );
  }

  /// Mapbox `exclude` for points the route must not pass ("point(lng lat)",
  /// comma-separated, URL-encoded). Empty with none.
  static String mapboxExcludeParam(List<LatLng> avoid) {
    final pts = [
      for (final p in avoid)
        if (p.latitude.isFinite && p.longitude.isFinite)
          'point(${p.longitude.toStringAsFixed(6)} ${p.latitude.toStringAsFixed(6)})',
    ];
    if (pts.isEmpty) return '';
    return '&exclude=${Uri.encodeComponent(pts.join(','))}';
  }

  /// The way around an incident for the navigation's "Evitar" (owner
  /// 2026-12-14): Mapbox `driving-traffic` alone with [avoid] excluded —
  /// Google and OSRM cannot exclude a point, so they are never asked — and
  /// leaving the way the car goes ([originHeadingDeg]). Never cached, never
  /// throws: null on any failure or after [timeout].
  Future<RouteResult?> getRouteAvoiding({
    required LatLng origin,
    required LatLng destination,
    required List<LatLng> avoid,
    List<LatLng>? waypoints,
    String? language,
    double? originHeadingDeg,
    Duration timeout = const Duration(seconds: 6),
  }) async {
    try {
      final r = await _requestMapboxRoute(
        origin: origin,
        destination: destination,
        language: language,
        waypoints: waypoints,
        originHeadingDeg: originHeadingDeg,
        avoid: avoid,
      ).timeout(timeout, onTimeout: () => null);
      if (r == null || r.points.length < 2) return null;
      return r;
    } catch (e) {
      debugPrint('[Route] avoid route failed: $e');
      return null;
    }
  }

  /// Traffic lights / stop signs from every leg's intersections — the flags
  /// ride the Mapbox Directions response when steps=true (Google/OSRM have
  /// none). A light and a sign on the same corner keeps only the light.
  /// Deduped at ~30 m (user report 2026-09-25, "semaforos duplicados"):
  /// Mapbox repeats the maneuver intersection as the last entry of step N
  /// AND the first of step N+1, and a divided crossroads is 2-4 signalized
  /// nodes a few meters apart — undeduped, one corner rendered as a stack
  /// of 4-8 identical icons.
  List<NavFurniture> _parseMapboxFurniture(Map<String, dynamic> route) {
    final out = <NavFurniture>[];
    final legs = route['legs'] as List? ?? [];
    for (final leg in legs) {
      final rawSteps = (leg as Map?)?['steps'] as List? ?? [];
      for (final s in rawSteps) {
        if (s is! Map<String, dynamic>) continue;
        final intersections = s['intersections'] as List? ?? [];
        for (final i in intersections) {
          if (i is! Map<String, dynamic>) continue;
          final signal = i['traffic_signal'] == true;
          final stop = i['stop_sign'] == true;
          if (!signal && !stop) continue;
          final loc = i['location'] as List?;
          if (loc == null || loc.length < 2) continue;
          final at =
              LatLng((loc[1] as num).toDouble(), (loc[0] as num).toDouble());
          final isStop = stop && !signal;
          final dupe = out.any((e) =>
              e.isStopSign == isStop && _haversineMeters(e.at, at) < 30);
          if (dupe) continue;
          out.add((at: at, isStopSign: isStop));
        }
      }
    }
    return out;
  }

  /// Every intersection of every leg, in route order, consecutive repeats
  /// (step N's last = step N+1's first) dropped.
  List<LatLng> _parseMapboxCrossings(Map<String, dynamic> route) {
    final out = <LatLng>[];
    for (final leg in route['legs'] as List? ?? const []) {
      for (final st in (leg as Map?)?['steps'] as List? ?? const []) {
        if (st is! Map) continue;
        for (final i in st['intersections'] as List? ?? const []) {
          final loc = i is Map ? i['location'] as List? : null;
          if (loc == null || loc.length < 2) continue;
          final at =
              LatLng((loc[1] as num).toDouble(), (loc[0] as num).toDouble());
          if (out.isNotEmpty && _haversineMeters(out.last, at) < 3) continue;
          out.add(at);
        }
      }
    }
    return out;
  }

  /// A sign at arc-length [signS] counts for the driver only at or just
  /// before a crossing ahead of it — the node on the near approach, or the
  /// crossing itself (owner 2026-11-02: "¿no aparecerán stops o semáforos en
  /// lugares donde no existen?"). The far approach's stop, for oncoming
  /// traffic, lies PAST the crossing and has none within [maxBeforeM].
  static bool signAtCrossing(double signS, List<double> crossingS,
      {double maxBeforeM = 30, double slackM = 3}) {
    for (final c in crossingS) {
      final d = c - signS;
      if (d >= -slackM && d <= maxBeforeM) return true;
    }
    return false;
  }

  // ── Lights and stops from the map's own tiles (2026-11-02) ───────────────
  // The Overpass path (2026-09-25) is gone: the public server timed out or
  // answered 502 more often than not, so the stops silently never came, and
  // its 35 m corridor pulled in the stop signs of SIDE streets, which were
  // then snapped onto the route — a stop drawn where the driver has none.
  // Mapbox Streets v8 already carries the same OSM nodes as `road` points
  // (class `traffic_signals` / `stop_sign`) in the tiles the map downloads.

  /// Queried tile features → signs, skipping anything that is not a Point
  /// of class traffic_signals / stop_sign.
  static List<NavFurniture> parseTileSigns(
      Iterable<Map<String?, Object?>?> features) {
    final out = <NavFurniture>[];
    for (final f in features) {
      if (f == null) continue;
      final props = f['properties'];
      final geom = f['geometry'];
      if (props is! Map || geom is! Map || geom['type'] != 'Point') continue;
      final cls = props['class'];
      if (cls != 'traffic_signals' && cls != 'stop_sign') continue;
      final c = geom['coordinates'];
      if (c is! List || c.length < 2) continue;
      final lon = (c[0] as num?)?.toDouble();
      final lat = (c[1] as num?)?.toDouble();
      if (lon == null || lat == null || !lat.isFinite || !lon.isFinite) {
        continue;
      }
      out.add((at: LatLng(lat, lon), isStopSign: cls == 'stop_sign'));
    }
    return out;
  }

  /// steps[] from every leg of a Mapbox route, as [NavStep]s. A step without
  /// a maneuver location is skipped — the nav bar cannot place it.
  List<NavStep> _parseMapboxSteps(Map<String, dynamic> route) {
    final out = <NavStep>[];
    final legs = route['legs'] as List? ?? [];
    for (final leg in legs) {
      final rawSteps = (leg as Map?)?['steps'] as List? ?? [];
      for (final s in rawSteps) {
        if (s is! Map<String, dynamic>) continue;
        final maneuver = s['maneuver'] as Map<String, dynamic>? ?? const {};
        final loc = maneuver['location'] as List?;
        if (loc == null || loc.length < 2) continue;
        out.add(NavStep(
          maneuverType: (maneuver['type'] as String?) ?? '',
          modifier: (maneuver['modifier'] as String?) ?? '',
          location: LatLng(
              (loc[1] as num).toDouble(), (loc[0] as num).toDouble()),
          name: (s['name'] as String?) ?? '',
          distanceMeters: (s['distance'] as num?)?.toDouble() ?? 0,
          durationSeconds: (s['duration'] as num?)?.toInt() ?? 0,
          instruction: (maneuver['instruction'] as String?) ?? '',
          exitNumber: (maneuver['exit'] ?? '').toString(),
          lanes: NavLane.parse(s),
          destinations: _firstDestination(s['destinations']),
        ));
      }
    }
    return out;
  }

  /// "Miami International Airport, Le Jeune Road" → the first place named.
  static String _firstDestination(Object? raw) {
    if (raw is! String) return '';
    final first = raw.split(',').first.trim();
    return first.length > 40 ? '' : first;
  }

  /// Filter out points with invalid lat/lng or outliers that jump off-road.
  List<LatLng> _validatePoints(List<LatLng> points) {
    // Step 1: remove globally invalid coordinates
    final valid = points.where((p) {
      final validLat = p.latitude >= -90 && p.latitude <= 90;
      final validLng = p.longitude >= -180 && p.longitude <= 180;
      if (!validLat || !validLng) {
        debugPrint('[Route] Filtered invalid point: $p');
        return false;
      }
      return true;
    }).toList();

    if (valid.length < 3) return valid;

    // Step 2: remove extreme outlier points (>5km from both neighbors)
    // Only filter truly broken coordinates, not legitimate highway waypoints
    final cleaned = <LatLng>[valid.first];
    for (int i = 1; i < valid.length - 1; i++) {
      final prev = valid[i - 1];
      final curr = valid[i];
      final next = valid[i + 1];
      final dPrev = _haversineMeters(prev, curr);
      final dNext = _haversineMeters(curr, next);
      final dDirect = _haversineMeters(prev, next);
      // Only filter if point is >5km from both neighbors AND removing it
      // shortens the path by >70% — a clear coordinate glitch
      if (dPrev > 5000 && dNext > 5000 && dDirect < (dPrev + dNext) * 0.15) {
        debugPrint('[Route] Filtered outlier point: $curr (dPrev=${dPrev.toInt()}m dNext=${dNext.toInt()}m)');
        continue;
      }
      cleaned.add(curr);
    }
    cleaned.add(valid.last);
    return cleaned;
  }

  /// Haversine distance in meters between two points.
  static double _haversineMeters(LatLng a, LatLng b) {
    const r = 6371000.0; // Earth radius in meters
    final dLat = (b.latitude - a.latitude) * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final sinLat = math.sin(dLat / 2);
    final sinLng = math.sin(dLng / 2);
    final h = sinLat * sinLat +
        math.cos(a.latitude * math.pi / 180) *
            math.cos(b.latitude * math.pi / 180) *
            sinLng * sinLng;
    return 2 * r * math.asin(math.sqrt(h));
  }

  /// Return the route points as-is from the directions API.
  /// APIs already snap start/end to the nearest road — adding raw user
  /// coordinates would create off-road straight-line segments. An empty
  /// result stays empty (user report 2026-09-17): it used to be "rescued"
  /// as `[origin, destination]` — a straight line cutting across blocks
  /// that every screen then drew as the REAL route. No geometry is a
  /// failed provider answer, never a beeline.
  List<LatLng> _anchorRoutePoints(
    List<LatLng> input,
    LatLng origin,
    LatLng destination,
  ) {
    return input;
  }

  /// Route points out of whatever shape `geometry` arrived in.
  ///
  /// It is an encoded polyline when the request asked for one and a GeoJSON
  /// LineString when it did not, and the two are not interchangeable. Calling
  /// `.toString()` on the object form and handing that to the polyline decoder
  /// is what produced points like LatLng(343630.6, 429409.6): the decoder read
  /// the braces and quotes of a printed Map as varint payload and accumulated
  /// deltas that never stopped growing. Every point then failed the -90..90
  /// check, the whole route was filtered away, and the fare was computed from
  /// a route with no length.
  ///
  /// GeoJSON is [longitude, latitude]. Reversed here, once, rather than in
  /// each caller.
  List<LatLng> _pointsFromGeometry(dynamic geometry) {
    if (geometry == null) return const <LatLng>[];
    if (geometry is String) {
      return geometry.isEmpty ? const <LatLng>[] : _decodePolyline(geometry);
    }
    if (geometry is Map) {
      final coords = geometry['coordinates'];
      if (coords is List) {
        final out = <LatLng>[];
        for (final c in coords) {
          if (c is List && c.length >= 2) {
            final lng = c[0], lat = c[1];
            if (lng is num && lat is num) {
              out.add(LatLng(lat.toDouble(), lng.toDouble()));
            }
          }
        }
        return out;
      }
    }
    return const <LatLng>[];
  }

  List<LatLng> _decodePolyline(String poly) {
    List<LatLng> points = [];
    int index = 0, len = poly.length;
    int lat = 0, lng = 0;

    while (index < len) {
      int b, shift = 0, result = 0;
      do {
        b = poly.codeUnitAt(index++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      // -(n + 1) rather than ~n. They are the same number on a phone and not
      // on the web: Dart ints are doubles there and `~` compiles to an
      // unsigned 32-bit operation, so ~n comes back as 4294967295 - n. Every
      // negative delta turned into a huge positive one and the running total
      // climbed by exactly 2^32 a point — which is what
      // LatLng(343630.63505, 429409.59793) is, and why this only ever broke
      // in a browser.
      int dlat = ((result & 1) != 0) ? -((result >> 1) + 1) : (result >> 1);
      lat += dlat;

      shift = 0;
      result = 0;
      do {
        b = poly.codeUnitAt(index++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      // Same as dlat above: ~ is unsigned on the web.
      int dlng = ((result & 1) != 0) ? -((result >> 1) + 1) : (result >> 1);
      lng += dlng;

      points.add(LatLng(lat / 1E5, lng / 1E5));
    }
    return points;
  }

  String _pointKey(LatLng point) {
    return '${point.latitude.toStringAsFixed(6)},${point.longitude.toStringAsFixed(6)}';
  }

  Future<Map<String, dynamic>?> _requestDirectionsWithFallbacks({
    required LatLng origin,
    required LatLng destination,
    String profile = 'driving',
    List<LatLng>? waypoints,
  }) async {
    // Google's stop syntax: pipe-separated "lat,lng" in visit order.
    final wp = (waypoints == null || waypoints.isEmpty)
        ? null
        : waypoints
            .map((p) => '${p.latitude},${p.longitude}')
            .join('|');
    final variants = <Map<String, String>>[
      // departure_time + traffic_model are driving/transit only — Google
      // rejects them on a walking request, so the traffic variant exists
      // just for driving and the plain ones serve every profile.
      if (profile == 'driving')
        {
          'origin': '${origin.latitude},${origin.longitude}',
          'destination': '${destination.latitude},${destination.longitude}',
          'key': apiKey,
          'mode': 'driving',
          'departure_time': 'now',
          'traffic_model': 'best_guess',
          'alternatives': 'true',
          if (wp != null) 'waypoints': wp,
        },
      {
        'origin': '${origin.latitude},${origin.longitude}',
        'destination': '${destination.latitude},${destination.longitude}',
        'key': apiKey,
        'mode': profile,
        'alternatives': 'true',
        if (wp != null) 'waypoints': wp,
      },
      {
        'origin': '${origin.latitude},${origin.longitude}',
        'destination': '${destination.latitude},${destination.longitude}',
        'key': apiKey,
        'mode': profile,
        if (wp != null) 'waypoints': wp,
      },
    ];

    for (final query in variants) {
      try {
        final uri = Uri.https(
          'maps.googleapis.com',
          '/maps/api/directions/json',
          query,
        );
        final res = await http.get(uri).timeout(const Duration(seconds: 5));
        final data = jsonDecode(res.body);
        if (data is Map<String, dynamic> && data['status'] == 'OK') {
          return data;
        }
      } catch (_) {}
    }

    return null;
  }

  String _metersToMilesText(int meters) {
    final miles = meters / 1609.344;
    return '${miles.toStringAsFixed(2)} mi';
  }

  String _durationTextFromSeconds(int seconds) {
    if (seconds <= 0) return '-- min';
    final minutes = (seconds / 60).round().clamp(1, 24 * 60);
    if (minutes < 60) return '$minutes min';
    final hours = minutes ~/ 60;
    final rem = minutes % 60;
    if (rem == 0) return '$hours h';
    return '$hours h $rem min';
  }

  /// Get an INSTANT estimated route (straight line) while the real route is being fetched.
  /// This provides immediate visual feedback and prevents UI from "thinking" too long.
  RouteResult getEstimatedRoute({
    required LatLng origin,
    required LatLng destination,
    List<LatLng>? waypoints,
  }) {
    // With a stop the placeholder runs origin → stop → destination too —
    // same continuous shape the real route will draw, summed per leg.
    final legs = <LatLng>[origin, ...?waypoints, destination];
    var distanceMeters = 0;
    for (var i = 0; i < legs.length - 1; i++) {
      distanceMeters += _haversineMeters(legs[i], legs[i + 1]).toInt();
    }
    final distanceText = _metersToMilesText(distanceMeters);
    
    // Estimate duration: assume 30 mph average city speed (13.4 m/s)
    // Add 20% buffer for turns and traffic
    final estimatedSeconds = ((distanceMeters / 13.4) * 1.2).toInt();
    final durationText = _durationTextFromSeconds(estimatedSeconds);
    
    // Just the endpoints (and any stop) — the UI draws straight lines
    // between them. This is only a temporary placeholder until the real
    // route loads.
    final points = legs;
    
    debugPrint('[Route] Generated estimated route: $distanceText, $durationText (${points.length} points)');
    
    return RouteResult(
      points: points,
      distanceText: distanceText,
      distanceMeters: distanceMeters,
      durationText: durationText,
      startAddress: 'Origin',
      endAddress: 'Destination',
      durationSeconds: estimatedSeconds > 0 ? estimatedSeconds : null,
      estimated: true,
    );
  }

  /// Evict the least-recently-accessed cache entry (LRU).
  static void _evictOldestCacheEntry() {
    if (_cacheAccessTimes.isEmpty) {
      // Fallback: remove the first key in insertion order
      if (_routeCache.isNotEmpty) {
        final oldest = _routeCache.keys.first;
        _routeCache.remove(oldest);
        _cacheTimes.remove(oldest);
        _cacheAccessTimes.remove(oldest);
        debugPrint('[Route] LRU evicted (fallback): $oldest');
      }
      return;
    }
    // Find the key with the earliest access time
    String? oldestKey;
    DateTime? oldestTime;
    _cacheAccessTimes.forEach((key, time) {
      if (oldestTime == null || time.isBefore(oldestTime!)) {
        oldestKey = key;
        oldestTime = time;
      }
    });
    if (oldestKey != null) {
      _routeCache.remove(oldestKey);
      _cacheTimes.remove(oldestKey);
      _cacheAccessTimes.remove(oldestKey);
      debugPrint('[Route] LRU evicted: $oldestKey');
    }
  }

  /// Clean up old cache entries to prevent memory bloat
  static void cleanupOldCache() {
    final now = DateTime.now();
    final keysToRemove = <String>[];

    _cacheTimes.forEach((key, time) {
      if (now.difference(time) > _cacheMaxAge) {
        keysToRemove.add(key);
      }
    });

    for (final key in keysToRemove) {
      _routeCache.remove(key);
      _cacheTimes.remove(key);
      _cacheAccessTimes.remove(key);
      debugPrint('[Route] Cleaned up old cache entry: $key');
    }
  }
}
