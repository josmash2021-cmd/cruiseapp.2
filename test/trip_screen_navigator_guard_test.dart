// Rule 26: Navigator.of / ScaffoldMessenger.of / MediaQuery.of end in a `!`
// that crashes only in release when the screen is leaving. The trip screen
// called Navigator.of from the two 1.5 s timers that close a finished trip,
// from the poll and socket paths that leave a cancelled one, after awaits
// and inside .then — every one a crash right at the end of a ride
// (2026-12-12). maybeOf everywhere in this file.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the trip screen never calls Navigator.of(context)', () {
    final src = File('lib/screens/driver/driver_trip_accept_screen.dart')
        .readAsStringSync();
    expect(src.contains('Navigator.of(context)'), isFalse);
    expect('Navigator.maybeOf(context)?.pushAndRemoveUntil('.allMatches(src).length,
        greaterThanOrEqualTo(4),
        reason: 'both finish timers, the remote-cancel exit and the role check');
  });
}
