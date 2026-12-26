// Owner 2026-12-26 (drawing res.html): what the driver's map sheet says
// about the reservation he holds, and the times it prints — all from
// ReservationGuide (the server's answer), so they follow him as he moves.
import 'package:cruise_app/screens/driver/reservation_live_model.dart';
import 'package:cruise_app/services/reservation_guide.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _answer(DateTime at,
        {int lead = 30, int? leave, int? drive, bool far = false, DateTime? taken}) =>
    {
      'reservations': [
        {
          'trip_id': 7,
          'scheduled_at': at.toUtc().toIso8601String(),
          'go_online_lead_min': lead,
          'leave_lead_min': leave,
          'drive_min': drive,
          'arrive_early_min': 10,
          'far': far,
          'offer_earliest_min': 90,
          'offer_latest_min': 15,
          'taken_at': taken?.toUtc().toIso8601String(),
        }
      ],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final at = DateTime(2026, 12, 26, 11, 0);

  setUp(ReservationGuide.reset);
  tearDown(ReservationGuide.reset);

  test('durations past an hour read "1 h 5 min", never "65 min"', () {
    expect(reservationDuration(45), '45 min');
    expect(reservationDuration(60), '1 h');
    expect(reservationDuration(65), '1 h 5 min');
    expect(reservationDuration(792), '13 h 12 min');
    expect(reservationDuration(-3), '0 min');
  });

  test('the clock is 12-hour with AM/PM, and short where there is no room', () {
    expect(reservationClock(DateTime(2026, 12, 26, 0, 5)), '12:05 AM');
    expect(reservationClock(DateTime(2026, 12, 26, 12, 0)), '12:00 PM');
    expect(reservationClock(DateTime(2026, 12, 26, 16, 4)), '4:04 PM');
    expect(reservationClockShort(DateTime(2026, 12, 26, 10, 38)), '10:38');
  });

  test('minutes left round up and stop at zero', () {
    final now = DateTime(2026, 12, 26, 10, 16);
    expect(minutesUntil(DateTime(2026, 12, 26, 10, 30), now), 14);
    expect(minutesUntil(DateTime(2026, 12, 26, 10, 30, 5), now), 15);
    expect(minutesUntil(DateTime(2026, 12, 26, 10, 16), now), 0);
    expect(minutesUntil(DateTime(2026, 12, 26, 10, 0), now), 0);
  });

  test('before the server answers: online 30 min before, the fixed window', () {
    final plan = ReservationPlan.of(7, at);
    expect(plan.goOnlineBy, DateTime(2026, 12, 26, 10, 30));
    expect(plan.leaveAt, isNull);
    expect(plan.driveMinutes, isNull);
    expect(plan.offerFrom, DateTime(2026, 12, 26, 9, 30), reason: '90 min before');
    expect(plan.offerUntil, DateTime(2026, 12, 26, 10, 45), reason: '15 min before');
    expect(plan.leaveAtOrDeadline, plan.goOnlineBy);
    expect(plan.takenAt, isNull);
  });

  test('with the server\'s measure: leave time, far, when he took it', () {
    ReservationGuide.apply(_answer(at,
        leave: 27, drive: 17, taken: DateTime(2026, 12, 25, 16, 4)));
    var plan = ReservationPlan.of(7, at);
    expect(plan.goOnlineBy, DateTime(2026, 12, 26, 10, 30));
    expect(plan.leaveAt, DateTime(2026, 12, 26, 10, 33), reason: '17 + 10 before');
    expect(plan.far, isFalse);
    expect(plan.takenAt!.toLocal(), DateTime(2026, 12, 25, 16, 4));

    // Far: his distance sets the time he must be online by.
    ReservationGuide.apply(_answer(at, lead: 52, leave: 52, drive: 42, far: true));
    plan = ReservationPlan.of(7, at);
    expect(plan.goOnlineBy, DateTime(2026, 12, 26, 10, 8));
    expect(plan.leaveAt, DateTime(2026, 12, 26, 10, 8));
    expect(plan.far, isTrue);
  });

  group('which face the sheet shows', () {
    ReservationLiveKind kind(DateTime now, {required bool online}) =>
        ReservationPlan.of(7, at).kind(now: now, online: online);

    test('offline: "connect" from 15 min before his time, and past it', () {
      // go online by 10:30 → the alert from 10:15
      expect(kind(DateTime(2026, 12, 26, 10, 14), online: false),
          ReservationLiveKind.none);
      expect(kind(DateTime(2026, 12, 26, 10, 15), online: false),
          ReservationLiveKind.connect);
      expect(kind(DateTime(2026, 12, 26, 10, 40), online: false),
          ReservationLiveKind.connect, reason: 'past it and still his');
      expect(kind(DateTime(2026, 12, 26, 11, 0), online: false),
          ReservationLiveKind.none, reason: 'the pickup time has come');
    });

    test('offline and far: the alert comes earlier, with his own time', () {
      ReservationGuide.apply(_answer(at, lead: 52, leave: 52, drive: 42, far: true));
      // go online by 10:08 → the alert from 9:53
      expect(kind(DateTime(2026, 12, 26, 9, 52), online: false),
          ReservationLiveKind.none);
      expect(kind(DateTime(2026, 12, 26, 9, 53), online: false),
          ReservationLiveKind.connect);
    });

    test('online: "waiting" in the last hour', () {
      expect(kind(DateTime(2026, 12, 26, 9, 59), online: true),
          ReservationLiveKind.none);
      expect(kind(DateTime(2026, 12, 26, 10, 0), online: true),
          ReservationLiveKind.waiting);
      expect(kind(DateTime(2026, 12, 26, 10, 59), online: true),
          ReservationLiveKind.waiting);
      expect(kind(DateTime(2026, 12, 26, 11, 0), online: true),
          ReservationLiveKind.none);
    });

    test('online with his drive measured: from 105 min before', () {
      ReservationGuide.apply(_answer(at, leave: 27, drive: 17));
      expect(kind(DateTime(2026, 12, 26, 9, 14), online: true),
          ReservationLiveKind.none);
      expect(kind(DateTime(2026, 12, 26, 9, 15), online: true),
          ReservationLiveKind.waiting);
    });
  });

  test('"Estás lejos" only when he would be later than 10 min early', () {
    ReservationGuide.apply(_answer(at, leave: 27, drive: 17));
    final plan = ReservationPlan.of(7, at);
    // Leaves exactly on time: there at 10:50.
    expect(plan.arrivesLeaving(DateTime(2026, 12, 26, 10, 33)),
        DateTime(2026, 12, 26, 10, 50));
    expect(plan.lateLeaving(DateTime(2026, 12, 26, 10, 33)), isFalse);
    // The offer goes out on the minute tick: a minute or two is not "far".
    expect(plan.lateLeaving(DateTime(2026, 12, 26, 10, 35)), isFalse);
    expect(plan.lateLeaving(DateTime(2026, 12, 26, 10, 36)), isTrue);
    // No drive known, no verdict.
    expect(
        reservationWouldBeLate(pickupAt: at, arrives: null), isFalse);
  });

  test('the bar fills over the hour before the time to leave', () {
    ReservationGuide.apply(_answer(at, leave: 27, drive: 17));
    final plan = ReservationPlan.of(7, at);
    expect(plan.leaveProgress(DateTime(2026, 12, 26, 9, 0)), 0);
    expect(plan.leaveProgress(DateTime(2026, 12, 26, 10, 3)), closeTo(0.5, 0.001));
    expect(plan.leaveProgress(DateTime(2026, 12, 26, 10, 33)), 1);
    expect(plan.leaveProgress(DateTime(2026, 12, 26, 10, 50)), 1);
  });

  test('the place on one line, and the avatar\'s initials', () {
    expect(reservationShortPlace('1601 Collins Ave, Miami Beach, FL 33139'),
        '1601 Collins Ave');
    expect(reservationShortPlace('MIA · Miami Intl — Iberia'),
        'MIA · Miami Intl — Iberia');
    expect(reservationInitials('Frances S.'), 'FS');
    expect(reservationInitials('ángel'), 'Á');
    expect(reservationInitials(''), '');
  });
}
