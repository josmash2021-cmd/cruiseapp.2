part of 'driver_online_screen.dart';

// ══════════════════════════════════════════════════════════════
//  THE RESERVATION'S LIVE SHEET (owner 2026-12-26, drawing res.html)
//
//  When the driver holds a reservation and its time is near, the map's
//  sheet becomes the reservation's:
//
//  • offline, 15 minutes or less before the time he must be online by (the
//    server's time — earlier when he is far): "Conéctate para conservar tu
//    reserva", with the GO button's own action and the line that lets the
//    reservation go;
//  • online, in the last hour (or the last 105 min once the server measures
//    his drive): "Te avisamos para salir a las…", with "Salir ya" (the
//    start-by-hand call) and "Ver ruta" (car → pickup → drop-off on THIS
//    map, traffic in orange/red — never a second MapWidget).
//
//  Like the heat zone's card and the "Scheduled Ride" card, it takes the
//  sheet's place: the sheet steps away under it and comes back when it is
//  put away (swipe down or the grabber), when the offer to leave arrives,
//  or when the reservation is gone. Its times come from ReservationGuide
//  and redraw themselves (ReservationTicker); this file only decides WHICH
//  face is up.
//
//  The offer to leave itself (the confirm offer) is drawn by
//  _reservationConfirmCard below, in the offers' place.
// ══════════════════════════════════════════════════════════════

/// Everything the live sheet keeps between frames — one field on the State.
class _ResvLiveState {
  /// Looks at the clock: the face changes with the time, not with a push.
  Timer? tick;

  /// The trip id and the face ("7|connect") as last drawn, and the one
  /// the driver put away.
  String? lastKey;
  String? closedKey;

  /// What the sheet last showed — it keeps its face while it slides out,
  /// and is dropped once it is out ([gone]) so nothing ticks off screen.
  Map<String, dynamic>? shownReservation;
  ReservationLiveKind shownKind = ReservationLiveKind.none;
  Timer? gone;

  bool releasing = false;
  bool starting = false;

  // ── "Ver ruta" ──
  final GradientRouteLine routeLine = GradientRouteLine(
    sourceId: 'resv-route-src',
    layerId: 'resv-route-line',
    width: 6.5,
  );
  final NavTrafficLine traffic = NavTrafficLine(
    sourceId: 'resv-traffic-src',
    layerId: 'resv-traffic-line',
    width: 6.5,
  );
  bool routeOpen = false;
  bool routeLoading = false;
  int routeSeq = 0;

  /// Measures the sheet, so the route is framed above it.
  final GlobalKey sheetKey = GlobalKey(debugLabel: 'resv-live-sheet');

  /// The map surface was reborn: its layers are gone with it.
  void forgetSurface() {
    routeLine.forget();
    traffic.forget();
    routeOpen = false;
    routeLoading = false;
    routeSeq++;
  }

  void dispose() {
    tick?.cancel();
    tick = null;
    gone?.cancel();
    gone = null;
  }
}

/// Room left above the sheet's top edge when the route is framed.
const double _kResvRouteGap = 28;

extension _DriverOnlineReservationLive on _DriverOnlineScreenState {
  /// Over a plain searching screen only: no offer, no preview, no
  /// celebration, no ride of his own in progress.
  bool get _resvLiveWanted =>
      _phase == _Phase.searching &&
      _pendingOffers.isEmpty &&
      _previewingOffer == null &&
      _acceptedOverlay == null &&
      _activeTripData == null;

  /// Which face the reservation asks for now.
  ReservationLiveKind get _resvLiveKind {
    final r = _nextReservation;
    if (r == null) return ReservationLiveKind.none;
    final at = parseServerTime(r['scheduled_at']);
    if (at == null) return ReservationLiveKind.none;
    return ReservationPlan.of(r['id'], at)
        .kind(now: reservationNow(), online: _driverOnline);
  }

  String? get _resvLiveKey {
    final kind = _resvLiveKind;
    if (kind == ReservationLiveKind.none) return null;
    return '${_nextReservation?['id']}|${kind.name}';
  }

  /// The live sheet is up, in the sheet's place.
  bool get _resvLiveShown {
    final key = _resvLiveKey;
    return key != null &&
        key != _resvLive.closedKey &&
        _resvLiveWanted &&
        !_resvCardShown &&
        !_heatCardShown;
  }

  /// Follows [_nextReservation]: the clock runs only while he holds one.
  void _resvLiveWatch() {
    if (_nextReservation == null) {
      _resvLive.tick?.cancel();
      _resvLive.tick = null;
      _resvLive.lastKey = null;
      _resvLive.closedKey = null;
      if (_resvLive.routeOpen) _resvLiveCloseRoute(recenter: true);
      return;
    }
    _resvLive.tick ??= Timer.periodic(
        const Duration(seconds: 15), (_) => _resvLiveSync());
  }

  /// The face changed with the clock (his time came near, the hour began):
  /// redraw. Also drops a route whose sheet is no longer up.
  void _resvLiveSync() {
    if (!mounted) return;
    final key = _resvLiveKey;
    if (key != _resvLive.lastKey) {
      _resvLive.lastKey = key;
      // A face he put away belongs to that moment: the next one shows.
      if (key != _resvLive.closedKey) _resvLive.closedKey = null;
      _setState(() {});
    }
    if (_resvLive.routeOpen &&
        (!_resvLiveShown || _resvLiveKind != ReservationLiveKind.waiting)) {
      _resvLiveCloseRoute(recenter: _resvLiveWanted);
    }
  }

  /// Swipe down / the grabber: the map's own sheet comes back. The gold
  /// card and the reservation's callout bring this one up again.
  void _resvLiveClose() {
    if (!mounted) return;
    HapticService.selectionClick();
    if (_resvLive.routeOpen) _resvLiveCloseRoute(recenter: true);
    _setState(() => _resvLive.closedKey = _resvLiveKey);
  }

  /// True when it brought the live sheet back up (there was one to show).
  bool _resvLiveReopen() {
    if (!mounted || _resvLiveKey == null || !_resvLiveWanted) return false;
    if (_resvLiveShown) return true;
    HapticService.selectionClick();
    if (_heat.open != null) _closeHeatZone(recenter: false);
    _setState(() {
      _resvCardOpen = false;
      _resvLive.closedKey = null;
    });
    return true;
  }

  // ── "No podré hacerla · soltar reserva" ──

  Future<void> _resvLiveRelease() async {
    final r = _nextReservation;
    final id = int.tryParse('${r?['id'] ?? ''}');
    if (id == null || _resvLive.releasing) return;
    final s = S.of(context);
    HapticService.selectionClick();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: kResCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(s.resReleaseAskTitle,
            style: const TextStyle(
                color: Colors.white, fontWeight: FontWeight.w800)),
        content: Text(s.resReleaseAskBody,
            style: TextStyle(color: Colors.white.withValues(alpha: 0.7))),
        actions: [
          TextButton(
            onPressed: () => Navigator.maybeOf(ctx)?.pop(false),
            child: Text(s.resReleaseKeep,
                style: const TextStyle(color: Colors.white70)),
          ),
          TextButton(
            onPressed: () => Navigator.maybeOf(ctx)?.pop(true),
            child: Text(s.resReleaseDo,
                style: const TextStyle(
                    color: Color(0xFFFF6B6B), fontWeight: FontWeight.w700)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    _setState(() => _resvLive.releasing = true);
    try {
      await ApiService.cancelScheduledTrip(id);
      if (!mounted) return;
      HapticService.mediumImpact();
      GlassNotificationBanner.show(
        title: s.resReleasedBanner,
        icon: Icons.event_busy_rounded,
        duration: kDeclinedOfferBannerDuration,
      );
    } catch (e) {
      debugPrint('[ResvLive] release failed: $e');
      if (!mounted) return;
      final code = e is ApiException ? e.statusCode : null;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
        content: Text(code == 409 || code == 403 || code == 404
            ? s.resNoLongerYours
            : code == 400
                ? s.resDetailCancelTooLate
                : s.resReleaseFailed),
      ));
    } finally {
      if (mounted) {
        _setState(() => _resvLive.releasing = false);
        // Gone (or no longer his): the sheet leaves with the reservation.
        unawaited(_fetchScheduledCount());
      }
    }
  }

  // ── "Salir ya" ──

  /// Starts the reservation by hand — the existing start call, then the
  /// trip screen any reservation start opens.
  Future<void> _resvLiveLeaveNow() async {
    final r = _nextReservation;
    final id = int.tryParse('${r?['id'] ?? ''}');
    if (r == null || id == null || _resvLive.starting) return;
    final s = S.of(context);
    HapticService.mediumImpact();
    _setState(() => _resvLive.starting = true);
    try {
      await ApiService.startScheduledTrip(id);
      if (!mounted) return;
      if (_resvLive.routeOpen) _resvLiveCloseRoute(recenter: false);
      final hasEnds = _pickDouble(r, ['pickup_lat']) != null &&
          _pickDouble(r, ['pickup_lng']) != null &&
          _pickDouble(r, ['dropoff_lat']) != null &&
          _pickDouble(r, ['dropoff_lng']) != null;
      if (!hasEnds) {
        // The row lacks its coordinates: let the screen's own check find
        // the started ride on the server and open it.
        unawaited(_checkDirectlyAssignedTrip());
      } else {
        // One opener per ride (rule 12): the poll and a push tap stand down.
        _handledAssignedTripIds.add(id);
        if (DriverTripLaunch.claim(id)) _navigateToScheduledTripScreen(r);
      }
    } catch (e) {
      debugPrint('[ResvLive] start failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(s.resStartFailed)));
    } finally {
      if (mounted) {
        _setState(() => _resvLive.starting = false);
        unawaited(_fetchScheduledCount());
      }
    }
  }

  // ── "Ver ruta" ──

  void _resvLiveToggleRoute() {
    if (_resvLive.routeLoading) return;
    if (_resvLive.routeOpen) {
      HapticService.selectionClick();
      _resvLiveCloseRoute(recenter: true);
      return;
    }
    unawaited(_resvLiveOpenRoute());
  }

  /// Car → pickup → (stop) → drop-off on this map, framed above the sheet;
  /// the traffic of Mapbox's driving-traffic answer in orange and red over
  /// the gold→white line.
  Future<void> _resvLiveOpenRoute() async {
    final r = _nextReservation;
    final map = _map;
    final pos = _pos;
    if (r == null || !mounted) return;
    final s = S.of(context);
    final pLat = _pickDouble(r, ['pickup_lat']);
    final pLng = _pickDouble(r, ['pickup_lng']);
    final dLat = _pickDouble(r, ['dropoff_lat']);
    final dLng = _pickDouble(r, ['dropoff_lng']);
    if (kIsWeb ||
        map == null ||
        !_mapMounted ||
        pos == null ||
        pLat == null ||
        pLng == null ||
        dLat == null ||
        dLng == null ||
        !isValidLatLng(pLat, pLng) ||
        !isValidLatLng(dLat, dLng)) {
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(s.resRouteFailed)));
      return;
    }
    HapticService.lightImpact();
    final pickup = LatLng(pLat, pLng);
    final dropoff = LatLng(dLat, dLng);
    final stop = parseTripStop(r)?.point;
    final via = [pickup, if (stop != null) stop];
    final seq = ++_resvLive.routeSeq;
    _setState(() {
      _resvLive.routeOpen = true;
      _resvLive.routeLoading = true;
      // The camera is ours while the route is up.
      _cameraFollowing = false;
    });
    unawaited(_resvLiveFrame([pos, ...via, dropoff]));

    var pts = const <LatLng>[];
    var congestion = RouteCongestion.empty;
    try {
      // Mapbox driving-traffic (fast = Mapbox alone first): the geometry
      // AND its congestion, the same answer the navigation colours.
      final res = await DirectionsService(ApiKeys.webServices).getRoute(
        origin: pos,
        destination: dropoff,
        waypoints: via,
        fast: true,
      );
      if (res != null && res.points.length >= 2) {
        pts = res.points;
        congestion = res.traffic.congestion;
      }
    } catch (e) {
      debugPrint('[ResvLive] route failed: $e');
    }
    if (!mounted || seq != _resvLive.routeSeq) return;
    if (pts.length < 2) {
      // No traffic answer: the plain line, as every other preview.
      final plain = await _fetchRouteWithMetrics(pos, dropoff, waypoints: via);
      if (!mounted || seq != _resvLive.routeSeq) return;
      pts = plain.pts;
    }
    final live = _map;
    if (pts.length < 2 || live == null || !_mapMounted) {
      _setState(() {
        _resvLive.routeOpen = false;
        _resvLive.routeLoading = false;
      });
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(s.resRouteFailed)));
      if (_resvLiveWanted) _recenterCamera();
      return;
    }
    await _resvLive.routeLine.set(live, pts);
    if (!mounted || seq != _resvLive.routeSeq) return;
    try {
      final runs = congestion.placeOn(pts);
      final cum = NavHazards.cumulative(pts);
      _resvLive.traffic.setRuns(pts, runs);
      await _resvLive.traffic.sync(
        live,
        route: pts,
        from: 0,
        to: null,
        slice: (a, b) => sliceLineByMetres(pts, cum, a, b),
        aboveLayerId: _resvLive.routeLine.layerId,
        force: true,
      );
    } catch (e) {
      debugPrint('[ResvLive] traffic colours failed: $e');
    }
    if (!mounted || seq != _resvLive.routeSeq) return;
    _setState(() => _resvLive.routeLoading = false);
    unawaited(_resvLiveFrame(pts));
  }

  /// Frame [points] above the sheet, flat and north-up (our own Mercator,
  /// zero map padding — the offer preview's way).
  Future<void> _resvLiveFrame(List<LatLng> points) async {
    final mq = MediaQuery.maybeOf(context);
    if (mq == null || points.length < 2) return;
    final box =
        _resvLive.sheetKey.currentContext?.findRenderObject() as RenderBox?;
    final sheetH = box != null && box.hasSize
        ? box.size.height
        : mq.size.height * 0.5;
    final fit = FlatMapProjection.fitFlat(
      points: [
        for (final p in points)
          if (isValidLatLng(p.latitude, p.longitude)) p,
      ],
      viewport: _onlineMapSize ?? mq.size,
      top: mq.padding.top + 76,
      left: 48,
      bottom: sheetH + _kResvRouteGap,
      right: 48,
      maxZoom: 15.5,
    );
    if (fit == null || !mounted || !_resvLive.routeOpen) return;
    _camera(
      mapbox.CameraOptions(
        center: mapbox.Point(
            coordinates:
                mapbox.Position(fit.center.longitude, fit.center.latitude)),
        zoom: fit.zoom,
        bearing: 0,
        pitch: 0,
        padding: _kZeroCamPadding,
      ),
      animateMs: 900,
    );
  }

  /// Line and colours off, camera back to the driver.
  void _resvLiveCloseRoute({required bool recenter}) {
    _resvLive.routeSeq++;
    final map = _map;
    if (map != null && _mapMounted) {
      unawaited(_resvLive.routeLine.hide(map));
      unawaited(_resvLive.traffic.clear(map));
    } else {
      _resvLive.routeLine.forget();
      _resvLive.traffic.forget();
    }
    final was = _resvLive.routeOpen || _resvLive.routeLoading;
    if (!mounted || !was) return;
    _setState(() {
      _resvLive.routeOpen = false;
      _resvLive.routeLoading = false;
    });
    if (recenter) _recenterCamera();
  }

  // ── The layer ──

  /// The live sheet, slid in from the bottom in the sheet's place.
  Widget _reservationLiveLayer() {
    final shown = _resvLiveShown;
    if (shown) {
      _resvLive.gone?.cancel();
      _resvLive.gone = null;
      _resvLive.shownReservation = _nextReservation;
      _resvLive.shownKind = _resvLiveKind;
    } else if (_resvLive.shownReservation != null && _resvLive.gone == null) {
      // Slid out: take it off the tree once the slide is over.
      _resvLive.gone = Timer(const Duration(milliseconds: 400), () {
        _resvLive.gone = null;
        if (!mounted || _resvLiveShown) return;
        _setState(() {
          _resvLive.shownReservation = null;
          _resvLive.shownKind = ReservationLiveKind.none;
        });
      });
    }
    final r = _resvLive.shownReservation;
    final kind = _resvLive.shownKind;
    if (r == null || kind == ReservationLiveKind.none) {
      return const SizedBox.shrink();
    }
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !shown,
        child: AnimatedSlide(
          offset: shown ? Offset.zero : const Offset(0, 1),
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
          child: AnimatedOpacity(
            // 1.0 at rest: the glass is under no fade then (rule 43).
            opacity: shown ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 300),
            child: KeyedSubtree(
              key: _resvLive.sheetKey,
              child: ReservationLiveSheet(
                kind: kind,
                reservation: r,
                bottomInset: MediaQuery.paddingOf(context).bottom,
                // The GO button's own action, with every one of its gates.
                // When GO itself cannot be tapped (the selfie is under
                // review) the sheet steps aside so he sees GO say why —
                // never a dead button.
                onConnect: _goTapAction() ?? _resvLiveClose,
                connecting: _enteringOnline,
                onRelease: () => unawaited(_resvLiveRelease()),
                releasing: _resvLive.releasing,
                onOpenReservation: () => _openReservationDetail(r),
                onLeaveNow: () => unawaited(_resvLiveLeaveNow()),
                starting: _resvLive.starting,
                onSeeRoute: _resvLiveToggleRoute,
                routeShown: _resvLive.routeOpen,
                routeLoading: _resvLive.routeLoading,
                onClose: _resvLiveClose,
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── The offer to leave ──

  /// The one offer on screen when it is the reservation's confirm offer
  /// (and no "another driver took it" is playing on it), else null.
  Map<String, dynamic>? get _soleReservationConfirm {
    final offers = _visibleOffers;
    if (offers.length != 1 || _takenCardId != null) return null;
    final o = offers.first;
    return o['reservation_confirm'] == true ? o : null;
  }

  /// "Es hora de salir" (or "Estás lejos: sal ahora") in the offers' place.
  /// Accept, release and the countdown are the offer's own: _acceptOffer,
  /// _rejectOffer and the 20-second ring, unchanged.
  Widget _reservationConfirmCard(Map<String, dynamic> offer) {
    final oid = (offer['offer_id'] ?? offer['id'] ?? '').toString();
    // The card's own estimate of his drive, until the server's measure for
    // this reservation is in: the route's minutes, else the straight line.
    int? fallback;
    final cached = _routeCache[oid];
    final pLat = _safeDouble(offer['pickup_lat']);
    final pLng = _safeDouble(offer['pickup_lng']);
    if (cached?.driverToPickupKm != null) {
      fallback = offerLegMinutes(
          km: cached!.driverToPickupKm!, roadMinutes: cached.driverToPickupMin);
    } else if (_pos != null && isValidLatLng(pLat, pLng)) {
      final km = _hav(_pos!, LatLng(pLat, pLng));
      if (km.isFinite) fallback = offerLegMinutes(km: km);
    }
    final accepting = _offerAcceptState == _OfferAcceptState.routing &&
        _acceptingCardId == oid;
    return TweenAnimationBuilder<double>(
      // It rises into place once; never a jump.
      key: ValueKey('res-confirm-in-$oid'),
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
      builder: (_, t, child) => Transform.translate(
        offset: Offset(0, (1 - t) * 40),
        child: Opacity(opacity: t, child: child),
      ),
      child: ReservationConfirmSheet(
        offer: offer,
        fallbackDriveMinutes: fallback,
        bottomInset: MediaQuery.paddingOf(context).bottom,
        accepting: accepting,
        onAccept: () => _acceptOffer(offer),
        // Today's reject: it hands the reservation back.
        onRelease: () => _rejectOffer(offer, byDriver: true),
        onExpired: () {
          if (!mounted || _takenCardId != null) return;
          _rejectOffer(offer);
        },
      ),
    );
  }
}
