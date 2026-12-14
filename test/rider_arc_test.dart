import 'dart:io';

import 'package:cruise_app/map/rider_arc.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:flutter_test/flutter_test.dart';

/// The dashed gold arc from the driver's arrow to the rider with the
/// distance (owner 2026-12-12 proposal, built 2026-12-14).
void main() {
  // A pickup on SE 17th St, Fort Lauderdale; the rider 60 m to the east.
  const car = LatLng(26.100336, -80.136599);
  final rider = LatLng(26.100336, -80.136599 + 60 / (111320 * 0.8980));

  test('the arc runs from the car to the rider and bows out to the left', () {
    final pts = RiderArc.arcPoints(car, rider)!;
    expect(pts, hasLength(41));
    expect(RiderArc.metersBetween(pts.first, car), lessThan(0.01));
    expect(RiderArc.metersBetween(pts.last, rider), lessThan(0.01));
    // Car -> rider points east, so "left" is north: the middle sits north
    // of the straight line, ~bulge/2 of the distance (quadratic curve).
    final mid = pts[20];
    final northM = (mid.latitude - car.latitude) * 110540;
    expect(northM, closeTo(60 * RiderArc.bulge / 2, 1.0));
  });

  test('no arc when she is at the car', () {
    final close = LatLng(car.latitude + 5 / 110540, car.longitude);
    expect(RiderArc.arcPoints(car, close), isNull);
  });

  test('distance in feet up close, miles beyond 1,000 ft', () {
    expect(RiderArc.distanceLabel(12.2), '40 ft');
    expect(RiderArc.distanceLabel(60), '200 ft');
    expect(RiderArc.distanceLabel(300), '980 ft');
    expect(RiderArc.distanceLabel(320), '0.2 mi');
    expect(RiderArc.distanceLabel(480), '0.3 mi');
  });

  test('one source with the line and the label point', () {
    final json = RiderArc.geoJson(RiderArc.arcPoints(car, rider)!, '200 ft');
    expect(json, contains('"LineString"'));
    expect(json, contains('"Point"'));
    expect(json, contains('"label":"200 ft"'));
  });

  test('the navigation draws it on the pickup leg, from the drawn arrow', () {
    final src = File('lib/screens/driver/driver_nav_view.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(src, contains('final RiderArc _riderArc = RiderArc();'));
    expect(src, contains('final live = widget.toPickup &&'));
    expect(src, contains('now.difference(fixAt).inSeconds <= 30'));
    expect(src, contains('_renderPos?.latitude ?? _dot.lat'));
    // Every frame of the arrow and of the rider, and once a second parked.
    expect(src, contains('_chaseFrame(dt);\n    _syncRiderArc();'));
    expect(src, contains('_updateRiderAnnotation();\n    _syncRiderArc();'));
    expect(src, contains('_syncRiderArc(force: true);'));
    // A new surface forgets it like the route line.
    expect(src, contains('_routeLine.forget();\n        _riderArc.forget();'));
  });
}
