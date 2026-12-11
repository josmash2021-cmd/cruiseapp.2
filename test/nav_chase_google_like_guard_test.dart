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
    expect(nav, contains('bearing: _followCamBearing(_dot.bearing),'));
    expect(nav, isNot(contains('_camBearingOmega')));
    final follow = nav.substring(nav.indexOf('double _followCamBearing(double bearing) {'));
    expect(follow.substring(0, 200), contains('_snapCamBearing(bearing);'),
        reason: 'camera = arrow: on screen the arrow always points up');
  });

  test('the arrow heading is continuous through corners, frozen when slow', () {
    final aim = nav.substring(nav.indexOf('double? _navAimBearing(LatLng onLine) {'));
    final body = aim.substring(0, 700);
    expect(body, contains('_speedMps < 2.0) return _roadLockBearing;'),
        reason: 'no pre-rotation waiting at a light before a turn');
    expect(body, contains('RouteSplice.pointAlong(_routePts, onLine, ahead)'),
        reason: 'a chord to a point ahead along the line turns over the '
            'metres before a corner instead of jumping at the vertex');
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
    expect(snap.substring(0, 900), contains('_snapCamBearing(_dot.bearing);'));
    expect(nav, contains('_CamState _camState = _CamState.following;'));
    expect(nav, contains('bool _overview = false;'));
  });

  test('the nav always opens the arrow at full size', () {
    expect(nav, contains(
        'GoldLocationDot.animateOfferMarkerScale(this, 1.0, durationMs: 0);'));
  });

  // Review 2026-10-30.
  test('recenter ends with the camera on the arrow; tunnel keys on usable fixes', () {
    expect(nav, contains('if (to == _CamState.following) _snapCamBearing(_dot.bearing);'));
    expect(nav, contains('final last = _lastUsableFixAt ?? _lastGpsFixAt;'));
    final gate = nav.indexOf('if (pos.accuracy > 30) {');
    expect(gate, isNonNegative);
    final usable = nav.indexOf('_lastUsableFixAt = DateTime.now();');
    expect(usable, greaterThan(gate), reason: 'only fixes past the 30 m gate');
  });
}
