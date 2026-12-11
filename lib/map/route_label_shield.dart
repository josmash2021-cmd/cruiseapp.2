import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import '../models/lat_lng.dart';

/// Street names never sit on the route line (owner 2026-12-11, "letras de
/// las calles no puede aparecer encima de la línea de ruta").
///
/// A line layer cannot push a label away — only another symbol can. So
/// every route line gets a SHIELD: an invisible symbol layer along the same
/// line, a transparent square every few pixels, placed above all of the
/// style's labels. Mapbox places symbols top layer first, so the shield
/// claims the strip along the route and every label that would touch it
/// (street names, places) is left out, exactly like the labels that already
/// collide with each other. The pins, the car and the arrow are annotation
/// layers above the shield: they are placed first and never hidden.
///
/// The shield is placement only: `icon-allow-overlap` so its squares never
/// drop each other, `icon-ignore-placement` false so they block labels,
/// opacity left at 1 on purpose (a layer at opacity 0 can be skipped by the
/// renderer — the image itself is what is transparent).
class RouteLabelShield {
  RouteLabelShield(this.id);

  /// Base of this shield's own source and layer ids.
  final String id;

  String get sourceId => '$id-shield-src';
  String get layerId => '$id-shield';

  static const String imageId = 'cruise-route-label-shield';

  /// The square's side: labels within ~9 px of the line's centre go.
  static const int boxPx = 18;

  /// The style's label layers, TOP first: the shield goes right above the
  /// first one the style has (dark-v11 ends with 'continent-label'), so it
  /// is above every label and below every annotation.
  static const List<String> topLabelLayers = [
    'continent-label',
    'country-label',
    'state-label',
    'settlement-major-label',
    'settlement-minor-label',
    'settlement-subdivision-label',
    'airport-label',
    'poi-label',
    'water-point-label',
    'water-line-label',
    'natural-point-label',
    'natural-line-label',
    'waterway-label',
    'road-label-simple',
    'road-label-navigation',
    'road-label',
  ];

  /// An 18 × 18 PNG with every pixel transparent.
  static final Uint8List _png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAABIAAAASCAYAAABWzo5XAAAAFElEQVR42mNgGAWjYBSMglGAHQAABSIAAXfutncAAAAASUVORK5CYII=');

  static mapbox.SymbolLayer layer(String layerId, String sourceId) =>
      mapbox.SymbolLayer(
        id: layerId,
        sourceId: sourceId,
        symbolPlacement: mapbox.SymbolPlacement.LINE,
        symbolSpacing: boxPx / 2,
        iconImage: imageId,
        iconAllowOverlap: true,
        iconIgnorePlacement: false,
        iconPadding: 0.0,
        iconRotationAlignment: mapbox.IconRotationAlignment.MAP,
      );

  /// Puts a shield on [sourceId] — any GeoJSON line source already on the
  /// map — or shows the one that is there. False when it could not (style
  /// not loaded, surface gone): the line still draws, the labels just stay.
  static Future<bool> attach(
    mapbox.StyleManager style, {
    required String layerId,
    required String sourceId,
  }) async {
    try {
      if (await style.styleLayerExists(layerId)) {
        await style.setStyleLayerProperty(layerId, 'visibility', 'visible');
        return true;
      }
      if (!await style.hasStyleImage(imageId)) {
        await style.addStyleImage(
          imageId,
          1.0,
          mapbox.MbxImage(width: boxPx, height: boxPx, data: _png),
          false,
          const [],
          const [],
          null,
        );
      }
      for (final top in topLabelLayers) {
        if (!await style.styleLayerExists(top)) continue;
        await style.addLayerAt(
            layer(layerId, sourceId), mapbox.LayerPosition(above: top));
        return true;
      }
      // No label layer known: no shield. Never on top of everything — it
      // would also block a pin that does not allow overlap.
      return false;
    } catch (e) {
      debugPrint('[RouteLabelShield] $layerId attach failed: $e');
      return false;
    }
  }

  static Future<void> setVisible(
      mapbox.StyleManager style, String layerId, bool visible) async {
    try {
      if (await style.styleLayerExists(layerId)) {
        await style.setStyleLayerProperty(
            layerId, 'visibility', visible ? 'visible' : 'none');
      }
    } catch (_) {}
  }

  static String geoJson(List<List<LatLng>> lines) => jsonEncode({
        'type': 'FeatureCollection',
        'features': [
          for (final pts in lines)
            if (pts.length >= 2)
              {
                'type': 'Feature',
                'properties': <String, Object>{},
                'geometry': {
                  'type': 'LineString',
                  'coordinates': [
                    for (final p in pts)
                      if (p.latitude.isFinite && p.longitude.isFinite)
                        [p.longitude, p.latitude],
                  ],
                },
              },
        ],
      });

  bool _busy = false;
  List<List<LatLng>>? _pending;
  mapbox.MapboxMap? _pendingMap;

  /// For lines drawn as annotations (their source is not ours to read):
  /// the shield gets its own copy of [lines]. Coalesced like the gradient
  /// line — one write in flight, the latest one pending.
  Future<void> set(mapbox.MapboxMap map, List<List<LatLng>> lines) async {
    if (_busy) {
      _pending = lines;
      _pendingMap = map;
      return;
    }
    _busy = true;
    try {
      await _write(map, lines);
      while (_pending != null) {
        final next = _pending!;
        final m = _pendingMap ?? map;
        _pending = null;
        _pendingMap = null;
        await _write(m, next);
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _write(mapbox.MapboxMap map, List<List<LatLng>> lines) async {
    final style = map.style;
    try {
      final data = geoJson(lines);
      if (await style.styleSourceExists(sourceId)) {
        await style.setStyleSourceProperty(sourceId, 'data', data);
      } else {
        await style.addSource(mapbox.GeoJsonSource(id: sourceId, data: data));
      }
      await attach(style, layerId: layerId, sourceId: sourceId);
    } catch (e) {
      debugPrint('[RouteLabelShield] $layerId write failed: $e');
    }
  }

  /// The route left the map: the labels come back.
  Future<void> hide(mapbox.MapboxMap map) async {
    _pending = null;
    _pendingMap = null;
    await setVisible(map.style, layerId, false);
  }

  /// The surface (and its style) is gone.
  void forget() {
    _pending = null;
    _pendingMap = null;
  }
}
