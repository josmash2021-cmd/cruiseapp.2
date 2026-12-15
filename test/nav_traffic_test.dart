import 'dart:convert';
import 'dart:io';

import 'package:cruise_app/map/nav_traffic.dart';
import 'package:cruise_app/map/route_fillet.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:cruise_app/utils/route_splice.dart';
import 'package:flutter_test/flutter_test.dart';

/// Traffic on the navigation's line (owner 2026-12-15, "como Google/Lyft").
/// The fixture is a REAL Mapbox `driving-traffic` answer captured
/// 2026-12-15 with the exact request the navigation sends (geojson,
/// overview=full, steps, `annotations=maxspeed,congestion`): downtown Miami
/// → Fort Lauderdale on I-95 at rush hour, one leg (only the intersections'
/// lane/bearing arrays were dropped to keep the file small).
Map<String, dynamic> _route(String name) {
  final raw = File('test/fixtures/$name').readAsStringSync();
  final data = jsonDecode(raw) as Map<String, dynamic>;
  return (data['routes'] as List).first as Map<String, dynamic>;
}

List<LatLng> _overview(Map<String, dynamic> route) => [
      for (final c in route['geometry']['coordinates'] as List)
        LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
    ];

/// The line the navigation draws: every step's geometry joined (what
/// RouteResult.points is for a Mapbox route — joints repeated).
List<LatLng> _stepsLine(Map<String, dynamic> route) => [
      for (final leg in route['legs'] as List)
        for (final st in (leg as Map)['steps'] as List)
          for (final c in (st as Map)['geometry']['coordinates'] as List)
            LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
    ];

double _len(List<LatLng> line) {
  var s = 0.0;
  for (var i = 0; i + 1 < line.length; i++) {
    s += RouteSplice.haversineM(line[i], line[i + 1]);
  }
  return s;
}

/// A straight test line east along a parallel, [n] points [stepM] apart.
List<LatLng> _straight(int n, {double stepM = 10}) => [
      for (var i = 0; i < n; i++)
        LatLng(26.0, -80.2 + i * stepM / (111320.0 * 0.8988)),
    ];

void main() {
  group('real Mapbox answer (I-95, rush hour)', () {
    final route = _route('mapbox_route_traffic_i95.json');
    final line = _overview(route);
    final congestion = RouteCongestion.fromMapboxRoute(route);

    // What the answer says, summed here independently: metres per level.
    final words = [
      for (final leg in route['legs'] as List)
        for (final w in ((leg as Map)['annotation'] as Map)['congestion'] as List)
          w as String,
    ];
    double metresOf(String level) {
      var m = 0.0;
      for (var i = 0; i < words.length; i++) {
        if (words[i] == level) {
          m += RouteSplice.haversineM(line[i], line[i + 1]);
        }
      }
      return m;
    }

    test('one level per overview segment, read and joined into runs', () {
      expect(words.length, line.length - 1);
      expect(congestion.isEmpty, isFalse);
      expect(congestion.runs, isNotEmpty);
      // Only what gets a colour: moderate and heavy here (no severe).
      expect(
          congestion.runs.map((r) => r.level).toSet(),
          {CongestionLevel.moderate, CongestionLevel.heavy});
      // In route order, never overlapping, each at least 5 m.
      for (var i = 0; i < congestion.runs.length; i++) {
        final r = congestion.runs[i];
        expect(r.s1 - r.s0, greaterThanOrEqualTo(RouteCongestion.minRunM));
        if (i > 0) {
          expect(r.s0, greaterThanOrEqualTo(congestion.runs[i - 1].s1 - 1e-6));
        }
      }
    });

    test('the runs cover the metres the answer marks heavy / moderate', () {
      double total(CongestionLevel l) => congestion.runs
          .where((r) => r.level == l)
          .fold(0.0, (a, r) => a + r.length);
      final heavy = metresOf('heavy');
      final moderate = metresOf('moderate');
      expect(heavy, greaterThan(1000)); // a real jam, not noise
      expect(total(CongestionLevel.heavy), closeTo(heavy, heavy * 0.02));
      expect(total(CongestionLevel.moderate), closeTo(moderate, moderate * 0.02));
    });

    test('placed on the drawn step line: the same metres', () {
      final steps = _stepsLine(route);
      expect(steps.length, greaterThan(line.length)); // joints repeated
      final placed = congestion.placeOn(steps);
      expect(placed.length, congestion.runs.length);
      for (var i = 0; i < placed.length; i++) {
        expect(placed[i].level, congestion.runs[i].level);
        expect(placed[i].s0, closeTo(congestion.runs[i].s0, 0.5));
        expect(placed[i].s1, closeTo(congestion.runs[i].s1, 0.5));
      }
    });

    test('placed on a line that starts earlier: shifted by its head', () {
      // A kept prefetch that began 2 km before where this answer starts:
      // this answer's line is the tail of it.
      final cut = line.length ~/ 3;
      final tailAnswer = RouteCongestion.fromMapboxRoute({
        'geometry': {
          'coordinates': [
            for (final p in line.sublist(cut)) [p.longitude, p.latitude],
          ],
        },
        'legs': [
          {
            'annotation': {'congestion': words.sublist(cut)},
          },
        ],
      });
      expect(tailAnswer.isEmpty, isFalse);
      final head = _len(line.sublist(0, cut + 1));
      final placed = tailAnswer.placeOn(line);
      expect(placed.length, tailAnswer.runs.length);
      for (var i = 0; i < placed.length; i++) {
        expect(placed[i].s0, closeTo(tailAnswer.runs[i].s0 + head, 1.0));
        expect(placed[i].s1, closeTo(tailAnswer.runs[i].s1 + head, 1.0));
      }
    });

    test('cut from the rounded line the navigation draws', () {
      final steps = _stepsLine(route);
      final drawn = FilletedRoute.of(steps, reachM: FilletedRoute.navReachM);
      final runs = congestion.placeOn(steps);
      // The car 1 km in: what is behind it is not coloured.
      final parts =
          RouteCongestion.visibleParts(runs, 1000, null, drawn.sliceRaw);
      expect(parts, isNotEmpty);
      final carAt = drawn.pointAtRaw(1000)!;
      var onLine = 0;
      for (final part in parts) {
        for (final q in part.pts) {
          expect(RouteSplice.distanceToPolylineM(drawn.points, q),
              lessThan(0.3));
          onLine++;
        }
      }
      expect(onLine, greaterThan(100));
      // The first coloured stretch starts at or after the car.
      final firstRun = runs.firstWhere((r) => r.s1 > 1000);
      final firstStart = drawn.pointAtRaw(firstRun.s0 < 1000 ? 1000 : firstRun.s0)!;
      expect(RouteSplice.haversineM(parts.first.pts.first, firstStart),
          lessThan(0.5));
      expect(carAt, isNotNull);
    });

    test('on a different road: nothing (no colour beats a wrong one)', () {
      // The same shape somewhere else entirely (a shift along I-95 itself
      // would land on the same road).
      final elsewhere = [
        for (final p in line) LatLng(p.latitude + 0.5, p.longitude - 0.5),
      ];
      expect(congestion.placeOn(elsewhere), isEmpty);
    });

    test('the traffic of the answer rides NavRouteTraffic', () {
      final t = NavRouteTraffic.fromMapboxRoute(route);
      expect(t.congestion.runs.length, congestion.runs.length);
      expect(t.isEmpty, isFalse);
    });
  });

  group('levels and runs', () {
    test('the word and the number forms, Mapbox bands', () {
      expect(RouteCongestion.levelOf('low'), CongestionLevel.low);
      expect(RouteCongestion.levelOf('moderate'), CongestionLevel.moderate);
      expect(RouteCongestion.levelOf('heavy'), CongestionLevel.heavy);
      expect(RouteCongestion.levelOf('severe'), CongestionLevel.severe);
      expect(RouteCongestion.levelOf('unknown'), isNull);
      expect(RouteCongestion.levelOf(null), isNull);
      expect(RouteCongestion.levelOf(39), CongestionLevel.low);
      expect(RouteCongestion.levelOf(40), CongestionLevel.moderate);
      expect(RouteCongestion.levelOf(60), CongestionLevel.heavy);
      expect(RouteCongestion.levelOf(80), CongestionLevel.severe);
      expect(RouteCongestion.levelOf(-1), isNull);
    });

    test('same levels join; low and unknown never get a run', () {
      final cum = <double>[0, 10, 20, 30, 40, 50, 60, 70];
      const l = CongestionLevel.low;
      const m = CongestionLevel.moderate;
      const h = CongestionLevel.heavy;
      const s = CongestionLevel.severe;
      final runs = RouteCongestion.runsOf(cum, [l, m, m, h, null, s, s]);
      expect(runs, [
        const CongestionRun(10, 30, m),
        const CongestionRun(30, 40, h),
        const CongestionRun(50, 70, s),
      ]);
    });

    test('a level list that does not match the line: empty', () {
      final route = {
        'geometry': {
          'coordinates': [
            [-80.2, 26.0],
            [-80.199, 26.0],
            [-80.198, 26.0],
          ],
        },
        'legs': [
          {
            'annotation': {
              'congestion': ['heavy'], // one for two segments
            },
          },
        ],
      };
      expect(RouteCongestion.fromMapboxRoute(route).isEmpty, isTrue);
      // The number form alone works too.
      route['legs'] = [
        {
          'annotation': {
            'congestion_numeric': [85, 10],
          },
        },
      ];
      final c = RouteCongestion.fromMapboxRoute(route);
      expect(c.runs.single.level, CongestionLevel.severe);
    });
  });

  group('what gets drawn', () {
    final line = _straight(101); // 1 km east
    List<LatLng> slice(double a, double? b) {
      // The straight line's points between a and b metres.
      final end = b ?? 1000;
      return [
        RouteCongestion.pointAt(line, [for (var i = 0; i < 101; i++) i * 10.0], a),
        RouteCongestion.pointAt(line, [for (var i = 0; i < 101; i++) i * 10.0], end),
      ];
    }

    const runs = [
      CongestionRun(100, 200, CongestionLevel.moderate),
      CongestionRun(200, 260, CongestionLevel.heavy),
      CongestionRun(600, 700, CongestionLevel.severe),
    ];

    test('cut at the erase cursor and the line end, behind = gone', () {
      final parts = RouteCongestion.visibleParts(runs, 150, 650, slice);
      expect(parts.map((p) => p.level).toList(), [
        CongestionLevel.moderate,
        CongestionLevel.heavy,
        CongestionLevel.severe,
      ]);
      // The moderate run now starts at the car (150 m), the severe one
      // ends where the line ends (650 m).
      expect(RouteSplice.haversineM(parts.first.pts.first, slice(150, 150).first),
          lessThan(0.5));
      expect(RouteSplice.haversineM(parts.last.pts.last, slice(650, 650).first),
          lessThan(0.5));
      expect(RouteCongestion.visibleParts(runs, 300, null, slice).single.level,
          CongestionLevel.severe);
    });

    test('rewritten only when the cut changes, not between runs', () {
      final a = RouteCongestion.drawSignature(runs, 300, null);
      final b = RouteCongestion.drawSignature(runs, 450, null);
      expect(a, b, reason: 'the car between runs: nothing to rewrite');
      final c = RouteCongestion.drawSignature(runs, 610, null);
      final d = RouteCongestion.drawSignature(runs, 620, null);
      expect(c, isNot(d), reason: 'driving THROUGH a run: it shrinks');
      expect(RouteCongestion.drawSignature(runs, 720, null), isEmpty);
    });

    test('one GeoJSON collection, the level on each part', () {
      final parts = RouteCongestion.visibleParts(runs, 0, null, slice);
      final json = jsonDecode(RouteCongestion.geoJson(parts)) as Map;
      final feats = json['features'] as List;
      expect(feats, hasLength(3));
      expect([for (final f in feats) (f as Map)['properties']['c']],
          ['moderate', 'heavy', 'severe']);
      expect(RouteCongestion.colorExpression.first, 'match');
    });
  });

  test('the navigation asks for it and draws it over the gold line', () {
    final dir = File('lib/services/directions_service.dart').readAsStringSync();
    expect(dir, contains('annotations=maxspeed,congestion'));
    expect(dir, contains('traffic: NavRouteTraffic.fromMapboxRoute(route),'));
    final nav = File('lib/screens/driver/driver_nav_view.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    // Every new line gets its traffic, right after its incidents.
    expect(nav, contains('_setRouteTraffic(result.traffic);'));
    expect(nav, contains('_setRouteTraffic(nr.traffic);'));
    expect(nav, contains('_setRouteTraffic(b.traffic);'));
    expect(nav, contains('_setRouteTraffic(NavRouteTraffic.empty);'));
    // Same trim (the erase rewrite syncs it), same curve, just above the
    // gold line.
    expect(
        nav,
        contains('    await _routeLine.set(m, pts);\n'
            '    unawaited(_syncTraffic());'));
    expect(nav, contains('slice: _drawnSlice,'));
    expect(nav, contains('aboveLayerId: _routeLine.layerId,'));
    expect(nav, contains('await _traffic.clear(m);'));
  });
}
