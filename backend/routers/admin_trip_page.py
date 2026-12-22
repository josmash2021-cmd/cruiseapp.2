"""The panel's trip page, Lyft style (owner 2026-11-16, drawing
https://claude.ai/artifact/1AXDLBTjRMz3PLXZHcXeZW): the map follows the
driver while the trip is live.

  GET /admin/trips/{id}/page → everything the page draws: the trip, the
                               rider and driver cards and the money
  GET /admin/trips/{id}/live → the trip's status and its driver's last
                               saved position (users.lat/lng, written at
                               most every 3 s by the location heartbeat),
                               and the route his navigation shows
                               (`nav_route`, services/trip_nav_route.py)

  POST /admin/trips/{id}/cruise-pays → «Paga Cruise» on a trip the rider
                               was going to pay, before it is charged
                               (services/trip_cruise_pays.py, 2026-12-10)
  POST /admin/trips/{id}/driver-share → the driver's % of this trip, 50-100
                               ("Cambiar %", 2026-12-14); `dry_run` = the
                               dialog's before → after, nothing written
                               (services/trip_driver_share.py)
  POST /admin/trips/{id}/vip-approve → the owner approves the % of a VIP a
                               rider booked (60-70, 2026-12-14) and the trip
                               goes out to the drivers; `dry_run` = what the
                               driver would get (services/driver_share_policy.py)

The two GETs are read-only. The panel asks every few seconds only while the
page is open and the trip is live; never the rider's position (CLAUDE.md #67:
a rider's GPS is never shown).
"""
from __future__ import annotations

import asyncio
import logging
import re
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import and_, case, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import DispatchOffer, RiderPaymentMethod, Trip, User, Vehicle, get_db
from services import (driver_share_policy, shared_trip_fix, trip_boost, trip_driver_share,
                      trip_nav_route, trip_page_story, vehicle_tiers)
from utils.helpers import _abs_photo_url, _resolve_rider_display, _safe_create_task, is_real_reservation
from utils.security import _require_dispatch_auth
from routers.admin_airports import airport_block as _airport_block
from services.airports import airport_near as _airport_near
from services.trip_cruise_pays import (
    can_cruise_pay as _can_cruise_pay,
    cruise_pay_driver_cents,
    make_cruise_pay,
)

router = APIRouter()

# A driver's dot means something only while they are heading to or driving
# the trip; a reservation counts once it is in its last hour.
_LIVE = ("accepted", "driver_en_route", "arrived", "in_trip", "scheduled_active")


def _iso(dt: Optional[datetime]) -> Optional[str]:
    if dt is None:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.isoformat()


def _ok(lat, lng) -> bool:
    try:
        lat, lng = float(lat), float(lng)
    except (TypeError, ValueError):
        return False
    return abs(lat) <= 90 and abs(lng) <= 180 and not (lat == 0 and lng == 0)


@router.get("/admin/trips/{trip_id}/live", dependencies=[Depends(_require_dispatch_auth)])
async def admin_trip_live(trip_id: int, db: AsyncSession = Depends(get_db)):
    trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
    if trip is None:
        raise HTTPException(404, "Trip not found")
    driver = None
    if trip.driver_id and trip.status in _LIVE:
        user = (await db.execute(select(User).where(User.id == trip.driver_id))).scalar_one_or_none()
        if user is not None and _ok(user.lat, user.lng):
            driver = {
                "id": user.id,
                "first_name": user.first_name or "",
                "lat": float(user.lat),
                "lng": float(user.lng),
                "is_online": bool(user.is_online),
                "seen_at": _iso(user.last_active_at),
            }
    # The line the driver's own navigation shows (owner 2026-12-14): only
    # his, only fresh, only for the leg the trip is on — else the panel
    # draws its own suggested route.
    nav_route = None
    leg = trip_nav_route.LEG_FOR_STATUS.get((trip.status or "").lower())
    if trip.driver_id and leg is not None:
        nav_route = await trip_nav_route.latest_route(
            trip.id, driver_id=trip.driver_id, leg=leg)
    # "señal hace 2 s · 31 mph" (owner 2026-12-14, modern trip page): the
    # newest fix his app relayed for THIS trip (services/shared_trip_fix.py,
    # Redis, ≤ 20 s old). m/s from the phone; Android sends 0 when it did not
    # measure (CLAUDE.md #32), so 0 is "unknown", never "parado".
    if driver is not None:
        driver["speed_mph"] = None
        driver["fix_age_s"] = None
        try:
            fix = await shared_trip_fix.latest_fix(trip.id)
        except Exception as exc:  # noqa: BLE001 — the map draws without it
            logging.warning("[TripPage] live fix of trip %s unavailable: %s", trip.id, exc)
            fix = None
        if fix:
            sp = fix.get("speed")
            if isinstance(sp, (int, float)) and sp > 0.4:
                driver["speed_mph"] = int(round(sp * 2.23694))
            driver["fix_age_s"] = fix.get("age")
    # A trip nobody has yet (searching, or a VIP waiting for the owner's
    # approval): how many drivers whose car can take it are free near the
    # pickup, and the closest one's minutes — the Viajes board's rule.
    near = None
    st = (trip.status or "").lower()
    if not trip.driver_id and (st == "requested" or driver_share_policy.is_waiting_vip_approval(trip)):
        try:
            from services.market_area import market_of
            near = await trip_page_story.drivers_near(
                db, trip, market=market_of(trip.pickup_lat, trip.pickup_lng))
        except Exception as exc:  # noqa: BLE001 — a count, never the map
            logging.warning("[TripPage] drivers near trip %s unavailable: %s", trip.id, exc)
            near = None
    return {"id": trip.id, "status": trip.status, "live": trip.status in _LIVE,
            "driver": driver, "nav_route": nav_route, "near": near}


def _money(v) -> Optional[float]:
    try:
        return round(float(v), 2) if v is not None else None
    except (TypeError, ValueError):
        return None


def _card_label(display: str) -> str:
    """'Amex ending in 9004' -> 'Amex •••• 9004' (bank + last 4 only)."""
    text = (display or "").split("[ext:")[0].strip()
    if " ending in " in text:
        brand, last4 = text.rsplit(" ending in ", 1)
        return f"{brand.strip()} •••• {last4.strip()}"
    return text


def _cruise_pay_driver(trip: Trip) -> float:
    return cruise_pay_driver_cents(trip) / 100.0


def _money_block(trip: Trip) -> dict:
    """The page's Dinero card. Same rule as the close of a trip: the driver
    gets the collected fare x their rate + what Cruise puts in
    (platform_credit_cents); once the trip closed, trip.driver_earnings is
    the real number."""
    fare = _money(trip.fare) or 0.0
    cash = (trip.cruise_cash_cents or 0) / 100.0
    original = (trip.original_fare_cents / 100.0) if trip.original_fare_cents else fare + cash
    rider_pays = fare
    discount = round(max(0.0, original - rider_pays - cash), 2)
    # None for a VIP waiting for the owner's approval (2026-12-14): it has
    # no % yet, so no "Gana" number either.
    try:
        rate = vehicle_tiers.commission_for_trip(trip)[1]
    except ValueError:
        rate = None
    credit = (trip.platform_credit_cents or 0) / 100.0
    final = trip.status == "completed" and trip.driver_earnings is not None
    if final:
        driver = _money(trip.driver_earnings)
    elif trip.status == "cancelled":
        driver = _money(trip.driver_earnings) or 0.0
    elif rate is not None:
        driver = round(round((fare + cash) * rate, 2) + credit, 2)
    else:
        driver = None
    collected = round(rider_pays + cash, 2)
    gap = round((driver or 0.0) - collected, 2) if driver is not None else None
    return {
        "original": round(original, 2),
        "discount": discount,
        "cruise_cash": round(cash, 2),
        "rider_pays": round(rider_pays, 2),
        "tip": _money(trip.tip_amount) or 0.0,
        "driver_gets": driver,
        "driver_final": final,
        "driver_rate": rate,
        "cruise_puts": gap if gap is not None and gap > 0 else 0.0,
        "cruise_keeps": -gap if gap is not None and gap < 0 else 0.0,
        "funding": trip.funding_source or "rider",
        "can_cruise_pay": _can_cruise_pay(trip),
        "cruise_pay_driver": _cruise_pay_driver(trip) if _can_cruise_pay(trip) else None,
        "payment_status": trip.payment_status or "unpaid",
        "refund_amount": _money(trip.refund_amount),
        "cancellation_fee": _money(trip.cancellation_fee),
    }


def _app_of(user: Optional[User]) -> Optional[dict]:
    """{"platform": "ios", "version": "1.1.9", "build": 788} — the app the
    person last reported (users.platform / app_version), None if unknown."""
    if user is None:
        return None
    from routers.admin_riders_list import build_of, platform_of
    platform = platform_of(user)
    raw = (user.app_version or "").strip()
    version = re.split(r"[+(\s]", raw, maxsplit=1)[0] if raw else ""
    if not platform and not version:
        return None
    return {"platform": platform, "version": version or None, "build": build_of(raw)}


def _person(user: Optional[User], name: str = "", phone: str = "") -> Optional[dict]:
    if user is None and not name:
        return None
    return {
        "id": user.id if user else None,
        "name": name or (f"{user.first_name or ''} {user.last_name or ''}".strip() if user else ""),
        "phone": phone or (user.phone if user else "") or "",
        "photo_url": (_abs_photo_url(user.photo_url) or None) if user else None,
        "rating": _money(user.average_rating) if user else None,
        "locale": user.locale if user else None,
        "app": _app_of(user),
    }


_STATE_NAME = {"FL": "Florida", "AL": "Alabama"}
_TIER_LABEL = {"standard": "Standard", "compact": "Compact", "electric_pro": "Electric Pro",
               "premium": "Premium", "vip": "VIP"}


async def _driver_level(user: Optional[User]) -> Optional[str]:
    """The driver's level name for his badge ("oro"), only Oro and up.
    Bounded (≤ 1.5 s, its own session) and fail-open: no badge."""
    if user is None:
        return None
    try:
        from services import driver_levels
        got = await driver_levels.levels_of([user], timeout_s=1.5)
        lvl = got.get(user.id)
        return driver_levels.LEVELS[lvl] if lvl is not None and lvl >= driver_levels.ORO else None
    except Exception as exc:  # noqa: BLE001
        logging.warning("[TripPage] level of driver %s unavailable: %s", user.id, exc)
        return None


@router.get("/admin/trips/{trip_id}/page", dependencies=[Depends(_require_dispatch_auth)])
async def admin_trip_page(trip_id: int, db: AsyncSession = Depends(get_db)):
    trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
    if trip is None:
        raise HTTPException(404, "Trip not found")
    ids = [x for x in (trip.rider_id, trip.driver_id) if x]
    users = {}
    if ids:
        for u in (await db.execute(select(User).where(User.id.in_(ids)))).scalars().all():
            users[u.id] = u
    rider_user = users.get(trip.rider_id) if trip.rider_id else None
    rider_name, rider_phone = _resolve_rider_display(trip, rider_user)
    # A web booking shares one system user: its numbers would be everyone's.
    is_guest = bool(trip.guest_first_name or trip.guest_last_name or trip.guest_phone)
    rider = _person(None if is_guest else rider_user, rider_name, rider_phone)
    rider_person = None if is_guest else rider_user

    driver = None
    driver_user = users.get(trip.driver_id) if trip.driver_id else None
    # Both people's completed trips in ONE query (owner 2026-12-14: the
    # modern page shows "14 viajes" for the rider and "1,284" for the driver).
    counts = []
    if rider_person is not None:
        counts.append(func.coalesce(func.sum(case(
            (and_(Trip.rider_id == rider_person.id, Trip.status == "completed"), 1), else_=0)), 0))
    if driver_user is not None:
        counts.append(func.coalesce(func.sum(case(
            (and_(Trip.driver_id == driver_user.id, Trip.status == "completed"), 1), else_=0)), 0))
    got = list((await db.execute(select(*counts))).one()) if counts else []
    if rider is not None and rider_person is not None:
        rider["trips"] = int(got.pop(0) or 0)
    if driver_user is not None:
        driver = _person(driver_user)
        driver["trips"] = int(got.pop(0) or 0) if got else 0
        v = (await db.execute(
            select(Vehicle).where(Vehicle.user_id == driver_user.id, Vehicle.archived_at.is_(None))
            .order_by(Vehicle.is_active.desc(), Vehicle.created_at.asc()).limit(1)
        )).scalar_one_or_none()
        driver["vehicle"] = ({k: getattr(v, k, None) for k in ("make", "model", "year", "color", "plate")}
                             if v is not None else None)
        if v is not None:
            driver["vehicle"]["tier"] = vehicle_tiers.normalize_tier(v.vehicle_type)
        from routers.admin_trips_board import _plate_state
        driver["plate_state"] = _plate_state(v, driver_user)
        driver["level"] = await _driver_level(driver_user)

    # Where each face is in each photo, for the round crops (one query).
    photos = {u.id: _abs_photo_url(u.photo_url) for u in (rider_person, driver_user)
              if u is not None and u.photo_url}
    faces = {}
    if photos:
        try:
            from services import photo_face
            faces = await photo_face.faces_for(db, photos)
        except Exception as exc:  # noqa: BLE001 — a crop never breaks the page
            logging.warning("[TripPage] photo faces unavailable: %s", exc)
    if rider is not None:
        rider["face"] = faces.get(rider_person.id) if rider_person is not None else None
    if driver is not None:
        driver["face"] = faces.get(driver_user.id)

    # When the driver took it. A reservation's claim never stamps
    # driver_assigned_at (that column is the start of the drive to the pickup,
    # and the pickup-ETA calibration measures it to arrived_at), so its claim
    # is the accepted offer row it leaves behind.
    reservation = bool(is_real_reservation(trip))
    taken = None
    if trip.driver_id:
        taken = (await db.execute(
            select(func.min(DispatchOffer.created_at)).where(
                DispatchOffer.trip_id == trip.id,
                DispatchOffer.driver_id == trip.driver_id,
                DispatchOffer.status == "accepted",
            )
        )).scalar()
    taken_at = (taken if reservation else None) or trip.driver_assigned_at or taken

    # When the holder got the offer to leave for the pickup (owner
    # 2026-12-10: it goes out when it is his time to leave, not at a fixed
    # hour, so the page shows the real one): his own offer from the last hour.
    # Never the row his claim left behind (#868, 2026-12-14: Pedro took it
    # 59 min before and the page said "Oferta para salir · 12:30" while the
    # server had not sent it yet): the offer to leave comes AFTER the take.
    confirm_offer_at = None
    if reservation and trip.driver_id and trip.scheduled_at is not None:
        from routers.dispatch import RESERVATION_CONFIRM_LEAD_MIN
        sched = trip.scheduled_at if trip.scheduled_at.tzinfo else trip.scheduled_at.replace(tzinfo=timezone.utc)
        conds = [
            DispatchOffer.trip_id == trip.id,
            DispatchOffer.driver_id == trip.driver_id,
            DispatchOffer.status.notin_(("canceled", "released_offline", "removed_by_panel")),
            DispatchOffer.created_at >= sched - timedelta(minutes=RESERVATION_CONFIRM_LEAD_MIN),
        ]
        if taken is not None:
            conds.append(DispatchOffer.created_at > taken)
        confirm_offer_at = (await db.execute(
            select(func.max(DispatchOffer.created_at)).where(*conds)
        )).scalar()

    card = None
    if rider_user is not None and not is_guest and (trip.funding_source or "rider") == "rider":
        pm = (await db.execute(
            select(RiderPaymentMethod).where(
                RiderPaymentMethod.user_id == rider_user.id,
                RiderPaymentMethod.method_type == "stripe_card",
            ).order_by(RiderPaymentMethod.is_default.desc(), RiderPaymentMethod.id.desc()).limit(1)
        )).scalar_one_or_none()
        card = _card_label(pm.display_name) if pm is not None else None

    paid_with = None
    if trip.stripe_payment_intent_id and (trip.funding_source or "rider") == "rider":
        try:
            from services import trip_paid_with
            paid_with = await trip_paid_with.paid_with(trip.stripe_payment_intent_id)
        except Exception:  # noqa: BLE001 — the page opens without it
            logging.warning("[PaidWith] trip %s: lookup failed", trip.id, exc_info=True)

    # ONE timeline (owner 2026-12-14): the stepper and the vertical
    # "Línea de tiempo" both read these events (services/trip_page_story.py).
    story = await trip_page_story.load_story(
        db, trip, reservation=reservation, taken_at=taken_at if trip.driver_id else None,
        rider_platform=(rider.get("app") or {}).get("platform") if rider else None,
        guest=is_guest,
        driver_short=trip_page_story.short_name(driver_user.first_name, driver_user.last_name)
        if driver_user is not None else "")
    # "Chats de este viaje": the rider's and the driver's support chats with
    # a message around the trip (never the shared web-booking user).
    try:
        chats = await trip_page_story.trip_chats(
            db, trip, trip_page_story.chat_people(
                rider_person.id if rider_person is not None else None,
                driver_user.id if driver_user is not None else None))
    except Exception as exc:  # noqa: BLE001 — the card says it could not load
        logging.warning("[TripPage] chats of trip %s unavailable: %s", trip.id, exc)
        chats = None

    from routers.trips import _wait_policy
    from services import local_zone
    from services.market_area import market_of
    try:
        zone = local_zone.zone_for(trip.pickup_lat, trip.pickup_lng).key
    except Exception as exc:  # noqa: BLE001
        logging.warning("[TripPage] zone of trip %s unavailable: %s", trip.id, exc)
        zone = None
    market = market_of(trip.pickup_lat, trip.pickup_lng)
    free_min, wait_rate = _wait_policy(trip.vehicle_type, bool(trip.is_airport))
    tier_key = vehicle_tiers.normalize_tier(trip.vehicle_type)
    from routers.admin_airports import cruise_blocks
    try:
        cruise = cruise_blocks(trip)
    except Exception as exc:  # noqa: BLE001
        logging.warning("[TripPage] cruise port of trip %s unavailable: %s", trip.id, exc)
        cruise = {"pickup": None, "dropoff": None}

    from services.reservation_all_tiers import is_open as _all_tiers_open
    return {
        "id": trip.id,
        "status": trip.status,
        "reservation": reservation,
        "confirm_offer_at": _iso(confirm_offer_at),
        "vehicle_type": trip.vehicle_type,
        "tier_key": tier_key,
        "tier_label": _TIER_LABEL.get(tier_key, "Standard"),
        # Every hour on the page is the pickup's own (CLAUDE.md #68).
        "zone": zone,
        "market": market,
        "state_name": _STATE_NAME.get(market or ""),
        "events": story["events"],
        "durations": story["durations"],
        "offers": story["offers"],
        "wait_policy": {"free_min": int(free_min), "rate": float(wait_rate)},
        "chats": chats,
        "cruise": cruise,
        # The rider's receipt is final once the trip ended (Ver / PDF).
        "receipt_ready": (trip.status or "").lower() in ("completed", "cancelled", "canceled"),
        # Dispatch opened this reservation to every car category (2026-11-30).
        "all_tiers": await _all_tiers_open(db, trip.id),
        "is_airport": bool(trip.is_airport),
        "airport_code": trip.airport_code,
        "airport": _airport_block(trip),
        "airport_near": {"pickup": _airport_near(trip.pickup_lat, trip.pickup_lng),
                         "dropoff": _airport_near(trip.dropoff_lat, trip.dropoff_lng)},
        "notes": trip.notes,
        "created_at": _iso(trip.created_at),
        "scheduled_at": _iso(trip.scheduled_at),
        "driver_assigned_at": _iso(trip.driver_assigned_at),
        "driver_taken_at": _iso(taken_at) if trip.driver_id else None,
        "arrived_at": _iso(trip.arrived_at),
        "started_at": _iso(trip.started_at),
        "completed_at": _iso(trip.completed_at),
        "updated_at": _iso(trip.updated_at),
        "cancel_reason": trip.cancel_reason,
        "pickup": {"address": trip.pickup_address or "", "lat": trip.pickup_lat, "lng": trip.pickup_lng},
        "dropoff": {"address": trip.dropoff_address or "", "lat": trip.dropoff_lat, "lng": trip.dropoff_lng},
        "miles": _money(trip.quoted_distance_miles if trip.quoted_distance_miles is not None else trip.distance),
        "minutes": _money(trip.duration),
        "rider": rider,
        "driver": driver,
        "card": card,
        # What Stripe says this ride was paid with (Google Pay / Apple Pay /
        # the card): `card` above is only the rider's saved default.
        "paid_with": paid_with,
        "money": {
            **_money_block(trip),
            # Dispatch's Cruise-paid raise (2026-12-12) and whether it may
            # still be raised: nobody has taken the trip yet.
            "boost": (await trip_boost.boost_cents(db, trip.id)) / 100.0,
            "can_boost": trip_boost.can_boost(trip),
            # "Cambiar %" (2026-12-14): why it can no longer change (None =
            # it can), said before the operator opens the dialog.
            "share_lock": await trip_driver_share.lock_reason(db, trip),
            # The driver's-share policy (owner 2026-12-14): the range this
            # trip's % may take (VIP 60-70, the rest 50-100) and whether it
            # is a VIP waiting for «Aprobar y enviar».
            "share_range": list(vehicle_tiers.percent_range(trip.vehicle_type)),
            "vip": vehicle_tiers.is_vip(trip.vehicle_type),
            "vip_pending": driver_share_policy.is_waiting_vip_approval(trip),
            "vip_suggested": vehicle_tiers.VIP_SUGGESTED_PERCENT,
        },
    }


class TripBoostIn(BaseModel):
    model_config = ConfigDict(extra="forbid", allow_inf_nan=False)
    # Dollars, what Cruise adds to the driver's pay on this trip.
    amount: float = Field(..., gt=0, le=trip_boost.MAX_STEP_CENTS / 100)


@router.post("/admin/trips/{trip_id}/boost", dependencies=[Depends(_require_dispatch_auth)])
async def admin_trip_boost(trip_id: int, body: TripBoostIn,
                           db: AsyncSession = Depends(get_db)):
    """«Subir el precio» of a trip nobody takes (owner 2026-12-12): the
    driver's pay goes up by `amount`, Cruise pays it, the rider pays the
    same. Every offer shows the new amount and drivers hear about it again."""
    trip = (await db.execute(
        select(Trip).where(Trip.id == trip_id).with_for_update()
        .execution_options(populate_existing=True)
    )).scalar_one_or_none()
    if trip is None:
        raise HTTPException(404, "Trip not found")
    if vehicle_tiers.share_pending(trip):
        raise HTTPException(409, "Este VIP espera tu aprobación: apruébalo primero.")
    if not trip_boost.can_boost(trip):
        raise HTTPException(
            409, "Solo se puede subir el precio mientras ningún conductor "
                 "ha tomado el viaje.")
    cents = int(round(float(body.amount) * 100))
    if cents < 100:
        raise HTTPException(400, "Sube al menos $1.")
    current = await trip_boost.boost_cents(db, trip.id)
    if current + cents > trip_boost.MAX_TOTAL_CENTS:
        raise HTTPException(
            409, f"Un viaje puede subir hasta ${trip_boost.MAX_TOTAL_CENTS // 100} "
                 f"en total; ya subió ${current / 100:.2f}.")
    rate = vehicle_tiers.driver_share_for_trip(trip)
    total = await trip_boost.add_boost(db, trip, cents, rate)
    is_reservation = (trip.status or "").lower() == "scheduled"
    await db.commit()
    await db.refresh(trip)
    from services.platform_earnings import driver_fare_basis
    driver_now = round(driver_fare_basis(trip) * rate, 2)
    logging.info("[TripBoost] trip=%s +$%.2f (total $%.2f) driver now $%.2f",
                 trip.id, cents / 100, total / 100, driver_now)

    # Drivers hear about it again, with the new amount.
    async def _renotify(_trip_id: int = trip.id, _reservation: bool = is_reservation):
        try:
            if _reservation:
                from services.scheduled_broadcast import notify_new_scheduled_ride
                await notify_new_scheduled_ride(_trip_id)
            else:
                from guardian_agent import guardian_agent
                from models.database import SessionLocal
                await guardian_agent.unmatched_retry_agent.dispatch_pending_now(
                    session_maker=SessionLocal)
        except Exception as exc:
            logging.warning("[TripBoost] re-notify failed for trip %s: %s", _trip_id, exc)
    _safe_create_task(_renotify(), name=f"trip_boost_{trip.id}")
    return {"ok": True, "boost": total / 100.0, "driver_gets": driver_now}


class DriverShareIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    percent: int = Field(..., ge=trip_driver_share.MIN_PERCENT, le=trip_driver_share.MAX_PERCENT)
    # The dialog's preview: what changes, nothing written.
    dry_run: bool = False


def _money_numbers(trip) -> dict:
    m = _money_block(trip)
    return {k: m[k] for k in ("driver_gets", "driver_rate", "cruise_puts", "cruise_keeps", "rider_pays")}


@router.post("/admin/trips/{trip_id}/driver-share", dependencies=[Depends(_require_dispatch_auth)])
async def admin_trip_driver_share(trip_id: int, body: DriverShareIn,
                                  db: AsyncSession = Depends(get_db),
                                  actor: dict = Depends(_require_dispatch_auth)):
    """«Cambiar %» on the trip page (owner 2026-12-14): the driver's share
    of this trip. The rider pays the same and is told nothing. A completed
    trip moves the driver's balance by the difference; already paid out, his
    next payout settles it (the balance may go negative). 409 while a payout
    of his is in flight."""
    who = str((actor or {}).get("sub") or (actor or {}).get("email")
              or (actor or {}).get("type") or "dispatch")
    try:
        if not body.dry_run:
            result = await trip_driver_share.change_driver_share(
                db, trip_id, body.percent, actor=who)
            trip = (await db.execute(
                select(Trip).where(Trip.id == trip_id).execution_options(populate_existing=True)
            )).scalar_one()
            return {**result, "money": _money_numbers(trip)}
        trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
        if trip is None:
            raise HTTPException(404, "Trip not found")
        plan = await trip_driver_share.plan_share_change(db, trip, body.percent)
    except trip_driver_share.ShareChangeError as exc:
        raise HTTPException(exc.status, exc.message) from None
    after = SimpleNamespace(**{c.key: getattr(trip, c.key) for c in Trip.__mapper__.column_attrs})
    trip_driver_share.apply_to(after, plan)
    return {
        "trip_id": trip.id,
        "status": trip.status,
        "completed": plan.completed,
        "percent_before": round(plan.old_rate * 100),
        "percent": body.percent,
        "before": _money_numbers(trip),
        "after": _money_numbers(after),
        "balance_delta": plan.earnings_delta,
        "paid_out": plan.paid_out,
        "boost": plan.boost_cents / 100.0,
    }


class VipApproveIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    # A VIP's range (60-70) is checked by the service, with its own message.
    percent: int = Field(..., ge=trip_driver_share.MIN_PERCENT, le=trip_driver_share.MAX_PERCENT)
    # The banner's "El conductor recibe $X": nothing written.
    dry_run: bool = False


@router.post("/admin/trips/{trip_id}/vip-approve", dependencies=[Depends(_require_dispatch_auth)])
async def admin_trip_vip_approve(trip_id: int, body: VipApproveIn,
                                 db: AsyncSession = Depends(get_db),
                                 actor: dict = Depends(_require_dispatch_auth)):
    """«Aprobar y enviar» (owner 2026-12-14): the driver's % of a VIP a
    rider booked, 60-70. Until this the trip reached no driver; after it,
    it goes out exactly as a new one would (a reservation: the push and the
    board; a ride for now: the dispatch pass). Audited
    ADMIN_VIP_SHARE_APPROVED."""
    who = str((actor or {}).get("sub") or (actor or {}).get("email")
              or (actor or {}).get("type") or "dispatch")
    try:
        if body.dry_run:
            trip, plan, after = await driver_share_policy.preview(db, trip_id, body.percent)
            numbers = _money_numbers(after)
            return {"trip_id": trip.id, "percent": body.percent, "dry_run": True,
                    "driver_gets": numbers["driver_gets"], "after": numbers,
                    "boost": plan.boost_cents / 100.0}
        result = await driver_share_policy.approve(db, trip_id, body.percent, actor=who)
    except driver_share_policy.ApprovalError as exc:
        raise HTTPException(exc.status, exc.message) from None
    trip = (await db.execute(
        select(Trip).where(Trip.id == trip_id).execution_options(populate_existing=True)
    )).scalar_one()
    numbers = _money_numbers(trip)
    return {**result, "driver_gets": numbers["driver_gets"], "money": numbers}


@router.post("/admin/trips/{trip_id}/cruise-pays", dependencies=[Depends(_require_dispatch_auth)])
async def admin_trip_cruise_pays(trip_id: int, db: AsyncSession = Depends(get_db)):
    """«Paga Cruise»: the rider pays nothing, the card hold is released and
    Cruise pays the driver his share. Only before the fare is collected."""
    return await make_cruise_pay(db, trip_id)


# ── The rider's receipt in the panel (owner 2026-12-14, modern trip page:
# "Recibo de Elena · Ver · PDF"). The SAME dict the rider's own endpoint
# returns (routers/trips.get_fare_breakdown: the lines add up to the total,
# services/fare_receipt.py) and the same PDF (services/trip_receipt_doc.py),
# built as the trip's rider sees it. Read-only.

async def _receipt_viewer(db: AsyncSession, trip: Trip):
    """The trip's rider (the receipt is his), or a stand-in with the
    panel's rights when the trip has none."""
    if trip.rider_id:
        user = (await db.execute(select(User).where(User.id == trip.rider_id))).scalar_one_or_none()
        if user is not None:
            return user
    return SimpleNamespace(id=0, role="admin", locale=trip.guest_lang or "es", email=None)


async def _panel_receipt(db: AsyncSession, trip_id: int) -> tuple[Trip, dict, object]:
    trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
    if trip is None:
        raise HTTPException(404, "Trip not found")
    viewer = await _receipt_viewer(db, trip)
    from routers.trips import get_fare_breakdown
    breakdown = await get_fare_breakdown(trip_id, user=viewer, db=db)
    # The rider's own address never leaves his app.
    breakdown.pop("receipt_email_masked", None)
    return trip, breakdown, viewer


@router.get("/admin/trips/{trip_id}/receipt", dependencies=[Depends(_require_dispatch_auth)])
async def admin_trip_receipt(trip_id: int, db: AsyncSession = Depends(get_db)):
    trip, breakdown, _ = await _panel_receipt(db, trip_id)
    status = (trip.status or "").lower()
    return {**breakdown, "ended": status == "completed" or status.startswith("cancel")}


@router.get("/admin/trips/{trip_id}/receipt.pdf", dependencies=[Depends(_require_dispatch_auth)])
async def admin_trip_receipt_pdf(trip_id: int, lang: Optional[str] = None,
                                 db: AsyncSession = Depends(get_db)):
    from fastapi import Response
    from services.trip_receipt_doc import receipt_pdf
    from utils.helpers import user_lang
    trip, breakdown, viewer = await _panel_receipt(db, trip_id)
    status = (trip.status or "").lower()
    if status != "completed" and not status.startswith("cancel"):
        raise HTTPException(409, "El recibo sale cuando termine el viaje.")
    use = lang if lang in ("es", "en") else user_lang(viewer)
    try:
        pdf = await asyncio.to_thread(receipt_pdf, breakdown, use)
    except Exception:
        logging.exception("[TripPage] receipt PDF for trip %s failed", trip_id)
        raise HTTPException(503, "El PDF del recibo no está disponible ahora.")
    return Response(content=pdf, media_type="application/pdf", headers={
        "Content-Disposition": f'attachment; filename="recibo_viaje_{trip_id}.pdf"'})
