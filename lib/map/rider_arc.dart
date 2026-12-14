import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import '../models/lat_lng.dart';

/// The dashed gold arc from the driver's arrow to the rider, with the
/// distance written beside it (owner 2026-12-12 proposal, built 2026-12-14:
/// "que el conductor vea dónde está la pasajera, con una línea punteada en
/// arco… y la distancia escrita"). Pickup leg only, while the rider's live
/// position is fresh and she is close (between [minMeters] and
/// [maxMeters]): a walk to the car, not a line across the city.
///
/// Style layers, like [GradientRouteLine]: one GeoJSON source holding the
/// arc and its label point, a dashed LineLayer and a SymbolLayer whose text
/// sits on a navy pill with a gold edge (the drawing's `.dist` badge). They
/// move with the map natively — no per-frame projection from Dart — and
/// stay under the annotations (arrow, rider pin).
///
/// Writes are coalesced — one in flight, the latest pending — so the LAST
/// geometry always lands.
class RiderArc {
  RiderArc({
    this.sourceId = 'cruise-rider-arc',
    this.lineLayerId = 'cruise-rider-arc-line',
    this.labelLayerId = 'cruise-rider-arc-label',
  });

  final String sourceId;
  final String lineLayerId;
  final String labelLayerId;

  /// Closer than this the arc would be a smudge under the two markers.
  static const double minMeters = 9;

  /// Farther than this it is not a walk to the car any more.
  static const double maxMeters = 500;

  /// How far the arc bows out, as a share of the straight distance.
  static const double bulge = 0.28;

  static const String pillImageId = 'cruise-rider-arc-pill';
  static const int _gold = 0xFFE8C547;

  bool _shown = false;
  bool _busy = false;
  ({LatLng car, LatLng rider, String? above})? _pending;
  mapbox.MapboxMap? _pendingMap;

  bool get isShown => _shown;

  /// Metres between two points (flat earth: fine over a few hundred m).
  static double metersBetween(LatLng a, LatLng b) {
    final k = math.cos(a.latitude * math.pi / 180);
    final dx = (b.longitude - a.longitude) * 111320 * k;
    final dy = (b.latitude - a.latitude) * 110540;
    return math.sqrt(dx * dx + dy * dy);
  }

  /// The arc as [n] + 1 points: a quadratic curve from [car] to [rider]
  /// whose control point stands [bulge] × distance off the midpoint, to the
  /// left of the car→rider direction. Null when they are closer than
  /// [minMeters].
  static List<LatLng>? arcPoints(LatLng car, LatLng rider, {int n = 40}) {
    final k = math.cos(car.latitude * math.pi / 180);
    final sx = 111320 * k, sy = 110540.0;
    final dx = (rider.longitude - car.longitude) * sx;
    final dy = (rider.latitude - car.latitude) * sy;
    final d = math.sqrt(dx * dx + dy * dy);
    if (!d.isFinite || d < minMeters) return null;
    final nx = -dy / d, ny = dx / d;
    final cx = dx / 2 + nx * bulge * d, cy = dy / 2 + ny * bulge * d;
    return [
      for (var i = 0; i <= n; i++)
        () {
          final t = i / n, u = 1 - t;
          final x = 2 * u * t * cx + t * t * dx;
          final y = 2 * u * t * cy + t * t * dy;
          return LatLng(car.latitude + y / sy, car.longitude + x / sx);
        }(),
    ];
  }

  /// "40 ft" under 1,000 ft (to the nearest 10), "0.3 mi" beyond — the
  /// units every US driver reads.
  static String distanceLabel(double meters) {
    final ft = meters * 3.28084;
    if (ft < 1000) return '${(ft / 10).round() * 10} ft';
    return '${(meters / 1609.344).toStringAsFixed(1)} mi';
  }

  static String geoJson(List<LatLng> arc, String label) => jsonEncode({
        'type': 'FeatureCollection',
        'features': [
          {
            'type': 'Feature',
            'properties': <String, Object>{},
            'geometry': {
              'type': 'LineString',
              'coordinates': [
                for (final p in arc) [p.longitude, p.latitude],
              ],
            },
          },
          {
            'type': 'Feature',
            'properties': {'label': label},
            'geometry': {
              'type': 'Point',
              'coordinates': [
                arc[arc.length ~/ 2].longitude,
                arc[arc.length ~/ 2].latitude,
              ],
            },
          },
        ],
      });

  /// Draws the arc from [car] to [rider] — or takes it away when they are
  /// too close or too far apart. [above] = the layer to sit over (the
  /// route line), else over the street names.
  Future<void> update(mapbox.MapboxMap map, LatLng car, LatLng rider,
      {String? above}) async {
    if (_busy) {
      _pending = (car: car, rider: rider, above: above);
      _pendingMap = map;
      return;
    }
    _busy = true;
    try {
      await _write(map, car, rider, above);
      while (_pending != null) {
        final next = _pending!;
        final m = _pendingMap ?? map;
        _pending = null;
        _pendingMap = null;
        await _write(m, next.car, next.rider, next.above);
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _write(mapbox.MapboxMap map, LatLng car, LatLng rider,
      String? above) async {
    final d = metersBetween(car, rider);
    final arc = d <= maxMeters ? arcPoints(car, rider) : null;
    if (arc == null) {
      await _setVisible(map, false);
      return;
    }
    final style = map.style;
    try {
      final data = geoJson(arc, distanceLabel(d));
      if (await style.styleSourceExists(sourceId)) {
        await style.setStyleSourceProperty(sourceId, 'data', data);
      } else {
        await style.addSource(mapbox.GeoJsonSource(id: sourceId, data: data));
      }
      if (!await style.styleLayerExists(lineLayerId)) {
        await _addLayers(style, above);
      } else if (!_shown) {
        await _setVisible(map, true);
      }
      _shown = true;
    } catch (e) {
      debugPrint('[RiderArc] write failed: $e');
    }
  }

  Future<void> _addLayers(mapbox.StyleManager style, String? above) async {
    if (!await style.hasStyleImage(pillImageId)) {
      final png = await _pillPng();
      // 3x bitmap: the middle stretches to the text, the round ends stay.
      await style.addStyleImage(
        pillImageId,
        3.0,
        mapbox.MbxImage(width: 132, height: 84, data: png),
        false,
        [mapbox.ImageStretches(first: 42, second: 90)],
        [mapbox.ImageStretches(first: 40, second: 44)],
        null,
      );
    }
    final line = mapbox.LineLayer(
      id: lineLayerId,
      sourceId: sourceId,
      filter: ['==', ['geometry-type'], 'LineString'],
      lineCap: mapbox.LineCap.BUTT,
      lineJoin: mapbox.LineJoin.ROUND,
      lineColor: _gold,
      lineWidth: 4.0,
      lineDasharray: [2.2, 1.6],
    );
    final label = mapbox.SymbolLayer(
      id: labelLayerId,
      sourceId: sourceId,
      filter: ['==', ['geometry-type'], 'Point'],
      textFieldExpression: ['get', 'label'],
      textFont: ['DIN Pro Bold', 'Arial Unicode MS Bold'],
      textSize: 15.0,
      textColor: 0xFFFFFFFF,
      textAllowOverlap: true,
      textIgnorePlacement: true,
      iconImage: pillImageId,
      iconTextFit: mapbox.IconTextFit.BOTH,
      iconTextFitPadding: [5.0, 11.0, 5.0, 11.0],
      iconAllowOverlap: true,
      iconIgnorePlacement: true,
    );
    final anchors = [
      if (above != null) above,
      'road-label-simple',
      'road-label',
    ];
    var placed = false;
    for (final a in anchors) {
      if (!await style.styleLayerExists(a)) continue;
      try {
        await style.addLayerAt(line, mapbox.LayerPosition(above: a));
        await style.addLayerAt(
            label, mapbox.LayerPosition(above: lineLayerId));
        placed = true;
        break;
      } catch (_) {}
    }
    if (!placed) {
      await style.addLayer(line);
      await style.addLayer(label);
    }
  }

  Future<void> _setVisible(mapbox.MapboxMap map, bool visible) async {
    if (!visible && !_shown) return;
    _shown = visible;
    try {
      for (final id in [lineLayerId, labelLayerId]) {
        if (await map.style.styleLayerExists(id)) {
          await map.style
              .setStyleLayerProperty(id, 'visibility', visible ? 'visible' : 'none');
        }
      }
    } catch (_) {}
  }

  /// Takes the arc off the map (kept, hidden, for the next [update]).
  Future<void> hide(mapbox.MapboxMap map) async {
    _pending = null;
    await _setVisible(map, false);
  }

  /// The surface (and its style) is gone: nothing is drawn any more.
  void forget() {
    _pending = null;
    _pendingMap = null;
    _shown = false;
  }

  /// The badge behind the distance: a navy pill with a 1.5-pt gold edge
  /// (44 × 28 pt at 3x), its ends round at any width.
  static Future<Uint8List> _pillPng() async {
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    const w = 132.0, h = 84.0, edge = 4.5;
    final r = ui.RRect.fromLTRBR(edge / 2, edge / 2, w - edge / 2,
        h - edge / 2, const ui.Radius.circular((h - edge) / 2));
    c.drawRRect(r, ui.Paint()..color = const ui.Color(0xFF0B1530));
    c.drawRRect(
        r,
        ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = edge
          ..color = const ui.Color(_gold));
    final img = await rec.endRecording().toImage(w.toInt(), h.toInt());
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  }
}
