import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import '../config/api_keys.dart';
import '../config/map_theme.dart';
import '../config/mapbox_config.dart';
import '../l10n/app_localizations.dart';
import '../map/dest_building.dart';
import '../map/map_features.dart';
import '../map/map_surface_coordinator.dart';
import '../map/place_door.dart';
import '../models/lat_lng.dart';
import '../services/haptic_service.dart';
import '../services/places_service.dart';
import '../utils/place_label.dart';
import '../widgets/map/anchored_pin.dart';
import '../widgets/neu_style.dart';

/// "Set your pickup location" — the pickup-confirm page between "Select
/// {tier}" and payment (2026-08-22 spec).
///
/// Lyft mechanics in navy/gold: the pin is a fixed Flutter widget and the
/// map slides underneath (no marker churn = no lag). The pin's TIP is the
/// camera focal point — bottom camera padding lifts the focal point to the
/// pin's anchor (0.33 H, above the sheet), so the pin always points at
/// exactly the coordinate the logic reads (fix 2026-08-30: before, the pin
/// floated at 0.33 H while the logic used raw screen centre, so the pin
/// pointed ~150 m away from the address the client had picked). The pin
/// OPENS anchored on the client's selected pickup — the anchor circle is
/// dropped under the tip on map create and it never auto-moves elsewhere.
/// Small dots suggest the nearest points ON the street grid (queried from
/// the style's road layers — never on water or open land); dropping the pin
/// within 25 m of a suggestion snaps to it and morphs the pin into the
/// "Recommended" pin; dropping it anywhere ELSE spawns a circle anchored
/// at the pin's tip that same instant, with the same morph (user spec
/// 2026-08-25); dragging again turns it back into the plain pin. BOTH
/// states are pins — stem + anchor dot at the tip (2026-08-30 spec). The
/// field opens with the exact address text the client entered; a city-level
/// label ("Pelham, AL 35124") sharpens to the street address of the pin's
/// coordinates, and only a label with a leading street number is
/// forward-geocoded on open so the pin starts on the doorstep — never
/// dragged to the city centroid. The pay button goes white for Apple Pay.
///
/// The Pay button calls [onConfirm] with the final pin + note — the caller
/// (ride_request) runs the existing hold → createTrip pipeline from there.
/// This page never talks to the backend itself.
class SetPickupLocationScreen extends StatefulWidget {
  const SetPickupLocationScreen({
    super.key,
    required this.pickup,
    required this.pickupLabel,
    required this.dropoff,
    required this.dropoffLabel,
    required this.tierName,
    required this.priceText,
    this.scheduledAt,
    required this.paymentLabel,
    required this.isApplePay,
    required this.onConfirm,
  });

  final PlaceDetails pickup;
  final String pickupLabel;
  final PlaceDetails dropoff;
  final String dropoffLabel;
  final String tierName;
  final String priceText;

  /// Set for a reservation: nothing is charged here (the booking holds no
  /// money), so the button reserves — "Reservar ahora · $34.02" — and the
  /// page says when. Null = a ride now, paid with the chosen method.
  final DateTime? scheduledAt;
  final String paymentLabel;
  final bool isApplePay;

  /// Runs the existing payment + booking pipeline with the confirmed pin
  /// and note. Returns `true` once the pipeline has been handed off (its
  /// own UI takes over from the caller's screen), `false` when the payment
  /// failed or was cancelled — in that case this page stays open so the
  /// rider can retry instead of popping into a black screen.
  final Future<bool> Function(PlaceDetails pickup, String note) onConfirm;

  @override
  State<SetPickupLocationScreen> createState() =>
      _SetPickupLocationScreenState();
}

class _SetPickupLocationScreenState extends State<SetPickupLocationScreen>
    with TickerProviderStateMixin {
  static const _gold = Color(0xFFE8C547);
  static const _navy = Color(0xFF0A1128);

  /// The white Apple Pay button only when this tap pays with Apple Pay —
  /// a reservation pays nothing here.
  bool get _applePayLook => widget.isApplePay && widget.scheduledAt == null;

  /// Snap radius to a suggested street point.
  static const _snapMeters = 25.0;

  // Unique per instance — see ride_request_screen's _mapSurfaceOwner.
  static int _nextMapSurfaceId = 0;
  late final String _mapSurfaceOwner = 'SetPickupLoc-${++_nextMapSurfaceId}';
  bool _mapMounted = false;

  mapbox.MapboxMap? _map;
  mapbox.CircleAnnotationManager? _suggestMgr;

  final _places = PlacesService(ApiKeys.webServices);

  late PlaceDetails _pin;
  bool _userMovedMap = false;
  Timer? _geocodeDebounce;
  bool _geocoding = false;

  // ── Suggested street points ──
  List<LatLngSafe> _suggested = const [];

  // ── Where the pin stands (owner 2026-12-10, drawings
  //    https://claude.ai/artifact/GT93ReiigjUsQtzgYm5Pd1 and
  //    https://claude.ai/artifact/TbYGXDazi5Nn768gA5gWvQ) ──
  // The business the rider picked, its building and its DOOR: the stop in
  // front of its own part of the building's front, the face that looks at
  // the street in its address (Mapbox's access point can be on the side).
  RecentPlace? _place;
  LatLngSafe? _placeDoor;

  /// The business name that goes in front of the address (null = only the
  /// street): the picked one while the pin is at it, or the name the map
  /// shows for another building it was dropped on.
  String? _pinName;

  /// What the pin says at rest: its head, «Entrada» or «Recomendado».
  _PinKind _pinKind = _PinKind.plain;

  /// Lifted while the map moves, stuck into the map with its two chevrons
  /// at rest. It arrives lifted and drops once its spot is known.
  late final AnchoredPinMotion _motion;
  bool _opened = false;
  Timer? _openFallback;

  // The building the pin is at, in gold (the driver's navigation marks
  // the same one).
  mapbox.PolygonAnnotationManager? _bldgFillMgr;
  mapbox.PolylineAnnotationManager? _bldgLineMgr;
  List<LatLng>? _shownRing;
  final MapStyleLayersCache _layers = MapStyleLayersCache();

  /// Camera-event gate for the opening settle (user spec 2026-09-16):
  /// creating the map applies center+padding, loads the style and lays the
  /// PlatformView out — all of which can emit scroll/idle events that are
  /// NOT the rider dragging. While false, neither _onScroll nor _onIdle
  /// may run the snap cycle, or the pin re-anchors off the client's pickup
  /// onto whatever suggestion the camera drifted past on its way in.
  bool _bootSettled = false;

  bool _paying = false;
  String _note = '';

  @override
  void initState() {
    super.initState();
    // The field opens with the exact address text the client typed/picked
    // on the search page — the PlaceDetails address can be coarser and
    // must not replace what the client just confirmed.
    final label = widget.pickupLabel.trim();
    _pin = label.isNotEmpty
        ? PlaceDetails(
            address: label, lat: widget.pickup.lat, lng: widget.pickup.lng)
        : widget.pickup;
    _motion = AnchoredPinMotion(this)
      ..lift.value = 1
      ..anchor.value = 0;
    _place = RecentPlaceNames.placeNear(widget.pickup.lat, widget.pickup.lng);
    _pinName = _place?.name;
    // Without a map to wait for (web, a style that never loads) the pin
    // still drops where it is.
    _openFallback = Timer(const Duration(milliseconds: 1800), () {
      unawaited(_resolveOpening());
    });
    _acquireMapSurface();
    // A generic "Current location" placeholder resolves to the real street
    // address right away instead of after the first drag; a city-level
    // label ("Pelham, AL 35124") names a ZIP, not a doorstep, so it
    // sharpens to the street address of the pin's exact coordinates.
    final address = _pin.address.trim();
    if (address.isEmpty || address.toLowerCase() == 'current location') {
      _reverseGeocodeDebounced(_pin.lat, _pin.lng);
    } else if (_isCityLevel(address)) {
      unawaited(_sharpenCityLevelLabel());
    }
  }

  @override
  void dispose() {
    MapSurfaceCoordinator.instance.release(_mapSurfaceOwner);
    _geocodeDebounce?.cancel();
    _openFallback?.cancel();
    _motion.dispose();
    super.dispose();
  }

  // ─────────────────────────────────────────────
  //  Map surface (one native map app-wide)
  // ─────────────────────────────────────────────

  Future<void> _acquireMapSurface() async {
    await MapSurfaceCoordinator.instance.acquire(
      owner: _mapSurfaceOwner,
      onRevoke: () async {
        if (!mounted || !_mapMounted) return;
        _map = null;
        _suggestMgr = null;
        setState(() => _mapMounted = false);
        await surfaceRemoved();
      },
    );
    if (!mounted) {
      MapSurfaceCoordinator.instance.release(_mapSurfaceOwner);
      return;
    }
    setState(() => _mapMounted = true);
  }

  Future<void> _onMapCreated(mapbox.MapboxMap ctrl) async {
    _map = ctrl;
    for (final step in <Future<void> Function()>[
      () => ctrl.scaleBar
          .updateSettings(mapbox.ScaleBarSettings(enabled: false)),
      () =>
          ctrl.compass.updateSettings(mapbox.CompassSettings(enabled: false)),
      () => MapBrand.show(ctrl),
    ]) {
      try {
        await step();
      } catch (_) {}
    }
    // The building under the street points: created first, drawn below.
    _bldgFillMgr = await ctrl.annotations.createPolygonAnnotationManager();
    _bldgLineMgr = await ctrl.annotations.createPolylineAnnotationManager();
    _suggestMgr = await ctrl.annotations.createCircleAnnotationManager();
    // NOTE: the pin NEVER re-geocodes at open (user spec 2026-09-17) — the
    // search page already hands exact Places-details coordinates; a forward
    // geocode of the label dragged the pin tens of metres off the client's
    // spot. City-level TEXT still sharpens (initState), coordinates never.
    // Every scroll/idle before the opening drop is the map initializing,
    // not the rider: _bootSettled turns on when the pin has landed
    // (_resolveOpening, on the first idle or the fallback timer).
  }

  /// Bottom camera padding = the sheet's height share, so the camera focal
  /// point lands on the pin's tip (0.33 H) instead of raw screen centre.
  /// EVERY camera move must carry it or the pin drifts off the coordinate
  /// it points at.
  mapbox.MbxEdgeInsets _cameraPadding() {
    final h = MediaQuery.of(context).size.height;
    return mapbox.MbxEdgeInsets(top: 0, left: 0, bottom: h * 0.34, right: 0);
  }

  /// True for a city-level label — "Pelham, AL 35124" / "Pelham, AL" —
  /// which names a ZIP or a town, not a doorstep. POI names ("Oak
  /// Mountain …") deliberately do NOT match: a place name is exact
  /// information the driver wants to see.
  static bool _isCityLevel(String address) {
    return RegExp(r'^[^,]+,\s*[A-Z]{2}(\s+\d{5}(-\d{4})?)?$')
        .hasMatch(address.trim());
  }

  /// Opening-address sharpen for city-level seeds: the pin's coordinates
  /// are exact even when the text that came with them is not, so the
  /// field upgrades to the street address of those coordinates
  /// (Google-first via [PlacesService.reverseGeocodeDetailed]). Only a
  /// non-city-level answer is adopted — a second ZIP string is not an
  /// upgrade, and the rider keeps the text they confirmed.
  Future<void> _sharpenCityLevelLabel() async {
    try {
      final exact = await _places
          .reverseGeocodeDetailed(lat: _pin.lat, lng: _pin.lng)
          .timeout(const Duration(seconds: 6));
      if (!mounted) return;
      if (exact != null &&
          exact.address.trim().isNotEmpty &&
          !_isCityLevel(exact.address)) {
        setState(() {
          _pin = PlaceDetails(
              address: exact.address, lat: _pin.lat, lng: _pin.lng);
        });
      }
    } catch (_) {}
  }

  // ─────────────────────────────────────────────
  //  Camera lifecycle: lift while dragging, drop + snap on idle
  // ─────────────────────────────────────────────

  void _onScroll() {
    // The map's opening settle is not the rider dragging: boot camera
    // events run no snap cycle.
    if (!_bootSettled) return;
    if (_userMovedMap) return;
    _userMovedMap = true;
    // Pulled out of the map: the chevrons close, the pin rises with its
    // shadow, the pill turns back into the pin and the gold building goes.
    _motion.up(reduceMotion: _reduceMotion);
    if (_pinKind != _PinKind.plain) setState(() => _pinKind = _PinKind.plain);
    unawaited(_showBuilding(null));
  }

  bool get _reduceMotion =>
      MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  /// The first landing (owner 2026-12-10): the pin arrives lifted over
  /// the spot the search picked and drops once its spot is known — the
  /// door of the business the rider picked (front face, its own part of
  /// the building), or the spot itself.
  Future<void> _resolveOpening() async {
    if (_opened || !mounted) return;
    _opened = true;
    _openFallback?.cancel();
    final map = _map;
    var at = LatLngSafe(_pin.lat, _pin.lng);
    List<LatLng>? ring;
    final place = _place;
    if (map != null) {
      final look = place != null
          ? LatLngSafe(place.placeLat, place.placeLng)
          : at;
      final feats = await _mapFeaturesAround(look);
      if (!mounted) return;
      if (feats != null) {
        if (place != null) {
          final p = LatLng(place.placeLat, place.placeLng);
          final door = PlaceDoor.frontDoor(
            place: p,
            address: place.address,
            footprints: feats.footprints,
            roads: feats.roads,
          );
          if (door != null) {
            _placeDoor = LatLngSafe(door.latitude, door.longitude);
            at = _placeDoor!;
            // The map glides to the door with the pin still in the air.
            try {
              await map.easeTo(
                mapbox.CameraOptions(
                  center: mapbox.Point(
                      coordinates: mapbox.Position(at.lng, at.lat)),
                  padding: _cameraPadding(),
                ),
                mapbox.MapAnimationOptions(duration: 400),
              );
              await Future<void>.delayed(const Duration(milliseconds: 420));
            } catch (_) {}
            if (!mounted) return;
          }
        }
        ring = PlaceDoor.buildingAt(
            feats.footprints, LatLng(at.lat, at.lng),
            maxM: _snapMeters);
      }
    }
    _pin = PlaceDetails(address: _pin.address, lat: at.lat, lng: at.lng);
    await _land(
        kind: _placeDoor != null ? _PinKind.entrance : _PinKind.plain,
        ring: ring);
    if (!mounted) return;
    _bootSettled = true;
    unawaited(_refreshSuggestions());
  }

  /// The pin falls and sticks into the map; on impact the pill and the
  /// gold building come in.
  Future<void> _land({required _PinKind kind, List<LatLng>? ring}) =>
      _motion.down(
        reduceMotion: _reduceMotion,
        onImpact: () {
          if (!mounted) return;
          HapticService.selectionClick();
          setState(() => _pinKind = kind);
          unawaited(_showBuilding(ring));
        },
      );

  /// Where the released pin stands (owner 2026-12-10, simple for both):
  /// 1. on a roof → the door of that building (a car never stops on a
  ///    roof; the picked business keeps its front door);
  /// 2. within [_snapMeters] of the picked business's door → that door;
  /// 3. within [_snapMeters] of a street point → that point, «Recomendado»;
  /// 4. anywhere else → right there, the plain pin (never «Recomendado»).
  Future<void> _onIdle() async {
    if (!_opened) {
      unawaited(_resolveOpening());
      return;
    }
    if (!_bootSettled) return;
    if (!_userMovedMap) return;
    _userMovedMap = false;
    final map = _map;
    if (map == null) return;

    LatLngSafe? center;
    try {
      final cam = await map.getCameraState();
      center = LatLngSafe(cam.center.coordinates.lat.toDouble(),
          cam.center.coordinates.lng.toDouble());
    } catch (_) {}
    if (center == null || !mounted) return;

    final feats = await _mapFeaturesAround(center);
    if (!mounted) return;
    final footprints = feats?.footprints ?? const <List<LatLng>>[];
    final roads = feats?.roads ?? const <NamedRoad>[];
    final c = LatLng(center.lat, center.lng);

    var target = center;
    var kind = _PinKind.plain;
    final placeDoor = _placeDoor;
    final roof = PlaceDoor.buildingAt(footprints, c);
    if (roof != null) {
      final door = _isPlaceRing(roof) && placeDoor != null
          ? LatLng(placeDoor.lat, placeDoor.lng)
          : PlaceDoor.doorOf(ring: roof, near: c, roads: roads);
      if (door != null) {
        target = LatLngSafe(door.latitude, door.longitude);
        kind = _PinKind.entrance;
      }
    } else if (placeDoor != null && _meters(center, placeDoor) <= _snapMeters) {
      target = placeDoor;
      kind = _PinKind.entrance;
    } else {
      final nearest = _nearestSuggestion(center);
      if (nearest != null && _meters(center, nearest) <= _snapMeters) {
        target = nearest;
        kind = _PinKind.recommended;
      }
    }
    if (_meters(center, target) > 0.5) {
      try {
        await map.easeTo(
          mapbox.CameraOptions(
            center: mapbox.Point(
                coordinates: mapbox.Position(target.lng, target.lat)),
            padding: _cameraPadding(),
          ),
          mapbox.MapAnimationOptions(duration: 300),
        );
      } catch (_) {}
      if (!mounted) return;
    }
    final t = LatLng(target.lat, target.lng);
    final ring = feats == null
        ? null
        : PlaceDoor.buildingAt(footprints, t, maxM: _snapMeters);
    _pin = PlaceDetails(address: _pin.address, lat: target.lat, lng: target.lng);
    _pinName = nameAtPin(
      place: _place,
      placeDoor:
          placeDoor == null ? null : LatLng(placeDoor.lat, placeDoor.lng),
      target: LatLng(target.lat, target.lng),
      ring: ring,
      feats: feats,
      snapM: _snapMeters,
    );
    unawaited(_land(kind: kind, ring: ring));
    unawaited(_refreshSuggestions());
    _reverseGeocodeDebounced(target.lat, target.lng);
  }

  /// [ring] is the picked business's building.
  bool _isPlaceRing(List<LatLng> ring) {
    final place = _place;
    return place != null &&
        DestBuilding.contains(ring, LatLng(place.placeLat, place.placeLng));
  }

  /// The building [ring] in gold, or none. Old shapes go first (rule 17:
  /// a failed update can leave one behind).
  Future<void> _showBuilding(List<LatLng>? ring) async {
    final fill = _bldgFillMgr;
    final line = _bldgLineMgr;
    if (fill == null || line == null) return;
    if (identical(ring, _shownRing)) return;
    _shownRing = ring;
    try {
      await fill.deleteAll();
      await line.deleteAll();
    } catch (_) {}
    if (ring == null || !mounted || !identical(ring, _shownRing)) return;
    final pos = [
      for (final p in ring) mapbox.Position(p.longitude, p.latitude),
    ];
    try {
      await fill.create(mapbox.PolygonAnnotationOptions(
        geometry: mapbox.Polygon(coordinates: [pos]),
        fillColor: _gold.toARGB32(),
        fillOpacity: 0.24,
      ));
      await line.create(mapbox.PolylineAnnotationOptions(
        geometry: mapbox.LineString(coordinates: pos),
        lineColor: _gold.toARGB32(),
        lineWidth: 2.0,
        lineJoin: mapbox.LineJoin.ROUND,
      ));
    } catch (_) {}
  }

  /// Buildings, drivable roads and place names the map drew around [at].
  Future<MapFeatures?> _mapFeaturesAround(LatLngSafe at) async {
    final map = _map;
    if (map == null) return null;
    return MapFeatures.around(map, LatLng(at.lat, at.lng), layers: _layers);
  }

  void _reverseGeocodeDebounced(double lat, double lng) {
    _geocodeDebounce?.cancel();
    _geocodeDebounce = Timer(const Duration(milliseconds: 400), () async {
      if (_geocoding) return;
      _geocoding = true;
      try {
        final address = await _places
            .reverseGeocode(lat: lat, lng: lng)
            .timeout(const Duration(seconds: 5));
        if (!mounted) return;
        if (address != null && address.isNotEmpty) {
          // The business at the pin keeps its name in front (owner
          // 2026-12-10) — the driver reads "Crunch Fitness, …".
          final named = placeLabel(_pinName, address);
          setState(() {
            _pin = PlaceDetails(address: named, lat: _pin.lat, lng: _pin.lng);
          });
        }
      } catch (_) {
      } finally {
        _geocoding = false;
      }
    });
  }

  // ─────────────────────────────────────────────
  //  Suggested street points (queryRenderedFeatures over road layers)
  // ─────────────────────────────────────────────

  Future<void> _refreshSuggestions() async {
    final map = _map;
    final mgr = _suggestMgr;
    if (map == null || mgr == null || !mounted) return;
    try {
      final size = MediaQuery.of(context).size;
      final cx = size.width / 2;
      // The query box rings the PIN TIP, not raw screen centre — the bottom
      // camera padding lifts the focal point to 0.33 H (above the sheet).
      final cy = size.height * 0.33;
      const r = 130.0; // px around the pin tip
      final features = await map.queryRenderedFeatures(
        mapbox.RenderedQueryGeometry.fromScreenBox(
          mapbox.ScreenBox(
              min: mapbox.ScreenCoordinate(x: cx - r, y: cy - r),
              max: mapbox.ScreenCoordinate(x: cx + r, y: cy + r)),
        ),
        mapbox.RenderedQueryOptions(layerIds: null, filter: null),
      );
      final pts = <LatLngSafe>[];
      for (final f in features) {
        final feat = f?.queriedFeature.feature;
        if (feat == null) continue;
        final props = feat['properties'];
        if (props is! Map) continue;
        final cls = props['class']?.toString() ?? '';
        // Car-usable road classes only — paths/pedestrian/water never
        // suggest a pickup point.
        if (!const {
          'primary',
          'secondary',
          'tertiary',
          'street',
          'street_limited',
          'service',
        }.contains(cls)) {
          continue;
        }
        final geom = feat['geometry'];
        if (geom is! Map) continue;
        final coords = geom['coordinates'];
        if (coords is! List) continue;
        // Nearest vertex of the linestring to the screen centre.
        for (final c in coords) {
          if (c is List && c.length >= 2 && c[0] is num && c[1] is num) {
            pts.add(LatLngSafe(
                (c[1] as num).toDouble(), (c[0] as num).toDouble()));
          }
        }
      }
      // Keep the closest handful, deduped to ~30 m apart.
      final cam = await map.getCameraState();
      final center = LatLngSafe(cam.center.coordinates.lat.toDouble(),
          cam.center.coordinates.lng.toDouble());
      pts.sort((a, b) =>
          _meters(center, a).compareTo(_meters(center, b)));
      final picked = <LatLngSafe>[];
      for (final p in pts) {
        if (picked.length >= 6) break;
        if (picked.any((q) => _meters(p, q) < 30)) continue;
        // Never draw a circle under the anchored pin — the Recommended
        // pill already marks the spot and the navy fill read as a black
        // hole under the pin during the snap morph.
        if (_pinKind != _PinKind.plain &&
            _meters(p, LatLngSafe(_pin.lat, _pin.lng)) <= 30) {
          continue;
        }
        picked.add(p);
      }
      if (!mounted) return;
      _suggested = picked;
      await mgr.deleteAll();
      for (final p in picked) {
        try {
          await mgr.create(mapbox.CircleAnnotationOptions(
            geometry:
                mapbox.Point(coordinates: mapbox.Position(p.lng, p.lat)),
            circleRadius: 5.0,
            circleColor: _gold.toARGB32(),
            circleStrokeColor: _navy.toARGB32(),
            circleStrokeWidth: 1.5,
          ));
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('[SetPickup] suggestion query failed: $e');
    }
  }

  LatLngSafe? _nearestSuggestion(LatLngSafe center) {
    LatLngSafe? best;
    var bestD = double.infinity;
    for (final p in _suggested) {
      final d = _meters(center, p);
      if (d < bestD) {
        bestD = d;
        best = p;
      }
    }
    return best;
  }

  double _meters(LatLngSafe a, LatLngSafe b) {
    const r = 6371000.0;
    final dLat = (b.lat - a.lat) * math.pi / 180;
    final dLng = (b.lng - a.lng) * math.pi / 180;
    final s = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(a.lat * math.pi / 180) *
            math.cos(b.lat * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return r * 2 * math.atan2(math.sqrt(s), math.sqrt(1 - s));
  }

  // ─────────────────────────────────────────────
  //  Note sheet
  // ─────────────────────────────────────────────

  Future<void> _openNoteSheet() async {
    final note = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PickupNoteSheet(initial: _note),
    );
    if (note != null && mounted) {
      setState(() => _note = note.trim());
    }
  }

  // ─────────────────────────────────────────────
  //  Pay
  // ─────────────────────────────────────────────

  Future<void> _onPay() async {
    if (_paying) return;
    setState(() => _paying = true);
    try {
      HapticService.mediumImpact();
      final booked = await widget.onConfirm(_pin, _note);
      if (!mounted) return;
      // Payment/booking failed or was cancelled — stay on this page so the
      // rider can retry; popping would dump them into a dead screen.
      if (!booked) return;
      // The scheduled pipeline already replaced the WHOLE stack with the
      // booking-confirmation screen (pushAndRemoveUntil) — popping here
      // would pop THAT screen and leave the navigator empty (black screen
      // of death). Only pop if this page is still the current route.
      if (ModalRoute.of(context)?.isCurrent ?? false) {
        Navigator.of(context).pop(true);
      }
    } finally {
      if (mounted) setState(() => _paying = false);
    }
  }

  // ─────────────────────────────────────────────
  //  Build
  // ─────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final media = MediaQuery.of(context);
    return Scaffold(
      backgroundColor: neuBase,
      resizeToAvoidBottomInset: false,
      body: Stack(
        children: [
          // ── Map (moves UNDER the fixed pin — that is the whole trick) ──
          Positioned.fill(
            child: _mapMounted && !kIsWeb
                ? RepaintBoundary(
                    child: mapbox.MapWidget(
                      textureView: true,
                      styleUri: MapboxConfig.styleDark,
                      cameraOptions: mapbox.CameraOptions(
                        center: mapbox.Point(
                            coordinates: mapbox.Position(
                                widget.pickup.lng, widget.pickup.lat)),
                        zoom: 16.5,
                        // The client's selected pickup opens EXACTLY under
                        // the pin's tip — the bottom padding lifts the
                        // camera focal point off raw screen centre to the
                        // pin's anchor above the sheet.
                        padding: mapbox.MbxEdgeInsets(
                            top: 0,
                            left: 0,
                            bottom: media.size.height * 0.34,
                            right: 0),
                      ),
                      onMapCreated: _onMapCreated,
                      onStyleLoadedListener: (_) async {
                        final m = _map;
                        if (m != null) await MapTheme.applyNavyGold(m);
                      },
                      onScrollListener: (_) => _onScroll(),
                      onZoomListener: (_) => _onScroll(),
                      onMapIdleListener: (_) => _onIdle(),
                    ),
                  )
                : const NeuDotsBackdrop(),
          ),

          // ── The pin, stuck into the map at the camera's focal point ──
          // The bottom camera padding (0.34 H) puts the focal point at
          // 0.33 H; the pin's tip sits exactly there at rest — never lifted
          // at open (the old drop curve left it 18 px, ~14 m, high until the
          // first drag).
          Positioned(
            left: media.size.width / 2 - AnchoredPin.width / 2,
            top: media.size.height * 0.33 - AnchoredPin.tip.dy,
            child: IgnorePointer(
              child: AnimatedBuilder(
                animation: _motion.listenable,
                builder: (ctx, _) => AnchoredPin(
                  lift: _motion.liftPx,
                  anchor: _motion.anchorValue,
                  squash: _motion.squashValue,
                  ripple: _motion.ripple.value,
                  gold: _gold,
                  navy: _navy,
                  head: anchoredPinSwitcher(switch (_pinKind) {
                    _PinKind.entrance => AnchoredPinPill(
                        key: const ValueKey('entrance'),
                        text: s.entrancePin,
                        icon: Icons.door_front_door_rounded,
                        gold: _gold),
                    _PinKind.recommended => AnchoredPinPill(
                        key: const ValueKey('recommended'),
                        text: s.recommendedPin,
                        icon: Icons.check_circle_rounded,
                        gold: _gold),
                    _PinKind.plain => const AnchoredPinHead(
                        key: ValueKey('pin'),
                        icon: Icons.person_rounded,
                        gold: _gold,
                        navy: _navy),
                  }),
                ),
              ),
            ),
          ),

          // ── Close (X, top-left) ──
          Positioned(
            top: media.padding.top + 10,
            left: 14,
            child: GestureDetector(
              onTap: _paying ? null : () => Navigator.of(context).pop(false),
              child: Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: _navy.withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                      color: Colors.white.withValues(alpha: 0.10)),
                ),
                child: const Icon(Icons.close_rounded,
                    color: Colors.white, size: 20),
              ),
            ),
          ),

          // ── Bottom sheet card ──
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: _buildSheet(s, media),
          ),
        ],
      ),
    );
  }

  Widget _buildSheet(S s, MediaQueryData media) {
    return Container(
      decoration: BoxDecoration(
        color: neuBase,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border:
            Border.all(color: Colors.white.withValues(alpha: 0.06), width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.5),
            blurRadius: 24,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      padding: EdgeInsets.fromLTRB(20, 18, 20, media.padding.bottom + 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            s.setPickupTitle,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 19,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            s.setPickupSub,
            style: const TextStyle(color: Colors.white54, fontSize: 13),
          ),
          if (widget.scheduledAt != null) ...[
            const SizedBox(height: 10),
            Row(
              key: const ValueKey('pickup-reservation-when'),
              children: [
                const Icon(Icons.calendar_month_rounded,
                    color: _gold, size: 16),
                const SizedBox(width: 8),
                Text(
                  s.reservationAt(
                      s.schedShortWhen(widget.scheduledAt!, DateTime.now())),
                  style: const TextStyle(
                    color: _gold,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          // Pickup field — live-updates as the map moves.
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            decoration: neuBox(radius: 14, pressed: true),
            child: Row(
              children: [
                const Icon(Icons.place_rounded, color: _gold, size: 18),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.pickupLocationField,
                        style: const TextStyle(
                          color: Colors.white38,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        _pin.address,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          // Note: chip-with-X once saved, add row before that.
          if (_note.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Container(
                padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
                decoration: neuBox(radius: 12),
                child: Row(
                  children: [
                    const Icon(Icons.sticky_note_2_rounded,
                        color: _gold, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _note,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 13),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => setState(() => _note = ''),
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(Icons.close_rounded,
                            color: Colors.white.withValues(alpha: 0.5),
                            size: 16),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            GestureDetector(
              onTap: _openNoteSheet,
              behavior: HitTestBehavior.opaque,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    const Icon(Icons.add_rounded, color: _gold, size: 18),
                    const SizedBox(width: 8),
                    Text(
                      s.addNoteForDriver,
                      style: const TextStyle(
                        color: _gold,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 54,
            child: ElevatedButton(
              onPressed: _paying ? null : _onPay,
              style: ElevatedButton.styleFrom(
                // Apple Pay rides on a WHITE button, Apple-style (user spec
                // 2026-08-25); every other method keeps the Cruise gold — and
                // so does a reservation, which pays nothing here.
                backgroundColor: _applePayLook ? Colors.white : _gold,
                foregroundColor: Colors.black,
                disabledBackgroundColor:
                    (_applePayLook ? Colors.white : _gold)
                        .withValues(alpha: 0.5),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                elevation: 0,
              ),
              child: _paying
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.5, color: Colors.black87),
                    )
                  : Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (_applePayLook) ...[
                          const Icon(Icons.apple_rounded,
                              size: 20, color: Colors.black),
                          const SizedBox(width: 6),
                        ],
                        Text(
                          widget.scheduledAt != null
                              ? s.bookScheduledRidePrice(widget.priceText)
                              : s.payWith(widget.paymentLabel),
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w800),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Small value type so the page never confuses lat/lng argument order.
class LatLngSafe {
  final double lat;
  final double lng;
  const LatLngSafe(this.lat, this.lng);
}

/// The note bottom sheet: X, prompt, 60-char field with counter, quick
/// chips that pre-fill phrases, gold "Add note for driver" button. Pops the
/// trimmed text (empty = no note), or null on X. Also the reservation
/// page's "Agregar nota para el conductor" (owner 2026-12-11).
class PickupNoteSheet extends StatefulWidget {
  const PickupNoteSheet({super.key, required this.initial});

  final String initial;

  @override
  State<PickupNoteSheet> createState() => _PickupNoteSheetState();
}

class _PickupNoteSheetState extends State<PickupNoteSheet> {
  static const _gold = Color(0xFFE8C547);
  static const _maxLen = 60;

  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _appendChip(String text) {
    final cur = _ctrl.text;
    final base = cur.isEmpty ? '' : (cur.endsWith(' ') ? cur : '$cur ');
    final next = '$base$text ';
    _ctrl.text = next.length > _maxLen ? next.substring(0, _maxLen) : next;
    _ctrl.selection =
        TextSelection.collapsed(offset: _ctrl.text.length);
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final chips = [
      s.noteChipGateCode,
      s.noteChipWearing,
      s.noteChipCorner,
      s.noteChipInFront,
      s.noteChipDoorNumber,
      s.noteChipPickingUp,
    ];
    return Padding(
      padding:
          EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        decoration: const BoxDecoration(
          color: neuBase,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                GestureDetector(
                  onTap: () => Navigator.maybeOf(context)?.pop(),
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.close_rounded,
                        color: Colors.white70, size: 18),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              s.noteSheetTitle,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 19,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 14),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
              decoration: neuBox(radius: 14, pressed: true),
              child: TextField(
                controller: _ctrl,
                maxLength: _maxLen,
                maxLines: 2,
                minLines: 1,
                autofocus: true,
                style: const TextStyle(color: Colors.white, fontSize: 15),
                cursorColor: _gold,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  border: InputBorder.none,
                  hintText: s.pickupNoteField,
                  hintStyle: const TextStyle(color: Colors.white38),
                  counterStyle: TextStyle(
                    color: _ctrl.text.length >= _maxLen
                        ? const Color(0xFFEF4444)
                        : Colors.white38,
                    fontSize: 11,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in chips)
                  GestureDetector(
                    onTap: () => _appendChip(c),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 7),
                      decoration: neuBox(radius: 16),
                      child: Text(
                        c,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: _ctrl.text.trim().isEmpty
                    ? null
                    : () =>
                        Navigator.maybeOf(context)?.pop(_ctrl.text.trim()),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _gold,
                  foregroundColor: Colors.black,
                  disabledBackgroundColor:
                      _gold.withValues(alpha: 0.35),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  elevation: 0,
                ),
                child: Text(
                  s.addNoteForDriverButton,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// What the pin says at rest.
enum _PinKind { plain, entrance, recommended }
