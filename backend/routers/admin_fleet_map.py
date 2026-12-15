"""The panel's live fleet map (owner 2026-11-17, drawing
https://claude.ai/artifact/77TcMSKxdi3vVEkis3puiw).

  GET /admin/fleet/map → everything the page draws in one call; the panel
                         asks every 8 s while the page is open and visible,
                         and moves the arrows between asks with the
                         /admin/drivers/live stream (same as the Inicio).

Read-only. Each driver comes with what he is doing (free / going to the
pickup / with the rider), his car, his trip, today's numbers and how long
since his app last reported. Rides waiting for a driver come with their
pickup. Riders are NEVER points (CLAUDE.md #67): demand is the same ~400 m
heat cells the drivers' app gets, and "pidiendo ahora" is a count.

The modern page (owner 2026-12-14, panel redesign "Mapa") also shows, per
driver: his car's category (the five the app sells, with its picture),
plate state and year, his level (#109) and this month's acceptance; per
trip: the rider's name, photo and rating — never his position —; per ride
waiting for a driver: how many free drivers of its category are near and
the closest one's minutes by road (OSRM, free: only shown). Everything is
batched: one query for the acceptance of each time zone, levels from a
background fill (driver_levels works one driver at a time) that the page
never waits for unless it is the driver open in the card (`focus`).
"""
from __future__ import annotations

import asyncio
import logging
import math
import time
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from typing import Optional
from zoneinfo import ZoneInfo

from fastapi import APIRouter, Depends, Query
from sqlalchemy import and_, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import DispatchOffer, DriverLocationHistory, Trip, User, Vehicle, get_db
from routers.admin_home import (
    _ETA_TTL_S, _aware, _day_time, _etas, _heat, _iso, _ok, _place, _short_name, _tier, _user_short,
)
from services import booking_now, driver_levels, pickup_eta, trip_nav_route, vehicle_tiers
from services.market_area import MARKET_ZONE, market_of
from services.nearest_city import nearest_city
from utils.helpers import (
    ACTIVE_ACCOUNT_STATUSES, _abs_photo_url, _resolve_rider_display, is_real_reservation,
)
from utils.security import _require_dispatch_auth

router = APIRouter()
logger = logging.getLogger(__name__)

_TO_PICKUP = ("accepted", "driver_en_route")
_DRIVING = ("accepted", "driver_en_route", "arrived", "in_trip")
_SEARCH_WINDOW = timedelta(hours=12)
_SOON = timedelta(hours=2)            # a reservation with no driver this close is urgent
_STALE_S = 180
_SPEED_FRESH = timedelta(minutes=2)
_LAST_ONLINE_SCAN = 300

# The five categories the app sells (services/vehicle_tiers.py), as the
# panel writes them; the picture is /static/tiers/{key}.png.
_TIER_LABEL = {"standard": "Standard", "compact": "Compact", "electric_pro": "Electric Pro",
               "premium": "Premium", "vip": "VIP"}
_LEVEL_LABEL = {"plata": "Plata", "oro": "Oro", "platino": "Platino", "elite": "Élite"}
# The offer outcomes that are the driver's decision — the same three the
# levels' acceptance counts (services/driver_levels.py).
_DECIDED = ("accepted", "rejected", "expired")
# "Near" a ride waiting for a driver: what the old straight-line fallback
# of the dispatch reach allows (rule #48: 30 min = 20 mi; Florida 15 min).
_NEAR_KM = {"FL": 16.0}
_NEAR_KM_DEFAULT = 32.0
_NEAR_SOURCES = 3                     # the closest few by air, one OSRM call per ride


def _km(a_lat, a_lng, b_lat, b_lng) -> float:
    la1, la2 = math.radians(float(a_lat)), math.radians(float(b_lat))
    dla, dln = la2 - la1, math.radians(float(b_lng) - float(a_lng))
    x = math.sin(dla / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin(dln / 2) ** 2
    return 2 * 6371.0 * math.asin(min(1.0, math.sqrt(x)))


def _plate_state(v: Optional[Vehicle], u: User) -> str:
    """The plate's state like the rider's drawing (routers/trips.py
    _plate_state): the car's registration, the plate given at onboarding,
    else where he drives."""
    for raw in (getattr(v, "plate_state", None), getattr(u, "plate_state", None),
                getattr(u, "drive_state", None)):
        st = (raw or "").strip().upper()
        if len(st) == 2 and st.isalpha():
            return st
    return ""


def _tier_key(vehicle_type: Optional[str]) -> str:
    return vehicle_tiers.normalize_tier(vehicle_type)


# ── Levels (CLAUDE.md #109) ───────────────────────────────────────────────
# driver_levels works one driver at a time (a few queries each, cached
# 10 min there), so the poll never waits for a cold roster: it serves what
# is known and a background task fills the rest for the next poll. Only the
# driver open in the card (`focus`) is waited for, a moment. A lookup that
# failed = no level for a minute, never a made-up one.
_LEVEL_TTL_S = 600.0
_LEVEL_FAIL_TTL_S = 60.0
_LEVEL_WAIT_S = 0.6
_LEVEL_FILL_S = 25.0
_levels: dict[int, tuple[float, Optional[str]]] = {}
_level_fill: Optional[asyncio.Task] = None


def _level_hit(uid: int) -> tuple[bool, Optional[str]]:
    hit = _levels.get(uid)
    if hit and hit[0] > time.monotonic():
        return True, hit[1]
    return False, None


async def _fill_levels(snaps: list) -> None:
    """Own session: it outlives the request that started it."""
    from models.database import SessionLocal
    async with SessionLocal() as s:
        for d in snaps:
            try:
                st = await driver_levels.driver_status(s, d)
                _levels[d.id] = (time.monotonic() + _LEVEL_TTL_S, str(st["level"]))
            except Exception as exc:
                logger.warning("[FleetMap] level of driver %s skipped: %s", d.id, exc)
                _levels[d.id] = (time.monotonic() + _LEVEL_FAIL_TTL_S, None)
                try:
                    await s.rollback()
                except Exception:
                    pass


def _level_fill_done(task: asyncio.Task) -> None:
    if task.cancelled():
        return
    exc = task.exception()
    if exc is not None:
        logger.warning("[FleetMap] levels fill cut short: %r", exc)


async def _levels_for(users: list, focus: Optional[int]) -> dict[int, str]:
    """Level key per driver id — only the ones known now."""
    global _level_fill
    out: dict[int, str] = {}
    missing = []
    for u in users:
        known, lv = _level_hit(u.id)
        if known:
            if lv:
                out[u.id] = lv
        else:
            missing.append(u)
    if not missing:
        return out
    if _level_fill is None or _level_fill.done():
        missing.sort(key=lambda u: (u.id != focus, u.id))
        snaps = [SimpleNamespace(id=u.id, role="driver", average_rating=u.average_rating,
                                 drive_state=u.drive_state, lat=u.lat, lng=u.lng)
                 for u in missing]
        _level_fill = asyncio.create_task(asyncio.wait_for(_fill_levels(snaps), _LEVEL_FILL_S))
        _level_fill.add_done_callback(_level_fill_done)
    if focus is not None and any(u.id == focus for u in missing):
        await asyncio.wait({_level_fill}, timeout=_LEVEL_WAIT_S)
    for u in missing:
        _, lv = _level_hit(u.id)
        if lv:
            out[u.id] = lv
    if len(_levels) > 4000:
        now = time.monotonic()
        for k in [k for k, v in _levels.items() if v[0] <= now]:
            _levels.pop(k, None)
    return out


async def _acceptance(db: AsyncSession, users: list, now: datetime) -> dict[int, float]:
    """This month's acceptance per driver (offers accepted / decided), the
    month turning at midnight where each one works (driver_levels): one
    grouped query per time zone, never one per driver."""
    zones: dict[str, tuple[ZoneInfo, list[int]]] = {}
    for u in users:
        tz = driver_levels.driver_zone(u)
        zones.setdefault(str(tz), (tz, []))[1].append(u.id)
    out: dict[int, float] = {}
    for tz, ids in zones.values():
        local = now.astimezone(tz)
        start, end = driver_levels.month_bounds((local.year, local.month), tz)
        counts: dict[int, dict[str, int]] = {}
        for driver_id, status, n in (await db.execute(
            select(DispatchOffer.driver_id, DispatchOffer.status, func.count(DispatchOffer.id))
            .where(DispatchOffer.driver_id.in_(ids),
                   DispatchOffer.created_at >= start, DispatchOffer.created_at < end,
                   DispatchOffer.status.in_(_DECIDED))
            .group_by(DispatchOffer.driver_id, DispatchOffer.status)
        )).all():
            counts.setdefault(driver_id, {})[status] = int(n)
        for driver_id, c in counts.items():
            total = sum(c.values())
            if total:
                out[driver_id] = round(c.get("accepted", 0) / total, 3)
    return out


# ── The closest free driver's minutes to a ride waiting for one ───────────
_near_cache: dict[int, tuple[float, Optional[int]]] = {}


async def _near_minutes(trip_id: int, sources: list[tuple], to: tuple) -> Optional[int]:
    mono = time.monotonic()
    hit = _near_cache.get(trip_id)
    if hit is not None and mono - hit[0] < _ETA_TTL_S:
        return hit[1]
    minutes: Optional[int] = None
    try:
        res = await pickup_eta.road_table(sources, to, many_are_sources=True,
                                          low_priority=True, use_mapbox=False)
        secs = [c[0] for c in (res.cells if res is not None else []) if c]
        if secs:
            minutes = max(1, round(min(secs) / 60))
    except Exception as e:  # a router hiccup must never take the page down
        logger.warning("[FleetMap] nearest-driver minutes for trip %s failed: %s", trip_id, e)
    _near_cache[trip_id] = (mono, minutes)
    if len(_near_cache) > 300:
        for k in [k for k, v in _near_cache.items() if mono - v[0] > 600]:
            _near_cache.pop(k, None)
    return minutes


async def _nears(jobs: list[tuple[int, list, tuple]]) -> dict[int, Optional[int]]:
    if not jobs:
        return {}
    try:
        got = await asyncio.wait_for(
            asyncio.gather(*(_near_minutes(*j) for j in jobs)), timeout=3.5)
    except asyncio.TimeoutError:
        got = [(_near_cache.get(j[0]) or (0, None))[1] for j in jobs]
    return {j[0]: m for j, m in zip(jobs, got)}


def _status(kind: Optional[str]) -> str:
    if kind in ("pickup", "wait"):
        return "pickup"
    if kind == "ontrip":
        return "ontrip"
    return "free"


def _midnight(market: str, now: datetime) -> datetime:
    zone = ZoneInfo(MARKET_ZONE.get(market) or MARKET_ZONE["other"])
    local = now.astimezone(zone)
    return local.replace(hour=0, minute=0, second=0, microsecond=0).astimezone(timezone.utc)


def _vehicle(v: Optional[Vehicle]) -> Optional[dict]:
    if v is None:
        return None
    return {"make": v.make, "model": v.model, "color": v.color, "plate": v.plate}


@router.get("/admin/fleet/map", dependencies=[Depends(_require_dispatch_auth)])
async def admin_fleet_map(
    focus: Optional[int] = Query(None, ge=1, description="The driver open in the card: his level is waited for."),
    db: AsyncSession = Depends(get_db),
):
    now = datetime.now(timezone.utc)

    trips = (await db.execute(select(Trip).where(or_(
        and_(Trip.status == "requested", Trip.created_at >= now - _SEARCH_WINDOW),
        and_(Trip.status == "requested", Trip.scheduled_at.isnot(None),
             Trip.scheduled_at >= now - timedelta(hours=3), Trip.scheduled_at <= now + _SOON),
        and_(Trip.status == "scheduled", Trip.driver_id.is_(None),
             Trip.scheduled_at >= now - timedelta(hours=3), Trip.scheduled_at <= now + _SOON),
        and_(Trip.status.in_(_DRIVING),
             or_(Trip.created_at >= now - timedelta(days=2),
                 Trip.scheduled_at >= now - timedelta(days=1))),
    )))).scalars().all()

    online_rows = (await db.execute(
        select(User, Vehicle).outerjoin(
            Vehicle, and_(Vehicle.user_id == User.id, Vehicle.is_active.is_(True)),
        ).where(
            User.role == "driver", User.is_online.is_(True),
            User.status.in_(ACTIVE_ACCOUNT_STATUSES),
            User.lat.isnot(None), User.lng.isnot(None),
        )
    )).all()
    drivers_by_id: dict[int, tuple[User, Optional[Vehicle]]] = {}
    for u, v in online_rows:
        drivers_by_id.setdefault(u.id, (u, v))

    busy: dict[int, Trip] = {}
    for t in trips:
        if t.driver_id and t.status in _DRIVING:
            prev = busy.get(t.driver_id)
            if prev is None or t.id > prev.id:
                busy[t.driver_id] = t
    # Whoever drives a trip right now shows even if his app dropped "online".
    missing = [i for i in busy if i not in drivers_by_id]
    if missing:
        for u, v in (await db.execute(
            select(User, Vehicle).outerjoin(
                Vehicle, and_(Vehicle.user_id == User.id, Vehicle.is_active.is_(True)),
            ).where(User.id.in_(missing))
        )).all():
            drivers_by_id.setdefault(u.id, (u, v))

    rider_ids = {t.rider_id for t in trips if t.rider_id}
    riders = {u.id: u for u in (await db.execute(
        select(User).where(User.id.in_(rider_ids)))).scalars().all()} if rider_ids else {}

    ids = list(drivers_by_id)
    finished: dict[int, datetime] = {}
    today_rows: list[tuple] = []
    speed: dict[int, tuple] = {}
    if ids:
        for driver_id, at in (await db.execute(
            select(Trip.driver_id, func.max(func.coalesce(Trip.completed_at, Trip.updated_at)))
            .where(Trip.driver_id.in_(ids), Trip.status.in_(("completed", "cancelled")))
            .group_by(Trip.driver_id)
        )).all():
            finished[driver_id] = _aware(at)
        today_rows = (await db.execute(
            select(Trip.driver_id, Trip.completed_at, Trip.driver_earnings)
            .where(Trip.driver_id.in_(ids), Trip.status == "completed",
                   Trip.completed_at >= now - timedelta(hours=30))
        )).all()
        last_ids = (select(func.max(DriverLocationHistory.id).label("mid"))
                    .where(DriverLocationHistory.driver_id.in_(ids),
                           DriverLocationHistory.recorded_at >= now - _SPEED_FRESH)
                    .group_by(DriverLocationHistory.driver_id).subquery())
        for row in (await db.execute(
            select(DriverLocationHistory).join(last_ids, DriverLocationHistory.id == last_ids.c.mid)
        )).scalars().all():
            speed[row.driver_id] = (row.speed, row.heading)

    # The trip each busy driver is on, with how far he is from his next stop.
    jobs = []
    for driver_id, t in busy.items():
        u = drivers_by_id.get(driver_id, (None, None))[0]
        if u is None or not _ok(u.lat, u.lng):
            continue
        kind = "pickup" if t.status in _TO_PICKUP else "wait" if t.status == "arrived" else "ontrip"
        to = (t.pickup_lat, t.pickup_lng) if kind == "pickup" else (t.dropoff_lat, t.dropoff_lng)
        if kind != "wait" and _ok(*to):
            jobs.append((t.id, kind, (u.lat, u.lng), to))

    # Rides searching right now: the free drivers of their category near
    # the pickup (by air, the dispatch reach) and the closest one's minutes.
    def _fresh(u: User) -> bool:
        last = _aware(u.last_active_at)
        return last is not None and (now - last).total_seconds() <= _STALE_S

    free_by_tier: dict[str, list[User]] = {}
    for driver_id, (u, v) in drivers_by_id.items():
        if driver_id in busy or v is None or not u.is_online or not _fresh(u) or not _ok(u.lat, u.lng):
            continue
        free_by_tier.setdefault(_tier_key(v.vehicle_type), []).append(u)
    near_count: dict[int, int] = {}
    near_jobs = []
    for t in trips:
        if t.driver_id or t.status != "requested" or not _ok(t.pickup_lat, t.pickup_lng):
            continue
        if is_real_reservation(t) and _aware(t.scheduled_at) and _aware(t.scheduled_at) > now + _SOON:
            continue
        market = market_of(t.pickup_lat, t.pickup_lng) or "other"
        reach = _NEAR_KM.get(market, _NEAR_KM_DEFAULT)
        ok_tiers = {_tier_key(x) for x in vehicle_tiers.eligible_tiers(t.vehicle_type)}
        close = sorted(
            ((d, u) for tier in ok_tiers for u in free_by_tier.get(tier, ())
             if (d := _km(u.lat, u.lng, t.pickup_lat, t.pickup_lng)) <= reach),
            key=lambda x: x[0])
        near_count[t.id] = len(close)
        if close:
            near_jobs.append((t.id, [(u.lat, u.lng) for _, u in close[:_NEAR_SOURCES]],
                              (t.pickup_lat, t.pickup_lng)))
    etas, near_eta = await asyncio.gather(_etas(jobs), _nears(near_jobs))
    # When each driver's own navigation line last changed (CLAUDE.md #127):
    # the stamp only; the panel asks /admin/trips/{id}/live for the line
    # when it changes (owner 2026-12-14, drawing 3yHLcHAqHwHpN2JNQfxamn).
    nav_at = await trip_nav_route.route_stamps([
        (t.id, driver_id, trip_nav_route.LEG_FOR_STATUS[t.status])
        for driver_id, t in busy.items() if t.status in trip_nav_route.LEG_FOR_STATUS
    ])

    shown = [u for u, _ in drivers_by_id.values() if _ok(u.lat, u.lng)]
    levels = await _levels_for(shown, focus)
    try:
        acceptance = await _acceptance(db, shown, now) if shown else {}
    except Exception as e:  # the page draws without it
        logger.warning("[FleetMap] acceptance unavailable: %s", e)
        acceptance = {}

    drivers = []
    for driver_id, (u, v) in drivers_by_id.items():
        if not _ok(u.lat, u.lng):
            continue
        market = market_of(u.lat, u.lng) or "other"
        last = _aware(u.last_active_at)
        t = busy.get(driver_id)
        trip = None
        if t is not None:
            kind = "pickup" if t.status in _TO_PICKUP else "wait" if t.status == "arrived" else "ontrip"
            rider = riders.get(t.rider_id) if t.rider_id else None
            rider_name, _ = _resolve_rider_display(t, rider)
            since = (t.driver_assigned_at if kind == "pickup" else
                     t.arrived_at if kind == "wait" else t.started_at) or t.updated_at
            trip = {
                "id": t.id, "kind": kind, "rider": _short_name(rider_name),
                # Who rides — name, photo and rating, never where he is (#67).
                "rider_photo": (_abs_photo_url(rider.photo_url) or None) if rider is not None else None,
                "rider_rating": (round(float(rider.average_rating), 2)
                                 if rider is not None and rider.average_rating else None),
                "fare": round(float(t.fare), 2) if t.fare is not None else None,
                "tier_key": _tier_key(t.vehicle_type),
                "from": _place(t.pickup_address, t), "to": _place(t.dropoff_address, t),
                "pickup_address": t.pickup_address or "", "dropoff_address": t.dropoff_address or "",
                "pickup": {"lat": t.pickup_lat, "lng": t.pickup_lng},
                "dropoff": {"lat": t.dropoff_lat, "lng": t.dropoff_lng},
                "eta_min": etas.get((t.id, kind)), "since": _iso(since),
                "tier": _tier(t.vehicle_type), "reservation": bool(is_real_reservation(t)),
                "nav_at": nav_at.get(t.id),
            }
        start = _midnight(market, now)
        done = [(at, earn) for d, at, earn in today_rows if d == driver_id and _aware(at) and _aware(at) >= start]
        free_since = max((x for x in (_aware(u.online_since), finished.get(driver_id)) if x), default=None)
        place = nearest_city(u.lat, u.lng)
        spd, hdg = speed.get(driver_id, (None, None))
        drivers.append({
            "id": u.id,
            "name": _user_short(u) or "Conductor",
            "full_name": f"{u.first_name or ''} {u.last_name or ''}".strip(),
            "phone": u.phone or "",
            "photo_url": _abs_photo_url(u.photo_url) or None,
            "rating": round(float(u.average_rating), 2) if u.average_rating else None,
            "lat": float(u.lat), "lng": float(u.lng),
            "heading": float(hdg) if hdg is not None else None,
            "speed_mps": float(spd) if spd is not None else None,
            "market": market,
            "city": place[1] if place else None,
            "status": _status(trip["kind"] if trip else None),
            "online": bool(u.is_online),
            "stale": last is None or (now - last).total_seconds() > _STALE_S,
            "last_seen": _iso(last),
            "online_since": _iso(_aware(u.online_since)) if u.is_online else None,
            "free_since": _iso(free_since) if trip is None else None,
            "vehicle": _vehicle(v),
            # The car's category (the picture is /static/tiers/{tier}.png),
            # year and plate state, beside `vehicle` (kept as it was).
            "tier": _tier_key(v.vehicle_type) if v is not None else None,
            "tier_label": _TIER_LABEL.get(_tier_key(v.vehicle_type)) if v is not None else None,
            "car_year": v.year if v is not None else None,
            "plate_state": _plate_state(v, u) or None,
            "level": ({"key": levels[driver_id], "label": _LEVEL_LABEL.get(levels[driver_id], levels[driver_id])}
                      if driver_id in levels else None),
            "acceptance": acceptance.get(driver_id),
            "trip": trip,
            "today": {"trips": len(done), "earned": round(sum(float(e or 0) for _, e in done), 2)},
        })
    drivers.sort(key=lambda d: (d["name"] or "").lower())

    # Rides waiting for a driver: a search right now, or a reservation due
    # within 2 h that nobody holds.
    waiting = []
    for t in trips:
        if t.driver_id or not _ok(t.pickup_lat, t.pickup_lng):
            continue
        sched = _aware(t.scheduled_at)
        reservation = bool(is_real_reservation(t)) and sched is not None
        if t.status == "requested" and reservation and sched > now + _SOON:
            continue
        if t.status not in ("requested", "scheduled"):
            continue
        rider_name, _ = _resolve_rider_display(t, riders.get(t.rider_id) if t.rider_id else None)
        tier_key = _tier_key(t.vehicle_type)
        # A reservation's hour in its pickup's own time zone (#68).
        at_day = at_clock = at_zone = None
        if reservation:
            at_day, clock = _day_time(sched, t.pickup_lat, t.pickup_lng, now)
            bits = clock.split(" ")
            at_clock = " ".join(bits[:2])
            at_zone = bits[2] if len(bits) > 2 else None
        waiting.append({
            "id": t.id, "market": market_of(t.pickup_lat, t.pickup_lng) or "other",
            "since": _iso(t.created_at), "reservation": reservation,
            "at": _iso(sched) if reservation else None,
            "at_day": at_day, "at_clock": at_clock, "at_zone": at_zone,
            "rider": _short_name(rider_name), "tier": _tier(t.vehicle_type),
            "tier_key": tier_key, "tier_label": _TIER_LABEL.get(tier_key, "Standard"),
            # The categories whose cars can take it (the dispatch rule).
            "eligible": sorted({_tier_key(x) for x in vehicle_tiers.eligible_tiers(t.vehicle_type)}),
            "near": ({"count": near_count[t.id], "eta_min": near_eta.get(t.id)}
                     if t.id in near_count else None),
            "from": _place(t.pickup_address, t), "to": _place(t.dropoff_address, t),
            "pickup": {"lat": t.pickup_lat, "lng": t.pickup_lng},
        })
    waiting.sort(key=lambda w: w["since"] or "")

    # Nobody online in a state: who was the last one, and when.
    last_online: dict[str, dict] = {}
    if any(not any(d["market"] == m and d["online"] for d in drivers) for m in ("AL", "FL")):
        for u in (await db.execute(
            select(User).where(User.role == "driver", User.last_active_at.isnot(None),
                               User.lat.isnot(None), User.lng.isnot(None))
            .order_by(User.last_active_at.desc()).limit(_LAST_ONLINE_SCAN)
        )).scalars().all():
            m = market_of(u.lat, u.lng) or "other"
            if m not in last_online:
                last_online[m] = {"name": _user_short(u) or "Conductor", "at": _iso(_aware(u.last_active_at))}
            if "AL" in last_online and "FL" in last_online:
                break

    pidiendo = None
    try:
        snap = await booking_now.snapshot(db, time.time(), counts_only=True, market_of=market_of)
        pidiendo = {"total": int(snap.get("building") or 0), "by_market": snap.get("building_by_market") or {}}
    except Exception as e:
        logger.warning("[FleetMap] booking-now count unavailable: %s", e)

    # Where demand is highest in each state: the city of its heaviest
    # ~400 m cell (a cell, never a rider, #67).
    heat = await _heat(db)
    top: dict[str, dict] = {}
    for c in heat:
        for key in (c.get("market") or "other", "all"):
            if key not in top or (c.get("w") or 0) > (top[key].get("w") or 0):
                top[key] = c
    heat_top = {}
    for key, c in top.items():
        place = nearest_city(c.get("lat"), c.get("lng"))
        if place:
            heat_top[key] = place[1]

    return {
        "now": _iso(now),
        "drivers": drivers,
        "waiting": waiting,
        "heat": heat,
        "heat_top": heat_top,
        "pidiendo": pidiendo,
        "last_online": last_online,
    }
