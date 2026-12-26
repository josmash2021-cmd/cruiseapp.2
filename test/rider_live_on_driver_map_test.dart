import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The driver sees the rider moving in real time while he drives to the
/// pickup and waits there (owner 2026-12-25: "revisa cuando el driver llegó
/// cómo ve al rider en tiempo real moviéndose").
///
/// The rider's fixes go rider app → Socket.IO `rider_location` → the trip
/// room → the driver's navigation. Two things made the pin go dead:
///  * a rider standing still sent nothing (the stream only reports
///    movement), and the driver's map reads 15 s of silence as "lost";
///  * the socket dropped itself every minute and did not re-join the trip
///    room (fixed in socket_service.dart, see socket tests).
void main() {
  String read(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');
  final rider = read('lib/widgets/tracking/tracking_map_view.dart');
  final nav = read('lib/screens/driver/driver_nav_view.dart');

  test('a rider standing still keeps telling the driver where she is', () {
    expect(rider.contains('class _RiderShareBeat'), isTrue);
    expect(rider.contains('Timer.periodic(const Duration(seconds: 5)'), isTrue,
        reason: 'well inside the 15 s the driver waits before "lost"');
    final i = rider.indexOf('beat.timer = Timer.periodic');
    final body = rider.substring(i, i + 900);
    expect(body.contains('capturedAtMs: beat.capturedAtMs'), isTrue,
        reason: 'the same capture time: "still there", not a new movement');
    expect(body.contains('_TrackPhase.arriving') &&
        body.contains('_TrackPhase.arrived'), isTrue,
        reason: 'on the way and while the driver waits, never after pickup');
    expect(body.contains('_stopRiderLocationSharing();'), isTrue);
  });

  test('the keep-alive stops with the sharing', () {
    final i = rider.indexOf('void _stopRiderLocationSharing() {');
    expect(rider.substring(i).contains("beat?.timer?.cancel();"),
        isTrue);
  });

  test('the driver side: every fix refreshes the pin and wakes its ticker',
      () {
    final i = nav.indexOf('void _listenRiderLocation() {');
    final body = nav.substring(i, i + 900);
    expect(body.contains('_riderFixAt = DateTime.now();'), isTrue);
    expect(body.contains('_wakeRiderTicker();'), isTrue);
    expect(body.contains("data['captured_at']"), isTrue);
  });

  test('the pin\'s ticker sleeps when idle and after the pickup', () {
    final i = nav.indexOf('void _onRiderTick(Duration elapsed) {');
    final body = nav.substring(i, i + 900);
    expect(body.contains('if (!widget.toPickup) {'), isTrue);
    expect(body.contains('_sleepRiderTicker();'), isTrue,
        reason: 'a ticker left running draws every frame for the whole trip');
    expect(body.contains('if (_riderIdleSec > 2) _sleepRiderTicker();'),
        isTrue);
  });
}
