// Rider pages follow the server without closing and reopening the app
// (owner 2026-11-17: "no quiero que necesiten cerrar y volver a abrir la app
// para que actualice"). Source guards: each page re-reads on the push signal
// / app resume / its own poll, and removes what it added in dispose.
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
  test('reservation page re-reads the trip and leaves when it ends/starts', () {
    final src = _read('lib/screens/ride_booking_confirmed_screen.dart');
    final init = _body(src, 'void initState()');
    expect(init, contains('HomeScreen.scheduledRideRefresh.addListener(_onReservationSignal)'));
    expect(init, contains('WidgetsBinding.instance.addObserver(this)'));
    expect(init, contains('Timer.periodic(const Duration(seconds: 30)'));
    final dispose = _body(src, 'void dispose()');
    expect(dispose, contains('_reservationTimer?.cancel()'));
    expect(dispose, contains('scheduledRideRefresh.removeListener(_onReservationSignal)'));
    expect(dispose, contains('removeObserver(this)'));
    expect(_body(src, 'void didChangeAppLifecycleState('),
        contains('_refreshReservation()'));

    final refresh = _body(src, 'Future<void> _refreshReservation()');
    expect(refresh, contains('ApiService.getTrip(id)'));
    expect(refresh, contains('pop(true)'));
    expect(refresh, contains('Reservation.isLiveTrip(fresh)'));
    expect(refresh, contains('pushReplacement(slideUpFadeRoute(live))'));
    expect(refresh, contains('HomeScreen.claimTripLaunch(id)'));
    // Never pops a dialog / the policy page sitting on top of it.
    expect(refresh, contains('isCurrent == true'));
    expect(refresh, contains('Reservation.fromTrip(fresh)'));
    expect(refresh, isNot(contains('Navigator.of(')));

    // The sheet and the cancel fee read the fresh copy.
    expect(_body(src, 'Widget _sheet('), contains('final r = _reservation;'));
    final live = _body(src, 'RiderTrackingScreen? liveReservationTrackingScreen(');
    expect(live, contains("firestoreTripId: 'sql_\$tripId'"));
    expect(live, contains('initialStatus: status'));
  });

  test('Programar reloads on the push and on resume; a live card opens the map', () {
    final src = _read('lib/screens/schedule_hub_screen.dart');
    expect(_body(src, 'void initState()'),
        contains('HomeScreen.scheduledRideRefresh.addListener(_onRidesSignal)'));
    final dispose = _body(src, 'void dispose()');
    expect(dispose, contains('scheduledRideRefresh.removeListener(_onRidesSignal)'));
    expect(dispose, contains('removeObserver(this)'));
    expect(_body(src, 'void didChangeAppLifecycleState('), contains('_loadRides()'));
    expect(_body(src, 'Future<void> _openRide('), contains('_openLiveRide('));
    final live = _body(src, 'Future<bool> _openLiveRide(');
    expect(live, contains('ApiService.getTrip(id)'));
    expect(live, contains('liveReservationTrackingScreen(fresh)'));
  });

  test('support chat with no conversation joins the one support opened', () {
    final src = _read('lib/screens/help_screen.dart');
    final chat = src.substring(src.indexOf('class CruiseSupportChatScreen'));
    expect(_body(chat, 'void initState()'),
        contains('SupportBubbleController.instance.addListener(_onBubbleChat)'));
    expect(_body(chat, 'void dispose()'),
        contains('SupportBubbleController.instance.removeListener(_onBubbleChat)'));
    final join = _body(chat, 'void _onBubbleChat()');
    expect(join, contains('_chatId != null'));
    expect(join, contains('getSupportChats()'));
    expect(join, contains('_ensureChat()'));
    expect(join, contains('_loadMessages()'));
  });

  test('tracking poll hands back on requested and on another driver', () {
    final src = _read('lib/controllers/rider_tracking_controller.dart');
    final poll = _body(src, 'Future<void> _pollBackendTripStatus()');
    final set = poll.substring(poll.indexOf('const actionableStatuses'));
    expect(set.substring(0, set.indexOf('};')), contains("'requested'"));
    expect(poll, contains('widget.driverId'));
    expect(poll, contains("_onTripStatusUpdate({'status': 'requested'})"));
    // The existing back-in-queue branch is still what leaves the screen.
    expect(_body(src, 'void _onTripStatusUpdate('),
        contains("_nav?.pop('driver_released')"));
  });

  test('inbox follows new notifications, resume and the support chat', () {
    final lds = _read('lib/services/local_data_service.dart');
    expect(lds, contains('static final notificationsChanged = ValueNotifier<int>(0)'));
    expect(_body(lds, 'static Future<void> addNotification('),
        contains('notificationsChanged.value++'));

    final src = _read('lib/screens/inbox_screen.dart');
    final notif = src.substring(src.indexOf('class _NotificationsTabState'),
        src.indexOf('class _MessagesTab '));
    expect(_body(notif, 'void initState()'),
        contains('notificationsChanged.addListener(_onNotificationsChanged)'));
    final nDispose = _body(notif, 'void dispose()');
    expect(nDispose, contains('removeListener(_onNotificationsChanged)'));
    expect(nDispose, contains('removeObserver(this)'));
    expect(_body(notif, 'void didChangeAppLifecycleState('), contains('_reload()'));

    final msgs = src.substring(src.indexOf('class _MessagesTabState'));
    expect(_body(msgs, 'void initState()'),
        contains('SupportBubbleController.instance.addListener(_onBubbleChat)'));
    expect(_body(msgs, 'void dispose()'),
        contains('SupportBubbleController.instance.removeListener(_onBubbleChat)'));
    expect(_body(msgs, 'void _onBubbleChat()'), contains('_loadSupportChat()'));
  });

  test('wallet reloads cards and Cruise Cash on resume', () {
    final src = _read('lib/screens/wallet_screen.dart');
    expect(_body(src, 'void initState()'), contains('addObserver(this)'));
    expect(_body(src, 'void dispose()'), contains('removeObserver(this)'));
    final resume = _body(src, 'void didChangeAppLifecycleState(');
    expect(resume, contains('_loadMethods(silent: true)'));
    expect(resume, contains('_loadCruiseCash()'));
  });
}
