"""The trip page's story (owner 2026-12-14, approved drawing of the modern
trip page): ONE timeline the stepper and the vertical "Línea de tiempo"
both read, the support chats around the trip, and the drivers who could
take a trip that has none.

Timeline — every step comes from the trip's own times first:

    requested   trips.created_at
    assigned    the claim row of a reservation / driver_assigned_at
    en_route    driver_assigned_at (a ride for now goes straight to it)
    arrived     trips.arrived_at
    started     trips.started_at
    completed   trips.completed_at   (cancelled: trips.updated_at)

Old rows have holes (#867/#868: moved from the panel before 2026-12-14,
arrived_at / started_at NULL). For those the server falls back to what it
logged when it happened: the rider's SMS / e-mail for that step (sms_log /
email_log, one row per trip and event) and, for the arrival, the driver's
"Wait started:" stamp in the notes (never for a reservation: that stamp is
the pickup time when he got there early). A step known to have happened
with no time anywhere comes back `done` with `at: null`; the panel then
uses the trip's Firestore mirror time (what the old stepper showed) — never
"pendiente" for a step that happened.

Chats — support_chats has no trip_id: a chat of the rider or the driver
counts when one of its messages falls between the trip's creation and
24 h after it ended. Count and status only; the text stays in Soporte.

Nobody's live position is returned here except drivers' (CLAUDE.md #67).
"""
from __future__ import annotations

import logging
import math
import re
from datetime import datetime, timedelta, timezone
from typing import Iterable, Optional

from sqlalchemy import and_, func, or_, select

logger = logging.getLogger(__name__)

STEPS = ("requested", "assigned", "en_route", "arrived", "started", "completed")
LABELS = {
    "requested": "Pedido",
    "assigned": "Conductor asignado",
    "en_route": "En camino",
    "arrived": "Llegó a la recogida",
    "started": "Empezó el viaje",
    "completed": "Terminó",
    "cancelled": "Cancelado",
}
_STAGE = {
    "requested": 0, "scheduled": 0, "searching": 0,
    "scheduled_accepted": 1, "scheduled_active": 1, "accepted": 1, "driver_assigned": 1,
    "driver_en_route": 2, "en_route": 2,
    "arrived": 3, "driver_arrived": 3,
    "in_trip": 4, "in_progress": 4, "on_trip": 4,
    "completed": 5,
}
_CANCELLED = ("cancelled", "canceled")
# Offer rows that reached the driver's phone (the dispatch ring).
_RANG = ("pending", "accepted", "rejected", "expired", "reassigned")
# What the server logged when a step happened (sms_log / email_log rows).
_LOGGED_STEP = {
    "driver_assigned": "assigned",
    "driver_en_route": "en_route",
    "driver_arrived": "arrived",
    "trip_completed": "completed",
}
# The panel's own actions on a trip (utils.security._security_audit_log).
_AUDIT_EVENTS = ("ADMIN_TRIP_CREATED", "ADMIN_TRIP_CANCELLED")
_WAIT_NOTE = re.compile(r"Wait started:\s*(\S+)")
_CHAT_AFTER = timedelta(hours=24)
_CHATS_MAX = 8
_USER_ROLES = ("rider", "driver", "user")
_PERSON_PHASES = ("dispatch_takeover", "escalated")


def _aware(dt: Optional[datetime]) -> Optional[datetime]:
    if dt is None:
        return None
    return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)


def _iso(dt: Optional[datetime]) -> Optional[str]:
    dt = _aware(dt)
    return dt.isoformat() if dt else None


def stage_of(status: Optional[str]) -> int:
    """0..5 along STEPS; -1 = cancelled."""
    s = (status or "").strip().lower()
    if s in _CANCELLED:
        return -1
    return _STAGE.get(s, 0)


def short_name(first: Optional[str], last: Optional[str]) -> str:
    first = (first or "").strip()
    last = (last or "").strip()
    if not first:
        return ""
    return f"{first} {last[0].upper()}." if last else first


def _secs(a: Optional[datetime], b: Optional[datetime]) -> Optional[int]:
    a, b = _aware(a), _aware(b)
    if a is None or b is None:
        return None
    s = (b - a).total_seconds()
    return int(round(s)) if s >= 0 else None


def wait_note_at(notes: Optional[str]) -> Optional[datetime]:
    """The driver's "Wait started: <iso>" stamp in the trip notes."""
    m = _WAIT_NOTE.search(notes or "")
    if not m:
        return None
    try:
        return _aware(datetime.fromisoformat(m.group(1)))
    except ValueError:
        return None


def build_events(trip, *, reservation: bool, taken_at: Optional[datetime],
                 accepted_offer_at: Optional[datetime] = None,
                 offered_drivers: int = 0,
                 logged: Optional[dict] = None,
                 panel_created: bool = False,
                 panel_cancelled: bool = False,
                 origin: Optional[str] = None,
                 driver_short: str = "") -> dict:
    """The trip's steps, in order, with when each happened and where that
    time came from (`src`: trip | claim | sms | note | None).

    Pure: everything it needs is passed in (load_story reads it)."""
    logged = logged or {}
    status = (trip.status or "").strip().lower()
    stage = stage_of(status)
    cancelled = stage == -1
    created = _aware(trip.created_at)
    assigned_col = _aware(trip.driver_assigned_at)
    taken = _aware(taken_at)

    times: dict[str, tuple[Optional[datetime], Optional[str]]] = {}
    times["requested"] = (created, "trip" if created else None)
    if taken is not None:
        times["assigned"] = (taken, "claim" if reservation and taken != assigned_col else "trip")
    else:
        times["assigned"] = (logged.get("assigned"), "sms" if logged.get("assigned") else None)
    # A ride for now goes straight to driver_en_route when he accepts; a
    # reservation starts the drive later (its offer to leave), which is when
    # driver_assigned_at is stamped (not at the claim).
    if trip.driver_id or assigned_col is not None:
        if not reservation:
            en_route = assigned_col or taken
        elif assigned_col is not None and (taken is None or (assigned_col - taken).total_seconds() > 5):
            en_route = assigned_col
        else:
            en_route = None
    else:
        en_route = None
    if en_route is not None:
        times["en_route"] = (en_route, "trip")
    else:
        got = logged.get("en_route")
        times["en_route"] = (got, "sms" if got else None)
    arrived = _aware(trip.arrived_at)
    if arrived is not None:
        times["arrived"] = (arrived, "trip")
    elif logged.get("arrived") is not None:
        times["arrived"] = (logged["arrived"], "sms")
    elif not reservation and wait_note_at(trip.notes) is not None:
        times["arrived"] = (wait_note_at(trip.notes), "note")
    else:
        times["arrived"] = (None, None)
    started = _aware(trip.started_at)
    times["started"] = (started, "trip" if started else None)
    completed = _aware(trip.completed_at)
    if completed is None and status == "completed" and logged.get("completed") is not None:
        times["completed"] = (logged["completed"], "sms")
    else:
        times["completed"] = (completed, "trip" if completed else None)

    if cancelled:
        # How far it got: the last step with a time (a later one proves the
        # earlier ones happened even without their own time).
        reached = max([i for i, k in enumerate(STEPS[:-1]) if times[k][0] is not None] or [0])
    else:
        reached = stage

    events = []
    for i, key in enumerate(STEPS):
        if cancelled and (i > reached or key == "completed"):
            continue
        at, src = times[key]
        done = i <= reached
        if not done:
            at, src = None, None
        ev = {"key": key, "label": LABELS[key], "at": _iso(at), "src": src, "done": done, "sub": None}
        if key == "requested":
            ev["sub"] = ("Creado en el panel" if panel_created else origin) or None
        elif key == "assigned" and done:
            secs = _secs(accepted_offer_at, at) if not reservation and accepted_offer_at else None
            who = driver_short or "El conductor"
            if secs is not None and secs <= 3600:
                ev["sub"] = f"{who} aceptó en {_short_secs(secs)}"
            elif reservation and src == "claim":
                ev["sub"] = f"{who} tomó la reserva"
            elif driver_short:
                ev["sub"] = driver_short
        events.append(ev)
    if cancelled:
        reason = (trip.cancel_reason or "").strip()
        sub = "Desde el panel" if panel_cancelled else None
        if reason:
            sub = f"{sub} · {reason}" if sub else reason
        events.append({"key": "cancelled", "label": LABELS["cancelled"],
                       "at": _iso(_aware(trip.updated_at)), "src": "trip",
                       "done": True, "sub": sub})

    def at_of(key):
        return times[key][0] if key in times else None

    end = _aware(trip.updated_at) if cancelled else at_of("completed")
    from utils.helpers import wait_clock_start
    wait_from = wait_clock_start(trip) if trip.arrived_at is not None else at_of("arrived")
    durations = {
        "to_accept_s": None if reservation else _secs(created, at_of("assigned")),
        "to_pickup_s": _secs(at_of("en_route"), at_of("arrived")),
        "waited_s": _secs(wait_from, at_of("started")),
        "ride_s": _secs(at_of("started"), at_of("completed")),
        "total_s": _secs(created, end),
    }
    return {"events": events, "durations": durations,
            "offers": {"drivers": int(offered_drivers or 0)}}


def _short_secs(s: int) -> str:
    if s < 60:
        return f"{s} s"
    m = int(round(s / 60))
    return f"{m} min"


async def load_story(db, trip, *, reservation: bool, taken_at: Optional[datetime],
                     rider_platform: Optional[str], guest: bool,
                     driver_short: str = "") -> dict:
    """Reads what build_events needs in four small queries (offers, the
    SMS / e-mail log, the panel's audit rows). A failure in any fallback
    source is logged and leaves that source out — never the page."""
    from models.database import AuditLog, DispatchOffer, EmailLog, SmsLog

    offered = 0
    accepted_offer_at = None
    try:
        rows = (await db.execute(
            select(DispatchOffer.driver_id, DispatchOffer.status, DispatchOffer.created_at)
            .where(DispatchOffer.trip_id == trip.id)
        )).all()
        offered = len({d for d, s, _ in rows if (s or "") in _RANG})
        if trip.driver_id:
            mine = [_aware(c) for d, s, c in rows
                    if d == trip.driver_id and s == "accepted" and c is not None]
            assigned = _aware(trip.driver_assigned_at)
            mine = [c for c in mine if assigned is None or c <= assigned]
            accepted_offer_at = max(mine) if mine else None
    except Exception as exc:  # noqa: BLE001
        logger.warning("[TripPage] offers of trip %s unavailable: %s", trip.id, exc)

    logged: dict[str, datetime] = {}
    try:
        for model in (SmsLog, EmailLog):
            for event, at in (await db.execute(
                select(model.event_type, model.created_at)
                .where(model.trip_id == trip.id, model.event_type.in_(list(_LOGGED_STEP)))
            )).all():
                key = _LOGGED_STEP.get(event)
                at = _aware(at)
                if key and at is not None and (key not in logged or at < logged[key]):
                    logged[key] = at
    except Exception as exc:  # noqa: BLE001
        logger.warning("[TripPage] message log of trip %s unavailable: %s", trip.id, exc)

    panel_created = panel_cancelled = False
    try:
        since = (_aware(trip.created_at) or datetime.now(timezone.utc)) - timedelta(minutes=5)
        tag = f"trip_id={trip.id}"
        for (event,) in (await db.execute(
            select(AuditLog.event).where(
                AuditLog.event.in_(_AUDIT_EVENTS), AuditLog.ts >= since,
                or_(AuditLog.details == tag, AuditLog.details.like(f"{tag} %")))
        )).all():
            panel_created = panel_created or event == "ADMIN_TRIP_CREATED"
            panel_cancelled = panel_cancelled or event == "ADMIN_TRIP_CANCELLED"
    except Exception as exc:  # noqa: BLE001
        logger.warning("[TripPage] audit rows of trip %s unavailable: %s", trip.id, exc)

    if guest:
        origin = "Reserva web" if reservation else "Desde la web"
    elif rider_platform == "ios":
        origin = "Desde la app · iPhone"
    elif rider_platform == "android":
        origin = "Desde la app · Android"
    elif rider_platform == "web":
        origin = "Desde la web"
    else:
        origin = "Desde la app"
    return build_events(trip, reservation=reservation, taken_at=taken_at,
                        accepted_offer_at=accepted_offer_at, offered_drivers=offered,
                        logged=logged, panel_created=panel_created,
                        panel_cancelled=panel_cancelled, origin=origin,
                        driver_short=driver_short)


def _with_person(chat) -> bool:
    from services import support_persona
    return bool((chat.bot_phase or "") in _PERSON_PHASES or chat.needs_escalation
                or chat.supervisor_connected or support_persona.is_takeover(chat.dispatch_persona))


async def trip_chats(db, trip, people: dict[int, str]) -> list[dict]:
    """Support chats of the trip's rider and driver with a message between
    the trip's creation and 24 h after it ended. `people` = {user_id: role}
    (never the shared web-booking user). Three queries for any number."""
    from models.database import SupportChat, SupportMessage
    from services import support_meta, support_persona

    ids = [u for u in people if u]
    if not ids:
        return []
    start = _aware(trip.created_at) or datetime.now(timezone.utc)
    ended = _aware(trip.completed_at) or (
        _aware(trip.updated_at) if stage_of(trip.status) == -1 else None)
    end = (ended + _CHAT_AFTER) if ended else datetime.now(timezone.utc) + timedelta(minutes=1)
    chat_ids = select(SupportChat.id).where(SupportChat.user_id.in_(ids))
    counts = (await db.execute(
        select(SupportMessage.chat_id, func.count(SupportMessage.id),
               func.min(SupportMessage.created_at), func.max(SupportMessage.created_at))
        .where(SupportMessage.chat_id.in_(chat_ids),
               SupportMessage.created_at >= start, SupportMessage.created_at <= end)
        .group_by(SupportMessage.chat_id)
    )).all()
    if not counts:
        return []
    window = {cid: (int(n), _aware(first), _aware(last)) for cid, n, first, last in counts}
    chats = (await db.execute(
        select(SupportChat).where(SupportChat.id.in_(list(window)))
    )).scalars().all()
    # Who wrote last, to tell "espera" (the person is waiting for support).
    last_ids = select(func.max(SupportMessage.id)).where(
        SupportMessage.chat_id.in_(list(window))).group_by(SupportMessage.chat_id)
    last_role = {cid: role for cid, role in (await db.execute(
        select(SupportMessage.chat_id, SupportMessage.sender_role)
        .where(SupportMessage.id.in_(last_ids))
    )).all()}
    meta = await support_meta.metas(db, list(window))
    out = []
    for chat in chats:
        n, first, last = window[chat.id]
        closed = (chat.status or "open") == "closed"
        person = _with_person(chat)
        closed_by = (meta.get(chat.id) or {}).get("closed_by") if closed else None
        if closed:
            state = "resolved" if closed_by == "support" else "closed"
        elif person and last_role.get(chat.id) in _USER_ROLES:
            state = "waiting"
        elif person:
            state = "person"
        else:
            state = "robot"
        robot = (chat.agent_name or "").strip()
        out.append({
            "id": chat.id,
            "user_id": chat.user_id,
            "role": people.get(chat.user_id) or "rider",
            "status": chat.status or "open",
            "state": state,
            "with": (support_persona.label(chat, "es") if person and chat.dispatch_persona
                     else "una persona" if person
                     else f"{robot} (robot)" if robot else "el robot"),
            "messages": n,
            "first_at": _iso(first),
            "last_at": _iso(last),
        })
    out.sort(key=lambda c: c["last_at"] or "", reverse=True)
    return out[:_CHATS_MAX]


def _km(a_lat, a_lng, b_lat, b_lng) -> float:
    la1, la2 = math.radians(float(a_lat)), math.radians(float(b_lat))
    dla, dln = la2 - la1, math.radians(float(b_lng) - float(a_lng))
    x = math.sin(dla / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin(dln / 2) ** 2
    return 2 * 6371.0 * math.asin(min(1.0, math.sqrt(x)))


async def drivers_near(db, trip, *, market: Optional[str]) -> Optional[dict]:
    """Free online drivers whose car can take this trip near its pickup —
    the Viajes board's rule (admin_trips_board: same reach, same tier
    filter, same freshness) — and the closest one's minutes by the streets
    (OSRM, cached). None when the pickup has no point."""
    from models.database import Trip, User, Vehicle
    from routers.admin_home import _etas
    from routers.admin_trips_board import _NEAR_KM, _NEAR_KM_DEFAULT, _ON_THE_WAY, _STALE_DRIVER_S
    from services import vehicle_tiers
    from utils.helpers import ACTIVE_ACCOUNT_STATUSES

    try:
        plat, plng = float(trip.pickup_lat), float(trip.pickup_lng)
    except (TypeError, ValueError):
        return None
    if abs(plat) > 90 or abs(plng) > 180 or (plat == 0 and plng == 0):
        return None
    now = datetime.now(timezone.utc)
    reach = _NEAR_KM.get(market or "", _NEAR_KM_DEFAULT)
    dlat = reach / 111.0
    dlng = reach / (111.0 * max(0.2, math.cos(math.radians(plat))))
    ok_tiers = {vehicle_tiers.normalize_tier(x) for x in vehicle_tiers.eligible_tiers(trip.vehicle_type)}
    busy = select(Trip.driver_id).where(Trip.status.in_(_ON_THE_WAY), Trip.driver_id.isnot(None))
    close = []
    seen: set[int] = set()
    for u, v in (await db.execute(
        select(User, Vehicle).join(
            Vehicle, and_(Vehicle.user_id == User.id, Vehicle.is_active.is_(True)),
        ).where(User.role == "driver", User.is_online.is_(True),
                User.status.in_(ACTIVE_ACCOUNT_STATUSES),
                User.lat.between(plat - dlat, plat + dlat),
                User.lng.between(plng - dlng, plng + dlng),
                User.last_active_at >= now - timedelta(seconds=_STALE_DRIVER_S),
                User.id.notin_(busy))
    )).all():
        if u.id in seen or vehicle_tiers.normalize_tier(v.vehicle_type) not in ok_tiers:
            continue
        seen.add(u.id)
        d = _km(u.lat, u.lng, plat, plng)
        if d <= reach:
            close.append((d, u))
    close.sort(key=lambda x: x[0])
    out = {"count": len(close), "eta_min": None,
           "tier": vehicle_tiers.normalize_tier(trip.vehicle_type)}
    if close:
        u = close[0][1]
        etas = await _etas([(trip.id, "near", (u.lat, u.lng), (plat, plng))])
        out["eta_min"] = etas.get((trip.id, "near"))
    return out


def chat_people(rider_id: Optional[int], driver_id: Optional[int]) -> dict[int, str]:
    people: dict[int, str] = {}
    if rider_id:
        people[rider_id] = "rider"
    if driver_id:
        people[driver_id] = "driver"
    return people

