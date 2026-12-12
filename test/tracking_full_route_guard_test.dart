import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guardian for the onTrip full-route framing fix (user spec 2026-08-08):
/// while the trip is running, the rider's camera must ALWAYS frame the
/// complete pickup→dropoff route, not the remaining car→dropoff leg.
///
/// The camera paths need a live Mapbox surface, so what a source test CAN
/// pin is the data discipline that keeps the frame honest:
///   1. `_tripFramePoints` frames `_tripRoutePts` (the immutable full-trip
///      polyline) with `_routePts` only as fallback.
///   2. The traffic refresh (every 2 min) replaces `_routePts` for the
///      erase/ETA but never touches the framing list `_tripRoutePts`.
///   3. `_applyReroutedPolyline` splices the drawn geometry without
///      touching `_tripRoutePts` either.
///   4. `updateFollowFrame`'s seed flyTo only marks `_followZoom/_followCenter`
///      as seeded after the flyTo actually went out — a failed flyTo un-seeds
///      so the next frame retries.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final view =
      File('lib/widgets/tracking/tracking_map_view.dart').readAsStringSync();
  final ctrl = File('lib/controllers/rider_tracking_controller.dart')
      .readAsStringSync();
  final cam =
      File('lib/map/tracking_map_camera.dart').readAsStringSync();
  final screen = File('lib/screens/rider_tracking_screen.dart')
      .readAsStringSync();

  group('_tripFramePoints frames the whole trip', () {
    test('uses _tripRoutePts with _routePts only as fallback', () {
      final fn = RegExp(r'List<LatLng> _tripFramePoints\(\) \{');
      final start = fn.firstMatch(view)!.end;
      final body = view.substring(start, start + 1500);
      final trip = body.indexOf('_tripRoutePts');
      final fallback = body.indexOf('pts.addAll(_routePts)');
      expect(trip, isNonNegative,
          reason: '_tripFramePoints must read the full-trip polyline '
              '(_tripRoutePts) — framing _routePts collapses the box to '
              'car→dropoff after the first traffic refresh');
      expect(fallback, isNonNegative,
          reason: '_routePts stays as fallback for paths where the trip '
              'route never seeded');
      expect(trip, lessThan(fallback),
          reason: 'the trip-route branch must come before the fallback');
      expect(
          body.substring(trip, fallback).contains('_tripRoutePts.length >= 2'),
          isTrue,
          reason: 'the trip route is only used when it holds a real polyline');
    });
  });

  group('traffic refresh never touches the framing list', () {
    test('_refreshTraffic does not assign _tripRoutePts', () {
      final fn = RegExp(r'Future<void> _refreshTraffic\(\) async \{');
      final start = fn.firstMatch(ctrl)!.end;
      // The whole refresh body up to the next method declaration.
      final end = ctrl.indexOf(RegExp(r'\n  ///'), start);
      final body = ctrl.substring(start, end > start ? end : start + 2500);
      expect(body.contains('_routePts = result.points'), isTrue,
          reason: 'the refresh still updates the drawn/erase geometry');
      expect(body.contains('_tripRoutePts ='), isFalse,
          reason: 'reassigning _tripRoutePts to the remaining car→dropoff '
              'leg collapses the onTrip camera frame — this IS the bug');
    });
  });

  group('_applyReroutedPolyline never touches the framing list', () {
    test('splices _routePts only', () {
      final fn = RegExp(
          r'Future<void> _applyReroutedPolyline\(List<LatLng> spliced\) async \{');
      final start = fn.firstMatch(view)!.end;
      final end = view.indexOf(RegExp(r'\n  ///'), start);
      final body = view.substring(start, end > start ? end : start + 4000);
      expect(body.contains('_routePts = spliced'), isTrue,
          reason: 'the reroute still swaps the active drawn geometry');
      expect(body.contains('_tripRoutePts ='), isFalse,
          reason: 'the splice is car→dropoff — storing it as the trip route '
              'would collapse the onTrip frame');
    });
  });

  group('updateFollowFrame seed marks only after success', () {
    test('_followZoom/_followCenter are set after the flyTo call', () {
      final marker = cam.indexOf('if (_followZoom == null || _followCenter == null) {');
      expect(marker, isNonNegative, reason: 'seed block not found');
      final end = cam.indexOf('_followSettleUntil != null', marker);
      final block = cam.substring(marker, end > marker ? end : marker + 1500);
      final flyTo = block.indexOf('.flyTo(');
      final seeded = block.indexOf('_followZoom = _followTargetZoom');
      expect(flyTo, isNonNegative);
      expect(seeded, isNonNegative);
      expect(seeded, greaterThan(flyTo),
          reason: 'marking seeded BEFORE the flyTo went out leaves the '
              'framer believing it seeded when the flyTo actually failed');
      expect(block.contains('catchError'), isTrue);
      final catchAt = block.indexOf('catchError');
      final catchBody = block.substring(catchAt, seeded);
      expect(catchBody.contains('_followZoom = null'), isTrue,
          reason: 'a failed flyTo must un-seed so the next frame retries');
      expect(catchBody.contains('_followCenter = null'), isTrue,
          reason: 'a failed flyTo must un-seed so the next frame retries');
    });
  });

  // Session 2026-08-09: the map flickered between two zooms every couple of
  // seconds. Root cause: the ETA threshold at 2 minutes had no hysteresis,
  // so city traffic flipped onTrip ↔ nearDestination every few GPS fixes,
  // and the framer re-seeded (850 ms flyTo) on EVERY flip — even though
  // both phases share the exact same frame points.
  group('no camera reset on the onTrip/nearDestination flip', () {
    test('the framer resets on frame-KIND changes, not per phase', () {
      expect(view.contains('_framedPhaseKind'), isTrue,
          reason: 'the framer must track the frame kind (approach vs trip), '
              'not the exact phase — onTrip and nearDestination share one '
              'frame, so flipping between them must not re-seed');
      expect(view.contains('_framedPhase != _phase'), isFalse,
          reason: 'per-phase reset re-flew the camera to the same target '
              'every ETA flap — the 2-second parpadeo');
    });

    test('the 2-minute line has hysteresis', () {
      final marker = ctrl.indexOf('_etaMinutes <= 2 && _phase == _TrackPhase.onTrip');
      expect(marker, isNonNegative,
          reason: 'enter nearDestination at ETA <= 2');
      final window = ctrl.substring(marker, marker + 600);
      expect(window.contains('_etaMinutes >= 4'), isTrue,
          reason: 'exit must be >= 4, not > 2 — without the gap a '
              'stoplight flips the phase every GPS fix and each flip used '
              'to reset the follow framing (the flicker)');
      expect(window.contains('_etaMinutes > 2 && _phase == _TrackPhase.nearDestination'),
          isFalse,
          reason: 'the bare > 2 exit is the flap');
    });
  });

  // Session 2026-08-09 (bis): the rider asked for NO auto-recenter on the
  // trip page — one moderate zoom-out that keeps the whole route visible
  // between the top card and the bottom sheet, fitted once and held.
  group('the trip camera fits once and holds', () {
    test('no per-frame chase or near-destination close-up', () {
      final tick = view.indexOf('void _onCameraTick(Duration elapsed)');
      final end = view.indexOf('/// Identity of the trip frame', tick);
      expect(tick, isNonNegative);
      expect(end, greaterThan(tick));
      final body = view.substring(tick, end);
      expect(body.contains('.updateFollowFrame('), isFalse,
          reason: 'both legs fit by route content, never by moving car');
      expect(body.contains('fitBounds('), isTrue,
          reason: 'the stable fit keeps the route between the cards');
      expect(body.contains('_nearDestFramePoints'), isFalse,
          reason: 'nearDestination shares the full-trip frame, no zoom-in');
      expect(body.contains('_nearFitAnchor'), isFalse);
      // The approach is the exception (owner 2026-12-11, "si el driver ya
      // se va acercando la cámara no va manteniendo centrada la ruta
      // automático smooth"): the car's road to the pickup stays framed on
      // every frame, gliding — the trip after pickup still fits once.
      expect(body.contains('_followCameraFrame();'), isTrue,
          reason: 'the approach follows the car, smoothly');
      expect(body.contains('_lastApproachFitSig'), isFalse);
    });

    test('the fit is keyed on route content, never on the car position', () {
      final sig = view.indexOf('int _tripFitSignature()');
      expect(sig, isNonNegative, reason: '_tripFitSignature not found');
      // The body, not the doc comment (which names _animPos to say why it
      // is excluded).
      final bodyStart = view.indexOf('final pts =', sig);
      expect(bodyStart, isNonNegative);
      final body = view.substring(bodyStart, bodyStart + 400);
      expect(body.contains('_animPos'), isFalse,
          reason: 'including the car re-triggers the fit on every GPS fix — '
              'that IS the auto-recenter');
      expect(body.contains('_tripRoutePts'), isTrue,
          reason: 'the signature must track the full-trip polyline');
    });

    test('the trip fit clears the top card AND the pin body (2026-09-17)',
        () {
      // The frame box lives in tracking_camera_modes.dart since 2026-11-03.
      final modes = File('lib/widgets/tracking/tracking_camera_modes.dart')
          .readAsStringSync();
      expect(view.contains('topPadding: _frameTopPad,'), isTrue);
      expect(modes.contains('_topCardHeight + 56'), isTrue,
          reason: 'the dropoff pin tip anchors at the route end and its '
              'body extends ~55 px up — +32 let it poke behind the top card');
      expect(screen.contains('(h == null || h < 1) ? 140.0 : h'), isTrue,
          reason: 'a not-yet-painted card measures height 0 — 0 is not '
              'null, so the fallback never fired and the one-time fit ran '
              'with no top padding at all (route end under the card)');
      expect(screen.contains('(h == null || h < 1) ? 220.0 : h'), isTrue);
    });
  });
  // Session 2026-09-13: a manual pan parked the camera for the rest of the
  // trip (the fit only re-ran on content change) and a real off-route
  // reroute drew new streets outside the original frame — the dropoff pin
  // left the screen. The re-fit now fires on demand too.
  group('the trip frame always comes back (2026-09-13)', () {
    test('a re-fit flag fires the fit beyond content changes', () {
      expect(view.contains('_needsTripReframe'), isTrue,
          reason: 'the flag exists to force the fit');
      final tick = view.indexOf('final sig = _tripFitSignature();');
      expect(tick, isNonNegative);
      final body = view.substring(tick, tick + 320);
      expect(body.contains('_needsTripReframe'), isTrue,
          reason: 'the fit must also fire when the flag is set, not only '
              'when the route signature changes');
    });

    test('a manual pan never auto-resumes; Show route refits on demand', () {
      expect(view, isNot(contains('_lastUserCameraInteraction')));
      expect(view, isNot(contains('_kResumeFollowAfterPanMs')));
      expect(view.split('if (_userControllingCamera) return;').length - 1, 2,
          reason: 'native and web both leave the camera with the rider');
      expect(view, isNot(contains('_lastApproachFitSig')),
          reason: 'the approach follows the car now (owner 2026-12-11)');
      expect(view, contains('final framePts = isOnTrip ? _tripFramePoints() : _followFramePoints();'),
          reason: 'the web approach follows too, one eased fit a second');
      // The "Show route" pill became the arrow button (owner 2026-12-11):
      // only after a real pan it fades in; a tap brings the whole route back.
      final ind = File('lib/widgets/tracking/trip_phase_indicator.dart')
          .readAsStringSync();
      expect(ind, contains('final moved = _userControllingCamera;'));
      expect(ind, contains('ignoring: !moved,'));
      final recenter = view.indexOf('void _recenter()');
      final body = view.substring(recenter, recenter + 1400);
      expect(body, contains('_userControllingCamera = false'));
      expect(body, contains('fitBounds('),
          reason: 'the button itself restores the full current route');
    });

    test('a real reroute requests the re-fit and the frame covers the splice', () {
      final fn = RegExp(
          r'Future<void> _applyReroutedPolyline\(List<LatLng> spliced\) async \{');
      final start = fn.firstMatch(view)!.end;
      final body = view.substring(start, start + 1400);
      expect(body.contains('_needsTripReframe = true'), isTrue,
          reason: 'a rerouted line outside the original frame must trigger '
              'one re-fit');
      final frame = view.indexOf('List<LatLng> _tripFramePoints()');
      final frameBody = view.substring(frame, frame + 1600);
      expect(frameBody.contains('pts.addAll(_routePts)'), isTrue,
          reason: 'the frame includes the CURRENT drawn leg too, or the '
              'rerouted streets leave the screen');
    });
  });

  test('the boot camera stays wide until the full-route fit lands', () {
    final boot = view.indexOf("key: const ValueKey('rider-map')");
    expect(boot, greaterThan(-1));
    final options = view.substring(boot, boot + 900);
    expect(options, contains('zoom: 11.0, pitch: 0.0'));
    expect(options, isNot(contains('zoom: 14.0')));
  });

  // User report (rider watching the driver navigate): the car stalled in
  // bursts, turns came in jolts, the full route vanished at ride start, and
  // both ETAs (driver→pickup, →dropoff) were guesses.
  group('rider watching the driver navigate', () {
    test('the dimmed full-trip route survives ride start', () {
      final start = ctrl.indexOf('void _startStartRideAnimation()');
      final body = ctrl.substring(start, start + 1200);
      expect(body.contains('_removeDimmedRoute('), isFalse,
          reason: 'removing it at ride start left only the remaining leg — '
              '"toda la ruta completa no se ve"');
      final restart = view.indexOf('void _restartRouteAnimation() {');
      final rBody = view.substring(restart, restart + 700);
      expect(rBody.contains('_removeDimmedRoute('), isFalse);
      expect(view.contains('opacity: 0.30'), isTrue,
          reason: '0.20 over the navy style read as no line at all');
    });

    test('the dropoff ETA opens real, never the fixed 24 mph guess', () {
      final t = ctrl.indexOf('void _transitionToOnTrip()');
      final body = ctrl.substring(t, t + 3900);
      expect(body.contains('_routeDurationSec = _tripDurationSec;'), isTrue,
          reason: 'the trip route carries a traffic-aware duration from its '
              'fetch — the transition used to null it and guess 24 mph');
      expect(body.contains('_routeDurationSec = null;'), isFalse);
      expect(body.contains('unawaited(_refreshTraffic());'), isTrue,
          reason: 'traffic refresh fires at trip start, not 2 min in');
      expect(screen.contains('int? _tripDurationSec;'), isTrue);
    });

    test('ETA priority is traffic-duration first, and speed decays at stops',
        () {
      final fn = ctrl.indexOf('void _onRealDriverLocation(');
      final body = ctrl.substring(fn, fn + 16000);
      final durIdx = body.indexOf('_routeDurationSec != null && _routeDurationSec! > 0');
      final velIdx = body.indexOf('_velocityMps > 3.0');
      expect(durIdx, isNonNegative);
      expect(velIdx, isNonNegative);
      expect(durIdx, lessThan(velIdx),
          reason: 'the traffic-aware duration must beat the velocity path — '
              'a stale speed used to win and burned minutes at red lights');
      expect(body.contains('if (speed != null) {'), isTrue);
      expect(body.contains('speed != null && speed > 0.1'), isFalse,
          reason: 'the > 0.1 gate meant a parked driver kept his last '
              'driving speed forever');
    });

    test('the traffic refresh also covers the arriving leg (duration only)',
        () {
      final fn = ctrl.indexOf('Future<void> _refreshTraffic() async {');
      final body = ctrl.substring(fn, fn + 2600);
      expect(body.contains('_TrackPhase.arriving'), isTrue);
      expect(body.contains('widget.pickupLatLng'), isTrue,
          reason: 'arriving refreshes driver→pickup duration');
      expect(body.contains('_approachRouteFetched'), isTrue,
          reason: 'no approach route yet = nothing to refresh against');
    });

    test('route projection is windowed, not a per-frame full scan', () {
      expect(screen.contains('int _projHintIdx = 0;'), isTrue);
      final fn = view.indexOf('double _projectOntoRoute(LatLng p) {');
      final body = view.substring(fn, fn + 1000);
      expect(body.contains('_projectInSegRange('), isTrue);
      expect(body.contains('_projHintIdx'), isTrue,
          reason: 'a full O(n) sweep ran every frame — the window is what '
              'makes the per-tick projection cheap');
      final bsd = view.indexOf('void _buildSegDist() {');
      final bsdBody = view.substring(bsd, bsd + 400);
      expect(bsdBody.contains('_projHintIdx = 0;'), isTrue,
          reason: 'a rebuilt route invalidates the window anchor');
    });

    test('on-route the route tangent is the ONLY bearing source', () {
      final fn = ctrl.indexOf('void _onRealDriverLocation(');
      final body = ctrl.substring(fn, fn + 4200);
      expect(body.contains('onRouteForBearing'), isTrue);
      expect(body.contains('bearing: onRouteForBearing ? null : bearing'),
          isTrue,
          reason: 'GPS course + tangent into one engine measured the turn '
              'rate across two sources a millisecond apart — the car turned '
              'in jolts');
    });
  });
}
