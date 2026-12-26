import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:cruise_app/map/nav_night_style.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The night map of the driver's navigation (owner 2026-12-25, drawing
/// https://claude.ai/artifact/SP67Zmu6Kvx4Q6XE6Ni9bT). The layers are the
/// website's, and each check below is one thing the owner asked for on the
/// drawing.
void main() {
  final roads = NavNightStyle.roadLayers();
  Map<String, Object> layer(String id) =>
      roads.firstWhere((l) => l['id'] == id);
  String filterOf(String id) => jsonEncode(layer(id)['filter']);

  test('every layer is plain JSON the map can take', () {
    for (final l in [...roads, NavNightStyle.shieldLayer()]) {
      final back = jsonDecode(jsonEncode(l)) as Map<String, dynamic>;
      expect(back['id'], isNotEmpty);
      expect(back['source'], 'composite');
      expect(back['source-layer'], 'road');
      expect(back['type'], anyOf('line', 'symbol'));
    }
    final ids = roads.map((l) => l['id']).toList();
    expect(ids.toSet().length, ids.length, reason: 'no id twice');
  });

  test('bridges are a second pass, drawn after the ground roads', () {
    final ids = roads.map((l) => l['id']! as String).toList();
    final firstBridge = ids.indexWhere((i) => i.endsWith('-br'));
    expect(firstBridge, greaterThan(0));
    expect(ids.sublist(firstBridge).every((i) => i.endsWith('-br')), isTrue,
        reason: 'the road above covers the one below');
    expect(filterOf('b2-hw-case'), contains('"!=",["get","structure"],"bridge"'));
    expect(filterOf('b2-hw-case-br'),
        contains('"==",["get","structure"],"bridge"'));
  });

  test('lane dashes are part of the road drawing, not a layer on top', () {
    for (final id in ['b2-lane-a', 'b2-lane-a-br', 'b2-lane-c', 'b2-lane-c-br']) {
      final paint = layer(id)['paint']! as Map;
      expect(paint['line-pattern'], anyOf('b2-pat-hw', 'b2-pat-av'));
      expect(paint.containsKey('line-dasharray'), isFalse,
          reason: 'a dash layer shows through the bridge above');
    }
  });

  test('the ramp outline ends flat (no dark arc on the road it joins)', () {
    for (final id in ['b2-ramp-case', 'b2-ramp-case-br']) {
      expect((layer(id)['layout']! as Map)['line-cap'], 'butt');
    }
  });

  test('one-way arrows: ground roads only, and inside a lane', () {
    final ids = roads.map((l) => l['id']! as String);
    expect(ids.where((i) => i.startsWith('b2-arrows')).toList(),
        ['b2-arrows', 'b2-arrows-m'],
        reason: 'on stacked bridges they crossed each other');
    expect(filterOf('b2-arrows'), contains('"!=",["get","structure"],"bridge"'));
    expect(filterOf('b2-arrows'), contains('oneway'));
    expect((layer('b2-arrows-m')['layout']! as Map).containsKey('icon-offset'),
        isTrue,
        reason: 'an avenue has a centre dash: the arrow goes in the right lane');
    expect((layer('b2-arrows')['layout']! as Map).containsKey('icon-offset'),
        isFalse);
  });

  test('the motorway is light blue, never gold (gold is the route)', () {
    final base = NavNightStyle.baseProperties();
    final colors = jsonEncode(base['road-simple']!['line-color']).toLowerCase();
    expect(colors, contains('#7383b0'));
    expect(colors, isNot(contains('#d4af37')));
    expect(colors, isNot(contains('#e8c5')));
    expect(base['bridge-case-simple']!.containsKey('line-opacity'), isTrue,
        reason: 'the base bridge outline fades out under these roads');
    expect(base.containsKey('poi-label'), isTrue);
  });

  test('every image a layer names is drawn here', () {
    final images = NavNightStyle.images();
    final all = jsonEncode([
      ...roads,
      NavNightStyle.shieldLayer(),
      NavNightStyle.baseProperties(),
    ]);
    for (final m in RegExp(r'"(b2-pat-[a-z]+|b2-arrow|b2-sh-[a-z])"').allMatches(all)) {
      expect(images.containsKey(m.group(1)), isTrue, reason: m.group(1)!);
    }
    for (final k in [
      'food', 'grocery', 'shop', 'health', 'fuel', 'stay', 'park', 'other'
    ]) {
      expect(images.containsKey('b2-poi-$k'), isTrue, reason: k);
    }
    expect(images.keys.any((k) => k.contains('light')), isFalse,
        reason: 'the navigation draws its own lights, on the route only');
  });

  testWidgets('every image paints without throwing', (t) async {
    for (final e in NavNightStyle.images().entries) {
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      e.value.$3(c);
      rec.endRecording().dispose();
    }
    expect(t.takeException(), isNull);
  });

  test('the navigation applies it after its theme, guarded', () {
    final nav = File('lib/screens/driver/driver_nav_view.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    final i = nav.indexOf('MapTheme.applyNavyGold(m);');
    final j = nav.indexOf('NavNightStyle.apply(m)');
    expect(i, isNonNegative);
    expect(j, greaterThan(i));
    final src = File('lib/map/nav_night_style.dart').readAsStringSync();
    expect('catch (_)'.allMatches(src).length, greaterThanOrEqualTo(5),
        reason: 'a refused layer must leave the map as it was');
  });
}
