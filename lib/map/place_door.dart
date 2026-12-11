import 'dart:math' as math;

import '../models/lat_lng.dart';
import '../services/place_ranking.dart' show canonPlaceText;
import 'dest_building.dart';
import 'road_network.dart';

/// A drivable road from the map's own tiles, with its name and class.
class NamedRoad {
  const NamedRoad(this.name, this.cls, this.pts);
  final String name;
  final String cls;
  final List<LatLng> pts;
}

/// Where a car stops for a place (owner 2026-12-10, drawing
/// https://claude.ai/artifact/TbYGXDazi5Nn768gA5gWvQ).
///
/// Mapbox's `routable_points` is where an address meets the road network,
/// not its door: for Crunch Fitness (1761 E Hallandale Beach Blvd) it is the
/// service road on the SIDE, while the door is at the FRONT, the face that
/// looks at Hallandale Beach Blvd. The building is shared with OfficeMax, so
/// the door is in front of the gym's own part of the front, not its middle.
///
/// Everything here is plain geometry over what the map already drew
/// (building footprints and road lines): no network, no cost.
class PlaceDoor {
  PlaceDoor._();

  /// A road this close to the door spot is the stop; farther, the stop is
  /// a few metres out from the wall.
  static const double maxStopM = 35.0;

  /// The stop when no lane is near: this far out from the wall.
  static const double wallStepM = 5.0;

  /// Faces shorter than this are corners, never a front.
  static const double minFaceM = 3.0;

  /// Roads from rendered-feature GeoJSON maps: car classes only, with their
  /// `name` (empty when unnamed, like a parking lane). Malformed features
  /// are skipped, never thrown.
  static List<NamedRoad> parseRoads(Iterable<Object?> features) {
    final out = <NamedRoad>[];
    final seen = <String>{};
    for (final feat in features) {
      if (feat is! Map) continue;
      final props = feat['properties'];
      if (props is! Map) continue;
      final cls = props['class']?.toString() ?? '';
      if (!RoadNetwork.carClasses.contains(cls)) continue;
      final name = props['name']?.toString() ?? '';
      for (final line in RoadNetwork.parseFeatures([feat])) {
        // The same road comes back once per style layer that draws it.
        final key = '${line.length}:${line.first.latitude}:${line.first.longitude}';
        if (seen.add(key)) out.add(NamedRoad(name, cls, line));
      }
    }
    return out;
  }

  /// The street line of an address: its first part that starts with a
  /// house number, without the number — "Crunch Fitness - Hallandale, 1761
  /// E Hallandale Beach Blvd, …" → "E Hallandale Beach Blvd". Empty when
  /// the address has none.
  static String streetOf(String address) {
    for (final part in address.split(',')) {
      final m = RegExp(r'^\s*\d+[A-Za-z]?\s+(.+?)\s*$').firstMatch(part);
      if (m != null) return m.group(1)!;
    }
    return '';
  }

  /// The footprint that holds [p], or else the nearest one within [maxM].
  static List<LatLng>? buildingAt(
      List<List<LatLng>> footprints, LatLng p, {double maxM = 0}) {
    List<LatLng>? best;
    var bestD = double.infinity;
    for (final ring in footprints) {
      final d = DestBuilding.contains(ring, p)
          ? 0.0
          : DestBuilding.edgeDistanceM(ring, p);
      if (d < bestD) {
        bestD = d;
        best = ring;
      }
    }
    return bestD <= maxM ? best : null;
  }

  /// The stop in front of [place]'s own stretch of its building's front.
  /// Null when the map holds no building for it (a house without a
  /// footprint, tiles not drawn yet): the caller keeps what it has.
  static LatLng? frontDoor({
    required LatLng place,
    required String address,
    required List<List<LatLng>> footprints,
    required List<NamedRoad> roads,
  }) {
    final ring = buildingAt(footprints, place, maxM: 25);
    if (ring == null || ring.length < 4) return null;
    final f = _Frame(place);
    final pts = [for (final p in ring) f.xy(p)];
    final clockwise = _signedArea(pts) < 0;

    // The street of the address; with no match, every named road that is
    // not a parking lane stands in for it.
    final street = canonPlaceText(streetOf(address));
    var fronts = [
      for (final r in roads)
        if (street.isNotEmpty && canonPlaceText(r.name) == street) r
    ];
    if (fronts.isEmpty) {
      fronts = [
        for (final r in roads)
          if (r.name.isNotEmpty && r.cls != 'service') r
      ];
    }
    if (fronts.isEmpty) return null;
    final frontLines = [for (final r in fronts) [for (final p in r.pts) f.xy(p)]];

    // The face that looks at that street: the nearest one whose outside
    // points toward it.
    int? face;
    var faceD = double.infinity;
    for (var i = 0; i + 1 < pts.length; i++) {
      final a = pts[i], b = pts[i + 1];
      final len = _len(a, b);
      if (len < minFaceM) continue;
      final mid = _Pt((a.x + b.x) / 2, (a.y + b.y) / 2);
      final out = _outward(a, b, clockwise);
      final near = _nearestOnLines(mid, frontLines);
      if (near == null) continue;
      if ((near.x - mid.x) * out.x + (near.y - mid.y) * out.y <= 0) continue;
      final d = _len(mid, near);
      if (d < faceD) {
        faceD = d;
        face = i;
      }
    }
    if (face == null) return null;
    final a = pts[face], b = pts[face + 1];
    final out = _outward(a, b, clockwise);
    // In front of the place's own part of that face.
    final door = _project(_Pt(0, 0), a, b);
    return f.ll(_stopFor(door, out, roads, f));
  }

  /// The stop for any other building the pin fell on: in front of the face
  /// nearest to where it fell, on the lane outside that face.
  static LatLng? doorOf({
    required List<LatLng> ring,
    required LatLng near,
    required List<NamedRoad> roads,
  }) {
    if (ring.length < 4) return null;
    final f = _Frame(near);
    final pts = [for (final p in ring) f.xy(p)];
    final clockwise = _signedArea(pts) < 0;
    int? face;
    var faceD = double.infinity;
    _Pt? door;
    for (var i = 0; i + 1 < pts.length; i++) {
      if (_len(pts[i], pts[i + 1]) < minFaceM) continue;
      final q = _project(_Pt(0, 0), pts[i], pts[i + 1]);
      // The wall nearest to a lane, not just to the finger: a lane right
      // outside a face wins over a closer wall with nothing in front.
      final out = _outward(pts[i], pts[i + 1], clockwise);
      final lane = _laneOutside(q, out, roads, f);
      final d = _len(q, _Pt(0, 0)) + (lane == null ? maxStopM : _len(q, lane));
      if (d < faceD) {
        faceD = d;
        face = i;
        door = q;
      }
    }
    if (face == null || door == null) return null;
    return f.ll(_stopFor(
        door, _outward(pts[face], pts[face + 1], clockwise), roads, f));
  }

  // ── geometry in metres around a reference point ──

  static _Pt _stopFor(_Pt door, _Pt out, List<NamedRoad> roads, _Frame f) =>
      _laneOutside(door, out, roads, f) ??
      _Pt(door.x + out.x * wallStepM, door.y + out.y * wallStepM);

  /// The nearest drivable point within [maxStopM] of [door] on its outside
  /// (never a lane behind the wall).
  static _Pt? _laneOutside(_Pt door, _Pt out, List<NamedRoad> roads, _Frame f) {
    _Pt? best;
    var bestD = maxStopM;
    for (final r in roads) {
      final line = [for (final p in r.pts) f.xy(p)];
      for (var i = 0; i + 1 < line.length; i++) {
        final q = _project(door, line[i], line[i + 1]);
        if ((q.x - door.x) * out.x + (q.y - door.y) * out.y < 0.5) continue;
        final d = _len(q, door);
        if (d < bestD) {
          bestD = d;
          best = q;
        }
      }
    }
    return best;
  }

  static _Pt? _nearestOnLines(_Pt p, List<List<_Pt>> lines) {
    _Pt? best;
    var bestD = double.infinity;
    for (final line in lines) {
      for (var i = 0; i + 1 < line.length; i++) {
        final q = _project(p, line[i], line[i + 1]);
        final d = _len(q, p);
        if (d < bestD) {
          bestD = d;
          best = q;
        }
      }
    }
    return best;
  }

  static _Pt _project(_Pt p, _Pt a, _Pt b) {
    final dx = b.x - a.x, dy = b.y - a.y;
    final l2 = dx * dx + dy * dy;
    if (l2 == 0) return a;
    final t = (((p.x - a.x) * dx + (p.y - a.y) * dy) / l2).clamp(0.0, 1.0);
    return _Pt(a.x + dx * t, a.y + dy * t);
  }

  /// Unit normal of a→b pointing out of the ring.
  static _Pt _outward(_Pt a, _Pt b, bool clockwise) {
    final dx = b.x - a.x, dy = b.y - a.y;
    final l = math.sqrt(dx * dx + dy * dy);
    // Counter-clockwise ring: the outside is on the right of a→b.
    return clockwise ? _Pt(-dy / l, dx / l) : _Pt(dy / l, -dx / l);
  }

  static double _signedArea(List<_Pt> p) {
    var s = 0.0;
    for (var i = 0; i + 1 < p.length; i++) {
      s += p[i].x * p[i + 1].y - p[i + 1].x * p[i].y;
    }
    return s / 2;
  }

  static double _len(_Pt a, _Pt b) => math.sqrt(
      (a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
}

class _Pt {
  const _Pt(this.x, this.y);
  final double x;
  final double y;
}

/// Flat metres around [o]: x east, y north.
class _Frame {
  _Frame(this.o) : kx = 111320.0 * math.cos(o.latitude * math.pi / 180);
  final LatLng o;
  final double kx;
  static const double ky = 111320.0;
  _Pt xy(LatLng p) =>
      _Pt((p.longitude - o.longitude) * kx, (p.latitude - o.latitude) * ky);
  LatLng ll(_Pt p) => LatLng(o.latitude + p.y / ky, o.longitude + p.x / kx);
}
