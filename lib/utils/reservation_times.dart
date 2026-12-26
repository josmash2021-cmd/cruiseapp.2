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

/// He can drop it with "Cancelar viaje" up to this long before the pickup.
const Duration kReservationCancelLead = Duration(hours: 1);
