import 'dart:io';

import 'package:cruise_app/map/tracking_map_camera.dart';
import 'package:cruise_app/map/tracking_map_car.dart';
import 'package:cruise_app/map/tracking_map_route.dart';
import 'package:cruise_app/map/tracking_route_glow.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:flutter_test/flutter_test.dart';

/// Heat (2026-12-25, "los teléfonos se calientan"): the rider's trip map ran
/// one ticker on every vsync for the whole trip and, per frame, re-sent the
/// car, the whole remaining polyline, the glow gradient and the camera even
/// with the driver parked at a light. These pin the rule that replaced it:
/// a frame that changes nothing on screen costs no platform-channel write —
/// and a frame that DOES change something still goes out, every time, so
/// the car, the line and the camera move exactly as before while it drives.
void main() {
  String read(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');
  String bodyOf(String src, String head, {int maxLen = 2000}) {
    final at = src.indexOf(head);
    expect(at, isNonNegative, reason: 'missing: $head');
    return src.substring(at, (at + maxLen).clamp(0, src.length));
  }

  group('car annotation writes (CarWriteGate)', () {
    const a = LatLng(25.98, -80.14);

    test('a moving car writes every frame', () {
      final g = CarWriteGate();
      var now = 0;
      for (var i = 0; i < 120; i++) {
        final p = LatLng(a.latitude + i * 1e-6, a.longitude); // ~11 cm/frame
        expect(g.wants(p, 90, now), isTrue, reason: 'frame $i');
        g.landed(p, 90, now);
        now += 16;
      }
    });

    test('a turn in place writes too', () {
      final g = CarWriteGate()..landed(a, 10, 0);
      expect(g.wants(a, 10.2, 16), isTrue);
      // …measured the short way round: 359.98° → 0.01° is 0.03°, not 360°.
      final h = CarWriteGate();
      h.landed(a, 359.98, 0);
      h.landed(a, 359.98, 16);
      h.landed(a, 359.98, 32);
      expect(h.wants(a, 0.01, 48), isFalse);
    });

    test('the final value is sent again, then a parked car goes quiet', () {
      final g = CarWriteGate();
      var now = 0;
      g.landed(a, 90, now); // the last frame of the move
      var writes = 0;
      // Ten seconds of parked frames at 60 fps.
      for (var i = 0; i < 600; i++) {
        now += 16;
        if (g.wants(a, 90, now)) {
          writes++;
          g.landed(a, 90, now);
        }
      }
      // kCarSettleWrites straight away (rule 25: the last step is the one
      // most likely lost) + one keep-alive every kCarIdleRewriteMs.
      expect(writes, greaterThanOrEqualTo(kCarSettleWrites));
      expect(writes, lessThanOrEqualTo(kCarSettleWrites + 5));
      expect(kCarIdleRewriteMs, inInclusiveRange(1000, 3000));
    });

    test('a slow creep is measured against what LANDED, so it never hides',
        () {
      final g = CarWriteGate();
      g.landed(a, 90, 0);
      g.landed(a, 90, 1);
      g.landed(a, 90, 2); // settled
      var lat = a.latitude;
      var wrote = false;
      for (var i = 1; i <= 40 && !wrote; i++) {
        lat += 2e-8; // 2 mm a frame — under the tolerance each time
        wrote = g.wants(LatLng(lat, a.longitude), 90, 2 + i);
      }
      expect(wrote, isTrue, reason: 'the creep adds up and is written');
    });

    test('a write by someone else (size, opacity) is re-sent while parked',
        () {
      final g = CarWriteGate();
      g.landed(a, 90, 0);
      g.landed(a, 90, 1);
      g.landed(a, 90, 2);
      expect(g.wants(a, 90, 3), isFalse);
      g.owe();
      expect(g.wants(a, 90, 4), isTrue);
    });

    test('a new annotation knows nothing: the first frame writes', () {
      final g = CarWriteGate()
        ..landed(a, 90, 0)
        ..forget();
      expect(g.wants(a, 90, 1), isTrue);
    });

    test('wired: gate before the pipeline, owed after pop-in and hide', () {
      final car = read('lib/map/tracking_map_car.dart');
      final upd = bodyOf(car, 'Future<void> updatePosition(', maxLen: 2600);
      final gate = upd.indexOf('!_gate.wants(pos, bearing');
      final pending = upd.indexOf('_pendingPos = pos;');
      expect(gate, isNonNegative);
      expect(pending, greaterThan(gate),
          reason: 'a skipped frame never queues a write');
      expect(upd, contains('!_writeInFlight &&'),
          reason: 'a frame arriving mid-write is still kept as the newest');
      final flush = bodyOf(car, 'void _flushCarWrite(', maxLen: 1800);
      expect(flush, contains('_gate.landed('),
          reason: 'only a write that completed counts as on the map');
      expect(flush, contains('_gate.forget();'),
          reason: 'a failed write is not remembered');
      expect(bodyOf(car, 'void _animateCarPopIn(', maxLen: 1900),
          contains('_gate.owe();'));
      expect(bodyOf(car, 'Future<void> setHidden(bool hidden)', maxLen: 600),
          contains('_gate.owe();'));
      // Rule 17 stays: one annotation, deleteAll before create.
      expect(upd, contains('await mgr.deleteAll();'));
    });
  });

  group('route trim behind the car', () {
    test('trims on the first call and once the car advanced a metre', () {
      expect(routeEraseNeeded(projectedM: 120, lastErasedM: null), isTrue);
      expect(routeEraseNeeded(projectedM: 120.4, lastErasedM: 120), isFalse);
      expect(routeEraseNeeded(projectedM: 121.0, lastErasedM: 120), isTrue);
      // A reroute can put the car "behind" the old cut: still a change.
      expect(routeEraseNeeded(projectedM: 100, lastErasedM: 120), isTrue);
      // Under a pixel of the rider's map (0.76 m/pt at zoom 16.5).
      expect(kRouteEraseMinAdvanceM, inInclusiveRange(0.5, 1.5));
    });

    test('a moving car is trimmed within ~1 m; a parked one never', () {
      // The trim is asked for every 66 ms. Highway (25 m/s): every slot.
      // City (8 m/s, 0.53 m a slot): every second slot — the cut is never
      // more than ~1.5 m behind the car's centre, under the car icon.
      for (final (speed, minTrims) in [(25.0, 30), (8.0, 14)]) {
        var last = 0.0;
        var trims = 0;
        var worstLag = 0.0;
        for (var i = 1; i <= 30; i++) {
          final m = i * speed * 0.066;
          if (routeEraseNeeded(projectedM: m, lastErasedM: last)) {
            trims++;
            last = m;
          }
          if (m - last > worstLag) worstLag = m - last;
        }
        expect(trims, greaterThanOrEqualTo(minTrims), reason: '$speed m/s');
        expect(worstLag, lessThan(kRouteEraseMinAdvanceM));
      }
      var trims = 0;
      for (var i = 0; i < 150; i++) {
        if (routeEraseNeeded(projectedM: 300.2, lastErasedM: 300)) trims++;
      }
      expect(trims, 0);
    });

    test('skipped only when the line on screen is the one the trim wrote',
        () {
      final route = read('lib/map/tracking_map_route.dart');
      final still = bodyOf(route, 'bool get _eraseStillOnScreen =>',
          maxLen: 320);
      expect(still, contains('_lineSettled'));
      expect(still, contains('identical(_erasedCoords, _drawnCoords)'));
      expect(still, contains('identical(_erasedAnnot, _remainingRouteAnnot)'));
      expect(still, contains('identical(_erasedRoute, _routePts)'));
      final erase =
          bodyOf(route, 'Future<void> eraseRouteBehindCar(', maxLen: 3300);
      expect(erase, contains('lastErasedM: onScreen ? _erasedM : null'));
      // Remembered only after the write landed, and forgotten if it threw.
      final write = erase.indexOf('await mgr.update(annot);');
      final mark = erase.indexOf('_erasedCoords = validRemaining;');
      expect(write, isNonNegative);
      expect(mark, greaterThan(write));
      expect(erase, contains('_erasedCoords = null;'));
    });
  });

  group('route glow', () {
    test('rests after the car has been stopped a few seconds', () {
      expect(routeGlowShouldRest(0), isFalse);
      expect(routeGlowShouldRest(kRouteGlowParkedRestMs - 1), isFalse);
      expect(routeGlowShouldRest(kRouteGlowParkedRestMs), isTrue);
      // "A few seconds": longer than two passes, shorter than a long light.
      expect(kRouteGlowParkedRestMs, inInclusiveRange(4000, 10000));
      expect(kRouteGlowParkedRestMs, greaterThan(kRouteGlowPassMs * 2));
    });

    test('it stops only BETWEEN passes and restarts from the car', () {
      final glow = read('lib/map/tracking_route_glow.dart');
      final tick = bodyOf(glow, 'void _onTick(Duration elapsed) {');
      final newPass = tick.indexOf('ms - _passStartMs >= kRouteGlowPassMs');
      final rest = tick.indexOf('routeGlowShouldRest(');
      final write = tick.indexOf('_writeGradient(');
      expect(newPass, isNonNegative);
      expect(rest, greaterThan(newPass),
          reason: 'the rest is decided at a pass boundary — the band is '
              'off the line there, so nothing is seen to stop');
      expect(write, greaterThan(rest));
      expect(tick, contains('_passStartMs >= 0 &&'),
          reason: 'a fresh start always plays at least one pass');
      // Woken by the car moving, a new line, a style reload, the app
      // coming back — and every start is the start of a pass.
      final upd = bodyOf(glow, 'void update({required bool allowed}) {');
      expect(upd, contains('if (!_headMoved(line, now)) return;'));
      expect(bodyOf(glow, 'void lineReplaced() {', maxLen: 400),
          contains('_resting = false;'));
      expect(bodyOf(glow, 'void reset() {', maxLen: 700),
          contains('_resting = false;'));
      final life = bodyOf(glow, 'void didChangeAppLifecycleState(');
      expect(life, contains('_resting = false;'));
      expect(bodyOf(glow, 'void _start() {', maxLen: 500),
          contains('_passStartMs = -1;'));
    });
  });

  group('follow camera (driver on the way)', () {
    const c = LatLng(25.98, -80.14);

    test('nothing written yet → write', () {
      expect(
          followFrameChanged(
              center: c, zoom: 15, lastCenter: null, lastZoom: null),
          isTrue);
    });

    test('a parked driver: the glide lands and the frames stop', () {
      // The glide: 6 % of the gap per frame toward a target that stays put.
      var center = c;
      const target = LatLng(25.9812, -80.1385);
      LatLng? written;
      double? writtenZoom;
      var writes = 0;
      for (var i = 0; i < 600; i++) {
        center = LatLng(
          center.latitude + (target.latitude - center.latitude) * 0.06,
          center.longitude + (target.longitude - center.longitude) * 0.06,
        );
        if (followFrameChanged(
            center: center,
            zoom: 15,
            lastCenter: written,
            lastZoom: writtenZoom)) {
          writes++;
          written = center;
          writtenZoom = 15;
        }
      }
      // Ten seconds of frames: the glide itself, then silence.
      expect(writes, lessThan(200));
      expect(writes, greaterThan(20));
    });

    test('a moving car near the pickup still writes (near) every frame', () {
      // 10 m/s at zoom 16.5 → 0.17 m per frame, twice the 0.1 px floor.
      var lat = c.latitude;
      var written = c;
      var writes = 0;
      for (var i = 0; i < 60; i++) {
        lat += 0.17 / 110540.0;
        final p = LatLng(lat, c.longitude);
        if (followFrameChanged(
            center: p, zoom: 16.5, lastCenter: written, lastZoom: 16.5)) {
          writes++;
          written = p;
        }
      }
      expect(writes, 60);
    });

    test('zoom alone counts', () {
      expect(
          followFrameChanged(
              center: c, zoom: 15.001, lastCenter: c, lastZoom: 15),
          isTrue);
      expect(
          followFrameChanged(
              center: c, zoom: 15.0001, lastCenter: c, lastZoom: 15),
          isFalse);
    });

    test('wired after the glide, with a keep-alive and the padding', () {
      final cam = read('lib/map/tracking_map_camera.dart');
      final follow = bodyOf(cam, 'void updateFollowFrame({', maxLen: 7000);
      final glide = follow.indexOf('final k = tf(0.06);');
      final gate = follow.indexOf('!followFrameChanged(');
      final send = follow.indexOf('.setCamera(');
      expect(glide, isNonNegative);
      expect(gate, greaterThan(glide),
          reason: 'the glide keeps running; only the write is skipped');
      expect(send, greaterThan(gate));
      expect(follow, contains('sinceMs < kFollowFrameKeepAliveMs'));
      expect(follow, contains('padSum != _followWrittenPadSum'),
          reason: 'a sheet that changed height is a new picture');
      expect(kFollowFrameKeepAliveMs, inInclusiveRange(500, 2000));
      // Handing the camera back re-seeds: nothing is assumed on the map.
      expect(bodyOf(cam, 'void resetFollowFraming() {', maxLen: 400),
          contains('_followWrittenAt = null;'));
    });
  });

  group('the frame ticker sleeps while nothing on the map changes', () {
    final screen = read('lib/screens/rider_tracking_screen.dart');
    final ctrl = read('lib/controllers/rider_tracking_controller.dart');
    final cam = read('lib/map/tracking_map_camera.dart');

    test('only after ten seconds of an unchanged car and a camera at rest',
        () {
      expect(screen, contains('const int _kParkedAfterMs = 10000;'));
      final park = bodyOf(ctrl, 'void _parkTickerIfStill() {', maxLen: 1500);
      // Measured on what is DRAWN — exact equality, no tolerance to hide a
      // slow car under.
      expect(park, contains('still.latitude == _animPos.latitude'));
      expect(park, contains('still.longitude == _animPos.longitude'));
      expect(park, contains('_stillBearing == _animBearing'));
      expect(park, contains('_mapCamera?.followFrameBusy'));
      final gate = park.indexOf('nowMs - _stillSinceMs < _kParkedAfterMs');
      final stop = park.indexOf('_interpTicker?.stop();');
      expect(gate, isNonNegative);
      expect(stop, greaterThan(gate));
      expect(park, contains('if (kIsWeb) return;'));
    });

    test('it runs last in the frame, after the car, trim, glow and approach',
        () {
      final interp =
          bodyOf(ctrl, 'void _interpolate(Duration elapsed) {', maxLen: 3600);
      final car = interp.indexOf('_updateCarSmooth();');
      final glow = interp.indexOf('_syncRouteGlow();');
      final park = interp.indexOf('_parkTickerIfStill();');
      expect(car, isNonNegative);
      expect(glow, greaterThan(car));
      expect(park, greaterThan(glow));
    });

    test('a driver position, the app coming back and a 250 ms look wake it',
        () {
      // Every GPS packet starts a stopped ticker before anything else.
      final gps = ctrl.indexOf(
          '// Always wake up the ticker on new GPS data — restarts if idle or stopped.');
      expect(gps, isNonNegative);
      expect(ctrl.substring(gps, gps + 260), contains('_interpTicker!.start();'));
      final park = bodyOf(ctrl, 'void _parkTickerIfStill() {', maxLen: 1500);
      expect(park, contains('Duration(milliseconds: _kParkedWakeMs)'));
      expect(park, contains('t.start();'));
      expect(park, contains('_appInBackground'));
      final m = RegExp(r'const int _kParkedWakeMs = (\d+);').firstMatch(screen);
      expect(int.parse(m!.group(1)!), inInclusiveRange(100, 500));
      // Under SmoothMotion's own "frames were paused" threshold (1 s), so a
      // sleeping ticker is never mistaken for a resume from the background.
      expect(int.parse(m.group(1)!), lessThan(1000));
    });

    test('a gliding camera keeps it awake', () {
      final busy = bodyOf(cam, 'bool get followFrameBusy {', maxLen: 260);
      expect(busy, contains('_followBusyAt'));
      final follow = bodyOf(cam, 'void updateFollowFrame({', maxLen: 7000);
      // Busy on entry (seeding, landing, gliding)…
      expect(follow.indexOf('_followBusyAt = DateTime.now();'),
          lessThan(follow.indexOf('final framePad =')));
      // …at rest only once there is nothing to send AND the glide arrived.
      final rest = follow.indexOf('_followBusyAt = null;');
      expect(rest, greaterThan(follow.indexOf('final k = tf(0.06);')));
      expect(follow.substring(rest - 260, rest), contains('lastCenter: target,'));
    });

    test('the timer dies with the screen', () {
      expect(bodyOf(screen, 'void dispose() {', maxLen: 1100),
          contains('_parkedWakeTimer?.cancel();'));
    });
  });

  group('rider trip screen in the background', () {
    final screen = read('lib/screens/rider_tracking_screen.dart');
    final ctrl = read('lib/controllers/rider_tracking_controller.dart');

    test('it listens to the app lifecycle, and stops listening', () {
      expect(screen,
          contains('with TickerProviderStateMixin, WidgetsBindingObserver'));
      expect(bodyOf(screen, 'void initState() {', maxLen: 300),
          contains('WidgetsBinding.instance.addObserver(this);'));
      expect(bodyOf(screen, 'void dispose() {', maxLen: 300),
          contains('WidgetsBinding.instance.removeObserver(this);'));
      expect(screen, contains('_onAppLifecycle(state);'));
    });

    test('background: ticker stopped, poll slowed (never stopped)', () {
      final life =
          bodyOf(ctrl, 'void _onAppLifecycle(AppLifecycleState state) {');
      expect(life, contains('AppLifecycleState.paused'));
      expect(life, contains('AppLifecycleState.hidden'));
      expect(life, isNot(contains('AppLifecycleState.inactive')),
          reason: 'inactive = still on screen under a system sheet');
      expect(life, contains('_interpTicker?.stop();'));
      expect(life, isNot(contains('_statusPollTimer?.cancel()')),
          reason: 'a live trip is never left without its status poll');
      final tick = bodyOf(ctrl, 'void _pollTick() {', maxLen: 500);
      expect(tick, contains('_kBackgroundPollMs'));
      expect(tick, contains('_pollBackendTripStatus();'));
      expect(screen, contains('const int _kBackgroundPollMs = 10000;'));
    });

    test('every status timer goes through the gate', () {
      // Timer callbacks may not call the poll directly any more.
      final direct = RegExp(
              r'Timer\.periodic\(const Duration\(seconds: \d+\), \(_\) \{\s*_pollBackendTripStatus\(\);')
          .allMatches(ctrl);
      expect(direct, isEmpty);
      expect('_pollTick();'.allMatches(ctrl).length, greaterThanOrEqualTo(3));
    });

    test('foreground: ticker back, one poll at once', () {
      final life =
          bodyOf(ctrl, 'void _onAppLifecycle(AppLifecycleState state) {');
      final resumed = life.indexOf('AppLifecycleState.resumed');
      final paused = life.indexOf('AppLifecycleState.paused');
      final body = life.substring(resumed, paused);
      expect(body, contains('_appInBackground = false;'));
      expect(body, contains('t.start();'));
      expect(body, contains('unawaited(_pollBackendTripStatus());'));
    });

    test('the state save slows down too', () {
      final save = bodyOf(ctrl, '_rideSaveTimer = Timer.periodic(', maxLen: 600);
      expect(save, contains('_kBackgroundSaveMs'));
      expect(save, contains('_saveRideState();'));
    });

    test('the pulse nobody read is gone', () {
      expect(screen, isNot(contains('_etaPulse')));
      for (final f in Directory('lib/widgets/tracking')
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))) {
        expect(f.readAsStringSync(), isNot(contains('_etaPulse')),
            reason: f.path);
      }
    });
  });
}
