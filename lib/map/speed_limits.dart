import 'dart:math' as math;

import '../models/lat_lng.dart';

/// The posted speed limit along a route (owner 2026-12-11, "que arriba de
/// las mph aparezca el speed limit si hay… como funciona en Lyft").
///
/// Mapbox Directions already answers `annotations=maxspeed` on every route
/// the app asks for — one entry per segment of the OVERVIEW geometry
/// (`{speed, unit}`, `{unknown: true}` or `{none: true}`), in km/h even in
/// the US — and nothing read it. [mph]`[i]` is the limit from [line]`[i]`
/// to [line]`[i + 1]`, null where the map does not know it. Unknown = no
/// sign at all: a guessed limit is worse than none.
class SpeedLimits {
  const SpeedLimits(this.line, this.mph);

  final List<LatLng> line;
  final List<int?> mph;

  static const SpeedLimits empty = SpeedLimits(<LatLng>[], <int?>[]);

  bool get isEmpty =>
      line.length < 2 || mph.length != line.length - 1 || !mph.any((m) => m != null);

  /// One maxspeed entry → mph, rounded to the posted number (56 km/h = 35).
  static int? toMph(Object? entry) {
    if (entry is! Map) return null;
    if (entry['unknown'] == true || entry['none'] == true) return null;
    final speed = entry['speed'];
    if (speed is! num || speed <= 0) return null;
    final unit = (entry['unit'] ?? 'km/h').toString().toLowerCase();
    final mph = unit.contains('mph') ? speed.toDouble() : speed / 1.609344;
    // Posted US limits are multiples of 5: 56 km/h is a 35 sign.
    final r = (mph / 5).round() * 5;
    return r > 0 ? r : null;
  }

  /// From one Mapbox route object: the overview line and every leg's
  /// maxspeed, joined. Empty when they do not line up (legs share their
  /// junction point, so the entries are one fewer than the points).
  static SpeedLimits fromMapboxRoute(Map<String, dynamic> route) {
    try {
      final coords = route['geometry']?['coordinates'] as List?;
      final legs = route['legs'] as List?;
      if (coords == null || coords.length < 2 || legs == null) return empty;
      final mph = <int?>[];
      for (final leg in legs) {
        final ms = (leg as Map)['annotation']?['maxspeed'] as List?;
        if (ms == null) return empty;
        mph.addAll(ms.map(toMph));
      }
      if (mph.length != coords.length - 1) return empty;
      final line = [
        for (final c in coords)
          LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
      ];
      final out = SpeedLimits(line, mph);
      return out.isEmpty ? empty : out;
    } catch (_) {
      return empty;
    }
  }

  /// The limit where [p] is: the segment nearest to it, if within [maxM]
  /// (a car on another street gets no sign from this route).
  int? at(LatLng p, {double maxM = 25}) {
    if (isEmpty) return null;
    final cosLat = math.cos(p.latitude * math.pi / 180);
    var best = double.infinity;
    var bestI = -1;
    for (var i = 0; i < line.length - 1; i++) {
      final a = line[i];
      final b = line[i + 1];
      final ax = (a.longitude - p.longitude) * 111320.0 * cosLat;
      final ay = (a.latitude - p.latitude) * 110540.0;
      final bx = (b.longitude - p.longitude) * 111320.0 * cosLat;
      final by = (b.latitude - p.latitude) * 110540.0;
      final dx = bx - ax;
      final dy = by - ay;
      final len2 = dx * dx + dy * dy;
      var t = len2 < 1e-9 ? 0.0 : -(ax * dx + ay * dy) / len2;
      t = t.clamp(0.0, 1.0);
      final qx = ax + t * dx;
      final qy = ay + t * dy;
      final d = qx * qx + qy * qy;
      if (d < best) {
        best = d;
        bestI = i;
      }
    }
    if (bestI < 0 || math.sqrt(best) > maxM) return null;
    return mph[bestI];
  }

  /// Over the limit enough to show it (the number turns red): more than
  /// 2 mph over — a car AT the limit never flickers red.
  static bool speeding(int mph, int? limit) => limit != null && mph > limit + 2;
}
