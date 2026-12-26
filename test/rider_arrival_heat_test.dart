import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Heat on "Llegó tu conductor" (2026-12-25): the compass rebuilt the whole
/// page on every 1.5° of a hand that never holds still, and a 12 s
/// controller on repeat drew a frame of the page on every vsync to move an
/// 11 px clock hand. Source guards — the page needs a live map and sensors.
void main() {
  final src = File('lib/screens/rider_confirm_pickup_screen.dart')
      .readAsStringSync()
      .replaceAll('\r\n', '\n');
  String bodyOf(String head, {int maxLen = 2500}) {
    final at = src.indexOf(head);
    expect(at, isNonNegative, reason: 'missing: $head');
    return src.substring(at, (at + maxLen).clamp(0, src.length));
  }

  group('the compass turns the needle, not the page', () {
    test('the heading is a notifier and the listener never calls setState',
        () {
      expect(src,
          contains('final ValueNotifier<double> _heading = ValueNotifier<double>(0);'));
      final listen = bodyOf('_compassSub = FlutterCompass.events?.listen(',
          maxLen: 320);
      expect(listen, contains('_heading.value = h;'));
      expect(listen, isNot(contains('setState')));
      // Same 1.5° floor as before.
      expect(listen, contains('(h - _heading.value).abs() > 1.5'));
    });

    test('only the arrow listens — still 120 ms, still the short way (#110)',
        () {
      final chip = bodyOf('Widget _buildFindChip(bool isFound) {', maxLen: 3600);
      final listen = chip.indexOf('ValueListenableBuilder<double>(');
      final rot = chip.indexOf('AnimatedRotation(');
      expect(listen, isNonNegative);
      expect(rot, greaterThan(listen));
      expect(chip, contains('valueListenable: _heading,'));
      expect(chip, contains('duration: const Duration(milliseconds: 120)'));
      expect(chip, contains('while (turns - _needleTurns > 0.5)'));
      expect(chip, contains('while (turns - _needleTurns < -0.5)'));
      expect(chip, contains('_needleTurns = turns;'));
      // The bearing to the driver is still read on every build of the chip.
      expect(chip, contains('(_bearingToDriver - heading) / 360.0'));
    });

    test('the notifier is disposed with the page', () {
      expect(bodyOf('void dispose() {', maxLen: 900),
          contains('_heading.dispose();'));
    });
  });

  group('no controller on repeat for the clock hand', () {
    test('the 12 s repeating controller is gone', () {
      expect(src, isNot(contains('_particleCtrl')));
      expect(RegExp(r'\.\.repeat\(').hasMatch(src), isFalse,
          reason: 'nothing on this page runs a frame on every vsync forever');
    });

    test('the hand still makes one turn every 2 s, in sub-pixel steps', () {
      expect(src, contains('static const int _kClockCycleMs = 12000;'));
      // The painter still multiplies the 0..1 phase by 6 → a turn per 2 s.
      expect(src, contains('handTurns: listenable.value * 6,'));
      final m = RegExp(r'static const int _kClockStepMs = (\d+);')
          .firstMatch(src);
      expect(m, isNotNull);
      final stepMs = int.parse(m!.group(1)!);
      // An 11 px icon: the hand is ~4 px long, its tip covers ~12.5 px/s.
      const tipPxPerSec = 2 * 3.1416 * 4 / 2;
      expect(tipPxPerSec * stepMs / 1000, lessThan(1.0),
          reason: 'each step moves the tip less than a pixel');
      expect(stepMs, greaterThanOrEqualTo(33),
          reason: 'and it is no longer a frame per vsync');
    });

    test('each step is one tick of a Ticker: silent while covered', () {
      final arm = bodyOf('void _armClock() {', maxLen: 420);
      expect(arm, contains('createTicker(_onClockFrame)'));
      final frame = bodyOf('void _onClockFrame(Duration _) {', maxLen: 320);
      expect(frame.indexOf('_clockTicker?.stop();'),
          lessThan(frame.indexOf('_clockPhase.value =')));
      expect(frame, contains('_armClock();'));
      expect(src, isNot(contains('Timer.periodic(\n        const Duration(milliseconds: _kClockStepMs)')));
    });

    test('the clock is stopped with the page', () {
      final d = bodyOf('void dispose() {', maxLen: 900);
      expect(d, contains('_stopClock();'));
      expect(d, contains('_clockTicker?.dispose();'));
      expect(d, contains('_clockPhase.dispose();'));
    });
  });

  group('app in the background', () {
    test('the page watches the lifecycle and stops watching', () {
      expect(src,
          contains('with TickerProviderStateMixin, WidgetsBindingObserver'));
      expect(bodyOf('void initState() {', maxLen: 200),
          contains('WidgetsBinding.instance.addObserver(this);'));
      expect(bodyOf('void dispose() {', maxLen: 200),
          contains('WidgetsBinding.instance.removeObserver(this);'));
    });

    test('paused: sensors and timers stop; the trip listener does not', () {
      final life = bodyOf('void didChangeAppLifecycleState(');
      final paused = life.substring(life.indexOf('AppLifecycleState.paused'));
      expect(paused, contains('_stopClock();'));
      expect(paused, contains('_waitTimer?.cancel();'));
      expect(paused, contains('_driverSampleTimer?.cancel();'));
      expect(paused, contains('_stopProximityWatch();'));
      expect(life, isNot(contains('_tripSub')),
          reason: 'start / cancel must still reach a locked phone');
      expect(life, isNot(contains('AppLifecycleState.inactive')));
      final stop = bodyOf('void _stopProximityWatch() {', maxLen: 300);
      expect(stop, contains('_compassSub?.cancel();'));
      expect(stop, contains('_riderGpsSub?.cancel();'));
    });

    test('resumed: everything back, the wait read from the clock at once',
        () {
      final life = bodyOf('void didChangeAppLifecycleState(');
      final resumed = life.substring(life.indexOf('AppLifecycleState.resumed'),
          life.indexOf('AppLifecycleState.paused'));
      expect(resumed, contains('_startClock();'));
      expect(resumed, contains('_startWaitTimer();'));
      expect(resumed, contains('_waitTick();'));
      expect(resumed, contains('_startProximityWatch();'));
      // Rule 149: the count is read from the clock, never added up.
      final tick = bodyOf('void _waitTick() {', maxLen: 500);
      expect(tick, contains('pickupWaitElapsed('));
      expect(tick, isNot(contains('_waitElapsedSec++')));
      // Starting the watch again never leaves two listeners on a sensor.
      final start = bodyOf('void _startProximityWatch() {', maxLen: 700);
      expect(start.indexOf('_stopProximityWatch();'),
          lessThan(start.indexOf('FlutterCompass.events?.listen(')));
    });
  });
}
