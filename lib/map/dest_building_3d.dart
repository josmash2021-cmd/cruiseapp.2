import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/animation.dart' show Curves;
import 'package:flutter/foundation.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import '../models/lat_lng.dart';

/// The pickup / dropoff building raised in gold (owner 2026-12-14, drawing
/// https://claude.ai/artifact/AUiBuRD95GJaiTYXTEsQtg): the one building the
/// navigation already outlines ([DestBuilding.pick]) is extruded to its own
/// height from the map's tiles — a one-storey shop as a block (at least
/// [minHeightM]), a beach tower at its real 77 m — and rises from the
/// ground the first time it appears. The rest of the map stays flat.
///
/// A style source with two layers: the gold outline on the ground and,
/// over it, the extrusion (#E8C547, 0.92, vertical gradient). Both go
/// UNDER the route line, so the line always reads; in the route overview
/// the building drops to a low block ([setLow]) so it never hides the
/// route. Every height change glides natively (a short transition), and the
/// rise is a few writes on a timer — nothing waits on a frame.
class DestBuilding3d {
  DestBuilding3d({
    this.sourceId = 'nav-dest-bldg-src',
    this.extrusionId = 'nav-dest-bldg-3d',
    this.outlineId = 'nav-dest-bldg-outline',
  });

  final String sourceId;
  final String extrusionId;
  final String outlineId;

  /// A house the tiles give no height (or a one-storey one) still reads.
  static const double minHeightM = 6;

  /// The rise: [riseSteps] writes over [riseMs].
  static const int riseMs = 800;
  static const int riseSteps = 8;

  /// In the route overview: this share of the height (at least 3 m).
  static const double overviewShare = 0.35;

  static const int _gold = 0xFFE8C547;

  bool _shown = false;
  bool _low = false;
  double _top = minHeightM;
  double _base = 0;
  int _seq = 0;
  Timer? _riseTimer;

  /// The building is on the map.
  bool get isShown => _shown;

  /// The extrusion's top and base for a tile's `height` / `min_height`.
  static ({double top, double base}) heights(double? height, double? minHeight) {
    final top = math.max(
        (height != null && height.isFinite) ? height : 0.0, minHeightM);
    var base =
        (minHeight != null && minHeight.isFinite && minHeight > 0) ? minHeight : 0.0;
    if (base >= top - 1) base = 0; // bad data: stand on the ground
    return (top: top, base: base);
  }

  /// The height to show now: the full building, or a low block in the
  /// overview.
  double get _target => _low
      ? math.min(_top, _base + math.max(3.0, (_top - _base) * overviewShare))
      : _top;

  static String geoJson(List<List<LatLng>> rings) => jsonEncode({
        'type': 'FeatureCollection',
        'features': [
          for (final ring in rings)
            if (ring.length >= 4)
              {
                'type': 'Feature',
                'properties': <String, Object>{},
                'geometry': {
                  'type': 'Polygon',
                  'coordinates': [
                    [
                      for (final p in ring)
                        if (p.latitude.isFinite && p.longitude.isFinite)
                          [p.longitude, p.latitude],
                    ],
                  ],
                },
              },
        ],
      });

  /// Draws [rings] raised to [height] / [minHeight] (the tile's values),
  /// rising from the ground when [rise]. The layers go under the first of
  /// [below] the style has (the route line first). False when the style
  /// refused it — the caller draws the flat outline instead.
  Future<bool> show(
    mapbox.MapboxMap map,
    List<List<LatLng>> rings, {
    double? height,
    double? minHeight,
    bool rise = true,
    bool low = false,
    List<String> below = const [],
  }) async {
    if (rings.isEmpty) return false;
    final seq = ++_seq;
    _riseTimer?.cancel();
    final h = heights(height, minHeight);
    _top = h.top;
    _base = h.base;
    _low = low;
    final style = map.style;
    try {
      final data = geoJson(rings);
      if (await style.styleSourceExists(sourceId)) {
        await style.setStyleSourceProperty(sourceId, 'data', data);
      } else {
        await style.addSource(mapbox.GeoJsonSource(id: sourceId, data: data));
      }
      if (seq != _seq) return false;
      final start = rise ? _base : _target;
      if (!await style.styleLayerExists(outlineId)) {
        await _place(
          style,
          mapbox.LineLayer(
            id: outlineId,
            sourceId: sourceId,
            lineColor: _gold,
            lineWidth: 2.0,
            lineJoin: mapbox.LineJoin.ROUND,
          ),
          below,
        );
      } else {
        await style.setStyleLayerProperty(outlineId, 'visibility', 'visible');
      }
      if (!await style.styleLayerExists(extrusionId)) {
        // Placed after the outline at the same spot: right above it.
        await _place(
          style,
          mapbox.FillExtrusionLayer(
            id: extrusionId,
            sourceId: sourceId,
            fillExtrusionColor: _gold,
            fillExtrusionOpacity: 0.92,
            fillExtrusionVerticalGradient: true,
            fillExtrusionBase: _base,
            fillExtrusionHeight: start,
          ),
          below,
        );
      } else {
        await style.setStyleLayerProperty(extrusionId, 'fill-extrusion-base', _base);
        await style.setStyleLayerProperty(
            extrusionId, 'fill-extrusion-height', start);
        await style.setStyleLayerProperty(extrusionId, 'visibility', 'visible');
      }
      // Each write glides into the next instead of stepping.
      await style.setStyleLayerProperty(extrusionId,
          'fill-extrusion-height-transition', {'duration': 220, 'delay': 0});
      if (seq != _seq) return false;
      _shown = true;
      if (rise) _rise(map, seq);
      return true;
    } catch (e) {
      debugPrint('[DestBuilding3d] show failed: $e');
      return false;
    }
  }

  static Future<void> _place(
      mapbox.StyleManager style, mapbox.Layer layer, List<String> below) async {
    for (final id in below) {
      if (!await style.styleLayerExists(id)) continue;
      try {
        await style.addLayerAt(layer, mapbox.LayerPosition(below: id));
        return;
      } catch (e) {
        debugPrint('[DestBuilding3d] place below $id failed: $e');
      }
    }
    await style.addLayer(layer);
  }

  /// From the ground to the full height in [riseMs], a few writes on a
  /// timer; a write still in flight skips a beat, the last one always lands.
  void _rise(mapbox.MapboxMap map, int seq) {
    final started = DateTime.now();
    var busy = false;
    _riseTimer = Timer.periodic(
        const Duration(milliseconds: riseMs ~/ riseSteps), (t) {
      if (seq != _seq || !_shown) {
        t.cancel();
        return;
      }
      if (busy) return;
      final f = (DateTime.now().difference(started).inMilliseconds / riseMs)
          .clamp(0.0, 1.0);
      final h = _base + (_target - _base) * Curves.easeOutCubic.transform(f);
      busy = true;
      map.style
          .setStyleLayerProperty(extrusionId, 'fill-extrusion-height', h)
          .then((_) => busy = false, onError: (Object e) {
        busy = false;
        t.cancel();
        debugPrint('[DestBuilding3d] rise failed: $e');
      });
      if (f >= 1.0) t.cancel();
    });
  }

  /// The route overview shows it as a low block (and back to full height).
  Future<void> setLow(mapbox.MapboxMap map, bool low) async {
    if (_low == low) return;
    _low = low;
    if (!_shown) return;
    // A rise in progress reads [_target] on its next beat.
    if (_riseTimer?.isActive ?? false) return;
    try {
      await map.style
          .setStyleLayerProperty(extrusionId, 'fill-extrusion-height', _target);
    } catch (e) {
      debugPrint('[DestBuilding3d] overview height failed: $e');
    }
  }

  /// Takes the building off the map (a new destination, the leg changed).
  Future<void> clear(mapbox.MapboxMap map) async {
    _seq++;
    _riseTimer?.cancel();
    _riseTimer = null;
    _shown = false;
    final style = map.style;
    for (final id in [extrusionId, outlineId]) {
      try {
        if (await style.styleLayerExists(id)) await style.removeStyleLayer(id);
      } catch (e) {
        debugPrint('[DestBuilding3d] remove $id failed: $e');
      }
    }
    try {
      if (await style.styleSourceExists(sourceId)) {
        await style.removeStyleSource(sourceId);
      }
    } catch (e) {
      debugPrint('[DestBuilding3d] remove source failed: $e');
    }
  }

  /// The surface or its style is gone: nothing is drawn any more.
  void forget() {
    _seq++;
    _riseTimer?.cancel();
    _riseTimer = null;
    _shown = false;
  }
}
