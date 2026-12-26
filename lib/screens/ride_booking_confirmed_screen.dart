import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/material.dart';
import 'package:mapbox_maps_flutter/mapbox_maps_flutter.dart' as mapbox;

import '../config/api_keys.dart';
import '../config/mapbox_config.dart';
import '../config/map_theme.dart';
import '../config/page_transitions.dart';
import '../map/flat_map_projection.dart';
import '../map/gradient_route_line.dart';
import '../map/map_surface_coordinator.dart';
import '../map/web_map_view.dart';
import '../models/lat_lng.dart';
import '../l10n/app_localizations.dart';
import '../l10n/favorite_strings.dart';
import '../l10n/vip_reservation_strings.dart';
import '../services/api_service.dart';
import '../services/favorite_drivers_service.dart';
import '../services/directions_service.dart';
import '../services/local_data_service.dart';
import '../utils/trip_stops.dart';
import '../widgets/favorite/favorite_request_card.dart';
import '../widgets/map/circular_pin_renderer.dart';
import '../widgets/neu_style.dart';
import '../widgets/reservation_card.dart';
import '../utils/trip_notes.dart';
import '../utils/vehicle_tier_style.dart';
import '../widgets/license_plate.dart';
import '../widgets/map/anchored_pin.dart';
import '../widgets/tracking/vehicle_identity.dart';
import '../widgets/user_profile_photo.dart';
import '../services/map_controller_cache.dart';
import 'home_screen.dart';
import 'rider_tracking_screen.dart';
import 'schedule_cancel_policy_screen.dart';
import 'schedule_hub_screen.dart';
import 'set_pickup_location_screen.dart' show PickupNoteSheet;

export '../widgets/reservation_card.dart' show splitBookedAddress;

/// "Viaje reservado" — shown after the rider books a reservation.
///
/// Lyft-style (owner pick A, 2026-11-08, drawing
/// https://claude.ai/artifact/ACDx65Q6BtkogLRCsdDaDi): the route on the map,
/// framed ABOVE a bottom card — the reservation time large, the estimated
/// arrival, pickup → drop-off on the app's rail, the car, price and payment,
/// "Esperando conductor", and "Listo" / "Ver mis reservas". It stays until
/// the rider taps (it used to leave for home on its own after 3.5 s, before
/// anyone had read it).
///
/// [RideBookingConfirmedScreen.reservation] is the same page for a
/// reservation opened later from Inicio or Programar (owner 2026-11-08,
/// https://claude.ai/artifact/KzawVoUMMVyLpHnKS7r7UU): who is coming (or
/// "Buscando conductor"), until when cancelling is free, "Cancelar reserva"
/// and "Ver política" under it.
///
/// A VIP reservation's page is the same page in the VIP style (owner
/// 2026-12-13, drawings v5/v6): "RESERVA VIP", a gold card with the SUV seen
/// from the side — "Buscando conductor" or the chauffeur, his car ("Negra ·
/// 2024", the real color and year) and the state's plate — the legs with
/// their times, "10 min de espera gratis", smaller pins.
class RideBookingConfirmedScreen extends StatefulWidget {
  final DateTime scheduledAt;
  final String pickupAddress;
  final String dropoffAddress;
  final String vehicleType;
  final double fare;
  final bool isFree;
  final double? pickupLat;
  final double? pickupLng;
  final double? dropoffLat;
  final double? dropoffLng;
  final List<LatLng>? routePoints;

  /// The ride's minutes, for "Llegada aprox." (hidden without them).
  final int? routeMinutes;

  /// The category's car render (the booking sheet's).
  final String? carAsset;

  /// How it's paid ("Visa •••• 4242"); hidden when unknown.
  final String? paymentLabel;

  /// To the airport: the drop-off pin is the plane, not the flag.
  final bool dropoffIsAirport;

  /// Set when the page shows an existing reservation, not a fresh booking.
  final Reservation? reservation;

  /// Right after booking with a favorite driver (owner 2026-12-26): the
  /// first name of the driver who is asked first. Null = any driver.
  final String? askedFavoriteName;

  /// Tests only: what answers for the reservation's favorite request
  /// instead of the server.
  @visibleForTesting
  static Future<FavoriteRequestView?> Function(int tripId)?
      debugFavoriteLoader;

  /// Tests only: what stands in for the native map (it cannot run in a
  /// widget test), drawn for the camera this page framed; the page then
  /// treats the map as ready, so the pins fall as they do on a phone. Null
  /// in the app.
  @visibleForTesting
  static Widget Function(LatLng center, double zoom)? debugMapStandIn;

  RideBookingConfirmedScreen.reservation(Reservation r, {super.key})
      : reservation = r,
        scheduledAt = r.at,
        pickupAddress = r.pickupAddress,
        dropoffAddress = r.dropoffAddress,
        vehicleType = r.tierLabel,
        fare = r.fare ?? 0,
        isFree = false,
        pickupLat = r.pickupLat,
        pickupLng = r.pickupLng,
        dropoffLat = r.dropoffLat,
        dropoffLng = r.dropoffLng,
        routePoints = null,
        routeMinutes = null,
        carAsset = r.carAsset,
        paymentLabel = null,
        dropoffIsAirport = r.isAirport,
        askedFavoriteName = null;

  const RideBookingConfirmedScreen({
    super.key,
    required this.scheduledAt,
    required this.pickupAddress,
    required this.dropoffAddress,
    required this.vehicleType,
    required this.fare,
    this.isFree = false,
    this.pickupLat,
    this.pickupLng,
    this.dropoffLat,
    this.dropoffLng,
    this.routePoints,
    this.routeMinutes,
    this.carAsset,
    this.paymentLabel,
    this.dropoffIsAirport = false,
    this.askedFavoriteName,
  }) : reservation = null;

  @override
  State<RideBookingConfirmedScreen> createState() =>
      _RideBookingConfirmedScreenState();
}

/// App-side mirror of `_scheduled_cancel_fee` in backend/routers/trips.py:
/// free with no driver or more than 60 min out, otherwise the tier fee
/// (kScheduledCancelFeesUsd, the same table the policy page shows) capped
/// by the upfront fare. An estimate — the backend's number is the one
/// actually captured, so the tier resolves with tierKey (= the backend's
/// normalize_tier), NOT the booking-name display mapping.
double estimatedReservationCancelFee(Reservation r, DateTime now) {
  if (!r.hasDriver) return 0;
  if (r.at.difference(now).inMinutes > 60) return 0;
  final feeTier = tierKey(r.vehicleType);
  final feeLabel = feeTier == kTierElectricPro
      ? 'Electric Pro'
      : feeTier == kTierVip
          ? 'VIP'
          : feeTier[0].toUpperCase() + feeTier.substring(1);
  final fee = (kScheduledCancelFeesUsd[feeLabel] ?? 5).toDouble();
  final fare = r.fare ?? 0;
  return fare > 0 && fare < fee ? fare : fee;
}

/// The live map of a reservation that has started — the same screen, built
/// field for field the way Inicio's `_openScheduledRideLive` builds it, from
/// a fresh GET /trips/{id}. Null without a driver or both ends' coordinates.
/// The tracking screen goes home on its own when the trip ends, so the
/// callback only clears the cached ride.
RiderTrackingScreen? liveReservationTrackingScreen(Map<String, dynamic> fresh) {
  final tripId = (fresh['id'] as num?)?.toInt();
  final pickupLat = (fresh['pickup_lat'] as num?)?.toDouble();
  final pickupLng = (fresh['pickup_lng'] as num?)?.toDouble();
  final dropoffLat = (fresh['dropoff_lat'] as num?)?.toDouble();
  final dropoffLng = (fresh['dropoff_lng'] as num?)?.toDouble();
  if (tripId == null || fresh['driver_id'] == null) return null;
  if (pickupLat == null || pickupLng == null ||
      dropoffLat == null || dropoffLng == null) {
    return null;
  }
  final status = (fresh['status'] ?? '').toString().toLowerCase();
  return RiderTrackingScreen(
    pickupLatLng: LatLng(pickupLat, pickupLng),
    dropoffLatLng: LatLng(dropoffLat, dropoffLng),
    driverName: (fresh['driver_name'] ?? 'Driver').toString(),
    driverPhone: (fresh['driver_phone'] ?? '').toString().isNotEmpty
        ? (fresh['driver_phone']).toString()
        : null,
    driverRating: (fresh['driver_rating'] as num?)?.toDouble() ?? 4.9,
    vehicleMake: (fresh['vehicle_make'] ?? '').toString(),
    vehicleModel: (fresh['vehicle_model'] ?? '').toString(),
    vehicleColor: (fresh['vehicle_color'] ?? '').toString(),
    vehiclePlate: (fresh['vehicle_plate'] ?? '').toString(),
    vehicleYear: (fresh['vehicle_year'] ?? '').toString(),
    rideName: (fresh['vehicle_type'] ?? 'Ride').toString(),
    price: (fresh['fare'] as num?)?.toDouble() ?? 0,
    pickupLabel: (fresh['pickup_address'] ?? '').toString(),
    dropoffLabel: (fresh['dropoff_address'] ?? '').toString(),
    tripId: tripId,
    firestoreTripId: 'sql_$tripId',
    stopLatLng: parseTripStop(fresh)?.point,
    stopLabel: parseTripStop(fresh)?.label ?? '',
    driverPhotoUrl: (fresh['driver_photo_url'] ?? '').toString(),
    driverId: (fresh['driver_id'] ?? '').toString(),
    initialStatus: status,
    onTripComplete: () {
      LocalDataService.clearActiveRide();
    },
  );
}

class _RideBookingConfirmedScreenState extends State<RideBookingConfirmedScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  static const _gold = Color(0xFFE8C547);

  /// "Cancelar reserva", a solid red that white text reads on.
  static const _cancelRed = Color(0xFFE5393F);

  /// The card slides up and the check pops.
  late final AnimationController _enterCtrl;
  late final Animation<Offset> _sheetSlide;
  late final Animation<double> _checkScale;

  /// "Esperando conductor"'s dot breathes.
  late final AnimationController _pulseCtrl;

  final GlobalKey _sheetKey = GlobalKey();
  mapbox.MapboxMap? _mapCtrl;
  WebMapController? _webMap;
  bool _leaving = false;

  // ── The map, like choosing the car's (owner 2026-12-11, drawing
  // https://claude.ai/artifact/V4tCR3LP9QgMZht1fg39p2): the thin gold →
  // white line and pin B on its chevrons. The pickup pin falls and sticks
  // in, the line runs to the drop-off, the drop-off pin falls.
  final GradientRouteLine _routeLine = GradientRouteLine(
    sourceId: 'resv-route-src',
    layerId: 'resv-route',
    width: 3,
  );

  /// The flat, north-up camera this page set — the pins are Flutter
  /// widgets placed with the map's own projection, so they need it.
  ({LatLng center, double zoom})? _cam;
  late final AnchoredPinMotion _pickupMotion;
  late final AnchoredPinMotion _dropoffMotion;
  bool _pickupShown = false;
  bool _dropoffShown = false;
  Uint8List? _pickupPinPng;
  Uint8List? _dropoffPinPng;

  /// How much of the line is drawn, 0..1.
  late final AnimationController _lineCtrl;
  bool _introStarted = false;

  /// Done when the route is in hand or will never come.
  final Completer<void> _routeSettled = Completer<void>();
  List<double>? _routeCum;

  /// The light that runs across "Buscando conductor".
  late final AnimationController _shimmerCtrl;

  /// Redraws the countdown and the free-cancel bar.
  Timer? _clockTimer;

  /// The note as last saved here (the server's copy arrives with the
  /// next refresh).
  String? _noteOverride;
  bool _savingNote = false;

  /// The one live Mapbox surface: opened from Inicio, the home mini map is
  /// still mounted underneath, and two surfaces close the app on iOS.
  static const String _mapSurfaceOwner = 'RideBookingConfirmed';
  bool _mapMounted = false;

  /// An existing reservation has no route in hand — fetched on open, for
  /// the gold line and "Llegada aprox.".
  List<LatLng>? _fetchedRoute;
  int? _fetchedMinutes;
  bool _cancelling = false;

  /// The reservation as the server last answered — re-read on a push, on
  /// resume and every 30 s, so a driver taking it, a cancel or its start
  /// shows without closing the app (owner 2026-11-17).
  Reservation? _reservation;
  Timer? _reservationTimer;

  /// The favorite driver asked for this reservation, if any (owner
  /// 2026-12-26). It keeps itself fresh and counts its own minutes.
  FavoriteRequestController? _fav;
  bool _favCardShown = false;
  bool _refreshing = false;
  bool _refreshAgain = false;

  bool get _isDetail => widget.reservation != null;
  List<LatLng>? get _routePoints => widget.routePoints ?? _fetchedRoute;

  /// A VIP reservation (legacy name "Black" included): the VIP style.
  bool get _isVip =>
      widget.reservation != null &&
      tripTierKey(widget.reservation!.vehicleType) == kTierVip;

  /// The pins' size: the VIP page's map draws them smaller (owner
  /// 2026-12-13, "siguen muy grande los pines"), shrunk about their point.
  double get _pinScale => _isVip ? 0.62 : 1.0;
  static final Alignment _pinTipAlignment = Alignment(
    ChevronPin.tip.dx / ChevronPin.width * 2 - 1,
    ChevronPin.tip.dy / ChevronPin.height * 2 - 1,
  );

  @override
  void initState() {
    super.initState();
    _enterCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    _sheetSlide = Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero)
        .animate(CurvedAnimation(
      parent: _enterCtrl,
      curve: const Interval(0, 0.6, curve: Cubic(0.22, 1, 0.36, 1)),
    ));
    _checkScale = CurvedAnimation(
      parent: _enterCtrl,
      curve: const Interval(0.35, 0.9, curve: Curves.elasticOut),
    );
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    _shimmerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    _pickupMotion = AnchoredPinMotion(this);
    _dropoffMotion = AnchoredPinMotion(this);
    _lineCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..addListener(_onLineTick);
    // The page of an existing reservation is opened, not celebrated: the
    // card is simply there and the check never pops.
    if (_isDetail) {
      _enterCtrl.value = 1;
    } else {
      _enterCtrl.forward();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!(MediaQuery.maybeOf(context)?.disableAnimations ?? false)) {
        _pulseCtrl.repeat(reverse: true);
        _shimmerCtrl.repeat();
      }
      _fitRoute();
    });
    unawaited(_loadPinImages());
    // A booking hands its route over; an existing reservation fetches it.
    if (!_isDetail) _routeSettled.complete();
    if (_isDetail) {
      _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        if (mounted) setState(() {});
      });
    }
    if (_hasMapData) unawaited(_acquireMapSurface());
    if (_isDetail) {
      unawaited(_loadRoute());
      _reservation = widget.reservation;
      WidgetsBinding.instance.addObserver(this);
      HomeScreen.scheduledRideRefresh.addListener(_onReservationSignal);
      _reservationTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        final st = WidgetsBinding.instance.lifecycleState;
        if (st == null || st == AppLifecycleState.resumed) {
          unawaited(_refreshReservation());
        }
      });
      final resvId = widget.reservation!.id;
      if (resvId != null) {
        _fav = FavoriteRequestController(
          tripId: resvId,
          refreshOn: HomeScreen.scheduledRideRefresh,
          loader: RideBookingConfirmedScreen.debugFavoriteLoader,
        )
          ..addListener(_onFavoriteChanged)
          ..start();
      }
      // The VIP card names the car's year, which only GET /trips/{id}
      // carries (the reservations list does not): read it on open.
      final r = widget.reservation!;
      if (_isVip &&
          r.hasDriver &&
          (r.trip['vehicle_year'] ?? '').toString().trim().isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_refreshReservation());
        });
      }
    }
  }

  @override
  void dispose() {
    _reservationTimer?.cancel();
    _fav
      ?..removeListener(_onFavoriteChanged)
      ..dispose();
    HomeScreen.scheduledRideRefresh.removeListener(_onReservationSignal);
    WidgetsBinding.instance.removeObserver(this);
    MapSurfaceCoordinator.instance.release(_mapSurfaceOwner);
    _enterCtrl.dispose();
    _pulseCtrl.dispose();
    _shimmerCtrl.dispose();
    _lineCtrl.dispose();
    _pickupMotion.dispose();
    _dropoffMotion.dispose();
    _clockTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _isDetail) {
      unawaited(_refreshReservation());
    }
  }

  void _onReservationSignal() => unawaited(_refreshReservation());

  /// The favorite's request changed (a new state, a new minute): redraw,
  /// and frame the route again when the card that holds it came or went.
  void _onFavoriteChanged() {
    if (!mounted) return;
    final shown = _fav?.asking ?? false;
    setState(() {});
    if (shown != _favCardShown) {
      _favCardShown = shown;
      unawaited(
          Future<void>.delayed(const Duration(milliseconds: 420), _fitRoute));
    }
  }

  /// "Cambiar a cualquier conductor": asks first.
  Future<void> _switchFavoriteToAny() async {
    final fav = _fav;
    final driver = fav?.view?.driver;
    if (fav == null || driver == null) return;
    final ok = await confirmSwitchToAnyDriver(context, driver.shortFirst);
    if (!ok || !mounted) return;
    final done = await fav.switchToAny();
    if (!mounted || done) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(S.of(context).somethingWentWrong)),
    );
  }

  /// The favorite asked for this reservation holds it now.
  bool _favoriteHolds(Reservation r) {
    final v = _fav?.view;
    return v != null &&
        v.state == FavoriteRequestState.taken &&
        v.driver != null &&
        '${v.driver!.driverId}' == '${r.trip['driver_id'] ?? ''}';
  }

  /// The favorite did not take it: his first name, for the line under
  /// "Buscando conductor".
  String? _favoritePassedName() {
    final v = _fav?.view;
    if (v == null || v.driver == null) return null;
    return v.state == FavoriteRequestState.passed ||
            v.state == FavoriteRequestState.declined
        ? v.driver!.shortFirst
        : null;
  }

  /// Re-read the reservation. Cancelled or completed → back with `true`
  /// (the list fades the card out); started → this page becomes the live
  /// map; otherwise the page redraws with what changed (a driver took it).
  /// Leaving waits until this page is on top: a pop under the cancel dialog
  /// or the policy page would close THAT route instead.
  Future<void> _refreshReservation() async {
    final id = _reservation?.id;
    if (id == null || _leaving || _cancelling) return;
    if (_refreshing) {
      _refreshAgain = true;
      return;
    }
    _refreshing = true;
    try {
      final fresh =
          await ApiService.getTrip(id).timeout(const Duration(seconds: 10));
      if (!mounted || _leaving || _cancelling) return;
      final status = (fresh['status'] ?? '').toString().toLowerCase();
      final onTop = ModalRoute.of(context)?.isCurrent == true;
      if (const {'cancelled', 'canceled', 'completed'}.contains(status)) {
        if (!onTop) return;
        debugPrint('[ReservationPage] trip $id is $status — closing');
        _leaving = true;
        Navigator.maybeOf(context)?.pop(true);
        return;
      }
      // Once per trip, like Inicio: a map the rider already backed out of
      // (a push tap opened it over this page) is not opened again — the
      // page just shows the driver; "Ver mapa" in the list reopens it.
      if (Reservation.isLiveTrip(fresh) &&
          !HomeScreen.shownTripIds.contains(id)) {
        final live = liveReservationTrackingScreen(fresh);
        if (live != null) {
          if (!onTop) return;
          if (HomeScreen.claimTripLaunch(id)) {
            debugPrint('[ReservationPage] trip $id is $status — opening the live map');
            HomeScreen.shownTripIds.add(id);
            _leaving = true;
            Navigator.maybeOf(context)?.pushReplacement(slideUpFadeRoute(live));
            return;
          }
        }
      }
      unawaited(_fav?.refresh());
      final r = Reservation.fromTrip(fresh);
      if (r != null) {
        final cardChanged =
            _isVip && r.hasDriver != (_reservation?.hasDriver ?? false);
        setState(() => _reservation = r);
        // The VIP card changes height with the chauffeur: once it has
        // settled, frame the route again above it.
        if (cardChanged) {
          unawaited(Future<void>.delayed(
              const Duration(milliseconds: 420), _fitRoute));
        }
      }
    } catch (e) {
      debugPrint('[ReservationPage] refresh failed: $e');
    } finally {
      _refreshing = false;
      if (_refreshAgain && mounted && !_leaving) {
        _refreshAgain = false;
        unawaited(_refreshReservation());
      }
    }
  }

  /// Claim the one live Mapbox surface before mounting the map.
  Future<void> _acquireMapSurface() async {
    await MapSurfaceCoordinator.instance.acquire(
      owner: _mapSurfaceOwner,
      onRevoke: () async {
        if (!mounted || !_mapMounted) return;
        // Every native handle goes with the widget — a kept one writes into
        // whichever map inherits its channel next.
        _mapCtrl = null;
        _webMap = null;
        _routeLine.forget();
        _mapCreated = false;
        setState(() => _mapMounted = false);
        await surfaceRemoved();
      },
    );
    if (!mounted) {
      MapSurfaceCoordinator.instance.release(_mapSurfaceOwner);
      return;
    }
    setState(() => _mapMounted = true);
    // A test's stand-in is ready at once (no style to load).
    if (RideBookingConfirmedScreen.debugMapStandIn != null) {
      _mapCreated = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _fitRoute());
    }
  }

  Future<void> _loadRoute() async {
    try {
      final a = widget.pickupLat, b = widget.pickupLng;
      final c = widget.dropoffLat, d = widget.dropoffLng;
      if (a == null || b == null || c == null || d == null) return;
      final route = await DirectionsService(ApiKeys.webServices)
          .getRoute(origin: LatLng(a, b), destination: LatLng(c, d))
          .timeout(const Duration(seconds: 8), onTimeout: () => null);
      if (!mounted || route == null) return;
      final secs = route.durationSeconds;
      setState(() {
        if (route.points.length >= 2) _fetchedRoute = route.points;
        if (secs != null && secs > 0) _fetchedMinutes = (secs / 60).ceil();
      });
      // The card may have grown by "Llegada aprox." — frame again.
      WidgetsBinding.instance.addPostFrameCallback((_) => _fitRoute());
    } catch (_) {
    } finally {
      if (!_routeSettled.isCompleted) _routeSettled.complete();
    }
  }

  /// Pin B, the ride-selection page's: the same rendered pins (the person,
  /// and the plane or the flag), standing on chevrons drawn by Flutter.
  Future<void> _loadPinImages() async {
    try {
      final pins = await Future.wait([
        renderCircularPinBytes(
            icon: CircularPinIcon.person, isPickup: true, radius: 36),
        renderCircularPinBytes(
            icon: widget.dropoffIsAirport
                ? CircularPinIcon.airplane
                : CircularPinIcon.flag,
            isPickup: false,
            radius: 36),
      ]);
      if (!mounted) return;
      setState(() {
        _pickupPinPng = pins[0];
        _dropoffPinPng = pins[1];
      });
      unawaited(_playIntro());
    } catch (_) {}
  }

  /// The opening: the pickup pin falls and sticks in, the line runs from
  /// it to the drop-off, the drop-off pin falls. Waits for the map's
  /// camera and the pins' images; the route it waits for settles within
  /// 8 s (fetched or not).
  Future<void> _playIntro() async {
    if (_introStarted || !mounted) return;
    if (_cam == null || _pickupPinPng == null || !_mapCreated) return;
    _introStarted = true;
    final reduce = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    await _dropPin(_pickupMotion, () => _pickupShown = true, reduce);
    await _routeSettled.future;
    if (!mounted) return;
    final pts = _routePoints;
    if (pts != null && pts.length >= 2) {
      if (reduce) {
        _lineCtrl.value = 1;
      } else {
        try {
          await _lineCtrl
              .animateTo(1, curve: Curves.easeInOut)
              .orCancel;
        } on TickerCanceled {
          return;
        }
      }
    }
    if (!mounted) return;
    await _dropPin(_dropoffMotion, () => _dropoffShown = true, reduce);
  }

  /// One pin: it shows 16 pt up, falls, presses in and opens into its
  /// chevrons; done when the chevrons are open.
  Future<void> _dropPin(
      AnchoredPinMotion m, VoidCallback show, bool reduce) async {
    if (!mounted) return;
    m.lift.value = reduce ? 0 : 1;
    setState(show);
    await m.down(reduceMotion: reduce);
    if (reduce || !mounted) return;
    await Future<void>.delayed(const Duration(milliseconds: 470));
  }

  bool _mapCreated = false;

  void _onLineTick() => unawaited(_drawLine(_lineCtrl.value));

  /// The first [t] (0..1) of the route, measured along it.
  List<LatLng>? _routePrefix(double t) {
    final pts = _routePoints;
    if (pts == null || pts.length < 2) return null;
    if (t >= 1) return pts;
    var cum = _routeCum;
    if (cum == null || cum.length != pts.length) {
      cum = <double>[0];
      for (var i = 1; i < pts.length; i++) {
        final dy = pts[i].latitude - pts[i - 1].latitude;
        final dx = (pts[i].longitude - pts[i - 1].longitude) *
            math.cos(pts[i].latitude * math.pi / 180);
        cum.add(cum.last + math.sqrt(dx * dx + dy * dy));
      }
      _routeCum = cum;
    }
    final want = cum.last * t.clamp(0.0, 1.0);
    final out = <LatLng>[pts.first];
    for (var i = 1; i < pts.length; i++) {
      if (cum[i] <= want) {
        out.add(pts[i]);
        continue;
      }
      final seg = cum[i] - cum[i - 1];
      final f = seg <= 0 ? 0.0 : (want - cum[i - 1]) / seg;
      out.add(LatLng(
        pts[i - 1].latitude + (pts[i].latitude - pts[i - 1].latitude) * f,
        pts[i - 1].longitude + (pts[i].longitude - pts[i - 1].longitude) * f,
      ));
      break;
    }
    if (out.length < 2) out.add(out.first);
    return out;
  }

  /// The line, drawn up to [t] — the GL JS map takes the app's gold (it
  /// has no gradient line).
  Future<void> _drawLine(double t) async {
    final pts = _routePrefix(t);
    if (pts == null) return;
    final web = _webMap;
    if (web != null) {
      web.setPolyline(
        'route',
        pts.map((p) => (lng: p.longitude, lat: p.latitude)).toList(),
        color: '#F0CA3E',
        width: 2.5,
      );
      return;
    }
    final map = _mapCtrl;
    if (map == null) return;
    final ok = await _routeLine.set(map, pts);
    // A style still loading refuses the first write: the finished line
    // tries again.
    if (!ok && t >= 1 && mounted && _mapCtrl == map) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (mounted && _mapCtrl == map) await _routeLine.set(map, pts);
    }
  }

  bool get _hasMapData => widget.pickupLat != null && widget.pickupLng != null;

  /// Every point the camera has to show: the route, or the two ends.
  List<LatLng> get _framePoints {
    final route = _routePoints;
    if (route != null && route.length >= 2) return route;
    return [
      if (widget.pickupLat != null && widget.pickupLng != null)
        LatLng(widget.pickupLat!, widget.pickupLng!),
      if (widget.dropoffLat != null && widget.dropoffLng != null)
        LatLng(widget.dropoffLat!, widget.dropoffLng!),
    ];
  }

  /// The card's height — the map frames the route in what is left above.
  double get _sheetHeight {
    final box = _sheetKey.currentContext?.findRenderObject() as RenderBox?;
    final h = (box != null && box.hasSize) ? box.size.height : 470.0;
    final media = MediaQuery.maybeOf(context);
    return media == null ? h : math.min(h, _sheetCap(media));
  }

  /// The tallest the card gets: on a short phone it scrolls inside this,
  /// and the map keeps a band for the route above it.
  double _sheetCap(MediaQueryData media) =>
      math.max(320.0, media.size.height - media.padding.top - 170);

  /// The whole route above the card, flat and north-up — worked out here
  /// with the map's own Web Mercator (FlatMapProjection.fitFlat), so the
  /// pins Flutter draws land on the pixels the map does.
  Future<void> _fitRoute() async {
    if (!mounted) return;
    final pts = _framePoints;
    if (pts.isEmpty) return;
    final media = MediaQuery.maybeOf(context);
    if (media == null || media.size.isEmpty) return;
    final fit = FlatMapProjection.fitFlat(
      points: pts,
      viewport: media.size,
      // Room for the pin standing over each end.
      top: media.padding.top + 48 + ChevronPin.pinBox * _pinScale,
      bottom: _sheetHeight + 16,
      left: 48,
      right: 48,
      maxZoom: 16.5,
    );
    if (fit == null) return;
    final cam = (center: fit.center, zoom: fit.zoom.clamp(3.0, 16.5));
    if (_cam == null || _cam!.center != cam.center || _cam!.zoom != cam.zoom) {
      setState(() => _cam = cam);
    }
    final web = _webMap;
    if (web != null) {
      web.flyTo(
        lng: cam.center.longitude,
        lat: cam.center.latitude,
        zoom: cam.zoom,
        bearing: 0,
        pitch: 0,
        durationMs: 0,
      );
    }
    final map = _mapCtrl;
    if (map != null) {
      try {
        await map.setCamera(mapbox.CameraOptions(
          center: mapbox.Point(
            coordinates:
                mapbox.Position(cam.center.longitude, cam.center.latitude),
          ),
          zoom: cam.zoom,
          bearing: 0,
          pitch: 0,
        ));
      } catch (_) {}
    }
    unawaited(_playIntro());
  }

  /// Where [p] is on screen under [_cam], or null.
  Offset? _onScreen(double? lat, double? lng, Size viewport) {
    final cam = _cam;
    if (cam == null || lat == null || lng == null) return null;
    return FlatMapProjection.screenOffsetFlat(
      target: LatLng(lat, lng),
      cameraCenter: cam.center,
      zoom: cam.zoom,
      bearingDeg: 0,
      pitchDeg: 0,
      viewport: viewport,
    );
  }

  /// One end's pin, its point on the coordinate.
  Widget _pinAt(Offset? at, Uint8List? png, AnchoredPinMotion m, bool shown,
      String key) {
    if (at == null || png == null || !shown) return const SizedBox.shrink();
    return Positioned(
      left: at.dx - ChevronPin.tip.dx,
      top: at.dy - ChevronPin.tip.dy,
      child: AnimatedBuilder(
        key: ValueKey(key),
        animation: m.listenable,
        builder: (_, __) {
          final pin = ChevronPin(
            pin: Image.memory(png, width: 52, gaplessPlayback: true),
            lift: m.liftPx,
            anchor: m.anchorValue,
            squash: m.squashValue,
            ripple: m.ripple.value,
          );
          if (_pinScale == 1) return pin;
          // Smaller about its point, which stays on the coordinate.
          return Transform.scale(
            scale: _pinScale,
            alignment: _pinTipAlignment,
            child: pin,
          );
        },
      ),
    );
  }

  void _goHome({bool openReservations = false}) {
    if (_leaving) return;
    _leaving = true;
    final nav = Navigator.maybeOf(context);
    if (nav == null) return;
    nav.pushAndRemoveUntil(
      PageRouteBuilder(
        pageBuilder: (_, __, ___) => const HomeScreen(),
        transitionDuration: const Duration(milliseconds: 300),
        transitionsBuilder: (_, anim, __, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
      (_) => false,
    );
    // "Ver mis reservas": the reservations ("Tus reservas") over home, so
    // back lands on home — not on this page.
    if (openReservations) {
      nav.push(slideUpFadeRoute(const ScheduleHubScreen()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final media = MediaQuery.of(context);
    // The framed camera when it is already worked out (the map mounts
    // after the card is laid out), so the map opens where it stays.
    final cam = _cam;
    final midLat = cam?.center.latitude ??
        ((widget.pickupLat != null && widget.dropoffLat != null)
            ? (widget.pickupLat! + widget.dropoffLat!) / 2
            : widget.pickupLat ?? 0);
    final midLng = cam?.center.longitude ??
        ((widget.pickupLng != null && widget.dropoffLng != null)
            ? (widget.pickupLng! + widget.dropoffLng!) / 2
            : widget.pickupLng ?? 0);
    final startZoom = cam?.zoom ?? 12.0;
    final pickupAt = _onScreen(widget.pickupLat, widget.pickupLng, media.size);
    final dropoffAt =
        _onScreen(widget.dropoffLat, widget.dropoffLng, media.size);
    final standIn = RideBookingConfirmedScreen.debugMapStandIn;

    return PopScope(
      // Back = Listo: the booking is done, there is nothing behind to undo.
      // An existing reservation's page goes back where it came from.
      canPop: _isDetail,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goHome();
      },
      child: Scaffold(
        backgroundColor: neuBase,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // ── The route ──
            if (_hasMapData && _mapMounted)
              IgnorePointer(
                child: RepaintBoundary(
                  // The native MapWidget has no web implementation — GL JS
                  // takes over in the browser with the same route + pins.
                  child: standIn != null
                      ? (cam == null
                          ? const ColoredBox(color: neuBase)
                          : standIn(cam.center, cam.zoom))
                      : kIsWeb
                      ? WebMapView(
                          key: const ValueKey('booking_confirmed_map_web'),
                          initialLng: midLng,
                          initialLat: midLat,
                          initialZoom: startZoom,
                          styleUri: MapboxConfig.styleDark,
                          onControllerCreated: _onWebMapCreated,
                        )
                      : mapbox.MapWidget(
                          textureView: true,
                          styleUri: MapboxConfig.styleDark,
                          cameraOptions: mapbox.CameraOptions(
                            center: mapbox.Point(
                              coordinates: mapbox.Position(midLng, midLat),
                            ),
                            zoom: startZoom,
                            pitch: 0.0,
                          ),
                          onMapCreated: _onMapCreated,
                        ),
                ),
              )
            else
              const ColoredBox(color: neuBase),

            // Pin B on both ends, over the map and under the card.
            if (_hasMapData && _mapMounted)
              Positioned.fill(
                child: IgnorePointer(
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      _pinAt(pickupAt, _pickupPinPng, _pickupMotion,
                          _pickupShown, 'resv-pickup-pin'),
                      _pinAt(dropoffAt, _dropoffPinPng, _dropoffMotion,
                          _dropoffShown, 'resv-dropoff-pin'),
                    ],
                  ),
                ),
              ),

            // A soft shade under the status bar so its icons read on the map.
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: media.padding.top + 60,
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

            // ── The card ──
            Align(
              alignment: Alignment.bottomCenter,
              child: SlideTransition(
                position: _sheetSlide,
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: _sheetCap(media)),
                  child: SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    child: _sheet(s, media),
                  ),
                ),
              ),
            ),

            if (_isDetail)
              Positioned(
                top: media.padding.top + 8,
                left: 16,
                child: GestureDetector(
                  key: const ValueKey('reservation-back'),
                  onTap: () => Navigator.maybeOf(context)?.maybePop(),
                  child: _isVip
                      // The VIP drawing's: a little larger, lifted off the map.
                      ? Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: const Color(0xCC15151C),
                            shape: BoxShape.circle,
                            border: Border.all(
                                color: Colors.white.withValues(alpha: 0.08)),
                            boxShadow: const [
                              BoxShadow(
                                color: Colors.black54,
                                blurRadius: 10,
                                offset: Offset(0, 3),
                              ),
                            ],
                          ),
                          child: const Icon(Icons.arrow_back_rounded,
                              color: Colors.white, size: 22),
                        )
                      : Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: neuBase.withValues(alpha: 0.92),
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: Colors.white.withValues(alpha: 0.08)),
                    ),
                    child: const Icon(Icons.arrow_back_rounded,
                        color: Colors.white, size: 21),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// "Cancela gratis hasta las 4:30 AM", or what cancelling costs now.
  String _cancelNote(S s, Reservation r) {
    final now = DateTime.now();
    final freeUntil = r.at.subtract(const Duration(minutes: 60));
    if (now.isBefore(freeUntil)) return s.cancelFreeUntil(s.bookedClock(freeUntil));
    final fee = estimatedReservationCancelFee(r, now);
    return fee <= 0 ? s.cancelFreeNow : s.cancelFeeNow(fee.toStringAsFixed(0));
  }

  /// Confirmation shows the fee for THIS reservation's window/tier; the
  /// backend applies the same rule and returns the fee it captured. Back to
  /// the list with `true`, which fades the card out there.
  Future<void> _confirmCancel(Reservation r) async {
    final s = S.of(context);
    final id = r.id;
    if (id == null || _cancelling) return;
    final fee = estimatedReservationCancelFee(r, DateTime.now());
    final ok = await showDialog<bool>(
      context: context,
      builder: (dlgCtx) => AlertDialog(
        backgroundColor: neuSurface,
        title: Text(s.cancelRideQuestion,
            style: const TextStyle(
                color: Colors.white, fontWeight: FontWeight.w800)),
        content: Text(
          '${s.cancelRideConfirm}\n\n'
          '${fee <= 0 ? s.rideCancelFreeNote : s.rideCancelFeeNote(fee.toStringAsFixed(0))}',
          style: const TextStyle(color: Colors.white70, height: 1.45),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.maybeOf(dlgCtx)?.pop(false),
            child: Text(s.keep,
                style: const TextStyle(color: Colors.white70)),
          ),
          TextButton(
            onPressed: () => Navigator.maybeOf(dlgCtx)?.pop(true),
            child: Text(s.cancelReservation,
                style: const TextStyle(
                    color: Color(0xFFFF6B6B),
                    fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _cancelling = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final res = await ApiService.cancelTrip(id)
          .timeout(const Duration(seconds: 15));
      if (!mounted) return;
      final charged = (res['cancellation_fee'] as num?)?.toDouble() ?? 0;
      messenger?.showSnackBar(SnackBar(
        content: Text(charged > 0
            ? s.rideCancelledFee(charged.toStringAsFixed(2))
            : s.rideCancelled),
      ));
      Navigator.maybeOf(context)?.pop(true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _cancelling = false);
      messenger?.showSnackBar(SnackBar(content: Text(s.somethingWentWrong)));
    }
  }

  Widget _sheet(S s, MediaQueryData media) {
    // The fresh copy (null right after booking, like widget.reservation).
    final r = _reservation;
    if (r != null && _isVip) return _vipSheet(s, media, r);
    final minutes = widget.routeMinutes ?? _fetchedMinutes;
    final arrival = minutes != null && minutes > 0
        ? widget.scheduledAt.add(Duration(minutes: minutes))
        : null;
    final price = widget.isFree ? s.free : '\$${widget.fare.toStringAsFixed(2)}';
    final now = DateTime.now();
    final counting = r != null && widget.scheduledAt.isAfter(now);

    return Container(
      key: _sheetKey,
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(20, 10, 20, media.padding.bottom + 10),
      decoration: BoxDecoration(
        color: neuBase,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.55),
            blurRadius: 30,
            offset: const Offset(0, -10),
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
                color: Colors.white.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          SizedBox(height: r != null ? 10 : 12),

          // ✓ Viaje reservado — only right after booking.
          if (r == null) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ScaleTransition(
                  scale: _checkScale,
                  child: Container(
                    width: 30,
                    height: 30,
                    margin: const EdgeInsets.only(top: 2),
                    decoration: const BoxDecoration(
                      color: _gold,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.check_rounded,
                        color: Colors.black, size: 19),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.bookedTitle,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                          height: 1.15,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        s.bookedSubtitle.replaceAll('\n', ' '),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontSize: 13,
                          height: 1.35,
                        ),
                      ),
                      if ((widget.askedFavoriteName ?? '').isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Row(
                          key: const ValueKey('booked-favorite-asked'),
                          children: [
                            const Icon(Icons.favorite_rounded,
                                size: 14, color: _gold),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                s.favBookedAsked(widget.askedFavoriteName!),
                                style: const TextStyle(
                                  color: _gold,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  height: 1.3,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
          ],

          // When — the time large, the arrival beside it.
          Container(
            key: const ValueKey('booked-when'),
            padding: r != null
                ? const EdgeInsets.fromLTRB(2, 0, 2, 0)
                : const EdgeInsets.fromLTRB(16, 10, 16, 10),
            // A reservation's page has no box here: fewer frames, more air.
            decoration: r != null ? null : neuBox(radius: 16, pressed: true),
            child: Row(
              crossAxisAlignment: counting
                  ? CrossAxisAlignment.center
                  : CrossAxisAlignment.end,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.bookedDay(widget.scheduledAt).toUpperCase(),
                        style: const TextStyle(
                          color: _gold,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.1,
                        ),
                      ),
                      Text(
                        s.bookedClock(widget.scheduledAt),
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: r != null ? 30 : 32,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.5,
                          height: 1.1,
                        ),
                      ),
                    ],
                  ),
                ),
                if (counting)
                  _countdown(s, widget.scheduledAt.difference(now))
                else if (arrival != null)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        s.bookedArrivalApprox,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.55),
                          fontSize: 12,
                        ),
                      ),
                      Text(
                        s.bookedClock(arrival),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          SizedBox(height: r != null ? 18 : 12),

          // Who is coming (owner 2026-12-11). No steps: this page only lives
          // until the driver heads out — then the live trip opens by itself.
          if (r != null) ...[
            // A favorite being asked takes this place with its own card
            // (owner 2026-12-26); it redraws itself as its minutes pass.
            FavoriteRequestPanel(
              controller: _fav,
              showCard: !r.hasDriver,
              onSwitch: _switchFavoriteToAny,
              breath: _pulseCtrl,
              orElse: (_) => SizedBox(
                // One more line when it reads "Tu favorito confirmó".
                height: r.hasDriver && _favoriteHolds(r) ? 66 : 50,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 350),
                  switchInCurve: Curves.easeOut,
                  switchOutCurve: Curves.easeIn,
                  transitionBuilder: (child, anim) => FadeTransition(
                    opacity: anim,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, 0.1),
                        end: Offset.zero,
                      ).animate(anim),
                      child: child,
                    ),
                  ),
                  child: r.hasDriver
                      ? _ResvDriverRow(
                          key: ValueKey('resv-driver-${r.trip['driver_id']}'),
                          reservation: r,
                          carLine: vehicleCarLine(
                            make: (r.trip['vehicle_make'] ?? '').toString(),
                            model: (r.trip['vehicle_model'] ?? '').toString(),
                            color: (r.trip['vehicle_color'] ?? '').toString(),
                            es: s.isSpanish,
                          ),
                          plate:
                              (r.trip['vehicle_plate'] ?? '').toString().trim(),
                          plateState:
                              (r.trip['vehicle_plate_state'] ?? '').toString(),
                          plateLabel: s.plateLabel.toUpperCase(),
                          favoriteLine:
                              _favoriteHolds(r) ? s.favConfirmed : null,
                        )
                      : _ResvSearchingRow(
                          key: const ValueKey('resv-searching'),
                          title: s.findingDriverLabel,
                          subtitle: _favoritePassedName() == null
                              ? s.resvSearchingSub
                              : s.favPassedSub(_favoritePassedName()!),
                          breath: _pulseCtrl,
                          shimmer: _shimmerCtrl,
                        ),
                ),
              ),
            ),
            const SizedBox(height: 18),
          ],

          // Pickup → drop-off on the app's rail.
          ReservationRail(
            pickup: widget.pickupAddress,
            dropoff: widget.dropoffAddress,
            gap: r != null ? 12 : 14,
          ),
          if (r != null)
            const SizedBox(height: 18)
          else ...[
            const SizedBox(height: 10),
            Divider(color: Colors.white.withValues(alpha: 0.06), height: 1),
            const SizedBox(height: 10),
          ],

          // The car, the payment, the price.
          Row(
            children: [
              if (widget.carAsset != null) ...[
                SizedBox(
                  width: 72,
                  height: 30,
                  child: Image.asset(
                    widget.carAsset!,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => const Icon(
                        Icons.directions_car_rounded,
                        color: _gold,
                        size: 24),
                  ),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.vehicleType,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if ((widget.paymentLabel ?? '').isNotEmpty)
                      Row(
                        children: [
                          Icon(Icons.credit_card_rounded,
                              size: 14,
                              color: Colors.white.withValues(alpha: 0.55)),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              widget.paymentLabel!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.6),
                                fontSize: 12.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
              if (r == null || widget.fare > 0)
                Text(
                  price,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
            ],
          ),
          SizedBox(height: r != null ? 16 : 12),

          // Esperando conductor — or, on an existing reservation, who is
          // coming.
          if (r == null) ...[
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: _gold.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: _gold.withValues(alpha: 0.3)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    FadeTransition(
                      opacity: Tween<double>(begin: 1, end: 0.25)
                          .animate(_pulseCtrl),
                      child: Container(
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(
                            color: _gold, shape: BoxShape.circle),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      s.bookedWaitingDriver,
                      style: const TextStyle(
                        color: _gold,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],

          if (r == null) ...[
            SizedBox(
              height: 52,
              child: ElevatedButton(
                key: const ValueKey('booked-done'),
                onPressed: _goHome,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _gold,
                  foregroundColor: Colors.black,
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                ),
                child: Text(
                  s.done,
                  style:
                      const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                ),
              ),
            ),
            const SizedBox(height: 4),
            TextButton(
              key: const ValueKey('booked-see-reservations'),
              onPressed: () => _goHome(openReservations: true),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 38),
                padding: const EdgeInsets.symmetric(vertical: 6),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                s.bookedSeeReservations,
                style: const TextStyle(
                  color: _gold,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ] else ...[
            _noteRow(s, r),
            const SizedBox(height: 18),
            // Until when it is free, and a bar that drains toward it.
            Text(
              _cancelNote(s, r),
              key: const ValueKey('reservation-cancel-note'),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.6),
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 6),
            _freeBar(r, now),
            const SizedBox(height: 10),
            SizedBox(
              height: 46,
              child: ElevatedButton(
                key: const ValueKey('reservation-cancel'),
                onPressed: _cancelling ? null : () => _confirmCancel(r),
                // Solid red (owner 2026-12-11: "botón rojo y amarillo, no
                // así color light").
                style: ElevatedButton.styleFrom(
                  backgroundColor: _cancelRed,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: _cancelRed,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  elevation: 0,
                ),
                child: _cancelling
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : Text(
                        s.cancelReservation,
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w800),
                      ),
              ),
            ),
            const SizedBox(height: 4),
            // A gold link under Cancelar (owner 2026-12-11: "ver políticas
            // quiero que sea un link no un botón… no tan cargado"; it was a
            // button since 2026-11-08).
            Center(
              child: TextButton(
                key: const ValueKey('reservation-policy'),
                onPressed: () => Navigator.maybeOf(context)
                    ?.push(slideUpFadeRoute(const ScheduleCancelPolicyScreen())),
                style: TextButton.styleFrom(
                  foregroundColor: _gold,
                  minimumSize: const Size(0, 40),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  s.viewCancelPolicy,
                  style: const TextStyle(
                    color: _gold,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// The bar that drains until cancelling stops being free.
  Widget _freeBar(
    Reservation r,
    DateTime now, {
    double height = 3,
    double radius = 2,
    Color? track,
  }) {
    return TweenAnimationBuilder<double>(
      key: const ValueKey('reservation-free-bar'),
      tween: Tween(begin: 1, end: _freeLeft(r, now)),
      duration: const Duration(milliseconds: 1200),
      curve: Curves.easeOut,
      builder: (_, v, __) => ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: SizedBox(
          height: height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(
                  color: track ?? Colors.white.withValues(alpha: 0.08)),
              FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: v.clamp(0.0, 1.0),
                child: const ColoredBox(color: _gold),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── VIP (owner 2026-12-13, drawings v5/v6: https://claude.ai/artifact/
  // SdPLv81TfmbVCEJErzngzC, https://claude.ai/artifact/BZhBjKyExyxkEc8ZTZZWM9)

  static const _vipSheetBg = Color(0xFF111116);
  static const _vipGrey = Color(0xFF9A9AA8);
  static const _vipRed = Color(0xFFE5484D);
  static const _vipGreen = Color(0xFF34C759);

  /// VIP's free wait at the pickup (owner 2026-12-13: 10 minutes; the
  /// other categories keep 5).
  static const int _vipFreeWaitMinutes = 10;

  /// A VIP reservation's card: everything the page of any reservation has
  /// (#108 — the time and the countdown, who is coming, the route, the
  /// price, the note, until when cancelling is free, Cancelar reserva and
  /// Ver política), drawn the VIP way. Two states: "Reservada" while it
  /// looks for a chauffeur (no plate yet), "Chofer asignado" once one took
  /// it (his car and the state's plate).
  Widget _vipSheet(S s, MediaQueryData media, Reservation r) {
    final now = DateTime.now();
    final counting = widget.scheduledAt.isAfter(now);
    final minutes = widget.routeMinutes ?? _fetchedMinutes;
    final arrival = minutes != null && minutes > 0
        ? widget.scheduledAt.add(Duration(minutes: minutes))
        : null;
    final driver = r.hasDriver;
    final (pickTitle, pickSub) = splitBookedAddress(widget.pickupAddress);
    final (dropTitle, dropSub) = splitBookedAddress(widget.dropoffAddress);
    final price =
        widget.fare > 0 ? '\$${widget.fare.toStringAsFixed(2)}' : '';
    final pay = [widget.paymentLabel ?? '', price]
        .where((p) => p.isNotEmpty)
        .join(' · ');
    final trip = r.trip;
    final carName = [
      (trip['vehicle_make'] ?? '').toString().trim(),
      (trip['vehicle_model'] ?? '').toString().trim(),
    ].where((p) => p.isNotEmpty).join(' ');
    final body = Theme.of(context).textTheme.bodyMedium;
    // A favorite being asked (owner 2026-12-26): the gold card names who,
    // and the note and "Cambiar a cualquier conductor" sit under it.
    final favView = _fav?.view;
    final favAsked = !driver && favView != null && favView.asking
        ? favView.driver
        : null;

    return Container(
      key: _sheetKey,
      width: double.infinity,
      padding: EdgeInsets.fromLTRB(16, 10, 16, media.padding.bottom + 6),
      decoration: const BoxDecoration(
        color: _vipSheetBg,
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: Colors.black54,
            blurRadius: 20,
            offset: Offset(0, -4),
          ),
        ],
      ),
      // The drawing's type: the app's font at its own line height, with no
      // added tracking (the theme's body style adds both).
      child: DefaultTextStyle(
        style: TextStyle(
          fontFamily: body?.fontFamily,
          fontFamilyFallback: body?.fontFamilyFallback,
          fontSize: body?.fontSize ?? 14,
          color: Colors.white,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 5,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Text(
                  s.vipResvLabel,
                  style: const TextStyle(
                    color: _gold,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 2,
                  ),
                ),
                const Spacer(),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  child: _vipStatusPill(s, driver,
                      favorite: driver && _favoriteHolds(r)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              s.vipWhen(widget.scheduledAt),
              key: const ValueKey('booked-when'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 25,
                fontWeight: FontWeight.w800,
                height: 1.2,
              ),
            ),
            if (counting)
              TweenAnimationBuilder<double>(
                key: const ValueKey('reservation-countdown'),
                tween: Tween(begin: 0, end: 1),
                duration: const Duration(milliseconds: 400),
                builder: (_, o, child) => Opacity(opacity: o, child: child),
                child: Text(
                  s.vipTimeLeft(widget.scheduledAt.difference(now)),
                  style: const TextStyle(
                    color: _gold,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            const SizedBox(height: 12),

            // Who is coming: the gold card with the SUV from the side.
            AnimatedSize(
              duration: const Duration(milliseconds: 350),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 350),
                switchInCurve: Curves.easeOut,
                switchOutCurve: Curves.easeIn,
                layoutBuilder: (current, previous) => Stack(
                  alignment: Alignment.topCenter,
                  children: [...previous, if (current != null) current],
                ),
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.06),
                      end: Offset.zero,
                    ).animate(anim),
                    child: child,
                  ),
                ),
                child: driver
                    ? _VipChauffeurCard(
                        key: ValueKey('vip-chauffeur-${trip['driver_id']}'),
                        reservation: r,
                        label: s.vipYourChauffeur,
                        carName: carName.isEmpty ? s.vipFleet : carName,
                        carDetails: s.vipCarDetails(
                          color: (trip['vehicle_color'] ?? '').toString(),
                          year: (trip['vehicle_year'] ?? '').toString(),
                        ),
                        plate: (trip['vehicle_plate'] ?? '').toString().trim(),
                        plateState:
                            (trip['vehicle_plate_state'] ?? '').toString(),
                        plateLabel: s.plateLabel.toUpperCase(),
                      )
                    : _VipSearchingCard(
                        key: const ValueKey('vip-searching'),
                        label: s.vipYourChauffeur,
                        title: favAsked == null
                            ? s.findingDriverLabel
                            : s.favRequested(favAsked.name),
                        subtitle: favAsked != null
                            ? (favView!.state == FavoriteRequestState.waiting
                                ? s.favWaiting(_fav?.minutesLeft)
                                : s.favOpenLine)
                            : _favoritePassedName() != null
                                ? s.favPassedSub(_favoritePassedName()!)
                                : s.vipSearchingSub,
                        fleet: s.vipFleet,
                        // With a favorite asked, what happens if they
                        // cannot — the page has no room for a second box.
                        fleetSub: favAsked == null
                            ? s.vipFleetSub
                            : s.favIfCannot(favAsked.shortFirst),
                        breath: _pulseCtrl,
                        shimmer: _shimmerCtrl,
                      ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: favAsked == null
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: FavoriteAskedFooter(
                        name: favAsked.shortFirst,
                        busy: _fav?.switching ?? false,
                        onSwitch: _switchFavoriteToAny,
                        compact: true,
                      ),
                    ),
            ),
            SizedBox(height: favAsked == null ? 14 : 6),

            // Pickup → drop-off, each with its time; the note for the driver
            // belongs to the pickup, so it sits under it.
            _vipLeg(
              pickup: true,
              title: pickTitle,
              subtitle: pickSub,
              time: s.bookedClock(widget.scheduledAt),
              extra: _vipNoteLine(s, r),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Container(width: 2, height: 12, color: Colors.white24),
              ),
            ),
            _vipLeg(
              pickup: false,
              title: dropTitle,
              subtitle: dropSub,
              time: arrival == null ? '' : '≈ ${s.bookedClock(arrival)}',
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _vipChip(Icons.hourglass_bottom_rounded,
                    s.vipFreeWait(_vipFreeWaitMinutes),
                    key: const ValueKey('vip-free-wait')),
                if (pay.isNotEmpty)
                  _vipChip(Icons.credit_card_rounded, pay,
                      key: const ValueKey('vip-price')),
              ],
            ),
            const SizedBox(height: 12),

            // Until when it is free: with no chauffeur, always; with one, the
            // hour before the pickup, and a bar that drains toward it.
            Text(
              driver ? _cancelNote(s, r) : s.vipCancelFreeNoDriver,
              key: const ValueKey('reservation-cancel-note'),
              style: const TextStyle(color: _vipGrey, fontSize: 12.5),
            ),
            if (driver) ...[
              const SizedBox(height: 6),
              _freeBar(r, now, height: 4, radius: 3, track: Colors.white12),
            ],
            const SizedBox(height: 12),
            SizedBox(
              height: 48,
              child: ElevatedButton(
                key: const ValueKey('reservation-cancel'),
                onPressed: _cancelling ? null : () => _confirmCancel(r),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _vipRed,
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: _vipRed,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                  elevation: 0,
                ),
                child: _cancelling
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : Text(
                        s.cancelReservation,
                        style: const TextStyle(
                            fontSize: 15.5, fontWeight: FontWeight.w800),
                      ),
              ),
            ),
            const SizedBox(height: 2),
            Center(
              child: TextButton(
                key: const ValueKey('reservation-policy'),
                onPressed: () => Navigator.maybeOf(context)
                    ?.push(slideUpFadeRoute(const ScheduleCancelPolicyScreen())),
                style: TextButton.styleFrom(
                  foregroundColor: _gold,
                  minimumSize: const Size(0, 38),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: Text(
                  s.viewCancelPolicy,
                  style: const TextStyle(
                    color: _gold,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    decoration: TextDecoration.underline,
                    decorationColor: _gold,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// "Reservada" (gold) or "Chofer asignado" (green), top right.
  Widget _vipStatusPill(S s, bool driver, {bool favorite = false}) {
    final c = driver ? _vipGreen : _gold;
    return Container(
      key: ValueKey('vip-pill-$driver-$favorite'),
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            driver ? Icons.check_circle_rounded : Icons.schedule_rounded,
            color: c,
            size: 14,
          ),
          const SizedBox(width: 4),
          Text(
            // The favorite the rider asked for took it (owner 2026-12-26).
            favorite
                ? s.favConfirmed
                : driver
                    ? s.vipResvAssigned
                    : s.vipResvBooked,
            style: TextStyle(
              color: c,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }

  /// One end: its ring (gold with a dot = pickup, white = drop-off), the
  /// place and its street, and the time on the right.
  Widget _vipLeg({
    required bool pickup,
    required String title,
    required String subtitle,
    required String time,
    Widget? extra,
  }) {
    final c = pickup ? _gold : Colors.white;
    // The ring and the time sit level with the place and its street (two
    // lines), whatever comes under them.
    final lead = subtitle.isEmpty ? 1.0 : 8.5;
    final ring = Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: c, width: 3.5),
        color: const Color(0xFF0B1530),
      ),
      child: pickup
          ? Center(
              child: Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(color: c, shape: BoxShape.circle),
              ),
            )
          : null,
    );
    final row = Row(
      crossAxisAlignment: extra == null
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 22,
          child: Column(
            children: [
              SizedBox(height: lead),
              ring,
              // Something under the place (the note): the rail runs on
              // past it to the next end.
              if (extra != null) ...[
                const SizedBox(height: 8),
                Expanded(
                  child: Container(width: 2, color: Colors.white24),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (subtitle.isNotEmpty)
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _vipGrey, fontSize: 12),
                ),
              if (extra != null) extra,
            ],
          ),
        ),
        if (time.isNotEmpty) ...[
          const SizedBox(width: 8),
          Padding(
            padding: EdgeInsets.only(top: lead),
            child: Text(
              time,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ],
    );
    return extra == null ? row : IntrinsicHeight(child: row);
  }

  /// The rider's note for the driver, under the pickup: "+ Agregar nota
  /// para el conductor", or the note and a pencil. Same sheet and same
  /// save as every reservation's ([_editNote]).
  Widget _vipNoteLine(S s, Reservation r) {
    final note = _noteOverride ?? riderOwnNote(r.trip['notes']);
    final has = note.isNotEmpty;
    return InkWell(
      key: const ValueKey('reservation-note'),
      borderRadius: BorderRadius.circular(8),
      onTap: _savingNote ? null : () => _editNote(r, note),
      child: Padding(
        padding: const EdgeInsets.only(top: 5, bottom: 5, right: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_savingNote)
              const SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(strokeWidth: 1.6, color: _gold),
              )
            else
              Icon(
                has ? Icons.sticky_note_2_outlined : Icons.add_rounded,
                color: _gold,
                size: 15,
              ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                has ? note : s.addNoteForDriver,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: has ? Colors.white : _gold,
                  fontSize: 12.5,
                  fontWeight: has ? FontWeight.w600 : FontWeight.w700,
                ),
              ),
            ),
            if (has) ...[
              const SizedBox(width: 5),
              Icon(Icons.edit_outlined,
                  color: Colors.white.withValues(alpha: 0.55), size: 13),
            ],
          ],
        ),
      ),
    );
  }

  Widget _vipChip(IconData icon, String text, {Key? key}) {
    return Container(
      key: key,
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: _gold),
          const SizedBox(width: 5),
          Text(
            text,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  /// "Faltan · 14 h 20 min" — it fades in as the page opens.
  Widget _countdown(S s, Duration left) {
    return TweenAnimationBuilder<double>(
      key: const ValueKey('reservation-countdown'),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 400),
      builder: (_, o, child) => Opacity(opacity: o, child: child),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            s.resvTimeLeft,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.55),
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 3),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: _gold.withValues(alpha: 0.45)),
            ),
            child: Text(
              s.resvCountdown(left),
              style: const TextStyle(
                color: _gold,
                fontSize: 15,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// What is left of the free window, 0..1 — from when it was booked to
  /// an hour before the pickup.
  double _freeLeft(Reservation r, DateTime now) {
    final freeUntil = r.at.subtract(const Duration(minutes: 60));
    final left = freeUntil.difference(now);
    if (left <= Duration.zero) return 0;
    final booked = Reservation.parseAt(r.trip['created_at']);
    var span = booked == null ? Duration.zero : freeUntil.difference(booked);
    // No booking time (or a clock off): a day, or what is left if more.
    if (span < left) {
      span = left < const Duration(hours: 24) ? const Duration(hours: 24) : left;
    }
    return (left.inSeconds / span.inSeconds).clamp(0.0, 1.0);
  }

  /// The rider's note for the driver: "+ Agregar nota…", or the note.
  Widget _noteRow(S s, Reservation r) {
    final note = _noteOverride ?? riderOwnNote(r.trip['notes']);
    final has = note.isNotEmpty;
    return InkWell(
      key: const ValueKey('reservation-note'),
      borderRadius: BorderRadius.circular(12),
      onTap: _savingNote ? null : () => _editNote(r, note),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
        child: Row(
          children: [
            if (_savingNote)
              const SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: _gold),
              )
            else
              Icon(
                has ? Icons.sticky_note_2_outlined : Icons.add_rounded,
                color: _gold,
                size: 19,
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                has ? note : s.addNoteForDriver,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: has ? Colors.white : _gold,
                  fontSize: 14,
                  fontWeight: has ? FontWeight.w600 : FontWeight.w700,
                ),
              ),
            ),
            if (has)
              Icon(Icons.edit_outlined,
                  color: Colors.white.withValues(alpha: 0.55), size: 17),
          ],
        ),
      ),
    );
  }

  /// The note sheet of "Ajusta tu punto"; saved for the driver until the
  /// pickup (PUT /trips/{id}/rider-note).
  Future<void> _editNote(Reservation r, String current) async {
    final id = r.id;
    if (id == null || _savingNote) return;
    final next = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PickupNoteSheet(initial: current),
    );
    if (next == null || !mounted) return;
    final note = next.trim();
    if (note == current) return;
    final s = S.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    setState(() => _savingNote = true);
    try {
      await ApiService.setRiderNote(id, note)
          .timeout(const Duration(seconds: 12));
      if (!mounted) return;
      setState(() {
        _noteOverride = note;
        _savingNote = false;
      });
      messenger?.showSnackBar(SnackBar(content: Text(s.resvNoteSaved)));
    } catch (_) {
      if (!mounted) return;
      setState(() => _savingNote = false);
      messenger?.showSnackBar(SnackBar(content: Text(s.somethingWentWrong)));
    }
  }

  /// Web counterpart of [_onMapCreated]: same navy/gold, same camera;
  /// the pins are the same Flutter widgets over it.
  Future<void> _onWebMapCreated(WebMapController c) async {
    _webMap = c;
    c.applyNavyGoldTheme();
    _mapCreated = true;
    await _fitRoute();
    if (!mounted || _webMap != c) return;
    // A map that came back (the surface was lent) draws what was drawn.
    if (_lineCtrl.value > 0) unawaited(_drawLine(_lineCtrl.value));
  }

  Future<void> _onMapCreated(mapbox.MapboxMap ctrl) async {
    _mapCtrl = ctrl;
    // Cache controller for reuse across rider screens
    MapControllerCache.instance.cache(ctrl);
    await MapTheme.applyNavyGold(ctrl);
    if (!mounted || _mapCtrl != ctrl) return;
    ctrl.scaleBar.updateSettings(mapbox.ScaleBarSettings(enabled: false));
    ctrl.compass.updateSettings(mapbox.CompassSettings(enabled: false));
    unawaited(MapBrand.show(ctrl));
    _mapCreated = true;
    await _fitRoute();
    if (!mounted || _mapCtrl != ctrl) return;
    if (_lineCtrl.value > 0) unawaited(_drawLine(_lineCtrl.value));
  }
}

/// No driver yet: a dot that breathes and a light that runs across
/// "Buscando conductor".
class _ResvSearchingRow extends StatelessWidget {
  const _ResvSearchingRow({
    super.key,
    required this.title,
    required this.subtitle,
    required this.breath,
    required this.shimmer,
  });

  final String title;
  final String subtitle;
  final AnimationController breath;
  final AnimationController shimmer;

  static const _gold = Color(0xFFE8C547);

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 20,
          child: Center(
            child: AnimatedBuilder(
              animation: breath,
              builder: (_, child) {
                final v = breath.isAnimating ? breath.value : 1.0;
                return Opacity(
                  opacity: 0.35 + 0.65 * v,
                  child: Transform.scale(scale: 0.8 + 0.3 * v, child: child),
                );
              },
              child: Container(
                width: 12,
                height: 12,
                decoration:
                    const BoxDecoration(color: _gold, shape: BoxShape.circle),
              ),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Shimmer(
                shimmer: shimmer,
                child: Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.55),
                  fontSize: 12.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// A light that runs from right to left across [child] ("Buscando
/// conductor"); still when [shimmer] is not running.
class _Shimmer extends StatelessWidget {
  const _Shimmer({required this.shimmer, required this.child});

  final AnimationController shimmer;
  final Widget child;

  static const _gold = Color(0xFFE8C547);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: shimmer,
      builder: (_, child) {
        if (!shimmer.isAnimating) return child!;
        // A light from right to left across the words.
        final x = 1.0 - 2.5 * shimmer.value;
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (rect) => LinearGradient(
            colors: const [
              Colors.white,
              Colors.white,
              _gold,
              Colors.white,
              Colors.white,
            ],
            stops: const [0, 0.4, 0.5, 0.6, 1],
            transform: _SlideGradient(x),
          ).createShader(rect),
          child: child,
        );
      },
      child: child,
    );
  }
}

class _SlideGradient extends GradientTransform {
  const _SlideGradient(this.fraction);

  final double fraction;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * fraction, 0, 0);
}

/// The driver who took it: photo with a ✓ that pops in, "Jhon M." ★ and
/// the car, and the plate drawn as a plate on the right (no "Sale a
/// buscarte…": owner 2026-12-11, "quítalo").
class _ResvDriverRow extends StatelessWidget {
  const _ResvDriverRow({
    super.key,
    required this.reservation,
    required this.carLine,
    required this.plate,
    required this.plateState,
    required this.plateLabel,
    this.favoriteLine,
  });

  final Reservation reservation;
  final String carLine;
  final String plate;

  /// The plate's state ("FL", "AL"…): its own plate design.
  final String plateState;
  final String plateLabel;

  /// "Tu favorito confirmó" when the driver is the favorite the rider
  /// asked for (owner 2026-12-26): a green ✓ before the car, and the
  /// photo's badge is the heart.
  final String? favoriteLine;

  static const _gold = Color(0xFFE8C547);

  @override
  Widget build(BuildContext context) {
    final r = reservation;
    final rating = r.driverRating;
    final muted = TextStyle(
      color: Colors.white.withValues(alpha: 0.58),
      fontSize: 12.5,
      height: 1.2,
    );
    return Row(
      children: [
        SizedBox(
          width: 48,
          height: 48,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 46,
                height: 46,
                padding: const EdgeInsets.all(2),
                decoration:
                    const BoxDecoration(color: _gold, shape: BoxShape.circle),
                child: UserProfilePhoto(
                  photoUrl: r.driverPhotoUrl.isEmpty ? null : r.driverPhotoUrl,
                  radius: 21,
                  fallbackName: r.driverName,
                  noBorder: true,
                ),
              ),
              Positioned(
                right: -2,
                bottom: -2,
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: const Duration(milliseconds: 550),
                  curve: const Interval(0.36, 1, curve: Curves.easeOutBack),
                  builder: (_, v, child) =>
                      Transform.scale(scale: v, child: child),
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: _gold,
                      shape: BoxShape.circle,
                      border: Border.all(color: neuBase, width: 2),
                    ),
                    child: Icon(
                        favoriteLine != null
                            ? Icons.favorite_rounded
                            : Icons.check_rounded,
                        size: favoriteLine != null ? 11 : 12,
                        color: const Color(0xFF14141A)),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      r.driverName.isEmpty ? '—' : r.driverName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        height: 1.2,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (rating != null) ...[
                    const SizedBox(width: 6),
                    const Icon(Icons.star_rounded, size: 14, color: _gold),
                    const SizedBox(width: 2),
                    Text(
                      rating.toStringAsFixed(1),
                      style: const TextStyle(
                        color: _gold,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ],
              ),
              if (favoriteLine != null) ...[
                const SizedBox(height: 2),
                Row(
                  key: const ValueKey('resv-favorite-confirmed'),
                  children: [
                    const Icon(Icons.check_rounded,
                        size: 14, color: Color(0xFF3DDC84)),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        favoriteLine!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: muted.copyWith(
                          color: Colors.white.withValues(alpha: 0.82),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              if (carLine.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  carLine,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: muted,
                ),
              ],
            ],
          ),
        ),
        // The plate on its own, big: what the rider looks for on the street
        // (owner 2026-12-11, option B; Florida's and Alabama's own looks).
        if (plate.isNotEmpty) ...[
          const SizedBox(width: 10),
          LicensePlate(
            key: const ValueKey('resv-plate'),
            plate: plate,
            state: plateState,
            label: plateLabel,
          ),
        ],
      ],
    );
  }
}

// ── The VIP card (owner 2026-12-13, drawings v5/v6) ─────────────────────

const _kVipGold = Color(0xFFE8C547);
const _kVipGoldLight = Color(0xFFFBE47A);
const _kVipGrey = Color(0xFF9A9AA8);

/// The SUV seen from the side (owner: never the top view on this page).
const String kVipReservationSideCar = 'assets/images/cruisert1.png';

/// A soft round light.
Widget _vipGlow(double w, double h, Color color, double a) => SizedBox(
      width: w,
      height: h,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            colors: [color.withValues(alpha: a), color.withValues(alpha: 0)],
          ),
        ),
      ),
    );

/// The gold card: on top, who is coming over the side SUV in its light; a
/// hairline; under it, the car.
class _VipCardFrame extends StatelessWidget {
  const _VipCardFrame({
    required this.carRight,
    required this.carTop,
    required this.carWidth,
    required this.light,
    required this.top,
    required this.bottom,
    required this.bottomPadding,
  });

  final double carRight;
  final double carTop;
  final double carWidth;

  /// The warm light on the SUV: (right, top, width, height).
  final (double, double, double, double) light;
  final Widget top;
  final Widget bottom;
  final EdgeInsets bottomPadding;

  /// The card's width in the drawing (a 390-pt phone).
  static const double _drawnWidth = 358;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      // On a narrower phone the SUV slides right with the edge, so the
      // words on the left keep the room they have in the drawing.
      final shift = box.maxWidth.isFinite
          ? math.max(0.0, _drawnWidth - box.maxWidth)
          : 0.0;
      return _card(shift);
    });
  }

  Widget _card(double shift) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF221E12), Color(0xFF15151B)],
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
            color: _kVipGold.withValues(alpha: 0.55), width: 1.2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 112),
            child: Stack(
              children: [
                Positioned(
                  right: -70 - shift,
                  top: 10,
                  child: _vipGlow(300, 150, _kVipGold, 0.26),
                ),
                Positioned(
                  right: carRight - shift,
                  top: carTop,
                  child: Image.asset(
                    kVipReservationSideCar,
                    key: const ValueKey('vip-side-car'),
                    width: carWidth,
                    filterQuality: FilterQuality.high,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
                Positioned(
                  right: light.$1 - shift,
                  top: light.$2,
                  child: _vipGlow(light.$3, light.$4, _kVipGoldLight, 1),
                ),
                top,
              ],
            ),
          ),
          Container(height: 1, color: Colors.white.withValues(alpha: 0.06)),
          Padding(padding: bottomPadding, child: bottom),
        ],
      ),
    );
  }
}

/// No chauffeur yet: "Buscando conductor" with a dot that breathes and a
/// light across the words; the cars VIP sends, and no plate.
class _VipSearchingCard extends StatelessWidget {
  const _VipSearchingCard({
    super.key,
    required this.label,
    required this.title,
    required this.subtitle,
    required this.fleet,
    required this.fleetSub,
    required this.breath,
    required this.shimmer,
  });

  final String label;
  final String title;
  final String subtitle;
  final String fleet;
  final String fleetSub;
  final AnimationController breath;
  final AnimationController shimmer;

  @override
  Widget build(BuildContext context) {
    return _VipCardFrame(
      carRight: -86,
      carTop: 30,
      carWidth: 200,
      light: (-76, 47, 46, 28),
      bottomPadding: const EdgeInsets.fromLTRB(16, 12, 14, 12),
      top: Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 0, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: const TextStyle(
                color: _kVipGold,
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.4,
              ),
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedBuilder(
                  animation: breath,
                  builder: (_, __) {
                    final v = breath.isAnimating ? breath.value : 1.0;
                    return Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _kVipGold.withValues(alpha: 0.55 + 0.45 * v),
                        boxShadow: [
                          BoxShadow(
                            color: _kVipGold.withValues(alpha: 0.6 * v),
                            blurRadius: 10,
                            spreadRadius: 3 * v,
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(width: 9),
                _Shimmer(
                  shimmer: shimmer,
                  child: Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: 176,
              child: Text(
                subtitle,
                style: const TextStyle(
                  color: _kVipGrey,
                  fontSize: 12,
                  height: 1.3,
                ),
              ),
            ),
          ],
        ),
      ),
      bottom: Row(
        children: [
          const Icon(Icons.directions_car_filled_rounded,
              color: _kVipGold, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  fleet,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  fleetSub,
                  style: const TextStyle(color: _kVipGrey, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A chauffeur took it: his photo in a gold ring, "Carlos M." ★, and his
/// car — make and model, "Negra · 2024" (the real color and year) and the
/// plate drawn as his state's plate.
class _VipChauffeurCard extends StatelessWidget {
  const _VipChauffeurCard({
    super.key,
    required this.reservation,
    required this.label,
    required this.carName,
    required this.carDetails,
    required this.plate,
    required this.plateState,
    required this.plateLabel,
  });

  final Reservation reservation;
  final String label;
  final String carName;
  final String carDetails;
  final String plate;
  final String plateState;
  final String plateLabel;

  @override
  Widget build(BuildContext context) {
    final r = reservation;
    final rating = r.driverRating;
    return _VipCardFrame(
      carRight: -44,
      carTop: 22,
      carWidth: 220,
      light: (-36, 41, 50, 30),
      bottomPadding: const EdgeInsets.fromLTRB(16, 10, 14, 12),
      top: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 0, 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 46,
              height: 46,
              padding: const EdgeInsets.all(1.6),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF2A2620),
                border: Border.all(color: _kVipGold, width: 1.6),
              ),
              child: UserProfilePhoto(
                photoUrl: r.driverPhotoUrl.isEmpty ? null : r.driverPhotoUrl,
                radius: 19.8,
                fallbackName: r.driverName,
                noBorder: true,
              ),
            ),
            const SizedBox(width: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 150),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    style: const TextStyle(
                      color: _kVipGold,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.4,
                    ),
                  ),
                  Text(
                    r.driverName.isEmpty ? '—' : r.driverName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (rating != null)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.star_rounded,
                            color: _kVipGold, size: 15),
                        const SizedBox(width: 2),
                        Text(
                          rating.toStringAsFixed(1),
                          style: const TextStyle(
                              color: _kVipGrey, fontSize: 12),
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottom: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  carName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (carDetails.isNotEmpty)
                  Text(
                    carDetails,
                    key: const ValueKey('vip-car-details'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: _kVipGrey, fontSize: 12),
                  ),
              ],
            ),
          ),
          if (plate.isNotEmpty) ...[
            const SizedBox(width: 10),
            LicensePlate(
              key: const ValueKey('resv-plate'),
              plate: plate,
              state: plateState,
              label: plateLabel,
              width: 92,
            ),
          ],
        ],
      ),
    );
  }
}
