import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// The rider's gold dot on the driver-arrived mini map IS the phone's fix
// (2026-09-17). Owner 2026-12-11: "no está marcando la ubicación real del
// rider". It was held while the raw speed read under 0.6 m/s — and Android
// writes 0.0 when it did not measure a speed (regla #32), so the dot froze
// on the first fix while the rider walked.
void main() {
  test('the arrival dot reads the MEASURED speed, never the raw one', () {
    final src =
        File('lib/screens/rider_confirm_pickup_screen.dart').readAsStringSync();
    expect(src, contains('final spd = measuredSpeedMps(pos);'));
    expect(src, isNot(contains('pos.speed.isFinite && pos.speed >= 0')));
  });
}
