import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guardian for the rider Find-My pickup redesign (approved mockup
/// docs/mockups/find_my_pickup_mockup.html, spec 2026-09-12):
///
///   1. The 4-digit pickup PIN is read from `pickup_pin` on the Firestore
///      trip doc the screen already subscribes to, and the PIN block only
///      renders while the field is present.
///   2. FOUND is pure, reversible UI (user spec 2026-09-16): the proximity
///      radius adapts to each fix's GPS accuracy (2 m … 30 m cap), two
///      consecutive fixes inside flip to FOUND, two outside (radius + 5 m
///      buffer) flip back to FINDING. It writes NOTHING — the driver's PIN
///      entry is the only thing that unlocks Start Ride — and it NEVER
///      calls widget.onConfirmed: the screen closes only when the driver
///      starts the trip (green overlay + fade) or on cancel/wait-timeout.
///   3. No press-to-confirm remnant: `_onConfirmPressed` and the
///      `rideAutoStartWarning` line are gone.
///   4. The bottom row adds Support (headset) opening
///      CruiseSupportChatScreen, next to the existing Chat/Call.
///   5. The live mini map mounts through MapSurfaceCoordinator as owner
///      'RiderFindMyPickup' with a StaticRoutePreview stand-in, and the
///      tracking screen re-claims the surface when the overlay closes.
///   6. The rider dot IS the phone's exact fix (no smoother trailing a
///      walking rider); only the relayed car glides through SmoothMotion.
///   7. No route line on the mini map (gold dot + car only); the driving
///      route fetch exists only to snap the car onto the road, and the
///      dot/car annotations are created even when nothing moves (parked at
///      pickup).
///   8. Distance + bearing recompute on the map ticker, not only on rider
///      GPS fixes; the hero ring runs at 300 with its geometry at 44% of
///      the canvas; the vehicle color shows as a dot with the full name
///      wrapping to 2 lines.
///
/// The map needs a live Mapbox surface, so this pins the source discipline.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final src =
      File('lib/screens/rider_confirm_pickup_screen.dart').readAsStringSync();

  /// Extracts the body of [signature] up to the next `///`-doc'd method or
  /// [maxLen] chars, whichever comes first.
  String bodyOf(String signature, {int maxLen = 4000}) {
    final start = src.indexOf(signature);
    expect(start, isNonNegative, reason: '$signature not found');
    final end = src.indexOf(RegExp(r'\n  ///'), start + signature.length);
    return src.substring(
        start, end > start ? end : start + signature.length + maxLen);
  }

  group('pickup PIN rides the existing trip-doc subscription', () {
    test('pickup_pin is read inside the trip-doc listener', () {
      final body = bodyOf('void _listenForTripStart() {');
      expect(body.contains("data['pickup_pin']"), isTrue,
          reason: 'the PIN comes from the pickup_pin field of trips/sql_<id>');
      expect(body.contains('_pickupPin = pin'), isTrue);
    });
    test('the code also comes from the rider\'s own trip read (2026-11-03)',
        () {
      // From build 757 the server leaves the code off the Firestore trip
      // doc (any signed-in account can read it): without this read the
      // Find-My screen shows no code and the driver cannot start the ride.
      final body = bodyOf('Future<void> _loadPickupPin() async {');
      expect(body, contains('ApiService.getTrip(id)'));
      expect(body, contains("t['pickup_pin']"));
      expect(body, contains('Timer(const Duration(seconds: 5), _loadPickupPin)'),
          reason: 'a miss asks again — no code means no ride');
      expect(src, contains('unawaited(_loadPickupPin());'));
      expect(src, contains('_pinRetryTimer?.cancel();'));
      // ...and the server only knows the build because the app says it, in
      // the cold-start device report.
      final boot = File('lib/main.dart').readAsStringSync();
      expect(boot, contains("build = '\${info.version}+\${info.buildNumber}';"));
      expect(boot, contains("if (build != null) 'app_version': build,"));
    });
    test('the PIN block only renders when the field is present', () {
      expect(src.contains('if (_pickupPin != null) ...['), isTrue,
          reason: 'no pickup_pin on the doc → the whole PIN block hides');
      expect(src.contains('S.of(context).pickupCodeTitle'), isTrue);
      expect(src.contains('S.of(context).pickupCodeTellDriver'), isTrue);
    });
  });

  group('proximity FOUND is pure, reversible UI (user spec 2026-09-16)', () {
    test('the radius models TWO phones: accuracy + 8 m, 12 m floor, 30 m cap',
        () {
      expect(src.contains('static const double _kDetectFloorMeters = 12.0;'),
          isTrue,
          reason: 'user report 2026-09-17: side-by-side phones read 15-20 ft '
              'apart from pure GPS noise — a 2 m base never latched');
      expect(src.contains('static const double _kDriverNoiseMeters = 8.0;'),
          isTrue,
          reason: 'the relay carries no accuracy for the driver fix');
      expect(
          src.contains('static const double _kDetectMaxMeters = 30.0;'), isTrue,
          reason: 'spec: never accept a fix beyond 30 m, however bad the GPS');
      final body = bodyOf('void _startProximityWatch() {');
      expect(body.contains('pos.accuracy + _kDriverNoiseMeters'), isTrue,
          reason: 'the fix\'s own accuracy still raises the bar on a '
              'bad-signal day');
    });
    test('the latch writes NO remote flag and never calls onConfirmed', () {
      final body = bodyOf('void _latchFound() {');
      expect(body.contains('_writeRiderConfirmed'), isFalse,
          reason: 'the PIN is the only Start Ride unlock — proximity must '
              'not write the flag');
      expect(body.contains('onConfirmed'), isFalse,
          reason: 'FOUND must never close the screen by itself — only the '
              'driver starting the trip (or a cancel) closes it');
      expect(src.contains('_writeRiderConfirmed'), isFalse,
          reason: 'the proximity Firestore write is gone for good');
      expect(src.contains('rider_confirmed_pickup'), isFalse,
          reason: 'only the backend PIN-confirm writes that flag now');
    });
    test('FOUND is reversible with hysteresis: away → FINDING, back → FOUND',
        () {
      expect(src.contains('void _unlatchFound()'), isTrue,
          reason: 'walking away from the car must drop back to FINDING');
      expect(src.contains('_kExitBufferMeters'), isTrue,
          reason: 'exit needs radius + buffer so boundary jitter never flaps');
      final body = bodyOf('void _startProximityWatch() {');
      expect(body.contains('_unlatchFound()'), isTrue);
    });
    test('no press-to-confirm path remains', () {
      expect(src.contains('_onConfirmPressed'), isFalse,
          reason: 'the confirm press is gone — proximity flips FOUND and '
              'the driver starting the trip closes the page');
      expect(src.contains('rideAutoStartWarning'), isFalse,
          reason: 'spec: the auto-start warning line is removed');
    });
    test('widget.onConfirmed is invoked from exactly one place: driver start',
        () {
      final calls = RegExp(r'widget\.onConfirmed\(\)').allMatches(src).length;
      expect(calls, 1, reason: 'proximity must never call onConfirmed');
      final body = bodyOf('Future<void> _onDriverStartedTrip() async {');
      expect(body.contains('widget.onConfirmed()'), isTrue);
      expect(body.contains('_fadeOutCtrl.forward()'), isTrue,
          reason: 'the existing fade-out still follows the green beat');
    });
    test('driver start shows the green overlay with driverConfirmedStarting',
        () {
      expect(src.contains('S.of(context).driverConfirmedStarting'), isTrue);
      expect(src.contains('_buildDepartOverlay()'), isTrue);
    });
  });

  group('FOUND state is green end to end', () {
    test('the chip says FOUND in green (option B, 2026-12-11)', () {
      final body = bodyOf('Widget _buildFindChip(bool isFound) {');
      expect(body.contains('S.of(context).found'), isTrue);
      expect(body.contains('_green'), isTrue);
    });
    test('the needle disc goes gold → green with a check', () {
      final body = bodyOf('Widget _buildFindChip(bool isFound) {');
      expect(body.contains('color: isFound ? _green : _gold,'), isTrue);
      expect(body.contains("key: ValueKey('chip-check'),"), isTrue);
    });

    test('the distance follows the live fixes (300 ms, never 600)', () {
      final dist = bodyOf('Widget _buildDistanceLine()');
      expect(
          dist.contains('duration: const Duration(milliseconds: 300)'), isTrue,
          reason: 'the ft readout trails reality at 600 ms — 300 keeps it '
              'on the live phone fixes');
      expect(dist.contains('s0.locatingYou'), isTrue,
          reason: 'no fix yet says so — never "0 m"');
    });

    test('boot camera events cannot park the strip on the (0,0) ocean', () {
      expect(src.contains('_bootFitted'), isTrue,
          reason: 'scroll/zoom events before the first real fit are the map '
              'initializing — latching _userTookCamera off them blocked '
              'every refit and the mini map showed blank navy forever '
              '(user report 2026-09-17)');
      expect(src.contains('if (_bootFitted) _userTookCamera = true;'), isTrue);
    });
  });

  group('bottom action row adds Support', () {
    test('headset button opens the support chat like other screens', () {
      expect(src.contains('Icons.support_agent_rounded'), isTrue);
      expect(src.contains('S.of(context).supportAction'), isTrue);
      final body = bodyOf('void _openSupport() {');
      expect(body.contains('CruiseSupportChatScreen('), isTrue);
      expect(body.contains('slideFromRightRoute('), isTrue,
          reason: 'same navigation the trip screen and inbox use');
    });
    test('chat and call stay', () {
      expect(src.contains('ChatScreen('), isTrue);
      // Call is a DIRECT dial to the driver's number now (user spec
      // 2026-09-13) — the masked Twilio callback must not come back.
      expect(src.contains("Uri.parse('tel:\$phone')"), isTrue);
      expect(src.contains('MaskedCallService'), isFalse,
          reason: 'rider-side calls dial the driver directly, no bridge');
    });
  });

  group('mini map honors the one-surface rule', () {
    test('acquires/releases through the coordinator with its own owner', () {
      expect(
          src.contains(
              "static const String _mapSurfaceOwner = 'RiderFindMyPickup';"),
          isTrue);
      expect(src.contains('MapSurfaceCoordinator.instance.acquire('), isTrue);
      expect(src.contains('surfaceRemoved()'), isTrue,
          reason: 'a revoke is honest only after the MapWidget left the tree');
      expect(
          src.contains(
              'MapSurfaceCoordinator.instance.release(_mapSurfaceOwner)'),
          isTrue,
          reason: 'dispose must give the surface back to the tracking map');
    });
    test('StaticRoutePreview stands in until the surface is granted', () {
      expect(src.contains('_buildMiniMapStandIn'), isTrue);
      expect(src.contains('StaticRoutePreview('), isTrue);
    });
    test(
        'the live map is top-down dark style, interactive pan/zoom (user spec 2026-09-15)',
        () {
      expect(src.contains('styleUri: MapboxConfig.styleDark'), isTrue);
      expect(src.contains('pitch: 0.0'), isTrue);
      final body = bodyOf(
          'Future<void> _onMiniMapCreated(mapbox.MapboxMap ctrl) async {');
      expect(body.contains('scrollEnabled: true'), isTrue,
          reason: 'spec: the strip pans');
      expect(body.contains('pinchToZoomEnabled: true'), isTrue,
          reason: 'spec: the strip zooms');
      expect(body.contains('doubleTapToZoomInEnabled: true'), isTrue);
      expect(body.contains('quickZoomEnabled: true'), isTrue);
      expect(body.contains('rotateEnabled: false'), isTrue,
          reason: 'still top-down, north-up');
      expect(body.contains('pitchEnabled: false'), isTrue);
    });
    test('a user pan/zoom latches the camera so auto-fit never fights it', () {
      expect(src.contains('if (_bootFitted) _userTookCamera = true;'), isTrue,
          reason: 'the latch is gated on the first real fit — boot-time '
              'camera events are the map initializing, not the rider '
              '(2026-09-17)');
      final body = bodyOf('void _maybeRefitMiniMap({bool force = false}) {');
      expect(body.contains('_userTookCamera'), isTrue,
          reason: 'once the rider takes the camera the periodic refit must '
              'stop dragging it back');
    });
    test('the rider dot is the exact phone fix, only the car is smoothed', () {
      expect(src.contains('final _driverMotion = SmoothMotion();'), isTrue);
      expect(src.contains('LatLng? _riderRaw;'), isTrue,
          reason: 'user spec 2026-09-17: the rider dot is the phone\'s own '
              'exact fix — a smoother trailed a metre behind a walking rider');
      expect(src.contains('_riderMotion'), isFalse,
          reason: 'the rider side of the motor is gone from this screen');
      expect(src.contains('spd >= 0.6'), isTrue,
          reason: 'parked wander is held; the first walking step lands');
    });
    test(
        'car marker is the tier PNG, ONLY the edges feather into the background',
        () {
      expect(src.contains('assets/images/car_suv.png'), isTrue);
      expect(src.contains('assets/images/car_sedan.png'), isTrue);
      final body =
          bodyOf('Widget _buildMiniMap({double height = 280}) {', maxLen: 6000);
      expect(body.contains('IgnorePointer'), isTrue,
          reason: 'the feather gradients never intercept touches');
      expect(body.contains('LinearGradient'), isTrue,
          reason: 'the four borders fade into neuBase');
      expect(body.contains('RadialGradient'), isFalse,
          reason: 'user spec 2026-09-15: only the border feathers — the '
              'radial veil washed the whole map out and hid the car');
    });
    test('never on web (mapbox_maps_flutter does not run there)', () {
      expect(src.contains('if (!kIsWeb) {'), isTrue,
          reason: 'the surface acquire must stay behind the kIsWeb guard');
    });
  });

  group('snap route + live mini-map markers (refinements)', () {
    final directions =
        File('lib/services/directions_service.dart').readAsStringSync();

    test('getRoute takes an optional profile defaulting to driving', () {
      expect(directions.contains("String profile = 'driving'"), isTrue,
          reason: 'every existing caller keeps driving by default');
      expect(
          directions.contains(
              '_cacheKey(origin, destination, profile, language, waypoints)'),
          isTrue,
          reason: 'a walking route must never hit the driving cache, a '
              'route cached in one language never serves steps worded in '
              'another — and a route WITH a stop never serves the stop-less '
              'entry (waypoints joined the key with multi-stop booking)');
      expect(directions.contains('directions/v5/mapbox/\$mbxProfile/'), isTrue);
      expect(
          directions
              .contains("profile == 'driving' ? 'driving-traffic' : profile"),
          isTrue,
          reason: 'user spec 2026-09-17: driving routes must carry '
              'traffic-aware durations — free-flow ETAs lie in real traffic');
    });
    test('no provider ever fabricates a straight origin→destination route', () {
      expect(directions.contains('return [origin, destination];'), isFalse,
          reason: 'user report 2026-09-17: an empty parse was "rescued" as '
              'a 2-point beeline that every screen drew as the REAL route');
      expect(directions.contains('mapbox.points.isEmpty'), isTrue,
          reason: 'an empty-geometry answer fails the provider instead of '
              'winning over a real route from the next one');
    });
    test('the snap route fetches driving and is NEVER drawn', () {
      expect(src.contains("profile: 'driving'"), isTrue,
          reason: 'user spec 2026-09-17: the route exists only to snap the '
              'car onto the road — driving geometry, not walking');
      expect(src.contains('_snapToRoad('), isTrue);
      expect(src.contains('RouteSplice.closestSegmentIndex(pts, p)'), isTrue);
      expect(src.contains('_drawWalkRoute'), isFalse,
          reason: 'no route line on this mini map — dot and car only');
      expect(src.contains('_walkAnnot'), isFalse);
      expect(src.contains('if (rMoved < 40 && dMoved < 40) return;'), isTrue,
          reason: 'refetch at 40 m / 45 s (owner 2026-11-02, "minimizar los '
              'gastos"): the route is never drawn and each fetch is paid');
    });
    test('the rider dot is gold, never blue', () {
      expect(src.contains('_riderBlue'), isFalse,
          reason: 'user spec 2026-09-17: gold dot, blue is gone');
      expect(src.contains('circleColor: _gold.toARGB32(),'), isTrue);
      expect(
          src.contains(
              'circleColor: _gold.withValues(alpha: 0.22).toARGB32(),'),
          isTrue,
          reason: 'the halo follows in the same gold at 0.22');
    });
    test('distance and bearing read the PHONE, not the snapped marker', () {
      final body = bodyOf('void _refreshDistanceBearing() {');
      expect(body.contains('_lastDriverPos?.latitude ?? _driverMotion.lat'),
          isTrue,
          reason: 'user spec 2026-09-17: "N ft" and the arrow measure to the '
              'driver\'s raw phone fix — never the snapped display point, '
              'never a marked-arrival spot');
    });
    test('markers are created even when nothing moves (parked at pickup)', () {
      final body = bodyOf('void _onMapTick(Duration elapsed) {');
      expect(body.contains('_riderDotAnnot == null'), isTrue);
      expect(body.contains('_carAnnot == null'), isTrue,
          reason: 'tick() reports false for two stationary targets — '
              'creation cannot wait for movement');
    });
  });

  group('option B: the map on top, the needle over it, one card (2026-12-11)',
      () {
    test('the live map fills the page; the card covers its bottom', () {
      expect(src.contains('Positioned.fill(child: _buildMiniMap(height: pageHeight)),'),
          isTrue);
      expect(src.contains('child: _buildArrivalCard(pad),'), isTrue);
      expect(src.contains('_buildParticleRing'), isFalse,
          reason: 'the hero ring was the only piece that shrank — the '
              'arrow came out tiny on a normal iPhone');
    });
    test('the needle turns at once (120 ms), the short way round', () {
      final body = bodyOf('Widget _buildFindChip(bool isFound) {');
      expect(body.contains('duration: const Duration(milliseconds: 120)'),
          isTrue, reason: 'owner: "no quiero delay en el movimiento"');
      expect(body.contains('_needleTurns = turns;'), isTrue,
          reason: '359° → 1° turns 2°, never a full spin back');
    });
    test('the map frames the car and the rider above the card', () {
      final body = bodyOf('mapbox.MbxEdgeInsets _mapInsets() {');
      expect(body.contains('bottom: cardH + 36'), isTrue);
      expect(src.contains('padding: _mapInsets(),'), isTrue,
          reason: 'one point alone stays in the clear window too');
    });
  });

  group('distance and bearing stay live on the map ticker', () {
    test('the tick recomputes both from the smoothed positions', () {
      final body = bodyOf('void _onMapTick(Duration elapsed) {');
      expect(body.contains('_refreshDistanceBearing()'), isTrue,
          reason: 'the GPS listener alone froze "N ft" when the rider\'s '
              'stream went quiet');
      final refresh = bodyOf('void _refreshDistanceBearing() {');
      expect(refresh.contains('_riderRaw?.latitude'), isTrue,
          reason: 'phone-to-phone: the rider side is the exact own fix');
      expect(refresh.contains('_driverMotion.lat'), isTrue,
          reason: 'the smoothed car position stays as the bootstrap '
              'fallback only');
    });

    test('the GPS handler also prefers the raw phone fix (single source)', () {
      expect(
          src.contains(
              'final driver = _lastDriverPos ?? widget.driverPosOf!();'),
          isTrue,
          reason: 'user spec 2026-09-17: without this, the GPS handler wrote '
              'the smoothed pull position while the ticker wrote the raw fix '
              '— two sources tugging "N ft" back and forth');
      final handler =
          bodyOf('_riderGpsSub = Geolocator.getPositionStream(', maxLen: 1800);
      expect(handler.contains('spd >= 0.6'), isTrue,
          reason: 'the rider dot IS the exact fix: held only while the fix '
              'reports ~no speed (parked wander), written the instant the '
              'rider walks — precision without lag');
      expect(
          handler.contains('_riderRaw = LatLng(pos.latitude, pos.longitude)'),
          isTrue);
    });
  });

  // The dot became the trip sheet's color SQUARE, with the car and the plate
  // (owner 2026-11-03): one shared piece, vehicle_identity.dart.
  group('vehicle color becomes a square, like the sheet', () {
    test('the leading color word is parsed off the description', () {
      final body = bodyOf('Widget _buildDriverCarRow() {');
      expect(body.contains('splitVehicleColor(widget.vehicleDesc)'), isTrue);
      final shared =
          File('lib/widgets/tracking/vehicle_identity.dart').readAsStringSync();
      expect(shared.contains("'dark blue'"), isTrue);
      expect(shared.contains('maxLines: 2'), isTrue,
          reason: 'the full vehicle name wraps instead of ellipsizing');
    });
  });

  group('tracking screen side of the handoff', () {
    final tracking =
        File('lib/screens/rider_tracking_screen.dart').readAsStringSync();
    final controller = File('lib/controllers/rider_tracking_controller.dart')
        .readAsStringSync();

    test('revoke nulls the controller so the guards stop map writes', () {
      final start =
          tracking.indexOf('Future<void> _acquireMapSurface() async {');
      expect(start, isNonNegative);
      final end = tracking.indexOf('await surfaceRemoved();', start);
      expect(end, greaterThan(start));
      final body = tracking.substring(start, end);
      expect(body.contains('onRevoke:'), isTrue);
      expect(body.contains('_map = null;'), isTrue,
          reason: 'nulling _map is what makes every `_map == null` guard '
              'across the screen effective while the overlay owns the surface');
    });
    test('both overlay-close paths re-claim the surface', () {
      // onConfirmed closure in the screen.
      final onConfirmed = tracking.indexOf('onConfirmed: () async {');
      expect(onConfirmed, isNonNegative);
      final closure = tracking.substring(onConfirmed,
          tracking.indexOf('_restartRouteAnimation();', onConfirmed));
      expect(closure.contains('unawaited(_acquireMapSurface());'), isTrue,
          reason: 'the tracking map must remount when the Find-My overlay '
              'leaves via the driver-started fade-out');
      // The controller's externalStartPulse close path (both branches).
      final pulse = controller
          .indexOf('RiderConfirmPickupScreen.externalStartPulse.value++;');
      expect(pulse, isNonNegative);
      final closeBlock = controller.substring(pulse, pulse + 1400);
      final reacquires = RegExp(r'unawaited\(_acquireMapSurface\(\)\);')
          .allMatches(closeBlock)
          .length;
      expect(reacquires, greaterThanOrEqualTo(2),
          reason: 'reverse().then and the immediate-hide branch both close '
              'the overlay — each must hand the surface back');
    });
  });

  group('far-driver fit, bigger strip, human distance units (2026-09-19)', () {
    test('fit zoom floor is 3.5 — never zoom into the ocean midpoint', () {
      final body =
          bodyOf('Future<void> _fitMiniMap({bool instant = false}) async {');
      expect(body.contains('.clamp(3.5, 17.0)'), isTrue,
          reason: 'a driver hundreds of miles away clamped the fit at 12 and '
              'the strip zoomed INTO the Gulf — flat blue (user report '
              '2026-09-19, "el mini mapa se queda azul")');
    });

    test('the map takes its height from the caller (the page, option B)',
        () {
      final body =
          bodyOf('Widget _buildMiniMap({double height = 280}) {', maxLen: 6000);
      expect(body.contains('height: height'), isTrue);
    });

    test('Mensaje · Llamar · Soporte spread across the width (2026-12-11)',
        () {
      final body = bodyOf('Widget _buildArrivalCard(EdgeInsets pad) {',
          maxLen: 6000);
      expect('Expanded('.allMatches(body).length, greaterThanOrEqualTo(3),
          reason: 'owner: "distribúyelos bien, no que estén juntos"');
    });
    test('the driver starting always plays the beat; the trip map waits '
        'under it (2026-12-11)', () {
      final body = bodyOf('void _onExternalStart() {');
      expect(body.contains('unawaited(_onDriverStartedTrip());'), isTrue,
          reason: 'the trip page saw in_trip first: same blur + check');
      final ctrl = File('lib/controllers/rider_tracking_controller.dart')
          .readAsStringSync();
      expect(
          ctrl.contains('if (mounted && _showPickupOverlay) '
              'unawaited(_acquireMapSurface());'),
          isTrue,
          reason: 'the trip map mounts under the page during the beat, so '
              'it is drawn when the page goes — not a beat of empty map');
    });
    test('the green beat blurs the whole page, outside any Opacity', () {
      final from = src.indexOf('Widget _buildDepartOverlay() {');
      final overlay =
          src.substring(from, src.indexOf('/// Best-effort tier inference', from));
      expect(overlay.contains('BackdropFilter'), isFalse,
          reason: 'the blur lives in build, grown by its own tween');
      expect(src.contains('sigmaX: 16 * t, sigmaY: 16 * t'), isTrue,
          reason: 'owner: "no se nubla cuando sale el check verde"');
    });

    test('Ft close by, miles when far (km in Spanish)', () {
      final body = bodyOf('Widget _buildDistanceLine()');
      expect(body.contains('ft < 528'), isTrue,
          reason: 'past 0.1 mi the readout flips to miles — "3009004 ft" '
              'read as noise');
      expect(body.contains('m / 1609.34'), isTrue);
      expect(body.contains("unit = 'Ft'"), isTrue,
          reason: 'user spec: the unit reads Ft');
      expect(body.contains('m < 1000'), isTrue,
          reason: 'ES flips to km past 1000 m');
      expect(body.contains("unit = 'km'"), isTrue);
    });
  });

  group('mini-map self-healing + stand-in pin size (2026-09-19)', () {
    test(
        'a load error retries the mount — cap 3, 3 s backoff, success '
        'cancels, timer disposed', () {
      expect(src.contains('_scheduleMiniMapRetry'), isTrue);
      expect(src.contains('_miniMapMaxRetries = 3'), isTrue);
      final err = src.indexOf('onMapLoadErrorListener');
      expect(err, isNonNegative);
      final body = src.substring(err, err + 600);
      expect(body.contains('_scheduleMiniMapRetry()'), isTrue,
          reason: 'a transient load error parked the strip on the static '
              'stand-in forever — the iPhone 16 tiny-pins report');
      expect(src.contains("ValueKey('findmy-minimap-"), isTrue,
          reason: 'each retry rebuilds the MapWidget under a fresh key');
      expect(src.contains('_miniMapRetryTimer?.cancel()'), isTrue);
      expect(src.contains('_miniMapSlowTimer'), isTrue,
          reason: 'user report 2026-09-19 (small phone, "super diminuto"): '
              'a persistent mount failure must never give up — a 30 s slow '
              'retry keeps the page self-healing');
    });

    test('the stand-in renders LARGE pins and the live car grew', () {
      final preview =
          File('lib/widgets/static_route_preview.dart').readAsStringSync();
      expect(preview.contains("this.pinSize = 's'"), isTrue,
          reason: 'chips keep the small default');
      final standin = src.indexOf('Widget _buildMiniMapStandIn() {');
      expect(standin, isNonNegative);
      final body = src.substring(standin, standin + 1000);
      expect(body.contains("pinSize: 'l'"), isTrue,
          reason: 'the stand-in is what small phones see — pin-m still '
              'read diminuto');
      expect(src.contains('iconSize: 0.60'), isTrue,
          reason: 'user spec 2026-09-19: the live car reads bigger on '
              'small phones too');
    });
  });

  group('no automatic near-destination zoom (current user spec)', () {
    final view =
        File('lib/widgets/tracking/tracking_map_view.dart').readAsStringSync();
    final screen =
        File('lib/screens/rider_tracking_screen.dart').readAsStringSync();

    test('near-destination shares the full-route frame', () {
      final tick = view.indexOf('void _onCameraTick(Duration elapsed)');
      final end = view.indexOf('/// Identity of the trip frame', tick);
      expect(tick, isNonNegative);
      expect(end, greaterThan(tick));
      final body = view.substring(tick, end);
      expect(body.contains('_framedPhaseKind = 2'), isFalse,
          reason: 'there is no separate close-up frame kind anymore');
      expect(body.contains('_nearDestFramePoints'), isFalse);
      expect(body.contains('_nearFitAnchor'), isFalse);
      expect(body.contains('maxZoom: 16.5'), isFalse,
          reason: 'no street-level zoom when the driver gets close');
      expect(body.contains('_tripFramePoints()'), isTrue,
          reason: 'nearDestination and onTrip share the full route');
      expect(body.contains('_lastTripFitSig'), isTrue);
      // The approach follows the car's road to the pickup on every frame
      // (owner 2026-12-11) — no content-only fit key for it any more.
      expect(body.contains('_followCameraFrame();'), isTrue);
      expect(screen.contains('_lastApproachFitSig'), isFalse);
      expect(screen.contains('LatLng? _nearFitAnchor'), isFalse);
    });

    test('manual pan has no timed auto-resume', () {
      expect(view, isNot(contains('_lastUserCameraInteraction')));
      expect(view, isNot(contains('_kResumeFollowAfterPanMs')));
      expect(view.split('if (_userControllingCamera) return;').length - 1, 2,
          reason: 'native and web both keep the camera with the rider');
      // The "Show route" pill became the arrow button (owner 2026-12-11):
      // only after a real pan it fades in; a tap brings the whole route back.
      final ind = File('lib/widgets/tracking/trip_phase_indicator.dart')
          .readAsStringSync();
      expect(ind, contains('final moved = _userControllingCamera;'));
      expect(ind, contains('ignoring: !moved,'));
    });
  });

  group('the mini-map car feeds on the direct socket relay (2026-09-14)', () {
    test('the relay stream feeds the car, not only the 1 Hz sample', () {
      expect(src.contains('SocketService.driverLocationStream.listen'), isTrue,
          reason: 'the Find-My must hear every relay packet at the '
              'driver cadence, not a 1 Hz pull');
      expect(src.contains('_startDriverRelayWatch()'), isTrue);
      expect(src.contains("_driverLocSub?.cancel()"), isTrue,
          reason: 'the relay subscription must be disposed with the screen');
    });

    test('one dedup discipline covers both feeds', () {
      expect(src.contains('void _acceptDriverFix('), isTrue);
      final fn = src.indexOf('void _acceptDriverFix(');
      final body = src.substring(fn, fn + 2100);
      expect(body.contains('timestampMs < last'), isTrue,
          reason: 'out-of-order fixes are dropped');
      expect(body.contains('timestampMs == last'), isTrue,
          reason: 'the same fix re-sent carries no new information');
      expect(body.contains('_driverMotion.setTarget('), isTrue);
    });
  });
}
