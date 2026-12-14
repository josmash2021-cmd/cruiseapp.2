// RouteSplice.pointBehind (2026-12-12): the nav aim's chord starts behind
// the arrow — it must walk back along the line and clamp at its start.
import 'package:cruise_app/models/lat_lng.dart';
import 'package:cruise_app/utils/route_splice.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // An L: 100 m north, then 100 m east (Hallandale latitude).
  const a = LatLng(25.9800, -80.1400);
  const b = LatLng(25.980900, -80.1400);
  const c = LatLng(25.980900, -80.139000);
  final line = [a, b, c];

  test('walks back across a vertex', () {
    // 20 m past the corner going east; 50 m back = 30 m south of the corner.
    final from = LatLng(b.latitude, b.longitude + 20 / 100000);
    final p = RouteSplice.pointBehind(line, from, 50)!;
    expect(p.longitude, closeTo(b.longitude, 1e-6));
    expect(RouteSplice.haversineM(p, b), closeTo(30, 1.5));
  });

  test('clamps at the start of the line', () {
    final from = LatLng(a.latitude + 10 / 111000, a.longitude);
    final p = RouteSplice.pointBehind(line, from, 500)!;
    expect(RouteSplice.haversineM(p, a), lessThan(0.5));
  });

  test('zero metres is the projection itself', () {
    final from = LatLng(a.latitude + 40 / 111000, a.longitude + 3 / 100000);
    final p = RouteSplice.pointBehind(line, from, 0)!;
    expect(p.longitude, closeTo(a.longitude, 1e-6));
  });
}
