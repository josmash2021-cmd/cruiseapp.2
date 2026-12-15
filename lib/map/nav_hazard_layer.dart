import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import '../models/lat_lng.dart';
import '../utils/mapbox_safe.dart';
import 'nav_hazards.dart';
import 'nav_incidents.dart';
import 'nav_sign_badges.dart';

/// The route's railway crossings and road works on the navigation map
/// (owner 2026-12-15), in the traffic-light badge family, on their OWN
/// annotation manager: every change is `deleteAll` + one `createMulti`
/// (rule 17 — a delete that fails silently never leaves a second badge).
/// Like the lights and stops: standing on their spot (anchor BOTTOM),
/// gone below zoom 14.5 and in the route overview, eaten as the car
/// passes them.
///
/// The set belongs to ONE route list (by identity); a trim or a tile read
/// for another list is ignored. Every call is guarded — nothing here can
/// break a live trip; on any failure there is simply no badge.
class NavHazardLayer {
  NavHazardLayer({required this.pixelRatio, this.minZoom = 14.5});

  /// The device's pixel ratio, read when a badge is rasterised.
  final double Function() pixelRatio;
  final double minZoom;

  static const Duration _ipcTimeout = Duration(milliseconds: 1500);
  static const Duration _tileEvery = Duration(seconds: 3);

  mapbox.MapboxMap? _map;
  mapbox.PointAnnotationManager? _mgr;
  List<LatLng>? _route;
  List<double> _cum = const [];
  List<NavHazard> _all = const [];
  double _trimS = 0;
  String _drawnSig = '';
  int _seq = 0;
  bool? _shown;
  bool _wantShown = true;
  final Map<NavHazardKind, Uint8List> _bytes = {};
  DateTime _failedAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _tileReadAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _tileBusy = false;

  /// The hazards on the route now (for tests and logs).
  List<NavHazard> get hazards => _all;

  /// Its own manager on [map], placed under [below] (the incidents' layer:
  /// above the lights and stops, under the incident badges and the car).
  Future<void> attach(mapbox.MapboxMap map, {String? below}) async {
    _map = map;
    _mgr = null;
    _drawnSig = '';
    _shown = null;
    try {
      final mgr = await map.annotations
          .createPointAnnotationManager(below: below)
          .timeout(_ipcTimeout);
      if (!identical(map, _map)) return;
      _mgr = mgr;
      try {
        await map.style.setStyleLayerProperty(mgr.id, 'icon-allow-overlap', true);
        await map.style.setStyleLayerProperty(mgr.id, 'minzoom', minZoom);
        await map.style.setStyleLayerProperty(
            mgr.id, 'icon-opacity-transition', {'duration': 400, 'delay': 0});
      } catch (_) {}
      await setShown(_wantShown);
      await _draw();
    } catch (e) {
      debugPrint('[NavHazards] layer failed: $e');
    }
  }

  /// A new line on the map: its crossings ([rails], from the route answer)
  /// and the open works notices among [incidents] (already placed on it).
  void setRoute(
    List<LatLng> route, {
    required List<LatLng> rails,
    required Iterable<NavIncident> incidents,
    double trimS = 0,
  }) {
    try {
      _route = route;
      _cum = NavHazards.cumulative(route);
      _trimS = trimS;
      _all = NavHazards.forRoute(
          route: route, cum: _cum, rails: rails, incidents: incidents);
      _tileReadAt = DateTime.fromMillisecondsSinceEpoch(0); // read at once
      if (_all.isNotEmpty) {
        debugPrint('[NavHazards] ${_all.length} on the route: $_all');
      }
    } catch (e) {
      debugPrint('[NavHazards] placing failed: $e');
      _all = const [];
    }
    unawaited(_draw());
  }

  /// No line: no hazards.
  void clear() {
    _route = null;
    _cum = const [];
    _all = const [];
    unawaited(_draw());
  }

  /// The erase cursor moved to [s] on [route]: what the car passed goes.
  void trimTo(List<LatLng> route, double s) {
    if (!identical(route, _route)) return;
    _trimS = s;
    if (_sig() != _drawnSig) unawaited(_draw());
  }

  /// Level crossings and roads under construction from the tiles the map
  /// already loaded (Mapbox Streets v8 `road`: `level_crossing` points,
  /// `construction` lines), kept when ON the route ahead. At most every
  /// 3 s; a read for a replaced line is dropped.
  Future<void> readTiles(
    List<LatLng> route, {
    required Iterable<NavIncident> incidents,
  }) async {
    final map = _map;
    if (kIsWeb ||
        map == null ||
        _mgr == null ||
        _tileBusy ||
        route.length < 2 ||
        !identical(route, _route) ||
        DateTime.now().difference(_tileReadAt) < _tileEvery) {
      return;
    }
    _tileBusy = true;
    _tileReadAt = DateTime.now();
    try {
      final feats = await map
          .querySourceFeatures(
            'composite',
            mapbox.SourceQueryOptions(
              sourceLayerIds: ['road'],
              filter: '["in", ["get", "class"], '
                  '["literal", ["level_crossing", "construction"]]]',
            ),
          )
          .timeout(const Duration(seconds: 2));
      if (!identical(route, _route) || !identical(map, _map)) return;
      final fresh = NavHazards.fromTiles(
        feats.map((q) => q?.queriedFeature.feature),
        route: route,
        cum: _cum,
        fromS: _trimS,
      );
      if (fresh.isEmpty) return;
      final merged = NavHazards.merge(_all, fresh, incidents: incidents);
      if (merged.length == _all.length) return;
      debugPrint('[NavHazards] tiles added ${merged.length - _all.length}');
      _all = merged;
      unawaited(_draw());
    } catch (e) {
      debugPrint('[NavHazards] tile read failed: $e');
    } finally {
      _tileBusy = false;
    }
  }

  /// Shown while driving, hidden in the route overview (0.4 s fade).
  Future<void> setShown(bool show) async {
    _wantShown = show;
    final map = _map;
    final mgr = _mgr;
    if (map == null || mgr == null || _shown == show) return;
    _shown = show;
    try {
      await map.style
          .setStyleLayerProperty(mgr.id, 'icon-opacity', show ? 1.0 : 0.0);
    } catch (_) {
      _shown = null;
    }
  }

  /// The surface died with its handles.
  void forget() {
    _seq++;
    _map = null;
    _mgr = null;
    _drawnSig = '';
    _shown = null;
    _tileBusy = false;
  }

  String _sig() => [
        for (final h in NavHazards.ahead(_all, _trimS))
          '${h.kind.index}@${h.at.latitude.toStringAsFixed(6)},'
              '${h.at.longitude.toStringAsFixed(6)}',
      ].join('|');

  Future<void> _draw() async {
    final mgr = _mgr;
    if (kIsWeb || mgr == null) return;
    // A surface that refuses the draw is not asked again at once.
    if (DateTime.now().difference(_failedAt) < const Duration(seconds: 3)) {
      return;
    }
    final seq = ++_seq;
    final ahead = NavHazards.ahead(_all, _trimS);
    _drawnSig = _sig();
    try {
      await mgr.deleteAll().timeout(_ipcTimeout);
      if (seq != _seq || !identical(mgr, _mgr) || ahead.isEmpty) return;
      final opts = <mapbox.PointAnnotationOptions>[];
      for (final h in ahead) {
        var bytes = _bytes[h.kind];
        if (bytes == null) {
          bytes = await NavSignBadge.rasterizeHazard(
              kind: h.kind, pixelRatio: pixelRatio());
          if (bytes == null) continue; // the next draw tries again
          _bytes[h.kind] = bytes;
        }
        final pt = safePoint(h.at.longitude, h.at.latitude);
        if (pt == null) continue;
        opts.add(mapbox.PointAnnotationOptions(
          geometry: pt,
          image: bytes,
          // Rasterised at the device's ratio: 1.0 = its 38×42 pt, sharp.
          iconSize: 1.0,
          // Standing ON its spot, like the lights and stops.
          iconAnchor: mapbox.IconAnchor.BOTTOM,
        ));
      }
      // Checked right before the create: a newer draw already sent its
      // deleteAll after this point, so nothing is left doubled.
      if (opts.isEmpty || seq != _seq || !identical(mgr, _mgr)) return;
      await mgr.createMulti(opts).timeout(_ipcTimeout);
    } catch (e) {
      debugPrint('[NavHazards] draw failed: $e');
      _drawnSig = ''; // a later trim draws again
      _failedAt = DateTime.now();
    }
  }
}
