import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'nav_hazards.dart';

/// The traffic lights and stop signs of the driver's navigation, as one
/// family of round badges (owner 2026-12-14, drawings
/// https://claude.ai/artifact/6WHpcmTZgxWTJwFsyTaLet and
/// https://claude.ai/artifact/Qe7fUpYhWSFffaWy7ttQtQ, "el logo del semáforo
/// me gustó"): a navy disc with a white ring and a soft shadow, standing on
/// a small white point that marks the exact corner — the light with a lens
/// edge on every lamp, the stop its red octagon.
///
/// Drawn in code (an OTA patch cannot add images) and rasterised at the
/// device's own pixel ratio, so at `iconSize` 1 the annotation is exactly
/// [width] × [height] points and sharp. Anchor BOTTOM: the point's tip sits
/// on the crossing.
///
/// The same family carries the route's hazards (owner 2026-12-15,
/// [paintHazard]): a railroad crossbuck on its post where the route
/// crosses rails, and an orange traffic cone at road works.
class NavSignBadge {
  NavSignBadge._();

  /// The badge's box, logical points.
  static const double width = 38;
  static const double height = 42;

  /// The disc: diameter ~30 with a 2-pt white border.
  static const Offset _c = Offset(width / 2, 18);
  static const double _r = 15;
  static const double _border = 2;

  static const Color navy = Color(0xFF0B1530);
  static const Color body = Color(0xFF151B28);
  static const Color red = Color(0xFFFF5A5F);
  static const Color amber = Color(0xFFFFB020);
  static const Color green = Color(0xFF34C759);
  static const Color stopRed = Color(0xFFE5383B);

  /// Paints the badge in a [width] × [height] box at the canvas origin.
  /// [stopTextStyle] is the face of the word STOP (Inter 900 in the app);
  /// without it the platform's black weight.
  static void paint(Canvas canvas, {required bool stop, TextStyle? stopTextStyle}) {
    _paintDisc(canvas);
    if (stop) {
      _paintStop(canvas, stopTextStyle);
    } else {
      _paintLight(canvas);
    }
  }

  /// A hazard on the route in the same badge: the crossbuck or the cone.
  static void paintHazard(Canvas canvas, NavHazardKind kind) {
    _paintDisc(canvas);
    switch (kind) {
      case NavHazardKind.railCrossing:
        _paintCrossbuck(canvas);
      case NavHazardKind.construction:
        _paintCone(canvas);
    }
  }

  /// The point, the shadow, the white ring and the navy face.
  static void _paintDisc(Canvas canvas) {
    // The point under the disc, its tip at the bottom edge of the box.
    final tip = Path()
      ..moveTo(_c.dx - 5, _c.dy + _r - 3)
      ..lineTo(_c.dx + 5, _c.dy + _r - 3)
      ..lineTo(_c.dx, height - 0.5)
      ..close();
    canvas.drawPath(
      tip.shift(const Offset(0, 1)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.2),
    );
    canvas.drawPath(tip, Paint()..color = Colors.white);
    // Soft shadow, white ring, navy face.
    canvas.drawCircle(
      _c + const Offset(0, 1.5),
      _r,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.45)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.2),
    );
    canvas.drawCircle(_c, _r, Paint()..color = Colors.white);
    canvas.drawCircle(_c, _r - _border, Paint()..color = navy);
  }

  static const Color coneOrange = Color(0xFFFF8A1F);
  static const Color coneShade = Color(0xFFD96A0B);

  /// The US railroad crossbuck: two white blades crossed in an X on a
  /// short white post, each blade edged dark with a dashed line for its
  /// lettering — a sign, never read as a plain "X / closed".
  static void _paintCrossbuck(Canvas canvas) {
    final centre = _c + const Offset(0, -1.5);
    // The post, from the crossing of the blades down.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(_c.dx - 1.1, centre.dy, _c.dx + 1.1, _c.dy + 11.5),
        const Radius.circular(1.1),
      ),
      Paint()..color = Colors.white,
    );
    const half = 9.0; // half a blade
    const thick = 4.4;
    for (final angle in const [-0.70, 0.70]) {
      canvas.save();
      canvas.translate(centre.dx, centre.dy);
      canvas.rotate(angle);
      final blade = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: half * 2, height: thick),
        const Radius.circular(0.9),
      );
      canvas.drawRRect(blade, Paint()..color = Colors.white);
      // The dark edge: where the second blade crosses the first, the edge
      // shows the overlap like the real sign.
      canvas.drawRRect(
        blade.deflate(0.35),
        Paint()
          ..color = const Color(0xFF1C2233)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.6,
      );
      // The lettering, as short dashes either side of the crossing.
      final ink = Paint()
        ..color = const Color(0xFF1C2233)
        ..strokeWidth = 0.9
        ..strokeCap = StrokeCap.round;
      for (final x in const [-7.0, -5.2, -3.4, 3.4, 5.2, 7.0]) {
        canvas.drawLine(Offset(x - 0.55, 0), Offset(x + 0.55, 0), ink);
      }
      canvas.restore();
    }
  }

  /// An orange traffic cone on its base, two white reflective bands, the
  /// right side a shade darker so it reads round.
  static void _paintCone(Canvas canvas) {
    const top = 7.6, bottom = 26.0;
    const topHalf = 2.1, bottomHalf = 7.0;
    final cone = Path()
      ..moveTo(_c.dx - topHalf, top + 1.2)
      ..quadraticBezierTo(_c.dx, top - 0.8, _c.dx + topHalf, top + 1.2)
      ..lineTo(_c.dx + bottomHalf, bottom)
      ..lineTo(_c.dx - bottomHalf, bottom)
      ..close();
    // The base plate, under the cone.
    final base = RRect.fromRectAndRadius(
      Rect.fromLTRB(_c.dx - 8.2, bottom - 0.6, _c.dx + 8.2, bottom + 2.4),
      const Radius.circular(1.2),
    );
    canvas.drawRRect(base, Paint()..color = coneShade);
    canvas.drawPath(cone, Paint()..color = coneOrange);
    canvas.save();
    canvas.clipPath(cone);
    // The shaded right half.
    canvas.drawRect(
      Rect.fromLTRB(_c.dx + 0.6, top - 2, _c.dx + bottomHalf + 1, bottom),
      Paint()..color = Colors.black.withValues(alpha: 0.14),
    );
    // Two reflective bands.
    final band = Paint()..color = Colors.white;
    canvas.drawRect(Rect.fromLTRB(0, 12.6, NavSignBadge.width, 15.2), band);
    canvas.drawRect(Rect.fromLTRB(0, 18.6, NavSignBadge.width, 21.4), band);
    canvas.restore();
    // A thin light edge on the lit side.
    canvas.drawLine(
      Offset(_c.dx - topHalf + 0.3, top + 1.6),
      Offset(_c.dx - bottomHalf + 0.9, bottom - 0.6),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.35)
        ..strokeWidth = 0.7
        ..strokeCap = StrokeCap.round,
    );
  }

  static void _paintLight(Canvas canvas) {
    final rect = RRect.fromRectAndRadius(
      Rect.fromCenter(center: _c, width: 9.6, height: 21.6),
      const Radius.circular(4.8),
    );
    canvas.drawRRect(rect, Paint()..color = body);
    canvas.drawRRect(
      rect,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.4)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    const lampR = 2.95;
    const lamps = [red, amber, green];
    for (var i = 0; i < 3; i++) {
      final c = _c + Offset(0, (i - 1) * 6.7);
      final color = lamps[i];
      // A dark rim, a ring of the lamp's deeper shade, the lens, a light
      // edge and a glint — a real lens, not a flat dot.
      canvas.drawCircle(c, lampR + 0.7, Paint()..color = const Color(0xFF070A10));
      canvas.drawCircle(
          c, lampR, Paint()..color = Color.lerp(color, Colors.black, 0.38)!);
      canvas.drawCircle(c, lampR * 0.74, Paint()..color = color);
      canvas.drawCircle(
        c,
        lampR - 0.35,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.5)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7,
      );
      canvas.drawCircle(
        c + const Offset(-lampR * 0.33, -lampR * 0.36),
        lampR * 0.3,
        Paint()..color = Colors.white.withValues(alpha: 0.85),
      );
    }
  }

  static Path _octagon(double radius) {
    final path = Path();
    for (var i = 0; i < 8; i++) {
      final a = math.pi / 8 + i * math.pi / 4;
      final p = _c + Offset(math.cos(a), math.sin(a)) * radius;
      if (i == 0) {
        path.moveTo(p.dx, p.dy);
      } else {
        path.lineTo(p.dx, p.dy);
      }
    }
    return path..close();
  }

  static void _paintStop(Canvas canvas, TextStyle? face) {
    // 22 across inside the 26 of navy face (approved drawing,
    // Qe7fUpYhWSFffaWy7ttQtQ): the navy shows around it. At 12.6 the
    // octagon met the white border and the badge read as white.
    canvas.drawPath(_octagon(11), Paint()..color = stopRed);
    canvas.drawPath(
      _octagon(9.4),
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );
    final style = (face ?? const TextStyle()).copyWith(
      color: Colors.white,
      fontSize: 6.8,
      fontWeight: FontWeight.w900,
      letterSpacing: 0.1,
      height: 1.0,
    );
    final tp = TextPainter(
      text: TextSpan(text: 'STOP', style: style),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, _c - Offset(tp.width / 2, tp.height / 2));
  }

  /// The badge as a PNG at [pixelRatio] pixels per point; null when the
  /// raster failed (the caller draws nothing and tries again later).
  static Future<Uint8List?> rasterize({
    required bool stop,
    required double pixelRatio,
    TextStyle? stopTextStyle,
  }) =>
      _rasterize(pixelRatio,
          (c) => paint(c, stop: stop, stopTextStyle: stopTextStyle));

  /// A hazard badge ([paintHazard]) as a PNG, same box, same anchor.
  static Future<Uint8List?> rasterizeHazard({
    required NavHazardKind kind,
    required double pixelRatio,
  }) =>
      _rasterize(pixelRatio, (c) => paintHazard(c, kind));

  static Future<Uint8List?> _rasterize(
      double pixelRatio, void Function(Canvas canvas) draw) async {
    final ratio = pixelRatio.isFinite ? pixelRatio.clamp(1.0, 4.0) : 3.0;
    try {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder,
          Rect.fromLTWH(0, 0, width * ratio, height * ratio));
      canvas.scale(ratio);
      draw(canvas);
      final img = await recorder
          .endRecording()
          .toImage((width * ratio).round(), (height * ratio).round());
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      return data?.buffer.asUint8List();
    } catch (e) {
      debugPrint('[NavSignBadge] raster failed: $e');
      return null;
    }
  }
}
