import 'dart:convert';
import 'dart:io';

import 'package:cruise_app/map/route_label_shield.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

/// Owner 2026-12-11: "letras de las calles no puede aparecer encima de la
/// línea de ruta" (photo: the driver's navigation, "E Hallandale Beach
/// Blvd" written over the gold line). Every route line is drawn OVER the
/// street names and carries a shield that leaves out any name touching it.
void main() {
  String read(String p) =>
      File(p).readAsStringSync().replaceAll('\r\n', '\n');

  test('the shield is placement only and blocks the labels', () {
    final l = RouteLabelShield.layer('x-shield', 'x-src');
    expect(l.symbolPlacement, mapbox.SymbolPlacement.LINE);
    expect(l.iconAllowOverlap, isTrue, reason: 'its squares never drop');
    expect(l.iconIgnorePlacement, isFalse, reason: 'it blocks the labels');
    expect(l.iconImage, RouteLabelShield.imageId);
    expect(l.symbolSpacing, RouteLabelShield.boxPx / 2,
        reason: 'squares overlap: no gap a name could slip into');
    expect(l.iconOpacity, isNull,
        reason: 'a layer at opacity 0 may be skipped — the image is clear');
  });

  test('it sits above every label of dark-v11, top one first', () {
    // dark-v11 (fetched 2026-12-11) ends with these, top last.
    const darkV11Top = 'continent-label';
    expect(RouteLabelShield.topLabelLayers.first, darkV11Top);
    expect(RouteLabelShield.topLabelLayers, contains('road-label-simple'));
    final src = read('lib/map/route_label_shield.dart');
    expect(src, contains('mapbox.LayerPosition(above: top)'));
    expect(src, isNot(contains('await style.addLayer(')),
        reason: 'never on top of the annotations (it would hide a pin)');
  });

  test('the transparent image is a real PNG (both platforms decode PNG)',
      () {
    final src = read('lib/map/route_label_shield.dart');
    final b64 = RegExp(r"'(iVBOR[^']+)'").firstMatch(src)!.group(1)!;
    final png = base64Decode(b64);
    expect(png.sublist(1, 4), 'PNG'.codeUnits);
    // IHDR width/height = boxPx.
    final w = (png[16] << 24) | (png[17] << 16) | (png[18] << 8) | png[19];
    final h = (png[20] << 24) | (png[21] << 16) | (png[22] << 8) | png[23];
    expect([w, h], [RouteLabelShield.boxPx, RouteLabelShield.boxPx]);
  });

  test('the shield source carries every line', () {
    final j = jsonDecode(RouteLabelShield.geoJson(const [
      [LatLng(25.98, -80.14), LatLng(25.97, -80.15)],
      [LatLng(25.9, -80.1)], // too short: skipped
    ])) as Map<String, dynamic>;
    final f = j['features'] as List;
    expect(f, hasLength(1));
    expect((f.first['geometry'] as Map)['coordinates'], [
      [-80.14, 25.98],
      [-80.15, 25.97],
    ]);
  });

  test('the gradient line goes OVER the street names, with its shield', () {
    final g = read('lib/map/gradient_route_line.dart');
    expect(g, contains('mapbox.LayerPosition(above: above)'));
    expect(g, isNot(contains('LayerPosition(below: below)')));
    expect(g, contains('layerId: shieldLayerId, sourceId: sourceId'));
    expect(g, contains('RouteLabelShield.setVisible(map.style, shieldLayerId, false)'),
        reason: 'a hidden line gives the names back');
  });

  test('the rider trip, the choose-car page and the web carry it too', () {
    final track = read('lib/map/tracking_map_route.dart');
    expect(track, contains("RouteLabelShield('cruise-track-route')"));
    expect(track, contains('if (_isLive?.call() != true) return;'),
        reason: 'never written into a map this screen gave away');
    final ride = read('lib/screens/ride_request_map.dart');
    expect(ride, contains('_shieldRoute(points);'));
    expect(ride, contains('_shieldRoute(null);'));
    final web = read('lib/map/web_map_view_web.dart');
    expect(web, contains("'icon-ignore-placement': false,"));
    expect(web, contains("_map.removeLayer('\$sourceId-shield');"));
  });
}
