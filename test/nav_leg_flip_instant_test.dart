// Owner 2026-12-12: "cuando el conductor mete el código se tarda, hay como
// un delay para que empiece la navegación hacia el dropoff".
//
// After "Desliza para recoger" the leg flipped 300 ms late, and the new leg
// kept only the LINE of the next-leg prefetch: its turns, minutes, speed
// limits and signs waited on a fresh fetch. The prefetch now seeds all of it
// and the live-traffic refresh runs behind the scenes.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

String _body(String src, String signature) {
  final start = src.indexOf(signature);
  expect(start, isNonNegative, reason: 'missing: $signature');
  // The body brace: after the parameter list (named params use braces).
  final open = src.indexOf('{', src.indexOf(')', start));
  var depth = 0;
  for (var i = open; i < src.length; i++) {
    if (src[i] == '{') depth++;
    if (src[i] == '}') {
      depth--;
      if (depth == 0) return src.substring(start, i + 1);
    }
  }
  fail('unbalanced: $signature');
}

void main() {
  final nav = _read('lib/screens/driver/driver_nav_view.dart');
  final trip = _read('lib/screens/driver/driver_trip_accept_screen.dart');

  test('the next-leg prefetch keeps the whole answer, not just the line', () {
    final load = _body(nav, 'Future<void> _loadNextLeg(');
    expect(load.contains('_nextLegPts = pts;\n    _nextLegRoute = result;'),
        isTrue);
    expect(load.contains('_nextLegPts = [];\n      _nextLegRoute = null;'),
        isTrue,
        reason: 'no next leg = nothing left to seed from');
  });

  test('the flip seeds turns, limits and signs from that same answer', () {
    final flip = _body(nav, 'void _onDestinationChanged()');
    expect(flip.contains('identical(nr.points, next)'), isTrue,
        reason: 'only the answer the seeded line came from');
    expect(flip.contains('_navProgress = NavProgress(nr.steps);'), isTrue);
    expect(flip.contains('_limits = nr.speedLimits;'), isTrue);
    expect(
        flip.contains(
            '_setRouteFurniture(nr.furniture, crossings: nr.crossings);'),
        isTrue);
    // Seeded: no fetch in the way; the traffic refresh runs behind.
    final seeded = flip.indexOf('if (seededSteps) {');
    expect(seeded, isNonNegative);
    final branch = flip.substring(seeded);
    expect(
        branch.indexOf('_updateManeuvers(_driverLatLng());') <
            branch.indexOf('_fetchRoute(kind: _RouteFetchKind.backgroundFill)'),
        isTrue);
    expect(branch.contains('} else {\n      unawaited(_loadRoute());\n    }'),
        isTrue,
        reason: 'without a seeded plan the old fetch path is unchanged');
  });

  test('in the navigation the leg flips at once after the slide', () {
    final start = _body(trip, 'void _startRideConfirmed()');
    expect(
        start.contains(
            '_navMode ? Duration.zero : const Duration(milliseconds: 300)'),
        isTrue);
  });
}
