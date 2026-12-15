import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../utils/smooth_motion.dart';

/// Animated own-location marker for Mapbox map screens.
///
/// Position smoothing is delegated to the canonical [SmoothMotion]
/// (constant-velocity + gentle correction + shortest-arc bearing).
/// The marker is driven by a real vsync [Ticker].
///
/// Two looks, one motion engine:
///
///  * default — the gold dot with a white ring. What a rider sees for
///    themselves: they are somewhere, they are not steering.
///  * [heading] — the navigation badge: black disc, gold ring, white arrow.
///    For the driver screens, where the direction the car is pointing is
///    half of what the marker has to say.
///
/// The arrow is rasterised once pointing north and turned by the map, never
/// redrawn per heading: callers set `iconRotate` on the annotation from
/// [bearing]. Re-encoding a PNG on every GPS fix is not a rotation.
class GoldLocationDot {
  GoldLocationDot({this.heading = false});

  /// Draw the direction arrow instead of the plain dot. Driver screens only.
  final bool heading;

  static const Color _gold = Color(0xFFE8C547);
  static const double _canvasSize = 160.0;

  /// Exposed so [GoldLocationDotOverlay] scales into the same coordinate
  /// space the bitmap is drawn in.
  static const double canvasSize = _canvasSize;

  // ── Driver marker size ────────────────────────────────────────────────
  //
  // The arrow is drawn two different ways — a Flutter overlay while the
  // marker is smooth, a Mapbox annotation while it is not — and the driver
  // crosses between them by dragging the map. If the two disagree on size
  // the arrow visibly grows or shrinks at that moment, which reads as a
  // glitch. So both come from one number here.
  //
  // [driverScale] is the only knob: raise it and both techniques follow.

  /// The size the overlay was matched to the annotation at, before scaling.
  static const double _driverBaseSize = 44.0;

  /// How much larger than that baseline the driver's arrow is drawn.
  ///
  /// Remember what this scales: the 44 is the marker's *box*, and the arrow
  /// itself fills a quarter of it — the rest is the room the halo needs to
  /// fade out in. So 1.45 drew a 64 px box with a 16 px arrow in it, which
  /// on a full-screen map the driver glances at while moving was too small
  /// to find. At 3.5 the arrow is ~39 px and the box 154 (user specs:
  /// "un poquitico mas grande" ×2 — 2.90 was small mid-drive, 3.25 still
  /// read short on the navigation map).
  static const double driverScale = 3.5;

  /// Width of the Flutter overlay, in logical pixels.
  static const double driverOverlaySize = _driverBaseSize * driverScale;

  /// `iconSize` for the Mapbox annotation, so it lands at the same size.
  static const double driverIconSize = driverScale;

  /// Mapbox iconSize that matches [driverOverlaySize] at this device density.
  static double driverAnnotationIconSize({
    required double devicePixelRatio,
    required bool highRes,
    double scale = 1.0,
  }) {
    final ratio = devicePixelRatio.isFinite && devicePixelRatio > 0
        ? devicePixelRatio
        : 1.0;
    final bitmapPixels = _canvasSize * (highRes ? rasterScale : 1.0);
    return scale * ratio * _driverBaseSize / bitmapPixels;
  }

  // ── High-resolution frame ─────────────────────────────────────────────
  //
  // The cached bitmap is 160 px. Handed to Mapbox at `iconSize` 2.9 it is
  // drawn ~464 px on screen — a ~2.9× upscale, which is the "pixelated
  // arrow" reported whenever the annotation (not the vector overlay) is
  // what paints the marker, e.g. while an offer preview frames the route.
  //
  // So alongside the classic frame a second one is rasterised at
  // [rasterScale]× the pixels. A consumer that uses [currentBytesHiRes]
  // must divide its iconSize by [rasterScale] to keep the same on-screen
  // size — and gets a ~1:1 bitmap instead of an upscale. Consumers that
  // keep using [currentBytes] see no change at all.
  static const double rasterScale = 3.0;

  static final Map<bool, Uint8List> _frameHiResCache = <bool, Uint8List>{};

  // ── Offer-preview marker scale ────────────────────────────────────────
  //
  // While an offer preview is open the driver badge shrinks toward the
  // size of the pickup/dropoff beads so all three stops read at the same
  // level of detail, and grows back when the preview closes. One animated
  // factor drives both painters of the marker: the Flutter overlay reads
  // [offerMarkerScale] directly, and the Mapbox annotation has it folded
  // into its iconSize by the driver screen on every frame.
  //
  // The beads are 26 px across; the badge disc is 32 px at scale 1
  // (128 px box × 40/160 canvas), so 0.8 puts them on par.
  static const double offerMarkerScaleSmall = 0.8;

  /// Current scale factor for the driver badge. 1.0 = normal size.
  static final ValueNotifier<double> offerMarkerScale =
      ValueNotifier<double>(1.0);

  static Ticker? _offerScaleTicker;
  static double _offerScaleTarget = 1.0;

  /// Glide [offerMarkerScale] to [target] with an easeInOut curve.
  ///
  /// Idempotent: repeating the call with the target already running (or
  /// reached) is a no-op, so callers can re-assert it from cheap places
  /// like a per-frame tick. [onFrame] fires after every value write — the
  /// driver screen uses it to push the new scale into the Mapbox
  /// annotation, which does not listen to the notifier itself.
  static void animateOfferMarkerScale(
    TickerProvider vsync,
    double target, {
    int durationMs = 450,
    VoidCallback? onFrame,
  }) {
    // An immediate set (durationMs 0) always applies — it is how a screen
    // forces the value when the animating ticker was muted mid-way
    // (review 2026-10-30: the nav reset returned early and stayed small).
    if (target == _offerScaleTarget && durationMs > 0) return;
    _offerScaleTarget = target;
    _offerScaleTicker?.stop();
    _offerScaleTicker?.dispose();
    _offerScaleTicker = null;
    final from = offerMarkerScale.value;
    if ((from - target).abs() < 1e-3 || durationMs <= 0) {
      offerMarkerScale.value = target;
      onFrame?.call();
      return;
    }
    final stopwatch = Stopwatch()..start();
    Ticker? ticker;
    ticker = vsync.createTicker((_) {
      final p = (stopwatch.elapsedMilliseconds / durationMs).clamp(0.0, 1.0);
      offerMarkerScale.value =
          from + (target - from) * Curves.easeInOut.transform(p);
      onFrame?.call();
      if (p >= 1.0) {
        ticker?.stop();
        ticker?.dispose();
        if (identical(_offerScaleTicker, ticker)) _offerScaleTicker = null;
      }
    });
    _offerScaleTicker = ticker;
    ticker.start();
  }

  /// Outer edge of the marker.
  static const double _dotR = 20.0;

  /// The plain dot is smaller than the badge — it has no arrow to hold.
  static const double _plainDotR = 18.0;

  final SmoothMotion _motion = SmoothMotion();

  /// The rasterised marker, cached for the life of the process.
  ///
  /// There are exactly two of these in the whole app — the plain dot and the
  /// heading badge — and both are constant images. The arrow is drawn once
  /// pointing north and *turned by the map* via `iconRotate`, so nothing
  /// about a driver moving, turning or changing screens changes a pixel.
  ///
  /// Yet every screen that showed a marker rasterised its own copy, and
  /// every one of those was a chance to fail: encoding a PNG needs the GPU,
  /// and the GPU is exactly what is unreliable while backgrounding or under
  /// memory pressure. A failure there left `_frame` null, every draw became
  /// a silent no-op, and the driver's arrow was simply absent until
  /// something retried.
  ///
  /// Keyed by [heading] because that is the only thing that varies. After
  /// the first successful raster of each look, no screen ever rasterises
  /// again — the failure this class kept recovering from can happen at most
  /// once per launch instead of once per screen.
  static final Map<bool, Uint8List> _frameCache = <bool, Uint8List>{};

  /// Bumped if the badge artwork ever changes at runtime, so a painter
  /// that already drew can tell it must draw again. The badge is painted
  /// in code now (design D, 2026-12-11), so it stays 0.
  static const int _artworkGeneration = 0;

  Uint8List? _frame;
  Uint8List? _frameHiRes;
  Ticker? _ticker;
  Duration _lastElapsed = Duration.zero;
  VoidCallback? _onTick;
  TickerProvider? _vsync;
  bool _isDisposing = false;

  // Throttle annotation redraws. Mapbox point annotations don't benefit
  // from 60 fps updates by default and the extra platform-channel traffic
  // can cause micro-stutter on mid-range devices — 33 ms ≈ 30 fps is the
  // default, but a full-screen navigation map (where the marker is the one
  // thing the driver watches continuously) may ask for frame rate.
  static const int _defaultMinTickIntervalMs = 33;

  /// Minimum ms between annotation writes for THIS dot. Lower = smoother,
  /// more channel traffic. The nav view sets 16 (~60 fps); every other
  /// screen keeps the 33 default.
  int minTickIntervalMs = _defaultMinTickIntervalMs;
  DateTime? _lastTickAt;

  /// Cap on one ticker step, seconds — the same 50 ms the driver-online
  /// controller clamps its own tick to. A long frame (jank, a resume)
  /// advances the glide by one bounded step instead of a catch-up lurch.
  static const double maxTickDtSec = 0.05;

  /// The dt (seconds, already capped) the last ticker step advanced the
  /// motion by. For [onFrame] consumers that animate something else per
  /// frame — the nav chase camera's zoom glide — so they pace themselves
  /// on the vsync delta, never on a wall clock read mid-frame.
  double lastFrameDtSec = 0.0;

  /// Interpolated position — use this to place the Mapbox annotation.
  double? get lat => _motion.lat;
  double? get lng => _motion.lng;

  /// Smoothed heading in degrees (0 = north). Feed this straight into the
  /// annotation's `iconRotate` — the bitmap is drawn pointing north.
  double get bearing => _motion.bearing;

  /// The smoother's own measured glide speed (m/s). Fallback for the speed
  /// readout when the platform fix carries no speed (iOS reports -1).
  double get speedMps => _motion.speedMps;

  bool get isReady => _frame != null;

  Uint8List? get currentBytes => _frame;

  /// The same marker rasterised at [rasterScale]× the pixels of
  /// [currentBytes]. Use it with `iconSize / rasterScale` — same on-screen
  /// size, no upscale blur. Null until the first successful raster.
  Uint8List? get currentBytesHiRes => _frameHiRes;

  /// Feed each raw GPS fix. The dot glides toward it at the measured
  /// velocity — no jumps, no stalls.
  ///
  /// [bearing] is optional because not every fix carries one: geolocator
  /// reports heading as -1 when the device cannot determine it (stationary,
  /// or no compass), and passing that through would swing the arrow to north
  /// every time the driver stops. Callers should drop invalid headings
  /// rather than forward them.
  /// [accuracyM] is the fix's own reported uncertainty, which sizes the
  /// standstill jitter hold — see SmoothMotion.setTarget.
  /// [timestampMs] is the fix's own capture time (epoch millis) — it paces
  /// the velocity estimate when the feed arrives in bursts.
  /// [speedMps] is the fix's own speed reading — a valid ~0 parks the
  /// marker against GPS wander (see SmoothMotion.setTarget).
  void setTarget(double lat, double lng,
          {double? bearing,
          double? accuracyM,
          double? timestampMs,
          double? speedMps}) =>
      _motion.setTarget(lat, lng,
          bearing: bearing,
          accuracyM: accuracyM,
          timestampMs: timestampMs,
          speedMps: speedMps);

  /// Aim the marker without moving it.
  ///
  /// The compass reports far more often than the GPS, and while the driver
  /// is parked it reports when the GPS has nothing at all to say — so where
  /// the arrow points arrives on its own channel. See HeadingService.
  void setBearing(double bearing) => _motion.setBearing(bearing);

  /// Hard-reset the rendered position (e.g. resuming from background).
  void snapTo(double lat, double lng, {double? bearing}) =>
      _motion.snapTo(lat, lng, bearing: bearing);

  /// Build the dot image once, then start the vsync ticker.
  ///
  /// [vsync] must stay alive for the lifetime of the dot (usually the
  /// hosting [State] with `TickerProviderStateMixin`). [onTick] is called
  /// whenever the position changes and the annotation needs a redraw.
  /// Fired on every frame the marker actually moved, ahead of the throttle.
  ///
  /// [onTick] is rate-limited because it writes to a Mapbox annotation and
  /// that traffic has to be paced. Repainting a Flutter widget does not —
  /// it is the cheapest thing in the frame, and it is what makes the arrow
  /// turn smoothly through a bend instead of in steps. Two callbacks
  /// because they answer to two different constraints.
  VoidCallback? _onFrame;

  Future<void> build(
    TickerProvider vsync,
    VoidCallback onTick, {
    VoidCallback? onFrame,
  }) async {
    _onFrame = onFrame;
    // Re-arm. [dispose] latches _isDisposing and nothing ever cleared it, so
    // the flag outlived the thing it was guarding: the driver screens call
    // dispose() when the app is backgrounded, and on resume this object was
    // permanently deaf. Every later raster hit `if (_isDisposing) return`
    // and dropped the frame, so a marker that had failed to rasterise before
    // the pause could never come back — the arrow was simply gone for the
    // life of the screen. Calling build() is a request to run again.
    _isDisposing = false;

    // Already rasterised once in this process — reuse it. This is the path
    // every screen after the first takes, and it cannot fail: no canvas, no
    // GPU, no await before the marker is ready.
    final cached = _frameCache[heading];
    if (cached != null) {
      _frame = cached;
      _frameHiRes = _frameHiResCache[heading];
      _startTicker(vsync, onTick);
      return;
    }

    // Render a single static frame — no sprite atlas, no 90-frame loop.
    // Rasterising can fail (GPU context lost while backgrounding, OOM on
    // low-end devices). Left unguarded it escapes as an unhandled async
    // error AND leaves _frame null forever, so the dot never draws again
    // — callers see currentBytes == null and silently give up. Each
    // resolution is attempted on its own: a failed hi-res must not take
    // the classic frame down with it, nor the other way round.
    try {
      _frame = await _rasterizeFrame(_canvasSize);
      if (_frame == null) return;
      _frameCache[heading] = _frame!;
    } catch (e) {
      debugPrint('[GoldLocationDot] frame render failed: $e');
      return; // isReady stays false; the caller may build() again later
    }
    try {
      _frameHiRes = await _rasterizeFrame(_canvasSize * rasterScale);
      if (_frameHiRes != null) _frameHiResCache[heading] = _frameHiRes!;
    } catch (e) {
      // Not fatal — consumers fall back to currentBytes.
      debugPrint('[GoldLocationDot] hi-res frame render failed: $e');
    }

    _startTicker(vsync, onTick);
  }

  /// Rasterise the marker into a PNG of [pixelSize]×[pixelSize].
  ///
  /// The drawing itself always happens in the same 160-unit space, so the
  /// two resolutions are pixel-identical apart from density. Returns null
  /// when the raster is abandoned (disposed mid-flight) or yields no data.
  Future<Uint8List?> _rasterizeFrame(double pixelSize) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(
      recorder,
      Rect.fromLTWH(0, 0, pixelSize, pixelSize),
    );
    canvas.scale(pixelSize / _canvasSize);
    const center = Offset(_canvasSize / 2, _canvasSize / 2);

    if (heading) {
      // Baked into the bitmap because Mapbox rotates the whole image and
      // there is nowhere else to put it. The overlay draws its own outside
      // the rotation — see _GoldDotOverlayPainter — so on a turning driver
      // the two differ, and the annotation is only on screen when they have
      // panned away from themselves and are looking at where they were.
      paintHeadingShadow(canvas, center);
      _paintHeadingBadge(canvas, center);
    } else {
      _paintPlainDot(canvas, center);
    }

    final img = await recorder
        .endRecording()
        .toImage(pixelSize.round(), pixelSize.round());
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    if (data == null || _isDisposing) return null;
    return data.buffer.asUint8List();
  }

  /// Drive the marker from vsync. Split out of [build] so the cached path
  /// — which does no rasterising at all — starts the ticker the same way.
  void _startTicker(TickerProvider vsync, VoidCallback onTick) {
    // _onFrame is set by build() before this runs.
    _lastElapsed = Duration.zero;
    _onTick = onTick;
    _vsync = vsync;
    _ticker?.dispose();
    try {
      _ticker = vsync.createTicker((elapsed) {
        final rawDt = _lastElapsed == Duration.zero
            ? 0.0
            : (elapsed - _lastElapsed).inMicroseconds / 1e6;
        _lastElapsed = elapsed;
        final dtSec = rawDt > maxTickDtSec ? maxTickDtSec : rawDt;
        lastFrameDtSec = dtSec;

        final posChanged = _motion.tick(dtSec);
        if (!posChanged) return;

        // Unthrottled: the overlay repaints with the frame.
        _onFrame?.call();

        final now = DateTime.now();
        if (_lastTickAt != null &&
            now.difference(_lastTickAt!).inMilliseconds < minTickIntervalMs) {
          return;
        }
        _lastTickAt = now;
        onTick();
      })
        ..start();
    } catch (_) {
      // TickerProvider was disposed while we were awaiting the image.
      // Leave the dot ready for the next build call.
      _ticker = null;
      _onTick = null;
      _vsync = null;
    }
  }

  /// The classic marker: gold core, white ring, soft white halo.
  static void paintPlainDot(Canvas canvas, Offset center) =>
      _paintPlainDot(canvas, center);

  static void paintHeadingBadge(Canvas canvas, Offset center) =>
      _paintHeadingBadge(canvas, center);

  /// The ground shadow that lifts the badge off the map.
  ///
  /// Separate from the badge on purpose. The badge is rotated — by Mapbox
  /// through `iconRotate`, by the overlay through `canvas.rotate` — and a
  /// shadow that turns with it would swing around the disc as the driver
  /// drives, which reads as the sun orbiting them. Drawn on its own, before
  /// the rotation is applied, it stays where a shadow belongs.
  ///
  /// Two passes: a wide soft one for the ambient darkening under the disc,
  /// and a tighter darker one just below it for the contact edge. That pair
  /// is what makes a flat circle read as a disc standing above the street
  /// rather than printed on it.
  static void paintHeadingShadow(Canvas canvas, Offset center) {
    canvas.drawOval(
      Rect.fromCenter(
        center: center + const Offset(0, _shadowDrop * 1.5),
        width: _dotR * 2.2,
        height: _dotR * 1.6,
      ),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.62)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawCircle(
      center + const Offset(0, _shadowDrop),
      _dotR * 0.99,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.88)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );
  }

  /// How far below the badge the shadow sits, in canvas units.
  ///
  /// The whole lift is carried by this number and the two opacities above.
  /// Both were raised once already: the first pass was tuned against a white
  /// mock-up and disappeared on the actual map, which is a dark navy the
  /// shadow has to be darker than to be seen at all.
  static const double _shadowDrop = 4.5;

  static void _paintPlainDot(Canvas canvas, Offset center) {
    canvas.drawCircle(
      center,
      _plainDotR * 1.8,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.12)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.drawCircle(
      center,
      _plainDotR * 1.3,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.15)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawCircle(
      center,
      _plainDotR,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
    canvas.drawCircle(
      center,
      _plainDotR - 1.5,
      Paint()..color = _gold.withValues(alpha: 0.9),
    );
  }

  /// The driver badge: black disc, gold ring, white arrow pointing north.
  static void _paintHeadingBadge(Canvas canvas, Offset center) {
    // Design D without its halo (owner 2026-12-11, options page
    // https://claude.ai/artifact/DAQTGFCArLRANJXrvfptfu: "D pero sin esa luz
    // que lo rodea"): a deep navy disc, a thin gold ring and a white
    // navigation arrow. Painted here — not the old supplied PNG — so it
    // ships in a patch (OTA cannot add or swap assets) and stays sharp at
    // every size the marker is drawn. No glow: the black shadow in
    // paintHeadingShadow is what lifts it off the street.
    canvas.drawCircle(center, _dotR, Paint()..color = _badgeNavy);
    canvas.drawCircle(
      center,
      _dotR - _ringWidth / 2,
      Paint()
        ..color = _gold
        ..style = PaintingStyle.stroke
        ..strokeWidth = _ringWidth,
    );

    // White arrow, drawn pointing north — the map turns it. The notch in
    // the base makes it read as a direction, not a triangle.
    const tipY = -13.0; // apex, relative to centre
    const baseY = 12.1; // outer corners
    const notchY = 6.4; // centre of the base, pulled up
    const halfW = 10.2;
    final arrow = Path()
      ..moveTo(center.dx, center.dy + tipY)
      ..lineTo(center.dx + halfW, center.dy + baseY)
      ..lineTo(center.dx, center.dy + notchY)
      ..lineTo(center.dx - halfW, center.dy + baseY)
      ..close();
    canvas.drawPath(
      arrow,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
    );
    canvas.drawPath(arrow, Paint()..color = Colors.white);
  }

  /// The badge's disc and the width of its gold ring (design D).
  static const Color _badgeNavy = Color(0xFF0B1530);
  static const double _ringWidth = 2.8;

  // ── Design D in 3D (owner 2026-12-14, drawings
  //    https://claude.ai/artifact/6dK7Fr3QhmqTdpcF6dg4Yg and option D of
  //    https://claude.ai/artifact/XkqxwoPYBQkLwHG31uVWgg) ──────────────────
  //
  // On the tilted navigation map the badge lies ON the street: the disc is
  // drawn in perspective with the camera's pitch (an ellipse on the ground,
  // never a stretched sticker), with a gold side band for its thickness, and
  // the white arrow stands on it with a thickness of its own. The math is
  // the approved video's, scaled from its 26-px disc to this canvas's 20:
  //   up = y·cos p + h·sin p;  depth = y·sin p − h·cos p
  //   s = f / (f + depth);     screen = centre + (x·s, −up·s)
  // (x right, y forward along the ground, h up). At pitch 0 it IS the flat
  // badge — below [flatBelowPitchDeg] the flat painters draw it unchanged.

  /// Below this camera pitch the flat badge is drawn, exactly as before.
  static const double flatBelowPitchDeg = 0.5;

  static const double _k3d = _dotR / 26.0;
  static const double _focal3d = 620 * _k3d;
  static const double _discThick = 4.5 * _k3d;
  static const double _arrowThick = 5.0 * _k3d;
  static const Color _bandStreet = Color(0xFF6E5610);
  static const Color _bandTop = Color(0xFF9C7A16);
  static const Color _arrowSide = Color(0xFF8D97AC);

  /// The white arrow on the ground, pointing north (x right, y forward) —
  /// the same outline as the flat badge's.
  static const List<Offset> _arrowGround = [
    Offset(0, 13.0),
    Offset(10.2, -12.1),
    Offset(0, -6.4),
    Offset(-10.2, -12.1),
  ];

  /// The ground shadow of the badge lying on a map tilted [pitch] degrees:
  /// the flat shadow's two passes, laid on the street. Independent of the
  /// heading (the disc is round), so it never orbits the badge.
  static void paintHeadingShadow3d(Canvas canvas, Offset center,
      {required double pitch}) {
    final g = _Ground(center, pitch, _focal3d);
    canvas.drawPath(
      g.ellipse(0, -_shadowDrop * 1.5, _dotR * 1.1, _dotR * 0.8, 0),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.62)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
    );
    canvas.drawPath(
      g.ellipse(0, -_shadowDrop, _dotR * 0.99, _dotR * 0.99, 0),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.88)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );
  }

  /// The badge lying on a map tilted [pitch] degrees, its arrow turned
  /// [bearing] degrees clockwise on screen.
  static void paintHeadingBadge3d(Canvas canvas, Offset center,
      {required double bearing, required double pitch}) {
    final g = _Ground(center, pitch, _focal3d);
    const r = _dotR;
    const t = _discThick;
    // 1. The side band — only the near half can show.
    if (t * g.sp > 0.05) {
      const half = 36;
      final band = Path();
      for (var k = 0; k <= half; k++) {
        final phi = -math.pi * k / half;
        final p = g.at(r * math.cos(phi), r * math.sin(phi), 0);
        if (k == 0) {
          band.moveTo(p.dx, p.dy);
        } else {
          band.lineTo(p.dx, p.dy);
        }
      }
      for (var k = half; k >= 0; k--) {
        final phi = -math.pi * k / half;
        final p = g.at(r * math.cos(phi), r * math.sin(phi), t);
        band.lineTo(p.dx, p.dy);
      }
      band.close();
      canvas.drawPath(
        band,
        Paint()
          ..shader = ui.Gradient.linear(
            g.at(0, -r, 0),
            g.at(0, -r, t),
            const [_bandStreet, _bandTop],
          ),
      );
    }
    // 2. The navy face, 3. the gold ring, 4. a faint light on the rim.
    canvas.drawPath(g.ellipse(0, 0, r, r, t), Paint()..color = _badgeNavy);
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addPath(g.ellipse(0, 0, r, r, t), Offset.zero)
        ..addPath(
            g.ellipse(0, 0, r - _ringWidth, r - _ringWidth, t), Offset.zero),
      Paint()..color = _gold,
    );
    final light =
        (0.32 * g.sp / math.sin(52 * math.pi / 180)).clamp(0.0, 0.32);
    if (light > 0.01) {
      canvas.drawPath(
        g.ellipse(0, 0, r - 0.4, r - 0.4, t),
        Paint()
          ..color = Colors.white.withValues(alpha: light)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8,
      );
    }
    // 5. The arrow, standing on the face with its own thickness.
    final rad = bearing * math.pi / 180;
    final cb = math.cos(rad), sb = math.sin(rad);
    final base = [
      for (final q in _arrowGround)
        Offset(q.dx * cb + q.dy * sb, -q.dx * sb + q.dy * cb),
    ];
    const h0 = t, h1 = t + _arrowThick;
    Path poly(double h) {
      final path = Path();
      for (var i = 0; i < base.length; i++) {
        final p = g.at(base[i].dx, base[i].dy, h);
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      return path..close();
    }

    canvas.drawPath(
      poly(h0),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
    );
    // Side faces, far to near, so the near ones cover the far ones.
    final faces = <(int, int)>[
      for (var i = 0; i < base.length; i++) (i, (i + 1) % base.length),
    ]..sort((a, b) {
        final da = base[a.$1].dy + base[a.$2].dy;
        final db = base[b.$1].dy + base[b.$2].dy;
        return db.compareTo(da);
      });
    for (final (i, j) in faces) {
      final a = base[i], b = base[j];
      // Outward normal of a clockwise outline; faces turned to the light
      // (from the viewer's left) a touch brighter.
      final ex = b.dx - a.dx, ey = b.dy - a.dy;
      final len = math.sqrt(ex * ex + ey * ey);
      if (len <= 0) continue;
      final nx = -ey / len, ny = ex / len;
      final lit = (-nx * 0.45 - ny * 0.89).clamp(-1.0, 1.0);
      final k = (0.84 + 0.16 * lit).clamp(0.68, 1.0);
      final pa = g.at(a.dx, a.dy, h0), pb = g.at(b.dx, b.dy, h0);
      final qb = g.at(b.dx, b.dy, h1), qa = g.at(a.dx, a.dy, h1);
      canvas.drawPath(
        Path()
          ..moveTo(pa.dx, pa.dy)
          ..lineTo(pb.dx, pb.dy)
          ..lineTo(qb.dx, qb.dy)
          ..lineTo(qa.dx, qa.dy)
          ..close(),
        Paint()..color = Color.lerp(Colors.black, _arrowSide, k)!,
      );
    }
    canvas.drawPath(poly(h1), Paint()..color = Colors.white);
  }

  /// Restart the ticker if it was stopped (e.g. after app resume).
  /// Safe to call multiple times. No-op if [dispose] has already been called.
  void ensureRunning() {
    if (_isDisposing) return;
    if (_ticker == null || _onTick == null || _vsync == null) return;
    if (!_ticker!.isActive) {
      _lastElapsed = Duration.zero;
      _ticker!.start();
    }
  }

  void dispose() {
    _isDisposing = true;
    _ticker?.dispose();
    _ticker = null;
    _onTick = null;
    _vsync = null;
  }
}

/// The same marker as [GoldLocationDot], painted by Flutter instead of being
/// handed to Mapbox as an image.
///
/// A point annotation can only move as fast as the platform channel lets it:
/// the driver screen writes fresh geometry every frame but can only flush
/// when the previous round trip has landed, so on a busy channel the marker
/// advances ten or fifteen times a second while the map under it renders at
/// sixty. That difference is the stepping a driver sees while walking.
///
/// Whenever the camera is following the driver, the marker does not actually
/// move across the screen at all — the map slides underneath it. So there is
/// nothing to send: paint it in Flutter at the point the camera centres on
/// and it glides at the display's own rate, with no channel involved.
///
/// It also cannot fail. There is no PNG to rasterise, no annotation manager
/// to be ready, and no native object to die with the map surface — the three
/// things the watchdog on the driver screens exists to recover from.
class GoldLocationDotOverlay extends StatelessWidget {
  const GoldLocationDotOverlay({
    super.key,
    required this.bearing,
    this.heading = true,
    this.size = GoldLocationDot.driverOverlaySize,
    this.pitch = 0,
  });

  /// Degrees clockwise from north, already smoothed by SmoothMotion.
  final double bearing;

  /// The map camera's pitch, degrees: the badge lies on the tilted street
  /// in perspective (design D in 3D, owner 2026-12-14). 0 = the flat badge.
  final double pitch;

  /// Match [GoldLocationDot.heading]: arrow badge vs plain dot.
  final bool heading;

  /// Rendered width. The painter draws into the same 160-unit canvas the
  /// bitmap uses and is scaled down, so both looks stay identical.
  final double size;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: SizedBox(
        width: size,
        height: size,
        // The offer-preview shrink: one shared factor, applied about the
        // centre so the marker stays pinned to its projected pixel. Layout
        // size is untouched — callers position this box once and never
        // re-measure it as the scale animates.
        child: ValueListenableBuilder<double>(
          valueListenable: GoldLocationDot.offerMarkerScale,
          builder: (context, scale, child) => Transform.scale(
            scale: scale,
            child: child,
          ),
          child: CustomPaint(
            painter: _GoldDotOverlayPainter(
                bearing: bearing, heading: heading, pitch: pitch),
          ),
        ),
      ),
    );
  }
}

class _GoldDotOverlayPainter extends CustomPainter {
  _GoldDotOverlayPainter({
    required this.bearing,
    required this.heading,
    this.pitch = 0,
  }) : _badgeGeneration = GoldLocationDot._artworkGeneration;

  final double bearing;
  final bool heading;
  final double pitch;

  /// What the badge artwork looked like when this painter was made.
  ///
  /// The overlay is a static drawing whenever the driver is stopped, so
  /// without this a marker painted during the frame or two before the PNG
  /// finished decoding would keep showing the fallback until something else
  /// moved.
  final int _badgeGeneration;

  @override
  void paint(Canvas canvas, Size size) {
    // The shared painters draw in absolute coordinates on a 160x160 canvas.
    // Scale into whatever box we were given so the overlay and the bitmap
    // are the same drawing at different sizes.
    final scale = size.width / GoldLocationDot.canvasSize;
    canvas.save();
    canvas.scale(scale);
    const center = Offset(
      GoldLocationDot.canvasSize / 2,
      GoldLocationDot.canvasSize / 2,
    );
    if (heading &&
        pitch.isFinite &&
        pitch >= GoldLocationDot.flatBelowPitchDeg) {
      // Lying on the tilted street (design D in 3D): the shadow first and
      // independent of the heading, then the disc and the arrow turned on
      // the ground — the rotation is part of the perspective, not a canvas
      // turn.
      final p = pitch.clamp(0.0, 85.0).toDouble();
      GoldLocationDot.paintHeadingShadow3d(canvas, center, pitch: p);
      GoldLocationDot.paintHeadingBadge3d(canvas, center,
          bearing: bearing, pitch: p);
    } else if (heading) {
      // Shadow first and unrotated, so it stays under the badge instead of
      // orbiting it as the driver turns. Then the badge, rotated.
      GoldLocationDot.paintHeadingShadow(canvas, center);
      // The bitmap is rotated by Mapbox via iconRotate; here we rotate the
      // canvas ourselves, around the same centre.
      canvas.translate(center.dx, center.dy);
      canvas.rotate(bearing * math.pi / 180.0);
      canvas.translate(-center.dx, -center.dy);
      GoldLocationDot.paintHeadingBadge(canvas, center);
    } else {
      GoldLocationDot.paintPlainDot(canvas, center);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GoldDotOverlayPainter old) =>
      old.bearing != bearing ||
      old.heading != heading ||
      old.pitch != pitch ||
      old._badgeGeneration != _badgeGeneration;
}

/// The ground plane of a tilted map around the badge's centre, in the
/// badge's own canvas units (see [GoldLocationDot.paintHeadingBadge3d]).
class _Ground {
  _Ground(this.c, double pitchDeg, this.f)
      : sp = math.sin(pitchDeg * math.pi / 180),
        cp = math.cos(pitchDeg * math.pi / 180);

  final Offset c;
  final double f;
  final double sp, cp;

  /// The screen point of ground point (x right, y forward) at height [h].
  Offset at(double x, double y, double h) {
    final up = y * cp + h * sp;
    final depth = y * sp - h * cp;
    final s = f / math.max(1.0, f + depth);
    return Offset(c.dx + x * s, c.dy - up * s);
  }

  /// An ellipse on the ground (a circle when [rx] == [ry]) centred at
  /// ground ([x], [y]), raised [h].
  Path ellipse(double x, double y, double rx, double ry, double h) {
    const n = 72;
    final path = Path();
    for (var i = 0; i < n; i++) {
      final a = 2 * math.pi * i / n;
      final p = at(x + rx * math.cos(a), y + ry * math.sin(a), h);
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    return path..close();
  }
}
