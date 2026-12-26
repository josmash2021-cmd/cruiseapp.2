import 'package:cruise_app/map/nav_camera_pose.dart';
import 'package:flutter_test/flutter_test.dart';

/// The six camera poses of the navigation the owner approved on 2026-12-25
/// (drawing https://claude.ai/artifact/SP67Zmu6Kvx4Q6XE6Ni9bT).
void main() {
  const mph = 0.44704;

  test('driving at city pace: 52°, zoom 17.3', () {
    final p = NavCameraPose.of(speedMps: 30 * mph, toManeuverM: 300);
    expect(p.zoom, closeTo(17.3, 0.01));
    expect(p.pitch, closeTo(52, 0.1));
  });

  test('a long straight with the next turn far away: it zooms out', () {
    final p = NavCameraPose.of(
        speedMps: 30 * mph, toManeuverM: 2700, maneuverIsTurn: true);
    expect(p.zoom, closeTo(16.6, 0.01));
    expect(p.pitch, closeTo(52, 0.1));
  });

  test('highway speed: farther out and more tilted', () {
    final p = NavCameraPose.of(speedMps: 58 * mph, toManeuverM: 480);
    expect(p.zoom, closeTo(16.3, 0.01));
    expect(p.pitch, closeTo(60, 0.1));
  });

  test('stopped: closer, a little less tilted', () {
    final p = NavCameraPose.of(speedMps: 0, toManeuverM: 2700);
    expect(p.zoom, closeTo(17.9, 0.01));
    expect(p.pitch, closeTo(45, 0.1));
  });

  test('coming up to a turn: close and almost from above', () {
    final p = NavCameraPose.of(
        speedMps: 12 * mph, toManeuverM: 34, maneuverIsTurn: true);
    expect(p.zoom, closeTo(18.15, 0.01));
    expect(p.pitch, closeTo(18, 0.1));
  });

  test('a fork or an exit never gets the junction view', () {
    expect(NavCameraPose.isTurn('fork'), isFalse);
    expect(NavCameraPose.isTurn('off ramp'), isFalse);
    expect(NavCameraPose.isTurn('new name'), isFalse);
    expect(NavCameraPose.isTurn('turn'), isTrue);
    expect(NavCameraPose.isTurn('end of road'), isTrue);
    final p = NavCameraPose.of(speedMps: 45 * mph, toManeuverM: 30);
    expect(p.pitch, greaterThan(50));
  });

  test('arriving at the drop-off: nearly straight down, on the point', () {
    final p = NavCameraPose.of(speedMps: 9 * mph, toDestM: 17);
    expect(p.zoom, closeTo(18.45, 0.01));
    expect(p.pitch, closeTo(12, 0.1));
  });

  test('the turn view comes in gradually, never as a step', () {
    double? lastZ, lastP;
    for (var d = 140.0; d >= 20; d -= 1) {
      final p = NavCameraPose.of(
          speedMps: 25 * mph, toManeuverM: d, maneuverIsTurn: true);
      if (lastZ != null) {
        expect((p.zoom - lastZ).abs(), lessThan(0.04),
            reason: 'zoom jumped at $d m');
        expect((p.pitch - lastP!).abs(), lessThan(1.4),
            reason: 'pitch jumped at $d m');
      }
      lastZ = p.zoom;
      lastP = p.pitch;
    }
    final far = NavCameraPose.of(
        speedMps: 25 * mph, toManeuverM: 140, maneuverIsTurn: true);
    expect(far.pitch, closeTo(52, 0.1), reason: 'not started at 140 m');
  });

  test('speed changes blend, they do not switch', () {
    double? last;
    for (var v = 0.0; v <= 35; v += 0.25) {
      final p = NavCameraPose.of(speedMps: v, toManeuverM: 300);
      if (last != null) {
        expect((p.zoom - last).abs(), lessThan(0.06), reason: 'at $v m/s');
      }
      last = p.zoom;
    }
  });

  test('a bad speed reading is treated as stopped, not as a crash', () {
    final p = NavCameraPose.of(speedMps: double.nan);
    expect(p.zoom.isFinite && p.pitch.isFinite, isTrue);
  });
}
