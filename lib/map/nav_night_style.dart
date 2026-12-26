import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

/// The "night" map of the driver's navigation: roads with their real width
/// and lane dashes, ramps, route shields, one-way arrows and coloured
/// places — the map the owner approved on the website and then for the
/// navigation (2026-12-25, drawing
/// https://claude.ai/artifact/SP67Zmu6Kvx4Q6XE6Ni9bT).
///
/// It is the same style as `assets/map-style.js` / `assets/book2/core.js`
/// of the website (repo cruisewebsite), layer for layer: change one, change
/// the other. Everything comes from the tiles the map already downloaded.
///
/// Decisions that are easy to undo by accident:
///  * the motorway is light blue, never gold — gold is the route line;
///  * lane dashes are PART of the road drawing (a line-pattern: asphalt +
///    dashes) and bridges are a second pass, so the road above covers the
///    one below and its dashes do not show through;
///  * the ramp outline ends flat (a round tip drew a dark arc on the road
///    it joins) and the base style's wide bridge outline fades out;
///  * one-way arrows are thin, fit inside a lane and go only on ground-level
///    roads (on stacked bridges they crossed each other);
///  * traffic lights are NOT here: the navigation draws its own, only those
///    on the route (regla #53).
///
/// Every call is guarded: if the map refuses a layer the navigation keeps
/// the map it had. Nothing here has been checked on a phone from this
/// machine (Mapbox does not run in tests or on the web build).
class NavNightStyle {
  NavNightStyle._();

  static const String _src = 'composite';
  static const String _land = '#111a31';

  static const List<Object> _line = [
    '==',
    ['geometry-type'],
    'LineString'
  ];
  static const List<Object> _big = [
    'match',
    ['get', 'class'],
    ['motorway', 'trunk'],
    true,
    false
  ];
  static const List<Object> _mid = [
    'match',
    ['get', 'class'],
    ['primary', 'secondary'],
    true,
    false
  ];
  static const List<Object> _ramp = [
    'match',
    ['get', 'class'],
    ['motorway_link', 'trunk_link'],
    true,
    false
  ];
  static const List<Object> _ground = [
    '!=',
    ['get', 'structure'],
    'bridge'
  ];
  static const List<Object> _bridge = [
    '==',
    ['get', 'structure'],
    'bridge'
  ];

  /// The road surface's width in px by zoom, times [k].
  static List<Object> wide(double k) => [
        'interpolate',
        ['exponential', 1.6],
        ['zoom'],
        13.5, 2.6 * k,
        15, 8 * k,
        16, 13 * k,
        17, 21 * k,
        18, 33 * k,
      ];

  static Map<String, Object> _lineLayer(
    String id,
    List<Object> pass,
    List<Object> cls, {
    required double minzoom,
    double? maxzoom,
    required String cap,
    required Map<String, Object> paint,
  }) =>
      {
        'id': id,
        'type': 'line',
        'source': _src,
        'source-layer': 'road',
        'minzoom': minzoom,
        if (maxzoom != null) 'maxzoom': maxzoom,
        'filter': ['all', _line, pass, cls],
        'layout': {'line-cap': cap, 'line-join': 'round'},
        'paint': paint,
      };

  static List<Map<String, Object>> _surface(String s, List<Object> pass) => [
        // Ramps: a street too, narrower. The outline ends flat.
        _lineLayer('b2-ramp-case$s', pass, _ramp,
            minzoom: 13.5,
            cap: 'butt',
            paint: {'line-color': '#0b1226', 'line-width': wide(.62)}),
        _lineLayer('b2-ramp$s', pass, _ramp,
            minzoom: 13.5,
            cap: 'round',
            paint: {'line-color': '#56669a', 'line-width': wide(.52)}),
        _lineLayer('b2-hw-case$s', pass, _big,
            minzoom: 13.5,
            cap: 'butt',
            paint: {'line-color': '#0b1226', 'line-width': wide(1.1)}),
        // The plain surface only below the zoom where the patterned one
        // (asphalt + dashes) takes over: one layer less to draw up close.
        _lineLayer('b2-hw$s', pass, _big,
            minzoom: 13.5,
            maxzoom: 16.05,
            cap: 'butt',
            paint: {'line-color': '#6272a4', 'line-width': wide(1)}),
        _lineLayer('b2-av-case$s', pass, _mid,
            minzoom: 14.5,
            cap: 'butt',
            paint: {'line-color': '#0b1226', 'line-width': wide(.78)}),
        _lineLayer('b2-av$s', pass, _mid,
            minzoom: 14.5,
            maxzoom: 16.45,
            cap: 'butt',
            paint: {'line-color': '#465480', 'line-width': wide(.68)}),
        _pattern('b2-lane-a$s', pass, _big, 'b2-pat-hw', 1, 15.4),
        _pattern('b2-lane-c$s', pass, _mid, 'b2-pat-av', .68, 15.8),
      ];

  static Map<String, Object> _pattern(String id, List<Object> pass,
          List<Object> cls, String image, double k, double z0) =>
      _lineLayer(id, pass, cls, minzoom: z0, cap: 'butt', paint: {
        'line-pattern': image,
        'line-width': wide(k),
        'line-opacity': [
          'interpolate',
          ['linear'],
          ['zoom'],
          z0, 0,
          z0 + .6, 1,
        ],
      });

  static Map<String, Object> _arrows(String id, List<Object> cls,
      {required bool rightLane}) =>
      {
        'id': id,
        'type': 'symbol',
        'source': _src,
        'source-layer': 'road',
        'minzoom': 16.4,
        'filter': [
          'all',
          _line,
          _ground,
          [
            '==',
            [
              'to-string',
              ['get', 'oneway']
            ],
            'true'
          ],
          cls,
        ],
        'layout': {
          'symbol-placement': 'line',
          'symbol-spacing': [
            'interpolate',
            ['linear'],
            ['zoom'],
            16.4, 170,
            18, 260,
          ],
          'icon-image': 'b2-arrow',
          'icon-rotation-alignment': 'map',
          'icon-pitch-alignment': 'map',
          'icon-size': [
            'interpolate',
            ['linear'],
            ['zoom'],
            16.4, .7,
            18, 1.05,
          ],
          'icon-allow-overlap': true,
          'icon-ignore-placement': true,
          'icon-padding': 2,
          if (rightLane)
            'icon-offset': [
              'interpolate',
              ['linear'],
              ['zoom'],
              16.4,
              [
                'literal',
                [0, 3.5]
              ],
              18,
              [
                'literal',
                [0, 5.4]
              ],
            ],
        },
        'paint': {
          'icon-opacity': [
            'interpolate',
            ['linear'],
            ['zoom'],
            16.4, 0,
            16.9, 1,
          ],
        },
      };

  /// The road layers, in drawing order: ground first, its arrows, then the
  /// bridges on top. They go under the street names.
  static List<Map<String, Object>> roadLayers() => [
        ..._surface('', _ground),
        _arrows(
            'b2-arrows',
            const [
              'match',
              ['get', 'class'],
              [
                'motorway',
                'trunk',
                'tertiary',
                'street',
                'motorway_link',
                'trunk_link',
                'primary_link',
                'secondary_link'
              ],
              true,
              false
            ],
            rightLane: false),
        _arrows('b2-arrows-m', _mid, rightLane: true),
        ..._surface('-br', _bridge),
      ];

  /// Route shields (595, 84) with the tile's number: few, viewport-aligned.
  static Map<String, Object> shieldLayer() {
    const interstate = [
      'in',
      'interstate',
      [
        'coalesce',
        ['get', 'shield'],
        ''
      ]
    ];
    return {
      'id': 'b2-shields',
      'type': 'symbol',
      'source': _src,
      'source-layer': 'road',
      'minzoom': 10.5,
      'filter': [
        'all',
        _line,
        ['has', 'ref'],
        [
          '<=',
          [
            'length',
            ['get', 'ref']
          ],
          5
        ],
        [
          'match',
          ['get', 'class'],
          ['motorway', 'trunk', 'primary', 'secondary'],
          true,
          false
        ],
      ],
      'layout': {
        'symbol-placement': 'line',
        'symbol-spacing': [
          'interpolate',
          ['linear'],
          ['zoom'],
          11, 700,
          16, 1100,
        ],
        'icon-padding': 70,
        'icon-image': ['case', interstate, 'b2-sh-i', 'b2-sh-r'],
        'icon-rotation-alignment': 'viewport',
        'text-rotation-alignment': 'viewport',
        'text-pitch-alignment': 'viewport',
        'icon-pitch-alignment': 'viewport',
        'text-field': ['get', 'ref'],
        'text-font': ['DIN Pro Bold', 'Arial Unicode MS Bold'],
        'text-size': 10.5,
        'text-letter-spacing': .02,
        'text-offset': [
          'case',
          interstate,
          [
            'literal',
            [0, .18]
          ],
          [
            'literal',
            [0, .05]
          ],
        ],
        'icon-size': [
          'interpolate',
          ['linear'],
          ['zoom'],
          11, .78,
          16, 1,
        ],
      },
      'paint': {
        'text-color': ['case', interstate, '#ffffff', '#10131c'],
      },
    };
  }

  /// Colours and fonts on layers the base style already has: layer id →
  /// its properties.
  static Map<String, Map<String, Object>> baseProperties() {
    const byClass = [
      'match',
      ['get', 'class'],
      ['motorway', 'trunk'],
      '#7383b0',
      ['motorway_link', 'trunk_link'],
      '#5f6f9c',
      'primary',
      '#5c6b93',
      ['secondary', 'tertiary'],
      '#445278',
      '#2c3858',
    ];
    const font = ['Roboto Medium', 'Arial Unicode MS Regular'];
    const kind = [
      'match',
      [
        'coalesce',
        ['get', 'class'],
        ''
      ],
      ['food_and_drink'],
      'food',
      ['food_and_drink_stores'],
      'grocery',
      ['store_like', 'commercial_services'],
      'shop',
      ['medical'],
      'health',
      ['motorist'],
      'fuel',
      ['lodging'],
      'stay',
      ['park_like'],
      'park',
      'other',
    ];
    final out = <String, Map<String, Object>>{
      for (final id in const ['road-simple', 'bridge-simple', 'tunnel-simple'])
        id: {'line-color': byClass},
      'bridge-case-simple': {
        'line-color': '#0a1124',
        // The base style's wide dark bridge outline showed at the sides of
        // these roads and stopped dead where the bridge starts.
        'line-opacity': [
          'interpolate',
          ['linear'],
          ['zoom'],
          13.3, 1,
          14, 0,
        ],
      },
      'land': {'background-color': _land},
      'water': {'fill-color': '#060c1a'},
      'waterway': {'line-color': '#060c1a'},
      'landuse': {
        'fill-color': [
          'match',
          ['get', 'class'],
          [
            'park',
            'pitch',
            'golf_course',
            'cemetery',
            'grass',
            'wood',
            'scrub'
          ],
          '#112b2c',
          '#141f3b',
        ],
      },
      'landcover': {'fill-color': '#112b2c'},
      'national-park': {'fill-color': '#112b2c'},
      'aeroway-polygon': {'fill-color': '#1c2a4d'},
      'aeroway-line': {'line-color': '#31416d'},
      'building': {'fill-color': '#17223f'},
      'road-label-simple': {
        'text-font': font,
        'text-color': '#93a0bd',
        'text-halo-color': _land,
        'text-halo-width': 1.2,
        // Until close, only the names of the main roads.
        'filter': [
          'all',
          ['has', 'name'],
          [
            'step',
            ['zoom'],
            [
              'match',
              ['get', 'class'],
              ['motorway', 'trunk', 'primary', 'secondary'],
              true,
              false
            ],
            14,
            true,
          ],
        ],
      },
      for (final id in const [
        'settlement-major-label',
        'settlement-minor-label'
      ])
        id: {
          'text-font': font,
          'text-color': '#e3e8f4',
          'text-halo-color': _land,
          'text-halo-width': 1.4,
        },
      'settlement-subdivision-label': {
        'text-font': font,
        'text-color': '#8591ad',
      },
      for (final id in const [
        'natural-point-label',
        'natural-line-label',
        'water-point-label',
        'water-line-label',
        'waterway-label',
        'state-label'
      ])
        id: {'text-font': font},
      'airport-label': {'text-font': font, 'text-color': '#c9d3ea'},
      // Places: a coloured disc and the name in the same colour, to its
      // right.
      'poi-label': {
        'visibility': 'visible',
        'text-font': font,
        'text-halo-color': _land,
        'text-halo-width': 1.2,
        'icon-image': ['concat', 'b2-poi-', kind],
        'icon-size': [
          'interpolate',
          ['linear'],
          ['zoom'],
          14, .7,
          17, 1,
        ],
        'text-anchor': 'left',
        'text-justify': 'left',
        'text-offset': [1.05, 0],
        'text-size': [
          'interpolate',
          ['linear'],
          ['zoom'],
          14, 11.5,
          17, 13.5,
        ],
        'text-max-width': 9,
        'icon-opacity': 1,
        'text-color': [
          'match',
          kind,
          'food', '#ffa565',
          'grocery', '#7ab4ff',
          'shop', '#7ab4ff',
          'health', '#ff8a95',
          'fuel', '#b3a4ff',
          'stay', '#f29bd2',
          'park', '#6fd49a',
          '#a9b8dc',
        ],
        'filter': [
          'all',
          ['has', 'name'],
          [
            '<=',
            ['get', 'filterrank'],
            [
              'step',
              ['zoom'],
              1,
              15, 2,
              16, 3,
              17, 4,
            ],
          ],
        ],
      },
    };
    return out;
  }

  // ── images ────────────────────────────────────────────────────────────

  static Future<Uint8List?> _png(
      double w, double h, void Function(Canvas c) draw) async {
    try {
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      c.scale(2);
      draw(c);
      final img =
          await rec.endRecording().toImage((w * 2).round(), (h * 2).round());
      final bd = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      return bd?.buffer.asUint8List();
    } catch (_) {
      return null;
    }
  }

  static void _roadPattern(Canvas c, Color asphalt, Color dash,
      List<double> ys, double thick) {
    c.drawRect(const Rect.fromLTWH(0, 0, 26, 48), Paint()..color = asphalt);
    final p = Paint()..color = dash;
    for (final y in ys) {
      c.drawRect(Rect.fromLTWH(0, y - thick / 2, 11, thick), p);
    }
  }

  static const Map<String, (Color, IconData?)> _poi = {
    'food': (Color(0xFFF08A3C), Icons.restaurant_rounded),
    'shop': (Color(0xFF3D8BFF), Icons.shopping_bag_rounded),
    'grocery': (Color(0xFF3D8BFF), Icons.shopping_cart_rounded),
    'health': (Color(0xFFEF5565), Icons.add_rounded),
    'fuel': (Color(0xFF8F7CF0), Icons.local_gas_station_rounded),
    'stay': (Color(0xFFE06BB5), Icons.hotel_rounded),
    'park': (Color(0xFF3FB875), Icons.park_rounded),
    'other': (Color(0xFF7D8DB3), null),
  };

  /// The small images the layers use: name → (width, height, painter).
  static Map<String, (double, double, void Function(Canvas))> images() => {
        'b2-pat-hw': (
          26,
          48,
          (c) => _roadPattern(c, const Color(0xFF6272A4),
              const Color(0x9EECF0FA), const [16, 32], 2.2)
        ),
        'b2-pat-av': (
          26,
          48,
          (c) => _roadPattern(c, const Color(0xFF465480),
              const Color(0x80ECF0FA), const [24], 2.4)
        ),
        // The one-way arrow, like the one painted on the asphalt: thin, so
        // it fits inside a lane without touching the dashes.
        'b2-arrow': (
          20,
          8,
          (c) => c.drawPath(
              Path()
                ..moveTo(1, 3.1)
                ..lineTo(11.5, 3.1)
                ..lineTo(11.5, .8)
                ..lineTo(19, 4)
                ..lineTo(11.5, 7.2)
                ..lineTo(11.5, 4.9)
                ..lineTo(1, 4.9)
                ..close(),
              Paint()..color = const Color(0xE6ECF0FA))
        ),
        for (final e in _poi.entries)
          'b2-poi-${e.key}': (
            26,
            26,
            (c) {
              c.drawCircle(const Offset(13, 13), 12,
                  Paint()..color = Colors.white);
              c.drawCircle(
                  const Offset(13, 13), 10.4, Paint()..color = e.value.$1);
              final icon = e.value.$2;
              if (icon == null) {
                c.drawCircle(const Offset(13, 13), 2.9,
                    Paint()..color = Colors.white);
                return;
              }
              final tp = TextPainter(
                textDirection: TextDirection.ltr,
                text: TextSpan(
                  text: String.fromCharCode(icon.codePoint),
                  style: TextStyle(
                    fontFamily: icon.fontFamily,
                    package: icon.fontPackage,
                    fontSize: 14,
                    color: Colors.white,
                    height: 1,
                  ),
                ),
              )..layout();
              tp.paint(c, Offset(13 - tp.width / 2, 13 - tp.height / 2));
            }
          ),
        // Interstate: the blue shield with the red band.
        'b2-sh-i': (
          26,
          26,
          (c) {
            final sh = Path()
              ..moveTo(3, 4.5)
              ..cubicTo(6, 5.5, 9.3, 4.8, 13, 2.5)
              ..cubicTo(16.7, 4.8, 20, 5.5, 23, 4.5)
              ..cubicTo(23.6, 10.8, 22.5, 18.5, 13, 24)
              ..cubicTo(3.5, 18.5, 2.4, 10.8, 3, 4.5)
              ..close();
            c.drawPath(sh, Paint()..color = Colors.white);
            c.save();
            c.translate(13, 13);
            c.scale(.86);
            c.translate(-13, -13);
            c.drawPath(sh, Paint()..color = const Color(0xFF2F66D0));
            c.clipPath(sh);
            c.drawRect(const Rect.fromLTWH(0, 0, 26, 8.6),
                Paint()..color = const Color(0xFFD94A48));
            c.restore();
          }
        ),
        // State or US route: the white plate.
        'b2-sh-r': (
          28,
          22,
          (c) {
            c.drawRRect(
                RRect.fromRectAndRadius(const Rect.fromLTWH(1, 1, 26, 20),
                    const Radius.circular(7)),
                Paint()..color = const Color(0xFF10131C));
            c.drawRRect(
                RRect.fromRectAndRadius(
                    const Rect.fromLTWH(2.4, 2.4, 23.2, 17.2),
                    const Radius.circular(5.6)),
                Paint()..color = const Color(0xFFF4F6FA));
          }
        ),
      };

  // ── applying it ───────────────────────────────────────────────────────

  /// Applies the night map to a loaded style. Safe to call again (a
  /// reloaded style): layers and images already there are left alone.
  /// Returns how many steps the map refused (0 = all in).
  static Future<int> apply(mapbox.MapboxMap map) async {
    final style = map.style;
    var refused = 0;
    Future<bool> has(String id) async {
      try {
        return await style.styleLayerExists(id);
      } catch (_) {
        return false;
      }
    }

    for (final e in images().entries) {
      try {
        if (await style.hasStyleImage(e.key)) continue;
        final png = await _png(e.value.$1, e.value.$2, e.value.$3);
        if (png == null) {
          refused++;
          continue;
        }
        await style.addStyleImage(
          e.key,
          2.0,
          mapbox.MbxImage(
              width: (e.value.$1 * 2).round(),
              height: (e.value.$2 * 2).round(),
              data: png),
          false,
          const [],
          const [],
          null,
        );
      } catch (_) {
        refused++;
      }
    }

    for (final e in baseProperties().entries) {
      if (!await has(e.key)) continue;
      // One property at a time: a property the layer does not take (an
      // older style) must not cost it the others.
      for (final p in e.value.entries) {
        try {
          await style.setStyleLayerProperty(e.key, p.key, p.value);
        } catch (_) {
          refused++;
        }
      }
    }

    final below = await has('road-label-simple') ? 'road-label-simple' : null;
    for (final l in roadLayers()) {
      try {
        if (await has(l['id']! as String)) continue;
        await style.addStyleLayer(jsonEncode(l),
            below == null ? null : mapbox.LayerPosition(below: below));
      } catch (_) {
        refused++;
      }
    }
    try {
      final shields = shieldLayer();
      if (!await has(shields['id']! as String)) {
        final poi = await has('poi-label') ? 'poi-label' : null;
        await style.addStyleLayer(jsonEncode(shields),
            poi == null ? null : mapbox.LayerPosition(below: poi));
      }
    } catch (_) {
      refused++;
    }
    return refused;
  }
}
