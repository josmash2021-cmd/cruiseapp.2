/// When things happen around a driver's reservation — "como Lyft" (owner
/// 2026-12-10). The server owns the rules (backend/main.py
/// RESERVATION_GO_ONLINE_LEAD_MIN, reservation_leave_lead; routers/scheduled.py
/// _require_cancel_notice_window); these only print them.
library;

/// He has to be online this long before the pickup, or the reservation goes
/// back to the board. The offer to leave comes when it is his time to go
/// (his drive + 10 min, 15 to 90 min before — owner 2026-12-26: always
/// guided to arrive 10 minutes early). A driver who is far has to be online
/// earlier than this: the screens read his real time from
/// `ReservationGuide` (lib/services/reservation_guide.dart), and this is
/// what they print until the server answers.
const Duration kReservationGoOnlineLead = Duration(minutes: 30);

/// The server's "go online" reminder: 15 min before that deadline, only to a
/// driver still offline.
const Duration kReservationReminderLead = Duration(minutes: 45);

/// "Cancelar viaje" with this much notice or more simply returns the
/// reservation to the board; inside it (owner 2026-12-26) he can still let
/// it go, and it is then no longer offered to him (routers/scheduled.py
/// CANCEL_NOTICE_MINUTES).
const Duration kReservationCancelLead = Duration(hours: 1);

/// The offer to leave comes inside this window before the pickup (the
/// server's RESERVATION_OFFER_EARLIEST_MIN / _LATEST_MIN, owner 2026-12-26);
/// what the screens print until the server answers with its own.
const Duration kReservationOfferEarliest = Duration(minutes: 90);
const Duration kReservationOfferLatest = Duration(minutes: 15);

/// The driver is always guided to arrive this early (owner 2026-12-26).
const Duration kReservationArriveEarly = Duration(minutes: 10);

/// Offline this close to the time he must be online by, the map's sheet
/// becomes "Conéctate para conservar tu reserva" — the moment the server's
/// own reminder goes out.
const Duration kReservationConnectAlertLead = Duration(minutes: 15);

/// Online this close to the pickup (and sooner once his drive is measured,
/// [kReservationLiveWindowMeasured]), the sheet becomes "Te avisamos para
/// salir a las…".
const Duration kReservationLiveWindow = Duration(minutes: 60);

/// The earliest offer (90 min) + the reminder's 15.
const Duration kReservationLiveWindowMeasured = Duration(minutes: 105);
