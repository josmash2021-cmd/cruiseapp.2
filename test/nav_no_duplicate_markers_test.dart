// Owner 2026-12-12: "quiero ver si el driver ve dónde está el pasajero… no
// tenga un duplicado de flecha o de la ubicación del pasajero".
//
// Rule 17 in the navigation: a Mapbox delete/update by handle can fail
// silently, and a create that timed out can still land. The arrow and the
// rider's pin each live in a manager of their own, so every removal and every
// fresh create goes through deleteAll — never a second marker left behind.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');

String _body(String src, String signature) {
  final start = src.indexOf(signature);
  expect(start, isNonNegative, reason: 'missing: $signature');
  final open = src.indexOf('{', src.indexOf(')', start));
  var depth = 0;
  for (var i = open; i < src.length; i++) {
    if (src[i] == '{') depth++;
    if (src[i] == '}' && --depth == 0) return src.substring(start, i + 1);
  }
  fail('unbalanced: $signature');
}

void main() {
  final nav = _read('lib/screens/driver/driver_nav_view.dart');

  test('the native arrow is removed with deleteAll, ghosts are swept', () {
    final del = _body(nav, 'void _deleteNativeArrow()');
    expect(del.contains('mgr.deleteAll()'), isTrue);
    expect(del.contains('mgr.delete(annot)'), isFalse,
        reason: 'a delete by handle that fails leaves a second arrow');
    final dog = _body(nav, 'void _startArrowWatchdog()');
    expect(dog.contains('if (_nativeArrowMaybeLeft) _deleteNativeArrow();'),
        isTrue,
        reason: 'a create that timed out may land while the overlay draws');
    expect(nav.contains('_driverAnnot = null;\n      _nativeArrowMaybeLeft = true;'),
        isTrue);
  });

  test("the rider's pin is never created next to an old one", () {
    final pin = _body(nav, 'Future<void> _updateRiderAnnotation()');
    final wipe = pin.indexOf('await mgr.deleteAll();');
    final create = pin.indexOf('await mgr.create(');
    expect(wipe, isNonNegative);
    expect(wipe < create, isTrue);
    // The leg flip clears every rider pin, not just the handle held.
    expect(nav.contains('if (mgr != null) mgr.deleteAll().catchError((Object _) {});'),
        isTrue);
  });
}
