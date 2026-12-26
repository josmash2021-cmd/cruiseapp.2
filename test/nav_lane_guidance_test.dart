import 'package:cruise_app/screens/driver/nav_lane_guidance.dart';
import 'package:cruise_app/services/directions_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Lane guidance of the navigation (owner 2026-12-25, drawing
/// https://claude.ai/artifact/SP67Zmu6Kvx4Q6XE6Ni9bT). The two steps below
/// are Mapbox's real answers for the corners in the drawing.
void main() {
  // W Hallandale Beach Blvd → right onto Federal Highway (US 1).
  final cityStep = {
    'intersections': [
      {
        'lanes': [
          {'active': false, 'valid': false, 'indications': ['left']},
          {'active': false, 'valid': false, 'indications': ['straight']},
          {'active': false, 'valid': false, 'indications': ['straight']},
          {
            'active': true,
            'valid': true,
            'valid_indication': 'right',
            'indications': ['straight', 'right'],
          },
        ],
      },
    ],
  };
  // Airport Expressway: keep right toward Miami International Airport.
  final highwayStep = {
    'intersections': [
      {
        'lanes': [
          {
            'active': false,
            'valid': false,
            'indications': ['slight left', 'straight'],
          },
          {
            'active': true,
            'valid': true,
            'valid_indication': 'straight',
            'indications': ['straight'],
          },
        ],
      },
    ],
  };

  group('reading the lanes of a step', () {
    test('the city corner: four lanes, the right one turns', () {
      final lanes = NavLane.parse(cityStep);
      expect(lanes.length, 4);
      expect(lanes.map((l) => l.valid), [false, false, false, true]);
      expect(lanes.last.goldIndication, 'right');
      expect(lanes.first.indications, ['left']);
    });

    test('the highway fork: two lanes, keep the right one', () {
      final lanes = NavLane.parse(highwayStep);
      expect(lanes.length, 2);
      expect(lanes[0].valid, isFalse);
      expect(lanes[1].valid, isTrue);
      expect(lanes[1].goldIndication, 'straight');
    });

    test('no lanes, or nothing to choose: no row', () {
      expect(NavLane.parse({'intersections': []}), isEmpty);
      expect(NavLane.parse({}), isEmpty);
      expect(NavLane.parse(null), isEmpty);
      expect(
          NavLane.parse({
            'intersections': [
              {
                'lanes': [
                  {'valid': true, 'indications': ['straight']},
                  {'valid': true, 'indications': ['straight']},
                ],
              },
            ],
          }),
          isEmpty,
          reason: 'every lane goes: nothing to tell the driver');
    });

    test('a malformed answer never throws', () {
      expect(NavLane.parse({'intersections': 'x'}), isEmpty);
      expect(
          NavLane.parse({
            'intersections': [
              {
                'lanes': [7, null],
              },
            ],
          }),
          isEmpty);
      expect(
          NavLane.parse({
            'intersections': [
              {
                'lanes': [
                  {'valid': true, 'indications': 5},
                  {'valid': false},
                ],
              },
            ],
          }).length,
          2);
    });
  });

  group('how a lane is drawn', () {
    test('the lane to take: ONE gold arrow, nothing behind it', () {
      final p = NavLaneGlyphPainter(NavLane.parse(cityStep).last);
      expect(p.color, kNavLaneGold);
      expect(p.drawn, ['right'],
          reason: 'owner: "quítale esa flecha recta atrás"');
    });

    test('the other lanes: solid grey, never see-through', () {
      final p = NavLaneGlyphPainter(NavLane.parse(highwayStep).first);
      expect(p.color, kNavLaneGrey);
      expect(p.color.a, 1.0, reason: 'owner: "no me gusta… desactivada"');
      expect(p.drawn, ['slight left', 'straight']);
    });
  });

  Widget host(List<NavLane> lanes) => MaterialApp(
        home: Scaffold(
          backgroundColor: Colors.black,
          body: Center(
            child: SizedBox(
                width: 340, child: NavLaneReveal(lanes: lanes)),
          ),
        ),
      );

  testWidgets('the row opens and closes animated, it never pops', (t) async {
    await t.pumpWidget(host(const []));
    expect(find.byType(NavLaneRow), findsNothing);

    await t.pumpWidget(host(NavLane.parse(cityStep)));
    await t.pump(const Duration(milliseconds: 60));
    final opening = t.getSize(find.byType(SizeTransition).last).height;
    await t.pumpAndSettle();
    final open = t.getSize(find.byType(NavLaneRow)).height;
    expect(open, greaterThan(50));
    expect(opening, lessThan(open), reason: 'it grows into place');
    expect(find.byType(CustomPaint), findsWidgets);

    await t.pumpWidget(host(const []));
    await t.pump(const Duration(milliseconds: 60));
    expect(find.byType(NavLaneRow), findsOneWidget,
        reason: 'still there while it closes');
    await t.pumpAndSettle();
    expect(find.byType(NavLaneRow), findsNothing);
    expect(t.takeException(), isNull);
  });

  testWidgets('seven lanes still fit in the turn box', (t) async {
    final lanes = [
      for (var i = 0; i < 7; i++)
        NavLane(indications: const ['straight'], valid: i == 6),
    ];
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Center(
                child: SizedBox(width: 300, child: NavLaneRow(lanes: lanes))))));
    expect(t.takeException(), isNull);
  });

  testWidgets('the exit sign: the place, the airplane, the arrow', (t) async {
    await t.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: Center(
                child: NavExitSign(
                    text: 'Miami International Airport',
                    modifier: 'slight right')))));
    expect(find.text('Miami International Airport'), findsOneWidget);
    expect(find.byIcon(Icons.flight), findsOneWidget);
    expect(find.byIcon(Icons.north_rounded), findsOneWidget);
    final box = t.widget<Container>(find.byType(Container).first);
    expect((box.decoration! as BoxDecoration).color, kNavSignGreen);

    await t.pumpWidget(const MaterialApp(
        home: Scaffold(
            body: Center(
                child: NavExitSign(text: 'Downtown', modifier: 'left')))));
    expect(find.byIcon(Icons.flight), findsNothing);
  });
}
