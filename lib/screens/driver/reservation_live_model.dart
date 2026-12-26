import 'package:flutter/foundation.dart';

import '../../services/reservation_guide.dart';
import '../../utils/reservation_times.dart';

/// What the driver's map sheet says about the reservation he holds (owner
/// 2026-12-26, drawing res.html): nothing special, "Conéctate para
/// conservar tu reserva" (offline, his time is near) or "Te avisamos para
/// salir a las…" (online, before the offer to leave).
enum ReservationLiveKind { none, connect, waiting }

/// "13 h 12 min" / "1 h 5 min" / "2 h" / "45 min" — never "65 min".
String reservationDuration(int minutes) {
  final m = minutes < 0 ? 0 : minutes;
  if (m < 60) return '$m min';
  final h = m ~/ 60;
  final rest = m % 60;
  return rest == 0 ? '$h h' : '$h h $rest min';
}

/// "10:30 AM" — the app's 12-hour clock, with no locale (the project never
/// initialises DateFormat's).
String reservationClock(DateTime t) {
  final l = t.toLocal();
  return '${reservationClockShort(l)} ${l.hour < 12 ? 'AM' : 'PM'}';
}

/// "10:30" — the same clock where there is no room for AM/PM (the tiles,
/// the timeline's right column).
String reservationClockShort(DateTime t) {
  final l = t.toLocal();
  final h = l.hour % 12 == 0 ? 12 : l.hour % 12;
  return '$h:${l.minute.toString().padLeft(2, '0')}';
}

/// Whole minutes from [from] to [to], rounded up: 14 min 5 s left reads
/// "15", and it only reads "0" once the time has passed.
int minutesUntil(DateTime to, DateTime from) {
  final s = to.difference(from).inSeconds;
  return s <= 0 ? 0 : (s + 59) ~/ 60;
}

/// The offer to leave goes out on the server's minute tick with his drive
/// rounded to the minute, so an offer that is exactly on time can read a
/// minute or so "late". That is not far.
const Duration kReservationLateSlack = Duration(minutes: 2);

/// He would reach the pickup later than [arriveEarlyMinutes] before it
/// (plus [kReservationLateSlack]): the "Estás lejos: sal ahora" look.
/// False while either time is unknown.
bool reservationWouldBeLate({
  required DateTime? pickupAt,
  required DateTime? arrives,
  int arriveEarlyMinutes = 10,
}) {
  if (pickupAt == null || arrives == null) return false;
  final target = pickupAt
      .subtract(Duration(minutes: arriveEarlyMinutes))
      .add(kReservationLateSlack);
  return arrives.isAfter(target);
}

/// Every time of one held reservation, as the screens print them. All of
/// it comes from [ReservationGuide] (GET /driver-reservations/times, read
/// again every minute), so it follows the driver as he moves; until the
/// server answers it is the fixed rule (online 30 min before).
@immutable
class ReservationPlan {
  const ReservationPlan({
    required this.pickupAt,
    required this.goOnlineBy,
    required this.offerFrom,
    required this.offerUntil,
    this.driveMinutes,
    this.leaveAt,
    this.far = false,
    this.arriveEarlyMinutes = 10,
    this.takenAt,
  });

  /// The plan of [tripId] with what [ReservationGuide] knows now.
  factory ReservationPlan.of(Object? tripId, DateTime pickupAt) {
    final g = ReservationGuide.of(tripId);
    return ReservationPlan(
      pickupAt: pickupAt,
      goOnlineBy: ReservationGuide.goOnlineBy(tripId, pickupAt),
      offerFrom:
          pickupAt.subtract(g?.offerEarliest ?? kReservationOfferEarliest),
      offerUntil: pickupAt.subtract(g?.offerLatest ?? kReservationOfferLatest),
      driveMinutes: g?.driveMinutes,
      leaveAt: ReservationGuide.offerAt(tripId, pickupAt),
      far: g?.far ?? false,
      arriveEarlyMinutes:
          g?.arriveEarlyMinutes ?? kReservationArriveEarly.inMinutes,
      takenAt: g?.takenAt,
    );
  }

  final DateTime pickupAt;

  /// He must be online by then, or the reservation goes to another driver.
  final DateTime goOnlineBy;

  /// The offer to leave always comes between these two.
  final DateTime offerFrom;
  final DateTime offerUntil;

  /// His drive to the pickup with traffic, as the server measured it from
  /// where he is; null = not measured (pickup more than 3 h away, or no
  /// answer yet).
  final int? driveMinutes;

  /// When the offer to leave reaches him (drive + the early margin before
  /// the pickup); null while the drive is unknown.
  final DateTime? leaveAt;

  /// His distance, not the 30-minute rule, sets the time to be online.
  final bool far;
  final int arriveEarlyMinutes;

  /// When he took the reservation; null = unknown.
  final DateTime? takenAt;

  /// What the sheet says is the time to leave: the measured one, else the
  /// go-online deadline — the server sends the offer then when it could not
  /// measure his drive.
  DateTime get leaveAtOrDeadline => leaveAt ?? goOnlineBy;

  /// When he would get there leaving at [now]; null = drive unknown.
  DateTime? arrivesLeaving(DateTime now) => driveMinutes == null
      ? null
      : now.add(Duration(minutes: driveMinutes!));

  /// Leaving at [now] he gets there later than [arriveEarlyMinutes] before
  /// the pickup: the "Estás lejos: sal ahora" look of the offer.
  bool lateLeaving(DateTime now) => reservationWouldBeLate(
      pickupAt: pickupAt,
      arrives: arrivesLeaving(now),
      arriveEarlyMinutes: arriveEarlyMinutes);

  /// What the map sheet shows at [now].
  ///   * offline, [kReservationConnectAlertLead] or less before
  ///     [goOnlineBy] (or past it): connect;
  ///   * online, inside the last hour — or the last 105 min once the
  ///     server measures his drive (the earliest offer, 90, + the
  ///     reminder's 15): waiting;
  ///   * further out, or once the pickup time has passed: nothing special
  ///     (the gold card stays).
  ReservationLiveKind kind({required DateTime now, required bool online}) {
    if (!now.isBefore(pickupAt)) return ReservationLiveKind.none;
    if (!online) {
      return now.isBefore(goOnlineBy.subtract(kReservationConnectAlertLead))
          ? ReservationLiveKind.none
          : ReservationLiveKind.connect;
    }
    final left = pickupAt.difference(now);
    final window = driveMinutes != null
        ? kReservationLiveWindowMeasured
        : kReservationLiveWindow;
    return left <= window
        ? ReservationLiveKind.waiting
        : ReservationLiveKind.none;
  }

  /// 0..1 toward [leaveAtOrDeadline] over the hour before it — the bar
  /// under "Te avisamos para salir a las…".
  double leaveProgress(DateTime now) {
    final left = leaveAtOrDeadline.difference(now).inSeconds;
    if (left <= 0) return 1;
    return (1 - left / 3600).clamp(0.0, 1.0);
  }
}

/// The part of an address the cards print on one line: the place before the
/// first comma ("MIA · Miami Intl — Iberia", "1601 Collins Ave").
String reservationShortPlace(String address) {
  final a = address.trim();
  final i = a.indexOf(',');
  return i <= 0 ? a : a.substring(0, i).trim();
}

/// "FS" for "Frances S." — the avatar without a photo.
String reservationInitials(String name) {
  final parts = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '';
  String first(String w) => String.fromCharCode(w.runes.first).toUpperCase();
  return parts.length == 1
      ? first(parts[0])
      : '${first(parts[0])}${first(parts[1])}';
}
