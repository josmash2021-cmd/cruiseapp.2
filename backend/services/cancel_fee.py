"""What a rider pays for cancelling, or for not showing up, before the ride
starts (owner 2026-12-25).

Standard, Compact, Electric Pro and Premium
    The stretch the driver has driven towards the pickup, at the category's
    own per-mile and per-minute rate. Never less than $5, never more than
    the trip's price. Free during the first two minutes after the driver is
    assigned. A cancel half way there pays half the stretch; once the driver
    is at the pickup (a cancel or a no-show) it pays the whole stretch.

VIP
    The same while the driver is on the way. Once he is waiting at the
    pickup, a cancel or a no-show pays 60 % of the trip's price.

Unchanged
    A reservation that has not started ($5, VIP $10, in its last hour); a
    no-show at a stop (the pickup -> stop leg); a cancel with the rider
    aboard (the full price).

Where the driver set off from is written down once, the moment he starts
heading to the pickup (remember_approach, AppConfig `trip_approach:{id}`,
no migration). With no record the fee falls back to the offer's own
measurement and, failing that, to the minimum: never a guess that charges
more.
"""

from __future__ import annotations

import hmac
import json
import logging
from datetime import datetime, timezone
from decimal import Decimal

from sqlalchemy import select

from models.database import AppConfig, PickupEtaSample, SessionLocal, Trip, User
from services import pickup_eta, vehicle_tiers
from utils.helpers import _haversine, _safe_create_task

FREE_WINDOW_S = 120
QUOTE_TTL_S = 180  # how long the amount a screen showed stays chargeable as shown
MIN_FEE = 5.0
VIP_AT_PICKUP_SHARE = 0.60
_M_PER_MILE = 1609.344

EN_ROUTE = ("driver_en_route", "driver_arriving")
AT_PICKUP = ("arrived", "driver_arrived")
IN_TRIP = ("in_trip", "in_progress")
RESERVED = ("scheduled", "scheduled_accepted", "scheduled_active")
# Trips Cruise (or an agency's invoice) pays for: their rider's card is
# never charged a fee (CLAUDE.md #104).
NOT_RIDER_FUNDED = ("dispatch_courtesy", "platform_courtesy", "review_test")


def cruise_pays(trip) -> bool:
    return (getattr(trip, "funding_source", None) or "") in NOT_RIDER_FUNDED


def rider_pays(trip) -> bool:
    return float(getattr(trip, "fare", None) or 0.0) > 0 and not cruise_pays(trip)


def status_class(status) -> str:
    """The stage a quote was made for: a token is only good while the trip
    is still in it."""
    status = (status or "").lower()
    if status in EN_ROUTE:
        return "route"
    if status in AT_PICKUP:
        return "pickup"
    if status in IN_TRIP:
        return "trip"
    if status in RESERVED:
        return "res"
    return "none"


def _key(trip_id: int) -> str:
    return f"trip_approach:{trip_id}"


def _aware(dt):
    if dt is None:
        return None
    return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)


def is_vip(trip) -> bool:
    return vehicle_tiers.normalize_tier(getattr(trip, "vehicle_type", None)) == vehicle_tiers.TIER_VIP


def _money(value: float) -> float:
    return float(Decimal(str(value)).quantize(Decimal("0.01")))


# ── the amount the rider's screen showed ───────────────────────────────

def _quote_key() -> bytes:
    """Its own key, derived from the app's secret: a quote token is never a
    session token of anything."""
    from utils.security import JWT_SECRET
    return hmac.new(JWT_SECRET.encode(), b"cruise-cancel-quote-v1", "sha256").digest()


def sign_quote(trip, fee: float, *, ttl: int = QUOTE_TTL_S,
               now: datetime | None = None) -> str:
    """Signs the amount for THIS trip, at THIS stage, with THIS driver, until
    `ttl` seconds from now (never more than QUOTE_TTL_S)."""
    expires = int((now or datetime.now(timezone.utc)).timestamp()) + max(0, min(int(ttl), QUOTE_TTL_S))
    message = (f"{int(trip.id)}.{int(round(float(fee) * 100))}.{expires}."
               f"{status_class(trip.status)}.{int(trip.driver_id or 0)}")
    sig = hmac.new(_quote_key(), message.encode(), "sha256").hexdigest()[:32]
    return f"{message}.{sig}"


def read_quote(token, trip, *, now: datetime | None = None) -> float | None:
    """The dollars a token was signed for — only for this trip, while it is
    at the same stage with the same driver, and before it expires. Anything
    else (stale, edited, another trip, garbage) is None: never an error."""
    try:
        tid, cents, expires, cls, driver, sig = str(token).split(".")
        message = f"{int(tid)}.{int(cents)}.{int(expires)}.{cls}.{int(driver)}"
        want = hmac.new(_quote_key(), message.encode(), "sha256").hexdigest()[:32]
        if not hmac.compare_digest(want.encode(), sig.encode("utf-8", "replace")):
            return None
        if int(tid) != int(trip.id) or int(cents) < 0:
            return None
        if cls != status_class(trip.status) or int(driver) != int(trip.driver_id or 0):
            return None
        left = int(expires) - (now or datetime.now(timezone.utc)).timestamp()
        if not 0 <= left <= QUOTE_TTL_S:
            return None
        return int(cents) / 100.0
    except Exception:
        return None


def web_rider_is(trip, user_token) -> bool:
    """The website proves a trip is the caller's own with the account's
    session token (in the request body, never the URL): the web key alone is
    in every visitor's page, and a fee must never be chargeable by a
    stranger who knows a trip number."""
    if not user_token or not getattr(trip, "rider_id", None):
        return False
    try:
        from utils.security import decode_access_token
        payload = decode_access_token(str(user_token))
        return payload.get("type") == "access" and int(payload["sub"]) == int(trip.rider_id)
    except Exception:
        return False


# ── where the driver set off from ─────────────────────────────────────

async def store_approach(db, trip_id: int, driver_id: int) -> bool:
    """Write down the road from the driver to the pickup, once per driver.
    True when a row was written."""
    trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
    driver = (await db.execute(select(User).where(User.id == driver_id))).scalar_one_or_none()
    if not trip or not driver or trip.driver_id != driver_id:
        return False
    if trip.pickup_lat is None or trip.pickup_lng is None:
        return False
    if driver.lat is None or driver.lng is None:
        return False
    if await _busy_elsewhere(db, trip):
        return False  # measured when that ride ends (remember_next_approach)
    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == _key(trip_id)))).scalar_one_or_none()
    if row is not None:
        try:
            if int(json.loads(row.value).get("d")) == driver_id:
                return False  # the first measurement is where he set off from
        except (TypeError, ValueError):
            pass
    eta = await pickup_eta.pickup_minutes_for(
        driver, trip.pickup_lat, trip.pickup_lng, low_priority=True)
    if eta is None:
        return False
    meters = eta.meters
    if meters is None:
        meters = _haversine(driver.lat, driver.lng, trip.pickup_lat, trip.pickup_lng) * 1300.0
    value = json.dumps({
        "d": driver_id, "lat": driver.lat, "lng": driver.lng,
        "m": round(float(meters), 1), "s": round(float(eta.minutes) * 60.0, 1),
        "p": eta.provider, "at": datetime.now(timezone.utc).isoformat(),
    })
    if row is None:
        db.add(AppConfig(key=_key(trip_id), value=value,
                         description="Road from the driver to the pickup when he set off"))
    else:
        row.value = value
    await db.commit()
    return True


def remember_approach(trip_id: int, driver_id: int | None) -> None:
    """Fire-and-forget, own session: an assignment never waits on this."""
    if not trip_id or not driver_id:
        return

    async def _write():
        try:
            async with SessionLocal() as db:
                await store_approach(db, trip_id, driver_id)
        except Exception as exc:
            logging.warning("[CancelFee] approach of trip %s not stored: %s", trip_id, exc)

    _safe_create_task(_write())


async def _busy_elsewhere(db, trip) -> bool:
    """A chained ride: its driver still has another rider aboard, so nothing
    he drives yet is road towards this pickup."""
    other = (await db.execute(
        select(Trip.id).where(
            Trip.driver_id == trip.driver_id, Trip.id != trip.id,
            Trip.status.in_(IN_TRIP),
        ).limit(1))).scalar_one_or_none()
    return other is not None


def remember_next_approach(driver_id: int | None) -> None:
    """A driver just finished a ride: if a chained one was waiting, this is
    where he sets off from. Fire-and-forget, own session."""
    if not driver_id:
        return

    async def _write():
        try:
            async with SessionLocal() as db:
                nxt = (await db.execute(
                    select(Trip.id).where(
                        Trip.driver_id == driver_id, Trip.status.in_(EN_ROUTE),
                    ).order_by(Trip.id.desc()).limit(1))).scalar_one_or_none()
                if nxt is not None:
                    await store_approach(db, nxt, driver_id)
        except Exception as exc:
            logging.warning("[CancelFee] next approach of driver %s not stored: %s", driver_id, exc)

    _safe_create_task(_write())


async def _approach(db, trip) -> dict | None:
    """{'m': meters, 's': seconds} of the whole stretch, or None."""
    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == _key(trip.id)))).scalar_one_or_none()
    if row is not None:
        try:
            data = json.loads(row.value)
            if int(data.get("d")) == trip.driver_id and float(data["m"]) >= 0:
                return {"m": float(data["m"]), "s": float(data.get("s") or 0.0)}
        except (TypeError, ValueError, KeyError):
            pass
    sample = (await db.execute(
        select(PickupEtaSample).where(
            PickupEtaSample.trip_id == trip.id,
            PickupEtaSample.driver_id == trip.driver_id,
            PickupEtaSample.road_m.isnot(None),
            # A chained offer was measured from a ride still in progress.
            PickupEtaSample.chained.isnot(True),
        ).order_by(PickupEtaSample.id.desc()).limit(1)
    )).scalar_one_or_none()
    if sample is not None:
        return {"m": float(sample.road_m), "s": float(sample.predicted_s or 0.0)}
    return None


async def _driven_share(db, trip, whole: dict) -> float:
    """How much of the stretch is behind the driver, 0..1, while he is on the
    way: the stretch minus the road still ahead of his last known position.
    An old position can only under-count (he has kept driving since); with
    no position or no road answer, nothing is counted — never the clock,
    which would charge road a parked driver did not drive."""
    if whole["m"] <= 0 or await _busy_elsewhere(db, trip):
        return 0.0
    driver = (await db.execute(select(User).where(User.id == trip.driver_id))).scalar_one_or_none()
    if driver is None or driver.lat is None or driver.lng is None:
        return 0.0
    try:
        eta = await pickup_eta.pickup_minutes_for(
            driver, trip.pickup_lat, trip.pickup_lng, low_priority=True)
    except Exception as exc:
        logging.warning("[CancelFee] remaining road of trip %s failed: %s", trip.id, exc)
        return 0.0
    if eta is None or eta.meters is None:
        return 0.0
    left = max(0.0, float(eta.meters))
    if eta.provider == "straight_line":
        left *= 1.3  # no road answer: never count road he has not driven
    return max(0.0, min(1.0, (whole["m"] - left) / whole["m"]))


async def _leg_price(db, trip, meters: float, seconds: float) -> float:
    """Miles and minutes at the trip's own category rate (market multiplier
    included). No base fare, no booking fee, no minimum fare."""
    from services.rider_pricing import (
        _cents, _market_multiplier, canonical_tier, get_pricing_config,
    )
    config = await get_pricing_config(db)
    rate = config["rates"][canonical_tier(trip.vehicle_type)]
    miles = Decimal(str(max(0.0, meters) / _M_PER_MILE))
    minutes = Decimal(str(max(0.0, seconds) / 60.0))
    value = (
        miles * Decimal(str(rate["per_mile"]))
        + minutes * Decimal(str(rate["per_minute"]))
    ) * _market_multiplier(trip.pickup_lat or 0.0, trip.pickup_lng or 0.0)
    return _cents(value) / 100.0


def _bounded(leg: float, fare: float, floor: float) -> float:
    """The stretch, never above the trip's price nor below the floor. A trip
    its rider does not pay for (Cruise pays, an agency) has no price to cap
    by: it keeps the floor, as before this rule."""
    if fare <= 0:
        return _money(floor)
    return _money(min(fare, max(floor, leg)))


# ── the two fees ──────────────────────────────────────────────────────

async def rider_cancel_quote(db, trip, *, now: datetime | None = None) -> dict:
    """What cancelling this trip right now costs its rider.

    {'fee', 'rule', 'free_seconds_left', 'miles', 'minutes'} — `rule` is one
    of free, free_window, distance, vip_at_pickup, reservation, full_fare.
    May call the routing provider: never call it with the trip row locked."""
    now = now or datetime.now(timezone.utc)
    status = (trip.status or "").lower()
    fare = float(trip.fare or 0.0)
    out = {"fee": 0.0, "rule": "free", "free_seconds_left": 0, "miles": None, "minutes": None}

    if status in IN_TRIP:
        out.update(fee=_money(fare), rule="full_fare")
        return out
    if status in RESERVED:
        from routers.trips import _scheduled_cancel_fee
        fee = _scheduled_cancel_fee(trip) if rider_pays(trip) else 0.0
        out.update(fee=_money(fee), rule="reservation" if fee > 0 else "free")
        return out
    if status not in EN_ROUTE + AT_PICKUP or not trip.driver_id:
        return out
    if not rider_pays(trip):
        return out  # Cruise pays this trip: its rider's card is never charged

    ref = _aware(trip.driver_assigned_at or trip.updated_at)
    elapsed = (now - ref).total_seconds() if ref else FREE_WINDOW_S + 1
    if elapsed <= FREE_WINDOW_S:
        out.update(rule="free_window", free_seconds_left=int(FREE_WINDOW_S - elapsed))
        return out

    at_pickup = status in AT_PICKUP
    if at_pickup and is_vip(trip):
        out.update(fee=_money(fare * VIP_AT_PICKUP_SHARE), rule="vip_at_pickup")
        return out

    whole = await _approach(db, trip)
    if whole is None:
        out.update(fee=_bounded(0.0, fare, MIN_FEE), rule="distance")
        return out
    share = 1.0 if at_pickup else await _driven_share(db, trip, whole)
    meters, seconds = whole["m"] * share, whole["s"] * share
    leg = await _leg_price(db, trip, meters, seconds)
    out.update(
        fee=_bounded(leg, fare, MIN_FEE), rule="distance",
        miles=round(meters / _M_PER_MILE, 1), minutes=int(round(seconds / 60.0)),
    )
    return out


async def pickup_no_show_fee(db, trip, floor: float) -> dict:
    """What a no-show at the pickup costs: 60 % of the price on VIP; the
    whole stretch the driver drove on every other category, never less than
    `floor` (the category's no-show minimum). Database reads only."""
    fare = float(trip.fare or 0.0)
    if is_vip(trip):
        fee = fare * VIP_AT_PICKUP_SHARE if fare > 0 else floor
        return {"fee": _money(fee), "rule": "vip_at_pickup", "miles": None, "minutes": None}
    whole = await _approach(db, trip)
    if whole is None:
        return {"fee": _bounded(0.0, fare, floor), "rule": "distance",
                "miles": None, "minutes": None}
    leg = await _leg_price(db, trip, whole["m"], whole["s"])
    return {
        "fee": _bounded(leg, fare, floor), "rule": "distance",
        "miles": round(whole["m"] / _M_PER_MILE, 1),
        "minutes": int(round(whole["s"] / 60.0)),
    }
