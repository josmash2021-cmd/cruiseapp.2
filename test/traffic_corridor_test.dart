import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:cruise_app/models/lat_lng.dart';
import 'package:cruise_app/services/directions_service.dart';

/// Google's road choice, drawn by Mapbox (owner 2026-12-15). The driver
/// navigation asks the server for Google's fastest-with-traffic corridor and
/// hands its via points to Mapbox as SILENT waypoints; with no corridor (API
/// not enabled yet, slow, denied) or a Mapbox answer that left it, the
/// route is exactly the one the app always asked for.
void main() {
  const origin = LatLng(25.9850, -80.1485);
  const dest = LatLng(25.7900, -80.1300);
  const stop = LatLng(25.9000, -80.1500);
  const v0 = CorridorVia(LatLng(25.95, -80.15), bearing: 180, leg: 0);
  const v1 = CorridorVia(LatLng(25.85, -80.14), bearing: 175, leg: 1);
  const v2 = CorridorVia(LatLng(25.82, -80.135), bearing: 170, leg: 1);

  setUp(() {
    DirectionsService.clearCache();
    DirectionsService.resetCorridor();
  });

  group('the Mapbox request', () {
    test('vias sit between the real points; only those make legs', () {
      final c = DirectionsService.corridorChain(
          origin: origin, destination: dest, waypoints: [stop], via: [v0, v1, v2]);
      expect(c.coords, [origin, v0.at, stop, v1.at, v2.at, dest]);
      expect(c.stopIdx, [0, 2, 5]);
      expect(c.viaBearing, [null, 180, null, 175, 170, null]);
    });

    test('waypoints = real points; bearings and radiuses = every coordinate',
        () {
      final c = DirectionsService.corridorChain(
          origin: origin, destination: dest, waypoints: [stop], via: [v0, v1, v2]);
      final p = DirectionsService.mapboxSilentViaParams(c, originHeadingDeg: 271.6);
      final q = Uri.splitQueryString(p.substring(1));
      expect(q['waypoints'], '0;2;5');
      expect(q['bearings']!.split(';'), ['272,45', '180,45', '', '175,45', '170,45', '']);
      expect(q['radiuses']!.split(';'),
          ['unlimited', '25', 'unlimited', '25', '25', 'unlimited']);
    });

    test('no origin heading: the origin bearing slot stays empty', () {
      final c = DirectionsService.corridorChain(
          origin: origin, destination: dest, via: [v0]);
      final q = Uri.splitQueryString(
          DirectionsService.mapboxSilentViaParams(c).substring(1));
      expect(q['waypoints'], '0;2');
      expect(q['bearings']!.split(';'), ['', '180,45', '']);
    });

    test('without vias the URL is byte for byte the one before', () {
      final before = 'https://api.mapbox.com/directions/v5/mapbox/driving-traffic/'
          '${origin.longitude},${origin.latitude};${stop.longitude},${stop.latitude};'
          '${dest.longitude},${dest.latitude}'
          '?geometries=geojson&overview=full&steps=true&annotations=maxspeed,congestion'
          '&language=es'
          '${DirectionsService.mapboxBearingsParam(90, 3)}'
          '&access_token=tok';
      final now = DirectionsService.mapboxRouteUri(
          mbxProfile: 'driving-traffic',
          origin: origin,
          destination: dest,
          waypoints: [stop],
          language: 'es',
          originHeadingDeg: 90,
          token: 'tok');
      expect(now.toString(), Uri.parse(before).toString());
    });

    test('with vias: chain in route order + the silent params, once', () {
      final u = DirectionsService.mapboxRouteUri(
          mbxProfile: 'driving-traffic',
          origin: origin,
          destination: dest,
          waypoints: [stop],
          originHeadingDeg: 90,
          via: [v1, v0],
          token: 'tok');
      final s = u.toString();
      final chain = u.pathSegments.last.split(';');
      // origin, leg-0 via, stop, leg-1 via, destination — whatever order
      // the vias came in.
      expect(chain, [
        '${origin.longitude},${origin.latitude}',
        '${v0.at.longitude},${v0.at.latitude}',
        '${stop.longitude},${stop.latitude}',
        '${v1.at.longitude},${v1.at.latitude}',
        '${dest.longitude},${dest.latitude}',
      ]);
      expect(u.queryParameters['waypoints'], '0;2;4');
      expect(u.queryParameters['bearings']!.split(';').length, 5);
      expect(u.queryParameters['radiuses']!.split(';').length, 5);
      expect('bearings='.allMatches(s).length, 1,
          reason: 'one bearings list, never the plain one beside it');
      expect(u.queryParameters['annotations'], 'maxspeed,congestion');
    });
  });

  group('the server corridor', () {
    test('denied = no call for 10 minutes', () async {
      var calls = 0;
      DirectionsService.corridorRequest = (body) async {
        calls++;
        return {'available': false, 'reason': 'denied'};
      };
      expect(
          await DirectionsService.fetchTrafficCorridor(
              origin: origin, destination: dest),
          isNull);
      expect(
          await DirectionsService.fetchTrafficCorridor(
              origin: stop, destination: dest),
          isNull);
      expect(calls, 1);
    });

    test('no answer or a throw = null, never an exception', () async {
      DirectionsService.corridorRequest = (body) async => null;
      expect(
          await DirectionsService.fetchTrafficCorridor(
              origin: origin, destination: dest),
          isNull);
      DirectionsService.resetCorridor();
      DirectionsService.corridorRequest = (body) async => throw const SocketException('x');
      expect(
          await DirectionsService.fetchTrafficCorridor(
              origin: origin, destination: dest),
          isNull);
    });

    test('sends the stops and the heading; parses the vias', () async {
      Map<String, dynamic>? sent;
      DirectionsService.corridorRequest = (body) async {
        sent = body;
        return {
          'available': true,
          'duration_s': 1500,
          'distance_m': 22000,
          'via': [
            {'lat': 25.95, 'lng': -80.15, 'bearing': 180, 'leg': 0},
            {'lat': 'bad', 'lng': -80.15},
          ],
        };
      };
      final c = await DirectionsService.fetchTrafficCorridor(
          origin: origin, destination: dest, waypoints: [stop], headingDeg: 12);
      expect(sent!['waypoints'], [
        {'lat': stop.latitude, 'lng': stop.longitude}
      ]);
      expect(sent!['heading'], 12);
      expect(c!.via.length, 1);
      expect(c.via.single.bearing, 180);
      expect(c.distanceMeters, 22000);
    });
  });

  group('getRoute(trafficCorridor: true)', () {
    final seen = <Uri>[];

    Map<String, dynamic> mapboxRoute(double meters, double seconds,
        {int arrivals = 1}) {
      final coords = [
        [origin.longitude, origin.latitude],
        [-80.15, 25.95],
        [dest.longitude, dest.latitude],
      ];
      Map<String, dynamic> step(String type, List c) => {
            'maneuver': {'type': type, 'location': c.first, 'instruction': type},
            'geometry': {'coordinates': c},
            'name': 'Biscayne Blvd',
            'distance': meters / 2,
            'duration': seconds / 2,
          };
      return {
        'code': 'Ok',
        'routes': [
          {
            'distance': meters,
            'duration': seconds,
            'geometry': {'coordinates': coords},
            'legs': [
              {
                'steps': [
                  step('depart', coords.sublist(0, 2)),
                  for (var i = 1; i < arrivals; i++)
                    step('arrive', coords.sublist(1, 2)),
                  step('arrive', coords.sublist(1, 3)),
                ],
                'annotation': {
                  'maxspeed': [
                    {'speed': 56, 'unit': 'km/h'},
                    {'speed': 56, 'unit': 'km/h'},
                  ],
                },
              },
            ],
          },
        ],
      };
    }

    Future<RouteResult?> run(
        Map<String, dynamic> Function(Uri) answer, Future<RouteResult?> Function() f) {
      seen.clear();
      return http.runWithClient(f, () => MockClient((req) async {
            seen.add(req.url);
            return http.Response(jsonEncode(answer(req.url)), 200);
          }));
    }

    bool silent(Uri u) => u.queryParameters.containsKey('waypoints');

    test('a corridor: Mapbox through the vias, one request', () async {
      DirectionsService.corridorRequest = (body) async => {
            'available': true,
            'duration_s': 1500,
            'distance_m': 22000,
            'via': [
              {'lat': 25.95, 'lng': -80.15, 'bearing': 180, 'leg': 0},
              {'lat': 25.85, 'lng': -80.14, 'bearing': 175, 'leg': 0},
            ],
          };
      final r = await run((u) => mapboxRoute(silent(u) ? 22500 : 20000, 1400),
          () => DirectionsService('k').getRoute(
              origin: origin, destination: dest, trafficCorridor: true));
      expect(seen.length, 1);
      expect(silent(seen.single), isTrue);
      expect(seen.single.queryParameters['waypoints'], '0;3');
      expect(r!.distanceMeters, 22500);
      expect(r.speedLimits.isEmpty, isFalse, reason: 'maxspeed still lines up');
    });

    test('Mapbox left the corridor (a loop): the plain route instead',
        () async {
      DirectionsService.corridorRequest = (body) async => {
            'available': true,
            'duration_s': 1500,
            'distance_m': 22000,
            'via': [
              {'lat': 25.95, 'lng': -80.15, 'bearing': 180, 'leg': 0},
            ],
          };
      final r = await run((u) => mapboxRoute(silent(u) ? 31000 : 20000, 1400),
          () => DirectionsService('k').getRoute(
              origin: origin, destination: dest, trafficCorridor: true));
      expect(seen.map(silent), [true, false]);
      expect(r!.distanceMeters, 20000);
    });

    test('no corridor: exactly the request a plain getRoute sends', () async {
      DirectionsService.corridorRequest =
          (body) async => {'available': false, 'reason': 'denied'};
      final a = await run((u) => mapboxRoute(20000, 1400),
          () => DirectionsService('k').getRoute(
              origin: origin, destination: dest, language: 'es',
              trafficCorridor: true));
      final withCorridor = List.of(seen);
      DirectionsService.clearCache();
      final b = await run((u) => mapboxRoute(20000, 1400),
          () => DirectionsService('k').getRoute(
              origin: origin, destination: dest, language: 'es'));
      expect(withCorridor.length, 1);
      expect(withCorridor.single, seen.single);
      expect(a!.distanceMeters, b!.distanceMeters);
    });

    test('rider routes never ask for a corridor', () async {
      var calls = 0;
      DirectionsService.corridorRequest = (body) async {
        calls++;
        return null;
      };
      await run((u) => mapboxRoute(20000, 1400),
          () => DirectionsService('k').getRoute(origin: origin, destination: dest));
      await run((u) => mapboxRoute(20000, 1400),
          () => DirectionsService('k').getRoute(
              origin: stop, destination: dest, profile: 'walking',
              trafficCorridor: true));
      expect(calls, 0);
    });
  });

  group('acceptance and divergence', () {
    RouteResult route(int m, int? s, {List<String> types = const ['depart', 'arrive']}) =>
        RouteResult(
          points: const [origin, dest],
          distanceText: '',
          distanceMeters: m,
          durationText: '',
          startAddress: '',
          endAddress: '',
          durationSeconds: s,
          steps: [
            for (final t in types)
              NavStep(
                  maneuverType: t,
                  modifier: '',
                  location: origin,
                  name: '',
                  distanceMeters: 0,
                  durationSeconds: 0,
                  instruction: ''),
          ],
        );
    const c = TrafficCorridor(
        via: [v0], distanceMeters: 20000, durationSeconds: 1200);

    test('Google road within tolerance is accepted', () {
      expect(DirectionsService.corridorRouteAcceptable(route(22000, 1500), c),
          isTrue);
    });
    test('a loop (too long or too slow) is refused', () {
      expect(DirectionsService.corridorRouteAcceptable(route(24000, 1300), c),
          isFalse);
      expect(DirectionsService.corridorRouteAcceptable(route(20000, 2000), c),
          isFalse);
    });
    test('a via that became an arrival is refused', () {
      expect(
          DirectionsService.corridorRouteAcceptable(
              route(20000, 1200, types: ['depart', 'arrive', 'depart', 'arrive']),
              c),
          isFalse);
      expect(
          DirectionsService.corridorRouteAcceptable(
              route(20000, 1200, types: ['depart', 'arrive', 'depart', 'arrive']),
              c,
              stops: 1),
          isTrue);
    });

    test('same road = no divergence; a parallel street = divergence', () {
      List<LatLng> line(double lng) =>
          [for (var i = 0; i <= 40; i++) LatLng(25.80 + i * 0.0005, lng)];
      final a = line(-80.1900);
      // The car moved 300 m along it: same road.
      expect(DirectionsService.routesDiverge(a, a.sublist(6)), isFalse);
      // One block east (~100 m): another road.
      expect(DirectionsService.routesDiverge(a, line(-80.1890)), isTrue);
    });
  });

  test('the nav opts in; the next-leg preview and Evitar do not', () {
    final nav = File('lib/screens/driver/driver_nav_view.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect('trafficCorridor: !_zone'.allMatches(nav).length, 1);
    final src = File('lib/services/directions_service.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(src.contains('bool trafficCorridor = false'), isTrue,
        reason: 'opt-in: rider quotes and estimates never pay a Google call');
  });
}
