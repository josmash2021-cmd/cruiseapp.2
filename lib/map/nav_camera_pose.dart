import 'dart:math' as math;

/// Where the navigation camera wants to be: one rule for every moment of
/// the drive, so it glides between poses and never cuts (owner 2026-12-25,
/// drawing https://claude.ai/artifact/SP67Zmu6Kvx4Q6XE6Ni9bT, "las
/// inclinaciones de la cámara… me gusta").
///
/// | moment                    | zoom  | pitch |
/// |---------------------------|-------|-------|
/// | driving, city pace        | 17.3  | 52°   |
/// | long straight, no turns   | 16.6  | 52°   |
/// | highway, fast             | 16.3  | 60°   |
/// | stopped or crawling       | 17.9  | 45°   |
/// | coming up to a turn       | 18.15 | 18°   |
/// | arriving at the drop-off  | 18.45 | 12°   |
///
/// This is only the TARGET. The view eases toward it (a spring on the zoom
/// and on the pitch), which is what makes the changes smooth.
class NavCameraPose {
  const NavCameraPose(this.zoom, this.pitch);

  final double zoom;
  final double pitch;

  static const double cityZoom = 17.3;
  static const double cityPitch = 52;
  static const double farZoom = 16.6;
  static const double highwayZoom = 16.3;
  static const double highwayPitch = 60;
  static const double stoppedZoom = 17.9;
  static const double stoppedPitch = 45;
  static const double turnZoom = 18.15;
  static const double turnPitch = 18;
  static const double arriveZoom = 18.45;
  static const double arrivePitch = 12;

  /// Maneuvers that get the junction view. A fork, an off-ramp, a merge or
  /// a road that only changes name are taken at speed: the camera stays
  /// behind the car there, as Google's does.
  static bool isTurn(String maneuverType) =>
      maneuverType == 'turn' ||
      maneuverType == 'end of road' ||
      maneuverType == 'roundabout' ||
      maneuverType == 'rotary' ||
      maneuverType == 'roundabout turn';

  static double _smooth(double x) {
    final t = x.clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// [speedMps] the car's speed; [toManeuverM] metres to the next maneuver
  /// (null when there is none); [maneuverIsTurn] see [isTurn]; [toDestM]
  /// metres left to the drop-off along the route, null on a leg that does
  /// not end the ride (the pickup and the stop have their own top-down
  /// stage in the view).
  static NavCameraPose of({
    required double speedMps,
    double? toManeuverM,
    bool maneuverIsTurn = false,
    double? toDestM,
  }) {
    final v = speedMps.isFinite ? math.max(0.0, speedMps) : 0.0;
    // 38 mph → 56 mph: the highway pose comes in.
    final hw = _smooth((v - 17.0) / 8.0);
    // Under ~9 mph: the stopped pose.
    final slow = 1 - _smooth(v / 4.0);
    // Nothing to do for more than ~600 m: look farther down the street.
    final d = toManeuverM;
    final far = d == null
        ? 0.0
        : _smooth((d - 600) / 700) * (1 - hw) * (1 - slow);
    var zoom = cityZoom +
        (highwayZoom - cityZoom) * hw +
        (stoppedZoom - cityZoom) * slow +
        (farZoom - cityZoom) * far;
    var pitch = cityPitch +
        (highwayPitch - cityPitch) * hw +
        (stoppedPitch - cityPitch) * slow;
    // The turn: from 95 m out it comes in, by 40 m it is all the way.
    if (maneuverIsTurn && d != null && d >= 0) {
      final a = _smooth((95 - d) / 55);
      zoom += (turnZoom - zoom) * a;
      pitch += (turnPitch - pitch) * a;
    }
    // The drop-off: from 130 m out, all the way by 40 m.
    if (toDestM != null && toDestM >= 0) {
      final b = _smooth((130 - toDestM) / 90);
      zoom += (arriveZoom - zoom) * b;
      pitch += (arrivePitch - pitch) * b;
    }
    return NavCameraPose(zoom, pitch);
  }
}
