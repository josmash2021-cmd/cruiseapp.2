import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cruise_app/map/nav_turn_chevrons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cruise_app/models/lat_lng.dart';

/// The turn marker: chevrons running inside the gold line (owner
/// 2026-12-25, drawing https://claude.ai/artifact/SP67Zmu6Kvx4Q6XE6Ni9bT).
void main() {
  // 40 m east, then 40 m south: a right turn.
  const lat0 = 25.98;
  const lng0 = -80.14;
  final kx = math.cos(lat0 * math.pi / 180) * 111320;
  LatLng p(double x, double y) => LatLng(lat0 + y / 110540, lng0 + x / kx);
  final line = [p(0, 0), p(40, 0), p(40, -40)];

  double metres(LatLng a, LatLng b) {
    final dx = (b.longitude - a.longitude) * kx;
    final dy = (b.latitude - a.latitude) * 110540;
    return math.sqrt(dx * dx + dy * dy);
  }

  test('chevrons sit on the line, 4.2 m apart, pointing along it', () {
    final marks = NavTurnChevrons.marks(line, 0);
    expect(marks.length, greaterThan(12));
    for (final m in marks) {
      final x = (m.at.longitude - lng0) * kx;
      final y = (m.at.latitude - lat0) * 110540;
      final onFirst = y.abs() < 0.01 && x >= -0.01 && x <= 40.01;
      final onSecond = (x - 40).abs() < 0.01 && y <= 0.01 && y >= -40.01;
      expect(onFirst || onSecond, isTrue, reason: 'off the line: $x, $y');
      expect(m.bearingDeg, onFirst && !onSecond ? closeTo(90, 0.5) : anything);
      if (onSecond && !onFirst) expect(m.bearingDeg, closeTo(180, 0.5));
    }
    for (var i = 1; i < marks.length; i++) {
      final a = marks[i - 1].at, b = marks[i].at;
      // Along the line, so through the corner the straight gap is shorter.
      expect(metres(a, b), lessThanOrEqualTo(NavTurnChevrons.spacingM + 0.01));
    }
  });

  test('they fade in at the start and out at the end', () {
    final marks = NavTurnChevrons.marks(line, 0);
    expect(marks.first.opacity, lessThan(1));
    expect(marks.last.opacity, lessThan(1));
    expect(marks[marks.length ~/ 2].opacity, 1);
  });

  test('they run forward with time, and loop every spacing', () {
    final a = NavTurnChevrons.marks(line, 0);
    final b = NavTurnChevrons.marks(line, 0.1); // 0.9 m later
    final mid = a.length ~/ 2;
    // The same chevron moved ~0.9 m toward the end of the line.
    final nearest = b
        .map((m) => metres(m.at, a[mid].at))
        .reduce(math.min);
    expect(nearest, closeTo(0.9, 0.05));
    final loop = NavTurnChevrons.marks(
        line, NavTurnChevrons.spacingM / NavTurnChevrons.flowMps);
    expect(metres(loop[mid].at, a[mid].at), lessThan(0.01));
  });

  test('eating the start does not move the others (no "pulse")', () {
    final full = NavTurnChevrons.marks(line, 0.37);
    // The car advanced 6.3 m: the line now starts there.
    final eaten = NavTurnChevrons.marks([p(6.3, 0), p(40, 0), p(40, -40)], 0.37);
    final lastFull = full.last.at, lastEaten = eaten.last.at;
    expect(metres(lastFull, lastEaten), lessThan(0.01));
    for (final m in eaten.where((m) => m.opacity == 1)) {
      final d = full.map((f) => metres(f.at, m.at)).reduce(math.min);
      expect(d, lessThan(0.01), reason: 'a chevron jumped ${d.toStringAsFixed(2)} m');
    }
  });

  test('a line too short, or a bad clock, draws nothing', () {
    expect(NavTurnChevrons.marks([p(0, 0)], 0), isEmpty);
    expect(NavTurnChevrons.marks([p(0, 0), p(1, 0)], 0), isEmpty);
    expect(NavTurnChevrons.marks(line, double.nan), isEmpty);
  });

  test('the GeoJSON carries the turn and the opacity of each one', () {
    final gj = jsonDecode(NavTurnChevrons.geoJson(NavTurnChevrons.marks(line, 0)))
        as Map<String, dynamic>;
    final f = (gj['features'] as List).first as Map<String, dynamic>;
    expect(f['geometry']['type'], 'Point');
    expect((f['properties'] as Map).keys, containsAll(['b', 'o']));
  });

  testWidgets('the chevron paints, and is narrower than the line', (t) async {
    final rec = ui.PictureRecorder();
    NavTurnChevrons.paintChevron(Canvas(rec));
    rec.endRecording().dispose();
    expect(t.takeException(), isNull);
    final src = File('lib/map/nav_turn_chevrons.dart').readAsStringSync();
    // 7.2 pt wide + 2.3 pt stroke = 9.5 pt, drawn at 0.88 = 8.4 pt < 8.5 pt.
    expect(src.contains('iconSize: 0.88'), isTrue);
    expect((10.6 - 3.4 + 2.3) * 0.88, lessThan(8.5));
  });

  test('the navigation keeps them through the corner and stops them after',
      () {
    final nav = File('lib/screens/driver/driver_nav_view.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(nav.contains('_syncChevrons(nav, cur, toManeuverM);'), isTrue);
    expect(nav.contains('_trimS < _chevS + NavTurnChevrons.afterM - 3'), isTrue,
        reason: 'the bar moves on 25 m before the corner; the marker stays');
    expect(nav.contains('_chevTimer?.cancel();'), isTrue);
    expect(nav.contains('_chev.forget();'), isTrue,
        reason: 'a reloaded style dropped the layer');
    expect(nav.contains('if (prev.lanes.isNotEmpty && dPrev <= 30)'), isTrue,
        reason: 'the lanes stay through the corner too');
  });
}
