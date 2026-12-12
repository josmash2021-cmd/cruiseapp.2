import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Owner 2026-11-03 (drawing J6zTb8hfeKDqfFbzpx5jXb), changed 2026-12-11:
/// the rider's map has ONE button, the arrow, that appears only once the
/// rider moved the map and puts the whole route back in view. The route is
/// always framed above the resting sheet; the old "Show route" pill is gone.
void main() {
  String read(String p) =>
      File(p).readAsStringSync().replaceAll('\r\n', '\n');
  final ind = read('lib/widgets/tracking/trip_phase_indicator.dart');
  final modes = read('lib/widgets/tracking/tracking_camera_modes.dart');
  final screen = read('lib/screens/rider_tracking_screen.dart');
  final view = read('lib/widgets/tracking/tracking_map_view.dart');

  // Owner 2026-12-11: "esto debe aparecer si mueven el mapa ya que esto es
  // para centrar la ruta y verla completa" — ONE button, the arrow, only
  // after the rider moved the map; a tap frames the whole route again (and
  // the button fades away). The zigzag and the follow chase are gone.
  test('the arrow shows only after the rider moved the map', () {
    expect(ind, contains('final moved = _userControllingCamera;'));
    expect(ind, contains('ignoring: !moved,'));
    expect(ind, contains('opacity: moved ? 1 : 0,'));
    expect(ind, contains("key: const ValueKey('map-follow'),"));
    expect(ind, contains('onTap: () => _setCameraFollow(false),'));
    expect(ind, isNot(contains("ValueKey('map-full-route')")),
        reason: 'the zigzag button is gone');
    expect(ind, isNot(contains('_setCameraFollow(true)')),
        reason: 'the button frames the whole route, it does not chase');
    expect(modes, contains('_userControllingCamera = false;'),
        reason: 'tapping it hides it again');
    expect(screen, contains('bool _camFollow = false;'),
        reason: 'at rest the camera holds the whole route');
    expect(ind, isNot(contains('Widget _buildResumeButton()')),
        reason: 'the "Show route" pill is gone');
  });

  test('the buttons sit above the resting sheet, under the open one', () {
    final buttons = screen.indexOf('child: _buildMapButtons(),');
    final sheet = screen.indexOf("key: const ValueKey('rider-trip-sheet'),");
    expect(buttons, isNonNegative);
    expect(sheet, greaterThan(buttons),
        reason: 'the open sheet and its blur cover the buttons');
    expect(screen, contains('bottom: _bottomCardHeight + 14,'));
  });

  test('"Seguir" frames what is left; "Ruta completa" the whole trip', () {
    expect(modes, contains('if (approach) ..._remainingRoutePts(),'));
    expect(modes, contains('..._remainingRoutePts(),'));
    expect(modes, contains('..._tripRoutePts,'));
    expect(modes, contains('cam.updateFollowFrame('));
    // While the driver comes the camera frames the approach by itself
    // (owner 2026-12-11): the button just hands it back.
    expect(modes, contains('if (!follow && !_approachFollows) _fitWholeTrip();'));
    // The route is framed above the resting sheet and clear of the buttons.
    expect(modes, contains('double get _frameBottomPad => _bottomCardHeight + 32;'));
    expect(modes, contains('rightPadding: kTrackFrameButtonsPad,'));
    expect(modes, contains('final pts = _wholeTripPoints();'));
    expect(view, contains('if (_camFollow && _phase != _TrackPhase.completed) {'));
    expect(modes, contains('List<LatLng> _remainingRoutePts()'),
        reason: 'what is LEFT of the leg, not the whole leg');
    expect(view, contains('_followCameraFrame();'));
  });

  // Owner 2026-11-03: "cuando el conductor llega aparece la pantalla que ya
  // existe, recuerda no la quites" — the arrival screen stays, OVER the sheet.
  test('the driver-arrived screen stays, above the new sheet', () {
    final sheet = screen.indexOf("key: const ValueKey('rider-trip-sheet'),");
    final arrival =
        screen.indexOf('if (_showPickupOverlay) _buildInlinePickupOverlay(),');
    expect(arrival, isNonNegative);
    expect(arrival, greaterThan(sheet));
    expect(screen, contains('child: RiderConfirmPickupScreen('));
  });

  test('the sheet reports its resting height to the framing', () {
    expect(screen,
        contains('if (!_searchingNewDriver && _sheetRestH > 0) return _sheetRestH;'));
  });
}
