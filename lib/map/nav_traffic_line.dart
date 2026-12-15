import 'package:flutter/foundation.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import '../models/lat_lng.dart';
import 'nav_traffic.dart';

/// The traffic colours over the navigation's gold line (owner 2026-12-15):
/// one GeoJSON source of the coloured parts and one LineLayer right ABOVE
/// the route line — so it is under the route's label shield (#112, which
/// sits above every label) and under every annotation (pins, signs, the
/// car). Same width, round caps and joins: the colour replaces the gold
/// where the road is slow, on the very curve the line draws.
///
/// The runs belong to ONE route list (by identity): while a new line is
/// already drawn and its runs are not placed yet, nothing is coloured —
/// never the old plan's traffic on the new line. Writes are skipped while
/// [RouteCongestion.drawSignature] is unchanged and coalesced like the
/// gold line (one in flight, the latest pending).
class NavTrafficLine {
  NavTrafficLine({
    this.sourceId = 'nav-traffic-src',
    this.layerId = 'nav-traffic-line',
    this.width = 8.5,
  });

  final String sourceId;
  final String layerId;
  final double width;

  List<CongestionRun> _runs = const [];
  List<LatLng>? _route;
  int _version = 0;
  String? _sig;
  bool _busy = false;
  _Pending? _pending;

  /// The runs to colour, placed on [route] (the line drawn now).
  void setRuns(List<LatLng> route, List<CongestionRun> runs) {
    _route = route;
    _runs = runs;
    _version++;
  }

  /// Draws what [from]..[to] of [route] shows of the runs, cut from the
  /// drawn line by [slice]. [aboveLayerId] = the gold line's layer.
  /// Nothing is written when it would draw what is already there, unless
  /// [force] (a new line, a reborn style).
  Future<void> sync(
    mapbox.MapboxMap map, {
    required List<LatLng> route,
    required double from,
    required double? to,
    required List<LatLng> Function(double from, double? to) slice,
    required String aboveLayerId,
    bool force = false,
  }) async {
    final runs = identical(route, _route) ? _runs : const <CongestionRun>[];
    final sig = '$_version|${identical(route, _route) ? 1 : 0}|'
        '${RouteCongestion.drawSignature(runs, from, to)}';
    if (!force && sig == _sig) return;
    _sig = sig;
    List<CongestionPart> parts;
    try {
      parts = RouteCongestion.visibleParts(runs, from, to, slice);
    } catch (e) {
      debugPrint('[NavTraffic] parts failed: $e');
      parts = const [];
    }
    await _set(map, parts, aboveLayerId);
  }

  /// Nothing coloured (a line still growing, a line taken off the map).
  Future<void> clear(mapbox.MapboxMap map) async {
    if (_sig == null) return;
    _sig = null;
    await _set(map, const [], null);
  }

  Future<void> _set(mapbox.MapboxMap map, List<CongestionPart> parts,
      String? aboveLayerId) async {
    if (_busy) {
      _pending = _Pending(map, parts, aboveLayerId);
      return;
    }
    _busy = true;
    try {
      await _write(map, parts, aboveLayerId);
      while (_pending != null) {
        final next = _pending!;
        _pending = null;
        await _write(next.map, next.parts, next.above);
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _write(mapbox.MapboxMap map, List<CongestionPart> parts,
      String? aboveLayerId) async {
    final style = map.style;
    try {
      final data = RouteCongestion.geoJson(parts);
      if (await style.styleSourceExists(sourceId)) {
        await style.setStyleSourceProperty(sourceId, 'data', data);
      } else {
        // Nothing to colour and nothing there yet: no layer at all.
        if (parts.isEmpty) return;
        await style.addSource(mapbox.GeoJsonSource(id: sourceId, data: data));
      }
      if (!await style.styleLayerExists(layerId)) {
        if (parts.isEmpty) return;
        final layer = mapbox.LineLayer(
          id: layerId,
          sourceId: sourceId,
          lineCap: mapbox.LineCap.ROUND,
          lineJoin: mapbox.LineJoin.ROUND,
          lineWidth: width,
          lineColorExpression: RouteCongestion.colorExpression,
        );
        // Right above the gold line; without it, nothing (a colour on top
        // of every label and pin would be worse than none).
        if (aboveLayerId != null && await style.styleLayerExists(aboveLayerId)) {
          await style.addLayerAt(
              layer, mapbox.LayerPosition(above: aboveLayerId));
        } else {
          _sig = null; // the next sync tries again
        }
      }
    } catch (e) {
      debugPrint('[NavTraffic] write failed: $e');
      _sig = null; // the next sync writes again
    }
  }

  /// The surface (and its style) is gone: the next sync writes everything.
  void forget() {
    _pending = null;
    _sig = null;
  }
}

class _Pending {
  const _Pending(this.map, this.parts, this.above);
  final mapbox.MapboxMap map;
  final List<CongestionPart> parts;
  final String? above;
}
