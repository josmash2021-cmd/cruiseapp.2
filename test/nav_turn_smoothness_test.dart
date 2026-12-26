import 'dart:io';
import 'dart:math' as math;

import 'package:cruise_app/map/driver_road_lock.dart';
import 'package:cruise_app/map/route_fillet.dart';
import 'package:cruise_app/map/route_follower.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:cruise_app/utils/route_splice.dart';
import 'package:cruise_app/utils/smooth_motion.dart';
import 'package:flutter_test/flutter_test.dart';

/// Owner 2026-12-15: "la cámara no gira fluido si va girando el conductor".
///
/// The navigation's frame, driven with the REAL dot glide (SmoothMotion, the
/// one inside GoldLocationDot), route follower and road lock, on the real
/// corner of Gulfstream Way: fixes once a second, ±2 m of GPS noise, handed
/// over 0.35 s after capture. Two defects, both in the nav's own rules:
///
///  1. The follower (the arrow's place and heading — what the camera
///     copies) only stepped on frames when the dot's OWN glide moved
///     (GoldLocationDot calls onFrame only then). At its aim, or holding a
///     lead after a braking fix, the dot skips a frame: the map froze and
///     lurched on — per-frame jumps of 400–550 m/s². Now the settle ticker
///     runs the nav frame on every vsync the dot did not.
///  2. Under 1.5 m/s (back at 2) the heading left the follower's curve for
///     the dot, aimed at the road lock — the RAW polyline segment, which
///     flips by the whole turn at its vertex. A slow corner (a right turn
///     from a stop) swung the camera at the 120°/s cap; at a red light the
///     heading drifted ~15° while parked. Now the curve steers whenever the
///     car moves, and parked the heading holds.
void main() {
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
  const corner = 226.0; // metres along the route to the turn

  double arc(double from, double to) {
    var d = (to - from) % 360;
    if (d > 180) d -= 360;
    if (d < -180) d += 360;
    return d;
  }

  // The nav's frame (driver_nav_view.dart), [now] = the 2026-12-15 rules,
  // otherwise the ones they replace. Every class is the app's own.
  _Run drive(double Function(double s, double t) v, {required bool now}) {
    var clock = DateTime(2026, 12, 15, 12);
    final dot = SmoothMotion(clock: () => clock);
    final f = RouteFollower(
        clock: () => clock,
        sameClock: true,
        cornerReachM: FilletedRoute.navReachM);
    f.setRoute(route);
    final lock = DriverRoadLock();
    final rnd = math.Random(7);
    const dt = 1 / 60;
    var s = 150.0, t = 0.0, nextFix = 0.0, lastChase = -1.0;
    var speed = 0.0; // _speedMps (0.9 m/s deadband)
    var steers = false;
    double? heading; // _headingShown = the camera bearing
    LatLng? drawn; // _renderPos
    final pending = <(double, double, LatLng, double)>[];
    final r = _Run();
    double? prevV, prevSp;
    LatLng? prevDrawn;
    while (s < 320) {
      if (t >= nextFix - 1e-9) {
        final p = RouteSplice.pointAlong(route, route.first, s)!.$1;
        pending.add((
          t + 0.35,
          t,
          LatLng(p.latitude + (rnd.nextDouble() - .5) * 4 / 110540,
              p.longitude + (rnd.nextDouble() - .5) * 4 / 100000),
          v(s, t),
        ));
        nextFix += 1;
      }
      while (pending.isNotEmpty && pending.first.$1 <= t + 1e-9) {
        // _onGpsFix
        final fx = pending.removeAt(0);
        final capMs = clock.millisecondsSinceEpoch - (t - fx.$2) * 1000;
        speed = fx.$4 < 0.9 ? 0 : fx.$4;
        final res = lock.project(route, fx.$3, speedMps: speed);
        final roadLock = res.trusted ? res.bearing : null;
        f.onFix(fx.$3.latitude, fx.$3.longitude,
            speedMps: fx.$4, timestampMs: capMs, drawnNow: drawn);
        final aim = now
            ? (f.active ? f.bearing : roadLock)
            : (speed < 2 ? roadLock : (f.active ? f.bearing : roadLock));
        final p = res.point;
        if (p != null) {
          dot.setTarget(p.latitude, p.longitude,
              bearing: aim, accuracyM: 5, timestampMs: capMs, speedMps: fx.$4);
        }
        final h = now && f.active ? f.bearing : res.bearing;
        if (speed >= 1.0 && h != null) dot.setBearing(h);
      }
      clock = clock.add(const Duration(microseconds: 16667));
      final followerMoving = f.moving;
      final dotMoved = dot.tick(dt); // GoldLocationDot: onFrame only if moved
      void stepHeading() {
        if (!f.active) {
          steers = false;
        } else if (now) {
          steers = speed > 0;
        } else if (speed >= 2.0) {
          steers = true;
        } else if (speed < 1.5) {
          steers = false;
        }
        final target = steers ? f.bearing : dot.bearing;
        final prev = heading;
        heading = prev == null
            ? target
            : (prev + arc(prev, target).clamp(-120 * dt, 120 * dt) + 360) % 360;
      }

      if (dotMoved || (now && followerMoving)) {
        // _onDotFrame (from the dot's ticker, or now the settle ticker)
        f.tick(dt);
        drawn = f.position ?? drawn;
        final aim = now
            ? (f.active ? f.bearing : null)
            : (speed < 2.0 ? null : f.bearing);
        if (aim != null && speed >= 1.0) dot.setBearing(aim); // _onDotTick
        stepHeading();
        lastChase = t;
      } else if (!now && t - lastChase >= 0.040) {
        stepHeading(); // the old settle ticker: no follower step
        lastChase = t;
      }
      if (t > 3 && heading != null && drawn != null) {
        if (prevV != null || r.bearings.isNotEmpty) {
          final w = arc(r.bearings.last, heading!) / dt;
          r.maxTurnRate = math.max(r.maxTurnRate, w.abs());
          if (prevV != null) {
            r.maxTurnAccel = math.max(r.maxTurnAccel, (w - prevV).abs() / dt);
          }
          prevV = w;
        }
        r.bearings.add(heading!);
        if (prevDrawn != null) {
          final m = RouteSplice.haversineM(prevDrawn, drawn);
          if (followerMoving && m < 1e-4) r.stalls++;
          final sp = m / dt;
          if (prevSp != null) {
            r.maxLinAccel = math.max(r.maxLinAccel, (sp - prevSp).abs() / dt);
          }
          prevSp = sp;
        }
        prevDrawn = drawn;
        if (v(s, t) == 0) {
          r.parkedMin = math.min(r.parkedMin, heading!);
          r.parkedMax = math.max(r.parkedMax, heading!);
        }
      }
      s += v(s, t) * dt;
      t += dt;
    }
    return r;
  }

  // Braking to 6 m/s for the turn, then away (the corner of the video).
  double brake(double s, double _) {
    if (s < corner - 50) return 11;
    if (s < corner) return 11 - 5 * (s - (corner - 50)) / 50;
    if (s < corner + 20) return 6;
    if (s < corner + 94) return 6 + 5 * (s - (corner + 20)) / 74;
    return 11;
  }

  // A slow corner: down to 1.2 m/s through the turn.
  double slowTurn(double s, double _) {
    if (s < corner - 50) return 8;
    if (s < corner - 10) return 8 - 6.8 * (s - (corner - 50)) / 40;
    if (s < corner + 25) return 1.2;
    if (s < corner + 94) return 1.2 + 7 * (s - (corner + 25)) / 69;
    return 8.2;
  }

  // Stopped 15 s at a light 8 m before the corner, then the turn.
  double Function(double, double) light() {
    double? t0;
    // Inside the corner's rounding (4 m each side since 2026-12-25).
    const stopAt = corner - 2;
    return (s, t) {
      if (t0 == null) {
        if (s < stopAt - 32) return 8;
        if (stopAt - s < 0.3) {
          t0 = t;
          return 0;
        }
        return math.max(0.5, 8 * math.sqrt((stopAt - s) / 32));
      }
      if (t < t0! + 15) return 0;
      return math.min(8, 0.4 + 1.5 * (t - t0! - 15));
    };
  }

  test('the map never freezes a frame while the arrow moves', () {
    final before = drive(brake, now: false);
    final after = drive(brake, now: true);
    expect(before.stalls, greaterThan(0));
    expect(before.maxLinAccel, greaterThan(300),
        reason: 'a skipped frame and the lurch after it');
    expect(after.stalls, 0);
    expect(after.maxLinAccel, lessThan(20),
        reason: '${after.maxLinAccel.toStringAsFixed(1)} m/s² '
            '(was ${before.maxLinAccel.toStringAsFixed(0)})');
    final slow = drive(slowTurn, now: true);
    expect(slow.stalls, 0);
    expect(slow.maxLinAccel, lessThan(20));
  });

  test('a slow corner turns with the curve, never at the 120°/s cap', () {
    final before = drive(slowTurn, now: false);
    final after = drive(slowTurn, now: true);
    expect(before.maxTurnRate, greaterThan(100),
        reason: 'the raw segment flipped at the vertex');
    expect(after.maxTurnRate, lessThan(15),
        reason: '${after.maxTurnRate.toStringAsFixed(1)}°/s');
    expect(after.maxTurnAccel, lessThan(100),
        reason: '${after.maxTurnAccel.toStringAsFixed(0)}°/s² '
            '(was ${before.maxTurnAccel.toStringAsFixed(0)})');
    // And the corner of the video is no worse than it was.
    final b = drive(brake, now: false), a = drive(brake, now: true);
    expect(a.maxTurnRate, lessThanOrEqualTo(b.maxTurnRate + 0.5));
    expect(a.maxTurnAccel, lessThanOrEqualTo(b.maxTurnAccel + 1));
  });

  test('parked at a light the heading holds, and the turn after is smooth',
      () {
    final before = drive(light(), now: false);
    final after = drive(light(), now: true);
    expect(before.parkedMax - before.parkedMin, greaterThan(10),
        reason: 'it used to swing to the raw segment while parked');
    // Under 3°: with the crisp corner the last centimetres of the crawl
    // turn more degrees than they did on the 12 m curve (it was < 1°).
    expect(after.parkedMax - after.parkedMin, lessThan(3.0),
        reason: 'held: ${(after.parkedMax - after.parkedMin).toStringAsFixed(2)}°');
    expect(before.maxTurnRate, greaterThan(100));
    // Under 60°/s: the crisp corner (4 m each side, 2026-12-25) turns in
    // less road than the 12 m curve did (it was < 30), still half the cap.
    expect(after.maxTurnRate, lessThan(60));
  });

  final nav = File('lib/screens/driver/driver_nav_view.dart')
      .readAsStringSync()
      .replaceAll('\r\n', '\n');
  String body(String head, [int len = 1600]) {
    final i = nav.indexOf(head);
    expect(i, isNonNegative, reason: head);
    return nav.substring(i, math.min(nav.length, i + len));
  }

  test('the nav runs its frame on every vsync the arrow moves', () {
    final dotFrame = body('  void _onDotFrame() {', 120);
    expect(dotFrame, contains('if (!_claimNavFrame()) return;'),
        reason: 'once per vsync, whichever ticker comes first');
    final settle = body('  void _onCamSettleTick(Duration elapsed) {', 1500);
    expect(settle, contains('if (dt > 0) _onDotFrame();'),
        reason: 'the settle ticker runs the whole frame, follower included');
    expect(settle, contains('!_followerMoving'));
    expect(settle, isNot(contains('Duration(milliseconds: 40)')),
        reason: 'no more waiting 40 ms for a dot frame that is not coming');
    expect(body('  void _ensureCamSettle() {', 200),
        contains('!_followerMoving'));
    expect(nav, contains('bool get _followerMoving => '
        '!_offRouteDetached && _follower.moving;'));
    final claim = body('  bool _claimNavFrame() {', 500);
    expect(claim, contains('binding.currentFrameTimeStamp'));
  });

  test('on the line the curve steers at every speed it moves', () {
    final aim = body('  double? _navAimBearing(LatLng onLine) {', 300);
    expect(aim, isNot(contains('_speedMps')),
        reason: 'no speed gate back to the raw road lock');
    expect(aim, contains('return _follower.bearing;'));
    expect(body('  void _stepArrowHeading() {', 300),
        contains('_followerSteers = onLine && _speedMps > 0;'));
    final fix = body('  void _onGpsFix(Position pos) {', 7000);
    expect(fix, contains('final h = _followerAim ?? _routeHeadingFor(fixLL);'),
        reason: 'each fix aims the dot at the curve too, not the raw segment');
    expect(nav, contains('double? get _followerAim =>\n'
        '      !_offRouteDetached && _follower.active ? _follower.bearing : null;'));
  });

  test('the chase zoom eases in and out (no 0 → 0.5/s step mid-turn)', () {
    final frame = body('  void _chaseFrame(double dt) {', 2600);
    expect(frame, contains('_kZoomOmega * _kZoomOmega * (target - _chaseZoom)'));
    expect(frame, contains('.clamp(-_zoomLerpPerSec, _zoomLerpPerSec)'));
    expect(frame, isNot(contains('_chaseZoom += _chaseZoom < target')));
  });
}

class _Run {
  final List<double> bearings = [];
  double maxTurnRate = 0, maxTurnAccel = 0, maxLinAccel = 0;
  int stalls = 0;
  double parkedMin = 999, parkedMax = -999;
}
