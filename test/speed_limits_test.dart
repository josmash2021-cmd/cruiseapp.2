import 'dart:io';

import 'package:cruise_app/map/speed_limits.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:flutter_test/flutter_test.dart';

/// Owner 2026-12-11: "quiero que arriba de las mph aparezca el speed limit
/// si hay o como funciona en Lyft". Mapbox already answered `maxspeed` on
/// every route — in km/h, even in Florida — and nothing read it.
void main() {
  test('Mapbox km/h become the posted mph sign', () {
    // The real answers for E Hallandale Beach Blvd, Gulfstream Way and
    // Federal Hwy (2026-12-11).
    expect(SpeedLimits.toMph({'unit': 'km/h', 'speed': 56}), 35);
    expect(SpeedLimits.toMph({'unit': 'km/h', 'speed': 48}), 30);
    expect(SpeedLimits.toMph({'unit': 'km/h', 'speed': 72}), 45);
    expect(SpeedLimits.toMph({'unit': 'mph', 'speed': 25}), 25);
    expect(SpeedLimits.toMph({'unknown': true}), isNull);
    expect(SpeedLimits.toMph({'none': true}), isNull);
    expect(SpeedLimits.toMph(null), isNull);
  });

  Map<String, dynamic> route(List<List<double>> coords, List<Object> ms) => {
        'geometry': {'coordinates': coords},
        'legs': [
          {
            'annotation': {'maxspeed': ms}
          }
        ],
      };

  test('each segment carries its limit; unknown streets carry none', () {
    final r = SpeedLimits.fromMapboxRoute(route([
      [-80.1361, 25.98585],
      [-80.1384, 25.98581], // E Hallandale Beach Blvd, westbound
      [-80.1388, 25.9840], // Gulfstream Way
      [-80.1399, 25.9830],
    ], [
      {'unit': 'km/h', 'speed': 56},
      {'unit': 'km/h', 'speed': 48},
      {'unknown': true},
    ]));
    expect(r.isEmpty, isFalse);
    expect(r.at(const LatLng(25.98586, -80.1372)), 35);
    expect(r.at(const LatLng(25.9850, -80.13858)), 30);
    expect(r.at(const LatLng(25.98345, -80.13935)), isNull,
        reason: 'unknown = no sign, never a guess');
    expect(r.at(const LatLng(25.9890, -80.1372)), isNull,
        reason: 'a car on another street gets no sign from this route');
  });

  test('legs that do not line up with the line give no limits', () {
    final r = SpeedLimits.fromMapboxRoute(route([
      [-80.1361, 25.98585],
      [-80.1384, 25.98581],
    ], [
      {'unit': 'km/h', 'speed': 56},
      {'unit': 'km/h', 'speed': 56},
    ]));
    expect(r.isEmpty, isTrue);
    expect(SpeedLimits.fromMapboxRoute(const {}).isEmpty, isTrue);
  });

  test('red only when really over (more than 2 mph)', () {
    expect(SpeedLimits.speeding(35, 35), isFalse);
    expect(SpeedLimits.speeding(37, 35), isFalse);
    expect(SpeedLimits.speeding(38, 35), isTrue);
    expect(SpeedLimits.speeding(80, null), isFalse);
  });

  test('the nav shows the sign above the mph and reads the route answer', () {
    final v = File('lib/screens/driver/driver_nav_view.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    final box = v.substring(v.indexOf('Widget _buildSpeedBox() {'));
    final sign = box.indexOf('_SpeedLimitSign(mph: limit)');
    final mph = box.indexOf('        speedBox,');
    expect(sign, isNonNegative);
    expect(mph, greaterThan(sign), reason: 'the sign sits ABOVE the speed');
    expect(v, contains('_limits = result.speedLimits;'));
    expect(v, contains('final limit = _limits.at(fixLL);'));
    expect(v, contains('color: over ? _speedingRed : kNavGold,'));
    final dir = File('lib/services/directions_service.dart').readAsStringSync();
    expect(dir, contains('speedLimits: SpeedLimits.fromMapboxRoute(route),'));
    expect(dir, contains('annotations=maxspeed'));
  });
}
