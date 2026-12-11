// The rider's note on the driver's offer (owner 2026-12-10): the driver
// reads "Estoy en la puerta principal" before accepting, not only after.
import 'dart:io';

import 'package:cruise_app/utils/trip_notes.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test("only the rider's words, never the bookkeeping", () {
    expect(riderNoteFrom('Estoy en la puerta principal'), 'Estoy en la puerta principal');
    expect(
        riderNoteFrom('Stop: AutoZone\nFlight: AA 123\nPortón azul\n'
            'Wait started: 2026-12-10T10:00:00Z\nWeb booking — Ana'),
        'Flight: AA 123\nPortón azul');
    expect(riderNoteFrom(null), '');
    expect(riderNoteFrom('  \n '), '');
  });

  test('the offer card shows it under the route', () {
    final src = File('lib/screens/driver/driver_online_widgets.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(src, contains("note: riderNoteFrom(offer['notes']),"));
    expect(src, contains("key: const ValueKey('offer-rider-note'),"));
  });
}
