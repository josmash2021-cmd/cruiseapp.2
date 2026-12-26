import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import '../models/lat_lng.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

/// One small chevron of the turn marker: where, which way, how solid.
class ChevronMark {
  const ChevronMark(this.at, this.bearingDeg, this.opacity);
  final LatLng at;
  final double bearingDeg;
  final double opacity;
}

/// The turn marker of the navigation: small white chevrons that run INSIDE
/// the gold route line, through the maneuver, toward where the driver has
/// to go (owner 2026-12-25, drawing
/// https://claude.ai/artifact/SP67Zmu6Kvx4Q6XE6Ni9bT: "esta flecha hazla
/// moderna"; before that: "esta línea debe estar adentro de la línea, no
/// que sobresalga", "coloca la flecha blanca y con sombra debajo y que no
/// tenga esa animación pulsante").
///
/// They are narrower than the line, so they never stick out of it, and they
/// are measured from the END of their stretch, which does not move: as the
/// car eats the start, the others stay where they were (measured from the
/// car they trembled — the "pulse").
class NavTurnChevrons {
  static const String sourceId = 'nav-turn-chev-src';
  static const String layerId = 'nav-turn-chev';
  static const String imageId = 'nav-turn-chev-img';

  /// Metres between chevrons, and how fast they run along the line.
  static const double spacingM = 4.2;
  static const double flowMps = 9;

  /// How far before and after the maneuver the chevrons run.
  static const double beforeM = 30;
  static const double afterM = 36;

  static double _dist(LatLng a, LatLng b) {
    final kx = math.cos(a.latitude * math.pi / 180) * 111320;
    final dx = (b.longitude - a.longitude) * kx;
    final dy = (b.latitude - a.latitude) * 110540;
    return math.sqrt(dx * dx + dy * dy);
  }

  static double _bearing(LatLng a, LatLng b) {
    final kx = math.cos(a.latitude * math.pi / 180) * 111320;
    final dx = (b.longitude - a.longitude) * kx;
    final dy = (b.latitude - a.latitude) * 110540;
    return (math.atan2(dx, dy) * 180 / math.pi + 360) % 360;
  }

  /// The chevrons on [line] — the drawn route from just ahead of the car
  /// to [afterM] past the maneuver — at time [tSec]. They fade in over the
  /// first 5 m and out over the last 6 m.
  static List<ChevronMark> marks(List<LatLng> line, double tSec) {
    if (line.length < 2 || !tSec.isFinite) return const [];
    final cum = <double>[0];
    for (var i = 1; i < line.length; i++) {
      cum.add(cum.last + _dist(line[i - 1], line[i]));
    }
    final len = cum.last;
    if (!len.isFinite || len < 3) return const [];
    final phase = (tSec * flowMps) % spacingM;
    final out = <ChevronMark>[];
    var seg = 1;
    // From the far end back: fromEnd = k·spacing − phase.
    final n = (len / spacingM).ceil() + 1;
    final fromEnds = <double>[
      for (var k = 0; k <= n; k++) k * spacingM - phase,
    ].where((d) => d >= 0 && d <= len).toList()
      ..sort((a, b) => b.compareTo(a));
    for (final fromEnd in fromEnds) {
      final s = len - fromEnd;
      while (seg < line.length - 1 && cum[seg] < s) {
        seg++;
      }
      final a = line[seg - 1], b = line[seg];
      final span = cum[seg] - cum[seg - 1];
      final t = span <= 0 ? 0.0 : ((s - cum[seg - 1]) / span).clamp(0.0, 1.0);
      final at = LatLng(a.latitude + (b.latitude - a.latitude) * t,
          a.longitude + (b.longitude - a.longitude) * t);
      final o = math.min(1.0, math.min(s / 5, fromEnd / 6)).clamp(0.0, 1.0);
      if (o <= 0.02) continue;
      out.add(ChevronMark(at, _bearing(a, b), o));
    }
    return out;
  }

  static String geoJson(List<ChevronMark> marks) => jsonEncode({
        'type': 'FeatureCollection',
        'features': [
          for (final m in marks)
            {
              'type': 'Feature',
              'properties': {
                'b': double.parse(m.bearingDeg.toStringAsFixed(1)),
                'o': double.parse(m.opacity.toStringAsFixed(2)),
              },
              'geometry': {
                'type': 'Point',
                'coordinates': [m.at.longitude, m.at.latitude],
              },
            },
        ],
      });

  /// The chevron: 14 x 10 pt, a white stroke over its own soft shadow.
  static void paintChevron(Canvas c) {
    Path chevron(double dy) => Path()
      ..moveTo(3.4, 7.1 + dy)
      ..lineTo(7, 3.2 + dy)
      ..lineTo(10.6, 7.1 + dy);
    final shadow = Paint()
      ..color = const Color(0x80000000)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final white = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.3
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    c.drawPath(chevron(0.7), shadow);
    c.drawPath(chevron(0), white);
  }

  static Future<Uint8List?> _png() async {
    try {
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      c.scale(2);
      paintChevron(c);
      final img = await rec.endRecording().toImage(28, 20);
      final bd = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      return bd?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }

  bool _busy = false;
  String? _pending;
  String? _pendingAbove;
  bool _shown = false;

  bool get isShown => _shown;

  /// A reloaded style dropped the layer: the next [show] adds it again.
  void forget() => _shown = false;

  /// Writes [marks]. [aboveLayerId] = the layer they sit on top of (the
  /// gold line, or the traffic colours over it). Writes never queue up: a
  /// newer set replaces one still waiting.
  Future<void> show(mapbox.MapboxMap map, List<ChevronMark> marks,
      String aboveLayerId) async {
    final data = geoJson(marks);
    if (_busy) {
      _pending = data;
      _pendingAbove = aboveLayerId;
      return;
    }
    _busy = true;
    try {
      await _write(map, data, aboveLayerId);
      while (_pending != null) {
        final next = _pending!;
        final above = _pendingAbove ?? aboveLayerId;
        _pending = null;
        await _write(map, next, above);
      }
    } finally {
      _busy = false;
    }
  }

  /// Takes the chevrons off (the maneuver is behind, or none is near).
  Future<void> clear(mapbox.MapboxMap map) async {
    if (!_shown) return;
    await show(map, const [], '');
    _shown = false;
  }

  Future<void> _write(
      mapbox.MapboxMap map, String data, String aboveLayerId) async {
    final style = map.style;
    try {
      if (await style.styleSourceExists(sourceId)) {
        await style.setStyleSourceProperty(sourceId, 'data', data);
      } else {
        await style.addSource(mapbox.GeoJsonSource(id: sourceId, data: data));
      }
      if (!await style.styleLayerExists(layerId)) {
        if (aboveLayerId.isEmpty) return;
        if (!await style.hasStyleImage(imageId)) {
          final png = await _png();
          if (png == null) return;
          await style.addStyleImage(
            imageId,
            2.0,
            mapbox.MbxImage(width: 28, height: 20, data: png),
            false,
            const [],
            const [],
            null,
          );
        }
        final layer = mapbox.SymbolLayer(
          id: layerId,
          sourceId: sourceId,
          iconImage: imageId,
          iconRotateExpression: const ['get', 'b'],
          iconRotationAlignment: mapbox.IconRotationAlignment.MAP,
          iconPitchAlignment: mapbox.IconPitchAlignment.MAP,
          iconAllowOverlap: true,
          iconIgnorePlacement: true,
          // 14 pt × 0.88: narrower than the 8.5 pt line it runs inside.
          iconSize: 0.88,
          iconOpacityExpression: const ['get', 'o'],
        );
        if (await style.styleLayerExists(aboveLayerId)) {
          await style.addLayerAt(
              layer, mapbox.LayerPosition(above: aboveLayerId));
        } else {
          return; // no line to sit on: nothing drawn
        }
      }
      _shown = true;
    } catch (e) {
      debugPrint('[NavTurnChevrons] write failed: $e');
    }
  }
}
