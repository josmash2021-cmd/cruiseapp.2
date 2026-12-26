"""Favorite drivers (owner 2026-12-26: "si el rider quiere guardarte como
conductor para los siguientes rides lo puede hacer e incluso le debe salir
por si quiere seleccionar el driver que marcó como favorito").

A rider saves a driver they completed a trip with (up to 10) and, when
RESERVING, may ask for that driver. The favorite is asked first: the
reservation is his alone for 30 minutes — never past the 2-hour mark before
the pickup — and then, or as soon as he says he cannot, it opens to everyone
exactly like any reservation (board, nearby push, the scheduler). With the
pickup under 2 hours away there is no exclusive wait: everyone hears at once
and he gets his own push. The rider pays the same; nothing promises that
driver will come.

No schema change. AppConfig rows (JSON):

  * rider_fav_drivers:{rider_id} = [{"driver_id": 7, "saved_at": iso}]
  * fav_intent:{rider_id}        = {"driver_id", "scheduled_at", "vehicle_type", "at"}
  * fav_request:{trip_id}        = {"driver_id", "rider_id", "until", "state", "at"[, "held"]}

The exclusivity itself is the mechanism the panel's "Ofrecer a un conductor"
already uses — trips.scheduled_target_driver_id: the board hides the trip
from everyone else, the claim refuses everyone else and the broadcast only
reaches him. The fav_request row is what was asked, until when, and what the
rider's page reads.

The creation race: the app sends the intent FIRST, then creates the
reservation through the usual endpoint (untouched). The broadcast that
creation fires adopts the intent before telling anybody; until it runs, the
board and the claim already honour the fresh intent (intent_holds /
adopt_under_lock). The 30 minutes end in the leader's once-a-minute
reservation loop (expire_due) — every worker reads the same rows and a
restart loses nothing.

Lock order: the trips row first (FOR UPDATE), then dispatch_offers.
"""
from __future__ import annotations

import asyncio
import json
import logging
from datetime import datetime, timedelta, timezone
from typing import Optional

from fastapi import HTTPException
from sqlalchemy import delete, func, select
from sqlalchemy.exc import IntegrityError

from models.database import AppConfig, DispatchOffer, SessionLocal, Trip, User, Vehicle
from services import vehicle_tiers
from services.fcm_service import _send_fcm_push_async
from services.reservation_claims import NOT_FOR_DRIVER
from utils.helpers import (
    ACTIVE_ACCOUNT_STATUSES, _resolve_rider_display, _safe_create_task,
    user_lang, vehicle_car_line,
)

MAX_FAVORITES = 10
WINDOW_MINUTES = 30
# Under this long before the pickup nobody waits on one driver.
NO_WAIT_UNDER_MINUTES = 120
# A window shorter than this is not worth a wait either.
MIN_WINDOW_MINUTES = 5
INTENT_FRESH_SECONDS = 180
INTENT_CLOCK_SKEW_SECONDS = 5
INTENT_SCHEDULE_TOLERANCE_SECONDS = 60

FAVORITE_DECLINED = "favorite_declined"

WAITING, OPEN, TAKEN, PASSED, DECLINED, CANCELLED = (
    "waiting", "open", "taken", "passed", "declined", "cancelled")

_FAVS = "rider_fav_drivers:"
_INTENT = "fav_intent:"
_REQUEST = "fav_request:"


# ── small helpers ────────────────────────────────────────────────────────

def _now() -> datetime:
    return datetime.now(timezone.utc)


def _aware(dt: Optional[datetime]) -> Optional[datetime]:
    """SQLite hands back naive datetimes, Postgres aware ones."""
    if dt is not None and dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt


def _iso(dt: Optional[datetime]) -> Optional[str]:
    dt = _aware(dt)
    return dt.astimezone(timezone.utc).isoformat() if dt is not None else None


def _parse(value) -> Optional[datetime]:
    if isinstance(value, datetime):
        return _aware(value)
    if not value or not isinstance(value, str):
        return None
    try:
        return _aware(datetime.fromisoformat(value.strip().replace("Z", "+00:00")))
    except ValueError:
        return None


def short_name(first: Optional[str], last: Optional[str]) -> str:
    """"Carlos M." — what the other side of a trip sees, never a last name."""
    first = (first or "").strip()
    last = (last or "").strip()
    if first and last:
        return f"{first} {last[0].upper()}."
    return first or (f"{last[0].upper()}." if last else "")


def _short_full(full: str) -> str:
    parts = (full or "").split()
    if not parts:
        return ""
    return short_name(parts[0], parts[-1] if len(parts) > 1 else "")


def is_eligible_driver(user) -> bool:
    """A driver a rider may keep and ask for: an active, approved driver
    account. Blocked, deactivated, deleted or no longer approved = gone from
    every list by himself."""
    if user is None or (user.role or "") != "driver":
        return False
    if (user.status or "active") not in ACTIVE_ACCOUNT_STATUSES:
        return False
    return (user.is_verified is True
            or (user.verification_status or "").strip().lower() == "approved")


async def _row(db, key: str, *, lock: bool = False):
    q = select(AppConfig).where(AppConfig.key == key)
    if lock:
        q = q.with_for_update()
    return (await db.execute(q)).scalar_one_or_none()


def _loads(raw, kind):
    try:
        data = json.loads(raw)
    except (TypeError, ValueError):
        return None
    return data if isinstance(data, kind) else None


async def _put(db, key: str, value, description: str) -> None:
    """Write a JSON row. Flushed: the session does not autoflush and the
    same request reads it back. The caller commits."""
    text = json.dumps(value, ensure_ascii=False)
    row = await _row(db, key)
    if row is None:
        db.add(AppConfig(key=key, value=text, description=description))
    else:
        row.value = text
    await db.flush()


async def _drop(db, key: str) -> None:
    await db.execute(delete(AppConfig).where(AppConfig.key == key))


# ── the car ──────────────────────────────────────────────────────────────

async def _cars(db, driver_ids) -> dict[int, Vehicle]:
    """The car each driver drives: the first active, non-archived one — the
    same car the reservations board judges him by."""
    ids = [int(d) for d in driver_ids if d]
    if not ids:
        return {}
    rows = (await db.execute(
        select(Vehicle).where(Vehicle.user_id.in_(ids), Vehicle.archived_at.is_(None))
        .order_by(Vehicle.is_active.desc(), Vehicle.created_at.asc(), Vehicle.id.asc())
    )).scalars().all()
    out: dict[int, Vehicle] = {}
    for v in rows:
        out.setdefault(v.user_id, v)
    return out


def _stored_tier(car) -> str:
    return ((getattr(car, "vehicle_type", None) or "standard")
            .strip().lower().replace(" ", "_").replace("-", "_"))


def car_can_take(car, tier: Optional[str]) -> bool:
    """The board's rule (GET /scheduled-trips/available): his active car's
    category serves the requested one. A car that passes it also passes the
    claim's rule, so "selectable" means he can see it AND take it."""
    if car is None or not car.is_active:
        return False
    return _stored_tier(car) in vehicle_tiers.eligible_tiers(vehicle_tiers.normalize_tier(tier))


async def _can_take_trip(db, driver_id: int, trip) -> bool:
    car = (await _cars(db, [driver_id])).get(driver_id)
    if car is None or not car.is_active:
        return False
    from services.reservation_all_tiers import is_open
    if await is_open(db, trip.id):
        return True
    return car_can_take(car, trip.vehicle_type)


def _driver_card(user, car, lang: str) -> dict:
    """What a rider sees of a driver: what the trip already shows. Never a
    phone, a last name or an e-mail."""
    return {
        "driver_id": user.id,
        "name": short_name(user.first_name, user.last_name),
        "first_name": (user.first_name or "").strip(),
        "photo_url": user.photo_url,
        "rating": (round(float(user.average_rating), 1)
                   if user.average_rating is not None else None),
        "car": vehicle_car_line(getattr(car, "make", None), getattr(car, "model", None),
                                getattr(car, "color", None), lang) if car is not None else "",
        "vehicle_make": getattr(car, "make", None),
        "vehicle_model": getattr(car, "model", None),
        "vehicle_color": getattr(car, "color", None),
        "vehicle_type": vehicle_tiers.normalize_tier(car.vehicle_type) if car is not None else None,
    }


# ── rides together ───────────────────────────────────────────────────────

async def _together(db, rider_id: int, driver_ids) -> dict[int, tuple[int, Optional[datetime]]]:
    """{driver_id: (completed trips with this rider, when the last ended)}."""
    ids = [int(d) for d in driver_ids if d]
    if not ids:
        return {}
    rows = (await db.execute(
        select(Trip.driver_id, func.count(Trip.id), func.max(Trip.completed_at))
        .where(Trip.rider_id == rider_id, Trip.driver_id.in_(ids), Trip.status == "completed")
        .group_by(Trip.driver_id)
    )).all()
    return {did: (int(n or 0), _aware(last)) for did, n, last in rows}


async def rides_together(db, rider_id: int, driver_id: int) -> int:
    return (await _together(db, rider_id, [driver_id])).get(driver_id, (0, None))[0]


# ── the list ─────────────────────────────────────────────────────────────

async def _stored(db, rider_id: int, *, lock: bool = False) -> list[dict]:
    row = await _row(db, f"{_FAVS}{int(rider_id)}", lock=lock)
    data = _loads(row.value, list) if row is not None else None
    out, seen = [], set()
    for item in data or []:
        try:
            did = int(item["driver_id"])
        except (TypeError, ValueError, KeyError):
            continue
        if did in seen:
            continue
        seen.add(did)
        out.append({"driver_id": did, "saved_at": item.get("saved_at")})
    return out


async def _eligible(db, rider_id: int, *, lock: bool = False) -> list[tuple[dict, User]]:
    """The rider's favorites that still exist as drivers, newest first."""
    stored = await _stored(db, rider_id, lock=lock)
    if not stored:
        return []
    users = {u.id: u for u in (await db.execute(
        select(User).where(User.id.in_([s["driver_id"] for s in stored]))
    )).scalars().all()}
    pairs = [(s, users[s["driver_id"]]) for s in stored
             if is_eligible_driver(users.get(s["driver_id"]))]
    pairs.sort(key=lambda p: p[0].get("saved_at") or "", reverse=True)
    return pairs


async def is_favorite(db, rider_id: int, driver_id: int) -> bool:
    return any(u.id == driver_id for _, u in await _eligible(db, rider_id))


def _fav(entry, user, car, together, lang, tier) -> dict:
    n, last = together.get(user.id, (0, None))
    out = _driver_card(user, car, lang)
    out.update({
        "rides_together": n,
        "last_ride_at": _iso(last),
        "saved_at": entry.get("saved_at"),
        "can_take": car_can_take(car, tier) if tier else None,
    })
    return out


async def list_favorites(db, rider, vehicle_type: Optional[str] = None) -> dict:
    pairs = await _eligible(db, rider.id)
    ids = [u.id for _, u in pairs]
    cars = await _cars(db, ids)
    together = await _together(db, rider.id, ids)
    lang = user_lang(rider)
    tier = (vehicle_type or "").strip() or None
    return {"max": MAX_FAVORITES,
            "favorites": [_fav(e, u, cars.get(u.id), together, lang, tier) for e, u in pairs]}


async def save_favorite(db, rider, *, driver_id: Optional[int] = None,
                        trip_id: Optional[int] = None) -> dict:
    if driver_id is None and trip_id is not None:
        trip = (await db.execute(select(Trip).where(Trip.id == int(trip_id)))).scalar_one_or_none()
        if trip is None or trip.rider_id != rider.id:
            raise HTTPException(404, "Trip not found")
        driver_id = trip.driver_id
    if not driver_id:
        raise HTTPException(404, "Driver not found")
    driver_id = int(driver_id)
    driver = (await db.execute(select(User).where(User.id == driver_id))).scalar_one_or_none()
    if not is_eligible_driver(driver):
        raise HTTPException(404, "Driver not found")
    if await rides_together(db, rider.id, driver_id) < 1:
        raise HTTPException(409, "no_completed_trip")
    lang = user_lang(rider)

    # Under the row's lock; drivers who are gone leave the stored list here,
    # so they never hold one of the ten places. A rider's very first save has
    # no row to lock: two taps at once collide on the key and the loser reads
    # the winner's list.
    rider_id = rider.id
    for attempt in (1, 2):
        pairs = await _eligible(db, rider_id, lock=True)
        entries = [e for e, _ in pairs]
        entry = next((e for e in entries if e["driver_id"] == driver_id), None)
        if entry is not None:
            break
        if len(entries) >= MAX_FAVORITES:
            raise HTTPException(409, "favorites_full")
        entry = {"driver_id": driver_id, "saved_at": _iso(_now())}
        entries.insert(0, entry)
        try:
            await _put(db, f"{_FAVS}{rider_id}", entries, "rider's favorite drivers")
            await db.commit()
        except IntegrityError:
            await db.rollback()
            if attempt == 2:
                raise HTTPException(503, "Try again")
            continue
        logging.info("[Favorites] rider %s saved driver %s (%d of %d)",
                     rider_id, driver_id, len(entries), MAX_FAVORITES)
        break
    driver = (await db.execute(select(User).where(User.id == driver_id))).scalar_one()
    cars = await _cars(db, [driver_id])
    together = await _together(db, rider_id, [driver_id])
    return {"ok": True, "count": len(entries),
            "favorite": _fav(entry, driver, cars.get(driver_id), together, lang, None)}


async def remove_favorite(db, rider, driver_id: int) -> dict:
    stored = await _stored(db, rider.id, lock=True)
    kept = [e for e in stored if e["driver_id"] != int(driver_id)]
    if len(kept) != len(stored):
        await _put(db, f"{_FAVS}{rider.id}", kept, "rider's favorite drivers")
        await db.commit()
        logging.info("[Favorites] rider %s removed driver %s", rider.id, driver_id)
    return {"ok": True}


async def trip_status(db, rider, trip_id: int) -> dict:
    """For the rating screen and the driver's profile: may this trip's
    driver be saved, and is he saved already."""
    trip = (await db.execute(select(Trip).where(Trip.id == int(trip_id)))).scalar_one_or_none()
    if trip is None:
        raise HTTPException(404, "Trip not found")
    if trip.rider_id != rider.id:
        raise HTTPException(403, "Not your trip")
    pairs = await _eligible(db, rider.id)
    out = {"driver_id": None, "first_name": "", "name": "", "is_favorite": False,
           "can_save": False, "count": len(pairs), "max": MAX_FAVORITES}
    if not trip.driver_id:
        return out
    driver = (await db.execute(select(User).where(User.id == trip.driver_id))).scalar_one_or_none()
    if driver is None:
        return out
    eligible = is_eligible_driver(driver)
    out.update({
        "driver_id": driver.id,
        "first_name": (driver.first_name or "").strip(),
        "name": short_name(driver.first_name, driver.last_name),
        "is_favorite": any(u.id == driver.id for _, u in pairs),
        "can_save": eligible and await rides_together(db, rider.id, driver.id) >= 1,
    })
    return out


# ── the window ───────────────────────────────────────────────────────────

def window_until(now: datetime, scheduled_at: Optional[datetime]) -> Optional[datetime]:
    """When his exclusive wait ends, or None when there is none (open mode):
    30 minutes, never past the 2-hour mark before the pickup, and not worth
    it under 5 minutes."""
    sched = _aware(scheduled_at)
    if sched is None:
        return None
    until = min(now + timedelta(minutes=WINDOW_MINUTES),
                sched - timedelta(minutes=NO_WAIT_UNDER_MINUTES))
    if until - now < timedelta(minutes=MIN_WINDOW_MINUTES):
        return None
    return until


def _minutes_left(now: datetime, until: Optional[datetime]) -> int:
    if until is None:
        return 0
    return max(0, int(round((until - now).total_seconds() / 60)))


# ── the intent (sent before the reservation exists) ──────────────────────

async def set_intent(db, rider, driver_id: int, scheduled_at, vehicle_type: Optional[str]) -> dict:
    sched = _parse(scheduled_at)
    if sched is None:
        raise HTTPException(422, "scheduled_at")
    driver_id = int(driver_id)
    if not await is_favorite(db, rider.id, driver_id):
        raise HTTPException(409, "not_favorite")
    car = (await _cars(db, [driver_id])).get(driver_id)
    if not car_can_take(car, vehicle_type):
        raise HTTPException(409, "cannot_take_category")
    now = _now()
    await _put(db, f"{_INTENT}{rider.id}", {
        "driver_id": driver_id,
        "scheduled_at": _iso(sched),
        "vehicle_type": vehicle_tiers.normalize_tier(vehicle_type),
        "at": _iso(now),
    }, "favorite driver asked for the reservation about to be created")
    await db.commit()
    until = window_until(now, sched)
    return {"ok": True, "exclusive": until is not None, "wait_minutes": _minutes_left(now, until)}


async def clear_intent(db, rider) -> dict:
    await _drop(db, f"{_INTENT}{rider.id}")
    await db.commit()
    return {"ok": True}


def _intent_matches(intent: Optional[dict], trip, now: datetime) -> bool:
    """One intent, one reservation: the one this rider created right after
    sending it, for the same pickup time."""
    if not intent or not intent.get("driver_id"):
        return False
    at = _parse(intent.get("at"))
    want = _parse(intent.get("scheduled_at"))
    sched = _aware(trip.scheduled_at)
    created = _aware(trip.created_at)
    if at is None or want is None or sched is None:
        return False
    if (now - at).total_seconds() > INTENT_FRESH_SECONDS:
        return False
    if created is not None and created < at - timedelta(seconds=INTENT_CLOCK_SKEW_SECONDS):
        return False
    return abs((sched - want).total_seconds()) <= INTENT_SCHEDULE_TOLERANCE_SECONDS


def _open_for_a_request(trip) -> bool:
    return (trip is not None and trip.status == "scheduled" and trip.driver_id is None
            and trip.scheduled_at is not None)


async def intent_holds(db, trips, now: Optional[datetime] = None) -> dict[int, int]:
    """{trip_id: driver_id} for reservations created seconds ago whose rider
    asked for a favorite and whose broadcast has not adopted it yet. The
    board hides them from everyone else. Read-only and cheap: only trips
    with no aim, created inside the intent's lifetime."""
    now = now or _now()
    fresh = []
    for t in trips:
        created = _aware(t.created_at)
        if (t.scheduled_target_driver_id is None and t.rider_id and created is not None
                and (now - created).total_seconds() <= INTENT_FRESH_SECONDS + INTENT_CLOCK_SKEW_SECONDS):
            fresh.append(t)
    if not fresh:
        return {}
    rows = (await db.execute(
        select(AppConfig.key, AppConfig.value)
        .where(AppConfig.key.in_({f"{_INTENT}{t.rider_id}" for t in fresh}))
    )).all()
    intents = {k: _loads(v, dict) for k, v in rows}
    if not intents:
        return {}
    taken = set((await db.execute(
        select(AppConfig.key).where(AppConfig.key.in_([f"{_REQUEST}{t.id}" for t in fresh]))
    )).scalars().all())
    out: dict[int, int] = {}
    for t in fresh:
        if f"{_REQUEST}{t.id}" in taken:
            continue
        intent = intents.get(f"{_INTENT}{t.rider_id}")
        if _intent_matches(intent, t, now):
            out[t.id] = int(intent["driver_id"])
    return out


# ── the request ──────────────────────────────────────────────────────────

async def get_request(db, trip_id: int) -> Optional[dict]:
    row = await _row(db, f"{_REQUEST}{int(trip_id)}")
    return _loads(row.value, dict) if row is not None else None


async def _put_request(db, trip_id: int, req: dict) -> None:
    await _put(db, f"{_REQUEST}{int(trip_id)}", req, "favorite driver asked for this reservation")


async def _not_for_him(db, trip_id: int, driver_id: int) -> bool:
    return (await db.execute(select(DispatchOffer.id).where(
        DispatchOffer.trip_id == trip_id,
        DispatchOffer.driver_id == driver_id,
        DispatchOffer.status.in_(NOT_FOR_DRIVER),
    ).limit(1))).scalar_one_or_none() is not None


def _start(trip, req: dict, now: datetime) -> str:
    """Start the request's clock on a trip already locked. "held" while the
    VIP waits for the owner's approval (no driver can see it yet, so his 30
    minutes have not started); "exclusive" = his alone until req["until"];
    "open" = everyone at once."""
    from services.driver_share_policy import is_waiting_vip_approval
    driver_id = int(req["driver_id"])
    req["at"] = _iso(now)
    req["state"] = WAITING
    if is_waiting_vip_approval(trip):
        req["until"] = None
        req["held"] = True
        trip.scheduled_target_driver_id = driver_id
        return "held"
    req.pop("held", None)
    until = window_until(now, trip.scheduled_at)
    if until is None:
        req["until"] = None
        req["state"] = OPEN
        if trip.scheduled_target_driver_id == driver_id:
            trip.scheduled_target_driver_id = None
        return "open"
    req["until"] = _iso(until)
    trip.scheduled_target_driver_id = driver_id
    return "exclusive"


async def _adopt(db, trip, now: datetime) -> tuple[Optional[str], Optional[int]]:
    """On a locked trip with no request and no aim: turn the rider's fresh
    intent into the request. No commit, no push."""
    if not _open_for_a_request(trip) or trip.scheduled_target_driver_id is not None:
        return None, None
    created = _aware(trip.created_at)
    if (created is not None and (now - created).total_seconds()
            > INTENT_FRESH_SECONDS + INTENT_CLOCK_SKEW_SECONDS):
        return None, None  # an intent only ever speaks for a reservation seconds old
    if await get_request(db, trip.id) is not None:
        return None, None
    key = f"{_INTENT}{trip.rider_id}"
    row = await _row(db, key)
    intent = _loads(row.value, dict) if row is not None else None
    if not _intent_matches(intent, trip, now):
        return None, None
    driver_id = int(intent["driver_id"])
    await _drop(db, key)  # one intent, one reservation
    if (not await is_favorite(db, trip.rider_id, driver_id)
            or not await _can_take_trip(db, driver_id, trip)
            or await _not_for_him(db, trip.id, driver_id)):
        logging.info("[Favorites] trip %s: the intent for driver %s no longer holds — a normal reservation",
                     trip.id, driver_id)
        return None, None
    req = {"driver_id": driver_id, "rider_id": trip.rider_id}
    mode = _start(trip, req, now)
    await _put_request(db, trip.id, req)
    return mode, driver_id


async def adopt_under_lock(db, trip, now: Optional[datetime] = None) -> Optional[int]:
    """For the claim, on the row it locked: a reservation seconds old whose
    broadcast has not run yet is already his favorite's. Returns that driver
    (the claim's own aim check then refuses anyone else). No commit."""
    try:
        _, driver_id = await _adopt(db, trip, now or _now())
        return driver_id
    except Exception:
        logging.exception("[Favorites] adopting the intent at claim failed (trip %s)",
                          getattr(trip, "id", None))
        return None


async def _lock_trip(db, trip_id: int):
    return (await db.execute(
        select(Trip).where(Trip.id == int(trip_id)).with_for_update()
        .execution_options(populate_existing=True)
    )).scalar_one_or_none()


def _effective_state(req: Optional[dict], trip) -> str:
    if not req:
        return "none"
    state = req.get("state") or "none"
    him = req.get("driver_id")
    # He holds it, whichever door he came through (the board's claim marks
    # the row; an offer he accepted or a hand assignment does not).
    his_now = (trip.driver_id == him and trip.driver_id is not None
               and (trip.status or "") != "cancelled")
    if state == WAITING:
        if not _open_for_a_request(trip):
            return TAKEN if his_now else PASSED  # it started, it was cancelled
        if trip.scheduled_target_driver_id != him:
            return PASSED  # aimed at someone else by hand, or opened to all
    elif state == OPEN:
        if not _open_for_a_request(trip):
            return TAKEN if his_now else PASSED
    elif state == TAKEN:
        if not his_now:
            return PASSED  # he let it go later
    return state


async def view(db, trip, lang: str = "es", now: Optional[datetime] = None) -> dict:
    """What the rider's reservation page reads."""
    now = now or _now()
    req = await get_request(db, trip.id)
    state = _effective_state(req, trip)
    out = {"state": state, "driver": None, "until": None, "seconds_left": None, "rides_together": 0}
    if not req:
        return out
    driver_id = int(req["driver_id"])
    driver = (await db.execute(select(User).where(User.id == driver_id))).scalar_one_or_none()
    if driver is not None and (driver.role or "") == "driver":
        car = (await _cars(db, [driver_id])).get(driver_id)
        out["driver"] = _driver_card(driver, car, lang)
        out["rides_together"] = await rides_together(db, trip.rider_id, driver_id)
    until = _parse(req.get("until"))
    if state == WAITING and until is not None:
        out["until"] = _iso(until)
        out["seconds_left"] = max(0, int((until - now).total_seconds()))
    return out


async def request_driver(db, rider, trip_id: int, driver_id: int) -> dict:
    """POST /trips/{id}/preferred-driver — the rider asks for a favorite on
    a reservation nobody holds."""
    now = _now()
    driver_id = int(driver_id)
    trip = await _lock_trip(db, trip_id)
    if trip is None:
        raise HTTPException(404, "Trip not found")
    if trip.rider_id != rider.id:
        raise HTTPException(403, "Not your trip")
    if not _open_for_a_request(trip):
        raise HTTPException(409, "not_open")
    req = await get_request(db, trip.id)
    state = _effective_state(req, trip)
    if req and int(req["driver_id"]) == driver_id and state in (WAITING, OPEN):
        # The broadcast already adopted the intent: nothing to do, no second push.
        return await view(db, trip, user_lang(rider), now)
    if trip.scheduled_target_driver_id and state != WAITING:
        raise HTTPException(409, "not_open")  # aimed at someone by hand
    if not await is_favorite(db, rider.id, driver_id):
        raise HTTPException(409, "not_favorite")
    if not await _can_take_trip(db, driver_id, trip):
        raise HTTPException(409, "cannot_take_category")
    if await _not_for_him(db, trip.id, driver_id):
        raise HTTPException(409, "driver_unavailable")

    if state == WAITING:
        trip.scheduled_target_driver_id = None  # the rider changed favorite
    new = {"driver_id": driver_id, "rider_id": trip.rider_id}
    mode = _start(trip, new, now)
    await _put_request(db, trip.id, new)
    await _drop(db, f"{_INTENT}{rider.id}")
    await db.commit()
    logging.info("[Favorites] trip %s: rider %s asked for driver %s (%s)",
                 trip.id, rider.id, driver_id, mode)
    _after_change(trip)
    if mode != "held":
        _safe_create_task(_push_driver(trip.id, driver_id, new.get("until"), now),
                          name=f"favorite_request_push_{trip.id}")
    return await view(db, trip, user_lang(rider), now)


async def cancel_request(db, rider, trip_id: int) -> dict:
    """DELETE — "Cambiar a cualquier conductor": open it to everyone now."""
    now = _now()
    trip = await _lock_trip(db, trip_id)
    if trip is None:
        raise HTTPException(404, "Trip not found")
    if trip.rider_id != rider.id:
        raise HTTPException(403, "Not your trip")
    req = await get_request(db, trip.id)
    state = _effective_state(req, trip)
    if req is None or state not in (WAITING, OPEN):
        return await view(db, trip, user_lang(rider), now)
    was_his = state == WAITING
    if was_his:
        trip.scheduled_target_driver_id = None
    req["state"] = CANCELLED
    req["at"] = _iso(now)
    await _put_request(db, trip.id, req)
    await _drop(db, f"{_INTENT}{rider.id}")
    await db.commit()
    logging.info("[Favorites] trip %s: rider %s changed to any driver", trip.id, rider.id)
    _after_change(trip)
    if was_his:
        _safe_create_task(_broadcast(trip.id), name=f"favorite_any_driver_broadcast_{trip.id}")
    return await view(db, trip, user_lang(rider), now)


async def decline(db, driver, trip_id: int) -> dict:
    """"No puedo ese día": it leaves his board for good and opens to the
    others. Not a rejection — his acceptance rate is untouched."""
    now = _now()
    trip = await _lock_trip(db, trip_id)
    if trip is None:
        raise HTTPException(404, "Trip not found")
    req = await get_request(db, trip.id)
    if req is None or int(req["driver_id"]) != driver.id:
        raise HTTPException(403, "This reservation was not asked of you")
    state = _effective_state(req, trip)
    if state not in (WAITING, OPEN):
        raise HTTPException(409, "not_waiting")
    was_his = state == WAITING
    if was_his:
        trip.scheduled_target_driver_id = None
    if not await _not_for_him(db, trip.id, driver.id):
        db.add(DispatchOffer(trip_id=trip.id, driver_id=driver.id, status=FAVORITE_DECLINED))
    req["state"] = DECLINED
    req["at"] = _iso(now)
    await _put_request(db, trip.id, req)
    await db.commit()
    logging.info("[Favorites] trip %s: driver %s cannot take it — opened to the others",
                 trip.id, driver.id)
    _after_change(trip)
    if was_his:
        _safe_create_task(_push_rider_passed(trip.id, driver.id),
                          name=f"favorite_declined_rider_push_{trip.id}")
        _safe_create_task(_broadcast(trip.id, exclude_driver_id=driver.id),
                          name=f"favorite_declined_broadcast_{trip.id}")
    return {"ok": True}


async def on_claimed(db, trip, driver_id: int) -> bool:
    """The claim just gave the reservation to ``driver_id`` (no commit yet).
    True when he is the favorite the rider asked for."""
    try:
        req = await get_request(db, trip.id)
        if not req or req.get("state") not in (WAITING, OPEN):
            return False
        his = int(req["driver_id"]) == int(driver_id)
        req["state"] = TAKEN if his else PASSED
        req["at"] = _iso(_now())
        await _put_request(db, trip.id, req)
        return his
    except Exception:
        logging.exception("[Favorites] marking the request taken failed (trip %s)",
                          getattr(trip, "id", None))
        return False


def claimed_copy(driver) -> dict:
    """The rider's push when their favorite takes the reservation."""
    who = short_name(driver.first_name, driver.last_name)
    return {
        "title": "Tu conductor favorito confirmó",
        "body": f"{who or 'Tu conductor'} tomó tu reserva. Te avisaremos cuando vaya en camino.",
        "title_en": "Your favorite driver confirmed",
        "body_en": f"{who or 'Your driver'} took your reservation. "
                   "We'll let you know when they're on the way.",
    }


# ── the driver's board ───────────────────────────────────────────────────

async def board_flags(db, trips, driver_id: int, holds: Optional[dict] = None,
                      now: Optional[datetime] = None) -> dict[int, dict]:
    """{trip_id: the keys the card needs} — only for reservations whose
    rider asked for THIS driver. Nobody else gets any of it."""
    now = now or _now()
    holds = holds or {}
    by_id = {t.id: t for t in trips}
    if not by_id:
        return {}
    rows = (await db.execute(
        select(AppConfig.key, AppConfig.value)
        .where(AppConfig.key.in_([f"{_REQUEST}{tid}" for tid in by_id]))
    )).all()
    mine: dict[int, Optional[datetime]] = {}
    for key, value in rows:
        req = _loads(value, dict)
        trip = by_id.get(int(key[len(_REQUEST):]))
        if not req or trip is None or int(req.get("driver_id") or 0) != driver_id:
            continue
        state = _effective_state(req, trip)
        if state == WAITING:
            mine[trip.id] = _parse(req.get("until"))
        elif state == OPEN:
            mine[trip.id] = None
    for tid, did in holds.items():  # seconds old, not adopted yet
        if did == driver_id and tid in by_id and tid not in mine:
            mine[tid] = window_until(now, by_id[tid].scheduled_at)
    if not mine:
        return {}
    out: dict[int, dict] = {}
    counts: dict[int, int] = {}
    for tid, until in mine.items():
        rider_id = by_id[tid].rider_id
        if rider_id not in counts:
            counts[rider_id] = await rides_together(db, rider_id, driver_id)
        out[tid] = {
            "favorite_request": True,
            "favorite_until": _iso(until),
            "favorite_seconds_left": (max(0, int((until - now).total_seconds()))
                                      if until is not None else None),
            "rides_together": counts[rider_id],
        }
    return out


# ── the broadcast ────────────────────────────────────────────────────────

async def before_broadcast(trip_id: int) -> tuple[Optional[str], Optional[int]]:
    """First thing notify_new_scheduled_ride does. Adopts the rider's fresh
    intent (or starts the clock of a request that waited for the VIP
    approval) and sends the favorite his own push.

      ("exclusive", id) / ("held", id) → tell nobody else
      ("open", id)                     → tell everyone else; he already heard
      (None, None)                     → a normal reservation

    Never raises."""
    try:
        now = _now()
        push_until = None
        async with SessionLocal() as db:
            trip = await _lock_trip(db, trip_id)
            if not _open_for_a_request(trip):
                return None, None
            req = await get_request(db, trip.id)
            push = False
            if req is None:
                mode, driver_id = await _adopt(db, trip, now)
                if mode is None:
                    await db.commit()  # the stale intent row, if one was dropped
                    return None, None
                push = mode != "held"
                push_until = (await get_request(db, trip.id) or {}).get("until")
            else:
                driver_id = int(req["driver_id"])
                state = _effective_state(req, trip)
                at = _parse(req.get("at"))
                just_now = at is not None and (now - at).total_seconds() <= INTENT_FRESH_SECONDS
                if state == WAITING and req.get("held"):
                    mode = _start(trip, req, now)  # approved: his 30 minutes start
                    await _put_request(db, trip.id, req)
                    push = mode != "held"
                    push_until = req.get("until")
                elif state == WAITING and just_now:
                    mode = "exclusive"  # asked seconds ago; he has his push
                elif state == OPEN and just_now:
                    mode = "open"
                else:
                    return None, None
            await db.commit()
            rider_id, status = trip.rider_id, trip.status
        if push:
            await _push_driver(trip_id, driver_id, push_until, now)
        await _tell_rider_page(rider_id, trip_id, status)
        return mode, driver_id
    except Exception:
        logging.exception("[Favorites] before_broadcast failed for trip %s", trip_id)
        return None, None


async def _broadcast(trip_id: int, exclude_driver_id: Optional[int] = None) -> None:
    """The same "tell the nearby drivers" a released reservation uses."""
    try:
        import services.scheduled_broadcast as sb
        if exclude_driver_id:
            await sb.notify_new_scheduled_ride(trip_id, exclude_driver_id=exclude_driver_id)
        else:
            await sb.notify_new_scheduled_ride(trip_id)
    except Exception as exc:
        logging.warning("[Favorites] broadcast failed for trip %s: %s", trip_id, exc)


# ── the 30 minutes end (leader, once a minute) ───────────────────────────

async def expire_due(now: Optional[datetime] = None) -> int:
    """Open to everyone the reservations whose favorite did not take them in
    time. Called from the leader's reservation loop; never raises."""
    now = now or _now()
    opened = 0
    try:
        async with SessionLocal() as db:
            aimed = (await db.execute(
                select(Trip.id, Trip.scheduled_target_driver_id).where(
                    Trip.status == "scheduled",
                    Trip.driver_id.is_(None),
                    Trip.scheduled_target_driver_id.isnot(None),
                )
            )).all()
            if not aimed:
                return 0
            rows = (await db.execute(
                select(AppConfig.key, AppConfig.value)
                .where(AppConfig.key.in_([f"{_REQUEST}{tid}" for tid, _ in aimed]))
            )).all()
            reqs = {int(k[len(_REQUEST):]): _loads(v, dict) for k, v in rows}
        for tid, target in aimed:
            req = reqs.get(tid)
            if not req or req.get("state") != WAITING:
                continue
            if int(req.get("driver_id") or 0) != target:
                await _mark_passed(tid)  # dispatch aimed it at someone else
                continue
            until = _parse(req.get("until"))
            if until is None or until > now:
                continue
            try:
                if await _expire_one(tid, now):
                    opened += 1
            except Exception:
                logging.exception("[Favorites] opening trip %s to everyone failed", tid)
    except Exception:
        logging.exception("[Favorites] expire_due failed")
    return opened


async def _mark_passed(trip_id: int) -> None:
    try:
        async with SessionLocal() as db:
            trip = await _lock_trip(db, trip_id)
            req = await get_request(db, trip_id)
            if (trip is None or not req or req.get("state") != WAITING
                    or trip.scheduled_target_driver_id == int(req["driver_id"])):
                await db.commit()
                return
            req["state"] = PASSED
            req["at"] = _iso(_now())
            await _put_request(db, trip_id, req)
            await db.commit()
    except Exception:
        logging.exception("[Favorites] marking trip %s passed failed", trip_id)


async def _expire_one(trip_id: int, now: datetime) -> bool:
    async with SessionLocal() as db:
        trip = await _lock_trip(db, trip_id)
        req = await get_request(db, trip_id)
        until = _parse((req or {}).get("until"))
        if (not req or req.get("state") != WAITING or until is None or until > now
                or not _open_for_a_request(trip)
                or trip.scheduled_target_driver_id != int(req["driver_id"])):
            await db.commit()  # drops the lock: someone got there first
            return False
        driver_id = int(req["driver_id"])
        trip.scheduled_target_driver_id = None
        req["state"] = PASSED
        req["at"] = _iso(now)
        await _put_request(db, trip_id, req)
        await db.commit()
        rider_id, status = trip.rider_id, trip.status
    logging.info("[Favorites] trip %s: driver %s did not take it in time — open to everyone",
                 trip_id, driver_id)
    await _tell_rider_page(rider_id, trip_id, status)
    await _push_rider_passed(trip_id, driver_id)
    # He is one of everyone now: not excluded.
    await asyncio.wait_for(_broadcast(trip_id), timeout=25)
    return True


# ── pushes ───────────────────────────────────────────────────────────────

def _after_change(trip) -> None:
    _safe_create_task(_tell_rider_page(trip.rider_id, trip.id, trip.status),
                      name=f"favorite_ride_changed_{trip.id}")


async def _tell_rider_page(rider_id, trip_id, status) -> None:
    try:
        from services.socketio_service import notify_rider_ride_changed
        await notify_rider_ride_changed(rider_id, trip_id, status)
    except Exception as exc:
        logging.warning("[Favorites] ride_changed for trip %s failed: %s", trip_id, exc)


_DAYS_ES = ("lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo")
_DAYS_EN = ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
_MONTHS_ES = ("ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic")
_MONTHS_EN = ("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")


def pickup_when(trip, now: Optional[datetime] = None) -> tuple[str, str]:
    """("del sábado 11:00 AM", "Saturday 11:00 AM") — the day and the clock
    of the pickup in the PICKUP's zone (rule #68)."""
    from services import local_zone
    from utils.helpers import pickup_clock
    zone = local_zone.zone_for(getattr(trip, "pickup_lat", None), getattr(trip, "pickup_lng", None))
    local = _aware(trip.scheduled_at).astimezone(zone)
    today = (now or _now()).astimezone(zone).date()
    days = (local.date() - today).days
    clock = pickup_clock(trip)
    if days == 0:
        return f"de hoy {clock}", f"today {clock}"
    if days == 1:
        return f"de mañana {clock}", f"tomorrow {clock}"
    wd = local.weekday()
    if 1 < days < 7:
        return f"del {_DAYS_ES[wd]} {clock}", f"{_DAYS_EN[wd]} {clock}"
    return (f"del {_DAYS_ES[wd]} {local.day} {_MONTHS_ES[local.month - 1]} {clock}",
            f"{_DAYS_EN[wd]}, {_MONTHS_EN[local.month - 1]} {local.day}, {clock}")


def driver_copy(rider_name: str, trip, until: Optional[datetime], now: datetime) -> dict:
    who_es = rider_name or "Un pasajero"
    who_en = rider_name or "A rider"
    when_es, when_en = pickup_when(trip, now)
    if until is not None:
        mins = max(1, _minutes_left(now, until))
        body = f"Reserva {when_es}. Solo tú la ves por {mins} min."
        body_en = f"Reservation {when_en}. Only you can see it for {mins} min."
    else:
        body = f"Reserva {when_es}. Tómala en la app."
        body_en = f"Reservation {when_en}. Take it in the app."
    return {"title": f"{who_es} quiere viajar contigo", "body": body,
            "title_en": f"{who_en} wants to ride with you", "body_en": body_en}


async def _push_driver(trip_id: int, driver_id: int, until, now: datetime) -> None:
    """"María G. quiere viajar contigo" — in the driver's language. The
    existing push type, so every build opens the reservations map."""
    try:
        async with SessionLocal() as db:
            trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
            driver = (await db.execute(select(User).where(User.id == driver_id))).scalar_one_or_none()
            if trip is None or driver is None or not (driver.fcm_token or "").strip():
                return
            rider = (await db.execute(select(User).where(User.id == trip.rider_id))).scalar_one_or_none()
            copy = driver_copy(_short_full(_resolve_rider_display(trip, rider)[0]),
                               trip, _parse(until), now)
            token, lang = driver.fcm_token.strip(), user_lang(driver)
        await _send_fcm_push_async(
            token=token, title=copy["title"], body=copy["body"],
            title_en=copy["title_en"], body_en=copy["body_en"], locale=lang,
            data={"type": "scheduled_ride", "trip_id": str(trip_id), "favorite": "1"},
        )
    except Exception as exc:
        logging.warning("[Favorites] driver push failed for trip %s: %s", trip_id, exc)


async def _push_rider_passed(trip_id: int, driver_id: int) -> None:
    """The rider hears it went to other drivers — the existing "finding
    another driver" event, in their language."""
    try:
        async with SessionLocal() as db:
            trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
            if trip is None:
                return
            rider = (await db.execute(select(User).where(User.id == trip.rider_id))).scalar_one_or_none()
            driver = (await db.execute(select(User).where(User.id == driver_id))).scalar_one_or_none()
            if rider is None or not (rider.fcm_token or "").strip():
                return
            who = (getattr(driver, "first_name", None) or "").strip()
            token, locale = rider.fcm_token.strip(), rider.locale
        await _send_fcm_push_async(
            token=token,
            title="Buscando otro conductor",
            body=f"{who or 'Tu conductor favorito'} no tomó tu reserva. Ya la ven otros "
                 "conductores y te avisamos cuando tenga conductor.",
            title_en="Finding another driver",
            body_en=f"{who or 'Your favorite driver'} did not take your reservation. Other "
                    "drivers can see it now and we'll let you know when it has one.",
            locale=locale,
            data={"type": "scheduled_driver_dropped", "trip_id": str(trip_id)},
        )
    except Exception as exc:
        logging.warning("[Favorites] rider push failed for trip %s: %s", trip_id, exc)
