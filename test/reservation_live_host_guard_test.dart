import 'dart:io';

import 'package:cruise_app/map/line_metres_slice.dart';
import 'package:cruise_app/map/nav_hazards.dart';
import 'package:cruise_app/map/nav_traffic.dart';
import 'package:cruise_app/models/lat_lng.dart';
import 'package:flutter_test/flutter_test.dart';

/// Owner 2026-12-26 (drawing res.html): how the driver's map hosts the
/// reservation's screens — which cannot be pumped here (the map screen needs
/// Mapbox), so this pins the wiring, and tests the one piece of geometry.
///
///   * screens 2 and 3 take the map sheet's place when the reservation's
///     time is near, like the heat zone's card and the "Scheduled Ride"
///     card: the sheet, the GO button and the side buttons step away;
///   * "Conectarme ahora" is the GO button's own action — no second path;
///   * "Salir ya" is the existing start-by-hand call and the same trip
///     screen; "soltar reserva" the existing driver cancel, asked first;
///   * "Ver ruta" draws on THIS map (never a second MapWidget), with the
///     navigation's traffic colours;
///   * screens 4/5 are the look of the CONFIRM offer only — same accept,
///     same reject, same countdown.
void main() {
  String read(String p) =>
      File(p).readAsStringSync().replaceAll('\r\n', '\n');
  String flat(String s) => s.replaceAll(RegExp(r'\s+'), ' ');

  /// [src] from [from] up to the first [to] AFTER it.
  String between(String src, String from, String to) {
    final i = src.indexOf(from);
    expect(i, isNonNegative, reason: 'missing: $from');
    final j = src.indexOf(to, i + from.length);
    expect(j, isNonNegative, reason: 'missing after it: $to');
    return src.substring(i, j);
  }

  final live = read('lib/screens/driver/driver_online_reservation_live.dart');
  final screen = read('lib/screens/driver/driver_online_screen.dart');
  final widgets = read('lib/screens/driver/driver_online_widgets.dart');
  final callouts = read('lib/screens/driver/driver_online_callouts.dart');
  final ctrl = read('lib/screens/driver/driver_online_controller.dart');
  final cards = read('lib/screens/driver/reservation_live_cards.dart');

  test('the live sheet takes the sheet\'s place: everything under it steps '
      'away', () {
    expect(screen, contains("part 'driver_online_reservation_live.dart';"));
    expect(screen, contains('_reservationLiveLayer(),'));
    expect(
        flat(screen),
        contains('_pendingOffers.isNotEmpty || _resvCardShown || '
            '_resvLiveShown || _heatCardShown || _acceptedOverlay != null;'),
        reason: '_sheetStepsAway');
    expect(flat(screen),
        contains('!_resvCardShown && !_resvLiveShown && !_heatCardShown;'),
        reason: '_goButtonShown');
    expect(
        flat(screen),
        contains('hidden: _driverOnline || _resvCardShown || _resvLiveShown || '
            '_heatCardShown),'),
        reason: 'the GO button');
    expect(flat(widgets),
        contains('_panelFrac > 0.04 || _resvCardShown || _resvLiveShown ||'),
        reason: 'the side buttons');
  });

  test('which face comes from the server\'s times and the clock, not a push',
      () {
    expect(flat(live),
        contains('return ReservationPlan.of(r[\'id\'], at) '
            '.kind(now: reservationNow(), online: _driverOnline);'));
    // Only over a plain searching screen, and never over a ride of his own.
    expect(
        flat(live),
        contains('_phase == _Phase.searching && _pendingOffers.isEmpty && '
            '_previewingOffer == null && _acceptedOverlay == null && '
            '_activeTripData == null;'));
    // The clock runs while he holds a reservation, and a new answer from
    // the server looks again.
    expect(ctrl, contains('_resvLiveWatch();'));
    expect(live, contains('const Duration(seconds: 15), (_) => _resvLiveSync());'));
    expect(flat(screen),
        contains('void _onReservationGuide() { _resvLiveSync(); _setState(() {}); }'));
    expect(screen, contains('_resvLive.dispose();'));
  });

  test('it comes and goes with a slide and a fade, and the glass is never '
      'under a fade at rest (rule 43)', () {
    expect(live, contains('offset: shown ? Offset.zero : const Offset(0, 1),'));
    expect(live, contains('opacity: shown ? 1.0 : 0.0,'));
    // One glass for both faces; only the words cross over.
    final sheet = between(cards, 'class ReservationLiveSheet', '// ── 4 / 5. The offer to leave');
    expect(sheet, contains('return ReservationSheetShell('));
    expect(sheet, contains('child: AnimatedSize('));
    expect(sheet, contains('child: AnimatedSwitcher('));
    final shell = between(cards, 'class ReservationSheetShell', 'class _SheetReservationCard');
    expect(shell, contains('GlassSurface('));
    expect(shell, contains('roundFrostOnIOS: true,'));
    expect(shell, isNot(contains('Opacity(')));
    // The offer's sheet is solid, like every offer card.
    final confirm = cards.substring(cards.indexOf('class ReservationConfirmSheet'));
    expect(confirm, contains('glass: false,'));
    expect(cards, isNot(contains('BackdropFilter(')));
  });

  test('"Conectarme ahora" is the GO button\'s own action', () {
    expect(live, contains('onConnect: _goTapAction() ?? _resvLiveClose,'));
    expect(live, contains('connecting: _enteringOnline,'));
    expect(live, isNot(contains('_goOnlineBackend(')),
        reason: 'no second way to go online: every gate is the button\'s');
  });

  test('"soltar reserva" asks first, then the existing driver cancel', () {
    final release = between(live, 'Future<void> _resvLiveRelease()', '// ── "Salir ya" ──');
    expect(release, contains('showDialog<bool>('));
    expect(release, contains('s.resReleaseAskTitle'));
    expect(release, contains('await ApiService.cancelScheduledTrip(id);'));
    expect(
        release.indexOf('showDialog<bool>('),
        lessThan(release.indexOf('ApiService.cancelScheduledTrip(id)')));
    // The card leaves with the reservation, and a refusal says why.
    expect(release, contains('unawaited(_fetchScheduledCount());'));
    expect(release, contains('s.resNoLongerYours'));
    expect(release, contains('s.resReleaseFailed'));
  });

  test('"Salir ya" is the existing start, and one trip screen', () {
    final leave = between(live, 'Future<void> _resvLiveLeaveNow()', '// ── "Ver ruta" ──');
    expect(leave, contains('await ApiService.startScheduledTrip(id);'));
    expect(leave,
        contains('if (DriverTripLaunch.claim(id)) _navigateToScheduledTripScreen(r);'),
        reason: 'the same screen any reservation start opens; one opener '
            '(rule 12)');
    expect(leave, contains('_handledAssignedTripIds.add(id);'));
    expect(leave, contains('s.resStartFailed'));
  });

  test('"Ver ruta" draws on this map, with the traffic colours', () {
    expect(live, isNot(contains('MapWidget(')),
        reason: 'never a second Mapbox surface');
    final route = between(live, 'Future<void> _resvLiveOpenRoute()', '// ── The layer ──');
    // Mapbox driving-traffic: the line and its congestion in one answer.
    expect(route, contains('DirectionsService(ApiKeys.webServices).getRoute('));
    expect(route, contains('congestion = res.traffic.congestion;'));
    expect(route, contains('await _resvLive.routeLine.set(live, pts);'));
    expect(route, contains('final runs = congestion.placeOn(pts);'));
    expect(route, contains('aboveLayerId: _resvLive.routeLine.layerId,'));
    expect(route, contains('slice: (a, b) => sliceLineByMetres(pts, cum, a, b),'));
    // Without a traffic answer: the plain gold→white line, never nothing.
    expect(route, contains('_fetchRouteWithMetrics(pos, dropoff, waypoints: via)'));
    // Framed above the sheet with our own Mercator and zero map padding.
    expect(route, contains('FlatMapProjection.fitFlat('));
    expect(route, contains('padding: _kZeroCamPadding,'));
    // A reborn surface forgets the line; an offer or a closed sheet drops it.
    expect(ctrl, contains('_resvLive.forgetSurface();'));
    expect(widgets, contains('_resvLive.forgetSurface();'));
    expect(widgets, contains('_resvLiveSync();'));
    // The traffic layer's own ids: never the navigation's.
    expect(live, contains("sourceId: 'resv-traffic-src',"));
    expect(live, contains("layerId: 'resv-traffic-line',"));
  });

  test('put away, the gold card and the callout bring it back', () {
    expect(live, contains('void _resvLiveClose()'));
    expect(read('lib/screens/driver/driver_online_offline.dart'),
        contains('if (!_resvLiveReopen()) _openReservationDetail(r);'));
    expect(callouts, contains('if (_resvLiveReopen()) return;'));
  });

  test('the confirm offer alone wears the new look; accept, reject and the '
      'countdown are the offer\'s own', () {
    expect(widgets, contains('final confirm = _soleReservationConfirm;'));
    expect(widgets,
        contains('if (confirm != null) return _reservationConfirmCard(confirm);'));
    expect(live, contains("return o['reservation_confirm'] == true ? o : null;"));
    expect(live, contains('if (offers.length != 1 || _takenCardId != null) return null;'));
    final card = live.substring(live.indexOf('Widget _reservationConfirmCard('));
    expect(card, contains('onAccept: () => _acceptOffer(offer),'));
    expect(card, contains('onRelease: () => _rejectOffer(offer, byDriver: true),'));
    expect(flat(card),
        contains('onExpired: () { if (!mounted || _takenCardId != null) return; '
            '_rejectOffer(offer); },'));
    // The same ring as every offer, with its seconds written in it.
    expect(cards, contains('OfferCountdownRing('));
    final ring = read('lib/widgets/offer_countdown_ring.dart');
    expect(ring, contains('const int kOfferCountdownSeconds = 20;'));
    expect(ring, contains("'\${(widget.seconds * (1 - _ctrl.value)).ceil()}'"));
    // A normal offer is untouched: its card and its Accept pill.
    expect(widgets, contains('label: s.badgeConfirmReservation,'));
    expect(widgets, contains('child: _buildAcceptButton(offer, oid),'));
  });

  test('no "Avisarme antes": Android cannot fire a local reminder without a '
      'native change', () {
    // The day the manifest carries the receiver, the button can come back.
    final manifest = read('android/app/src/main/AndroidManifest.xml');
    expect(manifest, isNot(contains('ScheduledNotificationReceiver')));
    expect(cards, isNot(contains('scheduleAt(')));
    expect(read('lib/l10n/reservation_strings.dart'),
        isNot(contains('Avisarme antes')));
  });

  group('the traffic is cut from the line that is drawn', () {
    // A straight line east along the equator: ~111.32 m per 0.001°.
    final pts = [
      for (var i = 0; i <= 4; i++) LatLng(0, i * 0.001),
    ];
    final cum = NavHazards.cumulative(pts);

    test('a run inside the line keeps its vertices and gets exact ends', () {
      final a = cum[1] - 30, b = cum[3] + 40;
      final part = sliceLineByMetres(pts, cum, a, b);
      // start, vertex 1, 2, 3, end
      expect(part.length, 5);
      expect(part[1], pts[1]);
      expect(part[3], pts[3]);
      final first = RouteCongestion.pointAt(pts, cum, a);
      final last = RouteCongestion.pointAt(pts, cum, b);
      expect(part.first.longitude, closeTo(first.longitude, 1e-9));
      expect(part.last.longitude, closeTo(last.longitude, 1e-9));
      expect(part.first.longitude, lessThan(pts[1].longitude));
      expect(part.last.longitude, greaterThan(pts[3].longitude));
    });

    test('to the end, past the end, and a line that does not match', () {
      expect(sliceLineByMetres(pts, cum, cum[3], null).last, pts.last);
      expect(sliceLineByMetres(pts, cum, -50, cum.last + 500).first, pts.first);
      expect(sliceLineByMetres(pts, cum, -50, cum.last + 500).last, pts.last);
      expect(sliceLineByMetres(pts, const [0, 1], 0, 10), isEmpty);
      expect(sliceLineByMetres(const [], const [], 0, 10), isEmpty);
    });

    test('it is what NavTrafficLine colours: orange/red parts on the line',
        () {
      final runs = [
        CongestionRun(cum[1], cum[2], CongestionLevel.moderate),
        CongestionRun(cum[3], cum[4], CongestionLevel.heavy),
      ];
      final parts = RouteCongestion.visibleParts(
          runs, 0, null, (a, b) => sliceLineByMetres(pts, cum, a, b));
      expect(parts.map((p) => p.level).toList(),
          [CongestionLevel.moderate, CongestionLevel.heavy]);
      expect(parts[0].pts.first, pts[1]);
      expect(parts[0].pts.last, pts[2]);
      expect(parts[1].pts.last, pts[4]);
      expect(RouteCongestion.moderateColor, '#FF9F0A', reason: 'orange');
      expect(RouteCongestion.heavyColor, '#FF453A', reason: 'red');
    });
  });
}
