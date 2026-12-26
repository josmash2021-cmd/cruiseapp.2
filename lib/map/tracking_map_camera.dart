import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;
import '../models/lat_lng.dart';

/// ═══════════════════════════════════════════════════════════════════
///  TrackingMapCamera — Control de cámara del mapa de tracking
/// ═══════════════════════════════════════════════════════════════════
class TrackingMapCamera {
  TrackingMapCamera(this._map);

  final mapbox.MapboxMap? _map;

  bool _cameraAnimating = false;
  DateTime? _cameraAnimEnd;
  DateTime _lastBoundsFit = DateTime(2000);

  /// True when a coordinate can survive the trip to native.
  ///
  /// A NaN latitude is not an error Dart can catch. It crosses the platform
  /// channel and raises inside Objective-C — `FlyToInterpolator.init`
  /// "latitude must not be NaN", `convertDictionaryToGeometry` "Invalid
  /// number value (NaN) in JSON write" — and the process is gone before any
  /// Dart `catch` is reachable. `utils/mapbox_safe.dart` does this for
  /// annotation geometry and `UnifiedMapService._cameraIsFinite` for its own
  /// camera; the rider-tracking camera below fed every LatLng it was handed
  /// straight into `mapbox.Position(...)` unchecked, which is why the crash
  /// only shows up on this screen. A latitude past the poles is as fatal as
  /// a NaN and arrives the same way: arithmetic over a position that was
  /// never seeded.
  static bool _isFinitePos(LatLng p) =>
      p.latitude.isFinite &&
      p.longitude.isFinite &&
      p.latitude.abs() <= 90 &&
      p.longitude.abs() <= 180;

  /// Same gate for a camera the platform handed back to us.
  ///
  /// `cameraForCoordinatesPadding` answers a degenerate box with a
  /// non-finite centre/zoom, and that answer used to go into `flyTo`
  /// untouched — only `cam.zoom` was clamped, `cam.center` was never looked
  /// at once.
  static bool _cameraIsFinite(mapbox.CameraOptions cam) {
    bool ok(num? v) => v == null || v.isFinite;
    final c = cam.center?.coordinates;
    if (c != null) {
      if (!ok(c.lat) || !ok(c.lng)) return false;
      if (c.lat.abs() > 90 || c.lng.abs() > 180) return false;
    }
    final a = cam.anchor;
    if (a != null && (!ok(a.x) || !ok(a.y))) return false;
    final pad = cam.padding;
    if (pad != null &&
        (!ok(pad.top) || !ok(pad.bottom) || !ok(pad.left) || !ok(pad.right))) {
      return false;
    }
    return ok(cam.zoom) && ok(cam.bearing) && ok(cam.pitch);
  }

  /// The single door every one-shot camera move in this class goes through.
  ///
  /// Two jobs. It refuses to hand a non-finite camera to native (see
  /// [_isFinitePos]) — dropping the move leaves the rider on the previous
  /// frame, which is a bad frame, not a dead app. And it catches what is
  /// left, which after the number check is only the channel disappearing
  /// mid-animation: these are all `await`ed from screens that can be popped
  /// while the fly is in flight, and a camera move is not worth taking the
  /// screen down on the way out.
  Future<void> _safeFlyTo(
    mapbox.CameraOptions cam,
    int durationMs,
    String tag,
  ) async {
    if (_map == null) return;
    if (!_cameraIsFinite(cam)) {
      debugPrint('[TrackingMapCamera] $tag skipped — non-finite camera');
      return;
    }
    try {
      await _map!.flyTo(cam, mapbox.MapAnimationOptions(duration: durationMs));
    } catch (e) {
      debugPrint('[TrackingMapCamera] $tag flyTo failed: $e');
    }
  }

  /// Ajusta la cámara para mostrar todos los puntos con padding
  Future<void> fitBounds({
    required List<LatLng> points,
    required double topPadding,
    required double bottomPadding,
    double leftPadding = 44,
    double rightPadding = 44,
    int durationMs = 800,
    // 5, not 11 (owner 2026-12-11, "si el driver está lejos no se ve ruta
    // completa"): at 11 a phone shows ~9 km across, so a driver further out
    // or a long trip was cut at the edges. 5 still keeps a bogus point from
    // zooming out to the planet.
    double minZoom = 5.0,
    double maxZoom = 16.0,
  }) async {
    if (_map == null || points.isEmpty) return;
    if (_cameraAnimating && DateTime.now().isBefore(_cameraAnimEnd!)) return;

    // Fold only over coordinates that are real numbers. Every comparison
    // against NaN is false, so math.min/max silently keep the seeded corner:
    // one NaN point in the list used to leave a degenerate box, and both the
    // corners we send and the camera we get back travel to native, where a
    // NaN raises instead of throwing.
    final pts = points.where(_isFinitePos).toList(growable: false);
    if (pts.isEmpty) return;

    double minLat = pts[0].latitude, maxLat = pts[0].latitude;
    double minLng = pts[0].longitude, maxLng = pts[0].longitude;
    for (final p in pts) {
      minLat = math.min(minLat, p.latitude);
      maxLat = math.max(maxLat, p.latitude);
      minLng = math.min(minLng, p.longitude);
      maxLng = math.max(maxLng, p.longitude);
    }

    final cam = await _map!.cameraForCoordinatesPadding(
      [
        mapbox.Point(coordinates: mapbox.Position(minLng, minLat)),
        mapbox.Point(coordinates: mapbox.Position(maxLng, maxLat)),
      ],
      mapbox.CameraOptions(bearing: 0, pitch: 0),
      mapbox.MbxEdgeInsets(
        top: topPadding,
        bottom: bottomPadding,
        left: leftPadding,
        right: rightPadding,
      ),
      null, null,
    );

    // A NaN zoom comes back out of .clamp() still NaN — clamping is not a
    // validation — so the check has to come first, the same way
    // zoomToFitSpan already does it at the bottom of this file.
    final rawZoom = cam.zoom ?? 14.0;
    final zoom = (rawZoom.isFinite ? rawZoom : 14.0).clamp(minZoom, maxZoom);
    // The centre the platform computed is only used when it is usable; the
    // box corners above are known finite, so the midpoint is always a safe
    // frame to fall back on rather than dropping the fit entirely.
    final center = cam.center;
    final centerOk = center != null &&
        center.coordinates.lat.isFinite &&
        center.coordinates.lng.isFinite;
    final clampedCam = mapbox.CameraOptions(
      center: centerOk
          ? center
          : mapbox.Point(
              coordinates: mapbox.Position(
                (minLng + maxLng) / 2,
                (minLat + maxLat) / 2,
              ),
            ),
      zoom: zoom,
      bearing: cam.bearing,
      pitch: cam.pitch,
      padding: cam.padding,
      anchor: cam.anchor,
    );

    _cameraAnimating = true;
    _cameraAnimEnd = DateTime.now().add(Duration(milliseconds: durationMs - 50));
    await _safeFlyTo(clampedCam, durationMs, 'fitBounds');

    Future.delayed(Duration(milliseconds: durationMs), () {
      _cameraAnimating = false;
    });
  }

  /// Ajusta cámara para mostrar pickup + dropoff (fase arrived)
  Future<void> fitArrivedBounds({
    required LatLng pickupPos,
    required LatLng dropoffPos,
    required List<LatLng> routePoints,
    required double topPadding,
    required double bottomPadding,
    int durationMs = 1300,
  }) async {
    if (_map == null) return;

    // Same NaN-poisoned fold as fitBounds: one non-finite point anywhere in
    // pickup/dropoff/route was enough to keep a NaN corner in the box and
    // send it across the channel, where it raises instead of throwing.
    final pts = <LatLng>[pickupPos, dropoffPos, ...routePoints]
        .where(_isFinitePos)
        .toList(growable: false);
    if (pts.isEmpty) return;

    double minLat = pts[0].latitude, maxLat = pts[0].latitude;
    double minLng = pts[0].longitude, maxLng = pts[0].longitude;
    for (final p in pts) {
      minLat = math.min(minLat, p.latitude);
      maxLat = math.max(maxLat, p.latitude);
      minLng = math.min(minLng, p.longitude);
      maxLng = math.max(maxLng, p.longitude);
    }

    final cam = await _map!.cameraForCoordinatesPadding(
      [
        mapbox.Point(coordinates: mapbox.Position(minLng, minLat)),
        mapbox.Point(coordinates: mapbox.Position(maxLng, maxLat)),
      ],
      mapbox.CameraOptions(bearing: 0, pitch: 0),
      mapbox.MbxEdgeInsets(
        top: topPadding,
        bottom: bottomPadding,
        left: 44,
        right: 44,
      ),
      null, null,
    );

    final rawZoom = cam.zoom ?? 14.0;
    final zoom = (rawZoom.isFinite ? rawZoom : 14.0).clamp(13.0, 16.0);
    final center = cam.center;
    final centerOk = center != null &&
        center.coordinates.lat.isFinite &&
        center.coordinates.lng.isFinite;
    final clampedCam = mapbox.CameraOptions(
      center: centerOk
          ? center
          : mapbox.Point(
              coordinates: mapbox.Position(
                (minLng + maxLng) / 2,
                (minLat + maxLat) / 2,
              ),
            ),
      zoom: zoom,
      bearing: cam.bearing,
      pitch: cam.pitch,
      padding: cam.padding,
      anchor: cam.anchor,
    );

    await _safeFlyTo(clampedCam, durationMs, 'fitArrivedBounds');
  }

  /// Centra la cámara en el conductor con zoom cercano
  Future<void> centerOnDriver({
    required LatLng driverPos,
    required double topPadding,
    required double bottomPadding,
    double zoom = 16.4,
    int durationMs = 1100,
  }) async {
    if (_map == null) return;
    // driverPos is the interpolated car position, not a raw fix: an
    // interpolation over an unseeded endpoint yields NaN, and NaN is
    // absorbing, so it never recovers on its own.
    if (!_isFinitePos(driverPos)) {
      debugPrint('[TrackingMapCamera] centerOnDriver skipped — non-finite driver pos');
      return;
    }

    final point = mapbox.Point(
      coordinates: mapbox.Position(driverPos.longitude, driverPos.latitude),
    );

    mapbox.CameraOptions? cam;
    try {
      cam = await _map!.cameraForCoordinatesPadding(
        [point],
        mapbox.CameraOptions(zoom: zoom, bearing: 0, pitch: 0),
        mapbox.MbxEdgeInsets(
          top: topPadding,
          bottom: bottomPadding,
          left: 28,
          right: 28,
        ),
        null, null,
      );
    } catch (e) {
      debugPrint('[TrackingMapCamera] centerOnDriver fit failed: $e');
    }
    // The fallback used to live in a catch around the flyTo as well, so a
    // camera the platform returned non-finite was flown once as-is and, when
    // that blew up, flown again — the raw point is only a rescue for a fit
    // that did not produce usable numbers, never a retry of the same move.
    await _safeFlyTo(
      (cam != null && _cameraIsFinite(cam))
          ? cam
          : mapbox.CameraOptions(
              center: point, zoom: zoom, bearing: 0, pitch: 0),
      durationMs,
      'centerOnDriver',
    );
  }

  /// Vuela hacia el conductor al inicio del viaje (zoom 16.5)
  Future<void> flyToDriverStart({
    required LatLng driverPos,
    required double topPadding,
    required double bottomPadding,
    int durationMs = 1500,
  }) async {
    if (_map == null) return;
    // Fired at Start Ride from whatever position the caller holds at that
    // instant, which went into Position() with nothing looking at it.
    if (!_isFinitePos(driverPos)) {
      debugPrint('[TrackingMapCamera] flyToDriverStart skipped — non-finite driver pos');
      return;
    }

    await _safeFlyTo(
      mapbox.CameraOptions(
        center: mapbox.Point(
          coordinates: mapbox.Position(driverPos.longitude, driverPos.latitude),
        ),
        zoom: 16.5,
        bearing: 0,
        pitch: 0,
        padding: mapbox.MbxEdgeInsets(
          top: topPadding,
          bottom: bottomPadding,
          left: 40,
          right: 40,
        ),
      ),
      durationMs,
      'flyToDriverStart',
    );
  }

  /// Centra la cámara en una posición genérica
  Future<void> centerOn(LatLng pos, {double zoom = 15.0, int durationMs = 600}) async {
    if (_map == null) return;
    // Generic entry point: it takes any position a caller happens to hold,
    // so it is the one with the least idea of where its input came from.
    if (!_isFinitePos(pos)) {
      debugPrint('[TrackingMapCamera] centerOn skipped — non-finite position');
      return;
    }
    await _safeFlyTo(
      mapbox.CameraOptions(
        center: mapbox.Point(coordinates: mapbox.Position(pos.longitude, pos.latitude)),
        zoom: zoom,
      ),
      durationMs,
      'centerOn',
    );
  }

  /// Throttle para evitar llamadas excesivas a fitBounds
  bool shouldThrottleBoundsFit({int minIntervalMs = 1500}) {
    final now = DateTime.now();
    if (now.difference(_lastBoundsFit).inMilliseconds < minIntervalMs) return true;
    _lastBoundsFit = now;
    return false;
  }

  /// Verifica si hay una animación de cámara en curso
  bool get isAnimating => _cameraAnimating;

  // ═══════════════════════════════════════════════════════════════════
  //  NAVIGATION CHASE CAMERA — estilo Uber/Waze
  // ═══════════════════════════════════════════════════════════════════
  bool _navChaseActive = false;
  double _navBearing = 0;
  double _navPitch = 0;
  double _navZoom = 17.0;
  DateTime? _lastNavFrameAt;

  /// Smoothed screen-y where the car is pinned. Null until the first chase
  /// frame (intro or steady state) seeds it. Smoothed with the same
  /// low-pass as zoom/pitch: the raw target jumps whenever the cards
  /// change height (phase flip, ETA banner), and handing setCamera a new
  /// anchor in one frame slides the car across the screen in one frame.
  double? _navAnchorY;

  /// Tilt of the chase view. This is what "the camera sits behind the car"
  /// means: the map leans away from the viewer so the road the car is about
  /// to drive is the part of the screen you are looking at.
  ///
  /// It was dropped to 35° in the same pass that widened the zoom, and
  /// between the two the view stopped reading as a chase at all. The 50°
  /// that replaced it read as fully laid-back 3D; 20° keeps just enough
  /// lean for depth while staying close to the top-down "car low, route
  /// ahead" framing riders asked for.
  static const double _kChasePitch = 20.0;

  /// True while a camera write is crossing the platform channel. Same
  /// latest-wins discipline as the car marker: frames produced during a
  /// write are dropped, never queued, so the camera can never lag behind
  /// the animation it is chasing.
  bool _frameInFlight = false;

  /// Last chase pose actually pushed to native, for the coalescing gate
  /// (2026-10-23, owner ask "mucho más smooth"): nearly-identical frames are
  /// skipped so the native map stops re-rendering the same view while the
  /// overlay keeps its 60 fps.
  LatLng? _lastWrittenCenter;
  double? _lastWrittenBearing;
  double? _lastWrittenZoom;
  DateTime? _lastWrittenAt;

  // ── Continuous route framing (approach AND trip) ──
  // Null until the first frame seeds it, so the view opens already correct
  // instead of gliding in from a default zoom. The target (the bounding box
  // of the car, the pin it is driving to, and the road between them) is
  // recomputed a few times a second; the camera glides toward it every
  // frame, which is what makes the zoom tighten smoothly as the gap closes.
  double? _followZoom;
  LatLng? _followCenter;
  DateTime? _lastFollowFrameAt;
  LatLng? _followTargetCenter;
  double _followTargetZoom = 15.0;
  DateTime? _lastFollowTargetAt;

  /// While a re-entry flyTo is still landing. Per-frame writes during it
  /// would fight the animation and land the camera short.
  DateTime? _followSettleUntil;

  /// When the follow framer last had somewhere to go (seeding, landing a
  /// flyTo, gliding, a write pending). See [followFrameBusy].
  DateTime? _followBusyAt;

  /// True while [updateFollowFrame] is still moving the camera, or was a
  /// moment ago. The rider screen keeps its frame ticker awake on this: a
  /// glide is only as smooth as the frames it is given.
  bool get followFrameBusy {
    final at = _followBusyAt;
    return at != null &&
        DateTime.now().difference(at).inMilliseconds < 500;
  }

  /// Last follow frame actually pushed to native — see
  /// [followFrameChanged]. Null = nothing known to be on the map, write.
  LatLng? _followWrittenCenter;
  double? _followWrittenZoom;
  double _followWrittenPadSum = double.nan;
  DateTime? _followWrittenAt;

  bool get isNavChaseActive => _navChaseActive;

  // ── Live chase frame, for anyone drawing on top of the map ──
  //
  // The car is held at a fixed point of the screen while the chase runs, so
  // it can be painted by Flutter instead of shipped to Mapbox as an
  // annotation — the same move that took the driver's arrow off the
  // platform channel. Whoever paints it needs the frame this camera is
  // currently showing: where the anchor is, how far the map is tilted, and
  // how far it is turned, so the drawing lies on the road the way the
  // annotation did rather than standing on the glass.
  double get navPitch => _navPitch;
  double get navBearing => _navBearing;

  /// Where the car sits on screen right now, or null if the chase is not
  /// driving the camera and the answer would be a guess.
  Offset? chaseAnchor(Size screenSize, double topPadding, double bottomPadding) {
    if (!_navChaseActive || _introActive) return null;
    return Offset(
      screenSize.width / 2,
      chaseAnchorY(screenSize.height, topPadding, bottomPadding),
    );
  }

  /// True once [updateFollowFrame] owns the camera. Callers use this to
  /// stand down their one-shot bounds fits, exactly as they already do for
  /// the navigation chase — a flyTo landing on top of a per-frame
  /// setCamera is a visible fight.
  bool get isFollowFramingActive => _followZoom != null;

  /// Hands the frame back after the rider had the camera (pan, pinch, or the
  /// recenter button). The smoothed values are dropped so the next frame
  /// re-seeds from the live fit and glides in with one flyTo — resuming from
  /// the stale internal position would snap the map out from under them.
  void resetFollowFraming() {
    _followZoom = null;
    _followCenter = null;
    _followTargetCenter = null;
    _lastFollowTargetAt = null;
    _followSettleUntil = null;
    _followWrittenCenter = null;
    _followWrittenZoom = null;
    _followWrittenAt = null;
  }

  // ── Chase intro: the camera swings in behind the car ──
  //
  // The chase used to take the camera over on its very first frame:
  // pitch and bearing were whatever this class last held (0 and 0 on a
  // fresh screen) and the centre jumped straight onto the car. Starting a
  // ride was a hard cut from a flat overview to a tilted close-up.
  //
  // The intro eases centre, zoom, pitch, bearing and anchor together,
  // from wherever the camera actually is to the chase frame, so the view
  // rotates around and settles behind the car. It replays whenever the
  // chase is handed back — after the rider pans, or on recenter.
  static const int _kChaseIntroMs = 1500;

  /// How long the intro waits for its seed before giving up on the swing.
  ///
  /// The seed is a platform-channel read, and a read that never answers used
  /// to be unrecoverable: [updateChaseFrame] returned on every frame waiting
  /// for it, so the camera stayed on whatever the previous phase had left on
  /// screen — a wide, flat, north-up overview — for the whole ride. That is
  /// one of the two ways the rider's view "goes back to the map of the
  /// route". A missed swing is a cosmetic loss; a camera that never chases
  /// is the bug being reported.
  static const int _kIntroSeedTimeoutMs = 700;
  bool _introActive = false;
  bool _introSeeding = false;
  DateTime? _introStartedAt;
  DateTime? _introSeedStartedAt;

  /// Bumped on every [_beginChaseIntro] so a seed from an abandoned intro
  /// (rider panned, chase restarted) cannot land on top of the live one and
  /// hand it a start point from ten seconds ago.
  int _introGen = 0;
  LatLng? _introFromCenter;
  double _introFromZoom = 16.0;
  double _introFromPitch = 0.0;
  double _introFromBearing = 0.0;

  void startNavigationChase({bool replayIntro = true}) {
    _navChaseActive = true;
    _lastNavFrameAt = null;
    // Leaving the framed phases — re-seed if we ever come back to them.
    resetFollowFraming();
    // The swing is for entries, not resumes: every auto-resume after a pan
    // used to replay the whole intro, and from the rider's seat that reads
    // as the camera "changing shot" out of nowhere. A resume just keeps
    // easing from the state the chase already holds.
    if (replayIntro) {
      _beginChaseIntro();
    }
  }

  /// Read the live camera so the intro starts from the real view rather
  /// than from this class's stale internal values.
  void _beginChaseIntro() {
    if (_map == null) return;
    final gen = ++_introGen;
    _introActive = true;
    _introSeeding = true;
    _introStartedAt = null; // stamped on the first frame after seeding, so
    _introFromCenter = null; // the async read is not counted as animation
    _introSeedStartedAt = DateTime.now();
    _map!.getCameraState().then((state) {
      if (gen != _introGen) return; // a newer intro owns the camera now
      final c = state.center.coordinates;
      final from = LatLng(c.lat.toDouble(), c.lng.toDouble());
      // The seed is whatever the platform says the camera is, and on a map
      // whose style has not finished loading that has come back non-finite.
      // Every intro frame interpolates from it, so accepting it once meant
      // NaN in the centre, zoom, pitch and bearing of the whole swing.
      // Treated exactly like a failed read: skip the swing, chase directly.
      if (!_isFinitePos(from) ||
          !state.zoom.isFinite ||
          !state.pitch.isFinite ||
          !state.bearing.isFinite) {
        debugPrint('[TrackingMapCamera] chase intro seed non-finite — chasing directly');
        _introSeeding = false;
        _introActive = false;
        return;
      }
      _introFromZoom = state.zoom;
      _introFromPitch = state.pitch;
      _introFromBearing = state.bearing;
      _introFromCenter = from;
      _introSeeding = false;
    }).catchError((Object e) {
      if (gen != _introGen) return;
      // Could not read the live camera. Drop the intro and let the chase
      // take over directly: a hard cut is worse than a swing, but a
      // camera stalled mid-ride waiting on a seed is worse than both.
      debugPrint('[TrackingMapCamera] chase intro seed failed: $e');
      _introSeeding = false;
      _introActive = false;
    });
  }

  /// The seed is still missing and has run out of time. Only ever true
  /// before the intro has started moving — a swing already under way is
  /// never cut short by this.
  bool get _introSeedTimedOut {
    if (!_introSeeding && _introFromCenter != null) return false;
    final started = _introSeedStartedAt;
    if (started == null) return false;
    return DateTime.now().difference(started).inMilliseconds >
        _kIntroSeedTimeoutMs;
  }

  static double _easeInOut(double t) => t < 0.5
      ? 4 * t * t * t
      : 1 - math.pow(-2 * t + 2, 3).toDouble() / 2;

  /// Frame the driver on their way to the pickup.
  ///
  /// Keeps the car and the pickup pin both in view while continuously
  /// tightening as the gap closes: wide while they are minutes away, close
  /// enough to see which street they are turning onto once they are near.
  ///
  /// Deliberately NOT a periodic re-fit. That existed before and was
  /// removed for jumping the camera every few seconds. This moves a
  /// fraction of the way toward the target zoom on every frame, so the
  /// tightening is continuous and never reads as a jump.
  /// Keeps [points] — the car, the pin it is driving to, and the road
  /// between them — inside the visible box, tightening continuously as the
  /// gap closes. Used for both halves of the ride: driver → pickup while the
  /// rider waits, driver → dropoff once they are aboard.
  ///
  /// This used to frame the car and the pin as a two-point span, which is
  /// only the same thing when the road between them is a straight line. On
  /// every real route the road bulges outside that box and the rider saw a
  /// yellow line leaving the screen; and once the two points converged the
  /// span hit its floor and the zoom raced to maximum, which is the "stuck
  /// zoomed on the pickup" report. Framing the actual polyline fixes both.
  void updateFollowFrame({
    required List<LatLng> points,
    required Size screenSize,
    required double topPadding,
    required double bottomPadding,
    double leftPadding = 32,
    double rightPadding = 32,
    double minZoom = 5.0,
    double maxZoom = 16.5,
  }) {
    if (_map == null || points.isEmpty) return;
    // Busy until proven settled (the unseeded, seeding and landing returns
    // below all leave it so) — see [followFrameBusy].
    _followBusyAt = DateTime.now();
    // The box the route is framed in. Without it the route's centre went to
    // the SCREEN centre — under the tall sheet at the bottom — while the
    // zoom was sized for the box between the top guide and the sheet.
    final framePad = mapbox.MbxEdgeInsets(
      top: topPadding,
      left: leftPadding,
      bottom: bottomPadding,
      right: rightPadding,
    );

    final now = DateTime.now();
    final dtSec = _lastFollowFrameAt == null
        ? 0.0
        : now.difference(_lastFollowFrameAt!).inMilliseconds / 1000.0;
    _lastFollowFrameAt = now;
    double tf(double base) =>
        1.0 - math.pow(1.0 - base, (dtSec.clamp(0.0, 0.1) * 60)).toDouble();

    // The fit is recomputed a few times a second — walking a 500-vertex
    // route 60 times a second buys nothing the eye can see — while the
    // glide below runs every frame.
    if (_followTargetCenter == null ||
        _lastFollowTargetAt == null ||
        now.difference(_lastFollowTargetAt!).inMilliseconds >= 350) {
      _lastFollowTargetAt = now;
      // The corners used to be seeded from points.first and only the fold
      // skipped unseeded points, so an unseeded or NaN first element stayed
      // in the box — and a NaN loses every comparison, so nothing later
      // could push it out either. From there it latched: the target feeds
      // the glide, the glide feeds _followCenter, and every flyTo/setCamera
      // afterwards carried NaN to native, where it aborts the process
      // instead of throwing. Filter first, seed from what is left.
      final usable = points
          .where((p) => !(p.latitude == 0 && p.longitude == 0))
          .where(_isFinitePos)
          .toList(growable: false);
      if (usable.isEmpty) return;
      double minLat = usable.first.latitude, maxLat = minLat;
      double minLng = usable.first.longitude, maxLng = minLng;
      for (final p in usable) {
        minLat = math.min(minLat, p.latitude);
        maxLat = math.max(maxLat, p.latitude);
        minLng = math.min(minLng, p.longitude);
        maxLng = math.max(maxLng, p.longitude);
      }
      _followTargetCenter = LatLng((minLat + maxLat) / 2, (minLng + maxLng) / 2);
      // zoomToFitSpan reads the two corners as a bounding box, which is
      // exactly what these are.
      _followTargetZoom = zoomToFitSpan(
        LatLng(minLat, minLng),
        LatLng(maxLat, maxLng),
        screenSize,
        topPadding,
        bottomPadding,
        leftPadding: leftPadding,
        rightPadding: rightPadding,
        minZoom: minZoom,
        maxZoom: maxZoom,
      );
    }

    final target = _followTargetCenter!;

    // First frame of a phase, or the rider just handed the camera back:
    // glide there once with flyTo. A per-frame setCamera from an internal
    // position the rider has since dragged away from would snap.
    if (_followZoom == null || _followCenter == null) {
      try {
        _map!
            .flyTo(
              mapbox.CameraOptions(
                center: mapbox.Point(
                  coordinates:
                      mapbox.Position(target.longitude, target.latitude),
                ),
                zoom: _followTargetZoom,
                bearing: 0,
                pitch: 0,
                padding: framePad,
              ),
              mapbox.MapAnimationOptions(duration: 850),
            )
            .catchError((Object e) {
          debugPrint('[TrackingMapCamera] follow flyTo failed: $e');
          // Un-seed so the next frame retries the flyTo: leaving
          // _followZoom/_followCenter marked after a failed flyTo makes the
          // framer believe the seed glide already happened, and the camera
          // never goes to the frame.
          _followZoom = null;
          _followCenter = null;
          _followSettleUntil = null;
        });
        // Seeded only once the flyTo went out without throwing — see the
        // catchError above for the failure path.
        _followZoom = _followTargetZoom;
        _followCenter = target;
        _followSettleUntil = now.add(const Duration(milliseconds: 900));
        // The flyTo owns the camera now: the first frame after it writes.
        _followWrittenCenter = null;
        _followWrittenZoom = null;
        _followWrittenAt = null;
      } catch (e) {
        debugPrint('[TrackingMapCamera] follow flyTo error: $e');
      }
      return;
    }
    if (_followSettleUntil != null && now.isBefore(_followSettleUntil!)) return;
    _followSettleUntil = null;

    final k = tf(0.06);
    _followZoom = _followZoom! + (_followTargetZoom - _followZoom!) * k;
    _followCenter = LatLng(
      _followCenter!.latitude + (target.latitude - _followCenter!.latitude) * k,
      _followCenter!.longitude +
          (target.longitude - _followCenter!.longitude) * k,
    );

    if (_frameInFlight) return;
    // A driver who is not moving (a light, traffic, the pickup) leaves the
    // target where it was, and the glide lands on it: from then on every
    // frame was the same camera, sent to native sixty times a second. Only
    // a frame that moves the picture goes out — while the car drives every
    // frame does, as before — plus one a second so a camera somebody else
    // moved is still brought back.
    final padSum = topPadding + bottomPadding * 3 + leftPadding * 7 +
        rightPadding * 13;
    final sinceMs = _followWrittenAt == null
        ? kFollowFrameKeepAliveMs
        : now.difference(_followWrittenAt!).inMilliseconds;
    final pictureChanged = padSum != _followWrittenPadSum ||
        followFrameChanged(
          center: _followCenter!,
          zoom: _followZoom!,
          lastCenter: _followWrittenCenter,
          lastZoom: _followWrittenZoom,
        );
    // Nothing to send and the glide has arrived: the framer is at rest.
    if (!pictureChanged &&
        !followFrameChanged(
          center: _followCenter!,
          zoom: _followZoom!,
          lastCenter: target,
          lastZoom: _followTargetZoom,
        )) {
      _followBusyAt = null;
    }
    if (sinceMs < kFollowFrameKeepAliveMs && !pictureChanged) return;
    _followWrittenCenter = _followCenter;
    _followWrittenZoom = _followZoom;
    _followWrittenPadSum = padSum;
    _followWrittenAt = now;
    _frameInFlight = true;
    try {
      _map!
          .setCamera(
        mapbox.CameraOptions(
          center: mapbox.Point(
            coordinates: mapbox.Position(
              _followCenter!.longitude,
              _followCenter!.latitude,
            ),
          ),
          zoom: _followZoom,
          // Flat and north-up: the rider is reading a route, not driving it.
          bearing: 0,
          pitch: 0,
          padding: framePad,
        ),
      )
          .then((_) {
        _frameInFlight = false;
      }).catchError((e) {
        debugPrint('[TrackingMapCamera] follow setCamera failed: $e');
        _frameInFlight = false;
        // Not on the map: the next frame sends it again.
        _followWrittenAt = null;
      });
    } catch (e) {
      debugPrint('[TrackingMapCamera] follow setCamera error: $e');
      _frameInFlight = false;
      _followWrittenAt = null;
    }
  }

  void stopNavigationChase() {
    _navChaseActive = false;
    // Abandon any intro in flight. The rider has the camera now, and a
    // half-finished swing must never resume from a stale start point.
    _introActive = false;
    _introSeeding = false;
  }

  /// Update the chase camera frame. Call from a ~20-30 fps ticker.
  ///
  /// [driverPos]   Smoothed car position (e.g. _animPos).
  /// [bearing]     Smoothed car bearing (e.g. _animBearing).
  /// [speedMps]    Driver speed in m/s for adaptive zoom.
  /// [screenSize]  Full screen size.
  /// [topPadding] / [bottomPadding]  Visible map insets (cards + safe area).
  /// [use3DPitch]  When true, tilt to [_kChasePitch]; false = 2D north-up.
  /// [routeBearing]  Bearing of the route under the car right now
  ///   (e.g. `_posAtDistUltraSmooth(traveledM).$2`). Used as the heading
  ///   source while the car is effectively stopped: a parked car reports no
  ///   meaningful GPS heading, and at trip start the inherited one is
  ///   whatever the previous phase left (north after arrived) — which swung
  ///   the intro in sideways. The route always knows which way the car is
  ///   about to drive.
  void updateChaseFrame({
    required LatLng driverPos,
    required double bearing,
    required double speedMps,
    required Size screenSize,
    required double topPadding,
    required double bottomPadding,
    bool use3DPitch = true,
    double? routeBearing,
  }) {
    if (_map == null) return;
    // Unseeded, and — new — non-finite. A NaN car position does not just
    // skip a frame: it is low-passed into _navZoom/_navBearing and into the
    // intro's interpolation, where NaN is absorbing, so one bad tick left
    // every later setCamera carrying NaN across the channel.
    if (driverPos.latitude == 0 && driverPos.longitude == 0) return;
    if (!_isFinitePos(driverPos)) return;

    final now = DateTime.now();
    final dtSec = _lastNavFrameAt == null
        ? 0.0
        : now.difference(_lastNavFrameAt!).inMilliseconds / 1000.0;
    _lastNavFrameAt = now;

    // Time-based interpolation factor; works at any refresh rate.
    double tf(double base) =>
        1.0 - math.pow(1.0 - base, (dtSec.clamp(0.0, 0.1) * 60)).toDouble();

    final targetZoom = chaseZoomForSpeed(speedMps);

    // ── Intro: swing in and settle behind the car ──
    //
    // Absolute interpolation from the seeded start values, not the per-frame
    // low-pass the steady state uses: the low-pass approaches its target
    // asymptotically, which is right for chasing a moving car but would
    // leave the opening move drifting in for several seconds with no
    // defined end. The intro has a duration and an easing curve.
    if (_introActive && _introSeedTimedOut) {
      debugPrint('[TrackingMapCamera] intro seed timed out — chasing directly');
      _introActive = false;
      _introSeeding = false;
    }
    if (_introActive) {
      if (_introSeeding || _introFromCenter == null) return; // seed in flight
      _introStartedAt ??= now;
      final t = (now.difference(_introStartedAt!).inMilliseconds /
              _kChaseIntroMs)
          .clamp(0.0, 1.0);
      final e = _easeInOut(t);

      // A stopped car has no meaningful heading — aim at the route's
      // bearing under the car instead of holding the starting one. Holding
      // it was the "chase from the side" bug: arrived leaves the camera
      // north-up, speed is ~0 at trip start, so the whole swing froze on
      // that north heading while the route ran somewhere else entirely.
      final introTargetBearing =
          speedMps < 1.0 ? (routeBearing ?? _introFromBearing) : bearing;
      var introDb = introTargetBearing - _introFromBearing;
      while (introDb > 180) {
        introDb -= 360;
      }
      while (introDb < -180) {
        introDb += 360;
      }

      final from = _introFromCenter!;
      _navZoom = _introFromZoom + (targetZoom - _introFromZoom) * e;
      _navPitch = _introFromPitch +
          ((use3DPitch ? _kChasePitch : 0.0) - _introFromPitch) * e;
      _navBearing = (_introFromBearing + introDb * e) % 360;

      // The anchor eases too. A bounds-fit camera sits on the viewport
      // centre; the chase hangs the car low on the screen. Snapping that in
      // one frame slides the car across the screen right as the swing lands.
      final anchorYFrom = screenSize.height / 2;
      final anchorYTo = _chaseAnchorY(screenSize.height, topPadding, bottomPadding);
      // Keep the steady-state low-pass in sync with the swing so the frame
      // after t = 1.0 continues from exactly where the intro landed.
      _navAnchorY = anchorYFrom + (anchorYTo - anchorYFrom) * e;

      _writeChaseFrame(
        center: LatLng(
          from.latitude + (driverPos.latitude - from.latitude) * e,
          from.longitude + (driverPos.longitude - from.longitude) * e,
        ),
        anchorX: screenSize.width / 2,
        anchorY: _navAnchorY!,
      );

      if (t >= 1.0) _introActive = false;
      return;
    }

    // Bearing: freeze when nearly stopped so the map doesn't spin in
    // traffic — but freeze on the route's heading, not on whatever bearing
    // the car last reported. Until the GPS shows real speed its heading is
    // untrustworthy (the first fix after Start can point 90°+ off the road),
    // while the route under the car always points where it is about to go.
    var targetBearing = bearing;
    if (speedMps < 1.0) {
      targetBearing = routeBearing ?? _navBearing;
    }

    // Smooth bearing via shortest arc.
    var db = targetBearing - _navBearing;
    while (db > 180) {
      db -= 360;
    }
    while (db < -180) {
      db += 360;
    }
    _navBearing = (_navBearing + db * tf(0.25)) % 360;

    // Smooth pitch: animate into the chase tilt once the chase starts.
    final targetPitch = use3DPitch ? _kChasePitch : 0.0;
    _navPitch = _navPitch + (targetPitch - _navPitch) * tf(0.12);

    // Smooth zoom.
    _navZoom = _navZoom + (targetZoom - _navZoom) * tf(0.08);

    // Hang the car low on the screen: the camera is behind it and the road
    // it is driving into takes the rest of the view.
    final anchorX = screenSize.width / 2;
    // Same low-pass as zoom/pitch. The raw target steps whenever the cards
    // resize (onTrip → nearDestination flips the bottom card's height), and
    // an unfiltered step here is a one-frame slide of the whole map.
    final targetAnchorY = _chaseAnchorY(screenSize.height, topPadding, bottomPadding);
    final prevAnchorY = _navAnchorY;
    final anchorY = prevAnchorY == null
        ? targetAnchorY
        : prevAnchorY + (targetAnchorY - prevAnchorY) * tf(0.12);
    _navAnchorY = anchorY;

    _writeChaseFrame(
      center: driverPos,
      anchorX: anchorX,
      anchorY: anchorY,
    );
  }

  double _chaseAnchorY(
    double screenH,
    double topPadding,
    double bottomPadding,
  ) =>
      chaseAnchorY(screenH, topPadding, bottomPadding);

  /// Push one chase frame to the map.
  ///
  /// Instant setCamera, NOT an animated easeTo. Every value handed in is
  /// already smoothed — by tf() against real dt in the steady state, by the
  /// easing curve during the intro — so the smoothing lives in our own
  /// state. Layering a 150 ms easeTo on top, restarted before it ever
  /// finished on every single frame, smoothed an already-smooth signal and
  /// left the camera rubber-banding behind the car it was chasing. Feeding
  /// pre-smoothed values straight in is what makes the map glide with the
  /// marker instead of after it.
  void _writeChaseFrame({
    required LatLng center,
    required double anchorX,
    required double anchorY,
  }) {
    if (_map == null) return;
    if (_frameInFlight) return;
    final frame = mapbox.CameraOptions(
      center: mapbox.Point(
        coordinates: mapbox.Position(center.longitude, center.latitude),
      ),
      zoom: _navZoom,
      bearing: _navBearing,
      pitch: _navPitch,
      anchor: mapbox.ScreenCoordinate(x: anchorX, y: anchorY),
    );
    // Last gate before the channel. Everything upstream is now filtered, but
    // this frame is assembled from four separately smoothed values plus an
    // anchor derived from screen metrics, and a NaN in any one of them does
    // not throw here — it raises inside native (convertDictionaryToGeometry,
    // "Invalid number value (NaN) in JSON write") and takes the app with it.
    // Dropping one chase frame is invisible; the next tick redraws.
    if (!_cameraIsFinite(frame)) {
      debugPrint('[TrackingMapCamera] chase frame skipped — non-finite camera');
      return;
    }
    // Coalescing gate (2026-10-23, owner ask): only push a native write when
    // the pose really changed (>0.3 m, >0.5°, >0.02 zoom) or 100 ms passed
    // since the last one. Nearly-identical frames are skipped — the arrow
    // overlay still runs at 60 fps, the native map does less work (less GPU,
    // less heat on long shifts).
    final last = _lastWrittenCenter;
    final now = DateTime.now();
    final dtMs = _lastWrittenAt == null
        ? 1000
        : now.difference(_lastWrittenAt!).inMilliseconds;
    if (last != null && dtMs < 100) {
      final dLatM = (center.latitude - last.latitude).abs() * 110540.0;
      final dLngM = (center.longitude - last.longitude).abs() * 111320.0;
      final dBrg = (_navBearing - (_lastWrittenBearing ?? 0)).abs();
      final dZoom = (_navZoom - (_lastWrittenZoom ?? 0)).abs();
      if (dLatM < 0.3 && dLngM < 0.3 && dBrg < 0.5 && dZoom < 0.02) {
        return;
      }
    }
    _lastWrittenCenter = center;
    _lastWrittenBearing = _navBearing;
    _lastWrittenZoom = _navZoom;
    _lastWrittenAt = now;
    _frameInFlight = true;
    try {
      _map!
          .setCamera(frame)
          .then((_) {
        _frameInFlight = false;
      }).catchError((e) {
        debugPrint('[TrackingMapCamera] setCamera failed: $e');
        _frameInFlight = false;
      });
    } catch (e) {
      debugPrint('[TrackingMapCamera] setCamera error: $e');
      _frameInFlight = false;
    }
  }
}

/// An unchanged follow frame is still re-sent this often (ms), so a camera
/// moved behind the framer's back is brought home within a second.
const int kFollowFrameKeepAliveMs = 1000;

/// Smallest move of the picture worth a camera write, in screen pixels.
const double kFollowFrameMinPx = 0.1;

/// Smallest zoom change worth a camera write (0.0005 of a zoom level moves
/// the edge of a phone screen by about a tenth of a pixel).
const double kFollowFrameMinZoom = 0.0005;

/// Whether the follow frame ([center], [zoom]) shows a picture different
/// from the last one written ([lastCenter], [lastZoom]; null = nothing
/// written yet). Measured in screen pixels at the frame's own zoom, so it
/// holds for a driver 30 km away as well as one around the corner.
bool followFrameChanged({
  required LatLng center,
  required double zoom,
  required LatLng? lastCenter,
  required double? lastZoom,
}) {
  if (lastCenter == null || lastZoom == null) return true;
  if ((zoom - lastZoom).abs() >= kFollowFrameMinZoom) return true;
  final cosLat = math.cos(center.latitude * math.pi / 180).abs();
  // Mapbox counts zoom in 512-px tiles: 78271.5 m per pixel at zoom 0.
  final metersPerPx = 78271.5 * cosLat / math.pow(2, zoom);
  if (!(metersPerPx > 0)) return true;
  final dLatPx =
      (center.latitude - lastCenter.latitude).abs() * 110540.0 / metersPerPx;
  final dLngPx = (center.longitude - lastCenter.longitude).abs() *
      111320.0 *
      cosLat /
      metersPerPx;
  return dLatPx >= kFollowFrameMinPx || dLngPx >= kFollowFrameMinPx;
}

/// Zoom the chase camera holds at a given driver speed.
///
/// Closer when stopped, a little wider as the car goes faster — but the
/// whole table stays inside one zoom level of 17, because the subject of
/// this shot is the car, not the trip.
///
/// Top-level and tested for the same reason [zoomToFitSpan] is: this table
/// was once "made more legible" down to 16.0/15.4/14.8/14.0, and at 14.x
/// the car is a speck on a district-wide map — visually identical to the
/// route overview the rider gets in other phases, and reported three times
/// as the camera refusing to follow the car. The test is what stops that
/// happening a fourth time.
double chaseZoomForSpeed(double speedMps) => speedMps < 2.0
    ? 17.2
    : speedMps < 8.0
        ? 16.9
        : speedMps < 18.0
            ? 16.5
            : 16.1;

/// Where the car is held on screen during the chase, as a fraction of the
/// FULL screen height.
///
/// It used to be 62% of the box *between* the cards, and with a driver card
/// as tall as this one that box is centred on the screen — so the car ended
/// up pinned at the middle with a wide empty strip above it, which is the
/// framing of an overview, not of a chase. Measured against the whole
/// screen the car sits low and the road ahead gets the space.
const double kChaseAnchorFrac = 0.64;

/// Screen y for the car during the chase.
///
/// Clamped so it can never slide under the driver card at the bottom nor up
/// behind the status pill at the top on a short screen.
double chaseAnchorY(double screenH, double topPadding, double bottomPadding) {
  final lower = topPadding + 56.0;
  final upper = screenH - bottomPadding - 24.0;
  if (upper <= lower) return screenH * 0.6; // cards taller than the screen
  return (screenH * kChaseAnchorFrac).clamp(lower, upper);
}

/// Zoom level that fits the span between two points inside the visible map
/// area (the screen minus the cards at the top and bottom).
///
/// Top-level and public so it can be unit-tested: it is pure arithmetic
/// derived from Mapbox's own metres-per-pixel relation for its 512-px tiles
/// (`78271.51696 * cos(lat) / 2^zoom` metres per logical pixel), and a sign
/// or unit slip in here would silently frame the whole approach wrong. It
/// used 156543 — the 256-px tile figure — which framed everything one zoom
/// level too close: the route came out twice the size of its box and ran
/// off both edges.
double zoomToFitSpan(
  LatLng a,
  LatLng b,
  Size screen,
  double topPadding,
  double bottomPadding, {
  double leftPadding = 32,
  double rightPadding = 32,
  double minZoom = 11.0,
  double maxZoom = 17.0,
}) {
  final midLat = (a.latitude + b.latitude) / 2;
  final cosLat = math.cos(midLat * math.pi / 180).abs().clamp(0.01, 1.0);

  // 32 px breathing room on each side; never let the usable box hit zero
  // (a card taller than the screen would otherwise divide by ~0).
  final visibleW = math.max(screen.width - leftPadding - rightPadding, 80.0);
  final visibleH = math.max(screen.height - topPadding - bottomPadding, 80.0);

  // Floor the span so the zoom stops tightening once the two points sit on
  // top of each other — without it the camera races to maximum zoom at the
  // exact moment the driver pulls up.
  final spanX =
      math.max((b.longitude - a.longitude).abs() * 111320.0 * cosLat, 80.0);
  final spanY = math.max((b.latitude - a.latitude).abs() * 111320.0, 80.0);

  double zoomFor(double spanM, double px) =>
      math.log(78271.51696 * cosLat * px / spanM) / math.ln2;

  final z = math.min(zoomFor(spanX, visibleW), zoomFor(spanY, visibleH));
  if (z.isNaN || z.isInfinite) return 15.0;
  return z.clamp(minZoom, maxZoom);
}
