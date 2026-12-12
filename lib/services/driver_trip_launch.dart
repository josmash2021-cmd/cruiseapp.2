/// One opener per directly-assigned trip (CLAUDE.md rule #12).
///
/// A trip the server hands straight to the driver (reservation confirm /
/// fallback, push `driver_assigned`) has two openers that can fire at the
/// same moment: the tap on the push (main.dart `_handleDriverAssigned`) and
/// the online map's own check on resume / foreground push
/// (`_checkDirectlyAssignedTrip`). Each one calls [claim] right before
/// pushing [DriverTripAcceptScreen]; only the first wins, so the driver never
/// gets a second trip screen on top of the first.
class DriverTripLaunch {
  DriverTripLaunch._();

  /// How long a claim holds. Long enough to cover the race between the
  /// push tap and the resume check; short enough that a later legitimate
  /// re-open (the driver backed out of the trip screen) is not blocked.
  static const Duration _hold = Duration(seconds: 60);

  static final Map<int, DateTime> _claimedAt = {};

  /// True the first time per [tripId] within 60 s, false afterwards.
  static bool claim(int tripId) {
    final now = DateTime.now();
    _claimedAt.removeWhere((_, at) => now.difference(at) >= _hold);
    if (_claimedAt.containsKey(tripId)) return false;
    _claimedAt[tripId] = now;
    return true;
  }
}
