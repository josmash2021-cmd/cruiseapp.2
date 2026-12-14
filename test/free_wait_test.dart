import 'dart:io';

import 'package:cruise_app/utils/free_wait.dart';
import 'package:flutter_test/flutter_test.dart';

/// Owner 2026-12-14: the free wait at the pickup is 10 minutes on VIP — a
/// VIP airport trip too — and stays 5 on every other tier. The apps read it
/// from lib/utils/free_wait.dart; the server (backend/routers/trips.py
/// _free_wait_minutes) charges by it, so the two must say the same.
void main() {
  test('VIP gets 10 free minutes, whatever the spelling', () {
    for (final vip in [
      'vip', 'VIP', 'Vip', 'black', 'Black', 'luxury', 'Suburban', 'Cruise VIP',
    ]) {
      expect(freeWaitMinutesFor(vip), 10, reason: vip);
      expect(freeWaitSecondsFor(vip), 600, reason: vip);
    }
  });

  test('every other tier keeps 5 free minutes', () {
    for (final other in [
      'standard', 'Standard', 'comfort', 'Comfort', 'sedan', 'Sedan',
      'compact', 'electric_pro', 'premium', 'Premium', 'suv_xl', 'SUV XL',
      'Traverse', 'Ride', '', null,
    ]) {
      expect(freeWaitMinutesFor(other), 5, reason: '$other');
      expect(freeWaitSecondsFor(other), 300, reason: '$other');
    }
  });

  test('the stop keeps 5 minutes on every tier', () {
    expect(kStopFreeWaitMinutes, 5);
  });

  test('the server says the same numbers', () {
    final server = File('backend/routers/trips.py').readAsStringSync();
    expect(server.contains('_FREE_WAIT_MINUTES = $kFreeWaitMinutes\n') ||
        server.contains('_FREE_WAIT_MINUTES = $kFreeWaitMinutes\r\n'), isTrue);
    expect(server.contains('_VIP_FREE_WAIT_MINUTES = $kVipFreeWaitMinutes'),
        isTrue);
    expect(server.contains('"vip":      ($kVipFreeWaitMinutes, 1.00)'), isTrue);
  });

  test('the navigation wait bar and its no-show slider count the trip\'s own wait', () {
    final nav = File('lib/screens/driver/driver_nav_view.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(nav, contains('int get _waitTotalSecs => widget.freeWaitSecs'));
    expect(nav, isNot(contains('static const _waitTotalSecs = 300;')),
        reason: 'a fixed 5:00 unlocked the slider 5 min early on VIP (409)');
    final trip = File('lib/screens/driver/driver_trip_accept_screen.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(trip, contains('freeWaitSecs: _stopLegActive\n'
        '                  ? kStopFreeWaitMinutes * 60\n'
        '                  : freeWaitSecondsFor(widget.vehicleType),'));
  });
}
