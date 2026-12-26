import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guardian for the trip-accept screen's navigation behaviour.
///
/// Pure source-grep (same style as driver_scheduled_neu_guard_test.dart):
/// the feature needs GPS, a live trip and a native map, so what a unit test
/// CAN pin is that the load-bearing pieces are wired where they belong:
///   1. Web-booking bookkeeping lines never reach the driver as
///      "passenger instructions".
///   2. Continue AND Directions (both legs) AND phase-1 Start Trip open the
///      in-app DriverNavView (`_enterNavMode`, user spec 2026-09-17); the
///      address cards stay on external maps. The surface handoff is
///      ordered: preview unmounts → coordinator release → nav mounts (two
///      live MapWidgets crash iOS).
///   3. The nav view is production-grade: off-route rerouting (40 m / 4 s /
///      15 s cooldown / stale-seq guard), _CamState + _NavPhase state
///      machines, internal arrival that never fires backend transitions,
///      GPS/network failure cards, prefetched route on open.
///   4. A rider with Location Sharing off (privacy_location == false)
///      publishes nothing.
void main() {
  final accept =
      File('lib/screens/driver/driver_trip_accept_screen.dart')
      .readAsStringSync().replaceAll('\r\n', '\n');
  final nav =
      File('lib/screens/driver/driver_nav_view.dart').readAsStringSync().replaceAll('\r\n', '\n');
  final riderMap =
      File('lib/widgets/tracking/tracking_map_view.dart').readAsStringSync().replaceAll('\r\n', '\n');
  final l10n =
      File('lib/l10n/app_localizations.dart').readAsStringSync().replaceAll('\r\n', '\n');

  /// Extracts [maxLen] chars of [src] starting at [signature].
  ///
  /// CRLF-normalized: git on this machine checks out CRLF (autocrlf), and a
  /// needle spanning a line boundary must match either ending.
  String bodyOf(String src, String signature, {int maxLen = 1600}) {
    final start = src.indexOf(signature);
    expect(start, isNonNegative, reason: '$signature not found');
    return src
        .substring(start, start + maxLen)
        .replaceAll('\r\n', '\n');
  }

  group('web booking filter', () {
    final start = accept.indexOf('String get _passengerInstructions');
    final block = start >= 0 ? accept.substring(start, start + 1200) : '';

    test('_passengerInstructions drops "Web booking" lines', () {
      expect(block, isNotEmpty,
          reason: '_passengerInstructions getter not found');
      expect(block.contains("startsWith('web booking')"), isTrue);
    });

    test('the filter is case-insensitive', () {
      expect(block.contains('.toLowerCase()'), isTrue);
    });

    test('real passenger instructions still pass', () {
      // The Wait started: filter predates this feature — both must stay.
      expect(block.contains("startsWith('Wait started:')"), isTrue);
    });
  });

  group('nav mode entry', () {
    test('Continue and Directions both enter nav mode on the pickup leg', () {
      final body =
          bodyOf(accept, 'Widget _buildContinueDirections() {', maxLen: 2400);
      expect('_enterNavMode'.allMatches(body).length, greaterThanOrEqualTo(2),
          reason: 'the gold Continue AND the outlined Directions must both '
              'call _enterNavMode()');
      expect(body, isNot(contains('_openNativeMaps')),
          reason: 'Continue/Directions no longer leave the app');
    });

    test('Continue and Directions both enter nav mode on the dropoff leg', () {
      final body = bodyOf(accept, 'Widget _buildContinueDirectionsDropoff() {',
          maxLen: 2400);
      expect('_enterNavMode'.allMatches(body).length, greaterThanOrEqualTo(2),
          reason: 'the gold Continue AND the outlined Directions must both '
              'call _enterNavMode()');
      expect(body, isNot(contains('_openNativeMaps')),
          reason: 'Continue/Directions no longer leave the app');
    });

    test('phase-1 Start Trip enters in-app nav with the morph', () {
      final body =
          bodyOf(accept, 'Widget _buildSlideStartTrip() {', maxLen: 1300);
      expect(body.contains('_enterNavMode()'), isTrue,
          reason: 'user spec 2026-09-17: Start Trip opens the in-app '
              'navigation through the mini-map morph, chase camera ready');
      expect(body, isNot(contains('_openNativeMaps')),
          reason: 'Start Trip no longer leaves the app for external maps');
    });

    test('the old _goNavigate launchers are gone', () {
      expect(accept, isNot(contains('_goNavigate(')));
      expect(accept, isNot(contains('_goNavigateDropoff(')));
    });

    test('_enterNavMode releases the preview surface before mounting', () {
      final body =
          bodyOf(accept, 'Future<void> _enterNavMode({bool? toPickup}) async {', maxLen: 3600);
      final sweep = body.indexOf('_sweepPreviewAnnotations()');
      final unmount = body.indexOf('_previewMapMounted = false');
      final release = body.indexOf(
          'MapSurfaceCoordinator.instance.release(_mapSurfaceOwner)');
      final mount = body.indexOf('_navMode = true');
      expect(body, isNot(contains('_captureMapSnapshot(')),
          reason: 'owner report 2026-11-02: the card-sized preview frame '
              'stretched over the screen smeared into gold streaks — the '
              'enter morph is a plain fade, no snapshot');
      expect(sweep, isNonNegative,
          reason: 'user report 2026-09-19 ("hay un carrito encima de la '
              'flecha"): the preview\'s car annotation + its GPS stream must '
              'die with the handoff, not follow the driver onto the nav map');
      expect(unmount, isNonNegative,
          reason: 'the preview MapWidget must leave the tree first');
      expect(release, isNonNegative,
          reason: 'the coordinator claim must be released before the nav '
              'view acquires it');
      expect(mount, isNonNegative);
      expect(sweep, lessThan(unmount),
          reason: 'and BEFORE the unmount, while manager and surface live');
      expect(unmount, lessThan(release));
      expect(release, lessThan(mount),
          reason: 'release-before-mount — two live MapWidgets crash iOS');
      expect(accept.contains('_carGpsSub?.cancel()'), isTrue,
          reason: 'the preview car\'s own GPS stream is what kept it '
              'following the driver over the nav\'s arrow');
    });

    test('exit dissolves the nav map back into the mini-map card', () {
      final wrapper = bodyOf(accept, 'void _exitNavMode() {', maxLen: 300);
      expect(wrapper.contains('_collapseNavMode();'), isTrue,
          reason: 'exit routes through the reverse morph');
      final body =
          bodyOf(accept, 'Future<void> _collapseNavMode() async {', maxLen: 2000);
      final snapshot = body.indexOf('_captureMapSnapshot(');
      final drop = body.indexOf('_navMode = false');
      final reacquire = body.indexOf('_acquireMapSurface()');
      expect(snapshot, isNonNegative,
          reason: 'the nav map\'s last frame covers the surface swap');
      expect(drop, isNonNegative);
      expect(reacquire, isNonNegative,
          reason: 'the preview card claims the surface back on exit');
      expect(snapshot, lessThan(drop),
          reason: 'snapshot BEFORE the nav view unmounts');
      expect(drop, lessThan(reacquire));
    });

    // Owner 2026-11-05 ("páginas viejas no deben salir"): leaving
    // navigation uncovered the old trip page — back stays in navigation.
    test('back inside navigation stays in navigation', () {
      final start = accept.indexOf('onPopInvokedWithResult: (didPop, _) {');
      expect(start, isNonNegative);
      final block = accept.substring(start, start + 400);
      expect(block.contains('if (_navMode) return;'), isTrue);
      expect(block.contains('_exitNavMode();'), isFalse);
    });

    test('Start Trip enters dropoff navigation in-app, only on backend success',
        () {
      final body =
          bodyOf(accept, 'void _startRideConfirmed() {', maxLen: 1300);
      expect(body.contains('await _updateTripInTrip()'), isTrue,
          reason: 'dropoff navigation waits for the confirmed in_trip '
              'transition — navigation state never fakes trip state');
      expect(body.contains('_enterNavMode()'), isTrue,
          reason: 'Start Trip success runs the same in-app nav entry as '
              'Continue / Directions');
      expect(body, isNot(contains('_openNativeMaps')),
          reason: 'the dropoff leg no longer leaves the app');
    });

    test('address cards: tap opens in-app nav (card leg), long-press the '
        'Cruise/Google/Apple chooser (user spec 2026-09-19)', () {
      expect(accept.contains('onTap: () => _enterNavMode(),'), isTrue,
          reason: 'pickup card tap opens the in-app turn-by-turn, no more '
              'straight-to-Apple-Maps');
      expect(accept.contains('_showNavigateChooser(isPickup: true)'), isTrue);
      expect(accept.contains('onTap: () => _enterNavMode(toPickup: false)'),
          isTrue,
          reason: 'dropoff card tap navigates to the DROPOFF leg even '
              'before the ride starts');
      expect(accept.contains('_showNavigateChooser(isPickup: false)'),
          isTrue);
      final chooser =
          bodyOf(accept, 'void _showNavigateChooser({required bool isPickup})',
          maxLen: 2800);
      expect(chooser.contains('s.navCruiseNav'), isTrue,
          reason: 'Cruise Navigation is the first option');
      expect(chooser.contains('_openGoogleMaps(coords)'), isTrue);
      expect(chooser.contains('_openAppleMaps(coords)'), isTrue);
      // Brand marks (user spec 2026-09-23): "Cruise Map" carries the Cruise
      // logo, Google/Apple their own map marks — the Material icons stay
      // only as the missing-asset fallback, never tinted.
      expect(chooser.contains('cruise_logo.png'), isTrue,
          reason: 'Cruise Map shows the Cruise logo');
      expect(chooser.contains('google_maps_logo.png'), isTrue);
      expect(chooser.contains('apple_maps_logo.png'), isTrue);
      expect(
          l10n.contains(
              "navCruiseNav => _es ? 'Cruise Maps' : 'Cruise Maps'"),
          isTrue,
          reason: '"Cruise Navigation" was renamed "Cruise Maps" (user spec '
              '2026-09-23)');
      expect(
          accept.contains(
              'toPickup: _navToPickupOverride ?? !_rideStarted'),
          isTrue,
          reason: 'the mount honors the card-leg override, natural leg '
              'otherwise');
    });

    test('the mount passes the prefetched route and every trip callback', () {
      expect(accept.contains("import 'driver_nav_view.dart'"), isTrue);
      final start = accept.indexOf('child: DriverNavView(');
      expect(start, isNonNegative, reason: 'DriverNavView mount not found');
      // Up to the end of the call, not a fixed length (it grew 2026-11-03).
      final end = accept.indexOf('onMapReady: _onNavMapReady', start);
      expect(end, greaterThan(start));
      final mount =
          accept.substring(start, end + 'onMapReady: _onNavMapReady'.length);
      expect(mount.contains('prefetchedRoutePoints: _routePoints'), isTrue,
          reason: 'the mini map\'s already-drawn route must seed the nav '
              'view — no fetch, no blank map on open');
      expect(mount.contains('toPickup: _navToPickupOverride ?? !_rideStarted'),
          isTrue);
      expect(mount.contains('stage: _actionStageKey()'), isTrue);
      // At the rider's stop the free wait counts from "Llegué" there; at a
      // reservation's pickup reached early, from its own time (2026-11-03).
      expect(mount.contains('waitStartedAt: _stopLegActive'), isTrue);
      expect(mount.contains('? _stopArrivedAt'), isTrue);
      // …and since 2026-12-25 from the server's clock (_pickupWaitStart).
      expect(mount.contains(': _pickupWaitStart,'), isTrue);
      expect(mount.contains('onArrivedStop: _confirmStopArrival'), isTrue);
      expect(mount.contains('onSlideFromStop: _departStop'), isTrue);
      expect(mount.contains('onExit: _exitNavMode'), isTrue);
      expect(mount.contains('onArrived: _confirmArrival'), isTrue);
      expect(mount.contains('onSlidePickUp: _startRideConfirmed'), isTrue);
      expect(mount.contains('onSlideFinish: _finishTrip'), isTrue);
      expect(mount.contains('onOpenChat: _openChat'), isTrue);
      expect(mount.contains('onCall: _call'), isTrue);
      expect(mount.contains('onSupport: _openSupportChat'), isTrue);
      expect(mount.contains('onMapReady: _onNavMapReady'), isTrue,
          reason: 'the enter morph cross-fades its snapshot out on this '
              'signal');
    });

    test('the morph overlay sits above nav, below the chained card', () {
      final navMount = accept.indexOf('child: DriverNavView(');
      final morph = accept.indexOf('child: NavMorphOverlay(');
      final chained = accept.indexOf('child: _buildChainedOfferCard(');
      expect(navMount, isNonNegative);
      expect(morph, isNonNegative,
          reason: 'NavMorphOverlay covers the map-surface swap');
      expect(chained, isNonNegative);
      expect(navMount, lessThan(morph));
      expect(morph, lessThan(chained),
          reason: 'the chained offer keeps working over the morph');
    });

    test('the morph overlay animates a snapshot, never a second surface', () {
      final morph =
          File('lib/widgets/nav_morph_overlay.dart').readAsStringSync().replaceAll('\r\n', '\n');
      expect(morph.contains('Image.memory('), isTrue);
      expect(morph.contains('NavMorphDirection'), isTrue);
      expect(morph.contains('revealRequested'), isTrue,
          reason: 'enter holds until the live nav map is ready');
      expect(morph.contains('onFinished'), isTrue);
      expect(morph, isNot(contains('MapWidget')),
          reason: 'two live MapWidgets are the iOS crash');
    });
  });

  group('nav view: off-route rerouting', () {
    test('25 m threshold held for 600 ms of fixes, 20 m reset, 4 s cooldown '
        '(user spec 2026-09-27: "redireccionar de forma instantanea")', () {
      expect(nav.contains('_offRouteM = 25.0'), isTrue,
          reason: 'user report: "redireccionando rapido" — 30 m / 2 s / 8 s '
              'was still too slow to redirect');
      expect(nav.contains('_offRouteResetM = 20.0'), isTrue);
      expect(nav.contains('_offRouteHoldMs = 600'), isTrue);
      expect(nav.contains('_rerouteCooldownSecs = 4'), isTrue);
      expect(nav.contains('RouteSplice.distanceToPolylineM(_routePts, pos)'),
          isTrue);
    });

    test('nav fixes pass a 30 m accuracy gate (audit 2026-10-28; was 65)',
        () {
      final body = bodyOf(nav, 'void _onGpsFix(Position pos) {', maxLen: 1400);
      expect(body.contains('pos.accuracy > 30'), isTrue,
          reason: 'without the gate, GPS noise would fire false reroutes '
              'and yank the road-lock bearing at crossings');
      expect(body, isNot(contains('pos.accuracy > 65')));
    });

    test('reroutes fetch on the fast lane (Mapbox alone, 5 s cap)', () {
      final svc = File('lib/services/directions_service.dart')
          .readAsStringSync().replaceAll('\r\n', '\n');
      expect(svc.contains('bool fast = false'), isTrue);
      expect(
          nav.contains('fast: kind == _RouteFetchKind.reroute'), isTrue,
          reason: 'the normal race waits for all three providers (up to '
              '8 s) — a driver mid-turn cannot wait for that');
    });

    test('one fetch in flight, stale responses dropped by seq', () {
      expect(nav.contains('if (_routeFetching) return;'),
          reason: 'never two route fetches at once', isTrue);
      expect(nav.contains('int _rerouteSeq = 0'), isTrue);
      expect(nav.contains('seq != _rerouteSeq'), isTrue,
          reason: 'a stale response must never replace a newer plan');
    });

    test('the old line is kept until the new one replaces it atomically', () {
      final body = bodyOf(nav, 'case _RouteFetchKind.reroute:', maxLen: 700);
      expect(body.contains('_routePts = result.points'), isTrue);
      expect(body.contains('_navProgress = NavProgress(result.steps)'), isTrue);
      expect(body.contains('await _drawRoute();'), isTrue,
          reason: 'same-annotation update — never two lines on the map');
      expect(nav.contains('s.navRerouting'), isTrue,
          reason: 'the gold Rerouting… pill rides the fetch');
    });
  });

  group('nav view: state machines', () {
    test('camera state machine: following / freeLook / recentering', () {
      expect(nav.contains('enum _CamState { following, freeLook, recentering }'), isTrue);
      expect(nav.contains('_camState = _CamState.freeLook'), isTrue);
      expect(nav.contains('_camState = _CamState.recentering'), isTrue);
      expect(nav.contains('_camState = _CamState.following'), isTrue);
    });

    test('navigation state machine carries every phase', () {
      final start = nav.indexOf('enum _NavPhase {');
      expect(start, isNonNegative);
      final body = nav.substring(start, start + 300);
      for (final phase in [
        'initializing',
        'toPickup',
        'approachingPickup',
        'arrivedPickup',
        'toDropoff',
        'approachingDropoff',
        'arrivedDropoff',
        'rerouting',
        'gpsUnavailable',
        'routeError',
      ]) {
        expect(body.contains(phase), isTrue, reason: '_NavPhase.$phase missing');
      }
    });

    test('gestures unlatch to freeLook; the chase never writes there', () {
      expect(nav.contains('onScrollListener: (_) => _onUserGesture()'), isTrue);
      expect(nav.contains('onZoomListener: (_) => _onUserGesture()'), isTrue);
      expect(nav.contains('_camState != _CamState.following'), isTrue,
          reason: 'the per-frame chase must be gated on the camera state');
    });

    test('the chase zoom and tilt follow NavCameraPose, eased never stepped '
        '(owner drawing 2026-12-25: six poses, one rule)',
        () {
      // City pace is still 17.3 / 52 (owner drawing UGbzFQrRvTbcPANofmB7e7);
      // the fixed 16.8 / 17.8 pair became the pose rule (see
      // nav_camera_pose_test.dart for the six poses).
      expect(nav.contains('double _zoomTarget() => _poseTarget().zoom;'),
          isTrue);
      expect(nav.contains('_chaseZoom = NavCameraPose.cityZoom'), isTrue);
      expect(nav.contains('_chasePitch = NavCameraPose.cityPitch'), isTrue);
      expect(nav.contains('_chaseZoomFast'), isFalse);
      expect(nav.contains('_chaseZoomManeuver'), isFalse);
      expect(nav.contains('_zoomLerpPerSec = 0.5'), isTrue);
      final frame = bodyOf(nav, 'void _chaseFrame(double dt) {', maxLen: 2400);
      expect(frame.contains('+ 240'), isTrue,
          reason: 'the car rides at ~70% height — more road ahead on screen');
    });
  });

  group('nav view: arrival + prefetch', () {
    test('approach at 200 m, arrival at 30 m with 25 m accuracy', () {
      expect(nav.contains('_approachRadiusM = 200.0'), isTrue);
      expect(nav.contains('_arriveRadiusM = 30.0'), isTrue);
      expect(nav.contains('_arriveAccuracyM = 25.0'), isTrue);
      expect(nav.contains('s.navArrivedPickup'), isTrue);
      expect(nav.contains('s.navArrivedDropoff'), isTrue);
    });

    test('the panel hosts arrive / pick up / finish through the trip '
        "page's own handlers (owner design 2026-11-02)", () {
      // The trip page goes away in the new flow, so its controls live in
      // the nav panel — but the nav still writes no trip state itself: every
      // control calls the parent's existing handler.
      // "Llegué" at the stop goes to the parent's stop handler.
      expect(nav.contains('? (widget.onArrivedStop ?? widget.onArrived)'),
          isTrue);
      expect(nav.contains(': widget.onArrived,'), isTrue);
      expect(nav.contains('onSlidePickUp: widget.onSlidePickUp,'), isTrue);
      expect(nav.contains('onSlideFinish: widget.onSlideFinish,'), isTrue);
      expect(nav, isNot(contains('ApiService.updateTripStatus')),
          reason: 'nav never writes a trip status on its own');
      expect(nav.contains("canPickUp: widget.stage == 'start_ride',"), isTrue,
          reason: 'the pickup slider stays locked until the rider confirms');
    });

    test('arrival lives in the panel: "Llegué", then the wait and the slider '
        '(owner design 2026-11-02)', () {
      expect(nav, isNot(contains('_buildEndRouteButton')),
          reason: '"He llegado" only went back to the trip page, which goes away');
      expect(nav.contains('NavPanelStage get _panelStage {'), isTrue);
      final stage = bodyOf(nav, 'NavPanelStage get _panelStage {', maxLen: 900);
      expect(stage.contains('NavPanelStage.waitingPickup'), isTrue);
      expect(stage.contains('NavPanelStage.arrivedDropoff'), isTrue);
      expect(stage.contains('NavPanelStage.approaching'), isTrue);
      expect(nav.contains('_endRouteRaised'), isFalse,
          reason: 'the panel never auto-raises on arrival');
      final bar = bodyOf(nav, 'Widget _buildManeuverBar(S s, {double tuck = 0, Widget? list}) {', maxLen: 9000);
      expect(bar, isNot(contains('widget.onExit()')),
          reason: 'the trip page is gone, so the banner has no X back to it');
      expect(bar, isNot(contains('navEndRoute')));
      expect(nav.contains('icon: Icons.shield_rounded,'), isTrue,
          reason: 'Seguridad y soporte (911 first) rides the map as a shield');
    });

    test('arrived: bar shows the CLIENT ADDRESS, arrow aims at the pin '
        '(user spec 2026-09-19)', () {
      final bar = bodyOf(nav, 'Widget _buildManeuverBar(S s, {double tuck = 0, Widget? list}) {', maxLen: 2800);
      expect(
          bar.contains('final title = _endRouteVisible\n'
              '        ? destName'),
          isTrue,
          reason: 'the big text is the client address once you are there — '
              'never "Follow the route" at 9 ft');
      expect(bar.contains('s.navArrivedPickup'), isTrue,
          reason: 'the "you\'ve arrived" note rides under the address');
      final arrival = bodyOf(nav, 'void _checkArrival(Position pos) {',
          maxLen: 1600);
      expect(arrival.contains('_dot.setBearing('), isTrue,
          reason: 'parked, iOS pauses GPS — without the explicit aim the '
              'arrow freezes at the last driving heading (the "carrito" '
              'pointing backwards)');
      expect(arrival.contains('_dest.latitude, _dest.longitude'), isTrue);
    });

    test('the destination pin is the shared golden teardrop', () {
      final body =
          bodyOf(nav, 'Future<void> _drawDestPin() async {', maxLen: 2000);
      expect(body.contains('renderCircularPinBytes('), isTrue,
          reason: 'the same pin the mini-map and every other map draws');
      expect(body.contains('CircularPinIcon.person'), isTrue,
          reason: 'person pin on the pickup leg');
      expect(body.contains('CircularPinIcon.flag'), isTrue,
          reason: 'flag pin on the dropoff leg');
      // Owner 2026-11-04 (Lyft): the pin stands on a ring drawn around the
      // spot, so the image is anchored at its centre — the ring's middle is
      // the coordinate (test/nav_dest_markers_test.dart).
      expect(body.contains('iconAnchor: mapbox.IconAnchor.CENTER'), isTrue,
          reason: 'the ring at the image centre lands on the coordinate');
      expect(body, isNot(contains("'★'")), reason: 'the star glyph is gone');
      // Two draws in flight (the "Reservado" redraw) must not leave two
      // pins: a superseded draw deletes what it created (2026-11-03).
      expect(body, contains('final seq = ++_destPinSeq;'));
      expect(body, contains('if (!mounted || seq != _destPinSeq) {'));
    });

    test('prefetched geometry draws at mount behind a 150 m destination gate',
        () {
      expect(nav.contains('prefetchedRoutePoints'), isTrue);
      expect(nav.contains('_prefetchDestMaxM = 150.0'), isTrue);
      expect(nav.contains('_seedPrefetchedRoute();'), isTrue);
      expect(nav.contains('_RouteFetchKind.backgroundFill'), isTrue,
          reason: 'geometry-only prefetch fetches steps in the background '
              'without wiping the drawn line');
    });
  });

  group('nav view: failure handling', () {
    test('gpsUnavailable: 6 s watchdog + settings/retry recovery card', () {
      expect(nav.contains('_gpsStaleSecs = 6'), isTrue);
      expect(nav.contains('_gpsWatchdog'), isTrue);
      expect(nav.contains('Geolocator.openLocationSettings()'), isTrue);
      expect(nav.contains('s.navGpsUnavailableTitle'), isTrue);
      expect(nav.contains('s.navGpsUnavailableBody'), isTrue);
      expect(nav.contains('s.navOpenSettings'), isTrue);
      expect(nav.contains('s.navRetry'), isTrue);
    });

    test('a stall is not a cause: the card needs location genuinely off',
        () {
      expect(nav.contains('_diagnoseGpsStall'), isTrue);
      expect(nav.contains('Geolocator.isLocationServiceEnabled()'), isTrue);
      expect(nav.contains('Geolocator.checkPermission()'), isTrue,
          reason: 'user spec 2026-09-17: the No-GPS card is only for '
              'service off or permission revoked — a tunnel/parked-car '
              'silence with permission ON must not raise it');
    });

    test('network down: keep the drawn route (5/15/30 s backoff) or retry',
        () {
      expect(nav.contains('_offlineKeepRoute'), isTrue);
      expect(nav.contains('s.navOfflineKeepRoute'), isTrue);
      expect(nav.contains('Duration(seconds: 5)'), isTrue);
      expect(nav.contains('Duration(seconds: 15)'), isTrue);
      expect(nav.contains('Duration(seconds: 30)'), isTrue);
      expect(nav.contains('_routeError'), isTrue,
          reason: 'with nothing drawn there is no navigation — routeError '
              'card with a retry button');
    });
  });

  group('nav view: lifecycle', () {
    test('dispose cancels every timer/sub and releases the coordinator', () {
      final body = bodyOf(nav, 'void dispose() {', maxLen: 700);
      expect(
          body, contains('MapSurfaceCoordinator.instance.release(_mapSurfaceOwner)'));
      expect(body.contains('_gpsWatchdog?.cancel()'), isTrue);
      expect(body.contains('_offlineRetryTimer?.cancel()'), isTrue);
      expect(body.contains('_riderLocSub?.cancel()'), isTrue);
      expect(body.contains('_riderStaleTimer?.cancel()'), isTrue);
      expect(body.contains('_waitTicker?.cancel()'), isTrue);
    });

    test('one native surface, claimed under a per-instance owner', () {
      expect(nav.contains("'DriverTripNav-"), isTrue);
      expect(nav.contains('MapSurfaceCoordinator.instance.acquire('), isTrue);
    });
  });

  group('l10n', () {
    test('the new nav keys exist', () {
      for (final key in [
        'navRerouting',
        'navOfflineKeepRoute',
        'navRetry',
        'navGpsUnavailableTitle',
        'navGpsUnavailableBody',
        'navOpenSettings',
        'navArrivedPickup',
        'navArrivedDropoff',
        'navEndRoute',
        'navIArrived',
      ]) {
        expect(l10n.contains('String get $key'), isTrue,
            reason: '$key missing from app_localizations.dart');
      }
    });
  });

  group('rider publishing privacy', () {
    test('honors the privacy_location toggle', () {
      final start = riderMap.indexOf('_startRiderLocationSharing');
      final block =
          start >= 0 ? riderMap.substring(start, start + 1400) : '';
      expect(block, isNotEmpty,
          reason: '_startRiderLocationSharing not found');
      expect(block.contains("getBool('privacy_location')"), isTrue);
    });

    test('publishes through the socket relay with the fix capture time', () {
      expect(riderMap.contains('SocketService.sendRiderLocation('), isTrue);
      expect(riderMap.contains('capturedAtMs'), isTrue);
    });

    test('stops publishing once the pickup window closes', () {
      expect(riderMap.contains('_stopRiderLocationSharing()'), isTrue);
      expect(riderMap.contains('_TrackPhase.arriving'), isTrue);
      expect(riderMap.contains('_TrackPhase.arrived'), isTrue);
    });
  });

  group('user spec 2026-09-19: tangent steering, route erase, imperial bar, '
      'road furniture', () {
    test('the route tangent steers the arrow at EVERY speed on-route', () {
      final body = bodyOf(nav, 'void _onGpsFix(Position pos) {', maxLen: 5400);
      expect(body.contains('bearing: onRoute'), isTrue);
      expect(body.contains('_navAimBearing(display)'), isTrue,
          reason: 'user report: GPS headings arrive once a second and the '
              'arrow turned in steps — on-route only the continuous route '
              'tangent speaks');
      expect(body.contains('_dot.setBearing(h)'), isTrue);
      expect(body.contains('_speedMps < 1.0'), isTrue,
          reason: 'the parked heading freeze gate stays');
      expect(body.contains('RouteSplice.distanceToPolylineM(_routePts, fixLL)'),
          isTrue);
    });

    test('STOPPED the tangent never re-aims the arrow — only a fix that '
        'genuinely moved does (user report: stoplight pre-rotation)', () {
      final body = bodyOf(nav, 'void _onGpsFix(Position pos) {', maxLen: 5400);
      expect(body.contains('_headingSetAt'), isTrue,
          reason: 'user report: "parado en el semaforo, sin haber girado, la '
              'flecha ya se puso de lado y la camara giro" — the turn AHEAD '
              'on the route is not the driver\'s turn yet');
      expect(body.contains('RouteSplice.haversineM(anchor, fixLL) > 10'), isTrue,
          reason: 'the only escape is genuine movement from the anchor — a '
              'crawl the speed channel has not confirmed yet');
    });

    test('the tangent look-ahead scales with speed — the arrow turns WITH '
        'the car, never off the line', () {
      final body =
          bodyOf(nav, 'double? _routeHeadingFor(LatLng pos) {', maxLen: 1400);
      final roadLock = File('lib/map/driver_road_lock.dart').readAsStringSync().replaceAll('\r\n', '\n');
      expect(body.contains('_roadLock.project'), isTrue);
      expect(roadLock.contains('(speedMps * 0.8).clamp(6.0, 24.0)'), isTrue,
          reason: 'user report 2026-09-27: "cuando da la vuelta la flecha se '
              'pasa o se sale de la linea" — the 1.2 s lead pointed the arrow '
              'a full curve ahead mid-turn');
    });

    test('remaining min/miles measure ALONG the route, current step prorated '
        '(user report: "no marca los minutos y millas correctamente")', () {
      expect(nav.contains('double _remainingRouteMeters(LatLng from)'), isTrue,
          reason: 'the crow-fly to the next maneuver undercounts every '
              'curve and lies on cloverleaf ramps');
      final body =
          bodyOf(nav, 'void _updateManeuvers(LatLng driverPos) {', maxLen: 2800);
      expect(body.contains('_remainingRouteMeters(driverPos)'), isTrue);
      expect(body.contains('onStep.durationSeconds * frac'), isTrue,
          reason: 'the step being driven used to contribute NOTHING to the '
              'ETA — on a freeway that step is the whole trip');
    });

    test('the bar announces the full maneuver instruction — freeway exits '
        '(user report: "en el freeway no indica las salidas")', () {
      final body = bodyOf(nav, 'Widget _buildManeuverBar(S s, {double tuck = 0, Widget? list}) {', maxLen: 1800);
      expect(body.contains('_instructionLabel'), isTrue,
          reason: '"Take exit 67B on the right onto I-4 W" beats the bare '
              'street name, which says nothing about the exit to take');
    });

    test('the freeway exit number rides its own gold chip at the bar\'s '
        'top-right (user spec 2026-09-27, Google-style "exit 157")', () {
      final body = bodyOf(nav, 'Widget _buildManeuverBar(S s, {double tuck = 0, Widget? list}) {', maxLen: 9000);
      expect(body.contains('exitLabel'), isTrue);
      expect(body.contains('_exitLabelFor(s, _maneuverExit, _instructionLabel)'),
          isTrue);
      final helper = bodyOf(
          nav, 'String? _exitLabelFor(S s, String exitNumber, String instruction) {',
          maxLen: 600);
      expect(helper.contains('exitNumber.isNotEmpty'), isTrue,
          reason: 'the EXACT number first: Mapbox structured maneuver.exit '
              '(user spec 2026-09-30: "Salida 155, el numero correcto")');
      expect(helper.contains('s.navExitNumber'), isTrue,
          reason: 'the chip word rides the locale: "Salida 155" / "Exit 155"');
      expect(
          helper.contains(
              "RegExp(r'(?:exit|salida)\\s+[0-9][0-9A-Za-z-]*'"), isTrue,
          reason: 'the text regex stays as the fallback for providers with '
              'no exit field — in BOTH languages');
      // Owner 2026-11-02: "en un cuadro encerrado que no sea dorado, quiero
      // que los bordes solamente sean dorados" — and the guide shows it too.
      final chip = bodyOf(nav, 'Widget _exitChip(String label) => Container(',
          maxLen: 600);
      expect(chip.contains('border: Border.all(color: _gold, width: 1.5),'),
          isTrue);
      expect(chip.contains('color: Colors.white,'), isTrue);
      expect(chip, isNot(contains('withValues(alpha: 0.14)')),
          reason: 'no gold fill — only the border is gold');
      expect(nav.contains('_exitLabelFor(s, st.exitNumber, st.instruction)'),
          isTrue, reason: 'an exit step in the guide wears the same chip');
      // "Este texto puede aparecer de una forma agradable… y las flechas un
      // poquito más grandecitas": names bold, filler soft, refs whole, the
      // badge over the sentence, arrows 56 / 23 / 34.
      expect(body.contains('? _instructionSpans(title)'), isTrue);
      expect(body.contains('maxLines: 3,'), isTrue);
      expect(nav.contains("(m) => '\${m[1]}-\\u2060\${m[2]}'"), isTrue);
      expect(body.contains('size: 56),'), isTrue);
      expect(nav.contains('color: const Color(0xFF141414), size: 23),'), isTrue);
      final dirs = File('lib/services/directions_service.dart')
          .readAsStringSync().replaceAll('\r\n', '\n');
      expect(dirs.contains("exitNumber: (maneuver['exit'] ?? '').toString(),"),
          isTrue,
          reason: 'NavStep.exitNumber parsed from maneuver.exit');
      expect(
          File('lib/l10n/app_localizations.dart')
              .readAsStringSync()
              .contains('navExitNumber'),
          isTrue);
      expect(body.contains('fontSize: useInstruction ? 20 : 24'), isTrue,
          reason: 'the instruction rides big in the glass banner (owner '
              'design 2026-11-02; was 18/22 after "un poquito mas grande")');
    });

    test('the route line is thick (8.5, owner 2026-12-14) native and web', () {
      expect(nav.contains("layerId: 'nav-route-line',"), isTrue);
      final decl = bodyOf(nav, "layerId: 'nav-route-line',", maxLen: 400);
      expect(decl.contains('width: 8.5,'), isTrue);
      expect(nav.contains('width: 6.5,'), isFalse,
          reason: '"hazla más gruesa" — the 2026-11-02 width is gone');
    });

    test('the line is eaten forward-only, off the dot glide, cursor reset '
        'with fresh geometry', () {
      expect(nav.contains('void _trimRouteTo(LatLng pos)'), isTrue);
      final body = bodyOf(nav, 'void _trimRouteTo(LatLng pos) {', maxLen: 1500);
      expect(body.contains('s < _trimS - 2'), isTrue,
          reason: 'monotonic forward — a jittery fix must never regrow the '
              'eaten line');
      expect(body.contains('inMilliseconds < 250'), isTrue,
          reason: 'native writes throttled (~4/s) — no per-frame churn, and '
              'the eaten edge stays under the arrow (owner 2026-12-14)');
      expect(body.contains('s - _trimS > 150'), isTrue,
          reason: 'self-crossing streets: the cursor never leaps hundreds of '
              'metres in one tick (2026-09-25 — far-ahead signs were eaten)');
      final tick = bodyOf(nav, 'void _onDotTick() {', maxLen: 900);
      expect(tick.contains('_trimRouteTo('), isTrue,
          reason: 'the erase rides the dot\'s animated position, not the '
              '1 Hz GPS fix — sin retrasos');
      final resets =
          RegExp(r'_trimS = 0;').allMatches(nav).length;
      expect(resets, greaterThanOrEqualTo(4),
          reason: 'prefetch / backgroundFill / reroute / initial+retry / '
              'leg-flip all restart the erase cursor');
    });

    test('maneuver distances are imperial ALWAYS (feet under 0.1 mi)', () {
      final body = bodyOf(nav, 'String _fmtDist(double meters, S s) {',
          maxLen: 400);
      expect(body.contains('isSpanish'), isFalse,
          reason: 'user spec 2026-09-19: "en vez de metros sean millas asi '
              'tal cual" — no metric branch anywhere');
      expect(body.contains('meters / 1609.34'), isTrue);
      expect(body.contains('meters * 3.28084'), isTrue);
    });

    test('street labels read at speed; style signal layers stay OFF', () {
      expect(nav.contains('_applyNavRoadFurniture('), isTrue);
      final body =
          bodyOf(nav, 'Future<void> _applyNavRoadFurniture(', maxLen: 1800);
      expect(body.contains("'text-size', 15.0"), isTrue,
          reason: 'street names big enough to read at a glance');
      expect(body.contains('getStyleLayers()'), isFalse,
          reason: 'the style\'s own signal layers render network-wide — the '
              'product rule is route-only signals (user report 2026-09-25), '
              'handled by the parsed furniture set');
      final style =
          bodyOf(nav, 'onStyleLoadedListener: (_) async {', maxLen: 1000);
      expect(style.contains('_applyNavRoadFurniture(m)'), isTrue,
          reason: 'furniture applies on style-load, after the navy/gold '
              'theme — layer writes before that fail silently');
    });
    test('the display arrow is ALWAYS on the route line, measurements stay '
        'raw (user spec 2026-09-27: "la flecha no puede salirse de las '
        'lineas")', () {
      expect(nav.contains('LatLng? _snapToNavRoute(LatLng p)'), isTrue);
      final body = bodyOf(nav, 'LatLng? _snapToNavRoute(LatLng p) {',
          maxLen: 500);
      expect(body.contains('<= 80'), isFalse,
          reason: 'the 80 m gate let the arrow float off the line — the '
              'display position is now ALWAYS the route projection, any '
              'distance; only measurements (off-route / arrival / trim) '
              'keep the raw fix');
      expect(body.contains('_roadLock.project'), isTrue);
      final fix = bodyOf(nav, 'void _onGpsFix(Position pos) {', maxLen: 3400);
      expect(fix.contains('final snapped = _snapToNavRoute(fixLL);'), isTrue);
      // Owner 2026-12-11 ("como debería redireccionar"): ON the line while
      // the car rides the route; only a car plainly on another street
      // (NavOffRoute) is drawn where it is, until the new line lands.
      expect(fix.contains('final display = _offRouteDetached ? fixLL : snapped;'),
          isTrue);
      expect(fix.contains('if (display != null)'), isTrue,
          reason: 'a house driveway is genuinely off the road — without a '
              'trusted line the marker must not advance on raw GPS');
      expect(fix.contains('?? fixLL'), isFalse);
      expect(fix.contains('RouteSplice.distanceToPolylineM(_routePts, fixLL)'),
          isTrue,
          reason: 'off-route detection must read the RAW fix, never the '
              'snapped display point — that is what answers "did he take '
              'the exit or not" in real time');
      final seed = bodyOf(nav, 'void _placeArrowOnRoute() {', maxLen: 700);
      expect(seed.contains('_snapToNavRoute(widget.initialDriverPos)'),
          isTrue,
          reason: 'the nav opens with the arrow ON the line, not floating '
              'in the pickup\'s block');
      expect(seed.contains('if (seed == null) return;'), isTrue);
    });
  });

  group('user spec 2026-09-19: traffic lights + stop signs from Mapbox '
      'intersections', () {
    test('the directions parser reads traffic_signal and stop_sign', () {
      final svc = File('lib/services/directions_service.dart')
          .readAsStringSync().replaceAll('\r\n', '\n');
      expect(svc.contains("i['traffic_signal'] == true"), isTrue,
          reason: 'the flags ride the Directions response when steps=true — '
              'the same data the Navigation SDK uses for its icons');
      expect(svc.contains("i['stop_sign'] == true"), isTrue);
      expect(
          svc.contains('List<NavFurniture> _parseMapboxFurniture('), isTrue);
      expect(svc.contains('this.furniture = const []'), isTrue,
          reason: 'Google/OSRM routes carry none — default empty');
    });

    test('signs are drawn as upright icons and eaten with the route line', () {
      expect(
          nav.contains('void _setRouteFurniture(List<NavFurniture>'), isTrue);
      expect(nav.contains('_renderTrafficLightBytes('), isTrue);
      expect(nav.contains('_renderStopSignBytes('), isTrue);
      final trim = bodyOf(nav, 'void _trimRouteTo(LatLng pos) {', maxLen: 2200);
      expect(trim.contains('e.s < _trimS - 5'), isTrue,
          reason: 'a sign the driver passed disappears with the stretch of '
              'road behind him');
      final draw = bodyOf(nav, 'Future<void> _drawFurniture() async {',
          maxLen: 1400);
      expect(draw.contains('_signMgr'), isTrue,
          reason: 'their own viewport-aligned manager — signs never lie down '
              'with the chase camera, and hide for the overview');
      expect(draw.contains('iconAnchor: mapbox.IconAnchor.BOTTOM'), isTrue,
          reason: 'owner 2026-11-02: the upright icon stands ON its corner — '
              'centred, its lower half read as a light short of the crossing');
      // Owner 2026-12-14 (drawings 6WHpcmTZgxWTJwFsyTaLet /
      // Qe7fUpYhWSFffaWy7ttQtQ): code-drawn round badges rasterised at the
      // device's pixel ratio — 1.0 is their full 38x42 pt, sharp.
      expect(draw.contains('iconSize: 1.0'), isTrue);
      expect(nav.contains('NavSignBadge.rasterize('), isTrue);
    });

    test('furniture rides every route fill path', () {
      final succeeded =
          bodyOf(nav, 'Future<void> _onRouteFetchSucceeded', maxLen: 2400);
      expect(
          RegExp(r'_setRouteFurniture\(result\.furniture, crossings: result\.crossings\)')
              .allMatches(succeeded)
              .length,
          greaterThanOrEqualTo(3),
          reason: 'backgroundFill / reroute / initial+retry all refresh the '
              'signs with the fresh geometry');
      // The backgroundFill one must be OUTSIDE the 5% geometry gate — the
      // dominant prefetched path never crosses it (user report: "me
      // quitaste los semaforos").
      final bgFill = succeeded.indexOf('case _RouteFetchKind.backgroundFill:');
      final reroute = succeeded.indexOf('case _RouteFetchKind.reroute:');
      expect(bgFill, isNonNegative);
      expect(reroute, greaterThan(bgFill));
      final gate = succeeded.indexOf('> _routeLenM * 0.05', bgFill);
      final setFurniture =
          succeeded.indexOf('_setRouteFurniture(result.furniture', bgFill);
      expect(setFurniture, greaterThan(gate),
          reason: 'identical prefetched geometry must not skip the signs');
      final fill = bodyOf(nav, 'Future<void> _fillSteps(LatLng origin) async {',
          maxLen: 700);
      expect(fill.contains('_setRouteFurniture(res.furniture, crossings: res.crossings)'), isTrue,
          reason: 'the Mapbox steps fill carries the signs too');
    });

    test('lights and stops come from the map tiles, on the route only '
        '(2026-11-02, "no aparecen en el lugar exacto… tampoco los stops")', () {
      final svc = File('lib/services/directions_service.dart')
          .readAsStringSync().replaceAll('\r\n', '\n');
      expect(svc, isNot(contains('overpass')),
          reason: 'the public Overpass server timed out / 502ed — the stops '
              'silently never came');
      expect(svc.contains('parseTileSigns('), isTrue);
      final set = bodyOf(nav, 'void _setRouteFurniture(List<NavFurniture>',
          maxLen: 1400);
      expect(set.contains('_mergeTileSigns()'), isTrue,
          reason: 'every route fill path reads the tiles for its signs');
      final merge = bodyOf(nav, 'Future<void> _mergeTileSigns() async {',
          maxLen: 2600);
      expect(merge.contains("'composite'"), isTrue);
      expect(merge.contains("sourceLayerIds: ['road']"), isTrue);
      expect(merge.contains('> _kSignOnRouteM'), isTrue,
          reason: 'a side street\'s stop sits metres off the line — it is '
              'not the route\'s and must not be snapped onto it');
      expect(nav.contains('static const double _kSignOnRouteM = 4.0;'), isTrue);
      expect(merge.contains('seq != _tileSignsSeq'), isTrue,
          reason: 'a read must never land on a replaced route');
      expect(merge.contains('< 30'), isTrue,
          reason: 'deduped at ~30 m in route order');
      // "¿No aparecerán stops o semáforos en lugares donde no existen?":
      // only at a crossing or on its near approach, never without them.
      expect(merge.contains('DirectionsService.signAtCrossing(snapped.s, _crossingS)'),
          isTrue);
      expect(merge.contains('_crossingS.isEmpty'), isTrue);
      final tick = bodyOf(nav, 'void _onDotTick() {', maxLen: 2600);
      expect(tick.contains('unawaited(_mergeTileSigns());'), isTrue,
          reason: 're-read as new tiles load along the drive');
      // "Se ve muy mal la ruta completa con todos esos semáforos… como en
      // Lyft": their own layer, hidden in the overview and zoomed out.
      expect(nav.contains("setStyleLayerProperty(lid, 'minzoom', _kSignsMinZoom)"),
          isTrue);
      expect(nav.contains('static const double _kSignsMinZoom = 14.5;'), isTrue);
      final sync = bodyOf(nav, 'Future<void> _syncSignsShown() async {',
          maxLen: 600);
      expect(sync.contains('final show = !_overview;'), isTrue);
      final draw = bodyOf(nav, 'Future<void> _drawFurniture() async {',
          maxLen: 400);
      expect(draw.contains('final mgr = _signMgr;'), isTrue);
    });

    test('signs snap onto the DRAWN line, never the raw intersection '
        '(2026-09-23, misplaced in chase AND top-down)', () {
      expect(nav.contains('_snapFurniture(NavFurniture f)'), isTrue,
          reason: 'Mapbox intersection coords sit visibly off the drawn line '
              'when the line is the prefetch or a Google/OSRM geometry — the '
              'icon must anchor at the projected point');
      final snap = bodyOf(nav, '_snapFurniture(NavFurniture f)', maxLen: 700);
      expect(snap.contains('RouteSplice.projectOnSegment'), isTrue);
      expect(snap.contains('RouteSplice.haversineM(proj, f.at) > 30'), isTrue,
          reason: 'past 30 m off the line the sign belongs to another path — '
              'dropped, not misdrawn (tightened 2026-09-25 from 60: corner '
              'signals of the crossing street bled onto the route)');
      expect(snap.contains('at: proj'), isTrue,
          reason: 'the annotation rides the projected point — exactly on the '
              'line the driver sees, in every camera view');
      final set = bodyOf(nav, 'void _setRouteFurniture(List<NavFurniture>',
          maxLen: 800);
      expect(set.contains('_snapFurniture(f)'), isTrue);
    });

    test('signs survive the map-surface lifecycle '
        '(2026-09-23, "no aparecen")', () {
      final revoke = bodyOf(nav, 'onRevoke: () async {', maxLen: 1500);
      expect(revoke.contains('for (final sign in _furniture)'), isTrue,
          reason: 'dead annotation handles must be nulled on revoke or the '
              'redraw skips every sign as "already drawn"');
      final created = bodyOf(nav, 'Future<void> _onMapCreated', maxLen: 3200);
      expect(created.contains('_drawFurniture()'), isTrue,
          reason: 'a surface rebirth — or a route fetch that won the race '
              'against setup — otherwise loses the signs for the session');
    });
  });

  group('user spec 2026-09-16: chase opening, arrow always on, route bearing',
      () {
    test('the driver arrow is created eagerly at map ready', () {
      final body = bodyOf(nav, 'Future<void> _onMapCreated', maxLen: 3600);
      expect(body.contains('_updateDriverAnnotation()'), isTrue,
          reason: 'the dot ticker only fires on movement — without the '
              'eager create a parked driver never sees the arrow');
    });

    test('opening and route updates snap to the chase pose, never top-down',
        () {
      final created = bodyOf(nav, 'Future<void> _onMapCreated', maxLen: 4000);
      expect(created.contains('_snapToChasePose();'), isTrue);
      expect(created, isNot(contains('!_firstGpsFix || _overview')),
          reason: 'the top-down fit on open is gone — it belongs to the '
              'overview toggle only');
      final succeeded =
          bodyOf(nav, 'Future<void> _onRouteFetchSucceeded', maxLen: 3900);
      expect(succeeded.contains('_snapToChasePose();'), isTrue);
    });

    test('the very first native frame is already tilted down-route', () {
      final body =
          bodyOf(nav, 'cameraOptions: mapbox.CameraOptions(', maxLen: 700);
      expect(body.contains('zoom: NavCameraPose.cityZoom'), isTrue);
      expect(body.contains('pitch: _chasePitch'), isTrue);
      expect(body.contains('_routeHeadingFor(widget.initialDriverPos)'), isTrue);
    });

    test('a parked/crawling driver aims by route tangent, not GPS noise', () {
      expect(nav.contains('double? _routeHeadingFor(LatLng pos)'), isTrue);
      expect(nav.contains('_speedMps < 1.0'), isTrue);
      expect(nav.contains('_dot.setBearing(h)'), isTrue);
      // The position on the route is measured on the DRAWN line, its
      // corners rounded like the arrow's path (owner 2026-12-14).
      expect(nav.contains('_drawnRoute.project(pos)'), isTrue);
    });
  });

  group('user spec 2026-09-17: tilted chase, gold call disc, true speed',
      () {
    test('the chase tilt is 52° (owner drawing 2026-12-14), never back at '
        '45, 55 or 25', () {
      expect(nav.contains('_chasePitch = NavCameraPose.cityPitch'), isTrue,
          reason: 'owner drawing UGbzFQrRvTbcPANofmB7e7: more of the street '
              'ahead, less of the sides');
      expect(nav, isNot(contains('_chasePitch = 45.0')));
      expect(nav, isNot(contains('_chasePitch = 25.0')));
      expect(nav, isNot(contains('_chasePitch = 55.0')));
    });

    test('tapping the maneuver box unfolds the trip guide; its X folds it '
        '(owner design 2026-11-02)', () {
      expect(nav.contains('_setGuide(!open);'), isTrue);
      expect(nav.contains('_setGuide(false);'), isTrue);
      final guide = bodyOf(nav, 'Widget _buildGuide(S s, double t) {', maxLen: 3400);
      expect(guide.contains('nav.steps[j - 1].distanceMeters'), isTrue,
          reason: 'each row shows the distance from the turn before');
      expect(guide.contains('s.navStopOf(first)'), isTrue,
          reason: 'a mid-route arrive step is the stop');
      expect(nav.contains('constraints: BoxConstraints(maxHeight: maxH * 0.62)'),
          isTrue,
          reason: 'it unfolds only as far as the list — the map stays below');
    });

    test('Contactar opens the chat straight away, with the unread count '
        '(owner design 2026-11-02)', () {
      expect(nav.contains('onOpenChat: widget.onOpenChat,'), isTrue);
      expect(nav.contains("readerRole: 'driver',"), isTrue,
          reason: 'the unread badge reads the driver side of the chat');
      expect(nav.contains('chatUnread: _chatUnread,'), isTrue);
    });

    test('the speed box reads the fix, then the smoother, and zeroes THE '
        'fix a stop happens (user spec 2026-09-27: "instantaneo y en tiempo '
        'real")', () {
      final body = bodyOf(nav, 'void _onGpsFix(Position pos) {', maxLen: 6400);
      expect(body.contains('_setSpeed(measuredSpeed ?? _dot.speedMps);'), isTrue,
          reason: 'iOS reports speed -1 when it has none — the box falls '
              'back to the smoother’s measured glide speed');
      final setter = bodyOf(nav, 'void _setSpeed(double mps) {', maxLen: 500);
      expect(setter.contains('mps < 0.9 ? 0.0 : mps'), isTrue,
          reason: 'the ~2 mph deadband: a stopped car reads 0 the same fix — '
              'the old 0.45 floor left it sitting at 7-10 mph');
      final dot = File('lib/widgets/gold_location_dot.dart')
          .readAsStringSync().replaceAll('\r\n', '\n');
      expect(dot.contains('double get speedMps => _motion.speedMps;'), isTrue);
    });

    test('the speed box never freezes on an old number (owner 2026-11-02, '
        '"la velocidad exacta … sin fallas ni error")', () {
      final body = bodyOf(nav, 'void _onGpsFix(Position pos) {', maxLen: 6400);
      // A poor POSITION still carries a good Doppler speed: read it before
      // the 30 m gate, not after.
      final speed = body.indexOf('final measuredSpeed = _trustedSpeedMps(pos);');
      final gate = body.indexOf('if (pos.accuracy > 30) {');
      expect(speed, isNonNegative);
      expect(gate, greaterThan(speed));
      expect(body.substring(gate, gate + 120),
          contains('if (measuredSpeed != null) _setSpeed(measuredSpeed);'));
      // A noisy Doppler reading is not trusted.
      final trusted = bodyOf(nav, 'double? _trustedSpeedMps(Position pos) {', maxLen: 300);
      expect(trusted.contains('acc > 2.5'), isTrue);
      // No fix for 3 s while moving: the box reads "–", not the last number;
      // stopped keeps 0.
      final tunnel = bodyOf(nav, 'void _tunnelTick() {', maxLen: 900);
      expect(tunnel.contains('_speedMps > 0 &&'), isTrue);
      expect(tunnel.contains('const Duration(seconds: 3)'), isTrue);
      expect(tunnel.contains('_speedStale = true'), isTrue);
      // The box is NavSpeedCard now (2026-12-11, the limit on top).
      expect(nav.contains('stale: _speedStale,'), isTrue);
      final card = File('lib/screens/driver/nav_speed_card.dart')
          .readAsStringSync().replaceAll('\r\n', '\n');
      expect(card.contains("widget.stale ? '–' : '\${widget.mph}'"), isTrue);
      // Gold (owner 2026-11-04); red only over the posted limit (2026-12-11).
      expect(card, contains('color: over ? kSpeedingRed : kNavGold,'),
          reason: 'owner 2026-11-04: the speed number is gold');
    });

    test('the arrow lives in its own manager so pins never lie down', () {
      expect(nav.contains('mapbox.PointAnnotationManager? _carMgr'), isTrue);
      final arrow =
          bodyOf(nav, 'Future<void> _updateDriverAnnotation() async {', maxLen: 800);
      expect(arrow.contains('final mgr = _carMgr;'), isTrue,
          reason: 'icon-rotation-alignment map is set per manager — on the '
              'shared pins manager it laid the destination pin on its side '
              'every time the chase camera turned (user report 2026-09-17)');
      final pin = bodyOf(nav, 'Future<void> _drawDestPin() async {', maxLen: 400);
      expect(pin.contains('final mgr = _pointMgr'), isTrue,
          reason: 'the pins manager keeps the default viewport alignment — '
              'the teardrop stands upright at any camera bearing');
    });

    test('the rider live location is the gold pin (owner 2026-11-04)', () {
      // Replaces the blue puck of 2026-09-17: "el pin es la representación
      // del rider donde está en tiempo real moviéndose".
      expect(nav.contains('mapbox.PointAnnotation? _riderPinAnnot'), isTrue);
      expect(nav, isNot(contains('_riderBlue')));
      final body = bodyOf(
          nav, 'Future<void> _updateRiderAnnotation() async {', maxLen: 2200);
      expect(body, contains('final lat = _riderMotion.lat ?? _dest.latitude;'),
          reason: 'at the address until the first live fix');
      // The live dot (gold, white ring) since 2026-12-25, not the person
      // pin: the pin is the pickup point, the dot is the rider.
      expect(body, contains('RiderWalkLayer.dotBytes()'));
      expect(body, contains('iconAnchor: mapbox.IconAnchor.CENTER'));
      expect(body, contains('} while (_riderPinDirty'),
          reason: 'the last position of a walk always lands');
    });

    test('the bar always carries a real distance + big soft-swap icon', () {
      final svc = File('lib/services/directions_service.dart')
          .readAsStringSync().replaceAll('\r\n', '\n');
      expect(
          svc.contains('List<NavStep> steps,\n        List<NavFurniture> furniture,\n'
              '        List<LatLng> crossings,\n      })?> getSteps('),
          isTrue,
          reason: 'a race won by Google/OSRM arrives with empty steps — '
              'the bar fell back to a bare "Follow the route" forever '
              '(user report 2026-09-17); Mapbox fills the maneuvers — and '
              'the traffic-light/stop furniture rides the same call');
      expect(nav.contains('unawaited(_fillSteps(origin))'), isTrue);
      expect(nav.contains('_destDistLabel(s)'), isTrue,
          reason: 'the steps-less fallback shows distance-to-destination, '
              'never the title twice');
      final bar = bodyOf(nav, 'Widget _buildManeuverBar(S s, {double tuck = 0, Widget? list}) {', maxLen: 9000);
      expect(bar.contains('size: 56'), isTrue,
          reason: 'the big reference card (user spec 2026-09-19), a touch '
              'bigger again 2026-11-02 ("las flechas un poquito más '
              'grandecitas")');
      expect(bar.contains('AnimatedSwitcher('), isTrue,
          reason: 'indications crossfade, never snap');
    });

    test('leaving overview hands the camera back the SMOOTH way', () {
      final body =
          bodyOf(nav, 'void _toggleOverview() {', maxLen: 950);
      expect(body.contains('unawaited(_recenter());'), isTrue,
          reason: 'user spec 2026-09-17: the arrow button restores the chase '
              'with the same flyTo the recenter button uses — not a state '
              'flip that lets the next chase frame snap');
    });

    test('the panel face carries min · mi and "Recoger a <name>" '
        '(owner design 2026-11-02)', () {
      final eta = bodyOf(nav, 'String _panelEtaLabel(S s) {', maxLen: 400);
      expect(eta.contains("'\$mins min · \$distLabel'"), isTrue);
      final panel = File('lib/screens/driver/nav_trip_panel.dart')
          .readAsStringSync()
          .replaceAll('\r\n', '\n');
      expect(panel.contains('s.navPickUpName(_firstName)'), isTrue);
      expect(panel.contains('s.navDropOffName(_firstName)'), isTrue);
    });
  });

  // Owner 2026-11-02: "los botones del mapa no suben y el cuadro de guía,
  // que se vea más borroso el fondo para que no se vea nada detrás de él".
  test('map buttons ride above the blur; the guide box hides the map', () {
    final nav = File('lib/screens/driver/driver_nav_view.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(nav, contains('mapControls: _panelControls(s),'));
    final controls = nav.substring(nav.indexOf('Widget _panelControls(S s)'));
    // …and they stay put while the panel opens over them (owner
    // 2026-11-02: "deben de quedarse donde están cuando el sheet se abra").
    expect(controls.substring(0, 700), contains('bottom: _panelRestH + 12,'));
    expect(controls.substring(0, 700), isNot(contains('bottom: _panelH + 12,')));
    expect(nav, contains('onRestHeightChanged: (h) {'));
    expect(
        nav,
        contains(
            'blur: kGlassSheetBlurOpen,\n        tint: glassSheetOpenTint,'));
    expect(nav, isNot(contains('tint: _gold.withValues(alpha: 0.62),')));
  });

  // Owner 2026-11-02: "cuando se abre el cuadro de guía debe de abrirse de
  // forma smooth y cerrarse también, y así para todo… y la parte amarilla
  // de la guía debe de verse dorada, no opaco".
  test('the guide folds both ways; the gold is solid gold', () {
    final nav = File('lib/screens/driver/driver_nav_view.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    // "No quiero que desaparezca, sino que el cuadro de guía cuando se
    // cierra se guarda… se ve como que si fuera otro cuadro, el color se
    // disuelve": the turn box stays as it is on top and the list unfolds
    // from under it, drawn whole and clipped — nothing fades.
    expect(nav, contains("key: const ValueKey('nav-guide-fold'),"));
    // "Primero se esconde la parte amarilla y luego sale lo demás… debe
    // de verse que es el mismo": tab first, then the SAME glass grows.
    expect(nav, contains('static const double _kGuideTuckEnd = 0.32;'));
    expect(nav, contains('_guideCtrl.reverse();'));
    expect(nav,
        contains('list: t > 0 || open ? _buildGuide(s, _guideGrow) : null,'));
    expect(nav, contains('            if (list != null) list,'),
        reason: 'the list grows inside the turn box glass, not in a box of '
            'its own');
    final guide = nav.substring(nav.indexOf('Widget _buildGuide(S s, double t) {'));
    expect(guide.substring(0, 6000), contains('heightFactor: t,'));
    expect(nav,
        contains('bottomLeft: Radius.circular(corner + (14 - corner) * tuck),'));
    expect(nav, isNot(contains('The turn coming up, in gold; the X goes back')),
        reason: 'no second, gold-topped box — the turn box IS the top');
    expect(nav, contains('SmoothReveal(\n              visible: showThen,'));
    expect(nav, contains('color: kNavGold,'));
    expect(nav, isNot(contains('kNavGoldFace')),
        reason: 'flat 2D gold — no gradient, no shadow');
    // "No se puede quedar la parte dorada": the tab tucks away as the
    // list unfolds.
    expect(nav, contains('heightFactor: 1 - tuck,'));
    expect(nav, contains("key: const ValueKey('nav-guide-fold-up'),"));
    // "Le dejaste una línea divisora, quítasela": nothing between the box
    // and the list hanging from it.
    expect(nav, isNot(contains('BorderSide.none')),
        reason: 'one glass, one uniform edge — no special bottom edge');
    expect(nav, contains('border: j == idx + 1'));
    expect(nav, isNot(contains('color: _gold.withValues(alpha: 0.9),')));
    final panel = File('lib/screens/driver/nav_trip_panel.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    for (final cond in [
      'visible: widget.queuedCanceled,',
      'visible: _noShowShown && widget.onNoShow != null,',
      'visible: !_stopCollapsed,',
    ]) {
      expect(panel, contains(cond), reason: 'folds out the way it came in');
    }
    // "La X en rojo y la palabra cancelar en rojo y el círculo… rojo pero
    // más light": the Cancelar beside Contactar.
    expect(panel, contains('tint: _red),'));
    expect(panel, contains('color: tint?.withValues(alpha: 0.16),'));
    // "Cruise in ride colócalo en color dorado".
    final brand = panel.substring(panel.indexOf("'CRUISE IN RIDE',"));
    expect(brand.substring(0, 200), contains('color: _gold,'));
    // "El botón de receiving rides coloca el logo de Cruise, y la línea de
    // puntos haz que sea como líneas de vía y que conecte con el botón de
    // expandir, y el ícono del stop dorado con ícono negro".
    expect(panel, contains("Image.asset('assets/images/cruise_logo.png',\n                  width: 52, height: 52),"));
    expect(panel, contains('line: widget.hasStop,'));
    expect(panel, contains('..strokeCap = StrokeCap.round;'));
    // …and "más moderno": a drawn teardrop pin with a hole, in black.
    expect(panel, contains('painter: _ModernPinPainter(Colors.black),'));
    expect(panel, contains('..fillType = PathFillType.evenOdd'));
    // "El + tips colócalo dorado".
    expect(panel, contains('text: s.navPlusTips,\n'
        '                                style: const TextStyle(color: _gold),'));
  });
}
