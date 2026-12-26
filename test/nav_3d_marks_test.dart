import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cruise_app/map/dest_building.dart';
import 'package:cruise_app/map/dest_building_3d.dart';
import 'package:cruise_app/map/nav_sign_badges.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:cruise_app/widgets/gold_location_dot.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Owner 2026-12-14: the arrow D lying on the tilted street in 3D, the
/// pickup / dropoff building raised in gold, the round traffic-light and
/// stop badges, the closer and more tilted camera with the turn box 7 pt
/// higher (drawings 6dK7Fr3QhmqTdpcF6dg4Yg, AUiBuRD95GJaiTYXTEsQtg,
/// 6WHpcmTZgxWTJwFsyTaLet, Qe7fUpYhWSFffaWy7ttQtQ, UGbzFQrRvTbcPANofmB7e7).
void main() {
  final nav = File('lib/screens/driver/driver_nav_view.dart')
      .readAsStringSync()
      .replaceAll('\r\n', '\n');

  Future<ByteData> paint(void Function(Canvas c) draw) async {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec, const Rect.fromLTWH(0, 0, 160, 160));
    draw(c);
    final img = await rec.endRecording().toImage(160, 160);
    final data = (await img.toByteData())!;
    img.dispose();
    return data;
  }

  /// Rows / columns of the 160×160 image with any painted pixel.
  ({int top, int bottom, int left, int right}) extent(ByteData d) {
    var top = 160, bottom = -1, left = 160, right = -1;
    for (var y = 0; y < 160; y++) {
      for (var x = 0; x < 160; x++) {
        final a = d.getUint8((y * 160 + x) * 4 + 3);
        if (a < 200) continue; // the shadow's soft edge does not count
        if (y < top) top = y;
        if (y > bottom) bottom = y;
        if (x < left) left = x;
        if (x > right) right = x;
      }
    }
    return (top: top, bottom: bottom, left: left, right: right);
  }

  testWidgets('the badge lies on the street at the chase tilt, never stretched',
      (t) async {
    await t.runAsync(() async {
      const c = Offset(80, 80);
      final flat = extent(await paint((canvas) {
        GoldLocationDot.paintHeadingBadge(canvas, c);
      }));
      final lying = extent(await paint((canvas) {
        GoldLocationDot.paintHeadingBadge3d(canvas, c, bearing: 0, pitch: 52);
      }));
      final flatW = flat.right - flat.left, flatH = flat.bottom - flat.top;
      final w = lying.right - lying.left, h = lying.bottom - lying.top;
      expect(flatH, closeTo(flatW, 2), reason: 'top-down: a round disc');
      expect(w, closeTo(flatW, 3), reason: 'as wide as ever');
      expect(h, lessThan(flatH * 0.8),
          reason: 'an ellipse on the tilted ground (with its band)');
      expect(h, greaterThan(flatH * 0.5));
    });
  });

  testWidgets('at pitch 0 the overlay paints today\'s flat badge', (t) async {
    await t.pumpWidget(const MaterialApp(
      home: Center(child: GoldLocationDotOverlay(bearing: 30)),
    ));
    final w = t.widget<GoldLocationDotOverlay>(find.byType(GoldLocationDotOverlay));
    expect(w.pitch, 0);
    expect(GoldLocationDot.flatBelowPitchDeg, 0.5);
    final src = File('lib/widgets/gold_location_dot.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(src, contains('pitch >= GoldLocationDot.flatBelowPitchDeg'));
    expect(src, contains('static const double _k3d = _dotR / 26.0;'),
        reason: 'the approved video\'s math, scaled to this canvas');
  });

  test('the nav overlay and the online map pass the live pitch', () {
    expect(nav, contains('pitch: _arrowPitch.value,'));
    expect(nav, contains('_arrowPitch.value = _pitch;'));
    expect(nav, contains('_arrowPitch.dispose();'));
    final online = File('lib/screens/driver/driver_online_widgets.dart')
        .readAsStringSync();
    expect(online, contains('GoldLocationDotOverlay(bearing: bearing, pitch: pitch)'));
  });

  test('camera 17.3 / 52 and the turn box 7 pt higher', () {
    // City pace is still 17.3 / 52; the numbers live in NavCameraPose
    // since the six-pose rule of 2026-12-25.
    expect(nav, contains('double _chaseZoom = NavCameraPose.cityZoom;'));
    expect(nav, contains('static const _chasePitch = NavCameraPose.cityPitch;'));
    final pose = File('lib/map/nav_camera_pose.dart').readAsStringSync();
    expect(pose, contains('cityZoom = 17.3'));
    expect(pose, contains('cityPitch = 52'));
    expect(nav, contains('top: media.padding.top + 3,'));
    // The opening camera keeps sharing the chase pose and inset (regla #51).
    final cam = nav.substring(nav.indexOf('cameraOptions: mapbox.CameraOptions('));
    expect(cam.substring(0, 900), contains('zoom: NavCameraPose.cityZoom,'));
    expect(cam.substring(0, 900), contains('pitch: _chasePitch,'));
    expect(cam.substring(0, 900), contains('top: media.padding.top + 240,'));
  });

  group('the building in 3D', () {
    test('its height from the tile, at least 6 m, standing on its base', () {
      expect(DestBuilding3d.heights(null, null), (top: 6.0, base: 0.0));
      expect(DestBuilding3d.heights(3, null), (top: 6.0, base: 0.0));
      expect(DestBuilding3d.heights(77, 0), (top: 77.0, base: 0.0));
      expect(DestBuilding3d.heights(40, 12), (top: 40.0, base: 12.0));
      expect(DestBuilding3d.heights(10, 10), (top: 10.0, base: 0.0),
          reason: 'bad data stands on the ground');
    });

    test('the pick carries the chosen building\'s height', () {
      const dest = LatLng(25.9850, -80.1380);
      Map<String, Object?> bldg(Object id, double lat, double h) => {
            'id': id,
            'properties': {'height': h, 'min_height': 0},
            'geometry': {
              'type': 'Polygon',
              'coordinates': [
                [
                  [-80.1381, lat - 0.0001],
                  [-80.1379, lat - 0.0001],
                  [-80.1379, lat + 0.0001],
                  [-80.1381, lat + 0.0001],
                  [-80.1381, lat - 0.0001],
                ],
              ],
            },
          };
      final got = DestBuilding.pickWithHeight(
          [bldg(1, 25.9850, 77), bldg(2, 25.9860, 9)], dest);
      expect(got, isNotNull);
      expect(got!.height, 77);
      expect(got.minHeight, 0);
      expect(DestBuilding.pick([bldg(1, 25.9850, 77)], dest), isNotNull,
          reason: 'the old entry point still answers');
    });

    test('the nav raises it under the route and cleans it up', () {
      expect(nav, contains('final raised = await _bldg3d.show('));
      expect(nav, contains('below: [_routeLine.layerId, ...GradientRouteLine.aboveLayers],'));
      expect(nav, contains('rise: _bldgRisenFor != dest,'));
      expect(nav, contains('if (_bldg3d.isShown) unawaited(_bldg3d.clear(map));'),
          reason: 'a new destination takes the old one off');
      expect(nav, contains('_bldgDone = false;\n        _bldg3d.forget();'),
          reason: 'a dead surface forgets it');
      expect(nav, contains('unawaited(_bldg3d.setLow(map, _overview));'),
          reason: 'low in the overview, never hiding the route');
      final src = File('lib/map/dest_building_3d.dart').readAsStringSync();
      expect(src, contains('fillExtrusionOpacity: 0.92,'));
      expect(src, contains('fillExtrusionVerticalGradient: true,'));
      expect(src, contains('static const int riseMs = 800;'));
    });
  });

  testWidgets('the sign badges rasterise at the device ratio', (t) async {
    await t.runAsync(() async {
      for (final stop in [false, true]) {
        final png = await NavSignBadge.rasterize(stop: stop, pixelRatio: 3);
        expect(png, isNotNull);
        final codec = await ui.instantiateImageCodec(png!);
        final frame = await codec.getNextFrame();
        expect(frame.image.width, (NavSignBadge.width * 3).round());
        expect(frame.image.height, (NavSignBadge.height * 3).round());
        frame.image.dispose();
      }
    });
    expect(nav, contains('NavSignBadge.rasterize(stop: false'));
    expect(nav, contains("GoogleFonts.inter(fontWeight: FontWeight.w900)"));
    expect(nav, contains('iconAnchor: mapbox.IconAnchor.BOTTOM,'));
  });
}
