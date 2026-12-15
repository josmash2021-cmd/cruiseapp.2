import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cruise_app/map/nav_hazards.dart';
import 'package:cruise_app/map/nav_incident_badge.dart';
import 'package:cruise_app/map/nav_incidents.dart';
import 'package:cruise_app/map/nav_sign_badges.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The railway crossbuck and the road-works cone in the traffic-light
/// badge family (owner 2026-12-15): same navy disc, same white ring, same
/// point, same box — and their glyphs really there.
Future<ByteData> _pixels(void Function(Canvas) draw, {double ratio = 3}) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.scale(ratio);
  draw(canvas);
  final img = await recorder.endRecording().toImage(
      (NavSignBadge.width * ratio).round(),
      (NavSignBadge.height * ratio).round());
  final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  img.dispose();
  return data!;
}

Color _at(ByteData d, double x, double y, {double ratio = 3}) {
  final w = (NavSignBadge.width * ratio).round();
  final i = ((y * ratio).round() * w + (x * ratio).round()) * 4;
  return Color.fromARGB(
      d.getUint8(i + 3), d.getUint8(i), d.getUint8(i + 1), d.getUint8(i + 2));
}

bool _near(Color a, Color b, {int tol = 24}) =>
    ((a.r - b.r) * 255).abs() <= tol &&
    ((a.g - b.g) * 255).abs() <= tol &&
    ((a.b - b.b) * 255).abs() <= tol;

/// Counts the pixels of the navy face (radius 13 around the disc centre)
/// that are close to [c].
int _countInFace(ByteData d, Color c, {double ratio = 3}) {
  var n = 0;
  for (var y = 5.5; y <= 30.5; y += 0.5) {
    for (var x = 6.5; x <= 31.5; x += 0.5) {
      final dx = x - NavSignBadge.width / 2, dy = y - 18;
      if (dx * dx + dy * dy > 12.5 * 12.5) continue;
      if (_near(_at(d, x, y, ratio: ratio), c)) n++;
    }
  }
  return n;
}

void main() {
  group('hazard badges', () {
    testWidgets('the crossbuck: navy disc, white ring, white X on a post',
        (tester) async {
      await tester.runAsync(() async {
        final d = await _pixels(
            (c) => NavSignBadge.paintHazard(c, NavHazardKind.railCrossing));
        // The family: the white ring at the disc's edge, the point's tip.
        expect(_near(_at(d, NavSignBadge.width / 2, 18 - 14), Colors.white),
            isTrue);
        expect(_near(_at(d, NavSignBadge.width / 2, NavSignBadge.height - 2.5),
            Colors.white), isTrue);
        // The navy face shows around the glyph (left of the X's arms).
        expect(_near(_at(d, 8.5, 18), NavSignBadge.navy), isTrue);
        // White blades + post fill a good part of the face, no orange.
        expect(_countInFace(d, Colors.white), greaterThan(250));
        expect(_countInFace(d, NavSignBadge.coneOrange), 0);
        // The post under the crossing of the blades.
        expect(_near(_at(d, NavSignBadge.width / 2, 26), Colors.white), isTrue);
      });
    });

    testWidgets('the cone: orange on the navy face with white bands',
        (tester) async {
      await tester.runAsync(() async {
        final d = await _pixels(
            (c) => NavSignBadge.paintHazard(c, NavHazardKind.construction));
        expect(_countInFace(d, NavSignBadge.coneOrange), greaterThan(100));
        // A white band across the cone's middle, orange just above it.
        expect(_near(_at(d, NavSignBadge.width / 2 - 1, 13.9), Colors.white),
            isTrue);
        expect(_near(_at(d, NavSignBadge.width / 2 - 1, 17), NavSignBadge.coneOrange),
            isTrue);
        expect(_near(_at(d, 8.5, 18), NavSignBadge.navy), isTrue);
      });
    });

    testWidgets('rasterised like the lights: a PNG of the same box',
        (tester) async {
      await tester.runAsync(() async {
        for (final kind in NavHazardKind.values) {
          final png =
              await NavSignBadge.rasterizeHazard(kind: kind, pixelRatio: 3);
          expect(png, isNotNull);
          expect(png!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
          final img = await decodeImageFromList(png);
          expect(img.width, (NavSignBadge.width * 3).round());
          expect(img.height, (NavSignBadge.height * 3).round());
        }
        // The light itself still draws (the disc was only moved out).
        final light =
            await NavSignBadge.rasterize(stop: false, pixelRatio: 2);
        expect(light, isNotNull);
      });
    });
  });

  test('a works closure: red like every closure, its own glyph', () {
    expect(NavIncidentBadge.colorOf(NavIncidentKind.constructionClosure),
        NavIncidentBadge.red);
    expect(NavIncidentBadge.iconOf(NavIncidentKind.constructionClosure),
        Icons.construction_rounded);
    expect(NavIncidentBadge.iconOf(NavIncidentKind.constructionClosure),
        isNot(NavIncidentBadge.iconOf(NavIncidentKind.roadClosure)));
  });
}
