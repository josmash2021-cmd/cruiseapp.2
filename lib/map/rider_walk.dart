import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import '../models/lat_lng.dart';

/// What the rider is doing, as the driver's navigation tells it while he
/// drives up to the pickup and waits there (owner 2026-12-25, drawing
/// https://claude.ai/artifact/NzycarZmjaC8cBfVjxwZUK, "perfecto, me gusta,
/// ármalo").
enum RiderWalkState {
  /// Walking toward the car.
  coming,

  /// Getting farther from the car.
  away,

  /// Not moving.
  still,

  /// At the car.
  atCar,
}

/// Reads the rider's state from her last positions. Fed every time the
/// drawn rider position is looked at; keeps ~8 s of samples.
class RiderWalkTracker {
  /// At the car within this many metres.
  static const double atCarM = 8;

  /// Moving away = this many metres farther than 4 s ago.
  static const double awayM = 3;

  /// Standing = moved less than this in the last 6 s.
  static const double stillM = 1.2;

  final List<({int ms, LatLng at, double distM})> _samples = [];

  void clear() => _samples.clear();

  /// A sample: where she is drawn, how far from the car, when.
  void add(LatLng at, double distM, int nowMs) {
    if (!distM.isFinite) return;
    if (_samples.isNotEmpty && nowMs - _samples.last.ms < 250) return;
    _samples.add((ms: nowMs, at: at, distM: distM));
    while (_samples.isNotEmpty && nowMs - _samples.first.ms > 8000) {
      _samples.removeAt(0);
    }
  }

  /// Where she was, oldest first — the short trail behind the dot.
  List<LatLng> trail() => [for (final s in _samples) s.at];

  static double metres(LatLng a, LatLng b) {
    final k = math.cos(a.latitude * math.pi / 180);
    final dx = (b.longitude - a.longitude) * 111320 * k;
    final dy = (b.latitude - a.latitude) * 110540;
    return math.sqrt(dx * dx + dy * dy);
  }

  RiderWalkState state() {
    if (_samples.isEmpty) return RiderWalkState.coming;
    final last = _samples.last;
    if (last.distM <= atCarM) return RiderWalkState.atCar;
    ({int ms, LatLng at, double distM})? ago(int ms) {
      for (final s in _samples) {
        if (last.ms - s.ms <= ms) return s;
      }
      return null;
    }

    // Standing needs most of the 6 s on record, so it never shows on the
    // first second of data.
    final six = ago(6000);
    if (six != null &&
        last.ms - six.ms >= 4500 &&
        metres(six.at, last.at) < stillM) {
      return RiderWalkState.still;
    }
    final four = ago(4000);
    if (four != null &&
        last.ms - four.ms >= 2000 &&
        last.distM - four.distM > awayM) {
      return RiderWalkState.away;
    }
    return RiderWalkState.coming;
  }
}

/// The rider on the driver's map: footsteps from where she is NOW to the
/// car, two rings that beat while her position keeps arriving, and a short
/// trail of where she walked. Style layers on one GeoJSON source — they
/// move with the map natively, one write per tick.
///
/// Owner decisions (same drawing): the footsteps always run from her
/// current place to the car, so they swing with her when she does not come
/// straight; the ones she has stepped on go; when she walks away or stands
/// still they dim and stop running; when she stands still the rings stop.
class RiderWalkLayer {
  static const String sourceId = 'cruise-rider-walk';
  static const String trailLayerId = 'cruise-rider-walk-trail';
  static const String ringLayerId = 'cruise-rider-walk-ring';
  static const String stepLayerId = 'cruise-rider-walk-step';
  static const String stepImageId = 'cruise-rider-walk-step-img';

  static const int _gold = 0xFFE8C547;

  /// The first footstep sits this far from the car, the last this far
  /// before her, and they are this far apart, left and right of the line.
  static const double firstStepM = 7;
  static const double lastStepGapM = 2.7;
  static const double stepM = 3;
  static const double stepSideM = 0.7;
  static const int maxSteps = 50;

  /// Farther than this it is not a walk to the car: nothing is drawn.
  static const double maxMeters = 500;

  static LatLng _offset(LatLng from, double eastM, double northM) => LatLng(
        from.latitude + northM / 110540,
        from.longitude +
            eastM / (111320 * math.cos(from.latitude * math.pi / 180)),
      );

  /// The features to draw at time [tSec].
  static List<Map<String, Object>> features({
    required LatLng car,
    required LatLng rider,
    required List<LatLng> trail,
    required double tSec,
    required RiderWalkState state,
  }) {
    final out = <Map<String, Object>>[];
    Map<String, Object> point(LatLng p, Map<String, Object> props) => {
          'type': 'Feature',
          'properties': props,
          'geometry': {
            'type': 'Point',
            'coordinates': [p.longitude, p.latitude],
          },
        };
    final dist = RiderWalkTracker.metres(car, rider);
    if (!dist.isFinite || dist > maxMeters) return out;
    final t = tSec.isFinite ? tSec : 0.0;

    // Where she walked: a few fading dots, newest brightest.
    final n = trail.length;
    for (var i = 0; i < n; i++) {
      if (RiderWalkTracker.metres(trail[i], rider) < 1.0) continue;
      final age = (n - i) / (n + 1);
      out.add(point(trail[i], {
        'kind': 'trail',
        'r': double.parse((3.2 - 2.0 * age).toStringAsFixed(2)),
        'o': double.parse((0.30 * (1 - age)).toStringAsFixed(2)),
      }));
    }

    // Footsteps, counted from the car so they stay put as she walks.
    final running = state == RiderWalkState.coming;
    if (state != RiderWalkState.atCar && dist > firstStepM + lastStepGapM + 1) {
      final k = math.cos(car.latitude * math.pi / 180);
      final ex = (rider.longitude - car.longitude) * 111320 * k / dist;
      final ny = (rider.latitude - car.latitude) * 110540 / dist;
      // She walks toward the car: the steps point that way.
      final bearing = (math.atan2(-ex, -ny) * 180 / math.pi + 360) % 360;
      var j = 0;
      for (var d = firstStepM;
          d < dist - lastStepGapM && j < maxSteps;
          d += stepM, j++) {
        final side = (j.isEven ? -1 : 1) * stepSideM;
        // (ex, ny) along the line; (-ny, ex) across it.
        final p = _offset(car, ex * d - ny * side, ny * d + ex * side);
        final wave = running ? 0.5 + 0.5 * math.sin(t * 5 - d / 3.6) : 0.15;
        final fadeIn = ((dist - lastStepGapM - d) / 3.2).clamp(0.0, 1.0);
        final dim = state == RiderWalkState.away ? 0.6 : 1.0;
        out.add(point(p, {
          'kind': 'step',
          'b': double.parse(bearing.toStringAsFixed(1)),
          'o': double.parse(
              ((0.30 + 0.5 * wave) * fadeIn * dim).toStringAsFixed(2)),
        }));
      }
    }

    // The rings beat while she moves or has arrived; standing, they stop.
    if (state != RiderWalkState.still) {
      for (final phase in const [0.0, 0.5]) {
        final f = ((t / 1.6) + phase) % 1;
        out.add(point(rider, {
          'kind': 'ring',
          'r': double.parse((12 + 34 * f).toStringAsFixed(1)),
          'o': double.parse((0.5 * (1 - f)).toStringAsFixed(2)),
        }));
      }
    }
    return out;
  }

  static String geoJson(List<Map<String, Object>> features) =>
      jsonEncode({'type': 'FeatureCollection', 'features': features});

  /// One footstep, pointing up: a small gold oval.
  static void paintStep(Canvas c) {
    c.drawOval(const Rect.fromLTWH(2.7, 1, 4.6, 8),
        Paint()..color = const Color(_gold));
  }

  /// The rider's dot: gold with a white ring, 27 pt across.
  static void paintDot(Canvas c) {
    const center = Offset(20, 20);
    c.drawCircle(
        center.translate(0, 1.5),
        13.5,
        Paint()
          ..color = const Color(0x99000000)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4));
    c.drawCircle(center, 13.5, Paint()..color = Colors.white);
    c.drawCircle(center, 10, Paint()..color = const Color(_gold));
  }

  static Future<Uint8List?> _png(
      double w, double h, void Function(Canvas) draw) async {
    try {
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      c.scale(2);
      draw(c);
      final img =
          await rec.endRecording().toImage((w * 2).round(), (h * 2).round());
      final bd = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      return bd?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }

  /// The dot's bitmap for the rider's point annotation (40 x 40 pt at 2x).
  static Future<Uint8List?> dotBytes() => _png(40, 40, paintDot);

  bool _shown = false;
  bool _busy = false;
  String? _pending;
  String? _pendingAbove;
  String? _last;

  bool get isShown => _shown;

  /// A reloaded style dropped the layers: the next [update] adds them.
  void forget() {
    _shown = false;
    _last = null;
  }

  /// Writes the features. Never queues: a newer set replaces one waiting.
  Future<void> update(mapbox.MapboxMap map,
      List<Map<String, Object>> features, String? above) async {
    final data = geoJson(features);
    // Nothing moved (she stands still, the car is parked): no write.
    if (_shown && data == _last && !_busy) return;
    _last = data;
    if (_busy) {
      _pending = data;
      _pendingAbove = above;
      return;
    }
    _busy = true;
    try {
      await _write(map, data, above);
      while (_pending != null) {
        final next = _pending!;
        final a = _pendingAbove ?? above;
        _pending = null;
        await _write(map, next, a);
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> hide(mapbox.MapboxMap map) async {
    if (!_shown) return;
    await update(map, const [], null);
    _shown = false;
  }

  Future<void> _write(mapbox.MapboxMap map, String data, String? above) async {
    final style = map.style;
    try {
      if (await style.styleSourceExists(sourceId)) {
        await style.setStyleSourceProperty(sourceId, 'data', data);
      } else {
        await style.addSource(mapbox.GeoJsonSource(id: sourceId, data: data));
      }
      if (!await style.styleLayerExists(stepLayerId)) {
        if (!await style.hasStyleImage(stepImageId)) {
          final png = await _png(10, 10, paintStep);
          if (png == null) return;
          await style.addStyleImage(
            stepImageId,
            2.0,
            mapbox.MbxImage(width: 20, height: 20, data: png),
            false,
            const [],
            const [],
            null,
          );
        }
        final pos = (above != null && await style.styleLayerExists(above))
            ? mapbox.LayerPosition(above: above)
            : null;
        Future<void> add(mapbox.Layer l) =>
            pos == null ? style.addLayer(l) : style.addLayerAt(l, pos);
        // Added in this order each one lands right above the route line:
        // steps on top, rings under them, the trail at the bottom.
        await add(mapbox.CircleLayer(
          id: trailLayerId,
          sourceId: sourceId,
          filter: const [
            '==',
            ['get', 'kind'],
            'trail'
          ],
          circleRadiusExpression: const ['get', 'r'],
          circleColor: 0xFFFFFFFF,
          circleOpacityExpression: const ['get', 'o'],
          circlePitchAlignment: mapbox.CirclePitchAlignment.MAP,
        ));
        await style.addLayerAt(
          mapbox.CircleLayer(
            id: ringLayerId,
            sourceId: sourceId,
            filter: const [
              '==',
              ['get', 'kind'],
              'ring'
            ],
            circleRadiusExpression: const ['get', 'r'],
            circleColor: _gold,
            circleOpacity: 0.0,
            circleStrokeColor: _gold,
            circleStrokeWidth: 2.0,
            circleStrokeOpacityExpression: const ['get', 'o'],
            circlePitchAlignment: mapbox.CirclePitchAlignment.MAP,
          ),
          mapbox.LayerPosition(above: trailLayerId),
        );
        await style.addLayerAt(
          mapbox.SymbolLayer(
            id: stepLayerId,
            sourceId: sourceId,
            filter: const [
              '==',
              ['get', 'kind'],
              'step'
            ],
            iconImage: stepImageId,
            iconRotateExpression: const ['get', 'b'],
            iconRotationAlignment: mapbox.IconRotationAlignment.MAP,
            iconPitchAlignment: mapbox.IconPitchAlignment.MAP,
            iconAllowOverlap: true,
            iconIgnorePlacement: true,
            iconOpacityExpression: const ['get', 'o'],
          ),
          mapbox.LayerPosition(above: ringLayerId),
        );
      }
      _shown = true;
    } catch (e) {
      debugPrint('[RiderWalk] write failed: $e');
    }
  }
}
