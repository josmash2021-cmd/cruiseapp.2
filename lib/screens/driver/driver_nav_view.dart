import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import '../../config/api_keys.dart';
import '../../config/map_theme.dart';
import '../../config/mapbox_config.dart';
import '../../l10n/app_localizations.dart';
import '../../map/camera_action_gate.dart';
import '../../map/dashed_route_line.dart';
import '../../map/dest_building.dart';
import '../../map/dest_building_3d.dart';
import '../../map/driver_road_lock.dart';
import '../../map/gradient_route_line.dart';
import '../../l10n/nav_strings.dart';
import '../../map/nav_camera_pose.dart';
import '../../map/nav_dest_markers.dart';
import '../../map/nav_evitar.dart';
import '../../map/nav_incident_badge.dart';
import '../../map/nav_incidents.dart';
import '../../map/nav_night_style.dart';
import '../../map/nav_off_route.dart';
import '../../map/nav_sign_badges.dart';
import '../../map/nav_hazard_layer.dart';
import '../../map/nav_turn_chevrons.dart';
import '../../map/nav_traffic.dart';
import '../../map/nav_traffic_line.dart';
import '../../map/rider_walk.dart';
import '../../map/route_fillet.dart';
import '../../map/route_follower.dart';
import '../../map/speed_limits.dart';
import 'nav_lane_guidance.dart';
import 'rider_walk_card.dart';
import 'nav_speed_card.dart';
import '../../map/map_surface_coordinator.dart';
import '../../map/web_map_view.dart';
import '../../models/lat_lng.dart';
import '../../services/chat_service.dart';
import '../../services/directions_service.dart';
import '../../services/nav_route_reporter.dart';
import '../../services/driver_trip_island.dart';
import '../../utils/app_platform.dart';
import '../../services/haptic_service.dart';
import '../../services/resilient_position_stream.dart';
import '../../services/socket_service.dart';
import '../../utils/driver_location_settings.dart';
import '../../utils/gps_fix_policy.dart';
import '../../utils/mapbox_safe.dart';
import '../../utils/route_splice.dart';
import '../../utils/smooth_motion.dart';
import '../../widgets/glass_style.dart';
import '../../map/flat_map_projection.dart';
import '../../widgets/smooth_reveal.dart';
import '../../widgets/gold_location_dot.dart';
import '../../widgets/map/circular_pin_renderer.dart';
import '../../widgets/neu_style.dart';
import '../../utils/fix_kinematics.dart';
import 'nav_incident_faces.dart';
import 'nav_trip_panel.dart';
import 'zone_nav_panel.dart';

/// Who owns the navigation camera.
///
///  * [following]  — the per-frame chase writes the camera (the car stays
///    pinned at ~60% of the screen height).
///  * [freeLook]   — the driver dragged / pinched / rotated the map; the
///    chase never writes, and the Recenter control is up.
///  * [recentering] — a smooth flyTo is returning the camera to the chase
///    target; it flips to [following] when the flight completes, or to
///    [freeLook] if the driver grabs the map mid-flight.
enum _CamState { following, freeLook, recentering }

/// What the navigation layer is doing, derived — never set directly.
///
/// Precedence: internal arrival > GPS health > route-error > in-flight
/// reroute > still-initialising > approaching (>200 m gate) > plain leg.
/// The pickup and dropoff legs each carry their own arriving/arrived pair,
/// so a pickup arrival can never paint while the dropoff leg is active.
enum _NavPhase {
  initializing,
  toPickup,
  approachingPickup,
  arrivedPickup,
  toDropoff,
  approachingDropoff,
  arrivedDropoff,
  rerouting,
  gpsUnavailable,
  routeError,
}

/// Why a route request is on the wire. Initial/retry may show the error
/// card; a background fill only swaps geometry when it truly differs; a
/// reroute keeps the old line until the new one replaces it atomically.
enum _RouteFetchKind { initial, backgroundFill, reroute, retry }

/// Full-screen in-app turn-by-turn navigation, Google Maps-style in navy/gold:
/// maneuver bar on top, live mph box, a draggable rider sheet at the bottom,
/// and the driver's gold arrow chased by a 17.5/35° camera.
///
/// It mounts the app's ONE native Mapbox surface, claimed from
/// [MapSurfaceCoordinator] under an owner id unique per instance — the
/// accept screen's mini map has already let go before this widget exists.
///
/// Stage controls (Arrived → wait bar → slide to pick up → slide to finish)
/// are driven by [stage], computed by the parent from its own trip state, and
/// every action calls back into the parent's existing handlers — this view
/// never talks to the backend itself.
///
/// Production systems layered over the archived view:
///  * **Prefetched route** — the accept screen hands over the geometry its
///    mini map already drew ([prefetchedRoutePoints]); when it still serves
///    this leg's destination the line is on the map the instant the surface
///    is ready, and the network is only asked for what is missing.
///  * **Off-route rerouting** — >40 m from the polyline for 4 straight
///    seconds arms one reroute (15 s cooldown, `_rerouteSeq` staleness
///    token, one request in flight ever); the old line stays until the new
///    one replaces it in the same annotation update.
///  * **Camera state machine** ([_CamState]) and **navigation state
///    machine** ([_NavPhase]) — the banner, pills and recovery cards are
///    pure functions of the derived phase.
///  * **Internal arrival** — approaching under 200 m, arrived after
///    consecutive close-and-accurate fixes. Arrival only changes this
///    view's UI; the parent's sliders stay the trip-flow authority.
///  * **Failure handling** — a dead network keeps the drawn route (offline
///    pill + 5/15/30 s backoff) or shows a retry card when nothing is
///    drawn; a dead GPS shows a recovery card instead of a blank page.
class DriverNavView extends StatefulWidget {
  const DriverNavView({
    super.key,
    required this.tripId,
    required this.riderName,
    required this.riderPhotoUrl,
    required this.riderId,
    required this.pickupLatLng,
    required this.dropoffLatLng,
    required this.pickupAddress,
    required this.dropoffAddress,
    required this.fare,
    required this.initialDriverPos,
    required this.toPickup,
    required this.stage,
    required this.passengerInstructions,
    required this.dropoffInstructions,
    this.stopLatLng,
    this.stopLabel = '',
    this.stopDone = false,
    this.onArrivedStop,
    this.onSlideFromStop,
    required this.waitStartedAt,
    this.freeWaitSecs = 300,
    this.pickupBadge,
    this.pickupCodeEntry,
    required this.onExit,
    required this.onArrived,
    required this.onSlidePickUp,
    required this.onSlideFinish,
    required this.onOpenChat,
    required this.onCall,
    required this.onSupport,
    this.prefetchedRoutePoints,
    this.prefetchedSteps = const [],
    this.onMapReady,
    this.riderRating,
    this.riderTrips,
    this.riderDays,
    this.riderVerified = false,
    this.receivingRides = true,
    this.lastTrip = false,
    this.supportUnread = 0,
    this.queuedCanceled = false,
    this.nextRide,
    this.onCancelTrip,
    this.onToggleReceiving,
    this.onToggleLastTrip,
    this.onWaybill,
    this.onNoShow,
    this.onSafety,
  }) : zoneName = null;

  /// Destination-only navigation (heat zones, owner 2026-11-05): drive to
  /// [destination] with the same route, turn box, chase camera, reroute and
  /// arrival latch as a trip — and nothing of a trip: no rider pin, no chat
  /// stream, no socket listeners, no pickup code, no wait, no sliders. The
  /// panel is [ZoneNavPanel] (the zone, its live ETA and miles, Terminar =
  /// [onExit]); the destination is the gold stop ring.
  const DriverNavView.zone({
    super.key,
    required LatLng destination,
    required String this.zoneName,
    required this.initialDriverPos,
    required this.onExit,
    this.onMapReady,
  })  : tripId = 0,
        riderName = '',
        riderPhotoUrl = '',
        riderId = null,
        pickupLatLng = destination,
        dropoffLatLng = destination,
        pickupAddress = '',
        dropoffAddress = zoneName,
        fare = 0,
        toPickup = false,
        stopLatLng = null,
        stopLabel = '',
        stopDone = false,
        onArrivedStop = null,
        onSlideFromStop = null,
        stage = '',
        passengerInstructions = '',
        dropoffInstructions = '',
        waitStartedAt = null,
        freeWaitSecs = 300,
        pickupBadge = null,
        pickupCodeEntry = null,
        onArrived = _noop,
        onSlidePickUp = _noop,
        onSlideFinish = _noop,
        onOpenChat = _noop,
        onCall = _noop,
        onSupport = _noop,
        prefetchedRoutePoints = null,
        prefetchedSteps = const [],
        riderRating = null,
        riderTrips = null,
        riderDays = null,
        riderVerified = false,
        receivingRides = true,
        lastTrip = false,
        supportUnread = 0,
        queuedCanceled = false,
        nextRide = null,
        onCancelTrip = null,
        onToggleReceiving = null,
        onToggleLastTrip = null,
        onWaybill = null,
        onNoShow = null,
        onSafety = null;

  static void _noop() {}

  /// The heat zone being driven to — set by [DriverNavView.zone] only; the
  /// trip constructor cannot set it, so every trip stays trip mode.
  final String? zoneName;

  final int tripId;
  final String riderName;
  final String riderPhotoUrl;
  final int? riderId;
  final LatLng pickupLatLng;
  final LatLng dropoffLatLng;
  final String pickupAddress;
  final String dropoffAddress;
  final double fare;
  final LatLng initialDriverPos;

  /// Pickup leg (going for the rider) vs dropoff leg (rider aboard). The leg
  /// flip also hides the rider figure — there is nobody left to walk to.
  final bool toPickup;

  /// The booking-time (or mid-trip) stop. On the dropoff leg the route runs
  /// through it as a waypoint (one continuous line, and Mapbox's steps carry
  /// the "arrive at the stop" maneuver) and it gets the flag pin.
  final LatLng? stopLatLng;
  final String stopLabel;

  /// The driver left the stop ("Desliza para ir al destino", owner design
  /// 2026-11-02). Until then the dropoff leg ENDS at the stop: route,
  /// approach, "Llegué" and the wait all happen there, as at the pickup.
  final bool stopDone;

  /// "Llegué" at the stop / "Desliza para ir al destino".
  final VoidCallback? onArrivedStop;
  final VoidCallback? onSlideFromStop;

  /// The parent screen's `_actionStageKey()`: arrived / waiting_rider /
  /// start_ride / finish / *_locked.
  final String stage;

  final String passengerInstructions;
  final String dropoffInstructions;

  /// Backend wait-start timestamp parsed from the notes line, when present —
  /// the wait divider drains from this so a reopened screen stays in sync.
  final DateTime? waitStartedAt;

  /// The free wait the bar drains over: 10 min on a VIP pickup, 5 on the
  /// rest and at a stop (owner 2026-12-14; lib/utils/free_wait.dart mirrors
  /// the server's `_free_wait_minutes`). The "Pasajero no llegó" slider
  /// unlocks when it runs out — before that the server answers 409.
  final int freeWaitSecs;

  /// A tag over the pickup pin — "Reservado" on a reservation (owner
  /// 2026-11-03, Lyft's "Scheduled"). Null on an on-demand ride.
  final String? pickupBadge;

  /// The pickup code row (the trip screen owns its field and submit),
  /// shown in the panel above the slider while waiting at the pickup.
  final Widget? pickupCodeEntry;

  final VoidCallback onExit;
  final VoidCallback onArrived;
  final VoidCallback onSlidePickUp;
  final VoidCallback onSlideFinish;
  final VoidCallback onOpenChat;
  final VoidCallback onCall;
  final VoidCallback onSupport;

  /// Geometry the parent's mini map already drew. When its last point lands
  /// within ~150 m of this leg's destination it is drawn at mount with no
  /// fetch; anything missing (steps → maneuvers/ETA) is filled by a
  /// background request that never wipes the already-drawn line.
  final List<LatLng>? prefetchedRoutePoints;

  /// Steps for [prefetchedRoutePoints], when the parent has them. With both
  /// present the view is complete without touching the network.
  final List<NavStep> prefetchedSteps;

  /// Fired when the native map has its first controller — the parent
  /// cross-fades its expansion snapshot out on this signal.
  final VoidCallback? onMapReady;

  // ── The redesigned panel (owner design 2026-11-02) ──
  final double? riderRating;
  final int? riderTrips;
  final int? riderDays;
  final bool riderVerified;

  /// "Recibiendo viajes" ⇄ "Te has desconectado" in the whole-trip card.
  final bool receivingRides;

  /// "Último viaje" in the trip options: Online ⇄ Offline.
  final bool lastTrip;

  /// Unread messages from support, on the support button.
  final int supportUnread;

  /// "Viaje en cola cancelado" is up (the parent holds it for 7 s).
  final bool queuedCanceled;

  /// The ride queued behind this one — "Próximo viaje" in the open panel.
  final NavNextRide? nextRide;

  final VoidCallback? onCancelTrip;
  final VoidCallback? onToggleReceiving;
  final VoidCallback? onToggleLastTrip;

  /// Opens the driver's Waybill from the trip panel (Florida only; null =
  /// no row). See NavTripPanel.onWaybill.
  final VoidCallback? onWaybill;

  /// The free wait is over and the rider never came (the red slider).
  final VoidCallback? onNoShow;

  /// "Seguridad y soporte" (911 first) — the shield on the map, since the
  /// trip page that carried it goes away (owner 2026-11-02).
  final VoidCallback? onSafety;

  @override
  State<DriverNavView> createState() => DriverNavViewState();
}

/// Public so the accept screen can hold a GlobalKey to it: the reverse morph
/// needs a one-shot snapshot of the nav map before the view unmounts.
class DriverNavViewState extends State<DriverNavView>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const _gold = Color(0xFFE8C547);
  static const _navyBar = Color(0xFF0A1128);

  // Unique per instance: this view can be re-mounted over a surface another
  // screen still holds, and a shared static id is what made the coordinator
  // skip the revoke (two native maps = iOS crash). Same pattern as
  // ride_request_screen's _mapSurfaceOwner.
  static int _nextMapSurfaceId = 0;
  late final String _mapSurfaceOwner = 'DriverTripNav-${++_nextMapSurfaceId}';
  bool _mapMounted = false;

  mapbox.MapboxMap? _map;
  mapbox.PolylineAnnotationManager? _polyMgr;
  mapbox.PointAnnotationManager? _pointMgr;
  // The driver arrow gets its OWN manager (user report 2026-09-17): the
  // arrow needs icon-rotation-alignment 'map' so it stays pointing up while
  // the chase camera rotates the map — but that layer property is set per
  // MANAGER, and sharing it laid the destination pin and the rider figure
  // down on their side every time the camera turned. _pointMgr keeps the
  // default viewport alignment, so pins stand upright at any bearing.
  mapbox.PointAnnotationManager? _carMgr;
  // Traffic lights and stop signs get their own layer too (owner 2026-11-02,
  // "se ve muy mal la ruta completa con todos esos semáforos… como se ve en
  // Lyft"): it shows only close in — hidden in the route overview and below
  // [_kSignsMinZoom] — like Lyft and Google, where the overview is clean.
  mapbox.PointAnnotationManager? _signMgr;
  static const double _kSignsMinZoom = 14.5;
  bool? _signsShown;

  /// The arrow's drawn position after route projection (user report
  /// 2026-10-02, same "se sale de las líneas" as the online map): each fix's
  /// TARGET is already projected onto the route line, but the engine's
  /// extrapolated lead runs past it between fixes and the arrow leaves the
  /// road. Refreshed at dot-tick rate and consumed by the annotation write
  /// and the chase camera, so every rendered thing rides the line.
  LatLng? _renderPos;
  final DriverRoadLock _roadLock = DriverRoadLock();
  double? _roadLockBearing;
  // The route: the card rail's gold→white line, a style layer (owner
  // 2026-11-04, "la línea de la página de navegación hazla igual").
  final GradientRouteLine _routeLine = GradientRouteLine(
    sourceId: 'nav-route-src',
    layerId: 'nav-route-line',
    // 8.0 → 6.5 (owner request 2026-11-02, "un poquito finita pero no
    // tanto") → 8.5 (owner 2026-12-14, "hazla más gruesa"); round caps and
    // joins: corners eased, never pointed.
    width: 8.5,
  );
  mapbox.PointAnnotation? _driverAnnot;
  mapbox.PointAnnotation? _destAnnot;
  // Bumped by every _drawDestPin: the "Reservado" redraw can start while
  // another draw is still rasterising, and both would create a pin.
  int _destPinSeq = 0;
  // The booking/mid-trip stop pin (flag pin like the dropoff) — only on
  // the dropoff leg; on the pickup leg it is nobody's business yet.
  mapbox.PointAnnotation? _stopAnnot;
  bool _annotWriteBusy = false;

  /// A native arrow may be on the map with no handle: a create or update
  /// that timed out can still land natively. While the overlay draws the
  /// arrow nothing else would clear it — the watchdog sweeps it (owner
  /// 2026-12-12, "no tenga un duplicado de flecha").
  bool _nativeArrowMaybeLeft = false;
  // Every annotation pigeon call is bounded by this (audit D1): a call the
  // dead PlatformView never answers must not hold the latch above forever.
  static const _annotIpcTimeout = Duration(milliseconds: 1500);
  // Audit D2: 2 s watchdog, twin of the online controller's
  // _startDotWatchdog — late/failed raster, a create that threw.
  Timer? _arrowWatchdog;
  // Audit D7: while following, the arrow is the Flutter vector overlay at
  // the camera focus; the native annotation lives only in freeLook /
  // overview / recentering. The overlay covers the handoff until the
  // native one exists (never a frame with no arrow).
  bool _arrowHandoffPending = false;
  Timer? _arrowHandoffTimer;
  // Last values actually sent to the native annotation — a parked car pays
  // zero channel writes (same discipline as the accept screen's mini car).
  double? _lastSentLat;
  double? _lastSentLng;
  double? _lastSentBearing;

  // ── Driver marker: the same GoldLocationDot + SmoothMotion as the online
  //    map. onTick (throttled) writes the annotation; onFrame chases. ──
  final GoldLocationDot _dot = GoldLocationDot(heading: true);
  final GpsFixPolicy _gpsFixPolicy = GpsFixPolicy();

  // ── Rider live location (pickup leg only) ──
  final SmoothMotion _riderMotion = SmoothMotion();

  /// The dashed gold arc from the arrow to the rider with the distance
  /// (owner 2026-12-12 proposal, built 2026-12-14). Pickup leg only.
  // The rider walking to the car (owner 2026-12-25, drawing
  // https://claude.ai/artifact/NzycarZmjaC8cBfVjxwZUK): footsteps from her
  // to the car, rings that beat, a short trail, and the card under the
  // turn box. Replaces the dashed arc and its distance pill.
  final RiderWalkLayer _riderWalk = RiderWalkLayer();
  final RiderWalkTracker _riderTrack = RiderWalkTracker();
  final Stopwatch _riderWalkClock = Stopwatch()..start();
  Timer? _riderWalkTimer;
  // What the card says; null = no card.
  String? _riderCardTitle;
  String _riderCardSub = '';
  // "Llegaste a la recogida · ya se le avisó" shows until this moment.
  DateTime? _arrivedNoticeUntil;
  Timer? _nextLegDrawTimer;
  Ticker? _riderTicker;
  Duration _riderLastTick = Duration.zero;
  // The gold pin IS the rider, live (owner 2026-11-04: "el pin es la
  // representación del rider donde está en tiempo real moviéndose") —
  // replaces the blue puck of 2026-09-17. With no live fix yet it stands at
  // the pickup address. Its own manager, over the stop ring.
  mapbox.PointAnnotationManager? _riderMgr;
  mapbox.PointAnnotation? _riderPinAnnot;
  Uint8List? _riderPinBytes;
  bool _riderPinBusy = false;
  bool _riderPinDirty = false;
  DateTime? _riderFixAt;
  Timer? _riderStaleTimer;
  Offset? _riderLabelPos;
  int _riderStaleSecs = 0;

  // ── Camera state machine ──
  _CamState _camState = _CamState.following;
  final CameraActionGate _cameraActionGate = CameraActionGate();
  bool _overview = false;
  int _mapPointers = 0;
  mapbox.CameraOptions? _pendingCamWrite;
  bool _camWriteBusy = false;
  // The route overview and the way back to the chase are ONE eased native
  // animation each (owner 2026-11-05: "se mueve como relentizado… que se vea
  // fluido y smooth", then chose option "B" of
  // https://claude.ai/artifact/WdhPHWnrG7n6B8PtP64fkt): zoom out, flatten and
  // turn north together, easing in and out, 1.3 s. It runs in the map's own
  // render loop through its viewport — the per-frame blend from Dart it
  // replaces stuttered whenever a write lagged, and a plain easeTo is
  // ease-out only on iOS. The chase stays out (camState recentering) until
  // the viewport reports the landing; [_camFlightTimer] lands it anyway if
  // that report never comes. Idle the rest of the time, so the chase's own
  // writes are the only camera.
  mapbox.ViewportState? _viewport;
  Timer? _camFlightTimer;
  static const _camFlightMs = 1300;
  static const _camFlight = mapbox.EasingViewportTransition(
    curve: Curves.easeInOutCubic,
    duration: Duration(milliseconds: _camFlightMs),
  );
  // The cover card's lift glides on this curve.
  static const Curve _camGlideCurve = Curves.easeInOutSine;

  // Dynamic chase zoom and tilt: one rule for the whole drive
  // ([NavCameraPose], owner 2026-12-25, drawing
  // https://claude.ai/artifact/SP67Zmu6Kvx4Q6XE6Ni9bT): 17.3 / 52° at city
  // pace, farther out on a long straight and on the highway (60° there),
  // closer when stopped, close and almost from above coming up to a turn
  // and at the drop-off. The zoom glides at ≤0.5 zoom/sec, never a step.
  // Replaces the three fixed zooms of 2026-12-14 (17.3 / 16.8 / 17.8).
  double _chaseZoom = NavCameraPose.cityZoom;
  static const _zoomLerpPerSec = 0.5;
  // The zoom glide's spring (rad/s) and its velocity (zoom/s).
  static const _kZoomOmega = 3.0;
  double _chaseZoomVel = 0;
  // Chase tilt at city pace: 52°. The live tilt follows [NavCameraPose].
  static const _chasePitch = NavCameraPose.cityPitch;
  // The driving tilt's spring (rad/s), its cap (°/s) and its state.
  static const _kPitchOmega = 2.6;
  static const _kPitchMaxDegPerSec = 28.0;
  double _drivePitch = _chasePitch;
  double _drivePitchVel = 0;
  bool _drivePitchMoving = false;
  DateTime? _drivePitchAt;
  // The stage's own glide (52 ↔ 0, top-down at the pickup or the stop).
  double _stagePitch = _chasePitch;

  // Top-down at the point (owner design 2026-11-02, drawings 7 and 10):
  // ~200 m from the pickup or the stop, and while waiting there, the camera
  // straightens to look straight down — smoothly, without turning; leaving,
  // it tilts back behind the car the same way. A time-based ease, so a
  // parked car (no dot frames) still glides: the settle ticker drives it.
  static const _pitchGlideMs = 1400;
  double _pitch = _chasePitch;
  double _pitchFrom = _chasePitch;
  double _pitchTo = _chasePitch;
  DateTime? _pitchSince;

  bool get _pitchGliding => _pitchSince != null || _drivePitchMoving;

  /// The live pitch, for the arrow overlay: it lies on the tilted street in
  /// perspective (design D in 3D), so it redraws as the pitch glides.
  final ValueNotifier<double> _arrowPitch = ValueNotifier<double>(_chasePitch);

  double get _pitchTarget {
    switch (_panelStage) {
      case NavPanelStage.approaching:
      case NavPanelStage.waitingPickup:
      case NavPanelStage.waitingStop:
        return 0.0;
      case NavPanelStage.driving:
      case NavPanelStage.arrivedDropoff:
        return _chasePitch;
    }
  }

  /// Starts a glide when the target changed; advances the live pitch.
  void _stepPitch() {
    final target = _pitchTarget;
    if (target != _pitchTo) {
      _pitchFrom = _stagePitch;
      _pitchTo = target;
      _pitchSince = DateTime.now();
    }
    final since = _pitchSince;
    if (since != null) {
      final t =
          (DateTime.now().difference(since).inMilliseconds / _pitchGlideMs)
              .clamp(0.0, 1.0);
      _stagePitch = _pitchFrom +
          (_pitchTo - _pitchFrom) * Curves.easeInOutCubic.transform(t);
      if (t >= 1.0) {
        _stagePitch = _pitchTo;
        _pitchSince = null;
      }
    }
    _stepDrivePitch();
    // The stage glide scales the driving tilt: at the pickup or the stop
    // it takes it all the way down to 0 as before; driving it is 1.
    _pitch = _drivePitch * (_stagePitch / _chasePitch);
    _arrowPitch.value = _pitch;
  }

  /// The driving tilt eases toward [NavCameraPose] on a critically damped
  /// spring: the target moves with the speed and the distance to the turn,
  /// so a timed ease would restart every frame and never arrive.
  void _stepDrivePitch() {
    final now = DateTime.now();
    final last = _drivePitchAt;
    _drivePitchAt = now;
    final dt = last == null
        ? 0.0
        : (now.difference(last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    final target = _poseTarget().pitch;
    final acc = _kPitchOmega * _kPitchOmega * (target - _drivePitch) -
        2 * _kPitchOmega * _drivePitchVel;
    _drivePitchVel = (_drivePitchVel + acc * dt)
        .clamp(-_kPitchMaxDegPerSec, _kPitchMaxDegPerSec)
        .toDouble();
    _drivePitch += _drivePitchVel * dt;
    if ((_drivePitch - target).abs() < 0.05 && _drivePitchVel.abs() < 0.1) {
      _drivePitch = target;
      _drivePitchVel = 0;
      _drivePitchMoving = false;
    } else {
      _drivePitchMoving = true;
    }
  }

  // Metres left to the drop-off for the camera, read at most twice a
  // second (it walks the route). Null on a leg that does not end the ride.
  double? _poseDestM;
  DateTime _poseDestAt = DateTime.fromMillisecondsSinceEpoch(0);

  double? _destMetersForPose() {
    if (widget.toPickup || _stopLeg || _zone) return null;
    final now = DateTime.now();
    if (now.difference(_poseDestAt).inMilliseconds > 500) {
      _poseDestAt = now;
      final lat = _dot.lat;
      final lng = _dot.lng;
      _poseDestM = (lat == null ||
              lng == null ||
              _routePts.length < 2 ||
              _routeLenM <= 0)
          ? null
          : _remainingRouteMeters(LatLng(lat, lng));
    }
    return _poseDestM;
  }

  /// Where the camera wants to be right now (zoom and tilt).
  NavCameraPose _poseTarget() {
    final nav = _navProgress;
    final lat = _dot.lat;
    final lng = _dot.lng;
    double? toManeuver;
    var isTurn = false;
    if (nav != null && nav.hasSteps && lat != null && lng != null) {
      final d = nav.distanceToCurrentMeters(LatLng(lat, lng));
      if (d > 0) {
        toManeuver = d;
        isTurn = NavCameraPose.isTurn(nav.current?.maneuverType ?? '');
      }
    }
    return NavCameraPose.of(
      speedMps: _speedMps,
      toManeuverM: toManeuver,
      maneuverIsTurn: isTurn,
      toDestM: _destMetersForPose(),
    );
  }

  /// A stage or phase change may move the pitch target: wake the settle
  /// ticker so the glide runs even with the car parked.
  void _syncPitch() {
    if (_pitchTarget == _pitchTo) return;
    _stepPitch();
    _ensureCamSettle();
  }

  // Owner request 2026-10-30: "la flecha un poco más grande" on the
  // navigation map — overlay and native annotation alike.
  static const double _kNavArrowScale = 1.2;

  /// How fast the drawn heading (and with it the map) may swing when its
  /// source changes — the follower's curve, the road lock parked, the car
  /// off the line: a glide, never a snap. Through a corner the curve itself
  /// turns slower than this, so it adds no lag there.
  static const double _kHeadingMaxDegPerSec = 120;

  /// The arrow's heading as drawn, and the camera's (owner 2026-12-14,
  /// drawing https://claude.ai/artifact/6dK7Fr3QhmqTdpcF6dg4Yg: "la flecha
  /// apunta según la curva por donde va, no según una línea que mira 2
  /// segundos adelante"). On the route, moving, it is the tangent of the
  /// follower's rounded path under the arrow ([RouteFollower.bearing]); the
  /// old chord to 2 s ahead pointed down the new street ~15 m before the
  /// corner while the arrow still moved along the old one — it slid
  /// sideways. Parked (under 2 m/s, back under 1.5), off the line, or
  /// before the follower has a fix: the dot's own heading (the road lock,
  /// the car's course) as before. Null until the first frame.
  double? _headingShown;
  DateTime? _headingAt;
  bool _followerSteers = false;

  double get _arrowBearing => _headingShown ?? _dot.bearing;

  /// Where the drawn heading is heading: the follower's curve while it
  /// steers, else the dot's own heading.
  double get _headingTarget =>
      _followerSteers && _follower.active ? _follower.bearing : _dot.bearing;

  /// The drawn heading has reached its source (nothing left to glide).
  bool get _headingSettled {
    final shown = _headingShown;
    return shown == null || _shortestArc(shown, _headingTarget).abs() < 0.1;
  }

  // The map turns WITH the arrow, frame for frame (owner 2026-11-02: "que
  // gire junto con la cámara… no modo resorte… no que gire y se devuelva").
  // The 2026-10-30 damped spring kept the map ~1 s behind the arrow, so at
  // every turn the arrow swung on screen and swung back as the map caught
  // up. A kink in the route no longer whips the map because the arrow's own
  // heading is continuous now (_navAimBearing) and glides at ≤ 120°/s.
  // Null bearing = snap on the next frame.
  double? _camBearing;
  double _camBearingVel = 0;
  final ValueNotifier<double> _arrowScreenBearing = ValueNotifier<double>(0);
  Ticker? _camSettleTicker;
  Duration _camSettleLast = Duration.zero;
  DateTime _lastChaseFrameAt = DateTime.fromMillisecondsSinceEpoch(0);

  static double _shortestArc(double from, double to) {
    var d = (to - from) % 360;
    if (d > 180) d -= 360;
    if (d < -180) d += 360;
    return d;
  }

  bool get _camBearingSettled {
    // A heading still gliding to its source needs frames even parked.
    if (!_headingSettled) return false;
    final cur = _camBearing;
    if (cur == null) return true;
    return _shortestArc(cur, _arrowBearing).abs() < 0.1 &&
        _camBearingVel.abs() < 0.5;
  }

  /// Bottom inset of the chase camera (owner 2026-11-02: an open panel
  /// "no puede tapar la ruta o la flecha, se acomoda"): when the panel's top
  /// would come within ~70 px of the arrow, the focus rises by exactly that
  /// much. It follows the panel's height, which glides frame by frame, so
  /// the map lifts in step with it; closed, it is 0.
  ///
  /// Capped (owner 2026-11-05: "cuando se abre y se cierra varias veces el
  /// mapa pierde la flecha"): the whole trip covers the screen, and the lift
  /// used to follow it all the way up — the focus, and the arrow drawn at
  /// it, went off the top of the screen, and the padding grew past the
  /// map's own height. The arrow now rises no higher than just under the
  /// turn box.
  double get _camBottomPad {
    final mq = MediaQuery.maybeOf(context);
    final cover = math.max(_panelH, _coverH);
    if (mq == null || cover <= 0) return 0;
    final h = mq.size.height;
    final topPad = mq.padding.top + 240;
    final focus = h / 2 + topPad / 2;
    final want = h - cover - 70;
    final cap = math.min(2 * (focus - (mq.padding.top + 190)), h - topPad - 40);
    return (2 * (focus - want)).clamp(0.0, math.max(0.0, cap)).toDouble();
  }

  /// The lift as last applied — what the arrow overlay listens to, so a
  /// moving panel rebuilds only the arrow, not the whole navigation.
  final ValueNotifier<double> _camLift = ValueNotifier<double>(0);

  /// The panel or the cover card changed height: a new lift goes to the
  /// arrow, and — parked, with no chase frame coming — to the camera too.
  ///
  /// Owner 2026-12-12 ("cuando desliza para ir a navegación sucede eso con
  /// la flecha"): the lift copied the panel's height frame for frame, and
  /// when the panel swaps its content (waiting at the pickup → driving) its
  /// height drops at once — the bottom padding went 312 → 159 in ONE frame
  /// and to 0 in ~0.1 s, and the arrow (and the whole map) jumped ~150 pt.
  /// The lift now follows its target smoothly ([_kLiftTau], ~95 % in
  /// 0.36 s, the first frame moves ~40 pt instead of ~150), and every
  /// camera write and the arrow overlay read that same smoothed value.
  void _onLiftChanged() {
    final lift = _camBottomPad;
    _liftTarget = lift;
    if ((lift - _camLift.value).abs() < 0.5) return;
    _liftLastTick = null;
    final t = _liftTicker ??= createTicker(_onLiftTick);
    if (!t.isActive) t.start();
  }

  double _liftTarget = 0;
  Duration? _liftLastTick;
  Ticker? _liftTicker;
  static const double _kLiftTau = 0.12;

  void _onLiftTick(Duration elapsed) {
    final last = _liftLastTick;
    _liftLastTick = elapsed;
    final dt = last == null ? 1 / 60 : (elapsed - last).inMicroseconds / 1e6;
    final cur = _camLift.value;
    final k = 1 - math.exp(-dt.clamp(0.0, 0.1) / _kLiftTau);
    var next = cur + (_liftTarget - cur) * k;
    if ((_liftTarget - next).abs() < 0.5) {
      next = _liftTarget;
      _liftTicker?.stop();
    }
    _camLift.value = next;
    // Parked (no chase frame coming): this glide writes the pose itself.
    if (DateTime.now().difference(_lastChaseFrameAt) >
        const Duration(milliseconds: 250)) {
      _snapToChasePose();
    }
  }

  // Something drawn over the map from outside the panel — the "Llegaste
  // temprano" card (owner 2026-11-04: "tampoco debe tapar la ubicación"):
  // the camera keeps the car and the pickup above it, as for the open
  // panel. Glides to each new height; parked, no chase frame would move it.
  double _coverH = 0;
  double _coverFrom = 0;
  double _coverTo = 0;
  Duration? _coverStart;
  Ticker? _coverTicker;
  static const _coverGlideMs = 450;

  /// [h] = how much of the bottom of the screen the card covers; 0 = gone.
  void setCoverHeight(double h) {
    if (!mounted || (h - _coverTo).abs() < 0.5) return;
    _coverFrom = _coverH;
    _coverTo = h;
    _coverStart = null;
    _coverTicker ??= createTicker(_onCoverTick);
    _coverTicker!
      ..stop()
      ..start();
  }

  void _onCoverTick(Duration elapsed) {
    _coverStart ??= elapsed;
    final t = ((elapsed - _coverStart!).inMilliseconds / _coverGlideMs)
        .clamp(0.0, 1.0);
    _coverH =
        _coverFrom + (_coverTo - _coverFrom) * _camGlideCurve.transform(t);
    _onLiftChanged();
    if (t >= 1.0) _coverTicker?.stop();
  }

  /// The camera carries the arrow's bearing exactly, frame for frame: on
  /// screen the arrow always points up and the map does the turning.
  double _followCamBearing(double bearing) {
    _snapCamBearing(bearing);
    return _camBearing!;
  }

  /// Camera pinned straight to the arrow (snaps, recenter blend end).
  void _snapCamBearing(double bearing) {
    _camBearing = bearing % 360;
    _camBearingVel = 0;
    _arrowScreenBearing.value = 0;
  }

  /// The follower's curve under the arrow, on the line with a fix — the
  /// heading every frame aims the dot at (_onDotTick), and so each fix too
  /// (owner 2026-12-15): the raw road lock a fix used to aim it at tugged
  /// the dot toward the raw segment once a second, a whole turn's worth at
  /// a vertex. Null off the line or before the first fix.
  double? get _followerAim =>
      !_offRouteDetached && _follower.active ? _follower.bearing : null;

  /// The follower is still carrying the arrow along the line: the chase
  /// needs a frame every vsync, whether or not the dot's glide moved.
  bool get _followerMoving => !_offRouteDetached && _follower.moving;

  void _ensureCamSettle() {
    if (_camBearingSettled && !_pitchGliding && !_followerMoving) return;
    final t = _camSettleTicker ??= createTicker(_onCamSettleTick);
    if (!t.isActive) {
      _camSettleLast = Duration.zero;
      t.start();
    }
  }

  void _onCamSettleTick(Duration elapsed) {
    final dt = _camSettleLast == Duration.zero
        ? 0.0
        : ((elapsed - _camSettleLast).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _camSettleLast = elapsed;
    if (!mounted ||
        _camState != _CamState.following ||
        _overview ||
        !_mapMounted ||
        (_camBearingSettled && !_pitchGliding && !_followerMoving)) {
      _camSettleTicker?.stop();
      return;
    }
    // The nav frame runs once per vsync, whichever ticker gets there first
    // ([_claimNavFrame]). The dot's ticker only calls it on frames its OWN
    // glide moved — at its aim, or holding a lead after a braking fix, it
    // skips frames — and the follower, the heading and the camera skipped
    // with it: the map froze a frame and lurched on (owner 2026-12-15, "la
    // cámara no gira fluido"; simulated through a corner, per-frame jumps
    // of 400–550 m/s² at each skip, 7–14 now). This ticker runs the frame
    // the dot did not.
    if (dt > 0) _onDotFrame();
  }

  /// The vsync whose nav frame already ran.
  Duration? _navFrameStamp;

  /// True once per vsync: the first of the dot's ticker and the settle
  /// ticker to ask runs the nav frame, the other skips it. Outside a frame
  /// (never expected) it always runs.
  bool _claimNavFrame() {
    final binding = SchedulerBinding.instance;
    if (binding.schedulerPhase != SchedulerPhase.transientCallbacks) {
      return true;
    }
    final stamp = binding.currentFrameTimeStamp;
    if (stamp == _navFrameStamp) return false;
    _navFrameStamp = stamp;
    return true;
  }

  // ── Route + maneuvers ──
  List<LatLng> _routePts = [];

  // ── Route erase (user spec 2026-09-19): the line is eaten behind the car
  // as the driver advances — monotonic forward only, so a jittery fix can
  // never regrow it. Trimmed off the dot's ANIMATED position (throttled to
  // ~2.5 writes/s) so the erase rides the glide with no steps and no delay.
  double _trimS = 0;
  DateTime _lastTrimAt = DateTime(2000);

  // ── The next leg and the departure (owner design 2026-11-02, drawing 10):
  // the stretch after this one (pickup → stop/destination, stop →
  // destination) shows in faded gold; when the leg flips its geometry seeds
  // the new route at once — the map is never left without a line — and the
  // new line draws itself out from the car over 1.4 s.
  List<LatLng> _nextLegPts = [];
  /// The whole answer [_nextLegPts] came from — its turns, minutes, speed
  /// limits and signs seed the new leg too, so the flip needs no fetch
  /// (owner 2026-12-12, "hay como un delay para que empiece la navegación
  /// hacia el dropoff").
  RouteResult? _nextLegRoute;
  mapbox.PolylineAnnotation? _nextLegAnnot;
  int _nextLegSeq = 0;
  bool _drawOnNext = false;
  Timer? _drawOnTimer;
  DateTime? _drawOnUntil;
  static const _drawOnMs = 1400;
  static const _nextLegAlpha = 0x73; // the accepted-trip overlay's faded gold

  // ── Traffic lights / stop signs (user spec 2026-09-19): parsed off the
  // Mapbox intersections, drawn as upright icons on the shared pins manager
  // (viewport-aligned — they never lie down with the chase), and eaten by
  // the same trim cursor as the line — a sign the driver passed disappears
  // with the stretch of road behind him.
  List<_NavSign> _furniture = [];
  Uint8List? _signalBytes;
  Uint8List? _stopBytes;
  double _routeLenM = 0;
  NavProgress? _navProgress;
  bool _routeFetching = false;
  String _streetLabel = '';
  String _thenLabel = '';
  // The step after the current one, for the banner's gold "Luego" tab:
  // its street (or instruction) and the maneuver that draws its icon.
  String _thenText = '';
  String _thenType = '';
  String _thenModifier = '';
  String _maneuverDistLabel = '';
  // The trip guide (owner design 2026-11-02): the maneuver box unfolds
  // into every turn left on the leg; its X folds it back.
  bool _guideOpen = false;
  // 0 = the turn box, 1 = the guide unfolded. Two steps, in order (owner
  // 2026-11-02: "primero se esconde la parte amarilla y luego sale lo
  // demás"): the gold tab tucks away, then the box grows down with the
  // list; folding plays the same steps backwards.
  late final AnimationController _guideCtrl = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 560));
  static const double _kGuideTuckEnd = 0.32;
  double get _guideTuck => kSmoothRevealCurve
      .transform((_guideCtrl.value / _kGuideTuckEnd).clamp(0.0, 1.0));
  double get _guideGrow => kSmoothRevealCurve.transform(
      ((_guideCtrl.value - _kGuideTuckEnd) / (1 - _kGuideTuckEnd))
          .clamp(0.0, 1.0));
  String _instructionLabel = '';
  String _maneuverType = 'depart';
  String _maneuverModifier = '';
  String _maneuverExit = ''; // structured maneuver.exit when Mapbox has it
  // The turn marker's chevrons (2026-12-25), their timer, the maneuver
  // they mark and its place along the route.
  final NavTurnChevrons _chev = NavTurnChevrons();
  Timer? _chevTimer;
  NavStep? _chevStep;
  double _chevS = 0;
  final Stopwatch _chevClock = Stopwatch()..start();
  // The lanes before the maneuver and the road sign's text (2026-12-25).
  List<NavLane> _maneuverLanes = const [];
  String _maneuverSign = '';
  double _speedMps = 0;
  // Where the fix stood when the arrow's heading was last set — the anchor
  // the stoplight heading-freeze measures genuine movement against.
  LatLng? _headingSetAt;
  int _lastMphShown = -1;
  // When the speed was last measured, and whether the box gave up on it.
  DateTime _speedAt = DateTime.fromMillisecondsSinceEpoch(0);
  bool _speedStale = false;
  int _remainSecs = 0;
  double _remainMeters = 0;

  // ── Navigation state machine ──
  _NavPhase _navPhase = _NavPhase.initializing;

  // Off-route: >25 m from the line held for 600 ms of fixes arms a reroute;
  // back within 20 m resets the clock. One request in flight, 4 s cooldown,
  // and a sequence token so a stale response can never replace a newer plan.
  DateTime? _offRouteSince;
  int _rerouteSeq = 0;
  DateTime? _lastRerouteAt;
  bool _rerouting = false;
  // Off-route rerouting (user spec 2026-09-27: "redireccionar de forma
  // instantanea y agradable"): 25 m off the polyline held for 600 ms of
  // fixes arms the fetch (reset the moment a fix lands back within 20 m),
  // 4 s between fetches — under the 30 m accuracy gate that keeps GPS noise
  // from arming it. The landing stays smooth (_flyToChasePose 600 ms).
  static const _offRouteM = 25.0;
  static const _offRouteResetM = 20.0;
  static const _offRouteHoldMs = 600;
  static const _rerouteCooldownSecs = 4;
  static const _prefetchDestMaxM = 150.0;

  // Off the line (owner 2026-12-11, "como debería redireccionar ya que al
  // parecer se tarda"): the arrow rode the NEAREST point of the route at
  // any distance, so a missed turn left it pinned at the corner — and
  // turning down the street the driver did NOT take, the camera with it —
  // for the 3-4 s until the new line landed. Now a fix that is clearly on
  // another street lets go of the line: ≥ 18 m off it, moving ≥ 3 m/s,
  // accuracy ≤ 20 m and its course ≥ 30° off the way the route runs there
  // (GPS noise beside a straight road keeps the road's own course, so it
  // never qualifies). The arrow and the camera then follow the real car,
  // and the reroute goes out AT ONCE (no 600 ms hold) with the car's
  // heading, so the new line leaves the way the car is going. The plain
  // 25 m / 600 ms rule below still reroutes (and lets go) when there is no
  // course to compare. Back on the line (≤ 10 m, same way) or a new line
  // under the car = riding the line again.
  // The thresholds live in NavOffRoute (lib/map/nav_off_route.dart).
  bool _offRouteDetached = false;

  // The posted limit where the car is (owner 2026-12-11, "que arriba de las
  // mph aparezca el speed limit si hay… como funciona en Lyft"): the sign
  // above the mph box, only where Mapbox knows it; the mph turns red more
  // than 2 mph over. Its own line, so a kept prefetched geometry still maps.
  SpeedLimits _limits = SpeedLimits.empty;
  int? _speedLimitMph;

  // ── Traffic on the line, railway crossings and road works (owner
  //    2026-12-15, "como Google/Lyft"): the congestion colours ride the
  //    gold line (same trim, same curve); the crossbuck and the cone are
  //    the signs' badge family on their own manager. From the route answer
  //    ([RouteResult.traffic]) and, for the badges, the map's own tiles. ──
  NavRouteTraffic _routeTraffic = NavRouteTraffic.empty;
  late final NavTrafficLine _traffic = NavTrafficLine(width: _routeLine.width);
  late final NavHazardLayer _hazards = NavHazardLayer(
    pixelRatio: () => mounted ? _signPixelRatio : 3.0,
    minZoom: _kSignsMinZoom,
  );

  // ── Incidents on the route and "Evitar" (owner 2026-12-14, drawings
  //    https://claude.ai/artifact/UGbzFQrRvTbcPANofmB7e7 — the panel turns
  //    into the accident card —, 6WHpcmTZgxWTJwFsyTaLet / Qe7fUpYhWSFffaWy7ttQtQ
  //    — the badge on the line — and the flow YMCx5PLTySpygTJKRV4LCJ: ask
  //    first, switch fast, give the old route back if he keeps to it).
  //    The incidents ride the same Mapbox answer as the route; the way
  //    around is asked once per incident, off the frame path; any failure
  //    is a debugPrint and the navigation goes on exactly as before. ──
  List<NavIncident> _incidents = const [];
  mapbox.PointAnnotationManager? _incidentMgr;
  final Map<NavIncidentKind, Uint8List> _incidentBytes = {};
  int _incidentDrawSeq = 0;
  String _incidentDrawnSig = '';
  DateTime _incidentDrawFailedAt = DateTime.fromMillisecondsSinceEpoch(0);
  int? _incidentLayerState;
  // Where the car is along the route, metres (the card's distance), and
  // when that was last taken.
  double _carS = 0;
  DateTime _carSAt = DateTime.fromMillisecondsSinceEpoch(0);
  // Bumped by every new plan: a way around asked for the plan before it
  // is thrown away when it lands.
  int _evitarPlan = 0;
  // The incident the panel's card shows, its distance and the way around.
  NavIncident? _cardIncident;
  double _cardDistM = 0;
  int? _cardAvoidMinutes;
  final NavEvitar<_RouteBundle> _evitar = NavEvitar<_RouteBundle>();
  AnimationController? _evitarDrain;
  // The question is up: the camera shows the whole way around, and the
  // incident's badge stays at any zoom.
  bool _evitarPreview = false;
  final DashedRouteLine _altLine = DashedRouteLine(
    sourceId: 'nav-alt-src',
    layerId: 'nav-alt-line',
    above: 'nav-route-line',
  );
  // "Ruta cambiada" / "Sigues por la ruta anterior" for a moment.
  ({bool changed, NavIncidentKind? kind, int minutes})? _routeNotice;
  Timer? _routeNoticeTimer;
  // The current route's crossings, kept to put the route back as it was.
  List<LatLng> _routeCrossings = const [];
  static const _evitarCamFlightMs = 400;
  static const _evitarCamFlight = mapbox.EasingViewportTransition(
    curve: Curves.easeInOutCubic,
    duration: Duration(milliseconds: _evitarCamFlightMs),
  );

  // The arrow ALONG the route (owner 2026-12-11, "quiero que sea smooth y
  // fluido no delay"): the dot's glide is straight lines between 1 Hz fixes
  // and its guess runs straight on — at a corner it overshot past the
  // vertex, its projection on the line sat pinned there and the camera
  // nearly stopped for ~1 s, then surged to catch up (measured on the real
  // view: 1.3 m/s with the car at 6, then 10). The rider's car already
  // rides the route in one dimension (RouteFollower, regla #63): metres
  // along the line, filtered with the phone's speed, corners rounded like a
  // car turns, never backwards. The same follower now draws the driver's
  // arrow on the route, ticked every frame before the camera writes; off
  // the line (or before its first fix) the dot's glide still draws it.
  // Corners rounded 12 m before to 12 m after (owner 2026-12-14), the
  // same curve the line draws ([FilletedRoute]); the rider keeps 8 m.
  final RouteFollower _follower =
      RouteFollower(sameClock: true, cornerReachM: FilletedRoute.navReachM);
  List<LatLng>? _followerRoute;
  LatLng? _prevFixLL;
  double? _courseDeg;

  // Internal arrival: approaching under 200 m; arrived after 2 consecutive
  // fixes under 30 m with accuracy better than 25 m (3 fixes on distance
  // alone when the fix carries no accuracy). UI state only — the parent's
  // sliders stay the trip-flow authority.
  int _arriveHits = 0;
  bool _navArrived = false;
  bool _navApproaching = false;
  static const _arriveRadiusM = 30.0;
  static const _arriveAccuracyM = 25.0;
  static const _approachRadiusM = 200.0;

  // GPS health: no valid fix for >6 s starts a cause check — the phase only
  // flips to gpsUnavailable when location is genuinely off for this app
  // (service disabled or permission revoked), never on a mere signal stall.
  DateTime? _lastGpsFixAt;
  bool _gpsDown = false;
  bool _gpsDiagnosing = false;
  Timer? _gpsWatchdog;
  // Tunnel mode (owner request 2026-10-29, "como Google"): with no fix for
  // 1.5 s while on the route and moving, the arrow keeps driving ALONG THE
  // ROUTE at the last speed — virtual fixes every 0.5 s, up to 30 s. The
  // first real fix takes over. Off-route or slower than 3 m/s: no guessing.
  Timer? _tunnelTimer;
  DateTime? _lastUsableFixAt;
  LatLng? _tunnelAnchor;
  DateTime? _tunnelAnchorAt;
  double _tunnelSpeed = 0;
  static const _gpsStaleSecs = 6;

  // Network health: a failed fetch with a line on the map keeps everything
  // and retries quietly (5/15/30 s, capped); with nothing drawn it is a
  // routeError card with a retry button.
  bool _routeError = false;
  bool _offlineKeepRoute = false;
  Timer? _offlineRetryTimer;
  int _offlineRetryAttempt = 0;
  static const _offlineBackoff = <Duration>[
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 30),
  ];

  // ── Stage controls ──
  // NONE (user spec 2026-09-17): the nav view is navigation-only — no
  // Arrived button, no slide to pick up / finish in here. When the driver
  // arrives, the sheet zone shows only End Route, which hands them back to
  // the trip page whose own buttons/sliders are the flow's authority.
  String _lastStageSynced = '';
  Timer? _waitTicker;
  DateTime? _waitStartLocal; // fallback clock when notes carry no timestamp
  double _waitRemainFrac = 1.0;
  late String _waitClock = _clockOf(widget.freeWaitSecs);
  int get _waitTotalSecs => widget.freeWaitSecs > 0 ? widget.freeWaitSecs : 300;

  static String _clockOf(int secs) =>
      '${secs ~/ 60}:${(secs % 60).toString().padLeft(2, '0')}';

  ResilientPositionStream? _gps;
  StreamSubscription? _riderLocSub;
  WebMapController? _webMap;

  // The redesigned bottom panel (owner design 2026-11-02): its height on
  // screen (the map controls and the overlay arrow ride on it), whether it
  // is open, and whether the car counts as driving — driving, opening it
  // gives only the trip options.
  double _panelH = 0;
  // The panel's height at rest: the mph and the map buttons stay above it
  // while the panel opens over them (the camera still follows [_panelH]).
  double _panelRestH = 0;
  // The turn box and whatever hangs from it ("Luego", an open guide, the
  // status pills): the route overview frames the line below its bottom.
  final GlobalKey _topBarKey = GlobalKey();
  // The building at the address, outlined in gold under the route (owner
  // 2026-11-04, Lyft). Looked up once per destination from the map's own
  // building layer; redrawn on a new surface.
  mapbox.PolygonAnnotationManager? _bldgFillMgr;
  mapbox.PolylineAnnotationManager? _bldgLineMgr;
  LatLng? _bldgFor;
  bool _bldgDone = false;
  // The same building raised in gold to its real height (owner 2026-12-14,
  // drawing AUiBuRD95GJaiTYXTEsQtg) — only the current target; it rises
  // once per destination ([_bldgRisenFor]). The flat outline above is the
  // fallback when the style refuses the extrusion.
  final DestBuilding3d _bldg3d = DestBuilding3d();
  LatLng? _bldgRisenFor;
  bool _bldgBusy = false;
  DateTime _bldgLastTry = DateTime.fromMillisecondsSinceEpoch(0);
  List<String>? _buildingLayerIds;
  // Where the DRAWN line ends: the first building the route runs into in
  // its last 200 m (owner 2026-11-04, "la línea no debe salirse de las
  // calles… ni estar encima de la estructura marcada ni otra estructura").
  // Measured once per geometry ([_tailCutFor]); the route itself, the
  // progress and the arrival keep the whole line.
  double? _tailCutS;
  List<LatLng>? _tailCutFor;
  bool _tailBusy = false;
  DateTime _tailLastTry = DateTime.fromMillisecondsSinceEpoch(0);
  static const double _kTailCutM = 200;
  double? get _drawEndS =>
      identical(_tailCutFor, _routePts) ? _tailCutS : null;
  bool _panelMoving = false;
  DateTime? _stillSince;
  late final Stream<int> _chatUnread = ChatService().unreadCountStream(
    rideId: widget.tripId.toString(),
    readerRole: 'driver',
  );

  /// Driving to a heat zone ([DriverNavView.zone]): no rider, no trip.
  bool get _zone => widget.zoneName != null;

  /// The rider is aboard and the stop is still ahead: this leg ends there.
  bool get _stopLeg =>
      !widget.toPickup && widget.stopLatLng != null && !widget.stopDone;

  LatLng get _dest => widget.toPickup
      ? widget.pickupLatLng
      : (_stopLeg ? widget.stopLatLng! : widget.dropoffLatLng);

  /// The waypoint the dropoff leg runs through — none once the stop is the
  /// destination itself, or already behind.
  LatLng? get _routeStop =>
      widget.toPickup || widget.stopDone || _stopLeg ? null : widget.stopLatLng;

  /// End Route appears once the driver has arrived — by the nav view's own
  /// arrival latch or by any post-arrival stage the parent reports. Never
  /// mid-drive (the old early "Desliza para terminar" at 58 m).
  bool get _endRouteVisible =>
      _phaseArrived ||
      widget.stage == 'arrived' ||
      widget.stage == 'waiting_rider' ||
      widget.stage == 'start_ride' ||
      widget.stage == 'stop_near' ||
      widget.stage == 'stop_waiting' ||
      widget.stage == 'finish';

  bool get _phaseArrived =>
      _navPhase == _NavPhase.arrivedPickup ||
      _navPhase == _NavPhase.arrivedDropoff;

  /// The live controller, exposed to the parent for the one-shot exit-morph
  /// snapshot (see _collapseNavMode on the accept screen).
  mapbox.MapboxMap? get mapForSnapshot => _map;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _acquireMapSurface();
    // Prefetched geometry goes into state BEFORE the first frame, so
    // _onMapCreated draws it the instant the surface is ready.
    _seedPrefetchedRoute();
    _reportNavRoute(etaSeconds: _stepsEtaSecs(widget.prefetchedSteps));
    _navPhase = _derivePhase();
    // The nav marker is the ONE thing the driver watches continuously on a
    // full-screen map (user spec 2026-09-27: "el movimiento de la flecha
    // muchisimo mas smooth") — annotation writes at ~60 fps here; every
    // other screen keeps the 33 ms default.
    _dot.minTickIntervalMs = 16;
    // Drives the marker and hands the per-frame callbacks: onTick writes the
    // annotation (throttled by GoldLocationDot), onFrame chases the camera.
    _dot.build(this, _onDotTick, onFrame: _onDotFrame);
    // The offer-preview shrink (0.8) is shared and animated on the ONLINE
    // screen's ticker, which is muted once the trip screen covers it — the
    // grow-back could stall mid-way and the nav arrow opened small. The
    // navigation always shows it full size.
    GoldLocationDot.animateOfferMarkerScale(this, 1.0, durationMs: 0);
    // A heat zone has no rider: no live pin, no socket listener.
    if (!_zone) {
      _riderTicker = createTicker(_onRiderTick)..start();
      _listenRiderLocation();
    }
    // Localizations and the first stage sync need a built context.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _startGps();
      _syncStageControls(widget.stage);
      _loadRoute();
    });
  }

  @override
  void didUpdateWidget(DriverNavView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The reservation's tag arrives with the trip read, after the first pin.
    if (oldWidget.pickupBadge != widget.pickupBadge) {
      unawaited(_drawDestPin());
    }
    if (oldWidget.stage != widget.stage) {
      _syncStageControls(widget.stage);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _syncPitch();
    });
    if (oldWidget.toPickup != widget.toPickup) {
      // Leg flip (pickup → dropoff): re-aim the route and drop the rider
      // dot — after the slide to pick up there is nobody left to show.
      _riderFixAt = null;
      if (_riderLabelPos != null) setState(() => _riderLabelPos = null);
      // Aboard: no walk, no card.
      _stopRiderWalkTimer();
      _riderTrack.clear();
      _arrivedNoticeUntil = null;
      _riderCardTitle = null;
      final wm = _map;
      if (wm != null && _riderWalk.isShown) unawaited(_riderWalk.hide(wm));
      _riderPinAnnot = null;
      final mgr = _riderMgr;
      // Every rider pin, not just the handle we hold (rule 17).
      if (mgr != null) mgr.deleteAll().catchError((Object _) {});
      _onDestinationChanged();
    } else if (!widget.toPickup &&
        oldWidget.dropoffLatLng != widget.dropoffLatLng) {
      // The rider moved the destination mid-trip — the leg is the same,
      // the target is not.
      _onDestinationChanged();
    } else if (oldWidget.stopLatLng != widget.stopLatLng ||
        oldWidget.stopDone != widget.stopDone) {
      // A stop appeared (or moved) mid-drive, or the driver left it — the
      // route re-fetches from the car, same path as a destination change.
      _onDestinationChanged();
    }
  }

  @override
  void dispose() {
    _guideCtrl.dispose();
    WidgetsBinding.instance.removeObserver(this);
    MapSurfaceCoordinator.instance.release(_mapSurfaceOwner);
    unawaited(_gps?.stop());
    _gpsWatchdog?.cancel();
    _chevTimer?.cancel();
    _riderWalkTimer?.cancel();
    _nextLegDrawTimer?.cancel();
    _tunnelTimer?.cancel();
    _offlineRetryTimer?.cancel();
    _riderLocSub?.cancel();
    _riderStaleTimer?.cancel();
    _waitTicker?.cancel();
    _drawOnTimer?.cancel();
    _arrowWatchdog?.cancel();
    _arrowHandoffTimer?.cancel();
    _camFlightTimer?.cancel();
    _liftTicker?.dispose();
    _camLift.dispose();
    _coverTicker?.dispose();
    _riderTicker?.dispose();
    _camSettleTicker?.dispose();
    _arrowScreenBearing.dispose();
    _arrowPitch.dispose();
    _bldg3d.forget();
    _dot.dispose();
    _roadLock.reset();
    _routeNoticeTimer?.cancel();
    _evitarDrain?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) return;
    _gps?.onAppResumed();
    _dot.ensureRunning();
    // Grace: a suspended stream needs a beat to come back before the
    // watchdog is allowed to call it dead again.
    _lastGpsFixAt = DateTime.now();
    if (_gpsDown) {
      _gpsDown = false;
      _recomputeNavPhase();
    }
    // The surface may have been revoked (or Android destroyed the
    // PlatformView) while away — claim it back.
    if (!_mapMounted) _acquireMapSurface();
  }

  // ─────────────────────────────────────────────
  //  Navigation state machine
  // ─────────────────────────────────────────────

  /// The one place the phase comes from. Everything that can change an
  /// input calls this; the phase itself is never assigned ad hoc.
  _NavPhase _derivePhase() {
    if (_navArrived) {
      return widget.toPickup
          ? _NavPhase.arrivedPickup
          : _NavPhase.arrivedDropoff;
    }
    if (_gpsDown) return _NavPhase.gpsUnavailable;
    if (_routeError) return _NavPhase.routeError;
    if (_rerouting) return _NavPhase.rerouting;
    if (_routePts.length < 2) return _NavPhase.initializing;
    if (_navApproaching) {
      return widget.toPickup
          ? _NavPhase.approachingPickup
          : _NavPhase.approachingDropoff;
    }
    return widget.toPickup ? _NavPhase.toPickup : _NavPhase.toDropoff;
  }

  void _recomputeNavPhase() {
    final next = _derivePhase();
    if (next == _navPhase) return;
    setState(() => _navPhase = next);
    _syncPitch();
    // User spec 2026-09-27: arrival does NOT auto-raise the sheet anymore —
    // the face keeps its collapsed summary and the driver drags it up by
    // hand to reach the gold I've-arrived button (which still crossfades in
    // via _endRouteVisible).
  }

  // ─────────────────────────────────────────────
  //  Map surface
  // ─────────────────────────────────────────────

  Future<void> _acquireMapSurface() async {
    await MapSurfaceCoordinator.instance.acquire(
      owner: _mapSurfaceOwner,
      onRevoke: () async {
        if (!mounted || !_mapMounted) return;
        // Every annotation handle belongs to the PlatformView being
        // destroyed — drop them so nothing writes to a dead channel.
        _map = null;
        _bldgFillMgr = null;
        _bldgLineMgr = null;
        _bldgDone = false;
        _bldg3d.forget();
        _polyMgr = null;
        _pointMgr = null;
        _signMgr = null;
        _signsShown = null;
        _carMgr = null;
        _riderMgr = null;
        _routeLine.forget();
        _riderWalk.forget();
        _nextLegAnnot = null;
        _drawOnTimer?.cancel();
        _drawOnUntil = null;
        _driverAnnot = null;
        _destAnnot = null;
        _destPinSeq++;
        _stopAnnot = null;
        _riderPinAnnot = null;
        _riderPinBusy = false;
        // The signs' handles died with the surface too — null them so the
        // redraw in _onMapCreated recreates them instead of skipping the
        // lot as "already drawn" (user report 2026-09-23, "no aparecen").
        for (final sign in _furniture) {
          sign.annot = null;
        }
        _lastSentLat = null;
        _lastSentLng = null;
        _lastSentBearing = null;
        // The in-flight annotation write died with the channel too — a
        // latch left true here kept every later tick out of
        // _updateDriverAnnotation for the life of the view (audit D1).
        _annotWriteBusy = false;
        _arrowWatchdog?.cancel();
        _arrowHandoffTimer?.cancel();
        _arrowHandoffPending = false;
        // A flight mid-air has no camera left to land, and the next map
        // must not open on its half-flown camera.
        _camFlightTimer?.cancel();
        _viewport = null;
        if (_camState == _CamState.recentering) {
          _camState = _CamState.following;
        }
        // The incidents' badges and the dashed way around died with it.
        _incidentMgr = null;
        _incidentLayerState = null;
        _incidentDrawnSig = '';
        _altLine.forget();
        _traffic.forget();
        _hazards.forget();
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

  /// Nav-view road labels (user spec 2026-09-19): street names big enough
  /// to READ at speed — Google-style size + halo. The map style's own
  /// traffic-light / stop-sign layers are NOT enabled here: those render
  /// network-wide, but the product rule is route-only signals (user report
  /// 2026-09-25) — the parsed furniture set handles those, on the line only.
  Future<void> _applyNavRoadFurniture(mapbox.MapboxMap m) async {
    for (final l in const [
      'road-label',
      'road-label-navigation',
      'road-label-simple',
    ]) {
      try {
        await m.style.setStyleLayerProperty(l, 'text-size', 15.0);
        await m.style.setStyleLayerProperty(l, 'text-color', '#C9D2E8');
        await m.style.setStyleLayerProperty(l, 'text-halo-color', '#0A1128');
        await m.style.setStyleLayerProperty(l, 'text-halo-width', 1.2);
      } catch (_) {}
    }
  }

  Future<void> _onMapCreated(mapbox.MapboxMap ctrl) async {
    _map = ctrl;
    // Each call stands alone so one refusal does not skip the rest.
    for (final step in <Future<void> Function()>[
      () =>
          ctrl.scaleBar.updateSettings(mapbox.ScaleBarSettings(enabled: false)),
      () => ctrl.compass.updateSettings(mapbox.CompassSettings(enabled: false)),
      () => _showMapBrand(ctrl),
    ]) {
      try {
        await step();
      } catch (_) {}
    }
    // First, so the route line and every pin draw over it.
    _bldgFillMgr = await ctrl.annotations.createPolygonAnnotationManager();
    _bldgLineMgr = await ctrl.annotations.createPolylineAnnotationManager();
    _bldgDone = false;
    _polyMgr = await ctrl.annotations.createPolylineAnnotationManager();
    _pointMgr = await ctrl.annotations.createPointAnnotationManager();
    // Under the car, over the line.
    _signMgr = await ctrl.annotations.createPointAnnotationManager();
    _incidentMgr = await _newIncidentLayer(ctrl); // over the signs
    _carMgr = await ctrl.annotations.createPointAnnotationManager();
    _riderMgr = await ctrl.annotations.createPointAnnotationManager();
    try {
      final lid = _pointMgr!.id;
      await ctrl.style.setStyleLayerProperty(lid, 'icon-allow-overlap', true);
    } catch (_) {}
    try {
      final lid = _carMgr!.id;
      await ctrl.style.setStyleLayerProperty(lid, 'icon-allow-overlap', true);
    } catch (_) {}
    try {
      final lid = _signMgr!.id;
      await ctrl.style.setStyleLayerProperty(lid, 'icon-allow-overlap', true);
      // Zoomed out by hand: gone below the street zoom.
      await ctrl.style.setStyleLayerProperty(lid, 'minzoom', _kSignsMinZoom);
      await ctrl.style.setStyleLayerProperty(
          lid, 'icon-opacity-transition', {'duration': 400, 'delay': 0});
    } catch (_) {}
    unawaited(_syncSignsShown());
    // A recreated surface (app backgrounded on Android) loses everything —
    // redraw the route and destination pin from the State that survived.
    await _drawRoute();
    await _drawDestPin();
    // The faded next leg (owner design 2026-11-02) — fetched once the map
    // can draw it; its geometry also seeds the next leg's line at the flip.
    unawaited(_loadNextLeg());
    // The signs as well (user report 2026-09-23, "no aparecen los stops y
    // los semaforos"): a surface rebirth left them on dead handles, and a
    // route/steps fetch that won the race against this setup bailed on the
    // null manager — the list is populated either way, so draw what is
    // missing. Signs already drawn are skipped inside.
    unawaited(_drawFurniture());
    // The driver arrow is created EAGERLY (user spec 2026-09-16): the dot's
    // ticker only fires while the car moves, so a parked driver used to get
    // no annotation at all — the arrow simply never appeared.
    unawaited(_updateDriverAnnotation());
    // And a 2 s watchdog behind it (audit D2) — late/failed raster, a
    // create that threw, a surface rebirth: nothing else retries them
    // while the car is parked.
    _startArrowWatchdog();
    // The opening camera is the chase pose (tilted, down-route), never a
    // top-down overview (user spec 2026-09-16): the per-frame chase sleeps
    // while the car is parked, so the pose is written explicitly here. The
    // full-route fit stays for the overview toggle.
    if (_overview) {
      await _fitRouteOnce();
    } else {
      _snapToChasePose();
    }
    widget.onMapReady?.call();
    // The incidents ahead, on a new surface too.
    unawaited(_drawIncidents());
    // Railway crossings and road works: their own layer, over the signs
    // and under the incident badges and the car.
    unawaited(_hazards.attach(ctrl, below: _incidentMgr?.id ?? _carMgr?.id));
  }

  /// The incidents' own annotation layer (rule 17: a full redraw is
  /// deleteAll + create), made between the signs and the car so the car is
  /// above it. Null when the map refused it — then there are no badges.
  Future<mapbox.PointAnnotationManager?> _newIncidentLayer(
      mapbox.MapboxMap ctrl) async {
    _incidentLayerState = null;
    _incidentDrawnSig = '';
    try {
      final mgr = await ctrl.annotations.createPointAnnotationManager();
      try {
        await ctrl.style.setStyleLayerProperty(mgr.id, 'icon-allow-overlap', true);
        await ctrl.style.setStyleLayerProperty(
            mgr.id, 'icon-opacity-transition', {'duration': 400, 'delay': 0});
      } catch (_) {}
      return mgr;
    } catch (e) {
      debugPrint('[NavIncidents] badge layer failed: $e');
      return null;
    }
  }

  // ─────────────────────────────────────────────
  //  GPS → marker + maneuvers + arrival + off-route
  // ─────────────────────────────────────────────

  void _startGps() {
    // Foreground-only: the parent screen already runs the background stream
    // that publishes the driver's position; this one only feeds the marker
    // and the camera of a screen the driver is looking at. A second
    // foreground-service notification would read as a second tracker.
    final s = S.of(context);
    _gps = ResilientPositionStream(
      label: 'DriverNavGps',
      settings: driverLocationSettings(
        background: false,
        // 0 m: the 6 s GPS-down watchdog is only meaningful when a healthy
        // stream keeps emitting while the car stands still.
        distanceFilter: 0,
        notificationTitle: s.driverLocationNotifTitle,
        notificationText: s.driverLocationNotifOnTrip,
      ),
      onPosition: _onGpsFix,
    )..start();
    // Seed the marker where the accept screen last had the driver, so the
    // arrow never slides in from (0,0) while the first fix is in flight.
    // A restart keeps the position the dot already has. Snapped onto the
    // route like every later fix (2026-09-19) — the nav opens with the
    // arrow ON the line, never floating in the pickup's block.
    _placeArrowOnRoute();
    // Aim down-route from the very first frame: the GPS heading at 0 mph is
    // noise, so the opening arrow (and chase camera) takes the route
    // tangent instead (user spec 2026-09-16).
    final h = _routeHeadingFor(widget.initialDriverPos);
    if (h != null) {
      _dot.setBearing(h);
      _headingSetAt = widget.initialDriverPos;
    }
    // The map can be created before this post-frame seed: its own chase
    // write then found no dot and bailed. Aim it at the seed now.
    _snapToChasePose();
    _lastGpsFixAt = DateTime.now(); // warm-up grace for the first fix
    _armGpsWatchdog();
    _tunnelTimer?.cancel();
    _tunnelTimer = Timer.periodic(
        const Duration(milliseconds: 500), (_) => _tunnelTick());
  }

  void _tunnelTick() {
    if (!mounted) return;
    unawaited(_findDestBuilding());
    unawaited(_cutRouteTail());
    // A speed nobody re-measured for 3 s is not a speed (owner 2026-11-02):
    // with no fixes the box froze on the last number — 45 mph through a
    // tunnel or after the signal died. It reads "–" until a fix measures
    // again. Stopped stays 0: iOS pauses the fixes of a parked car.
    if (!_speedStale &&
        _speedMps > 0 &&
        DateTime.now().difference(_speedAt) > const Duration(seconds: 3)) {
      setState(() => _speedStale = true);
    }
    final still = _stillSince;
    if (_panelMoving &&
        still != null &&
        DateTime.now().difference(still) > const Duration(seconds: 3)) {
      setState(() => _panelMoving = false);
    }
    final last = _lastUsableFixAt ?? _lastGpsFixAt;
    final pts = _routePts;
    final now = DateTime.now();
    if (last == null || pts.length < 2) {
      _tunnelAnchor = null;
      return;
    }
    final age = now.difference(last);
    if (age < const Duration(milliseconds: 1500) ||
        age > const Duration(seconds: 30)) {
      if (age < const Duration(milliseconds: 1500)) _tunnelAnchor = null;
      return;
    }
    if (_tunnelAnchor == null) {
      final lat = _dot.lat, lng = _dot.lng;
      final speed = _speedMps;
      if (lat == null || lng == null || speed < 3) return;
      final here = LatLng(lat, lng);
      if (RouteSplice.distanceToPolylineM(pts, here) > 40) return;
      _tunnelAnchor = here;
      _tunnelAnchorAt = now;
      _tunnelSpeed = speed;
      debugPrint('[DriverNav] no GPS — following the route at '
          '${speed.toStringAsFixed(1)} m/s');
    }
    final sec = now.difference(_tunnelAnchorAt!).inMilliseconds / 1000.0;
    final step = RouteSplice.pointAlong(pts, _tunnelAnchor!, _tunnelSpeed * sec);
    if (step == null) return;
    _dot.setTarget(step.$1.latitude, step.$1.longitude,
        bearing: step.$2, accuracyM: 10, speedMps: _tunnelSpeed);
    if (!_offRouteDetached) {
      _syncFollowerRoute();
      _follower.onFix(step.$1.latitude, step.$1.longitude,
          speedMps: _tunnelSpeed,
          timestampMs: now.millisecondsSinceEpoch.toDouble(),
          drawnNow: _renderPos);
    }
  }

  /// The GPS-down detector. ResilientPositionStream resubscribes on its own,
  /// so every failure mode (stream error, permission revoked, location
  /// service off, a manager the OS tore down) presents here as the same
  /// thing: silence. 6 s of it flips the phase — and the first fix flips
  /// it back.
  void _armGpsWatchdog() {
    _gpsWatchdog?.cancel();
    _gpsWatchdog = Timer.periodic(const Duration(seconds: 2), (_) {
      if (!mounted) return;
      final last = _lastGpsFixAt;
      final stale = last == null ||
          DateTime.now().difference(last).inSeconds > _gpsStaleSecs;
      if (!stale) {
        if (_gpsDown) {
          _gpsDown = false;
          _recomputeNavPhase();
        }
        return;
      }
      // A stall is not a cause (user spec 2026-09-17): tunnels, urban
      // canyons and iOS pausing updates on a parked car all look like
      // silence with every permission ON. The recovery card is ONLY for
      // location actually disabled — service off or permission revoked —
      // so the silence gets diagnosed before it is allowed to flip the
      // phase. The smoother holds the car meanwhile.
      _diagnoseGpsStall();
    });
  }

  /// Async cause-check behind the watchdog: sets [_gpsDown] only when
  /// location is genuinely unavailable to the app. One in flight ever.
  Future<void> _diagnoseGpsStall() async {
    if (_gpsDiagnosing) return;
    _gpsDiagnosing = true;
    try {
      final serviceOn = await Geolocator.isLocationServiceEnabled();
      final perm = await Geolocator.checkPermission();
      final denied = perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever;
      final down = !serviceOn || denied;
      if (!mounted) return;
      if (down != _gpsDown) {
        _gpsDown = down;
        _recomputeNavPhase();
      }
    } catch (_) {
      // A failed diagnosis proves nothing either way — keep the last state.
    } finally {
      _gpsDiagnosing = false;
    }
  }

  /// The fix's Doppler speed when the platform measured it and vouches for
  /// it: a reported speed accuracy worse than 2.5 m/s (~6 mph) is noise.
  double? _trustedSpeedMps(Position pos) {
    final s = measuredSpeedMps(pos);
    if (s == null) return null;
    final acc = pos.speedAccuracy;
    if (acc.isFinite && acc > 2.5) return null;
    return s;
  }

  /// The one writer of the speed readout. Deadband at 0.9 m/s (~2 mph):
  /// under that the car is stopped and the box reads 0 THE SAME fix.
  void _setSpeed(double mps) {
    _speedMps = mps < 0.9 ? 0.0 : mps;
    _speedAt = DateTime.now();
    // Driving vs parked for the panel (owner design 2026-11-02): driving
    // from ~5 mph; parked once it has been under 2 mph for ~3 s — the
    // tunnel tick settles that, since a parked iPhone stops sending fixes.
    if (_speedMps >= 2.2) {
      _stillSince = null;
      if (!_panelMoving) setState(() => _panelMoving = true);
    } else if (_speedMps < 0.9) {
      _stillSince ??= DateTime.now();
    }
    final mph = (_speedMps * 2.23694).round();
    if (mph != _lastMphShown || _speedStale) {
      _lastMphShown = mph;
      _speedStale = false;
      setState(() {}); // the mph box is the only reader
    }
  }

  void _onGpsFix(Position pos) {
    if (!mounted || !_gpsFixPolicy.accept(pos)) return;
    _lastGpsFixAt = DateTime.now();
    if (_gpsDown) {
      _gpsDown = false;
      _recomputeNavPhase();
    }
    // Speed before the position gate (owner 2026-11-02, "la velocidad exacta
    // … sin fallas ni error"): the satellites' Doppler speed is measured
    // apart from the position, so a fix whose POSITION is poor (> 30 m, a
    // street between tall buildings) still carries a good speed — the gate
    // below dropped it and the box froze on an old number.
    final measuredSpeed = _trustedSpeedMps(pos);
    // 30 m accuracy gate (audit extra; was 65): a fix that declares itself
    // worse must not steer the chase, the trim, the off-route check or the
    // arrival latch — with the arrow snapped to the line, a 65 m fix only
    // yanked the road-lock bearing around at crossings.
    if (pos.accuracy > 30) {
      if (measuredSpeed != null) _setSpeed(measuredSpeed);
      return;
    }
    // Tunnel mode keys on USABLE fixes: a stream of > 30 m fixes kept
    // _lastGpsFixAt fresh and the tunnel never engaged (review 2026-10-30).
    _lastUsableFixAt = DateTime.now();
    _tunnelAnchor = null; // a real fix ends tunnel mode
    final fixLL = LatLng(pos.latitude, pos.longitude);
    // Display vs measurement (user specs 2026-09-19, "la flecha fuera de
    // las lineas del mapa", y 2026-09-27, "la flecha no puede salirse de
    // las lineas"): the arrow rides the route LINE — a house driveway or a
    // parking lot is genuinely off the road, and the raw fix floating in a
    // block reads as a bug. The DISPLAY target is ALWAYS the projection on
    // the line now. Everything that MEASURES keeps the raw fix: the
    // off-route check (which answers "did he take the exit or not" in real
    // time), the trim cursor and the arrival latch.
    final speedNow = measuredSpeed ?? _speedMps;
    final course = _courseFrom(pos, fixLL, speedNow);
    _checkEvitarRevert(pos, fixLL, course, speedNow); // before off-route
    final snapped = _snapToNavRoute(fixLL);
    _updateDetach(pos, fixLL, snapped, course, speedNow);
    // Off the line the arrow is the real car, on its own course.
    final display = _offRouteDetached ? fixLL : snapped;
    _syncFollowerRoute();
    if (_offRouteDetached) {
      _follower.leaveRoute();
    } else {
      _follower.onFix(fixLL.latitude, fixLL.longitude,
          speedMps: measuredSpeedMps(pos),
          timestampMs: pos.timestamp.millisecondsSinceEpoch.toDouble(),
          drawnNow: _renderPos);
    }
    // On the route, the tangent below is the arrow's ONLY compass (user
    // spec 2026-09-19, "que gire fluido, no de golpe"): GPS headings arrive
    // once a second and the lerp chased them in steps through every curve —
    // the tangent is continuous geometry, so the arrow and with it the
    // chase camera sweep with the road itself. The fix's own heading only
    // speaks off-route, where a tangent means nothing.
    final onRoute = !_offRouteDetached &&
        _routePts.length >= 2 &&
        RouteSplice.distanceToPolylineM(_routePts, fixLL) <= 40;
    if (display != null) {
      _dot.setTarget(
        display.latitude,
        display.longitude,
        bearing: onRoute
            ? _navAimBearing(display)
            : (_offRouteDetached ? course : measuredCourseDeg(pos)),
        accuracyM: pos.accuracy,
        timestampMs: pos.timestamp.millisecondsSinceEpoch.toDouble(),
        // The fix's own speed reading parks the arrow against GPS wander —
        // a parked driver's position jumps but his speed keeps reading ~0.
        // Measured only — Android's Doppler-less 0 is "unknown" (2026-10-29).
        speedMps: measuredSpeedMps(pos),
      );
    }
    // Speed readout (user spec 2026-09-27 — "tiene que ser instantaneo y en
    // tiempo real"): the platform speed when the fix carries one; iOS
    // reports -1 when it has none, so fall back to the smoother's own
    // measured glide speed instead of lying with a 0. Deadband at 0.9 m/s
    // (~2 mph): under that the car is stopped and the box must read 0 THE
    // SAME fix — the old 0.45 floor let a stop sit at 7-10 mph while the
    // extrapolated glide bled off.
    _setSpeed(measuredSpeed ?? _dot.speedMps);
    _updateManeuvers(fixLL);
    _updateIncidents(fixLL);
    // Route-tangent heading at EVERY speed while on-route (see above).
    if (onRoute) {
      final h = _followerAim ?? _routeHeadingFor(fixLL);
      if (h != null) {
        if (_speedMps < 1.0) {
          // Heading freeze (user report: "parado en el semaforo, sin haber
          // girado, la flecha ya se puso de lado y la camara giro"): a
          // parked car keeps its last moving heading — the route's next
          // turn is not the driver's turn yet, and the tangent crosses the
          // corner long before he does. The only escape: a fix that has
          // genuinely MOVED from where the heading was last set — a crawl
          // the speed channel has not confirmed yet — re-aims once and
          // re-anchors. GPS wander rotates in place and never crosses it.
          final anchor = _headingSetAt;
          if (anchor != null && RouteSplice.haversineM(anchor, fixLL) > 10) {
            _dot.setBearing(h);
            _headingSetAt = fixLL;
          }
        } else {
          _dot.setBearing(h);
          _headingSetAt = fixLL;
        }
      }
    }
    // The sign follows the street the car is on (none off this route).
    final limit = _limits.at(fixLL);
    if (limit != _speedLimitMph) setState(() => _speedLimitMph = limit);
    _checkArrival(pos);
    _checkOffRoute(fixLL);
    // A parked car sends no dot frames: if this fix changed where the
    // arrow should point, the settle ticker carries the glide.
    _ensureCamSettle();
  }

  /// The arrow's DISPLAY position: ALWAYS the nearest point on the drawn
  /// route (user spec 2026-09-27: "la flecha no puede estar fuera de las
  /// lineas") — any distance, no gate, so through curves and crossings the
  /// arrow rides the line and turns with it in real time. The off-route
  /// CHECK still reads the raw fix: the instant the driver misses an exit,
  /// ramp or crossing, the 25 m / 600 ms hold fires the reroute, the
  /// Rerouting pill tells him clearly, and the fresh line replaces under
  /// the arrow — so "did he take it or not" is answered in real time by
  /// the line itself, never by the arrow lying off-road.
  LatLng? _snapToNavRoute(LatLng p) {
    final result = _roadLock.project(_routePts, p, speedMps: _speedMps);
    _roadLockBearing = result.trusted ? result.bearing : null;
    return result.point;
  }

  double? _routeHeadingFor(LatLng pos) {
    return _roadLock.project(_routePts, pos, speedMps: _speedMps).bearing;
  }

  /// The arrow's place on the line, seeded or re-projected whenever a line
  /// arrives. A route that was not prefetched is not there yet when
  /// _startGps seeds, and indoors every fix reads > 30 m and is dropped:
  /// the dot stayed empty, so the camera never left its opening pose (no
  /// line under the arrow), a recenter had nothing to blend to and left the
  /// overview frozen behind the pinned arrow, and the overview had no arrow
  /// at all (owner report 2026-11-04). A dot placed before the line existed
  /// is re-projected too — the parked chase would centre it off the route.
  void _placeArrowOnRoute() {
    if (_routePts.length < 2) return;
    final lat = _dot.lat;
    final lng = _dot.lng;
    if (lat != null && lng != null) {
      _renderPos = _snapToNavRoute(LatLng(lat, lng)) ?? _renderPos;
      return;
    }
    final seed = _snapToNavRoute(widget.initialDriverPos);
    if (seed == null) return;
    _dot.setTarget(
      seed.latitude,
      seed.longitude,
      timestampMs: DateTime.now().millisecondsSinceEpoch.toDouble(),
    );
    _renderPos = seed;
  }

  /// Where the dot's own heading aims on the route: the tangent of the
  /// follower's rounded path under the arrow — the curve the line draws
  /// (owner 2026-12-14, drawing 6dK7Fr3QhmqTdpcF6dg4Yg): it turns WITH the
  /// arrow's motion through a corner, never ahead of it. The chord to 2 s
  /// ahead that it replaces (2026-12-12) pointed down the new street ~15 m
  /// before the vertex while the arrow still moved along the old one, and
  /// the arrow slid sideways.
  ///
  /// At EVERY speed on the line (owner 2026-12-15, "la cámara no gira
  /// fluido si va girando el conductor"): below 2 m/s this used to hand the
  /// heading to the road lock — the RAW polyline's segment, which flips by
  /// the whole turn at its vertex — so a slow corner (a right turn from a
  /// stop) whipped the camera round at the 120°/s cap and back (simulated
  /// on Gulfstream Way: 120°/s, 7,339°/s²; now 5°/s, 37°/s²). The curve
  /// cannot pre-rotate a car waiting at a light: the follower only moves,
  /// and only turns, when the car does, and parked its tangent stays put.
  /// Off the line or with no follower fix yet: the road lock, as before.
  /// What is DRAWN is [_arrowBearing] ([_stepArrowHeading]); this keeps the
  /// dot's heading on the same curve, so handing back to it never jumps.
  double? _navAimBearing(LatLng onLine) {
    if (_routePts.length < 2) return _roadLockBearing;
    if (!_offRouteDetached && _follower.active) return _follower.bearing;
    return _roadLockBearing;
  }

  /// One step of the drawn heading ([_arrowBearing]), every frame before
  /// the camera writes: toward the follower's curve while it steers, else
  /// toward the dot's heading — at most [_kHeadingMaxDegPerSec], so a
  /// change of source glides and never snaps.
  ///
  /// The curve steers whenever the car moves on the line (over the 0.9 m/s
  /// deadband of [_setSpeed]); stopped, the dot's heading — which was
  /// aimed at that same curve until the stop, so nothing turns, and which
  /// still carries the deliberate aims of a parked car (arrival, a new
  /// plan). It used to hand over under 1.5 m/s (back at 2), to a dot aimed
  /// at the raw road lock: a slow corner swung round at 120°/s (owner
  /// 2026-12-15).
  void _stepArrowHeading() {
    final now = DateTime.now();
    final onLine = !_offRouteDetached && _follower.active;
    _followerSteers = onLine && _speedMps > 0;
    final target = _headingTarget;
    final prev = _headingShown;
    final at = _headingAt;
    _headingAt = now;
    if (!target.isFinite) return;
    if (prev == null || at == null) {
      _headingShown = target % 360;
      return;
    }
    final dt = (now.difference(at).inMicroseconds / 1e6).clamp(0.0, 0.25);
    final diff = _shortestArc(prev, target);
    final step = _kHeadingMaxDegPerSec * dt;
    _headingShown = (prev + diff.clamp(-step, step) + 360) % 360;
  }

  /// Where the opening camera centres: the arrow itself — the seeded dot,
  /// or the driver's last known position projected onto the route — never
  /// the raw fix, which a parked car can have tens of metres off the road.
  LatLng get _openCameraPos {
    final lat = _dot.lat;
    final lng = _dot.lng;
    if (lat != null && lng != null) return LatLng(lat, lng);
    return _roadLock.project(_routePts, widget.initialDriverPos).point ??
        widget.initialDriverPos;
  }

  /// Approaching under 200 m; arrived after consecutive close fixes — with
  /// real accuracy (2 fixes, accuracy < 25 m) or without it (3 fixes on
  /// distance alone). Fires NO backend transition: it only moves the nav UI
  /// to its arrived banner; the parent's sliders stay the authority.
  void _checkArrival(Position pos) {
    if (_navArrived) return;
    final d =
        RouteSplice.haversineM(LatLng(pos.latitude, pos.longitude), _dest);
    final approaching = d < _approachRadiusM;
    if (approaching != _navApproaching) {
      _navApproaching = approaching;
      _recomputeNavPhase();
    }
    final accKnown = pos.accuracy.isFinite && pos.accuracy > 0;
    final qualifies =
        d < _arriveRadiusM && (!accKnown || pos.accuracy < _arriveAccuracyM);
    if (!qualifies) {
      _arriveHits = 0;
      return;
    }
    _arriveHits++;
    final needed = accKnown ? 2 : 3;
    if (_arriveHits >= needed) {
      _navArrived = true;
      // Aim the arrow at the client's spot, deterministically (user report
      // 2026-09-19, "ese carrito no puede estar"): parked, iOS pauses GPS
      // updates and the arrow froze at whatever the LAST DRIVING heading
      // was — pointing backwards at the pin reads as a car at an angle.
      // One explicit aim on arrival overrides the frozen compass.
      final d = _driverLatLng();
      final b = Geolocator.bearingBetween(
          d.latitude, d.longitude, _dest.latitude, _dest.longitude);
      if (b.isFinite) _dot.setBearing((b + 360) % 360);
      HapticService.mediumImpact();
      _recomputeNavPhase();
    }
  }

  /// GPS noise never reroutes: the driver must sit more than 25 m off the
  /// polyline for 600 ms of fixes (sampled per fix, reset the moment a fix
  /// lands back within 20 m) before a reroute is even asked for. Possible at
  /// all under the 65 m fix-accuracy gate — without it, a bad-signal day
  /// would arm false reroutes at 25 m. Inside the approach radius there is
  /// nothing to reroute to — the line already ends at the pin.
  void _checkOffRoute(LatLng pos) {
    if (_routePts.length < 2 || _navArrived || _routeFetching) return;
    if (RouteSplice.haversineM(pos, _dest) < _approachRadiusM) return;
    final d = RouteSplice.distanceToPolylineM(_routePts, pos);
    if (d <= _offRouteResetM) {
      _offRouteSince = null;
      return;
    }
    if (d <= _offRouteM) return; // hysteresis band: neither arm nor reset
    final now = DateTime.now();
    _offRouteSince ??= now;
    if (now.difference(_offRouteSince!).inMilliseconds >= _offRouteHoldMs) {
      _offRouteSince = null;
      // 25 m off for the whole hold: the car is not on this line — the
      // arrow stops pretending it is (it follows the car until the new one).
      _offRouteDetached = true;
      unawaited(_fetchRoute(kind: _RouteFetchKind.reroute, origin: pos));
    }
  }

  /// The follower always rides the route on the map (identity check, cheap
  /// enough per frame): a new line re-rounds it and forgets the old one.
  void _syncFollowerRoute() {
    if (identical(_followerRoute, _routePts)) return;
    _followerRoute = _routePts;
    _follower.setRoute(_routePts);
  }

  /// The arrow's place on the route this frame, from the follower — null
  /// off the line or before it has a fix (the dot's projection then).
  LatLng? get _followedPos =>
      !_offRouteDetached && _follower.active ? _follower.position : null;

  /// The car's course for this fix: the measured one (never Android's
  /// Doppler-less 0, regla #32), else the bearing over the last ≥ 8 m it
  /// moved. Kept in [_courseDeg] while it moves — the reroute's heading.
  double? _courseFrom(Position pos, LatLng fixLL, double speedMps) {
    final prev = _prevFixLL;
    final moved = prev == null ? 0.0 : RouteSplice.haversineM(prev, fixLL);
    var course = measuredCourseDeg(pos);
    if (course == null && prev != null && moved >= 8) {
      course = (Geolocator.bearingBetween(prev.latitude, prev.longitude,
                  fixLL.latitude, fixLL.longitude) +
              360) %
          360;
    }
    if (prev == null || moved >= 8) _prevFixLL = fixLL;
    if (course != null && speedMps >= NavOffRoute.minSpeedMps) {
      _courseDeg = course;
    }
    return course;
  }

  /// Lets the arrow go of the line the moment the car is plainly on another
  /// street, and asks for the new route right then (see [_offRouteDetached]).
  void _updateDetach(Position pos, LatLng fixLL, LatLng? snapped,
      double? course, double speedMps) {
    if (_routePts.length < 2) return;
    final distM = RouteSplice.distanceToPolylineM(_routePts, fixLL);
    final way = snapped == null
        ? null
        : (NavOffRoute.routeWayAt(_routePts, snapped) ?? _roadLockBearing);
    if (_offRouteDetached) {
      if (NavOffRoute.backOnRoute(distM: distM, course: course, way: way)) {
        _offRouteDetached = false;
      } else if (!_routeFetching) {
        // Still off and nothing on the wire (the first ask fell in the
        // cooldown or failed): ask again — _fetchRoute keeps the 4 s gap.
        unawaited(_fetchRoute(kind: _RouteFetchKind.reroute, origin: fixLL));
      }
      return;
    }
    if (_navArrived) return;
    if (!NavOffRoute.leftTheRoute(
      distM: distM,
      course: course,
      way: way,
      speedMps: speedMps,
      accuracyM: pos.accuracy,
    )) {
      return;
    }
    // Inside the approach radius the line already ends at the pin.
    if (RouteSplice.haversineM(fixLL, _dest) < _approachRadiusM) return;
    _offRouteDetached = true;
    _offRouteSince = null;
    unawaited(_fetchRoute(kind: _RouteFetchKind.reroute, origin: fixLL));
  }


  /// One-shot steps fill (user report 2026-09-17): a route the parallel
  /// race drew from Google/OSRM carries no maneuvers — the bar fell back to
  /// a bare "Follow the route" with no distance to the next turn. Ask
  /// Mapbox for just the steps and swap them in; failures keep the bar on
  /// the distance-to-destination fallback.
  bool _stepsFilling = false;
  Future<void> _fillSteps(LatLng origin) async {
    if (_stepsFilling) return;
    _stepsFilling = true;
    try {
      final res = await DirectionsService(ApiKeys.webServices).getSteps(
          origin: origin,
          destination: _dest,
          language: Localizations.localeOf(context).languageCode);
      if (!mounted || res == null || res.steps.length < 2) return;
      _navProgress = NavProgress(res.steps);
      _setRouteFurniture(res.furniture, crossings: res.crossings);
      _updateManeuvers(_driverLatLng());
    } finally {
      _stepsFilling = false;
    }
  }

  /// Advance the step tracker and repaint the bar — only when what the bar
  /// SAYS changed, so a driver sitting at a light causes no rebuilds.
  void _updateManeuvers(LatLng driverPos) {
    final nav = _navProgress;
    if (nav == null || !nav.hasSteps) return;
    nav.update(driverPos);
    final cur = nav.current;
    final s = S.of(context);
    final street =
        cur == null || cur.name.isEmpty ? s.navFollowRoute : cur.name;
    final dist =
        cur == null ? '' : _fmtDist(nav.distanceToCurrentMeters(driverPos), s);
    // The full maneuver instruction ("Take exit 67B on the right onto
    // I-4 W") — what the bar announces on the freeway, where the bare
    // street name says nothing about the exit to take (user report).
    final instruction = cur?.instruction ?? '';
    final thenStep = nav.then;
    final thenText = thenStep == null
        ? ''
        : (thenStep.name.isNotEmpty ? thenStep.name : thenStep.instruction);
    final then = thenText.isEmpty ? '' : '${s.navThen} → $thenText';
    final thenType = thenStep?.maneuverType ?? '';
    final thenModifier = thenStep?.modifier ?? '';

    // Remaining trip — the "9 min · 4.1 mi" of the sheet (user report: "no
    // marca los minutos y millas correctamente").
    //
    // Distance ALONG the route, never the crow-fly to the next maneuver —
    // a curvy road undercounts and a cloverleaf lies outright.
    var meters = _remainingRouteMeters(driverPos);
    var secs = 0;
    if (cur != null) {
      final idx = nav.steps.indexOf(cur);
      if (meters <= 0) {
        // No drawn route to measure along: fall back to the crow-fly sum.
        meters = nav.distanceToCurrentMeters(driverPos);
        for (var i = idx + 1; i < nav.steps.length; i++) {
          meters += nav.steps[i].distanceMeters;
        }
      }
      // Time: the step the driver is ON (idx-1 — steps[idx] begins AT the
      // next maneuver) contributes its remaining fraction, prorated by the
      // share of its road distance still ahead. It used to contribute
      // NOTHING — on a freeway that step is the whole drive, so the ETA
      // read minutes low for the entire trip. Steps from idx on count full.
      final onStep = idx >= 1 ? nav.steps[idx - 1] : null;
      if (onStep != null && onStep.distanceMeters > 1) {
        final frac =
            (nav.distanceToCurrentMeters(driverPos) / onStep.distanceMeters)
                .clamp(0.0, 1.0);
        secs += (onStep.durationSeconds * frac).round();
      }
      for (var i = idx; i < nav.steps.length; i++) {
        secs += nav.steps[i].durationSeconds;
      }
    }

    final type = cur?.maneuverType ?? 'arrive';
    final modifier = cur?.modifier ?? '';
    final exitNum = cur?.exitNumber ?? '';
    // Lanes come in close to the maneuver — 100 m before a turn, 300 m
    // before a fork or an exit, which is taken faster — and go when it is
    // passed (the row animates both ways, see NavLaneReveal).
    final toManeuverM =
        cur == null ? double.infinity : nav.distanceToCurrentMeters(driverPos);
    // The bar moves on to the next maneuver about 25 m before the corner
    // (NavProgress): the lanes of the one being taken stay until the car
    // is through it.
    var laneStep = cur;
    var laneDistM = toManeuverM;
    final curIdx = cur == null ? -1 : nav.steps.indexOf(cur);
    if (curIdx >= 2) {
      final prev = nav.steps[curIdx - 1];
      final dPrev = RouteSplice.haversineM(driverPos, prev.location);
      if (prev.lanes.isNotEmpty && dPrev <= 30) {
        laneStep = prev;
        laneDistM = dPrev;
      }
    }
    final lanes = (laneStep != null &&
            laneStep.lanes.isNotEmpty &&
            laneDistM <=
                (NavCameraPose.isTurn(laneStep.maneuverType) ? 100.0 : 300.0))
        ? laneStep.lanes
        : const <NavLane>[];
    _syncChevrons(nav, cur, toManeuverM);
    final sign = cur?.destinations ?? '';
    if (street == _streetLabel &&
        dist == _maneuverDistLabel &&
        then == _thenLabel &&
        thenType == _thenType &&
        thenModifier == _thenModifier &&
        instruction == _instructionLabel &&
        type == _maneuverType &&
        modifier == _maneuverModifier &&
        exitNum == _maneuverExit &&
        identical(lanes, _maneuverLanes) &&
        sign == _maneuverSign &&
        (secs - _remainSecs).abs() < 15) {
      return;
    }
    setState(() {
      _streetLabel = street;
      _maneuverDistLabel = dist;
      _thenLabel = then;
      _thenText = thenText;
      _thenType = thenType;
      _thenModifier = thenModifier;
      _instructionLabel = instruction;
      _maneuverType = type;
      _maneuverModifier = modifier;
      _maneuverExit = exitNum;
      _maneuverLanes = lanes;
      _maneuverSign = sign;
      _remainSecs = secs;
      _remainMeters = meters;
    });
    // The driver's lock-screen card counts the same minutes as this panel
    // (a heat-zone drive is not a trip leg).
    if (widget.zoneName == null && secs > 0) {
      DriverTripIsland.reportEtaSeconds(secs);
    }
  }

  /// Maneuver distance — imperial ALWAYS (user spec 2026-09-19, "en vez de
  /// metros sean millas asi tal cual"): feet under 0.1 mi, miles past it.
  String _fmtDist(double meters, S s) {
    return _distLabel(meters);
  }

  /// [_fmtDist]'s words with no context (an incident's card measures on
  /// every fix, outside build).
  static String _distLabel(double meters) {
    final mi = meters / 1609.34;
    if (mi < 0.1) return '${(meters * 3.28084).round()} ft';
    return '${mi.toStringAsFixed(1)} mi';
  }

  // ─────────────────────────────────────────────
  //  Route
  // ─────────────────────────────────────────────

  LatLng _driverLatLng() => LatLng(
        _dot.lat ?? widget.initialDriverPos.latitude,
        _dot.lng ?? widget.initialDriverPos.longitude,
      );

  static double _polylineLenM(List<LatLng> pts) {
    var m = 0.0;
    for (var i = 0; i + 1 < pts.length; i++) {
      m += RouteSplice.haversineM(pts[i], pts[i + 1]);
    }
    return m;
  }

  /// The accept screen hands over the route its mini map already drew. When
  /// that geometry still serves THIS leg's destination it goes on the map
  /// with no fetch — and the network is only asked for what is missing.
  void _seedPrefetchedRoute() {
    final pre = widget.prefetchedRoutePoints ?? const <LatLng>[];
    if (pre.length < 2) return;
    if (RouteSplice.haversineM(pre.last, _dest) > _prefetchDestMaxM) return;
    _routePts = List.of(pre);
    _trimS = 0; // fresh geometry restarts the erase cursor
    _routeLenM = _polylineLenM(_routePts);
    if (widget.prefetchedSteps.isNotEmpty) {
      _navProgress = NavProgress(widget.prefetchedSteps);
    }
  }

  /// The panel's trip map draws the line this navigation shows (owner
  /// 2026-12-14, "quiero ver la ruta exacta que está haciendo"). Called
  /// wherever [_routePts] gets a new line. Fire-and-forget: the reporter
  /// returns at once, works off this path and never throws.
  void _reportNavRoute({int? etaSeconds}) {
    if (_zone || widget.tripId <= 0 || _routePts.length < 2) return;
    NavRouteReporter.report(
      tripId: widget.tripId,
      leg: widget.toPickup ? 'pickup' : 'dropoff',
      points: _routePts,
      etaSeconds: etaSeconds,
      meters: _routeLenM > 0 ? _routeLenM.round() : null,
    );
  }

  /// The drive time of a whole set of steps, null when unknown.
  static int? _stepsEtaSecs(List<NavStep> steps) {
    var secs = 0;
    for (final s in steps) {
      secs += s.durationSeconds;
    }
    return secs > 0 ? secs : null;
  }

  Future<void> _loadRoute() async {
    if (_routePts.length >= 2) {
      if (_navProgress != null) {
        // Geometry + steps: complete without touching the network.
        await _drawRoute();
        await _drawDestPin();
        _updateManeuvers(_driverLatLng());
        _recomputeNavPhase();
        return;
      }
      // Geometry only: fill NavProgress/ETA in the background. The drawn
      // line is replaced inside the fetch only when the fresh geometry
      // really differs.
      unawaited(_fetchRoute(kind: _RouteFetchKind.backgroundFill));
      return;
    }
    await _fetchRoute(kind: _RouteFetchKind.initial);
  }

  /// The single route-request entry. One in flight ever ([_routeFetching]);
  /// reroutes additionally respect the 15 s cooldown and every response is
  /// checked against the [_rerouteSeq] it was launched with, so a stale
  /// answer can never overwrite a newer plan (a leg flip invalidates the
  /// request that was on the wire for the old destination).
  Future<void> _fetchRoute({
    required _RouteFetchKind kind,
    LatLng? origin,
  }) async {
    if (_routeFetching) return;
    if (kind == _RouteFetchKind.reroute) {
      final now = DateTime.now();
      final last = _lastRerouteAt;
      if (last != null &&
          now.difference(last).inSeconds < _rerouteCooldownSecs) {
        return;
      }
      _lastRerouteAt = now;
    }
    final seq = ++_rerouteSeq;
    _routeFetching = true;
    if (kind == _RouteFetchKind.reroute) {
      _rerouting = true;
      _recomputeNavPhase();
    }
    try {
      final o = origin ?? _driverLatLng();
      // The stop is the leg's end until the driver leaves it (_dest); a
      // waypoint only when nothing else covers it.
      final stop = _routeStop;
      final result = await DirectionsService(ApiKeys.webServices).getRoute(
        origin: o,
        destination: _dest,
        waypoints: stop == null ? null : [stop],
        // The app's locale, so maneuver instructions ("Take exit 67B…")
        // come back in the driver's language.
        language: Localizations.localeOf(context).languageCode,
        // Reroutes take the fast lane (user report 2026-09-19, "tarda
        // mucho en redireccionar"): Mapbox alone, 5 s cap — the normal
        // race waits for all three providers (up to 8 s) even when one
        // answered long ago. Initial/retry/backgroundFill keep the race.
        fast: kind == _RouteFetchKind.reroute,
        // …and leaving the way the car is going (2026-12-11), never from
        // behind it.
        originHeadingDeg: kind == _RouteFetchKind.reroute &&
                _speedMps >= NavOffRoute.minSpeedMps
            ? _courseDeg
            : null,
        // Google's road choice with live traffic, drawn by Mapbox (owner
        // 2026-12-15). Trips only: a zone drive never pays a Google call.
        trafficCorridor: !_zone,
      );
      if (!mounted || seq != _rerouteSeq) return;
      if (result == null || result.points.length < 2) {
        _onRouteFetchFailed();
        return;
      }
      // A background fill that takes ANOTHER road (Google's corridor,
      // 2026-12-15) replaces the line like a fresh plan — kept, the line
      // would show one street and the steps name another.
      await _onRouteFetchSucceeded(
          kind == _RouteFetchKind.backgroundFill &&
                  DirectionsService.routesDiverge(_routePts, result.points)
              ? _RouteFetchKind.retry
              : kind,
          result,
          o);
    } catch (e) {
      debugPrint('[Nav] route fetch failed: $e');
      if (!mounted || seq != _rerouteSeq) return;
      _onRouteFetchFailed();
    } finally {
      // A destination change bumped the seq and owns the flags now — a
      // stale fetch must not clear the guard of its successor.
      if (seq == _rerouteSeq) {
        _routeFetching = false;
        if (mounted && _rerouting) {
          _rerouting = false;
          _recomputeNavPhase();
        }
      }
    }
  }

  Future<void> _onRouteFetchSucceeded(
      _RouteFetchKind kind, RouteResult result, LatLng origin) async {
    _offlineRetryTimer?.cancel();
    _offlineRetryAttempt = 0;
    _routeError = false;
    // Every answer carries its own limits (and line): fill or reroute.
    _limits = result.speedLimits;
    switch (kind) {
      case _RouteFetchKind.backgroundFill:
        // The prefetched line stays unless the fresh geometry differs by
        // more than 5% — the driver never watches the route redraw itself
        // for no reason. Steps always land: they are what the fetch was for.
        _navProgress = NavProgress(result.steps);
        final newLen = _polylineLenM(result.points);
        if (_routeLenM <= 0 ||
            (newLen - _routeLenM).abs() > _routeLenM * 0.05) {
          _routePts = result.points;
          _trimS = 0; // fresh geometry restarts the erase cursor
          _routeLenM = newLen;
          await _drawRoute();
        }
        // Furniture lands ALWAYS (user report 2026-09-19, "me quitaste los
        // semaforos"): the dominant path — prefetched geometry, background
        // fill that returns the SAME route — never crossed the 5% gate, and
        // _fillSteps stays parked because the steps already arrived, so the
        // signs silently never drew.
        _setRouteFurniture(result.furniture, crossings: result.crossings);
        break;
      case _RouteFetchKind.reroute:
        // Atomic: state first, then ONE annotation update — the old line is
        // replaced, never doubled, and it stays up for the whole fetch.
        _routePts = result.points;
        _trimS = 0; // fresh geometry restarts the erase cursor
        _routeLenM = _polylineLenM(result.points);
        _navProgress = NavProgress(result.steps);
        await _drawRoute();
        await _drawDestPin();
        _setRouteFurniture(result.furniture, crossings: result.crossings);
        break;
      case _RouteFetchKind.initial:
      case _RouteFetchKind.retry:
        _routePts = result.points;
        _trimS = 0; // fresh geometry restarts the erase cursor
        _routeLenM = _polylineLenM(result.points);
        _navProgress = NavProgress(result.steps);
        await _drawRoute();
        await _drawDestPin();
        _setRouteFurniture(result.furniture, crossings: result.crossings);
        break;
    }
    if (!mounted) return;
    if (kind != _RouteFetchKind.backgroundFill) _evitarNewPlan();
    _reportNavRoute(etaSeconds: result.durationSeconds);
    _offlineKeepRoute = false;
    // A fresh line starts under the car: the arrow rides it again.
    _offRouteDetached = false;
    _placeArrowOnRoute();
    // A race won by Google/OSRM arrives with EMPTY steps — the bar would
    // read "Follow the route" forever (user report 2026-09-17). Fill the
    // maneuvers from Mapbox in the background, once per plan.
    if (_navProgress == null || !_navProgress!.hasSteps) {
      unawaited(_fillSteps(origin));
    }
    _updateManeuvers(origin);
    _recomputeNavPhase();
    // A parked driver re-aims at the fresh geometry too — the tangent of a
    // rerouted line can point somewhere new entirely (one deterministic aim
    // when the plan changes, not the stoplight pre-rotation).
    if (_speedMps < 1.0) {
      final h = _routeHeadingFor(origin);
      if (h != null) {
        _dot.setBearing(h);
        _headingSetAt = origin;
      }
    }
    // Same rule as _onMapCreated: chase pose, never a top-down fit — the
    // bounds fit belongs to the overview toggle (user spec 2026-09-16). A
    // reroute GLIDES into the new pose (user spec: "redireccionando rapido
    // y fluido") — a hard camera cut mid-drive reads as the map glitching.
    if (_overview) {
      await _fitRouteOnce();
    } else if (kind == _RouteFetchKind.reroute) {
      unawaited(_flyToChasePose(600));
    } else {
      _snapToChasePose();
    }
    if (!mounted) return;
    // This answer's incidents on the line drawn (owner 2026-12-14) — a new
    // plan dropped any question and old route above.
    _setRouteIncidents(result.incidents,
        sameLine: identical(_routePts, result.points));
    _setRouteTraffic(result.traffic);
  }

  /// A dead network is two different problems: with a line on the map the
  /// driver keeps navigating on it (offline pill, quiet 5/15/30 s retries);
  /// with nothing drawn there is no navigation without it — routeError.
  void _onRouteFetchFailed() {
    if (_routePts.length >= 2) {
      _offlineKeepRoute = true;
      _recomputeNavPhase();
      _armOfflineRetry();
    } else {
      _routeError = true;
      _recomputeNavPhase();
    }
  }

  void _armOfflineRetry() {
    _offlineRetryTimer?.cancel();
    final idx = _offlineRetryAttempt.clamp(0, _offlineBackoff.length - 1);
    _offlineRetryAttempt++;
    _offlineRetryTimer = Timer(_offlineBackoff[idx], () {
      if (!mounted) return;
      unawaited(_fetchRoute(kind: _RouteFetchKind.retry));
    });
  }

  void _retryRouteFetch() {
    HapticService.lightImpact();
    _routeError = false;
    _recomputeNavPhase(); // back to initializing while the request flies
    unawaited(_fetchRoute(kind: _RouteFetchKind.retry));
  }

  void _retryGps() {
    HapticService.lightImpact();
    unawaited(_gps?.stop());
    _gps = null;
    _gpsDown = false;
    _recomputeNavPhase();
    _startGps(); // fresh stream, fresh 6 s grace window
  }

  Future<void> _openLocationSettings() async {
    HapticService.lightImpact();
    try {
      await Geolocator.openLocationSettings();
    } catch (e) {
      debugPrint('[Nav] openLocationSettings failed: $e');
    }
  }

  /// The destination moved (leg flip or a mid-trip change): every product
  /// of the old plan is invalidated, the in-flight request is orphaned via
  /// the seq token, and the line comes off the map until the new one lands.
  /// A prefetch that still ends at the NEW destination is reused — the leg
  /// flip is exactly that case (the parent's pickup→dropoff geometry).
  void _onDestinationChanged() {
    _rerouteSeq++;
    _routeFetching = false;
    _rerouting = false;
    _lastRerouteAt = null;
    _offRouteSince = null;
    _offRouteDetached = false;
    _limits = SpeedLimits.empty;
    _speedLimitMph = null;
    _follower.leaveRoute();
    _navProgress = null;
    _navArrived = false;
    _navApproaching = false;
    _arriveHits = 0;
    _headingSetAt = null; // the new leg re-anchors the heading freeze
    _offlineRetryTimer?.cancel();
    _offlineRetryAttempt = 0;
    _offlineKeepRoute = false;
    _routeError = false;
    _roadLock.reset();
    _routePts = [];
    _trimS = 0; // leg flip: the erase cursor starts over with the new plan
    _routeLenM = 0;
    unawaited(_clearFurniture()); // and the signs of the old leg go with it
    // …and its incidents, the question and the old route kept for it.
    _evitarNewPlan();
    _setRouteIncidents(const [], sameLine: true);
    _setRouteTraffic(NavRouteTraffic.empty);
    unawaited(_clearRouteAnnotation());
    unawaited(_drawDestPin());
    _recomputeNavPhase();
    _seedPrefetchedRoute();
    // The minutes of whichever seed lands, for the panel's copy of the line.
    int? seedEta = _routePts.length >= 2
        ? _stepsEtaSecs(widget.prefetchedSteps)
        : null;
    // The next leg's geometry, fetched while driving the last one, starts
    // where the car is now: the new line is there at once.
    final next = _nextLegPts;
    var seededSteps = false;
    if (_routePts.length < 2 &&
        next.length >= 2 &&
        RouteSplice.haversineM(next.last, _dest) <= _prefetchDestMaxM &&
        RouteSplice.haversineM(next.first, _driverLatLng()) <= 300) {
      _routePts = List.of(next);
      _routeLenM = _polylineLenM(_routePts);
      seedEta = null;
      // …and its turns, minutes, speed limits and signs (owner 2026-12-12,
      // "hay como un delay para que empiece la navegación hacia el
      // dropoff"): the prefetch already carried them, but only the line was
      // kept, so the guide, the ETA and the limit waited on a fresh fetch
      // after every pickup.
      final nr = _nextLegRoute;
      if (nr != null && identical(nr.points, next)) {
        _limits = nr.speedLimits;
        seedEta = nr.durationSeconds;
        if (nr.steps.isNotEmpty) {
          _navProgress = NavProgress(nr.steps);
          seededSteps = true;
        }
        _setRouteFurniture(nr.furniture, crossings: nr.crossings);
        _setRouteIncidents(nr.incidents, sameLine: true);
        _setRouteTraffic(nr.traffic);
      }
    }
    _drawOnNext = true;
    if (_routePts.length >= 2) unawaited(_drawRoute());
    // The new leg's line reaches the panel at once (the fetch that may
    // follow reports again only if it changes it).
    _reportNavRoute(etaSeconds: seedEta);
    if (seededSteps) {
      _placeArrowOnRoute();
      _updateManeuvers(_driverLatLng());
      _recomputeNavPhase();
      // Live traffic from where the car really is, behind the scenes: the
      // prefetch was asked when the driver set off for the pickup.
      unawaited(_fetchRoute(kind: _RouteFetchKind.backgroundFill));
    } else {
      unawaited(_loadRoute());
    }
    unawaited(_loadNextLeg(afterDrawOn: true));
  }

  /// Arc-length of [proj] (projected on segment [seg]) along [pts] from the
  /// route start — the coordinate the trim cursor is measured in.
  double _routeSOf(List<LatLng> pts, int seg, LatLng proj) {
    var s = 0.0;
    for (var i = 0; i < seg; i++) {
      s += RouteSplice.haversineM(pts[i], pts[i + 1]);
    }
    return s + RouteSplice.haversineM(pts[seg], proj);
  }

  /// Distance left to the destination measured ALONG the route polyline
  /// (user report: "no marca los minutos y millas correctamente") — the
  /// crow-fly to the next maneuver undercounts every curve and lies
  /// outright on cloverleaf ramps. 0 when there is no route to measure on.
  double _remainingRouteMeters(LatLng from) {
    final pts = _routePts;
    if (pts.length < 2 || _routeLenM <= 0) return 0;
    final seg = RouteSplice.closestSegmentIndex(pts, from);
    final proj = RouteSplice.projectOnSegment(from, pts[seg], pts[seg + 1]);
    return (_routeLenM - _routeSOf(pts, seg, proj)).clamp(0.0, _routeLenM);
  }

  // ── The turn marker: chevrons running inside the gold line ──────────

  /// Starts the chevrons when a maneuver is under 90 m ahead and keeps
  /// them until the car is through it — the bar itself moves on to the next
  /// maneuver ~25 m before the corner.
  void _syncChevrons(NavProgress nav, NavStep? cur, double toManeuverM) {
    if (kIsWeb) return;
    final latched = _chevStep;
    if (latched != null &&
        nav.steps.contains(latched) &&
        _trimS < _chevS + NavTurnChevrons.afterM - 3 &&
        _trimS > _chevS - 140) {
      return; // still going through it
    }
    final want = cur != null &&
        !_overview &&
        _routeLine.isShown &&
        cur.maneuverType != 'arrive' &&
        cur.maneuverType != 'depart' &&
        toManeuverM <= 90;
    if (!want) {
      _stopChevrons();
      return;
    }
    if (!identical(cur, latched)) {
      final hit = _drawnRoute.project(cur.location);
      if (hit == null || hit.distM > 30) {
        _stopChevrons();
        return;
      }
      _chevStep = cur;
      _chevS = hit.rawS;
    }
    _chevTimer ??= Timer.periodic(
        const Duration(milliseconds: 80), (_) => _chevTick());
  }

  void _chevTick() {
    final m = _map;
    if (m == null || !mounted || _overview || !_routeLine.isShown) {
      _stopChevrons();
      return;
    }
    final from = math.max(_chevS - NavTurnChevrons.beforeM, _trimS + 7);
    var to = _chevS + NavTurnChevrons.afterM;
    final end = _drawEndS;
    if (end != null && end < to) to = end;
    if (from >= to - 3) {
      _stopChevrons();
      return;
    }
    unawaited(_chev.show(
      m,
      NavTurnChevrons.marks(
          _drawnSlice(from, to), _chevClock.elapsedMicroseconds / 1e6),
      _routeLine.layerId,
    ));
  }

  void _stopChevrons() {
    _chevTimer?.cancel();
    _chevTimer = null;
    _chevStep = null;
    final m = _map;
    if (m != null && _chev.isShown) unawaited(_chev.clear(m));
  }

  /// Eats the route line behind [pos]: splices the polyline from the
  /// driver's projection forward and rewrites only the remainder.
  /// Forward-only — the cursor never steps back, so GPS noise never
  /// regrows the line ("se va borrando al mismo tiempo, sin errores").
  void _trimRouteTo(LatLng pos) {
    final pts = _routePts;
    if (pts.length < 2 || _overview) return;
    if (!kIsWeb && !_routeLine.isShown) return;
    final now = DateTime.now();
    // ~4 writes/s (was 400 ms): the eaten edge stays under the arrow
    // (owner 2026-12-14, "la distancia recorrida la línea se borra").
    if (now.difference(_lastTrimAt).inMilliseconds < 250) return;
    final drawOn = _drawOnUntil;
    if (drawOn != null && now.isBefore(drawOn)) return;
    // On the DRAWN (rounded) line, in the raw route's metres.
    final hit = _drawnRoute.project(pos);
    if (hit == null) return; // a route too short to draw a curve
    final s = hit.rawS;
    final off = hit.distM;
    // Gates (user report 2026-09-25, "los semaforos solo salen cerca del
    // carro"): an off-line fix, or a self-crossing street where the car is
    // closest to a segment far ALONG the route, used to drag the cursor
    // hundreds of metres forward in one tick — every sign between the true
    // position and the leap point was permanently eaten, so top-down only
    // showed furniture right where the arrow was about to pass.
    if (off > 40) return; // fix off the line
    if (s - _trimS > 150) return; // self-crossing leap: never skip ahead
    if (s < _trimS - 2) return; // backward jitter: keep the longer line
    if (s - _trimS < 1.0) return; // sub-metre forward: not worth a write
    _trimS = s;
    _lastTrimAt = now;
    unawaited(_replaceRouteGeometry(_drawnSlice(s, _drawEndS)));
    // The signs are eaten with the line: what the driver already passed
    // disappears with the stretch of road behind him.
    final passed = _furniture.where((e) => e.s < _trimS - 5).toList();
    if (passed.isNotEmpty) {
      _furniture.removeWhere((e) => e.s < _trimS - 5);
      final mgr = _signMgr;
      for (final sign in passed) {
        final a = sign.annot;
        sign.annot = null;
        if (a != null && mgr != null) {
          unawaited(mgr.delete(a).catchError((Object _) {}));
        }
      }
    }
    _hazards.trimTo(pts, _trimS);
  }

  /// Geometry-only rewrite of the drawn line (native annotation or web).
  /// Route REPLACEMENTS (load/reroute/leg-flip) go through _drawRoute and
  /// reset the trim cursor; this is only the erase.
  Future<void> _replaceRouteGeometry(List<LatLng> pts) async {
    if (kIsWeb) {
      _webMap?.setPolyline(
        'navRoute',
        [for (final p in pts) (lng: p.longitude, lat: p.latitude)],
        color: '#E8C547',
        // Same as native (owner 2026-12-14: thicker).
        width: 8.5,
      );
      return;
    }
    final m = _map;
    if (m == null || !_routeLine.isShown) return;
    if (pts.length < 2) {
      await _clearRouteAnnotation();
      return;
    }
    await _routeLine.set(m, pts);
    unawaited(_syncTraffic());
  }

  /// Swap the traffic-light / stop-sign set for the current route: each
  /// sign's arc-length is measured once so the trim cursor can eat the ones
  /// the driver passes, exactly like the line behind him.
  void _setRouteFurniture(List<NavFurniture> furniture,
      {List<LatLng> crossings = const []}) {
    _routeCrossings = crossings;
    unawaited(_clearFurniture());
    // Where the route crosses other roads, as arc-lengths on the drawn line.
    final cs = <double>[];
    if (_routePts.length >= 2) {
      for (final c in crossings) {
        final snapped = _snapFurniture((at: c, isStopSign: false));
        if (snapped != null &&
            RouteSplice.haversineM(snapped.f.at, c) <= 15) {
          cs.add(snapped.s);
        }
      }
    }
    cs.sort();
    _crossingS = cs;
    final signs = <_NavSign>[];
    if (_routePts.length >= 2) {
      for (final f in furniture) {
        final snapped = _snapFurniture(f);
        if (snapped != null) signs.add(_NavSign(s: snapped.s, f: snapped.f));
      }
    }
    _furniture = signs;
    unawaited(_drawFurniture());
    _tileSignsSeq++;
    unawaited(_mergeTileSigns());
  }

  /// Sequence token for [_mergeTileSigns]: a tile read must never land on
  /// a route that has since been replaced (reroute / leg flip).
  int _tileSignsSeq = 0;
  bool _tileSignsBusy = false;
  // The route's intersections as arc-lengths (Mapbox steps). Empty = not
  // known yet: no tile sign is taken on faith without them.
  List<double> _crossingS = const [];
  DateTime _lastTileSignsAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// How far off the drawn line a tile sign may sit and still be the
  /// route's own: the node is ON the road the car drives. The stop of a
  /// side street sits on that street, metres off the line (5.6 m on Pelham
  /// Pkwy), and a crossing's lights on the other carriageway ~19 m off.
  static const double _kSignOnRouteM = 4.0;

  /// Lights and stops the map's tiles carry (owner 2026-11-02: "los
  /// semáforos no aparecen en el lugar exacto donde están y tampoco los
  /// stops"): read from the tiles already loaded around the car (Mapbox
  /// Streets `road` points — the OSM nodes themselves), kept only when they
  /// sit on the route ahead, deduped at ~30 m against the whole set in route
  /// order. Re-read every few seconds as new tiles come in.
  Future<void> _mergeTileSigns() async {
    final map = _map;
    if (kIsWeb ||
        map == null ||
        !_mapMounted ||
        _tileSignsBusy ||
        _routePts.length < 2 ||
        _crossingS.isEmpty) {
      return;
    }
    _tileSignsBusy = true;
    _lastTileSignsAt = DateTime.now();
    final seq = _tileSignsSeq;
    try {
      final feats = await map.querySourceFeatures(
        'composite',
        mapbox.SourceQueryOptions(
          sourceLayerIds: ['road'],
          filter: '["in", ["get", "class"], '
              '["literal", ["traffic_signals", "stop_sign"]]]',
        ),
      );
      if (!mounted || seq != _tileSignsSeq) return;
      final fresh = <_NavSign>[];
      for (final f in DirectionsService.parseTileSigns(
          feats.map((q) => q?.queriedFeature.feature))) {
        final snapped = _snapFurniture(f);
        if (snapped == null) continue;
        if (RouteSplice.haversineM(snapped.f.at, f.at) > _kSignOnRouteM) {
          continue; // a side street's sign, or the other carriageway's
        }
        if (snapped.s < _trimS - 5) continue; // already behind the car
        // At a crossing or on its near approach, in the driver's direction;
        // the far approach's stop is for oncoming traffic.
        if (!DirectionsService.signAtCrossing(snapped.s, _crossingS)) {
          continue;
        }
        fresh.add(_NavSign(s: snapped.s, f: snapped.f));
      }
      // Route order, lights first on a tie: the near approach's node wins
      // the corner, the far approach's (oncoming traffic) is the dupe.
      fresh.sort((a, b) {
        final c = a.s.compareTo(b.s);
        if (c != 0) return c;
        return (a.f.isStopSign ? 1 : 0) - (b.f.isStopSign ? 1 : 0);
      });
      var added = false;
      for (final sign in fresh) {
        final dup = _furniture
            .any((e) => RouteSplice.haversineM(e.f.at, sign.f.at) < 30);
        if (dup) continue;
        _furniture.add(sign);
        added = true;
      }
      if (added) unawaited(_drawFurniture());
    } catch (e) {
      debugPrint('[Nav] tile signs read failed: $e');
    } finally {
      _tileSignsBusy = false;
    }
  }

  /// Snap a sign onto the DRAWN line (user report 2026-09-23, "los
  /// semaforos no aparecen en el lugar correcto"): the furniture coords
  /// ride Mapbox intersections, but the drawn geometry can be the prefetch
  /// or a Google/OSRM line (provider race) — an icon anchored to the raw
  /// intersection sits visibly off the road at chase zoom. The projected
  /// point lies exactly on the line the driver sees, in chase AND top-down.
  /// Past 30 m off the line the sign belongs to a different path: dropped.
  ({double s, NavFurniture f})? _snapFurniture(NavFurniture f) {
    final pts = _routePts;
    final seg = RouteSplice.closestSegmentIndex(pts, f.at);
    final proj = RouteSplice.projectOnSegment(f.at, pts[seg], pts[seg + 1]);
    if (RouteSplice.haversineM(proj, f.at) > 30) return null;
    return (
      s: _routeSOf(pts, seg, proj),
      f: (at: proj, isStopSign: f.isStopSign),
    );
  }

  Future<void> _clearFurniture() async {
    // Detach the list BEFORE the first await (user report 2026-09-25,
    // "semaforos duplicados"): the old code ended with `_furniture = []`
    // AFTER the per-sign delete awaits — a concurrent _setRouteFurniture had
    // already swapped the new set in by then, so the wipe clobbered the new
    // handles, the icons stayed on the map orphaned, and every later clear
    // iterated an empty list.
    final old = _furniture;
    _furniture = [];
    final mgr = _signMgr;
    for (final sign in old) {
      final a = sign.annot;
      sign.annot = null;
      if (a != null && mgr != null) {
        try {
          await mgr.delete(a);
        } catch (_) {}
      }
    }
  }

  Future<void> _drawFurniture() async {
    if (kIsWeb) return;
    final mgr = _signMgr;
    if (mgr == null || !mounted) return;
    for (final sign in _furniture) {
      if (sign.annot != null) continue;
      final bytes = sign.f.isStopSign
          ? (_stopBytes ??= await _renderStopSignBytes())
          : (_signalBytes ??= await _renderTrafficLightBytes());
      if (!mounted || _signMgr != mgr) return;
      if (bytes == null) continue; // the raster failed; the next draw retries
      try {
        sign.annot = await mgr.create(mapbox.PointAnnotationOptions(
          geometry: mapbox.Point(
              coordinates:
                  mapbox.Position(sign.f.at.longitude, sign.f.at.latitude)),
          image: bytes,
          // Rasterised at the device's own pixel ratio (the plugin reads
          // the bytes at device scale): at 1.0 the badge is its 38×42 pt,
          // sharp (owner 2026-12-14).
          iconSize: 1.0,
          // Standing ON its corner (owner 2026-11-02, "no aparecen en el
          // lugar exacto"): centred, the lower half of the upright icon
          // covered the road before the crossing and, in the tilted chase,
          // read as a light some metres short of it.
          iconAnchor: mapbox.IconAnchor.BOTTOM,
        ));
      } catch (e) {
        debugPrint('[Nav] sign create failed: $e');
        return; // surface died mid-draw — the next setup recreates
      }
    }
  }

  /// The device's pixel ratio for a sign raster (read once per raster,
  /// outside build — maybeOf, regla #26).
  double get _signPixelRatio =>
      MediaQuery.maybeDevicePixelRatioOf(context) ?? 3.0;

  /// The traffic light badge (owner 2026-12-14, "el logo del semáforo me
  /// gustó"): navy disc, white ring, a dark body with three lens lamps,
  /// standing on its white point. Null when the raster failed.
  Future<Uint8List?> _renderTrafficLightBytes() =>
      NavSignBadge.rasterize(stop: false, pixelRatio: _signPixelRatio);

  /// The stop badge: the same disc with the red octagon and STOP in
  /// Inter 900. Null when the raster failed.
  Future<Uint8List?> _renderStopSignBytes() async {
    final ratio = _signPixelRatio;
    TextStyle? face;
    try {
      face = GoogleFonts.inter(fontWeight: FontWeight.w900);
      await GoogleFonts.pendingFonts([face])
          .timeout(const Duration(seconds: 2));
    } catch (e) {
      // Offline first run: the platform's black weight reads the same.
      debugPrint('[Nav] stop sign font not loaded: $e');
      face = null;
    }
    if (!mounted) return null;
    return NavSignBadge.rasterize(
        stop: true, pixelRatio: ratio, stopTextStyle: face);
  }

  Future<void> _clearRouteAnnotation() async {
    final m = _map;
    if (m == null) {
      _routeLine.forget();
      _traffic.forget();
      return;
    }
    await _routeLine.hide(m);
    await _traffic.clear(m);
  }

  Future<void> _drawRoute() async {
    if (kIsWeb) {
      final web = _webMap;
      if (web != null && _routePts.length >= 2) {
        web.setPolyline(
          'navRoute',
          [for (final p in _routePts) (lng: p.longitude, lat: p.latitude)],
          color: '#E8C547',
          // Same as native (owner 2026-12-14: thicker).
          width: 8.5,
        );
      }
      return;
    }
    final m = _map;
    if (m == null || _polyMgr == null) return;
    if (!_routeLine.isShown && _drawOnNext && _routePts.length >= 2) {
      _drawOnNext = false;
      await _drawOnRoute(m);
      return;
    }
    final pts = _drawnSlice(0, _drawEndS);
    if (pts.length < 2) return;
    // False before the style has loaded: onStyleLoaded draws it again.
    await _routeLine.set(m, pts);
    unawaited(_syncTraffic(force: true));
  }

  /// The route as drawn: its corners rounded on the very curve the arrow
  /// rides (owner 2026-12-14, drawing 6dK7Fr3QhmqTdpcF6dg4Yg: "la línea
  /// dorada dibuja esa misma curva") — the follower's own [FilletedRoute],
  /// one computation, one geometry, so the arrow is always ON the line.
  FilletedRoute get _drawnRoute {
    _syncFollowerRoute();
    return _follower.route;
  }

  /// The drawn line between raw-route arc lengths [from] and [to] (null =
  /// to the end) — the units the trim, the tail cut and the signs use. A
  /// route too short to round falls back to the raw line.
  List<LatLng> _drawnSlice(double from, double? to) {
    final r = _drawnRoute;
    if (!r.isEmpty) {
      final pts = r.sliceRaw(from, to);
      if (pts.length >= 2) return pts;
    }
    if (from <= 0 && to == null) return _routePts;
    return DestBuilding.slice(_routePts, from, to);
  }

  /// The first [meters] of [pts], the last point interpolated.
  static List<LatLng> _prefixOf(List<LatLng> pts, double meters) {
    final out = <LatLng>[pts.first];
    var acc = 0.0;
    for (var i = 1; i < pts.length; i++) {
      final seg = RouteSplice.haversineM(pts[i - 1], pts[i]);
      if (acc + seg >= meters) {
        final f = seg <= 0 ? 0.0 : ((meters - acc) / seg).clamp(0.0, 1.0);
        out.add(LatLng(
          pts[i - 1].latitude + (pts[i].latitude - pts[i - 1].latitude) * f,
          pts[i - 1].longitude + (pts[i].longitude - pts[i - 1].longitude) * f,
        ));
        return out;
      }
      acc += seg;
      out.add(pts[i]);
    }
    return out;
  }

  /// The new leg's line grows out from the car along the road (ease in-out,
  /// 1.4 s), then the full line is written once more so the last frame —
  /// the one most likely to be dropped — always lands.
  Future<void> _drawOnRoute(mapbox.MapboxMap m) async {
    final pts = List.of(_drawnSlice(0, _drawEndS));
    final total = _polylineLenM(pts);
    if (pts.length < 2 || total <= 0) return;
    if (!await _routeLine.set(m, _prefixOf(pts, math.min(2.0, total)))) {
      return;
    }
    final start = DateTime.now();
    _drawOnUntil = start.add(const Duration(milliseconds: _drawOnMs + 200));
    _drawOnTimer?.cancel();
    _drawOnTimer = Timer.periodic(const Duration(milliseconds: 40), (t) {
      if (!mounted || !_routeLine.isShown || !identical(m, _map)) {
        t.cancel();
        return;
      }
      final f = (DateTime.now().difference(start).inMilliseconds / _drawOnMs)
          .clamp(0.0, 1.0);
      if (f >= 1.0) {
        t.cancel();
        _drawOnUntil = null;
        unawaited(_drawRoute());
        return;
      }
      // Coalesced inside: a slow write never queues frames.
      unawaited(_routeLine.set(m,
          _prefixOf(pts, math.max(2.0, total * Curves.easeInOut.transform(f)))));
    });
  }

  /// Where the stretch after this one ends — none on the last leg.
  LatLng? get _nextLegEnd {
    if (widget.toPickup) {
      final stop = widget.stopDone ? null : widget.stopLatLng;
      return stop ?? widget.dropoffLatLng;
    }
    return _stopLeg ? widget.dropoffLatLng : null;
  }

  Future<void> _clearNextLeg() async {
    final annot = _nextLegAnnot;
    _nextLegAnnot = null;
    final mgr = _polyMgr;
    if (annot != null && mgr != null) {
      try {
        await mgr.delete(annot);
      } catch (_) {}
    }
  }

  /// Fetches and draws the next leg in faded gold. After a leg flip it
  /// waits for the new line to draw itself, then fades in.
  Future<void> _loadNextLeg({bool afterDrawOn = false}) async {
    final seq = ++_nextLegSeq;
    await _clearNextLeg();
    final end = _nextLegEnd;
    final from = _dest;
    if (end == null || kIsWeb) {
      _nextLegPts = [];
      _nextLegRoute = null;
      return;
    }
    RouteResult? result;
    try {
      result = await DirectionsService(ApiKeys.webServices).getRoute(
        origin: from,
        destination: end,
        language: Localizations.localeOf(context).languageCode,
      );
    } catch (e) {
      debugPrint('[Nav] next leg fetch failed: $e');
    }
    final pts = result?.points ?? const <LatLng>[];
    if (!mounted || seq != _nextLegSeq || pts.length < 2) return;
    _nextLegPts = pts;
    _nextLegRoute = result;
    if (afterDrawOn) {
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      if (!mounted || seq != _nextLegSeq) return;
    }
    final mgr = _polyMgr;
    // Its corners rounded like the line it becomes at the flip.
    final rounded = FilletedRoute.of(pts).points;
    final geom = safeLineString(rounded.length >= 2 ? rounded : pts);
    if (mgr == null || geom == null) return;
    try {
      // Fades in over ~0.8 s.
      final annot = await mgr.create(mapbox.PolylineAnnotationOptions(
        geometry: geom,
        lineColor: _gold.withAlpha(_nextLegAlpha).toARGB32(),
        lineWidth: 5.5,
        lineJoin: mapbox.LineJoin.ROUND,
        lineOpacity: 0.25,
      ));
      if (!mounted || seq != _nextLegSeq) {
        unawaited(mgr.delete(annot).catchError((Object _) {}));
        return;
      }
      _nextLegAnnot = annot;
      for (final o in const [0.5, 0.75, 1.0]) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        if (!mounted || seq != _nextLegSeq || _nextLegAnnot != annot) return;
        annot.lineOpacity = o;
        try {
          await mgr.update(annot);
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Looks for the building at [_dest] while it is on screen (every 2 s
  /// until found; the map only draws footprints from zoom 15, and only for
  /// tiles it has) and outlines it in gold. A new destination clears it.
  Future<void> _findDestBuilding() async {
    // A heat zone is a stretch of street, not an address: no building.
    if (_zone) return;
    final map = _map;
    final fill = _bldgFillMgr;
    final line = _bldgLineMgr;
    if (kIsWeb || map == null || fill == null || line == null) return;
    if (!_mapMounted || _bldgBusy) return;
    final dest = _dest;
    if (_bldgFor != dest) {
      _bldgFor = dest;
      _bldgDone = false;
      unawaited(fill.deleteAll().catchError((Object _) {}));
      unawaited(line.deleteAll().catchError((Object _) {}));
      // The old leg's raised building goes with it.
      if (_bldg3d.isShown) unawaited(_bldg3d.clear(map));
    }
    if (_bldgDone) return;
    final now = DateTime.now();
    if (now.difference(_bldgLastTry) < const Duration(seconds: 2)) return;
    if (!_overview && RouteSplice.haversineM(_driverLatLng(), dest) > 1500) {
      return;
    }
    final size = MediaQuery.maybeSizeOf(context);
    if (size == null) return;
    _bldgBusy = true;
    _bldgLastTry = now;
    try {
      final layers = _buildingLayerIds ??= [
        for (final l in await map.style.getStyleLayers())
          if (l != null && l.type == 'fill' && l.id.startsWith('building'))
            l.id,
      ];
      if (layers.isEmpty) return;
      final px = await map.pixelForCoordinate(mapbox.Point(
          coordinates: mapbox.Position(dest.longitude, dest.latitude)));
      if (!(px.x >= 0 && px.y >= 0 && px.x <= size.width && px.y <= size.height)) {
        return;
      }
      const r = 40.0;
      final feats = await map.queryRenderedFeatures(
        mapbox.RenderedQueryGeometry.fromScreenBox(mapbox.ScreenBox(
          min: mapbox.ScreenCoordinate(x: px.x - r, y: px.y - r),
          max: mapbox.ScreenCoordinate(x: px.x + r, y: px.y + r),
        )),
        mapbox.RenderedQueryOptions(layerIds: layers, filter: null),
      );
      if (!mounted || _bldgFor != dest || !identical(fill, _bldgFillMgr)) {
        return;
      }
      final picked = DestBuilding.pickWithHeight(
          feats.map((f) => f?.queriedFeature.feature), dest);
      if (picked == null) return; // its tiles may still be on the way
      final rings = picked.rings;
      // A retry after a failed create starts clean.
      await fill.deleteAll();
      await line.deleteAll();
      // Raised in 3D under the route line, rising the first time; the flat
      // outline only when the style refuses it.
      final raised = await _bldg3d.show(
        map,
        rings,
        height: picked.height,
        minHeight: picked.minHeight,
        rise: _bldgRisenFor != dest,
        low: _overview,
        below: [_routeLine.layerId, ...GradientRouteLine.aboveLayers],
      );
      if (!mounted || _bldgFor != dest || !identical(fill, _bldgFillMgr)) {
        return;
      }
      if (raised) {
        _bldgRisenFor = dest;
        _bldgDone = true;
        return;
      }
      for (final ring in rings) {
        final pos = [
          for (final p in ring) mapbox.Position(p.longitude, p.latitude),
        ];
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
      }
      _bldgDone = true;
    } catch (e) {
      // A reloaded style may have renamed its layers: list them again.
      _buildingLayerIds = null;
      debugPrint('[Nav] destination building failed: $e');
    } finally {
      _bldgBusy = false;
    }
  }

  /// Measures [_tailCutS] for the line on the map, once the route's last
  /// [_kTailCutM] is on screen at a zoom where the map draws buildings
  /// (15+), and redraws the line ending there.
  Future<void> _cutRouteTail() async {
    final map = _map;
    final pts = _routePts;
    if (kIsWeb || map == null || !_mapMounted || _tailBusy) return;
    if (pts.length < 2 || identical(_tailCutFor, pts)) return;
    final now = DateTime.now();
    if (now.difference(_tailLastTry) < const Duration(seconds: 2)) return;
    if (!_overview && RouteSplice.haversineM(_driverLatLng(), _dest) > 1500) {
      return;
    }
    final size = MediaQuery.maybeSizeOf(context);
    if (size == null) return;
    _tailBusy = true;
    _tailLastTry = now;
    try {
      final layers = _buildingLayerIds ??= [
        for (final l in await map.style.getStyleLayers())
          if (l != null && l.type == 'fill' && l.id.startsWith('building'))
            l.id,
      ];
      if (layers.isEmpty) {
        _tailCutFor = pts; // no buildings drawn: nothing to stay off
        return;
      }
      final cam = await map.getCameraState();
      if (cam.zoom < 15) return;
      final total = DestBuilding.lengthM(pts);
      final tail = <LatLng>[
        for (var m = math.max(0.0, total - _kTailCutM); m < total; m += 15)
          DestBuilding.pointAt(pts, m)!,
        pts.last,
      ];
      final px = await map.pixelsForCoordinates([
        for (final p in tail)
          mapbox.Point(coordinates: mapbox.Position(p.longitude, p.latitude)),
      ]);
      bool onScreen(mapbox.ScreenCoordinate? c) =>
          c != null &&
          c.x >= 0 &&
          c.y >= 0 &&
          c.x <= size.width &&
          c.y <= size.height;
      if (px.length != tail.length || !px.every(onScreen)) return;
      final xs = [for (final c in px) c!.x];
      final ys = [for (final c in px) c!.y];
      const pad = 24.0;
      final feats = await map.queryRenderedFeatures(
        mapbox.RenderedQueryGeometry.fromScreenBox(mapbox.ScreenBox(
          min: mapbox.ScreenCoordinate(
              x: xs.reduce(math.min) - pad, y: ys.reduce(math.min) - pad),
          max: mapbox.ScreenCoordinate(
              x: xs.reduce(math.max) + pad, y: ys.reduce(math.max) + pad),
        )),
        mapbox.RenderedQueryOptions(layerIds: layers, filter: null),
      );
      if (!mounted || !identical(pts, _routePts)) return;
      final footprints = DestBuilding.footprints(
          feats.map((f) => f?.queriedFeature.feature));
      // Measured on the line as DRAWN — a rounded corner cuts inside the
      // bend and may near a corner building the raw line cleared — then
      // brought back to the raw route's metres every cut is kept in.
      final drawn = _drawnRoute;
      if (drawn.isEmpty) {
        _tailCutS =
            DestBuilding.tailCutS(pts, footprints, tailM: _kTailCutM);
      } else {
        final cut = DestBuilding.tailCutS(drawn.points, footprints,
            tailM: _kTailCutM);
        _tailCutS = cut == null ? null : drawn.rawSAtLineM(cut);
      }
      _tailCutFor = pts;
      final end = _tailCutS;
      if (end != null && _routeLine.isShown && _drawOnUntil == null) {
        await _replaceRouteGeometry(_drawnSlice(_trimS, end));
      }
      // The stop ring moves to where the line now ends.
      if (end != null) unawaited(_drawDestPin());
    } catch (e) {
      _buildingLayerIds = null;
      debugPrint('[Nav] route tail cut failed: $e');
    } finally {
      _tailBusy = false;
    }
  }

  /// Where the driver stops: the end of the DRAWN line — on the street,
  /// short of the building (owner 2026-11-04: "la línea no debe tocar la
  /// estructura sino donde se debe parar para recoger o dejar al rider").
  /// The address itself until a line exists.
  LatLng get _stopPoint {
    if (_routePts.length < 2) return _dest;
    final end = _drawEndS;
    if (end == null) return _routePts.last;
    // Where the DRAWN line ends (its corners rounded).
    return _drawnRoute.pointAtRaw(end) ??
        DestBuilding.pointAt(_routePts, end) ??
        _routePts.last;
  }

  Future<void> _drawDestPin() async {
    final mgr = _pointMgr;
    final stop = _stopPoint;
    final point = safePoint(stop.longitude, stop.latitude);
    if (mgr == null || point == null) return;
    final seq = ++_destPinSeq;
    final old = _destAnnot;
    _destAnnot = null;
    if (old != null) {
      try {
        await mgr.delete(old);
      } catch (_) {}
    }
    try {
      // The ring marks where the driver stops (owner 2026-11-04, Lyft):
      // at the pickup the ring alone — the gold pin is the rider, live
      // (_updateRiderAnnotation) — under a "Reservado" pill for a
      // reservation; at the dropoff the flag pin stands on it.
      final pin = await renderCircularPinBytes(
        icon: widget.toPickup ? CircularPinIcon.person : CircularPinIcon.flag,
        isPickup: widget.toPickup,
        radius: 32,
      );
      final badge = widget.pickupBadge;
      final Uint8List bytes;
      // A heat zone: the stop ring alone, like the pickup — nobody to flag.
      if (widget.toPickup || _zone) {
        final unit = (await (await ui.instantiateImageCodec(pin))
                .getNextFrame())
            .image
            .width
            .toDouble();
        bytes = badge != null
            ? await scheduledPickupMarker(badge, unit, pin)
            : await stopRingMarker(unit, pin);
      } else {
        bytes = await pinOnGround(pin);
      }
      if (!mounted || seq != _destPinSeq) return;
      final annot = await mgr.create(mapbox.PointAnnotationOptions(
        geometry: point,
        image: bytes,
        iconSize: 0.62,
        iconAnchor: mapbox.IconAnchor.CENTER,
      ));
      if (!mounted || seq != _destPinSeq) {
        // A newer draw owns the pin now — this one must not linger.
        unawaited(mgr.delete(annot).catchError((Object _) {}));
        return;
      }
      _destAnnot = annot;
    } catch (_) {}
    // The rider's pin waits at the address until a live fix moves it.
    unawaited(_updateRiderAnnotation());
    unawaited(_drawStopPin());
  }

  /// The stop rides the dropoff leg: flag pin at its coordinates. On the
  /// pickup leg (or with no stop) any existing pin comes down.
  Future<void> _drawStopPin() async {
    final mgr = _pointMgr;
    if (mgr == null) return;
    // On the stop leg the destination pin already marks it.
    final stop = _routeStop;
    if (stop == null) {
      final old = _stopAnnot;
      _stopAnnot = null;
      if (old != null) {
        try {
          await mgr.delete(old);
        } catch (_) {}
      }
      return;
    }
    final point = safePoint(stop.longitude, stop.latitude);
    if (point == null) return;
    if (_stopAnnot != null) {
      _stopAnnot!.geometry = point;
      try {
        await mgr.update(_stopAnnot!);
      } catch (_) {}
      return;
    }
    try {
      final bytes = await pinOnGround(await renderCircularPinBytes(
          icon: CircularPinIcon.flag, isPickup: false, radius: 32));
      if (!mounted) return;
      _stopAnnot = await mgr.create(mapbox.PointAnnotationOptions(
        geometry: point,
        image: bytes,
        iconSize: 0.62,
        iconAnchor: mapbox.IconAnchor.CENTER,
      ));
    } catch (_) {}
  }

  /// What the route overview frames: the line and the car on it. Only the
  /// line, with the old fixed +120 top inset, left the start of the route —
  /// where the car is — under the turn box (owner report 2026-11-04: "no se
  /// ve completa la ruta", and no arrow in the overview).
  List<LatLng> get _overviewPoints {
    final lat = _renderPos?.latitude ?? _dot.lat;
    final lng = _renderPos?.longitude ?? _dot.lng;
    // What is LEFT — from the car to where the line ends (rendered on the
    // real map 2026-11-04: the whole leg left the road ahead a corner of
    // the screen behind the stretch already driven).
    final ahead = DestBuilding.slice(_routePts, _trimS, _drawEndS);
    return [
      ...(ahead.length >= 2 ? ahead : _routePts)
          .where((p) => isValidLatLng(p.latitude, p.longitude)),
      if (isValidLatLng(lat, lng)) LatLng(lat!, lng!),
    ];
  }

  /// The overview's top and bottom insets: below the turn box with
  /// everything hanging from it, above the panel and the map buttons.
  ({double top, double bottom}) _overviewInsets(MediaQueryData media) {
    var top = media.padding.top + 120;
    final box = _topBarKey.currentContext?.findRenderObject();
    if (box is RenderBox && box.attached && box.hasSize) {
      top = math.max(
          top, box.localToGlobal(Offset(0, box.size.height)).dy + 28);
    }
    return (
      top: top,
      bottom: math.max(media.size.height * 0.30, _panelRestH + 24),
    );
  }

  /// The overview-toggle bounds fit (the only top-down view left, user spec
  /// 2026-09-16 — opening and route updates use _snapToChasePose instead).
  Future<void> _fitRouteOnce() async {
    if (_routePts.length < 2) return;
    if (kIsWeb) {
      _webMap?.fitBounds(
        [for (final p in _routePts) (lng: p.longitude, lat: p.latitude)],
        paddingTop: 120,
        paddingLeft: 48,
        paddingBottom: 220,
        paddingRight: 48,
      );
      return;
    }
    final map = _map;
    if (map == null) return;
    final media = MediaQuery.of(context);
    final coords = _overviewPoints
        .map((p) =>
            mapbox.Point(coordinates: mapbox.Position(p.longitude, p.latitude)))
        .toList();
    if (coords.isEmpty) return;
    final inset = _overviewInsets(media);
    final seq = _cameraActionGate.begin();
    try {
      final cam = await map.cameraForCoordinatesPadding(
        coords,
        mapbox.CameraOptions(pitch: 0, bearing: 0),
        mapbox.MbxEdgeInsets(
          top: inset.top,
          left: 48,
          bottom: inset.bottom,
          right: 48,
        ),
        null,
        null,
      );
      if (!mounted || !_cameraActionGate.isCurrent(seq)) return;
      // The overview toggle reuses this fit; chasing from it keeps follow on.
      await map.flyTo(cam, mapbox.MapAnimationOptions(duration: 900));
    } catch (e) {
      debugPrint('[Nav] route fit failed: $e');
    }
  }

  // ─────────────────────────────────────────────
  //  Per-frame: marker annotation + chase camera
  // ─────────────────────────────────────────────

  /// GoldLocationDot onTick — throttled (~30 fps), position changed.
  void _onDotTick() {
    final lat = _dot.lat;
    final lng = _dot.lng;
    if (lat != null && lng != null && _offRouteDetached) {
      // Off the line: the arrow is the car itself — not snapped, no route
      // aim, and the old line is not eaten behind a car that left it.
      _renderPos = LatLng(lat, lng);
    } else if (lat != null && lng != null) {
      // The road lock still reads the dot (its bearing rides the slow
      // aim); the drawn spot is the follower's when it has one — never
      // re-snapped to the polyline, which would pin it at the vertex again.
      final snapped = _snapToNavRoute(LatLng(lat, lng));
      final projected = _followedPos ?? snapped;
      if (projected != null) {
        _renderPos = projected;
        final aim = _navAimBearing(projected);
        if (aim != null && _speedMps >= 1.0) _dot.setBearing(aim);
        _trimRouteTo(projected);
      }
    }
    // The dot's FIRST position (seed or first fix) and a parked driver's
    // nudges land with no vsync frames, so the per-frame chase never ran
    // and the camera stayed on its opening pose — the arrow beside the
    // line while the trim already ate the route up to the car (owner
    // report 2026-11-02). One explicit pose write while the chase sleeps.
    if (DateTime.now().difference(_lastChaseFrameAt) >
        const Duration(milliseconds: 250)) {
      _snapToChasePose();
    }
    // New tiles come in as the car drives: read their lights and stops.
    if (DateTime.now().difference(_lastTileSignsAt) >
        const Duration(seconds: 3)) {
      unawaited(_mergeTileSigns());
    }
    // …and their level crossings and roads under works (self-throttled).
    unawaited(_hazards.readTiles(_routePts, incidents: _incidents));
    _updateDriverAnnotation();
  }

  /// Where the chase zoom wants to be: [NavCameraPose].
  double _zoomTarget() => _poseTarget().zoom;

  /// GoldLocationDot onFrame — unthrottled, repaint-rate. While following,
  /// the marker never moves on screen — the map slides under it — so the
  /// camera is the only thing to write per frame. In freeLook / recentering
  /// / overview the chase writes nothing at all. The settle ticker runs it
  /// too, on the vsyncs the dot's glide did not move ([_onCamSettleTick]);
  /// either way once per vsync, on the dot ticker's vsync delta (kept every
  /// frame, moved or not).
  void _onDotFrame() {
    if (!_claimNavFrame()) return;
    final dt = _dot.lastFrameDtSec;
    // The follower steps first, so this frame's camera already has it —
    // its place AND its heading (the curve's tangent under the arrow).
    _syncFollowerRoute();
    if (!_offRouteDetached && _follower.active) {
      _follower.tick(dt);
      final p = _follower.position;
      if (p != null) _renderPos = p;
    }
    _stepArrowHeading();
    _chaseFrame(dt);
    _syncRiderArc();
  }

  void _chaseFrame(double dt) {
    if (_camState != _CamState.following || _overview || !_mapMounted) {
      _camBearing = null; // the next follow frame starts from the arrow
      return;
    }
    _lastChaseFrameAt = DateTime.now();
    final lat = _renderPos?.latitude ?? _dot.lat;
    final lng = _renderPos?.longitude ?? _dot.lng;
    if (lat == null || lng == null) return;
    _stepPitch();
    // (The heading already stepped this frame: _onDotFrame, the only
    // caller, steps it first.)
    // Zoom glides toward its target at ≤0.5/sec — a speed or maneuver change
    // is felt as a glide, never as a cut. dt is the dot ticker's own vsync
    // delta (already capped at 50 ms), never a wall clock read mid-frame.
    // Critically damped, not a constant-rate ramp (owner 2026-12-15, "la
    // cámara no gira fluido si va girando el conductor"): the target flips
    // as the car passes a maneuver — mid-turn — and the ramp went from
    // still to 0.5/s in one frame and stopped the same way (30 zoom/s²);
    // the spring eases in and out (≤ 4.5 zoom/s², 95 % in 1.6 s).
    final target = _zoomTarget();
    final maxStep = _zoomLerpPerSec * dt;
    final zoomAcc = _kZoomOmega * _kZoomOmega * (target - _chaseZoom) -
        2 * _kZoomOmega * _chaseZoomVel;
    _chaseZoomVel = (_chaseZoomVel + zoomAcc * dt)
        .clamp(-_zoomLerpPerSec, _zoomLerpPerSec)
        .toDouble();
    _chaseZoom += (_chaseZoomVel * dt).clamp(-maxStep, maxStep);
    if ((_chaseZoom - target).abs() < 0.002 && _chaseZoomVel.abs() < 0.01) {
      _chaseZoom = target;
      _chaseZoomVel = 0;
    }
    // Top padding pushes the focal point well below centre (user spec
    // 2026-09-19: the car rides at ~70% of the screen height so the road
    // AHEAD — the next light, stop or intersection — is on screen with
    // anticipation) and keeps the arrow clear of the maneuver bar.
    final topPad = (MediaQuery.maybeOf(context)?.padding.top ?? 0) + 240;
    _writeCamera(mapbox.CameraOptions(
      center: mapbox.Point(coordinates: mapbox.Position(lng, lat)),
      zoom: _chaseZoom,
      // The map turns WITH the arrow, frame for frame: on screen the arrow
      // always points up and the map turns under it.
      bearing: _followCamBearing(_arrowBearing),
      pitch: _pitch,
      padding: mapbox.MbxEdgeInsets(
          top: topPad, left: 0, right: 0, bottom: _camLift.value),
    ));
    _ensureCamSettle();
  }

  /// One explicit chase-pose write, for the moments the per-frame chase is
  /// asleep: the dot's ticker only fires on movement, so a parked driver
  /// gets no frames — and without this the camera stayed wherever a
  /// top-down bounds fit had left it (user spec 2026-09-16). Writes nothing
  /// in freeLook / recentering / overview, exactly like the per-frame chase.
  void _snapToChasePose() {
    if (_camState != _CamState.following || _overview || !_mapMounted) {
      return;
    }
    final lat = _renderPos?.latitude ?? _dot.lat;
    final lng = _renderPos?.longitude ?? _dot.lng;
    if (lat == null || lng == null) return;
    final topPad = (MediaQuery.maybeOf(context)?.padding.top ?? 0) + 240;
    _snapCamBearing(_arrowBearing);
    _writeCamera(mapbox.CameraOptions(
      center: mapbox.Point(coordinates: mapbox.Position(lng, lat)),
      zoom: _chaseZoom,
      bearing: _arrowBearing,
      pitch: _pitch,
      padding: mapbox.MbxEdgeInsets(
          top: topPad, left: 0, right: 0, bottom: _camLift.value),
    ));
  }

  /// The chase pose as a smooth flyTo instead of a cut — for the reroute
  /// landing, where the line (and often the whole street direction) just
  /// changed under the driver. Same gates as the per-frame chase.
  Future<void> _flyToChasePose(int durationMs) async {
    if (_camState != _CamState.following || _overview || !_mapMounted) {
      return;
    }
    final lat = _renderPos?.latitude ?? _dot.lat;
    final lng = _renderPos?.longitude ?? _dot.lng;
    if (lat == null || lng == null) return;
    final topPad = (MediaQuery.maybeOf(context)?.padding.top ?? 0) + 240;
    if (kIsWeb) {
      _webMap?.flyTo(
        lng: lng,
        lat: lat,
        zoom: _chaseZoom,
        bearing: _arrowBearing,
        pitch: _pitch,
        durationMs: durationMs,
      );
      return;
    }
    // Native: nothing to do. While following, _onDotFrame already writes the
    // full chase pose (centre, zoom, pitch, bearing) every frame, so a flyTo
    // here only raced it — the next frame's setCamera cancelled the native
    // animation mid-way and the camera jumped (same mechanism as the old
    // recenter cut). The frame loop converges on its own, smoothly.
    assert(topPad >= 0);
  }

  /// Coalesced per-frame camera write — one in flight, one pending, ever.
  /// Same discipline as the online screen's _writeCamera: a dropped frame
  /// carries no information, the next one is already newer.
  void _writeCamera(mapbox.CameraOptions options) {
    if (kIsWeb) {
      final web = _webMap;
      final center = options.center?.coordinates;
      if (web == null || center == null) return;
      web.flyTo(
        lng: center.lng.toDouble(),
        lat: center.lat.toDouble(),
        zoom: options.zoom,
        bearing: options.bearing,
        pitch: options.pitch,
        durationMs: 0,
      );
      return;
    }
    final map = _map;
    if (map == null) return;
    _pendingCamWrite = options;
    if (_camWriteBusy) return;
    _flushCameraWrite(map);
  }

  void _flushCameraWrite(mapbox.MapboxMap map) {
    final opts = _pendingCamWrite;
    if (opts == null) return;
    if (!mounted || !identical(map, _map)) {
      _pendingCamWrite = null;
      return;
    }
    _pendingCamWrite = null;
    _camWriteBusy = true;
    try {
      // 800 ms, not 2 s (user report: "la pantalla esta con delay"): a hung
      // native write must stop gating fresh frames quickly — the timeout is
      // only the Dart-side latch, the native side applies the latest camera
      // it receives regardless.
      map.setCamera(opts).timeout(const Duration(milliseconds: 800)).then((_) {
        _camWriteBusy = false;
        if (mounted && identical(map, _map)) _flushCameraWrite(map);
      }).catchError((Object _) {
        _camWriteBusy = false;
        if (mounted && identical(map, _map)) _flushCameraWrite(map);
      });
    } catch (_) {
      _camWriteBusy = false;
    }
  }

  Future<void> _updateDriverAnnotation() async {
    if (!mounted || _annotWriteBusy) return;
    // Following = the vector overlay IS the arrow (audit D7): the native
    // one is deleted here, never written.
    if (_arrowOverlayMode) {
      if (_driverAnnot != null) _deleteNativeArrow();
      return;
    }
    // The arrow's own manager: icon-rotation-alignment 'map' is set per
    // manager — on the shared pins manager it laid the destination pin and
    // the rider figure down whenever the chase camera rotated (user report
    // 2026-09-17, the "pin acostado").
    final mgr = _carMgr;
    final lat = _renderPos?.latitude ?? _dot.lat;
    final lng = _renderPos?.longitude ?? _dot.lng;
    if (mgr == null || lat == null || lng == null) return;
    if (!isValidLatLng(lat, lng)) return;
    final img = _dot.currentBytesHiRes ?? _dot.currentBytes;
    if (img == null) return;
    final bearing = _arrowBearing;
    // Sub-threshold gate: a parked car must not pay a native write per tick
    // (~0.1 m / 0.5°). The arrow keeps its last reliable bearing instead of
    // trembling with GPS noise — SmoothMotion already refuses GPS headings
    // under 1 m/s, so what reaches here is worth writing.
    if (_driverAnnot != null &&
        _lastSentLat != null &&
        (lat - _lastSentLat!).abs() < 1e-6 &&
        (lng - _lastSentLng!).abs() < 1e-6 &&
        (bearing - _lastSentBearing!).abs() < 0.5) {
      return;
    }
    _annotWriteBusy = true;
    try {
      if (_driverAnnot == null) {
        // House rule: deleteAll before create. This manager holds only the
        // arrow, and a delete that failed silently would leave two of them.
        try {
          await mgr.deleteAll().timeout(_annotIpcTimeout);
        } catch (_) {}
        if (!mounted || !identical(mgr, _carMgr)) return;
        final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
        // Every pigeon call is bounded (audit D1): a PlatformView torn down
        // mid-call never answers, and an unbounded await here left the
        // latch above true for the life of the view — no arrow, ever.
        final created = await mgr
            .create(mapbox.PointAnnotationOptions(
              geometry: mapbox.Point(coordinates: mapbox.Position(lng, lat)),
              image: img,
              iconSize: GoldLocationDot.driverAnnotationIconSize(
                devicePixelRatio: dpr,
                highRes: _dot.currentBytesHiRes != null,
                scale: GoldLocationDot.driverIconSize * _kNavArrowScale,
              ),
              iconAnchor: mapbox.IconAnchor.CENTER,
              iconRotate: bearing,
            ))
            .timeout(_annotIpcTimeout);
        if (!mounted || !identical(mgr, _carMgr)) {
          // The surface changed under the create — the handle is dead.
          unawaited(mgr.delete(created).catchError((Object _) {}));
          return;
        }
        _driverAnnot = created;
        if (_arrowOverlayMode) {
          // The chase re-latched while the create was in flight: the
          // overlay owns the arrow again, so this one goes straight back.
          _deleteNativeArrow();
          return;
        }
        try {
          await _map?.style
              .setStyleLayerProperty(mgr.id, 'icon-rotation-alignment', 'map');
          // La flecha también se inclina con la cámara (user spec 2026-09-27,
          // "la flecha un poquito inclinada"): pitch-alignment 'map' la
          // acuesta con el tilt de la cámara en vez de dejarla parada como
          // sticker.
          await _map?.style
              .setStyleLayerProperty(mgr.id, 'icon-pitch-alignment', 'map');
        } catch (_) {}
        if (!mounted) return;
        if (_arrowHandoffPending) {
          // The native arrow exists — the overlay cover can go.
          _arrowHandoffTimer?.cancel();
          setState(() => _arrowHandoffPending = false);
        }
      } else {
        _driverAnnot!.geometry =
            mapbox.Point(coordinates: mapbox.Position(lng, lat));
        _driverAnnot!.iconRotate = bearing;
        await mgr.update(_driverAnnot!).timeout(_annotIpcTimeout);
        if (!mounted) return;
      }
      _lastSentLat = lat;
      _lastSentLng = lng;
      _lastSentBearing = bearing;
    } catch (e) {
      // Timed out, or died with its surface (audit D1/D3): say so, null the
      // handle so the next tick — or the watchdog — recreates it.
      debugPrint('[Nav] arrow create/update failed: $e');
      _driverAnnot = null;
      _nativeArrowMaybeLeft = true;
      _lastSentLat = null;
      _lastSentLng = null;
      _lastSentBearing = null;
    } finally {
      _annotWriteBusy = false;
    }
  }

  // ─────────────────────────────────────────────
  //  Arrow ownership: vector overlay (following) vs native annotation
  // ─────────────────────────────────────────────

  /// While the chase follows, the arrow is the Flutter overlay drawn at the
  /// camera focus (audit D7) — the same trade the online map made: the map
  /// slides under a pinned marker, so a per-frame native write buys nothing
  /// but channel latency and a two-channel jitter against the camera.
  /// Everywhere the camera is NOT pinned to the car (freeLook, overview,
  /// the recenter blend) the native annotation marks the spot.
  bool get _arrowOverlayMode =>
      !kIsWeb &&
      _mapMounted &&
      _camState == _CamState.following &&
      !_overview;

  /// The overlay stays up through a handoff to the native arrow until that
  /// one exists (bounded by [_arrowHandoffTimer]) — never a frame with no
  /// arrow at all.
  bool get _arrowOverlayVisible => _arrowOverlayMode || _arrowHandoffPending;

  /// Called after every camera-state change: makes the drawn arrow match
  /// [_arrowOverlayMode]. Overlay mode deletes the native one (handle nulled
  /// first, delete fire-and-forget); native mode creates it and keeps the
  /// overlay as cover until the create lands.
  void _syncArrowOwner() {
    if (kIsWeb || !mounted) return;
    if (_arrowOverlayMode) {
      _arrowHandoffTimer?.cancel();
      _arrowHandoffPending = false;
      if (_driverAnnot != null) _deleteNativeArrow();
      return;
    }
    // Leaving follow mode means the camera is about to move away from the
    // marker (a drag, or the overview fit). An overlay pinned to the screen
    // centre would then slide across the map as a second, wrongly placed
    // arrow until the native one landed, so it goes down NOW and the native
    // arrow comes up on its own IPC round trip (one or two frames with no
    // arrow is the lesser evil).
    _arrowHandoffTimer?.cancel();
    if (_arrowHandoffPending) {
      _arrowHandoffPending = false;
      if (mounted) setState(() {});
    }
    unawaited(_updateDriverAnnotation());
  }

  /// Null the handle FIRST, then delete fire-and-forget (house rule: a
  /// failed delete must never leave a live handle behind — the next create
  /// runs deleteAll on this single-annotation manager anyway).
  void _deleteNativeArrow() {
    final annot = _driverAnnot;
    final mgr = _carMgr;
    _driverAnnot = null;
    _lastSentLat = null;
    _lastSentLng = null;
    _lastSentBearing = null;
    if (mgr == null) return;
    if (annot == null && !_nativeArrowMaybeLeft) return;
    _nativeArrowMaybeLeft = false;
    // deleteAll, not delete(annot): this manager holds only the arrow, and a
    // delete by id that fails silently (rule 17) — or a create that timed
    // out and landed anyway — left a frozen second arrow next to the overlay.
    unawaited(mgr.deleteAll().timeout(_annotIpcTimeout).catchError((Object e) {
      debugPrint('[Nav] arrow delete failed: $e');
      _nativeArrowMaybeLeft = true; // the watchdog tries again
    }));
  }

  /// Audit D2 — the twin of the online controller's _startDotWatchdog. The
  /// dot's ticker only fires while the car moves, so a parked driver whose
  /// bitmap rasterised late (cold start straight into a trip), or whose
  /// raster failed (GPU lost in background, OOM), or whose create threw,
  /// never got a second attempt: the arrow simply never appeared.
  void _startArrowWatchdog() {
    if (kIsWeb) return;
    _arrowWatchdog?.cancel();
    _arrowWatchdog = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (!mounted || !_mapMounted) return;
      if (!_dot.isReady) {
        // build() re-arms the raster AND the ticker (it clears the dispose
        // latch) — the only way back for a dot whose first raster failed,
        // since nothing else ever calls build() again.
        await _dot.build(this, _onDotTick, onFrame: _onDotFrame);
        if (!mounted) return;
      }
      if (_arrowOverlayMode) {
        if (_nativeArrowMaybeLeft) _deleteNativeArrow();
        return;
      }
      if (_driverAnnot == null) unawaited(_updateDriverAnnotation());
    });
  }

  // ─────────────────────────────────────────────
  //  Rider figure (pickup leg only)
  // ─────────────────────────────────────────────

  void _listenRiderLocation() {
    _riderLocSub = SocketService.riderLocationStream.listen((data) {
      if (!mounted) return;
      if ((data['trip_id'] as num?)?.toInt() != widget.tripId) return;
      final lat = (data['lat'] as num?)?.toDouble();
      final lng = (data['lng'] as num?)?.toDouble();
      if (!isValidLatLng(lat, lng)) return;
      _riderFixAt = DateTime.now();
      // The pin's ticker sleeps when it has nothing to move: wake it.
      _wakeRiderTicker();
      _riderMotion.setTarget(
        lat!,
        lng!,
        bearing: (data['heading'] as num?)?.toDouble(),
        timestampMs: (data['captured_at'] as num?)?.toDouble(),
      );
      _armRiderStaleTimer();
    });
  }

  void _onRiderTick(Duration elapsed) {
    final dtSec = _riderLastTick == Duration.zero
        ? 0.0
        : (elapsed - _riderLastTick).inMicroseconds / 1e6;
    _riderLastTick = elapsed;
    // A running ticker makes Flutter draw every frame. Once the rider is
    // aboard, or her pin has been still for 2 s, it stops; her next fix
    // starts it again ([_wakeRiderTicker]). It used to run the whole trip.
    if (!widget.toPickup) {
      _sleepRiderTicker();
      return;
    }
    if (!_riderMotion.tick(dtSec)) {
      _riderIdleSec += dtSec;
      if (_riderIdleSec > 2) _sleepRiderTicker();
      return;
    }
    _riderIdleSec = 0;
    _updateRiderAnnotation();
    _syncRiderArc();
  }

  double _riderIdleSec = 0;

  void _wakeRiderTicker() {
    final t = _riderTicker;
    if (t == null || t.isActive || !widget.toPickup) return;
    _riderLastTick = Duration.zero;
    _riderIdleSec = 0;
    t.start();
  }

  void _sleepRiderTicker() {
    final t = _riderTicker;
    if (t != null && t.isActive) t.stop();
    _riderIdleSec = 0;
  }

  /// Kept as the hook the tickers call: it only makes sure the rider's
  /// own timer runs ([_riderWalkTick] does the drawing).
  void _syncRiderArc() => _startRiderWalkTimer();

  void _startRiderWalkTimer() {
    if (kIsWeb || _zone || !widget.toPickup) return;
    _riderWalkTimer ??= Timer.periodic(
        const Duration(milliseconds: 120), (_) => _riderWalkTick());
  }

  void _stopRiderWalkTimer() {
    _riderWalkTimer?.cancel();
    _riderWalkTimer = null;
  }

  /// Draws the rider's walk and writes her card, about 8 times a second
  /// while her position is live. With nothing live and no arrival notice
  /// to show, the timer stops itself; her next fix starts it again.
  void _riderWalkTick() {
    final map = _map;
    if (!mounted || map == null) return;
    final now = DateTime.now();
    final fixAt = _riderFixAt;
    final rLat = _riderMotion.lat, rLng = _riderMotion.lng;
    final cLat = _renderPos?.latitude ?? _dot.lat;
    final cLng = _renderPos?.longitude ?? _dot.lng;
    final notice = _arrivedNoticeUntil;
    final showNotice = notice != null && now.isBefore(notice);
    final age = fixAt == null ? 1 << 30 : now.difference(fixAt).inSeconds;
    final live = widget.toPickup &&
        age <= 30 &&
        isValidLatLng(rLat, rLng) &&
        isValidLatLng(cLat, cLng);
    final s = S.of(context);
    final first = widget.riderName.trim().split(' ').first;
    if (!live) {
      if (_riderWalk.isShown) unawaited(_riderWalk.hide(map));
      _riderTrack.clear();
      if (showNotice && widget.toPickup) {
        _setRiderCard(s.navArrivedAtPickup, s.navRiderNotified(first));
      } else {
        _setRiderCard(null, '');
        _stopRiderWalkTimer();
      }
      return;
    }
    final car = LatLng(cLat!, cLng!);
    final rider = LatLng(rLat!, rLng!);
    final dist = RiderWalkTracker.metres(car, rider);
    _riderTrack.add(rider, dist, now.millisecondsSinceEpoch);
    final st = _riderTrack.state();
    if (dist > RiderWalkLayer.maxMeters) {
      if (_riderWalk.isShown) unawaited(_riderWalk.hide(map));
    } else {
      unawaited(_riderWalk.update(
        map,
        RiderWalkLayer.features(
          car: car,
          rider: rider,
          trail: _riderTrack.trail(),
          tSec: _riderWalkClock.elapsedMicroseconds / 1e6,
          state: st,
        ),
        _routeLine.layerId,
      ));
    }
    // The card: near the pickup and while waiting there.
    final stage = _panelStage;
    final near = stage == NavPanelStage.approaching ||
        stage == NavPanelStage.waitingPickup;
    if (!near || dist > RiderWalkLayer.maxMeters) {
      _setRiderCard(null, '');
      return;
    }
    if (showNotice) {
      _setRiderCard(s.navArrivedAtPickup, s.navRiderNotified(first));
      return;
    }
    final where = _distLabel(dist);
    if (age > 15) {
      // Her position stopped coming: say since when, never guess.
      _setRiderCard(first, s.navRiderLocationStale(age));
      return;
    }
    switch (st) {
      case RiderWalkState.atCar:
        _setRiderCard(s.navRiderAtCar(first), s.navRiderAtCarHint);
      case RiderWalkState.away:
        _setRiderCard(s.navRiderAway(first), where);
      case RiderWalkState.still:
        _setRiderCard(s.navRiderStill(first), where);
      case RiderWalkState.coming:
        _setRiderCard(s.navRiderComing(first),
            s.navRiderWalkLine(where, (dist / 1.3).round()));
    }
  }

  void _setRiderCard(String? title, String sub) {
    if (title == _riderCardTitle && sub == _riderCardSub) return;
    setState(() {
      _riderCardTitle = title;
      _riderCardSub = sub;
    });
  }

  /// At "Llegué" the line to the drop-off draws itself from the pickup,
  /// in full gold (owner 2026-12-25: "cuando se marque que llegué se
  /// dibuja animada la línea del dropoff"). It was already there, faded,
  /// since the map opened; this grows it again and leaves it bright. The
  /// last frame writes the whole line, so a dropped write never leaves it
  /// short.
  void _drawOnNextLegAtArrival() {
    final mgr = _polyMgr;
    final annot = _nextLegAnnot;
    final pts = _nextLegPts;
    if (kIsWeb || mgr == null || annot == null || pts.length < 2) return;
    final rounded = FilletedRoute.of(pts).points;
    final line = rounded.length >= 2 ? rounded : pts;
    final total = _polylineLenM(line);
    if (total <= 0) return;
    final seq = _nextLegSeq;
    final start = DateTime.now();
    const ms = 1600;
    var busy = false;
    _nextLegDrawTimer?.cancel();
    annot.lineColor = _gold.toARGB32();
    annot.lineOpacity = 1.0;
    annot.lineWidth = 6.5;
    _nextLegDrawTimer =
        Timer.periodic(const Duration(milliseconds: 40), (t) async {
      if (!mounted || seq != _nextLegSeq || !identical(annot, _nextLegAnnot)) {
        t.cancel();
        return;
      }
      final f = (DateTime.now().difference(start).inMilliseconds / ms)
          .clamp(0.0, 1.0);
      final last = f >= 1.0;
      if (busy && !last) return; // a slow write never queues frames
      final geom = safeLineString(last
          ? line
          : _prefixOf(
              line, math.max(2.0, total * Curves.easeInOut.transform(f))));
      if (last || geom == null) t.cancel();
      if (geom == null) return;
      busy = true;
      annot.geometry = geom;
      try {
        await mgr.update(annot);
      } catch (_) {}
      busy = false;
    });
  }

  /// The rider's gold pin: at the live position once one arrives, at the
  /// pickup address until then. Pickup leg only. Writes are coalesced —
  /// one in flight, the latest pending — so the LAST position of a walk
  /// always lands (the final frame is the one most likely to be dropped).
  Future<void> _updateRiderAnnotation() async {
    if (!mounted) return;
    // Pickup leg only: once the rider is aboard (slide to pick up done)
    // the pin goes with the leg flip.
    if (!widget.toPickup) return;
    if (_riderPinBusy) {
      _riderPinDirty = true;
      return;
    }
    final mgr = _riderMgr;
    if (mgr == null) return;
    _riderPinBusy = true;
    try {
      do {
        _riderPinDirty = false;
        final lat = _riderMotion.lat ?? _dest.latitude;
        final lng = _riderMotion.lng ?? _dest.longitude;
        if (!isValidLatLng(lat, lng)) return;
        final p = mapbox.Point(coordinates: mapbox.Position(lng, lat));
        final annot = _riderPinAnnot;
        if (annot == null) {
          // The live dot (gold, white ring), not the old person pin.
          final bytes = _riderPinBytes ??= await RiderWalkLayer.dotBytes();
          if (bytes == null) return;
          if (!mounted || !identical(mgr, _riderMgr) || !widget.toPickup) {
            return;
          }
          // Rule 17 (owner 2026-12-12, "no tenga un duplicado… de la
          // ubicación del pasajero"): this manager holds only the rider's
          // pin. An update that failed nulled the handle below while the old
          // pin stayed on the map — the next create made a second one.
          try {
            await mgr.deleteAll();
          } catch (_) {}
          if (!mounted || !identical(mgr, _riderMgr) || !widget.toPickup) {
            return;
          }
          final created = await mgr.create(mapbox.PointAnnotationOptions(
            geometry: p,
            image: bytes,
            iconSize: 0.55,
            // The dot's centre on the rider.
            iconAnchor: mapbox.IconAnchor.CENTER,
          ));
          if (!mounted || !widget.toPickup) {
            // The leg flipped while it was on the way: nobody to show.
            unawaited(mgr.delete(created).catchError((Object _) {}));
            return;
          }
          _riderPinAnnot = created;
        } else {
          annot.geometry = p;
          await mgr.update(annot);
        }
      } while (_riderPinDirty && mounted && identical(mgr, _riderMgr));
    } catch (_) {
      _riderPinAnnot = null;
    } finally {
      if (identical(mgr, _riderMgr)) _riderPinBusy = false;
    }
  }

  /// The rider's own timer draws her walk and writes her card (it used to
  /// be a "hace Xs" label re-projected every second: the card says it now).
  void _armRiderStaleTimer() => _startRiderWalkTimer();

  // ─────────────────────────────────────────────
  //  Stage controls (wait bar + slides)
  // ─────────────────────────────────────────────

  void _syncStageControls(String stage) {
    if (stage == _lastStageSynced) return;
    final wasWaiting = _lastStageSynced == 'waiting_rider' ||
        _lastStageSynced == 'start_ride';
    _lastStageSynced = stage;
    // "Llegué" just now: tell the driver the rider was notified, and draw
    // the line to the drop-off.
    if (widget.toPickup &&
        !wasWaiting &&
        (stage == 'waiting_rider' || stage == 'start_ride')) {
      _arrivedNoticeUntil = DateTime.now().add(const Duration(seconds: 4));
      _startRiderWalkTimer();
      _drawOnNextLegAtArrival();
    }
    final waiting = stage == 'waiting_rider' ||
        stage == 'start_ride' ||
        stage == 'stop_waiting';
    if (waiting && _waitTicker == null) {
      // The backend timestamp wins; a notes-less trip starts the clock when
      // the stage first shows.
      _waitStartLocal ??= DateTime.now();
      _tickWait();
      _waitTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) _tickWait();
      });
    }
    if (!waiting && _waitTicker != null) {
      _waitTicker?.cancel();
      _waitTicker = null;
      // The stop's wait starts its own clock.
      _waitStartLocal = null;
      _waitRemainFrac = 1.0;
    }
  }

  void _tickWait() {
    final start = widget.waitStartedAt ?? _waitStartLocal ?? DateTime.now();
    final elapsed = DateTime.now().difference(start).inSeconds;
    final remain = (_waitTotalSecs - elapsed).clamp(0, _waitTotalSecs);
    if (!mounted) return;
    setState(() {
      _waitRemainFrac = remain / _waitTotalSecs;
      _waitClock = _clockOf(remain);
    });
  }

  // ─────────────────────────────────────────────
  //  Camera buttons
  // ─────────────────────────────────────────────

  void _toggleOverview() {
    HapticService.lightImpact();
    if (_overview) {
      // Leaving overview (user spec 2026-09-17): hand the camera back to the
      // chase the SMOOTH way — the same blend the recenter button uses, not
      // a state flip that lets the next chase frame snap the camera.
      unawaited(_recenter());
      return;
    }
    // Audit D5: the fit needs a line and a map. Flipping the state without
    // them left the button inverted over a camera that never moved.
    if (_routePts.length < 2 || (!kIsWeb && _map == null)) {
      debugPrint('[Nav] overview skipped — route pts=${_routePts.length}, '
          'map=${_map != null}');
      return;
    }
    // A recenter in flight yields to the fit.
    _camFlightTimer?.cancel();
    setState(() {
      _overview = true;
      _camState = _CamState.freeLook;
    });
    unawaited(_syncSignsShown());
    _syncArrowOwner();
    unawaited(_glideToOverview());
  }

  /// Into the route overview: ONE native flight to a flat, north-up frame of
  /// the whole route (worked out by our own Mercator, flown with ZERO map
  /// padding). Nothing else writes the camera in the overview, so nothing
  /// cuts the flight short; a drag simply takes over from it.
  Future<void> _glideToOverview() async {
    final map = _map;
    if (kIsWeb || map == null) {
      await _fitRouteOnce();
      return;
    }
    final media = MediaQuery.of(context);
    final inset = _overviewInsets(media);
    final to = FlatMapProjection.fitFlat(
      points: _overviewPoints,
      viewport: media.size,
      top: inset.top,
      left: 48,
      bottom: inset.bottom,
      right: 48,
      maxZoom: 17,
    );
    if (to == null) {
      await _fitRouteOnce();
      return;
    }
    // A chase write still queued would land after take-off and cancel it.
    _pendingCamWrite = null;
    _flyViewport(mapbox.CameraViewportState(
      center: mapbox.Point(
          coordinates: mapbox.Position(to.center.longitude, to.center.latitude)),
      zoom: to.zoom,
      bearing: 0,
      pitch: 0,
      padding: EdgeInsets.zero,
    ));
  }

  /// One eased native animation to [to] (option B). [onLanded] runs when it
  /// lands — not when a finger or a newer flight cut it short. Either way
  /// the viewport goes back to idle afterwards.
  void _flyViewport(mapbox.ViewportState to, {VoidCallback? onLanded}) {
    if (!mounted) return;
    setStateWithViewportAnimation(
      () => _viewport = to,
      transition: _camFlight,
      completion: (landed) {
        if (!mounted) return;
        if (identical(_viewport, to)) {
          setState(() => _viewport = const mapbox.IdleViewportState());
        }
        if (landed) onLanded?.call();
      },
    );
  }

  /// Recenter → recentering → following: ONE native flight to the chase
  /// pose where the car will be when it lands (a moving car is aimed ahead
  /// along its heading, onto the route; a parked one exactly where it is),
  /// then the chase takes over. No camera read first: that round trip (up to
  /// 0.8 s) held every recenter back before it moved.
  Future<void> _recenter() async {
    HapticService.lightImpact();
    final seq = _cameraActionGate.begin();
    _camFlightTimer?.cancel();
    final lat = _renderPos?.latitude ?? _dot.lat;
    final lng = _renderPos?.longitude ?? _dot.lng;
    if (lat == null || lng == null) {
      _settleFollowing();
      return;
    }
    if (kIsWeb) {
      _webMap?.flyTo(
        lng: lng,
        lat: lat,
        zoom: _chaseZoom,
        bearing: _arrowBearing,
        pitch: _pitch,
        durationMs: _camFlightMs,
      );
      _settleFollowing();
      return;
    }
    final map = _map;
    if (map == null) {
      _settleFollowing();
      return;
    }
    setState(() {
      _overview = false;
      _camState = _CamState.recentering;
    });
    unawaited(_syncSignsShown());
    _syncArrowOwner();
    _pendingCamWrite = null;
    final aim = _recenterAim(LatLng(lat, lng));
    final topPad = (MediaQuery.maybeOf(context)?.padding.top ?? 0) + 240;
    void land() {
      if (!mounted ||
          !_cameraActionGate.isCurrent(seq) ||
          _camState != _CamState.recentering) {
        return;
      }
      _endRecenterBlend(_CamState.following);
      // Parked, no chase frame comes to settle the exact pose.
      _snapToChasePose();
    }

    _flyViewport(
      mapbox.CameraViewportState(
        center: mapbox.Point(
            coordinates: mapbox.Position(aim.longitude, aim.latitude)),
        zoom: _chaseZoom,
        bearing: _arrowBearing,
        pitch: _pitch,
        padding: EdgeInsets.only(top: topPad, bottom: _camBottomPad),
      ),
      onLanded: land,
    );
    // If the viewport's report never comes, the chase still takes over.
    _camFlightTimer =
        Timer(const Duration(milliseconds: _camFlightMs + 500), land);
  }

  /// Where the car will be when a [_camFlightMs] flight lands.
  LatLng _recenterAim(LatLng here) {
    final v = _dot.speedMps;
    if (!v.isFinite || v < 1.5) return here;
    final lead = math.min(v, 40.0) * _camFlightMs / 1000;
    final b = _arrowBearing * math.pi / 180;
    final cosLat = math.cos(here.latitude * math.pi / 180);
    if (cosLat.abs() < 1e-6) return here;
    final ahead = LatLng(
      here.latitude + lead * math.cos(b) / 110540.0,
      here.longitude + lead * math.sin(b) / (111320.0 * cosLat),
    );
    return _snapToNavRoute(ahead) ?? ahead;
  }

  /// following, overview off, arrow owner synced — the common landing.
  void _settleFollowing() {
    if (!mounted) return;
    setState(() {
      _overview = false;
      _camState = _CamState.following;
    });
    _syncArrowOwner();
    unawaited(_syncSignsShown());
  }

  /// Lights and stops fade out for the route overview and back in for the
  /// drive (owner 2026-11-02: "como se ve en Lyft") — 0.4 s, on the layer.
  Future<void> _syncSignsShown() async {
    // The incidents' badges follow the same rule (and stay up in the
    // "Evitar" preview, which is the point of it).
    unawaited(_syncIncidentShown());
    final map = _map;
    // The raised building drops to a low block for the overview, so it
    // never hides the route (owner drawing AUiBuRD95GJaiTYXTEsQtg).
    if (!kIsWeb && map != null) unawaited(_bldg3d.setLow(map, _overview));
    final mgr = _signMgr;
    if (kIsWeb || map == null || mgr == null) return;
    final show = !_overview;
    unawaited(_hazards.setShown(show));
    if (_signsShown == show) return;
    _signsShown = show;
    try {
      await map.style
          .setStyleLayerProperty(mgr.id, 'icon-opacity', show ? 1.0 : 0.0);
    } catch (_) {
      _signsShown = null;
    }
  }

  void _endRecenterBlend(_CamState to) {
    _camFlightTimer?.cancel();
    if (!mounted) return;
    if (_camState == _CamState.recentering) {
      setState(() => _camState = to);
    }
    // The blend landed on the arrow's bearing: the spring starts from there
    // and the overlay arrow points straight up (review 2026-10-30).
    if (to == _CamState.following) _snapCamBearing(_arrowBearing);
    _syncArrowOwner();
  }

  /// Drag / pinch / rotate → freeLook. The map's own gesture callbacks cover
  /// drag and pinch; a second finger down (pinch or rotate — rotate has no
  /// widget-level listener in this SDK) is caught by the pointer Listener
  /// wrapping the MapWidget. onCameraChangeListener is never usable here:
  /// it fires for the chase's own writes and would unlatch follow on them.
  void _onUserGesture() {
    _cameraActionGate.begin();
    if (_overview) return;
    if (_camState == _CamState.recentering) {
      // The flight yields to the finger (audit D4).
      _endRecenterBlend(_CamState.freeLook);
      return;
    }
    if (_camState == _CamState.freeLook) return;
    setState(() => _camState = _CamState.freeLook);
    _syncArrowOwner();
  }

  // ─────────────────────────────────────────────
  //  Traffic colours, railway crossings, road works (owner 2026-12-15)
  // ─────────────────────────────────────────────

  /// [t] (one answer's traffic) on the line drawn now. Called right after
  /// [_setRouteIncidents]: its placed incidents carry the works notices.
  void _setRouteTraffic(NavRouteTraffic t) {
    _routeTraffic = t;
    final route = _routePts;
    try {
      _traffic.setRuns(route, t.congestion.placeOn(route));
    } catch (e) {
      debugPrint('[NavTraffic] placing failed: $e');
      _traffic.setRuns(route, const []);
    }
    if (route.length >= 2) {
      _hazards.setRoute(route,
          rails: t.railCrossings, incidents: _incidents, trimS: _trimS);
    } else {
      _hazards.clear();
    }
    unawaited(_syncTraffic(force: true));
  }

  /// The colours on what the gold line shows now — from the erase cursor
  /// to its end, cut from the drawn curve ([_drawnSlice]). None while the
  /// line draws itself on: they would sit on a line not there yet.
  Future<void> _syncTraffic({bool force = false}) async {
    final m = _map;
    if (kIsWeb || m == null) return;
    try {
      final drawOn = _drawOnUntil;
      if (!_routeLine.isShown ||
          _routePts.length < 2 ||
          (drawOn != null && DateTime.now().isBefore(drawOn))) {
        await _traffic.clear(m);
        return;
      }
      await _traffic.sync(
        m,
        route: _routePts,
        from: _trimS,
        to: _drawEndS,
        slice: _drawnSlice,
        aboveLayerId: _routeLine.layerId,
        force: force,
      );
    } catch (e) {
      debugPrint('[NavTraffic] sync failed: $e');
    }
  }

  // ─────────────────────────────────────────────
  //  Incidents on the route + "Evitar" (owner 2026-12-14)
  // ─────────────────────────────────────────────
  //
  // Nothing here may break, freeze or error a live trip: every call is
  // guarded, the way around is fetched off the frame path, and on any
  // failure the navigation simply has no badge, no card or no button.

  /// [list] (one answer's incidents) on the line drawn now: as they come
  /// when [sameLine], else each re-placed on [_routePts] (within 30 m, or
  /// it belongs to another path and is left out). Redraws badges and card.
  void _setRouteIncidents(List<NavIncident> list,
      {required bool sameLine, LatLng? car}) {
    try {
      final pts = _routePts;
      final out = <NavIncident>[];
      if (pts.length >= 2) {
        for (final i in list) {
          if (sameLine) {
            out.add(i);
            continue;
          }
          final seg = RouteSplice.closestSegmentIndex(pts, i.at);
          final proj =
              RouteSplice.projectOnSegment(i.at, pts[seg], pts[seg + 1]);
          if (RouteSplice.haversineM(proj, i.at) > 30) continue;
          out.add(i.placedAt(proj, _routeSOf(pts, seg, proj)));
        }
      }
      _incidents = out;
      _carS = pts.length >= 2
          ? NavEvitar.sAlong(pts, car ?? _driverLatLng())
          : 0;
      _carSAt = DateTime.now();
      final shown = out.where((i) => i.shown).length;
      if (shown > 0) {
        debugPrint('[NavIncidents] $shown to mark of ${out.length} on the route');
      }
    } catch (e) {
      debugPrint('[NavIncidents] placing failed: $e');
      _incidents = const [];
    }
    _incidentDrawnSig = '\u0000'; // whatever is drawn is stale
    unawaited(_drawIncidents());
    _refreshIncidentCard();
  }

  /// Every fix: where the car is along the route, the incidents it passed
  /// (gone from the map and the card, never asked again) and the card.
  void _updateIncidents(LatLng fix) {
    if (_zone) return;
    // The question's 10 s ran out — the drain says so first; this is the
    // net under a muted ticker.
    if (_evitar.askExpired()) _evitarKeep();
    if (_incidents.isEmpty) {
      if (_cardIncident != null) _refreshIncidentCard(fix: fix);
      return;
    }
    final pts = _routePts;
    if (pts.length < 2) return;
    try {
      final seg = RouteSplice.closestSegmentIndex(pts, fix);
      final proj = RouteSplice.projectOnSegment(fix, pts[seg], pts[seg + 1]);
      if (RouteSplice.haversineM(proj, fix) <= 40) {
        final s = _routeSOf(pts, seg, proj);
        final now = DateTime.now();
        // A self-crossing street can project far ahead for a fix: no leap
        // faster than a car could have made it is taken.
        final dt = now.difference(_carSAt).inMilliseconds / 1000.0;
        if (s - _carS <= math.max(300.0, 70.0 * dt)) {
          _carS = s;
          _carSAt = now;
        }
      }
      for (final i in _incidents) {
        if (!i.shown || _evitar.isDone(i.id)) continue;
        if (!NavIncidents.passed(i, _carS)) continue;
        final wasAsked = _evitar.askingId == i.id;
        _evitar.dismiss(i.id);
        if (wasAsked) {
          _evitarDrain?.stop();
          _endEvitarPreview();
        }
      }
      if (_aheadSig() != _incidentDrawnSig) unawaited(_drawIncidents());
    } catch (e) {
      debugPrint('[NavIncidents] update failed: $e');
    }
    _refreshIncidentCard(fix: fix);
  }

  String _aheadSig() =>
      NavIncidents.ahead(_incidents, _carS).map((i) => i.id).join('|');

  /// The panel's card: the nearest incident ahead within 2 km while
  /// driving (none at the pickup, a stop or the end), its distance along
  /// the route and — when the way around is stored and still starts under
  /// the car — the minutes "Evitar" saves. Rebuilds only on a change.
  void _refreshIncidentCard({LatLng? fix}) {
    if (!mounted) return;
    try {
      final driving = !_zone &&
          _panelStage == NavPanelStage.driving &&
          !_endRouteVisible;
      final askingId = _evitar.askingId;
      if (!driving && askingId != null) {
        // The leg moved on under the question: the route stays.
        _evitarDrain?.stop();
        _evitar.keep();
        _endEvitarPreview();
      }
      NavIncident? card;
      if (driving) {
        final asked = _evitar.askingId;
        if (asked != null) {
          for (final i in _incidents) {
            if (i.id == asked) card = i;
          }
          card ??= _cardIncident?.id == asked ? _cardIncident : null;
        } else {
          card = NavIncidents.nearestAhead(_incidents, _carS,
              skip: _evitar.doneIds);
        }
      }
      // Asked from a fix only: [_updateManeuvers] has just measured this
      // route's minutes — right after a new line they are the old one's.
      if (fix != null && card != null && _evitar.shouldRequest(card.id)) {
        unawaited(_requestAvoid(card));
      }
      int? avoid;
      if (card != null) {
        final alt = _evitar.offerFor(card.id);
        final saving = _evitar.savingSecs(card.id);
        final here = fix ?? _renderPos ?? _driverLatLng();
        if (alt != null &&
            saving != null &&
            RouteSplice.distanceToPolylineM(alt.points, here) <=
                NavEvitar.onAltM) {
          avoid = NavEvitar.savingMinutes(saving);
        }
      }
      final dist = card == null ? 0.0 : math.max(0.0, card.s - _carS);
      final same = card?.id == _cardIncident?.id &&
          avoid == _cardAvoidMinutes &&
          _distLabel(dist) == _distLabel(_cardDistM);
      _cardDistM = dist;
      if (same) return;
      setState(() {
        _cardIncident = card;
        _cardAvoidMinutes = avoid;
      });
    } catch (e) {
      debugPrint('[NavIncidents] card failed: $e');
    }
  }

  /// The way around [inc], asked ONCE (owner: "pide la ruta una vez y la
  /// guarda") — Mapbox with the incident's point excluded, leaving the way
  /// the car goes. Kept only when it beats the current route by a minute.
  Future<void> _requestAvoid(NavIncident inc) async {
    if (kIsWeb || _zone) return;
    final eta = _remainSecs;
    // Nothing to compare with yet (no minutes): asked on a later fix.
    if (eta <= 0 || _routePts.length < 2) return;
    _evitar.markRequested(inc.id);
    final plan = _evitarPlan;
    final dest = _dest;
    final stop = _routeStop;
    final origin = _renderPos ?? _driverLatLng();
    final heading = _speedMps >= NavOffRoute.minSpeedMps
        ? (_courseDeg ?? _arrowBearing)
        : _arrowBearing;
    final lang = Localizations.maybeLocaleOf(context)?.languageCode;
    try {
      final alt = await DirectionsService(ApiKeys.webServices).getRouteAvoiding(
        origin: origin,
        destination: dest,
        avoid: [inc.at],
        waypoints: stop == null ? null : [stop],
        language: lang,
        originHeadingDeg: heading,
      );
      if (!mounted || plan != _evitarPlan) return;
      final kept = _evitar.offerIfFaster(inc.id, alt, currentEtaSecs: eta);
      debugPrint('[NavIncidents] way around ${inc.type} ${inc.id}: ${kept ? 'saves ${_evitar.savingSecs(inc.id)} s' : alt == null ? 'none' : 'not faster (${alt.durationSeconds} s vs $eta s)'}');
      if (kept) _refreshIncidentCard();
    } catch (e) {
      debugPrint('[NavIncidents] way around failed: $e');
    }
  }

  /// The badges of the incidents still ahead, on their own manager: all of
  /// them cleared, then the set drawn (rule 17 — a delete that fails
  /// silently never leaves a second badge behind).
  Future<void> _drawIncidents() async {
    if (kIsWeb) return;
    final mgr = _incidentMgr;
    if (mgr == null || !mounted) return;
    // A surface that refuses the draw is not asked again on every fix.
    if (DateTime.now().difference(_incidentDrawFailedAt) <
        const Duration(seconds: 3)) {
      return;
    }
    final seq = ++_incidentDrawSeq;
    final ahead = NavIncidents.ahead(_incidents, _carS);
    _incidentDrawnSig = ahead.map((i) => i.id).join('|');
    try {
      await mgr.deleteAll().timeout(_annotIpcTimeout);
      if (!mounted || seq != _incidentDrawSeq || !identical(mgr, _incidentMgr)) {
        return;
      }
      if (ahead.isEmpty) return;
      final ratio = _signPixelRatio;
      final opts = <mapbox.PointAnnotationOptions>[];
      for (final i in ahead) {
        final kind = i.kind;
        if (kind == null) continue;
        var bytes = _incidentBytes[kind];
        if (bytes == null) {
          bytes = await NavIncidentBadge.rasterize(kind: kind, pixelRatio: ratio);
          if (!mounted) return;
          if (bytes == null) continue; // the next draw tries again
          _incidentBytes[kind] = bytes;
        }
        final pt = safePoint(i.at.longitude, i.at.latitude);
        if (pt == null) continue;
        opts.add(mapbox.PointAnnotationOptions(
          geometry: pt,
          image: bytes,
          // Rasterised at the device's ratio: 1.0 = its 58×110 pt, sharp.
          iconSize: 1.0,
          // The box is twice the tip's height: its centre IS the tip.
          iconAnchor: mapbox.IconAnchor.CENTER,
        ));
      }
      // Checked right before the create: a newer draw already sent its
      // deleteAll after this point, so nothing is left doubled.
      if (opts.isEmpty ||
          !mounted ||
          seq != _incidentDrawSeq ||
          !identical(mgr, _incidentMgr)) {
        return;
      }
      await mgr.createMulti(opts).timeout(_annotIpcTimeout);
    } catch (e) {
      debugPrint('[NavIncidents] badge draw failed: $e');
      _incidentDrawnSig = ''; // a later fix draws again
      _incidentDrawFailedAt = DateTime.now();
    }
  }

  /// Badges like the signs: gone in the route overview and under street
  /// zoom — except in the "Evitar" preview, which shows what is avoided.
  Future<void> _syncIncidentShown() async {
    final map = _map;
    final mgr = _incidentMgr;
    if (kIsWeb || map == null || mgr == null) return;
    final anyZoom = _evitarPreview;
    final show = !_overview || _evitarPreview;
    final state = (show ? 1 : 0) | (anyZoom ? 2 : 0);
    if (_incidentLayerState == state) return;
    _incidentLayerState = state;
    try {
      await map.style.setStyleLayerProperty(
          mgr.id, 'minzoom', anyZoom ? 0.0 : _kSignsMinZoom);
      await map.style
          .setStyleLayerProperty(mgr.id, 'icon-opacity', show ? 1.0 : 0.0);
    } catch (_) {
      _incidentLayerState = null;
    }
  }

  /// "Evitar": the question goes up at once (the way around is already
  /// here — no request), its 10 s start draining, and the camera opens on
  /// the whole new route, dashed, in 0.4 s. Nothing changes yet.
  void _onEvitarTap() {
    final inc = _cardIncident;
    if (inc == null || !_evitar.ask(inc.id)) return;
    HapticService.lightImpact();
    final drain = _evitarDrain ??=
        AnimationController(vsync: this, duration: NavEvitar.askFor)
          ..addStatusListener((st) {
            if (st == AnimationStatus.dismissed && mounted && _evitar.asking) {
              _evitarKeep();
            }
          });
    drain.reverse(from: 1.0);
    setState(() {});
    unawaited(_showEvitarPreview(inc));
  }

  Future<void> _showEvitarPreview(NavIncident inc) async {
    final alt = _evitar.offerFor(inc.id);
    final map = _map;
    if (kIsWeb || alt == null || map == null || !_mapMounted) return;
    try {
      final here = _renderPos ?? _driverLatLng();
      final from = NavEvitar.sAlong(alt.points, here);
      final rest = DestBuilding.slice(alt.points, from, null);
      final line = rest.length >= 2 ? rest : alt.points;
      _flyToEvitarPreview([...line, here]);
      final rounded = FilletedRoute.of(line).points;
      await _altLine.set(map, rounded.length >= 2 ? rounded : line);
      // Answered (or gone) while it was drawing: it comes off again.
      if (mounted && !_evitar.asking && identical(map, _map)) {
        unawaited(_altLine.hide(map));
      }
    } catch (e) {
      debugPrint('[NavIncidents] preview failed: $e');
    }
  }

  /// The camera opens on [pts] — the way around to the destination pin and
  /// the car — keeping the driver's direction up, flat, in 0.4 s (one
  /// native flight, like the overview). The chase stands aside meanwhile.
  void _flyToEvitarPreview(List<LatLng> pts) {
    final media = MediaQuery.maybeOf(context);
    if (media == null || pts.isEmpty) return;
    final inset = _overviewInsets(media);
    final bearing = _camBearing ?? _arrowBearing;
    final fit = NavEvitar.fitRotated(
      points: pts,
      viewportWidth: media.size.width,
      viewportHeight: media.size.height,
      bearing: bearing,
      top: inset.top,
      left: 48,
      right: 48,
      // The question's face is ~66 pt taller than the card it replaces.
      bottom: math.max(inset.bottom, _panelRestH + 24 + 66),
      maxZoom: 17,
    );
    if (fit == null) return;
    _camFlightTimer?.cancel();
    _cameraActionGate.begin();
    setState(() {
      _overview = true;
      _camState = _CamState.freeLook;
      _evitarPreview = true;
    });
    unawaited(_syncSignsShown());
    _syncArrowOwner();
    // A chase write still queued would land after take-off and cancel it.
    _pendingCamWrite = null;
    _flyViewportQuick(mapbox.CameraViewportState(
      center: mapbox.Point(
          coordinates:
              mapbox.Position(fit.center.longitude, fit.center.latitude)),
      zoom: fit.zoom,
      bearing: bearing,
      pitch: 0,
      padding: EdgeInsets.zero,
    ));
  }

  /// [_flyViewport] in 0.4 s — the "Evitar" preview's flights (owner: "que
  /// sea rápido"). The same landing: idle viewport, the chase owns it.
  void _flyViewportQuick(mapbox.ViewportState to, {VoidCallback? onLanded}) {
    if (!mounted) return;
    setStateWithViewportAnimation(
      () => _viewport = to,
      transition: _evitarCamFlight,
      completion: (landed) {
        if (!mounted) return;
        if (identical(_viewport, to)) {
          setState(() => _viewport = const mapbox.IdleViewportState());
        }
        if (landed) onLanded?.call();
      },
    );
  }

  /// Back to the chase in 0.4 s after the preview — [_recenter]'s one
  /// native flight, quicker and without its haptic (the button that
  /// answered gave one), met where the car will be when it lands.
  void _recenterQuick() {
    final seq = _cameraActionGate.begin();
    _camFlightTimer?.cancel();
    final lat = _renderPos?.latitude ?? _dot.lat;
    final lng = _renderPos?.longitude ?? _dot.lng;
    if (kIsWeb || _map == null || lat == null || lng == null) {
      _settleFollowing();
      return;
    }
    setState(() {
      _overview = false;
      _camState = _CamState.recentering;
    });
    unawaited(_syncSignsShown());
    _syncArrowOwner();
    _pendingCamWrite = null;
    var aim = LatLng(lat, lng);
    final v = _dot.speedMps;
    if (v.isFinite && v >= 1.5 && _routePts.length >= 2 && !_offRouteDetached) {
      final step = RouteSplice.pointAlong(
          _routePts, aim, math.min(v, 40.0) * _evitarCamFlightMs / 1000);
      if (step != null) aim = step.$1;
    }
    final topPad = (MediaQuery.maybeOf(context)?.padding.top ?? 0) + 240;
    void land() {
      if (!mounted ||
          !_cameraActionGate.isCurrent(seq) ||
          _camState != _CamState.recentering) {
        return;
      }
      _endRecenterBlend(_CamState.following);
      _snapToChasePose();
    }

    _flyViewportQuick(
      mapbox.CameraViewportState(
        center:
            mapbox.Point(coordinates: mapbox.Position(aim.longitude, aim.latitude)),
        zoom: _chaseZoom,
        bearing: _arrowBearing,
        pitch: _pitch,
        padding: EdgeInsets.only(top: topPad, bottom: _camBottomPad),
      ),
      onLanded: land,
    );
    _camFlightTimer =
        Timer(const Duration(milliseconds: _evitarCamFlightMs + 300), land);
  }

  /// The dashed proposal off the map, and the camera back to the chase in
  /// 0.4 s.
  void _endEvitarPreview() {
    final map = _map;
    if (map != null && !kIsWeb) unawaited(_altLine.hide(map));
    if (!_evitarPreview) return;
    _evitarPreview = false;
    unawaited(_syncIncidentShown());
    if (mounted && (_overview || _camState != _CamState.following)) {
      _recenterQuick();
    }
  }

  /// "Seguir igual" — or the 10 s ran out: the route stays, and this
  /// incident is never offered again.
  void _evitarKeep() {
    if (!_evitar.asking) return;
    _evitarDrain?.stop();
    _evitar.keep();
    _endEvitarPreview();
    if (mounted) setState(() {});
    _refreshIncidentCard();
  }

  /// "Cambiar ruta": the stored way around becomes the route right now —
  /// no request —, the old one is kept to give back, the camera goes back
  /// to the chase and the panel says "Ruta cambiada" for a moment.
  void _evitarChange() {
    final id = _evitar.askingId;
    final kind = _cardIncident?.kind;
    final alt = _evitar.change();
    _evitarDrain?.stop();
    if (id == null || alt == null || alt.points.length < 2) {
      _endEvitarPreview();
      if (mounted) setState(() {});
      return;
    }
    HapticService.lightImpact();
    var minutes = ((alt.durationSeconds ?? 0) / 60).ceil();
    try {
      final car = _renderPos ?? _driverLatLng();
      _evitar.rememberPrevious(_snapshotRoute(), incidentId: id);
      _applyRouteBundle(_RouteBundle.fromResult(alt), car);
      if (_remainSecs > 0) minutes = (_remainSecs / 60).ceil();
      debugPrint('[NavIncidents] route changed around $id');
    } catch (e) {
      debugPrint('[NavIncidents] change failed: $e');
    }
    _endEvitarPreview();
    _showRouteNotice(
      changed: true,
      kind: kind,
      minutes: minutes,
      hold: const Duration(milliseconds: 800),
    );
  }

  /// After "Cambiar ruta" (owner 2026-12-14, video 2): the car left the new
  /// line while riding the old one, its way — the old route comes back at
  /// once, no request, "Sigues por la ruta anterior". On neither line the
  /// normal off-route rules reroute as always.
  void _checkEvitarRevert(
      Position pos, LatLng fix, double? course, double speedMps) {
    if (_zone || _navArrived || !_evitar.hasPrevious) return;
    final prev = _evitar.previous;
    final newPts = _routePts;
    if (prev == null || newPts.length < 2 || prev.points.length < 2) return;
    try {
      final distOld = RouteSplice.distanceToPolylineM(prev.points, fix);
      if (distOld > 300) {
        // Plainly committed to another road: the old route is no use now.
        _evitar.forgetPrevious();
        return;
      }
      final distNew = RouteSplice.distanceToPolylineM(newPts, fix);
      if (distNew < NavOffRoute.detachM) return;
      LatLng onLine(List<LatLng> pts) {
        final seg = RouteSplice.closestSegmentIndex(pts, fix);
        return RouteSplice.projectOnSegment(fix, pts[seg], pts[seg + 1]);
      }

      if (!NavEvitar.backToOld(
        distNewM: distNew,
        course: course,
        wayNew: NavOffRoute.routeWayAt(newPts, onLine(newPts)),
        speedMps: speedMps,
        accuracyM: pos.accuracy,
        distOldM: distOld,
        wayOld: NavOffRoute.routeWayAt(prev.points, onLine(prev.points)),
      )) {
        return;
      }
      final back = _evitar.takePrevious();
      if (back == null) return;
      _applyRouteBundle(back, fix);
      debugPrint('[NavIncidents] kept to the old road: its route is back');
      _showRouteNotice(
        changed: false,
        minutes:
            ((_remainSecs > 0 ? _remainSecs : (back.etaSecs ?? 60)) / 60).ceil(),
        hold: const Duration(milliseconds: 1500),
      );
    } catch (e) {
      debugPrint('[NavIncidents] revert check failed: $e');
    }
  }

  /// The route as it is now, to put back as it was.
  _RouteBundle _snapshotRoute() => _RouteBundle(
        points: _routePts,
        routeLenM: _routeLenM,
        steps: _navProgress?.steps ?? const [],
        limits: _limits,
        furniture: [for (final e in _furniture) e.f],
        crossings: _routeCrossings,
        incidents: _incidents,
        traffic: _routeTraffic,
        etaSecs: _remainSecs > 0 ? _remainSecs : null,
      );

  /// Makes [b] the route under the car at [car] at once — no request: the
  /// line from the car on, its turns from the next one, its limits, signs
  /// and incidents. Goes to the trip panel's map like any new line.
  void _applyRouteBundle(_RouteBundle b, LatLng car) {
    // A reroute still on the wire answers for the plan this replaces.
    if (_routeFetching) {
      _rerouteSeq++;
      _routeFetching = false;
      _rerouting = false;
    }
    _offRouteDetached = false;
    _offRouteSince = null;
    _routePts = b.points;
    _routeLenM = b.routeLenM > 0 ? b.routeLenM : _polylineLenM(b.points);
    final carS = NavEvitar.sAlong(b.points, car);
    // The erase cursor starts at the car: the trim never leaps 150 m.
    _trimS = math.max(0.0, carS - 2);
    _limits = b.limits;
    _speedLimitMph = _limits.at(car);
    _navProgress = b.steps.length < 2
        ? null
        : NavProgress(NavEvitar.stepsFrom(b.steps, b.points, carS));
    // Its lights and stops, without the ones already behind the car.
    final signs = <NavFurniture>[];
    for (final f in b.furniture) {
      final snapped = _snapFurniture(f);
      if (snapped != null && snapped.s >= _trimS - 5) signs.add(f);
    }
    _setRouteFurniture(signs, crossings: b.crossings);
    if (!kIsWeb && _routeLine.isShown) {
      unawaited(_replaceRouteGeometry(_drawnSlice(_trimS, _drawEndS)));
    } else {
      unawaited(_drawRoute());
    }
    unawaited(_drawDestPin());
    _placeArrowOnRoute();
    _updateManeuvers(car);
    _setRouteIncidents(b.incidents, sameLine: true, car: car);
    _setRouteTraffic(b.traffic);
    _reportNavRoute(etaSeconds: _remainSecs > 0 ? _remainSecs : b.etaSecs);
    _recomputeNavPhase();
    if (mounted) setState(() {});
  }

  /// "Ruta cambiada" / "Sigues por la ruta anterior" in the panel for
  /// [hold] after it has faded in, then the normal face.
  void _showRouteNotice({
    required bool changed,
    NavIncidentKind? kind,
    required int minutes,
    required Duration hold,
  }) {
    _routeNoticeTimer?.cancel();
    if (!mounted) return;
    setState(() => _routeNotice =
        (changed: changed, kind: kind, minutes: math.max(1, minutes)));
    _routeNoticeTimer = Timer(hold + const Duration(milliseconds: 320), () {
      if (mounted) setState(() => _routeNotice = null);
    });
  }

  /// A new plan (reroute, new leg): no question up, no old route to give
  /// back, ways around measured again.
  void _evitarNewPlan() {
    _evitarPlan++;
    _evitarDrain?.stop();
    _evitar.resetFlow();
    _endEvitarPreview();
  }

  /// A swipe down on the card: put away, never offered again. On the
  /// question it is "Seguir igual"; on "Ruta cambiada" it just goes.
  void _dismissIncidentCard() {
    if (_routeNotice != null) {
      _routeNoticeTimer?.cancel();
      setState(() => _routeNotice = null);
      return;
    }
    if (_evitar.asking) {
      _evitarKeep();
      return;
    }
    final inc = _cardIncident;
    if (inc == null) return;
    _evitar.dismiss(inc.id);
    _refreshIncidentCard();
  }

  /// What the closed panel shows instead of its row, or null.
  Widget? _incidentNotice(S s) {
    if (_zone) return null;
    final rn = _routeNotice;
    if (rn != null) {
      final kind = rn.kind;
      return NavRouteNoticeFace(
        key: ValueKey('nav-route-notice-${rn.changed}'),
        changed: rn.changed,
        title: rn.changed ? s.navRouteChanged : s.navStayedOnRoute,
        sub: rn.changed
            ? (kind == null
                ? s.navNewRouteMinutes(rn.minutes)
                : s.navAvoidingMinutes(kind, rn.minutes))
            : s.navBackToRouteMinutes(rn.minutes),
      );
    }
    final inc = _cardIncident;
    final kind = inc?.kind;
    if (inc == null || kind == null) return null;
    final drain = _evitarDrain;
    final saving = _evitar.savingSecs(inc.id);
    if (_evitar.askingId == inc.id && drain != null && saving != null) {
      final newSecs = _remainSecs - saving;
      final newMin = newSecs > 0
          ? (newSecs / 60).ceil()
          : ((_evitar.offerFor(inc.id)?.durationSeconds ?? 60) / 60).ceil();
      return NavEvitarAskFace(
        key: ValueKey('nav-evitar-ask-${inc.id}'),
        title: s.navNewRouteMinutes(math.max(1, newMin)),
        sub: s.navSavesMinutes(NavEvitar.savingMinutes(saving), kind),
        keepLabel: s.navKeepRoute,
        changeLabel: s.navChangeRoute,
        remaining: drain,
        onKeep: _evitarKeep,
        onChange: _evitarChange,
      );
    }
    return NavIncidentFace(
      key: ValueKey('nav-incident-${inc.id}'),
      kind: kind,
      title: s.navIncidentAhead(kind, _distLabel(_cardDistM)),
      detail: _incidentDetail(s, inc),
      avoidLabel: s.navAvoid,
      avoidSemantics: s.navAvoidSemantics,
      avoidMinutes: _cardAvoidMinutes,
      onAvoid: _cardAvoidMinutes == null ? null : _onEvitarTap,
    );
  }

  /// The card's second line — only what Mapbox said: lanes closed, the
  /// road closed, how long it runs; else the road's name.
  String _incidentDetail(S s, NavIncident i) {
    final parts = <String>[
      if (i.lanesBlocked != null && i.lanesBlocked! > 0)
        s.navLanesClosed(i.lanesBlocked!),
      if (i.closed &&
          i.kind != NavIncidentKind.roadClosure &&
          i.kind != NavIncidentKind.constructionClosure)
        s.navRoadClosedShort,
      if (i.lengthM != null && i.lengthM! >= 160)
        s.navIncidentFor(_distLabel(i.lengthM!)),
    ];
    if (parts.isEmpty && i.roadName.isNotEmpty) parts.add(i.roadName);
    return parts.join(' · ');
  }

  // ─────────────────────────────────────────────
  //  Build
  // ─────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final media = MediaQuery.of(context);
    return Stack(
      children: [
        // ── Map ──
        Positioned.fill(
          child: _mapMounted && !kIsWeb
              ? RepaintBoundary(
                  // Pointer Listener, not a GestureDetector: it observes the
                  // hit stream without entering the gesture arena, so the map
                  // keeps every one of its own gestures. A second finger is
                  // pinch or rotate — both mean the driver took the camera.
                  child: Listener(
                    onPointerDown: (_) {
                      _mapPointers++;
                      if (_mapPointers >= 2) _onUserGesture();
                    },
                    onPointerUp: (_) {
                      if (_mapPointers > 0) _mapPointers--;
                    },
                    onPointerCancel: (_) {
                      if (_mapPointers > 0) _mapPointers--;
                    },
                    child: mapbox.MapWidget(
                      viewport: _viewport,
                      textureView: true,
                      styleUri: MapboxConfig.styleDark,
                      // The very first native frame is already the chase
                      // pose (user spec 2026-09-16): tilted, aimed down-
                      // route — never a flat overview that a later write
                      // has to correct in front of the driver.
                      // Same centre and inset as every chase write and the
                      // overlay arrow (owner report 2026-11-02, "la flecha
                      // fuera de la línea"): this pose used the raw fix and
                      // +130 while the arrow sits at the +240 focus, so until
                      // a chase write landed the arrow was 55 pt below the
                      // car and beside the line.
                      cameraOptions: mapbox.CameraOptions(
                        center: mapbox.Point(
                            coordinates: mapbox.Position(
                                _openCameraPos.longitude,
                                _openCameraPos.latitude)),
                        zoom: NavCameraPose.cityZoom,
                        pitch: _chasePitch,
                        bearing:
                            _routeHeadingFor(widget.initialDriverPos) ?? 0.0,
                        padding: mapbox.MbxEdgeInsets(
                            top: media.padding.top + 240,
                            left: 0,
                            right: 0,
                            bottom: 0),
                      ),
                      onMapCreated: _onMapCreated,
                      onStyleLoadedListener: (_) async {
                        final m = _map;
                        if (m != null) await MapTheme.applyNavyGold(m);
                        // The night map on top of the navy theme: roads
                        // with lanes, ramps, shields, places (owner
                        // 2026-12-25). Guarded inside: a refused layer
                        // leaves the map as it was.
                        if (m != null && mounted && _map == m) {
                          final refused = await NavNightStyle.apply(m);
                          if (refused > 0) {
                            debugPrint('[DriverNav] night map: $refused '
                                'step(s) refused');
                          }
                        }
                        if (m != null && mounted && _map == m) {
                          await _applyNavRoadFurniture(m);
                          // A reloaded style dropped the raised building:
                          // the next look-up draws it again (at full height).
                          if (_bldg3d.isShown) {
                            _bldg3d.forget();
                            _bldgDone = false;
                          }
                          // …and the turn chevrons' layer.
                          _chev.forget();
                          // The route is a style layer: a draw that ran
                          // before the style loaded did not take.
                          if (!_routeLine.isShown) await _drawRoute();
                        }
                      },
                      // Gesture callbacks, not onCameraChangeListener: that
                      // one also fires for the per-frame chase and would
                      // unlatch follow on the very writes the chase performs.
                      onScrollListener: (_) => _onUserGesture(),
                      onZoomListener: (_) => _onUserGesture(),
                    ),
                  ),
                )
              : kIsWeb
                  ? WebMapView(
                      initialLng: widget.initialDriverPos.longitude,
                      initialLat: widget.initialDriverPos.latitude,
                      initialZoom: 14,
                      styleUri: MapboxConfig.styleDark,
                      onControllerCreated: (c) {
                        _webMap = c;
                        c.applyNavyGoldTheme();
                        c.onUserGesture = _onUserGesture;
                        if (_routePts.length >= 2) {
                          c.setPolyline(
                            'navRoute',
                            [
                              for (final p in _routePts)
                                (lng: p.longitude, lat: p.latitude)
                            ],
                            color: '#E8C547',
                            // Same as native (owner 2026-12-14: thicker).
                            width: 8.5,
                          );
                        }
                      },
                    )
                  : const NeuDotsBackdrop(),
        ),

        // ── The driver arrow while the chase follows (audit D7): a Flutter
        //    vector at the camera focus — the map slides under it, so there
        //    is nothing to send over the channel, no bitmap to rasterise and
        //    no manager to be ready. The native annotation exists only in
        //    freeLook / overview / recentering (see _syncArrowOwner). ──
        if (_arrowOverlayVisible)
          Positioned.fill(
            child: IgnorePointer(
              child: LayoutBuilder(
                builder: (ctx, c) {
                  const sz = GoldLocationDot.driverOverlaySize * _kNavArrowScale;
                  // Same focal point the chase camera writes: Mapbox centres
                  // the car inside the padded viewport, i.e. topPad/2 below
                  // the screen centre.
                  final topPad =
                      (MediaQuery.maybeOf(ctx)?.padding.top ?? 0) + 240;
                  return ValueListenableBuilder<double>(
                    valueListenable: _camLift,
                    builder: (_, lift, __) {
                      final focusY = c.maxHeight / 2 + topPad / 2 - lift / 2;
                      return Stack(
                        children: [
                          Positioned(
                            left: c.maxWidth / 2 - sz / 2,
                            top: focusY - sz / 2,
                            // Lying ON the tilted street (design D in 3D,
                            // owner 2026-12-14, drawing 6dK7Fr3QhmqTdpcF6dg4Yg):
                            // the badge paints its own perspective from the
                            // live pitch — the disc an ellipse on the ground
                            // with its gold band, the arrow standing on it —
                            // instead of a flat sticker tipped back.
                            // Heading-up chase: the camera carries the
                            // arrow's bearing, so on screen it points up.
                            child: AnimatedBuilder(
                              animation: Listenable.merge(
                                  [_arrowScreenBearing, _arrowPitch]),
                              builder: (_, __) => GoldLocationDotOverlay(
                                bearing: _arrowScreenBearing.value,
                                pitch: _arrowPitch.value,
                                size: sz,
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ),

        // ── Maneuver bar + status pills (rerouting / offline) ── 7 pt
        //    higher than before, close under the status bar (owner
        //    2026-12-14, drawing UGbzFQrRvTbcPANofmB7e7).
        Positioned(
          top: media.padding.top + 3,
          left: 14,
          right: 14,
          child: Column(
            key: _topBarKey,
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // The guide is the SAME box (owner 2026-11-02: "debe de
              // abrirse de forma smooth y cerrarse también… no quiero que
              // desaparezca, sino que… se guarda… se ve como que si fuera
              // otro cuadro, el color se disuelve"): the turn box stays
              // exactly as it is on top, and the list of turns unfolds out
              // from under it and folds back under it — nothing fades into
              // anything else. A tap on it opens or folds it.
              AnimatedBuilder(
                animation: _guideCtrl,
                builder: (context, _) {
                  final t = _guideCtrl.value;
                  // The route's end folds an open guide away, the same way.
                  if (_guideOpen && _endRouteVisible) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted && _guideOpen && _endRouteVisible) {
                        _setGuide(false);
                      }
                    });
                  }
                  final open = _guideOpen && !_endRouteVisible;
                  final canOpen = !_endRouteVisible &&
                      _navProgress != null &&
                      _navProgress!.hasSteps;
                  return GestureDetector(
                    key: const ValueKey('nav-guide-fold'),
                    onTap: open || canOpen
                        ? () {
                            HapticService.lightImpact();
                            _setGuide(!open);
                          }
                        : null,
                    child: _buildManeuverBar(
                      s,
                      tuck: _guideTuck,
                      list: t > 0 || open ? _buildGuide(s, _guideGrow) : null,
                    ),
                  );
                },
              ),
              if (_navPhase == _NavPhase.rerouting)
                _buildNavPill(s.navRerouting, spinner: true),
              if (_offlineKeepRoute)
                _buildNavPill(s.navOfflineKeepRoute,
                    icon: Icons.wifi_off_rounded),
            ],
          ),
        ),

        // ── Failure cards: never a blank page ──
        if (_navPhase == _NavPhase.gpsUnavailable)
          Positioned(
            left: 24,
            right: 24,
            top: media.size.height * 0.30,
            child: _buildNavCard(
              icon: Icons.gps_off_rounded,
              title: s.navGpsUnavailableTitle,
              body: s.navGpsUnavailableBody,
              buttons: [
                (
                  label: s.navOpenSettings,
                  filled: true,
                  onTap: _openLocationSettings,
                ),
                (label: s.navRetry, filled: false, onTap: _retryGps),
              ],
            ),
          ),
        if (_navPhase == _NavPhase.routeError)
          Positioned(
            left: 24,
            right: 24,
            top: media.size.height * 0.30,
            child: _buildNavCard(
              icon: Icons.cloud_off_rounded,
              title: s.connectionError,
              buttons: [
                (label: s.navRetry, filled: true, onTap: _retryRouteFetch),
              ],
            ),
          ),

        // ── Rider stale-fix label, next to the halo ──
        if (_riderLabelPos != null && widget.toPickup)
          Positioned(
            left: _riderLabelPos!.dx + 26,
            top: _riderLabelPos!.dy - 10,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: _navyBar.withValues(alpha: 0.75),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  s.navRiderLocationStale(_riderStaleSecs),
                  style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 10,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ),
          ),

        // ── The trip panel (owner design 2026-11-02) — or, driving to a
        //    heat zone (owner 2026-11-05), the zone's own small panel ──
        if (_zone)
          Positioned.fill(child: _buildZonePanel(s))
        else
          Positioned.fill(
            child: NavTripPanel(
              hintTripId: widget.tripId,
              mapControls: _panelControls(s),
              etaLabel: _panelEtaLabel(s),
              riderName: widget.riderName,
              riderPhotoUrl: widget.riderPhotoUrl,
              riderId: widget.riderId,
              riderRating: widget.riderRating,
              riderTrips: widget.riderTrips,
              riderDays: widget.riderDays,
              riderVerified: widget.riderVerified,
              toPickup: widget.toPickup,
              pickupAddress: widget.pickupAddress,
              dropoffAddress: widget.dropoffAddress,
              stopLabel: widget.stopLabel,
              hasStop: widget.stopLatLng != null,
              stopLeg: _stopLeg,
              stopDone: widget.stopDone,
              pickupNote: widget.passengerInstructions,
              dropoffNote: widget.dropoffInstructions,
              onSlideFromStop: widget.onSlideFromStop,
              fare: widget.fare,
              moving: _panelMoving,
              stage: _panelStage,
              canPickUp: widget.stage == 'start_ride',
              codeEntry: widget.toPickup ? widget.pickupCodeEntry : null,
              waitClock: _waitClock,
              waitProgress: (1 - _waitRemainFrac).clamp(0.0, 1.0),
              // A reservation reached early: its time, until the wait starts.
              waitStartsAt: widget.waitStartedAt,
              receivingRides: widget.receivingRides,
              lastTrip: widget.lastTrip,
              chatUnread: _chatUnread,
              supportUnread: widget.supportUnread,
              queuedCanceled: widget.queuedCanceled,
              nextRide: widget.nextRide,
              onOpenChat: widget.onOpenChat,
              onSupport: widget.onSupport,
              onCancelTrip: widget.onCancelTrip ?? widget.onExit,
              onArrived: _stopLeg
                  ? (widget.onArrivedStop ?? widget.onArrived)
                  : widget.onArrived,
              onSlidePickUp: widget.onSlidePickUp,
              onSlideFinish: widget.onSlideFinish,
              onToggleReceiving: widget.onToggleReceiving,
              onToggleLastTrip: widget.onToggleLastTrip,
              onWaybill: widget.onWaybill,
              onNoShow: widget.onNoShow,
              // An incident ahead turns the face into its card, the
              // "Evitar" question or "Ruta cambiada" (owner 2026-12-14).
              notice: _incidentNotice(s),
              onNoticeDismissed: _dismissIncidentCard,
              // Every frame of a moving panel: only the arrow overlay
              // listens (_camLift), not the whole navigation (owner
              // 2026-11-05: "al deslizarse hacia arriba a veces cuesta").
              onHeightChanged: (h) {
                if (!mounted || (h - _panelH).abs() < 0.5) return;
                _panelH = h;
                _onLiftChanged();
              },
              onRestHeightChanged: (h) {
                if (!mounted || (h - _panelRestH).abs() < 0.5) return;
                setState(() => _panelRestH = h);
              },
            ),
          ),
      ],
    );
  }

  /// The Mapbox wordmark and "i" in the strip of map under the floating
  /// panel (its bottom margin, 8 + half the bottom inset — nav_trip_panel),
  /// centred in it; the wordmark is 21 pt tall. The open panel covers them.
  Future<void> _showMapBrand(mapbox.MapboxMap m) {
    if (!mounted) return Future<void>.value();
    final inset = MediaQuery.maybeOf(context)?.padding.bottom ?? 0;
    // The panel's own bottom margin (NavTripPanel: all of it on Android).
    final strip = 8 + (AppPlatform.isAndroid ? inset : inset * 0.5);
    return MapBrand.show(m,
        bottom: math.max(0.0, (strip - 21) / 2).roundToDouble());
  }

  /// The mph box and the camera buttons, above the panel's RESTING top:
  /// they stay where they are while the panel opens over them (owner
  /// 2026-11-02: "los botones del mapa y velocímetro deben de quedarse donde
  /// están cuando el sheet se abra"). Handed to the panel, which lays them
  /// above its blurred-map scrim, under the panel itself.
  Widget _panelControls(S s) {
    return Stack(
      children: [
        Positioned(
          left: 16,
          bottom: _panelRestH + 12,
          child: _phaseArrived ? const SizedBox.shrink() : _buildSpeedBox(),
        ),
        Positioned(
          right: 14,
          bottom: _panelRestH + 12,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Safety and support, one tap away while driving or parked
              // (owner 2026-11-02): Emergencia 911 sits at the top.
              if (widget.onSafety != null) ...[
                _roundMapBtn(
                  icon: Icons.shield_rounded,
                  tooltip: s.safetyAndSupport,
                  onTap: widget.onSafety!,
                ),
                const SizedBox(height: 10),
              ],
              // The route button (owner 2026-11-02): dot, zigzag, dot —
              // stood upright — shows the whole route; again, back to the
              // chase.
              _roundMapBtn(
                icon: _overview
                    ? Icons.navigation_rounded
                    : Icons.route_rounded,
                quarterTurns: _overview ? 0 : 1,
                tooltip: _overview ? s.navRecenter : s.navOverview,
                onTap: _toggleOverview,
              ),
              // Recenter appears only once the driver has taken the camera.
              if (_camState == _CamState.freeLook && !_overview) ...[
                const SizedBox(height: 10),
                _roundMapBtn(
                  icon: Icons.my_location_rounded,
                  tooltip: s.navRecenter,
                  onTap: _recenter,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// A heat zone's panel (owner 2026-11-05) in place of NavTripPanel: the
  /// flame, "Zona con pasajeros" → "Llegaste a la zona" on this view's own
  /// arrival latch, "zone · ETA · miles" from the same live numbers
  /// as the trip panel's face, and Terminar ([DriverNavView.onExit]). Its
  /// height feeds the camera lift and the map buttons the same way.
  Widget _buildZonePanel(S s) {
    final arrived = _endRouteVisible;
    final eta = arrived ? '' : _panelEtaLabel(s);
    final zone = widget.zoneName ?? '';
    return ZoneNavPanel(
      title: arrived ? s.heatZoneArrived : s.heatZoneTitle,
      zoneName: zone,
      eta: eta,
      endLabel: s.heatZoneEnd,
      onEnd: widget.onExit,
      mapControls: _panelControls(s),
      onHeightChanged: (h) {
        if (!mounted || (h - _panelH).abs() < 0.5) return;
        _panelH = h;
        _onLiftChanged();
      },
      onRestHeightChanged: (h) {
        if (!mounted || (h - _panelRestH).abs() < 0.5) return;
        setState(() => _panelRestH = h);
      },
    );
  }

  /// Open or fold the trip guide; a route that ends folds it too.
  void _setGuide(bool open) {
    if (!mounted) return;
    setState(() => _guideOpen = open);
    if (open) {
      _guideCtrl.forward();
    } else {
      _guideCtrl.reverse();
    }
  }

  /// "7 min · 2.9 mi" for the panel's face.
  String _panelEtaLabel(S s) {
    final mins = (_remainSecs / 60).ceil();
    final distLabel = _remainMeters > 0 ? _fmtDist(_remainMeters, s) : '';
    return _remainSecs > 0 && distLabel.isNotEmpty
        ? '$mins min · $distLabel'
        : distLabel;
  }

  /// What the closed panel carries: approaching the pickup (photo, name,
  /// Contactar, "Llegué"), waiting there (the wait line, the slider), at
  /// the destination (the finish slider), or plain driving.
  NavPanelStage get _panelStage {
    final st = widget.stage;
    if (_stopLeg) {
      if (st == 'stop_waiting') return NavPanelStage.waitingStop;
      if (st == 'stop_near' ||
          _navPhase == _NavPhase.approachingDropoff ||
          _navPhase == _NavPhase.arrivedDropoff) {
        return NavPanelStage.approaching;
      }
      return NavPanelStage.driving;
    }
    if (widget.toPickup && (st == 'waiting_rider' || st == 'start_ride')) {
      return NavPanelStage.waitingPickup;
    }
    if (!widget.toPickup && st == 'finish') {
      return NavPanelStage.arrivedDropoff;
    }
    if (widget.toPickup &&
        (st == 'arrived' ||
            _navPhase == _NavPhase.approachingPickup ||
            _navPhase == _NavPhase.arrivedPickup)) {
      return NavPanelStage.approaching;
    }
    return NavPanelStage.driving;
  }

  /// Fallback for a steps-less route: the distance left to the destination
  /// — real information instead of repeating the title (user report
  /// 2026-09-17: the bar read "Follow the route / Follow the route").
  String _destDistLabel(S s) {
    final alongRoute = _remainingRouteMeters(_driverLatLng());
    final d = alongRoute > 0
        ? alongRoute
        : RouteSplice.haversineM(_driverLatLng(), _dest);
    return '${s.navFollowRoute} · ${_fmtDist(d, s)}';
  }

  Widget _buildManeuverBar(S s, {double tuck = 0, Widget? list}) {
    final destName = widget.toPickup
        ? widget.pickupAddress
        : (_stopLeg ? widget.stopLabel : widget.dropoffAddress);
    // Once End Route is showing (the nav's own latch OR a post-arrival stage
    // from the parent — user spec 2026-09-19) the bar stops guiding and
    // answers where you ARE: the client's address up top, the "you've
    // arrived" note under it. Before that, maneuvers as usual — and the
    // full instruction ("Take exit 67B on the right onto I-4 W") beats the
    // bare street name, which on a freeway says nothing about the exit the
    // driver has to take (user report: "en el freeway no indica las
    // salidas").
    // The next maneuver is the arrival (owner 2026-12-12, real render of
    // the trip: right after the pickup the box read Mapbox's "Ha llegado a
    // su destino · 0.3 mi" — past tense, with the whole ride ahead). Until
    // the driver is there it says where he is going, like the guide list
    // below it: "Dejar a María" / "Recoger a María", the distance under it.
    final arriveNext = !_endRouteVisible && _maneuverType == 'arrive';
    final first = widget.riderName.trim().split(' ').first;
    final arriveTitle = _zone
        ? widget.dropoffAddress
        : (widget.toPickup
            ? s.navPickUpName(first)
            : (_stopLeg ? s.navStopOf(first) : s.navDropOffName(first)));
    final useInstruction =
        !_endRouteVisible && !arriveNext && _instructionLabel.isNotEmpty;
    final title = _endRouteVisible
        ? destName
        : (arriveNext
            ? arriveTitle
            : (useInstruction
                ? _instructionLabel
                : (_streetLabel.isEmpty ? s.navFollowRoute : _streetLabel)));
    final subtitle = _endRouteVisible
        ? (widget.toPickup
            ? s.navArrivedPickup
            : (_zone
                ? s.heatZoneArrived
                : (_stopLeg ? s.navArrivedStop : s.navArrivedDropoff)))
        : (_maneuverDistLabel.isNotEmpty
            ? _maneuverDistLabel
            : _destDistLabel(s));
    // The freeway exit badge (user spec 2026-09-27, Google-style): the exit
    // number parsed out of the instruction ("Take exit 157 on the right
    // onto Amphitheater Rd" → "exit 157"), in its own gold-bordered chip at
    // the bar's top-right — a ramp is easier to spot by its number than by
    // a sentence.
    final exitLabel = useInstruction
        ? _exitLabelFor(s, _maneuverExit, _instructionLabel)
        : null;
    // Glass banner, Lyft layout in Cruise gold (owner design 2026-11-02,
    // https://claude.ai/artifact/HJUuivr8N4vih8WmmqGnTX): the turn arrow
    // with its distance under it on the left, the instruction big on the
    // right, and the next turn in a gold-glass "Luego" tab hanging under
    // the box. Arrived: the pin, the client's address and the arrival note.
    final showThen = !_phaseArrived && !_endRouteVisible && _thenText.isNotEmpty;
    // The open sheet's dark frost (owner 2026-11-02: "el cuadro de guía,
    // que se vea más borroso el fondo para que no se vea nada detrás").
    final mainBox = TweenAnimationBuilder<double>(
      // The corner over the tab squares off as the tab unfolds, in step.
      tween: Tween(end: showThen ? 0 : 14),
      duration: kSmoothRevealDuration,
      curve: kSmoothRevealCurve,
      builder: (context, corner, child) => GlassSurface(
        blur: kGlassSheetBlurOpen,
        tint: glassSheetOpenTint,
        // No blurred square around its corners on iOS either.
        roundFrostOnIOS: true,
        // 3 blurs, not 7 (owner 2026-12-15, "no gira fluido"): this box
        // sits over the moving map the whole drive, and each extra blur is
        // one more pass per frame (6.6× → 2.8× its area). Under its 94 %
        // tint the ≤ 4.1 pt slivers at its 14 pt corners do not show.
        frostSteps: 3,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(14),
          topRight: const Radius.circular(14),
          bottomRight: const Radius.circular(14),
          // Square over the "Luego" tab; rounds as the tab tucks away.
          bottomLeft: Radius.circular(corner + (14 - corner) * tuck),
        ),
        // The guide's list grows INSIDE this same glass (owner 2026-11-02:
        // "debe de verse que es el mismo") — one surface, one edge, no
        // second box and no divider between them.
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
              child: Row(
                children: [
                  SizedBox(
                    width: 64,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Bigger (44 → 48, user spec 2026-09-19 — the big reference
                        // card) and the indication swaps crossfade — a turn icon
                        // never snaps.
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: ScaleTransition(scale: anim, child: child),
                          ),
                          child: Icon(
                              _endRouteVisible
                                  ? Icons.place_rounded
                                  : _maneuverIcon(_maneuverType, _maneuverModifier),
                              key: ValueKey(
                                  '${_endRouteVisible}_${_maneuverType}_$_maneuverModifier'),
                              color: _gold,
                              // A touch bigger again (owner 2026-11-02:
                              // "las flechas un poquito más grandecitas").
                              size: 56),
                        ),
                        if (!_endRouteVisible)
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.fade,
                            softWrap: false,
                            style: const TextStyle(
                              color: _gold,
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // The exit badge sits over the sentence (owner
                        // 2026-11-02: "este texto puede aparecer de una forma
                        // agradable para que se pueda ver mejor") — beside it,
                        // it squeezed the sentence into a five-line column.
                        if (exitLabel != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: _exitChip(exitLabel),
                          ),
                        // The road's own sign ("Miami International
                        // Airport"), like the plate over the lane.
                        if (useInstruction && _maneuverSign.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(
                                left: 3, top: 2, bottom: 9),
                            child: NavExitSign(
                                text: _maneuverSign,
                                modifier: _maneuverModifier),
                          ),
                        Text.rich(
                          TextSpan(
                            children: useInstruction
                                ? _instructionSpans(title)
                                : [TextSpan(text: _keepRefsWhole(title))],
                          ),
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            // Un poquito mas grande (user spec 2026-09-27): a full
                            // instruction sentence steps down a size; a bare street
                            // name keeps the big treatment.
                            fontSize: useInstruction ? 20 : 24,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                            height: 1.2,
                          ),
                        ),
                        if (_endRouteVisible) ...[
                          const SizedBox(height: 2),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            // Which lane to take, close to the maneuver.
            NavLaneReveal(
              lanes: (_endRouteVisible || arriveNext)
                  ? const <NavLane>[]
                  : _maneuverLanes,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            ),
            if (list != null) list,
          ],
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        mainBox,
        // Opening the guide, the "Luego" tab first tucks up under the box
        // (owner 2026-11-02: "no se puede quedar la parte dorada… primero se
        // esconde la parte amarilla y luego sale lo demás"); folding, it
        // comes back down last.
        ClipRect(
          child: Align(
            alignment: Alignment.bottomLeft,
            heightFactor: 1 - tuck,
            // The "Luego" tab: flat solid gold, 2D (owner 2026-11-02: "debe
            // de verse dorada, no opaco… no quiero que se vea como 3D"),
            // dark text, the next turn's icon and street. It unfolds and
            // folds the same way; crossfades as the steps advance.
            child: SmoothReveal(
              visible: showThen,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                child: Container(
                  key: ValueKey('then_$_thenText$_thenType$_thenModifier'),
                  decoration: const BoxDecoration(
                    color: kNavGold,
                    borderRadius:
                        BorderRadius.vertical(bottom: Radius.circular(12)),
                  ),
                  padding: const EdgeInsets.fromLTRB(14, 7, 14, 8),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        s.navThen,
                        style: TextStyle(
                          color: const Color(0xFF141414).withValues(alpha: 0.7),
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(_maneuverIcon(_thenType, _thenModifier),
                          color: const Color(0xFF141414), size: 23),
                      const SizedBox(width: 6),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 220),
                        child: Text(
                          _thenText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF141414),
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        // The rider's card hangs under the box, like the "Luego" tab: who
        // it is and what she is doing right now.
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topLeft,
            children: [...previous, if (current != null) current],
          ),
          transitionBuilder: (child, anim) => FadeTransition(
            opacity: anim,
            child: SizeTransition(
                sizeFactor: anim, axisAlignment: -1, child: child),
          ),
          child: (_riderCardTitle == null || tuck > 0 || list != null)
              ? const SizedBox(key: ValueKey('no-rider-card'))
              : Padding(
                  key: const ValueKey('rider-card'),
                  padding: const EdgeInsets.only(top: 8),
                  child: RiderWalkCard(
                    name: widget.riderName,
                    photoUrl: widget.riderPhotoUrl,
                    title: _riderCardTitle!,
                    subtitle: _riderCardSub,
                  ),
                ),
        ),
      ],
    );
  }

  /// The trip guide (owner design 2026-11-02, Lyft layout in Cruise gold):
  /// under the turn box itself, every turn left on the leg with the
  /// distance from the one before, ending at the pickup, the stop or the
  /// destination. [t] is how far it has unfolded (0 folded under the box,
  /// 1 open). The arrow at its foot (or a tap on the box) folds it back; it
  /// only unfolds as far as the list is long, so the map stays below.
  Widget _buildGuide(S s, double t) {
    final nav = _navProgress;
    final cur = nav?.current;
    if (nav == null || cur == null) return const SizedBox.shrink();
    final idx = nav.steps.indexOf(cur);
    final first = widget.riderName.trim().split(' ').first;
    final rows = <Widget>[];
    for (var j = idx + 1; j < nav.steps.length; j++) {
      final st = nav.steps[j];
      final last = j == nav.steps.length - 1;
      final isArrive = st.maneuverType == 'arrive';
      final title = !isArrive
          ? (st.name.isNotEmpty ? st.name : st.instruction)
          : (last
              ? (_zone
                  ? widget.dropoffAddress // the zone's name
                  : (widget.toPickup
                      ? s.navPickUpName(first)
                      : s.navDropOffName(first)))
              : s.navStopOf(first));
      final sub = !isArrive || _zone
          ? ''
          : (last
              ? (widget.toPickup ? widget.pickupAddress : widget.dropoffAddress)
              : widget.stopLabel);
      final exit =
          isArrive ? null : _exitLabelFor(s, st.exitNumber, st.instruction);
      rows.add(Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
        // Hairlines between turns only — the first sits flush under the box.
        decoration: BoxDecoration(
          border: j == idx + 1
              ? null
              : Border(
                  top: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
                ),
        ),
        child: Row(
          children: [
            Icon(
                isArrive
                    ? Icons.location_on_rounded
                    : _maneuverIcon(st.maneuverType, st.modifier),
                color: Colors.white,
                size: 34),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 18,
                          fontWeight: FontWeight.w600)),
                  if (sub.isNotEmpty)
                    Text(sub,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.7),
                            fontSize: 14,
                            fontWeight: FontWeight.w500)),
                  if (exit != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: _exitChip(exit),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            // From the turn before: Mapbox's step distance runs from its
            // maneuver to the next one.
            Text(_fmtDist(nav.steps[j - 1].distanceMeters, s),
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.62),
                    fontSize: 15)),
          ],
        ),
      ));
    }
    final maxH = MediaQuery.maybeOf(context)?.size.height ?? 800;
    // Grows down inside the turn box's own glass: the top shows first, the
    // list is drawn whole and clipped while it folds — it never fades.
    return ClipRect(
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: t,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxH * 0.62),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ...rows,
                // Folds the list back up into the box (a tap on the box
                // does too).
                GestureDetector(
                  key: const ValueKey('nav-guide-fold-up'),
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    HapticService.lightImpact();
                    _setGuide(false);
                  },
                  child: Container(
                    height: 44,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(
                            color: Colors.white.withValues(alpha: 0.06)),
                      ),
                    ),
                    child: Icon(Icons.keyboard_arrow_up_rounded,
                        color: Colors.white.withValues(alpha: 0.7), size: 28),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// A highway ref never splits across lines: "I-459", "US-280" keep the
  /// number on the hyphen's line (a word joiner after it).
  static String _keepRefsWhole(String text) => text.replaceAllMapped(
      RegExp(r'([A-Za-z])-(\d)'), (m) => '${m[1]}-\u2060${m[2]}');

  /// The instruction made easy to read at a glance (owner 2026-11-02): the
  /// names the driver looks for — the road after "onto"/"hacia" and the
  /// place after "toward"/"en dirección a" — bold and white; the words
  /// around them softer. A sentence with none of those stays all bold.
  static final RegExp _namePart = RegExp(
      r'\b(onto|towards?|hacia|en dirección a|por)\s+(.+?)'
      r'(?=\s+(?:onto|towards?|hacia|en dirección a)\b|[.;]|$)',
      caseSensitive: false);

  List<TextSpan> _instructionSpans(String text) {
    final t = _keepRefsWhole(text);
    final matches = _namePart.allMatches(t).toList();
    if (matches.isEmpty) return [TextSpan(text: t)];
    final soft = TextStyle(
        color: Colors.white.withValues(alpha: 0.72),
        fontWeight: FontWeight.w500);
    final spans = <TextSpan>[];
    var at = 0;
    for (final m in matches) {
      final nameStart = m.start + m[0]!.length - m[2]!.length;
      spans.add(TextSpan(text: t.substring(at, nameStart), style: soft));
      spans.add(TextSpan(text: m[2]));
      at = m.end;
    }
    if (at < t.length) spans.add(TextSpan(text: t.substring(at), style: soft));
    return spans;
  }

  /// "Salida 245" / "Exit 245" for a freeway exit, or null. The exact exit
  /// number first (user spec 2026-09-30: "Salida 155, el numero correcto"):
  /// Mapbox's structured maneuver.exit, in the app's language. The text
  /// regex (both languages: "Take exit 155" / "Tome la salida 155") stays
  /// as the fallback for providers that carry no exit field.
  String? _exitLabelFor(S s, String exitNumber, String instruction) {
    if (exitNumber.isNotEmpty) return '${s.navExitNumber} $exitNumber';
    final m = RegExp(r'(?:exit|salida)\s+[0-9][0-9A-Za-z-]*',
            caseSensitive: false)
        .firstMatch(instruction);
    final raw = m?.group(0) ?? '';
    return raw.isEmpty ? null : raw[0].toUpperCase() + raw.substring(1);
  }

  /// The exit badge: an outlined box — only its border is gold, no fill
  /// (owner 2026-11-02: "en un cuadro encerrado que no sea dorado, quiero
  /// que los bordes solamente sean dorados"), white number.
  Widget _exitChip(String label) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _gold, width: 1.5),
        ),
        child: Text(
          label,
          maxLines: 1,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w800,
          ),
        ),
      );

  /// Small status pill under the maneuver bar (Rerouting… / offline).
  Widget _buildNavPill(String label, {bool spinner = false, IconData? icon}) {
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: _navyBar.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _gold.withValues(alpha: 0.35)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (spinner) ...[
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: _gold,
              ),
            ),
            const SizedBox(width: 8),
          ] else if (icon != null) ...[
            Icon(icon, color: _gold, size: 13),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: _gold,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Centered recovery card (GPS down / route error) — the honest face of a
  /// failure, with the way out on it, instead of a blank page.
  Widget _buildNavCard({
    required IconData icon,
    required String title,
    String? body,
    required List<({String label, bool filled, VoidCallback onTap})> buttons,
  }) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _navyBar.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: _gold.withValues(alpha: 0.3)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.5),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: _gold, size: 34),
          const SizedBox(height: 10),
          Text(
            title,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (body != null) ...[
            const SizedBox(height: 6),
            Text(
              body,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 12.5,
                height: 1.4,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              for (var i = 0; i < buttons.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(child: _navCardButton(buttons[i])),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _navCardButton(({String label, bool filled, VoidCallback onTap}) b) {
    if (b.filled) {
      return ElevatedButton(
        onPressed: b.onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: _gold,
          foregroundColor: Colors.black,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          elevation: 0,
          padding: const EdgeInsets.symmetric(vertical: 12),
        ),
        child: Text(
          b.label,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
        ),
      );
    }
    return OutlinedButton(
      onPressed: b.onTap,
      style: OutlinedButton.styleFrom(
        side: const BorderSide(color: Colors.white24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(vertical: 12),
      ),
      child: Text(
        b.label,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      ),
    );
  }

  IconData _maneuverIcon(String type, String modifier) {
    if (type == 'arrive') return Icons.place_rounded;
    if (type == 'roundabout' || type == 'rotary') {
      return Icons.roundabout_left_rounded;
    }
    if (type == 'merge') return Icons.merge_rounded;
    if (type == 'fork') {
      return modifier.contains('left')
          ? Icons.fork_left_rounded
          : Icons.fork_right_rounded;
    }
    if (type == 'on ramp' || type == 'off ramp') {
      return modifier.contains('left')
          ? Icons.ramp_left_rounded
          : Icons.ramp_right_rounded;
    }
    if (modifier.contains('uturn')) return Icons.u_turn_left_rounded;
    if (modifier.contains('sharp left')) return Icons.turn_sharp_left_rounded;
    if (modifier.contains('sharp right')) {
      return Icons.turn_sharp_right_rounded;
    }
    if (modifier.contains('slight left')) {
      return Icons.turn_slight_left_rounded;
    }
    if (modifier.contains('slight right')) {
      return Icons.turn_slight_right_rounded;
    }
    if (modifier.contains('left')) return Icons.turn_left_rounded;
    if (modifier.contains('right')) return Icons.turn_right_rounded;
    return Icons.straight_rounded;
  }

  /// The speed with the posted limit on top, one card (owner 2026-12-11,
  /// option 1): see NavSpeedCard.
  Widget _buildSpeedBox() => NavSpeedCard(
        mph: (_speedMps * 2.23694).round(),
        limit: _speedLimitMph,
        stale: _speedStale,
      );

  Widget _roundMapBtn({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    int quarterTurns = 0,
  }) {
    return Tooltip(
      message: tooltip,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: _navyBar.withValues(alpha: 0.92),
            shape: BoxShape.circle,
            border: Border.all(color: _gold.withValues(alpha: 0.35), width: 1),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.4),
                blurRadius: 10,
                offset: const Offset(0, 3),
              ),
            ],
          ),
          child: RotatedBox(
            quarterTurns: quarterTurns,
            child: Icon(icon, color: _gold, size: 22),
          ),
        ),
      ),
    );
  }

}

/// One traffic light / stop sign on the route: its parsed location and kind
/// plus the arc-length where it sits, so the trim cursor can eat it the
/// moment the driver passes — the annotation handle rides along.
class _NavSign {
  _NavSign({required this.s, required this.f});

  final double s;
  final NavFurniture f;
  mapbox.PointAnnotation? annot;
}

/// Everything a route needs to be put on the map again with no request —
/// the way around ("Cambiar ruta") or the old route given back (owner
/// 2026-12-14, "Evitar").
class _RouteBundle {
  const _RouteBundle({
    required this.points,
    required this.routeLenM,
    required this.steps,
    required this.limits,
    required this.furniture,
    required this.crossings,
    required this.incidents,
    this.traffic = NavRouteTraffic.empty,
    this.etaSecs,
  });

  _RouteBundle.fromResult(RouteResult r)
      : points = r.points,
        routeLenM = 0,
        steps = r.steps,
        limits = r.speedLimits,
        furniture = r.furniture,
        crossings = r.crossings,
        incidents = r.incidents,
        traffic = r.traffic,
        etaSecs = r.durationSeconds;

  final List<LatLng> points;
  final double routeLenM; // 0 = measured when applied
  final List<NavStep> steps;
  final SpeedLimits limits;
  final List<NavFurniture> furniture;
  final List<LatLng> crossings;
  final List<NavIncident> incidents;
  final NavRouteTraffic traffic;
  final int? etaSecs;
}
