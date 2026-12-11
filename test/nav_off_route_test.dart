import 'dart:io';
import 'dart:math' as math;

import 'package:cruise_app/map/driver_road_lock.dart';
import 'package:cruise_app/map/nav_off_route.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:cruise_app/services/directions_service.dart';
import 'package:cruise_app/utils/route_splice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';

/// Owner 2026-12-11: "como debería redireccionar ya que al parecer se
/// tarda". A missed turn left the arrow pinned at the corner (the nearest
/// point of the old line) — turning down the street the driver did not
/// take — until the new route landed 3-4 s later. Real Mapbox geometry:
/// westbound on E Hallandale Beach Blvd, left onto Gulfstream Way.
void main() {
  const route = [
    LatLng(25.98585, -80.136099),
    LatLng(25.985847, -80.136289),
    LatLng(25.98584, -80.13666),
    LatLng(25.985838, -80.136748),
    LatLng(25.985835, -80.136941),
    LatLng(25.985831, -80.137163),
    LatLng(25.98583, -80.137236),
    LatLng(25.985827, -80.137424),
    LatLng(25.985822, -80.137713),
    LatLng(25.985822, -80.137762),
    LatLng(25.985821, -80.137788),
    LatLng(25.985819, -80.13782),
    LatLng(25.985818, -80.137899),
    LatLng(25.985811, -80.138353), // the corner: left onto Gulfstream Way
    LatLng(25.985644, -80.138457),
    LatLng(25.985438, -80.138458),
    LatLng(25.98526, -80.138499),
    LatLng(25.984847, -80.138671),
    LatLng(25.984617, -80.138786),
    LatLng(25.984495, -80.138873),
    LatLng(25.984317, -80.139036),
    LatLng(25.984231, -80.13914),
    LatLng(25.983757, -80.139902),
  ];
  const corner = LatLng(25.985811, -80.138353);

  LatLng move(LatLng from, double bearingDeg, double m) {
    final b = bearingDeg * math.pi / 180;
    return LatLng(
      from.latitude + m * math.cos(b) / 110540.0,
      from.longitude +
          m * math.sin(b) / (111320.0 * math.cos(from.latitude * math.pi / 180)),
    );
  }

  double bearing(LatLng a, LatLng b) =>
      (Geolocator.bearingBetween(
                  a.latitude, a.longitude, b.latitude, b.longitude) +
              360) %
          360;

  bool left(LatLng p, double course, {double speed = 13, double acc = 5}) {
    final lock = DriverRoadLock();
    final snapped = lock.project(route, p, speedMps: speed).point!;
    return NavOffRoute.leftTheRoute(
      distM: RouteSplice.distanceToPolylineM(route, p),
      course: course,
      way: NavOffRoute.routeWayAt(route, snapped),
      speedMps: speed,
      accuracyM: acc,
    );
  }

  test('going straight past the turn lets go of the line within ~20 m', () {
    final westbound = bearing(route[11], corner);
    double? firstAt;
    for (var d = 0.0; d <= 40; d += 1) {
      if (left(move(corner, westbound, d), westbound)) {
        firstAt = d;
        break;
      }
    }
    // The old rule: 25 m from the LINE (Gulfstream Way bends back toward a
    // westbound car) and then another 600 ms of fixes.
    double? oldAt;
    for (var d = 0.0; d <= 60; d += 1) {
      if (RouteSplice.distanceToPolylineM(route, move(corner, westbound, d)) >
          25) {
        oldAt = d;
        break;
      }
    }
    expect(firstAt, isNotNull);
    expect(oldAt, isNotNull);
    expect(firstAt!, lessThanOrEqualTo(22));
    expect(firstAt, greaterThanOrEqualTo(NavOffRoute.detachM));
    expect(oldAt! - firstAt, greaterThanOrEqualTo(5),
        reason: 'old: $oldAt m past the corner (+ a 600 ms hold), new: $firstAt m');
  });

  test('a car that follows the route never lets go, GPS noise and all', () {
    // Every 4 m along the line, the fix thrown up to 15 m to either side,
    // the course along the road it is really on (± 8°).
    var flip = 1.0;
    for (var s = 0.0; s < 480; s += 4) {
      final on = RouteSplice.pointAlong(route, route.first, s);
      if (on == null) break;
      final ahead = RouteSplice.pointAlong(route, route.first, s + 6);
      if (ahead == null) break;
      final way = bearing(on.$1, ahead.$1);
      final noisy = move(on.$1, way + 90 * flip, 15);
      flip = -flip;
      expect(left(noisy, way + 8 * flip, acc: 15), isFalse,
          reason: 'at $s m along the route');
    }
  });

  test('a bad fix never lets go, nor a car at a crawl', () {
    final westbound = bearing(route[11], corner);
    final p = move(corner, westbound, 30);
    expect(left(p, westbound), isTrue);
    expect(left(p, westbound, acc: 40), isFalse, reason: 'accuracy 40 m');
    expect(left(p, westbound, speed: 1.5), isFalse, reason: 'crawling');
  });

  test('back on the line going its way = riding it again', () {
    expect(
        NavOffRoute.backOnRoute(distM: 6, course: 180, way: 190), isTrue);
    expect(NavOffRoute.backOnRoute(distM: 6, course: 0, way: 180), isFalse,
        reason: 'on the line but against it');
    expect(NavOffRoute.backOnRoute(distM: 14, course: 180, way: 180), isFalse);
  });

  test('the reroute leaves the way the car is going (Mapbox bearings)', () {
    expect(DirectionsService.mapboxBearingsParam(270, 2), '&bearings=270,45;');
    expect(DirectionsService.mapboxBearingsParam(-90, 3), '&bearings=270,45;;');
    expect(DirectionsService.mapboxBearingsParam(null, 2), '');
    expect(DirectionsService.mapboxBearingsParam(double.nan, 2), '');
  });

  test('the nav view lets the arrow follow the car while off the line', () {
    final v = File('lib/screens/driver/driver_nav_view.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(v, contains('final display = _offRouteDetached ? fixLL : snapped;'));
    expect(v, contains('if (lat != null && lng != null && _offRouteDetached) {'),
        reason: 'the per-frame tick does not snap it back nor eat the line');
    expect(v, contains('_speedMps >= NavOffRoute.minSpeedMps'));
    expect(v, contains('? _courseDeg'), reason: 'the reroute carries the heading');
    expect(v, contains('// A fresh line starts under the car: the arrow rides it again.\n    _offRouteDetached = false;'));
    expect(v, contains('_offRouteDetached = true;\n      unawaited(_fetchRoute(kind: _RouteFetchKind.reroute, origin: pos));'),
        reason: 'the plain 25 m rule lets go too');
  });
}
