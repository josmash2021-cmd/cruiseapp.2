import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:cruise_app/map/tracking_map_camera.dart';
import 'package:cruise_app/models/lat_lng.dart';

/// Owner 2026-12-11, rider trip page: "se duplica el carrito y el dot
/// dorado… si el driver está lejos no se ve ruta completa y si el driver ya
/// se va acercando la cámara no va manteniendo centrada la ruta automático
/// smooth".
///
/// Duplicates: both rider maps made their annotation managers in
/// onMapCreated AND again in onStyleLoaded. A style load does not remove a
/// manager (Mapbox v11 keeps them with their annotations and the plugin
/// never removes one), so the first set's car — and on «Llegó tu
/// conductor» its gold rider dot — stayed frozen next to the live ones.
/// Every test here fails on the code before the fix.
void main() {
  final view =
      File('lib/widgets/tracking/tracking_map_view.dart').readAsStringSync();
  final modes =
      File('lib/widgets/tracking/tracking_camera_modes.dart').readAsStringSync();
  final camera = File('lib/map/tracking_map_camera.dart')
      .readAsStringSync()
      .replaceAll('\r\n', '\n');
  final confirm = File('lib/screens/rider_confirm_pickup_screen.dart')
      .readAsStringSync()
      .replaceAll('\r\n', '\n');

  group('no second set of markers', () {
    test('trip page: the style load retires the old managers first', () {
      final styled = view.indexOf('onStyleLoadedListener: (_) async {');
      expect(styled, isNonNegative);
      final remove = view.indexOf('removeAnnotationManager(old)', styled);
      final create =
          view.indexOf('createPolylineAnnotationManager(', styled);
      expect(remove, greaterThan(styled));
      expect(create, greaterThan(remove),
          reason: 'the old set goes before the new one is made');
      expect(view.indexOf('_mapMgrsReady', styled), lessThan(remove),
          reason: 'waits for onMapCreated to finish its set — otherwise it '
              'could be assigned after the swap and orphan the new one');
    });

    test('trip page: onMapCreated always signals its set is done', () {
      final created = view.indexOf('onMapCreated: (ctrl) async {');
      final end = view.indexOf('onScrollListener:', created);
      final body = view.substring(created, end);
      expect(body, contains('_mapMgrsReady = mgrsReady.future;'));
      expect(body, contains('if (!mounted) return mgrsReady.complete();'));
      expect(body, contains('_carAnnotMgr = car;\n              mgrsReady.complete();'));
    });

    test('«Llegó tu conductor»: one layer setup at a time, old set removed',
        () {
      expect(confirm, contains('Future<void> _setupMiniMapLayersOnce('));
      expect(confirm, contains('.then((_) => _setupMiniMapLayersOnce(ctrl));'),
          reason: 'map-created and style-loaded runs are chained');
      final once = confirm.indexOf('Future<void> _setupMiniMapLayersOnce(');
      final remove = confirm.indexOf('removeAnnotationManager(old)', once);
      final create =
          confirm.indexOf('createCircleAnnotationManager()', once);
      expect(remove, greaterThan(once));
      expect(create, greaterThan(remove));
    });

    test('«Llegó tu conductor»: the marker sync never overlaps itself', () {
      final sync = confirm.indexOf('Future<void> _syncMiniMapMarkers() async {');
      expect(sync, isNonNegative);
      final body = confirm.substring(sync, sync + 500);
      expect(body, contains('if (_markerSyncRunning) {'));
      expect(body, contains('await _syncMiniMapMarkersOnce();'));
      expect(body, contains('while (_markerSyncAgain && mounted);'));
    });
  });

  group('the approach keeps the route framed, smoothly', () {
    test('every frame of the approach goes through the follow framer', () {
      final tick = view.indexOf('void _onCameraTick(Duration elapsed)');
      final end = view.indexOf('/// Identity of the trip frame', tick);
      final body = view.substring(tick, end);
      // The last statement of the tick: the approach follows.
      expect(body.trimRight().endsWith('_followCameraFrame();\n  }'), isTrue);
      expect(modes, contains('bool get _approachFollows => _phase == _TrackPhase.arriving;'));
    });

    test('the follow frame is the box between the guide and the sheet', () {
      // Both the seeding flyTo and every per-frame setCamera carry it —
      // without it the route's centre sat at the screen centre, under the
      // sheet.
      expect('padding: framePad,'.allMatches(camera).length, 2);
      expect(modes, contains('leftPadding: kTrackFrameSidePad,\n      rightPadding: kTrackFrameButtonsPad,\n      // A driver'));
    });

    test('a far driver is never cut by a zoom floor', () {
      expect(camera, contains('double minZoom = 5.0,\n    double maxZoom = 16.0,'),
          reason: 'fitBounds floor was 11 (~9 km across a phone)');
      expect(modes, contains('minZoom: 5.0,'));
    });

    test('zoomToFitSpan uses Mapbox 512-px tiles', () {
      // 0.01° of latitude at the equator = 1113.2 m into a 444 px box.
      const screen = Size(390, 844);
      final z = zoomToFitSpan(
        const LatLng(0, 0),
        const LatLng(0.01, 0),
        screen,
        100,
        300,
      );
      final expected =
          math.log(78271.51696 * 444 / (0.01 * 111320.0)) / math.ln2;
      expect(z, closeTo(expected, 0.001));
      // The 256-px figure (156543) put it one whole level closer: the
      // route came out twice the size of its box.
      expect(z, lessThan(15.0));
    });

    test('a 30 km approach fits on a phone', () {
      const screen = Size(390, 844);
      final z = zoomToFitSpan(
        const LatLng(26.0, -80.2),
        LatLng(26.0 + 30000 / 111320.0, -80.2),
        screen,
        200,
        360,
        leftPadding: 44,
        rightPadding: 78,
        minZoom: 5.0,
        maxZoom: 16.5,
      );
      // metres per pixel at that zoom × the box height ≥ the 30 km span
      final mpp = 78271.51696 * math.cos(26.0 * math.pi / 180) / math.pow(2, z);
      expect(mpp * (844 - 200 - 360), greaterThanOrEqualTo(29999));
      expect(z, greaterThan(5.0));
    });
  });
}
