import 'package:geolocator/geolocator.dart';

import '../models/lat_lng.dart';
import '../utils/route_splice.dart';

/// When the navigation arrow lets go of the route line (owner 2026-12-11,
/// "como debería redireccionar ya que al parecer se tarda").
///
/// The arrow rides the NEAREST point of the route. A driver who goes
/// straight past a turn is still "nearest" to the corner, so the arrow sat
/// pinned there — turning down the street he did not take, the camera with
/// it — until the new route landed 3-4 s later. These rules say when the
/// car is plainly on another street: far enough from the line AND moving a
/// way the route does not go there. GPS wander beside a straight road keeps
/// the road's own course, so it never qualifies.
class NavOffRoute {
  NavOffRoute._();

  /// Off the line by at least this much…
  static const double detachM = 18.0;

  /// …with its course at least this far from the way the route runs…
  static const double courseDeg = 30.0;

  /// …while really moving, on a fix that says it is good.
  static const double minSpeedMps = 3.0;
  static const double maxAccuracyM = 20.0;

  /// Back within this of the line, going its way = riding it again.
  static const double reattachM = 10.0;

  /// How far ahead along the route its direction is read: at a corner that
  /// is already the new street — exactly what a car that went straight
  /// past it disagrees with.
  static const double wayAheadM = 15.0;

  static double angleBetween(double a, double b) {
    final d = ((a - b) % 360 + 360) % 360;
    return d > 180 ? 360 - d : d;
  }

  /// Which way [route] runs at [onLine] (a point on it): the chord to
  /// [wayAheadM] further along. Null when the route ends there.
  static double? routeWayAt(List<LatLng> route, LatLng onLine) {
    if (route.length < 2) return null;
    final step = RouteSplice.pointAlong(route, onLine, wayAheadM);
    if (step == null || RouteSplice.haversineM(onLine, step.$1) < 3) {
      return null;
    }
    return (Geolocator.bearingBetween(onLine.latitude, onLine.longitude,
                step.$1.latitude, step.$1.longitude) +
            360) %
        360;
  }

  /// The car's [course] agrees with the route's [way] (or one of them is
  /// unknown — then nothing can be said against the line).
  static bool sameWay(double? course, double? way) =>
      course == null || way == null || angleBetween(course, way) < courseDeg;

  /// True = the car left the route: the arrow follows the car and the
  /// reroute goes out now.
  static bool leftTheRoute({
    required double distM,
    required double? course,
    required double? way,
    required double speedMps,
    double? accuracyM,
  }) {
    if (distM < detachM || speedMps < minSpeedMps) return false;
    if (course == null || way == null || sameWay(course, way)) return false;
    final accKnown = accuracyM != null && accuracyM.isFinite && accuracyM > 0;
    return !(accKnown && accuracyM > maxAccuracyM);
  }

  /// True = back on the line and going its way.
  static bool backOnRoute({
    required double distM,
    required double? course,
    required double? way,
  }) =>
      distM <= reattachM && sameWay(course, way);
}
