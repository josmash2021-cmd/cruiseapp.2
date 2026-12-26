import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cruise_app/map/rider_walk.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:cruise_app/screens/driver/rider_walk_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The rider walking to the car on the driver's navigation (owner
/// 2026-12-25, drawing https://claude.ai/artifact/NzycarZmjaC8cBfVjxwZUK:
/// "perfecto, me gusta, ármalo").
void main() {
  const lat0 = 25.99;
  const lng0 = -80.14;
  final kx = math.cos(lat0 * math.pi / 180) * 111320;
  LatLng p(double east, double north) =>
      LatLng(lat0 + north / 110540, lng0 + east / kx);
  final car = p(0, 0);

  List<Map<String, Object>> draw(LatLng rider, RiderWalkState st,
          {double t = 0, List<LatLng> trail = const []}) =>
      RiderWalkLayer.features(
          car: car, rider: rider, trail: trail, tSec: t, state: st);
  List<Map<String, Object>> kind(List<Map<String, Object>> f, String k) =>
      f.where((e) => (e['properties']! as Map)['kind'] == k).toList();
  LatLng at(Map<String, Object> f) {
    final c = (f['geometry']! as Map)['coordinates'] as List;
    return LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble());
  }

  group('what she is doing', () {
    RiderWalkTracker walk(List<(double, double)> path, {int stepMs = 500}) {
      final t = RiderWalkTracker();
      var ms = 0;
      for (final (e, n) in path) {
        final r = p(e, n);
        t.add(r, RiderWalkTracker.metres(car, r), ms);
        ms += stepMs;
      }
      return t;
    }

    test('walking toward the car: coming', () {
      final t = walk([for (var i = 0; i < 12; i++) (40.0 - i * 0.7, 20.0)]);
      expect(t.state(), RiderWalkState.coming);
    });

    test('getting farther: away', () {
      final t = walk([for (var i = 0; i < 12; i++) (30.0 + i * 0.7, 20.0)]);
      expect(t.state(), RiderWalkState.away);
    });

    test('going sideways without getting closer is not "away"', () {
      // Along a circle around the car: same distance all the time.
      final t = walk([
        for (var i = 0; i < 12; i++)
          (40 * math.cos(i * 0.02), 40 * math.sin(i * 0.02))
      ]);
      expect(t.state(), RiderWalkState.coming);
    });

    test('standing for 6 s: still — never on the first second of data', () {
      expect(walk([(30.0, 10.0), (30.0, 10.0)]).state(),
          RiderWalkState.coming);
      final t = walk([for (var i = 0; i < 14; i++) (30.0, 10.0)]);
      expect(t.state(), RiderWalkState.still);
    });

    test('within 8 m: at the car', () {
      final t = walk([(12.0, 0.0), (9.0, 0.0), (6.0, 0.0)]);
      expect(t.state(), RiderWalkState.atCar);
    });

    test('the trail keeps only the last 8 s', () {
      final t = walk([for (var i = 0; i < 40; i++) (40.0 - i * 0.5, 0.0)]);
      expect(t.trail().length, lessThanOrEqualTo(17));
    });
  });

  group('what the map draws', () {
    final rider = p(30, 18); // 35 m away

    test('footsteps run from her to the car, left and right of the line', () {
      final steps = kind(draw(rider, RiderWalkState.coming), 'step');
      expect(steps.length, inInclusiveRange(7, 10));
      final dist = RiderWalkTracker.metres(car, rider);
      for (final s in steps) {
        final d = RiderWalkTracker.metres(car, at(s));
        expect(d, greaterThan(RiderWalkLayer.firstStepM - 1));
        expect(d, lessThan(dist - RiderWalkLayer.lastStepGapM + 1));
      }
      // They point from her toward the car: south-west here (~239°).
      final b = (steps.first['properties']! as Map)['b'] as double;
      expect(b, closeTo(239, 3));
    });

    test('they are counted from the car: her walking does not move them', () {
      final a = kind(draw(rider, RiderWalkState.coming), 'step');
      // 1.5 m closer along the same line.
      final d = RiderWalkTracker.metres(car, rider);
      final closer = p(30 - 30 / d * 1.5, 18 - 18 / d * 1.5);
      final b = kind(draw(closer, RiderWalkState.coming), 'step');
      for (var i = 0; i < math.min(a.length, b.length) - 1; i++) {
        expect(RiderWalkTracker.metres(at(a[i]), at(b[i])), lessThan(0.05));
      }
    });

    test('if she goes to one side, the line of steps swings with her', () {
      final side = p(18, 30);
      final steps = kind(draw(side, RiderWalkState.coming), 'step');
      final last = at(steps.last);
      // The last step is close to where she is now, not where she was.
      expect(RiderWalkTracker.metres(last, side), lessThan(7));
      expect(RiderWalkTracker.metres(last, rider), greaterThan(8));
    });

    test('walking away or standing: the steps stop running and dim', () {
      double brightest(RiderWalkState st) => kind(draw(rider, st, t: 0.4), 'step')
          .map((s) => (s['properties']! as Map)['o'] as double)
          .reduce(math.max);
      expect(brightest(RiderWalkState.coming), greaterThan(0.6));
      expect(brightest(RiderWalkState.away), lessThan(0.3));
      expect(brightest(RiderWalkState.still), lessThan(0.4));
      // Standing, time passing changes nothing: no write, no heat.
      expect(jsonEncode(draw(rider, RiderWalkState.still, t: 1)),
          jsonEncode(draw(rider, RiderWalkState.still, t: 2)));
    });

    test('the rings beat while she moves and stop when she stands', () {
      expect(kind(draw(rider, RiderWalkState.coming), 'ring').length, 2);
      expect(kind(draw(rider, RiderWalkState.still), 'ring'), isEmpty);
      final r0 = kind(draw(rider, RiderWalkState.coming, t: 0), 'ring');
      final r1 = kind(draw(rider, RiderWalkState.coming, t: 0.4), 'ring');
      expect((r0.first['properties']! as Map)['r'],
          isNot((r1.first['properties']! as Map)['r']));
    });

    test('at the car: no steps left', () {
      expect(kind(draw(p(4, 2), RiderWalkState.atCar), 'step'), isEmpty);
    });

    test('too far to be a walk, or a bad clock: nothing wrong is drawn', () {
      expect(draw(p(900, 0), RiderWalkState.coming), isEmpty);
      expect(draw(rider, RiderWalkState.coming, t: double.nan), isNotEmpty);
    });

    test('never more than 50 steps, however far she is', () {
      expect(kind(draw(p(400, 0), RiderWalkState.coming), 'step').length,
          lessThanOrEqualTo(RiderWalkLayer.maxSteps));
    });

    test('the trail: where she walked, fading', () {
      final trail = [for (var i = 0; i < 6; i++) p(42.0 - i * 2, 18)];
      final dots = kind(draw(rider, RiderWalkState.coming, trail: trail), 'trail');
      expect(dots.length, greaterThan(3));
      final o = dots.map((d) => (d['properties']! as Map)['o'] as double).toList();
      expect(o.first, lessThan(o.last), reason: 'older = fainter');
    });

    testWidgets('the dot and the footstep paint', (t) async {
      for (final draw in [RiderWalkLayer.paintDot, RiderWalkLayer.paintStep]) {
        final rec = ui.PictureRecorder();
        draw(Canvas(rec));
        rec.endRecording().dispose();
      }
      expect(t.takeException(), isNull);
    });
  });

  group('the card under the turn box', () {
    testWidgets('who it is and what she is doing', (t) async {
      await t.pumpWidget(const MaterialApp(
          home: Scaffold(
              body: Center(
                  child: RiderWalkCard(
        name: 'María García',
        photoUrl: '',
        title: 'María viene caminando',
        subtitle: '100 ft · menos de 1 min',
      )))));
      expect(find.text('María viene caminando'), findsOneWidget);
      expect(find.text('100 ft · menos de 1 min'), findsOneWidget);
      expect(find.text('MG'), findsOneWidget, reason: 'initials with no photo');
      expect(t.takeException(), isNull);
    });

    test('initials', () {
      expect(RiderWalkCard.initials('María García'), 'MG');
      expect(RiderWalkCard.initials('  jhon  '), 'J');
      expect(RiderWalkCard.initials(''), '');
    });

    testWidgets('a long name does not overflow a narrow phone', (t) async {
      await t.pumpWidget(const MaterialApp(
          home: Scaffold(
              body: Center(
                  child: SizedBox(
                      width: 300,
                      child: RiderWalkCard(
                        name: 'Maximiliano',
                        photoUrl: '',
                        title: 'Maximiliano Alejandro se está alejando',
                        subtitle: '0.2 mi · 4 min a pie',
                      ))))));
      expect(t.takeException(), isNull);
    });
  });

  group('wired into the navigation', () {
    final nav = File('lib/screens/driver/driver_nav_view.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    final strings = File('lib/l10n/nav_strings.dart').readAsStringSync();

    test('at "Llegué": the notice, the timer and the drop-off line', () {
      final i = nav.indexOf('void _syncStageControls(String stage) {');
      final body = nav.substring(i, i + 900);
      expect(body.contains('_arrivedNoticeUntil ='), isTrue);
      expect(body.contains('_drawOnNextLegAtArrival();'), isTrue);
      expect(body.contains('!wasWaiting'), isTrue,
          reason: 'once, when the stage first becomes waiting');
    });

    test('the drop-off line grows and its last frame is the whole line', () {
      final i = nav.indexOf('void _drawOnNextLegAtArrival() {');
      final body = nav.substring(i, i + 1500);
      expect(body.contains('if (busy && !last) return;'), isTrue);
      expect(body.contains('? line'), isTrue);
      expect(nav.contains('_nextLegDrawTimer?.cancel();'), isTrue);
    });

    test('her position stopped coming: the card says since when', () {
      final i = nav.indexOf('void _riderWalkTick() {');
      final body = nav.substring(i, i + 3600);
      expect(body.contains('age <= 30'), isTrue);
      expect(body.contains('s.navRiderLocationStale(age)'), isTrue);
      expect(body.contains('_stopRiderWalkTimer();'), isTrue,
          reason: 'nothing live and nothing to say: the timer stops');
    });

    test('after the pickup: no walk, no card', () {
      final i = nav.indexOf('if (oldWidget.toPickup != widget.toPickup) {');
      final body = nav.substring(i, i + 900);
      expect(body.contains('_stopRiderWalkTimer();'), isTrue);
      expect(body.contains('_riderCardTitle = null;'), isTrue);
    });

    test('no word depends on the rider being a man or a woman', () {
      for (final w in ['avisada', 'detenida', 'recogerla', 'recogerlo']) {
        expect(strings.contains(w), isFalse, reason: w);
      }
      expect(strings.contains('navRiderComing'), isTrue);
    });
  });
}
