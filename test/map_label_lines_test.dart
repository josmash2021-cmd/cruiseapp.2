// The map labels of the ride-selection page, option 2 (owner 2026-12-10,
// https://claude.ai/artifact/HhThMw3eW6Bzbi4f8mwARw): a business keeps its
// name (without its branch) over its street; a house puts its street over
// its city. The old one-line label was cut at "Crunch Fitness - Halla…".
import 'dart:io';

import 'package:cruise_app/utils/place_label.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('business: short name over its street', () {
    final l = mapLabelLines(
        'Crunch Fitness - Hallandale, 1761 E Hallandale Beach Blvd, Hallandale Beach, FL 33009, USA');
    expect(l.title, 'Crunch Fitness');
    expect(l.subtitle, '1761 E Hallandale Beach Blvd');
    expect(l.named, isTrue);
  });

  test('house: street over city, no name', () {
    final l = mapLabelLines('468 Golden Isles Dr, Hallandale Beach, FL 33009, USA');
    expect(l.title, '468 Golden Isles Dr');
    expect(l.subtitle, 'Hallandale Beach, FL');
    expect(l.named, isFalse);
  });

  test('«· ENTRADA» only for a business at its door; no 3D, no breathing', () {
    final src = File('lib/widgets/map/animated_map_label.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(src, contains("final door = lines.named && widget.doorText.isNotEmpty"));
    expect(src, isNot(contains('rotateY')));
    expect(src, isNot(contains('_breathCtl')));
    final widgets = File('lib/screens/ride_request_widgets.dart').readAsStringSync();
    expect(widgets, contains('? loc.entrancePin.toUpperCase()'));
  });
}
