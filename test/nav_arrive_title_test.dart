// Owner 2026-12-12 (real render of the whole trip): right after the pickup
// the turn box read Mapbox's arrival text, "Ha llegado a su destino · 0.3
// mi" — past tense with the whole ride ahead (also 192 ft before a pickup).
// Until the driver is there the box says where he is going, like the guide
// list under it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final nav = File('lib/screens/driver/driver_nav_view.dart')
      .readAsStringSync()
      .replaceAll('\r\n', '\n');

  test('an upcoming arrival shows who and where, not "you have arrived"', () {
    final bar = nav.substring(nav.indexOf('Widget _buildManeuverBar('));
    final body = bar.substring(0, 2600);
    expect(body.contains("final arriveNext = !_endRouteVisible && _maneuverType == 'arrive';"),
        isTrue);
    expect(body.contains('s.navPickUpName(first)'), isTrue);
    expect(body.contains('s.navDropOffName(first)'), isTrue);
    expect(body.contains('!_endRouteVisible && !arriveNext && _instructionLabel.isNotEmpty'),
        isTrue,
        reason: "Mapbox's arrive instruction never reaches the box");
  });
}
