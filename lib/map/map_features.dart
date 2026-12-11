import 'package:flutter/foundation.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import '../models/lat_lng.dart';
import '../utils/place_label.dart';
import 'dest_building.dart';
import 'place_door.dart';

/// What the map drew around a point: building footprints, drivable roads
/// and the names it writes on places. Read from the style's own layers —
/// no network, no cost — by the pin pages ("Ajusta tu punto", "Define tu
/// destino") to find doors and names (owner 2026-12-10).
class MapFeatures {
  const MapFeatures({
    required this.footprints,
    required this.roads,
    required this.pois,
  });

  final List<List<LatLng>> footprints;
  final List<NamedRoad> roads;
  final List<({LatLng at, String name})> pois;

  /// Everything within [radiusPx] of [at] on [map], or null when the map
  /// cannot answer (torn down, style reloading). [layers] caches the style's
  /// layer ids between calls; a failure clears it.
  static Future<MapFeatures?> around(
    mapbox.MapboxMap map,
    LatLng at, {
    required MapStyleLayersCache layers,
    double radiusPx = 140,
  }) async {
    try {
      final ids = layers.value ??= MapStyleLayers.from(
          (await map.style.getStyleLayers()).whereType<mapbox.StyleObjectInfo>());
      final px = await map.pixelForCoordinate(
          mapbox.Point(coordinates: mapbox.Position(at.longitude, at.latitude)));
      final box = mapbox.RenderedQueryGeometry.fromScreenBox(mapbox.ScreenBox(
        min: mapbox.ScreenCoordinate(x: px.x - radiusPx, y: px.y - radiusPx),
        max: mapbox.ScreenCoordinate(x: px.x + radiusPx, y: px.y + radiusPx),
      ));
      Future<List<Object?>> query(List<String> layerIds) async {
        if (layerIds.isEmpty) return const [];
        final hits = await map.queryRenderedFeatures(
            box, mapbox.RenderedQueryOptions(layerIds: layerIds, filter: null));
        return [for (final h in hits) h?.queriedFeature.feature];
      }

      return MapFeatures(
        footprints: DestBuilding.footprints(await query(ids.buildings)),
        roads: PlaceDoor.parseRoads(await query(ids.roads)),
        pois: parsePois(await query(ids.pois)),
      );
    } catch (e) {
      layers.value = null;
      debugPrint('[MapFeatures] query failed: $e');
      return null;
    }
  }

  /// Named place points from rendered `poi-label` features.
  static List<({LatLng at, String name})> parsePois(Iterable<Object?> feats) {
    final out = <({LatLng at, String name})>[];
    for (final f in feats) {
      if (f is! Map) continue;
      final props = f['properties'];
      final geom = f['geometry'];
      if (props is! Map || geom is! Map || geom['type'] != 'Point') continue;
      final name = props['name']?.toString().trim() ?? '';
      final c = geom['coordinates'];
      if (name.isEmpty || c is! List || c.length < 2) continue;
      final lng = c[0], lat = c[1];
      if (lng is! num || lat is! num) continue;
      out.add((at: LatLng(lat.toDouble(), lng.toDouble()), name: name));
    }
    return out;
  }
}

/// The style's layers the pin pages read (dark-v11 names).
class MapStyleLayers {
  const MapStyleLayers(this.buildings, this.roads, this.pois);

  factory MapStyleLayers.from(Iterable<mapbox.StyleObjectInfo> layers) =>
      MapStyleLayers(
        [
          for (final l in layers)
            if (l.type == 'fill' && l.id.startsWith('building')) l.id,
        ],
        [
          for (final l in layers)
            if (l.type == 'line' &&
                (l.id.startsWith('road-') ||
                    l.id.startsWith('bridge-') ||
                    l.id.startsWith('tunnel-')))
              l.id,
        ],
        [
          for (final l in layers)
            if (l.type == 'symbol' && l.id == 'poi-label') l.id,
        ],
      );

  final List<String> buildings;
  final List<String> roads;
  final List<String> pois;
}

/// A holder for the cached layer ids of one map.
class MapStyleLayersCache {
  MapStyleLayers? value;
}

/// The business name in front of the address for a pin at [target]
/// (owner 2026-12-10): the business the rider picked ([place]) only while
/// the pin is at its building or within [snapM] of its door; another
/// building takes the name the map writes on it; else none. Without map
/// data ([feats] null) the old radius decides.
String? nameAtPin({
  required RecentPlace? place,
  required LatLng? placeDoor,
  required LatLng target,
  required List<LatLng>? ring,
  required MapFeatures? feats,
  double snapM = 25,
}) {
  if (place != null) {
    final p = LatLng(place.placeLat, place.placeLng);
    final atPlace = (ring != null && DestBuilding.contains(ring, p)) ||
        (placeDoor != null &&
            metersBetween(target.latitude, target.longitude,
                    placeDoor.latitude, placeDoor.longitude) <=
                snapM) ||
        (feats == null &&
            metersBetween(target.latitude, target.longitude, place.lat,
                    place.lng) <=
                kPlaceNameRadiusM);
    if (atPlace) return place.name;
  }
  if (ring == null || feats == null) return null;
  for (final poi in feats.pois) {
    if (DestBuilding.contains(ring, poi.at) ||
        DestBuilding.edgeDistanceM(ring, poi.at) <= 10) {
      return poi.name;
    }
  }
  return null;
}
