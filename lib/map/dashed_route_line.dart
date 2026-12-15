import 'package:flutter/foundation.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import '../models/lat_lng.dart';
import 'gradient_route_line.dart';
import 'route_label_shield.dart';

/// A route drawn DASHED in gold over the map — the way around an incident
/// while the navigation asks "Seguir igual / Cambiar ruta" (owner
/// 2026-12-14, https://claude.ai/artifact/YMCx5PLTySpygTJKRV4LCJ): the
/// current route stays as it is, this one is only a proposal.
///
/// A style layer like [GradientRouteLine] (over the street names, with its
/// own [RouteLabelShield], under every annotation) and placed above the
/// current route's layer when there is one. Writes are coalesced; every
/// failure is a debugPrint and `false` — the navigation goes on without it.
class DashedRouteLine {
  DashedRouteLine({
    required this.sourceId,
    required this.layerId,
    this.above,
    this.width = 5.5,
    this.color = 0xFFE8C547,
  });

  final String sourceId;
  final String layerId;

  /// The layer to sit right above (the current route), when it exists.
  final String? above;
  final double width;
  final int color;

  bool _shown = false;
  bool _busy = false;
  List<LatLng>? _pending;

  bool get isShown => _shown;

  String get shieldLayerId => '$layerId-shield';

  Future<bool> set(mapbox.MapboxMap map, List<LatLng> pts) async {
    if (pts.length < 2) return false;
    if (_busy) {
      _pending = pts;
      return true;
    }
    _busy = true;
    var ok = false;
    try {
      ok = await _write(map, pts);
      while (_pending != null) {
        final next = _pending!;
        _pending = null;
        ok = await _write(map, next);
      }
    } finally {
      _busy = false;
    }
    return ok;
  }

  Future<bool> _write(mapbox.MapboxMap map, List<LatLng> pts) async {
    final style = map.style;
    try {
      final data = GradientRouteLine.geoJson(pts);
      if (await style.styleSourceExists(sourceId)) {
        await style.setStyleSourceProperty(sourceId, 'data', data);
      } else {
        await style.addSource(mapbox.GeoJsonSource(id: sourceId, data: data));
      }
      if (!await style.styleLayerExists(layerId)) {
        final layer = mapbox.LineLayer(
          id: layerId,
          sourceId: sourceId,
          lineCap: mapbox.LineCap.BUTT,
          lineJoin: mapbox.LineJoin.ROUND,
          lineWidth: width,
          lineColor: color,
          // In line widths: a dash a little longer than its gap.
          lineDasharray: const [1.5, 1.1],
        );
        var placed = false;
        for (final a in [
          if (above != null) above!,
          ...GradientRouteLine.aboveLayers,
        ]) {
          if (!await style.styleLayerExists(a)) continue;
          try {
            await style.addLayerAt(layer, mapbox.LayerPosition(above: a));
            placed = true;
            break;
          } catch (_) {}
        }
        if (!placed) await style.addLayer(layer);
        await RouteLabelShield.attach(style,
            layerId: shieldLayerId, sourceId: sourceId);
      } else if (!_shown) {
        await style.setStyleLayerProperty(layerId, 'visibility', 'visible');
        await RouteLabelShield.attach(style,
            layerId: shieldLayerId, sourceId: sourceId);
      }
      _shown = true;
      return true;
    } catch (e) {
      debugPrint('[NavIncidents] dashed line $layerId failed: $e');
      return false;
    }
  }

  /// Off the map (kept, hidden, for the next [set]).
  Future<void> hide(mapbox.MapboxMap map) async {
    _pending = null;
    _shown = false;
    try {
      if (await map.style.styleLayerExists(layerId)) {
        await map.style.setStyleLayerProperty(layerId, 'visibility', 'none');
        await RouteLabelShield.setVisible(map.style, shieldLayerId, false);
      }
    } catch (_) {}
  }

  /// The surface (and its style) is gone.
  void forget() {
    _pending = null;
    _shown = false;
  }
}
