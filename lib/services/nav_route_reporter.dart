import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../models/lat_lng.dart';
import 'api_service.dart';

/// What the server answered: the HTTP [status] and whether it [stored] the
/// route. A thrown error = the request never got an answer.
typedef NavRouteSendResult = ({int status, bool stored});
typedef NavRouteSender = Future<NavRouteSendResult> Function(
    int tripId, Map<String, dynamic> body);

/// Sends the line the driver's navigation shows to the server, so the
/// panel's trip map draws THAT route — not one of its own (owner
/// 2026-12-14, "quiero ver la ruta exacta que está haciendo, cómo le
/// aparece a él en el mapa de navegación"). POST /trips/{id}/nav-route.
///
/// The navigation must never notice it:
///  * [report] returns at once and never throws; the simplification and the
///    request run on a later turn of the event loop, never awaited by the
///    navigation's frame, GPS or reroute path.
///  * At most one request every [minGap]; the latest route wins, a pending
///    one goes out after the gap. The same route twice is sent once.
///  * Failures are only a `[NavRouteReporter]` debugPrint; a network error or
///    5xx is retried a couple of times unless a newer route is waiting. The
///    request goes through [ApiService]'s circuit breaker (CLAUDE.md rule 7).
class NavRouteReporter {
  NavRouteReporter._();

  /// The server accepts up to 800; the panel needs far fewer.
  static const int maxPoints = 600;

  /// Douglas–Peucker tolerance: a street-level line loses nothing visible.
  static const double toleranceM = 3.0;

  /// Very long routes are thinned evenly before the simplification so its
  /// cost stays bounded whatever Mapbox hands over (it runs on the UI
  /// isolate, between the navigation's frames).
  static const int _maxWorkPoints = 2000;
  static const int _maxAttempts = 3;

  @visibleForTesting
  static Duration minGap = const Duration(seconds: 5);
  @visibleForTesting
  static Duration retryDelay = const Duration(seconds: 15);
  @visibleForTesting
  static NavRouteSender sender = ApiService.postNavRoute;

  /// Signature of the last route the server KEPT, per trip and leg.
  static final Map<String, int> _sentSig = {};
  static _Payload? _pending;
  static bool _inFlight = false;
  static DateTime? _lastSendAt;
  static Timer? _gapTimer;
  static Timer? _retryTimer;

  /// Report the route the navigation now shows for [tripId]'s [leg]
  /// ('pickup' or 'dropoff'). [etaSeconds] = the drive time of the whole
  /// line, [meters] its length, when known. Fire-and-forget.
  static void report({
    required int tripId,
    required String leg,
    required List<LatLng> points,
    int? etaSeconds,
    int? meters,
  }) {
    try {
      if (tripId <= 0 || (leg != 'pickup' && leg != 'dropoff')) return;
      if (points.length < 2) return;
      // A copy: the navigation may replace its list while we work.
      final snapshot = List<LatLng>.of(points, growable: false);
      Timer.run(() => _prepare(tripId, leg, snapshot, etaSeconds, meters));
    } catch (e) {
      debugPrint('[NavRouteReporter] report skipped: $e');
    }
  }

  static void _prepare(
      int tripId, String leg, List<LatLng> points, int? eta, int? meters) {
    try {
      final coords = simplify(points);
      if (coords.length < 2) return;
      final etaS = eta != null && eta >= 0 && eta <= 86400 ? eta : null;
      final m =
          meters != null && meters >= 0 && meters <= 5000000 ? meters : null;
      final body = <String, dynamic>{
        'leg': leg,
        'coords': coords,
        if (etaS != null) 'eta_s': etaS,
        if (m != null) 'meters': m,
      };
      final sig = Object.hash(
        tripId,
        leg,
        // A route first sent without its minutes goes again once they are
        // known; a minor change of minutes alone does not.
        etaS != null,
        Object.hashAll([for (final c in coords) ...c]),
      );
      final p = _Payload(tripId, leg, sig, body, 0);
      if (_sentSig[p.key] == sig) return;
      if (_pending?.key == p.key && _pending?.sig == sig) return;
      _pending = p; // the latest wins
      _retryTimer?.cancel();
      _retryTimer = null;
      _pump();
    } catch (e) {
      debugPrint('[NavRouteReporter] prepare failed: $e');
    }
  }

  static void _pump() {
    try {
      if (_inFlight) return;
      final p = _pending;
      if (p == null) return;
      if (_sentSig[p.key] == p.sig) {
        _pending = null;
        return;
      }
      final last = _lastSendAt;
      if (last != null) {
        final wait = minGap - DateTime.now().difference(last);
        if (wait > Duration.zero) {
          _gapTimer ??= Timer(wait, () {
            _gapTimer = null;
            _pump();
          });
          return;
        }
      }
      _pending = null;
      _inFlight = true;
      _lastSendAt = DateTime.now();
      unawaited(_send(p));
    } catch (e) {
      _inFlight = false;
      debugPrint('[NavRouteReporter] pump failed: $e');
    }
  }

  static Future<void> _send(_Payload p) async {
    var retry = false;
    try {
      final res = await sender(p.tripId, p.body);
      if (res.status >= 200 && res.status < 300) {
        if (res.stored) {
          if (_sentSig.length > 32) _sentSig.clear();
          _sentSig[p.key] = p.sig;
        } else {
          retry = true;
          debugPrint('[NavRouteReporter] trip ${p.tripId} ${p.leg}: '
              'server did not keep it');
        }
      } else if (res.status >= 500 || res.status == 408 || res.status == 429) {
        retry = true;
        debugPrint('[NavRouteReporter] trip ${p.tripId} ${p.leg}: '
            'HTTP ${res.status}');
      } else {
        // 403 not his trip any more, 404, 409 trip not driven, 422: final.
        debugPrint('[NavRouteReporter] trip ${p.tripId} ${p.leg}: '
            'refused HTTP ${res.status}');
      }
    } catch (e) {
      retry = true;
      debugPrint('[NavRouteReporter] trip ${p.tripId} ${p.leg} failed: '
          '${ApiService.isCircuitOpenError(e) ? 'backend degraded' : e}');
    } finally {
      _inFlight = false;
    }
    if (retry) _scheduleRetry(p);
    _pump();
  }

  static void _scheduleRetry(_Payload p) {
    try {
      if (p.attempt + 1 >= _maxAttempts) {
        debugPrint('[NavRouteReporter] trip ${p.tripId} ${p.leg}: '
            'gave up after $_maxAttempts attempts');
        return;
      }
      if (_pending != null) return; // a newer route goes instead
      _retryTimer?.cancel();
      _retryTimer = Timer(retryDelay, () {
        _retryTimer = null;
        if (_pending != null) return;
        _pending = p.next();
        _pump();
      });
    } catch (e) {
      debugPrint('[NavRouteReporter] retry not scheduled: $e');
    }
  }

  /// [points] as `[lng, lat]` pairs rounded to 6 decimals, at most
  /// [maxPoints], first and last always kept: invalid points dropped, very
  /// long inputs thinned evenly, then Douglas–Peucker at [toleranceM]
  /// (doubled until it fits), consecutive duplicates removed.
  static List<List<double>> simplify(
    List<LatLng> points, {
    double toleranceM = NavRouteReporter.toleranceM,
    int maxPoints = NavRouteReporter.maxPoints,
  }) {
    var pts = [
      for (final p in points)
        if (p.latitude.isFinite &&
            p.longitude.isFinite &&
            p.latitude.abs() <= 90 &&
            p.longitude.abs() <= 180)
          p,
    ];
    if (pts.length < 2) return const [];
    if (pts.length > _maxWorkPoints) pts = _even(pts, _maxWorkPoints);

    // Local metres around the mean latitude: plenty for a tolerance test.
    var latSum = 0.0;
    for (final p in pts) {
      latSum += p.latitude;
    }
    final kx = 111320.0 * math.cos(latSum / pts.length * math.pi / 180);
    const ky = 110540.0;
    final xs = [for (final p in pts) p.longitude * kx];
    final ys = [for (final p in pts) p.latitude * ky];

    // Each wider pass runs only on what the last one kept: the cost is the
    // first pass, whatever the shape.
    var tol = toleranceM <= 0 ? 0.5 : toleranceM;
    var kept = _dp(xs, ys, tol);
    for (var i = 0; i < 12 && kept.length > maxPoints; i++) {
      tol *= 2;
      final sub = _dp(
          [for (final k in kept) xs[k]], [for (final k in kept) ys[k]], tol);
      kept = [for (final j in sub) kept[j]];
    }
    var out = [for (final i in kept) pts[i]];
    if (out.length > maxPoints) out = _even(out, maxPoints);

    double r6(double v) => (v * 1e6).round() / 1e6;
    final res = <List<double>>[];
    for (final p in out) {
      final c = [r6(p.longitude), r6(p.latitude)];
      if (res.isNotEmpty && res.last[0] == c[0] && res.last[1] == c[1]) {
        continue;
      }
      res.add(c);
    }
    return res.length < 2 ? const [] : res;
  }

  /// [n] points spread evenly over [pts], first and last included.
  static List<LatLng> _even(List<LatLng> pts, int n) {
    if (pts.length <= n || n < 2) return pts;
    final step = (pts.length - 1) / (n - 1);
    return [for (var i = 0; i < n; i++) pts[(i * step).round()]];
  }

  /// Iterative Douglas–Peucker over segment distance (a U-turn or a loop
  /// keeps its far end). Returns the kept indices in order.
  static List<int> _dp(List<double> xs, List<double> ys, double tol) {
    final n = xs.length;
    final keep = List<bool>.filled(n, false);
    keep[0] = true;
    keep[n - 1] = true;
    final tol2 = tol * tol;
    final stack = <int>[0, n - 1];
    while (stack.isNotEmpty) {
      final b = stack.removeLast();
      final a = stack.removeLast();
      if (b <= a + 1) continue;
      final ax = xs[a], ay = ys[a];
      final dx = xs[b] - ax, dy = ys[b] - ay;
      final len2 = dx * dx + dy * dy;
      var maxD = -1.0;
      var idx = -1;
      for (var i = a + 1; i < b; i++) {
        var px = xs[i] - ax, py = ys[i] - ay;
        if (len2 > 0) {
          final t = ((px * dx + py * dy) / len2).clamp(0.0, 1.0);
          px -= t * dx;
          py -= t * dy;
        }
        final d2 = px * px + py * py;
        if (d2 > maxD) {
          maxD = d2;
          idx = i;
        }
      }
      if (idx > 0 && maxD > tol2) {
        keep[idx] = true;
        stack
          ..add(a)
          ..add(idx)
          ..add(idx)
          ..add(b);
      }
    }
    return [
      for (var i = 0; i < n; i++)
        if (keep[i]) i
    ];
  }

  @visibleForTesting
  static void resetForTest() {
    _gapTimer?.cancel();
    _retryTimer?.cancel();
    _gapTimer = null;
    _retryTimer = null;
    _pending = null;
    _inFlight = false;
    _lastSendAt = null;
    _sentSig.clear();
    minGap = const Duration(seconds: 5);
    retryDelay = const Duration(seconds: 15);
    sender = ApiService.postNavRoute;
  }
}

class _Payload {
  _Payload(this.tripId, this.leg, this.sig, this.body, this.attempt);
  final int tripId;
  final String leg;
  final int sig;
  final Map<String, dynamic> body;
  final int attempt;

  String get key => '$tripId:$leg';

  _Payload next() => _Payload(tripId, leg, sig, body, attempt + 1);
}
