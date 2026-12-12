// A ride that starts while Inicio is already open opens its map by itself
// (2026-11-17, trip #833: the rider opened the app with the driver already
// on the way and stayed on Inicio — only a cold start opened it).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String p) => File(p).readAsStringSync();

String _body(String src, String signature) {
  final i = src.indexOf(signature);
  expect(i, isNot(-1), reason: 'missing $signature');
  var from = i;
  final paren = src.indexOf('(', i);
  if (paren != -1 && paren < src.indexOf('{', i)) {
    // Skip the parameter list (it may hold `{named}` braces).
    var d = 0;
    for (var j = paren; j < src.length; j++) {
      if (src[j] == '(') d++;
      if (src[j] == ')' && --d == 0) { from = j; break; }
    }
    final rest = src.substring(from + 1).trimLeft();
    if (rest.startsWith('=>')) {
      return src.substring(from, src.indexOf(';', from) + 1);
    }
  }
  final open = src.indexOf('{', from);
  var depth = 0;
  for (var j = open; j < src.length; j++) {
    if (src[j] == '{') depth++;
    if (src[j] == '}' && --depth == 0) return src.substring(open, j + 1);
  }
  fail('unbalanced $signature');
}

void main() {
  final home = _read('lib/screens/home_screen.dart');
  final ctrl = _read('lib/screens/home_screen_controller.dart');
  final mainSrc = _read('lib/main.dart');

  test('coming back from the background opens a ride that started', () {
    final resume = _body(home, 'void didChangeAppLifecycleState(');
    expect(resume, contains('_refreshScheduledCard(openStarted: true)'));
    expect(resume, contains('_verifyActiveRideAgainstBackend('));
  });

  test('a foreground push re-reads it — before the banner-only return', () {
    expect(_body(home, 'void _onScheduledRideRefresh()'),
        contains('_refreshScheduledCard(openStarted: true)'));
    final fg = mainSrc.substring(mainSrc.indexOf('FirebaseMessaging.onMessage.listen('));
    final bump = fg.indexOf('HomeScreen.scheduledRideRefresh.value++');
    final bannerOnly = fg.indexOf('if (!isAllowedInApp)');
    expect(bump, isNot(-1));
    expect(bump, lessThan(bannerOnly),
        reason: 'driver_assigned / driver_en_route are not in-app types');
    final types = _body(mainSrc, 'const _tripRefreshPushTypes =');
    for (final t in ['driver_assigned', 'driver_en_route', 'driver_arrived',
        'trip_completed', 'trip_canceled', 'trip_cancelled']) {
      expect(types, contains("'$t'"));
    }
  });

  test('the minute timer follows the reservation near and during the ride', () {
    expect(RegExp(r'\(_\) => _updateImminentRide\(\)').hasMatch(home), isFalse,
        reason: 'the 60 s timers must run _onImminentTick');
    final tick = _body(home, 'void _onImminentTick()');
    expect(tick, contains('inMinutes > 75'));
    expect(tick, contains('Reservation.isLiveTrip(ride)'));
    expect(tick, contains('_refreshScheduledCard(openStarted: true)'));
  });

  test('once per trip, only on screen; backing out never reopens', () {
    final open = _body(home, 'void _openStartedTrip()');
    expect(open, contains('isCurrent != true'));
    expect(open, contains('AppLifecycleState.resumed'));
    expect(open, contains('_checkBackendActiveTrip()'));
    final check = _body(ctrl, 'Future<void> _checkBackendActiveTrip()');
    expect(check, contains('HomeScreen.shownTripIds.add(tripId)'));
    expect(check, contains('HomeScreen.claimTripLaunch(tripId)'));
    // Back from another page: only the card.
    final popNext = _body(home, 'void didPopNext()');
    expect(popNext, contains('_refreshScheduledCard()'));
    expect(popNext, isNot(contains('openStarted: true')));
  });

  test('a push tap and Inicio never both push the map', () {
    final tap = _body(mainSrc, 'void _navigateToScheduledTracking(');
    expect(tap, contains('HomeScreen.claimTripLaunch(tripId)'));
    expect(tap, contains('HomeScreen.shownTripIds.add(tripId)'));
  });

  test('"Ver mapa" opens the map with the driver on the way', () {
    final live = _body(ctrl, 'Future<void> _openScheduledRideLive()');
    expect(live, contains('Reservation.liveStatuses.contains(status)'));
    expect(live, contains('HomeScreen.shownTripIds.add(tripId)'));
  });
}
