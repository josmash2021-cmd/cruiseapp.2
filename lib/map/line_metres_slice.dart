import '../models/lat_lng.dart';
import 'nav_traffic.dart';

/// The part of [pts] between [from] and [to] metres along it ([cum] = the
/// metres to every vertex, [to] null = to the end): its two ends
/// interpolated on the line and every vertex strictly between them.
///
/// What a route preview hands NavTrafficLine as its `slice` — the coloured
/// traffic is cut from the very line that is drawn, so orange and red sit
/// exactly on it (the reservation's "Ver ruta", owner 2026-12-26: "el
/// tráfico en la línea de ruta debe verse en naranja y rojo").
///
/// Empty when the line has fewer than two points or [cum] does not match.
List<LatLng> sliceLineByMetres(
    List<LatLng> pts, List<double> cum, double from, double? to) {
  if (pts.length < 2 || cum.length != pts.length) return const [];
  final end = (to ?? cum.last).clamp(0.0, cum.last).toDouble();
  final start = from.clamp(0.0, end).toDouble();
  final out = <LatLng>[RouteCongestion.pointAt(pts, cum, start)];
  for (var i = 0; i < pts.length; i++) {
    if (cum[i] > start && cum[i] < end) out.add(pts[i]);
  }
  out.add(RouteCongestion.pointAt(pts, cum, end));
  return out;
}
