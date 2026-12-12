// The driver app refreshes itself — no closing and re-opening the app to
// see what dispatch / the server changed (owner 2026-11-17: "no quiero que
// necesiten cerrar y volver a abrir la app para que actualice").
import 'dart:io';

import 'package:cruise_app/services/driver_trip_launch.dart';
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
      if (src[j] == ')' && --d == 0) {
        from = j;
        break;
      }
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
  const d = 'lib/screens/driver';
  final online = _read('$d/driver_online_screen.dart');
  final ctrl = _read('$d/driver_online_controller.dart');
  final offline = _read('$d/driver_online_offline.dart');
  final mainSrc = _read('lib/main.dart');

  group('a trip the server assigns directly opens on the live map', () {
    test('only one opener per trip (rule #12)', () {
      expect(DriverTripLaunch.claim(910001), isTrue);
      expect(DriverTripLaunch.claim(910001), isFalse);
      expect(DriverTripLaunch.claim(910002), isTrue);
    });

    test('the check claims the trip and never stacks a second screen', () {
      final check = _body(ctrl, 'Future<void> _checkDirectlyAssignedTrip()');
      expect(check, contains('_pendingOffers.isNotEmpty'));
      expect(check, contains('ModalRoute.of(context)?.isCurrent != true'));
      final claim = check.indexOf('DriverTripLaunch.claim(tripId)');
      expect(claim, isNot(-1));
      expect(claim, lessThan(check.indexOf('_acceptOffer(asOffer')));
      // main.dart's push-tap opener claims the same trip id.
      expect(_body(mainSrc, 'void _handleDriverAssigned('),
          contains('DriverTripLaunch.claim(tripId)'));
    });

    test('resume, a foreground push and coming back on top all look', () {
      expect(online,
          contains('static final ValueNotifier<int> assignedTripNotifier'));
      expect(online,
          contains('assignedTripNotifier.addListener(_onAssignedTripPush)'));
      expect(online, contains('.removeListener(_onAssignedTripPush)'));
      expect(_body(ctrl, 'void _onAssignedTripPush()'),
          contains('_checkDirectlyAssignedTrip()'));
      expect(_body(online, 'void didChangeAppLifecycleState('),
          contains('_checkDirectlyAssignedTrip()'));
      expect(_body(online, 'void didPopNext()'),
          contains('_checkDirectlyAssignedTrip()'));
      expect(mainSrc, contains('DriverOnlineScreen.assignedTripNotifier.value++'));
    });
  });

  test('a paused GO asks the server before explaining the pause', () {
    expect(_body(offline, 'VoidCallback? _goTapAction()'),
        contains('if (_goOnlineDisabled) return _onPausedGoTap;'));
    expect(_body(offline, 'void _onGoTap()'), contains('_onPausedGoTap()'));
    final paused = _body(offline, 'void _onPausedGoTap()');
    final reload = paused.indexOf('await _checkVehicleDocStatus()');
    expect(reload, isNot(-1));
    expect(reload, lessThan(paused.indexOf('_showGoOnlineDisabledDialog()')));
    // Offline resume re-reads the gates too.
    expect(_body(online, 'void didChangeAppLifecycleState('),
        contains('_checkVehicleDocStatus()'));
  });

  test('the live board listener is set up again after an error', () {
    final w = _read('lib/services/scheduled_board_watcher.dart');
    final listen = _body(w, 'static void _listen(');
    expect(listen, contains('_retry = Timer('));
    expect(listen, contains('_listen(rearm: true)'));
    expect(_body(w, 'static void _stop()'), contains('_retry?.cancel()'));
  });

  test('Mis Reservas and the reservation page follow the server', () {
    final list = _read('$d/my_reservations_page.dart');
    expect(_body(list, 'void didChangeAppLifecycleState('), contains('_load()'));
    expect(_body(list, 'void dispose()'), contains('removeObserver(this)'));

    final detail = _read('$d/reservation_detail_page.dart');
    expect(_body(detail, 'void initState()'),
        contains('scheduledRideRefreshNotifier.addListener(_onBoard)'));
    final dispose = _body(detail, 'void dispose()');
    expect(dispose, contains('scheduledRideRefreshNotifier.removeListener'));
    expect(dispose, contains('removeObserver(this)'));
    expect(_body(detail, 'void didChangeAppLifecycleState('),
        contains('_fetchTrip(follow: true)'));
    expect(_body(detail, 'Future<void> _fetchTrip('), contains('_leave()'));
    // Closes ITSELF, never a trip screen that opened on top.
    final leave = _body(detail, 'void _leave()');
    expect(leave, contains('route.isCurrent'));
    expect(leave, contains('removeRoute(route)'));
  });

  test('the reservations map badge follows the live board', () {
    final map = _read('$d/scheduled_rides_map_screen.dart');
    expect(_body(map, 'void _onScheduledRidePush()'),
        contains('_loadMyRidesCount()'));
  });

  test('the reservation countdown polls while on screen', () {
    final s = _read('$d/scheduled_ride_details_screen.dart');
    final init = _body(s, 'void initState()');
    expect(init, contains('Timer.periodic(const Duration(seconds: 10)'));
    expect(init, contains('_refreshTripStatus()'));
    expect(_body(s, 'void dispose()'), contains('_statusPollTimer?.cancel()'));
    expect(_body(s, 'Future<void> _refreshTripStatus()'),
        isNot(contains('Navigator.of(context).pop')));
  });

  test('earnings re-read the money on resume', () {
    final s = _read('$d/driver_earnings_screen.dart');
    expect(_body(s, 'void initState()'), contains('addObserver(this)'));
    final resume = _body(s, 'void didChangeAppLifecycleState(');
    expect(resume, contains('_fetchEarnings()'));
    expect(resume, contains('_fetchPayoutData()'));
  });

  test('the inbox pulls to refresh and reloads on resume', () {
    final s = _read('$d/driver_inbox_screen.dart');
    expect(s, contains('RefreshIndicator('));
    expect(s, contains('onRefresh: () => _fetchNotifications(silent: true)'));
    expect(_body(s, 'void didChangeAppLifecycleState('),
        contains('_fetchNotifications(silent: true)'));
    expect(_body(s, 'void dispose()'), contains('removeObserver(this)'));
  });

  test('the trip screen reads its status at once on resume (rule #62)', () {
    final s = _read('$d/driver_trip_accept_screen.dart');
    expect(_body(s, 'void didChangeAppLifecycleState('),
        contains('_checkTripStatusNow()'));
  });

  test('the vehicle page polls while a car waits on review', () {
    final s = _read('$d/driver_vehicle_screen.dart');
    expect(_body(s, 'void _syncReviewPoll()'),
        contains('Duration(seconds: 25)'));
    expect(_body(s, 'Future<void> _fetchVehicles()'),
        contains('_syncReviewPoll()'));
    expect(_body(s, 'void dispose()'), contains('_reviewPoll?.cancel()'));
    expect(_body(s, 'void didChangeAppLifecycleState('),
        contains('_fetchVehicles()'));
  });
}
