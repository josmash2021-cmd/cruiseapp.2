import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Owner request 2026-10-30: bigger nav arrow; chase camera from the first
/// frame; the map turns smoothly (damped, no overshoot) like Google's
/// navigation while the arrow shows quick turns at once.
void main() {
  final nav = File('lib/screens/driver/driver_nav_view.dart')
      .readAsStringSync()
      .replaceAll('\r\n', '\n');

  test('the nav arrow is 20% bigger, overlay and native alike', () {
    expect(nav, contains('static const double _kNavArrowScale = 1.2;'));
    expect(nav,
        contains('const sz = GoldLocationDot.driverOverlaySize * _kNavArrowScale;'));
    expect(nav,
        contains('scale: GoldLocationDot.driverIconSize * _kNavArrowScale,'));
  });

  // Owner 2026-11-02 ("que gire junto con la cámara… no modo resorte… no
  // que gire y se devuelva"): the 2026-10-30 spring kept the map ~1 s behind
  // the arrow, so at every turn the arrow swung on screen and swung back.
  test('the map turns WITH the arrow, frame for frame — no spring', () {
    expect(nav, contains('bearing: _followCamBearing(_arrowBearing),'));
    expect(nav, isNot(contains('_camBearingOmega')));
    final follow = nav.substring(nav.indexOf('double _followCamBearing(double bearing) {'));
    expect(follow.substring(0, 200), contains('_snapCamBearing(bearing);'),
        reason: 'camera = arrow: on screen the arrow always points up');
  });

  test('the arrow heading is continuous through corners, held when stopped', () {
    final aim = nav.substring(nav.indexOf('double? _navAimBearing(LatLng onLine) {'));
    final body = aim.substring(0, 400);
    // Owner 2026-12-15 ("la cámara no gira fluido si va girando el
    // conductor"): under 2 m/s this handed the heading to the road lock —
    // the RAW segment, which flips by the whole turn at its vertex — and a
    // slow corner whipped the camera at 120°/s; parked at a light it
    // drifted ~15°. On the line the follower's curve now speaks at every
    // speed: it only moves (and turns) when the car does, so it cannot
    // pre-rotate a car waiting at a light (test/nav_turn_smoothness_test).
    expect(body, isNot(contains('_speedMps')),
        reason: 'no speed gate back to the raw road lock');
    expect(body, contains('return _roadLockBearing;'),
        reason: 'off the line / before the follower has a fix');
    // Owner 2026-12-14 (drawing 6dK7Fr3QhmqTdpcF6dg4Yg, "la flecha apunta
    // según la curva por donde va"): the 2026-12-12 chord to 2 s ahead
    // pointed down the new street ~15 m before the corner while the arrow
    // still moved along the old one — it slid sideways. The heading is now
    // the tangent of the follower's rounded path under the arrow.
    expect(body, contains('return _follower.bearing;'));
    expect(body, isNot(contains('pointAlong')));
    expect(nav, isNot(contains('_kAimMaxDegPerSec')));
    expect(nav, isNot(contains('double _slewAim(')));
    // A change of source (curve / road lock / car off the line) glides at
    // a capped rate: a slew limit, not a spring — never overshoots.
    expect(nav, contains('static const double _kHeadingMaxDegPerSec = 120;'));
    final step = nav.substring(nav.indexOf('void _stepArrowHeading() {'));
    expect(step.substring(0, 1200), contains('diff.clamp(-step, step)'),
        reason: 'a slew limit, not a spring: it never overshoots or turns back');
    expect(step.substring(0, 1200),
        contains('_followerSteers = onLine && _speedMps > 0;'),
        reason: 'the curve steers whenever the car moves on the line; '
            'stopped, the dot — aimed at that same curve — holds');
    expect(nav.replaceAll('\r\n', '\n'), contains('bearing: onRoute\n            ? _navAimBearing(display)\n            : (_offRouteDetached ? course : measuredCourseDeg(pos)),'),
        reason: 'the 1 Hz fix and the per-frame tick feed the SAME heading — '
            'two sources tugging is a swing-and-back of its own');
  });

  test('a turn the car stops in the middle of still finishes', () {
    expect(nav, contains('_ensureCamSettle();'));
    expect(nav, contains('_camSettleTicker?.dispose();'));
    expect(nav, contains('_camSettleTicker?.stop();'));
  });

  test('opening the nav snaps the chase pose, arrow straight up', () {
    final snap = nav.substring(nav.indexOf('  void _snapToChasePose() {'));
    expect(snap.substring(0, 900), contains('_snapCamBearing(_arrowBearing);'));
    expect(nav, contains('_CamState _camState = _CamState.following;'));
    expect(nav, contains('bool _overview = false;'));
  });

  test('the nav always opens the arrow at full size', () {
    expect(nav, contains(
        'GoldLocationDot.animateOfferMarkerScale(this, 1.0, durationMs: 0);'));
  });

  // Review 2026-10-30.
  test('recenter ends with the camera on the arrow; tunnel keys on usable fixes', () {
    expect(nav, contains('if (to == _CamState.following) _snapCamBearing(_arrowBearing);'));
    expect(nav, contains('final last = _lastUsableFixAt ?? _lastGpsFixAt;'));
    final gate = nav.indexOf('if (pos.accuracy > 30) {');
    expect(gate, isNonNegative);
    final usable = nav.indexOf('_lastUsableFixAt = DateTime.now();');
    expect(usable, greaterThan(gate), reason: 'only fixes past the 30 m gate');
  });
}
