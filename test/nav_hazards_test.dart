import 'dart:convert';
import 'dart:io';

import 'package:cruise_app/map/nav_hazards.dart';
import 'package:cruise_app/map/nav_incidents.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:cruise_app/utils/route_splice.dart';
import 'package:flutter_test/flutter_test.dart';

/// Railway crossings and road works on the navigation's route (owner
/// 2026-12-15). The fixtures are REAL Mapbox `driving-traffic` answers
/// captured 2026-12-15 with the exact request the navigation sends
/// (only the intersections' lane/bearing arrays dropped):
///  - Hallandale Beach Blvd eastbound across the FEC tracks: Mapbox flags
///    BOTH tracks (`railway_crossing: true`, two nodes 4.1 m apart);
///  - downtown Miami → Fort Lauderdale on I-95: a triple-track crossing
///    near Fort Lauderdale (3 nodes in 20 m) and an express-lane closure
///    answered as `lane_restriction` with `sub_type: CONSTRUCTION`;
///  - Manhattan → JFK: a `construction` notice (sub_type LANE_RESTRICTION,
///    not closed) on the JFK Expressway.
Map<String, dynamic> _route(String name) {
  final raw = File('test/fixtures/$name').readAsStringSync();
  final data = jsonDecode(raw) as Map<String, dynamic>;
  return (data['routes'] as List).first as Map<String, dynamic>;
}

List<LatLng> _stepsLine(Map<String, dynamic> route) => [
      for (final leg in route['legs'] as List)
        for (final st in (leg as Map)['steps'] as List)
          for (final c in (st as Map)['geometry']['coordinates'] as List)
            LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
    ];

/// The route east along a parallel at Hallandale, [n] points [stepM] apart.
const double _kx = 111320.0 * 0.89874; // cos(25.985°)
List<LatLng> _straight(int n, {double stepM = 10}) => [
      for (var i = 0; i < n; i++) LatLng(25.985, -80.16 + i * stepM / _kx),
    ];

LatLng _east(LatLng p, double m) => LatLng(p.latitude, p.longitude + m / _kx);
LatLng _north(LatLng p, double m) =>
    LatLng(p.latitude + m / 110540.0, p.longitude);

Map<String?, Object?> _point(String cls, LatLng p) => {
      'properties': {'class': cls},
      'geometry': {
        'type': 'Point',
        'coordinates': [p.longitude, p.latitude],
      },
    };

Map<String?, Object?> _line(String cls, List<LatLng> pts,
        {bool multi = false}) =>
    {
      'properties': {'class': cls},
      'geometry': {
        'type': multi ? 'MultiLineString' : 'LineString',
        'coordinates': multi
            ? [
                [
                  for (final p in pts) [p.longitude, p.latitude],
                ],
              ]
            : [
                for (final p in pts) [p.longitude, p.latitude],
              ],
      },
    };

void main() {
  group('railway crossings from the route answer', () {
    test('Hallandale: both tracks flagged, ONE badge, on the line', () {
      final route = _route('mapbox_route_rail_hallandale.json');
      final flags = [
        for (final leg in route['legs'] as List)
          for (final st in (leg as Map)['steps'] as List)
            for (final i in (st as Map)['intersections'] as List)
              if ((i as Map)['railway_crossing'] == true) i,
      ];
      expect(flags, hasLength(2), reason: 'the answer flags both tracks');
      final rails = NavHazards.railCrossingsFromMapboxRoute(route);
      expect(rails, hasLength(1));
      expect(rails.single.latitude, closeTo(25.98549, 1e-5));
      expect(rails.single.longitude, closeTo(-80.14824, 1e-5));

      final line = _stepsLine(route);
      final cum = NavHazards.cumulative(line);
      final hz = NavHazards.forRoute(
          route: line, cum: cum, rails: rails, incidents: const []);
      expect(hz, hasLength(1));
      expect(hz.single.kind, NavHazardKind.railCrossing);
      expect(RouteSplice.distanceToPolylineM(line, hz.single.at),
          lessThan(0.5));
      // Its metres = the flag's place along the line.
      final seg = RouteSplice.closestSegmentIndex(line, rails.single);
      final proj =
          RouteSplice.projectOnSegment(rails.single, line[seg], line[seg + 1]);
      expect(hz.single.s,
          closeTo(cum[seg] + RouteSplice.haversineM(line[seg], proj), 0.5));
    });

    test('I-95: a triple-track crossing is one badge too', () {
      final route = _route('mapbox_route_traffic_i95.json');
      final rails = NavHazards.railCrossingsFromMapboxRoute(route);
      expect(rails, hasLength(1));
    });

    test('an answer with no flags (or no steps): none, never a throw', () {
      expect(NavHazards.railCrossingsFromMapboxRoute(const {}), isEmpty);
      expect(
          NavHazards.railCrossingsFromMapboxRoute({
            'legs': [
              {'steps': 'garbage'},
            ],
          }),
          isEmpty);
    });
  });

  group('road works from the incidents', () {
    test('JFK: an open construction notice → the cone, no card', () {
      final route = _route('mapbox_route_construction_jfk.json');
      final incidents = NavIncidents.fromMapboxRoute(route);
      final works = incidents.where((i) => i.type == 'construction').toList();
      expect(works, hasLength(1));
      final w = works.single;
      expect(w.construction, isTrue);
      expect(w.closed, isFalse);
      expect(w.kind, isNull, reason: 'an open notice gets no card');
      expect(w.shown, isFalse);
      final line = _stepsLine(route);
      final hz = NavHazards.forRoute(
          route: line,
          cum: NavHazards.cumulative(line),
          rails: const [],
          incidents: incidents);
      final cones =
          hz.where((h) => h.kind == NavHazardKind.construction).toList();
      expect(cones, hasLength(1));
      expect(cones.single.at, w.at);
      expect(cones.single.s, w.s);
    });

    test('I-95: a works LANE closure stays the orange incident (no cone)',
        () {
      final route = _route('mapbox_route_traffic_i95.json');
      final incidents = NavIncidents.fromMapboxRoute(route);
      final lane = incidents.singleWhere((i) => i.type == 'lane_restriction');
      expect(lane.construction, isTrue, reason: 'sub_type CONSTRUCTION');
      expect(lane.kind, NavIncidentKind.laneRestriction);
      final line = _stepsLine(route);
      final hz = NavHazards.forRoute(
          route: line,
          cum: NavHazards.cumulative(line),
          rails: const [],
          incidents: incidents);
      expect(hz.where((h) => h.kind == NavHazardKind.construction), isEmpty);
    });

    test('closures caused by works get their own kind', () {
      expect(NavIncidents.kindFor('road_closure', construction: true),
          NavIncidentKind.constructionClosure);
      expect(NavIncidents.kindFor('construction', closed: true),
          NavIncidentKind.constructionClosure);
      expect(NavIncidents.kindFor('construction'), isNull);
      expect(NavIncidents.kindFor('road_closure'), NavIncidentKind.roadClosure);
      expect(NavIncidents.kindFor('accident', construction: true),
          NavIncidentKind.accident);
      expect(
          NavIncidents.isConstruction({
            'type': 'road_closure',
            'long_description': 'Road closed due to construction work on '
                'FL-826 Northbound.',
          }),
          isTrue);
      expect(
          NavIncidents.isConstruction({
            'type': 'road_closure',
            'sub_type': 'ROAD_CLOSED',
            'description': 'FL-826 N/B: closed at Exit 3',
          }),
          isFalse);
      // Only a closure reads its text: an accident "near the works" is an
      // accident.
      expect(
          NavIncidents.isConstruction({
            'type': 'accident',
            'description': 'Accident near construction zone',
          }),
          isFalse);
    });

    test('a works closure from a Mapbox-shaped leg: red card, its kind', () {
      final route = {
        'geometry': {
          'coordinates': [
            [-80.16, 25.985],
            [-80.159, 25.985],
            [-80.158, 25.985],
          ],
        },
        'legs': [
          {
            'annotation': {
              'congestion': ['low', 'low'],
            },
            'incidents': [
              {
                'id': '77',
                'type': 'construction',
                'closed': true,
                'description': 'Hallandale Beach Blvd: closed for works',
                'geometry_index_start': 1,
                'geometry_index_end': 2,
              },
            ],
          },
        ],
      };
      final i = NavIncidents.fromMapboxRoute(route).single;
      expect(i.kind, NavIncidentKind.constructionClosure);
      expect(i.shown, isTrue);
      expect(i.construction, isTrue);
      // It is a closure with its card: never also a cone.
      expect(NavHazards.isWorksNotice(i), isFalse);
    });
  });

  group('from the map tiles (Mapbox Streets v8 road)', () {
    final route = _straight(301); // 3 km east
    final cum = NavHazards.cumulative(route);

    test('a level crossing ON the line counts; a side street\'s does not', () {
      final onLine = _north(route[50], 2); // 500 m, 2 m off
      final side = _north(route[80], 6); // 800 m, 6 m off
      final hz = NavHazards.fromTiles(
        [_point('level_crossing', onLine), _point('level_crossing', side)],
        route: route,
        cum: cum,
        fromS: 0,
      );
      expect(hz, hasLength(1));
      expect(hz.single.kind, NavHazardKind.railCrossing);
      expect(hz.single.s, closeTo(500, 0.5));
      expect(RouteSplice.distanceToPolylineM(route, hz.single.at),
          lessThan(0.01));
    });

    test('behind the car or past the window: left out', () {
      final hz = NavHazards.fromTiles(
        [
          _point('level_crossing', route[10]), // 100 m, car at 400 m
          _point('level_crossing', route[150]), // 1.5 km: in the window
        ],
        route: route,
        cum: cum,
        fromS: 400,
        aheadM: 2000,
      );
      expect(hz, hasLength(1));
      expect(hz.single.s, closeTo(1500, 3));
      final far = NavHazards.fromTiles(
        [_point('level_crossing', route[290])],
        route: route,
        cum: cum,
        fromS: 0,
        aheadM: 1000,
      );
      expect(far, isEmpty);
    });

    test('a road under construction crossing the route: the cone where it '
        'touches', () {
      // A new road being built north–south across the route at 1.2 km.
      final x = route[120];
      final crossing = [_north(_east(x, 1.3), -60), _north(_east(x, 1.3), 60)];
      // One being built parallel, 10 m off: not on the route.
      final parallel = [_north(route[200], 10), _north(route[260], 10)];
      final hz = NavHazards.fromTiles(
        [
          _line('construction', crossing),
          _line('construction', parallel),
          _line('street', [route[5], route[6]]), // not works
        ],
        route: route,
        cum: cum,
        fromS: 0,
      );
      expect(hz, hasLength(1));
      expect(hz.single.kind, NavHazardKind.construction);
      expect(hz.single.s, closeTo(1201.3, 2.0));
      // The MultiLineString form of the same road reads the same.
      final multi = NavHazards.fromTiles(
        [_line('construction', crossing, multi: true)],
        route: route,
        cum: cum,
        fromS: 0,
      );
      expect(multi.single.s, closeTo(hz.single.s, 0.01));
    });

    test('garbage features are skipped, never a throw', () {
      final hz = NavHazards.fromTiles(
        [
          null,
          {'properties': 'x', 'geometry': {}},
          {
            'properties': {'class': 'level_crossing'},
            'geometry': {'type': 'Point', 'coordinates': ['a', 'b']},
          },
          {
            'properties': {'class': 'construction'},
            'geometry': {'type': 'LineString', 'coordinates': 7},
          },
        ],
        route: route,
        cum: cum,
        fromS: 0,
      );
      expect(hz, isEmpty);
    });
  });

  group('the set', () {
    final route = _straight(301);
    NavHazard h(NavHazardKind k, int i) =>
        NavHazard(kind: k, at: route[i], s: i * 10.0);
    const rail = NavHazardKind.railCrossing;
    const works = NavHazardKind.construction;

    test('deduped by kind: 30 m for rails, 80 m for works', () {
      final merged = NavHazards.merge(
        [h(rail, 50), h(works, 100)],
        [
          h(rail, 52), // 20 m from the first: the same crossing
          h(rail, 54), // 40 m: another crossing
          h(works, 105), // 50 m: the same works
          h(works, 120), // 200 m: other works
          h(rail, 101), // a rail 10 m from the works: its own kind
        ],
      );
      expect(merged.map((x) => '${x.kind.name}@${x.s.round()}'), [
        'railCrossing@500',
        'railCrossing@540',
        'construction@1000',
        'railCrossing@1010',
        'construction@1200',
      ]);
    });

    test('no cone stacked on a shown incident badge', () {
      final badge = NavIncident(
        id: '1',
        type: 'lane_restriction',
        kind: NavIncidentKind.laneRestriction,
        at: route[100],
        s: 1000,
        endS: 1500,
      );
      final merged = NavHazards.merge(
          const [], [h(works, 102), h(works, 200), h(rail, 101)],
          incidents: [badge]);
      expect(merged.map((x) => '${x.kind.name}@${x.s.round()}'),
          ['railCrossing@1010', 'construction@2000']);
    });

    test('eaten as the car passes (5 m, like the signs)', () {
      final list = [h(rail, 50), h(works, 100)];
      expect(NavHazards.ahead(list, 504), hasLength(2));
      expect(NavHazards.ahead(list, 506), hasLength(1));
      expect(NavHazards.ahead(list, 2000), isEmpty);
    });
  });

  test('the navigation draws them on their own manager, like the signs', () {
    final layer = File('lib/map/nav_hazard_layer.dart').readAsStringSync();
    // Rule 17: deleteAll before every create; anchored on the spot.
    expect(layer, contains('await mgr.deleteAll().timeout(_ipcTimeout);'));
    expect(layer, contains('createMulti(opts)'));
    expect(layer, contains('iconAnchor: mapbox.IconAnchor.BOTTOM'));
    expect(layer, contains("setStyleLayerProperty(mgr.id, 'minzoom', minZoom)"));
    expect(layer, contains('"level_crossing", "construction"'));
    final nav = File('lib/screens/driver/driver_nav_view.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(nav, contains('minZoom: _kSignsMinZoom,'));
    // Over the signs, under the incident badges and the car.
    expect(nav,
        contains('_hazards.attach(ctrl, below: _incidentMgr?.id ?? _carMgr?.id)'));
    // Hidden with the signs in the overview, eaten with the line, re-read
    // as tiles load, dropped with the surface.
    expect(nav, contains('unawaited(_hazards.setShown(show));'));
    expect(nav, contains('_hazards.trimTo(pts, _trimS);'));
    expect(nav, contains('_hazards.readTiles(_routePts, incidents: _incidents)'));
    expect(nav, contains('_hazards.forget();'));
  });
}
