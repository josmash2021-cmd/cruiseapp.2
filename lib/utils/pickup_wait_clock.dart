import 'server_time.dart';

/// The pickup wait's clock, from the server (owner 2026-12-25: "cuando
/// cierran y abren la app o la colocan en segundo plano y vuelven se
/// reinicia el tiempo").
///
/// Every screen used to count from the moment IT first showed "arrived", so
/// a reopened app started a fresh 5:00 and a 1 Hz counter fell behind in the
/// background. The server times — and charges — the wait from one place: the
/// driver's arrival, never before a reservation's own pickup time. A trip
/// read (GET /trips/{id}) now carries that clock while the driver waits:
///
///  * `wait_elapsed_seconds` — how long the wait has run on the SERVER's
///    clock; negative while it has not started (the driver came early).
///  * `wait_started_at` — the same instant as a timestamp.
///
/// The start on THIS phone's clock is `now - elapsed`: right even when the
/// phone's clock is wrong. Null when the read carries no clock (not waiting
/// at the pickup, or a server that predates it).
DateTime? pickupWaitStartFrom(Map<String, dynamic> trip, {DateTime? now}) {
  final e = trip['wait_elapsed_seconds'];
  if (e is num) {
    return (now ?? DateTime.now()).subtract(Duration(seconds: e.round()));
  }
  return parseServerTime(trip['wait_started_at']);
}

/// Seconds of wait since [start], by the wall clock — never a counter that
/// stops while the app is in the background. 0 before [start].
int pickupWaitElapsed(DateTime start, {DateTime? now}) {
  final s = (now ?? DateTime.now()).difference(start).inSeconds;
  return s < 0 ? 0 : s;
}
