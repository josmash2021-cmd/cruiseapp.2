import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart';

import '../utils/reservation_times.dart';
import 'api_service.dart';

/// When the driver has to be online and leave for one reservation, as the
/// server measured it from where he is now (GET /driver-reservations/times).
@immutable
class ReservationGuideTime {
  const ReservationGuideTime({
    required this.goOnlineLead,
    required this.far,
    this.driveMinutes,
    this.leaveLead,
    this.arriveEarlyMinutes = 10,
    this.offerEarliest = kReservationOfferEarliest,
    this.offerLatest = kReservationOfferLatest,
    this.takenAt,
  });

  /// He must be online this long before the pickup.
  final Duration goOnlineLead;

  /// His distance, not the 30-minute rule, sets that time.
  final bool far;
  final int? driveMinutes;

  /// He has to leave this long before the pickup; null = drive unknown.
  final Duration? leaveLead;
  final int arriveEarlyMinutes;

  /// The offer to leave always comes inside this window before the pickup
  /// (the server's RESERVATION_OFFER_EARLIEST_MIN / _LATEST_MIN).
  final Duration offerEarliest;
  final Duration offerLatest;

  /// When he took the reservation (his claim); null when it was given to
  /// him without one.
  final DateTime? takenAt;

  static ReservationGuideTime? parse(Object? row) {
    if (row is! Map) return null;
    final lead = row['go_online_lead_min'];
    if (lead is! num || lead < 1 || lead > 600) return null;
    final leave = row['leave_lead_min'];
    final drive = row['drive_min'];
    final early = row['arrive_early_min'];
    final first = row['offer_earliest_min'];
    final last = row['offer_latest_min'];
    return ReservationGuideTime(
      goOnlineLead: Duration(minutes: lead.round()),
      far: row['far'] == true,
      driveMinutes: drive is num ? drive.round() : null,
      leaveLead: leave is num && leave > 0
          ? Duration(minutes: leave.round())
          : null,
      arriveEarlyMinutes: early is num ? early.round() : 10,
      offerEarliest: first is num && first > 0
          ? Duration(minutes: first.round())
          : kReservationOfferEarliest,
      offerLatest: last is num && last > 0
          ? Duration(minutes: last.round())
          : kReservationOfferLatest,
      takenAt: DateTime.tryParse('${row['taken_at'] ?? ''}'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ReservationGuideTime &&
      other.goOnlineLead == goOnlineLead &&
      other.far == far &&
      other.driveMinutes == driveMinutes &&
      other.leaveLead == leaveLead &&
      other.arriveEarlyMinutes == arriveEarlyMinutes &&
      other.offerEarliest == offerEarliest &&
      other.offerLatest == offerLatest &&
      other.takenAt == takenAt;

  @override
  int get hashCode => Object.hash(goOnlineLead, far, driveMinutes, leaveLead,
      arriveEarlyMinutes, offerEarliest, offerLatest, takenAt);
}

/// Keeps "Conéctate antes de las…" true while the driver moves (owner
/// 2026-12-26: "si el driver está lejos… se debe actualizar sin necesidad de
/// que cierre y abra la app"; "siempre debe de guiarlo para que llegue 10
/// minutos antes"). Until now every screen printed pickup − 30 min whatever
/// his distance.
///
/// A screen that shows a reservation calls [watch] while it is up and
/// listens to [changed]; the times are read again every minute and on every
/// return to the app. No answer = the last answer, and with none the fixed
/// 30 minutes: a screen never loses its time because the network did.
class ReservationGuide with WidgetsBindingObserver {
  ReservationGuide._();
  static final ReservationGuide _i = ReservationGuide._();

  /// Bumps when any reservation's times changed.
  static final ValueNotifier<int> changed = ValueNotifier<int>(0);

  static const Duration _every = Duration(minutes: 1);

  static final Map<int, ReservationGuideTime> _byTrip = {};
  static int _watchers = 0;
  static Timer? _timer;
  static bool _busy = false;
  static bool _observing = false;

  /// The nearest pickup the server listed, and when it was last asked. His
  /// distance only matters in the last hours (the server measures it inside
  /// 3 h): further out one read every 10 minutes is enough.
  static DateTime? _nextPickupAt;
  static DateTime? _lastAsked;
  static const Duration _closeEnough = Duration(hours: 3, minutes: 10);
  static const Duration _slowEvery = Duration(minutes: 10);

  /// For tests: the clock.
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// Whether the minute tick asks the server now.
  @visibleForTesting
  static bool get dueNow {
    final asked = _lastAsked;
    if (asked == null) return true;
    final now = clock();
    final next = _nextPickupAt;
    final far = next == null || next.difference(now) > _closeEnough;
    return !far || now.difference(asked) >= _slowEvery;
  }

  /// For tests: what stands in for the server call.
  @visibleForTesting
  static Future<Map<String, dynamic>?> Function()? fetchOverride;

  static ReservationGuideTime? of(Object? tripId) {
    final id = tripId is int ? tripId : int.tryParse('$tripId');
    return id == null ? null : _byTrip[id];
  }

  /// How long before the pickup he has to be online.
  static Duration goOnlineLead(Object? tripId) =>
      of(tripId)?.goOnlineLead ?? kReservationGoOnlineLead;

  static DateTime goOnlineBy(Object? tripId, DateTime pickupAt) =>
      pickupAt.subtract(goOnlineLead(tripId));

  /// When he has to leave, only when his distance is what sets the time.
  static DateTime? leaveAt(Object? tripId, DateTime pickupAt) {
    final t = of(tripId);
    if (t == null || !t.far || t.leaveLead == null) return null;
    return pickupAt.subtract(t.leaveLead!);
  }

  /// When the offer to leave reaches him — his drive + the early margin
  /// before the pickup — whenever the server measured his drive (far or
  /// not). Null = not measured yet.
  static DateTime? offerAt(Object? tripId, DateTime pickupAt) {
    final lead = of(tripId)?.leaveLead;
    return lead == null ? null : pickupAt.subtract(lead);
  }

  static void watch() {
    _watchers++;
    if (!_observing) {
      _observing = true;
      WidgetsBinding.instance.addObserver(_i);
    }
    _timer ??= Timer.periodic(_every, (_) {
      if (dueNow) unawaited(refresh());
    });
    unawaited(refresh());
  }

  static void unwatch() {
    if (_watchers > 0) _watchers--;
    if (_watchers == 0) {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _watchers > 0) {
      unawaited(refresh());
    }
  }

  static Future<void> refresh() async {
    // A read that never came back (a plugin call that hangs) must not stop
    // every later one: after 30 s it no longer counts as running. No
    // timeout timer here — one left pending outlives the screen.
    final asked = _lastAsked;
    if (_busy &&
        asked != null &&
        clock().difference(asked) < const Duration(seconds: 30)) {
      return;
    }
    _busy = true;
    _lastAsked = clock();
    try {
      final body = await (fetchOverride ?? _fetch)();
      if (body != null) apply(body);
    } catch (e) {
      debugPrint('[ReservationGuide] refresh failed: $e');
    } finally {
      _busy = false;
    }
  }

  static Future<Map<String, dynamic>?> _fetch() async {
    double? lat, lng;
    try {
      // The phone's last fix: no new GPS stream, no battery (rule: one
      // native GPS channel). The server falls back to its stored position.
      final pos = kIsWeb ? null : await Geolocator.getLastKnownPosition();
      if (pos != null) {
        lat = pos.latitude;
        lng = pos.longitude;
      }
    } catch (_) {}
    return ApiService.getReservationTimes(lat: lat, lng: lng);
  }

  /// Takes the server's answer. A reservation it no longer lists is
  /// forgotten; nothing changes when nothing changed.
  @visibleForTesting
  static void apply(Map<String, dynamic> body) {
    final rows = body['reservations'];
    if (rows is! List) return;
    final next = <int, ReservationGuideTime>{};
    DateTime? soonest;
    for (final row in rows) {
      if (row is! Map) continue;
      final id = row['trip_id'];
      final t = ReservationGuideTime.parse(row);
      if (id is int && t != null) next[id] = t;
      final at = DateTime.tryParse('${row['scheduled_at'] ?? ''}');
      if (at != null && (soonest == null || at.isBefore(soonest))) soonest = at;
    }
    _nextPickupAt = soonest;
    if (mapEquals(next, _byTrip)) return;
    _byTrip
      ..clear()
      ..addAll(next);
    changed.value++;
  }

  @visibleForTesting
  static void reset() {
    _byTrip.clear();
    _watchers = 0;
    _timer?.cancel();
    _timer = null;
    _busy = false;
    _nextPickupAt = null;
    _lastAsked = null;
    clock = DateTime.now;
    fetchOverride = null;
  }
}
