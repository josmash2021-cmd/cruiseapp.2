import os, time, math, secrets, logging, json, re, base64, asyncio, collections, hashlib, hmac, calendar
from datetime import date, datetime, timedelta, timezone
from typing import Optional, List
from fastapi import APIRouter, Depends, HTTPException, Header, Request, Query, Body, UploadFile, File, Form
from fastapi.responses import JSONResponse, FileResponse, Response
from sqlalchemy import select, func, and_, or_, text, update
from sqlalchemy.ext.asyncio import AsyncSession
from pydantic import BaseModel, Field
from models.database import (
    get_db, SessionLocal, User, Trip, Vehicle, Document, DispatchOffer,
    Cashout, PayoutMethod, RiderPaymentMethod, Wallet, WalletTransaction,
    Rating, Referral, DriverIncentive, SurgeZone,
)
from models.schemas import (
    DriverLocationIn, DriverDestinationIn, CashoutIn, PayoutMethodIn,
    RiderPaymentMethodIn, WalletTopUpIn, WalletWithdrawIn,
    VehicleIn,
)
from utils.security import (
    _get_current_user, _verify_api_key, _security_audit_log,
    _require_dispatch_auth, _sanitize_string,
)
from utils.helpers import (
    utc_now, utc_today_start, utc_days_ago, utc_month_start, utc_year_start,
    _haversine, _user_dict, _vehicle_dict, _doc_dict, _trip_dict, _safe_create_task,
    _compute_user_rating, validate_driver_minimum_age, user_lang,
    ACTIVE_ACCOUNT_STATUSES, _active_destination, heal_stranded_account_status,
)
# Both of these were used below without ever being imported: every
# driver photo upload and every surge lookup raised NameError, which
# reads as a 500 with no clue in it.
from utils.image_validation import validate_image_bytes
from services.fcm_service import _send_fcm_push_async
from services.approach_notifications import maybe_notify_rider_approach
from services import vehicle_tiers
from services.platform_earnings import driver_fare_basis
from config import (
    PUBLIC_URL, STRIPE_SECRET, _HAS_STRIPE, _stripe_mod,
    CHECKR_API_KEY, CHECKR_BASE_URL,
    firestore_sync, _HAS_FIRESTORE,
    _nearby_cache, _NEARBY_CACHE_TTL,
)
from utils.ssn_encryption import decrypt_ssn
from utils.bounded_cache import TTLCache, BoundedDict
from services.event_bus import event_bus
from services.socketio_service import emit_driver_location
from services.redis_cache import _get_redis

logger = logging.getLogger(__name__)

router = APIRouter()

# This file used to carry its own copy of the commission table under a
# comment reading "must match trips.py". Two tables that must match are
# one table that eventually does not.
_COMMISSION_BY_TYPE = vehicle_tiers.COMMISSION
_DEFAULT_COMMISSION = vehicle_tiers.DEFAULT_COMMISSION

PLATFORM_COMMISSION_RATE = vehicle_tiers.PLATFORM_COMMISSION_RATE
DRIVER_SHARE_RATE = vehicle_tiers.DRIVER_SHARE_RATE


def _create_driver_connect_account(_stripe, email: str, **extra):
    """Create a driver's connected account as a Custom-style RECIPIENT.

    A driver never charges anyone. The platform charges the rider, transfers
    the driver's share, and the driver withdraws it to a bank (weekly) or to
    a debit card (instant). Both are external_accounts — money out. So
    `transfers` is the capability they need.

    Custom-style (accounts v2 `controller`), NOT Express — because the
    product collects the payout bank in our OWN form (typed routing +
    account numbers, like Uber), and Stripe only allows API attaches on
    accounts where the platform collects requirements
    (`requirement_collection: 'application'`). Proven against live mode on
    2026-08-07: Express/Stripe-hosted accounts reject every external-account
    write with oauth_not_supported; this configuration accepts them.

    What that choice buys and costs, stated plainly:
    - dashboard 'none': drivers have NO Stripe dashboard. Payout banks and
      payout history must be surfaced in our app (they are).
    - The platform collects KYC: name/DOB/address/SSN come from driver
      signup and are pushed with Account.modify; TOS acceptance is captured
      in the bank form (Stripe's Connected Account Agreement, with date +
      ip + user-agent, as Stripe requires).
    - 1099 handling for platform-controlled accounts is the platform's
      responsibility to configure (Stripe can file them, but it has to be
      set up for these accounts — with Express, Stripe handled it).

    `card_payments` stays only as the creation fallback: a platform not yet
    approved for transfers-only is refused outright. Asking for it makes
    Stripe underwrite the driver as a merchant, which is why the old
    accounts sat Restricted — ask for transfers alone whenever allowed.
    """
    # Pin the payout schedule instead of inheriting Stripe's default.
    #
    # The platform transfers on Monday; this decides when that balance leaves
    # the driver's Stripe account for their bank. `daily` means "as soon as
    # each amount clears", which on a US bank is about two business days —
    # Monday out, Wednesday in, which is the day they were promised.
    #
    # NOT `weekly`: a weekly schedule anchored to Monday can miss its own
    # cutoff for a transfer landing that same morning and hold the money a
    # further seven days. Daily has no cutoff to miss.
    _payout_settings = {
        "payouts": {"schedule": {"interval": "daily"}},
    }

    # A driver is a person, not a company. Without this Stripe does not know
    # that and asks for "Business details" — nonsense for someone who drives.
    # Callers that already pass it (the older onboarding route) win via the
    # setdefault, so nothing is overridden.
    extra.setdefault("business_type", "individual")
    # The only field Stripe listed in currently_due on a fresh account in
    # the live probe — set it at birth so transfers can activate as soon as
    # identity + bank land.
    extra.setdefault("business_profile", {
        "url": "https://cruiseinride.com",
        "mcc": "4121",  # taxicabs & limousines
    })

    def _mk(caps):
        # NOTE: `type` and `controller` are mutually exclusive in this API
        # version — v2 accounts are shaped entirely by the controller hash.
        return _stripe.Account.create(
            email=email or "",
            capabilities=caps,
            controller={
                "losses": {"payments": "application"},
                "fees": {"payer": "application"},
                "stripe_dashboard": {"type": "none"},
                "requirement_collection": "application",
            },
            settings=_payout_settings, **extra)

    try:
        # 2026-10-16: pedir instant_payouts SOLO cuando la plataforma ya está
        # aprobada (el gate cached lo sabe) — pedirla antes de la aprobación
        # hace que Stripe rechace la creación de la cuenta entera. Una cuenta
        # creada antes de la aprobación la gana en el attach de la tarjeta
        # (add_debit_card_payout la solicita por Account.modify).
        _caps = {"transfers": {"requested": True}}
        if _platform_instant_payouts_active():
            _caps["instant_payouts"] = {"requested": True}
        acct = _mk(_caps)
        logging.info("[Connect] account created transfers-only (recipient)")
        return acct
    except Exception as e:
        logging.warning(
            "[Connect] transfers-only refused (%s) — falling back to "
            "card_payments+transfers. Ask Stripe support to approve "
            "transfers-only to drop the merchant onboarding.", str(e)[:200])
        return _mk({"card_payments": {"requested": True}, "transfers": {"requested": True}})



async def _usable_connect_id(_stripe, user, db) -> str:
    """The driver's Connect id, guaranteed reachable AND manageable by THIS Stripe key.

    Two ways a stored id is dead weight:

    1. Unreachable — the test/live mix-up: an account minted with a test key
       does not exist in live mode at all, and the platform gets "The
       provided key 'sk_live_...' does not have access to account 'acct_...'".
    2. Unmanageable — a legacy Express/Stripe-hosted account
       (controller.requirement_collection == 'stripe'): it retrieves FINE and
       then rejects every external-account write with oauth_not_supported,
       so the native bank form can never work on it. Proven against live
       mode, 2026-08-07.

    The replacement policy keeps whatever still has real value:

    - requirement_collection == 'application' → our Custom-style accounts,
      fully API-manageable. Keep.
    - payouts_enabled → a legacy account that finished onboarding; the money
      flows and its bank lives on Stripe's side. Keep (bank changes go
      through Stripe's windows for these).
    - details_submitted → a legacy account mid/under review; replacing it
      would throw away a verification the driver already submitted. Keep.
    - anything else → nothing works on it and nothing is lost: replace with
      a fresh Custom-style account.
    """
    cid = user.stripe_connect_id
    if cid:
        try:
            existing = _stripe.Account.retrieve(cid)
            ctrl = existing.get("controller") or {}
            collection = (ctrl.get("requirement_collection") or "").lower()
            keep = (
                collection == "application"
                or bool(existing.get("payouts_enabled"))
                or bool(existing.get("details_submitted"))
            )
            if keep:
                return cid
            logging.warning(
                "[Connect] stored account %s is legacy Stripe-hosted with no "
                "submitted onboarding (collection=%r, payouts_enabled=%s) — "
                "API writes bounce on it (oauth_not_supported); creating a "
                "fresh Custom-style one for user %s",
                cid, collection or "?", existing.get("payouts_enabled"), user.id)
        except Exception as e:
            logging.warning(
                "[Connect] stored account %s is unreachable with this key (%s) "
                "— creating a fresh one for user %s", cid, str(e)[:160], user.id)
    acct = _create_driver_connect_account(_stripe, user.email)
    user.stripe_connect_id = acct["id"]
    await db.commit()
    logging.info("[Connect] user %s re-linked to %s", user.id, acct["id"])
    return acct["id"]


def _get_driver_rate(trip: Trip) -> float:
    return vehicle_tiers.driver_share_for_trip(trip)


def _driver_trip_amounts(trip: Trip) -> tuple[float, float]:
    """Return (base_earnings_without_tip, total_earnings_with_tip)."""
    tip = float(trip.tip_amount or 0.0)
    if trip.driver_earnings is not None:
        total = round(float(trip.driver_earnings), 2)
        base = round(max(total - tip, 0.0), 2)
        return base, total
    # Real-money rule (2026-08-17): for a TERMINAL trip (completed/cancelled)
    # an uncollected fare reads as $0 — recomputing the share from fare would
    # show the driver money that never arrived (test-mode rides, failed
    # charges). Trips still in flight keep the live estimate below.
    if trip.status in ("completed", "cancelled") and trip.payment_status != "paid":
        return 0.0, 0.0
    driver_rate = _get_driver_rate(trip)
    base = round(driver_fare_basis(trip) * driver_rate, 2)
    return base, round(base + tip, 2)


def _payable_trip_earnings(trips) -> float:
    return round(sum(
        _driver_trip_amounts(t)[1]
        for t in trips
        if not getattr(t, "payout_excluded", False)
    ), 2)


def _driver_visible_trip_dict(trip: Trip) -> dict:
    data = _trip_dict(trip)
    base, total = _driver_trip_amounts(trip)
    data["fare"] = total
    data["driver_earnings"] = total
    if trip.platform_fee is None and trip.fare is not None:
        platform_rate, _ = vehicle_tiers.commission_for_trip(trip)
        data["platform_fee"] = round(
            float(trip.fare or 0.0) * platform_rate, 2,
        )
    data["driver_base_earnings"] = base
    for key in (
        "pricing_quote_id", "promotion_redemption_id", "pricing_version",
        "original_fare_cents", "rider_promo_total_cents", "driver_fare_cents",
        "platform_credit_cents", "platform_credit_applied_cents",
        "cruise_cash_cents", "funding_source",
    ):
        data.pop(key, None)
    # The pickup code is the rider's to read out; the driver types it and
    # never reads it off his own trip list (2026-11-03 review).
    data.pop("pickup_pin", None)
    # Guest-booking override for driver-facing rider name/phone. Fires
    # whenever guest fields are set — not only when rider_id is NULL —
    # because web/Shopify bookings point rider_id at the shared
    # web@cruiseinride.com system user whose profile would otherwise leak.
    _gf = (getattr(trip, "guest_first_name", None) or "").strip()
    _gl = (getattr(trip, "guest_last_name", None) or "").strip()
    if _gf or _gl:
        data["rider_name"] = f"{_gf} {_gl}".strip() or "Guest Rider"
        data["rider_phone"] = (getattr(trip, "guest_phone", None) or "").strip()
    return data

# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  DRIVER  ENDPOINTS
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

# In-memory driver location store for ultra-fast reads (bypasses DB for location)
# Bounded: max 5,000 drivers, entries expire after 1 hour of inactivity
_driver_locations = TTLCache[int, dict](ttl_seconds=3600, max_size=5000, name="driver_locations")

# Cache of active trip per driver - avoids DB query on every location update (~800ms interval)
# Bounded: max 5,000 drivers, entries expire after 30 seconds
_driver_active_trip = TTLCache[int, tuple](ttl_seconds=30, max_size=5000, name="driver_active_trip")

# Throttle DB writes: only persist location to DB every N seconds per driver
# In-memory location is ALWAYS updated instantly (real-time for SSE/nearby)
# Bounded: max 5,000 drivers
_driver_last_db_write = BoundedDict[int, float](max_size=5000, name="driver_last_db_write")
_DB_WRITE_THROTTLE = 3.0  # seconds — DB write at most every 3s per driver

_stale_fix_logged: dict[int, float] = {}


@router.patch("/drivers/{driver_id}/location", dependencies=[Depends(_verify_api_key)])
async def update_driver_location(driver_id: int, body: DriverLocationIn, request: Request, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    _lt = _LocTimer(request)
    # Ownership check: only the driver themselves can update their location
    if user.id != driver_id:
        raise HTTPException(403, "Not authorized to update this driver's location")

    # Suspended/deactivated drivers (zero-tolerance, doc expiry, re-check, etc.)
    # must not be able to flip themselves back online — otherwise they would
    # re-enter dispatch eligibility. Offline heartbeats are still accepted.
    #
    # The check reads ACTIVE_ACCOUNT_STATUSES rather than "active" alone
    # because an approved driver carries status "approved", and comparing
    # against one spelling turned approval into a permanent 403 on every
    # heartbeat — which is what stopped trips reaching them at all.
    if body.is_online and heal_stranded_account_status(user):
        await db.commit()
    if body.is_online and (user.status or "active") not in ACTIVE_ACCOUNT_STATUSES:
        _driver_locations.pop(driver_id, None)
        raise HTTPException(403, f"Account {user.status} — cannot go online")

    # Approval gate (2026-10-06, user report: an UNAPPROVED driver got the
    # full UI): account liveness alone must never put a driver online —
    # only a reviewed account (same test can_go_online uses). Without this,
    # an app-side routing slip was enough for a pending driver to enter
    # dispatch eligibility and work.
    if body.is_online and (user.verification_status or "").lower() != "approved":
        _driver_locations.pop(driver_id, None)
        raise HTTPException(403, "account_not_approved")

    # Dispatch GO switch (2026-10-23, owner spec — instant): a driver paused
    # from the panel can never flip online. Terminal for the app (it joins
    # the zone_disabled/account_not_approved no-retry set).
    if body.is_online and user.go_online_disabled:
        _driver_locations.pop(driver_id, None)
        raise HTTPException(403, "go_online_disabled")

    # Maintenance mode (owner spec 2026-10-29): nobody flips online while the
    # kill page is up, and a stale heartbeat still claiming is_online cannot
    # undo the forced offline. Same terminal class for the app as the switch.
    if body.is_online:
        from routers.system import maintenance_is_on  # lazy: import cycle
        if await maintenance_is_on(db):
            _driver_locations.pop(driver_id, None)
            raise HTTPException(403, "maintenance")

    # Dispatch-forced offline (owner spec 2026-10-29): a stale heartbeat
    # saying is_online=true must not revive a driver Dispatch (or the
    # maintenance switch) took offline. Only an explicit GO lifts it.
    if body.is_online and not user.is_online:
        from services import presence_latch
        if await presence_latch.is_latched(db, driver_id):
            if body.explicit or presence_latch.explicit_window_open(driver_id):
                await presence_latch.clear(db, driver_id)
            else:
                _driver_locations.pop(driver_id, None)
                raise HTTPException(403, "dispatch_offline")

    # Face-check rejection (2026-10-23, owner report: "le doy rechazar y no
    # desconecta al driver si esta conectado"): the dispatch reject writes
    # is_online=False — but the live app never learned and its next location
    # PATCH (every 5 s online) re-flipped the driver online within seconds.
    # The kick only sticks if re-online is REFUSED here. Terminal for the app
    # (same no-retry set as go_online_disabled). The DEFERRED kick (rider
    # aboard → face_kick_pending) keeps heartbeating until trips.py lands
    # the cut at trip close — after that this gate applies.
    if (body.is_online and user.face_review_required
            and not user.face_kick_pending):
        _driver_locations.pop(driver_id, None)
        raise HTTPException(403, "face_review_required")

    # The post-cap rest is server-side: a reinstall, another device or an old
    # app must not be able to flip online before the six hours have elapsed.
    if body.is_online:
        rest_until = user.rest_until
        if rest_until is not None and rest_until.tzinfo is None:
            rest_until = rest_until.replace(tzinfo=timezone.utc)
        if rest_until is not None and rest_until > utc_now():
            _driver_locations.pop(driver_id, None)
            raise HTTPException(403, "shift_rest_required")

    # Sector connect gate (2026-10-14, user spec: "dentro del cuadro podrá
    # conectarse" — Florida AND Alabama sectors, one dataset, the one the
    # panel edits): connecting is refused inside the sector coverage region
    # when no sector polygon contains the driver. FAIL-OPEN by design: no
    # sector data = no gate. Connect-time only: an online driver crossing a
    # boundary keeps working.
    if body.is_online:
        from services.zone_polygons import sector_gate_blocks
        # Connect-time only, as the rule above says (2026-10-29): this ran on
        # EVERY heartbeat, so a driver who connected inside coverage and then
        # drove out had every location write refused — still "online" with a
        # frozen position that dispatch kept offering trips to.
        if not user.is_online and await sector_gate_blocks(db, body.lat, body.lng):
            _driver_locations.pop(driver_id, None)
            raise HTTPException(403, "outside_service_area")
        # 2026-10-17 (owner spec, "todo se controla desde dispatch"): a zone
        # switched OFF in the panel blocks its drivers from connecting.
        from routers.system import sector_is_off
        if await sector_is_off(db, body.lat, body.lng):
            _driver_locations.pop(driver_id, None)
            raise HTTPException(403, "zone_disabled")

    _lt.mark("gates")
    # A phone that keeps sending the SAME old reading (GPS paused in the
    # background, Google Maps in front...) looks "fresh" to every map because
    # the heartbeat itself is fresh (owner 2026-11-17: "Yohender me sigue
    # apareciendo en el mismo lugar y realmente no está ahí"). Say so in the
    # log, at most once a minute per driver.
    _fix_age = None
    if body.is_online and body.captured_at is not None:
        _cap = body.captured_at if body.captured_at.tzinfo else body.captured_at.replace(tzinfo=timezone.utc)
        _fix_age = (utc_now() - _cap).total_seconds()
        if _fix_age > 120 and time.monotonic() - _stale_fix_logged.get(driver_id, 0.0) > 60:
            _stale_fix_logged[driver_id] = time.monotonic()
            logging.warning("[GpsStale] driver %d sends a reading %.0f s old (%.4f, %.4f)",
                            driver_id, _fix_age, body.lat, body.lng)

    # While he navigates, the Socket.IO relay carries his live fix
    # (services/driver_live_fix.py): a heartbeat with an OLDER reading keeps
    # him online but leaves his position alone — no overwrite, and no push
    # that would pull the panel's arrow or the rider's car back.
    _skip_pos = False
    if _fix_age is not None and _fix_age > 30:
        from services.driver_live_fix import fresher_live_fix
        _skip_pos = await fresher_live_fix(driver_id, body.captured_at)

    _lt.mark("livefix")
    # Update in-memory location cache FIRST (instant for nearby reads)
    _now = time.monotonic()
    _driver_locations[driver_id] = {
        "lat": body.lat, "lng": body.lng,
        "is_online": body.is_online, "ts": _now,
    }

    # Active trip, for the rider-facing pushes further down.
    #
    # Looked up HERE, before the location write commits (2026-12-14, hot-path
    # review: 126 of 650 heartbeats were [SLOW], 0.9-2.1 s). After a commit
    # the session hands its connection back, so the old spot (after the
    # commit) checked out a SECOND connection for this one SELECT — on the
    # Supabase engine (NullPool) a brand-new TLS connection plus BEGIN and the
    # ROLLBACK at session close. Here it rides the connection auth already
    # opened. Same query, same answer: nothing this request writes touches
    # trips, and with autoflush off the pending users UPDATE is not sent yet.
    #
    # Only when its answer is used: the pushes below need an online
    # heartbeat whose position is not superseded by the live relay
    # (_skip_pos). An offline heartbeat or a stale reading used to run the
    # query (and fill the cache) for nothing.
    #
    # No manual TTL check: _driver_active_trip is a TTLCache whose get()
    # evicts anything past its 30s life before answering. The comparison
    # that used to be here referenced _ACTIVE_TRIP_CACHE_TTL, which the
    # move to bounded caches deleted — so every GPS heartbeat raised
    # NameError and returned 500, and this endpoint fires every few
    # seconds for every driver on shift.
    trip_row = None
    if body.is_online and not _skip_pos:
        _cached_trip = _driver_active_trip.get(driver_id)
        if _cached_trip:
            trip_row = _cached_trip[1]
        else:
            active_trip = await db.execute(
                select(Trip.id).where(
                    and_(Trip.driver_id == driver_id, Trip.status.in_(["driver_en_route", "arrived", "in_trip"]))
                ).limit(1)
            )
            trip_row = active_trip.scalar_one_or_none()
            _driver_active_trip[driver_id] = (_now, trip_row)

    _lt.mark("trip")
    # Update DB (lightweight - no SELECT needed, use the authenticated user object)
    # Throttle DB writes: persist at most every 3s per driver (in-memory is always fresh)
    #
    # The throttle covers lat/lng ONLY. An is_online flip bypasses it and
    # writes immediately: going offline through this endpoint while a
    # heartbeat had written <3s earlier used to skip the whole block, so the
    # DB kept the driver online and dispatch — which re-verifies the flag in
    # the DB before every push — kept sending offers to a driver who had
    # just gone offline. last_active_at goes with the flip: a driver who is
    # offline must not look "active" to the last_active_at filters either.
    _last_write = _driver_last_db_write.get(driver_id, 0.0)
    _online_flipped = bool(body.is_online) != bool(user.is_online)
    _repair_shift_clock = body.is_online and user.online_since is None
    if _repair_shift_clock:
        user.online_since = utc_now()
    if (_online_flipped or _repair_shift_clock
            or (_now - _last_write) >= _DB_WRITE_THROTTLE):
        if not _skip_pos:
            user.lat = body.lat
            user.lng = body.lng
        user.is_online = body.is_online
        if body.is_online:
            user.last_active_at = utc_now()
        # Shift clock (user spec 2026-09-27): the 12 h cap counts from the
        # offline→online flip; going offline clears it. Stamped on the flip
        # only — heartbeats must not restart it.
        if _online_flipped:
            user.online_since = utc_now() if body.is_online else None
            if body.is_online:
                user.last_foreground_at = utc_now()  # his own GO
        await db.commit()
        _driver_last_db_write[driver_id] = _now
        # Demand waitlist (2026-10-17, owner spec): a rider whose request
        # died with no drivers gets ONE push the moment a driver flips
        # online in their state. Background — the heartbeat never waits on
        # the fan-out (geocoder + pushes).
        if _online_flipped and body.is_online:
            from services.demand_waitlist import notify_waiting_riders
            _safe_create_task(notify_waiting_riders(body.lat, body.lng),
                              name=f"demand_notify_{driver_id}")

    _lt.mark("write")
    # Going offline retires every pending offer immediately — an offline
    # driver cannot accept, and leaving them "pending" lets a late-tapped
    # push raise a dead offer card (see expire_pending_offers_for_driver).
    if _online_flipped and not body.is_online:
        from routers.dispatch import expire_pending_offers_for_driver  # lazy: import cycle
        _retired = await expire_pending_offers_for_driver(db, driver_id, "driver went offline")
        if _retired:
            await db.commit()

    _lt.mark("offers")
    # Invalidate nearby cache cells near this driver's new position
    _stale = [k for k in _nearby_cache if abs(k[0] - round(body.lat, 3)) < 0.01 and abs(k[1] - round(body.lng, 3)) < 0.01]
    for k in _stale:
        _nearby_cache.pop(k, None)

    # Push driver location to riders watching active trips via SSE (sub-second)
    # (trip_row was looked up above, on the request's first connection).
    # Only push real location to trip watchers when driver is online.
    # Skipping when is_online=False prevents corrupting the rider's map with (0,0).
    if trip_row and body.is_online and not _skip_pos:
        _safe_create_task(maybe_notify_rider_approach(driver_id, body.eta_seconds, trip_row),
                          name=f"rider_approach_{driver_id}")
        _safe_create_task(event_bus.push_driver_location(trip_row, driver_id, body.lat, body.lng))
        # Socket.io primary channel (sub-200ms latency)
        _safe_create_task(emit_driver_location(
            trip_id=trip_row,
            lat=body.lat,
            lng=body.lng,
            heading=getattr(body, 'heading', 0.0),
            speed=getattr(body, 'speed', 0.0),
        ))
        # RTDB `driver_locations/{driver_id}` is owned by the DRIVER APP, not by
        # this endpoint. lib/services/gps_service.dart writes that node directly
        # (~800ms) and the rider reads it in rider_tracking_controller.dart /
        # home_screen_controller.dart, so the channel already works end to end.
        #
        # A backend copy of that write used to live here and had never once run:
        # firebase_admin's db.reference() needs the `databaseURL` app option,
        # which neither init sets, so every call raised
        # ValueError('Invalid database URL: "None"') and was swallowed at DEBUG,
        # below the deployed log level. Rather than switch it on — it would add a
        # synchronous RTDB round-trip to the hottest endpoint in the system, on
        # the event loop, duplicating a write the client already makes at a
        # higher rate — the dead block is gone. Nothing server-side reads this
        # node. If a server-written copy is ever genuinely needed, add
        # `databaseURL` (https://cruise-af9f1-default-rtdb.firebaseio.com, see
        # lib/firebase_options.dart) to the init in firestore_sync and do the
        # write off-thread via run_in_executor.
        #
        # Bonus hazard removed: `from firebase_admin import db` rebound the
        # `db: AsyncSession` parameter for the rest of this function.

    if not _skip_pos:
        _safe_create_task(
            event_bus.push_dispatch_driver_location(
                driver_id, body.lat, body.lng, body.is_online,
                heading=body.heading,
                speed=body.speed,
                captured_at=body.captured_at.isoformat() if body.captured_at else None,
            ),
            name=f"dispatch_loc_{driver_id}",
        )

    # Update Redis Geo for fast nearby queries.
    #
    # One pipelined round trip instead of three sequential ones (two when
    # going offline), 2026-12-14: the same commands in the same order, no
    # MULTI/EXEC (transaction=False — they never ran atomically before
    # either). Kept inside the request rather than moved to a background
    # task on purpose: "drivers:online" has no TTL, and a background zrem
    # overtaken by an older heartbeat's geoadd still in flight would leave an
    # offline driver "nearby" until his next offline write.
    try:
        redis = await _get_redis()
        if redis is not None:
            async with redis.pipeline(transaction=False) as pipe:
                if body.is_online:
                    pipe.geoadd("drivers:online", (body.lng, body.lat, str(driver_id)))
                    pipe.sadd("drivers:online:set", str(driver_id))
                    pipe.expire("drivers:online:set", 300)
                else:
                    pipe.zrem("drivers:online", str(driver_id))
                    pipe.srem("drivers:online:set", str(driver_id))
                await pipe.execute()
    except Exception as _redis_err:
        logger.warning("Redis geo update failed for driver %s: %s", driver_id, _redis_err)

    _lt.mark("redis")
    # Sync driver location to Firestore (non-blocking).
    # Always sync, even when going offline, so Dispatch shows the real state.
    # sync_driver_location keeps lat/lng untouched on offline updates to avoid
    # poisoning the rider map with (0,0) when GPS is unavailable.
    if _HAS_FIRESTORE:
        def _sync_fs():
            try:
                firestore_sync.sync_driver_location(driver_id, body.lat, body.lng, body.is_online)
            except Exception as e:
                logging.error("Firestore sync on driver location failed: %s", e)
        asyncio.get_event_loop().run_in_executor(None, _sync_fs)

    _lt.done(driver_id)
    return {"status": "ok", "lat": body.lat, "lng": body.lng, "is_online": body.is_online}


# ── Destination filter ("heading to", Lyft-style, 2026-08-24) ──────────
# While a destination is set and unexpired, dispatch only offers this
# driver trips whose dropoff lies on the way there (see
# routers/dispatch.py _filter_by_destination). It FILTERS this driver's
# offers — it never blocks or re-routes anyone else's. The filter clears
# itself when the TTL lapses or the driver arrives (utils/helpers.py
# _active_destination), so nothing here has to run on a timer.

class _LocTimer:
    """Where a slow location heartbeat spends its time (2026-12-15: 1.2-1.5 s
    [SLOW] heartbeats on a local, pooled database). `pre` = from the request
    reaching the app to the handler starting (auth, body, dependencies);
    each mark = time since the previous one. Logs one line, only when the
    whole request took >= _LOC_SLOW_MS. Never raises."""

    __slots__ = ("_t0", "_last", "_parts")

    def __init__(self, request: Request):
        now = time.perf_counter()
        try:
            t0 = float(request.scope.get("state", {}).get("req_t0") or now)
        except Exception:
            t0 = now
        self._t0 = t0
        self._last = now
        self._parts = [("pre", now - t0)]

    def mark(self, name: str) -> None:
        now = time.perf_counter()
        self._parts.append((name, now - self._last))
        self._last = now

    def done(self, driver_id: int) -> None:
        try:
            now = time.perf_counter()
            self._parts.append(("rest", now - self._last))
            total_ms = (now - self._t0) * 1000
            if total_ms >= _LOC_SLOW_MS:
                logger.warning("[LocTime] driver %s total=%.0f %s", driver_id, total_ms,
                               " ".join(f"{n}={v * 1000:.0f}" for n, v in self._parts))
        except Exception:
            pass


_LOC_SLOW_MS = 800.0


@router.post("/drivers/destination", dependencies=[Depends(_verify_api_key)])
async def set_driver_destination(body: DriverDestinationIn, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    if user.role != "driver":
        raise HTTPException(403, "Only drivers can set a destination filter")
    if not (-90.0 <= body.lat <= 90.0 and -180.0 <= body.lng <= 180.0):
        raise HTTPException(422, "Invalid coordinates")
    user.dest_lat = body.lat
    user.dest_lng = body.lng
    user.dest_address = (body.address or "")[:255] or None
    user.dest_set_at = utc_now()
    await db.commit()
    dest = _active_destination(user)
    return {"status": "ok", "destination": dest}


@router.delete("/drivers/destination", dependencies=[Depends(_verify_api_key)])
async def clear_driver_destination(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    if user.role != "driver":
        raise HTTPException(403, "Only drivers can clear a destination filter")
    user.dest_lat = None
    user.dest_lng = None
    user.dest_address = None
    user.dest_set_at = None
    await db.commit()
    return {"status": "ok", "destination": None}

@router.get("/drivers/nearby", dependencies=[Depends(_verify_api_key)])
async def get_nearby_drivers(
    lat: float = Query(...), lng: float = Query(...), radius_km: float = Query(15.0),
    tier: str = Query(""),
    user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db),
):
    """Online drivers near a point, optionally limited to one vehicle tier.

    The tier filter answers "who could actually take this request" —
    per-tier ETAs mean nothing if they count cars that would never see
    the offer. Eligibility (VIP also serves Premium) is the dispatch
    rule in vehicle_tiers.eligible_tiers, so the count matches the offer.
    """
    # Reservations only (2026-12-04): a rider is told nobody is near, so the
    # installed apps send "Seleccionar" to the reservation page (rule #60).
    if (user.role or "") == "rider":
        from services.instant_rides import instant_rides_paused, is_exempt
        if not is_exempt(user) and await instant_rides_paused(db):
            return {"count": 0, "drivers": []}

    # Cache key: round coordinates to ~100m grid for cache hits from same area
    _cache_key = (round(lat, 3), round(lng, 3), radius_km, tier)
    _now = time.monotonic()
    _cached = _nearby_cache.get(_cache_key)
    if _cached and (_now - _cached[0]) < _NEARBY_CACHE_TTL:
        return _cached[1]

    from services.vehicle_tiers import eligible_tiers, normalize_tier
    tier_keys = set(eligible_tiers(tier)) if tier else set()

    async def _tiers_for(driver_ids: list[int]) -> dict[int, str]:
        if not driver_ids:
            return {}
        rows = (await db.execute(
            select(Vehicle.user_id, Vehicle.vehicle_type).where(
                Vehicle.user_id.in_(driver_ids),
                Vehicle.is_active == True,
            )
        )).all()
        return {uid: (vt or "") for uid, vt in rows}

    # Try Redis Geo first for ultra-fast nearby queries
    nearby = []
    try:
        redis = await _get_redis()
        if redis is not None:
            geo_results = await redis.georadius(
                "drivers:online", lng, lat, radius_km, unit="km", withdist=True
            )
            if geo_results:
                candidate_ids = []
                parsed = []
                for item in geo_results:
                    # aioredis returns tuples or lists depending on version
                    if isinstance(item, (list, tuple)) and len(item) >= 2:
                        driver_id_str = item[0]
                        dist = float(item[1])
                    else:
                        driver_id_str = item
                        dist = 0.0
                    candidate_ids.append(int(driver_id_str))
                    parsed.append((int(driver_id_str), dist))
                tier_map = await _tiers_for(candidate_ids) if tier_keys else {}
                for driver_id, dist in parsed:
                    if tier_keys and tier_map.get(driver_id, "").lower() not in tier_keys:
                        continue
                    # Fetch driver name from DB (or cache)
                    d_res = await db.execute(
                        select(User.id, User.first_name, User.last_name, User.lat, User.lng)
                        .where(User.id == driver_id)
                    )
                    d_row = d_res.first()
                    if d_row:
                        nearby.append({
                            "id": d_row.id,
                            "lat": d_row.lat or lat,
                            "lng": d_row.lng or lng,
                            "name": f"{d_row.first_name or ''} {d_row.last_name or ''}".strip(),
                            "distance_km": round(dist, 2),
                            "tier": normalize_tier(tier_map.get(driver_id)) if tier_keys else None,
                        })
    except Exception as _redis_err:
        logger.warning("Redis georadius failed, falling back to SQL: %s", _redis_err)

    # Fallback to PostgreSQL if Redis Geo is empty or failed
    if not nearby:
        _lat_delta = radius_km / 111.0
        _lng_delta = radius_km / (111.0 * max(math.cos(math.radians(lat)), 0.01))

        result = await db.execute(
            select(User.id, User.lat, User.lng, User.first_name, User.last_name)
            .where(and_(
                User.role == "driver", User.is_online == True,
                User.lat.isnot(None), User.lng.isnot(None),
                User.lat >= lat - _lat_delta, User.lat <= lat + _lat_delta,
                User.lng >= lng - _lng_delta, User.lng <= lng + _lng_delta,
            ))
        )
        # Materialise once: a second result.all() on an async Result returns
        # [], which left this fallback permanently empty — every rider was
        # told "no drivers" whenever Redis geo had nothing to say.
        rows = result.all()
        fallback_ids = [r[0] for r in rows]
        tier_map = await _tiers_for(fallback_ids) if tier_keys else {}
        for d_id, d_lat, d_lng, d_first, d_last in rows:
            if tier_keys and tier_map.get(d_id, "").lower() not in tier_keys:
                continue
            # Use in-memory location if fresher than DB
            mem = _driver_locations.get(d_id)
            if mem and mem["is_online"]:
                d_lat, d_lng = mem["lat"], mem["lng"]
            if _haversine(lat, lng, d_lat or 0, d_lng or 0) <= radius_km:
                nearby.append({
                    "id": d_id, "lat": d_lat, "lng": d_lng,
                    "name": f"{d_first} {d_last}",
                    "tier": normalize_tier(tier_map.get(d_id)) if tier_keys else None,
                })

    # Exclude drivers mid-trip: the rider-facing wait estimate reads this
    # endpoint, and "2-4 min away" computed from a car that is currently
    # driving someone else is a promise nobody can keep. Product rule
    # (2026-08-04): the estimate is the nearest driver WITHOUT a trip in
    # progress. One IN query over the candidates, both Redis and SQL paths.
    #
    # Currently-busy only — NOT trips.py's _ACTIVE_TRIP_STATUSES: that
    # list includes requested (no driver assigned yet) and
    # scheduled_accepted/scheduled_active, so a driver who claimed
    # tomorrow's scheduled ride would vanish from every wait estimate
    # today. Same tightening dispatch.py applies for its own busy check.
    # The 6h recency bound keeps a stuck row (the /audit-trips failure
    # mode) from blacklisting its driver forever.
    if nearby:
        _BUSY_STATUSES = [
            "accepted", "driver_en_route", "driver_arriving", "arrived",
            "driver_arrived", "in_trip", "in_progress", "rider_onboard",
            "on_trip", "en_route_to_pickup",
        ]
        busy_res = await db.execute(
            select(Trip.driver_id).where(and_(
                Trip.driver_id.in_([d["id"] for d in nearby]),
                Trip.status.in_(_BUSY_STATUSES),
                Trip.created_at >= utc_now() - timedelta(hours=6),
            ))
        )
        busy = {row[0] for row in busy_res.all()}
        if busy:
            nearby = [d for d in nearby if d["id"] not in busy]

    response = {"count": len(nearby), "drivers": nearby}
    _nearby_cache[_cache_key] = (_now, response)
    return response


@router.get("/trips/{trip_id}/driver-location", dependencies=[Depends(_verify_api_key)])
async def get_trip_driver_location(
    trip_id: int,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Return the driver's last known location for a trip.
    
    Used by the rider tracking screen to show the car immediately
    on open, without waiting for the first real-time GPS push.
    """
    # Get trip to verify rider owns it
    trip = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip_row = trip.scalar_one_or_none()
    if not trip_row:
        raise HTTPException(404, "Trip not found")
    if user.id != trip_row.rider_id and user.role != "admin":
        raise HTTPException(403, "Not authorized to view this trip")
    if not trip_row.driver_id:
        raise HTTPException(404, "No driver assigned to this trip")
    
    driver_id = trip_row.driver_id
    
    # 1. Try in-memory location (freshest, updated every ~800ms)
    mem = _driver_locations.get(driver_id)
    if mem and mem.get("is_online"):
        return {
            "lat": mem["lat"],
            "lng": mem["lng"],
            "heading": 0.0,
            "speed": 0.0,
            "source": "realtime",
            "timestamp": mem["ts"],
        }
    
    # 2. Fallback: DB location
    driver = await db.execute(select(User).where(User.id == driver_id))
    d = driver.scalar_one_or_none()
    if d and d.lat is not None and d.lng is not None:
        return {
            "lat": d.lat,
            "lng": d.lng,
            "heading": 0.0,
            "speed": 0.0,
            "source": "db",
            "timestamp": d.last_active_at.isoformat() if d.last_active_at else None,
        }
    
    raise HTTPException(404, "Driver location not available")


@router.get("/riders/{rider_id}/trips", dependencies=[Depends(_verify_api_key)])
async def get_rider_trips(rider_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    # Ownership check: riders can only see their own trips
    if user.id != rider_id and user.role != "admin":
        raise HTTPException(403, "Not authorized to view these trips")
    result = await db.execute(select(Trip).where(Trip.rider_id == rider_id).order_by(Trip.created_at.desc()).limit(100))
    trips = result.scalars().all()

    driver_ids = {t.driver_id for t in trips if t.driver_id}
    driver_map: dict[int, str] = {}
    if driver_ids:
        d_res = await db.execute(
            select(User.id, User.first_name, User.last_name).where(User.id.in_(driver_ids))
        )
        for d_id, d_first, d_last in d_res.all():
            driver_map[d_id] = f"{d_first or ''} {d_last or ''}".strip()

    out = []
    for t in trips:
        trip_dict = _trip_dict(t)
        trip_dict["driver_name"] = driver_map.get(t.driver_id, "")
        out.append(trip_dict)
    return out

@router.get("/drivers/{driver_id}/trips", dependencies=[Depends(_verify_api_key)])
async def get_driver_trips(driver_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    # Ownership check: drivers can only see their own trips
    if user.id != driver_id and user.role != "admin":
        raise HTTPException(403, "Not authorized to view these trips")
    result = await db.execute(select(Trip).where(Trip.driver_id == driver_id).order_by(Trip.created_at.desc()).limit(100))
    trips = result.scalars().all()
    rider_ids = {t.rider_id for t in trips if t.rider_id}
    rider_map: dict[int, str] = {}
    if rider_ids:
        r_res = await db.execute(
            select(User.id, User.first_name, User.last_name).where(User.id.in_(rider_ids))
        )
        for r_id, r_first, r_last in r_res.all():
            rider_map[r_id] = f"{r_first or ''} {r_last or ''}".strip()

    out = []
    for t in trips:
        trip_dict = _driver_visible_trip_dict(t)
        has_guest = (t.guest_first_name or "").strip() or (t.guest_last_name or "").strip()
        if t.rider_id and not has_guest:
            trip_dict["rider_name"] = rider_map.get(t.rider_id, "")
        out.append(trip_dict)
    return out


@router.get("/drivers/{driver_id}/locations", dependencies=[Depends(_require_dispatch_auth)])
async def get_driver_location_history(
    driver_id: int, hours: int = Query(24, ge=1, le=168),
    db: AsyncSession = Depends(get_db),
):
    """Return driver location history for the dispatch admin app.
    No dedicated location-history table exists yet, so return the driver's
    current lat/lng from the in-memory cache (freshest) or the DB as a
    single-entry list.
    """
    result = await db.execute(select(User).where(User.id == driver_id, User.role == "driver"))
    driver = result.scalar_one_or_none()
    if not driver:
        raise HTTPException(404, "Driver not found")

    locations: list[dict] = []

    # Prefer in-memory location cache (updated every ~800ms while driver is online)
    mem = _driver_locations.get(driver_id)
    if mem and mem.get("lat") is not None and mem.get("lng") is not None:
        locations.append({
            "lat": mem["lat"],
            "lng": mem["lng"],
            "timestamp": utc_now().isoformat(),
        })
    elif driver.lat is not None and driver.lng is not None:
        ts = driver.last_active_at or driver.created_at or utc_now()
        locations.append({
            "lat": driver.lat,
            "lng": driver.lng,
            "timestamp": ts.isoformat() if hasattr(ts, "isoformat") else str(ts),
        })

    return {"driver_id": driver_id, "locations": locations}

# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  EARNINGS  ENDPOINTS
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

@router.get("/drivers/earnings", dependencies=[Depends(_verify_api_key)])
async def get_driver_earnings(
    period: str = Query("week"),
    tz_offset: int = Query(
        0,
        ge=-840,
        le=840,
        description="Minutes to add to UTC to get the caller's local time. "
                    "Defaults to 0 (UTC) so existing callers are unaffected.",
    ),
    month: Optional[str] = Query(
        None,
        description="ISO year-month (YYYY-MM) for a full-month breakdown. "
                    "Only used when period=month. Defaults to the current month.",
    ),
    driver_id: Optional[int] = Query(
        None,
        description="Admin/dispatch only: view another driver's earnings.",
    ),
    days: Optional[int] = Query(
        None,
        ge=1,
        le=365,
        description="Number of days to look back. When provided, daily buckets are generated for exactly this range.",
    ),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Get driver earnings — optimized using cached totals + lightweight recent query."""
    # Dispatch/admin may request earnings for a specific driver.
    target_user_id = user.id
    if driver_id is not None:
        if user.role not in ("admin", "dispatch"):
            raise HTTPException(403, "Not authorized to view this driver's earnings")
        target_user_id = driver_id

    now = utc_now()
    until = now  # most periods end at the current instant
    selected_month = None  # set when period == "month" with a full-month view
    if period == "today":
        # "Today" has to mean the driver's today. With tz_offset unset this is
        # the UTC day, which for a driver in Alabama starts at 6pm the evening
        # before — so their first hours of the morning land in yesterday.
        local_now = now + timedelta(minutes=tz_offset)
        since = (
            local_now.replace(hour=0, minute=0, second=0, microsecond=0)
            - timedelta(minutes=tz_offset)
        ) if tz_offset else utc_today_start()
    elif period == "month":
        # Full-month view when a month is requested; otherwise keep the legacy
        # rolling seven-day response so older callers are not broken.
        if month:
            local_now = now + timedelta(minutes=tz_offset)
            month_year = local_now.year
            month_month = local_now.month
            try:
                y, m = month.split("-")
                parsed_year, parsed_month = int(y), int(m)
                if 1 <= parsed_month <= 12:
                    month_year, month_month = parsed_year, parsed_month
            except Exception:
                pass
            local_month_start = datetime(month_year, month_month, 1, 0, 0, 0)
            next_month_year = month_year + 1 if month_month == 12 else month_year
            next_month_month = 1 if month_month == 12 else month_month + 1
            local_month_end = datetime(next_month_year, next_month_month, 1, 0, 0, 0)
            since = local_month_start - timedelta(minutes=tz_offset)
            until = local_month_end - timedelta(minutes=tz_offset)
            selected_month = (month_year, month_month)
        else:
            since = utc_days_ago(30)
    elif period == "year":
        # The driver's own year, for the same reason "today" is their own
        # day: 1 January arrives five hours earlier in Alabama than it does
        # in UTC, and a driver checking their annual total on New Year's Eve
        # should not already be looking at next year.
        local_now = now + timedelta(minutes=tz_offset)
        since = (
            local_now.replace(
                month=1, day=1, hour=0, minute=0, second=0, microsecond=0
            )
            - timedelta(minutes=tz_offset)
        )
    else:
        since = utc_days_ago(7)

    # Admin/dispatch callers may ask for an exact N-day window.
    if days is not None:
        since = now - timedelta(days=days)
        until = now
        selected_month = None

    
    # The total for THIS period, summed from this period's trips.
    #
    # It was `user.total_earnings or 0.0` — the driver's lifetime figure,
    # returned unchanged for today, week, month and year alike. The period
    # filter above only ever reached the chart and the transaction list, so
    # the number at the top of the screen was the same all-time total under
    # every tab, and "Today" showed money earned weeks ago. Only when the
    # lifetime figure happened to be zero did it fall through to a real sum.
    #
    # Its own query, not a sum over `trips`: that list is capped at fifty
    # rows for speed, which is fine for a chart and wrong for a total — a
    # driver with sixty rides in a month would have been shown the sum of
    # fifty of them.
    # One query for the period, used for everything on this screen.
    #
    # There were two: this one, and a copy above it capped at fifty rows that
    # fed the chart, the tips and the transaction list. Fifty is fine for a
    # list of recent fares and wrong for anything summed — a driver with
    # sixty rides in a month had ten of them missing from the chart and from
    # the tips, silently.
    #
    # Cancelled trips carrying driver_earnings are a charged cancellation
    # fee: the driver's share of it is earnings like any fare.
    total_result = await db.execute(
        select(Trip).where(
            and_(
                Trip.driver_id == target_user_id,
                or_(
                    Trip.status == "completed",
                    and_(
                        Trip.status == "cancelled",
                        Trip.driver_earnings.isnot(None),
                        Trip.driver_earnings > 0,
                    ),
                ),
                Trip.created_at >= since,
                Trip.created_at < until,
            )
        )
    )
    period_trips = total_result.scalars().all()
    total = round(sum(_driver_trip_amounts(t)[0] for t in period_trips), 2)

    # Newest first, for the transaction list further down.
    trips = sorted(
        period_trips,
        key=lambda t: t.created_at or datetime.min.replace(tzinfo=timezone.utc),
        reverse=True,
    )

    # Compute tips from ratings for these trips (single query)
    trip_ids = [t.id for t in period_trips]
    tips_total = 0.0
    if trip_ids:
        tips_r = await db.execute(
            select(func.coalesce(func.sum(Rating.tip_amount), 0.0)).where(
                Rating.trip_id.in_(trip_ids), Rating.to_user_id == target_user_id
            )
        )
        tips_total = float(tips_r.scalar() or 0)

    # The chart's buckets. Twelve months for a year, seven days otherwise.
    #
    # Same two keys either way — daily_earnings and day_labels — because the
    # chart draws whatever it is handed and labels the columns underneath.
    # Calling them "daily" for a year is the one wart; renaming them would
    # break every client already reading them.
    day_labels = []
    daily_earnings = []
    if days is not None:
        # Exact N-day window requested by dispatch/admin.
        for i in range(days - 1, -1, -1):
            day = (now - timedelta(days=i)).date()
            day_labels.append(day.strftime("%m/%d"))
            day_total = sum(
                _driver_trip_amounts(t)[0]
                for t in period_trips
                if t.created_at and t.created_at.date() == day
            )
            daily_earnings.append(round(day_total, 2))
    elif selected_month:
        # Full-month breakdown: one bucket per calendar day.
        month_year, month_month = selected_month
        days_in_month = calendar.monthrange(month_year, month_month)[1]
        for d in range(1, days_in_month + 1):
            day_labels.append(str(d))
            day_total = sum(
                _driver_trip_amounts(t)[0]
                for t in period_trips
                if t.created_at
                and (t.created_at + timedelta(minutes=tz_offset)).year == month_year
                and (t.created_at + timedelta(minutes=tz_offset)).month == month_month
                and (t.created_at + timedelta(minutes=tz_offset)).day == d
            )
            daily_earnings.append(round(day_total, 2))
    elif period == "year":
        local_now = now + timedelta(minutes=tz_offset)
        for m in range(1, 13):
            day_labels.append(date(local_now.year, m, 1).strftime("%b"))
            month_total = sum(
                _driver_trip_amounts(t)[0]
                for t in period_trips
                if t.created_at
                and (t.created_at + timedelta(minutes=tz_offset)).year
                == local_now.year
                and (t.created_at + timedelta(minutes=tz_offset)).month == m
            )
            daily_earnings.append(round(month_total, 2))
    else:
        for i in range(6, -1, -1):
            day = (now - timedelta(days=i)).date()
            day_labels.append(day.strftime("%a"))
            day_total = sum(_driver_trip_amounts(t)[0] for t in period_trips if t.created_at and t.created_at.date() == day)
            daily_earnings.append(round(day_total, 2))

    # Recent transactions (from limited trips)
    transactions = []
    for t in trips[:20]:
        base, _total = _driver_trip_amounts(t)
        transactions.append({
            "id": t.id,
            "pickup": t.pickup_address,
            "dropoff": t.dropoff_address,
            "fare": base,
            "date": t.created_at.isoformat() if t.created_at else None,
            # "cancellation_fee" lets the app label the driver's share of a
            # charged cancellation fee instead of a completed fare.
            "type": "cancellation_fee" if t.status == "cancelled" else "trip",
        })

    # Hourly breakdown for the driver's own day.
    #
    # daily_earnings answers "how has my week gone"; a driver checking in
    # mid-shift is asking "how is today going", and a single total cannot
    # answer that. 24 buckets, always all 24 so the chart's x-axis is stable
    # and does not reflow as the day fills in.
    #
    # Bucketed in the CALLER's local time via tz_offset. Bucketing by UTC hour
    # would put an Alabama driver's 6pm rush in the 11pm–midnight column.
    hourly_earnings = [0.0] * 24
    if period == "today":
        for t in period_trips:
            if not t.created_at:
                continue
            local_dt = t.created_at + timedelta(minutes=tz_offset)
            hourly_earnings[local_dt.hour] += _driver_trip_amounts(t)[0]
        hourly_earnings = [round(v, 2) for v in hourly_earnings]

    # Offers this driver turned down inside the period.
    #
    # Counted from dispatch_offers rather than trips, because a rejection
    # never becomes a trip — there is nothing in the trips table to count.
    # Its own query and not a join: the trip query above is capped at 50 rows
    # for speed, so counting off it would report "50 rejected" for anyone
    # busy enough to hit the cap.
    rejected_r = await db.execute(
        select(func.count(DispatchOffer.id)).where(
            and_(
                DispatchOffer.driver_id == target_user_id,
                DispatchOffer.status == "rejected",
                DispatchOffer.created_at >= since,
                DispatchOffer.created_at < until,
            )
        )
    )
    rides_rejected = int(rejected_r.scalar() or 0)

    return {
        "total": total,
        # Every trip in the period, not the fifty the chart query kept.
        "trips_count": len(period_trips),
        "rides_rejected": rides_rejected,
        # Still an estimate — half an hour a trip. There is no
        # measurement of time online anywhere in the schema, so this
        # is a stand-in wearing the face of a statistic.
        "online_hours": len(period_trips) * 0.5,
        "tips_total": round(tips_total, 2),
        "daily_earnings": daily_earnings,
        "day_labels": day_labels,
        # Index = local hour, 0..23. Zero-filled outside `period == "today"`.
        "hourly_earnings": hourly_earnings,
        "transactions": transactions,
    }

# â"€â"€ Stripe Connect onboarding â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€â"€
@router.post("/drivers/stripe-connect", dependencies=[Depends(_verify_api_key)])
async def create_stripe_connect_link(
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db)
):
    """Create or resume a Stripe Connect Express onboarding link for a driver."""
    if user.role != "driver":
        raise HTTPException(403, "Only drivers can set up Stripe payouts")
    if not STRIPE_SECRET:
        raise HTTPException(503, "Stripe not configured on this server")
    try:
        import stripe as _stripe
        _stripe.api_key = STRIPE_SECRET
        # Healed id, never the raw stored one: a legacy/old-platform account
        # makes AccountLink.create fail or produces a link to an account
        # Stripe won't let this platform manage.
        cid = await _usable_connect_id(_stripe, user, db)
        link = _stripe.AccountLink.create(
            account=cid,
            refresh_url=f"{PUBLIC_URL}/stripe-refresh",
            return_url=f"{PUBLIC_URL}/stripe-return",
            type="account_onboarding",
        )
        return {"url": link["url"], "stripe_account_id": cid}
    except Exception as e:
        logging.error("[StripeConnect] %s", e)
        raise HTTPException(500, f"Stripe error: {str(e)[:400]}")

@router.get("/drivers/stripe-connect/status", dependencies=[Depends(_verify_api_key)])
async def get_stripe_connect_status(
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Check if driver has completed Stripe Connect onboarding.

    Also reports WHO collects the account's requirements: 'application'
    (our Custom-style accounts — the native in-app form works) or 'stripe'
    (legacy Stripe-hosted accounts — banks are managed through Stripe's
    windows). The app branches on this. Healing the stored id here is what
    lets a legacy half-onboarded account get replaced by a Custom-style
    one the moment the driver enters the payout flow.
    """
    if not STRIPE_SECRET:
        return {"connected": False, "stripe_account_id": None}
    if not user.stripe_connect_id:
        # No account yet — new accounts are always Custom-style, so the app
        # can go straight to the native form.
        return {
            "connected": False,
            "stripe_account_id": None,
            "payouts_enabled": False,
            "collection": "application",
            "details_submitted": False,
        }
    try:
        import stripe as _stripe
        _stripe.api_key = STRIPE_SECRET
        cid = await _usable_connect_id(_stripe, user, db)
        acct = _stripe.Account.retrieve(cid)
        return {
            "connected": acct.get("charges_enabled", False),
            "stripe_account_id": cid,
            "payouts_enabled": acct.get("payouts_enabled", False),
            "collection": (acct.get("controller") or {}).get("requirement_collection") or "stripe",
            "details_submitted": acct.get("details_submitted", False),
        }
    except Exception as e:
        return {"connected": False, "error": str(e)[:400]}


@router.post("/drivers/financial-connections", dependencies=[Depends(_verify_api_key)])
async def create_driver_financial_connections_session(
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Create a Stripe Financial Connections session linked to the driver's
    Stripe Connect account so they can securely link a bank account for
    weekly payouts (ACH). Returns a URL to open in an in-app WebView."""
    if user.role != "driver":
        raise HTTPException(403, "Only drivers can link bank accounts")
    if not STRIPE_SECRET:
        raise HTTPException(503, "Stripe not configured on this server")

    # Ensure driver has a Connect account
    if not user.stripe_connect_id:
        try:
            import stripe as _stripe
            _stripe.api_key = STRIPE_SECRET
            account = _create_driver_connect_account(_stripe, user.email)
            user.stripe_connect_id = account["id"]
            await db.commit()
        except Exception as e:
            logging.error("[DriverFC] Auto-create Connect failed: %s", e)
            raise HTTPException(500, f"Could not create Connect account: {str(e)[:400]}")

    try:
        import stripe as _stripe
        _stripe.api_key = STRIPE_SECRET
        _cid = await _usable_connect_id(_stripe, user, db)
        session = _stripe.financial_connections.Session.create(
            account_holder={
                "type": "account",
                "account": _cid,
            },
            # `payment_method` only. `balances` and `ownership` are separate
            # Financial Connections products that a platform has to register
            # for, and asking for them unregistered is refused outright:
            #
            #   You cannot request the ['balances', 'ownership'] permissions
            #   when collecting bank account details via Financial
            #   Connections without first activating this product.
            #
            # Nothing here reads a balance or an ownership record. This flow
            # collects a bank account so payouts have somewhere to land, and
            # `payment_method` is the permission for exactly that.
            permissions=["payment_method"],
            return_url=f"{PUBLIC_URL}/driver/bank-connected",
        )
        # NOTE: FC Sessions have NO hosted `url` (session.url 500'd here).
        # The client_secret launches the native SDK sheet; the WebView flow
        # in the driver app must be migrated to it.
        return {
            "client_secret": session.client_secret,
            "session_id": session.id,
            "stripe_account_id": _cid,
        }
    except _stripe.error.StripeError as e:
        logging.error("[DriverFC] Session creation failed: %s", e)
        raise HTTPException(400, str(getattr(e, "user_message", None) or e))


# Business rules for Instant Cashout (kept as constants so the
# eligibility endpoint and the cashout endpoint stay in sync).
INSTANT_FEE_RATE = 0.015         # 1.5% of amount
INSTANT_FEE_MIN = 0.50           # at least $0.50
INSTANT_MIN_AMOUNT = 50.00       # driver must request >= $50 for instant
INSTANT_COOLDOWN_DAYS = 7        # debit card must have been linked 7+ days ago


def _instant_fee(amount: float) -> float:
    """Stripe Instant Payout fee: 1.5% of amount, minimum $0.50."""
    return round(max(amount * INSTANT_FEE_RATE, INSTANT_FEE_MIN), 2)


# Module-level cache for the platform's instant_payouts capability.
# Stripe rarely flips this state (request → approval), so a 10-min TTL
# is plenty and avoids hitting Stripe on every eligibility check.
_instant_capability_cache = {"value": None, "checked_at": 0.0}
_INSTANT_CAPABILITY_TTL_SEC = 600
# A transient Stripe error is not an answer, so it must not be cached for
# the same 10 minutes a real answer is. One dropped connection used to take
# instant cash-out offline for EVERY driver for ten minutes, and the UI
# reported it as "coming soon" — the same words it uses for a capability
# Stripe has never granted. Retry in 30 seconds instead.
_INSTANT_CAPABILITY_ERROR_TTL_SEC = 30


def _platform_instant_payouts_active() -> bool:
    """Whether THIS Stripe Connect platform has the instant_payouts
    capability granted. Drivers can't use Instant Cashout until Stripe
    approves the capability — this gate keeps the UI honest until then.

    Cached for 10 minutes. Returns False on any error (fail-closed).
    """
    import time as _time
    now = _time.time()
    cached = _instant_capability_cache["value"]
    last = _instant_capability_cache["checked_at"]
    ttl = (
        _INSTANT_CAPABILITY_ERROR_TTL_SEC
        if _instant_capability_cache.get("from_error")
        else _INSTANT_CAPABILITY_TTL_SEC
    )
    if cached is not None and (now - last) < ttl:
        return cached
    if not STRIPE_SECRET:
        # A real answer, not an error: no key means no capability, and that
        # will not change until the process restarts with one.
        _instant_capability_cache.update(
            {"value": False, "checked_at": now, "from_error": False}
        )
        return False
    try:
        import stripe as _s
        _s.api_key = STRIPE_SECRET
        acct = _s.Account.retrieve()
        caps = acct.get("capabilities", {}) or {}
        active = caps.get("instant_payouts") == "active"
        _instant_capability_cache.update(
            {"value": active, "checked_at": now, "from_error": False}
        )
        return active
    except Exception as e:
        logging.warning("[InstantCapability] check failed, fail-closed: %s", e)
        _instant_capability_cache.update(
            {"value": False, "checked_at": now, "from_error": True}
        )
        return False


async def _eligible_debit_card(db: AsyncSession, user_id: int):
    """Return the oldest debit-card payout method that has cleared the
    7-day cooldown, or ``None`` if the driver isn't eligible yet.

    Picking the OLDEST eligible row (rather than newest) means a driver
    who linked a card weeks ago and a brand-new card last night still
    keeps the older card available for instant — adding a new card never
    locks them out of instant.
    """
    cutoff = datetime.now(timezone.utc) - timedelta(days=INSTANT_COOLDOWN_DAYS)
    r = await db.execute(
        select(PayoutMethod)
        .where(
            PayoutMethod.user_id == user_id,
            PayoutMethod.method_type == "debit_card",
            PayoutMethod.created_at <= cutoff,
        )
        .order_by(PayoutMethod.created_at.asc())
    )
    return r.scalars().first()


def _same_bank_already_attached(stripe_mod, connect_id: str, bank_token: str):
    """The Stripe bank already on this account with the token's fingerprint,
    or None. Same fingerprint = same account number at the same bank (owner
    report 2026-10-31: one driver's Chase ····8997 was attached 8 times in a
    minute — every tap of "save" added another copy). Never fatal: when the
    check cannot run, the attach goes ahead as before."""
    try:
        tok = stripe_mod.Token.retrieve(bank_token)
        fp = ((tok.get("bank_account") or {}).get("fingerprint")) or ""
        if not fp:
            return None
        banks = stripe_mod.Account.list_external_accounts(
            connect_id, object="bank_account", limit=100,
        ).get("data", [])
    except Exception as e:
        logging.warning("[StripeBankAccount] duplicate check skipped: %s", str(e)[:160])
        return None
    return next((b for b in banks if b.get("fingerprint") == fp), None)


def _ext_id_from_display(display_name: str) -> str:
    """Pull the Stripe external_account id out of the
    ``"Visa ····1234  [ext:card_xxx]"`` display_name suffix."""
    idx = display_name.find("[ext:")
    if idx < 0:
        return ""
    end = display_name.find("]", idx)
    if end < 0:
        return ""
    return display_name[idx + 5:end]


@router.get("/drivers/cashout/eligibility", dependencies=[Depends(_verify_api_key)])
async def get_cashout_eligibility(
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Tells the frontend whether the driver can use Instant Cashout
    right now, and if not, why. Drives the UI state of the instant card.
    """
    # Platform-wide gate: if Stripe hasn't granted the instant_payouts
    # capability to our Connect platform yet, no driver can ever use
    # instant — surface that as "coming_soon" so the UI shows the
    # Coming Soon badge instead of a teasing-but-broken option.
    if not _platform_instant_payouts_active():
        return {
            "instant_enabled": False,
            "reason": "coming_soon",
            "min_amount": INSTANT_MIN_AMOUNT,
            "fee_rate": INSTANT_FEE_RATE,
            "fee_min": INSTANT_FEE_MIN,
            "cooldown_days": INSTANT_COOLDOWN_DAYS,
        }

    cards_r = await db.execute(
        select(PayoutMethod)
        .where(
            PayoutMethod.user_id == user.id,
            PayoutMethod.method_type == "debit_card",
        )
        .order_by(PayoutMethod.created_at.asc())
    )
    cards = cards_r.scalars().all()
    now = datetime.now(timezone.utc)
    if not cards:
        return {
            "instant_enabled": False,
            "reason": "no_debit_card",
            "min_amount": INSTANT_MIN_AMOUNT,
            "fee_rate": INSTANT_FEE_RATE,
            "fee_min": INSTANT_FEE_MIN,
            "cooldown_days": INSTANT_COOLDOWN_DAYS,
        }
    oldest = cards[0]
    linked_at = oldest.created_at or now
    elapsed_days = (now - linked_at).total_seconds() / 86400.0
    if elapsed_days < INSTANT_COOLDOWN_DAYS:
        days_remaining = max(0, INSTANT_COOLDOWN_DAYS - int(elapsed_days))
        return {
            "instant_enabled": False,
            "reason": "cooldown",
            "days_remaining": days_remaining,
            "unlocks_at": (linked_at + timedelta(days=INSTANT_COOLDOWN_DAYS)).isoformat(),
            "min_amount": INSTANT_MIN_AMOUNT,
            "fee_rate": INSTANT_FEE_RATE,
            "fee_min": INSTANT_FEE_MIN,
            "cooldown_days": INSTANT_COOLDOWN_DAYS,
        }
    return {
        "instant_enabled": True,
        "min_amount": INSTANT_MIN_AMOUNT,
        "fee_rate": INSTANT_FEE_RATE,
        "fee_min": INSTANT_FEE_MIN,
        "cooldown_days": INSTANT_COOLDOWN_DAYS,
    }


@router.post("/drivers/cashout", dependencies=[Depends(_verify_api_key)])
async def request_cashout(body: CashoutIn, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    if body.amount <= 0:
        raise HTTPException(400, "Cashout amount must be positive")
    # Instant is the only method the app OFFERS. "standard" is still
    # ACCEPTED, and that distinction is deliberate.
    #
    # Every phone already in the field runs a build whose cash-out sheet
    # sends method="standard", and that path works today: one Transfer to
    # the Connect account, no fee, delivered by Stripe's automatic daily
    # payout. 400ing it the moment this deploys would take cash-out away
    # from every existing driver until they update — and the installed
    # build renders the message as "Please try again or contact support",
    # so they would not even learn why.
    #
    # So old builds keep their free path, new builds only ever send
    # "instant", and this shim can be deleted once the fleet has updated.
    # It must NOT be turned into a silent upgrade to instant: that would
    # charge 1.5% on a screen that says the cash-out is free.
    method = (body.method or "instant").lower()
    if method not in ("instant", "standard"):
        raise HTTPException(400, "method must be 'instant'")
    legacy_standard = method == "standard"

    # Heal a stale Connect id BEFORE the FOR UPDATE below. A stored id
    # minted on the OLD platform Stripe account is unreachable with this
    # key, and the funding Transfer would bounce off it (or, worse, land
    # on an account nobody here can pay out from). `_usable_connect_id`
    # re-links the driver to a fresh account and COMMITS internally when
    # it does — and a commit ends the transaction and releases the lock,
    # so calling it after the lock is taken would reopen the double-claim
    # window the lock exists to close. On success it writes the new id
    # onto `user.stripe_connect_id`, so every use below (Transfer
    # destination, Payout stripe_account, logs) gets the healed value.
    if user.stripe_connect_id and STRIPE_SECRET:
        try:
            import stripe as _stripe
            _stripe.api_key = STRIPE_SECRET
            await _usable_connect_id(_stripe, user, db)
        except HTTPException:
            raise
        except Exception as e:
            logging.error(
                "[Cashout] Connect heal failed for driver %s: %s", user.id, e)
            raise HTTPException(
                502,
                "Could not verify your payout account with Stripe — "
                "please try again in a moment.",
            ) from None

    # Lock the driver row for the duration of the transaction so two
    # concurrent cashout requests from the same driver can't both pass
    # the balance check with stale data. Without FOR UPDATE a driver
    # with $100 available could fire two simultaneous $100 cashouts and
    # end up owing the platform $100.
    #
    # `populate_existing=True` is what makes that true, and without it the
    # lock is decoration. `_get_current_user` has ALREADY loaded this exact
    # User row into this exact session (same `Depends(get_db)`, so FastAPI
    # hands both the same AsyncSession), and the sessionmaker is built with
    # `expire_on_commit=False`. A second `select(User)` therefore takes the
    # Postgres lock and fetches the current row, then throws those values
    # away and returns the instance already in the identity map — with the
    # `pending_balance` read back at authentication time, before the lock.
    # Two concurrent requests would serialise correctly on the lock and
    # then both read the same pre-lock balance. `populate_existing` forces
    # the freshly locked row's values onto the instance.
    lock_r = await db.execute(
        select(User)
        .where(User.id == user.id)
        .with_for_update()
        .execution_options(populate_existing=True)
    )
    locked_user = lock_r.scalar_one_or_none()
    if not locked_user:
        raise HTTPException(404, "Driver not found")

    # ── Instant Cashout gates (min amount + 7-day cooldown + debit card) ──
    #
    # None of these apply to the legacy "standard" path: it has no fee, no
    # minimum and no card, and it never touched the instant capability. An
    # old build asking for the free weekly transfer must not be told to
    # link a debit card.
    instant_card = None
    fee_amount = 0.0
    if not legacy_standard:
        if not _platform_instant_payouts_active():
            raise HTTPException(
                400,
                "Instant cashout is coming soon — capability not yet "
                "enabled on the platform.",
            )
        if body.amount < INSTANT_MIN_AMOUNT:
            raise HTTPException(
                400,
                f"Instant cashout requires a minimum of ${INSTANT_MIN_AMOUNT:.2f}",
            )
        instant_card = await _eligible_debit_card(db, user.id)
        if not instant_card:
            raise HTTPException(
                400,
                "Instant cashout not available — link a debit card and wait "
                f"{INSTANT_COOLDOWN_DAYS} days before instant unlocks.",
            )
        fee_amount = _instant_fee(body.amount)

    # Calculate available balance using cached pending_balance (updated on every trip/cashout)
    # Fallback to recalculation only if cache is stale/missing
    available_balance = locked_user.pending_balance or 0.0
    
    # Verify with lightweight query if cache seems stale (negative or very high)
    if available_balance < 0 or available_balance > 100000:
        # Recalculate from scratch (rare — indicates cache bug)
        # Include cancelled trips with driver_earnings (charged cancellation
        # fees) so the driver's 70% fee share isn't wiped from the balance.
        completed_r = await db.execute(
            select(Trip).where(
                and_(
                    Trip.driver_id == user.id,
                    or_(
                        Trip.status == "completed",
                        and_(Trip.status == "cancelled", Trip.driver_earnings.isnot(None), Trip.driver_earnings > 0),
                    ),
                )
            )
            .limit(1000)  # Cap for safety
        )
        completed_trips = completed_r.scalars().all()
        total_earnings = round(sum(_driver_trip_amounts(t)[1] for t in completed_trips), 2)
        payable_earnings = _payable_trip_earnings(completed_trips)
        cashouts_r = await db.execute(
            select(func.coalesce(func.sum(Cashout.amount), 0.0)).where(
                Cashout.user_id == user.id,
                Cashout.status != "failed",
            )
        )
        total_cashouts = float(cashouts_r.scalar() or 0)
        available_balance = round(payable_earnings - total_cashouts, 2)
        # Update cache
        locked_user.pending_balance = available_balance
        locked_user.total_earnings = total_earnings
    
    if body.amount > available_balance:
        raise HTTPException(400, f"Insufficient balance. Available: ${available_balance:.2f}")

    # No Connect account means no leg of this can run. Refuse BEFORE writing
    # the row: the old code fell straight past the whole Stripe block in
    # that case and left a Cashout sitting at its default status "pending"
    # with pending_balance never deducted — and the nightly reconciler in
    # main.py counts every row that is not "failed" as money already paid,
    # so a driver with no Stripe account would drift the ledger by the full
    # amount every time they tapped the button.
    if not user.stripe_connect_id or not STRIPE_SECRET:
        raise HTTPException(
            400,
            "Payouts are not set up on this account yet — finish Stripe "
            "onboarding from Payout methods first.",
        )

    # ── CLAIM: the row and the deduction in ONE committed transaction ──
    #
    # The deduction MUST happen here, not after Stripe answers. `db.commit()`
    # ends the transaction and releases the `FOR UPDATE` taken above, so any
    # work done after it is unlocked. Writing the row, committing, and only
    # then deducting — which is what this did — left a window where a second
    # request read the same untouched `pending_balance`, passed the same
    # check, and funded a second transfer. Two taps on the button paid the
    # balance out twice, and `max(0.0, ...)` on the deduction hid it by
    # clamping the result at zero instead of going negative.
    #
    # Same shape as the weekly scheduler in main.py: claim first, move money
    # second, and hand the claim back only on a definite rejection.
    cashout = Cashout(
        user_id=user.id,
        amount=body.amount,
        method=method,
        fee=fee_amount,
        status="processing",
    )
    db.add(cashout)
    locked_user.pending_balance = round(
        max(0.0, (locked_user.pending_balance or 0.0) - body.amount), 2
    )
    await db.commit()
    await db.refresh(cashout)

    # ── Stripe: fund the Connect account, then pay it out instantly ──
    #
    # TWO legs, and the first one is not optional. Trip fares are ordinary
    # platform charges (trips.py takes a plain PaymentIntent — no
    # destination charge, no transfer_data), so every dollar a driver earns
    # sits in the PLATFORM balance and exists on the driver's side only as
    # `users.pending_balance` in Postgres. The driver's Connect balance is
    # empty except in the hours after the Monday sweep in main.py.
    #
    # Payout.create draws on the CONNECT balance. Calling it alone — which
    # is what this endpoint used to do — could only ever have failed with
    # "insufficient available funds", except by luck on a Monday morning.
    # It was never caught because instant is gated behind
    # _platform_instant_payouts_active(), which is false until Stripe grants
    # the capability, so the endpoint returned "coming soon" and the payout
    # line never ran.
    #
    # So: Transfer platform -> Connect first, then Payout Connect -> card.
    transfer_id = None
    stripe_error = None
    payout_queued = False
    payout_uncertain = False
    import stripe as _s
    _s.api_key = STRIPE_SECRET
    # Stripe wants positive integer cents. The driver's balance is debited
    # the gross and they receive the net.
    #
    # The GROSS is what gets transferred, not the net, and that is on
    # purpose: Stripe charges its own instant-payout fee against the
    # CONNECTED account's balance, so the difference is the headroom that
    # fee comes out of. Funding with only the net would leave nothing to
    # pay it from and the payout would bounce for insufficient funds.
    #
    # The consequence, stated plainly because the previous comment here
    # claimed the opposite: the platform does NOT keep this fee. It funds
    # Stripe's charge, and whatever is left over sweeps to the driver on
    # the pinned daily schedule. Our 1.5% / $0.50 minimum is a pass-through
    # of Stripe's US instant-payout price, which is what the app's own copy
    # tells the driver. If the platform is ever meant to take a cut, that
    # is a deliberate change here — not something to infer from this
    # arithmetic.
    gross_cents = max(int(round(body.amount * 100)), 50)
    net_cents = max(int(round((body.amount - fee_amount) * 100)), 50)

    # ── Leg 1: platform -> Connect balance ──
    #
    # `asyncio.to_thread`, because the Stripe SDK is synchronous: called
    # directly from an async endpoint it freezes the whole event loop for
    # the round-trip — every other driver's location ping, trip poll and
    # dispatch offer waits behind one person's cash-out, twice over.
    def _create_funding_transfer():
        return _s.Transfer.create(
            amount=gross_cents,
            currency="usd",
            destination=user.stripe_connect_id,
            description=f"Cruise instant cashout #{cashout.id} (funding)",
            metadata={
                "cashout_id": str(cashout.id),
                "driver_id": str(user.id),
                "leg": "funding",
            },
            # Keyed on the row id, so retrying THIS cashout cannot move the
            # money twice. It does not stop a fresh tap from creating a new
            # row with a new key — that is what the committed claim above is
            # for, since a second tap now finds the balance already spent.
            idempotency_key=f"cashout-fund-{cashout.id}",
        )

    try:
        transfer = await asyncio.to_thread(_create_funding_transfer)
    except Exception as _te:
        stripe_error = str(_te)[:200]
        http_status = getattr(_te, "http_status", None)
        definitely_rejected = isinstance(http_status, int) and 400 <= http_status < 500
        if definitely_rejected:
            # Stripe said no. Nothing moved, so the claim goes back and the
            # driver keeps every cent — same as _release_payout_claim in
            # main.py does for the weekly run.
            logging.error(
                "[Cashout] Stripe rejected the funding transfer for driver %s "
                "cashout #%s (HTTP %s): %s — balance returned",
                user.id, cashout.id, http_status, _te,
            )
            # Re-lock and REPOPULATE before giving the money back.
            #
            # The claim's commit ended the transaction and released the
            # FOR UPDATE, and `expire_on_commit=False` means `locked_user`
            # still carries the float it held before that commit. Adding to
            # that stale value writes the WHOLE column from a snapshot taken
            # before the Stripe round-trip — so a trip that completed during
            # those seconds, crediting this same column from another
            # session, is silently erased by the refund. The driver loses a
            # fare to a cash-out that never even happened.
            #
            # Same shape as `_release_payout_claim` in main.py: take the row
            # again, read what it says NOW, add to that.
            refund_r = await db.execute(
                select(User)
                .where(User.id == user.id)
                .with_for_update()
                .execution_options(populate_existing=True)
            )
            fresh = refund_r.scalar_one_or_none()
            if fresh is not None:
                fresh.pending_balance = round(
                    float(fresh.pending_balance or 0.0) + body.amount, 2
                )
            cashout.status = "failed"
            await db.commit()
            await db.refresh(cashout)
            # `from None`: the Stripe exception is already logged in full
            # above, and chaining it onto the HTTP error only buries the
            # readable message under a traceback.
            raise HTTPException(
                400,
                "We could not start your cash out. Your balance is untouched "
                "— please try again.",
            ) from None
        # No definitive answer: a timeout or a 5xx. The transfer may or may
        # not have gone through, so the balance STAYS claimed and the row
        # stays "processing". Handing it back here and having the transfer
        # turn out to have landed would pay the same money twice.
        #
        # `uncertain`, NOT `queued`. Queued means the money definitely left
        # the platform and is merely taking the slow road; this is the case
        # where nobody knows yet. Telling the driver "sent, arrives in 1-2
        # days" for a transfer that may never have reached Stripe is the
        # kind of confident wrong answer that costs a support call and a
        # manual refund.
        payout_uncertain = True
        logging.error(
            "[Cashout] funding transfer for driver %s cashout #%s ($%.2f) failed "
            "with NO definitive answer (%s). Balance stays claimed, row stays "
            "'processing'. Reconcile against idempotency_key=cashout-fund-%s.",
            user.id, cashout.id, body.amount, _te, cashout.id,
        )
    else:
        logging.info(
            "[Cashout] funded Connect %s with $%.2f for cashout #%s (%s)",
            user.stripe_connect_id, body.amount, cashout.id,
            transfer.get("id") if hasattr(transfer, "get") else getattr(transfer, "id", "?"),
        )

        # The legacy "standard" path ends here, and always did: one transfer
        # to the Connect account, delivered by Stripe's automatic daily
        # payout. No card, no fee, no second leg.
        if legacy_standard:
            cashout.status = "scheduled"
            payout_queued = True
            await db.commit()
            await db.refresh(cashout)
            logging.info(
                "[Cashout] legacy standard cashout #%s for driver %s — $%.2f "
                "riding the automatic payout schedule",
                cashout.id, user.id, body.amount,
            )

        if not legacy_standard:
            # ── Leg 2: Connect balance -> the driver's debit card, now ──
            ext_id = _ext_id_from_display(instant_card.display_name) if instant_card else ""

            def _create_instant_payout():
                return _s.Payout.create(
                    amount=net_cents,
                    currency="usd",
                    method="instant",
                    destination=ext_id,
                    description=f"Cruise instant cashout #{cashout.id}",
                    metadata={
                        "cashout_id": str(cashout.id),
                        "driver_id": str(user.id),
                        "fee_charged_to_driver": f"{fee_amount:.2f}",
                    },
                    stripe_account=user.stripe_connect_id,
                    idempotency_key=f"cashout-instant-{cashout.id}",
                )

            try:
                if not ext_id:
                    raise RuntimeError("Debit card external_account id missing")
                payout = await asyncio.to_thread(_create_instant_payout)
                transfer_id = (
                    payout.get("id") if hasattr(payout, "get")
                    else getattr(payout, "id", None)
                )
                cashout.status = "completed"
                await db.commit()
                await db.refresh(cashout)
                logging.info(
                    "[Cashout] Stripe Instant Payout %s for driver %s - "
                    "gross $%.2f, fee $%.2f, net $%.2f",
                    transfer_id, user.id, body.amount, fee_amount,
                    body.amount - fee_amount,
                )
            except Exception as _se:
                # NOT a failure, and above all not a refund: the funds are in
                # the driver's Connect balance and Stripe's automatic daily
                # payout carries them to the default destination within a
                # business day or two. Restoring pending_balance here would pay
                # the same money twice. The app says "slower, not lost".
                stripe_error = str(_se)[:200]
                payout_queued = True

                _ps = getattr(_se, "http_status", None)
                instant_definitely_refused = (
                    isinstance(_ps, int) and 400 <= _ps < 500
                ) or isinstance(_se, RuntimeError)  # missing ext_id: nothing sent

                if instant_definitely_refused:
                    # Stripe never ran the instant payout, so it never charged
                    # its instant fee — the WHOLE gross rides the daily
                    # schedule to the driver. Leaving `fee` at 1.5% would put
                    # a number in their history that their bank statement
                    # contradicts forever: "you received $394" against a
                    # deposit of $400, for a service the app itself told them
                    # did not happen.
                    #
                    # An ambiguous failure keeps the fee: the payout may have
                    # landed and Stripe may well have charged for it.
                    cashout.fee = 0.0
                    fee_amount = 0.0

                # A terminal status, not "processing". A queued row is
                # finished as far as this service is concerned — the money is
                # out of the platform and on Stripe's schedule. Left at
                # "processing" it would sit under "Initiated" in the app
                # forever AND trip main.py's STUCK PAYOUT alarm on every
                # weekly run, for a payout that is doing exactly what it
                # should. `status` is String(20) with no constraint, so this
                # needs no migration.
                cashout.status = "scheduled"
                await db.commit()
                await db.refresh(cashout)

                logging.error(
                    "[Cashout] instant leg failed for driver %s, cashout #%s "
                    "left on the automatic schedule (fee %s): %s",
                    user.id, cashout.id,
                    "cleared" if instant_definitely_refused else "KEPT — verify in Stripe",
                    _se,
                )

    # Surface the destination card details so the success screen can show
    # "Visa ····1084" without an extra round-trip.
    card_brand = None
    card_last4 = None
    if instant_card is not None:
        # display_name format: "Visa ····1084  [ext:card_xxx]"
        raw = instant_card.display_name or ""
        cleaned = raw.split("[ext:")[0].strip()
        # Split on the bullet/dot run to get brand vs last4
        for sep in ("····", "...."):
            if sep in cleaned:
                left, right = cleaned.split(sep, 1)
                card_brand = left.strip() or None
                card_last4 = right.strip() or None
                break
        if card_brand is None:
            card_brand = cleaned or "Card"

    return {
        "id": cashout.id,
        "amount": cashout.amount,
        "method": cashout.method,
        "fee": cashout.fee,
        "net_amount": round(cashout.amount - cashout.fee, 2),
        "status": cashout.status,
        "transfer_id": transfer_id,
        "stripe_error": stripe_error,
        # True when the money is on its way but NOT instantly — the funding
        # transfer landed and the instant leg did not, so it rides the
        # automatic schedule instead. The app shows a different message for
        # this than for a payout that actually went out in minutes.
        "queued": payout_queued,
        # No definitive answer from Stripe on the funding leg. The balance
        # is claimed and the row is "processing", but whether the money
        # moved is genuinely unknown until someone reconciles it.
        "uncertain": payout_uncertain,
        "card_brand": card_brand,
        "card_last4": card_last4,
    }

@router.get("/drivers/cashouts", dependencies=[Depends(_verify_api_key)])
async def get_cashouts(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """The driver's payout history.

    Now carries `method` and `fee`. Without them the app could not tell an
    instant cashout the driver asked for from the Monday auto-transfer that
    happens on its own — both arrive as a row with a date and an amount,
    and the history screen has to label each one.

    `method` is "instant" only for rows this router wrote. The weekly
    scheduler in main.py builds `Cashout(...)` without a method, so those
    rows carry the column default "standard"; rows written before the
    column existed are NULL. Anything that is not "instant" is a weekly
    deposit, which is why the client tests for "instant" rather than
    listing the alternatives.
    """
    result = await db.execute(
        select(Cashout)
        .where(Cashout.user_id == user.id)
        .order_by(Cashout.created_at.desc())
        .limit(100)
    )
    rows = []
    for c in result.scalars().all():
        fee = float(c.fee or 0.0)
        rows.append({
            "id": c.id,
            "amount": c.amount,
            "fee": fee,
            "net_amount": round(float(c.amount or 0.0) - fee, 2),
            "method": c.method or "standard",
            "status": c.status,
            "created_at": c.created_at.isoformat(),
        })
    return rows

@router.get("/drivers/payouts/next-date", dependencies=[Depends(_verify_api_key)])
async def get_next_payout_date(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Return next scheduled auto-payout date (Tuesday 02:00 UTC) and driver's pending balance."""
    result = await db.execute(select(User).where(User.id == user.id))
    drv = result.scalar_one_or_none()
    pending = round(float(drv.pending_balance or 0.0), 2) if drv else 0.0
    # Next MONDAY 02:00 UTC — the day the scheduler actually fires.
    #
    # This said Tuesday while `_PAYOUT_WEEKDAY = 0` in backend/main.py has
    # always meant Monday, so the date the earnings screen showed was a day
    # later than the run that pays it. Kept as a literal rather than an
    # import because main.py imports this router.
    now = utc_now()
    days_ahead = (0 - now.weekday()) % 7  # 0 = Monday, see main.py
    if days_ahead == 0 and now.hour >= 2:
        days_ahead = 7
    next_date = (now + timedelta(days=days_ahead)).replace(
        hour=2, minute=0, second=0, microsecond=0
    )
    return {
        "next_payout_date": next_date.isoformat(),
        "pending_balance": pending,
        "stripe_connected": bool(drv and drv.stripe_connect_id),
    }

def _push_stored_ssn_if_due(_stripe, cid: str, user) -> None:
    """Hand Stripe the SSN we already collected at signup, when it asks.

    Connected accounts periodically demand the representative's SSN
    (``individual.ssn_last_4`` / ``individual.id_number`` in currently_due)
    and PAUSE PAYOUTS over it — while the same number sits encrypted on the
    user row from driver registration. Asking the driver to retype what we
    already hold is how accounts end up paused for no reason. Best-effort
    and quiet: a failure here blocks nothing else on the screen.
    """
    try:
        if not user.ssn:
            return
        acct = _stripe.Account.retrieve(cid)
        due = (acct.get("requirements") or {}).get("currently_due") or []
        if "individual.ssn_last_4" not in due and "individual.id_number" not in due:
            return
        digits = re.sub(r"\D", "", decrypt_ssn(user.ssn) or "")
        if len(digits) != 9:
            return
        individual = {}
        if "individual.id_number" in due:
            individual["id_number"] = digits
        if "individual.ssn_last_4" in due:
            individual["ssn_last_4"] = digits[-4:]
        if individual:
            _stripe.Account.modify(cid, individual=individual)
            logging.info(
                "[StripeKYC] pushed stored SSN to satisfy %s for user %s",
                [d for d in due if "ssn" in d or "id_number" in d], user.id,
            )
    except Exception as e:
        logging.warning("[StripeKYC] auto-SSN push failed for user %s: %s",
                        getattr(user, "id", "?"), e)


@router.get("/drivers/payout-methods", dependencies=[Depends(_verify_api_key)])
async def get_payout_methods(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    # The screen this feeds is where a driver learns Stripe wants their SSN.
    # We already hold it — push it on the way through, so the requirement
    # clears itself instead of pausing their payouts over a form we can
    # answer for them.
    if STRIPE_SECRET and user.stripe_connect_id and user.ssn:
        try:
            import stripe as _stripe
            _stripe.api_key = STRIPE_SECRET
            _push_stored_ssn_if_due(_stripe, user.stripe_connect_id, user)
        except Exception as e:
            logging.warning("[StripeKYC] payout-methods SSN check failed: %s", e)
    result = await db.execute(select(PayoutMethod).where(PayoutMethod.user_id == user.id))
    return [{"id": p.id, "method_type": p.method_type, "display_name": p.display_name, "is_default": p.is_default} for p in result.scalars().all()]


async def _clear_other_defaults(db: AsyncSession, user_id: int, except_id: int | None = None):
    """Mark every payout method for this user as non-default. If
    ``except_id`` is given, that row is left untouched (used after we
    just inserted the new default to avoid a useless UPDATE)."""
    q = select(PayoutMethod).where(
        PayoutMethod.user_id == user_id,
        PayoutMethod.is_default == True,  # noqa: E712
    )
    if except_id is not None:
        q = q.where(PayoutMethod.id != except_id)
    rs = await db.execute(q)
    for p in rs.scalars().all():
        p.is_default = False


@router.post("/drivers/payout-methods", dependencies=[Depends(_verify_api_key)])
async def add_payout_method(body: PayoutMethodIn, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Create a payout method row. When ``set_default=true`` we first
    clear any existing defaults so the cashout default-picker never sees
    two rows marked default at the same time."""
    if body.set_default:
        await _clear_other_defaults(db, user.id)
    pm = PayoutMethod(
        user_id=user.id,
        method_type=body.method_type,
        display_name=body.display_name,
        is_default=body.set_default,
    )
    db.add(pm)
    await db.commit()
    await db.refresh(pm)
    return {"id": pm.id, "method_type": pm.method_type, "display_name": pm.display_name, "is_default": pm.is_default}


@router.post("/drivers/payout-methods/{payout_id}/default", dependencies=[Depends(_verify_api_key)])
async def set_default_payout_method(
    payout_id: int,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Promote one payout method to default and demote all others
    atomically. Returns the updated row."""
    rs = await db.execute(
        select(PayoutMethod).where(
            PayoutMethod.id == payout_id, PayoutMethod.user_id == user.id
        )
    )
    pm = rs.scalar_one_or_none()
    if not pm:
        raise HTTPException(404, "Payout method not found")
    await _clear_other_defaults(db, user.id, except_id=payout_id)
    pm.is_default = True
    await db.commit()
    await db.refresh(pm)
    return {
        "id": pm.id,
        "method_type": pm.method_type,
        "display_name": pm.display_name,
        "is_default": pm.is_default,
    }


@router.delete("/drivers/payout-methods/{payout_id}", dependencies=[Depends(_verify_api_key)])
async def delete_payout_method(payout_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    result = await db.execute(select(PayoutMethod).where(PayoutMethod.id == payout_id, PayoutMethod.user_id == user.id))
    pm = result.scalar_one_or_none()
    if not pm:
        raise HTTPException(404, "Payout method not found")

    # If the deleted row was the default, promote the most recent
    # remaining row so the driver always has a default to fall back on.
    was_default = bool(pm.is_default)

    # Detach the external_account from the Stripe Connect account when we
    # know its ID. Not best-effort any more: deleting the local row while
    # Stripe keeps the bank means the sync mirror resurrects it and the app
    # just told the driver a lie ("Payout method removed" on a bank that
    # still gets their money).
    sea = (pm.display_name or "")
    if STRIPE_SECRET and user.stripe_connect_id and \
            "[ext:" in sea and sea.endswith("]"):
        ext_id = sea.split("[ext:")[1][:-1]
        try:
            import stripe as _stripe
            _stripe.api_key = STRIPE_SECRET
            # Healed id: if the stored account is unreachable, this re-links
            # to a fresh one and the detach below simply finds nothing there
            # (the old code died on the retrieve the same way — warning path).
            cid = await _usable_connect_id(_stripe, user, db)
            # Stripe refuses to delete the DEFAULT external account. If this
            # one is it, hand the default to another destination first.
            accts = _stripe.Account.list_external_accounts(
                cid, limit=20,
            ).get("data", [])
            target = next((a for a in accts if a.get("id") == ext_id), None)
            if target and target.get("default_for_currency"):
                others = [a for a in accts if a.get("id") != ext_id]
                if others:
                    _stripe.Account.modify_external_account(
                        cid, others[0]["id"], default_for_currency=True,
                    )
            _stripe.Account.delete_external_account(cid, ext_id)
        except Exception as e:
            msg = str(e)
            if "cannot delete the default external account" in msg:
                # It is the only destination Stripe can see — deleting it
                # would leave the weekly payout with nowhere to land. Keep
                # the local row and say so, instead of pretending the bank
                # is gone while Stripe keeps paying it.
                raise HTTPException(
                    409,
                    "That bank is the default payout destination. Add another "
                    "payout method first, then remove this one.",
                )
            if "oauth_not_supported" in msg or "required permissions" in msg:
                # Stripe-hosted account: only Stripe's own windows can touch
                # its banks, and our mirror would re-add the row anyway.
                raise HTTPException(
                    409,
                    "This bank is managed from Stripe's secure window and "
                    "can't be removed here yet — contact support and we'll "
                    "remove it for you.",
                )
            logging.warning("[payout] external_account detach failed: %s", e)

    await db.delete(pm)
    await db.commit()

    if was_default:
        rs = await db.execute(
            select(PayoutMethod)
            .where(PayoutMethod.user_id == user.id)
            .order_by(PayoutMethod.id.desc())
            .limit(1)
        )
        replacement = rs.scalar_one_or_none()
        if replacement:
            replacement.is_default = True
            await db.commit()

    return {"status": "deleted"}


# ─────────────────────────────────────────────────────────────────────
#  Debit-card payout method (real, via Stripe Connect external_account)
# ─────────────────────────────────────────────────────────────────────

_DEBIT_CARD_PAYOUTS_ENABLED = False


@router.post("/drivers/payout-methods/debit-card", dependencies=[Depends(_verify_api_key)])
async def add_debit_card_payout(
    body: dict = Body(...),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """New debit-card payouts are paused; existing methods are untouched."""
    if (user.role or "").lower() != "driver":
        raise HTTPException(403, "Only drivers can add payout methods")
    if not _DEBIT_CARD_PAYOUTS_ENABLED:
        raise HTTPException(410, "debit_card_payouts_coming_soon")
    if not STRIPE_SECRET:
        raise HTTPException(503, "Stripe not configured on this server")
    # Auto-create Stripe Connect account if it doesn't exist yet
    if not user.stripe_connect_id:
        try:
            import stripe as _stripe
            _stripe.api_key = STRIPE_SECRET
            account = _create_driver_connect_account(_stripe, user.email)
            user.stripe_connect_id = account["id"]
            await db.commit()
            logging.info("[StripeConnect] Auto-created account %s for driver %s", account["id"], user.id)
        except Exception as e:
            logging.error("[StripeConnect] Auto-create failed for driver %s: %s", user.id, e)
            raise HTTPException(500, f"Could not create Stripe Connect account: {str(e)[:400]}")

    card_token = (body.get("card_token") or "").strip()
    set_default = bool(body.get("set_default", False))
    if not card_token:
        raise HTTPException(400, "card_token required (tokenize PAN client-side)")

    try:
        import stripe as _stripe
        _stripe.api_key = STRIPE_SECRET
        # Heal a dead id before using it, or the driver gets "key does not
        # have access to account" on a form they filled in correctly.
        _cid = await _usable_connect_id(_stripe, user, db)
        # 2026-10-16: la cuenta además necesita la capability instant_payouts
        # activa para cobrar al instante. Si la plataforma ya está aprobada
        # pero ESTA cuenta no la tiene (creada antes de la aprobación),
        # pídela ahora — el driver está ligando la tarjeta justo para eso.
        # No fatal: el payout diario estándar funciona sin ella.
        if _platform_instant_payouts_active():
            try:
                _cap_acct = _stripe.Account.retrieve(_cid)
                if ((_cap_acct.get("capabilities") or {})
                        .get("instant_payouts")) != "active":
                    _stripe.Account.modify(
                        _cid,
                        capabilities={"instant_payouts": {"requested": True}},
                    )
                    logging.info(
                        "[StripeDebitCard] instant_payouts requested on %s", _cid)
            except Exception as cap_err:
                logging.warning(
                    "[StripeDebitCard] instant_payouts request failed for %s: %s",
                    _cid, str(cap_err)[:200])
        ext = _stripe.Account.create_external_account(
            _cid,
            external_account=card_token,
            default_for_currency=set_default,
        )
        ext_id = ext.get("id") or ""
        # Accounts created before the schedule was pinned still carry
        # Stripe's default, so bring them in line the moment a payout
        # destination is attached. Best effort: a failure here must not cost
        # the driver the account they just linked.
        try:
            _stripe.Account.modify(
                user.stripe_connect_id,
                settings={"payouts": {"schedule": {"interval": "daily"}}},
            )
        except Exception as sched_err:
            logging.warning("[Payout] could not pin payout schedule for %s: %s",
                            user.stripe_connect_id, str(sched_err)[:200])
        brand = (ext.get("brand") or "Card").title()
        last4 = ext.get("last4") or "----"
        display = f"{brand} ····{last4}  [ext:{ext_id}]"
    except Exception as e:
        logging.error("[StripeDebitCard] %s", e)
        raise HTTPException(500, f"Stripe error: {str(e)[:400]}")

    if set_default:
        await _clear_other_defaults(db, user.id)
    pm = PayoutMethod(
        user_id=user.id,
        method_type="debit_card",
        display_name=display,
        is_default=set_default,
    )
    db.add(pm)
    await db.commit()
    await db.refresh(pm)
    return {
        "id": pm.id,
        "method_type": pm.method_type,
        "display_name": pm.display_name,
        "is_default": pm.is_default,
    }

# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  PLAID  (stub)
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

async def _mirror_bank_payout_methods(db, user, banks: list) -> list:
    """Mirror Stripe-side bank external accounts into local PayoutMethod rows.

    Our connected accounts are Stripe-hosted
    (``controller.requirement_collection == 'stripe'``), and on those Stripe
    forbids attaching/detaching banks through the API at all — every attempt
    bounces with ``oauth_not_supported``. Banks get onto the account only
    through Stripe's own windows (hosted onboarding, Financial Connections
    inside it, the Express dashboard), which attach them automatically. So
    Stripe is the source of truth and this is the reconciliation: whatever
    Stripe shows, the driver sees in the app.

    Add-missing only, keyed on the ``[ext:ba_xxx]`` marker in display_name —
    a row the driver deleted locally comes back while Stripe still holds the
    bank, which is exactly right: the money would still land there. The
    local default honors Stripe's ``default_for_currency`` when no default
    exists yet.
    """
    created = []
    if not banks:
        return created
    rs = await db.execute(select(PayoutMethod).where(PayoutMethod.user_id == user.id))
    rows = rs.scalars().all()
    known = set()
    for r in rows:
        name = r.display_name or ""
        if "[ext:" in name and name.endswith("]"):
            known.add(name.split("[ext:")[1][:-1])
    has_default = any(bool(r.is_default) for r in rows)

    # Stripe's default first, so it claims the local default when none exists.
    ordered = sorted(banks, key=lambda b: not b.get("default_for_currency"))
    # One row per real bank: copies of the same account (same fingerprint,
    # different ba_ id) are not shown twice (2026-10-31).
    seen_fp = {b.get("fingerprint") for b in banks
               if b.get("fingerprint") and (b.get("id") or "") in known}
    for b in ordered:
        ext_id = b.get("id") or ""
        if not ext_id or ext_id in known:
            continue
        fp = b.get("fingerprint")
        if fp and fp in seen_fp:
            continue
        if fp:
            seen_fp.add(fp)
        bank_name = (b.get("bank_name") or "Bank").title()
        last4 = b.get("last4") or "----"
        pm = PayoutMethod(
            user_id=user.id,
            method_type="bank_account",
            display_name=f"{bank_name} ····{last4}  [ext:{ext_id}]",
            is_default=not has_default,
        )
        has_default = True
        db.add(pm)
        created.append(pm)
    if created:
        await db.commit()
        logging.info(
            "[Payout] mirrored %d Stripe-side bank(s) into local rows for user %s",
            len(created), user.id,
        )
    return created


@router.post("/drivers/payout-methods/sync-from-stripe", dependencies=[Depends(_verify_api_key)])
async def sync_payout_methods_from_stripe(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Reconcile the local payout-method list with what Stripe actually holds.

    The app calls this after any Stripe-hosted window (onboarding, Express
    dashboard) closes: those windows attach banks to the connected account
    by themselves, and this is how the driver sees them in the app.
    """
    if (user.role or "").lower() != "driver":
        raise HTTPException(403, "Only drivers can sync payout methods")
    if not STRIPE_SECRET:
        raise HTTPException(503, "Stripe not configured on this server")
    if user.stripe_connect_id:
        try:
            import stripe as _stripe
            _stripe.api_key = STRIPE_SECRET
            cid = await _usable_connect_id(_stripe, user, db)
            banks = _stripe.Account.list_external_accounts(
                cid, object="bank_account", limit=10,
            ).get("data", [])
            await _mirror_bank_payout_methods(db, user, banks)
        except Exception as e:
            # A sync must never break the screen that called it — the local
            # list is still returned below, just stale.
            logging.warning("[Payout] sync-from-stripe failed for user %s: %s", user.id, e)
    result = await db.execute(select(PayoutMethod).where(PayoutMethod.user_id == user.id))
    return [{"id": p.id, "method_type": p.method_type, "display_name": p.display_name, "is_default": p.is_default} for p in result.scalars().all()]


@router.post("/drivers/stripe-connect/login-link", dependencies=[Depends(_verify_api_key)])
async def stripe_connect_login_link(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Deep-link into the driver's Express dashboard.

    On Stripe-hosted accounts that dashboard is the ONLY surface that can
    add, change or remove a payout bank once onboarding is done — the API
    refuses external-account writes on them (oauth_not_supported).
    """
    if (user.role or "").lower() != "driver":
        raise HTTPException(403, "Only drivers can open the payout dashboard")
    if not STRIPE_SECRET:
        raise HTTPException(503, "Stripe not configured on this server")
    if not user.stripe_connect_id:
        raise HTTPException(400, "No Stripe Connect account yet")
    try:
        import stripe as _stripe
        _stripe.api_key = STRIPE_SECRET
        cid = await _usable_connect_id(_stripe, user, db)
        link = _stripe.Account.create_login_link(cid)
        return {"url": link["url"]}
    except Exception as e:
        logging.error("[StripeConnect] login link failed for user %s: %s", user.id, e)
        raise HTTPException(500, f"Stripe error: {str(e)[:400]}")


@router.post("/drivers/payout-methods/bank-account", dependencies=[Depends(_verify_api_key)])
async def add_bank_account_payout(
    request: Request,
    body: dict = Body(...),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Attach a bank account as an external_account on the driver's Stripe
    Connect account so the weekly Monday ACH payout has a destination.

    Two input paths (2026-10-26):
      * iOS — the client tokenizes the typed numbers with the Stripe SDK and
        sends only the resulting ``bank_token`` (``btok_...``).
      * Android — the SDK fails to mint tokens on real devices, so the app
        posts ``routing_number`` + ``account_number`` over TLS and THIS
        endpoint mints the token with the secret key. The digits are never
        logged and never stored; only the token id and the last4 survive.

    On our Custom-style accounts
    (``requirement_collection == 'application'``) the platform also owns
    KYC collection, so the body carries the driver's identity fields
    (first/last name, dob, address) and ``tos_accepted``; they are pushed
    with Account.modify BEFORE the attach, because Stripe refuses the
    attach while requirements are missing. TOS acceptance is recorded the
    way Stripe demands: date + client IP + user agent.

    Mirrors ``add_debit_card_payout`` — the Stripe external_account id is
    appended to display_name as ``[ext:ba_xxx]`` so the delete flow can
    detach it cleanly.
    """
    if (user.role or "").lower() != "driver":
        raise HTTPException(403, "Only drivers can add payout methods")
    if not STRIPE_SECRET:
        raise HTTPException(503, "Stripe not configured on this server")

    bank_token = (body.get("bank_token") or "").strip()
    set_default = bool(body.get("set_default", False))
    # Server-side tokenization (2026-10-26, owner spec): on Android the Stripe
    # SDK fails to mint bank tokens on real devices and the driver only gets
    # the generic "error al agregar método". The app may now post the digits
    # over TLS and the backend mints the token with the secret key. Digits are
    # NEVER logged and NEVER stored — only the token id and the last4 survive.
    if not bank_token:
        routing = re.sub(r"\D", "", str(body.get("routing_number") or ""))
        account = re.sub(r"\D", "", str(body.get("account_number") or ""))
        if len(routing) != 9 or not (4 <= len(account) <= 17):
            raise HTTPException(400, "bank_token required (collect it client-side)")
        holder = (body.get("account_holder_name") or "").strip() or (
            f"{user.first_name or ''} {user.last_name or ''}".strip())
        try:
            import stripe as _stripe
            _stripe.api_key = STRIPE_SECRET
            tok = _stripe.Token.create(bank_account={
                "country": "US",
                "currency": "usd",
                "account_holder_name": holder,
                "account_holder_type": "individual",
                "routing_number": routing,
                "account_number": account,
            })
            bank_token = str(tok["id"])
        except Exception as e:
            # Log the type only — never the digits (they are the driver's
            # bank numbers, not something that belongs in our logs).
            logging.warning(
                "[StripeBankAccount] server tokenize rejected for user %s (%s)",
                user.id, type(e).__name__)
            raise HTTPException(400, f"The bank details were rejected: {str(e)[:200]}")
    if not bank_token:
        raise HTTPException(400, "bank_token required (collect it client-side)")

    # Auto-create the Connect account if the driver doesn't have one yet.
    if not user.stripe_connect_id:
        try:
            import stripe as _stripe
            _stripe.api_key = STRIPE_SECRET
            account = _create_driver_connect_account(_stripe, user.email)
            user.stripe_connect_id = account["id"]
            await db.commit()
            logging.info(
                "[StripeConnect] Auto-created account %s for driver %s",
                account["id"], user.id,
            )
        except Exception as e:
            logging.error("[StripeConnect] Auto-create failed for driver %s: %s", user.id, e)
            raise HTTPException(500, f"Could not create Stripe Connect account: {str(e)[:400]}")

    try:
        import stripe as _stripe
        _stripe.api_key = STRIPE_SECRET
        # Heal a dead id before using it, or the driver gets "key does not
        # have access to account" on a form they filled in correctly.
        _cid = await _usable_connect_id(_stripe, user, db)

        # On platform-collected accounts WE own the KYC — there is no
        # Stripe-hosted page to gather it, and the bank attach below is
        # refused while requirements are missing, so this goes first.
        _acct = _stripe.Account.retrieve(_cid)
        _collection = (
            (_acct.get("controller") or {}).get("requirement_collection") or ""
        ).lower()
        if _collection == "application":
            individual = {}
            _fn = (body.get("first_name") or "").strip()
            _ln = (body.get("last_name") or "").strip()
            if _fn:
                individual["first_name"] = _fn
            if _ln:
                individual["last_name"] = _ln
            _dob = body.get("dob") or {}
            try:
                _d, _m, _y = int(_dob.get("day")), int(_dob.get("month")), int(_dob.get("year"))
                if _y > 1900 and 1 <= _m <= 12 and 1 <= _d <= 31:
                    individual["dob"] = {"day": _d, "month": _m, "year": _y}
            except (TypeError, ValueError):
                pass
            _addr = body.get("address") or {}
            _line1 = (_addr.get("line1") or "").strip()
            if _line1:
                individual["address"] = {
                    "line1": _line1,
                    "city": (_addr.get("city") or "").strip(),
                    "state": (_addr.get("state") or "").strip(),
                    "postal_code": (_addr.get("postal_code") or "").strip(),
                    "country": "US",
                }
            _ssn4 = (body.get("ssn_last_4") or "").strip()
            if len(_ssn4) == 4 and _ssn4.isdigit() and _ssn4 != "0000":
                individual["ssn_last_4"] = _ssn4
            elif user.ssn:
                # The form didn't carry it, but signup did — answer the
                # requirement from the encrypted record instead of bouncing
                # the bank attach for a number we already know.
                _stored = re.sub(r"\D", "", decrypt_ssn(user.ssn) or "")
                if len(_stored) == 9:
                    individual["ssn_last_4"] = _stored[-4:]
            _mod = {}
            if individual:
                _mod["individual"] = individual
            if body.get("tos_accepted"):
                # Stripe only counts TOS acceptance with the date, the
                # client IP and the user agent. The form shows Stripe's
                # Connected Account Agreement next to the checkbox.
                _mod["tos_acceptance"] = {
                    "date": int(datetime.now(timezone.utc).timestamp()),
                    "ip": request.client.host if request.client else "",
                    "user_agent": (request.headers.get("user-agent") or "")[:255],
                }
            if _mod:
                _stripe.Account.modify(_cid, **_mod)

        _same = _same_bank_already_attached(_stripe, _cid, bank_token)
        if _same is not None:
            if set_default and not _same.get("default_for_currency"):
                try:
                    _stripe.Account.modify_external_account(
                        _cid, _same["id"], default_for_currency=True,
                    )
                except Exception as e:
                    logging.warning("[StripeBankAccount] default switch failed: %s",
                                    str(e)[:160])
            await _mirror_bank_payout_methods(db, user, [_same])
            row = (await db.execute(
                select(PayoutMethod).where(
                    PayoutMethod.user_id == user.id,
                    PayoutMethod.display_name.like(f"%[ext:{_same['id']}]"),
                )
            )).scalars().first()
            if row is not None:
                if set_default and not row.is_default:
                    await _clear_other_defaults(db, user.id)
                    row.is_default = True
                    await db.commit()
                logging.info("[StripeBankAccount] user %s re-linked the same bank — reused %s",
                             user.id, _same["id"])
                return {
                    "id": row.id,
                    "method_type": row.method_type,
                    "display_name": row.display_name,
                    "is_default": row.is_default,
                }
        try:
            ext = _stripe.Account.create_external_account(
                _cid,
                external_account=bank_token,
                default_for_currency=set_default,
            )
        except Exception as attach_err:
            # Stripe-hosted accounts (requirement_collection == 'stripe')
            # refuse API attaches outright — oauth_not_supported, proven
            # against live mode on 2026-08-07. Old app builds still land
            # here with a token: if Stripe's own windows already put a bank
            # on the account, mirror it and answer success instead of
            # failing a bank that is, in fact, attached.
            _msg = str(attach_err)
            if "oauth_not_supported" not in _msg and "required permissions" not in _msg:
                raise
            logging.warning(
                "[StripeBankAccount] API attach refused for user %s (%s) — "
                "falling back to the Stripe-side mirror", user.id, _msg[:160],
            )
            banks = _stripe.Account.list_external_accounts(
                _cid, object="bank_account", limit=10,
            ).get("data", [])
            await _mirror_bank_payout_methods(db, user, banks)
            rs = await db.execute(
                select(PayoutMethod).where(
                    PayoutMethod.user_id == user.id,
                    PayoutMethod.method_type == "bank_account",
                )
            )
            row = rs.scalars().first()
            if row is None:
                raise  # nothing on Stripe either — the failure is real
            return {
                "id": row.id,
                "method_type": row.method_type,
                "display_name": row.display_name,
                "is_default": row.is_default,
            }
        ext_id = ext.get("id") or ""
        # Accounts created before the schedule was pinned still carry
        # Stripe's default, so bring them in line the moment a payout
        # destination is attached. Best effort: a failure here must not cost
        # the driver the account they just linked.
        try:
            _stripe.Account.modify(
                user.stripe_connect_id,
                settings={"payouts": {"schedule": {"interval": "daily"}}},
            )
        except Exception as sched_err:
            logging.warning("[Payout] could not pin payout schedule for %s: %s",
                            user.stripe_connect_id, str(sched_err)[:200])
        bank_name = (ext.get("bank_name") or "Bank").title()
        last4 = ext.get("last4") or "----"
        display = f"{bank_name} ····{last4}  [ext:{ext_id}]"
    except Exception as e:
        logging.error("[StripeBankAccount] %s", e)
        raise HTTPException(500, f"Stripe error: {str(e)[:400]}")

    if set_default:
        await _clear_other_defaults(db, user.id)
    pm = PayoutMethod(
        user_id=user.id,
        method_type="bank_account",
        display_name=display,
        is_default=set_default,
    )
    db.add(pm)
    await db.commit()
    await db.refresh(pm)
    return {
        "id": pm.id,
        "method_type": pm.method_type,
        "display_name": pm.display_name,
        "is_default": pm.is_default,
    }


@router.post("/plaid/create-link-token", dependencies=[Depends(_verify_api_key)])
async def create_plaid_link_token(user: User = Depends(_get_current_user)):
    return {"link_token": f"link-sandbox-{secrets.token_hex(16)}"}

@router.post("/plaid/exchange-token", dependencies=[Depends(_verify_api_key)])
async def exchange_plaid_token(request: Request, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    body = await request.json()
    institution = body.get("institution_name", "Bank")
    mask = body.get("account_mask", "")
    subtype = body.get("account_subtype", "checking")
    display = f"{institution} {subtype.capitalize()} {'****' + mask if mask else ''}".strip()
    pm = RiderPaymentMethod(user_id=user.id, method_type="bank_account", display_name=display)
    db.add(pm)
    await db.commit()
    return {"status": "ok", "account_id": body.get("account_id", "acct_stub")}

# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  RIDER PAYMENT METHODS
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

@router.get("/riders/payment-methods", dependencies=[Depends(_verify_api_key)])
async def get_rider_payment_methods(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    result = await db.execute(
        select(RiderPaymentMethod).where(RiderPaymentMethod.user_id == user.id).order_by(RiderPaymentMethod.created_at)
    )
    return [{"id": p.id, "method_type": p.method_type, "display_name": p.display_name,
             "stripe_pm_id": p.stripe_pm_id, "is_default": p.is_default,
             "created_at": p.created_at.isoformat() if p.created_at else None}
            for p in result.scalars().all()]

@router.post("/riders/payment-methods", dependencies=[Depends(_verify_api_key)])
async def add_rider_payment_method(body: RiderPaymentMethodIn, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    if body.set_default:
        existing = await db.execute(select(RiderPaymentMethod).where(RiderPaymentMethod.user_id == user.id))
        for pm in existing.scalars().all():
            pm.is_default = False
    pm = RiderPaymentMethod(
        user_id=user.id,
        method_type=body.method_type,
        display_name=body.display_name,
        stripe_pm_id=body.stripe_pm_id,
        is_default=body.set_default,
    )
    db.add(pm)
    await db.commit()
    await db.refresh(pm)
    return {"id": pm.id, "method_type": pm.method_type, "display_name": pm.display_name,
            "stripe_pm_id": pm.stripe_pm_id, "is_default": pm.is_default}

@router.delete("/riders/payment-methods/{pm_id}", dependencies=[Depends(_verify_api_key)])
async def delete_rider_payment_method(pm_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Remove a saved card or bank — from Stripe as well as from our table.

    This used to delete only our row. The PaymentMethod stayed attached to
    the rider's Stripe customer, which means it stayed chargeable, and the
    endpoints that read methods from Stripe rather than from us kept
    returning it — so a card the rider deleted could reappear in the picker
    on the next sync and could still be billed in the meantime. Deleting a
    payment method has to mean deleting it.
    """
    result = await db.execute(select(RiderPaymentMethod).where(RiderPaymentMethod.id == pm_id, RiderPaymentMethod.user_id == user.id))
    pm = result.scalar_one_or_none()
    if not pm:
        raise HTTPException(404, "Payment method not found")

    stripe_pm_id = getattr(pm, "stripe_pm_id", None)
    was_default = bool(getattr(pm, "is_default", False))

    if stripe_pm_id:
        try:
            from routers.payments import _HAS_STRIPE, _stripe_mod
            if _HAS_STRIPE:
                _stripe_mod.PaymentMethod.detach(stripe_pm_id)
                logging.info("[Stripe] detached %s for user %s", stripe_pm_id, user.id)
        except Exception as e:
            # Already detached, or Stripe is unreachable. Do NOT abort: leaving
            # our row behind would show the rider a method they just deleted
            # and believe is gone. A stale attachment on Stripe's side is
            # recoverable; a card that refuses to disappear is not.
            logging.warning(
                "[Stripe] detach failed for %s (user %s): %s — removing locally anyway",
                stripe_pm_id, user.id, e,
            )

    await db.delete(pm)
    await db.flush()

    # Something has to be the default, or the next ride has nothing to charge.
    if was_default:
        remaining = await db.execute(
            select(RiderPaymentMethod)
            .where(RiderPaymentMethod.user_id == user.id)
            .order_by(RiderPaymentMethod.id.desc())
        )
        nxt = remaining.scalars().first()
        if nxt is not None:
            nxt.is_default = True

    await db.commit()
    return {"status": "deleted"}

@router.patch("/riders/payment-methods/{pm_id}/default", dependencies=[Depends(_verify_api_key)])
async def set_default_rider_payment_method(pm_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    existing = await db.execute(select(RiderPaymentMethod).where(RiderPaymentMethod.user_id == user.id))
    target = None
    for pm in existing.scalars().all():
        pm.is_default = (pm.id == pm_id)
        if pm.id == pm_id:
            target = pm
    if not target:
        raise HTTPException(404, "Payment method not found")
    await db.commit()
    return {"status": "ok"}

# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  WALLET ENDPOINTS (Feature 12.1)
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

async def _get_or_create_wallet(user_id: int, db: AsyncSession) -> Wallet:
    """Get existing wallet or create a new one for the user."""
    result = await db.execute(select(Wallet).where(Wallet.user_id == user_id))
    wallet = result.scalar_one_or_none()
    if not wallet:
        wallet = Wallet(user_id=user_id, balance=0.0, currency="USD")
        db.add(wallet)
        await db.commit()
        await db.refresh(wallet)
    return wallet

@router.get("/wallet/balance", dependencies=[Depends(_verify_api_key)])
async def get_wallet_balance(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Get user's wallet balance."""
    wallet = await _get_or_create_wallet(user.id, db)
    return {
        "id": wallet.id,
        "balance": wallet.balance,
        "currency": wallet.currency,
        "updated_at": wallet.updated_at.isoformat() if wallet.updated_at else None
    }

@router.get("/wallet/transactions", dependencies=[Depends(_verify_api_key)])
async def get_wallet_transactions(
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
    limit: int = 50,
    offset: int = Query(0, ge=0, le=10000)
):
    """Get user's wallet transactions (most recent first)."""
    wallet = await _get_or_create_wallet(user.id, db)
    result = await db.execute(
        select(WalletTransaction)
        .where(WalletTransaction.wallet_id == wallet.id)
        .order_by(WalletTransaction.created_at.desc())
        .limit(limit)
        .offset(offset)
    )
    transactions = result.scalars().all()
    return {
        "balance": wallet.balance,
        "currency": wallet.currency,
        "transactions": [
            {
                "id": t.id,
                "amount": t.amount,
                "type": t.type,
                "reference_id": t.reference_id,
                "description": t.description,
                "created_at": t.created_at.isoformat() if t.created_at else None
            }
            for t in transactions
        ]
    }

@router.post("/wallet/top-up", dependencies=[Depends(_verify_api_key)])
async def top_up_wallet(body: WalletTopUpIn, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Add funds to wallet via payment method."""
    if body.amount <= 0:
        raise HTTPException(400, "Amount must be positive")
    if body.amount > 1000:
        raise HTTPException(400, "Maximum top-up amount is $1000")
    
    wallet = await _get_or_create_wallet(user.id, db)
    
    # SECURITY: Block until Stripe PaymentIntent is implemented
    raise HTTPException(501, "Wallet top-up not yet available — payment processing required")

    wallet.balance += body.amount
    wallet.updated_at = datetime.now(timezone.utc)
    
    # Record transaction
    txn = WalletTransaction(
        wallet_id=wallet.id,
        amount=body.amount,
        type="top-up",
        reference_id=body.payment_method_id or "manual",
        description=f"Added ${body.amount:.2f} to wallet"
    )
    db.add(txn)
    await db.commit()
    await db.refresh(wallet)
    await db.refresh(txn)
    
    return {
        "status": "success",
        "new_balance": wallet.balance,
        "transaction": {
            "id": txn.id,
            "amount": txn.amount,
            "type": txn.type,
            "created_at": txn.created_at.isoformat() if txn.created_at else None
        }
    }

@router.post("/wallet/pay-ride", dependencies=[Depends(_verify_api_key)])
async def pay_ride_with_wallet(trip_id: int, amount: float, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Deduct ride payment from wallet."""
    if amount <= 0:
        raise HTTPException(400, "Amount must be positive")
    
    # Ownership check: verify the trip belongs to the authenticated user
    trip_result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = trip_result.scalar_one_or_none()
    if not trip or trip.rider_id != user.id:
        raise HTTPException(403, "Not authorized to pay for this trip")

    wallet = await _get_or_create_wallet(user.id, db)
    
    if wallet.balance < amount:
        raise HTTPException(400, f"Insufficient balance. Available: ${wallet.balance:.2f}")
    
    wallet.balance -= amount
    wallet.updated_at = datetime.now(timezone.utc)
    
    # Record transaction
    txn = WalletTransaction(
        wallet_id=wallet.id,
        amount=-amount,  # Negative for debit
        type="ride-payment",
        reference_id=str(trip_id),
        description=f"Ride payment for trip #{trip_id}"
    )
    db.add(txn)
    await db.commit()
    await db.refresh(wallet)
    
    return {
        "status": "success",
        "new_balance": wallet.balance,
        "amount_paid": amount
    }

@router.post("/wallet/refund", dependencies=[Depends(_verify_api_key)])
async def refund_to_wallet(trip_id: int, amount: float, reason: str = "Ride refund", user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Refund amount to wallet (for cancelled rides, etc.). Admin only."""
    if user.role not in ("admin", "dispatch"):
        raise HTTPException(403, "Admin access required for refunds")
    if amount <= 0:
        raise HTTPException(400, "Amount must be positive")
    trip_result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = trip_result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if amount > (trip.fare or 0):
        raise HTTPException(400, "Refund amount exceeds trip fare")

    wallet = await _get_or_create_wallet(trip.rider_id, db)
    
    wallet.balance += amount
    wallet.updated_at = datetime.now(timezone.utc)
    
    # Record transaction
    txn = WalletTransaction(
        wallet_id=wallet.id,
        amount=amount,
        type="refund",
        reference_id=str(trip_id),
        description=reason
    )
    db.add(txn)
    await db.commit()
    await db.refresh(wallet)
    
    return {
        "status": "success",
        "new_balance": wallet.balance,
        "amount_refunded": amount
    }

# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  DISPATCH  ENDPOINTS
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

@router.get("/drivers/{driver_id}/stats", dependencies=[Depends(_verify_api_key)])
async def get_driver_stats(driver_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Compute real acceptance rate, on-time rate, etc."""
    if user.id != driver_id and user.role not in ("admin", "dispatch"):
        raise HTTPException(403, "Not authorized to view these stats")
    from sqlalchemy import case as sql_case, literal_column

    # Single query: all offer counts via CASE
    offer_r = await db.execute(
        select(
            func.count(DispatchOffer.id).label("total"),
            func.sum(sql_case((DispatchOffer.status == "accepted", 1), else_=0)).label("accepted"),
            func.sum(sql_case((DispatchOffer.status == "rejected", 1), else_=0)).label("rejected"),
        ).where(DispatchOffer.driver_id == driver_id)
    )
    offer_row = offer_r.one()
    total_offers = offer_row.total or 0
    accepted = int(offer_row.accepted or 0)
    rejected = int(offer_row.rejected or 0)

    # Single query: trip counts + avg rating via subquery
    trip_r = await db.execute(
        select(
            func.count(Trip.id).label("total"),
            func.sum(sql_case((Trip.status == "completed", 1), else_=0)).label("completed"),
            func.sum(sql_case((Trip.status.in_(["cancelled", "canceled"]), 1), else_=0)).label("cancelled_count"),
            # Late = the driver reached the pickup point after the time the
            # ride was scheduled for. Unscheduled rides cannot be late.
            func.sum(sql_case((and_(
                Trip.scheduled_at.isnot(None),
                Trip.arrived_at.isnot(None),
                Trip.arrived_at > Trip.scheduled_at,
            ), 1), else_=0)).label("late"),
        ).where(Trip.driver_id == driver_id)
    )
    trip_row = trip_r.one()
    total_trips = trip_row.total or 0
    completed = int(trip_row.completed or 0)
    canceled = int(trip_row.cancelled_count or 0)
    late = int(trip_row.late or 0)

    # Average rating (lightweight index scan)
    avg_rating, ratings_count = await _compute_user_rating(db, driver_id)

    # Simple count rule (product decision): every rejected offer, every late
    # arrival and every cancellation moves its rate by exactly one point,
    # from 100 down (acceptance / on-time) or from 0 up (cancellation).
    # The old ratios moved less and less per event as the history grew —
    # rejection #50 barely moved the needle, which hid the signal entirely.
    acceptance_rate = max(0.0, 100.0 - rejected)
    on_time_rate = max(0.0, 100.0 - late)
    cancellation_rate = min(100.0, float(canceled))

    # Recompute cruise level from live stats (self-healing: fixes stale DB values)
    from cruise_level_agent import compute_tier
    effective_rating = round(avg_rating, 2) if avg_rating is not None else None
    # compute_tier requires a float; use 0.0 for new drivers (bronze has no rating req)
    _tier_rating = effective_rating if effective_rating is not None else 0.0
    correct_level = compute_tier(completed, float(_tier_rating))

    # Fetch stored cruise level and update DB if it drifted
    driver_r = await db.execute(select(User).where(User.id == driver_id))
    driver_obj = driver_r.scalar_one_or_none()
    stored_level = (getattr(driver_obj, "cruise_level", None) or "bronze") if driver_obj else "bronze"
    if driver_obj and correct_level != stored_level:
        try:
            driver_obj.cruise_level = correct_level
            await db.commit()
            logger.info(
                "get_driver_stats self-healed cruise_level for driver %d: %s -> %s (%d trips, %s rating)",
                driver_id, stored_level, correct_level, completed,
                f"{effective_rating:.2f}" if effective_rating is not None else "none",
            )
        except Exception as e:
            logger.warning("get_driver_stats failed to persist cruise_level for driver %d: %s", driver_id, e)

    return {
        "total_offers": total_offers,
        "accepted_offers": accepted,
        "rejected_offers": rejected,
        "acceptance_rate": round(acceptance_rate, 1),
        "total_trips": total_trips,
        "completed_trips": completed,
        "canceled_trips": canceled,
        "late_trips": late,
        "cancellation_rate": round(cancellation_rate, 1),
        "on_time_rate": round(on_time_rate, 1),
        "avg_rating": effective_rating,
        "ratings_count": ratings_count,
        "cruise_level": correct_level,
        # The monthly level (Plata/Oro/Platino/Elite, services/driver_levels):
        # what the menu and profile show from the build that has the Levels
        # page. cruise_level stays for older builds and the quests.
        "level": await _monthly_level(db, driver_obj),
    }


async def _monthly_level(db, driver) -> str | None:
    if driver is None or (driver.role or "") != "driver":
        return None
    from services import driver_levels
    return driver_levels.LEVELS[await driver_levels.level_of(db, driver)]


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
@router.post("/drivers/live-activity-token", dependencies=[Depends(_verify_api_key)])
async def register_live_activity_token(
    payload: dict = Body(...),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Store the iOS Live Activity push channels for this device.

    kind=push_to_start — the broadcast token that can START an activity on a
    killed app (iOS 17.2+). kind=activity — the running activity's own
    channel, used for offer updates. kind=ride_activity — the RIDER's trip
    card channel, used for trip updates. An empty token clears the field
    (the app sends that when the activity ends or the island is turned off).
    """
    kind = (payload.get("kind") or "").strip() if isinstance(payload, dict) else ""
    token = (payload.get("token") or "").strip() if isinstance(payload, dict) else ""
    if kind not in ("push_to_start", "activity", "ride_activity"):
        raise HTTPException(400, "kind must be push_to_start, activity or ride_activity")
    # iOS 26 emits LA tokens well past 64 bytes (~190+ hex chars) — the old
    # 128 cap rejected every registration with a bare 400 and prod ended with
    # every LA column NULL (user report 2026-09-25: island never deploys in
    # background). 500 matches fcm_token.
    if len(token) > 500:
        raise HTTPException(400, "token too long")
    # An APNs Live Activity token names a DEVICE (+activity), not an account.
    # Two accounts on one phone (rider + driver is the normal test/demo case)
    # used to keep the same token on both rows — and the previous account's
    # trip card / offer island kept landing on the shared phone while the
    # OTHER account was signed in (user report 2026-09-17: a rider's trip
    # card reaching drivers/riders). Same claim discipline as
    # /auth/fcm-token: the token lives on exactly one row.
    if token:
        col = (User.apns_la_start_token if kind == "push_to_start"
               else User.apns_la_ride_token if kind == "ride_activity"
               else User.apns_la_activity_token)
        await db.execute(
            update(User).where(col == token, User.id != user.id)
            .values(**{col.key: None})
        )
    if kind == "push_to_start":
        user.apns_la_start_token = token or None
    elif kind == "ride_activity":
        user.apns_la_ride_token = token or None
    else:
        user.apns_la_activity_token = token or None
    await db.commit()
    # Observability (user report 2026-09-23 — the island silently never
    # deployed): without this line the only prod evidence of the whole
    # token pipeline was the HTTP access log, which says nothing about
    # WHICH channel landed. Kind + set/cleared, never the token itself.
    logging.info(
        "[LiveActivity] token register kind=%s user=%s %s",
        kind, user.id, "set" if token else "cleared")
    return {"ok": True}


#  VEHICLE TIER AUTO-CLASSIFICATION
# ═══════════════════════════════════════════════════════════════

def _classify_vehicle_tier(make: str, model: str, year: int) -> str:
    """Standard / Compact / Premium / VIP, from the car alone.

    The rule and its table live in services/vehicle_tiers.py; this is
    the name the rest of this file already calls.
    """
    return vehicle_tiers.classify(make, model, year)


_TIER_LABELS = {
    vehicle_tiers.TIER_STANDARD: "Standard",
    vehicle_tiers.TIER_COMPACT: "Compact",
    vehicle_tiers.TIER_PREMIUM: "Premium",
    vehicle_tiers.TIER_VIP: "VIP",
}


async def reevaluate_driver_tier(db: AsyncSession, driver_id: int):
    """Re-file a driver's vehicle under the tier its car earns.

    The tier is the car: body, seats and year, and nothing else. Rating
    no longer moves it.

    It used to, for one tier. `premium` meant "a good sedan" and was
    gated at 4.7 with a drop at 4.5, while `vip` — the SUV tier — was
    explicitly locked and never downgraded. Premium now means a six-seat
    SUV, so it is the locked kind, not the earned kind: a rating cannot
    remove seats from a car. Driver standing is handled where it belongs,
    by cruise_level_agent and by the suspension rules in rating_engine.
    """
    vehicle = await _get_active_vehicle(db, driver_id)
    if not vehicle:
        return

    new_tier = _classify_vehicle_tier(vehicle.make, vehicle.model, vehicle.year)
    old_tier = vehicle.vehicle_type
    if old_tier == new_tier:
        return

    vehicle.vehicle_type = new_tier
    await db.commit()
    logging.info("[Tier] Driver %s: %s -> %s", driver_id, old_tier, new_tier)

    # A rename is not news. Only tell the driver when the tier actually
    # moved up the ladder — `comfort` becoming `standard` is the same
    # tier under a new name and the same flat 70%.
    #
    # The "Upgraded to …" push was retired: the tier change is visible the
    # next time they open the vehicle screen, and the tray stays quiet.
    if not vehicle_tiers.is_upgrade(old_tier, new_tier):
        return


# ═══════════════════════════════════════════════════════════════
#  VEHICLE  ENDPOINTS
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

@router.get("/drivers/can-go-online", dependencies=[Depends(_verify_api_key)])
async def can_go_online(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Check if driver is eligible to go online. Single source of truth.

    Multi-vehicle hardening (2026-08-30): everything rides on the ACTIVE
    vehicle. Before, `no_vehicle` / `vehicle_not_approved` were advisory
    only — `can_go = approved or all_docs_approved` ignored them — and any
    doc with vehicle_id NULL counted for EVERY car, so a driver could add
    a second car and work on it under the FIRST car's insurance,
    registration and inspection.
    """
    # The pre-GO check every app build runs: opens the short window in
    # which a go-online may lift a Dispatch-forced offline latch.
    from services import presence_latch
    presence_latch.note_gate_check(user.id)
    # The location gate refuses a non-active account; a "yes" here followed
    # by a 403 on every heartbeat left the driver selfie'd and stuck.
    if heal_stranded_account_status(user):
        await db.commit()
    reasons = []

    # 1. Account must be approved
    approved = (user.verification_status or "").lower() == "approved"
    if not approved:
        reasons.append("account_not_approved")

    # 2. The ACTIVE vehicle must exist and be approved. The first (only)
    # car of drivers approved before vehicle approval existed is still
    # "pending" in the rows — nothing ever stamped it — so a lone pending
    # vehicle under an approved account counts as reviewed. A SECOND car
    # must be approved outright (use_vehicle already refuses the switch
    # until it is).
    vehicle = await _get_active_vehicle(db, user.id)
    n_vehicles = await db.scalar(
        select(func.count(Vehicle.id)).where(
            Vehicle.user_id == user.id,
            Vehicle.archived_at.is_(None),
        )
    ) or 0
    single_vehicle = n_vehicles <= 1

    vehicle_ok = False
    if not vehicle:
        reasons.append("no_vehicle")
    elif (vehicle.year or 0) < 2018:
        # Hard floor (user spec 2026-10-15: "no aceptaremos carros viejos,
        # es de 2018 en adelante"). Registration already refuses pre-2018
        # years — this gate is for the cars that got in before the floor.
        reasons.append("vehicle_too_old")
    else:
        v_approved = (vehicle.approval_status or "").lower() == "approved"
        if v_approved or (single_vehicle and approved):
            vehicle_ok = True
        else:
            reasons.append("vehicle_not_approved")

    # 3. The active car needs its OWN approved, current documents. Pending
    # uploads are visible in the UI but do not authorize going online.
    all_docs_approved = False
    has_expired = False
    missing_docs: List[str] = []
    approved_registration = False
    if vehicle:
        from services.vehicle_eligibility import vehicle_document_status
        doc_status = await vehicle_document_status(
            db, user, vehicle, single_vehicle)
        missing_docs = doc_status["unapproved_vehicle_docs"]
        has_expired = doc_status["has_expired"]
        all_docs_approved = doc_status["documents_approved"]
        approved_registration = "registration" in doc_status["approved_document_types"]
        if missing_docs:
            reasons.append("vehicle_docs_missing")

    # 4. A plate change that dispatch has not signed off yet overrides an
    # approved account on purpose: the registration on file names a
    # different car until the new one is uploaded and reviewed.
    plate_pending = bool(
        vehicle and getattr(vehicle, "plate_pending_review", False)
        and not approved_registration
    )
    if plate_pending:
        reasons.append("plate_change_pending")

    if has_expired:
        reasons.append("expired_documents")

    # 5. Legal contracts must be accepted at current versions (2026-10-21,
    # user spec — Uber-style e-acceptance: "no permitir que un conductor sea
    # activado hasta completar la aceptación"). The legacy ICA acceptance
    # (consent_type "independent_contractor_agreement" at v2.2) counts — the
    # seed ships v2.2, so only the OTHER four docs are new asks.
    from services.legal_documents import contracts_pending
    pending_contracts = await contracts_pending(db, user)
    if pending_contracts:
        reasons.append("contracts_not_accepted")

    # 6. Dispatch GO switch (2026-10-23, owner spec — instant per-driver
    # kill/restore from the panel). This one IS a blocker, unlike the
    # face-check signals: a paused driver can never go online until
    # dispatch re-enables him.
    go_disabled = bool(user.go_online_disabled)
    if go_disabled:
        reasons.append("go_online_disabled")
    # Maintenance mode (2026-10-29): GO reads as disabled for everyone while
    # the kill page is up; the app shows the maintenance copy for it.
    from routers.system import maintenance_is_on  # lazy: import cycle
    maintenance = await maintenance_is_on(db)
    if maintenance:
        go_disabled = True
        reasons.append("maintenance")

    rest_until = user.rest_until
    if rest_until is not None and rest_until.tzinfo is None:
        rest_until = rest_until.replace(tzinfo=timezone.utc)
    rest_required = rest_until is not None and rest_until > utc_now()
    if rest_required:
        reasons.append("shift_rest_required")

    can_go = (
        approved
        and vehicle_ok
        and all_docs_approved
        and not has_expired
        and not plate_pending
        and not pending_contracts
        and not go_disabled
        and not rest_required
    )

    # Daily face check (2026-10-23, owner spec: "verificación de selfie cada
    # 24h" — the guide's last page promises it, so it's REAL): due when never
    # stamped or older than 24 h. A SIGNAL, never a blocker — the app reads
    # it fresh at the GO tap and runs the liveness screen before connecting
    # (a hard can_go=False would strand drivers if the camera fails).
    _last_face = user.last_face_verified_at
    if _last_face is not None and _last_face.tzinfo is None:
        # SQLite devuelve naive — se normaliza a UTC para comparar.
        _last_face = _last_face.replace(tzinfo=timezone.utc)
    face_due = _last_face is None or (utc_now() - _last_face) > timedelta(hours=24)

    # Dispatch-review signals (2026-10-23, owner spec): face_review_required
    # = the next selfie goes to manual review; face_check_pending = one is
    # already waiting on dispatch. SIGNALS, never blockers — they don't go
    # in reasons; the real cut is the reject itself.
    face_pending = bool((await db.execute(
        select(func.count(Document.id)).where(
            Document.user_id == user.id,
            Document.doc_type == "selfie_check",
            Document.status == "pending",
        ))).scalar())

    return {
        "can_go_online": can_go,
        "approved": approved,
        "has_vehicle": vehicle is not None,
        "vehicle_approved": bool(
            vehicle and (vehicle.approval_status or "").lower() == "approved"),
        "all_docs_approved": all_docs_approved,
        "has_expired_docs": has_expired,
        "plate_change_pending": plate_pending,
        "missing_vehicle_docs": missing_docs,
        "contracts_pending": pending_contracts,
        "face_check_due": face_due,
        "face_review_required": bool(user.face_review_required),
        "face_check_pending": face_pending,
        "go_online_disabled": go_disabled,
        "maintenance": maintenance,
        "rest_until": rest_until.isoformat() if rest_until is not None else None,
        "reasons": reasons,
    }


@router.post("/drivers/face-check", dependencies=[Depends(_verify_api_key)])
async def driver_face_check(request: Request,
                            user: User = Depends(_get_current_user),
                            db: AsyncSession = Depends(get_db)):
    """Daily face check (2026-10-23, owner spec: "verificación de selfie cada
    24h" — the guide's last page promises it, so it's REAL). The GO tap runs
    the liveness screen when can_go_online reports face_check_due; its
    success lands here: the selfie is stored for the record (dispatch sees
    it in the person file) and last_face_verified_at is stamped."""
    if (user.role or "").lower() != "driver":
        raise HTTPException(403, "Drivers only")
    body = await request.json()
    photo_b64 = (body.get("photo_b64") or "").strip()
    if not photo_b64:
        raise HTTPException(400, "photo_b64 required")
    if len(photo_b64) > 30_000_000:
        raise HTTPException(413, "Photo too large")
    import base64 as _b64
    try:
        decoded = _b64.b64decode(photo_b64, validate=True)
    except Exception:
        raise HTTPException(400, "Invalid photo data")
    validate_image_bytes(decoded)
    # Dispatch review (2026-10-23, owner spec): the selfie AUTO-APPROVES by
    # default; a driver dispatch rejected once is on manual review — their
    # selfie stays PENDING (no stamp, no connect) until dispatch approves.
    # The pending ROW is what dispatch reviews, so it is stored before the
    # answer.
    if user.face_review_required:
        fb_url = await _upload_face_check(user.id, decoded)
        if not fb_url:
            raise HTTPException(503, "Document storage unavailable. Please try again later.")
        doc = Document(user_id=user.id, doc_type="selfie_check",
                       status="pending", file_path=fb_url)
        db.add(doc)
        await db.flush()
        stale = await _drop_older_selfies(db, user.id, keep_id=doc.id)
        await db.commit()
        _delete_selfie_files(user.id, stale, keep=fb_url)
        return {"ok": True, "pending_review": True}
    # Auto-approve answers on the stamp (owner 2026-11-01: "después de
    # tomarse la foto debe de conectarlo al instante en 3 o 5 segundos"):
    # the shrink + storage round-trip (1-6 s in the logs) runs after the
    # answer, so the driver's GO never waits on Google.
    user.last_face_verified_at = utc_now()
    await db.commit()
    task = asyncio.create_task(_store_face_check(user.id, decoded),
                               name=f"face_check_store_{user.id}")
    _face_check_stores.add(task)
    task.add_done_callback(_face_check_stores.discard)
    return {"ok": True, "pending_review": False,
            "last_face_verified_at": user.last_face_verified_at.isoformat()}


# Strong refs to the in-flight auto-approve stores (a bare create_task can be
# collected mid-upload); tests await them.
_face_check_stores: set = set()


async def _upload_face_check(user_id: int, raw: bytes) -> Optional[str]:
    """Shrink + upload one selfie, both off the event loop: the PIL decode of
    a 4K still and the two blocking round-trips to Google froze every other
    request on this worker while a driver sat on the loader (2026-10-31)."""
    import time as _time
    from utils.image_validation import shrink_image_bytes
    data = await asyncio.to_thread(shrink_image_bytes, raw)
    # Unique per shot: two selfies in the same second used to share a name,
    # and replacing the older one would have deleted the newer one's file.
    fb_path = (f"drivers/{user_id}/face_check_"
               f"{int(_time.time() * 1000)}_{secrets.token_hex(3)}.jpg")
    return await asyncio.to_thread(
        firestore_sync.upload_to_firebase_storage, data, fb_path, "image/jpeg")


async def _store_face_check(user_id: int, raw: bytes) -> None:
    """The auto-approved selfie's record, after the answer: the informational
    row dispatch sees in the person file, replacing the older ones. A failed
    upload keeps the stamp (the driver is already connected) and is logged."""
    try:
        fb_url = await _upload_face_check(user_id, raw)
        if not fb_url:
            logging.warning("[FaceCheck] storage upload failed for driver %d — "
                            "stamp kept, no photo on file", user_id)
            return
        async with SessionLocal() as db:
            doc = Document(user_id=user_id, doc_type="selfie_check",
                           status="approved", file_path=fb_url)
            db.add(doc)
            await db.flush()
            stale = await _drop_older_selfies(db, user_id, keep_id=doc.id)
            await db.commit()
        _delete_selfie_files(user_id, stale, keep=fb_url)
    except Exception:
        logging.exception("[FaceCheck] storing the selfie failed for driver %d",
                          user_id)


async def _drop_older_selfies(db: AsyncSession, user_id: int, keep_id: int) -> list[str]:
    """ONE selfie per driver — the newest replaces the rest (owner spec
    2026-10-31: "que no se guarden, que se reemplace con la última que se
    tomó"; Fabio's person file had piled up a card per day). Deletes the
    older selfie_check rows in this transaction and returns their file
    URLs, so the storage objects go once the commit lands."""
    rows = (await db.execute(select(Document).where(
        Document.user_id == user_id,
        Document.doc_type == "selfie_check",
        Document.id != keep_id,
    ))).scalars().all()
    urls = [r.file_path for r in rows if r.file_path]
    for r in rows:
        await db.delete(r)
    return urls


def _delete_selfie_files(user_id: int, urls: list[str], keep: str = "") -> None:
    """Best-effort storage cleanup, off the request. Only this driver's own
    face_check objects are ever touched — the path is checked, not trusted."""
    from urllib.parse import urlparse
    prefix = f"drivers/{user_id}/face_check_"
    paths = []
    for u in urls:
        if u == keep:
            continue  # never the file the newest selfie points at
        # Public URL = https://storage.googleapis.com/<bucket>/<path>; the
        # object path starts at the driver's own prefix.
        url_path = urlparse(u).path
        i = url_path.find(prefix)
        if i >= 0:
            paths.append(url_path[i:])
    if not paths:
        return

    def _run():
        for path in paths:
            firestore_sync.delete_from_firebase_storage(path)

    try:
        asyncio.get_running_loop().run_in_executor(None, _run)
    except RuntimeError:
        _run()


@router.post("/drivers/vehicle/plate", dependencies=[Depends(_verify_api_key)])
async def change_license_plate(
    request: Request,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Change one vehicle's plate and invalidate only its registration."""
    if user.role != "driver":
        raise HTTPException(403, "Only drivers have a plate")

    body = await request.json()
    plate = (body.get("plate") or "").strip().upper()
    confirm = (body.get("confirm_plate") or "").strip().upper()
    state = (body.get("state") or "").strip().upper()[:2]

    if not plate:
        raise HTTPException(400, "License plate is required")
    if len(plate) > 15:
        raise HTTPException(400, "That plate is too long")
    if not re.fullmatch(r"[A-Z0-9][A-Z0-9 \-]{0,14}", plate):
        raise HTTPException(400, "That does not look like a license plate")
    if confirm and confirm != plate:
        raise HTTPException(400, "The two plate numbers do not match")

    vehicle_id = body.get("vehicle_id")
    if vehicle_id is not None:
        if isinstance(vehicle_id, bool) or not isinstance(vehicle_id, int):
            raise HTTPException(400, "vehicle_id must be an integer")
        result = await db.execute(select(Vehicle).where(
            Vehicle.id == vehicle_id,
            Vehicle.user_id == user.id,
            Vehicle.archived_at.is_(None),
        ))
        vehicle = result.scalar_one_or_none()
    else:
        vehicle = await _get_active_vehicle(db, user.id)
    if not vehicle:
        raise HTTPException(404, "No vehicle on file")

    old_plate = (vehicle.plate or "").strip().upper()
    unchanged = plate == old_plate and (not state or state == (vehicle.plate_state or ""))

    vehicle.plate = plate
    if state:
        vehicle.plate_state = state

    if not unchanged:
        vehicle.plate_pending_review = True
        vehicle.plate_changed_at = utc_now()
        vehicle.registration_valid = False

        doc_r = await db.execute(
            select(Document).where(
                Document.user_id == user.id,
                Document.doc_type == "registration",
                Document.vehicle_id == vehicle.id,
            )
        )
        for doc in doc_r.scalars().all():
            doc.status = "rejected"
            doc.rejection_reason = "License plate changed — upload the new registration"

        if vehicle.is_active:
            user.is_online = False

    await db.commit()
    await db.refresh(vehicle)

    if not unchanged:
        logging.info(
            "[Plate] driver %s vehicle %s: %s -> %s (%s), registration invalidated",
            user.id, vehicle.id, old_plate or "(none)", plate, state or "??",
        )
        try:
            if user.fcm_token:
                await _send_fcm_push_async(
                    user.fcm_token,
                    title="Sube tu nuevo registro",
                    body="Tu placa cambió, así que necesitamos un registro que "
                         "coincida con ella antes de que puedas conectarte.",
                    title_en="Upload your new registration",
                    body_en="Your plate changed, so we need a registration that "
                            "matches it before you can go online.",
                    locale=user_lang(user),
                    data={"type": "plate_changed"},
                )
        except Exception:
            pass

    return {
        "vehicle": _vehicle_dict(vehicle),
        "plate_changed": not unchanged,
        "registration_required": not unchanged,
    }


@router.get("/drivers/vehicle", dependencies=[Depends(_verify_api_key)])
async def get_vehicle(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    # The ACTIVE vehicle is the one dispatch and the rider see. A driver with
    # several cars still has exactly one active at a time.
    v = await _get_active_vehicle(db, user.id)
    if not v:
        return {"vehicle": None}
    return {"vehicle": _vehicle_dict(v)}

@router.post("/drivers/vehicle", dependencies=[Depends(_verify_api_key)])
async def create_or_update_vehicle(body: VehicleIn, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    # Compatibility shim: this endpoint updates the ACTIVE vehicle, or creates
    # the first one if the driver has none. New vehicles are added through
    # POST /drivers/vehicles.
    # The 2018 floor rides here too (user spec 2026-10-15) — an update must
    # not write a pre-2018 year any more than a create may.
    if body.year is not None and body.year < 2018:
        raise HTTPException(400, "Vehicle year must be 2018 or newer")
    v = await _get_active_vehicle(db, user.id)
    created = v is None
    update_data = body.model_dump(exclude_unset=True)
    if v:
        for k, val in update_data.items():
            setattr(v, k, val)
    else:
        v = Vehicle(
            user_id=user.id,
            make=body.make or "",
            model=body.model or "",
            year=body.year or 2020,
            color=body.color,
            plate=body.plate or "",
            vin=body.vin,
            vehicle_type="comfort",  # will be auto-classified below
            is_active=False,
            approval_status="pending",
            doors=body.doors,
            seatbelts=body.seatbelts,
        )
        db.add(v)

    # The tier is the car. A driver cannot set it, and this endpoint
    # ignores whatever vehicle_type the client sent.
    make = v.make or body.make or ""
    model = v.model or body.model or ""
    year = v.year or body.year or 0
    v.vehicle_type = _classify_vehicle_tier(make, model, year)

    await db.commit()
    await db.refresh(v)
    if created:
        from services.vehicle_eligibility import notify_vehicle_added
        await notify_vehicle_added(user, v)
    logging.info("[Vehicle] Driver %s: %s %s %s → tier=%s", user.id, make, model, year, v.vehicle_type)
    return {"vehicle": _vehicle_dict(v)}


# A trip the driver is physically working right now. Same list the wait
# estimate uses (not trips.py's _ACTIVE_TRIP_STATUSES, which includes
# `requested` and scheduled claims). While one of these is open the active
# vehicle is frozen — see use_vehicle.
_VEHICLE_SWITCH_BUSY_STATUSES = (
    "accepted", "driver_en_route", "driver_arriving", "arrived",
    "driver_arrived", "in_trip", "in_progress", "rider_onboard",
    "on_trip", "en_route_to_pickup",
)


async def _get_active_vehicle(db: AsyncSession, user_id: int) -> Vehicle | None:
    """The driver's selected vehicle, tolerant of legacy duplicate flags."""
    result = await db.execute(
        select(Vehicle).where(
            Vehicle.user_id == user_id,
            Vehicle.is_active == True,
            Vehicle.archived_at.is_(None),
        ).order_by(Vehicle.created_at.asc(), Vehicle.id.asc())
    )
    return result.scalars().first()


@router.get("/drivers/vehicles", dependencies=[Depends(_verify_api_key)])
async def list_vehicles(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Unarchived vehicles with their real per-car document state."""
    result = await db.execute(
        select(Vehicle)
        .where(Vehicle.user_id == user.id, Vehicle.archived_at.is_(None))
        .order_by(Vehicle.created_at.asc())
    )
    vehicles = result.scalars().all()
    from services.vehicle_eligibility import vehicle_document_status
    single_vehicle = len(vehicles) <= 1
    payload = []
    for vehicle in vehicles:
        data = _vehicle_dict(vehicle)
        status = await vehicle_document_status(
            db, user, vehicle, single_vehicle)
        data["missing_vehicle_docs"] = status["missing_vehicle_docs"]
        data["pending_vehicle_docs"] = status["pending_vehicle_docs"]
        data["documents_approved"] = status["documents_approved"]
        data["plate_pending_review"] = bool(
            vehicle.plate_pending_review
            and "registration" not in status["approved_document_types"]
        )
        payload.append(data)
    return {"vehicles": payload}


@router.post("/drivers/vehicles", dependencies=[Depends(_verify_api_key)])
async def add_vehicle(body: VehicleIn, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Add a NEW vehicle, pending and inactive until fully approved."""
    if body.year is not None and body.year < 2018:
        raise HTTPException(400, "Vehicle year must be 2018 or newer")

    vehicle = Vehicle(
        user_id=user.id,
        make=body.make or "",
        model=body.model or "",
        year=body.year or 2020,
        color=body.color,
        plate=body.plate or "",
        vin=body.vin,
        vehicle_type=_classify_vehicle_tier(body.make or "", body.model or "", body.year or 0),
        is_active=False,
        approval_status="pending",
        doors=body.doors,
        seatbelts=body.seatbelts,
    )
    db.add(vehicle)
    await db.commit()
    await db.refresh(vehicle)
    from services.vehicle_eligibility import notify_vehicle_added
    await notify_vehicle_added(user, vehicle)
    logging.info("[Vehicle] Driver %s added vehicle %s: %s %s %s → tier=%s",
                 user.id, vehicle.id, vehicle.make, vehicle.model, vehicle.year, vehicle.vehicle_type)
    return {"vehicle": _vehicle_dict(vehicle)}


@router.post("/drivers/vehicles/{vehicle_id}/use", dependencies=[Depends(_verify_api_key)])
async def use_vehicle(vehicle_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Activate only an approved, documented, unarchived vehicle."""
    result = await db.execute(
        select(Vehicle).where(
            Vehicle.id == vehicle_id,
            Vehicle.user_id == user.id,
            Vehicle.archived_at.is_(None),
        )
    )
    vehicle = result.scalar_one_or_none()
    if not vehicle:
        raise HTTPException(404, "Vehicle not found")
    count_r = await db.execute(
        select(func.count()).select_from(Vehicle).where(
            Vehicle.user_id == user.id,
            Vehicle.archived_at.is_(None),
        )
    )
    single_vehicle = (count_r.scalar() or 0) <= 1
    from services.vehicle_eligibility import vehicle_is_selectable
    if not await vehicle_is_selectable(db, user, vehicle, single_vehicle):
        if (vehicle.approval_status or "").lower() != "approved":
            raise HTTPException(400, "Vehicle is not approved yet")
        raise HTTPException(400, "Vehicle documents are not approved yet")

    if vehicle.is_active:
        # Already the car on the road — nothing to flip, nothing to refuse.
        return {"vehicle": _vehicle_dict(vehicle)}

    # The rider's tracking screen re-reads the driver's ACTIVE vehicle on
    # every resume/poll (GET /trips/active, GET /trips/{id}). Switching
    # cars mid-ride would change the plate the rider is looking for at
    # the curb, so the swap waits until the current trip is over.
    busy = await db.scalar(
        select(func.count()).select_from(Trip).where(
            Trip.driver_id == user.id,
            Trip.status.in_(_VEHICLE_SWITCH_BUSY_STATUSES),
            Trip.created_at >= utc_now() - timedelta(hours=6),
        )
    )
    if busy:
        raise HTTPException(409, "vehicle_switch_blocked_on_trip")

    await db.execute(
        update(Vehicle)
        .where(Vehicle.user_id == user.id, Vehicle.archived_at.is_(None))
        .values(is_active=False)
    )
    vehicle.is_active = True
    await db.commit()
    await db.refresh(vehicle)
    logging.info("[Vehicle] Driver %s switched active vehicle to %s (tier=%s)",
                 user.id, vehicle_id, vehicle.vehicle_type)
    return {"vehicle": _vehicle_dict(vehicle)}


@router.delete("/drivers/vehicles/{vehicle_id}", dependencies=[Depends(_verify_api_key)])
async def delete_vehicle(vehicle_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Archive a vehicle and keep its documents; never hard-delete history."""
    result = await db.execute(
        select(Vehicle).where(
            Vehicle.id == vehicle_id,
            Vehicle.user_id == user.id,
            Vehicle.archived_at.is_(None),
        )
    )
    vehicle = result.scalar_one_or_none()
    if not vehicle:
        raise HTTPException(404, "Vehicle not found")
    was_active = bool(vehicle.is_active)
    vehicle.archived_at = datetime.now(timezone.utc)
    vehicle.is_active = False
    await db.commit()

    replacement = None
    if was_active:
        result = await db.execute(
            select(Vehicle).where(
                Vehicle.user_id == user.id,
                Vehicle.archived_at.is_(None),
                Vehicle.approval_status == "approved",
            ).order_by(Vehicle.created_at.asc())
        )
        candidates = result.scalars().all()
        remaining_count = await db.scalar(
            select(func.count()).select_from(Vehicle).where(
                Vehicle.user_id == user.id,
                Vehicle.archived_at.is_(None),
            )
        ) or 0
        single_vehicle = remaining_count <= 1
        from services.vehicle_eligibility import vehicle_document_status
        for candidate in candidates:
            status = await vehicle_document_status(
                db, user, candidate, single_vehicle)
            if status["documents_approved"]:
                replacement = candidate
                break
        if replacement:
            replacement.is_active = True
            await db.commit()
        else:
            user.is_online = False
            user.online_since = None
            _driver_locations.pop(user.id, None)
            from routers.dispatch import expire_pending_offers_for_driver
            await expire_pending_offers_for_driver(
                db, user.id, "vehicle archived without eligible replacement")
            await db.commit()
    logging.info("[Vehicle] Driver %s archived vehicle %s", user.id, vehicle_id)
    return {
        "archived": True,
        "replacement_vehicle_id": replacement.id if replacement else None,
    }


async def _resolve_doc_vehicle(
    db: AsyncSession, user_id: int, vehicle_id: Optional[int]
) -> int:
    """Attach a vehicle document without ever guessing between cars."""
    if vehicle_id is not None:
        result = await db.execute(
            select(Vehicle).where(
                Vehicle.id == vehicle_id,
                Vehicle.user_id == user_id,
                Vehicle.archived_at.is_(None),
            )
        )
        if not result.scalar_one_or_none():
            raise HTTPException(404, "Vehicle not found")
        return vehicle_id
    result = await db.execute(
        select(Vehicle).where(
            Vehicle.user_id == user_id,
            Vehicle.archived_at.is_(None),
        ).order_by(Vehicle.created_at.asc(), Vehicle.id.asc())
    )
    vehicles = result.scalars().all()
    if not vehicles:
        raise HTTPException(400, "Add your vehicle first, then upload this document")
    if len(vehicles) > 1:
        raise HTTPException(400, "vehicle_id is required for this document type")
    return vehicles[0].id


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  DOCUMENT  ENDPOINTS
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

@router.get("/drivers/documents", dependencies=[Depends(_verify_api_key)])
async def get_documents(
    vehicle_id: Optional[int] = Query(None),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    query = select(Document).where(Document.user_id == user.id)
    if vehicle_id is not None:
        query = query.where(Document.vehicle_id == vehicle_id)
    query = query.order_by(Document.created_at.desc())
    result = await db.execute(query)
    docs = result.scalars().all()
    return [_doc_dict(d) for d in docs]

@router.post("/drivers/documents", dependencies=[Depends(_verify_api_key)])
async def upload_document(request: Request, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    body = await request.json()
    doc_type = body.get("doc_type", "")
    _sanitize_string(doc_type)
    allowed_types = {"drivers_license", "insurance", "registration", "background_check", "vehicle_inspection", "profile_photo"}
    if doc_type not in allowed_types:
        raise HTTPException(400, f"Invalid document type. Allowed: {', '.join(allowed_types)}")

    # Vehicle-level docs carry their car. Driver-level docs stay NULL;
    # only the single-vehicle onboarding flow may omit vehicle_id.
    vehicle_id = body.get("vehicle_id")
    vehicle_level = {"insurance", "registration", "vehicle_inspection"}
    if doc_type in vehicle_level:
        vehicle_id = await _resolve_doc_vehicle(db, user.id, vehicle_id)
    else:
        vehicle_id = None

    # Save base64 photo if provided
    file_path = None
    photo_b64 = body.get("photo")
    if photo_b64:
        if not isinstance(photo_b64, str) or len(photo_b64) > 14 * 1024 * 1024:
            raise HTTPException(413, "Document too large (max 4MB photo, 10MB PDF)")
        try:
            decoded = base64.b64decode(photo_b64, validate=True)
        except Exception:
            raise HTTPException(400, "Invalid base64 data")
        if len(decoded) > (10 if decoded[:4] == b'%PDF' else 4) * 1024 * 1024:
            raise HTTPException(413, "Document too large (max 4MB photo, 10MB PDF)")
        # Validate magic bytes
        if decoded[:2] == b'\xff\xd8':
            ext, ct = "jpg", "image/jpeg"
        elif decoded[:8] == b'\x89PNG\r\n\x1a\n':
            ext, ct = "png", "image/png"
        elif decoded[:4] == b'%PDF':
            ext, ct = "pdf", "application/pdf"
        else:
            raise HTTPException(400, "Unsupported format (JPEG, PNG, PDF only)")
        if ct.startswith("image/"):
            validate_image_bytes(decoded)
        fname = f"doc_{user.id}_{doc_type}_{int(time.time())}.{ext}"
        # Upload to Firebase Storage (persistent)
        fb_url = None
        if _HAS_FIRESTORE and firestore_sync:
            fb_path = f"documents/user_{user.id}/{fname}"
            fb_url = firestore_sync.upload_to_firebase_storage(decoded, fb_path, ct)
        if fb_url:
            file_path = fb_url
        else:
            raise HTTPException(503, "Document storage unavailable. Please try again later.")

    # Check if doc of this type already exists ï¿½ update it
    query = select(Document).where(
        and_(Document.user_id == user.id, Document.doc_type == doc_type)
    )
    if vehicle_id is not None:
        query = query.where(Document.vehicle_id == vehicle_id)
    else:
        query = query.where(Document.vehicle_id == None)
    result = await db.execute(query)
    existing = result.scalar_one_or_none()
    if existing:
        existing.status = "pending"
        existing.file_path = file_path or existing.file_path
        existing.doc_number = body.get("doc_number", existing.doc_number)
        if body.get("expiry_date"):
            existing.expiry_date = datetime.fromisoformat(body["expiry_date"])
        existing.rejection_reason = None
        # New photo ⇒ the old AI suggestion belongs to the old photo
        # (2026-10-20 self-review); the reader re-fills it if readable.
        existing.expiry_suggested_at = None
        existing.updated_at = datetime.now(timezone.utc)
        doc = existing
    else:
        doc = Document(
            user_id=user.id,
            vehicle_id=vehicle_id,
            doc_type=doc_type,
            status="pending",
            file_path=file_path,
            doc_number=body.get("doc_number"),
            expiry_date=datetime.fromisoformat(body["expiry_date"]) if body.get("expiry_date") else None,
        )
        db.add(doc)
    await db.commit()
    await db.refresh(doc)
    # Same panel sync as the multipart path (see _store_driver_document).
    if _HAS_FIRESTORE and firestore_sync and doc.file_path:
        firestore_sync.sync_verification_doc_url(
            user.id, doc_type, doc.file_path, vehicle_id=doc.vehicle_id)
    # AI expiry suggestion (2026-10-20, user-approved design) — background,
    # suggestion-only; the operator confirms the real expiry_date.
    from utils.helpers import _safe_create_task
    from services.doc_expiry_reader import read_and_suggest
    _safe_create_task(read_and_suggest(doc.id, doc.file_path, doc_type),
                      name=f"doc_expiry_ai_{doc.id}")
    return _doc_dict(doc)

async def _store_driver_document(
    db: AsyncSession,
    user: User,
    doc_type: str,
    data: bytes,
    vehicle_id: Optional[int] = None,
    side: str = "front",
) -> Document:
    """Validate document bytes, store them, and upsert the driver's Document
    row (status pending — a re-upload clears a previous rejection).

    Shared pipeline: /drivers/documents/upload calls it, and so does the
    support-chat filing flow (a driver who sends a document photo to support
    gets it onto their profile through the exact same path). Raises
    HTTPException on invalid data, like the endpoint always did.
    """
    # PDFs (insurer's policy) up to 10 MB; photos stay at 4 MB.
    if len(data) > (10 if data[:4] == b'%PDF' else 4) * 1024 * 1024:
        raise HTTPException(413, "Document too large (max 4MB photo, 10MB PDF)")

    # Validate magic bytes
    jpeg_sig = bytes([0xFF, 0xD8])
    png_sig = bytes([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    if data[:2] == jpeg_sig:
        ext, ct = "jpg", "image/jpeg"
    elif data[:8] == png_sig:
        ext, ct = "png", "image/png"
    elif data[:4] == b'%PDF':
        ext, ct = "pdf", "application/pdf"
    else:
        raise HTTPException(400, "Unsupported format (JPEG, PNG, PDF only)")
    if ct.startswith("image/"):
        validate_image_bytes(data)

    # Vehicle-level docs carry their car; driver-level docs stay NULL.
    # The resolver accepts an omitted id only for a single-vehicle driver.
    vehicle_level = {"insurance", "registration", "vehicle_inspection"}
    if doc_type in vehicle_level:
        vehicle_id = await _resolve_doc_vehicle(db, user.id, vehicle_id)
    else:
        vehicle_id = None

    fname = f"doc_{user.id}_{doc_type}_{int(time.time())}.{ext}"
    file_path = None

    # Upload to Firebase Storage (persistent), fallback to local
    fb_url = None
    if _HAS_FIRESTORE and firestore_sync:
        fb_path = f"documents/user_{user.id}/{fname}"
        fb_url = firestore_sync.upload_to_firebase_storage(data, fb_path, ct)
    if fb_url:
        file_path = fb_url
    else:
        raise HTTPException(503, "Document storage unavailable. Please try again later.")

    # Upsert document record
    query = select(Document).where(and_(Document.user_id == user.id, Document.doc_type == doc_type))
    if vehicle_id is not None:
        query = query.where(Document.vehicle_id == vehicle_id)
    else:
        query = query.where(Document.vehicle_id == None)
    result = await db.execute(query)
    existing = result.scalar_one_or_none()
    if existing:
        existing.status = "pending"
        existing.file_path = file_path or existing.file_path
        existing.rejection_reason = None
        # New photo ⇒ the old AI suggestion describes a photo that no longer
        # exists; the reader re-fills it if the new photo is readable
        # (2026-10-20 self-review).
        existing.expiry_suggested_at = None
        existing.updated_at = datetime.now(timezone.utc)
        doc = existing
    else:
        doc = Document(
            user_id=user.id,
            vehicle_id=vehicle_id,
            doc_type=doc_type,
            status="pending",
            file_path=file_path,
        )
        db.add(doc)
    # The onboarding license item reads the user columns, not Document rows
    # (auth.py verification flow) — mirror the URL so a license uploaded here
    # moves the To-do item too. `side` picks the face.
    if doc_type == "drivers_license" and file_path:
        if side == "back":
            user.license_back_url = file_path
        else:
            user.license_front_url = file_path
    await db.commit()
    await db.refresh(doc)
    # The review panel reads the verifications Firestore doc, which only
    # /auth/verify-request syncs — merge the photo URL here too or docs
    # uploaded from the onboarding to-do hub never reach the panel.
    if _HAS_FIRESTORE and firestore_sync and doc.file_path:
        firestore_sync.sync_verification_doc_url(
            user.id, doc_type, doc.file_path, side=side,
            vehicle_id=doc.vehicle_id)
    # AI expiry suggestion (2026-10-20, user-approved design: "la IA lee,
    # yo confirmo en dispatch"): the vision reader writes ONLY a suggestion
    # in the background — reminders and suspension wait for the operator's
    # confirmed expiry_date.
    from utils.helpers import _safe_create_task
    from services.doc_expiry_reader import read_and_suggest
    _safe_create_task(read_and_suggest(doc.id, doc.file_path, doc_type),
                      name=f"doc_expiry_ai_{doc.id}")
    return doc


@router.post("/drivers/documents/upload", dependencies=[Depends(_verify_api_key)])
async def upload_document_multipart(
    doc_type: str = Form(...),
    vehicle_id: Optional[int] = Form(None),
    file: UploadFile = File(...),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Upload a vehicle document via multipart form (more reliable than base64)."""
    _sanitize_string(doc_type)
    allowed_types = {"drivers_license", "insurance", "registration", "background_check", "vehicle_inspection", "profile_photo"}
    if doc_type not in allowed_types:
        raise HTTPException(400, f"Invalid document type. Allowed: {', '.join(allowed_types)}")

    data = await file.read()
    doc = await _store_driver_document(db, user, doc_type, data, vehicle_id=vehicle_id)
    return _doc_dict(doc)


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  CHECKR  BACKGROUND  CHECK  ENDPOINTS
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

@router.post("/drivers/{driver_id}/background-check", dependencies=[Depends(_verify_api_key)])
async def initiate_background_check(
    driver_id: int,
    request: Request,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Start a Checkr background check for a driver."""
    if user.id != driver_id and user.role != "admin":
        raise HTTPException(403, "Not authorized")
    result = await db.execute(select(User).where(User.id == driver_id))
    driver = result.scalar_one_or_none()
    if not driver:
        raise HTTPException(404, "Driver not found")
    if driver.role != "driver":
        raise HTTPException(400, "User is not a driver")
    if driver.background_check_status in ("pending", "processing", "clear"):
        return {"status": driver.background_check_status, "message": "Background check already initiated"}

    body = await request.json()
    email = driver.email
    first_name = body.get("first_name", driver.first_name or "")
    last_name = body.get("last_name", driver.last_name or "")
    dob = body.get("dob")  # YYYY-MM-DD
    ssn_last4 = body.get("ssn_last4")
    license_number = body.get("license_number")
    license_state = body.get("license_state")

    if not dob:
        raise HTTPException(400, "Date of birth is required")

    # Enforce minimum driver age (21+) before creating a Checkr candidate
    try:
        validate_driver_minimum_age(dob)
    except ValueError as ve:
        raise HTTPException(400, str(ve))

    from services.checkr_service import checkr
    # Create candidate
    candidate = await checkr.create_candidate(
        email=email,
        first_name=first_name,
        last_name=last_name,
        dob=dob,
    )
    if not candidate:
        raise HTTPException(502, "Failed to create Checkr candidate")

    candidate_id = candidate.get("id")
    driver.checkr_candidate_id = candidate_id

    # Create invitation (triggers the background check)
    invitation = await checkr.create_invitation(candidate_id=candidate_id)
    if not invitation:
        raise HTTPException(502, "Failed to create Checkr invitation")

    driver.background_check_status = "pending"
    # The licence the driver just typed also goes on their Waybill
    # (services/driver_waybill.py); a malformed one is simply not kept.
    if license_number and license_state:
        from services import driver_waybill
        try:
            await driver_waybill.set_license(db, driver.id, license_number, license_state)
        except driver_waybill.LicenseError:
            logging.info("[Waybill] driver %s typed an unusable licence", driver.id)
    await db.commit()
    await db.refresh(driver)

    return {
        "status": "pending",
        "candidate_id": candidate_id,
        "invitation_url": invitation.get("invitation_url"),
        "message": "Background check initiated",
    }


@router.get("/drivers/{driver_id}/background-check/status", dependencies=[Depends(_verify_api_key)])
async def get_background_check_status(
    driver_id: int,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Get the current background check status for a driver."""
    if user.id != driver_id and user.role != "admin":
        raise HTTPException(403, "Not authorized")
    result = await db.execute(select(User).where(User.id == driver_id))
    driver = result.scalar_one_or_none()
    if not driver:
        raise HTTPException(404, "Driver not found")
    return {
        "status": driver.background_check_status or "none",
        "completed_at": driver.background_check_completed_at.isoformat() if driver.background_check_completed_at else None,
        "candidate_id": driver.checkr_candidate_id,
        "report_id": driver.checkr_report_id,
    }


# Convenience routes (use current user's ID)
@router.post("/drivers/background-check", dependencies=[Depends(_verify_api_key)])
async def initiate_background_check_self(
    request: Request,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Convenience: initiate background check for the current user."""
    return await initiate_background_check(user.id, request, user, db)


@router.get("/drivers/background-check/status", dependencies=[Depends(_verify_api_key)])
async def get_background_check_status_self(
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Convenience: get background check status for the current user."""
    return await get_background_check_status(user.id, user, db)


def _record_background_check_result(driver, completed_at: datetime):
    """Record a completed background check and schedule the next re-check.

    Sets the recurring 3-year cadence promised in
    docs/background_check_disclosure_authorization.md §1.
    """
    from background_recheck_agent import compute_next_due
    driver.last_background_check_at = completed_at
    driver.next_background_check_due_at = compute_next_due(completed_at)


async def _restore_recheck_suspension(driver):
    """Restore platform access after a clear re-check, but only when the
    suspension was caused by the overdue re-check itself (so suspensions
    for other reasons, e.g. expired documents, are untouched)."""
    if not driver.background_recheck_suspended:
        return
    driver.background_recheck_suspended = False
    driver.status = "active"
    logging.info(
        "[BGRecheck] Driver %s reinstated after clear background re-check",
        driver.id,
    )
    try:
        if _HAS_FIRESTORE and firestore_sync:
            firestore_sync._db.collection("drivers").document(
                f"sql_{driver.id}"
            ).update({
                "status": "active",
                "suspended_reason": None,
            })
    except Exception as e:
        logging.warning("[BGRecheck] Firestore restore sync failed for #%s: %s", driver.id, e)


async def _send_pre_adverse_notice(driver, report_id: str):
    """FCRA minimal hook for reports requiring adverse-action review.

    Notifies the driver and alerts ops. The formal FCRA pre-adverse action
    package (pre-adverse letter + copy of the report + CFPB "Summary of Your
    Rights") remains a MANUAL OPS STEP — see docs/fcra_screening_process.md
    §3 and its Appendix blocker #3 (Summary of Rights delivery is not yet
    automated anywhere).
    """
    try:
        if driver.fcm_token:
            from services.fcm_service import _send_fcm_push
            _send_fcm_push(
                driver.fcm_token,
                title="📋 Actualización sobre tu verificación de antecedentes",
                body=(
                    "Tu verificación de antecedentes requiere revisión. "
                    "Si resulta en una decisión adversa, recibirás un aviso "
                    "previo con una copia del reporte y tus derechos (FCRA)."
                ),
                title_en="📋 Update on your background check",
                body_en=(
                    "Your background check requires review. If it results "
                    "in an adverse decision, you will receive a pre-adverse "
                    "notice with a copy of the report and your rights (FCRA)."
                ),
                locale=user_lang(driver),
                data={
                    "type": "background_check_pre_adverse",
                    "driver_id": str(driver.id),
                    "report_id": report_id or "",
                },
            )
    except Exception as e:
        logging.warning("[FCRA] Pre-adverse push failed for #%s: %s", driver.id, e)
    try:
        from services.admin_alerts import send_alert, HIGH
        await send_alert(
            alert_type="fcra_pre_adverse",
            title=f"FCRA pre-adverse review — Driver #{driver.id}",
            message=(
                f"Checkr report {report_id} returned 'consider' for "
                f"{driver.first_name} {driver.last_name}. MANUAL OPS STEP: "
                "send the pre-adverse action notice with a copy of the report "
                "and the CFPB Summary of Rights, allow reasonable time to "
                "dispute, then issue a final adverse action notice if "
                "proceeding (docs/fcra_screening_process.md §3-4)."
            ),
            severity=HIGH,
            data={"driver_id": driver.id, "report_id": report_id},
        )
    except Exception as e:
        logging.warning("[FCRA] Pre-adverse admin alert failed: %s", e)


@router.post("/webhooks/checkr")
async def checkr_webhook(request: Request, db: AsyncSession = Depends(get_db)):
    """Handle Checkr webhook events (report.completed, invitation.completed, etc.)."""
    body_bytes = await request.body()
    signature = request.headers.get("x-checkr-signature", "")
    webhook_secret = os.environ.get("CHECKR_WEBHOOK_SECRET", "")
    if webhook_secret:
        expected = hmac.new(
            webhook_secret.encode(), body_bytes, hashlib.sha256
        ).hexdigest()
        if not hmac.compare_digest(signature, expected):
            _security_audit_log("CHECKR_WEBHOOK_INVALID_SIG", "checkr", "signature mismatch")
            raise HTTPException(401, "Invalid signature")

    try:
        payload = json.loads(body_bytes)
    except Exception:
        raise HTTPException(400, "Invalid JSON")

    event_type = payload.get("type", "")
    data = payload.get("data", {}).get("object", {})
    candidate_id = data.get("candidate_id") or data.get("id")

    if not candidate_id:
        return {"ok": True, "message": "No candidate_id, skipped"}

    # Find driver by checkr_candidate_id
    result = await db.execute(select(User).where(User.checkr_candidate_id == candidate_id))
    driver = result.scalar_one_or_none()
    if not driver:
        logging.warning(f"Checkr webhook: no driver for candidate {candidate_id}")
        return {"ok": True, "message": "Driver not found, skipped"}

    if event_type == "report.completed":
        report_id = data.get("id")
        status = data.get("status", "")  # clear, consider
        now = datetime.now(timezone.utc)
        driver.checkr_report_id = report_id
        driver.background_check_completed_at = now
        _record_background_check_result(driver, now)
        if status == "clear":
            driver.background_check_status = "clear"
            # The driver hears about THIS document instantly. Account approval
            # is never automatic — even with every other document green, only
            # an explicit dispatch decision can approve the account.
            await _restore_recheck_suspension(driver)
        elif status == "consider":
            driver.background_check_status = "consider"
            await _send_pre_adverse_notice(driver, report_id)
        else:
            driver.background_check_status = status
        await db.commit()
        logging.info(f"Checkr report.completed: driver={driver.id} status={status}")
        # Background-check result email (2026-10-20, user spec "los 4"):
        # clear = approved, consider = under review. Fail-soft like the
        # push below — Checkr retries a 500, so nothing here may raise.
        if status in ("clear", "consider"):
            try:
                from services.driver_emails import send_background_check_email
                await send_background_check_email(driver, clear=(status == "clear"))
            except Exception as _mail_err:
                logging.warning(
                    "[Checkr] background-check email failed for driver %s: %s",
                    driver.id, _mail_err)
        if status == "clear":
            try:
                # Never a 500 to Checkr (they retry) — a push/aggregation
                # failure is logged, and the next document flip re-runs the
                # aggregation anyway.
                from services import driver_approval
                await driver_approval.notify_document_reviewed(
                    driver, "background", True)
                await driver_approval.recompute_driver_approval(db, driver)
            except Exception as e:
                logging.warning(
                    "Checkr clear post-actions failed for driver %s: %s",
                    driver.id, e)

    elif event_type == "invitation.completed":
        driver.background_check_status = "processing"
        await db.commit()
        logging.info(f"Checkr invitation.completed: driver={driver.id}")

    elif event_type == "report.upgraded":
        report_id = data.get("id")
        status = data.get("status", "")
        now = datetime.now(timezone.utc)
        driver.checkr_report_id = report_id
        _record_background_check_result(driver, now)
        if status == "clear":
            driver.background_check_status = "clear"
            await _restore_recheck_suspension(driver)
        elif status == "consider":
            driver.background_check_status = "consider"
            await _send_pre_adverse_notice(driver, report_id)
        driver.background_check_completed_at = now
        await db.commit()
        logging.info(f"Checkr report.upgraded: driver={driver.id} status={status}")
        if status == "clear":
            try:
                # Never a 500 to Checkr (they retry) — a push/aggregation
                # failure is logged, and the next document flip re-runs the
                # aggregation anyway.
                from services import driver_approval
                await driver_approval.notify_document_reviewed(
                    driver, "background", True)
                await driver_approval.recompute_driver_approval(db, driver)
            except Exception as e:
                logging.warning(
                    "Checkr clear post-actions failed for driver %s: %s",
                    driver.id, e)

    return {"ok": True}

# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  STRIPE CONNECT - Driver Payouts
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

@router.post("/drivers/stripe-connect/onboard", dependencies=[Depends(_verify_api_key)])
async def stripe_connect_onboard(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Create Stripe Connect account for driver to receive payouts."""
    if user.role != "driver":
        raise HTTPException(403, "Only drivers can onboard to Stripe Connect")
    
    if not _HAS_STRIPE:
        return {"account_link": "https://connect.stripe.com/mock", "mock": True}
    
    # Healed id — a stored id from the old platform account must not reach
    # AccountLink.create raw.
    account_id = await _usable_connect_id(_stripe_mod, user, db)
    
    account_link = _stripe_mod.AccountLink.create(
        account=account_id,
        refresh_url="cruiseapp://stripe-connect/refresh",
        return_url="cruiseapp://stripe-connect/complete",
        type="account_onboarding",
    )
    return {"account_link": account_link.url, "account_id": account_id}

@router.post("/drivers/payout/transfer", dependencies=[Depends(_verify_api_key)])
async def driver_payout_transfer(user: User = Depends(_get_current_user)):
    if user.role != "driver":
        raise HTTPException(403, "Only drivers can request payouts")
    raise HTTPException(
        410,
        "This payout endpoint was retired. Use /drivers/cashout, which claims "
        "the balance under a database lock and uses Stripe idempotency keys.",
    )

# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  DRIVER INCENTIVES & QUESTS
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

@router.get("/drivers/incentives", dependencies=[Depends(_verify_api_key)])
async def get_driver_incentives(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Get driver's active incentives and quests."""
    if user.role != "driver":
        raise HTTPException(403, "Only drivers can view incentives")
    result = await db.execute(select(DriverIncentive).where(DriverIncentive.driver_id == user.id, DriverIncentive.status.in_(["active", "completed"])).order_by(DriverIncentive.created_at.desc()))
    incentives = result.scalars().all()
    return [{"id": i.id, "type": i.incentive_type, "title": i.title, "description": i.description, "progress": f"{i.current_trips}/{i.target_trips}", "bonus_amount": i.bonus_amount, "status": i.status, "expires_at": i.expires_at.isoformat() if i.expires_at else None} for i in incentives]

@router.post("/drivers/incentives/{incentive_id}/claim", dependencies=[Depends(_verify_api_key)])
async def claim_incentive_bonus(incentive_id: int, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Claim completed incentive bonus."""
    result = await db.execute(select(DriverIncentive).where(DriverIncentive.id == incentive_id, DriverIncentive.driver_id == user.id))
    incentive = result.scalar_one_or_none()
    if not incentive:
        raise HTTPException(404, "Incentive not found")
    if incentive.status != "completed":
        raise HTTPException(400, "Incentive not yet completed")
    incentive.status = "claimed"
    user.pending_balance += incentive.bonus_amount
    user.total_earnings += incentive.bonus_amount
    await db.commit()
    return {"status": "claimed", "bonus_amount": incentive.bonus_amount, "new_balance": user.pending_balance}

@router.get("/drivers/demand-heatmap", dependencies=[Depends(_verify_api_key)])
async def get_driver_demand_heatmap(
    lat: float = Query(...),
    lng: float = Query(...),
    radius_km: float = Query(10.0),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Get demand heatmap for drivers showing high-demand pickup areas nearby.

    A rider's exact pickup never leaves the server (2026-11-05): it used to
    go out to anyone holding the app's API key. Signed-in drivers only, and
    each point is the centre of its ~400 m heat cell (services/rider_heat).
    """
    from services.rider_heat import cell_of
    if user.role not in ("driver", "admin"):
        raise HTTPException(403, "Driver access required")
    since = datetime.now(timezone.utc) - timedelta(minutes=30)
    result = await db.execute(
        select(Trip.pickup_lat, Trip.pickup_lng, func.count(Trip.id).label("cnt"))
        .where(Trip.status.in_(["requested", "driver_en_route"]), Trip.created_at >= since)
        .group_by(Trip.pickup_lat, Trip.pickup_lng)
    )
    cells: dict = {}
    for row in result.all():
        p_lat, p_lng, cnt = row
        if p_lat and p_lng and _haversine(lat, lng, p_lat, p_lng) <= radius_km:
            i, j, c_lat, c_lng = cell_of(p_lat, p_lng)
            cell = cells.setdefault((i, j), {"lat": round(c_lat, 5),
                                             "lng": round(c_lng, 5),
                                             "weight": 0})
            cell["weight"] += cnt
    points = list(cells.values())

    # Also include active surge zones
    surge_r = await db.execute(select(SurgeZone).where(SurgeZone.is_active == True, SurgeZone.surge_multiplier > 1.0))
    surge_zones = [
        {"lat": z.center_lat, "lng": z.center_lng, "radius_km": z.radius_km, "multiplier": z.surge_multiplier, "name": z.zone_name}
        for z in surge_r.scalars().all()
        if _haversine(lat, lng, z.center_lat, z.center_lng) <= radius_km + z.radius_km
    ]

    return {"demand_points": points, "surge_zones": surge_zones}

# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  BACKGROUND CHECK (CHECKR INTEGRATION)
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

CHECKR_API_KEY = os.getenv("CHECKR_API_KEY", "")
CHECKR_BASE_URL = os.getenv("CHECKR_BASE_URL", "https://api.checkr.com/v1")


@router.post("/drivers/background-check/webhook")
async def checkr_webhook(request: Request, db: AsyncSession = Depends(get_db)):
    """Handle Checkr webhook events for background check completion.
    Requires CHECKR_WEBHOOK_SECRET for signature verification."""
    body_bytes = await request.body()
    signature = request.headers.get("x-checkr-signature", "")
    webhook_secret = os.environ.get("CHECKR_WEBHOOK_SECRET", "")
    if webhook_secret:
        expected = hmac.new(
            webhook_secret.encode(), body_bytes, hashlib.sha256
        ).hexdigest()
        if not hmac.compare_digest(signature, expected):
            _security_audit_log("CHECKR_WEBHOOK_INVALID_SIG", "checkr", "signature mismatch")
            raise HTTPException(401, "Invalid signature")
    else:
        logging.warning("[BGCheck] CHECKR_WEBHOOK_SECRET not set — accepting webhook without verification")

    try:
        payload = json.loads(body_bytes)
    except Exception:
        raise HTTPException(400, "Invalid JSON")

    event_type = payload.get("type", "")
    data = payload.get("data", {}).get("object", {})

    logging.info("[BGCheck Webhook] Received: %s", event_type)

    if event_type in ("report.completed", "report.upgraded"):
        candidate_id = data.get("candidate_id", "")
        status = data.get("status", "")  # clear, consider, suspended
        result = data.get("result", "")

        # Map Checkr status to our verification
        if result == "clear" or status == "clear":
            ver_status = "approved"
        elif result in ("consider",) or status in ("consider",):
            ver_status = "pending"  # Manual review needed
        else:
            ver_status = "rejected"

        # Find user by email from candidate
        email = data.get("email")
        if email:
            user_r = await db.execute(
                select(User).where(User.email == email, User.role == "driver")
            )
            user = user_r.scalar_one_or_none()
            if user:
                user.verification_status = ver_status
                if ver_status == "approved":
                    user.is_verified = True
                    user.verified_at = datetime.now(timezone.utc)
                elif ver_status == "rejected":
                    user.verification_reason = f"Background check: {result}"
                await db.commit()
                logging.info("[BGCheck] Driver %s verification updated to %s", user.id, ver_status)

    return {"status": "ok"}




# ── Airport presence: the "1-5 Drivers" line of the airport map callouts ──
# (owner spec 2026-11-01). The driver app draws its airports from its own
# list (lib/data/us_airports_geo.dart) and sends the codes + coordinates it is
# showing, so the airport list lives in ONE place instead of being mirrored
# here. The server only counts: OTHER drivers online (is_online, heartbeat
# fresh within the same 15 min window dispatch uses) within 4 km of each
# airport. The app buckets the number ("1-5", "5-15", …) and asks at most
# once per local hour.
_AIRPORT_PRESENCE_RADIUS_KM = 4.0
_AIRPORT_PRESENCE_FRESH_MIN = 15
_AIRPORT_PRESENCE_MAX_AIRPORTS = 20
_AIRPORT_CODE_RE = re.compile(r"^[A-Z0-9]{3,4}$")


class _AirportPointIn(BaseModel):
    code: str = Field(..., max_length=8)
    lat: float
    lng: float


class _AirportPresenceIn(BaseModel):
    airports: List[_AirportPointIn] = Field(default_factory=list, max_length=50)


@router.post("/drivers/airport-presence", dependencies=[Depends(_verify_api_key)])
async def airport_presence(
    body: _AirportPresenceIn,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """How many OTHER drivers are online near each airport.

    Returns ``{"counts": {"BHM": 3, ...}, "radius_km": 4.0}`` — every valid
    code asked for is in ``counts`` (0 when nobody is there). Codes that are
    not 3-4 letters/digits and coordinates off the globe are dropped.
    """
    if user.role != "driver":
        raise HTTPException(status_code=403, detail="Drivers only")

    airports: list[tuple[str, float, float]] = []
    seen: set[str] = set()
    for a in body.airports:
        code = (a.code or "").strip().upper()
        if code in seen or not _AIRPORT_CODE_RE.match(code):
            continue
        if not (math.isfinite(a.lat) and math.isfinite(a.lng)):
            continue
        if not (-90.0 <= a.lat <= 90.0 and -180.0 <= a.lng <= 180.0):
            continue
        seen.add(code)
        airports.append((code, a.lat, a.lng))
        if len(airports) >= _AIRPORT_PRESENCE_MAX_AIRPORTS:
            break

    counts = {code: 0 for code, _, _ in airports}
    if not airports:
        return {"counts": counts, "radius_km": _AIRPORT_PRESENCE_RADIUS_KM}

    r = _AIRPORT_PRESENCE_RADIUS_KM
    boxes = []
    for _, lat, lng in airports:
        d_lat = r / 111.0
        d_lng = r / (111.0 * max(math.cos(math.radians(lat)), 0.01))
        boxes.append(and_(
            User.lat >= lat - d_lat, User.lat <= lat + d_lat,
            User.lng >= lng - d_lng, User.lng <= lng + d_lng,
        ))
    cutoff = utc_now() - timedelta(minutes=_AIRPORT_PRESENCE_FRESH_MIN)
    rows = (await db.execute(
        select(User.id, User.lat, User.lng).where(and_(
            User.role == "driver",
            User.is_online == True,  # noqa: E712 — SQL comparison
            User.id != user.id,
            User.lat.isnot(None),
            User.lng.isnot(None),
            User.last_active_at.isnot(None),
            User.last_active_at >= cutoff,
            or_(*boxes),
        ))
    )).all()
    for _id, d_lat, d_lng in rows:
        for code, a_lat, a_lng in airports:
            if _haversine(a_lat, a_lng, d_lat, d_lng) <= r:
                counts[code] += 1
    return {"counts": counts, "radius_km": r}
