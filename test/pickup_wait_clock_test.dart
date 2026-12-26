import 'dart:io';

import 'package:cruise_app/utils/pickup_wait_clock.dart';
import 'package:flutter_test/flutter_test.dart';

/// Owner 2026-12-25: "cuando cierran y abren la app o colocan la app en
/// segundo plano y vuelven se reinicia el tiempo". The pickup wait counts
/// from the server's clock (GET /trips/{id}: wait_elapsed_seconds), never
/// from when a screen opened and never with a counter that stops in the
/// background.
void main() {
  final now = DateTime(2026, 12, 25, 15, 0, 0);

  test('the start is "now minus what the server says has run"', () {
    final start = pickupWaitStartFrom({'wait_elapsed_seconds': 190}, now: now);
    expect(start, now.subtract(const Duration(seconds: 190)));
    expect(pickupWaitElapsed(start!, now: now), 190);
  });

  test('reopening the app two minutes later keeps the same start', () {
    final first = pickupWaitStartFrom({'wait_elapsed_seconds': 60}, now: now);
    final later = now.add(const Duration(minutes: 2));
    final second =
        pickupWaitStartFrom({'wait_elapsed_seconds': 180}, now: later);
    expect(second, first);
    expect(pickupWaitElapsed(second!, now: later), 180,
        reason: 'not a fresh 0:00');
  });

  test('a driver who came early: the wait has not started', () {
    final start =
        pickupWaitStartFrom({'wait_elapsed_seconds': -720}, now: now);
    expect(start, now.add(const Duration(minutes: 12)));
    expect(pickupWaitElapsed(start!, now: now), 0);
    // 12 min later the pickup time arrives; 3 min after that, 3 min of wait.
    expect(
        pickupWaitElapsed(start, now: now.add(const Duration(minutes: 15))),
        180);
  });

  test('time in the background is counted: it is the wall clock', () {
    final start = pickupWaitStartFrom({'wait_elapsed_seconds': 10}, now: now)!;
    // No ticks ran for four minutes.
    expect(
        pickupWaitElapsed(start, now: now.add(const Duration(minutes: 4))),
        250);
  });

  test('a read with no clock gives nothing (not at the pickup, old server)',
      () {
    expect(pickupWaitStartFrom({'status': 'driver_en_route'}, now: now), null);
  });

  test('without the seconds, the timestamp is used', () {
    final start = pickupWaitStartFrom(
        {'wait_started_at': '2026-12-25T20:00:00+00:00'}, now: now);
    expect(start!.toUtc(), DateTime.utc(2026, 12, 25, 20));
  });

  group('the screens count from it', () {
    final driver = File('lib/screens/driver/driver_trip_accept_screen.dart')
        .readAsStringSync();
    final rider =
        File('lib/screens/rider_confirm_pickup_screen.dart').readAsStringSync();

    test('driver: the nav bar and the lock-screen card share one start', () {
      expect(driver.contains(': _pickupWaitStart,'), isTrue,
          reason: 'the nav view gets the server-backed start');
      expect(driver.contains('final start = _pickupWaitStart;'), isTrue);
      expect(driver.contains('(_earlyWaitStart ?? _waitStartedAt)'), isFalse,
          reason: 'that pair is null on an on-demand ride: the nav view then '
              'counted from when it first showed the wait');
      expect(driver.contains('_applyWaitClock(t);'), isTrue);
    });

    test('driver: re-read after "Llegué" and on coming back to the app', () {
      expect('unawaited(_refreshWaitClock());'.allMatches(driver).length,
          greaterThanOrEqualTo(4));
    });

    test('rider: no counter that starts at 0 and adds 1 per tick', () {
      expect(rider.contains('_waitElapsedSec++'), isFalse);
      expect(rider.contains('pickupWaitElapsed('), isTrue);
      expect(rider.contains('pickupWaitStartFrom('), isTrue);
    });
  });
}
