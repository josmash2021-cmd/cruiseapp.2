import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'nav_incidents.dart';

/// An incident on the navigation's route, as a badge standing on the line
/// (owner 2026-12-14, drawings https://claude.ai/artifact/6WHpcmTZgxWTJwFsyTaLet
/// and https://claude.ai/artifact/Qe7fUpYhWSFffaWy7ttQtQ): a disc ~36 across
/// with a 2-pt white border and a soft halo of its colour, the glyph in
/// white, and a small white point under it whose tip marks the exact spot.
/// Red stops the car (accident, closed road), orange slows it (a closed
/// lane, a stalled car) — the approved family of icons.
///
/// Drawn in code (an OTA patch cannot add images), rasterised at the
/// device's own pixel ratio: at `iconSize` 1 it is [width] × [height]
/// points and sharp. The box is twice the tip's height so that anchoring
/// it at its CENTRE puts the tip — not the halo's edge — on the route.
class NavIncidentBadge {
  NavIncidentBadge._();

  static const Color red = Color(0xFFFF453A);
  static const Color orange = Color(0xFFFF9F0A);

  /// The halo's diameter = the box's width.
  static const double width = 58;

  /// Where the point's tip is; the box is twice as tall (see above).
  static const double tipY = 55;
  static const double height = tipY * 2;

  static const Offset _c = Offset(width / 2, width / 2);
  static const double _r = 18;
  static const double _border = 2;

  static Color colorOf(NavIncidentKind kind) => switch (kind) {
        NavIncidentKind.accident ||
        NavIncidentKind.roadClosure ||
        NavIncidentKind.constructionClosure =>
          red,
        NavIncidentKind.laneRestriction ||
        NavIncidentKind.disabledVehicle =>
          orange,
      };

  static IconData iconOf(NavIncidentKind kind) => switch (kind) {
        NavIncidentKind.accident => Icons.car_crash_rounded,
        NavIncidentKind.roadClosure => Icons.block_rounded,
        NavIncidentKind.laneRestriction => Icons.warning_amber_rounded,
        NavIncidentKind.disabledVehicle => Icons.directions_car_filled_rounded,
        // Closed BY road works (owner 2026-12-15): red like every closure,
        // the works glyph instead of the bar — never mistaken for the
        // plain closure.
        NavIncidentKind.constructionClosure => Icons.construction_rounded,
      };

  /// Paints the badge in a [width] × [height] box at the canvas origin.
  static void paint(Canvas canvas, NavIncidentKind kind) {
    final color = colorOf(kind);
    // The soft halo around the disc.
    canvas.drawCircle(
      _c,
      width / 2 - 1.5,
      Paint()
        ..color = color.withValues(alpha: 0.24)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5),
    );
    // The point under the disc, its tip on the route.
    final tip = Path()
      ..moveTo(_c.dx - 5, _c.dy + _r - 3)
      ..lineTo(_c.dx + 5, _c.dy + _r - 3)
      ..lineTo(_c.dx, tipY)
      ..close();
    canvas.drawPath(
      tip.shift(const Offset(0, 1)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.2),
    );
    canvas.drawPath(tip, Paint()..color = Colors.white);
    // Shadow, white ring, the coloured face.
    canvas.drawCircle(
      _c + const Offset(0, 2),
      _r,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.45)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
    );
    canvas.drawCircle(_c, _r, Paint()..color = Colors.white);
    canvas.drawCircle(_c, _r - _border, Paint()..color = color);
    final icon = iconOf(kind);
    final tp = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(
          inherit: false,
          fontFamily: icon.fontFamily,
          package: icon.fontPackage,
          fontSize: 21,
          height: 1.0,
          color: Colors.white,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, _c - Offset(tp.width / 2, tp.height / 2));
  }

  /// The badge as a PNG at [pixelRatio] pixels per point; null when the
  /// raster failed (nothing is drawn, the next draw tries again).
  static Future<Uint8List?> rasterize({
    required NavIncidentKind kind,
    required double pixelRatio,
  }) async {
    final ratio = pixelRatio.isFinite ? pixelRatio.clamp(1.0, 4.0) : 3.0;
    try {
      final recorder = ui.PictureRecorder();
      final canvas =
          Canvas(recorder, Rect.fromLTWH(0, 0, width * ratio, height * ratio));
      canvas.scale(ratio);
      paint(canvas, kind);
      final img = await recorder
          .endRecording()
          .toImage((width * ratio).round(), (height * ratio).round());
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      return data?.buffer.asUint8List();
    } catch (e) {
      debugPrint('[NavIncidents] badge raster failed: $e');
      return null;
    }
  }
}
