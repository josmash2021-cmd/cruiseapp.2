import os, time, math, secrets, logging, json, re, base64, asyncio, collections, hashlib
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo
from typing import Optional, List
from fastapi import APIRouter, Depends, HTTPException, Header, Request, Query, Body
from fastapi.responses import JSONResponse, FileResponse, Response
from sqlalchemy import select, func, and_, text, case
from sqlalchemy.ext.asyncio import AsyncSession
from models.database import (
    get_db, SessionLocal, User, Trip, FareSplit, Rating, ChatMessage, SurgeZone,
    RiderPaymentMethod, Notification, Vehicle, DispatchOffer,
    ActionRequest, SupportChat,
)
from models.schemas import CreateTripIn, AcceptTripIn, RateTripIn, TripTipIn
from pydantic import BaseModel, field_validator
from services.payment_security import (
    amount_authorized,
    amount_received,
    credit_tip_payment,
    execute_trip_refund,
    fare_collected_cents,
    fare_collection_delta,
    payment_status_for_intent,
    stripe_call,
    stripe_value,
    validate_trip_hold,
    validate_trip_payment,
)
from utils.security import (
    _get_current_user, _verify_api_key, _security_audit_log,
)
from utils.helpers import utc_now, _haversine, _trip_dict, _abs_photo_url, _resolve_rider_display, _safe_create_task, _compute_user_rating, _gen_pickup_pin, booking_stops_json, MAX_DISPATCH_RADIUS_KM, user_lang, _driver_cancel_copy, is_real_reservation, reservation_on_the_way_copy, vehicle_car_line, driver_arrived_live_alert
from services.fcm_service import _send_fcm_push_async
from services import rating_actions, vehicle_tiers
from services.platform_earnings import driver_fare_basis
from services.sms_service import (
    notify_guest_driver_assigned,
    notify_guest_driver_en_route,
    notify_guest_driver_arrived,
    notify_guest_trip_completed,
)
from services.email_service import (
    email_guest_driver_assigned,
    email_guest_driver_en_route,
    email_guest_driver_arrived,
    email_guest_trip_completed,
)
from services.n8n_webhooks import fire as _n8n_fire
from routers.drivers import reevaluate_driver_tier
from cruise_level_agent import evaluate_driver_level
from services.event_bus import event_bus
from services.socketio_service import emit_trip_status, notify_user, notify_driver_assigned, emit_chat_message
from config import (
    PUBLIC_URL, STRIPE_SECRET, _HAS_STRIPE, _stripe_mod,
    firestore_sync, _HAS_FIRESTORE,
)

router = APIRouter()

# Commission splits live in services/vehicle_tiers.py: 90% driver / 10%
# platform on new trips, with the rate snapshotted on each row so historical
# trips never change when pricing policy moves. Duplicating the table here
# is how the offer card ended up quoting a rate the payout did not use.
_COMMISSION_BY_TYPE = vehicle_tiers.COMMISSION
_DEFAULT_COMMISSION = vehicle_tiers.DEFAULT_COMMISSION

# Scheduled-ride cancellation policy (rider cancels BEFORE dispatch).
# One place only: the app's cancellation-policy page shows these exact
# numbers, and test_scheduled_cancel_fee.py compares both sources so the
# page can never drift from what the hold actually captures.
#
# Free while the pickup is more than this many minutes out, or while no
# driver has been found; inside the window with a driver assigned, the
# tier fee below, capped by the trip's upfront fare.
SCHEDULED_CANCEL_FREE_WINDOW_MIN = 60
# Owner 2026-11-03: $5 for every tier, VIP $10.
SCHEDULED_CANCEL_FEE_BY_TIER = {
    "compact": 5.0,
    "standard": 5.0,
    "electric_pro": 5.0,
    "premium": 5.0,
    "vip": 10.0,
}


def _scheduled_cancel_fee(trip) -> float:
    """Cancellation fee for a scheduled ride that has not been dispatched.

    Returns dollars (0.0 = free). The on-demand $5 rule below is untouched:
    it governs trips already dispatched (driver_en_route and beyond).
    """
    # No driver found → waived, whatever the clock says.
    if trip.driver_id is None:
        return 0.0
    ref = getattr(trip, "scheduled_at", None)
    if ref is not None:
        # SQLite returns tz-naive datetimes — normalize before subtracting
        # from tz-aware now (Postgres timestamptz is already aware).
        if ref.tzinfo is None:
            ref = ref.replace(tzinfo=timezone.utc)
        minutes_left = (ref - datetime.now(timezone.utc)).total_seconds() / 60
        if minutes_left > SCHEDULED_CANCEL_FREE_WINDOW_MIN:
            return 0.0
    fee = SCHEDULED_CANCEL_FEE_BY_TIER.get(
        vehicle_tiers.normalize_tier(getattr(trip, "vehicle_type", None)),
        SCHEDULED_CANCEL_FEE_BY_TIER["standard"],
    )
    # Never more than the upfront price — "or your upfront price, whichever
    # is lower", as the policy page promises.
    fare_total = float(getattr(trip, "fare", None) or 0.0)
    if fare_total > 0:
        return min(fee, fare_total)
    return fee

# Alias map: Flutter driver app sends variant status names that must be
# normalised to canonical values before transition checks or DB storage.
def _vehicle_key(vehicle_type: str | None) -> str:
    """Normalise a display name ("SUV XL") to a table key ("suv_xl")."""
    return (vehicle_type or "comfort").strip().lower().replace(" ", "_").replace("-", "_")


_STATUS_ALIASES = {
    "arrived_pickup": "arrived",
    "arrived_at_pickup": "arrived",
    "driver_arrived": "arrived",
    "rider_onboard": "in_trip",
    "on_trip": "in_trip",
    "trip_started": "in_trip",
    "in_progress": "in_trip",
    "rider_no_show": "cancelled",
    "canceled": "cancelled",
    "driver_arriving": "driver_en_route",
    "en_route_to_pickup": "driver_en_route",
    "driver_assigned": "accepted",
}

# Valid trip status transitions -- enforce lifecycle integrity.
# Keys and values use CANONICAL status names only.
#
# Forward-only state machine. Earlier versions used a single permissive set
# (_NON_TERMINAL_FORWARD) for every key, which allowed backward transitions
# like in_trip → arrived — that's how the trip 210 incident ended up with
# 6 arrived PATCHes and 3 in_trip PATCHes from multiple stale client
# instances all firing against the same trip. We now encode the real
# lifecycle order and reject any PATCH that tries to go backward.
#
# The driver-override bypass (below, for stale cancelled/completed) is the
# only escape hatch and it's rate-limited to the driver + admin/dispatch.
_TERMINAL_SET = set()  # completed / cancelled — no transitions out
_VALID_TRANSITIONS = {
    "requested":          {"accepted", "driver_en_route", "arrived", "in_trip", "completed", "cancelled"},
    "accepted":           {"driver_en_route", "arrived", "in_trip", "completed", "cancelled"},
    "driver_en_route":    {"arrived", "in_trip", "completed", "cancelled"},
    "arrived":            {"in_trip", "completed", "cancelled"},
    "in_trip":            {"completed", "cancelled"},
    "scheduled":          {"accepted", "driver_en_route", "arrived", "in_trip", "completed", "cancelled",
                           "scheduled_accepted", "scheduled_active"},
    "scheduled_accepted": {"driver_en_route", "arrived", "in_trip", "completed", "cancelled", "scheduled_active"},
    "scheduled_active":   {"driver_en_route", "arrived", "in_trip", "completed", "cancelled"},
    "completed":          _TERMINAL_SET,  # terminal
    "cancelled":          _TERMINAL_SET,  # terminal
}

# Legacy alias kept because the driver-override bypass below references it.
# The full forward set is what we fall back to when a trip is resurrected
# from a terminal state.
_NON_TERMINAL_FORWARD = {"accepted", "driver_en_route", "arrived", "in_trip", "completed", "cancelled"}

# Rapid-duplicate idempotency cache: (trip_id, canonical_status) → last_seen_ts.
# If the same PATCH arrives from ANY client within _DEDUP_WINDOW_SECONDS of
# the first, we short-circuit with a 200 OK and do no work. This catches the
# "6 arrived PATCHes in a row" pattern where stale client instances keep
# firing the same transition against an already-transitioned trip.
_recent_status_patches: dict[tuple[int, str], float] = {}
_DEDUP_WINDOW_SECONDS = 10.0
_DEDUP_CACHE_MAX = 2000

def _get_trip_commission(trip: Trip) -> tuple[float, float]:
    return vehicle_tiers.commission_for_trip(trip)


# ── Wait time fee policy (Uber/Lyft inspired) ──
# (free_wait_minutes, fee_per_minute_usd). The free wait at the pickup is
# 5 minutes on every ride, airport included (owner 2026-11-03), and 10 on
# VIP (owner 2026-12-14 — a VIP airport ride too: "VIP is VIP"). Only the
# per-minute rate changes by tier; airport rides keep the standard
# $0.40/min. _free_wait_minutes is THE rule (any spelling normalize_tier
# reads as VIP: "vip", the legacy "black" / "luxury"); the table repeats
# its figure so the Terms compliance test can read them.
# Mirrors lib/utils/free_wait.dart (the rider's countdown, the driver's
# wait bar and lock-screen card) so the apps and the charge agree.
#
# Compact is deliberately absent and falls to the default, which is the
# same window Standard gets. Wait fees come out of the rider's pocket,
# and nobody has agreed a number for the new tier — inheriting the
# cheapest existing one invents no charge.
_WAIT_POLICY_BY_TYPE = {
    "sedan":    (5, 0.40),
    "comfort":  (5, 0.40),   # legacy name for standard
    "standard": (5, 0.40),
    "premium":  (5, 0.60),
    "suv_xl":   (5, 1.00),   # a Traverse: Premium, not VIP (normalize_tier)
    "vip":      (10, 1.00),
    "black":    (10, 1.00),  # legacy name for vip
}
_DEFAULT_WAIT_POLICY = (5, 0.40)
_AIRPORT_WAIT_POLICY = (5, 0.40)  # a VIP airport ride still gets 10 free
_FREE_WAIT_MINUTES = 5
_VIP_FREE_WAIT_MINUTES = 10


def _free_wait_minutes(vehicle_type: str | None) -> int:
    """The free wait at the pickup: 10 minutes on a VIP trip, 5 on any
    other — the airport does not change it."""
    if vehicle_tiers.normalize_tier(vehicle_type) == vehicle_tiers.TIER_VIP:
        return _VIP_FREE_WAIT_MINUTES
    return _FREE_WAIT_MINUTES


def _wait_policy(vehicle_type: str | None, is_airport: bool) -> tuple[int, float]:
    """Return (free_wait_minutes, fee_per_minute_usd) for this trip."""
    if is_airport:
        _, rate = _AIRPORT_WAIT_POLICY
    else:
        _, rate = _WAIT_POLICY_BY_TYPE.get(_vehicle_key(vehicle_type), _DEFAULT_WAIT_POLICY)
    return _free_wait_minutes(vehicle_type), rate

PLATFORM_COMMISSION_RATE = vehicle_tiers.PLATFORM_COMMISSION_RATE
DRIVER_SHARE_RATE = vehicle_tiers.DRIVER_SHARE_RATE


def _driver_visible_trip_dict(trip: Trip) -> dict:
    """Return trip payload for drivers without exposing rider gross fare."""
    data = _trip_dict(trip)
    tip = float(trip.tip_amount or 0.0)
    platform_rate, driver_rate = _get_trip_commission(trip)
    if trip.driver_earnings is not None:
        visible_fare = round(float(trip.driver_earnings), 2)
    elif trip.status in ("completed", "cancelled") and trip.payment_status != "paid":
        # Real-money rule (2026-08-17): a terminal trip whose fare was never
        # collected shows the driver $0 — never the recomputed share.
        visible_fare = 0.0
    else:
        visible_fare = round((driver_fare_basis(trip) * driver_rate) + tip, 2)
    data["fare"] = visible_fare
    data["driver_earnings"] = visible_fare
    # Never expose platform_fee or promotion settlement internals to drivers
    data.pop("platform_fee", None)
    for key in (
        "pricing_quote_id", "promotion_redemption_id", "pricing_version",
        "original_fare_cents", "rider_promo_total_cents", "driver_fare_cents",
        "platform_credit_cents", "platform_credit_applied_cents",
        "cruise_cash_cents", "funding_source",
    ):
        data.pop(key, None)
    # The pickup PIN is the rider's to read out — the driver must TYPE it,
    # never read it off their own payload.
    data.pop("pickup_pin", None)
    # Guest-booking override for driver-facing rider name/phone so the
    # driver app shows the real guest name instead of "Web Booking" / "W".
    # Must fire even when rider_id is set — web/Shopify trips point
    # rider_id at the shared web@cruiseinride.com system user, whose
    # profile would otherwise leak through.
    _gf = (getattr(trip, "guest_first_name", None) or "").strip()
    _gl = (getattr(trip, "guest_last_name", None) or "").strip()
    if _gf or _gl:
        data["rider_name"] = f"{_gf} {_gl}".strip() or "Guest Rider"
        data["rider_phone"] = (getattr(trip, "guest_phone", None) or "").strip()
    return data


def _trip_dict_for_user(trip: Trip, user: User) -> dict:
    if user.role == "driver" and user.id == trip.driver_id:
        return _driver_visible_trip_dict(trip)
    data = _trip_dict(trip)
    # Any other driver who can read the trip — one it was only OFFERED to
    # (GET /trips/{id}), or the open list — never gets the pickup code
    # either (2026-11-03 review). Only the trip's own rider reads it out.
    if user.role == "driver" and user.id != trip.rider_id:
        data.pop("pickup_pin", None)
    return data


async def _credit_driver_cancellation_fee(db, trip: Trip) -> tuple[float, float]:
    """Split a charged cancellation fee with the driver using the SAME ledger
    mechanism as the completed-trip fare split:
      - trip.driver_earnings  <- the snapshotted driver share
      - trip.platform_fee     <- the remainder collected by the company
      - driver.pending_balance / total_earnings incremented by the driver share
    Returns (driver_share, platform_share). No-op when there is no fee or
    no assigned driver.

    REAL-MONEY RULE (2026-08-17): the fee only counts once Stripe actually
    captured it — _release_or_capture_fee_on_cancel flips payment_status to
    "paid" on a successful partial capture. A fee that was assessed but
    never collected (test-mode rides, released holds) must NOT pay the
    driver money that never arrived.
    """
    if getattr(trip, "payout_excluded", False):
        return 0.0, 0.0
    fee = float(trip.cancellation_fee or 0.0)
    if fee <= 0 or not trip.driver_id:
        return 0.0, 0.0
    if trip.payment_status != "paid":
        logging.info(
            "[CancelFee] Trip %s fee $%.2f NOT credited — payment_status=%s (fee never captured)",
            trip.id, fee, trip.payment_status,
        )
        return 0.0, 0.0
    driver_share = round(
        fee * vehicle_tiers.driver_share_for_trip(trip), 2,
    )
    platform_share = round(fee - driver_share, 2)
    trip.driver_earnings = driver_share
    trip.platform_fee = platform_share
    _drv_res = await db.execute(select(User).where(User.id == trip.driver_id))
    _drv = _drv_res.scalar_one_or_none()
    if _drv:
        _drv.pending_balance = round((_drv.pending_balance or 0.0) + driver_share, 2)
        _drv.total_earnings = round((_drv.total_earnings or 0.0) + driver_share, 2)
    logging.info(
        "[CancelFee] Trip %s fee %.2f split: driver %.2f / company %.2f",
        trip.id, fee, driver_share, platform_share,
    )
    return driver_share, platform_share


async def _credit_driver_earnings(
    db, trip: Trip, collected_amount: float | None = None,
) -> bool:
    """Credit only new, verified fare collection, never the tip or a promise.

    The durable cumulative ledger makes capture + webhook + manual retries
    idempotent. A partial capture may credit only by passing the actual amount
    collected; a bare ``payment_status='partial'`` never infers the full fare.
    """
    if getattr(trip, "payout_excluded", False):
        logging.info("[Split] Trip %s NOT credited — payout excluded", trip.id)
        return False
    if trip.status != "completed" or not trip.driver_id \
            or not (trip.fare and trip.fare > 0):
        return False
    if trip.payment_status not in ("paid", "partial"):
        logging.info(
            "[Split] Trip %s NOT credited — payment_status=%s (fare not collected)",
            trip.id, trip.payment_status,
        )
        return False
    if collected_amount is None:
        if trip.payment_status != "paid":
            return False
        target_cents = int(round(float(trip.fare) * 100))
    else:
        if not math.isfinite(collected_amount) or collected_amount <= 0:
            return False
        target_cents = int(round(collected_amount * 100))

    previous_cents, target_cents = await fare_collection_delta(db, trip, target_cents)
    if target_cents <= previous_cents:
        return False
    platform_rate, driver_rate = _get_trip_commission(trip)
    driver_delta = round(
        (target_cents / 100.0) * driver_rate, 2,
    ) - round((previous_cents / 100.0) * driver_rate, 2)
    platform_delta = round(
        (target_cents / 100.0) * platform_rate, 2,
    ) - round((previous_cents / 100.0) * platform_rate, 2)
    if driver_delta <= 0:
        return False

    trip.driver_earnings = round(
        float(trip.driver_earnings or 0.0) + driver_delta, 2,
    )
    trip.platform_fee = round(
        float(trip.platform_fee or 0.0) + platform_delta, 2,
    )
    _drv_res = await db.execute(select(User).where(User.id == trip.driver_id))
    _drv = _drv_res.scalar_one_or_none()
    if _drv:
        _drv.pending_balance = round((_drv.pending_balance or 0.0) + driver_delta, 2)
        _drv.total_earnings = round((_drv.total_earnings or 0.0) + driver_delta, 2)
    logging.info(
        "[Split] Trip %s collected fare $%.2f (new $%.2f): driver +$%.2f / company +$%.2f",
        trip.id, target_cents / 100.0, (target_cents - previous_cents) / 100.0,
        driver_delta, platform_delta,
    )
    return True

# ---====================================================
#  TRIP  ENDPOINTS
# ---====================================================

_ACTIVE_TRIP_STATUSES = [
    "requested", "accepted", "driver_en_route", "driver_arriving",
    "arrived", "driver_arrived", "in_trip", "in_progress",
    "rider_onboard", "on_trip", "en_route_to_pickup",
    "scheduled_accepted", "scheduled_active",
]

@router.get("/trips/active", dependencies=[Depends(_verify_api_key)])
async def get_active_trip(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Return the user's active (in-progress) trip, if any.
    Works for both riders (by rider_id) and drivers (by driver_id).

    A trip under way wins over a reservation only held for later
    (scheduled_accepted / scheduled_active): with both, the newest id used to
    win, so a reservation booked after the one now under way hid it."""
    _held_last = case(
        (Trip.status.in_(["scheduled_accepted", "scheduled_active"]), 1), else_=0)
    if user.role == "driver":
        result = await db.execute(
            select(Trip, User).outerjoin(User, Trip.rider_id == User.id)
            .where(and_(Trip.driver_id == user.id, Trip.status.in_(_ACTIVE_TRIP_STATUSES)))
            .order_by(_held_last, Trip.id.desc()).limit(1)
        )
        row = result.first()
        if not row:
            return None
        trip, rider = row
        data = _driver_visible_trip_dict(trip)
        # Guest-booking aware fallback: use trip.guest_* when there's no registered rider.
        _rn, _rp = _resolve_rider_display(trip, rider)
        data["rider_name"] = _rn
        data["rider_phone"] = _rp
        data["rider_photo_url"] = (_abs_photo_url(rider.photo_url) or "") if rider else ""
        # Rider history + rating. The driver card uses these three fields to
        # decide what label to show:
        #   - rides_count == 0  →  "New rider" (first request ever)
        #   - ratings_count > 0 →  show the star rating
        #   - else              →  show nothing (has ridden but never rated)
        rider_rating_val = None
        rider_ratings_count = 0
        rider_rides_count = 0
        if rider:
            rides_res = await db.execute(
                select(func.count(Trip.id)).where(Trip.rider_id == rider.id)
            )
            # Subtract the current trip so we report "prior rides".
            rider_rides_count = max(0, int(rides_res.scalar() or 0) - 1)
            cnt_res = await db.execute(
                select(func.count(Rating.id)).where(Rating.to_user_id == rider.id)
            )
            rider_ratings_count = int(cnt_res.scalar() or 0)
            if rider_ratings_count > 0 and rider.average_rating is not None:
                rider_rating_val = round(float(rider.average_rating), 2)
        data["rider_rating"] = rider_rating_val
        data["rider_ratings_count"] = rider_ratings_count
        data["rider_rides_count"] = rider_rides_count
        data["rider_is_new"] = rider_rides_count == 0
        return data
    else:
        result = await db.execute(
            select(Trip, User).outerjoin(User, Trip.driver_id == User.id)
            .where(and_(Trip.rider_id == user.id, Trip.status.in_(_ACTIVE_TRIP_STATUSES)))
            .order_by(_held_last, Trip.id.desc()).limit(1)
        )
        row = result.first()
        if not row:
            return None
        trip, driver = row
        data = _trip_dict(trip)
        data["driver_name"] = f"{driver.first_name or ''} {driver.last_name or ''}".strip() if driver else ""
        data["driver_phone"] = (driver.phone or "") if driver else ""
        data["driver_photo_url"] = (_abs_photo_url(driver.photo_url) or "") if driver else ""
        _avg = getattr(driver, "average_rating", None)
        data["driver_rating"] = round(float(_avg), 1) if (_avg is not None and driver) else None
        # Vehicle info for rider tracking screen: the driver's ACTIVE row
        # from the vehicles table (multi-vehicle) — the legacy
        # users.vehicle_* columns no longer exist, so getattr() on the
        # driver always returned "" here and the rider saw "—" for plate
        # and an empty vehicle line on auto-resume.
        _veh = None
        if driver:
            try:
                _veh_r = await db.execute(
                    select(Vehicle).where(
                        Vehicle.user_id == driver.id,
                        Vehicle.is_active == True,
                    ).limit(1)
                )
                _veh = _veh_r.scalar_one_or_none()
            except Exception as _veh_err:
                logging.warning("[ActiveTrip] vehicle load failed: %s", _veh_err)
        data["vehicle_make"] = (_veh.make or "") if _veh else ""
        data["vehicle_model"] = (_veh.model or "") if _veh else ""
        data["vehicle_color"] = (_veh.color or "") if _veh else ""
        data["vehicle_plate"] = (_veh.plate or "") if _veh else ""
        data["vehicle_year"] = (str(_veh.year) if _veh.year else "") if _veh else ""
        data["driver_id"] = str(driver.id) if driver else ""
        return data


@router.post("/trips", dependencies=[Depends(_verify_api_key)])
async def create_trip(body: CreateTripIn, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    is_sandbox = os.environ.get("RAILWAY_ENVIRONMENT_NAME", "") != "production"
    _raw_testers = os.environ.get("TEST_MODE_RIDER_IDS", "")
    _tester_ids = {
        int(p) for p in (s.strip() for s in _raw_testers.split(",")) if p.isdigit()
    }
    if user.id in _tester_ids:
        logging.info("[Trips] rider %s is a named tester — payment check skipped", user.id)
    # A rider's first two rides need no identity check (owner 2026-12-24,
    # services/rider_free_rides.py); from the third on they must be verified.
    from services.rider_free_rides import must_verify
    if user.role == "rider" and await must_verify(db, user):
        raise HTTPException(
            403,
            "Your account is not approved yet. Complete verification and wait "
            "for approval before requesting rides.",
        )

    # Reservations only (2026-12-04): no ride-for-now from a rider.
    if user.role == "rider":
        from services.instant_rides import guard_rider_booking
        await guard_rider_booking(db, user, body.scheduled_at)

    data = body.model_dump()
    data["rider_id"] = user.id
    selection = None
    if body.quote_id:
        from services.rider_pricing import load_quote_selection
        from services.promotion_redemptions import quote_snapshot_fields
        selection = await load_quote_selection(
            db, user.id, body.quote_id, data.get("vehicle_type") or "standard", data,
        )
        fare_total = selection["promo_total_cents"] / 100.0
        data.update(quote_snapshot_fields(selection))
        data["vehicle_type"] = selection["tier"]
    else:
        from routers.misc import routing_preview
        quote = await routing_preview(
            pickup_lat=body.pickup_lat,
            pickup_lng=body.pickup_lng,
            dropoff_lat=body.dropoff_lat,
            dropoff_lng=body.dropoff_lng,
            vehicle_type=body.vehicle_type or "comfort",
            is_scheduled=bool(body.scheduled_at),
            is_airport=bool(body.is_airport),
            meet_inside=False,
            db=db,
        )
        fare_info = quote.get("fare_estimate") or {}
        fare_total = fare_info.get("total")
        if not isinstance(fare_total, (int, float)) or not math.isfinite(fare_total) or fare_total <= 0:
            raise HTTPException(502, "Could not calculate the ride price")
        data["fare"] = round(float(fare_total), 2)
        data["scheduled_surcharge"] = float(fare_info.get("scheduled_surcharge") or 0.0)
        data["airport_fee_applied"] = float(fare_info.get("airport_fee") or 0.0)
        data["meet_greet_fee"] = float(fare_info.get("meet_greet_fee") or 0.0)
    if not math.isfinite(fare_total) or (fare_total <= 0 and not (selection and selection["is_free"])):
        raise HTTPException(502, "Could not calculate the ride price")

    from services.booking_pricing import cruise_cash_requirement
    requirement = await cruise_cash_requirement(
        db, user.id, int(round(fare_total * 100)), bool(selection and selection["is_free"]),
    )
    required_hold_cents = requirement["required_hold_cents"]
    hold_intent = None
    if not is_sandbox and user.role == "rider" and user.id not in _tester_ids:
        if required_hold_cents > 0:
            pm_r = await db.execute(
                select(RiderPaymentMethod).where(
                    RiderPaymentMethod.user_id == user.id,
                    RiderPaymentMethod.method_type.in_(("stripe_card", "apple_pay", "google_pay")),
                    RiderPaymentMethod.stripe_pm_id.isnot(None),
                )
            )
            if pm_r.scalar_one_or_none() is None:
                raise HTTPException(
                    400,
                    "No payment method on file. Please add a card in Payment Methods before booking.",
                )
            if not body.stripe_payment_intent_id and not body.scheduled_at:
                raise HTTPException(
                    402,
                    "A payment hold is required before booking. Please retry payment.",
                )
        if body.stripe_payment_intent_id:
            if not _HAS_STRIPE:
                raise HTTPException(503, "Stripe not configured")
            hold_intent = await validate_trip_hold(
                db,
                payment_intent_id=body.stripe_payment_intent_id,
                rider=user,
                expected_cents=max(required_hold_cents, 1),
                increment_if_needed=required_hold_cents > 0,
                stripe_module=_stripe_mod,
            )
            data["payment_status"] = payment_status_for_intent(hold_intent)

    raw_sa = data.get("scheduled_at")
    if raw_sa:
        if isinstance(raw_sa, str):
            try:
                parsed = datetime.fromisoformat(raw_sa.replace("Z", "+00:00"))
                if parsed.tzinfo is None:
                    parsed = parsed.replace(tzinfo=timezone.utc)
                data["scheduled_at"] = parsed
            except ValueError:
                data["scheduled_at"] = None
        elif hasattr(raw_sa, "tzinfo") and raw_sa.tzinfo is None:
            data["scheduled_at"] = raw_sa.replace(tzinfo=timezone.utc)
        if data.get("scheduled_at") is not None:
            data["status"] = "scheduled"
    data.pop("quote_id", None)
    data = {k: v for k, v in data.items() if v is not None or k in (
        "fare", "vehicle_type", "scheduled_at", "airport_code", "terminal",
        "pickup_zone", "notes", "stripe_payment_intent_id",
    )}
    booking_stops_json(data)
    data["pickup_pin"] = _gen_pickup_pin()
    try:
        from services.booking_pricing import finalize_booking
        trip, _ = await finalize_booking(
            db,
            Trip(**data),
            selection,
            user,
            hold_intent,
            payment_exempt=is_sandbox or user.id in _tester_ids,
        )
    except HTTPException:
        raise
    except Exception as exc:
        logging.error("create_trip booking failed: %s", exc)
        raise HTTPException(500, "Failed to create trip") from exc

    # ── Dispatch immediately ──
    # Creating a trip used to send it to nobody: offers were only ever made
    # by UnmatchedTripRetryAgent's 15s polling loop, so the rider watched
    # "finding a driver" while no driver had been told the trip existed.
    # Riders gave up first — trips 391-393 in production were cancelled
    # having never received a single offer.
    #
    # Fire-and-forget so the rider's response isn't held up by the driver
    # query and push. The polling loop stays as the safety net: it skips
    # trips that already have a pending offer, so the two can't double-offer.
    if not trip.scheduled_at:
        async def _bg_dispatch(_trip_id: int = trip.id):
            try:
                from guardian_agent import guardian_agent
                await guardian_agent.unmatched_retry_agent.dispatch_pending_now(
                    session_maker=SessionLocal
                )
            except Exception as e:
                logging.warning(
                    "[create_trip] Immediate dispatch failed for trip %s "
                    "(retry loop will pick it up): %s", _trip_id, e,
                )
        asyncio.create_task(_bg_dispatch())

    # Sync trip to Firestore (non-blocking - don't delay API response)
    # IMPORTANT: use a fresh session — the request-scoped `db` closes when
    # the handler returns, causing "another operation is in progress" errors.
    if _HAS_FIRESTORE:
        _trip_snap = {
            "id": trip.id, "rider_id": trip.rider_id,
            "pickup_address": trip.pickup_address, "pickup_lat": trip.pickup_lat, "pickup_lng": trip.pickup_lng,
            "dropoff_address": trip.dropoff_address, "dropoff_lat": trip.dropoff_lat, "dropoff_lng": trip.dropoff_lng,
            "status": trip.status, "fare": trip.fare, "vehicle_type": trip.vehicle_type,
            "created_at": trip.created_at, "scheduled_at": trip.scheduled_at,
            "is_airport": trip.is_airport, "airport_code": trip.airport_code,
            "terminal": trip.terminal, "pickup_zone": trip.pickup_zone, "notes": trip.notes,
        }
        async def _bg_firestore_sync():
            try:
                async with SessionLocal() as _db:
                    rider_result = await _db.execute(select(User).where(User.id == _trip_snap["rider_id"]))
                    rider = rider_result.scalar_one_or_none()
                firestore_sync.sync_trip(
                    trip_id=_trip_snap["id"], rider_id=_trip_snap["rider_id"],
                    rider_name=f"{rider.first_name} {rider.last_name}" if rider else "Unknown",
                    rider_phone=rider.phone or "" if rider else "",
                    pickup_address=_trip_snap["pickup_address"], pickup_lat=_trip_snap["pickup_lat"], pickup_lng=_trip_snap["pickup_lng"],
                    dropoff_address=_trip_snap["dropoff_address"], dropoff_lat=_trip_snap["dropoff_lat"], dropoff_lng=_trip_snap["dropoff_lng"],
                    status=_trip_snap["status"], fare=_trip_snap["fare"], vehicle_type=_trip_snap["vehicle_type"],
                    created_at=_trip_snap["created_at"],
                    scheduled_at=_trip_snap["scheduled_at"], is_airport=_trip_snap["is_airport"],
                    airport_code=_trip_snap["airport_code"], terminal=_trip_snap["terminal"],
                    pickup_zone=_trip_snap["pickup_zone"], notes=_trip_snap["notes"],
                )
            except Exception as e:
                logging.error("Firestore sync on create_trip failed: %s", e)
        _safe_create_task(_bg_firestore_sync())

    # Notify the marketplace about the new scheduled ride — per-driver
    # fan-out, only to approved drivers in the ride's state whose tier can
    # serve it, bare body (user spec 2026-09-27: no price/addresses in the
    # push, no cross-state spam). See services/scheduled_broadcast.py.
    if trip.status == "scheduled" and trip.scheduled_at:
        from services.scheduled_broadcast import notify_new_scheduled_ride
        _safe_create_task(
            notify_new_scheduled_ride(trip.id),
            name=f"scheduled_broadcast_{trip.id}",
        )

    return _trip_dict(trip)

@router.get("/trips/{trip_id}/poll", dependencies=[Depends(_verify_api_key)])
async def poll_trip_status(trip_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Ultra-lightweight trip status poll — raw SQL only, no ORM User joins.
    Primary status channel for rider tracking screen (called every 3s)."""
    row = await db.execute(
        text("SELECT id, status, driver_id, rider_id, completed_at FROM trips WHERE id = :tid"),
        {"tid": trip_id},
    )
    r = row.fetchone()
    if not r:
        return {"status": "not_found"}
    if user.id not in (r.rider_id, r.driver_id) and user.role not in ("admin", "dispatch"):
        return {"status": "not_found"}
    return {"status": r.status or "unknown", "trip_id": r.id, "driver_id": r.driver_id}


@router.get("/trips/{trip_id}", dependencies=[Depends(_verify_api_key)])
async def get_trip(
    trip_id: int,
    rider_stats: bool = Query(False),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    # Ownership check: only rider, driver, or admin can view -- plus any
    # driver this trip was ever OFFERED to. The driver app verifies here
    # after a refused accept (another driver won the race) and after a
    # dispatch reassign; a 403 read as "cannot tell" and the app kept a
    # trip that was never its own (2026-10-28). The offer payload already
    # carried everything this returns, so nothing new is exposed.
    if user.id not in (trip.rider_id, trip.driver_id) and user.role != "admin":
        was_offered = False
        if user.role == "driver":
            was_offered = (await db.execute(
                select(DispatchOffer.id).where(
                    DispatchOffer.trip_id == trip.id,
                    DispatchOffer.driver_id == user.id,
                ).limit(1)
            )).scalar_one_or_none() is not None
        if not was_offered:
            raise HTTPException(403, "Not authorized to view this trip")
    d = _trip_dict_for_user(trip, user)
    # The pickup wait from the server's clock: a reopened app counts from
    # the real arrival, never from when the screen opened (2026-12-25).
    from services.pickup_wait import wait_fields
    d.update(wait_fields(trip))
    # Enrich with driver + active-vehicle info so a RESUMED rider screen
    # (tracking / Find-My) shows the same data as the live flow — _trip_dict
    # carries no driver/vehicle columns, and the legacy users.vehicle_*
    # columns are gone (multi-vehicle). Mirrors GET /trips/active.
    if trip.driver_id:
        try:
            _dr = await db.execute(select(User).where(User.id == trip.driver_id))
            _drv = _dr.scalar_one_or_none()
        except Exception as _derr:
            logging.warning("[GetTrip] driver load failed: %s", _derr)
            _drv = None
        if _drv:
            d["driver_name"] = f"{_drv.first_name or ''} {_drv.last_name or ''}".strip()
            d["driver_phone"] = _drv.phone or ""
            d["driver_photo_url"] = _abs_photo_url(_drv.photo_url) or ""
            _avg = getattr(_drv, "average_rating", None)
            d["driver_rating"] = round(float(_avg), 1) if _avg is not None else None
            _veh = None
            try:
                _vr = await db.execute(
                    select(Vehicle).where(
                        Vehicle.user_id == _drv.id,
                        Vehicle.is_active == True,
                    ).limit(1)
                )
                _veh = _vr.scalar_one_or_none()
            except Exception as _verr:
                logging.warning("[GetTrip] vehicle load failed: %s", _verr)
            d["vehicle_make"] = (_veh.make or "") if _veh else ""
            d["vehicle_model"] = (_veh.model or "") if _veh else ""
            d["vehicle_color"] = (_veh.color or "") if _veh else ""
            d["vehicle_plate"] = (_veh.plate or "") if _veh else ""
            d["vehicle_plate_state"] = _plate_state(_veh, _drv)
            d["vehicle_year"] = (str(_veh.year) if _veh.year else "") if _veh else ""
    # The rider's card in the driver's navigation (owner design 2026-11-02):
    # rides actually completed (exact), rating, days on Cruise, verified.
    # Asked once when the trip opens — the 8 s status poll skips it.
    if rider_stats and user.id == trip.driver_id and trip.rider_id:
        try:
            _rd = (await db.execute(select(User).where(User.id == trip.rider_id))).scalar_one_or_none()
            if _rd:
                _done = await db.execute(
                    select(func.count(Trip.id)).where(
                        Trip.rider_id == _rd.id, Trip.status == "completed"
                    )
                )
                d["rider_completed_trips"] = int(_done.scalar() or 0)
                _created = _rd.created_at
                if _created is not None and _created.tzinfo is None:
                    _created = _created.replace(tzinfo=timezone.utc)
                d["rider_days"] = (
                    max(0, (datetime.now(timezone.utc) - _created).days)
                    if _created is not None else None
                )
                _ravg = getattr(_rd, "average_rating", None)
                d["rider_rating"] = round(float(_ravg), 2) if _ravg is not None else None
                d["rider_verified"] = bool(_rd.is_verified)
        except Exception as _rerr:
            logging.warning("[GetTrip] rider stats failed: %s", _rerr)
    if rider_stats and user.id == trip.driver_id:
        # The panel's two switches, so a reopened trip shows them as set.
        try:
            from services import chain_pause
            _av = await chain_pause.availability(db, user.id, trip.id)
            d["driver_receiving"] = _av["receiving"]
            d["driver_last_trip"] = _av["last_trip"]
        except Exception as _aerr:
            logging.warning("[GetTrip] availability failed: %s", _aerr)
    return d

@router.get("/trips/available", dependencies=[Depends(_verify_api_key)])
async def get_available_trips(
    lat: float = Query(...), lng: float = Query(...), radius_km: float = Query(15.0),
    user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db),
):
    # Same ceiling the cascade uses, so browsing and being offered agree on
    # what is reachable. A client asking for more gets 500 miles.
    radius_km = min(float(radius_km), MAX_DISPATCH_RADIUS_KM)
    # Pre-filter with bounding box in SQL to avoid full table scan
    # ~1 degree lat = 111km, ~1 degree lng = 85km at 33N
    lat_delta = radius_km / 111.0
    lng_delta = radius_km / 85.0
    result = await db.execute(
        select(Trip).where(
            Trip.status == "requested",
            Trip.pickup_lat.isnot(None),
            Trip.pickup_lng.isnot(None),
            Trip.pickup_lat.between(lat - lat_delta, lat + lat_delta),
            Trip.pickup_lng.between(lng - lng_delta, lng + lng_delta),
        ).order_by(Trip.created_at.desc()).limit(50)
    )
    trips = result.scalars().all()

    # Distance is the only rule here. This used to also drop pickups outside
    # the driver's state; live work is now bounded by the 500-mile radius
    # instead, so a driver in Mobile can see and take a run that starts
    # across the Mississippi line. The same-state rule still applies, but
    # only to reserved rides, where it lives in routers/scheduled.py.
    nearby = []
    for t in trips:
        dist = _haversine(lat, lng, t.pickup_lat, t.pickup_lng)
        if dist > radius_km:
            continue
        nearby.append(_trip_dict_for_user(t, user))
    return nearby

@router.post("/trips/{trip_id}/accept", dependencies=[Depends(_verify_api_key)])
async def accept_trip(trip_id: int, body: AcceptTripIn, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    if user.id != body.driver_id or user.role != "driver":
        raise HTTPException(403, "Not authorized to accept trips for another driver")
    # A driver who was never offered this trip gets the same reach as every
    # offer path: minutes of driving to the pickup (services/pickup_eta.py),
    # measured before the row lock below. One holding an offer for it was
    # already chosen — by the cascade or by dispatch picking them by hand —
    # and is not second-guessed here.
    peek = (await db.execute(
        select(Trip.pickup_lat, Trip.pickup_lng, Trip.status).where(Trip.id == trip_id)
    )).first()
    was_offered = (await db.execute(
        select(DispatchOffer.id).where(
            DispatchOffer.trip_id == trip_id,
            DispatchOffer.driver_id == user.id,
            DispatchOffer.status == "pending",
        ).limit(1)
    )).first() is not None
    if (peek is not None and not was_offered and peek[2] == "requested"
            and peek[0] is not None and peek[1] is not None):
        from routers.dispatch import _minutes_for_trip, _state_for  # lazy: import cycle
        from services import pickup_eta
        eta = await pickup_eta.pickup_minutes_for(user, float(peek[0]), float(peek[1]))
        limit_min = pickup_eta.max_pickup_minutes(
            await _state_for(peek[0], peek[1]), _minutes_for_trip(trip_id),
        )
        if eta is None or eta.minutes > limit_min:
            raise HTTPException(403, "too_far_from_pickup")
    result = await db.execute(select(Trip).where(Trip.id == trip_id).with_for_update())
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.status != "requested":
        raise HTTPException(409, "Trip is no longer available")
    if trip.driver_id is not None:
        raise HTTPException(409, "Trip already has a driver")
    # A VIP waiting for the owner's approval of the driver's % (2026-12-14).
    from services.driver_share_policy import is_waiting_vip_approval
    if is_waiting_vip_approval(trip):
        logging.warning("[Accept] driver %s tried trip %s — waiting for the VIP approval",
                        body.driver_id, trip.id)
        raise HTTPException(409, "Trip is no longer available")
    trip.driver_id = body.driver_id
    trip.status = "driver_en_route"
    await db.commit()
    await db.refresh(trip)
    from services import cancel_fee as _cancel_fee
    _cancel_fee.remember_approach(trip.id, body.driver_id)
    # His access to the trip doc (firestore.rules) before the answer.
    if _HAS_FIRESTORE and firestore_sync:
        await firestore_sync.grant_trip_access_now(trip.id, body.driver_id)

    # Load driver + first vehicle once — reused for Firestore sync AND guest SMS
    _accept_driver = None
    _accept_vehicle = None
    try:
        _drv_r = await db.execute(select(User).where(User.id == body.driver_id))
        _accept_driver = _drv_r.scalar_one_or_none()
        _veh_r = await db.execute(
            select(Vehicle).where(
                Vehicle.user_id == body.driver_id,
                Vehicle.is_active == True,
            ).limit(1)
        )
        _accept_vehicle = _veh_r.scalar_one_or_none()
    except Exception as _load_err:
        logging.warning("[AcceptTrip] Failed to pre-load driver/vehicle: %s", _load_err)

    # Sync to Firestore (include vehicle info so rider can see plate/model)
    if _HAS_FIRESTORE:
        try:
            driver = _accept_driver
            veh = _accept_vehicle
            firestore_sync.sync_trip_status(
                trip_id=trip.id, status="driver_en_route",
                driver_id=body.driver_id,
                driver_name=f"{driver.first_name} {driver.last_name}" if driver else None,
                driver_phone=driver.phone if driver else None,
                driver_photo_url=driver.photo_url or "" if driver else None,
                vehicle_make=veh.make if veh else None,
                vehicle_model=veh.model if veh else None,
                vehicle_color=veh.color if veh else None,
                vehicle_plate=veh.plate if veh else None,
                vehicle_year=str(veh.year) if veh else None,
            )
        except Exception as e:
            logging.error("Firestore sync on accept_trip failed: %s", e)

    # Guest SMS: driver assigned (no-op if trip.guest_phone is empty).
    # Fired AFTER commit; uses the pre-loaded driver/vehicle above.
    try:
        if _accept_vehicle is None:
            class _VehStub:
                make = ""
                model = ""
                plate = ""
                year = ""
                color = ""
            _veh_for_sms = _VehStub()
        else:
            _veh_for_sms = _accept_vehicle
        await notify_guest_driver_assigned(db, trip, _accept_driver, _veh_for_sms)
    except Exception as _sms_err:
        logging.warning(
            "[SMS] notify_guest_driver_assigned failed for trip %s: %s",
            trip.id, _sms_err,
        )
    try:
        await email_guest_driver_assigned(db, trip, _accept_driver, _veh_for_sms)
    except Exception as _email_err:
        logging.warning(
            "[EMAIL] email_guest_driver_assigned failed for trip %s: %s",
            trip.id, _email_err,
        )

    # SSE instant push to rider — must await before returning HTTP response
    try:
        await event_bus.push_trip_update(trip.id, {
            "status": "driver_en_route",
            "trip_id": trip.id,
            "driver_id": body.driver_id,
        })
    except Exception as _sse_err:
        logging.warning("[SSE] accept_trip push failed: %s", _sse_err)

    # Socket.io: notify rider that driver was assigned (real-time update)
    try:
        _safe_create_task(notify_driver_assigned(
            trip_id=trip.id,
            driver_id=body.driver_id,
            driver_info={
                "driver_name": f"{user.first_name or ''} {user.last_name or ''}".strip() or "Your driver",
                "status": "driver_en_route",
            },
        ))
    except Exception as _socket_err:
        logging.warning("[Socket.io] driver_assigned emit failed: %s", _socket_err)

    # FCM push: "Driver Found" notification to rider
    try:
        rider_res = await db.execute(select(User).where(User.id == trip.rider_id))
        rider = rider_res.scalar_one_or_none()
        if rider and rider.fcm_token:
            driver_name = f"{user.first_name or ''} {user.last_name or ''}".strip() or "Your driver"
            await _send_fcm_push_async(rider.fcm_token, title="¡Conductor encontrado!",
                body=f"{driver_name} va en camino a recogerte.",
                title_en="Driver Found!",
                body_en=f"{driver_name} is on the way to pick you up.",
                locale=user_lang(rider),
                data={"type": "driver_found", "trip_id": str(trip_id)})
    except Exception as _fcm_err:
        logging.warning("[FCM] Driver found push failed: %s", _fcm_err)

    return _trip_dict_for_user(trip, user)

async def _release_or_capture_fee_on_cancel(trip) -> str:
    """Settle a cancelled trip's HOLD in one Stripe call (2026-08-05).

    fee > 0  → PARTIAL CAPTURE of exactly the cancellation fee: the fee
               is actually collected (it used to be credited to the
               driver without ever charging the rider) and Stripe
               releases the REMAINDER instantly — no refund, no days of
               waiting.
    fee == 0 → cancel the PaymentIntent: full release, instant.

    Returns the new payment_status. Never raises — a cancelled trip must
    finish cancelling even when Stripe is down; the fallback status
    'pending_refund' flags the hold for manual review instead of leaving
    it silently pinned to the rider's card for ~7 days.

    Call this from EVERY path that sets status='cancelled' while a hold
    may exist: rider cancel, dispatch-panel cancel (PATCH /status), the
    wait-timeout no-show agent and the scheduler auto-cancels. Before
    this helper only the rider path released holds.
    """
    fee_cents = int(round(float(trip.cancellation_fee or 0.0) * 100))
    if 0 < fee_cents < 50:
        fee_cents = 50  # Stripe minimum charge

    if not (_HAS_STRIPE and trip.stripe_payment_intent_id):
        # Lyft model (2026-08-26): a scheduled booking holds NOTHING up
        # front, so a late cancellation with no hold on file cannot
        # "capture" the fee — it is charged off-session instead. A missing
        # card or a declined fee never blocks the cancellation itself.
        from services.cancel_fee import cruise_pays as _cruise_pays
        if fee_cents > 0 and _HAS_STRIPE and _cruise_pays(trip):
            # CLAUDE.md #104: Cruise (or an agency's invoice) pays this
            # trip, so a fee is never taken from its rider's saved card.
            logging.info("[CancelHold] trip %s: fee $%.2f not charged — the rider does not pay this trip",
                         trip.id, fee_cents / 100.0)
        elif fee_cents > 0 and _HAS_STRIPE:
            try:
                async with SessionLocal() as _fee_db:
                    pm_r = await _fee_db.execute(
                        select(RiderPaymentMethod).where(
                            RiderPaymentMethod.user_id == trip.rider_id,
                            RiderPaymentMethod.method_type.in_(
                                ("stripe_card", "apple_pay", "google_pay")),
                            RiderPaymentMethod.stripe_pm_id.isnot(None),
                        ).order_by(
                            RiderPaymentMethod.is_default.desc(),
                            RiderPaymentMethod.created_at.asc(),
                        )
                    )
                    _pm = pm_r.scalars().first()
                    if _pm is None:
                        raise ValueError("no saved card")
                    rider_r = await _fee_db.execute(
                        select(User).where(User.id == trip.rider_id))
                    _rider_row = rider_r.scalar_one_or_none()
                    _customer_id = getattr(_rider_row, "stripe_customer_id", None)
                loop = asyncio.get_event_loop()
                _fee_pi = await asyncio.wait_for(
                    loop.run_in_executor(
                        None,
                        lambda: _stripe_mod.PaymentIntent.create(
                            amount=fee_cents,
                            currency="usd",
                            payment_method=_pm.stripe_pm_id,
                            **({"customer": _customer_id} if _customer_id else {}),
                            confirm=True,
                            off_session=True,
                            automatic_payment_methods={
                                "enabled": True, "allow_redirects": "never"},
                            metadata={
                                "trip_id": str(trip.id),
                                "rider_id": str(trip.rider_id),
                                "kind": "cancel_fee_off_session"},
                        ),
                    ),
                    timeout=10.0,
                )
                if getattr(_fee_pi, "status", "") == "succeeded":
                    trip.stripe_payment_intent_id = _fee_pi.id
                    logging.info(
                        "[CancelHold] trip %s: fee $%.2f charged off-session (no hold on file)",
                        trip.id, fee_cents / 100.0)
                    return "paid"
                logging.warning(
                    "[CancelHold] trip %s: off-session fee status %s — fee uncollected",
                    trip.id, getattr(_fee_pi, "status", ""))
            except Exception as e:
                logging.warning(
                    "[CancelHold] trip %s: off-session fee charge failed (%s) — fee uncollected",
                    trip.id, e)
        return trip.payment_status or "cancelled"
    if trip.payment_status not in ("held", "unpaid"):
        return trip.payment_status or "cancelled"

    loop = asyncio.get_event_loop()
    pi_id = trip.stripe_payment_intent_id

    try:
        existing = await asyncio.wait_for(
            loop.run_in_executor(
                None, _stripe_mod.PaymentIntent.retrieve, pi_id),
            timeout=10.0,
        )
    except Exception as e:
        logging.warning("[CancelHold] retrieve failed for trip %s: %s", trip.id, e)
        return "pending_refund"

    status = getattr(existing, "status", "")
    if status != "requires_capture":
        # ACH mid-flight, already captured, or already cancelled — the
        # dedicated cancel/refund branches of each caller handle these.
        if status == "canceled":
            return "cancelled"
        if status == "processing":
            return "pending_refund"
        return trip.payment_status or "cancelled"

    authorized = int(getattr(existing, "amount", 0) or 0)
    if fee_cents > 0:
        try:
            capture_amount = min(fee_cents, authorized) if authorized else fee_cents
            await asyncio.wait_for(
                loop.run_in_executor(
                    None,
                    lambda: _stripe_mod.PaymentIntent.capture(
                        pi_id, amount_to_capture=capture_amount),
                ),
                timeout=10.0,
            )
            logging.info(
                "[CancelHold] trip %s: fee $%.2f captured, remainder released instantly",
                trip.id, capture_amount / 100.0)
            return "paid"
        except Exception as e:
            logging.warning(
                "[CancelHold] partial capture failed for trip %s (%s) — releasing full hold, fee uncollected",
                trip.id, e)
            # Fall through to the plain release: freeing the rider's money
            # beats collecting our fee.
    try:
        await asyncio.wait_for(
            loop.run_in_executor(
                None, _stripe_mod.PaymentIntent.cancel, pi_id),
            timeout=10.0,
        )
        logging.info("[CancelHold] trip %s: hold released", trip.id)
        return "cancelled"
    except Exception as e:
        logging.warning("[CancelHold] release failed for trip %s: %s", trip.id, e)
        return "pending_refund"


async def _charge_fare_shortfall(
    trip: Trip, db: AsyncSession, shortfall_cents: int, collected_cents: int,
) -> tuple[int, bool]:
    if shortfall_cents < 50:
        return collected_cents, False
    pm_r = await db.execute(
        select(RiderPaymentMethod).where(
            RiderPaymentMethod.user_id == trip.rider_id,
            RiderPaymentMethod.method_type.in_(("stripe_card", "apple_pay", "google_pay")),
            RiderPaymentMethod.stripe_pm_id.isnot(None),
        ).order_by(
            RiderPaymentMethod.is_default.desc(),
            RiderPaymentMethod.created_at.asc(),
        )
    )
    pm = pm_r.scalars().first()
    rider_r = await db.execute(select(User).where(User.id == trip.rider_id))
    rider = rider_r.scalar_one_or_none()
    customer_id = getattr(rider, "stripe_customer_id", None) if rider else None
    if pm is None:
        logging.warning("[Capture] Trip %s shortfall UNCOLLECTED - no saved card", trip.id)
        return collected_cents, False
    try:
        extra = await stripe_call(
            _stripe_mod.PaymentIntent.create,
            amount=shortfall_cents,
            currency="usd",
            payment_method=pm.stripe_pm_id,
            **({"customer": customer_id} if customer_id else {}),
            confirm=True,
            off_session=True,
            automatic_payment_methods={"enabled": True, "allow_redirects": "never"},
            metadata={
                "trip_id": str(trip.id),
                "rider_id": str(trip.rider_id),
                "kind": "fare_shortfall",
            },
            idempotency_key=f"trip-shortfall-{trip.id}-{shortfall_cents}",
            timeout=15.0,
        )
    except Exception as exc:
        logging.warning("[Capture] Trip %s shortfall UNCOLLECTED: %s", trip.id, exc)
        return collected_cents, False
    if stripe_value(extra, "status") == "processing":
        return collected_cents, True
    if stripe_value(extra, "status") != "succeeded":
        return collected_cents, False
    try:
        await validate_trip_payment(db, trip, extra, "fare_shortfall", require_trip_metadata=True)
    except HTTPException as exc:
        logging.error("[Capture] Trip %s shortfall failed ownership validation: %s", trip.id, exc.detail)
        return collected_cents, False
    received = max(0, min(amount_received(extra), shortfall_cents))
    if received != shortfall_cents:
        logging.error(
            "[Capture] Trip %s shortfall amount mismatch: expected %s, received %s",
            trip.id, shortfall_cents, amount_received(extra),
        )
    return collected_cents + received, False


async def _charge_trip(trip, db: AsyncSession) -> dict:
    """Collect the final fare and report the exact cumulative amount received."""
    # Re-read under lock (review 2026-12-10): every caller hands over a copy
    # read before its own commit, and dispatch's «Paga Cruise»
    # (services/trip_cruise_pays.py) may have released the hold and made the
    # trip Cruise-paid since. The lock also makes «Paga Cruise» wait until
    # this charge is recorded. Same session = the same object, refreshed.
    if getattr(trip, "id", None) is not None:
        await db.flush()
        fresh = (await db.execute(
            select(Trip).where(Trip.id == trip.id).with_for_update()
            .execution_options(populate_existing=True)
        )).scalar_one_or_none()
        if fresh is not None and fresh is not trip and (
                fresh.funding_source == "dispatch_courtesy"
                or fresh.payment_status in ("paid", "not_required")):
            trip = fresh
    if trip.funding_source == "dispatch_courtesy":
        return {"status": "not_required", "payment_intent_id": None, "collected_cents": 0}
    if trip.payment_status == "paid":
        return {"status": "already_paid", "message": "Trip already charged"}
    # App Store review rider: never charged; the platform pays the driver.
    from services.platform_earnings import apply_review_test_funding
    apply_review_test_funding(trip)
    if trip.payment_status == "not_required" or float(trip.fare or 0.0) <= 0:
        return {"status": "not_required", "payment_intent_id": None, "collected_cents": 0}
    if not _HAS_STRIPE:
        trip.payment_status = "paid"
        await db.commit()
        return {"status": "mock_paid", "payment_intent_id": None}

    fare_cents = max(int(round(float(trip.fare or 0) * 100)), 50)
    collected_cents = await fare_collected_cents(db, trip.id)
    processing = False
    stripe_status = "failed"
    try:
        if trip.stripe_payment_intent_id:
            existing = await stripe_call(
                _stripe_mod.PaymentIntent.retrieve,
                trip.stripe_payment_intent_id,
            )
            await validate_trip_payment(db, trip, existing, "fare")
            stripe_status = stripe_value(existing, "status", "failed")
            main_succeeded = False
            if stripe_status == "requires_capture":
                remaining = max(0, fare_cents - collected_cents)
                capture_amount = min(remaining, amount_authorized(existing))
                if capture_amount <= 0:
                    raise ValueError("PaymentIntent has no capturable amount")
                intent = await stripe_call(
                    _stripe_mod.PaymentIntent.capture,
                    trip.stripe_payment_intent_id,
                    amount_to_capture=capture_amount,
                    idempotency_key=f"trip-capture-{trip.id}-{capture_amount}",
                )
                await validate_trip_payment(db, trip, intent, "fare")
                stripe_status = stripe_value(intent, "status", "failed")
                if stripe_status == "succeeded":
                    collected_cents = min(
                        fare_cents, max(collected_cents, capture_amount),
                    )
                    main_succeeded = True
            elif stripe_status == "succeeded":
                received = amount_received(existing)
                if received > fare_cents:
                    raise ValueError(
                        f"PaymentIntent received {received} above fare {fare_cents}"
                    )
                collected_cents = max(collected_cents, received)
                main_succeeded = True
            elif stripe_status == "processing":
                processing = True

            if main_succeeded and collected_cents < fare_cents:
                collected_cents, shortfall_processing = await _charge_fare_shortfall(
                    trip, db, fare_cents - collected_cents, collected_cents,
                )
                processing = processing or shortfall_processing
        else:
            pm_r = await db.execute(
                select(RiderPaymentMethod).where(
                    RiderPaymentMethod.user_id == trip.rider_id,
                    RiderPaymentMethod.method_type.in_(
                        ("stripe_card", "apple_pay", "google_pay", "bank_account")),
                    RiderPaymentMethod.stripe_pm_id.isnot(None),
                ).order_by(
                    case((RiderPaymentMethod.method_type == "bank_account", 1), else_=0),
                    RiderPaymentMethod.is_default.desc(),
                    RiderPaymentMethod.created_at.asc(),
                )
            )
            pm = pm_r.scalars().first()
            if pm is None:
                trip.payment_status = "failed"
                await db.commit()
                return {"status": "no_card", "payment_intent_id": None}
            rider_r = await db.execute(select(User).where(User.id == trip.rider_id))
            rider = rider_r.scalar_one_or_none()
            customer_id = getattr(rider, "stripe_customer_id", None) if rider else None
            intent = await stripe_call(
                _stripe_mod.PaymentIntent.create,
                amount=fare_cents,
                currency="usd",
                payment_method=pm.stripe_pm_id,
                **({"customer": customer_id} if customer_id else {}),
                confirm=True,
                off_session=True,
                automatic_payment_methods={"enabled": True, "allow_redirects": "never"},
                metadata={
                    "trip_id": str(trip.id),
                    "rider_id": str(trip.rider_id),
                    "kind": "fare",
                },
                idempotency_key=f"trip-fare-{trip.id}-{fare_cents}",
            )
            await validate_trip_payment(db, trip, intent, "fare", require_trip_metadata=True)
            trip.stripe_payment_intent_id = stripe_value(intent, "id")
            stripe_status = stripe_value(intent, "status", "failed")
            if stripe_status == "succeeded":
                received = amount_received(intent)
                if received > fare_cents:
                    raise ValueError("Direct charge exceeded the final fare")
                collected_cents = max(collected_cents, received)
            elif stripe_status == "processing":
                processing = True

        if collected_cents >= fare_cents:
            trip.payment_status = "paid"
        elif collected_cents > 0:
            trip.payment_status = "partial"
        elif processing:
            trip.payment_status = "processing"
        else:
            trip.payment_status = "failed"
        await db.commit()
        return {
            "status": stripe_status,
            "payment_status": trip.payment_status,
            "payment_intent_id": trip.stripe_payment_intent_id,
            "amount": collected_cents,
            "collected_cents": collected_cents,
        }
    except asyncio.TimeoutError:
        logging.error("[Capture] Stripe timeout for trip %s", trip.id)
        trip.payment_status = "partial" if collected_cents > 0 else "pending"
        await db.commit()
        return {
            "status": "timeout",
            "payment_status": trip.payment_status,
            "payment_intent_id": trip.stripe_payment_intent_id,
            "collected_cents": collected_cents,
        }
    except Exception as exc:
        logging.error("[Capture] Failed for trip %s: %s", trip.id, exc)
        trip.payment_status = "partial" if collected_cents > 0 else "failed"
        await db.commit()
        return {
            "status": "failed",
            "payment_status": trip.payment_status,
            "payment_intent_id": trip.stripe_payment_intent_id,
            "collected_cents": collected_cents,
            "error": str(exc),
        }


@router.post("/trips/{trip_id}/charge", dependencies=[Depends(_verify_api_key)])
async def charge_trip_endpoint(trip_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Manually charge the rider's saved card for a completed trip."""
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    is_owner_rider = user.role == "rider" and trip.rider_id == user.id
    is_assigned_driver = user.role == "driver" and trip.driver_id == user.id
    if not (is_owner_rider or is_assigned_driver or user.role == "admin"):
        raise HTTPException(403, "Not authorized")
    if trip.status != "completed":
        raise HTTPException(400, f"Trip is not completed (status: {trip.status})")
    result = await _charge_trip(trip, db)
    try:
        from services.completed_trip_settlement import settle_completed_trip
        collected = result.get("collected_cents")
        amount = collected / 100.0 if collected is not None else None
        await settle_completed_trip(db, trip, collected_amount=amount)
        await db.commit()
    except Exception as e:
        logging.error("[Charge] driver split failed for trip %s: %s", trip_id, e)
    return result


@router.post("/trips/{trip_id}/refund", dependencies=[Depends(_verify_api_key)])
async def refund_trip_endpoint(
    trip_id: int,
    amount: float = Body(None, description="Partial refund amount; omit for full refund"),
    reason: str = Body("requested_by_customer"),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Refund real Stripe money; never represent a database-only refund."""
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if user.role not in ("admin",) and trip.rider_id != user.id:
        raise HTTPException(403, "Not authorized to refund this trip")
    if amount is not None and (not math.isfinite(amount) or amount <= 0):
        raise HTTPException(400, "Refund amount must be positive and finite")
    if not _HAS_STRIPE:
        raise HTTPException(503, "Stripe not configured")
    return await execute_trip_refund(
        db,
        trip,
        amount_cents=None if amount is None else int(round(amount * 100)),
        reason=reason,
        stripe_module=_stripe_mod,
    )


# ═══════════════════════════════════════════════════════════════════
#  MID-TRIP ROUTE CHANGES (multi-stop v1, 2026-08-05)
#
#  The rider adds ONE extra stop, or moves the destination, while the
#  trip is live. The client computes the street-routed extra with the
#  same anchored per-mile/per-minute rates it priced the trip with
#  (Directions delta + $2.50 stop fee) — the server clamps money to an
#  honest band, persists, folds it into `fare`, mirrors to Firestore
#  (routeVersion bump) and pushes the driver a high-priority FCM so a
#  driver inside Google Maps comes back to Cruise.
# ═══════════════════════════════════════════════════════════════════

class TripStopIn(BaseModel):
    lat: float
    lng: float
    label: str = ""
    extra_cents: int = 250


class TripDestinationIn(BaseModel):
    lat: float
    lng: float
    label: str = ""
    new_fare: Optional[float] = None


# Statuses in which the route may still change. `completed`/`cancelled`
# are terminal; `requested` has no driver to notify and the rider can
# simply cancel and re-request there.
_ROUTE_CHANGE_STATUSES = ("accepted", "driver_en_route", "arrived", "in_trip")


async def _notify_driver_route_change(db, trip, title: str, body_text: str,
                                      *, title_en: str = None, body_en: str = None):
    """FCM to the driver — high priority so a phone sitting in Google
    Maps surfaces the banner; tapping it lands back in the Cruise trip."""
    if not trip.driver_id:
        return
    drv = (await db.execute(select(User).where(User.id == trip.driver_id))).scalar_one_or_none()
    if drv and drv.fcm_token:
        _safe_create_task(_send_fcm_push_async(
            drv.fcm_token,
            title=title,
            body=body_text,
            title_en=title_en,
            body_en=body_en,
            locale=user_lang(drv),
            data={"type": "route_change", "trip_id": str(trip.id)},
        ))


async def _push_ride_live_activity(trip_id: int, new_status: str):
    """Repaint/end the RIDER's Live Activity (the lock-screen trip card)
    from the server's side, so it stays true while the app is backgrounded
    or killed. Fail-soft everywhere: no APNs creds, no token, no row —
    silent no-op. Runs in its own session; never blocks the transition.

    Only the statuses the server can speak truthfully about: en_route is
    excluded on purpose — the pickup ETA needs the driver's live position,
    which the app has and the server does not, so the card's approach leg
    belongs to the client."""
    try:
        from services import apns_liveactivity
        if not apns_liveactivity.apns_configured():
            return
        async with SessionLocal() as db:
            trip = (await db.execute(
                select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
            if not trip or not trip.rider_id:
                return
            rider = (await db.execute(
                select(User).where(User.id == trip.rider_id))).scalar_one_or_none()
            token = getattr(rider, "apns_la_ride_token", None) if rider else None
            if not token:
                return

            if new_status in ("completed", "cancelled"):
                outcome = await apns_liveactivity.end_ride_live_activity(
                    ride_token=token)
                if outcome == "stale":
                    rider.apns_la_ride_token = None
                    await db.commit()
                return

            phase = {"arrived": "arrived", "in_trip": "on_trip"}.get(new_status)
            if phase is None:
                return

            driver = None
            if trip.driver_id:
                driver = (await db.execute(
                    select(User).where(User.id == trip.driver_id))
                ).scalar_one_or_none()
            driver_name = (getattr(driver, "first_name", "") or "").strip()
            driver_photo = getattr(driver, "photo_url", None) or ""
            if driver_photo:
                from utils.helpers import _abs_photo_url
                driver_photo = _abs_photo_url(driver_photo) or ""
            rating = getattr(driver, "average_rating", None) or 5.0

            now = int(time.time())
            started = trip.started_at if phase == "on_trip" else (
                getattr(trip, "arrived_at", None) or getattr(trip, "driver_assigned_at", None))
            if started is not None and started.tzinfo is None:
                started = started.replace(tzinfo=timezone.utc)
            started_ts = int(started.timestamp()) if started else now
            # ETA: the app owns the precise one (live GPS); from the server
            # the card gets the same 24 mph urban fallback the app itself
            # uses, so a backgrounded repaint never shows a wilder number.
            eta_min = 0
            if phase == "on_trip" and trip.pickup_lat and trip.dropoff_lat:
                miles = _haversine(
                    trip.pickup_lat, trip.pickup_lng,
                    trip.dropoff_lat, trip.dropoff_lng) * 0.621371
                eta_min = max(1, int(miles / 0.4))
            dropoff_ts = now + eta_min * 60

            tier = vehicle_tiers.normalize_tier(
                getattr(trip, "vehicle_type", None))
            car_image = ("CarSuv" if tier in ("premium", "vip")
                         else "CarEconomy" if tier == "compact"
                         else "CarSedan")

            # Lyft-style card (owner 2026-11-09): the car and its plate, in
            # the rider's language — the same line the app writes.
            lang = user_lang(rider)
            car_line, plate = "", ""
            if trip.driver_id:
                from routers.drivers import _get_active_vehicle
                veh = await _get_active_vehicle(db, trip.driver_id)
                if veh is not None:
                    car_line = vehicle_car_line(veh.make, veh.model, veh.color, lang)
                    plate = (veh.plate or "").strip().upper()

            alert = None
            if phase == "arrived":
                # The one repaint that must be SEEN: it breaks the island
                # out and raises the lock-screen banner. In the rider's
                # language (it was always "Your driver is here").
                alert = {
                    **driver_arrived_live_alert(driver_name, car_line, plate, lang),
                    "sound": "default",
                }
            outcome = await apns_liveactivity.update_ride_live_activity(
                ride_token=token,
                phase=phase,
                started_at=started_ts,
                dropoff_at=dropoff_ts,
                dropoff_address=(trip.dropoff_address or "")[:120],
                driver_name=driver_name,
                driver_rating=f"{rating:.1f}",
                driver_photo_url=driver_photo,
                car_image=car_image,
                car_line=car_line,
                plate=plate,
                alert=alert,
            )
            if outcome == "stale":
                rider.apns_la_ride_token = None
                await db.commit()
    except Exception as e:
        logging.warning("[RideLA] push failed for trip %s: %s", trip_id, e)


@router.post("/trips/{trip_id}/stops", dependencies=[Depends(_verify_api_key)])
async def add_trip_stop(trip_id: int, body: TripStopIn,
                        user: User = Depends(_get_current_user),
                        db: AsyncSession = Depends(get_db)):
    result = await db.execute(select(Trip).where(Trip.id == trip_id).with_for_update())
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.rider_id != user.id and user.role not in ("admin", "dispatch"):
        raise HTTPException(403, "Not your trip")
    if (trip.status or "") not in _ROUTE_CHANGE_STATUSES:
        raise HTTPException(409, f"Trip cannot add a stop from status {trip.status}")
    if not (-90.0 <= body.lat <= 90.0 and -180.0 <= body.lng <= 180.0):
        raise HTTPException(400, "Invalid coordinates")
    existing = []
    if trip.stops:
        try:
            existing = json.loads(trip.stops) or []
        except Exception:
            existing = []
    if existing:
        raise HTTPException(409, "Trip already has a stop (one per trip)")

    route_update = None
    if trip.pricing_quote_id:
        extra = 250
    else:
        extra = int(body.extra_cents)
        if extra < 250:
            extra = 250
        if extra > 20000:
            raise HTTPException(400, "Stop extra out of range")

    stop = {
        "lat": body.lat,
        "lng": body.lng,
        "label": (body.label or "").strip()[:200],
        "extra_cents": extra,
        "added_at": utc_now().isoformat(),
    }
    if trip.pricing_quote_id:
        from services.trip_route_pricing import reprice_quoted_trip
        route_update = await reprice_quoted_trip(db, trip, stop=stop)
    else:
        trip.fare = round((trip.fare or 0.0) + extra / 100.0, 2)
    trip.stops = json.dumps([stop])
    await db.commit()

    if _HAS_FIRESTORE:
        try:
            firestore_sync.sync_trip_route_change(
                trip.id, stops=[stop], fare=trip.fare, change_type="stop_added")
        except Exception as e:
            logging.error("[Stops] Firestore sync failed for %s: %s", trip.id, e)
    await _notify_driver_route_change(
        db, trip, "Nueva parada agregada",
        stop["label"] or "El pasajero agregó una parada — abre Cruise",
        title_en="New stop added",
        body_en=stop["label"] or "The rider added a stop — open Cruise")
    logging.info("[Stops] Trip %s: stop added (+$%.2f) by user %s",
                 trip.id, extra / 100.0, user.id)
    return {"status": "ok", "stops": [stop], "fare": trip.fare, "pricing": route_update}


@router.patch("/trips/{trip_id}/destination", dependencies=[Depends(_verify_api_key)])
async def change_trip_destination(trip_id: int, body: TripDestinationIn,
                                  user: User = Depends(_get_current_user),
                                  db: AsyncSession = Depends(get_db)):
    result = await db.execute(select(Trip).where(Trip.id == trip_id).with_for_update())
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.rider_id != user.id and user.role not in ("admin", "dispatch"):
        raise HTTPException(403, "Not your trip")
    if (trip.status or "") not in _ROUTE_CHANGE_STATUSES:
        raise HTTPException(409, f"Trip cannot change destination from status {trip.status}")
    if not (-90.0 <= body.lat <= 90.0 and -180.0 <= body.lng <= 180.0):
        raise HTTPException(400, "Invalid coordinates")

    route_update = None
    if trip.pricing_quote_id:
        from services.trip_route_pricing import reprice_quoted_trip
        route_update = await reprice_quoted_trip(
            db, trip, destination={"lat": body.lat, "lng": body.lng},
        )
    trip.dropoff_lat = body.lat
    trip.dropoff_lng = body.lng
    if (body.label or "").strip():
        trip.dropoff_address = body.label.strip()[:300]
    if not trip.pricing_quote_id and body.new_fare is not None:
        if not (3.0 <= body.new_fare <= 500.0):
            raise HTTPException(400, "Fare out of range")
        trip.fare = round(body.new_fare, 2)
    await db.commit()

    if _HAS_FIRESTORE:
        try:
            firestore_sync.sync_trip_route_change(
                trip.id,
                dropoff={"lat": body.lat, "lng": body.lng, "label": trip.dropoff_address},
                fare=trip.fare,
                change_type="destination_changed")
        except Exception as e:
            logging.error("[Stops] Firestore sync failed for %s: %s", trip.id, e)
    await _notify_driver_route_change(
        db, trip, "Destino cambiado",
        trip.dropoff_address or "El pasajero cambió el destino — abre Cruise",
        title_en="Destination changed",
        body_en=trip.dropoff_address or "The rider changed the destination — open Cruise")
    logging.info("[Stops] Trip %s: destination changed by user %s", trip.id, user.id)
    return {"status": "ok", "dropoff_address": trip.dropoff_address, "fare": trip.fare, "pricing": route_update}


@router.get("/trips/{trip_id}/fare-breakdown", dependencies=[Depends(_verify_api_key)])
async def get_fare_breakdown(trip_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Fare breakdown / receipt for a trip.

    `items` are the trip's real price split by the engine that priced it
    (services/fare_receipt.py) and always add up to `total` to the cent:
    what the rider pays (fare + tip - refunds), or for a cancelled trip the
    fee charged; before the trip ends, what it is quoted to charge. The flat
    fields of the old shape stay, filled from the same computation.
    """
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.rider_id != user.id and trip.driver_id != user.id and user.role not in ("admin",):
        raise HTTPException(403, "Not authorized")
    surge_mult = trip.surge_multiplier or 1.0
    wait_charge = trip.wait_time_charge or 0.0
    cancel_fee = trip.cancellation_fee or 0.0
    tip = trip.tip_amount or 0.0
    scheduled_surcharge = trip.scheduled_surcharge or 0.0
    airport_fee_applied = trip.airport_fee_applied or 0.0
    meet_greet_fee = trip.meet_greet_fee or 0.0
    # Get payment method info for receipts
    payment_method_display = None
    if trip.rider_id:
        pm_result = await db.execute(
            select(RiderPaymentMethod)
            .where(RiderPaymentMethod.user_id == trip.rider_id, RiderPaymentMethod.is_default == True)
        )
        pm = pm_result.scalar_one_or_none()
        if pm:
            payment_method_display = pm.display_name  # e.g. "Visa **** 4242"
    # Driver first name — required on the electronic receipt by
    # Fla. Stat. § 627.748(6).
    driver_first_name = None
    if trip.driver_id:
        drv_result = await db.execute(
            select(User).where(User.id == trip.driver_id)
        )
        drv = drv_result.scalar_one_or_none()
        if drv:
            driver_first_name = drv.first_name
    # Generate receipt number
    receipt_number = f"CR-{trip.id:08d}"
    original_cents = getattr(trip, "original_fare_cents", None)
    promo_cents = getattr(trip, "rider_promo_total_cents", None)
    original_fare = original_cents / 100.0 if original_cents is not None else None
    promo_total = promo_cents / 100.0 if promo_cents is not None else None
    if trip.funding_source == "platform_courtesy" and not trip.fare:
        payment_method_display = "Cortesía — sin cargo" if user_lang(user) == "es" else "Courtesy — no charge"
    elif not trip.fare and int(trip.cruise_cash_cents or 0) > 0:
        payment_method_display = "Cruise Cash"
    # Receipt lines last: every query above is done, so a failure here can't
    # leave the session unusable — it falls back to one honest fare line.
    from services.fare_receipt import build_receipt, fallback_receipt, load_receipt_inputs
    try:
        pricing_config, quote_request = await load_receipt_inputs(db, trip)
        built = build_receipt(trip, config=pricing_config, quote_request=quote_request)
    except Exception as e:
        logging.error("[FareBreakdown] get_fare_breakdown: receipt lines failed for trip %s (user %s): %s",
                      trip.id, user.id, e, exc_info=True)
        built = fallback_receipt(trip)
    receipt = built["receipt"]
    legacy = built["legacy"]
    out = {
        "trip_id": trip.id,
        "receipt_number": receipt_number,
        "driver_first_name": driver_first_name,
        "items": receipt["items"],
        "taxes": receipt["taxes"],
        "currency": receipt["currency"],
        "issued_at": receipt["issued_at"],
        "is_final": receipt["is_final"],
        "subtotal_cents": receipt["subtotal_cents"],
        "total_cents": receipt["total_cents"],
        "fare": receipt["fare"],
        "pricing_inputs": receipt["pricing_inputs"],
        "trip_duration_minutes": trip.duration,
        "base_fare": legacy["base_fare"],
        "distance_miles": legacy["distance_miles"],
        "per_mile_rate": legacy["per_mile_rate"],
        "mileage_charge": legacy["mileage_charge"],
        "duration_minutes": legacy["duration_minutes"],
        "per_minute_rate": legacy["per_minute_rate"],
        "time_charge": legacy["time_charge"],
        "subtotal": receipt["subtotal"],
        "surge_multiplier": surge_mult,
        "surge_extra": legacy["surge_extra"],
        "wait_time_minutes": trip.wait_time_minutes or 0,
        "wait_time_charge": wait_charge,
        "cancellation_fee": cancel_fee,
        "scheduled_surcharge": scheduled_surcharge,
        "airport_fee": airport_fee_applied,
        "meet_greet_fee": meet_greet_fee,
        "tip_amount": tip,
        "total": receipt["total"],
        "original_fare": original_fare,
        "promo_total": promo_total,
        "promotion_discount": round(original_fare - promo_total, 2) if original_fare is not None and promo_total is not None else None,
        "is_courtesy": trip.funding_source == "platform_courtesy",
        "funding_source": trip.funding_source,
        "cruise_cash": int(trip.cruise_cash_cents or 0) / 100.0,
        "driver_fare": int(trip.driver_fare_cents) / 100.0 if trip.driver_fare_cents is not None else None,
        "platform_credit": int(trip.platform_credit_cents or 0) / 100.0,
        "platform_credit_applied": int(trip.platform_credit_applied_cents or 0) / 100.0,
        "pricing_version": trip.pricing_version,
        "quoted_distance_miles": trip.quoted_distance_miles,
        "platform_fee": trip.platform_fee,
        "driver_earnings": trip.driver_earnings,
        "refund_amount": trip.refund_amount or 0.0,
        "refund_status": trip.refund_status,
        "payment_method": payment_method_display,
        "pickup_address": trip.pickup_address,
        "dropoff_address": trip.dropoff_address,
        "completed_at": trip.completed_at.isoformat() if trip.completed_at else None,
    }
    # The new receipt's map, hours, driver and car (2026-12-14) — extra keys
    # only; each part fails on its own (services/trip_receipt_context.py).
    from services.trip_receipt_context import receipt_context
    out.update(await receipt_context(db, trip, user))
    return out


# ── The receipt as a PDF and by email (owner 2026-12-14, drawing
# UYudYaqArtSnUrpsRJ3FRt): the rider's own trip, once it has ended; built
# from the same fare-breakdown dict, so the lines add up to the total.

async def _ended_trip_receipt(trip_id: int, user: User, db: AsyncSession) -> dict:
    trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.rider_id != user.id:
        raise HTTPException(403, "Not authorized")
    status = (trip.status or "").lower()
    if status != "completed" and not status.startswith("cancel"):
        raise HTTPException(409, "The receipt is ready when the trip ends")
    return await get_fare_breakdown(trip_id, user=user, db=db)


def _receipt_lang(lang: Optional[str], user: User) -> str:
    return lang if lang in ("es", "en") else user_lang(user)


@router.get("/trips/{trip_id}/receipt.pdf", dependencies=[Depends(_verify_api_key)])
async def download_trip_receipt(trip_id: int, lang: Optional[str] = Query(None),
                                user: User = Depends(_get_current_user),
                                db: AsyncSession = Depends(get_db)):
    from services.trip_receipt_doc import receipt_pdf
    breakdown = await _ended_trip_receipt(trip_id, user, db)
    try:
        pdf = await asyncio.to_thread(receipt_pdf, breakdown, _receipt_lang(lang, user))
    except Exception:
        logging.exception("[Receipt] PDF for trip %s failed", trip_id)
        raise HTTPException(503, "The receipt PDF is not available right now")
    return Response(content=pdf, media_type="application/pdf", headers={
        "Content-Disposition": f'attachment; filename="cruise_receipt_{trip_id}.pdf"'})


@router.post("/trips/{trip_id}/receipt/email", dependencies=[Depends(_verify_api_key)])
async def email_trip_receipt(trip_id: int, lang: Optional[str] = Query(None),
                             user: User = Depends(_get_current_user),
                             db: AsyncSession = Depends(get_db)):
    """Sends the receipt to the account's own email — never another
    address (the app cannot pick one)."""
    from services.email_sms_service import _send_email
    from services.trip_receipt_doc import mask_email, receipt_email
    breakdown = await _ended_trip_receipt(trip_id, user, db)
    email = (user.email or "").strip()
    if "@" not in email:
        raise HTTPException(409, "No email on file")
    subject, html_body, text_body = receipt_email(breakdown, _receipt_lang(lang, user))
    try:
        sent = await asyncio.to_thread(_send_email, email, subject, html_body,
                                       {"message": text_body}, True)
    except Exception as exc:
        logging.warning("[Receipt] email for trip %s to %s raised: %s", trip_id, mask_email(email), exc)
        sent = False
    if not sent:
        logging.warning("[Receipt] email for trip %s to %s was not sent", trip_id, mask_email(email))
        raise HTTPException(502, "The email could not be sent")
    logging.info("[Receipt] trip %s receipt emailed to %s", trip_id, mask_email(email))
    return {"sent": True, "to": mask_email(email)}


# ── Pickup PIN handshake (2026-09-12) ────────────────────────────────────
# The rider's Find-My screen shows a 4-letter code (pickup_pin). When the
# ~2 m proximity handshake can't fire (dead GPS, parking garage), the rider
# reads it out and the DRIVER types it in — a correct code writes the same
# rider_confirmed_pickup flag the proximity path writes, unlocking Start Ride.

class PickupPinIn(BaseModel):
    pin: str

    @field_validator("pin")
    @classmethod
    def _four_chars(cls, v: str) -> str:
        v = (v or "").strip().upper()
        # New trips generate 4 LETTERS (2026-09-19); digits stay accepted so
        # codes issued before the letters cutover can still be confirmed.
        if not re.fullmatch(r"[A-Z0-9]{4}", v):
            raise ValueError("pin must be exactly 4 letters")
        return v


_PIN_CONFIRM_STATUSES = (
    "accepted", "driver_assigned", "driver_en_route", "driver_enroute",
    "arrived", "arrived_at_pickup", "arrived_pickup", "driver_arrived",
)

# Brute-force guard: 4 letters from a 23-letter set ≈ 280k combos, so wrong
# attempts per trip are capped — after _PIN_MAX_ATTEMPTS inside the window
# the trip locks out and the proximity path (or a fresh window) is the way in.
_PIN_MAX_ATTEMPTS = 5
_PIN_WINDOW_SECONDS = 600
_pin_attempts: dict[int, tuple[int, float]] = {}  # trip_id -> (wrong, window_start)

# First build whose Find-My screen reads the code from GET /trips/{id}
# (2026-11-03). Its riders never get the code mirrored onto the Firestore
# trip doc: every signed-in account can read that doc (firestore.rules,
# trips: `|| isAuthenticated()`), so a driver could lift the code there and
# start the ride without the rider. Older builds — and riders whose app
# reported no build — still get it: their Find-My screen reads only that
# doc, and with no code shown the ride cannot start at all.
PICKUP_PIN_API_FIRST_BUILD = 757


def _app_build(app_version) -> int | None:
    """757 from "1.1.8+757"; None when there is no build to read."""
    try:
        return int(str(app_version or "").rsplit("+", 1)[1])
    except (IndexError, ValueError):
        return None


async def _mirror_pickup_pin(db, trip) -> None:
    """The code onto trips/sql_<id>, only for a rider whose app needs it."""
    if not (_HAS_FIRESTORE and firestore_sync and trip.pickup_pin):
        return
    rider_version = (await db.execute(
        select(User.app_version).where(User.id == trip.rider_id)
    )).scalar_one_or_none()
    build = _app_build(rider_version)
    if build is not None and build >= PICKUP_PIN_API_FIRST_BUILD:
        return
    try:
        firestore_sync.sync_pickup_pin(trip.id, trip.pickup_pin)
    except Exception as e:
        logging.warning("[PickupPin] mirror failed for trip %s: %s", trip.id, e)


def _plate_state(veh, drv) -> str:
    """The two letters of the state the driver's plate is from, for the
    rider's plate drawing (owner 2026-12-11: a Florida plate for Florida
    drivers, an Alabama one for Alabama): the vehicle's registration, else
    the plate given at onboarding, else where the driver drives."""
    for raw in (getattr(veh, "plate_state", None),
                getattr(drv, "plate_state", None),
                getattr(drv, "drive_state", None)):
        st = (raw or "").strip().upper()
        if len(st) == 2 and st.isalpha():
            return st
    return ""


# ── The rider's note for the driver (owner 2026-12-10) ──────────────────
# "Estoy en la puerta principal": typed at booking, and now also editable
# from the reserved-trip page until the pickup. `notes` is a shared column:
# the booking writes "Stop:" / "Flight:" lines, the wait timer a
# "Wait started:" stamp and the web widget a "Web booking" line — those
# stay; only the rider's own words are replaced.
RIDER_NOTE_MAX = 60
_SYSTEM_NOTE_PREFIXES = ("Stop:", "Flight:", "Wait started:")
_RIDER_NOTE_STATUSES = {
    "scheduled", "scheduled_accepted", "scheduled_active",
    "requested", "accepted", "driver_en_route", "arrived",
}


def _with_rider_note(notes: Optional[str], note: str) -> Optional[str]:
    """[notes] with its rider lines replaced by [note] (empty = removed)."""
    keep = [
        line for line in (notes or "").split("\n")
        if line.strip() and (
            line.strip().startswith(_SYSTEM_NOTE_PREFIXES)
            or line.strip().lower().startswith("web booking")
        )
    ]
    if note:
        keep.append(note)
    return "\n".join(keep) or None


class RiderNoteIn(BaseModel):
    note: str = ""

    @field_validator("note")
    @classmethod
    def _clean(cls, v: str) -> str:
        v = " ".join((v or "").split())
        if len(v) > RIDER_NOTE_MAX:
            raise ValueError(f"note longer than {RIDER_NOTE_MAX} characters")
        return v


@router.put("/trips/{trip_id}/rider-note", dependencies=[Depends(_verify_api_key)])
async def set_rider_note(trip_id: int, body: RiderNoteIn,
                         user: User = Depends(_get_current_user),
                         db: AsyncSession = Depends(get_db)):
    """The trip's rider sets (or clears) the note the driver reads."""
    result = await db.execute(
        select(Trip).where(Trip.id == trip_id).with_for_update())
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.rider_id != user.id:
        raise HTTPException(403, "Only the trip's rider can change its note")
    if (trip.status or "").lower() not in _RIDER_NOTE_STATUSES:
        raise HTTPException(409, "The pickup already happened")
    trip.notes = _with_rider_note(trip.notes, body.note)
    await db.commit()
    if _HAS_FIRESTORE and firestore_sync:
        try:
            firestore_sync.sync_trip_notes(trip.id, trip.notes or "")
        except Exception as e:
            logging.warning("[RiderNote] mirror failed for trip %s: %s", trip.id, e)
    return {"trip_id": trip.id, "note": body.note, "notes": trip.notes or ""}


@router.post("/trips/{trip_id}/pickup-pin/confirm", dependencies=[Depends(_verify_api_key)])
async def confirm_pickup_pin(trip_id: int, body: PickupPinIn,
                             user: User = Depends(_get_current_user),
                             db: AsyncSession = Depends(get_db)):
    """Driver submits the 4-letter pickup code the rider read out."""
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if user.role != "driver" or trip.driver_id != user.id:
        raise HTTPException(403, "Only the assigned driver can confirm the pickup code")

    raw = (trip.status or "").lower()
    if raw in ("in_trip", "on_trip", "in_progress", "trip_started", "rider_onboard"):
        return {"status": "ok", "already": True}
    if raw not in _PIN_CONFIRM_STATUSES:
        raise HTTPException(409, f"Trip cannot be confirmed from status {trip.status}")

    if not trip.pickup_pin:
        # Trips created before the column existed get their code here; the
        # rider sees it on the next trip-doc mirror / payload refresh.
        trip.pickup_pin = _gen_pickup_pin()
        await db.commit()
        await _mirror_pickup_pin(db, trip)

    now = time.time()
    wrong, window_start = _pin_attempts.get(trip_id, (0, now))
    if now - window_start > _PIN_WINDOW_SECONDS:
        wrong, window_start = 0, now
    if wrong >= _PIN_MAX_ATTEMPTS:
        _security_audit_log("PICKUP_PIN_LOCKOUT", "pin_confirm", f"trip_id={trip_id}")
        raise HTTPException(429, "Too many attempts — try again later")

    if body.pin != trip.pickup_pin:
        _pin_attempts[trip_id] = (wrong + 1, window_start)
        _security_audit_log("PICKUP_PIN_WRONG", "pin_confirm",
                            f"trip_id={trip_id} driver_id={user.id}")
        raise HTTPException(403, "Invalid pickup code")
    _pin_attempts.pop(trip_id, None)

    # Same flag the rider's own proximity write sets — the driver's listener
    # morphs "Waiting for your rider" into Start Ride the moment it lands.
    synced = False
    if _HAS_FIRESTORE and firestore_sync:
        try:
            # Off the event loop (owner 2026-12-12, "cuando el conductor mete
            # el código se tarda"): the Admin SDK blocks on gRPC and its
            # retry backs off, and on the loop that stalled every request.
            synced = bool(await asyncio.to_thread(
                firestore_sync.sync_rider_confirmed_pickup, trip.id))
        except Exception as e:
            logging.error("[PickupPin] Firestore sync failed for %s: %s", trip.id, e)
    if not synced:
        raise HTTPException(503, "Could not notify the driver app")

    # No push to the driver who typed the code (owner 2026-12-12,
    # https://claude.ai/artifact/RYCSVoCtDLb1KcKF3QPm1H): it showed "Tu
    # pasajero está contigo" over the navigation and filled the Bandeja, while
    # the code card already turns green and unlocks the slider in the app.

    logging.info("[PickupPin] Trip %s confirmed by driver %s via PIN", trip.id, user.id)
    return {"status": "ok", "synced": True}


async def _apply_deferred_face_kick(db: AsyncSession, driver_id: Optional[int]) -> None:
    """Face-check cut deferred while a rider was aboard (2026-10-23, owner
    spec — same rule as the 12 h shift cap: the rider wins, the cut lands
    when the trip closes). Dispatch sets face_kick_pending on the reject;
    every path that frees the driver calls this. Fail-soft: a kick that
    errors must never break the trip close itself."""
    if not driver_id:
        return
    try:
        res = await db.execute(select(User).where(User.id == driver_id))
        drv = res.scalar_one_or_none()
        if not drv or not drv.face_kick_pending:
            return
        drv.face_kick_pending = False
        drv.is_online = False
        drv.online_since = None
        from routers.dispatch import expire_pending_offers_for_driver  # lazy: import cycle
        await expire_pending_offers_for_driver(db, drv.id, "face check rejected")
        await db.commit()
        if _HAS_FIRESTORE:
            try:
                firestore_sync.sync_driver_location(drv.id, drv.lat or 0, drv.lng or 0, False)
            except Exception:
                pass
        logging.info("[FaceCheck] deferred kick landed — driver %s offline", driver_id)
    except Exception as _kick_err:
        logging.warning("[FaceCheck] deferred kick failed for driver %s: %s",
                        driver_id, _kick_err)


async def _apply_last_trip(db: AsyncSession, driver_id: Optional[int], trip_id: int) -> None:
    """"Último viaje" (owner 2026-11-02): the trip the driver marked as their
    last just closed — they go offline now. Fail-soft inside."""
    from services import chain_pause
    if await chain_pause.apply_last_trip(db, driver_id, trip_id) and _HAS_FIRESTORE:
        try:
            res = await db.execute(select(User.lat, User.lng).where(User.id == driver_id))
            lat, lng = res.first() or (0, 0)
            firestore_sync.sync_driver_location(driver_id, lat or 0, lng or 0, False)
        except Exception:
            pass


@router.post("/trips/{trip_id}/driver-availability", dependencies=[Depends(_verify_api_key)])
async def set_driver_availability(
    trip_id: int,
    body: dict = Body(...),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """The navigation panel's two switches, for THIS trip (owner 2026-11-02):
    "Recibiendo viajes" (chained offers on/off) and "Último viaje" (no
    chained offers, offline when the trip closes)."""
    from services import chain_pause
    # Under the trip's row lock: two quick taps write one after the other.
    trip = (await db.execute(
        select(Trip).where(Trip.id == trip_id).with_for_update()
    )).scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.driver_id != user.id:
        raise HTTPException(403, "Not your trip")
    if trip.status not in _ACTIVE_TRIP_STATUSES:
        raise HTTPException(409, "Trip is not active")
    last_trip = bool(body.get("last_trip", False))
    receiving = bool(body.get("receiving", True)) and not last_trip
    await chain_pause.set_availability(
        db, user.id, trip.id, receiving=receiving, last_trip=last_trip,
    )
    await db.commit()
    return await chain_pause.availability(db, user.id, trip.id)


async def _mark_stop(trip_id: int, user: User, db: AsyncSession, field: str) -> dict:
    """Stamps `field` (arrived_at / departed_at) on the trip's stop, once.
    Only the trip's driver, only with the rider aboard and a stop to wait
    at. Lives inside the `stops` JSON — no schema change."""
    trip = (await db.execute(
        select(Trip).where(Trip.id == trip_id).with_for_update()
    )).scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.driver_id != user.id:
        raise HTTPException(403, "Not your trip")
    if _STATUS_ALIASES.get(trip.status, trip.status) != "in_trip":
        raise HTTPException(409, "The rider is not aboard")
    try:
        stops = json.loads(trip.stops) if trip.stops else []
    except (TypeError, ValueError):
        stops = []
    if not stops or not isinstance(stops[0], dict):
        raise HTTPException(409, "This trip has no stop")
    stop = stops[0]
    if field == "arrived_at" and not stop.get("arrived_at"):
        _at_point_or_409(user, float(stop["lat"]), float(stop["lng"]),
                         datetime.now(timezone.utc))
    now = utc_now().isoformat()
    changed = False
    if field == "departed_at" and not stop.get("arrived_at"):
        stop["arrived_at"] = now  # left without tapping "Llegué": no wait
        changed = True
    if not stop.get(field):
        stop[field] = now
        changed = True
    if changed:
        trip.stops = json.dumps(stops)
        await db.commit()
        if _HAS_FIRESTORE:
            _a, _d = stop.get("arrived_at"), stop.get("departed_at")
            asyncio.get_event_loop().run_in_executor(
                None, lambda: firestore_sync.sync_stop_wait(trip.id, _a, _d))
    return {"changed": changed, "stop": stop, "trip": trip}


@router.post("/trips/{trip_id}/stop-arrived", dependencies=[Depends(_verify_api_key)])
async def driver_arrived_at_stop(
    trip_id: int,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """"Llegué" at the rider's stop (owner design 2026-11-02): the free wait
    starts and the rider is told the driver is waiting there."""
    res = await _mark_stop(trip_id, user, db, "arrived_at")
    trip = res["trip"]
    if res["changed"] and trip.rider_id:
        try:
            rider = (await db.execute(select(User).where(User.id == trip.rider_id))).scalar_one_or_none()
            if rider and rider.fcm_token:
                await _send_fcm_push_async(
                    rider.fcm_token,
                    title="Tu conductor te espera",
                    body="Tu conductor llegó a la parada.",
                    title_en="Your driver is waiting",
                    body_en="Your driver arrived at the stop.",
                    locale=user_lang(rider),
                    data={"type": "stop_arrived", "trip_id": str(trip.id)},
                )
        except Exception as _push_err:
            logging.warning("[Stop] rider push failed for trip %s: %s", trip.id, _push_err)
    return {"status": "ok", "stop": res["stop"]}


@router.post("/trips/{trip_id}/stop-departed", dependencies=[Depends(_verify_api_key)])
async def driver_left_stop(
    trip_id: int,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """"Desliza para ir al destino": the wait at the stop is over."""
    res = await _mark_stop(trip_id, user, db, "departed_at")
    return {"status": "ok", "stop": res["stop"]}


# How close the driver must be to the pickup / stop to say the rider never
# came (their last reported position, when it is fresh).
_NO_SHOW_POINT_RADIUS_M = 300
_NO_SHOW_POSITION_FRESH_S = 180


def _at_point_or_409(driver: User, lat: float, lng: float, now) -> None:
    """A no-show — or "Llegué" at the stop — is only believed from the
    point itself. Unknown or stale positions are not held against the
    driver (a GPS gap must not block a real no-show)."""
    seen = _aware(getattr(driver, "last_active_at", None))
    if driver.lat is None or driver.lng is None or seen is None:
        return
    if (now - seen).total_seconds() > _NO_SHOW_POSITION_FRESH_S:
        return
    if _haversine(driver.lat, driver.lng, lat, lng) * 1000.0 > _NO_SHOW_POINT_RADIUS_M:
        raise HTTPException(409, "The driver is not at the point")


# The free wait before the red "Pasajero no llegó / no regresó" slider
# (owner design 2026-11-02) — what the driver's panel counts down. At the
# pickup it is the trip's own (_free_wait_minutes: 5:00, or 10:00 on VIP,
# owner 2026-12-14); at a stop 5:00 on every tier.
# A few seconds of slack for the phone's clock.
_NO_SHOW_FREE_WAIT_S = 300  # at a stop
_NO_SHOW_CLOCK_SLACK_S = 10


def _aware(dt):
    if dt is None:
        return None
    return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)


async def _stop_leg_fee(db: AsyncSession, trip: Trip, stop: dict) -> float:
    """What the pickup -> stop leg is worth (owner 2026-11-02: a rider who
    never comes back to the stop pays that leg): priced as its own ride by
    the same engine as every quote, and never more than the trip's fare.
    Straight-line share of the fare when the engine cannot answer."""
    fare = float(trip.fare or 0.0)
    try:
        from services.rider_pricing import (
            _original_fare_components, _surge_multiplier, canonical_tier,
            get_pricing_config, route_metrics,
        )
        request = {
            "pickup_lat": trip.pickup_lat, "pickup_lng": trip.pickup_lng,
            "dropoff_lat": float(stop["lat"]), "dropoff_lng": float(stop["lng"]),
            "stop_lat": None, "stop_lng": None,
            "is_scheduled": False, "is_airport": False, "meet_inside": False,
        }
        route = await route_metrics(request)
        from services.rider_pricing import MAX_ROUTE_MILES
        if not 0 < route["distance_miles"] <= MAX_ROUTE_MILES:
            raise ValueError("unreliable leg")
        config = await get_pricing_config(db)
        surge = await _surge_multiplier(db, trip.pickup_lat, trip.pickup_lng)
        comps = _original_fare_components(
            config, canonical_tier(trip.vehicle_type), route, surge, request,
        )
        leg = comps["total_cents"] / 100.0
    except Exception as exc:
        logging.warning("[NoShow] leg pricing failed for trip %s — fare share: %s", trip.id, exc)
        a = _haversine(trip.pickup_lat, trip.pickup_lng, float(stop["lat"]), float(stop["lng"]))
        b = _haversine(float(stop["lat"]), float(stop["lng"]), trip.dropoff_lat, trip.dropoff_lng)
        leg = fare * (a / (a + b)) if (a + b) > 0 else 0.0
    return round(max(0.0, min(leg, fare)), 2)


@router.post("/trips/{trip_id}/no-show", dependencies=[Depends(_verify_api_key)])
async def driver_reports_no_show(
    trip_id: int,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """The red slider after the free wait (owner design 2026-11-02):

    * at the pickup ("Pasajero no llegó") — the rider pays the no-show fee,
      the same one the wait-timeout agent charges ($5 standard tier);
    * at the stop ("Pasajero no regresó") — the rider pays the pickup ->
      stop leg.

    Either way the driver gets the tier's share like any cancellation fee,
    and the rider is told why — never how much. Only the trip's driver,
    only once the free wait is really over (server clock): at the pickup
    5 minutes, 10 on VIP; at a stop 5."""
    # The stop leg is priced BEFORE the row lock: a routing call must not
    # hold the trip locked (and outlast the app's request).
    pre = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
    if not pre:
        raise HTTPException(404, "Trip not found")
    if pre.driver_id != user.id:
        raise HTTPException(403, "Not your trip")
    leg_fee = None
    if _STATUS_ALIASES.get(pre.status, pre.status) == "in_trip":
        try:
            _st = json.loads(pre.stops) if pre.stops else []
        except (TypeError, ValueError):
            _st = []
        if _st and isinstance(_st[0], dict) and _st[0].get("lat") is not None:
            leg_fee = await _stop_leg_fee(db, pre, _st[0])

    trip = (await db.execute(
        select(Trip).where(Trip.id == trip_id).with_for_update()
        .execution_options(populate_existing=True)
    )).scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.driver_id != user.id:
        raise HTTPException(403, "Not your trip")
    status = _STATUS_ALIASES.get(trip.status, trip.status)
    now = datetime.now(timezone.utc)
    min_wait = timedelta(seconds=_NO_SHOW_FREE_WAIT_S - _NO_SHOW_CLOCK_SLACK_S)

    if status == "arrived":
        _at_point_or_409(user, trip.pickup_lat, trip.pickup_lng, now)
        kind = "pickup"
        # The trip's own free wait: 10 minutes on VIP (owner 2026-12-14).
        min_wait = timedelta(
            seconds=_free_wait_minutes(trip.vehicle_type) * 60 - _NO_SHOW_CLOCK_SLACK_S)
        # A reservation's wait counts from its pickup time, not an early
        # arrival (wait_clock_start).
        from utils.helpers import wait_clock_start
        arrived = wait_clock_start(trip)
        if arrived is None or now - arrived < min_wait:
            raise HTTPException(409, "The free wait is not over yet")
        from wait_timeout_agent import wait_timeout_agent as _wta
        # The no-show fee only, never the wait time on top (owner
        # 2026-11-16, like Lyft) — the driver may have waited a long time.
        # Owner 2026-12-25: the stretch the driver drove to get here (60 %
        # of the price on VIP), never less than the category's minimum.
        from services import cancel_fee as _cancel_fee
        _floor = _wta._get_no_show_min_fee(trip)
        try:
            fee = float((await _cancel_fee.pickup_no_show_fee(db, trip, _floor))["fee"])
        except Exception as _fee_err:
            logging.warning("[NoShow] distance fee failed for trip %s: %s", trip.id, _fee_err)
            fee = _floor
        trip.wait_time_charge = fee
    elif status == "in_trip":
        kind = "stop"
        try:
            stops = json.loads(trip.stops) if trip.stops else []
        except (TypeError, ValueError):
            stops = []
        stop = stops[0] if stops and isinstance(stops[0], dict) else None
        arrived = None
        if stop and stop.get("arrived_at") and not stop.get("departed_at"):
            try:
                arrived = _aware(datetime.fromisoformat(str(stop["arrived_at"])))
            except ValueError:
                arrived = None
        if arrived is None:
            raise HTTPException(409, "The driver is not waiting at a stop")
        if now - arrived < min_wait:
            raise HTTPException(409, "The free wait is not over yet")
        _at_point_or_409(user, float(stop["lat"]), float(stop["lng"]), now)
        fee = leg_fee if leg_fee is not None else await _stop_leg_fee(db, trip, stop)
    else:
        raise HTTPException(409, f"No no-show from status {trip.status}")

    trip.status = "cancelled"
    trip.cancel_reason = f"no_show:{kind}"
    trip.cancellation_fee = fee
    trip.updated_at = now
    # Settled like the rider's own cancel (cancel_trip): a hold is
    # partial-captured for exactly the fee and the rest released; a fare
    # already collected is refunded down to the fee; a debit still
    # processing is flagged for the refund once it settles. The driver's
    # share only ever comes from money actually collected.
    if trip.payment_status == "paid" and trip.stripe_payment_intent_id and _HAS_STRIPE:
        await _credit_driver_cancellation_fee(db, trip)
        refund_cents = int(round(((trip.fare or 0.0) - fee) * 100))
        if refund_cents > 0:
            try:
                _stripe_mod.Refund.create(
                    payment_intent=trip.stripe_payment_intent_id,
                    amount=refund_cents,
                    reason="requested_by_customer",
                )
                trip.payment_status = "refunded"
            except Exception as _refund_err:
                logging.warning("[NoShow] refund failed for trip %s — manual: %s",
                                trip.id, _refund_err)
                trip.payment_status = "pending_refund"
    elif trip.payment_status == "processing" and trip.stripe_payment_intent_id and _HAS_STRIPE:
        trip.payment_status = "pending_refund"
    else:
        trip.payment_status = await _release_or_capture_fee_on_cancel(trip)
        await _credit_driver_cancellation_fee(db, trip)
    from services.promotion_redemptions import settle_promotion_on_cancel
    await settle_promotion_on_cancel(db, trip, had_driver=True)
    await db.commit()
    logging.warning("[NoShow] trip %s cancelled at the %s — fee $%.2f (%s)",
                    trip.id, kind, fee, trip.payment_status)

    if _HAS_FIRESTORE:
        _fee = trip.cancellation_fee
        asyncio.get_event_loop().run_in_executor(None, lambda: firestore_sync.sync_trip_status(
            trip.id, "cancelled", cancel_reason=f"no_show:{kind}",
            cancelled_by="no_show", cancellation_fee=_fee,
        ))
    if trip.rider_id:
        try:
            rider = (await db.execute(select(User).where(User.id == trip.rider_id))).scalar_one_or_none()
            if rider and rider.fcm_token:
                # Why, never how much (owner 2026-11-02).
                await _send_fcm_push_async(
                    rider.fcm_token,
                    title="Viaje cancelado",
                    body=("Tu viaje fue cancelado porque no llegaste al punto de recogida."
                          if kind == "pickup" else
                          "Tu viaje fue cancelado porque no regresaste a la parada."),
                    title_en="Trip cancelled",
                    body_en=("Your trip was cancelled because you didn't reach the pickup."
                             if kind == "pickup" else
                             "Your trip was cancelled because you didn't return to the stop."),
                    locale=user_lang(rider),
                    data={"type": "trip_cancelled_no_show", "trip_id": str(trip.id),
                          "reason": f"no_show_{kind}"},
                )
        except Exception as _push_err:
            logging.warning("[NoShow] rider push failed for trip %s: %s", trip.id, _push_err)
    _safe_create_task(_push_ride_live_activity(trip.id, "cancelled"))
    await _apply_deferred_face_kick(db, user.id)
    await _apply_last_trip(db, user.id, trip.id)
    return {"status": "cancelled", "kind": kind}


@router.patch("/trips/{trip_id}/status", dependencies=[Depends(_verify_api_key)])
async def update_trip_status(trip_id: int, request: Request, status: str = Query(...), user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    # ── Idempotency pre-check: if the same (trip, status) pair arrived in
    # the last N seconds, short-circuit before touching the DB at all.
    # This fires BEFORE the FOR UPDATE lock so rapid duplicate PATCHes from
    # multiple stale client instances (the trip 210 pattern: 6x arrived +
    # 3x in_trip in one window) don't each grab the row lock and do a
    # full write + event-bus + Firestore + n8n round trip.
    _now_mono = time.monotonic()
    _normalized_status = _STATUS_ALIASES.get(
        status.lower().strip(), status.lower().strip()
    )
    _dedup_key = (trip_id, _normalized_status)
    _last_seen = _recent_status_patches.get(_dedup_key)
    if _last_seen is not None and (_now_mono - _last_seen) < _DEDUP_WINDOW_SECONDS:
        logging.info(
            "[TripStatus] 🔁 Deduped PATCH trip=%d status=%r — same transition %0.1fs ago from client",
            trip_id, _normalized_status, _now_mono - _last_seen,
        )
        # Return a minimal OK so the client doesn't retry. We don't have the
        # full trip dict here (we haven't loaded it) but the client only
        # cares about success/failure for status updates.
        return {"id": trip_id, "status": _normalized_status, "deduped": True}
    _recent_status_patches[_dedup_key] = _now_mono
    # Prune cache if it grows too large — drop entries older than the window.
    if len(_recent_status_patches) > _DEDUP_CACHE_MAX:
        _cutoff = _now_mono - _DEDUP_WINDOW_SECONDS
        for _k in [k for k, v in _recent_status_patches.items() if v < _cutoff]:
            _recent_status_patches.pop(_k, None)

    # Use FOR UPDATE to prevent race condition where driver accepts while
    # a stale cancel request overwrites the trip status concurrently.
    result = await db.execute(select(Trip).where(Trip.id == trip_id).with_for_update())
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")

    # Ownership check: only trip participants or admins/dispatch can update
    user_role = getattr(user, "role", None) or ""
    if user.id not in (trip.rider_id, trip.driver_id) and user_role not in ("admin", "dispatch"):
        raise HTTPException(403, "Not authorized to update this trip")

    # Normalise both current and incoming status through alias map
    new_status_lower = status.lower().strip()
    canonical_new = _STATUS_ALIASES.get(new_status_lower, new_status_lower)
    canonical_current = _STATUS_ALIASES.get((trip.status or "").lower().strip(),
                                            (trip.status or "").lower().strip())

    if canonical_current == canonical_new:
        # Same canonical status -- skip processing to avoid duplicate events
        return _trip_dict_for_user(trip, user)

    # Cancel trace: log every request that transitions a trip TO cancelled
    # with the full caller identity so we can trace any phantom-cancel
    # cases in Railway logs. Shows up as "[CancelTrace]" — grep for it.
    if canonical_new == "cancelled":
        _caller_kind = (
            "rider" if user.id == trip.rider_id
            else "driver" if user.id == trip.driver_id
            else user_role or "unknown"
        )
        logging.warning(
            "[CancelTrace] trip=%d from=%r raw_status=%r caller_user=%d "
            "caller_role=%s caller_kind=%s rider=%d driver=%s",
            trip.id, canonical_current, status, user.id,
            user_role or "(none)", _caller_kind,
            trip.rider_id, trip.driver_id,
        )

    # ── STRICT CANCEL POLICY ──────────────────────────────────────────────
    # Only two actors are allowed to cancel a trip through this endpoint:
    #
    #   1. The RIDER who owns the trip (their own trip, from the rider app)
    #   2. ADMIN / DISPATCH users (via the dispatch panel)
    #
    # Drivers cancel via POST /trips/{id}/driver-cancel (pre-pickup only,
    # with mandatory reason, audit log and automatic rematch) — never
    # through this generic status endpoint, so the audit trail and the
    # rematch logic always run. System auto-cancels (scheduler expiration,
    # guardian ghost cleanup, dispatch cascade exhaustion) run with their
    # own DB sessions and don't go through this HTTP endpoint, so they're
    # unaffected.
    if canonical_new == "cancelled":
        is_owner_rider = (user.id == trip.rider_id)
        is_privileged = user_role in ("admin", "dispatch")
        if not (is_owner_rider or is_privileged):
            logging.warning(
                "[Guard] BLOCKED cancel on trip %d by user %d (role=%s) — "
                "only owning rider or admin/dispatch may cancel here; drivers use /driver-cancel. rider_id=%d driver_id=%s",
                trip_id, user.id, user_role, trip.rider_id, trip.driver_id,
            )
            raise HTTPException(
                403,
                "Only the rider or Cruise support can cancel a trip here. "
                "Drivers: use /trips/{id}/driver-cancel.",
            )

    # Validate status transition using canonical names.
    # Unknown current states fall through to the permissive default — the
    # driver should always be able to complete/cancel a trip even if the DB
    # has some legacy or unexpected status value stored.
    allowed = _VALID_TRANSITIONS.get(canonical_current, _NON_TERMINAL_FORWARD)

    # SPECIAL CASE: forward-progression bypass for stale cancellations.
    # If the trip was auto-cancelled (scheduled ride expired, dispatch race,
    # ghost-agent, etc.) but the driver is physically running it, we must
    # trust the physical world and allow the state forward.  This applies to:
    #   • the assigned driver (user.id == trip.driver_id)
    #   • admin / dispatch users who manage the trip on behalf of the driver
    # Riders may NOT resurrect a cancelled trip.
    is_driver_update = (user.id == trip.driver_id)
    is_privileged = user_role in ("admin", "dispatch")
    is_forward_progression = canonical_new in ("arrived", "in_trip", "completed", "driver_en_route")
    # A no-show is final (2026-11-02): its fee was captured, the rest of the
    # hold released and the rider told — reviving it would credit a full
    # fare that was never collected.
    if (canonical_current == "cancelled" and is_forward_progression
            and (trip.cancel_reason or "").startswith(("no_show:", "auto:wait_timeout"))):
        raise HTTPException(409, "This trip ended as a no-show")
    if (is_driver_update or is_privileged) and is_forward_progression and canonical_current in ("cancelled", "completed"):
        logging.warning(
            "[TripStatus] 🔓 %s-override resurrecting trip %d from %r → %r (user=%d role=%s)",
            "driver" if is_driver_update else "dispatch",
            trip_id, canonical_current, canonical_new, user.id, user_role,
        )
        client_ip = request.client.host if request.client else "unknown"
        _security_audit_log(
            "TRIP_RESURRECTED",
            client_ip,
            f"trip_id={trip_id} from={canonical_current} to={canonical_new} user_id={user.id} role={user_role}",
            user_id=user.id,
        )
        # Clear any stale terminal metadata so the rating/payout flow works.
        if canonical_current == "cancelled":
            trip.cancel_reason = None
            trip.cancellation_fee = 0.0
        if canonical_current == "completed" and canonical_new != "completed":
            # Un-completing: clear completed_at so it gets re-set when
            # the driver actually finishes the trip again.
            trip.completed_at = None
        allowed = _NON_TERMINAL_FORWARD  # force allow

    if canonical_new not in allowed:
        logging.warning(
            "[TripStatus] Rejected transition trip=%d current=%r(canon=%r) → new=%r(canon=%r) user=%d(role=%s)",
            trip_id, trip.status, canonical_current, status, canonical_new, user.id, user_role,
        )
        raise HTTPException(
            409,
            f"Cannot transition trip from '{trip.status}' (canonical: '{canonical_current}') to '{status}' — "
            f"the trip is in a terminal state and cannot be modified."
        )

    # Store the CANONICAL status, not the raw client input
    had_driver = bool(trip.driver_id or trip.driver_assigned_at)
    trip.status = canonical_new
    trip.updated_at = datetime.now(timezone.utc)
    # Record arrival timestamp for wait time fee calculation. Set ONCE on
    # first transition to "arrived" — re-arrivals (driver bumps the
    # status again) shouldn't reset the timer.
    if canonical_new == "arrived":
        if not trip.arrived_at:
            trip.arrived_at = datetime.now(timezone.utc)
        # The rider's Find-My screen needs the 4-digit handshake on the
        # Firestore doc it already listens to — mirrored on EVERY arrival,
        # not just the first: the arrived_at gate above skips re-arrivals
        # (resurrected trips keep their first arrived_at; a driver tapping
        # twice; status bounces), and those were exactly the trips whose
        # rider never saw the code (user report 2026-10-02). Lazy seed
        # covers trips created before the column existed.
        if not trip.pickup_pin:
            trip.pickup_pin = _gen_pickup_pin()
        await _mirror_pickup_pin(db, trip)
    # Record ride start/end timestamps for duration calculation
    if canonical_new == "in_trip" and not trip.started_at:
        trip.started_at = datetime.now(timezone.utc)
        # Compute wait time fee: bill the rider per minute beyond the
        # tier-specific free wait window. Mirrors Uber/Lyft policy and
        # the rider-side _buildWaitTimerBadge UI in
        # rider_confirm_pickup_screen.dart.
        if trip.arrived_at:
            # From the reservation's pickup time when the driver got there
            # early (wait_clock_start) — that early wait is not the rider's.
            from utils.helpers import wait_clock_start
            arrived_at = wait_clock_start(trip)
            started_at = trip.started_at if trip.started_at.tzinfo else trip.started_at.replace(tzinfo=timezone.utc)
            wait_seconds = max(0.0, (started_at - arrived_at).total_seconds())
            free_wait_min, per_min_rate = _wait_policy(
                trip.vehicle_type, bool(trip.is_airport)
            )
            extra_seconds = max(0.0, wait_seconds - (free_wait_min * 60))
            # Round UP to the next minute (rider sees the next $X.XX the
            # moment a new minute starts on the timer).
            extra_minutes = int(-(-extra_seconds // 60))
            wait_charge = round(extra_minutes * per_min_rate, 2)
            trip.wait_time_minutes = extra_minutes
            trip.wait_time_charge = wait_charge
            # Roll the wait fee into the fare so payment / earnings split
            # downstream see the full amount the rider pays.
            from services.platform_earnings import review_tester_ids
            if wait_charge > 0 and trip.funding_source == "dispatch_courtesy":
                # «Paga Cruise» (review 2026-12-10): Cruise pays the wait too.
                # The fare stays 0 and no hold is made; the driver's fare and
                # what Cruise owes him grow by the wait.
                from services.trip_cruise_pays import driver_rate
                wait_cents = int(round(wait_charge * 100))
                trip.original_fare_cents = int(trip.original_fare_cents or 0) + wait_cents
                trip.driver_fare_cents = int(trip.driver_fare_cents or 0) + wait_cents
                trip.platform_credit_cents = (
                    int(trip.platform_credit_cents or 0)
                    + int(round(wait_cents * driver_rate(trip))))
            elif wait_charge > 0:
                if trip.pricing_quote_id and not trip.fare:
                    trip.payment_status = "unpaid"
                    trip.stripe_payment_intent_id = None
                if trip.stripe_payment_intent_id and _HAS_STRIPE:
                    try:
                        _stripe_mod.PaymentIntent.increment_authorization(
                            trip.stripe_payment_intent_id,
                            amount=int(round(((trip.fare or 0.0) + wait_charge) * 100)),
                        )
                    except Exception as _inc_err:
                        logging.warning(
                            "[WaitFee] increment_authorization failed for trip %s: %s",
                            trip.id, _inc_err)
                elif (trip.pricing_quote_id and _HAS_STRIPE
                        and trip.rider_id not in review_tester_ids()):
                    # A test rider (TEST_MODE_RIDER_IDS) pays nothing: a hold
                    # on a card they saved would turn the trip into a real
                    # charge (apply_review_test_funding skips trips with one).
                    try:
                        rider_result = await db.execute(select(User).where(User.id == trip.rider_id))
                        rider_row = rider_result.scalar_one_or_none()
                        from services.trip_route_pricing import _new_route_hold
                        request = {
                            "pickup_lat": trip.pickup_lat, "pickup_lng": trip.pickup_lng,
                            "dropoff_lat": trip.dropoff_lat, "dropoff_lng": trip.dropoff_lng,
                            "stop_lat": None, "stop_lng": None,
                            "is_scheduled": bool(trip.scheduled_at),
                            "is_airport": bool(trip.is_airport),
                            "meet_inside": bool(trip.meet_inside),
                        }
                        intent = await _new_route_hold(
                            db, trip, rider_row,
                            int(round(((trip.fare or 0.0) + wait_charge) * 100)), request,
                        )
                        trip.payment_status = payment_status_for_intent(intent)
                    except Exception as _hold_err:
                        logging.warning("[WaitFee] new hold failed for trip %s: %s", trip.id, _hold_err)
                        trip.payment_status = "unpaid"
                trip.fare = round((trip.fare or 0.0) + wait_charge, 2)
                if trip.pricing_quote_id:
                    wait_cents = int(round(wait_charge * 100))
                    trip.original_fare_cents = int(trip.original_fare_cents or 0) + wait_cents
                    trip.rider_promo_total_cents = int(trip.rider_promo_total_cents or 0) + wait_cents
                    trip.driver_fare_cents = int(trip.driver_fare_cents or 0) + wait_cents
    if canonical_new == "completed":
        trip.completed_at = datetime.now(timezone.utc)
        # Auto-calculate distance (haversine) if not already set
        if not trip.distance and trip.pickup_lat and trip.dropoff_lat:
            dist_km = _haversine(trip.pickup_lat, trip.pickup_lng,
                                 trip.dropoff_lat, trip.dropoff_lng)
            trip.distance = round(dist_km * 0.621371, 1)  # km → miles
        # Auto-calculate duration from started_at → completed_at
        if not trip.duration and trip.started_at:
            started_at = trip.started_at if trip.started_at.tzinfo else trip.started_at.replace(tzinfo=timezone.utc)
            delta = trip.completed_at - started_at
            trip.duration = max(1, int(delta.total_seconds() / 60))
        elif not trip.duration and trip.created_at:
            # Fallback: use created_at → completed_at if started_at was never set
            created_at = trip.created_at if trip.created_at.tzinfo else trip.created_at.replace(tzinfo=timezone.utc)
            delta = trip.completed_at - created_at
            trip.duration = max(1, int(delta.total_seconds() / 60))
        elif not trip.duration and trip.distance:
            # Last resort: estimate from distance
            trip.duration = max(1, int(trip.distance * 2))
    # Earnings split — REAL-MONEY RULE (2026-08-17): the driver's share is
    # credited ONLY from collected money. The auto-charge below runs AFTER
    # this point, so the credit fires right after the charge outcome is
    # known (or later, via the payment_intent.succeeded webhook for ACH).
    # `trip.fare` already includes any wait-time surcharge added in the
    # in_trip branch above.

    # Referral progress hook — if the rider was referred and this trip's
    # fare crosses the qualifying threshold ($50 by default), bump the
    # parent Referral counter; once the rider hits the required count
    # (2 trips), credit the referrer their $50 Cruise Cash bonus.
    # Safe no-op for non-referred riders.
    if canonical_new == "completed" and trip.rider_id and trip.fare:
        try:
            from routers.referrals import credit_referrer_if_qualified
            await credit_referrer_if_qualified(
                db, trip.rider_id, float(trip.fare),
                ref_trip_id=trip.id,
            )
        except Exception as e:
            logging.warning("[referrals] credit hook failed for trip %s: %s",
                            trip.id, e)

    # Driver-to-driver referral hook — if THIS DRIVER was referred,
    # increment their ride counter. When they hit the configured
    # threshold (50 by default) within the 60-day window, the referrer
    # earns a flat $200 (configurable) bonus credited to pending_balance.
    # Separate system from the rider Cruise Cash flow above. Safe no-op
    # for non-referred drivers and already-qualified/expired referrals.
    if canonical_new == "completed" and trip.driver_id:
        try:
            from routers.driver_referrals import bump_driver_referral_progress
            await bump_driver_referral_progress(db, trip.driver_id)
        except Exception as e:
            logging.warning(
                "[driver_referrals] bump hook failed for trip %s: %s",
                trip.id, e,
            )

    if canonical_new == "cancelled":
        from services.promotion_redemptions import settle_promotion_on_cancel
        await settle_promotion_on_cancel(db, trip, had_driver=had_driver)

    await db.commit()
    await db.refresh(trip)

    # ── Tell the rider, before anything else ────────────────────────────────
    #
    # These three pushes used to sit ~90 lines below, after the guest SMS and
    # email block. That block opens with two SELECTs — driver, then vehicle —
    # whose only purpose is filling in a guest notification, so on every
    # `arrived` the rider's own realtime channels waited on two Supabase round
    # trips whose results an app rider never uses. On a guest booking it was
    # far worse: Twilio and SMTP are awaited in there, putting seconds between
    # the driver's swipe and the passenger's screen changing.
    #
    # Nothing below this point can change what these carry, so nothing below
    # this point gets to delay them. Notifying a third party never gates
    # notifying the passenger.
    _safe_create_task(emit_trip_status(
        trip_id=trip.id,
        status=canonical_new,
        extra={
            "driver_id": trip.driver_id,
            "rider_id": trip.rider_id,
            "fare": float(trip.fare or 0),
            "payment_status": trip.payment_status,
        },
    ))

    # The rider's lock-screen card (Live Activity) — repainted/ended from
    # the server so it stays true with the app backgrounded or killed.
    # Own session inside; adds zero latency to this request.
    _safe_create_task(_push_ride_live_activity(trip.id, canonical_new))

    # SSE — the rider app's primary status channel (sub-second).
    await event_bus.push_trip_update(trip.id, {
        "status": canonical_new,
        "trip_id": trip.id,
        "driver_id": trip.driver_id,
        "fare": float(trip.fare or 0),
    })

    # Firestore mirror — the rider's fallback channel. Off-thread, so it
    # costs this request nothing.
    if _HAS_FIRESTORE:
        _fs_dist = trip.distance
        _fs_dur = trip.duration
        _fs_status = canonical_new
        def _sync_fs():
            try:
                firestore_sync.sync_trip_status(
                    trip_id=trip.id, status=_fs_status,
                    distance=_fs_dist, duration=_fs_dur,
                )
            except Exception as e:
                logging.error("Firestore sync on update_trip_status failed: %s", e)
        asyncio.get_event_loop().run_in_executor(None, _sync_fs)

    # --- Guest SMS + email notifications ------------------------------------
    # Gated on actually having a guest to reach. A booking made through the app
    # has neither field set, and every function called below returns on its
    # first line for those — but only after this endpoint had already paid for
    # the driver and vehicle SELECTs feeding them.
    #
    # The early-return guard at the top of this endpoint (canonical_current ==
    # canonical_new) already ensures we do NOT reach this line on a no-op
    # transition, so firing SMS here cannot double-send. Each call is fully
    # wrapped so SMS failure can never break the status transition response.
    _has_guest_contact = bool(
        (getattr(trip, "guest_phone", None) or "").strip()
        or (getattr(trip, "guest_email", None) or "").strip()
    )
    try:
        if _has_guest_contact and canonical_new in ("driver_en_route", "arrived"):
            _drv_sms_r = await db.execute(select(User).where(User.id == trip.driver_id))
            _drv_for_sms = _drv_sms_r.scalar_one_or_none()
            if canonical_new == "driver_en_route":
                try:
                    await notify_guest_driver_en_route(db, trip, _drv_for_sms)
                except Exception as _sms_err:
                    logging.warning(
                        "[SMS] notify_guest_driver_en_route failed for trip %s: %s",
                        trip.id, _sms_err,
                    )
                try:
                    await email_guest_driver_en_route(db, trip, _drv_for_sms)
                except Exception as _email_err:
                    logging.warning(
                        "[EMAIL] email_guest_driver_en_route failed for trip %s: %s",
                        trip.id, _email_err,
                    )
            else:  # arrived
                # Fetch vehicle first so both SMS and email can include color + plate
                _veh_arr = None
                try:
                    # Vehicle has no driver_id column: the old query raised
                    # here and every guest got "Busca el vehículo · placa"
                    # with neither (found 2026-11-09). The driver's ACTIVE car.
                    from routers.drivers import _get_active_vehicle
                    _veh_arr = await _get_active_vehicle(db, trip.driver_id)
                except Exception:
                    _veh_arr = None
                try:
                    await notify_guest_driver_arrived(db, trip, _drv_for_sms, _veh_arr)
                except Exception as _sms_err:
                    logging.warning(
                        "[SMS] notify_guest_driver_arrived failed for trip %s: %s",
                        trip.id, _sms_err,
                    )
                try:
                    await email_guest_driver_arrived(db, trip, _drv_for_sms, _veh_arr)
                except Exception as _email_err:
                    logging.warning(
                        "[EMAIL] email_guest_driver_arrived failed for trip %s: %s",
                        trip.id, _email_err,
                    )
        elif _has_guest_contact and canonical_new == "completed":
            try:
                await notify_guest_trip_completed(db, trip)
            except Exception as _sms_err:
                logging.warning(
                    "[SMS] notify_guest_trip_completed failed for trip %s: %s",
                    trip.id, _sms_err,
                )
            try:
                await email_guest_trip_completed(db, trip)
            except Exception as _email_err:
                logging.warning(
                    "[EMAIL] email_guest_trip_completed failed for trip %s: %s",
                    trip.id, _email_err,
                )
    except Exception as _sms_outer_err:
        logging.warning(
            "[SMS] guest notification block failed for trip %s: %s",
            trip.id, _sms_outer_err,
        )

    # Socket.io, SSE and the Firestore mirror all fired immediately after the
    # commit, above the guest block — see the comment there.

    charge_result = None
    if canonical_new == "completed" and trip.payment_status in ("unpaid", "held", "partial"):
        try:
            charge_result = await _charge_trip(trip, db)
        except Exception as e:
            logging.error("[AutoCharge] Failed for trip %s: %s", trip_id, e)

    if canonical_new == "completed":
        try:
            from services.completed_trip_settlement import settle_completed_trip
            collected = charge_result.get("collected_cents") if charge_result else None
            amount = collected / 100.0 if collected is not None else None
            await settle_completed_trip(db, trip, collected_amount=amount)
            await db.commit()
        except Exception as e:
            logging.error("[Split] credit failed for trip %s: %s", trip_id, e)

    from services.socketio_service import notify_rider_ride_changed
    _safe_create_task(notify_rider_ride_changed(trip.rider_id, trip.id, canonical_new))
    if canonical_new == "driver_en_route":
        from services import cancel_fee as _cancel_fee
        _cancel_fee.remember_approach(trip.id, trip.driver_id)
    elif canonical_new in ("completed", "cancelled"):
        # A chained ride was waiting: this is where its driver sets off from.
        from services import cancel_fee as _cancel_fee
        _cancel_fee.remember_next_approach(trip.driver_id)

    # --- FCM push notifications ===
    try:
        rider_res = await db.execute(select(User).where(User.id == trip.rider_id))
        rider = rider_res.scalar_one_or_none()
        if rider and rider.fcm_token:
            if canonical_new == "driver_en_route" and is_real_reservation(trip):
                # A reservation: who and the pickup time (owner 2026-11-08).
                _drv = (await db.execute(select(User).where(User.id == trip.driver_id))).scalar_one_or_none() if trip.driver_id else None
                _copy = reservation_on_the_way_copy(_drv.first_name if _drv else "", trip)
                await _send_fcm_push_async(rider.fcm_token, title=_copy["title"],
                    body=_copy["body"],
                    title_en=_copy["title_en"],
                    body_en=_copy["body_en"],
                    locale=user_lang(rider),
                    data={"type": "driver_en_route", "trip_id": str(trip_id)})
            elif canonical_new == "driver_en_route":
                await _send_fcm_push_async(rider.fcm_token, title="Conductor en camino",
                    body="Tu conductor se dirige a tu punto de recogida.",
                    title_en="Driver On The Way",
                    body_en="Your driver is heading to your pickup location.",
                    locale=user_lang(rider),
                    data={"type": "driver_en_route", "trip_id": str(trip_id)})
            elif canonical_new == "arrived":
                await _send_fcm_push_async(rider.fcm_token, title="El conductor llegó",
                    body="¡Tu conductor llegó al punto de recogida!",
                    title_en="Driver Arrived",
                    body_en="Your driver has arrived at the pickup point!",
                    locale=user_lang(rider),
                    data={"type": "driver_arrived", "trip_id": str(trip_id)})
            elif canonical_new == "in_trip":
                await _send_fcm_push_async(rider.fcm_token, title="Viaje iniciado",
                    body="Tu viaje ha comenzado. ¡Disfruta el recorrido!",
                    title_en="Trip Started",
                    body_en="Your trip has started. Enjoy your ride!",
                    locale=user_lang(rider),
                    data={"type": "trip_started", "trip_id": str(trip_id)})
            elif canonical_new == "completed":
                if trip.funding_source == "platform_courtesy" and not trip.fare:
                    await _send_fcm_push_async(rider.fcm_token, title="Viaje completado",
                        body="Tu viaje Free ha terminado. La cortesía cubrió el total; no se realizó ningún cargo.",
                        title_en="Trip Completed",
                        body_en="Your Free trip is complete. The courtesy covered everything; no charge was made.",
                        locale=user_lang(rider),
                        data={"type": "trip_completed", "trip_id": str(trip_id)})
                elif trip.funding_source == "dispatch_courtesy":
                    # «Paga Cruise» from the panel: nothing was charged. Never
                    # "Pago fallido", never who decided it (CLAUDE.md #45).
                    await _send_fcm_push_async(rider.fcm_token, title="Viaje completado",
                        body="Tu viaje ha terminado. Cruise cubrió este viaje; no se realizó ningún cargo.",
                        title_en="Trip Completed",
                        body_en="Your trip is complete. Cruise covered this ride; no charge was made.",
                        locale=user_lang(rider),
                        data={"type": "trip_completed", "trip_id": str(trip_id)})
                elif trip.funding_source == "review_test":
                    # Test mode (App Store review): nothing was charged, so
                    # neither "charged to your card" nor "payment failed".
                    await _send_fcm_push_async(rider.fcm_token, title="Viaje completado",
                        body="Tu viaje ha terminado. Modo de prueba: no se realizó ningún cargo.",
                        title_en="Trip Completed",
                        body_en="Your trip is complete. Test mode: no charge was made.",
                        locale=user_lang(rider),
                        data={"type": "trip_completed", "trip_id": str(trip_id)})
                elif trip.payment_status == "paid":
                    fare_str = f"${trip.fare:.2f}" if trip.fare else ""
                    await _send_fcm_push_async(rider.fcm_token, title="Viaje completado",
                        body=f"Tu viaje ha terminado. {fare_str} cargados a tu tarjeta.",
                        title_en="Trip Completed",
                        body_en=f"Your trip is complete. {fare_str} charged to your card.",
                        locale=user_lang(rider),
                        data={"type": "trip_completed", "trip_id": str(trip_id)})
                else:
                    await _send_fcm_push_async(rider.fcm_token, title="Pago fallido",
                        body="Tu viaje ha terminado, pero no pudimos cobrar a tu tarjeta. Actualiza tu método de pago.",
                        title_en="Payment Failed",
                        body_en="Your trip is complete but we couldn't charge your card. Please update your payment method.",
                        locale=user_lang(rider),
                        data={"type": "payment_failed", "trip_id": str(trip_id)})
            elif canonical_new == "cancelled":
                await _send_fcm_push_async(rider.fcm_token, title="Viaje cancelado",
                    body="Tu viaje ha sido cancelado.",
                    title_en="Trip Canceled",
                    body_en="Your trip has been canceled.",
                    locale=user_lang(rider),
                    data={"type": "trip_canceled", "trip_id": str(trip_id)})
    except Exception as _fcm_err_inner:
        logging.warning("[FCM] Rider push failed: %s", _fcm_err_inner)

    # Dispatch-panel / status-endpoint cancels never touched the hold —
    # it sat pinned on the rider's card for ~7 days. Settle it here the
    # same way the dedicated cancel endpoint does (2026-08-05).
    try:
        if canonical_new == "cancelled" and trip.payment_status in ("held", "unpaid") \
                and trip.stripe_payment_intent_id:
            new_ps = await _release_or_capture_fee_on_cancel(trip)
            if new_ps != trip.payment_status:
                trip.payment_status = new_ps
                await db.commit()
    except Exception as _settle_err:
        logging.warning(
            "[CancelHold] status-endpoint settle failed for trip %s: %s",
            trip_id, _settle_err)

    # --- n8n webhook triggers ===
    if canonical_new == "completed":
        _safe_create_task(_n8n_fire("trip-completed", {
            "trip_id": trip.id, "rider_id": trip.rider_id, "driver_id": trip.driver_id,
            "rider_name": f"{rider.first_name} {rider.last_name}" if rider else "",
            "rider_email": rider.email if rider else "",
            "driver_name": getattr(trip, "driver_name", ""),
            "pickup_address": trip.pickup_address or "",
            "dropoff_address": trip.dropoff_address or "",
            "fare": float(trip.fare or 0), "tip_amount": float(trip.tip_amount or 0),
            "platform_fee": float(trip.platform_fee or 0),
            "driver_earnings": float(trip.driver_earnings or 0),
            "payment_status": trip.payment_status or "unpaid",
            "vehicle_type": trip.vehicle_type or "sedan",
        }))
        if trip.payment_status == "failed":
            _safe_create_task(_n8n_fire("payment-failed", {
                "trip_id": trip.id, "rider_id": trip.rider_id,
                "rider_name": f"{rider.first_name} {rider.last_name}" if rider else "",
                "fare": float(trip.fare or 0),
                "error_code": "charge_failed",
                "error_message": "Auto-charge after trip completion failed",
            }))

    # --- Evaluate driver cruise level after trip completion ---
    if canonical_new == "completed" and trip.driver_id:
        try:
            await evaluate_driver_level(db, trip.driver_id)
        except Exception as e:
            logging.warning("[CruiseLevel] Post-trip evaluation failed for driver %s: %s", trip.driver_id, e)

    # Deferred face-check kick (2026-10-23, owner spec): a selfie rejected
    # while a rider was aboard takes the driver offline the moment the trip
    # closes — never mid-trip.
    if canonical_new in ("completed", "cancelled"):
        await _apply_deferred_face_kick(db, trip.driver_id)
        await _apply_last_trip(db, trip.driver_id, trip.id)

    return _trip_dict_for_user(trip, user)

# ---====================================================
#  SCHEDULED / AIRPORT TRIPS
# ---====================================================

@router.get("/trips/scheduled/rider/{rider_id}", dependencies=[Depends(_verify_api_key)])
async def get_rider_scheduled_trips(rider_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Get all scheduled (future) trips for a rider."""
    if user.id != rider_id and user.role != "admin":
        raise HTTPException(403, "Not authorized")
    try:
        result = await db.execute(
            select(Trip).where(
                and_(Trip.rider_id == rider_id, Trip.status.in_(["scheduled", "scheduled_accepted", "scheduled_active", "requested", "driver_assigned", "accepted", "driver_en_route", "en_route_to_pickup", "driver_arriving", "arrived", "driver_arrived", "in_trip", "in_progress"]), Trip.scheduled_at.isnot(None))
            ).order_by(Trip.scheduled_at.asc())
        )
        trips = result.scalars().all()
        # Who is coming (owner 2026-11-08, Lyft-style reservation cards):
        # the driver's name, photo, rating and active car, as GET /trips/{id}
        # gives the same rider. Never the phone — the live trip has the call.
        driver_ids = {t.driver_id for t in trips if t.driver_id}
        drivers: dict[int, User] = {}
        vehicles: dict[int, Vehicle] = {}
        if driver_ids:
            rows = (await db.execute(select(User).where(User.id.in_(driver_ids)))).scalars().all()
            drivers = {u.id: u for u in rows}
            vrows = (await db.execute(
                select(Vehicle).where(Vehicle.user_id.in_(driver_ids), Vehicle.is_active == True)
            )).scalars().all()
            for v in vrows:
                vehicles.setdefault(v.user_id, v)
        out = []
        for t in trips:
            d = _trip_dict_for_user(t, user)
            drv = drivers.get(t.driver_id) if t.driver_id else None
            if drv is not None:
                d["driver_name"] = f"{drv.first_name or ''} {drv.last_name or ''}".strip()
                d["driver_photo_url"] = _abs_photo_url(drv.photo_url) or ""
                _avg = getattr(drv, "average_rating", None)
                d["driver_rating"] = round(float(_avg), 1) if _avg is not None else None
                veh = vehicles.get(drv.id)
                d["vehicle_make"] = (veh.make or "") if veh else ""
                d["vehicle_model"] = (veh.model or "") if veh else ""
                d["vehicle_color"] = (veh.color or "") if veh else ""
                d["vehicle_plate"] = (veh.plate or "") if veh else ""
                d["vehicle_plate_state"] = _plate_state(veh, drv)
            out.append(d)
        return out
    except Exception as e:
        logging.error(f"get_rider_scheduled_trips error: {e}")
        raise HTTPException(500, f"Failed to load scheduled trips: {str(e)}")

# Reservation clock for the SHIPPED driver app (2026-10-30). Up to 1.1.8+750
# "Mis Reservas" parses scheduled_at and prints it without toLocal(), so the
# UTC string showed a 1:40 PM Miami pickup as 5:40 PM. A zone-less wall clock
# in the pickup's zone parses as phone-local on every shipped screen (the
# others call toLocal(), a no-op on it). Newer builds read scheduled_at_utc.
# The zone comes from the pickup's coordinates, any state (2026-11-07,
# services/local_zone.py).
def _pickup_zone(trip: Trip) -> ZoneInfo:
    from services import local_zone
    return local_zone.zone_for(getattr(trip, "pickup_lat", None), getattr(trip, "pickup_lng", None))


def _with_wall_clock_schedule(trip: Trip, d: dict) -> dict:
    sa = trip.scheduled_at
    if sa is None:
        return d
    if sa.tzinfo is None:
        sa = sa.replace(tzinfo=timezone.utc)
    d["scheduled_at_utc"] = sa.isoformat()
    d["scheduled_at"] = sa.astimezone(_pickup_zone(trip)).replace(tzinfo=None).isoformat()
    return d


@router.get("/trips/scheduled/driver/{driver_id}", dependencies=[Depends(_verify_api_key)])
async def get_driver_scheduled_trips(driver_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Get all scheduled trips assigned to a driver."""
    if user.id != driver_id and user.role != "admin":
        raise HTTPException(403, "Not authorized")
    result = await db.execute(
        select(Trip).where(
            and_(Trip.driver_id == driver_id, Trip.status.in_(["scheduled", "scheduled_accepted", "scheduled_active", "driver_en_route"]), Trip.scheduled_at.isnot(None))
        ).order_by(Trip.scheduled_at.asc())
    )
    trips = result.scalars().all()
    # The driver's reservations page shows who rides (owner 2026-11-03,
    # Lyft-style cards): name, photo and rating — never the phone.
    rider_ids = {t.rider_id for t in trips if t.rider_id}
    riders: dict[int, User] = {}
    if rider_ids:
        rows = (await db.execute(select(User).where(User.id.in_(rider_ids)))).scalars().all()
        riders = {u.id: u for u in rows}
    out = []
    for t in trips:
        d = _with_wall_clock_schedule(t, _trip_dict_for_user(t, user))
        rider = riders.get(t.rider_id)
        name, _phone = _resolve_rider_display(t, rider)
        d["rider_name"] = name
        d["rider_photo_url"] = (_abs_photo_url(rider.photo_url) or "") if rider else ""
        d["rider_rating"] = (round(float(rider.average_rating), 1)
                             if rider is not None and rider.average_rating is not None
                             else None)
        out.append(d)
    return out

@router.post("/trips/{trip_id}/cancel", dependencies=[Depends(_verify_api_key)])
async def cancel_trip(trip_id: int, request: Request, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    # The distance fee is priced BEFORE the row lock (owner 2026-12-25): it
    # may ask the routing provider where the driver is, and a routing call
    # must not hold the trip locked.
    #
    # `quote_token` is what GET /trips/{id}/cancel-quote signed for the
    # amount the rider's screen showed: valid, that exact amount is charged;
    # stale, today's amount; absent (an older app, whose dialog says "$5"),
    # the flat $5 it promised.
    from services import cancel_fee as _cancel_fee
    quote_token = None
    try:
        _early_body = await request.json()
        if isinstance(_early_body, dict):
            quote_token = _early_body.get("quote_token")
    except Exception:
        pass
    _shown_fee = None
    _pre_quote = None
    _quoted_as = None  # (stage, driver) the amount was worked out for
    if quote_token:
        _pre = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
        if _pre is not None:
            _quoted_as = (_cancel_fee.status_class(_pre.status), _pre.driver_id)
            _shown_fee = _cancel_fee.read_quote(quote_token, _pre)
            if _shown_fee is None and (_pre.status or "") in (
                    _cancel_fee.EN_ROUTE + _cancel_fee.AT_PICKUP):
                try:
                    _pre_quote = await _cancel_fee.rider_cancel_quote(db, _pre)
                except Exception as _q_err:
                    logging.warning("[CancelFee] quote failed for trip %s: %s", trip_id, _q_err)
    # Fix 6: Use FOR UPDATE to prevent race condition where driver accepts simultaneously
    result = await db.execute(
        select(Trip).where(Trip.id == trip_id).with_for_update()
        .execution_options(populate_existing=True))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")

    # ── CANCEL POLICY ───────────────────────────────────────────
    # Who may cancel a trip here:
    #   1. The owning rider — AND ONLY before a driver has been assigned.
    #   2. Admin / dispatch — at any time.
    #   3. The assigned driver — via POST /trips/{id}/driver-cancel
    #      (pre-pickup only, with reason + audit log + rematch).
    user_role = getattr(user, "role", None) or ""
    is_owner_rider = (user.id == trip.rider_id)
    is_privileged = user_role in ("admin", "dispatch")
    if not (is_owner_rider or is_privileged):
        logging.warning(
            "[Guard] BLOCKED cancel_trip trip=%d by user=%d (role=%s) — only "
            "rider or dispatch may cancel. rider_id=%d driver_id=%s",
            trip_id, user.id, user_role, trip.rider_id, trip.driver_id,
        )
        raise HTTPException(
            403,
            "Only the rider or Cruise support can cancel a trip. "
            "Drivers must contact support to request a cancellation.",
        )
    # Rider may cancel instantly at any point BEFORE pickup — even with a
    # driver assigned. The old policy forced the rider through
    # /request-cancel (dispatch approval), and their app treated the 403 as
    # "cancelled anyway": the rider walked away while the trip stayed alive
    # for the driver, who kept driving to a pickup that no longer existed.
    # The in-progress and terminal-state guards below are the real gate,
    # and the $5 fee + refund logic further down covers the en-route cases.
    # (Drivers still cannot cancel here — they use /driver-cancel, or
    # /request-cancel for dispatch review.)
    # Terminal-state guards stay the same — with ONE rider exception: an
    # IN-TRIP cancel (user spec 2026-09-23). The rider may end the ride at
    # any moment; the trip is charged the FULL estimate below (the same
    # real-money machinery as the $5 en-route fee captures it from the hold
    # and splits 60/40 to the driver). Everyone else keeps the 409.
    in_trip_full_fare = False
    if trip.status in ("in_trip", "in_progress"):
        if not is_owner_rider:
            raise HTTPException(409, "Cannot cancel a trip that is currently in progress")
        in_trip_full_fare = True
    if trip.status in ("completed", "canceled", "cancelled"):
        raise HTTPException(400, f"Cannot cancel trip with status '{trip.status}'")
    was_reservation = trip.status in (
        "scheduled", "scheduled_accepted", "scheduled_active")
    # Accept optional cancel_reason from body
    reason = None
    try:
        body = await request.json()
        reason = body.get("cancel_reason") if isinstance(body, dict) else None
    except Exception:
        pass
    # Apply $5 cancellation fee if driver was already en route and rider waited > 2 min
    # (the flat fee of an app that never asked for a quote; see quote_token above)
    # Use driver_assigned_at for accurate en-route timing (not updated_at which
    # changes on any trip update).
    #
    # Scheduled rides that have NOT been dispatched play by the published
    # policy instead (see _scheduled_cancel_fee): free >60 min out or with
    # no driver found; tier fee capped by the upfront fare inside the hour.
    cancellation_fee = 0.0
    if in_trip_full_fare:
        # Full estimate (user decision 2026-09-23): partial-capturing
        # cancellation_fee == fare from the hold charges exactly the quoted
        # price and releases any surcharge headroom — and the driver split
        # below pays out the same 60% a normal completion would.
        cancellation_fee = round(float(trip.fare or 0.0), 2)
    elif trip.status in ("scheduled", "scheduled_accepted", "scheduled_active"):
        # scheduled_active = the 30-min lockout (main.py), still not
        # dispatched: the rider's hub already warns the tier fee for it, and
        # leaving it out cancelled those reservations for free — the driver,
        # who had kept that whole hour for the ride, got nothing.
        cancellation_fee = _scheduled_cancel_fee(trip)
    elif trip.status in ("driver_en_route", "driver_arriving", "driver_arrived", "arrived"):
        reference_time = trip.driver_assigned_at or trip.updated_at
        # SQLite returns tz-naive datetimes — normalize before subtracting
        # from tz-aware now (Postgres timestamptz is already aware).
        if reference_time and reference_time.tzinfo is None:
            reference_time = reference_time.replace(tzinfo=timezone.utc)
        minutes_elapsed = (datetime.now(timezone.utc) - reference_time).total_seconds() / 60 if reference_time else 0
        # The amount was worked out for a stage and a driver: it only
        # stands while the locked row still shows both.
        _still_as_quoted = _quoted_as == (
            _cancel_fee.status_class(trip.status), trip.driver_id)
        if minutes_elapsed > 2:
            cancellation_fee = 5.0
            # Owner 2026-12-25 (services/cancel_fee.py): past the free
            # window the rider pays the stretch the driver drove, at the
            # category's rate, never less than $5 — and 60 % of the price
            # on a VIP whose driver is already at the pickup.
            if (is_owner_rider and _pre_quote and _still_as_quoted
                    and _pre_quote["rule"] in ("distance", "vip_at_pickup")):
                cancellation_fee = float(_pre_quote["fee"])
        if is_owner_rider and _shown_fee is not None and _still_as_quoted:
            # Exactly what the rider's screen showed a moment ago.
            cancellation_fee = float(_shown_fee)
    # Capture previous status BEFORE overwriting (needed for webhook payload)
    previous_status = trip.status
    had_driver = bool(trip.driver_id or trip.driver_assigned_at)
    trip.status = "cancelled"
    trip.cancel_reason = reason
    trip.cancellation_fee = cancellation_fee
    trip.updated_at = datetime.now(timezone.utc)

    # Cancel any pending dispatch offers so driver can't accept a dead trip
    pending_offers = await db.execute(
        select(DispatchOffer).where(
            DispatchOffer.trip_id == trip.id,
            DispatchOffer.status == "pending"
        )
    )
    _affected_driver_ids: set[int] = set()
    for stale_offer in pending_offers.scalars().all():
        stale_offer.status = "canceled"
        _affected_driver_ids.add(stale_offer.driver_id)
        logging.info("[Dispatch] Cancelled stale offer id=%d for cancelled trip %d", stale_offer.id, trip.id)

    # ---"= REFUND LOGIC ==="=
    # Hold not yet captured: ONE Stripe call settles it — partial-capture
    # exactly the cancellation fee (finally collected; it used to be
    # credited to the driver without ever charging the rider) and the
    # remainder releases instantly, or a plain cancel when fee == 0.
    if trip.payment_status == "held" and trip.stripe_payment_intent_id and _HAS_STRIPE:
        trip.payment_status = await _release_or_capture_fee_on_cancel(trip)
    # If rider was already charged, issue refund (full or less cancellation fee)
    elif trip.payment_status == "paid" and trip.stripe_payment_intent_id and _HAS_STRIPE:
        refund_amount_cents = int(round(((trip.fare or 0) - cancellation_fee) * 100))
        if cancellation_fee > 0 and refund_amount_cents > 0:
            # Credited while the charge still reads "paid": after the
            # partial refund the status is "refunded", which credits
            # nothing, and the driver lost his share of a fee the rider
            # did pay (2026-12-25).
            await _credit_driver_cancellation_fee(db, trip)
        if refund_amount_cents <= 0:
            # fee >= fare (the in-trip full-fare cancel): the charge stands
            # as-is — refunding here would hand back the very money the
            # rider agreed to pay (amount=None in Stripe = FULL refund).
            logging.info(
                "[Refund] Trip %d: no refund — cancellation fee $%.2f covers the fare $%.2f",
                trip_id, cancellation_fee, trip.fare or 0,
            )
        else:
            try:
                # Attempt refund through Stripe API
                refund = _stripe_mod.Refund.create(
                    payment_intent=trip.stripe_payment_intent_id,
                    amount=refund_amount_cents,
                    reason="requested_by_customer" if user.id == trip.rider_id else "requested_by_merchant"
                )
                trip.payment_status = "refunded"
                logging.info("[Refund] Trip %d refunded %.2f (fee: %.2f)", trip_id, (trip.fare or 0) - cancellation_fee, cancellation_fee)
            except Exception as e:
                logging.warning("[Refund] Failed to refund trip %d: %s -- marking for manual refund", trip_id, e)
                trip.payment_status = "pending_refund"  # Manual refund needed
    # ACH debits leave the rider's account at request time, not on completion,
    # and Stripe can neither cancel nor refund a PaymentIntent while it is
    # 'processing'. Flag it so the money is refunded once it settles instead of
    # silently keeping a cancelled trip's fare.
    elif trip.payment_status == "processing" and trip.stripe_payment_intent_id and _HAS_STRIPE:
        trip.payment_status = "pending_refund"
        logging.warning(
            "[Refund] Trip %d cancelled while ACH debit still processing (pi=%s) -- needs refund once settled",
            trip_id, trip.stripe_payment_intent_id,
        )

    # Credit the driver their 60% share of any charged cancellation fee
    # (same 60/40 ledger split as completed-trip fares; 40% = Company revenue).
    if cancellation_fee > 0:
        await _credit_driver_cancellation_fee(db, trip)

    from services.promotion_redemptions import settle_promotion_on_cancel
    await settle_promotion_on_cancel(db, trip, had_driver=had_driver)

    await db.commit()
    await db.refresh(trip)

    # ── Tell the driver who already took it ───────────────────────────
    #
    # The block below reaches drivers holding a *pending* offer. A driver
    # who accepted has no pending offer — they have a trip, and they are
    # driving to a pickup that is no longer there. Nothing told them.
    # A reservation removed by dispatch just fades out of the driver's app —
    # no push, no inbox (owner spec 2026-10-31). Only the RIDER's cancel is
    # news: "El pasajero ha cancelado su viaje".
    _silent = was_reservation and not is_owner_rider
    if trip.driver_id and user.id != trip.driver_id and not _silent:
        try:
            _drv = (await db.execute(
                select(User).where(User.id == trip.driver_id)
            )).scalar_one_or_none()
            if _drv:
                copy = _driver_cancel_copy(
                    trip, in_trip_full_fare=in_trip_full_fare)
                if was_reservation:
                    copy = {
                        "title": "Viaje reservado cancelado",
                        "body": "El pasajero ha cancelado su viaje.",
                        "title_en": "Reserved ride cancelled",
                        "body_en": "The rider has cancelled their trip.",
                    }
                _title = copy["title_en"] if user_lang(_drv) == "en" else copy["title"]
                _body = copy["body_en"] if user_lang(_drv) == "en" else copy["body"]
                db.add(Notification(
                    user_id=_drv.id,
                    title=_title,
                    body=_body,
                    notif_type="trip_cancelled",
                    data=json.dumps({"trip_id": trip.id}),
                ))
                await db.commit()
                if _drv.fcm_token:
                    _safe_create_task(_send_fcm_push_async(
                        _drv.fcm_token,
                        title=copy["title"],
                        body=copy["body"],
                        title_en=copy["title_en"],
                        body_en=copy["body_en"],
                        locale=user_lang(_drv),
                        data={
                            "type": "trip_cancelled",
                            "trip_id": str(trip.id),
                            "cancelled_by": "rider",
                        },
                    ))
                # The app watches the trip over SSE, so this is what moves
                # it off the trip screen without waiting for a poll.
                from services.event_bus import event_bus as _ev
                _safe_create_task(_ev.push_trip_update(trip.id, {
                    "status": "cancelled",
                    "cancelled_by": "rider",
                    "trip_id": trip.id,
                }))
                logging.info(
                    "[Cancel] Trip %s: told driver %s the rider cancelled",
                    trip.id, _drv.id,
                )
        except Exception as e:
            logging.warning(
                "[Cancel] Trip %s: could not notify driver %s: %s",
                trip.id, trip.driver_id, e,
            )

    # Evict pending-offer cache + push empty offers list via SSE to every driver
    # that had a live offer on this trip. Without this the driver app keeps
    # showing the ride card until its next poll (up to ~5s) even though the
    # trip is dead.
    if _affected_driver_ids:
        try:
            from routers.dispatch import _pending_cache as _dispatch_pending_cache
            for _drv_id in _affected_driver_ids:
                _dispatch_pending_cache.pop(_drv_id, None)
        except Exception:
            pass
        try:
            from services.event_bus import event_bus as _ev_bus
            for _drv_id in _affected_driver_ids:
                _safe_create_task(_ev_bus.push_driver_offer(_drv_id, []))
        except Exception as _ev_err:
            logging.warning("[Dispatch] SSE offer-cleared push failed for trip %d: %s", trip.id, _ev_err)

    if _HAS_FIRESTORE:
        try:
            cancelled_by = "driver" if user.id == trip.driver_id else "rider"
            firestore_sync.sync_trip_status(
                trip_id=trip.id, status="cancelled",
                cancel_reason=reason,
                cancellation_fee=cancellation_fee,
                cancelled_by=cancelled_by,
                payment_status=trip.payment_status,
            )
        except Exception as e:
            logging.error("Firestore sync on cancel_trip failed: %s", e)

    # --- n8n webhook trigger ===
    _cancelled_by = "driver" if user.id == trip.driver_id else "rider"
    _safe_create_task(_n8n_fire("trip-cancelled", {
        "trip_id": trip.id, "rider_id": trip.rider_id, "driver_id": trip.driver_id,
        "cancel_reason": reason or "", "cancelled_by": _cancelled_by,
        "cancellation_fee": cancellation_fee,
        "payment_status": trip.payment_status,
        "previous_status": previous_status,
        "pickup_address": trip.pickup_address or "",
        "dropoff_address": trip.dropoff_address or "",
    }))

    # The rider's lock-screen trip card must not outlive the trip (user
    # report 2026-09-23) — end it from the server too, so a killed app
    # still sees it come down. Fail-soft inside.
    _safe_create_task(_push_ride_live_activity(trip.id, "cancelled"))

    # Deferred face-check kick (2026-10-23): the rider's cancel also ends
    # the trip for the assigned driver — the cut lands here.
    await _apply_deferred_face_kick(db, trip.driver_id)
    await _apply_last_trip(db, trip.driver_id, trip.id)

    return {**_trip_dict_for_user(trip, user), "cancellation_fee": cancellation_fee, "payment_status": trip.payment_status}

# ---====================================================
#  DRIVER CANCEL  (pre-pickup only, no dispatch pre-approval)
# ---====================================================

# Statuses in which the assigned driver may still cancel (rider NOT aboard).
_DRIVER_CANCELLABLE_STATUSES = (
    "accepted", "driver_assigned", "driver_en_route",
    "en_route_to_pickup", "driver_arriving", "arrived", "driver_arrived",
)


@router.post("/trips/{trip_id}/driver-cancel", dependencies=[Depends(_verify_api_key)])
async def driver_cancel_trip(
    trip_id: int,
    request: Request,
    payload: dict = Body(...),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Allow the ASSIGNED driver to cancel an accepted trip before pickup,
    without dispatch pre-approval (independent-contractor requirement).

    - Requires a reason (from the in-app reason list).
    - Logs trip/driver/timestamp/location/reason/previous status and a
      fraud-suspicion heuristic into the tamper-evident audit chain.
    - Returns the trip to "requested" and triggers a rematch (offer to the
      next nearest driver, excluding the cancelling one).
    - A cancellation alone NEVER reduces the driver's priority, premium
      access, or triggers suspension/deactivation — only documented fraud,
      safety, or abuse can, via manual review.
    """
    reason = (payload.get("reason") or "").strip() if isinstance(payload, dict) else ""
    if not reason:
        raise HTTPException(400, "reason is required")

    result = await db.execute(select(Trip).where(Trip.id == trip_id).with_for_update())
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")

    if user.id != trip.driver_id or user.role != "driver":
        raise HTTPException(403, "Only the assigned driver can cancel this trip")

    # Rider already aboard → the trip ENDS here (user spec 2026-09-19: the
    # driver may cancel at ANY stage, to-pickup or to-dropoff). NO rematch —
    # the rider is already in the car — and no money moves either way: the
    # hold releases in full and the driver is not paid, exactly what the
    # sheet announces ("No se te pagará por este viaje").
    if trip.status in ("in_trip", "in_progress"):
        previous_status = trip.status
        driver_lat = payload.get("lat") if isinstance(payload, dict) else None
        driver_lng = payload.get("lng") if isinstance(payload, dict) else None
        _security_audit_log(
            "DRIVER_TRIP_CANCELLED",
            request.client.host if request.client else "app",
            (
                f"trip_id={trip.id} driver_id={user.id} previous_status={previous_status} "
                f"reason={reason!r} lat={driver_lat} lng={driver_lng} "
                f"fraud_suspected=False"
            ),
            user_id=user.id,
        )
        had_driver = bool(trip.driver_id or trip.driver_assigned_at)
        trip.status = "cancelled"
        trip.cancel_reason = reason
        trip.cancellation_fee = 0.0
        trip.updated_at = datetime.now(timezone.utc)
        trip.payment_status = await _release_or_capture_fee_on_cancel(trip)
        from services.promotion_redemptions import settle_promotion_on_cancel
        await settle_promotion_on_cancel(db, trip, had_driver=had_driver)
        await db.commit()
        await db.refresh(trip)
        try:
            _safe_create_task(emit_trip_status(
                trip_id=trip.id, status="cancelled",
                extra={"cancelled_by": "driver", "reason": reason},
            ))
        except Exception as _sock_err:
            logging.warning("[DriverCancel] in-trip emit failed for trip %d: %s", trip.id, _sock_err)
        if _HAS_FIRESTORE:
            try:
                firestore_sync.sync_trip_status(
                    trip_id=trip.id, status="cancelled", cancelled_by="driver",
                )
            except Exception as _fs_err:
                logging.warning("[DriverCancel] in-trip firestore sync failed for trip %d: %s", trip.id, _fs_err)
        try:
            rider_res = await db.execute(select(User).where(User.id == trip.rider_id))
            rider = rider_res.scalar_one_or_none()
            if rider and rider.fcm_token:
                _safe_create_task(_send_fcm_push_async(
                    rider.fcm_token,
                    "Viaje cancelado",
                    "Tu conductor canceló el viaje. Puedes solicitar uno nuevo cuando quieras.",
                    title_en="Trip cancelled",
                    body_en="Your driver cancelled the trip. You can request a new ride whenever you're ready.",
                    locale=user_lang(rider),
                    data={"type": "driver_cancelled", "trip_id": str(trip.id)},
                ))
        except Exception as _fcm_err:
            logging.warning("[DriverCancel] in-trip rider FCM failed for trip %d: %s", trip.id, _fcm_err)
        # The rider's lock-screen card dies with the trip (2026-09-23).
        _safe_create_task(_push_ride_live_activity(trip.id, "cancelled"))
        # Deferred face-check kick (2026-10-23): the trip closed — a selfie
        # rejected mid-trip takes the driver offline now.
        await _apply_deferred_face_kick(db, user.id)
        await _apply_last_trip(db, user.id, trip.id)
        return {"status": "ok", "in_trip_cancelled": True}
    if trip.status in ("completed", "canceled", "cancelled"):
        raise HTTPException(400, f"Cannot cancel trip with status '{trip.status}'")
    if trip.status not in _DRIVER_CANCELLABLE_STATUSES:
        raise HTTPException(409, f"Trip status '{trip.status}' cannot be cancelled by the driver")

    previous_status = trip.status

    # ── Fraud heuristic (documented, review-only signal) ──
    # Cancelling AFTER arriving at the pickup point flags the entry for
    # manual fraud review. It has NO automatic consequence for the driver.
    fraud_suspected = previous_status in ("arrived", "driver_arrived")
    driver_lat = payload.get("lat") if isinstance(payload, dict) else None
    driver_lng = payload.get("lng") if isinstance(payload, dict) else None

    # ── Tamper-evident audit log ──
    _security_audit_log(
        "DRIVER_TRIP_CANCELLED",
        request.client.host if request.client else "app",
        (
            f"trip_id={trip.id} driver_id={user.id} previous_status={previous_status} "
            f"reason={reason!r} lat={driver_lat} lng={driver_lng} "
            f"fraud_suspected={fraud_suspected}"
        ),
        user_id=user.id,
    )

    # ── Return the trip to the dispatch pool (rematch) ──
    trip.driver_id = None
    trip.rider_approach_notified_at = None
    trip.status = "requested"
    trip.cancel_reason = None  # fresh dispatch cycle — the record lives in the audit log
    trip.driver_assigned_at = None
    trip.updated_at = datetime.now(timezone.utc)
    await db.commit()
    await db.refresh(trip)

    # ── Rider: back to searching state (socket + firestore + push) ──
    try:
        _safe_create_task(emit_trip_status(
            trip_id=trip.id, status="requested", extra={"driver_id": None},
        ))
    except Exception as _sock_err:
        logging.warning("[DriverCancel] trip_status emit failed for trip %d: %s", trip.id, _sock_err)
    if _HAS_FIRESTORE:
        try:
            firestore_sync.sync_trip_status(
                trip_id=trip.id, status="requested", cancelled_by="driver",
            )
        except Exception as _fs_err:
            logging.warning("[DriverCancel] firestore sync failed for trip %d: %s", trip.id, _fs_err)
    try:
        rider_res = await db.execute(select(User).where(User.id == trip.rider_id))
        rider = rider_res.scalar_one_or_none()
        if rider and rider.fcm_token:
            _safe_create_task(_send_fcm_push_async(
                rider.fcm_token,
                "Buscándote otro conductor",
                "Tu conductor anterior canceló — te estamos asignando uno nuevo ahora.",
                title_en="Finding you another driver",
                body_en="Your previous driver cancelled — we're matching you with a new driver now.",
                locale=user_lang(rider),
                data={"type": "driver_cancelled", "trip_id": str(trip.id)},
            ))
    except Exception as _fcm_err:
        logging.warning("[DriverCancel] rider FCM failed for trip %d: %s", trip.id, _fcm_err)

    # The lock-screen card was for the driver who just left — bring it down
    # until the rematch lands (2026-09-23; app-side the new assignment
    # starts a fresh card).
    _safe_create_task(_push_ride_live_activity(trip.id, "cancelled"))

    # ── Rematch: offer to the next nearest driver (mirrors reject_offer) ──
    rematch_offer_id = None
    rematch_driver_id = None
    try:
        from routers.dispatch import (
            _find_nearest_drivers, _send_offer_to_driver, _bump_offer_counter,
            _auto_cascade, _cascade_tasks,
        )
        prev_offers = await db.execute(
            select(DispatchOffer).where(
                and_(DispatchOffer.trip_id == trip.id, DispatchOffer.status == "pending")
            )
        )
        tried_ids = set()
        for stale in prev_offers.scalars().all():
            stale.status = "expired"
            await _bump_offer_counter(db, stale.driver_id, "expired")
            tried_ids.add(stale.driver_id)
        tried_ids.add(user.id)
        await db.commit()

        drivers_sorted = await _find_nearest_drivers(
            db,
            pickup_lat=trip.pickup_lat or 0,
            pickup_lng=trip.pickup_lng or 0,
            exclude_driver_ids=tried_ids,
            vehicle_type=trip.vehicle_type or "comfort",
            limit=5,
            dropoff_lat=trip.dropoff_lat,
            dropoff_lng=trip.dropoff_lng,
        )
        if drivers_sorted:
            next_driver = drivers_sorted[0]
            rider_name, rider_phone = _resolve_rider_display(trip, rider)
            rider_photo = (_abs_photo_url(rider.photo_url) or "") if rider else ""
            new_offer = await _send_offer_to_driver(
                db, trip, next_driver, rider_name, rider_phone, rider_photo,
            )
            old_task = _cascade_tasks.pop(trip.id, None)
            if old_task and not old_task.done():
                old_task.cancel()
            _cascade_tasks[trip.id] = _safe_create_task(
                _auto_cascade(trip.id, new_offer.id, next_driver.id)
            )
            rematch_offer_id = new_offer.id
            rematch_driver_id = next_driver.id
    except Exception as _rematch_err:
        # Non-fatal: the trip stays "requested" and UnmatchedTripRetryAgent
        # will re-offer it on its next cycle.
        logging.error(
            "[DriverCancel] rematch failed for trip %d: %s — left as requested for retry agent",
            trip.id, _rematch_err,
        )

    # Deferred face-check kick (2026-10-23): the cancelling driver is free —
    # a selfie rejected mid-trip takes them offline now.
    await _apply_deferred_face_kick(db, user.id)
    await _apply_last_trip(db, user.id, trip.id)

    return {
        "status": "cancelled_by_driver",
        "trip_id": trip.id,
        "rematch": rematch_driver_id is not None,
        "rematch_offer_id": rematch_offer_id,
        "rematch_driver_id": rematch_driver_id,
    }

# ---====================================================
#  REQUEST CANCEL  (non-destructive: creates ActionRequest)
# ---====================================================

@router.post("/trips/{trip_id}/request-cancel", dependencies=[Depends(_verify_api_key)])
async def request_cancel_trip(
    trip_id: int,
    payload: dict = Body(...),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Create a pending cancel_trip ActionRequest that dispatch must approve.

    Under the new strict cancel policy, drivers cannot unilaterally cancel a
    trip. Riders and drivers use this endpoint to file a cancellation request
    that appears in the dispatch panel; dispatch/admin then decide whether to
    approve or reject it via the existing action-request flow.
    """
    # --- Body validation -------------------------------------------------
    reason = (payload.get("reason") or "").strip() if isinstance(payload, dict) else ""
    urgency = (payload.get("urgency") or "normal").strip().lower() if isinstance(payload, dict) else "normal"
    if urgency not in ("low", "normal", "high"):
        raise HTTPException(400, "urgency must be one of: low, normal, high")
    if not reason:
        raise HTTPException(400, "reason is required")

    # --- Trip lookup + authz --------------------------------------------
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")

    if user.id == trip.rider_id:
        requested_by = "rider"
    elif user.id == trip.driver_id:
        requested_by = "driver"
    else:
        raise HTTPException(403, "Not authorized to request cancellation for this trip")

    # Block requests against terminal trips
    if trip.status in ("completed", "cancelled", "canceled"):
        raise HTTPException(400, f"Cannot request cancel on trip with status '{trip.status}'")

    # --- Resolve / create a SupportChat row (ActionRequest.chat_id NOT NULL)
    chat_id: Optional[int] = None
    try:
        chat_r = await db.execute(
            select(SupportChat).where(
                SupportChat.user_id == user.id,
                SupportChat.status == "open",
            ).order_by(SupportChat.id.desc()).limit(1)
        )
        existing_chat = chat_r.scalar_one_or_none()
        if existing_chat:
            chat_id = existing_chat.id
        else:
            new_chat = SupportChat(
                user_id=user.id,
                status="open",
                subject=f"Cancel request trip #{trip.id}",
                agent_name="dispatch",
                bot_phase="action_request",
                needs_escalation=True,
            )
            db.add(new_chat)
            await db.flush()
            chat_id = new_chat.id
    except Exception as e:
        logging.error("[CancelRequest] Failed to resolve SupportChat for user %d: %s", user.id, e)
        await db.rollback()
        raise HTTPException(500, "Failed to create cancel request")

    # --- Create the ActionRequest ---------------------------------------
    user_name = f"{user.first_name or ''} {user.last_name or ''}".strip() or f"User #{user.id}"
    details_payload = {
        "requested_by": requested_by,
        "reason": reason,
        "urgency": urgency,
        "trip_id": trip.id,
        "trip_status_at_request": trip.status,
        "pickup_address": trip.pickup_address or "",
        "dropoff_address": trip.dropoff_address or "",
    }
    try:
        ar = ActionRequest(
            chat_id=chat_id,
            user_id=user.id,
            user_name=user_name,
            user_type=requested_by,
            agent_name="dispatch",
            action_type="cancel_trip",
            details=json.dumps(details_payload, ensure_ascii=False),
            status="pending",
            created_at=utc_now(),
        )
        db.add(ar)
        await db.commit()
        await db.refresh(ar)
    except Exception as e:
        logging.error("[CancelRequest] Failed to insert ActionRequest for trip %d user %d: %s", trip_id, user.id, e)
        await db.rollback()
        raise HTTPException(500, "Failed to create cancel request")

    logging.warning(
        "[CancelRequest] trip_id=%d user_id=%d role=%s reason=%r urgency=%s action_request_id=%d",
        trip.id, user.id, requested_by, reason, urgency, ar.id,
    )

    # --- Firestore notification so dispatch panel sees it instantly ----
    if _HAS_FIRESTORE:
        try:
            firestore_sync.sync_action_request(ar.id, {
                "type": "cancel_trip",
                "chat_id": chat_id,
                "user_id": user.id,
                "user_name": user_name,
                "user_type": requested_by,
                "agent_name": "dispatch",
                "details": details_payload,
                "status": "pending",
                "trip_id": trip.id,
                "urgency": urgency,
            })
        except Exception as e:
            logging.warning("[CancelRequest] Firestore sync_action_request failed: %s", e)
        try:
            firestore_sync.sync_dispatch_notification(
                chat_id or 0,
                user_name,
                "cancel_trip_request",
                f"Cancel request for trip #{trip.id} ({requested_by}, {urgency}): {reason}",
            )
        except Exception as e:
            logging.warning("[CancelRequest] Firestore sync_dispatch_notification failed: %s", e)

    return {
        "ok": True,
        "action_request_id": ar.id,
        "message": "Tu solicitud fue enviada a nuestro equipo",
    }

# ---====================================================
#  LIVE TRIP SHARING  ENDPOINTS
# ---====================================================

@router.post("/trips/{trip_id}/share", dependencies=[Depends(_verify_api_key)])
async def share_trip(
    trip_id: int,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Generate a share token for live trip tracking."""
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.rider_id != user.id and trip.driver_id != user.id:
        raise HTTPException(403, "Not authorized to share this trip")
    # Canonical "cancelled" too: the old check only knew "canceled".
    if _is_share_finished(trip.status):
        raise HTTPException(400, "Cannot share a completed or canceled trip")

    # Reuse existing token if still valid
    if trip.share_token and trip.share_expires_at and trip.share_expires_at > datetime.now(timezone.utc):
        return {
            "share_token": trip.share_token,
            "share_url": f"/track/{trip.share_token}",
            "expires_at": trip.share_expires_at.isoformat(),
        }

    # Generate new token
    token = secrets.token_urlsafe(32)
    trip.share_token = token
    trip.share_expires_at = datetime.now(timezone.utc) + timedelta(hours=24)
    await db.commit()
    await db.refresh(trip)

    return {
        "share_token": token,
        "share_url": f"/track/{token}",
        "expires_at": trip.share_expires_at.isoformat(),
    }


def _share_link_expired(expires_at) -> bool:
    """True when a share link is past its expiry.

    Normalises the timestamp first. A naive value compared against an
    aware now() raises TypeError, which surfaced as a 500 on a public,
    unauthenticated endpoint — anyone opening a shared link could hit it.
    A missing expiry means no expiry.
    """
    if expires_at is None:
        return False
    if expires_at.tzinfo is None:
        expires_at = expires_at.replace(tzinfo=timezone.utc)
    return expires_at < datetime.now(timezone.utc)


def _is_share_finished(status: str | None) -> bool:
    """True once a shared link should stop resolving.

    Normalised through _STATUS_ALIASES first, so a driver app sending
    'canceled' or 'trip_completed' does not quietly keep a link alive.
    """
    raw = (status or "").strip().lower()
    return _STATUS_ALIASES.get(raw, raw) in ("completed", "cancelled")


def _shared_stops(trip: Trip) -> list[dict]:
    """The trip's stops for the shared page: where, and whether the car
    already left it (departed_at, written by /trips/{id}/stop-departed)."""
    try:
        raw = json.loads(trip.stops) if trip.stops else []
    except (TypeError, ValueError):
        return []
    out = []
    for st in raw if isinstance(raw, list) else []:
        if not isinstance(st, dict):
            continue
        try:
            lat, lng = float(st["lat"]), float(st["lng"])
        except (KeyError, TypeError, ValueError):
            continue
        out.append({
            "lat": lat, "lng": lng,
            "label": (st.get("label") or "")[:200],
            "done": bool(st.get("departed_at")),
        })
    return out


@router.get("/trips/shared/{token}")
async def get_shared_trip(token: str, lang: str = "es",
                          db: AsyncSession = Depends(get_db)):
    """Public endpoint: what the person a rider shared the trip with sees.

    Lyft-style page (owner 2026-11-10, drawing UeiA62ZRiTjqzH63WeeSDi): the
    rider's first name, the driver's first name + initial, photo and
    rating, the car and its plate. Never a phone number, the pickup code,
    the price or the driver's last name — anyone holding the link reads
    this, no login.
    """
    if not token or len(token) > 64:
        raise HTTPException(400, "Invalid token")
    result = await db.execute(select(Trip).where(Trip.share_token == token))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Shared trip not found")
    if _share_link_expired(trip.share_expires_at):
        raise HTTPException(410, "Share link has expired")

    lang = "es" if (lang or "").lower().startswith("es") else "en"
    rider = None
    if trip.rider_id:
        rider = (await db.execute(
            select(User).where(User.id == trip.rider_id))).scalar_one_or_none()
    rider_name, _ = _resolve_rider_display(trip, rider)
    rider_first = (rider_name or "").split(" ")[0] if rider_name else ""
    if rider_first in ("Guest", "Rider"):
        rider_first = ""

    driver = None
    if trip.driver_id:
        driver_row = await db.execute(select(User).where(User.id == trip.driver_id))
        drv = driver_row.scalar_one_or_none()
        if drv is not None:
            first = (drv.first_name or "").strip()
            last = (drv.last_name or "").strip()
            car_line, plate = "", ""
            from routers.drivers import _get_active_vehicle
            veh = await _get_active_vehicle(db, drv.id)
            if veh is not None:
                car_line = vehicle_car_line(veh.make, veh.model, veh.color, lang)
                plate = (veh.plate or "").strip().upper()
            rating = drv.average_rating
            driver = {
                "name": f"{first} {last[:1]}.".strip() if last else first,
                "first_name": first,
                "photo_url": _abs_photo_url(drv.photo_url) or "",
                "rating": round(float(rating), 1) if rating else None,
                "car": car_line,
                "plate": plate,
            }

    from routers.payments import MAPBOX_TOKEN
    raw_status = (trip.status or "").strip().lower()
    return {
        "trip_id": trip.id,
        "pickup_address": trip.pickup_address,
        "dropoff_address": trip.dropoff_address,
        "pickup_lat": trip.pickup_lat,
        "pickup_lng": trip.pickup_lng,
        "dropoff_lat": trip.dropoff_lat,
        "dropoff_lng": trip.dropoff_lng,
        "stops": _shared_stops(trip),
        "status": _STATUS_ALIASES.get(raw_status, raw_status),
        "vehicle_type": trip.vehicle_type,
        "rider_first_name": rider_first,
        "driver": driver,
        "completed_at": trip.completed_at.isoformat() if trip.completed_at else None,
        "created_at": trip.created_at.isoformat() if trip.created_at else None,
        "map_token": MAPBOX_TOKEN,
    }


@router.get("/trips/shared/{token}/location")
async def get_shared_trip_location(token: str, db: AsyncSession = Depends(get_db)):
    """Public endpoint: get live driver location for a shared trip.

    Stops the moment the trip does. This used to check only the 24-hour
    expiry, so after the rider was dropped off the link kept streaming the
    DRIVER's live coordinates to whoever they had sent it to — for the rest
    of the day, following them through their next fares and home. The rider
    shared a ride, not a day of someone else's movements, and the driver
    never agreed to any of it.

    The position is the newest fix the driver app sent over the trip's
    socket (~1/s, services/shared_trip_fix.py) so the page's car moves
    smoothly; the heartbeat position only when that is missing or stale.
    """
    if not token or len(token) > 64:
        raise HTTPException(400, "Invalid token")
    result = await db.execute(select(Trip).where(Trip.share_token == token))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Shared trip not found")
    if _share_link_expired(trip.share_expires_at):
        raise HTTPException(410, "Share link has expired")
    if _is_share_finished(trip.status):
        raise HTTPException(410, "This trip has ended")

    raw_status = (trip.status or "").strip().lower()
    status = _STATUS_ALIASES.get(raw_status, raw_status)
    if not trip.driver_id:
        return {"lat": None, "lng": None, "status": status}

    from services.shared_trip_fix import latest_fix
    fix = await latest_fix(trip.id)
    if fix is not None:
        return {"lat": fix["lat"], "lng": fix["lng"], "heading": fix.get("heading"),
                "speed": fix.get("speed"), "age": fix.get("age"), "status": status}

    driver_result = await db.execute(select(User).where(User.id == trip.driver_id))
    driver = driver_result.scalar_one_or_none()
    if not driver:
        return {"lat": None, "lng": None, "status": status}

    return {
        "lat": driver.lat,
        "lng": driver.lng,
        "heading": None,
        "speed": None,
        "age": None,
        "status": status,
    }


@router.get("/track/{token}")
async def serve_shared_trip_page(token: str):
    """Serve the shared trip tracking web page."""
    if not token or len(token) > 64 or not re.match(r'^[A-Za-z0-9_\-]+$', token):
        raise HTTPException(400, "Invalid token")
    import os as _os

    # The page lives in backend/static, one level ABOVE this file's routers/
    # directory. The old path joined "static" onto routers/ itself, so every
    # shared link resolved to a 404 — verified against production before
    # changing it. The rider sent a tracking link to someone worried about
    # them and that person got a JSON error page.
    _here = _os.path.dirname(_os.path.abspath(__file__))
    candidates = [
        _os.path.join(_os.path.dirname(_here), "static", "shared_trip.html"),
        _os.path.join(_here, "static", "shared_trip.html"),
    ]
    html_path = next((p for p in candidates if _os.path.isfile(p)), None)
    if html_path is None:
        logging.error(
            "[Share] shared_trip.html missing — looked in %s", candidates
        )
        raise HTTPException(404, "Tracking page not found")
    return FileResponse(html_path, media_type="text/html")


# ---====================================================
#  RATING  ENDPOINTS
# ---====================================================

@router.post("/trips/{trip_id}/rate", dependencies=[Depends(_verify_api_key)])
async def rate_trip(
    trip_id: int,
    body: RateTripIn,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    trip_result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = trip_result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if user.role != "rider" or trip.rider_id != user.id:
        raise HTTPException(403, "Only the rider of this trip can rate it")
    if trip.status != "completed":
        raise HTTPException(400, "Trip must be completed before rating")
    if not trip.driver_id:
        raise HTTPException(400, "Cannot rate - no driver on this trip")

    existing = await db.execute(
        select(Rating).where(and_(Rating.trip_id == trip_id, Rating.from_user_id == user.id))
    )
    if existing.scalar_one_or_none():
        raise HTTPException(409, "Already rated this trip")

    stars = body.stars
    to_user_id = trip.driver_id
    tip_result = await _charge_and_credit_tip(db, trip, user, body.tip_amount)
    tip_amount = float(tip_result.get("tip_amount") or 0.0)
    rating = Rating(
        trip_id=trip_id,
        from_user_id=user.id,
        to_user_id=to_user_id,
        stars=stars,
        comment=body.comment,
        tip_amount=tip_amount,
    )
    db.add(rating)
    await db.commit()
    await db.refresh(rating)

    notif = Notification(
        user_id=to_user_id,
        title="New Rating",
        body=f"You received a {stars}-star rating!" + (f" + ${tip_amount:.2f} tip" if tip_amount > 0 else ""),
        notif_type="trip",
    )
    db.add(notif)
    await db.commit()

    if to_user_id == trip.driver_id and trip.driver_id:
        # ── Order matters ────────────────────────────────────────────
        # The score moves FIRST, and only then do the tier and the cruise
        # level get re-evaluated against it. Both of them read
        # users.average_rating, so running them before the step is applied
        # judged the driver on the rating before this one — every
        # promotion would arrive one trip late.
        #
        # This was not a problem while they averaged the ratings table:
        # that query saw the row inserted a few lines above. It is a
        # problem now, and the fix is the ordering, not a second read.
        try:
            driver_result = await db.execute(select(User).where(User.id == trip.driver_id))
            driver = driver_result.scalar_one_or_none()
            if driver:
                avg_rating = await rating_actions.apply_driver_rating(db, driver, stars)
                await db.commit()

                # Premium ↔ Comfort, then Bronze → Silver → Gold.
                try:
                    await reevaluate_driver_tier(db, trip.driver_id)
                except Exception as e:
                    logging.warning("[Tier] Re-evaluation failed for driver %s: %s", trip.driver_id, e)
                try:
                    await evaluate_driver_level(db, trip.driver_id)
                except Exception as e:
                    logging.warning("[CruiseLevel] Post-rating evaluation failed for driver %s: %s", trip.driver_id, e)
                # Both may have written; re-read so what goes to Firestore
                # is what the database now holds.
                await db.refresh(driver)

                # Sync updated rating + cruise level to Firestore
                if _HAS_FIRESTORE:
                    try:
                        firestore_sync.sync_driver(
                            user_id=driver.id,
                            first_name=driver.first_name,
                            last_name=driver.last_name,
                            phone=driver.phone or "",
                            photo_url=_abs_photo_url(driver.photo_url) or "",
                            is_online=driver.is_online,
                            lat=driver.lat, lng=driver.lng,
                            status=driver.status,
                            cruise_level=driver.cruise_level or "bronze",
                            average_rating=driver.average_rating,
                        )
                    except Exception as fs_err:
                        logging.warning("[Rating] Firestore sync after rating failed: %s", fs_err)
        except Exception as e:
            logging.warning("[Rating] avg_rating update failed for driver %s: %s", trip.driver_id, e)

    return {
        "id": rating.id,
        "stars": rating.stars,
        "tip_amount": rating.tip_amount,
        "stripe_status": tip_result.get("stripe_status"),
    }

@router.get("/users/{user_id}/ratings", dependencies=[Depends(_verify_api_key)])
async def get_user_ratings(user_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    # Authorization: users can only view their own ratings
    if user.id != user_id:
        raise HTTPException(403, "Not authorized to view these ratings")
    result = await db.execute(
        select(Rating).where(Rating.to_user_id == user_id).order_by(Rating.created_at.desc())
    )
    ratings = result.scalars().all()
    # The headline figure is the stored score, not the mean of the list
    # below it — two different numbers under one word would be worse than
    # either. The list is still every rating, newest first.
    score, _ = await _compute_user_rating(db, user_id)
    return {
        "average": score if score is not None else 0.0,
        "count": len(ratings),
        "ratings": [
            {"id": r.id, "trip_id": r.trip_id, "stars": r.stars, "comment": r.comment,
             "tip_amount": r.tip_amount, "created_at": r.created_at.isoformat() if r.created_at else None}
            for r in ratings
        ],
    }

# ---====================================================
#  CHAT  ENDPOINTS
# ---====================================================

@router.post("/trips/{trip_id}/chat", dependencies=[Depends(_verify_api_key)])
async def send_chat_message(trip_id: int, request: Request, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    body = await request.json()
    msg_text = body.get("message", "").strip()
    if not msg_text:
        raise HTTPException(400, "Message cannot be empty")

    trip_result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = trip_result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if user.id != trip.rider_id and user.id != trip.driver_id:
        raise HTTPException(403, "Not a participant in this trip")

    receiver_id = trip.driver_id if user.id == trip.rider_id else trip.rider_id
    if not receiver_id:
        raise HTTPException(400, "No counterpart on this trip")

    msg = ChatMessage(
        trip_id=trip_id,
        sender_id=user.id,
        receiver_id=receiver_id,
        message=msg_text,
    )
    db.add(msg)
    await db.commit()
    await db.refresh(msg)

    # --- Socket.IO instant broadcast (sub-100ms when both online) ===
    try:
        sender_role = "driver" if user.id == trip.driver_id else "rider"
        _safe_create_task(emit_chat_message(
            trip_id=trip_id,
            sender_id=user.id,
            sender_role=sender_role,
            message=msg_text,
            timestamp=int(msg.created_at.timestamp() * 1000) if msg.created_at else int(datetime.now(timezone.utc).timestamp() * 1000),
        ))
    except Exception:
        pass  # Never let Socket.IO failure block chat

    # --- FCM push notification to the other participant ===
    try:
        receiver_result = await db.execute(select(User).where(User.id == receiver_id))
        receiver_user = receiver_result.scalar_one_or_none()
        if receiver_user and receiver_user.fcm_token:
            sender_name = f"{user.first_name or ''} {user.last_name or ''}".strip() or "Someone"
            sender_role = "driver" if user.id == trip.driver_id else "rider"
            await _send_fcm_push_async(
                receiver_user.fcm_token,
                title=f"Message from {sender_name}",
                body=msg_text[:200],
                data={"type": "chat_message", "trip_id": str(trip_id), "sender_role": sender_role},
            )
    except Exception:
        pass  # Never let notification failure block chat

    sender_role_resp = "driver" if user.id == trip.driver_id else "rider"
    return {
        "id": msg.id, "trip_id": msg.trip_id, "sender_id": msg.sender_id,
        "receiver_id": msg.receiver_id, "sender_role": sender_role_resp,
        "message": msg.message,
        "is_read": msg.is_read, "created_at": msg.created_at.isoformat() if msg.created_at else None,
    }

@router.get("/trips/{trip_id}/chat", dependencies=[Depends(_verify_api_key)])
async def get_chat_messages(
    trip_id: int,
    peek: bool = False,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Fetch chat messages for a trip.

    Default behavior marks inbound messages as read (caller is reading).
    Pass ``?peek=true`` to read the same payload without flipping read
    state — used by the unread-count badge polling on the rider tracking
    screen so it does not silently zero itself the moment it polls.
    """
    # Verify user is a participant
    trip_result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = trip_result.scalar_one_or_none()
    if not trip or (user.id != trip.rider_id and user.id != trip.driver_id):
        raise HTTPException(status_code=403, detail="Not a participant in this trip")
    result = await db.execute(
        select(ChatMessage).where(ChatMessage.trip_id == trip_id).order_by(ChatMessage.created_at.asc())
    )
    messages = result.scalars().all()
    if not peek:
        # Caller is actively reading the conversation — mark inbound as read.
        for m in messages:
            if m.receiver_id == user.id and not m.is_read:
                m.is_read = True
        await db.commit()
    return [
        {"id": m.id, "sender_id": m.sender_id, "receiver_id": m.receiver_id,
         "sender_role": "driver" if m.sender_id == trip.driver_id else "rider",
         "message": m.message, "is_read": m.is_read,
         "created_at": m.created_at.isoformat() if m.created_at else None}
        for m in messages
    ]

# ---====================================================
#  TIPPING
# ---====================================================

async def _charge_and_credit_tip(
    db: AsyncSession, trip: Trip, user: User, tip_amount: float,
) -> dict:
    if user.role != "rider" or trip.rider_id != user.id:
        raise HTTPException(403, "Only the rider of this trip can tip")
    if trip.status != "completed":
        raise HTTPException(400, "Can only tip completed trips")
    if not trip.driver_id:
        raise HTTPException(400, "Cannot tip a trip without a driver")
    if not math.isfinite(tip_amount) or not 0 <= tip_amount <= 100:
        raise HTTPException(400, "Tip must be a finite amount between 0 and 100")
    if 0 < tip_amount < 0.50:
        raise HTTPException(400, "A tip must be at least $0.50")
    tip_cents = int(round(tip_amount * 100))
    if tip_cents == 0:
        return {"status": "ok", "tip_amount": 0.0, "stripe_status": "not_requested"}

    locked_r = await db.execute(
        select(Trip)
        .where(Trip.id == trip.id)
        .with_for_update()
        .execution_options(populate_existing=True)
    )
    trip = locked_r.scalar_one()
    if float(trip.tip_amount or 0.0) > 0:
        return {
            "status": "ok",
            "tip_amount": float(trip.tip_amount),
            "stripe_status": "already_credited",
            "already": True,
        }
    if not _HAS_STRIPE:
        return {
            "status": "ok", "tip_amount": 0.0, "stripe_status": "stripe_unavailable",
            "message": "Tip was not charged; driver was not credited.",
        }

    try:
        if trip.stripe_tip_payment_intent_id:
            intent = await stripe_call(
                _stripe_mod.PaymentIntent.retrieve,
                trip.stripe_tip_payment_intent_id,
            )
        else:
            pm_r = await db.execute(
                select(RiderPaymentMethod).where(
                    RiderPaymentMethod.user_id == user.id,
                    RiderPaymentMethod.method_type.in_(("stripe_card", "apple_pay", "google_pay")),
                    RiderPaymentMethod.stripe_pm_id.isnot(None),
                ).order_by(
                    RiderPaymentMethod.is_default.desc(),
                    RiderPaymentMethod.created_at.asc(),
                )
            )
            pm = pm_r.scalars().first()
            if pm is None:
                return {
                    "status": "ok", "tip_amount": 0.0, "stripe_status": "no_payment_method",
                    "message": "Tip was not charged; driver was not credited.",
                }
            intent = await stripe_call(
                _stripe_mod.PaymentIntent.create,
                amount=tip_cents,
                currency="usd",
                payment_method=pm.stripe_pm_id,
                **({"customer": user.stripe_customer_id} if user.stripe_customer_id else {}),
                confirm=True,
                off_session=True,
                automatic_payment_methods={"enabled": True, "allow_redirects": "never"},
                metadata={
                    "trip_id": str(trip.id), "type": "tip", "kind": "tip",
                    "rider_id": str(user.id),
                },
                idempotency_key=f"trip-tip-{trip.id}",
            )
    except Exception as exc:
        logging.error("[Tip] Stripe charge failed for trip %s: %s", trip.id, exc)
        return {
            "status": "ok", "tip_amount": 0.0, "stripe_status": "failed",
            "message": "Tip charge did not go through; driver was not credited.",
        }

    stripe_status = stripe_value(intent, "status", "failed")
    intent_id = stripe_value(intent, "id", None)
    if intent_id and not trip.stripe_tip_payment_intent_id:
        trip.stripe_tip_payment_intent_id = intent_id
    if stripe_status != "succeeded":
        await db.commit()
        return {
            "status": "ok", "tip_amount": 0.0, "stripe_status": stripe_status,
            "message": "Tip charge did not go through; driver was not credited.",
        }

    credited, paid_cents = await credit_tip_payment(
        db, trip, intent, expected_cents=tip_cents,
    )
    await db.commit()
    return {
        "status": "ok",
        "tip_amount": round(paid_cents / 100.0, 2),
        "stripe_status": stripe_status,
        "credited": credited,
        "already": not credited,
    }


@router.post("/trips/{trip_id}/tip", dependencies=[Depends(_verify_api_key)])
async def add_tip(
    trip_id: int,
    body: TripTipIn,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    return await _charge_and_credit_tip(db, trip, user, body.tip_amount)


# ---====================================================
#  FARE SPLIT ENDPOINTS (Feature 15.1 Skeleton)
# ---====================================================

@router.post("/trips/{trip_id}/split", dependencies=[Depends(_verify_api_key)])
async def request_fare_split(
    trip_id: int,
    invitee_phone: str = Body(...),
    amount: float = Body(None),  # If None, split evenly
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """Request to split fare with another rider (skeleton -- invite only)."""
    # Get trip
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.rider_id != user.id:
        raise HTTPException(403, "Only the ride requester can split fare")
    if trip.status not in ("requested", "driver_en_route", "arrived", "in_trip", "completed"):
        raise HTTPException(400, "Cannot split fare for this trip status")
    
    # Calculate split amount
    split_amount = amount if amount else round((trip.fare or 0.0) / 2, 2)
    
    # Check if already invited this phone
    existing = await db.execute(
        select(FareSplit).where(
            FareSplit.trip_id == trip_id,
            FareSplit.invitee_phone == invitee_phone
        )
    )
    if existing.scalar_one_or_none():
        raise HTTPException(400, "Already invited this person")
    
    # Create fare split record
    fare_split = FareSplit(
        trip_id=trip_id,
        requester_id=user.id,
        invitee_phone=invitee_phone,
        amount=split_amount,
        status="pending"
    )
    db.add(fare_split)
    await db.commit()
    await db.refresh(fare_split)
    
    # Send SMS invite to invitee_phone using Twilio
    from services.email_sms_service import _send_sms
    trip_link = f"cruiseapp://trips/{trip_id}/split/{fare_split.id}"  # Deep link
    sms_message = f"Your friend is sharing a ride for ${split_amount:.2f}. Accept here: {trip_link}"
    _send_sms(invitee_phone, sms_message)  # Fire-and-forget SMS
    
    return {
        "id": fare_split.id,
        "status": "pending",
        "invitee_phone": invitee_phone,
        "amount": split_amount,
        "message": "Invite sent (SMS integration pending)"
    }


@router.post("/trips/{trip_id}/split/{split_id}/respond", dependencies=[Depends(_verify_api_key)])
async def respond_to_fare_split(
    trip_id: int,
    split_id: int,
    accept: bool = Body(...),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """Accept or decline a fare split request (skeleton)."""
    result = await db.execute(
        select(FareSplit).where(
            FareSplit.id == split_id,
            FareSplit.trip_id == trip_id
        )
    )
    fare_split = result.scalar_one_or_none()
    if not fare_split:
        raise HTTPException(404, "Fare split not found")
    if fare_split.status != "pending":
        raise HTTPException(400, f"Fare split already {fare_split.status}")
    
    fare_split.status = "accepted" if accept else "declined"
    fare_split.responded_at = datetime.now(timezone.utc)
    fare_split.invitee_id = user.id
    
    await db.commit()
    
    return {
        "id": fare_split.id,
        "status": fare_split.status,
        "amount": fare_split.amount if accept else 0
    }


@router.get("/trips/{trip_id}/splits", dependencies=[Depends(_verify_api_key)])
async def get_fare_splits(
    trip_id: int,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """Get all fare split requests for a trip."""
    result = await db.execute(
        select(FareSplit).where(FareSplit.trip_id == trip_id)
    )
    splits = result.scalars().all()
    
    return [
        {
            "id": s.id,
            "invitee_phone": s.invitee_phone,
            "amount": s.amount,
            "status": s.status,
            "created_at": s.created_at.isoformat() if s.created_at else None
        }
        for s in splits
    ]


# ---====================================================
#  MULTI-STOP WAYPOINTS ENDPOINTS (Feature 15.1 Skeleton)
# ---====================================================

@router.post("/trips/{trip_id}/waypoints", dependencies=[Depends(_verify_api_key)])
async def add_waypoint(
    trip_id: int,
    lat: float = Body(...),
    lng: float = Body(...),
    address: str = Body(...),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """Add a stop (waypoint) to an existing trip (skeleton)."""
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.rider_id != user.id:
        raise HTTPException(403, "Only the rider can modify waypoints")
    if trip.status not in ("requested", "driver_en_route", "arrived"):
        raise HTTPException(400, "Cannot add waypoints at this stage")
    
    # Parse existing waypoints or init empty list
    waypoints = json.loads(trip.waypoints) if trip.waypoints else []
    
    # Max 3 waypoints
    if len(waypoints) >= 3:
        raise HTTPException(400, "Maximum 3 stops allowed")
    
    waypoints.append({"lat": lat, "lng": lng, "address": address})
    trip.waypoints = json.dumps(waypoints)
    await db.commit()
    
    return {"waypoints": waypoints, "count": len(waypoints)}


@router.delete("/trips/{trip_id}/waypoints/{index}", dependencies=[Depends(_verify_api_key)])
async def remove_waypoint(
    trip_id: int,
    index: int,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """Remove a waypoint by index (skeleton)."""
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.rider_id != user.id:
        raise HTTPException(403, "Only the rider can modify waypoints")
    
    waypoints = json.loads(trip.waypoints) if trip.waypoints else []
    if index < 0 or index >= len(waypoints):
        raise HTTPException(400, "Invalid waypoint index")
    
    removed = waypoints.pop(index)
    trip.waypoints = json.dumps(waypoints) if waypoints else None
    await db.commit()
    
    return {"removed": removed, "waypoints": waypoints}


# ---====================================================
#  VEHICLE PREFERENCES (Feature 15.1 Skeleton)
# ---====================================================

@router.patch("/trips/{trip_id}/preferences", dependencies=[Depends(_verify_api_key)])
async def update_trip_preferences(
    trip_id: int,
    pet_friendly: bool = Body(None),
    ac_guaranteed: bool = Body(None),
    silent_ride: bool = Body(None),
    wheelchair_accessible: bool = Body(None),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """Update vehicle preferences for a trip (skeleton)."""
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.rider_id != user.id:
        raise HTTPException(403, "Only the rider can modify preferences")
    if trip.status not in ("requested", "scheduled"):
        raise HTTPException(400, "Cannot modify preferences after driver assigned")
    
    if pet_friendly is not None:
        trip.pet_friendly = pet_friendly
    if ac_guaranteed is not None:
        trip.ac_guaranteed = ac_guaranteed
    if silent_ride is not None:
        trip.silent_ride = silent_ride
    if wheelchair_accessible is not None:
        trip.wheelchair_accessible = wheelchair_accessible
    
    await db.commit()
    
    return {
        "pet_friendly": trip.pet_friendly,
        "ac_guaranteed": trip.ac_guaranteed,
        "silent_ride": trip.silent_ride,
        "wheelchair_accessible": trip.wheelchair_accessible,
    }




# ---====================================================
#  WAIT TIME
# ---====================================================

@router.post("/trips/{trip_id}/wait-time/start", dependencies=[Depends(_verify_api_key)])
async def start_wait_time(trip_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Driver starts wait time clock at pickup (arrived status required)."""
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip or trip.driver_id != user.id:
        raise HTTPException(403, "Not authorized")
    if trip.status != "arrived":
        raise HTTPException(400, "Can only start wait time when arrived at pickup")
    # A reservation's wait starts at its pickup time when the driver got
    # there early: the driver app drains its wait bar from this stamp, so it
    # stays full (and the no-show slider away) until then.
    wait_start = datetime.now(timezone.utc)
    sched = _aware(trip.scheduled_at)
    if sched is not None and sched > wait_start:
        wait_start = sched
    trip.notes = (trip.notes or "") + f"\nWait started: {wait_start.isoformat()}"
    await db.commit()
    return {"status": "wait_time_started"}

@router.post("/trips/{trip_id}/wait-time/end", dependencies=[Depends(_verify_api_key)])
async def end_wait_time(trip_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Report the wait so far (first 2 min free, then $0.50/min) — read-only.

    The wait fee is charged in ONE place: the status -> in_trip fold, from
    arrived_at to started_at. This legacy endpoint used to add its own fee
    to the fare on every call, with no status check: called at "arrived" it
    was charged twice (here and at the fold), called again it stacked, and a
    later reprice kept only the last one (review 2026-11-03). Current apps do
    not call it; an old build that still does gets the numbers and no charge.
    """
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip or trip.driver_id != user.id:
        raise HTTPException(403, "Not authorized")
    if not trip.notes or "Wait started:" not in trip.notes:
        return {"wait_time_minutes": 0, "wait_time_charge": 0.0, "new_total_fare": trip.fare}
    wait_start_str = trip.notes.split("Wait started: ")[1].split("\n")[0]
    wait_start = datetime.fromisoformat(wait_start_str)
    wait_minutes = int((datetime.now(timezone.utc) - wait_start).total_seconds() / 60)
    wait_charge = round(max(0, wait_minutes - 2) * 0.50, 2)
    return {"wait_time_minutes": wait_minutes, "wait_time_charge": wait_charge, "new_total_fare": trip.fare}

