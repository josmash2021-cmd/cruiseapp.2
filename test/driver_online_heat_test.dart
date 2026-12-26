import 'dart:io';

import 'package:cruise_app/screens/driver/driver_online_screen.dart'
    show driverSlowLoopValue;
import 'package:flutter_test/flutter_test.dart';

/// Heat on the driver's map (2026-12-25, "se calientan los teléfonos"): the
/// screen is on for a whole shift, most of it parked, and four things asked
/// for a frame on every vsync the whole time — the smooth ticker (which
/// never parked), the "searching" light, the sonar, and the GO button's
/// gloss + radar (running even with the button invisible). These pin what
/// replaced that. The map needs a live Mapbox surface, so the loop maths is
/// tested for real and the wiring at source level.
void main() {
  String read(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');
  final screen = read('lib/screens/driver/driver_online_screen.dart');
  final ctrl = read('lib/screens/driver/driver_online_controller.dart');
  final widgets = read('lib/screens/driver/driver_online_widgets.dart');
  String bodyOf(String src, String head, {int maxLen = 1500}) {
    final at = src.indexOf(head);
    expect(at, isNonNegative, reason: 'missing: $head');
    return src.substring(at, (at + maxLen).clamp(0, src.length));
  }

  int constOf(String name) {
    final m = RegExp('const int $name = (\\d+);').firstMatch(screen);
    expect(m, isNotNull, reason: name);
    return int.parse(m!.group(1)!);
  }

  group('the slowed loop is the same loop', () {
    test('a full period brings the value back; half a period is half a lap',
        () {
      var v = 0.25;
      for (var i = 0; i < 100; i++) {
        v = driverSlowLoopValue(v, 30, 3000);
      }
      expect(v, closeTo(0.25, 1e-9));
      expect(driverSlowLoopValue(0.0, 1500, 3000), closeTo(0.5, 1e-12));
      expect(driverSlowLoopValue(0.9, 600, 3000), closeTo(0.1, 1e-12));
    });

    test('it never leaves [0, 1) and a zero step changes nothing', () {
      var v = 0.0;
      for (var i = 0; i < 1000; i++) {
        v = driverSlowLoopValue(v, 33, 2600);
        expect(v, inInclusiveRange(0.0, 1.0));
        expect(v, lessThan(1.0));
      }
      expect(driverSlowLoopValue(0.4, 0, 3000), 0.4);
      expect(driverSlowLoopValue(0.4, 33, 0), 0.4);
    });

    test('thirty even frames a second on 60, 90 and 120 Hz screens', () {
      final gap = constOf('_kSlowLoopGapMs');
      for (final hz in [60, 90, 120]) {
        final vsync = 1000 / hz;
        // The next frame is the first vsync after the gap.
        final frameMs = (gap / vsync).ceil() * vsync;
        expect(frameMs, closeTo(1000 / 30, 0.01), reason: '$hz Hz');
        // …with room either side for a timer that fires a little off.
        final before = gap - (frameMs - vsync);
        final after = frameMs - gap;
        expect(before, greaterThan(2.5), reason: '$hz Hz');
        expect(after, greaterThan(2.5), reason: '$hz Hz');
      }
    });

    test('the step drives the controllers by value, on a one-tick Ticker',
        () {
      final step = bodyOf(screen, 'void _stepSlowLoops() {');
      expect(step, contains('_searchPulse.value = driverSlowLoopValue('));
      expect(step, contains('sonar.value = driverSlowLoopValue('));
      expect(step, contains('if (_searchPulseWanted)'));
      expect(step, contains('if (_sonarOn && sonar != null)'));
      // A Ticker, not a bare timer, produces the frame: silent while the
      // route is covered or the app is in the background.
      final arm = bodyOf(screen, 'void _armSlowLoop() {', maxLen: 600);
      expect(arm, contains('createTicker(_onSlowLoopFrame)'));
      final frame = bodyOf(screen, 'void _onSlowLoopFrame(Duration _) {',
          maxLen: 300);
      expect(frame.indexOf('_slowLoopTicker?.stop();'),
          lessThan(frame.indexOf('_stepSlowLoops();')));
      expect(frame, contains('_armSlowLoop();'));
    });
  });

  group('the "searching" light runs only online, searching, in front', () {
    test('one gate, and nothing starts it in initState any more', () {
      final want = bodyOf(screen, 'bool get _searchPulseWanted =>', maxLen: 200);
      expect(want, contains('_phase == _Phase.searching'));
      expect(want, contains('_driverOnline'));
      expect(want, contains('_appInForeground'));
      // The only repeat() of the pulse is inside its sync.
      expect('_searchPulse.repeat()'.allMatches(screen).length, 1);
      expect(ctrl, isNot(contains('_searchPulse.repeat()')));
      final sync = bodyOf(screen, 'void _syncSearchPulse() {', maxLen: 900);
      expect(sync, contains('if (_searchPulseWanted && !_loopsSlow)'));
      expect(sync, contains('_searchPulse.stop();'));
    });

    test('synced when the driver goes online / offline and on pause / resume',
        () {
      final enter = bodyOf(ctrl, 'Future<void> _enterOnlineMode(', maxLen: 2200);
      expect(enter, contains('_syncSearchPulse();'));
      expect(enter, contains('_syncGoClocks();'));
      final life = bodyOf(screen, 'void didChangeAppLifecycleState(',
          maxLen: 3600);
      final paused = life.substring(
          life.indexOf('AppLifecycleState.paused'),
          life.indexOf('AppLifecycleState.detached'));
      expect(paused, contains('_syncSearchPulse();'));
      expect(paused, contains('_syncGoClocks();'));
      expect(paused, contains('_syncDriverSonar();'));
      expect(paused, contains('_parkedWakeTimer?.cancel();'));
      final resumed = life.substring(life.indexOf('AppLifecycleState.resumed'));
      expect(resumed, contains('_setLoopsSlow(false);'));
      expect(resumed, contains('_syncSearchPulse();'));
      expect(resumed, contains('_wakeSmoothTicker();'));
    });

    test('and after every build, as the net for a path that forgets', () {
      final build = bodyOf(screen, 'Widget build(BuildContext context) {',
          maxLen: 300);
      expect(build, contains('_queueClockSync();'));
      final q = bodyOf(screen, 'void _queueClockSync() {', maxLen: 400);
      expect(q, contains('addPostFrameCallback'));
      expect(q, contains('_syncSearchPulse();'));
      expect(q, contains('_syncGoClocks();'));
      expect(q, isNot(contains('setState')));
    });
  });

  group('GO gloss and radar run only while something draws them', () {
    test('created stopped', () {
      for (final name in ['_goGlossCtrl', '_goRadarCtrl']) {
        final at = screen.indexOf('$name = AnimationController(');
        expect(at, isNonNegative);
        final decl = screen.substring(at, at + 160);
        expect(decl, isNot(contains('..repeat()')), reason: name);
      }
    });

    test('gloss = GO button on screen; radar = that or the red disc', () {
      final shown = bodyOf(screen, 'bool get _goButtonShown =>', maxLen: 320);
      for (final needle in [
        '!_driverOnline',
        '_phase == _Phase.searching',
        '_pendingOffers.isEmpty',
        '_previewingOffer == null',
        '_acceptedOverlay == null',
        '!_resvCardShown',
        '!_heatCardShown',
      ]) {
        expect(shown, contains(needle));
      }
      // The same conditions the button is mounted and hidden under.
      // (the reservation's live sheet takes the sheet's place too — owner
      // 2026-12-26)
      expect(shown, contains('!_resvLiveShown'));
      expect(
          screen.replaceAll(RegExp(r'\s+'), ' '),
          contains('hidden: _driverOnline || _resvCardShown || _resvLiveShown || '
              '_heatCardShown'));
      final disc = bodyOf(screen, 'bool get _goOfflineDiscShown =>', maxLen: 160);
      expect(disc, contains('_driverOnline'));
      expect(disc, contains('_panelFrac > 0.05'));
      expect(disc, contains('_goOfflineSheetOpen'));
      final sync = bodyOf(screen, 'void _syncGoClocks() {', maxLen: 700);
      expect(sync, contains('run(_goGlossCtrl, go);'));
      expect(sync, contains('run(_goRadarCtrl, radar);'));
      expect(sync, contains('_appInForeground'));
    });

    test('the go-offline sheet holds the radar while it is up', () {
      final sheet = bodyOf(widgets, 'void _showGoOfflineSheet() {',
          maxLen: 1400);
      expect(sheet.indexOf('_goOfflineSheetOpen = true;'),
          lessThan(sheet.indexOf('showModalBottomSheet(')));
      expect(widgets, contains('_goOfflineSheetOpen = false;'));
      // The red disc in the open panel shows under the same 5 % the sync
      // reads.
      expect(widgets, contains('if (t > 0.05)'));
    });
  });

  group('parked: the smooth tick sleeps, the loops slow down', () {
    test('only after ten quiet seconds, and only from the idle branch', () {
      expect(constOf('_kParkedSlowAfterMs'), inInclusiveRange(8000, 15000));
      expect(constOf('_kParkedWakeMs'), inInclusiveRange(100, 500));
      final tick = bodyOf(ctrl, 'void _onSmoothTick(Duration elapsed) {',
          maxLen: 5200);
      final idle = tick.indexOf('if (!needsFrames) {');
      final park = tick.indexOf('_parkSmoothTicker();');
      final ret = tick.indexOf('return;', park);
      final moving = tick.indexOf('if (_loopsSlow) _setLoopsSlow(false);');
      expect(idle, isNonNegative);
      expect(park, greaterThan(idle));
      expect(moving, greaterThan(ret),
          reason: 'anything to animate → full rate again, same frame');
      final branch = tick.substring(idle, ret);
      expect(branch, contains('nowMs0 - _stillSinceMs >= _kParkedSlowAfterMs'));
      expect(branch, contains('_setLoopsSlow(true);'));
      // The low-rate panel rebuild is still there (2 Hz).
      expect(branch, contains('nowMs0 - _lastUiRebuildMs >= 500'));
      // What counts as "something to animate" did not change.
      final needs = tick.substring(tick.indexOf('final needsFrames ='), idle);
      expect(needs, contains('frameMoved'));
      expect(needs, contains('headingTurning'));
      expect(needs, contains('!_zoomEaseDone'));
      expect(needs, contains('!_searchCamSpring.isSettled(_heading)'));
      expect(tick.substring(ret, moving), contains('_stillSinceMs = 0;'));
    });

    test('it looks again by itself, and a fix still wakes it at once', () {
      final park = bodyOf(screen, 'void _parkSmoothTicker() {', maxLen: 900);
      expect(park, contains('_smoothTicker?.stop();'));
      expect(park, contains('Duration(milliseconds: _kParkedWakeMs)'));
      expect(park, contains('_wakeSmoothTicker();'));
      final wake = bodyOf(screen, 'void _wakeSmoothTicker() {', maxLen: 300);
      expect(wake, contains('!_mapMounted'),
          reason: 'never against a map handed to another screen');
      expect(wake, contains('if (t != null && !t.isActive) t.start();'));
      // The fix path that restarts a stopped ticker is untouched.
      final move = bodyOf(ctrl, 'void _smoothMoveTo(', maxLen: 3400);
      expect(move, contains('if (!_mapMounted) return;'));
      expect(move, contains('_smoothTicker?.start();'));
    });

    test('rule 24: the 2 s watchdog still redraws the dot for a quiet ticker',
        () {
      final wd = bodyOf(ctrl, 'void _startDotWatchdog() {', maxLen: 2600);
      expect(wd, contains('Timer.periodic(const Duration(seconds: 2)'));
      expect(wd, contains('!_goldDot.isReady'));
      expect(wd, contains('_smoothTicker?.isTicking'));
    });

    test('the sonar keeps its gate; parked it is stepped, not stopped', () {
      final gate = bodyOf(ctrl, 'bool get _driverSonarActive', maxLen: 320);
      expect(gate, isNot(contains('_driverOnline')));
      final sync = bodyOf(ctrl, 'void _syncDriverSonar() {', maxLen: 1500);
      expect(sync, contains('} else if (_loopsSlow) {'));
      expect(sync, contains('if (!_loopsSlow) _driverSonarCtrl!.repeat();'));
      expect(sync, contains('_sonarOn = false;'));
      final slow = bodyOf(screen, 'void _syncSlowLoop() {', maxLen: 700);
      expect(slow, contains('_loopsSlow && (_searchPulseWanted || _sonarOn)'));
    });

    test('everything it started is cancelled with the screen', () {
      final d = bodyOf(screen, '_parkedWakeTimer?.cancel();\n    _slowLoopTimer?.cancel();',
          maxLen: 260);
      expect(d, contains('_slowLoopTicker?.dispose();'));
      expect(d, contains('_smoothTicker?.dispose();'));
    });
  });
}
