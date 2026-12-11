// Crashlytics 9c095e… (owner 2026-12-10, 19 crashes on 1.1.8 (759), seen
// since 1.1.2): _RiderConfirmPickupScreenState._acceptDriverFix — "Null
// check operator used on a null value". The driver's FIRST fix has no
// previous one, so it counts as "moved" (distance = infinity), and without a
// bearing from the phone the code took `prev!.latitude` from a null prev.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the first driver fix never asserts a previous one', () {
    final src = File('lib/screens/rider_confirm_pickup_screen.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    final body = src.substring(src.indexOf('  void _acceptDriverFix('),
        src.indexOf('  LatLng? _snapToRoad('));
    expect(body, isNot(contains('prev!')));
    expect(body, contains('(prev == null\n              ? null'));
  });
}
