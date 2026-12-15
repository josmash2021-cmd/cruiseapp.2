"""What the panel's new "Nuevo viaje" page needs that no other endpoint
gives (owner 2026-12-14, drawing https://claude.ai/artifact/MVByLnLnTB4xhuuj689Bdt).

  GET /admin/new-trip/rider/{id}     → the chosen rider's card: approved or
                                       not, completed trips, cards on file
  GET /admin/new-trip/drivers?lat&lng → for the pickup: each category's
                                       drivers nearby and the closest one's
                                       minutes, and the nearest online
                                       drivers with what their car can take

Read-only. The page still quotes with POST /admin/trips/quote, creates with
POST /admin/trips (`target_driver_id` = "Se lo ofrecemos a él": an offer,
never a forced assignment) and approves a rider with PATCH
/admin/verifications/{id}. A rider's position is never read (#67).

Minutes are OSRM only (free, like the Inicio and the board — CLAUDE.md #48:
minutes that are only shown never spend Mapbox); without an answer, the
straight line. "Cerca" is the state's own pickup limit (AL 30 / FL 15 min).
"""
from __future__ import annotations

import asyncio
import logging
import math
import time
from datetime import datetime, timedelta, timezone
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import RiderPaymentMethod, Trip, User, Vehicle, get_db
from services import pickup_eta, vehicle_tiers
from services.market_area import market_of
from utils.helpers import ACTIVE_ACCOUNT_STATUSES, _abs_photo_url
from utils.security import _require_dispatch_auth

router = APIRouter()

# The same freshness the create path asks of an aimed immediate trip
# (services/dispatch_trip_booking._ONLINE_FRESH_MINUTES).
_ONLINE_FRESH = timedelta(minutes=15)
_BOX_KM = 50.0          # who is looked at, at all (straight line)
_ROUTED_MAX = 12        # the nearest this many get road minutes
_LIST_MAX = 8           # drivers the page lists
_ETA_TTL_S = 45.0
_ETA_BUDGET_S = 3.5
_ON_A_TRIP = ("accepted", "driver_en_route", "arrived", "in_trip")
_eta_cache: dict[tuple, tuple[float, Optional[int]]] = {}


def _km(lat1, lng1, lat2, lng2) -> float:
    r = 6371.0
    p1, p2 = math.radians(lat1), math.radians(lat2)
    dp, dl = p2 - p1, math.radians(lng2 - lng1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(math.sqrt(min(1.0, a)))


def _ok(lat, lng) -> bool:
    try:
        la, ln = float(lat), float(lng)
    except (TypeError, ValueError):
        return False
    return -90 <= la <= 90 and -180 <= ln <= 180 and not (la == 0 and ln == 0)


def _aware(dt: Optional[datetime]) -> Optional[datetime]:
    if dt is None:
        return None
    return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)


def _short(first, last) -> str:
    first, last = (first or "").strip(), (last or "").strip()
    if not first:
        return last
    return f"{first} {last[0].upper()}." if last else first


def _car_key(vehicle_type: Optional[str]) -> str:
    return (vehicle_type or "comfort").strip().lower().replace(" ", "_").replace("-", "_")


def can_take_tiers(vehicle_type: Optional[str]) -> list[str]:
    """The categories a car of this type is offered — the rule
    `_filter_drivers_by_vehicle_tier` applies to every request."""
    car = _car_key(vehicle_type)
    return [t for t in vehicle_tiers.TIERS if car in vehicle_tiers.eligible_tiers(t)]


# ── The rider's card ────────────────────────────────────────────────────────
@router.get("/admin/new-trip/rider/{rider_id}", dependencies=[Depends(_require_dispatch_auth)])
async def new_trip_rider(rider_id: int, db: AsyncSession = Depends(get_db)):
    rider = (await db.execute(select(User).where(User.id == rider_id))).scalar_one_or_none()
    if rider is None or rider.role != "rider":
        raise HTTPException(404, "Rider not found")
    status = (rider.status or "active").lower()
    vs = (rider.verification_status or "").strip().lower()
    approved = bool(rider.is_verified is True or vs == "approved")
    trips = int((await db.execute(
        select(func.count()).select_from(Trip).where(
            Trip.rider_id == rider.id, Trip.status == "completed")
    )).scalar() or 0)
    cards = int((await db.execute(
        select(func.count()).select_from(RiderPaymentMethod).where(
            RiderPaymentMethod.user_id == rider.id,
            RiderPaymentMethod.method_type.in_(("stripe_card", "apple_pay", "google_pay")),
            RiderPaymentMethod.stripe_pm_id.isnot(None))
    )).scalar() or 0)
    return {
        "id": rider.id,
        "first_name": rider.first_name or "",
        "last_name": rider.last_name or "",
        "phone": rider.phone or "",
        "photo_url": _abs_photo_url(rider.photo_url),
        "status": status,
        "active": status in ACTIVE_ACCOUNT_STATUSES,
        "approved": approved,
        # Never sent an ID and never reviewed: the panel's "Aprobar sin ID"
        # (rule #101) makes the account bookable.
        "can_approve_without_id": (not approved and vs in ("", "none")
                                   and status in ACTIVE_ACCOUNT_STATUSES),
        "verification_status": vs or "none",
        "trips": trips,
        "cards": cards,
    }


# ── Drivers near the pickup ─────────────────────────────────────────────────
async def _minutes(pick: tuple, drivers: list[User]) -> dict[int, Optional[int]]:
    """Road minutes from each driver to the pickup (OSRM, cached 45 s per
    driver and ~0.5 km pickup cell)."""
    cell = (round(pick[0], 3), round(pick[1], 3))
    mono = time.monotonic()
    out: dict[int, Optional[int]] = {}
    todo: list[User] = []
    for d in drivers:
        hit = _eta_cache.get((cell, d.id))
        if hit is not None and mono - hit[0] < _ETA_TTL_S:
            out[d.id] = hit[1]
        else:
            todo.append(d)
    if todo:
        cells = None
        try:
            res = await asyncio.wait_for(pickup_eta.road_table(
                [(float(d.lat), float(d.lng)) for d in todo], pick,
                many_are_sources=True, low_priority=True, use_mapbox=False),
                timeout=_ETA_BUDGET_S)
            cells = res.cells if res is not None else None
        except asyncio.TimeoutError:
            logging.info("[NewTrip] road minutes timed out for %d drivers", len(todo))
        except Exception as exc:  # a router hiccup never takes the page down
            logging.warning("[NewTrip] road minutes failed: %s", exc)
        for i, d in enumerate(todo):
            cell_val = cells[i] if cells is not None and i < len(cells) else None
            minutes = max(1, round(cell_val[0] / 60)) if cell_val else None
            out[d.id] = minutes
            if cells is not None:
                _eta_cache[(cell, d.id)] = (mono, minutes)
    if len(_eta_cache) > 2000:
        for k in [k for k, v in _eta_cache.items() if mono - v[0] > 600]:
            _eta_cache.pop(k, None)
    return out


@router.get("/admin/new-trip/drivers", dependencies=[Depends(_require_dispatch_auth)])
async def new_trip_drivers(lat: float = Query(..., ge=-90, le=90),
                           lng: float = Query(..., ge=-180, le=180),
                           db: AsyncSession = Depends(get_db)):
    if not _ok(lat, lng):
        raise HTTPException(400, "Pickup point is not valid")
    cutoff = datetime.now(timezone.utc) - _ONLINE_FRESH
    rows = (await db.execute(select(User).where(
        User.role == "driver",
        User.is_online.is_(True),
        User.status.in_(ACTIVE_ACCOUNT_STATUSES),
        # The create path's own test (dispatch_trip_booking._validate_target_driver).
        or_(User.verification_status == "approved", User.is_verified.is_(True)),
        User.lat.isnot(None), User.lng.isnot(None),
    ))).scalars().all()
    near: list[tuple[float, User]] = []
    for d in rows:
        seen = _aware(d.last_active_at)
        if seen is None or seen < cutoff or not _ok(d.lat, d.lng):
            continue
        km = _km(lat, lng, float(d.lat), float(d.lng))
        if km <= _BOX_KM:
            near.append((km, d))
    near.sort(key=lambda x: x[0])
    ids = [d.id for _, d in near]
    cars: dict[int, Vehicle] = {}
    busy: set[int] = set()
    if ids:
        for v in (await db.execute(select(Vehicle).where(
                Vehicle.user_id.in_(ids), Vehicle.is_active.is_(True),
                Vehicle.archived_at.is_(None)).order_by(Vehicle.created_at.asc()))).scalars().all():
            cars.setdefault(v.user_id, v)
        busy = {did for (did,) in (await db.execute(select(Trip.driver_id).where(
            Trip.driver_id.in_(ids), Trip.status.in_(_ON_A_TRIP)))).all()}

    routed = [d for _, d in near[:_ROUTED_MAX]]
    minutes = await _minutes((float(lat), float(lng)), routed)
    market = market_of(lat, lng)
    limit = pickup_eta.max_pickup_minutes(market if market in ("AL", "FL") else None)
    fallback_km = pickup_eta.fallback_km(limit)

    tiers = {t: {"near": 0, "minutes": None} for t in vehicle_tiers.TIERS}
    drivers = []
    for km, d in near:
        car = cars.get(d.id)
        if car is None:
            continue  # no active car: offered nothing (the tier filter's rule)
        takes = can_take_tiers(car.vehicle_type)
        mins = minutes.get(d.id)
        is_near = (mins <= limit) if mins is not None else km <= fallback_km
        if is_near:
            for t in takes:
                tiers[t]["near"] += 1
                if mins is not None and (tiers[t]["minutes"] is None or mins < tiers[t]["minutes"]):
                    tiers[t]["minutes"] = mins
        d_market = market_of(d.lat, d.lng)
        if len(drivers) < _LIST_MAX:
            drivers.append({
                "id": d.id,
                "name": _short(d.first_name, d.last_name) or f"#{d.id}",
                "photo_url": _abs_photo_url(d.photo_url),
                "tier": vehicle_tiers.normalize_tier(car.vehicle_type),
                "car": " ".join(str(x) for x in (car.make, car.model) if x),
                "color": (car.color or "").strip().lower() or None,
                "miles": round(km * 0.621371, 1),
                "minutes": mins,
                "near": is_near,
                "busy": d.id in busy,
                "same_state": not (market in ("AL", "FL") and d_market in ("AL", "FL")
                                   and market != d_market),
                "can_take": takes,
            })
    drivers.sort(key=lambda x: (x["minutes"] if x["minutes"] is not None else 10_000, x["miles"]))
    return {"market": market, "limit_minutes": limit, "tiers": tiers, "drivers": drivers}
