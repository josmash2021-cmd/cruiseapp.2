// The rider app follows the server without a refresh or a reopen, and a
// trip to the background does not look like a restart (owner 2026-12-25:
// "revisa si todo en la app de rider se actualiza sin necesidad de
// refrescar la app y sin cerrar y abrir la app nuevamente y si queda en
// segundo plano y vuelven no debe de reiniciarse o quedarse colgada").
//
// Five causes, one group each. Source guards where the code is a State
// or talks to the platform; real calls where it is plain Dart.
import 'dart:io';

import 'package:cruise_app/services/socket_service.dart';
import 'package:cruise_app/state/rider_trip_controller.dart';
import 'package:flutter_test/flutter_test.dart';

String _read(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');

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

/// Code only: a comment may name what was removed.
String _code(String src) => src
    .split('\n')
    .where((l) => !l.trimLeft().startsWith('//'))
    .join('\n');

void main() {
  final socket = _read('lib/services/socket_service.dart');
  final home = _read('lib/screens/home_screen.dart');
  final ctrl = _read('lib/screens/home_screen_controller.dart');
  final widgets = _read('lib/screens/home_screen_widgets.dart');
  final trip = _read('lib/state/rider_trip_controller.dart');
  final mainSrc = _read('lib/main.dart');

  group('1 · the socket is not dropped every minute and rejoins its trip', () {
    test('no app heartbeat: nothing emits ping or disconnects by itself', () {
      final code = _code(socket);
      // 'ping' / 'pong' are reserved LOCAL events in socket_io_client 2.x:
      // the emit never reached the server and no pong ever came back.
      expect(code, isNot(contains("emit('ping'")));
      expect(code, isNot(contains("on('pong'")));
      expect(code, isNot(contains('_lastPongTime')));
      expect(code, isNot(contains('_heartbeatTimer')));
      expect(code, isNot(contains('.disconnect()')),
          reason: 'only dispose() tears the socket down');
    });

    test('every connect rejoins the trip room — not only onReconnect', () {
      final at = socket.indexOf('_socket!.onConnect(');
      expect(at, isNot(-1));
      final onConnect = socket.substring(at, socket.indexOf('_socket!.onDisconnect(', at));
      expect(onConnect, contains('_authenticate();'));
      expect(onConnect, contains('_rejoinTripRoom();'));
      final rejoin = _body(socket, 'static void _rejoinTripRoom()');
      expect(rejoin, contains('_currentTripRoom'));
      expect(rejoin, contains('joinTrip(tripId)'));
    });

    test('coming back to the app still reconnects (rule #93e)', () {
      final r = _body(socket, 'static void reconnectIfStarted()');
      expect(r, contains('_socket!.connect()'));
      // And after socket_io gives up (5 attempts) with the app still open.
      final at = socket.indexOf('_socket!.onReconnectFailed(');
      expect(socket.substring(at, at + 600),
          contains('Timer(const Duration(seconds: 20), reconnectIfStarted)'));
      expect(_body(mainSrc, 'void didChangeAppLifecycleState('),
          contains('SocketService.reconnectIfStarted()'));
    });

    test('a room joined offline is kept for the next connect; one left '
        'offline is not rejoined', () {
      // No socket in a test: both calls take the "not connected" path.
      SocketService.joinTrip(4242);
      expect(SocketService.currentTripRoom, '4242');
      SocketService.leaveTrip(7); // another trip: untouched
      expect(SocketService.currentTripRoom, '4242');
      SocketService.leaveTrip(4242);
      expect(SocketService.currentTripRoom, isNull,
          reason: 'the leave used to return before forgetting the room');
    });
  });

  group('2 · Inicio opens a ride that starts, every time', () {
    test('no process-wide latch guards the launch', () {
      expect(home + ctrl + widgets, isNot(contains('_didAutoResumeRide')));
      // Only the tracking screen sets the hand-off; Inicio only clears it.
      expect(_code(home + ctrl + widgets),
          isNot(contains('autoResumeConsumed = true')));
    });

    test('both guards are released in a finally', () {
      final push = _body(ctrl, 'Future<void> _pushTripMap(');
      expect(push, contains('_tripMapOpen = true;'));
      expect(RegExp(r'finally \{\s*_tripMapOpen = false;').hasMatch(push), isTrue);
      final check = _body(ctrl, 'Future<void> _checkBackendActiveTrip()');
      expect(check, contains('_activeTripCheckInFlight = true;'));
      final fin = check.substring(check.lastIndexOf('finally {'));
      expect(fin, contains('_activeTripCheckInFlight = false;'));
      // The 6 s "searching" loop re-enters without anything held for it.
      expect(check, contains('await _checkBackendActiveTrip();'));
    });

    test('a tap always opens the ride; only the automatic open is once per trip', () {
      final resume = _body(ctrl, 'void _resumeActiveRide(');
      expect(ctrl, contains('void _resumeActiveRide({bool auto = false})'));
      expect(resume, isNot(contains('autoResumeConsumed')));
      final autoOnly = resume.substring(
          resume.indexOf('if (auto) {'), resume.indexOf('} else {'));
      expect(autoOnly, contains('HomeScreen.shownTripIds.add('));
      expect(autoOnly, contains('HomeScreen.claimTripLaunch('));
      // The only early returns before the push: a map already open, no ride.
      final beforeAuto = resume.substring(0, resume.indexOf('if (auto) {'));
      expect('return'.allMatches(beforeAuto).length, 2);
      // The "Viaje en curso" card and the dock tap are manual.
      expect(widgets, contains('_resumeActiveRide();'));
      expect(widgets, isNot(contains('_resumeActiveRide(auto: true)')));
    });

    test('backing out of a map is remembered for THAT trip only', () {
      final load = _body(home, 'Future<void> _loadSavedData()');
      expect(load, contains('HomeScreen.autoResumeConsumed = false;'));
      expect(load, contains('HomeScreen.shownTripIds.add(activeRide.tripId ?? _kNoTripId)'));
      expect(load, contains('_resumeActiveRide(auto: true)'));
      final check = _body(ctrl, 'Future<void> _checkBackendActiveTrip()');
      expect(check, contains('final backedOut = HomeScreen.autoResumeConsumed;'));
      expect(check, contains('HomeScreen.autoResumeConsumed = false;'));
      final at = check.indexOf('if (backedOut) {');
      expect(at, isNot(-1));
      expect(at, lessThan(check.indexOf('await _pushTripMap(')),
          reason: 'a ride the rider just left is marked shown, not pushed');
    });
  });

  group('3 · Inicio keeps its card, polls, and runs a light GPS', () {
    test('a failed reservations fetch keeps the card', () {
      final load = _body(home, 'Future<Map<String, dynamic>?> _loadNextScheduledRide()');
      expect(load.trimRight(), endsWith('return _nextScheduledRide;\n  }'));
      expect(load, contains('_scheduledLoadedAt = DateTime.now();'));
      expect(RegExp(r'catch \(_\) \{\}\s*return null;').hasMatch(load), isFalse);
    });

    test('back from the background it asks again at ~2 s and ~6 s', () {
      final life = _body(home, 'void didChangeAppLifecycleState(');
      expect(life, contains('_scheduleResumeRetries();'));
      final retries = _body(home, 'void _scheduleResumeRetries()');
      expect(retries, contains('const [2, 6]'));
      expect(retries, contains('_onHomePoll();'));
      expect(retries, contains('loaded.isAfter(since)'));
    });

    test('a 30 s poll, only on screen and in the foreground', () {
      expect(_body(home, 'void initState()'), contains('_startHomePoll();'));
      final start = _body(home, 'void _startHomePoll()');
      expect(start, contains('const Duration(seconds: 30)'));
      final poll = _body(home, 'void _onHomePoll()');
      expect(poll, contains('isCurrent != true'));
      expect(poll, contains('AppLifecycleState.resumed'));
      expect(poll, contains('_refreshScheduledCard(openStarted: true)'));
      final life = _body(home, 'void didChangeAppLifecycleState(');
      final paused = life.substring(0, life.indexOf('AppLifecycleState.resumed'));
      expect(paused, contains('_homePollTimer?.cancel();'));
      expect(paused, contains('_cancelResumeRetries();'));
      expect(life.substring(paused.length), contains('_startHomePoll();'));
      final dispose = _body(home, 'void dispose()');
      expect(dispose, contains('_homePollTimer?.cancel();'));
      expect(dispose, contains('_cancelResumeRetries();'));
    });

    test('the ride countdown starts again on resume', () {
      final life = _body(home, 'void didChangeAppLifecycleState(');
      final resumed = life.substring(life.indexOf('AppLifecycleState.resumed'));
      expect(resumed, contains('_resumeCountdown();'));
      final resume = _body(ctrl, 'void _resumeCountdown()');
      expect(resume, contains('_tripStartTime'));
      expect(resume, contains('_runCountdownTimer();'));
    });

    test('light GPS, and none at all under another page', () {
      final at = home.indexOf('LocationSettings _homeLocationSettings()');
      expect(at, isNot(-1));
      final settings = home.substring(at, home.indexOf(';', at));
      expect(settings, contains('riderLocationSettings('));
      expect(settings, contains('accuracy: LocationAccuracy.high'));
      expect(settings, contains('distanceFilter: 5'));
      expect(settings, contains('Duration(seconds: 2)'));
      expect(_code(home + ctrl), isNot(contains('riderLocationSettings(distanceFilter: 0)')));
      expect('_homeLocationSettings()'.allMatches(_code(home + ctrl)).length, 3,
          reason: 'the helper + both streams');

      expect(_body(home, 'void didPushNext()'), contains('_suspendLocation();'));
      expect(_body(home, 'void didPopNext()'), contains('_resumeLocation();'));
      final suspend = _body(home, 'void _suspendLocation()');
      expect(suspend, contains('_locationSub?.cancel();'));
      expect(suspend, contains('_stopLocationWatchdogs();'));
      expect(suspend, contains('_headingSource.stop();'));
      final fetch = _body(home, 'Future<void> _fetchCurrentLocation()');
      expect('if (_locationSuspended) return;'.allMatches(fetch).length, 2,
          reason: 'at entry, and again before the stream starts');
      // A rider standing still gets no fixes with a distance filter: the
      // watchdog must not take 5 s of silence for a dead stream.
      expect(_body(ctrl, 'void _checkGpsStreamHealth()'),
          contains('elapsed < _gpsSilenceRestartSec'));
    });
  });

  group('4 · searching ends when a driver has the trip, whatever the status', () {
    test('arrived and in_trip are a match too', () {
      for (final s in ['accepted', 'driver_en_route', 'arrived', 'in_trip',
          'driver_arrived', 'in_progress', 'on_trip', 'IN_TRIP']) {
        expect(RiderTripController.isDriverAssignedStatus(s), isTrue, reason: s);
      }
      for (final s in ['requested', 'searching', 'pending', 'cancelled',
          'canceled', 'completed', 'scheduled', 'error', '']) {
        expect(RiderTripController.isDriverAssignedStatus(s), isFalse, reason: s);
      }
    });

    test('the poll and the Firestore listener both use it', () {
      final poll = _body(trip, 'void _startDispatchPolling(int tripId)');
      expect('isDriverAssignedStatus('.allMatches(poll).length, 2);
      expect(poll, isNot(contains("== 'accepted' || tripStatus == 'driver_en_route'")));
      expect(poll, isNot(contains("status == 'accepted' || status == 'driver_en_route'")));
      expect(poll, contains('_checkDispatchNow = () => checkStatus(null);'));
      // The 10-minute fuse asks once before saying "no drivers".
      final fuse = poll.substring(poll.indexOf('Timer(const Duration(minutes: 10)'));
      expect(fuse.indexOf('await check();'), lessThan(fuse.indexOf('autoNoDriver10Min')));
    });

    test('coming back to the app asks at once while searching', () {
      final resume = _body(trip, 'Future<void> _refreshActiveTripOnResume()');
      final searching = resume.indexOf('RiderPhase.searchingDriver');
      expect(searching, isNot(-1));
      expect(searching, lessThan(resume.indexOf('phase != RiderPhase.onTrip')));
      expect(resume, contains('_checkDispatchNow'));
    });
  });

  group('5 · nothing looks like a restart', () {
    test('a link on a running app does not push a new splash', () {
      final handler = _body(mainSrc, 'Future<bool> didPushRouteInformation(');
      expect(handler, contains('_navigatorKey.currentState == null'));
      expect(handler, contains('return false;'));
      expect(handler, contains('return true;'));
      expect(handler, isNot(contains('push')));
      // The app State is an observer registered before MaterialApp's.
      expect(mainSrc, contains('class _UberCloneAppState extends State<UberCloneApp>\n'
          '    with WidgetsBindingObserver'));
      // Cold start is untouched: every generated route is still the splash.
      expect(_body(mainSrc, 'Widget _getPageForRoute(RouteSettings settings)'),
          contains('return const SplashScreen();'));
    });

    test('"account approved" refreshes Inicio in place when it is in the stack', () {
      final approved = _body(mainSrc, 'void _handleAccountApproved(bool isDriver)');
      final inPlace = approved.indexOf('if (!isDriver && HomeScreen.liveCount > 0)');
      expect(inPlace, isNot(-1));
      expect(inPlace, lessThan(approved.indexOf('pushAndRemoveUntil')));
      expect(approved, contains('HomeScreen.accountApproved.value++;'));
      expect(_body(home, 'void initState()'), contains('HomeScreen.liveCount++;'));
      final dispose = _body(home, 'void dispose()');
      expect(dispose, contains('HomeScreen.liveCount--;'));
      expect(dispose, contains('accountApproved.removeListener(_onAccountApprovedSignal)'));
      expect(_body(home, 'void _onAccountApprovedSignal()'),
          contains('_checkBackendVerification()'));
    });
  });
}
