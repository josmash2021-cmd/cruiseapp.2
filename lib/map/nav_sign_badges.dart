import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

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
    if (stop) {
      _paintStop(canvas, stopTextStyle);
    } else {
      _paintLight(canvas);
    }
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
  }) async {
    final ratio = pixelRatio.isFinite ? pixelRatio.clamp(1.0, 4.0) : 3.0;
    try {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder,
          Rect.fromLTWH(0, 0, width * ratio, height * ratio));
      canvas.scale(ratio);
      paint(canvas, stop: stop, stopTextStyle: stopTextStyle);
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
