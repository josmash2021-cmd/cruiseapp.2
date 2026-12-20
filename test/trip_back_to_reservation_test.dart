// Owner 2026-12-20: a ride opened and then put back as a reservation stayed
// on the driver's screen until the app was closed and opened again — "debería
// automáticamente, sin cerrar y abrir la app, ya actualizarse" (rule #93).
import 'dart:io';

import 'package:cruise_app/utils/reservation_status.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a reservation held for later is not a ride on the road', () {
    for (final s in ['scheduled', 'scheduled_accepted', 'scheduled_active', ' Scheduled_Accepted ']) {
      expect(isReservationHeldStatus(s), isTrue, reason: s);
    }
    for (final s in ['accepted', 'driver_en_route', 'arrived', 'in_trip', 'completed', 'cancelled', 'requested', '', null]) {
      expect(isReservationHeldStatus(s), isFalse, reason: '$s');
    }
  });

  test('the trip screen leaves on its own, after two server answers', () {
    final src = File('lib/screens/driver/driver_trip_accept_screen.dart').readAsStringSync();
    final at = src.indexOf('} else if (isReservationHeldStatus(status)) {');
    expect(at, greaterThan(0));
    final branch = src.substring(at, at + 1100);
    expect(branch, contains('await ApiService.getTrip(widget.tripId)'), reason: 'a second read');
    expect(branch, contains("isReservationHeldStatus(again['status'])"));
    expect(branch, contains('_exitBackToReservation()'));
    expect(src, contains("nav.pop('back_to_reservation')"));
  });

  test('the map lets the trip go, with no cancelled notice', () {
    final ctrl = File('lib/screens/driver/driver_online_controller.dart').readAsStringSync();
    final at = ctrl.indexOf("result == 'back_to_reservation'");
    expect(at, greaterThan(0));
    final branch = ctrl.substring(at, at + 700);
    expect(branch, contains('_activeTripData = null'));
    expect(branch, contains('_resetToSearchingOnRemoteCancel(notice: false)'));
    final off = File('lib/screens/driver/driver_online_offline.dart').readAsStringSync();
    expect(off, contains('isReservationHeldStatus(status)'),
        reason: 'a held trip that is a reservation again stops being resumed');
  });
}
