import 'dart:convert';
import 'dart:io';

import 'package:cruise_app/map/nav_incidents.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:cruise_app/services/directions_service.dart';
import 'package:cruise_app/utils/route_splice.dart';
import 'package:flutter_test/flutter_test.dart';

/// Incidents on the navigation's route (owner 2026-12-14, drawings
/// UGbzFQrRvTbcPANofmB7e7 / 6WHpcmTZgxWTJwFsyTaLet). The fixtures are REAL
/// Mapbox `driving-traffic` answers captured 2026-12-14 with the exact
/// request the navigation sends (geojson, overview=full, steps,
/// maxspeed): downtown Miami → Fort Lauderdale on I-95, one leg, and the
/// same trip through a stop (two legs, the incident on the second).
Map<String, dynamic> _route(String name) {
  final raw = File('test/fixtures/$name').readAsStringSync();
  final data = jsonDecode(raw) as Map<String, dynamic>;
  return (data['routes'] as List).first as Map<String, dynamic>;
}

List<LatLng> _overview(Map<String, dynamic> route) => [
      for (final c in route['geometry']['coordinates'] as List)
        LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
    ];

/// The line the navigation draws: every step's geometry, joined (what
/// RouteResult.points is for a Mapbox route).
List<LatLng> _stepsLine(Map<String, dynamic> route) => [
      for (final leg in route['legs'] as List)
        for (final st in (leg as Map)['steps'] as List)
          for (final c in (st as Map)['geometry']['coordinates'] as List)
            LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()),
    ];

double _sOn(List<LatLng> line, LatLng p) {
  final seg = RouteSplice.closestSegmentIndex(line, p);
  final proj = RouteSplice.projectOnSegment(p, line[seg], line[seg + 1]);
  var s = 0.0;
  for (var i = 0; i < seg; i++) {
    s += RouteSplice.haversineM(line[i], line[i + 1]);
  }
  return s + RouteSplice.haversineM(line[seg], proj);
}

double _lenTo(List<LatLng> line, int idx) {
  var s = 0.0;
  for (var i = 0; i < idx; i++) {
    s += RouteSplice.haversineM(line[i], line[i + 1]);
  }
  return s;
}

void main() {
  group('real Mapbox answer, one leg', () {
    final route = _route('mapbox_route_incident_i95.json');
    final incidents = NavIncidents.fromMapboxRoute(route);

    test('the incident is read with its facts', () {
      expect(incidents, hasLength(1));
      final i = incidents.single;
      expect(i.id, '9531520124349156');
      expect(i.type, 'lane_restriction');
      expect(i.kind, NavIncidentKind.laneRestriction);
      expect(i.shown, isTrue);
      expect(i.description, contains('express lane closed'));
      expect(i.impact, 'major');
      // lanes_blocked came empty and num_lanes_blocked absent: not said.
      expect(i.lanesBlocked, isNull);
      expect(i.closed, isFalse);
      expect(i.lengthM, 4845);
      expect(i.roadName, 'I 95 North');
    });

    test('placed at its geometry index, metres along the route', () {
      final line = _overview(route);
      final i = incidents.single;
      expect(i.at.latitude, closeTo(25.990522, 1e-6));
      expect(i.at.longitude, closeTo(-80.165666, 1e-6));
      expect(i.s, closeTo(_lenTo(line, 747), 0.01));
      expect(i.endS, closeTo(_lenTo(line, 803), 0.01));
      expect(i.endS, greaterThan(i.s));
      // The same metres on the line the navigation draws (steps joined).
      final drawn = _stepsLine(route);
      expect(_sOn(drawn, i.at), closeTo(i.s, 1.0));
    });

    test('ahead / passed / nearest ahead within 2 km', () {
      final i = incidents.single;
      expect(NavIncidents.ahead(incidents, 0), hasLength(1));
      // 2.5 km before it: on the map, not yet a card.
      expect(NavIncidents.nearestAhead(incidents, i.s - 2500), isNull);
      expect(NavIncidents.nearestAhead(incidents, i.s - 1500)?.id, i.id);
      // At it, and just after its start (within 10 m): still the card.
      expect(NavIncidents.nearestAhead(incidents, i.s + 5)?.id, i.id);
      // Past it: gone from the card and from the map.
      expect(NavIncidents.passed(i, i.s + 11), isTrue);
      expect(NavIncidents.nearestAhead(incidents, i.s + 11), isNull);
      expect(NavIncidents.ahead(incidents, i.s + 11), isEmpty);
      // Dismissed: no card.
      expect(
          NavIncidents.nearestAhead(incidents, i.s - 100, skip: {i.id}), isNull);
    });
  });

  test('two legs: the index restarts at every leg', () {
    final route = _route('mapbox_route_incident_two_legs.json');
    final incidents = NavIncidents.fromMapboxRoute(route);
    expect(incidents, hasLength(1));
    final i = incidents.single;
    final legs = route['legs'] as List;
    final leg0 = ((legs[0] as Map)['annotation'] as Map)['maxspeed'] as List;
    final idx = (((legs[1] as Map)['incidents'] as List).single
        as Map)['geometry_index_start'] as int;
    expect(leg0.length, 583);
    expect(idx, 210);
    // The second leg's index 210 = overview index 583 + 210 — inside the
    // incident's own box (Mapbox's south edge is its first point).
    expect(i.at.latitude, closeTo(25.990522, 1e-6));
    expect(i.at.longitude, closeTo(-80.165666, 1e-6));
    expect(i.s, closeTo(_lenTo(_overview(route), 583 + 210), 0.01));
    // Read against the route instead of the leg, it would sit 22 km
    // south — the box check refuses that.
    final broken = Map<String, dynamic>.from(route)
      ..['legs'] = [
        legs[1],
      ];
    expect(NavIncidents.fromMapboxRoute(broken), isEmpty);
  });

  test('only accidents, closures, lane restrictions and stalled cars show',
      () {
    final route = _route('mapbox_route_incident_i95.json');
    final leg = Map<String, dynamic>.from((route['legs'] as List).first as Map);
    Map<String, dynamic> inc(String id, String type, int at,
            {int? lanes, bool? closed}) =>
        {
          'id': id,
          'type': type,
          'geometry_index_start': at,
          'geometry_index_end': at + 5,
          if (lanes != null) 'num_lanes_blocked': lanes,
          if (closed != null) 'closed': closed,
        };
    leg['incidents'] = [
      inc('a', 'accident', 300, lanes: 1),
      inc('b', 'congestion', 320),
      inc('c', 'road_closure', 400, closed: true),
      inc('d', 'construction', 450),
      inc('e', 'disabled_vehicle', 500),
      inc('f', 'lane_restriction', 600),
      inc('a', 'accident', 300), // the same id twice: once
    ];
    final r = Map<String, dynamic>.from(route)..['legs'] = [leg];
    final list = NavIncidents.fromMapboxRoute(r);
    expect(list.map((i) => i.id), ['a', 'b', 'c', 'd', 'e', 'f']);
    expect([for (final i in list) if (i.shown) i.id], ['a', 'c', 'e', 'f']);
    expect(list.first.lanesBlocked, 1);
    expect(list[2].closed, isTrue);
    // In route order, so the nearest ahead is the first shown one.
    expect(NavIncidents.nearestAhead(list, 0, rangeM: 1e9)?.id, 'a');
    // Congestion right after the accident is no card of its own.
    expect(NavIncidents.nearestAhead(list, list.first.s + 50, rangeM: 1e9)?.id,
        'c');
  });

  test('a broken answer is no incidents, never an error', () {
    expect(NavIncidents.fromMapboxRoute(const {}), isEmpty);
    expect(
        NavIncidents.fromMapboxRoute({
          'geometry': {'coordinates': 'nope'},
          'legs': [],
        }),
        isEmpty);
    expect(
        NavIncidents.fromMapboxRoute({
          'geometry': {
            'coordinates': [
              [-80.1, 25.9],
              [-80.1, 25.91],
            ],
          },
          'legs': [
            {
              'incidents': [
                {'id': 'x', 'type': 'accident', 'geometry_index_start': 99},
                {'id': 'y', 'type': 'accident'},
              ],
            },
          ],
        }),
        isEmpty);
  });

  test('the request carries the point to avoid, encoded', () {
    expect(DirectionsService.mapboxExcludeParam(const []), '');
    expect(
      DirectionsService.mapboxExcludeParam(
          const [LatLng(25.990522, -80.165666)]),
      // The form Mapbox answered live (2026-12-14) with the excluded point
      // 480 m off the new route.
      '&exclude=point(-80.165666%2025.990522)',
    );
    // A route answer with none: an empty list.
    const r = RouteResult(
      points: [],
      distanceText: '',
      distanceMeters: 0,
      durationText: '',
      startAddress: '',
      endAddress: '',
    );
    expect(r.incidents, isEmpty);
  });

  test('the navigation sends the incidents along with every route', () {
    final src =
        File('lib/services/directions_service.dart').readAsStringSync();
    expect(src, contains('incidents: NavIncidents.fromMapboxRoute(route)'));
    final nav = File('lib/screens/driver/driver_nav_view.dart')
        .readAsStringSync();
    // Every new line gets its incidents, and the badges have their own
    // manager (deleteAll before create, rule 17).
    expect(nav, contains('_setRouteIncidents(result.incidents'));
    expect(nav, contains('_setRouteIncidents(nr.incidents'));
    expect(nav, contains('await mgr.deleteAll().timeout(_annotIpcTimeout);'));
    expect(nav, contains('getRouteAvoiding('));
  });
}
