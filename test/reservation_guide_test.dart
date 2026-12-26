// Owner 2026-12-26: "si el driver está lejos… la hora que se debe conectar…
// sin necesidad de que cierre y abra nuevamente la app se debe actualizar"
// and "siempre debe de guiarlo para que llegue 10 minutos antes".
import 'dart:io';

import 'package:cruise_app/services/reservation_guide.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _answer(int tripId, DateTime at,
        {required int lead, int? leave, int? drive, bool far = false}) =>
    {
      'reservations': [
        {
          'trip_id': tripId,
          'scheduled_at': at.toUtc().toIso8601String(),
          'go_online_lead_min': lead,
          'leave_lead_min': leave,
          'drive_min': drive,
          'arrive_early_min': 10,
          'far': far,
        }
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final at = DateTime.utc(2026, 12, 26, 16);

  setUp(ReservationGuide.reset);
  tearDown(ReservationGuide.reset);

  test('before the server answers it is the fixed 30 minutes', () {
    expect(ReservationGuide.goOnlineBy(7, at), DateTime.utc(2026, 12, 26, 15, 30));
    expect(ReservationGuide.leaveAt(7, at), isNull);
  });

  test('a far driver: online when he has to leave, 10 minutes early', () {
    ReservationGuide.apply(_answer(7, at, lead: 60, leave: 60, drive: 50, far: true));
    expect(ReservationGuide.goOnlineBy(7, at), DateTime.utc(2026, 12, 26, 15));
    expect(ReservationGuide.leaveAt(7, at), DateTime.utc(2026, 12, 26, 15));
    expect(ReservationGuide.of(7)!.driveMinutes, 50);
    expect(ReservationGuide.of(7)!.arriveEarlyMinutes, 10);
    // The id comes as text from some lists.
    expect(ReservationGuide.goOnlineBy('7', at), DateTime.utc(2026, 12, 26, 15));
  });

  test('he drove closer: the next answer moves the time and tells the screens',
      () {
    var bumps = 0;
    void onChange() => bumps++;
    ReservationGuide.changed.addListener(onChange);
    addTearDown(() => ReservationGuide.changed.removeListener(onChange));

    ReservationGuide.apply(_answer(7, at, lead: 60, leave: 60, drive: 50, far: true));
    expect(bumps, 1);
    // The same answer again: nothing to redraw.
    ReservationGuide.apply(_answer(7, at, lead: 60, leave: 60, drive: 50, far: true));
    expect(bumps, 1);

    ReservationGuide.apply(_answer(7, at, lead: 30, leave: 22, drive: 12));
    expect(bumps, 2);
    expect(ReservationGuide.goOnlineBy(7, at), DateTime.utc(2026, 12, 26, 15, 30));
    expect(ReservationGuide.leaveAt(7, at), isNull,
        reason: 'close by, the 30-minute deadline is the time');
  });

  test('a reservation the server no longer lists is forgotten', () {
    ReservationGuide.apply(_answer(7, at, lead: 60, leave: 60, drive: 50, far: true));
    ReservationGuide.apply({'reservations': []});
    expect(ReservationGuide.of(7), isNull);
  });

  test('a broken answer keeps what it had', () {
    ReservationGuide.apply(_answer(7, at, lead: 60, leave: 60, drive: 50, far: true));
    ReservationGuide.apply({'detail': 'oops'});
    ReservationGuide.apply({
      'reservations': [
        {'trip_id': 7, 'go_online_lead_min': 'x'}
      ]
    });
    // The second one is a real answer with a row it cannot read: the row is
    // dropped, never printed as a wrong time.
    expect(ReservationGuide.goOnlineBy(7, at), DateTime.utc(2026, 12, 26, 15, 30));
  });

  test('watching reads at once, and a failed read does not throw', () async {
    var calls = 0;
    ReservationGuide.fetchOverride = () async {
      calls++;
      if (calls == 1) throw const SocketException('offline');
      return _answer(7, at, lead: 45, leave: 45, drive: 35, far: true);
    };
    ReservationGuide.watch();
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);
    expect(ReservationGuide.of(7), isNull);
    await ReservationGuide.refresh();
    expect(ReservationGuide.goOnlineBy(7, at), DateTime.utc(2026, 12, 26, 15, 15));
    ReservationGuide.unwatch();
  });

  test('a pickup days away is asked every 10 minutes, a near one every minute',
      () async {
    var now = DateTime.utc(2026, 12, 24, 12);
    ReservationGuide.clock = () => now;
    ReservationGuide.fetchOverride =
        () async => _answer(7, at, lead: 30);
    await ReservationGuide.refresh();
    now = now.add(const Duration(minutes: 1));
    expect(ReservationGuide.dueNow, isFalse);
    now = now.add(const Duration(minutes: 9));
    expect(ReservationGuide.dueNow, isTrue);

    // Two hours before the pickup: every tick.
    now = DateTime.utc(2026, 12, 26, 14);
    await ReservationGuide.refresh();
    now = now.add(const Duration(minutes: 1));
    expect(ReservationGuide.dueNow, isTrue);
  });

  test('the reservation screens print the live time, not a fixed one', () {
    for (final f in [
      'lib/screens/driver/driver_online_offline.dart',
      // What the card of "Mis reservas" and the map's live sheets read
      // (ReservationPlan.of — owner 2026-12-26).
      'lib/screens/driver/reservation_live_model.dart',
      'lib/screens/driver/reservation_detail_page.dart',
    ]) {
      final src = File(f).readAsStringSync();
      expect(src.contains('ReservationGuide.goOnlineBy('), isTrue, reason: f);
      expect(src.contains('subtract(kReservationGoOnlineLead)'), isFalse,
          reason: '$f still prints pickup − 30 min whatever his distance');
    }
    final page = File('lib/screens/driver/my_reservations_page.dart').readAsStringSync();
    expect(page.contains('MyReservationCard('), isTrue,
        reason: 'the card that reads ReservationPlan.of');
    final cards =
        File('lib/screens/driver/reservation_live_cards.dart').readAsStringSync();
    expect(cards.contains('ReservationGuide.changed.addListener(_redraw)'), isTrue,
        reason: 'each card redraws itself when the server moves a time');
    expect(page.contains('ReservationGuide.watch()'), isTrue);
    expect(page.contains('ReservationGuide.unwatch()'), isTrue);
    final online = File('lib/screens/driver/driver_online_screen.dart').readAsStringSync();
    expect(online.contains('ReservationGuide.changed.addListener'), isTrue);
    expect(online.contains('ReservationGuide.changed.removeListener'), isTrue);
  });
}
