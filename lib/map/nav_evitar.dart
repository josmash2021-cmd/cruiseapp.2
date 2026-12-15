import 'dart:collection';
import 'dart:math' as math;

import '../models/lat_lng.dart';
import '../services/directions_service.dart';
import '../utils/route_splice.dart';
import 'nav_off_route.dart';

/// "Evitar" (owner 2026-12-14, videos
/// https://claude.ai/artifact/YMCx5PLTySpygTJKRV4LCJ): the way around an
/// incident, asked BEFORE anything changes, switched fast, and given back by
/// itself when the driver keeps to the old road.
///
///  * When an incident becomes the nearest one ahead, its way around is
///    requested ONCE ([shouldRequest]) — Mapbox with the incident's point
///    excluded — and kept only when it beats the current route by at least
///    [minSavingSecs] ([offerIfFaster]); the button shows that saving.
///  * Evitar = [ask]: the question stays [askFor] at most ([askExpired] =
///    keep the current route). "Cambiar ruta" = [change], which hands back
///    the stored route — no new request — and keeps the one it replaces
///    ([rememberPrevious]). "Seguir igual" = [keep].
///  * After a change, a car that leaves the new line while riding the old
///    one ([backToOld]) gets the old route back at once ([takePrevious]).
///  * An incident is offered once: kept, changed, reverted, swiped away or
///    passed, it is [isDone] for the rest of the leg.
///
/// Pure state — the navigation owns the map, the camera and the clock's
/// timers. [B] is whatever the navigation stores to put a route back.
class NavEvitar<B> {
  NavEvitar({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  /// How long the question waits before "Seguir igual" answers by itself.
  static const Duration askFor = Duration(seconds: 10);

  /// The way around must save at least this much to be offered.
  static const int minSavingSecs = 60;

  /// Back on the old route: within this of its line…
  static const double oldLineM = 12;

  /// The stored way around still starts under the car: within this of it.
  static const double onAltM = 25;

  /// The old route is kept this long after a change, at most.
  static const Duration keepPreviousFor = Duration(minutes: 15);

  final Set<String> _requested = {};
  final Set<String> _done = {};
  final Map<String, ({RouteResult route, int savingSecs})> _offers = {};

  String? _askingId;
  DateTime? _askedAt;

  B? _previous;
  String? _previousFor;
  DateTime? _previousAt;

  /// The way around for [id] has not been asked for yet (and it is still
  /// worth asking).
  bool shouldRequest(String id) =>
      !_requested.contains(id) && !_done.contains(id);

  void markRequested(String id) => _requested.add(id);

  /// The answer for [id] came back: kept as an offer only when it is at
  /// least [minSavingSecs] faster than the current route
  /// ([currentEtaSecs], which already carries the incident's delay).
  bool offerIfFaster(String id, RouteResult? alt,
      {required int currentEtaSecs}) {
    if (alt == null || alt.points.length < 2 || _done.contains(id)) {
      return false;
    }
    final altSecs = alt.durationSeconds;
    if (altSecs == null || altSecs <= 0 || currentEtaSecs <= 0) return false;
    final saving = currentEtaSecs - altSecs;
    if (saving < minSavingSecs) return false;
    _offers[id] = (route: alt, savingSecs: saving);
    return true;
  }

  /// The stored way around for [id], if one was kept.
  RouteResult? offerFor(String id) => _offers[id]?.route;

  /// Its saving in seconds.
  int? savingSecs(String id) => _offers[id]?.savingSecs;

  /// "−2 min": the saving in whole minutes, never under 1.
  static int savingMinutes(int secs) => math.max(1, (secs / 60).round());

  bool isDone(String id) => _done.contains(id);

  /// Every incident already done (the card skips them).
  Set<String> get doneIds => UnmodifiableSetView(_done);

  /// Never offered again (swiped away, passed).
  void dismiss(String id) {
    _done.add(id);
    _offers.remove(id);
    if (_askingId == id) {
      _askingId = null;
      _askedAt = null;
    }
  }

  /// The question is up for this incident.
  String? get askingId => _askingId;
  bool get asking => _askingId != null;

  /// Evitar was tapped: the question goes up. False when there is no
  /// stored way around for [id].
  bool ask(String id) {
    if (!_offers.containsKey(id) || _done.contains(id)) return false;
    _askingId = id;
    _askedAt = _clock();
    return true;
  }

  /// How much of the wait is left, 1 → 0.
  double askRemaining() {
    final at = _askedAt;
    if (at == null) return 0;
    final f = _clock().difference(at).inMilliseconds / askFor.inMilliseconds;
    return (1 - f).clamp(0.0, 1.0);
  }

  bool askExpired() => asking && askRemaining() <= 0;

  /// "Seguir igual" (or the wait ran out): the route stays, never asked
  /// again for this incident.
  void keep() {
    final id = _askingId;
    _askingId = null;
    _askedAt = null;
    if (id != null) dismiss(id);
  }

  /// "Cambiar ruta": the stored way around — no request — or null when
  /// nothing is being asked. The incident is done.
  RouteResult? change() {
    final id = _askingId;
    if (id == null) return null;
    final alt = _offers[id]?.route;
    _askingId = null;
    _askedAt = null;
    _done.add(id);
    _offers.remove(id);
    return alt;
  }

  /// The route [change] replaced, kept to give back ([takePrevious]).
  void rememberPrevious(B bundle, {required String incidentId}) {
    _previous = bundle;
    _previousFor = incidentId;
    _previousAt = _clock();
  }

  bool get hasPrevious {
    final at = _previousAt;
    if (_previous == null || at == null) return false;
    if (_clock().difference(at) > keepPreviousFor) {
      forgetPrevious();
      return false;
    }
    return true;
  }

  /// The incident the old route was left for.
  String? get previousFor => _previousFor;

  /// The old route, without handing it back (to measure against it).
  B? get previous => hasPrevious ? _previous : null;

  /// The old route, handed back once.
  B? takePrevious() {
    final p = hasPrevious ? _previous : null;
    forgetPrevious();
    return p;
  }

  void forgetPrevious() {
    _previous = null;
    _previousFor = null;
    _previousAt = null;
  }

  /// A new plan (reroute, new leg): nothing asked, nothing to go back to,
  /// and every way around is measured again against the new route when
  /// its incident comes up. Incidents already done stay done.
  void resetFlow() {
    _askingId = null;
    _askedAt = null;
    _offers.clear();
    _requested.clear();
    forgetPrevious();
  }

  /// The car left the NEW line (rule 113's thresholds: ≥ 18 m off, moving
  /// ≥ 3 m/s, its course ≥ 30° off the way the line runs there) while it is
  /// within [oldLineM] of the OLD line and going its way: it kept to the old
  /// road. Anything else is not this — the normal off-route rules decide.
  static bool backToOld({
    required double distNewM,
    required double? course,
    required double? wayNew,
    required double speedMps,
    double? accuracyM,
    required double distOldM,
    required double? wayOld,
  }) {
    if (!NavOffRoute.leftTheRoute(
      distM: distNewM,
      course: course,
      way: wayNew,
      speedMps: speedMps,
      accuracyM: accuracyM,
    )) {
      return false;
    }
    if (distOldM > oldLineM || course == null || wayOld == null) return false;
    return NavOffRoute.angleBetween(course, wayOld) < NavOffRoute.courseDeg;
  }

  /// [steps] cut to the car at [carS] metres along [line]: the step the
  /// car is on, then every maneuver still ahead — what a fresh
  /// [NavProgress] needs on a route the car joined part way along (a way
  /// around fetched a while ago, or the old route given back). Without the
  /// cut the progress would wait at a turn already behind the car.
  static List<NavStep> stepsFrom(
      List<NavStep> steps, List<LatLng> line, double carS) {
    if (steps.length < 2 || line.length < 2) return steps;
    final cum = _cumulative(line);
    var lastBehind = 0;
    for (var i = 1; i < steps.length; i++) {
      if (_sOn(line, cum, steps[i].location) <= carS) lastBehind = i;
    }
    if (lastBehind == 0) return steps;
    return steps.sublist(lastBehind);
  }

  /// Metres along [line] of [p]'s projection on it (its nearest segment).
  static double sAlong(List<LatLng> line, LatLng p) =>
      line.length < 2 ? 0 : _sOn(line, _cumulative(line), p);

  static List<double> _cumulative(List<LatLng> line) {
    final cum = List<double>.filled(line.length, 0);
    for (var i = 1; i < line.length; i++) {
      cum[i] = cum[i - 1] + RouteSplice.haversineM(line[i - 1], line[i]);
    }
    return cum;
  }

  static double _sOn(List<LatLng> line, List<double> cum, LatLng p) {
    final seg = RouteSplice.closestSegmentIndex(line, p);
    final proj = RouteSplice.projectOnSegment(p, line[seg], line[seg + 1]);
    return cum[seg] + RouteSplice.haversineM(line[seg], proj);
  }

  /// The camera that shows every one of [points] at [bearing] (flat), each
  /// inside the window left by the insets — the Evitar preview keeps the
  /// driver's own direction up (owner: "same bearing, flatter pitch"),
  /// which the north-up `FlatMapProjection.fitFlat` cannot. Same Mercator
  /// (512-px tiles) and the same "centre of the window, not of the screen".
  static ({LatLng center, double zoom})? fitRotated({
    required List<LatLng> points,
    required double viewportWidth,
    required double viewportHeight,
    required double bearing,
    double top = 0,
    double left = 0,
    double bottom = 0,
    double right = 0,
    double maxZoom = 17,
  }) {
    if (points.isEmpty || !bearing.isFinite) return null;
    final w = viewportWidth - left - right;
    final h = viewportHeight - top - bottom;
    if (!w.isFinite || !h.isFinite || w <= 0 || h <= 0) return null;
    const tile = 512.0;
    double u(double lng) => (lng + 180.0) / 360.0;
    double v(double lat) {
      final c = lat.clamp(-85.05112878, 85.05112878);
      final s = math.sin(c * math.pi / 180.0);
      return 0.5 - math.log((1 + s) / (1 - s)) / (4 * math.pi);
    }

    final b = bearing * math.pi / 180;
    final cb = math.cos(b), sb = math.sin(b);
    final u0 = u(points.first.longitude), v0 = v(points.first.latitude);
    var minX = double.infinity, maxX = -double.infinity;
    var minY = double.infinity, maxY = -double.infinity;
    for (final p in points) {
      if (!p.latitude.isFinite || !p.longitude.isFinite) return null;
      final dx = u(p.longitude) - u0, dy = v(p.latitude) - v0;
      // World → screen axes: the bearing's direction points up.
      final x = dx * cb + dy * sb;
      final y = -dx * sb + dy * cb;
      minX = math.min(minX, x);
      maxX = math.max(maxX, x);
      minY = math.min(minY, y);
      maxY = math.max(maxY, y);
    }
    final du = (maxX - minX) * tile, dv = (maxY - minY) * tile;
    var zoom = maxZoom;
    if (du > 0 || dv > 0) {
      final scale = math.min(
        du > 0 ? w / du : double.infinity,
        dv > 0 ? h / dv : double.infinity,
      );
      zoom = math.log(scale) / math.ln2;
    }
    if (!zoom.isFinite) return null;
    zoom = zoom.clamp(0.0, maxZoom).toDouble();
    final world = tile * math.pow(2.0, zoom).toDouble();
    final shiftX = (left + w / 2) - viewportWidth / 2;
    final shiftY = (top + h / 2) - viewportHeight / 2;
    final cx = (minX + maxX) / 2 - shiftX / world;
    final cy = (minY + maxY) / 2 - shiftY / world;
    // Screen axes → world.
    final cu = u0 + cx * cb - cy * sb;
    final cv = v0 + cx * sb + cy * cb;
    final lat = math.atan(_sinh(math.pi * (1 - 2 * cv))) * 180.0 / math.pi;
    final lng = cu * 360.0 - 180.0;
    if (!lat.isFinite || !lng.isFinite) return null;
    return (center: LatLng(lat, lng), zoom: zoom);
  }

  static double _sinh(double x) => (math.exp(x) - math.exp(-x)) / 2;
}
