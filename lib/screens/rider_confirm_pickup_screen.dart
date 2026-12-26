import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart' show kIsWeb, ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';
import 'package:flutter_compass/flutter_compass.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import '../config/api_keys.dart';
import '../config/map_theme.dart';
import '../config/mapbox_config.dart';
import '../config/page_transitions.dart';
import '../map/map_surface_coordinator.dart';
import '../models/lat_lng.dart';
import '../services/api_service.dart';
import '../services/directions_service.dart';
import '../services/haptic_service.dart';
import '../services/socket_service.dart';
import '../utils/fix_kinematics.dart';
import '../utils/free_wait.dart';
import '../utils/mapbox_safe.dart';
import 'package:url_launcher/url_launcher.dart';
import '../utils/route_splice.dart';
import '../utils/pickup_wait_clock.dart';
import '../utils/server_time.dart';
import '../utils/smooth_motion.dart';
import '../widgets/neu_style.dart';
import '../widgets/glass_notification_banner.dart';
import '../widgets/static_route_preview.dart';
import '../widgets/verified_avatar.dart';
import '../widgets/tracking/vehicle_identity.dart';
import '../utils/name_helper.dart' as nh;
import '../l10n/app_localizations.dart';
import 'chat_screen.dart';
import 'help_screen.dart';

/// Find-My pickup screen, shown to the rider when the driver arrives
/// (docs/mockups/find_my_pickup_mockup.html is the approved design).
///
/// Nothing here is pressed to confirm: the phone watches its own GPS against
/// the driver's live position, points a compass arrow at them, and flips to
/// FOUND — green ring, check, glow, pill — while the rider stands at the car
/// (adaptive radius, two consecutive fixes; it flips back to FINDING if they
/// walk away). FOUND writes nothing: the rider reads the 4-digit code to the
/// driver and the driver's PIN entry is the only thing that unlocks Start
/// Ride. The screen NEVER closes by itself: it leaves only when the driver
/// starts the trip (a green "starting your ride" beat, then the fade-out) or
/// when the trip is cancelled (wait timeout).
class RiderConfirmPickupScreen extends StatefulWidget {
  /// Bumped by the tracking screen the instant the DRIVER presses Start
  /// (in_trip lands): the page flips to its green FOUND state immediately,
  /// and the caller fades the whole page out right after — found, then gone,
  /// never a snap (user spec 2026-08-05).
  static final ValueNotifier<int> externalStartPulse = ValueNotifier<int>(0);

  const RiderConfirmPickupScreen({
    super.key,
    required this.driverName,
    required this.vehicleDesc,
    required this.firestoreTripId,
    required this.onConfirmed,
    this.onCancelled,
    this.tripId,
    this.driverPhotoUrl,
    this.driverId,
    this.driverRating,
    this.vehiclePlate,
    this.rideTier,
    this.isAirportTrip = false,
    this.driverPosOf,
    this.driverPhone,
    this.initialDriverPos,
  });

  /// The driver's live position at push time (user spec 2026-09-17): the
  /// mini map must be ALREADY LOADED when the rider lands on this page —
  /// seeded into `_lastDriverPos` + the car's smoother in initState, so the
  /// boot camera centers on the real spot (never the (0,0) ocean) and the
  /// stand-in has an anchor from frame one.
  final LatLng? initialDriverPos;

  /// For the Call round button (Find-My style bottom row).
  final String? driverPhone;

  final String driverName;
  final String vehicleDesc;
  final String? firestoreTripId;
  final int? tripId;
  final String? driverPhotoUrl;
  final String? driverId;
  final double? driverRating;
  final String? vehiclePlate;
  /// Optional: 'standard' | 'premium' | 'vip'. If null we infer from vehicleDesc.
  final String? rideTier;
  /// Airport rides keep the standard $0.40/min wait fee; the free minutes
  /// do not change (5, or 10 on VIP — lib/utils/free_wait.dart).
  final bool isAirportTrip;

  /// Live driver position, read on every rider GPS fix — feeds the compass
  /// arrow, the animated distance readout, the proximity FOUND latch and the
  /// mini map's car marker. Null (or a 0,0 reading) keeps the screen in
  /// follow-the-arrow copy with no distance shown.
  final LatLng Function()? driverPosOf;

  /// Called ONLY when the driver starts the trip from their side — never
  /// from proximity. FOUND is pure UI (it writes nothing); this screen
  /// stays up until the trip starts or is cancelled.
  final VoidCallback onConfirmed;

  /// Called when the trip is cancelled (e.g., auto-cancel due to wait timeout).
  final VoidCallback? onCancelled;

  @override
  State<RiderConfirmPickupScreen> createState() =>
      _RiderConfirmPickupScreenState();
}

class _RiderConfirmPickupScreenState extends State<RiderConfirmPickupScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const _gold = Color(0xFFE8C547);
  static const _green = Color(0xFF22C55E);
  static const _red = Color(0xFFEF4444);
  // Neumorphic base, not pure black: on #000000 the soft shadows that make
  // the style read simply do not show (see neu_style.dart).
  static const _bg = neuBase;

  // The little clock hand next to the wait label: one turn every 2 s.
  //
  // It used to ride a 12 s AnimationController on repeat — a frame of the
  // whole page (over a live map) on EVERY vsync, for as long as the rider
  // waits, to move an 11 px hand. The hand's tip travels ~12 px a second,
  // so a step every [_kClockStepMs] (the first vsync after it: ~20 a
  // second) moves it well under a pixel: the same sweep at a third (or a
  // sixth, on 120 Hz) of the frames.
  //
  // Each step is one tick of a Ticker, started by a timer: a Ticker is
  // silent while this page is covered (the chat) or the app is in the
  // background, so the hand costs nothing there.
  static const int _kClockStepMs = 45;
  static const int _kClockCycleMs = 12000;
  final ValueNotifier<double> _clockPhase = ValueNotifier<double>(0);
  final Stopwatch _clockWatch = Stopwatch();
  Timer? _clockTimer;
  Ticker? _clockTicker;
  bool _clockOn = false;

  void _startClock() {
    _clockOn = true;
    _clockWatch.start();
    _armClock();
  }

  void _armClock() {
    _clockTimer?.cancel();
    _clockTimer = Timer(const Duration(milliseconds: _kClockStepMs), () {
      _clockTimer = null;
      if (!mounted || !_clockOn) return;
      final t = _clockTicker ??= createTicker(_onClockFrame);
      if (!t.isActive) t.start();
    });
  }

  void _onClockFrame(Duration _) {
    _clockTicker?.stop();
    if (!mounted || !_clockOn) return;
    _clockPhase.value =
        (_clockWatch.elapsedMilliseconds % _kClockCycleMs) / _kClockCycleMs;
    _armClock();
  }

  void _stopClock() {
    _clockOn = false;
    _clockTimer?.cancel();
    _clockTimer = null;
    if (_clockTicker?.isActive ?? false) _clockTicker!.stop();
    _clockWatch.stop();
  }

  /// Timers that were running when the app left the screen — the ones to
  /// bring back when it returns (never one the trip itself had stopped).
  bool _pausedWaitTimer = false;
  bool _pausedSampleTimer = false;
  bool _appPaused = false;

  late final AnimationController _fadeInCtrl;
  late final Animation<double> _fadeInAnim;

  late final AnimationController _fadeOutCtrl;
  late final Animation<double> _fadeOutAnim;

  bool _driverStarted = false; // driver slid Start Trip — green overlay + exit
  StreamSubscription? _tripSub;

  /// 4-digit pickup code, from the rider's own trip read ([_loadPickupPin]);
  /// older servers also mirror it onto the trip doc. Null until it lands —
  /// the PIN block stays hidden.
  String? _pickupPin;
  Timer? _pinRetryTimer;
  int _pinReads = 0;

  // ── Proximity FOUND latch + compass arrow ──
  // The phone watches its own GPS against the driver's live position, points
  // an arrow at them, and the moment the rider is within 2 m for two
  // consecutive fixes it flips green (FOUND) and writes the confirm flag.
  StreamSubscription<Position>? _riderGpsSub;
  StreamSubscription<CompassEvent>? _compassSub;

  /// Straight-line meters to the driver; negative until both fixes exist.
  double _distanceM = -1;

  /// Bearing rider→driver, degrees clockwise from true north.
  double _bearingToDriver = 0;

  /// Device compass heading (degrees). 0 when the device has no
  /// magnetometer — the arrow then points north-referenced.
  ///
  /// A notifier, not setState: the compass speaks many times a second and
  /// a phone in a hand never holds still — every 1.5° used to rebuild the
  /// whole page (the map, the card, the code) to turn one 26 px arrow.
  /// Only the needle listens.
  final ValueNotifier<double> _heading = ValueNotifier<double>(0);

  bool _driverDetected = false; // FOUND state — reversible (unlatches when the rider walks away)
  int _closeFixes = 0;

  /// FOUND enters when two consecutive fixes land inside the proximity
  /// radius. The radius models the COMBINED noise of two phones (user
  /// report 2026-09-17): the rider fix's accuracy plus a flat 8 m for the
  /// driver's fix (the relay carries no accuracy), floored at 12 m — ~40 ft
  /// is "at the car" — and never past [_kDetectMaxMeters], or a basement
  /// fix would mark FOUND a block away.
  static const double _kDetectFloorMeters = 12.0;
  static const double _kDriverNoiseMeters = 8.0;
  static const double _kDetectMaxMeters = 30.0;

  /// FOUND exits only past radius + this buffer (again two consecutive
  /// fixes), so jitter straddling the boundary never flaps the state.
  static const double _kExitBufferMeters = 5.0;

  /// The card (owner 2026-12-11, option B): measured, so the map frames
  /// the car and the rider in what is left above it.
  final GlobalKey _cardKey = GlobalKey();
  late final Animation<Offset> _cardSlide;

  /// The needle's turns, unwrapped: bearing − heading crossing 0°/360°
  /// must turn the short way, never a full spin.
  double _needleTurns = 0;

  /// Seconds from when the early arrival was learned to the pickup time —
  /// the ring empties over that span.
  int _earlySpanSec = 0;

  // ── Wait time fee tracking (Uber/Lyft style) ──
  // Free minutes: 5, or 10 on VIP (owner 2026-12-14, freeWaitSecondsFor —
  // the trip's own vehicle_type wins once the trip read lands). Airport
  // only changes the per-minute rate.
  // Free wait counts DOWN (gold); after it expires we count UP and accrue
  // a per-minute charge that will be added to the final fare. Auto-cancel
  // is enforced by the backend / dispatch — this UI only displays state.
  int _freeWaitSec = kFreeWaitMinutes * 60;
  late final double _waitFeePerMin;
  Timer? _waitTimer;
  // Seconds elapsed since the driver arrived. Drives both the count-down
  // (while < _freeWaitSec) and the count-up (while >= _freeWaitSec).
  // Always "now minus the wait's start" (owner 2026-12-25): it was a counter
  // that began at 0 when this page opened and added 1 per tick, so closing
  // and reopening the app gave a fresh 5:00 and time in the background was
  // never counted.
  int _waitElapsedSec = 0;

  /// The wait's start from the server's clock (pickup_wait_clock.dart):
  /// the driver's arrival, or the reservation's time when he came early.
  DateTime? _waitStart;

  /// Until that read lands (or with a server that predates it): this page's
  /// own opening.
  final DateTime _openedAt = DateTime.now();
  int _waitReads = 0;

  /// A reservation's pickup time while it is still ahead (owner 2026-11-03,
  /// like Lyft): the driver came early, the ring stays full and still until
  /// then — the server starts the wait there too (wait_clock_start).
  DateTime? _waitStartsAt;

  /// The plate's state ('' until the trip read lands).
  String _plateState = '';

  // ── Mini map (the app's one native Mapbox surface) ──
  /// Identifies this screen to [MapSurfaceCoordinator]. The page is an
  /// inline overlay on top of the rider tracking screen, which holds the
  /// surface until we ask for it — and takes it back when we leave.
  static const String _mapSurfaceOwner = 'RiderFindMyPickup';

  /// The MapWidget mounts only once the coordinator confirms the tracking
  /// screen's surface is gone. Until then the StaticRoutePreview image
  /// stands in, so the strip is never blank.
  bool _miniMapMounted = false;

  mapbox.MapboxMap? _miniMap;
  mapbox.CircleAnnotationManager? _riderDotMgr;
  mapbox.PointAnnotationManager? _carMgr;
  mapbox.CircleAnnotation? _riderDotAnnot;
  mapbox.CircleAnnotation? _riderHaloAnnot;
  mapbox.PointAnnotation? _carAnnot;
  Uint8List? _carBytes;

  /// The DRIVER car glides through SmoothMotion (a relayed feed arrives in
  /// bursts — the engine paces it). The RIDER dot does NOT (user spec
  /// 2026-09-17): this screen reads the phone's OWN GPS stream, which is
  /// already the exact, current position — smoothing it made the dot sit
  /// ~a metre behind the walking rider. `_riderRaw` is the last accepted
  /// fix, held only while the fix reports ~no speed (parked wander is
  /// noise); the moment the rider walks, the dot is on them.
  LatLng? _riderRaw;
  final _driverMotion = SmoothMotion();
  Ticker? _mapTicker;
  Duration _mapLastTick = Duration.zero;
  bool _markersSyncing = false;

  /// [_syncMiniMapMarkers] is running / was asked again while it ran.
  /// Three callers (the GPS handler, the map tick and the layer setup)
  /// used to overlap: each saw "no marker yet" while the first create was
  /// still in flight and made its own — two cars and two gold dots.
  bool _markerSyncRunning = false;
  bool _markerSyncAgain = false;

  /// The layer setup in flight: map-created and style-loaded both run it.
  Future<void>? _layersSetup;

  /// Throttle for the distance/bearing refresh that rides the map ticker —
  /// the rider's own GPS can go quiet while the driver walks the last
  /// metres over, and the readout + arrow must not freeze on the last fix.
  Duration _lastDistTick = Duration.zero;

  /// driverPosOf is a pull callback, not a stream — sampled at 1 Hz.
  Timer? _driverSampleTimer;
  StreamSubscription<Map<String, dynamic>>? _driverLocSub;
  double? _lastDriverFixAtMs, _lastDriverFixLat, _lastDriverFixLng;
  LatLng? _prevDriverFix;
  LatLng? _lastDriverPos;

  // Driving route rider→driver, fetched for ONE job (user spec 2026-09-17):
  // snapping the car marker onto the road. It is never drawn — the mini map
  // shows the gold dot and the car, no route line.
  List<LatLng> _snapRoute = const [];
  LatLng? _snapAnchorRider;
  LatLng? _snapAnchorDriver;
  bool _snapFetching = false;
  DateTime _lastSnapFetchAt = DateTime(2000);

  // Camera fit throttle state.
  DateTime _lastFitAt = DateTime(2000);
  LatLng? _fitRiderAnchor;
  LatLng? _fitDriverAnchor;

  /// Set on the first user pan/zoom (the strip is interactive now): the
  /// auto-fit must never drag the camera back once the rider takes it —
  /// the same latch map_picker_screen uses.
  bool _userTookCamera = false;

  /// False until the first REAL fit lands. Scroll/zoom events before that
  /// are the map initializing, not the rider — latching _userTookCamera off
  /// them blocked every refit and the strip stayed on the (0,0) ocean:
  /// "el mini mapa se queda asi, no carga nada" (user report 2026-09-17).
  bool _bootFitted = false;

  // ── Mini-map self-healing (user report 2026-09-19: the strip stayed on
  // the static stand-in with tiny pins on an iPhone 16): a tile/style load
  // error parked the strip on the stand-in FOREVER — nobody retried. Now
  // each load error schedules a fresh mount (3 s backoff, 3 attempts), and
  // a successful style-load cancels the cycle. If all three fail the cause
  // is not transient (older/slower device), so a slow retry every 30 s
  // keeps trying for the life of the page instead of giving up forever.
  int _miniMapGen = 0;
  int _miniMapRetries = 0;
  Timer? _miniMapRetryTimer;
  Timer? _miniMapSlowTimer;
  static const _miniMapMaxRetries = 3;

  void _scheduleMiniMapRetry() {
    if (_driverStarted) return;
    _miniMapRetryTimer?.cancel();
    if (_miniMapRetries >= _miniMapMaxRetries) {
      _armMiniMapSlowRetry();
      return;
    }
    final attempt = ++_miniMapRetries;
    debugPrint(
        '[ConfirmPickup] mini-map retry $attempt/$_miniMapMaxRetries in 3 s');
    _miniMapRetryTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || _miniMapMounted || _driverStarted) return;
      _miniMapGen++; // fresh ValueKey → the MapWidget rebuilds from scratch
      setState(() => _miniMapMounted = true);
    });
  }

  /// The quick retries are spent: keep trying slowly. Self-heals the moment
  /// the device's map can mount again — the rider never lands on the static
  /// stand-in for the rest of the pickup window.
  void _armMiniMapSlowRetry() {
    if (_miniMapSlowTimer != null || _driverStarted) return;
    _miniMapSlowTimer = Timer.periodic(const Duration(seconds: 30), (t) {
      if (!mounted || _driverStarted) {
        t.cancel();
        return;
      }
      if (_miniMapMounted) {
        t.cancel();
        _miniMapSlowTimer = null;
        return;
      }
      _miniMapRetries = 0; // another quick cycle gets its shot first
      _miniMapGen++;
      setState(() => _miniMapMounted = true);
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    RiderConfirmPickupScreen.externalStartPulse.addListener(_onExternalStart);

    // Preloaded positions (user spec 2026-09-17): the strip must be already
    // loaded when the rider lands — the driver's spot comes in from the
    // tracking screen, the rider's own from the OS's last-known fix (free,
    // no wait). The live feeds overwrite both within a second.
    final d0 = widget.initialDriverPos;
    if (d0 != null &&
        isValidLatLng(d0.latitude, d0.longitude) &&
        !(d0.latitude == 0 && d0.longitude == 0)) {
      _lastDriverPos = d0;
      _driverMotion.snapTo(d0.latitude, d0.longitude);
    }
    Geolocator.getLastKnownPosition().then((pos) {
      if (!mounted || pos == null || _riderRaw != null) return;
      _riderRaw = LatLng(pos.latitude, pos.longitude);
      _refreshDistanceBearing();
    }).catchError((_) {});

    // ── Wait time policy per tier (Uber/Lyft inspired) ──
    //
    // rideTier arrives as whatever the caller had on hand: a picker
    // display name ('SUV XL', 'VIP', 'BLACK'), a backend vehicle_type
    // ('black', 'suv_xl') on resume paths, or a legacy tier key. Left
    // raw, the switch below matched only exact 'vip'/'premium' and every
    // Black/SUV XL trip fell to the standard 2-min/$0.40 policy while
    // the backend charged the 5-min/$1.00 one (trips.py
    // _WAIT_POLICY_BY_TYPE). Normalize onto the backend's groups first.
    final tier = _normalizeWaitTier(
        widget.rideTier ?? '', widget.vehicleDesc);
    // 5 free minutes on every ride, airport included (owner 2026-11-03),
    // 10 on VIP (owner 2026-12-14) — trips.py _free_wait_minutes. From the
    // trip's tier only, never the car: a VIP car can serve a Premium trip.
    _freeWaitSec = freeWaitSecondsFor(widget.rideTier);
    if (widget.isAirportTrip) {
      _waitFeePerMin = 0.40;
    } else {
      switch (tier) {
        case 'vip':
          _waitFeePerMin = 1.00;
          break;
        case 'premium':
          _waitFeePerMin = 0.60;
          break;
        default: // standard
          _waitFeePerMin = 0.40;
      }
    }
    // 1 Hz tick — cheap, drives both phases of the timer.
    _startWaitTimer();
    unawaited(_loadReservationTime());
    unawaited(_loadPickupPin());

    // Content fade-in
    _fadeInCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _fadeInAnim = CurvedAnimation(parent: _fadeInCtrl, curve: Curves.easeOut);
    // The card rises into place as the page fades in (owner 2026-12-11:
    // "debe abrir animada smooth y cerrarse igual").
    _cardSlide = Tween<Offset>(
      begin: const Offset(0, 0.28),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _fadeInCtrl, curve: Curves.easeOutCubic));
    _fadeInCtrl.forward();

    // The little clock hand — see [_clockPhase].
    _startClock();

    // Fade out when the driver starts the trip
    _fadeOutCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
    _fadeOutAnim =
        CurvedAnimation(parent: _fadeOutCtrl, curve: Curves.easeInOut);

    // Listen for the pickup PIN, the driver starting the trip, and cancels.
    _listenForTripStart();

    // Proximity + compass — the FOUND latch.
    _startProximityWatch();

    // The mini map takes the app's one native Mapbox surface from the rider
    // tracking screen underneath — through the coordinator, never alongside
    // it (two live surfaces close the app on iOS). Web has no surface limit
    // but mapbox_maps_flutter does not run there at all: the static stand-in
    // stays up for the whole page lifetime on web.
    if (!kIsWeb) {
      _acquireMapSurface();
      if (widget.driverPosOf != null) _startDriverSampleTimer();
      // The live relay is the primary driver feed (2026-09-14): the socket
      // pushes every fix at the driver's own 250–400 ms cadence, so the car
      // glides with the same freshness as the tracking map. The 1 Hz pull
      // sample above stays only as a fallback for quiet-relay paths.
      _startDriverRelayWatch();
    }
  }

  /// The wait count. It reads the clock every time (never adds one per
  /// tick), so stopping it in the background and starting it again on
  /// return cannot lose or reset a second (rule 149).
  void _startWaitTimer() {
    _waitTimer?.cancel();
    _waitTimer = Timer.periodic(const Duration(seconds: 1), (_) => _waitTick());
  }

  void _waitTick() {
    if (!mounted || _driverStarted) return;
    final holdUntil = _waitStartsAt;
    if (holdUntil != null && DateTime.now().isBefore(holdUntil)) return;
    final elapsed = pickupWaitElapsed(_waitStart ?? holdUntil ?? _openedAt);
    if (elapsed != _waitElapsedSec) {
      setState(() => _waitElapsedSec = elapsed);
    }
  }

  void _startDriverSampleTimer() {
    _driverSampleTimer?.cancel();
    _driverSampleTimer = Timer.periodic(
        const Duration(seconds: 1), (_) => _sampleDriverPosition());
  }

  /// App to the background / back (phone locked, another app in front).
  ///
  /// Background: the compass, this page's GPS stream (best-for-navigation,
  /// no distance filter) and the 1 s / 50 ms timers stop — FOUND is pure
  /// on-screen state and nobody is looking. What decides the trip keeps
  /// listening: the trip document (start / cancel), the driver's relay and
  /// the tracking screen's own poll underneath.
  ///
  /// Foreground: everything starts again and the wait count is read at
  /// once, from the clock.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_appPaused) return;
      _appPaused = false;
      if (!mounted || _driverStarted) return;
      _startClock();
      if (_pausedWaitTimer) {
        _startWaitTimer();
        _waitTick();
      }
      if (_pausedSampleTimer) _startDriverSampleTimer();
      _startProximityWatch();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (_appPaused) return;
      _appPaused = true;
      _stopClock();
      _pausedWaitTimer = _waitTimer?.isActive ?? false;
      _waitTimer?.cancel();
      _pausedSampleTimer = _driverSampleTimer?.isActive ?? false;
      _driverSampleTimer?.cancel();
      _stopProximityWatch();
    }
  }

  /// Claim the one live Mapbox surface, then mount the mini map.
  ///
  /// [surfaceRemoved] is what makes our own revoke honest: flipping the flag
  /// only schedules the rebuild, so we wait for the frames that unmount the
  /// widget before telling the coordinator we are clear.
  Future<void> _acquireMapSurface() async {
    await MapSurfaceCoordinator.instance.acquire(
      owner: _mapSurfaceOwner,
      onRevoke: () async {
        if (!mounted || !_miniMapMounted) return;
        _dropMiniMapHandles();
        setState(() => _miniMapMounted = false);
        await surfaceRemoved();
      },
    );
    if (!mounted) {
      // Disposed while waiting our turn — do not leave the coordinator
      // holding a claim for a screen that no longer exists.
      MapSurfaceCoordinator.instance.release(_mapSurfaceOwner);
      return;
    }
    setState(() => _miniMapMounted = true);
  }

  /// Every annotation handle belongs to the PlatformView being torn down —
  /// they all die with it. Nulling them is what keeps a late ticker tick
  /// from writing into a destroyed native map.
  void _dropMiniMapHandles() {
    _miniMap = null;
    _riderDotMgr = null;
    _carMgr = null;
    _riderDotAnnot = null;
    _riderHaloAnnot = null;
    _carAnnot = null;
  }

  /// Watch the rider's own GPS against the driver's live position: keep the
  /// arrow pointed, the distance readout fresh, the mini map's rider dot
  /// gliding, and flip FOUND on/off as consecutive fixes land inside/outside
  /// the adaptive proximity radius.
  void _startProximityWatch() {
    if (kIsWeb) return; // browser GPS is too coarse to point or detect with
    if (widget.driverPosOf == null) return;

    // Called again when the app comes back to the foreground: never two
    // listeners on the same sensor.
    _stopProximityWatch();

    // Compass heading (magnetometer). Some devices have none — events just
    // never arrive and the arrow stays north-referenced.
    try {
      _compassSub = FlutterCompass.events?.listen((event) {
        final h = event.heading;
        if (h == null || !mounted) return;
        // Only the needle rebuilds — see [_heading].
        if ((h - _heading.value).abs() > 1.5) _heading.value = h;
      });
    } catch (_) {}

    _riderGpsSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.bestForNavigation,
        distanceFilter: 0,
      ),
    ).listen((pos) {
      if (!mounted || _driverStarted) return;

      // The mini map's gold dot IS the phone's exact fix (user spec
      // 2026-09-17) — no smoother trailing a metre behind a walking rider.
      // Held only while the fix reports ~no speed (<0.6 m/s): parked wander
      // is noise; the instant the rider walks, the dot is on them.
      // The MEASURED speed only (regla #32): Android writes 0.0 when it did
      // not measure one, and a raw 0 read as "standing" froze the dot on the
      // first fix while the rider walked (owner 2026-12-11, "no está
      // marcando la ubicación real del rider").
      final spd = measuredSpeedMps(pos);
      if (_riderRaw == null || spd == null || spd >= 0.6) {
        _riderRaw = LatLng(pos.latitude, pos.longitude);
      }
      _ensureMapTicker();
      if (!_markersSyncing) {
        _markersSyncing = true;
        _syncMiniMapMarkers().whenComplete(() => _markersSyncing = false);
      }

      // Distance, arrow and FOUND detection all read the driver's PHONE —
      // the last raw fix from the relay (_lastDriverPos), never the snapped
      // map marker and never a marked-arrival point. The pull callback is
      // only the bootstrap before the first relay packet lands.
      final driver = _lastDriverPos ?? widget.driverPosOf!();
      if (driver.latitude == 0 && driver.longitude == 0) return;

      final meters = Geolocator.distanceBetween(
          pos.latitude, pos.longitude, driver.latitude, driver.longitude);
      final bearing = Geolocator.bearingBetween(
          pos.latitude, pos.longitude, driver.latitude, driver.longitude);

      setState(() {
        _distanceM = meters;
        _bearingToDriver = (bearing + 360) % 360;
      });

      // Detection: two consecutive fixes inside the radius latch FOUND —
      // a single GPS spike through the threshold cannot trigger it,
      // instant in practice (fixes arrive ~1/s) without being gullible.
      // The radius models the COMBINED noise of two phones (user report
      // 2026-09-17: side-by-side phones read 15-20 ft apart from pure GPS
      // noise and never latched): the rider fix's own accuracy plus a flat
      // 8 m for the driver's fix (the relay carries no accuracy), floored
      // at 12 m — ~40 ft IS "at the car". FOUND is reversible: two
      // consecutive fixes past radius + buffer drop back to FINDING.
      final radius = math.min(
          math.max(pos.accuracy + _kDriverNoiseMeters, _kDetectFloorMeters),
          _kDetectMaxMeters);
      if (_driverDetected) {
        if (meters > radius + _kExitBufferMeters) {
          _closeFixes++;
          if (_closeFixes >= 2) _unlatchFound();
        } else {
          _closeFixes = 0;
        }
      } else {
        if (meters <= radius) {
          _closeFixes++;
          if (_closeFixes >= 2) _latchFound();
        } else {
          _closeFixes = 0;
        }
      }
    }, onError: (Object e) {
      debugPrint('[ConfirmPickup] rider GPS stream error: $e');
    });
  }

  /// Stop the compass and this page's GPS stream (app in the background,
  /// or about to be started again).
  void _stopProximityWatch() {
    _compassSub?.cancel();
    _compassSub = null;
    _riderGpsSub?.cancel();
    _riderGpsSub = null;
  }

  /// Two consecutive fixes within the radius: FOUND — green ring, check,
  /// glow, pill. Pure UI state (user spec 2026-09-16): it writes NOTHING —
  /// the rider still has to read the 4-digit code to the driver, and the
  /// driver's PIN entry is the only thing that unlocks Start Ride. It
  /// NEVER closes the screen: only the driver starting the trip (or a
  /// cancellation) does that.
  void _latchFound() {
    if (_driverDetected || _driverStarted) return;
    _driverDetected = true;
    HapticService.heavyImpact();
    setState(() {});
  }

  /// Two consecutive fixes past radius + buffer: back to FINDING — white
  /// ring, arrow, pill. The rider walked away from the car; walking back
  /// re-latches FOUND.
  void _unlatchFound() {
    if (!_driverDetected || _driverStarted) return;
    _driverDetected = false;
    HapticService.lightImpact();
    setState(() {});
  }

  /// Listen to Firestore for the pickup PIN, the trip status changing to
  /// in_progress/in_trip, or cancelled.
  void _listenForTripStart() {
    final fsId = widget.tripId != null
        ? 'sql_${widget.tripId}'
        : widget.firestoreTripId;
    if (fsId == null || fsId.isEmpty) return;

    _tripSub = FirebaseFirestore.instance
        .collection('trips')
        .doc(fsId)
        .snapshots()
        .listen((snap) {
      if (!mounted || _driverStarted) return;
      final data = snap.data();
      if (data == null) return;

      // Older servers mirror the pickup code onto the trip doc at
      // "arrived"; the current one leaves it off for this build (it reads
      // it in _loadPickupPin). Absent → the PIN block stays hidden.
      final pin = (data['pickup_pin'] ?? '').toString().trim();
      if (pin.isNotEmpty && pin != _pickupPin) {
        setState(() => _pickupPin = pin);
      }

      final status = (data['status'] ?? '').toString().toLowerCase().trim();

      // Trip started by the driver — and ONLY that. A startedAt-style
      // timestamp used to count as a start too, and any sync that lands one
      // early (a resumed doc, a backfill) showed "Trip confirmed!" for a
      // Start Trip the driver never pressed. The status is the one signal
      // that means Start Trip: it is written by the driver's own button and
      // by nothing else.
      if (status == 'in_trip' ||
          status == 'in_progress' ||
          status == 'rider_onboard' ||
          status == 'trip_started') {
        _onDriverStartedTrip();
        return;
      }

      // Trip cancelled (e.g., auto-cancel due to wait timeout)
      if (status == 'cancelled' || status == 'canceled') {
        _onTripCancelled(data);
      }
    }, onError: (Object e) {
      // This screen has a REST poll behind it, so a rejected snapshot
      // costs latency rather than correctness. Untreated it was an
      // unhandled error on the rider's most important screen.
      debugPrint('[ConfirmPickup] trip snapshot rejected: $e');
    });
  }

  /// Called when the trip is cancelled while waiting at pickup.
  /// Shows appropriate message and navigates back.
  void _onTripCancelled(Map<String, dynamic> data) {
    final cancelReason = (data['cancel_reason'] ??
            data['cancelReason'] ??
            data['cancellation_reason'] ??
            '')
        .toString()
        .toLowerCase();

    final isWaitTimeout = cancelReason.contains('wait_timeout') ||
        cancelReason.contains('no_show');

    _waitTimer?.cancel();

    if (!mounted) return;

    // The glass banner at the top (owner spec 2026-11-01), before
    // navigating — it rides the root overlay, so it stays up on the screen
    // the rider lands on.
    final s = S.of(context);
    GlassNotificationBanner.show(
      context: context,
      title: s.tripCancelled,
      body: isWaitTimeout ? s.riderMissedPickupBody : null,
      icon: Icons.close_rounded,
    );

    // Delay to let user read the message, then call onCancelled or pop
    Future.delayed(const Duration(seconds: 3), () {
      if (!mounted) return;
      if (widget.onCancelled != null) {
        widget.onCancelled!();
      } else {
        Navigator.of(context).pop();
      }
    });
  }

  /// Called when the driver starts the ride from their side: green
  /// full-screen confirmation beat, then the page fades out — the ONLY
  /// path that invokes widget.onConfirmed.
  Future<void> _onDriverStartedTrip() async {
    if (_driverStarted) return;
    _driverStarted = true;
    HapticService.mediumImpact();
    setState(() {});

    // Let the rider read the green "driver confirmed · starting your ride".
    await Future.delayed(const Duration(milliseconds: 2000));
    if (!mounted) return;
    await _fadeOutCtrl.forward();
    if (mounted) widget.onConfirmed();
  }

  /// How far the driver still is, in the rider's own units — Ft close by
  /// and miles when far in English, meters/km in Spanish. Tweens between
  /// GPS readings so the number counts toward the new value instead of
  /// jumping.
  ///
  /// Nothing is drawn until both fixes exist: "0 ft" while the driver's
  /// position is still unknown would be a lie pointing at your own feet.
  Widget _buildDistanceLine() {
    final s0 = S.of(context);
    if (_distanceM < 0) {
      // No fix yet (ours or the driver's): say so, never "0 m".
      return Text(
        s0.locatingYou,
        style: TextStyle(
          fontFamily: 'Poppins',
          color: Colors.white.withValues(alpha: 0.75),
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(end: _distanceM),
      // 300 ms (was 600): the readout recomputes every ~300 ms off live
      // phone fixes — a long ease made the number trail reality, which
      // reads as "not real-time" (user report 2026-09-17).
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      builder: (context, m, _) {
        final es = S.of(context).isSpanish;
        // Ft when the driver is close, miles when genuinely far (user spec
        // 2026-09-19): "3009004 ft" read as noise — past 0.1 mi the number
        // flips to miles (km in Spanish) and the digits stay human.
        final String num;
        final String unit;
        if (es) {
          if (m < 1000) {
            num = '${m.round()}';
            unit = 'm';
          } else {
            final km = m / 1000;
            num = km < 10 ? km.toStringAsFixed(1) : '${km.round()}';
            unit = 'km';
          }
        } else {
          final ft = m * 3.28084;
          if (ft < 528) {
            num = '${ft.round()}';
            unit = 'Ft';
          } else {
            final mi = m / 1609.34;
            num = mi < 10 ? mi.toStringAsFixed(1) : '${mi.round()}';
            unit = 'mi';
          }
        }
        final small = TextStyle(
          fontFamily: 'Poppins',
          color: Colors.white.withValues(alpha: 0.6),
          fontSize: 13,
          fontWeight: FontWeight.w600,
        );
        return Text.rich(
          TextSpan(children: [
            TextSpan(
              text: num,
              style: const TextStyle(
                fontFamily: 'Poppins',
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.3,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            TextSpan(text: ' $unit', style: small),
            TextSpan(text: '  ·  ${S.of(context).toYourDriver}', style: small),
          ]),
        );
      },
    );
  }

  /// The arrow and the distance over the map (owner 2026-12-11, option B):
  /// the compass needle in a gold disc — bearing to the driver's phone
  /// minus this phone's heading, turning in 120 ms, the short way — and
  /// how far the car is. FOUND: the disc goes green with a check.
  Widget _buildFindChip(bool isFound) {
    return AnimatedContainer(
      key: const ValueKey('find-chip'),
      duration: const Duration(milliseconds: 300),
      padding: const EdgeInsets.fromLTRB(8, 8, 18, 8),
      decoration: BoxDecoration(
        color: const Color(0xF21B1B22),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: isFound
              ? _green.withValues(alpha: 0.6)
              : Colors.white.withValues(alpha: 0.08),
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x73000000),
            blurRadius: 22,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isFound ? _green : _gold,
            ),
            child: Center(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                switchInCurve: Curves.easeOutBack,
                child: isFound
                    ? const Icon(
                        Icons.check_rounded,
                        key: ValueKey('chip-check'),
                        color: _bg,
                        size: 28,
                      )
                    // The needle alone follows the compass: a turn of the
                    // phone rebuilds this arrow, not the page (the bearing
                    // to the driver still arrives with the page's own
                    // rebuild, which rebuilds this too).
                    : RepaintBoundary(
                        key: const ValueKey('chip-arrow'),
                        child: ValueListenableBuilder<double>(
                          valueListenable: _heading,
                          child: const Icon(
                            Icons.navigation_rounded,
                            color: _bg,
                            size: 26,
                          ),
                          builder: (context, heading, arrow) {
                            // Unwrap the needle so 359° → 1° turns 2°, not
                            // a whole spin back.
                            var turns = (_bearingToDriver - heading) / 360.0;
                            while (turns - _needleTurns > 0.5) {
                              turns -= 1;
                            }
                            while (turns - _needleTurns < -0.5) {
                              turns += 1;
                            }
                            _needleTurns = turns;
                            return AnimatedRotation(
                              turns: _needleTurns,
                              duration: const Duration(milliseconds: 120),
                              curve: Curves.easeOut,
                              child: arrow,
                            );
                          },
                        ),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          if (isFound)
            Text(
              S.of(context).found,
              style: const TextStyle(
                fontFamily: 'Poppins',
                color: _green,
                fontSize: 14,
                fontWeight: FontWeight.w800,
                letterSpacing: 2,
              ),
            )
          else
            Flexible(child: _buildDistanceLine()),
        ],
      ),
    );
  }

  /// Photo, "Miguel M." and the rating on the left; the car on the right —
  /// color square + make and model, the category's car, the plate — the
  /// same piece the trip sheet shows.
  Widget _buildDriverCarRow() {
    final (colorWord, name) = splitVehicleColor(widget.vehicleDesc);
    return Row(
      children: [
        VerifiedAvatar(
          photoUrl: widget.driverPhotoUrl,
          uid: widget.driverId,
          fallbackName: widget.driverName,
          radius: 26,
          role: 'driver',
          isVerified: true,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                nh.shortName(widget.driverName),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontFamily: 'Poppins',
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (widget.driverRating != null) ...[
                const SizedBox(height: 2),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.star_rounded, color: _gold, size: 14),
                    const SizedBox(width: 3),
                    Text(
                      widget.driverRating!.toStringAsFixed(1),
                      style: TextStyle(
                        fontFamily: 'Poppins',
                        color: Colors.white.withValues(alpha: 0.7),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        VehicleIdentityColumn(
          colorWord: colorWord,
          name: name,
          plate: widget.vehiclePlate ?? '',
          plateState: _plateState,
          plateLabel: S.of(context).plateLabel.toUpperCase(),
          asset: vehicleRenderAsset(
              rideName: widget.rideTier ?? '', model: name),
        ),
      ],
    );
  }

  /// The wait badge, restyled into the right-aligned block of the meta row.
  /// Counts down the free wait time in gold, then switches to a red
  /// count-up + accrued fee once the rider passes the per-tier threshold.
  /// Pure UI — no charge happens client-side; the backend computes the
  /// final wait fee once the trip ends.
  Widget _buildWaitBlock() {
    final isFreePhase = _waitElapsedSec < _freeWaitSec;
    final freeRemaining = (_freeWaitSec - _waitElapsedSec).clamp(0, _freeWaitSec);
    final extraSec = (_waitElapsedSec - _freeWaitSec).clamp(0, 99 * 60);
    // Charge by the minute, started + rounded up so the rider sees the
    // first $X.XX appear the moment the free window closes.
    final extraMin = (extraSec / 60).ceil();
    final extraFee = (extraMin * _waitFeePerMin);

    String fmt(int totalSec) {
      final m = (totalSec ~/ 60).toString();
      final s = (totalSec % 60).toString().padLeft(2, '0');
      return '$m:$s';
    }

    final labelStyle = TextStyle(
      fontFamily: 'Poppins',
      color: Colors.white.withValues(alpha: 0.5),
      fontSize: 10,
      fontWeight: FontWeight.w700,
      letterSpacing: 1.2,
    );

    // The time sits inside a ring (owner 2026-11-03: "un contador alrededor
    // como círculo"): gold and emptying smoothly, second by second, while
    // the wait is free; full and red once the extra fee runs.
    Widget ring({
      required double fraction,
      required Color color,
      required Widget center,
    }) {
      return SizedBox(
        key: const ValueKey('free-wait-ring'),
        width: 72,
        height: 72,
        child: TweenAnimationBuilder<double>(
          // One second per step, linear: the arc glides between the
          // once-a-second ticks instead of jumping.
          tween: Tween<double>(end: fraction.clamp(0.0, 1.0)),
          duration: const Duration(seconds: 1),
          curve: Curves.linear,
          builder: (context, v, child) => CustomPaint(
            painter: _WaitRingPainter(
              progress: v,
              color: color,
              track: Colors.white.withValues(alpha: 0.10),
            ),
            child: child,
          ),
          child: Center(child: center),
        ),
      );
    }

    // One row in the card (owner 2026-12-11, option B): the words on the
    // left, the ring on the right.
    const titleStyle = TextStyle(
      fontFamily: 'Poppins',
      color: Colors.white,
      fontSize: 17,
      fontWeight: FontWeight.w800,
      height: 1.25,
      letterSpacing: -0.2,
    );
    final subStyle = TextStyle(
      fontFamily: 'Poppins',
      color: Colors.white.withValues(alpha: 0.6),
      fontSize: 12.5,
      height: 1.3,
    );
    Widget statusRow({
      Key? key,
      required Widget label,
      required Widget title,
      Widget? sub,
      required Widget ringWidget,
    }) {
      return Row(
        key: key,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                label,
                const SizedBox(height: 5),
                title,
                if (sub != null) ...[const SizedBox(height: 2), sub],
              ],
            ),
          ),
          const SizedBox(width: 14),
          ringWidget,
        ],
      );
    }

    Widget clockLabel(String text) => Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _AnimatedClockIcon(listenable: _clockPhase, size: 11),
            const SizedBox(width: 5),
            Text(text, style: labelStyle),
          ],
        );

    // A reservation the driver reached early (owner 2026-11-08, "como
    // lyft"): "Llegó temprano", the minutes left to the pickup time and the
    // pickup time itself — it said "Tu espera empieza a las 5:30", which
    // read as if the rider had to wait.
    final earlyUntil = _waitStartsAt;
    if (isFreePhase &&
        earlyUntil != null &&
        DateTime.now().isBefore(earlyUntil)) {
      final s = S.of(context);
      final secsLeft = earlyUntil.difference(DateTime.now()).inSeconds;
      final minsLeft = (secsLeft / 60).ceil();
      final span = _earlySpanSec > 0 ? _earlySpanSec : secsLeft;
      return statusRow(
        key: const ValueKey('rider-arrived-early'),
        label: clockLabel(s.driverArrivedEarly.toUpperCase()),
        title: Text(
          s.riderPickupIsAt(_format12h(earlyUntil)),
          key: const ValueKey('rider-wait-starts-at'),
          style: titleStyle,
        ),
        sub: Text(s.riderNoChargeBefore, style: subStyle),
        // The minutes and "min" together in the middle (owner 2026-12-11).
        // Past one hour it counts hours: "2 h" over "42 min", never
        // "162 min" (owner 2026-12-22).
        ringWidget: ring(
          fraction: span <= 0 ? 1 : secsLeft / span,
          color: _gold,
          center: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                minsLeft >= 60 ? '${minsLeft ~/ 60} h' : '$minsLeft',
                style: const TextStyle(
                  fontFamily: 'Poppins',
                  color: _gold,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  height: 1.0,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              Text(
                minsLeft >= 60 ? '${minsLeft % 60} min' : 'min',
                style: TextStyle(
                  fontFamily: 'Poppins',
                  color: _gold.withValues(alpha: 0.85),
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  height: 1.1,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (isFreePhase) {
      return statusRow(
        label: clockLabel(S.of(context).freeWaitTime.toUpperCase()),
        title: Text(S.of(context).trackDriverWaiting, style: titleStyle),
        sub: Text(
          S.of(context).riderWaitAfterFree(_waitFeePerMin.toStringAsFixed(2)),
          style: subStyle,
        ),
        ringWidget: ring(
          fraction: _freeWaitSec <= 0 ? 0 : freeRemaining / _freeWaitSec,
          color: _gold,
          center: Text(
            fmt(freeRemaining),
            style: const TextStyle(
              fontFamily: 'Poppins',
              color: _gold,
              fontSize: 17,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      );
    }

    // Extra fee phase — count UP inside a full red ring, accrued $ as the
    // title.
    return statusRow(
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.warning_rounded, color: _red, size: 12),
          const SizedBox(width: 5),
          Text(S.of(context).extraWaitFeeActive.toUpperCase(),
              style: labelStyle),
        ],
      ),
      title: Text(
        '+\$${extraFee.toStringAsFixed(2)}',
        style: titleStyle.copyWith(color: _red),
      ),
      sub: Text(
        S.of(context).riderExtraWaitRate(_waitFeePerMin.toStringAsFixed(2)),
        style: subStyle,
      ),
      ringWidget: ring(
        fraction: 1,
        color: _red,
        center: Text(
          '+${fmt(extraSec)}',
          style: const TextStyle(
            fontFamily: 'Poppins',
            color: _red,
            fontSize: 15,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }

  /// The 4-digit pickup code the rider reads out to the driver. Hidden
  /// until the backend mirrors `pickup_pin` onto the trip doc.
  Widget _buildPinRow() {
    final digits = _pickupPin!.padRight(4).substring(0, 4).split('');
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Bigger (owner-approved drawing 2026-11-03): it is read out
              // loud or shown across the car.
              Text(
                S.of(context).pickupCodeTitle,
                style: TextStyle(
                  fontFamily: 'Poppins',
                  color: Colors.white.withValues(alpha: 0.5),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.5,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                S.of(context).pickupCodeTellDriver,
                style: TextStyle(
                  fontFamily: 'Poppins',
                  color: Colors.white.withValues(alpha: 0.75),
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final d in digits)
              Container(
                width: 34,
                height: 42,
                margin: const EdgeInsets.only(left: 6),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(9),
                  color: _gold.withValues(alpha: 0.12),
                  border: Border.all(
                      color: _gold.withValues(alpha: 0.6), width: 1.5),
                ),
                alignment: Alignment.center,
                child: Text(
                  d,
                  style: const TextStyle(
                    fontFamily: 'Poppins',
                    color: _gold,
                    fontSize: 21,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  // ── Mini map ─────────────────────────────────────────────────────────

  /// The driver car's live feed: every socket relay packet lands here at the
  /// driver's own cadence (250–400 ms moving, carrying `captured_at` from
  /// the driver's GPS), so the mini-map car is as fresh and precise as the
  /// tracking map's — no 1 Hz quantization.
  void _startDriverRelayWatch() {
    _driverLocSub = SocketService.driverLocationStream.listen((data) {
      if (!mounted || _driverStarted) return;
      final lat = (data['lat'] as num?)?.toDouble();
      final lng = (data['lng'] as num?)?.toDouble();
      if (lat == null || lng == null || (lat == 0 && lng == 0)) return;
      final heading = (data['heading'] as num?)?.toDouble();
      final speed = (data['speed'] as num?)?.toDouble();
      _acceptDriverFix(
        LatLng(lat, lng),
        bearing: (heading != null && heading.isFinite) ? heading : null,
        timestampMs: _fixTsMs(data['captured_at'] ?? data['timestamp']),
        speedMps: (speed != null && speed.isFinite && speed >= 0) ? speed : null,
      );
    });
  }

  static double? _fixTsMs(dynamic raw) {
    if (raw is num) return raw.toDouble();
    if (raw is String) return double.tryParse(raw);
    return null;
  }

  /// One dedup discipline for BOTH driver feeds (relay + pull sample): an
  /// out-of-order fix is dropped, and the same fix re-sent (same capture
  /// timestamp or same position) carries no new information — feeding it
  /// twice measured 0 m/s between identical points and dragged the glide
  /// velocity to the floor (the tracking map's old pulse-stop bug).
  void _acceptDriverFix(LatLng d,
      {double? bearing, double? timestampMs, double? speedMps}) {
    final last = _lastDriverFixAtMs;
    if (timestampMs != null && last != null) {
      if (timestampMs < last) return;
      if (timestampMs == last &&
          _lastDriverFixLat != null &&
          (d.latitude - _lastDriverFixLat!).abs() < 1e-6 &&
          (d.longitude - _lastDriverFixLng!).abs() < 1e-6) {
        return;
      }
    }
    if (timestampMs == null &&
        _lastDriverFixLat != null &&
        (d.latitude - _lastDriverFixLat!).abs() < 1e-6 &&
        (d.longitude - _lastDriverFixLng!).abs() < 1e-6) {
      return;
    }
    _lastDriverFixAtMs =
        timestampMs ?? DateTime.now().millisecondsSinceEpoch.toDouble();
    _lastDriverFixLat = d.latitude;
    _lastDriverFixLng = d.longitude;
    _lastDriverPos = d;

    // Bearing only when the fix actually moved — a parked car's raw GPS
    // heading is noise and would spin the marker in place.
    double? brg;
    final prev = _prevDriverFix;
    final movedM = prev == null
        ? double.infinity
        : Geolocator.distanceBetween(
            prev.latitude, prev.longitude, d.latitude, d.longitude);
    if (movedM > 2) {
      // First fix: no previous one (Crashlytics 9c095e, a null crash).
      brg = bearing ??
          (prev == null
              ? null
              : Geolocator.bearingBetween(
                  prev.latitude, prev.longitude, d.latitude, d.longitude));
    }
    _prevDriverFix = d;

    // Display vs measurement (user spec 2026-09-17): the MARKER snaps to the
    // road — a car floating inside a parking-lot block while the driver is
    // on the street reads as a lie. But everything that MEASURES — "N ft",
    // the arrow bearing, the FOUND radius — keeps reading the PHONE's raw
    // fix (_lastDriverPos above), never the snapped display point and never
    // a marked-arrival point.
    final display = _snapToRoad(d) ?? d;
    _driverMotion.setTarget(display.latitude, display.longitude,
        bearing: brg, timestampMs: timestampMs, speedMps: speedMps);
    _ensureMapTicker();
    _maybeRefitMiniMap();
    final r = _riderRaw;
    if (r != null) {
      _maybeFetchSnapRoute(r, d);
    }
  }

  /// Nearest point on the driving route between rider and driver, when the
  /// fix sits within 80 m of it — beyond that the raw fix is the truth
  /// (genuinely off any road we know) and snapping would teleport the car.
  LatLng? _snapToRoad(LatLng p) {
    final pts = _snapRoute;
    if (pts.length < 2) return null;
    final seg = RouteSplice.closestSegmentIndex(pts, p);
    final proj = RouteSplice.projectOnSegment(p, pts[seg], pts[seg + 1]);
    return RouteSplice.haversineM(p, proj) <= 80 ? proj : null;
  }

  /// Fallback for paths where the relay is quiet: sample the pull-based
  /// driver position callback at 1 Hz (same dedup as the relay inside
  /// [_acceptDriverFix], so a re-sent fix never double-feeds).
  void _sampleDriverPosition() {
    if (!mounted || _driverStarted) return;
    final d = widget.driverPosOf?.call();
    if (d == null || (d.latitude == 0 && d.longitude == 0)) return;
    _acceptDriverFix(d);
  }

  void _ensureMapTicker() {
    _mapTicker ??= createTicker(_onMapTick);
    if (!_mapTicker!.isActive) {
      _mapLastTick = Duration.zero;
      _lastDistTick = Duration.zero;
      _mapTicker!.start();
    }
  }

  void _stopMapTicker() => _mapTicker?.stop();

  void _onMapTick(Duration elapsed) {
    if (!mounted) {
      _stopMapTicker();
      return;
    }
    final dt = _mapLastTick == Duration.zero
        ? 0.016
        : (elapsed - _mapLastTick).inMicroseconds / 1e6;
    _mapLastTick = elapsed;
    // Only the car runs through the engine — the rider dot is the phone's
    // exact fix, written by the GPS handler the moment it lands.
    final moved = _driverMotion.tick(dt);
    // Two people standing at a pickup never make tick() report movement —
    // a marker that has a position but no annotation yet (the surface was
    // granted before the first fix) still has to be drawn, or the strip
    // shows no dot and no car.
    final uncreated = (_riderDotMgr != null &&
            _riderDotAnnot == null &&
            _riderRaw != null) ||
        (_carMgr != null &&
            _carBytes != null &&
            _carAnnot == null &&
            _driverMotion.hasPosition);
    if ((moved || uncreated) && !_markersSyncing) {
      _markersSyncing = true;
      _syncMiniMapMarkers().whenComplete(() => _markersSyncing = false);
    }
    // Distance + bearing recompute off the LIVE positions at ~300 ms,
    // not just on rider GPS fixes — the readout and arrow stay live while
    // the driver approaches even if the rider's own stream goes quiet.
    if (elapsed - _lastDistTick >= const Duration(milliseconds: 300)) {
      _lastDistTick = elapsed;
      _refreshDistanceBearing();
    }
    // Park the ticker when the car has nothing left to animate — the
    // next fix (either side) wakes it again via _ensureMapTicker().
    if (!uncreated && _driverMotion.isAtTarget) {
      _stopMapTicker();
    }
  }

  /// Recompute "N ft" and the arrow bearing from the rider's exact phone
  /// fix and the driver's RAW phone fix — never the snapped display point,
  /// never a marked-arrival spot (user spec 2026-09-17). Only rebuilds when
  /// the change is visible (>0.3 m ≈ 1 ft, or >2°) so a 60 fps ticker never
  /// becomes a 60 fps setState.
  void _refreshDistanceBearing() {
    if (_driverStarted) return;
    final rLat = _riderRaw?.latitude, rLng = _riderRaw?.longitude;
    final dLat = _lastDriverPos?.latitude ?? _driverMotion.lat;
    final dLng = _lastDriverPos?.longitude ?? _driverMotion.lng;
    if (rLat == null || rLng == null || dLat == null || dLng == null) return;
    if (dLat == 0 && dLng == 0) return;
    final meters = Geolocator.distanceBetween(rLat, rLng, dLat, dLng);
    final bearing =
        (Geolocator.bearingBetween(rLat, rLng, dLat, dLng) + 360) % 360;
    var gap = (bearing - _bearingToDriver).abs() % 360;
    if (gap > 180) gap = 360 - gap;
    if (_distanceM < 0 || (meters - _distanceM).abs() > 0.3 || gap > 2) {
      setState(() {
        _distanceM = meters;
        _bearingToDriver = bearing;
      });
    }
  }

  Future<void> _onMiniMapCreated(mapbox.MapboxMap ctrl) async {
    _miniMap = ctrl;
    try {
      // Interactive strip (user spec 2026-09-15): pan + pinch/double-tap
      // zoom like every other map — still top-down and north-up, so
      // rotate/pitch stay off.
      ctrl.gestures.updateSettings(mapbox.GesturesSettings(
        scrollEnabled: true,
        pinchToZoomEnabled: true,
        doubleTapToZoomInEnabled: true,
        doubleTouchToZoomOutEnabled: true,
        rotateEnabled: false,
        pitchEnabled: false,
        quickZoomEnabled: true,
      ));
      ctrl.scaleBar.updateSettings(mapbox.ScaleBarSettings(enabled: false));
      ctrl.compass.updateSettings(mapbox.CompassSettings(enabled: false));
      unawaited(MapBrand.show(ctrl));

      // Every await here is a chance for the surface to be handed back —
      // the `_miniMap != ctrl` guard is how a stale setup stops short of a
      // destroyed native map.
      await _applyMiniMapTheme(ctrl);
      await _setupMiniMapLayers(ctrl);
    } catch (e) {
      // A dead channel here means the surface was revoked mid-setup: there
      // is no map left to draw on, so stopping is the only correct move.
      debugPrint('[ConfirmPickup] mini-map setup cut short: $e');
    }
  }

  /// The mini map's navy/gold theme. Must run on style-loaded, not on
  /// map-created: before the style finishes loading every layer property
  /// write fails silently and the strip stays in factory dark-v11 grey.
  Future<void> _applyMiniMapTheme(mapbox.MapboxMap ctrl) async {
    try {
      await MapTheme.applyNavyGold(ctrl);
    } catch (e) {
      debugPrint('[ConfirmPickup] mini-map theme failed: $e');
    }
  }

  /// (Re)make the rider dot and car managers and draw them. Runs once from
  /// map-created and again on every style-loaded — the only two moments a
  /// fresh manager certainly sticks — and each run retires the set before it.
  Future<void> _setupMiniMapLayers(mapbox.MapboxMap ctrl) {
    // One at a time: the style-loaded run used to start while the
    // map-created one was still awaiting, and both made managers.
    final run = (_layersSetup ?? Future<void>.value())
        .catchError((Object _) {})
        .then((_) => _setupMiniMapLayersOnce(ctrl));
    _layersSetup = run;
    return run;
  }

  Future<void> _setupMiniMapLayersOnce(mapbox.MapboxMap ctrl) async {
    if (!mounted || _miniMap != ctrl) return;
    try {
      // A style load does NOT wipe the managers (Mapbox v11 keeps them and
      // their annotations; the plugin never removes one by itself). Both
      // runs of this used to make a fresh set next to the old one, and the
      // old car and gold rider dot stayed frozen beside the live ones — the
      // rider's "se duplica el carrito y el dot dorado" (2026-12-11).
      // Retire the old set before making the new one.
      final oldMgrs = <mapbox.BaseAnnotationManager?>[_riderDotMgr, _carMgr];
      _riderDotMgr = null;
      _carMgr = null;
      _riderDotAnnot = null;
      _riderHaloAnnot = null;
      _carAnnot = null;
      for (final old in oldMgrs) {
        if (old == null) continue;
        try {
          await ctrl.annotations.removeAnnotationManager(old);
        } catch (_) {}
      }
      if (!mounted || _miniMap != ctrl) return;

      final dots = await ctrl.annotations.createCircleAnnotationManager();
      if (!mounted || _miniMap != ctrl) return;
      _riderDotMgr = dots;

      final car = await ctrl.annotations.createPointAnnotationManager();
      if (!mounted || _miniMap != ctrl) return;
      _carMgr = car;
      try {
        // The car lies flat on the road and turns with its bearing.
        await ctrl.style.setStyleLayerProperty(car.id, 'icon-pitch-alignment', 'map');
        await ctrl.style.setStyleLayerProperty(car.id, 'icon-rotation-alignment', 'map');
        await ctrl.style.setStyleLayerProperty(car.id, 'icon-allow-overlap', true);
        await ctrl.style.setStyleLayerProperty(car.id, 'icon-ignore-placement', true);
        await ctrl.style.setStyleLayerProperty(car.id, 'icon-anchor', 'center');
      } catch (_) {}

      await _loadCarIcon();
      if (!mounted || _miniMap != ctrl) return;
      await _syncMiniMapMarkers();
      if (!mounted || _miniMap != ctrl) return;
      await _fitMiniMap(instant: true);
    } catch (e) {
      debugPrint('[ConfirmPickup] mini-map layer setup cut short: $e');
    }
  }

  /// Load the tier car PNG (same rideName→asset mapping as the rider
  /// tracking map) resized to a sane map-icon size.
  Future<void> _loadCarIcon() async {
    if (_carBytes != null) return;
    final rideName = (widget.rideTier ?? widget.vehicleDesc).toLowerCase();
    final carAsset = rideName.contains('electric')
        // Map markers are TOP-DOWN sprites — the electric card render is a
        // side profile (wrong on the map even once the store build carries
        // it). The top-down SUV stands in for Electric Pro.
        ? 'assets/images/car_suv.png'
        : rideName.contains('vip') ||
                rideName.contains('suv') ||
                rideName.contains('suburban') ||
                rideName.contains('luxury')
            ? 'assets/images/car_suv.png'
            : rideName.contains('sedan') ||
                    rideName.contains('premium') ||
                    rideName.contains('fusion')
                ? 'assets/images/car_sedan.png'
                : 'assets/images/car_economy.png';
    try {
      final raw = await rootBundle.load(carAsset);
      _carBytes = await _resizePngForMap(raw.buffer.asUint8List(), maxDim: 240);
    } catch (e) {
      debugPrint('[ConfirmPickup] car icon load failed ($carAsset): $e');
      try {
        final raw = await rootBundle.load('assets/images/car_economy.png');
        _carBytes = await _resizePngForMap(raw.buffer.asUint8List(), maxDim: 240);
      } catch (e) {
        debugPrint('[ConfirmPickup] fallback car icon failed: $e');
      }
    }
  }

  /// Resize a PNG to a sane map-icon size and return PNG bytes (not RGBA) —
  /// the same helper the rider tracking map and the driver trip screen use,
  /// duplicated here rather than dragged across the tracking pipeline.
  Future<Uint8List> _resizePngForMap(Uint8List pngBytes, {int maxDim = 160}) async {
    final codec = await ui.instantiateImageCodec(pngBytes);
    final frame = await codec.getNextFrame();
    final img = frame.image;

    final scale = maxDim / math.max(img.width, img.height);
    final newW = (img.width * scale).round().clamp(1, maxDim);
    final newH = (img.height * scale).round().clamp(1, maxDim);

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, newW.toDouble(), newH.toDouble()));
    canvas.drawImageRect(
      img,
      Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      Rect.fromLTWH(0, 0, newW.toDouble(), newH.toDouble()),
      Paint()..filterQuality = FilterQuality.high,
    );
    final picture = recorder.endRecording();
    final resized = await picture.toImage(newW, newH);
    final byteData = await resized.toByteData(format: ui.ImageByteFormat.png);
    resized.dispose();
    picture.dispose();
    img.dispose();
    return byteData!.buffer.asUint8List();
  }

  /// Create/move the rider dot (+ halo) to the phone's exact fix and the
  /// driver car to its smoothed position. Called on the map tick, on every
  /// accepted rider fix, and once after the map sets up.
  Future<void> _syncMiniMapMarkers() async {
    if (_markerSyncRunning) {
      _markerSyncAgain = true; // the running pass goes once more
      return;
    }
    _markerSyncRunning = true;
    try {
      do {
        _markerSyncAgain = false;
        await _syncMiniMapMarkersOnce();
      } while (_markerSyncAgain && mounted);
    } finally {
      _markerSyncRunning = false;
    }
  }

  Future<void> _syncMiniMapMarkersOnce() async {
    final dots = _riderDotMgr;
    final rLat = _riderRaw?.latitude, rLng = _riderRaw?.longitude;
    if (dots != null && rLat != null && rLng != null) {
      final p = safePoint(rLng, rLat);
      if (p != null) {
        try {
          // Halo first so the solid dot lands on top of it. GOLD, not blue
          // (user spec 2026-09-17): the rider dot matches the app's gold.
          if (_riderHaloAnnot == null) {
            _riderHaloAnnot = await dots.create(mapbox.CircleAnnotationOptions(
              geometry: p,
              circleRadius: 13.0,
              circleColor: _gold.withValues(alpha: 0.22).toARGB32(),
            ));
          } else {
            _riderHaloAnnot!.geometry = p;
            await dots.update(_riderHaloAnnot!);
          }
          if (!mounted) return;
          if (_riderDotAnnot == null) {
            _riderDotAnnot = await dots.create(mapbox.CircleAnnotationOptions(
              geometry: p,
              circleRadius: 7.0,
              circleColor: _gold.toARGB32(),
              circleStrokeWidth: 2.5,
              circleStrokeColor: Colors.white.toARGB32(),
            ));
          } else {
            _riderDotAnnot!.geometry = p;
            await dots.update(_riderDotAnnot!);
          }
        } catch (e) {
          debugPrint('[ConfirmPickup] rider dot sync failed: $e');
        }
      }
    }

    final car = _carMgr;
    final bytes = _carBytes;
    final dLat = _driverMotion.lat, dLng = _driverMotion.lng;
    if (car != null && bytes != null && dLat != null && dLng != null) {
      final p = safePoint(dLng, dLat);
      if (p != null) {
        try {
          if (_carAnnot == null) {
            _carAnnot = await car.create(mapbox.PointAnnotationOptions(
              geometry: p,
              image: bytes,
              // 0.50 → 0.60 (user spec 2026-09-19, "hazla mas grande para
              // telefonos pequenos"): the car read diminuto on small phones.
              iconSize: 0.60,
              iconRotate: _driverMotion.bearing,
            ));
          } else {
            _carAnnot!.geometry = p;
            _carAnnot!.iconRotate = _driverMotion.bearing;
            await car.update(_carAnnot!);
          }
        } catch (e) {
          debugPrint('[ConfirmPickup] car marker sync failed: $e');
        }
      }
    }
  }

  /// Refetch the snap route only when an anchor moved enough to matter
  /// (40 m) and never more often than every 45 s — the strip shows a couple
  /// of hundred metres at most, the route is never drawn, and each fetch is
  /// a paid route (10 m / 15 s until 2026-11-02: up to 4 a minute).
  void _maybeFetchSnapRoute(LatLng rider, LatLng driver) {
    if (_snapFetching) return;
    final rA = _snapAnchorRider, dA = _snapAnchorDriver;
    if (rA != null && dA != null) {
      final rMoved = Geolocator.distanceBetween(
          rider.latitude, rider.longitude, rA.latitude, rA.longitude);
      final dMoved = Geolocator.distanceBetween(
          driver.latitude, driver.longitude, dA.latitude, dA.longitude);
      if (rMoved < 40 && dMoved < 40) return;
    }
    if (DateTime.now().difference(_lastSnapFetchAt).inSeconds < 45) return;
    unawaited(_fetchSnapRoute(rider, driver));
  }

  Future<void> _fetchSnapRoute(LatLng rider, LatLng driver) async {
    _snapFetching = true;
    _lastSnapFetchAt = DateTime.now();
    try {
      // DRIVING geometry (user spec 2026-09-17): this route is never drawn
      // — its only job is giving _snapToRoad the road line to put the car
      // marker on. A failed fetch leaves the anchors unset, so the next
      // tick retries (15 s throttle) and the car simply stays unsnapped.
      final result = await DirectionsService(ApiKeys.webServices)
          .getRoute(origin: rider, destination: driver, profile: 'driving');
      if (!mounted) return;
      if (result == null || result.points.length < 2) return;
      final pts = List<LatLng>.from(result.points);
      // The router snaps its ends to the road network — snap them back to
      // the exact anchor positions so the projection reads true distances.
      pts[0] = rider;
      pts[pts.length - 1] = driver;
      _snapRoute = pts;
      _snapAnchorRider = rider;
      _snapAnchorDriver = driver;
    } catch (e) {
      debugPrint('[ConfirmPickup] snap route fetch failed: $e');
    } finally {
      _snapFetching = false;
    }
  }

  /// Refit the camera when either anchor moved more than 6 m, at most once
  /// every 2.5 s — the frame should pursue the pair, not breathe with them.
  void _maybeRefitMiniMap({bool force = false}) {
    // A rider who grabbed the camera keeps it — but only after the first
    // real fit landed (boot events must not lock the strip out).
    if (!mounted || _miniMap == null || (_userTookCamera && _bootFitted)) {
      return;
    }
    final rider = _riderRaw;
    final driver = _lastDriverPos;
    if (rider == null && driver == null) return;

    final now = DateTime.now();
    if (!force && now.difference(_lastFitAt).inMilliseconds < 2500) return;

    var moved = force || _fitRiderAnchor == null;
    if (!moved && rider != null && _fitRiderAnchor != null) {
      moved = Geolocator.distanceBetween(rider.latitude, rider.longitude,
              _fitRiderAnchor!.latitude, _fitRiderAnchor!.longitude) >
          6;
    }
    if (!moved && driver != null && _fitDriverAnchor != null) {
      moved = Geolocator.distanceBetween(driver.latitude, driver.longitude,
              _fitDriverAnchor!.latitude, _fitDriverAnchor!.longitude) >
          6;
    }
    if (!moved) return;

    _lastFitAt = now;
    if (rider != null) _fitRiderAnchor = rider;
    if (driver != null) _fitDriverAnchor = driver;
    unawaited(_fitMiniMap());
  }

  /// The clear window on the map: under the chip, above the card (option
  /// B — the map fills the page).
  mapbox.MbxEdgeInsets _mapInsets() {
    final media = MediaQuery.maybeOf(context);
    final top = (media?.padding.top ?? 0) + 96;
    final card = _cardKey.currentContext?.findRenderObject() as RenderBox?;
    final cardH = (card != null && card.hasSize) ? card.size.height : 420.0;
    return mapbox.MbxEdgeInsets(
        top: top, left: 48, bottom: cardH + 36, right: 48);
  }

  /// Frame rider + driver (or whichever exists) on the strip. The first fit
  /// is instant — easing from the default camera would sweep the globe.
  Future<void> _fitMiniMap({bool instant = false}) async {
    final ctrl = _miniMap;
    if (ctrl == null || !mounted) return;
    final pts = <LatLng>[
      if (_riderRaw != null) _riderRaw!,
      if (_lastDriverPos != null) _lastDriverPos!,
    ].where((p) => p.latitude.isFinite && p.longitude.isFinite).toList();
    if (pts.isEmpty) return;

    try {
      if (pts.length == 1) {
        final cam = mapbox.CameraOptions(
          center: mapbox.Point(
              coordinates:
                  mapbox.Position(pts.first.longitude, pts.first.latitude)),
          zoom: 16.5,
          pitch: 0,
          bearing: 0,
          // One point: keep it in the clear window, not under the card.
          padding: _mapInsets(),
        );
        if (instant) {
          await ctrl.setCamera(cam);
        } else {
          await ctrl.easeTo(cam, mapbox.MapAnimationOptions(duration: 500));
        }
        // The first real fit happened — from here a drag is the RIDER's
        // (boot-time camera events before this are the map initializing,
        // and they used to latch _userTookCamera, parking the strip on the
        // (0,0) ocean forever — the "mini map no carga nada" report).
        _bootFitted = true;
        return;
      }

      double minLat = pts[0].latitude, maxLat = pts[0].latitude;
      double minLng = pts[0].longitude, maxLng = pts[0].longitude;
      for (final p in pts) {
        minLat = math.min(minLat, p.latitude);
        maxLat = math.max(maxLat, p.latitude);
        minLng = math.min(minLng, p.longitude);
        maxLng = math.max(maxLng, p.longitude);
      }
      final cam = await ctrl.cameraForCoordinatesPadding(
        [
          mapbox.Point(coordinates: mapbox.Position(minLng, minLat)),
          mapbox.Point(coordinates: mapbox.Position(maxLng, maxLat)),
        ],
        mapbox.CameraOptions(bearing: 0, pitch: 0),
        _mapInsets(),
        null,
        null,
      );
      // A NaN zoom comes back out of .clamp() still NaN — the check has to
      // come first (same discipline as TrackingMapCamera.fitBounds).
      final rawZoom = cam.zoom ?? 16.0;
      // Floor 3.5, was 12 (user report 2026-09-19, "mini mapa se queda
      // azul"): a driver hundreds of miles away put the fit's midpoint in
      // the Gulf and the 12.0 floor zoomed INTO it — flat ocean. Far apart
      // now gets a wide truthful frame with both markers; the usual close
      // pickup still lands at the 14-16 street level it always did.
      final zoom = (rawZoom.isFinite ? rawZoom : 16.0).clamp(3.5, 17.0);
      final center = cam.center;
      final centerOk = center != null &&
          center.coordinates.lat.isFinite &&
          center.coordinates.lng.isFinite;
      final target = mapbox.CameraOptions(
        center: centerOk
            ? center
            : mapbox.Point(
                coordinates: mapbox.Position(
                  (minLng + maxLng) / 2,
                  (minLat + maxLat) / 2,
                ),
              ),
        zoom: zoom,
        pitch: 0,
        bearing: 0,
      );
      if (instant) {
        await ctrl.setCamera(target);
      } else {
        await ctrl.easeTo(target, mapbox.MapAnimationOptions(duration: 500));
      }
      _bootFitted = true;
    } catch (e) {
      debugPrint('[ConfirmPickup] mini-map fit failed: $e');
    }
  }

  /// The live strip (280 px, full width) or its static stand-in while the
  /// surface handoff completes. Interactive (pan/zoom); only the four
  /// borders feather into the page background. No card frame, no veil.
  /// [height] defaults to the 2026-09-19 spec 280; the compact tier
  /// (<900 pt tall, iPhone 16/16 Pro) passes 176 so the strip stops
  /// starving the hero ring (user report 2026-09-23).
  Widget _buildMiniMap({double height = 280}) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (!_miniMapMounted)
            _buildMiniMapStandIn()
          else
            RepaintBoundary(
              child: mapbox.MapWidget(
                key: ValueKey('findmy-minimap-$_miniMapGen'),
                styleUri: MapboxConfig.styleDark,
                cameraOptions: mapbox.CameraOptions(
                  center: mapbox.Point(
                    coordinates: mapbox.Position(
                      _lastDriverPos?.longitude ?? 0,
                      _lastDriverPos?.latitude ?? 0,
                    ),
                  ),
                  zoom: 14.0,
                  pitch: 0.0,
                  bearing: 0.0,
                ),
                textureView: true,
                onMapCreated: _onMiniMapCreated,
                onScrollListener: (_) {
                  if (_bootFitted) _userTookCamera = true;
                },
                onZoomListener: (_) {
                  if (_bootFitted) _userTookCamera = true;
                },
                // The style finishes loading AFTER map-created: theme and
                // annotations only stick from here on. Without this the
                // strip stayed factory grey and a reload wiped the markers.
                onStyleLoadedListener: (_) async {
                  // A healthy style ends any retry cycle, quick or slow.
                  _miniMapRetries = 0;
                  _miniMapRetryTimer?.cancel();
                  _miniMapSlowTimer?.cancel();
                  _miniMapSlowTimer = null;
                  final ctrl = _miniMap;
                  if (ctrl == null || !mounted) return;
                  await _applyMiniMapTheme(ctrl);
                  if (!mounted || _miniMap != ctrl) return;
                  await _setupMiniMapLayers(ctrl);
                },
                onMapLoadErrorListener: (err) {
                  // Fall back to the stand-in AND self-heal: a transient
                  // load error used to park the strip here forever.
                  debugPrint(
                      '[ConfirmPickup] mini-map load error: ${err.message}');
                  if (mounted && _miniMapMounted) {
                    setState(() => _miniMapMounted = false);
                  }
                  _scheduleMiniMapRetry();
                },
              ),
            ),
          // Edge-only feather (user spec 2026-09-16): a short _bg→transparent
          // fade on the four borders, just deep enough to hide the hard
          // edge line — the map itself shows through untouched.
          Positioned(
            top: 0, left: 0, right: 0, height: 18,
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [_bg, _bg.withValues(alpha: 0.0)],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 0, left: 0, right: 0, height: 18,
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [_bg, _bg.withValues(alpha: 0.0)],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0, bottom: 0, left: 0, width: 14,
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerLeft,
                    end: Alignment.centerRight,
                    colors: [_bg, _bg.withValues(alpha: 0.0)],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0, bottom: 0, right: 0, width: 14,
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.centerRight,
                    end: Alignment.centerLeft,
                    colors: [_bg, _bg.withValues(alpha: 0.0)],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The stand-in drawn until the coordinator grants the surface (and for
  /// the page's whole life on web): the same static Mapbox image every
  /// preview in the app uses, framed on rider→driver, pins only.
  Widget _buildMiniMapStandIn() {
    final rider = _riderRaw;
    final driver = _lastDriverPos;
    final anchor = rider ?? driver;
    if (anchor == null) {
      return const ColoredBox(color: Color(0xFF191C24));
    }
    // ~100 m snap: each distinct URL is a billed Static Images request.
    double q(double v) => (v * 1000).roundToDouble() / 1000;
    return StaticRoutePreview(
      pickupLat: q(anchor.latitude),
      pickupLng: q(anchor.longitude),
      dropoffLat:
          (rider != null && driver != null) ? q(driver.latitude) : null,
      dropoffLng:
          (rider != null && driver != null) ? q(driver.longitude) : null,
      // No route line on this strip, stand-in included (user spec 2026-09-17):
      // pins only — the live dot and the car carry the map.
      // LARGE pins (2026-09-19): the static stand-in is what small phones
      // see while the live surface fails to mount — pin-m still read
      // "super diminuto".
      pinSize: 'l',
    );
  }

  /// Green full-screen beat shown when the driver starts the trip, right
  /// before the page fades out into the active ride.
  Widget _buildDepartOverlay() {
    // The blur and the dark veil are drawn by build (they grow with the
    // beat, outside any Opacity — a blur under one never sees the map):
    // this is only the green check and the words.
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 96,
            height: 96,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _green,
              boxShadow: [
                BoxShadow(
                  color: _green.withValues(alpha: 0.45),
                  blurRadius: 34,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: const Icon(Icons.check_rounded, color: _bg, size: 48),
          ),
          const SizedBox(height: 14),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 40),
            child: Text(
              S.of(context).driverConfirmedStarting,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontFamily: 'Poppins',
                color: Colors.white,
                fontSize: 17,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.2,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Best-effort tier inference from the vehicle description string.
  /// Caller should pass `rideTier` explicitly when possible — this is a
  /// fallback so the timer always picks a sensible policy.
  ///
  /// Collapse a tier string of ANY provenance onto the backend's wait
  /// RATE groups: 'vip' = $1.00 per min (vip, black, suv_xl, suburban),
  /// 'premium' = $0.60, everything else 'standard' = $0.40 — mirrors
  /// trips.py _WAIT_POLICY_BY_TYPE. The free minutes are NOT read from
  /// here (suv_xl is Premium, not VIP): see freeWaitSecondsFor. 'black' is only
  /// matched in the tier string, never in the vehicle description, where
  /// it is usually the car's COLOR.
  String _normalizeWaitTier(String raw, String desc) {
    final t = raw.toLowerCase().replaceAll('_', ' ').trim();
    bool hasAny(String s, List<String> words) => words.any(s.contains);
    if (hasAny(t, ['vip', 'black', 'suv', 'suburban', 'escalade'])) {
      return 'vip';
    }
    if (hasAny(t, ['premium', 'traverse'])) return 'premium';
    if (t.isNotEmpty &&
        hasAny(t, ['standard', 'compact', 'sedan', 'comfort', 'fusion'])) {
      return 'standard';
    }
    // Tier string decided nothing — fall back to the vehicle model text.
    final inferred = _inferTierFromVehicleDesc(desc);
    return inferred == 'compact' ? 'standard' : inferred;
  }

  String _inferTierFromVehicleDesc(String desc) {
    final d = desc.toLowerCase();
    if (d.contains('suburban') || d.contains('escalade') || d.contains('vip')) {
      return 'vip';
    }
    if (d.contains('traverse') || d.contains('accord') || d.contains('premium')) {
      return 'premium';
    }
    if (d.contains('camry') || d.contains('rav4') || d.contains('compact') ||
        d.contains('sedan')) {
      return 'compact';
    }
    return 'standard';
  }

  void _onExternalStart() {
    if (!mounted) return;
    if (!_driverDetected) {
      HapticService.heavyImpact();
      setState(() => _driverDetected = true);
    }
    // The driver pressed Start (the trip page saw in_trip): the green beat
    // — blur, check, words — then the page closes, the same whichever
    // signal came first (owner 2026-12-11).
    unawaited(_onDriverStartedTrip());
  }

  /// The plate's state from the rider's own trip read, for its own plate
  /// design (owner 2026-12-11) — and the trip's own `vehicle_type`, the
  /// one the server times the free wait by (10 min on VIP).
  void _takePlateState(Map<String, dynamic> t) {
    final st = (t['vehicle_plate_state'] ?? '').toString();
    if (st.isNotEmpty && st != _plateState) setState(() => _plateState = st);
    final vt = (t['vehicle_type'] ?? '').toString();
    if (vt.isNotEmpty) {
      final free = freeWaitSecondsFor(vt);
      if (free != _freeWaitSec) setState(() => _freeWaitSec = free);
    }
  }

  /// The poll payload carries neither `scheduled_at` nor the wait's clock:
  /// ask the trip. A miss asks again every 5 s (up to a minute) — without
  /// the answer a reopened page would count from its own opening.
  Future<void> _loadReservationTime() async {
    final id = widget.tripId;
    if (id == null || _driverStarted || !mounted) return;
    _waitReads++;
    try {
      final t = await ApiService.getTrip(id);
      if (!mounted) return;
      _takePlateState(t);
      final now = DateTime.now();
      final start = pickupWaitStartFrom(t, now: now);
      final at = parseServerTime(t['scheduled_at']);
      final early = at != null && at.isAfter(now);
      setState(() {
        if (start != null) _waitStart = start;
        if (early) {
          // The driver came early: nothing counts before the pickup time.
          _waitStartsAt = at;
          _waitElapsedSec = 0;
          _earlySpanSec = at.difference(now).inSeconds;
        } else if (start != null) {
          _waitElapsedSec = pickupWaitElapsed(start, now: now);
        }
      });
    } catch (e) {
      debugPrint('[RiderConfirmPickup] reservation time failed: $e');
      if (_waitReads < 12) {
        Future<void>.delayed(
            const Duration(seconds: 5), _loadReservationTime);
      }
    }
  }

  /// The pickup code from the rider's own trip read — the server never
  /// sends it to a driver. It used to come only from the Firestore trip doc,
  /// which any signed-in account can read, so a driver could lift the code
  /// there and start the ride without the rider (2026-11-03). Without it
  /// the driver cannot start at all, so a miss asks again every 5 s.
  Future<void> _loadPickupPin() async {
    final id = widget.tripId;
    if (id == null || _pickupPin != null || _driverStarted) return;
    _pinReads++;
    try {
      final t = await ApiService.getTrip(id);
      if (!mounted) return;
      _takePlateState(t);
      final pin = (t['pickup_pin'] ?? '').toString().trim();
      if (pin.isNotEmpty && _pickupPin == null) {
        setState(() => _pickupPin = pin);
        return;
      }
    } catch (e) {
      debugPrint('[RiderConfirmPickup] pickup code failed: $e');
    }
    if (!mounted || _pickupPin != null || _pinReads >= 24) return;
    _pinRetryTimer?.cancel();
    _pinRetryTimer = Timer(const Duration(seconds: 5), _loadPickupPin);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    MapSurfaceCoordinator.instance.release(_mapSurfaceOwner);
    RiderConfirmPickupScreen.externalStartPulse
        .removeListener(_onExternalStart);
    _waitTimer?.cancel();
    _miniMapRetryTimer?.cancel();
    _miniMapSlowTimer?.cancel();
    _pinRetryTimer?.cancel();
    _tripSub?.cancel();
    _riderGpsSub?.cancel();
    _compassSub?.cancel();
    _driverSampleTimer?.cancel();
    _driverLocSub?.cancel();
    _mapTicker?.stop();
    _mapTicker?.dispose();
    _stopClock();
    _clockTicker?.dispose();
    _clockPhase.dispose();
    _heading.dispose();
    _fadeInCtrl.dispose();
    _fadeOutCtrl.dispose();
    super.dispose();
  }

  /// Find-My style round action button (chat / call / support), with its
  /// label underneath. [filled] is the gold call button of the mockup.
  Widget _roundAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool filled = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: filled
                ? BoxDecoration(
                    shape: BoxShape.circle,
                    color: _gold,
                    boxShadow: [
                      BoxShadow(
                        color: _gold.withValues(alpha: 0.35),
                        blurRadius: 20,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  )
                : neuBox(radius: 29),
            child: Icon(icon, color: filled ? _bg : Colors.white, size: 23),
          ),
          const SizedBox(height: 7),
          Text(
            label,
            style: TextStyle(
              fontFamily: 'Poppins',
              color: Colors.white.withValues(alpha: 0.75),
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  void _openChat() {
    HapticService.lightImpact();
    final nav = Navigator.of(context);
    nav.push(
      chatOpenRoute(
        ChatScreen(
          recipientName: widget.driverName,
          recipientPhotoUrl: widget.driverPhotoUrl,
          recipientId: widget.driverId,
          recipientRole: 'driver',
          avatarInitial: widget.driverName.isNotEmpty
              ? widget.driverName[0].toUpperCase()
              : 'D',
          tripId: widget.tripId,
          currentRole: 'rider',
          currentUserId: null,
        ),
      ),
    );
  }

  /// Call the driver DIRECTLY on his registered number (user spec
  /// 2026-09-13): the rider's dialer opens with it — no Twilio bridge, no
  /// number masking on the rider side. The masked callback flow stays on
  /// the driver's own call button.
  ///
  /// Every failure used to be a silent `return`: no number on the trip, or
  /// the dialer refusing, and the rider just tapped a button that did
  /// nothing — indistinguishable from the app being frozen. Failures now
  /// surface as a snackbar.
  Future<void> _callDriver() async {
    HapticService.lightImpact();
    final phone = (widget.driverPhone ?? '').trim();
    if (phone.isEmpty) {
      debugPrint('[ConfirmPickup] call: no driver phone on the trip payload');
      _showCallFailed();
      return;
    }
    await launchUrl(
      Uri.parse('tel:$phone'),
      mode: LaunchMode.externalApplication,
    );
  }

  void _showCallFailed() {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(S.of(context).callDriverUnavailable),
        backgroundColor: const Color(0xFF1A1A1F),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// The app's support chat — the same navigation the trip screen and the
  /// inbox use: one conversation per trip (sessionKey), mid-trip quick
  /// actions (inTrip).
  void _openSupport() {
    HapticService.lightImpact();
    Navigator.of(context).push(
      slideFromRightRoute(CruiseSupportChatScreen(
        inTrip: true,
        sessionKey: widget.tripId != null ? 'trip:${widget.tripId}' : null,
      )),
    );
  }

  /// The card (owner 2026-12-11, option B): status with its ring, the
  /// driver and the car with its plate, the pickup code, and Mensaje ·
  /// Llamar · Soporte spread across the width.
  Widget _buildArrivalCard(EdgeInsets pad) {
    return Container(
      key: _cardKey,
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(20, 10, 20, pad.bottom + 12),
      decoration: BoxDecoration(
        color: const Color(0xFF1B1B22),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3),
            blurRadius: 18,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          const SizedBox(height: 14),
          _buildWaitBlock(),
          const SizedBox(height: 16),
          // The driver and the car exactly like the trip sheet (owner
          // 2026-11-03): "Nombre I.", the color square, make and model,
          // the car, the plate.
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.035),
              borderRadius: BorderRadius.circular(18),
            ),
            child: _buildDriverCarRow(),
          ),
          if (_pickupPin != null) ...[
            const SizedBox(height: 16),
            _buildPinRow(),
          ],
          const SizedBox(height: 18),
          // Spread across the width (owner 2026-12-11: "distribúyelos bien,
          // no que estén juntos").
          Row(
            children: [
              Expanded(
                child: Center(
                  child: _roundAction(
                    icon: Icons.chat_bubble_rounded,
                    // The trip page's word (owner 2026-12-11).
                    label: S.of(context).trackMessage,
                    onTap: _openChat,
                  ),
                ),
              ),
              Expanded(
                child: Center(
                  child: _roundAction(
                    icon: Icons.call_rounded,
                    label: S.of(context).callAction,
                    onTap: _callDriver,
                    filled: true,
                  ),
                ),
              ),
              Expanded(
                child: Center(
                  child: _roundAction(
                    icon: Icons.support_agent_rounded,
                    label: S.of(context).supportAction,
                    onTap: _openSupport,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.of(context).padding;
    final isFound = _driverDetected || _driverStarted;
    // Option B (owner 2026-12-11, "B · mapa arriba, como Lyft"): the live
    // map fills the page with the car and the rider's own dot; the arrow
    // and the distance float over it; one card covers the bottom. The old
    // hero ring was the only piece that shrank — on a normal iPhone, with
    // the early block, the code and the strip, the arrow ended up tiny.
    final pageHeight = MediaQuery.sizeOf(context).height;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: FadeTransition(
        opacity: _fadeInAnim,
        child: FadeTransition(
        opacity: Tween<double>(begin: 1.0, end: 0.0).animate(_fadeOutAnim),
        child: Scaffold(
          backgroundColor: _bg,
          body: SizedBox.expand(
            child: Stack(
              children: [
                const Positioned.fill(
                  child: ColoredBox(color: _bg),
                ),

                // ── The live map, the whole page ──
                Positioned.fill(child: _buildMiniMap(height: pageHeight)),

                // A soft shade under the status bar so the chip reads.
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: pad.top + 96,
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.black.withValues(alpha: 0.45),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // ── The arrow and the distance ──
                Positioned(
                  top: pad.top + 10,
                  left: 16,
                  right: 16,
                  child: Center(child: _buildFindChip(isFound)),
                ),

                // ── The card ──
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SlideTransition(
                    position: _cardSlide,
                    child: _buildArrivalCard(pad),
                  ),
                ),

                // ── Driver-started green beat: the whole page blurs and
                // darkens, then the check rises (owner 2026-12-11: "no se
                // nubla cuando sale el check verde"). The blur grows with
                // its own tween — never under an Opacity, which would hide
                // the map from it.
                Positioned.fill(
                  child: IgnorePointer(
                    ignoring: !_driverStarted,
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(end: _driverStarted ? 1.0 : 0.0),
                      duration: const Duration(milliseconds: 450),
                      curve: Curves.easeOut,
                      child: _buildDepartOverlay(),
                      builder: (context, t, child) {
                        if (t <= 0.001) return const SizedBox.shrink();
                        return BackdropFilter(
                          filter: ui.ImageFilter.blur(
                              sigmaX: 16 * t, sigmaY: 16 * t),
                          child: ColoredBox(
                            color: _bg.withValues(alpha: 0.55 * t),
                            child: Opacity(
                              opacity: t,
                              child: Transform.scale(
                                scale: 0.85 + 0.15 * t,
                                child: child,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }

}

/// Tiny clock with a sweeping hand — the animated icon on the wait line.
/// "3:20 PM" — 12-hour clock without DateFormat (no locale data needed).
String _format12h(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${t.minute.toString().padLeft(2, '0')} ${t.hour < 12 ? 'AM' : 'PM'}';
}

/// The free-wait ring: a faint full track, and over it an arc from 12
/// o'clock clockwise covering [progress] of the circle, round ends.
class _WaitRingPainter extends CustomPainter {
  _WaitRingPainter({
    required this.progress,
    required this.color,
    required this.track,
  });

  final double progress;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 6.0;
    final rect = Rect.fromCircle(
      center: size.center(Offset.zero),
      radius: math.min(size.width, size.height) / 2 - stroke / 2,
    );
    canvas.drawArc(
      rect,
      0,
      math.pi * 2,
      false,
      Paint()
        ..color = track
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke,
    );
    if (progress <= 0) return;
    canvas.drawArc(
      rect,
      -math.pi / 2,
      math.pi * 2 * progress,
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _WaitRingPainter old) =>
      old.progress != progress || old.color != color || old.track != track;
}

class _AnimatedClockIcon extends StatelessWidget {
  const _AnimatedClockIcon({required this.listenable, this.size = 14});

  /// 0..1 over a 12 s cycle.
  final ValueListenable<double> listenable;
  final double size;
  static const Color color = Color(0xFFE8C547);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: listenable,
      builder: (_, __) => CustomPaint(
        size: Size.square(size),
        painter: _ClockPainter(
          // 6 sweeps per 12 s cycle = one full turn every 2 s.
          handTurns: listenable.value * 6,
          color: color,
        ),
      ),
    );
  }
}

class _ClockPainter extends CustomPainter {
  const _ClockPainter({required this.handTurns, required this.color});

  final double handTurns;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 0.8;
    final ring = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(c, r, ring);
    // Sweeping "minute" hand.
    final a = handTurns * 2 * math.pi - math.pi / 2;
    canvas.drawLine(
      c,
      c + Offset(math.cos(a), math.sin(a)) * (r - 1.6),
      ring,
    );
    // Short fixed hour hand for the clock silhouette.
    canvas.drawLine(
      c,
      c + const Offset(0, -1) * (r * 0.45),
      ring,
    );
  }

  @override
  bool shouldRepaint(_ClockPainter old) =>
      old.handTurns != handTurns || old.color != color;
}
