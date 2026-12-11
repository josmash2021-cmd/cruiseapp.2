"""Cruise App — Helper functions: datetime, haversine, dict converters."""

import asyncio
import json
import logging
import math
import os
import re
import secrets
import time
import unicodedata
from datetime import date, datetime, timedelta, timezone
from functools import lru_cache


# ═══════════════════════════════════════════════════════
#  Safe asyncio.create_task wrapper
# ═══════════════════════════════════════════════════════

_tasks: set[asyncio.Task] = set()


def _safe_create_task(coro, name: str | None = None) -> asyncio.Task:
    """Wrap asyncio.create_task() with exception logging.

    Fire-and-forget tasks that raise exceptions are normally silently
    dropped. This wrapper logs the exception and removes the task
    reference so the set doesn't grow unbounded.
    """
    task = asyncio.create_task(coro, name=name)
    _tasks.add(task)

    def _on_done(t: asyncio.Task):
        _tasks.discard(t)
        if not t.cancelled() and (exc := t.exception()):
            logging.getLogger("cruise.safe_task").error(
                "Task %s failed: %s", t.get_name() or "unnamed", exc, exc_info=exc
            )

    task.add_done_callback(_on_done)
    return task

_PUBLIC_URL = os.getenv("PUBLIC_URL", "https://cruiseapp2-production.up.railway.app")

# ═══════════════════════════════════════════════════════
#  Ultra-fast user photo cache (prevents DB hits for photos)
# ═══════════════════════════════════════════════════════

_user_photo_cache: dict = {}  # user_id -> (photo_url, timestamp)
_PHOTO_CACHE_TTL = 30  # seconds — photos change rarely

def _get_cached_photo_url(user_id: int, photo_url: str | None) -> str | None:
    """Return cached photo URL if fresh, otherwise update cache."""
    if not photo_url:
        return photo_url
    now = time.monotonic()
    cached = _user_photo_cache.get(user_id)
    if cached and (now - cached[1]) < _PHOTO_CACHE_TTL:
        return cached[0]
    _user_photo_cache[user_id] = (photo_url, now)
    return photo_url

def _invalidate_photo_cache(user_id: int):
    """Invalidate photo cache when user updates their photo."""
    _user_photo_cache.pop(user_id, None)


def _abs_photo_url(url: str | None) -> str | None:
    """Convert a relative /photos/... path to a full https:// URL.
    Firebase Storage download URLs (https://firebasestorage.googleapis.com/...)
    are returned as-is. Returns None if url is None or empty."""
    if not url:
        return url
    if url.startswith('/'):
        return f"{_PUBLIC_URL}{url}"
    return url


# ═══════════════════════════════════════════════════════
#  Guest-booking aware rider display resolver
# ═══════════════════════════════════════════════════════

def _resolve_rider_display(trip, rider=None) -> tuple[str, str]:
    """Return (rider_name, rider_phone) for driver-facing payloads.

    Guest bookings from the Shopify widget set guest_first_name/guest_last_name
    on the Trip row but use a shared web@cruiseinride.com system user as rider_id.
    Guest fields take PRIORITY over the system user's profile so drivers see the
    real booker's name, not "Web Booking".
    """
    guest_first = (getattr(trip, "guest_first_name", None) or "").strip()
    guest_last = (getattr(trip, "guest_last_name", None) or "").strip()
    guest_phone = (getattr(trip, "guest_phone", None) or "").strip()

    if guest_first or guest_last or guest_phone:
        name = f"{guest_first} {guest_last}".strip() or "Guest Rider"
        return name, guest_phone

    if rider is not None:
        name = f"{getattr(rider, 'first_name', '') or ''} {getattr(rider, 'last_name', '') or ''}".strip() or "Rider"
        phone = getattr(rider, "phone", None) or ""
        return name, phone

    return "Rider", ""


# Nothing a rider or driver sees may say dispatch, an operator or admin did
# it (owner rule 2026-10-31). The rider app shows cancel_reason verbatim, so
# an operator-written reason that names them is stored as plain "cancelled".
_INTERNAL_REASON = re.compile(r"dispatch|despacho|operador|operator|admin", re.I)


def rider_safe_cancel_reason(reason: str | None) -> str:
    text = (reason or "").strip()
    if not text or _INTERNAL_REASON.search(text):
        return "cancelled"
    return text


def _driver_cancel_copy(trip, in_trip_full_fare=False) -> dict[str, str]:
    """Bilingual driver-facing cancellation text, with airport-specific copy."""
    if in_trip_full_fare:
        return {
            "title": "Viaje terminado",
            "body": "El pasajero terminó el viaje antes — se te paga la tarifa completa.",
            "title_en": "Trip ended",
            "body_en": "The rider ended the trip early — you are paid the full fare.",
        }
    # Only a pickup AT the airport can be "delayed at the airport" — a ride
    # TO the airport starts at home (2026-11-16).
    from services.airports import pickup_at_airport
    if pickup_at_airport(trip):
        return {
            "title": "Viaje cancelado",
            "body": "El pasajero tuvo un retraso en el aeropuerto y canceló su viaje.",
            "title_en": "Ride cancelled",
            "body_en": "The passenger was delayed at the airport and canceled their trip.",
        }
    return {
        "title": "Viaje cancelado",
        "body": "El pasajero canceló este viaje.",
        "title_en": "Ride cancelled",
        "body_en": "The rider cancelled this trip.",
    }


# ═══════════════════════════════════════════════════════
#  Rider ID name matching (OCR auto-verification)
# ═══════════════════════════════════════════════════════

def _strip_accents(text: str) -> str:
    normalized = unicodedata.normalize("NFKD", text or "")
    return "".join(c for c in normalized if not unicodedata.combining(c))


def _name_tokens(text: str) -> set:
    """Lowercase, strip accents and punctuation, split into tokens."""
    return set(re.findall(r"[a-z0-9]+", _strip_accents((text or "").lower())))


def _name_matches(account_name: str, ocr_text: str) -> bool:
    """True when every account-name token appears as a token in the OCR text.

    Order doesn't matter ("MARTINEZ, JHON" matches "Jhon Martinez") and the
    OCR carries extra tokens (dates, address), so this is a subset check —
    partial tokens never count ("jon" does not match "jhon").
    """
    name_tokens = _name_tokens(account_name)
    if not name_tokens:
        return False
    return name_tokens <= _name_tokens(ocr_text)


# ═══════════════════════════════════════════════════════
#  Timezone-aware datetime helpers
# ═══════════════════════════════════════════════════════

def utc_now() -> datetime:
    return datetime.now(timezone.utc)

def booking_stops_json(data: dict) -> None:
    """Fold the booking-time stop fields (stop_lat/stop_lng/stop_address)
    into the `trips.stops` JSON column — the same shape the mid-trip
    endpoint writes, so offers/tracking read ONE shape no matter when the
    stop was added. Mutates `data` in place: pops the flat fields
    (`Trip(**data)` would reject them — there are no such columns) and
    sets "stops" only when the coordinates are present and in bounds.
    extra_cents is 0: at booking the stop's miles/minutes are already
    priced into the fare, unlike the mid-trip surcharge."""
    s_lat = data.pop("stop_lat", None)
    s_lng = data.pop("stop_lng", None)
    s_addr = (data.pop("stop_address", None) or "").strip()[:200]
    try:
        ok = (
            s_lat is not None and s_lng is not None
            and -90.0 <= float(s_lat) <= 90.0
            and -180.0 <= float(s_lng) <= 180.0
        )
    except (TypeError, ValueError):
        ok = False
    if not ok:
        return
    data["stops"] = json.dumps([{
        "lat": float(s_lat),
        "lng": float(s_lng),
        "label": s_addr,
        "extra_cents": 0,
        "added_at": utc_now().isoformat(),
    }])

def utc_today_start() -> datetime:
    return datetime.now(timezone.utc).replace(hour=0, minute=0, second=0, microsecond=0)

def utc_days_ago(days: int) -> datetime:
    return datetime.now(timezone.utc) - timedelta(days=days)

def utc_month_start() -> datetime:
    now = datetime.now(timezone.utc)
    return now.replace(day=1, hour=0, minute=0, second=0, microsecond=0)

def utc_year_start() -> datetime:
    now = datetime.now(timezone.utc)
    return now.replace(month=1, day=1, hour=0, minute=0, second=0, microsecond=0)


# ═══════════════════════════════════════════════════════
#  Haversine distance (km)
# ═══════════════════════════════════════════════════════

def _haversine(lat1, lng1, lat2, lng2):
    R = 6371
    dlat = math.radians(lat2 - lat1)
    dlng = math.radians(lng2 - lng1)
    a = math.sin(dlat / 2) ** 2 + math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) * math.sin(dlng / 2) ** 2
    return R * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a))


# ═══════════════════════════════════════════════════════
#  Pickup handshake PIN (2026-09-12)
# ═══════════════════════════════════════════════════════

# Letters only (user spec 2026-09-19): A-Z minus the look-alikes O, I, L —
# the same no-look-alike discipline the referral codes use.
_PICKUP_PIN_LETTERS = "ABCDEFGHJKMNPQRSTUVWXYZ"


def _gen_pickup_pin() -> str:
    """4-letter code shown on the rider's Find-My pickup screen. The rider
    reads it out to the driver, who enters it to unlock Start Ride when the
    proximity handshake (~2 m) can't fire. Letters only, no O/I/L
    look-alikes, so the code is unambiguous read aloud."""
    return "".join(secrets.choice(_PICKUP_PIN_LETTERS) for _ in range(4))



# ═══════════════════════════════════════════════════════
#  How far a driver may be sent from where they went online
# ═══════════════════════════════════════════════════════
#
# Live work only. Five hundred miles is a whole day's drive, so this is a
# ceiling, not a target: candidates are always sorted nearest-first and the
# cascade walks outward, so a driver at the edge of it is only ever asked
# after everyone closer has passed. What it buys is the long cross-state
# fare — the driver in Mobile who can take a run to New Orleans — which a
# tight radius made impossible to even offer.
#
# Reserved rides do NOT use this. They are same-state only, and that rule
# lives in routers/scheduled.py.
#
# Lives here, not in dispatch.py, because trips.py needs the same number and
# both modules already import from helpers — routing it through dispatch
# would be an import cycle.
MAX_DISPATCH_RADIUS_MILES = 500.0
MAX_DISPATCH_RADIUS_KM = MAX_DISPATCH_RADIUS_MILES * 1.609344  # 804.672


# ═══════════════════════════════════════════════════════
#  Account status
# ═══════════════════════════════════════════════════════
#
# `User.status` answers one question: may this account be used? The values
# that mean yes are these.
#
# "approved" is in the set because it is already in the data. The dispatch
# panel writes it when an operator approves someone — a verification word in
# an account-status column — and PATCH /admin/users never validated the field,
# so it went straight in. The damage was silent and total for drivers:
#
#   * PATCH /drivers/{id}/location refuses is_online for any status that is
#     not "active", so an approved driver got 403 on every heartbeat and the
#     backend never learned where they were.
#   * _find_nearest_drivers requires status == "active", a non-null lat/lng
#     and a last_active_at inside 15 minutes — all three of which that 403
#     had just made impossible.
#
# Net effect: approving a driver was what stopped them from ever being
# offered a trip. Reading both spellings fixes every account already in that
# state; _normalise_account_status keeps new ones out of it.
ACTIVE_ACCOUNT_STATUSES = ("active", "approved")

# Everything an operator is allowed to set an account to.
SETTABLE_ACCOUNT_STATUSES = (
    "active",
    "blocked",
    "deleted",
    "deactivated",
    "pending_deletion",
    "inactive",
    "suspended",
)


def synced_account_status(value: str | None) -> str | None:
    """The account status a Firestore drivers/clients ``status`` may set, or
    None to leave the column alone.

    ``firestore_sync.write_approval`` mirrors the REVIEW decision (approved,
    waitlist, pending, rejected) into that same Firestore field, and the
    /auth sync copied it back verbatim into the account column. A driver
    waitlisted and later approved kept "waitlist" there, and every GO came
    back 403 (2026-11-01: Julio Morales, ten hours of refused heartbeats
    while can-go-online said yes). Only real account states cross over.
    """
    v = (value or "").strip().lower()
    return v if v in SETTABLE_ACCOUNT_STATUSES else None


# A review word stranded in the account column by the sync above (or by an
# older build of it). Approving a driver lifts it.
STRANDED_REVIEW_STATUSES = ("waitlist", "pending", "rejected", "unwaitlist")


def heal_stranded_account_status(user) -> bool:
    """An approved driver whose account column still holds a review word
    gets the "active" the approval meant (owner 2026-11-03). The same lift
    the approve endpoints do — here at GO time, so a stale word can never
    again pass can-go-online and then 403 every heartbeat (Julio Morales:
    2,458 refused heartbeats on 2026-11-03). A real block, a dispatch
    waitlist (verification "waitlist") or a pending review is left alone.
    True when it changed something; the caller commits."""
    if (user.verification_status or "").lower() != "approved":
        return False
    if (user.status or "").lower() not in STRANDED_REVIEW_STATUSES:
        return False
    logging.warning("[Account] driver %s approved but status=%r — lifted to "
                    "active", user.id, user.status)
    user.status = "active"
    return True


def normalise_account_status(value: str | None) -> str | None:
    """Fold verification words into the account status they meant.

    Returns None when the value is not a status at all, so callers can reject
    it instead of writing something that silently disables the account.
    """
    if value is None:
        return None
    v = str(value).strip().lower()
    if v in ("approved", "verified"):
        return "active"
    return v if v in SETTABLE_ACCOUNT_STATUSES else None


# ═══════════════════════════════════════════════════════
#  Dict converters (ORM → API response)
# ═══════════════════════════════════════════════════════

from utils.ssn_encryption import get_ssn_last4, get_ssn_masked, is_ssn_provided

# Destination filter ("heading to"): a set destination lives this long
# unless the driver clears it or arrives first. Shared by the dispatch
# filter (routers/dispatch.py), the endpoints (routers/drivers.py) and
# _user_dict below, so every consumer agrees on the same expiry.
DESTINATION_TTL_HOURS = 4


def _active_destination(u) -> dict | None:
    """The driver's live destination filter as a payload dict, or None.

    None when none is set, when it is older than DESTINATION_TTL_HOURS, or
    when the driver is already standing next to it (auto-clear on arrival).
    """
    lat = getattr(u, "dest_lat", None)
    lng = getattr(u, "dest_lng", None)
    set_at = getattr(u, "dest_set_at", None)
    if lat is None or lng is None or set_at is None:
        return None
    if set_at.tzinfo is None:
        set_at = set_at.replace(tzinfo=timezone.utc)
    if utc_now() - set_at > timedelta(hours=DESTINATION_TTL_HOURS):
        return None
    if u.lat is not None and u.lng is not None and \
            _haversine(u.lat, u.lng, lat, lng) <= 1.0:  # arrived — auto-clear
        return None
    return {
        "lat": lat,
        "lng": lng,
        "address": getattr(u, "dest_address", None),
        "set_at": set_at.isoformat(),
        "expires_at": (set_at + timedelta(hours=DESTINATION_TTL_HOURS)).isoformat(),
    }


def _user_dict(u) -> dict:
    ssn_masked = None
    ssn_last4 = None
    if u.ssn:
        # SSN is encrypted in the database — safely extract last-4 and masked form
        _last4 = get_ssn_last4(u.ssn)
        if _last4:
            ssn_last4 = _last4
            ssn_masked = f"***-**-{_last4}"
    # Test riders (TEST_MODE_RIDER_IDS): the app offers them "Test Mode" as
    # a payment. Display only — the server exempts them by id on its own.
    from services.platform_earnings import review_tester_ids  # lazy: cycle
    return {
        "id": u.id,
        "test_mode": u.role == "rider" and u.id in review_tester_ids(),
        "first_name": u.first_name,
        "last_name": u.last_name,
        "email": u.email,
        "phone": u.phone,
        "photo_url": _abs_photo_url(u.photo_url),
        "role": u.role,
        "platform": getattr(u, 'platform', None),
        "device_model": getattr(u, 'device_model', None),
        "os_version": getattr(u, 'os_version', None),
        "app_version": getattr(u, 'app_version', None),
        "registration_source": getattr(u, 'registration_source', None),
        "last_active_at": u.last_active_at.isoformat() if getattr(u, 'last_active_at', None) else None,
        "is_verified": u.is_verified or False,
        "id_document_type": u.id_document_type,
        "verification_status": u.verification_status or "none",
        "id_photo_url": u.id_photo_url,
        "selfie_url": u.selfie_url,
        "license_front_url": u.license_front_url,
        "license_back_url": u.license_back_url,
        "vehicle_registration_url": u.vehicle_registration_url,
        "insurance_url": u.insurance_url,
        "registration_photo_url": getattr(u, 'registration_photo_url', None),
        "video_url": u.video_url,
        "verified_at": u.verified_at.isoformat() if u.verified_at else None,
        "status": u.status or "active",
        "ssn_provided": is_ssn_provided(u.ssn),
        "ssn_masked": ssn_masked or "***-**-****",  # Never expose full SSN
        "ssn_last4": ssn_last4,
        "vehicle_type": getattr(u, 'vehicle_type', None),
        "username": getattr(u, 'username', None),
        "email_changes_count": u.email_changes_count or 0,
        "phone_changes_count": u.phone_changes_count or 0,
        "auth_provider": u.auth_provider or "password",
        "email_verified": u.email_verified or False,
        "email_verified_at": u.email_verified_at.isoformat() if u.email_verified_at else None,
        "date_of_birth": u.date_of_birth.isoformat() if getattr(u, 'date_of_birth', None) else None,
        # Variante de la guía (vestimenta/selfie) la lee del perfil (2026-10-23).
        "gender": getattr(u, 'gender', None),
        # Dispatch GO switch — la ficha del panel lo muestra (2026-10-23).
        "go_online_disabled": bool(getattr(u, 'go_online_disabled', False)),
        "background_check_status": u.background_check_status or "none",
        "background_check_completed_at": u.background_check_completed_at.isoformat() if u.background_check_completed_at else None,
        "created_at": u.created_at.isoformat() if u.created_at else None,
        "drive_city": getattr(u, 'drive_city', None),
        "drive_state": getattr(u, 'drive_state', None),
        "onboarding_survey": getattr(u, 'onboarding_survey', None),
        "destination": _active_destination(u),
    }


def _trip_dict(t) -> dict:
    try:
        d = {
            "id": t.id,
            "rider_id": getattr(t, "rider_id", None),
            "driver_id": getattr(t, "driver_id", None),
            "pickup_address": getattr(t, "pickup_address", None),
            "dropoff_address": getattr(t, "dropoff_address", None),
            "pickup_lat": getattr(t, "pickup_lat", None),
            "pickup_lng": getattr(t, "pickup_lng", None),
            "dropoff_lat": getattr(t, "dropoff_lat", None),
            "dropoff_lng": getattr(t, "dropoff_lng", None),
            "fare": getattr(t, "fare", None),
            "vehicle_type": getattr(t, "vehicle_type", None),
            "status": getattr(t, "status", None),
            "scheduled_at": t.scheduled_at.isoformat() if getattr(t, "scheduled_at", None) else None,
            "is_airport": getattr(t, "is_airport", False) or False,
            "airport_code": getattr(t, "airport_code", None),
            "terminal": getattr(t, "terminal", None),
            "pickup_zone": getattr(t, "pickup_zone", None),
            "notes": getattr(t, "notes", None),
            "cancel_reason": getattr(t, "cancel_reason", None),
            "payment_status": getattr(t, "payment_status", None) or "unpaid",
            "surge_multiplier": getattr(t, "surge_multiplier", None) or 1.0,
            "base_fare": getattr(t, "base_fare", None),
            "cancellation_fee": getattr(t, "cancellation_fee", None) or 0.0,
            "tip_amount": getattr(t, "tip_amount", None) or 0.0,
            "wait_time_minutes": getattr(t, "wait_time_minutes", None) or 0,
            "wait_time_charge": getattr(t, "wait_time_charge", None) or 0.0,
            "distance": getattr(t, "distance", None),
            "duration": getattr(t, "duration", None),
            "driver_earnings": getattr(t, "driver_earnings", None),
            "platform_fee": getattr(t, "platform_fee", None),
            "pricing_quote_id": getattr(t, "pricing_quote_id", None),
            "promotion_redemption_id": getattr(t, "promotion_redemption_id", None),
            "pricing_version": getattr(t, "pricing_version", None),
            "original_fare_cents": getattr(t, "original_fare_cents", None),
            "rider_promo_total_cents": getattr(t, "rider_promo_total_cents", None),
            "driver_fare_cents": getattr(t, "driver_fare_cents", None),
            "platform_credit_cents": getattr(t, "platform_credit_cents", None),
            "platform_credit_applied_cents": getattr(t, "platform_credit_applied_cents", None),
            "cruise_cash_cents": getattr(t, "cruise_cash_cents", None),
            "quoted_distance_miles": getattr(t, "quoted_distance_miles", None),
            "funding_source": getattr(t, "funding_source", None),
            # Dispatch-created trip internals (2026-10-26): the panel's trip
            # detail reads these (tip breakdown + aimed reservation).
            "dispatch_tip_amount": getattr(t, "dispatch_tip_amount", None),
            "dispatch_tip_funding": getattr(t, "dispatch_tip_funding", None),
            "dispatch_tip_status": getattr(t, "dispatch_tip_status", None),
            "target_driver_id": getattr(t, "scheduled_target_driver_id", None),
            "refund_status": getattr(t, "refund_status", None),
            "refund_amount": getattr(t, "refund_amount", None) or 0.0,
            "per_mile_rate": getattr(t, "per_mile_rate", None),
            "per_minute_rate": getattr(t, "per_minute_rate", None),
            "share_token": getattr(t, "share_token", None),
            # 4-digit pickup handshake: rider-facing only — the driver dict
            # strips it in _driver_visible_trip_dict.
            "pickup_pin": getattr(t, "pickup_pin", None),
            "created_at": t.created_at.isoformat() if getattr(t, "created_at", None) else None,
            "updated_at": t.updated_at.isoformat() if getattr(t, "updated_at", None) else None,
            # Guest booking contact info (web widget / no registered account).
            # Always included so driver app / dispatch / Firestore sync can
            # fall back to these when rider_id is NULL.
            "guest_first_name": getattr(t, "guest_first_name", None),
            "guest_last_name": getattr(t, "guest_last_name", None),
            "guest_phone": getattr(t, "guest_phone", None),
            # Multi-stop v1: JSON string ([{"lat","lng","label",...}]) or
            # None. Passed through raw — every client parses it.
            "stops": getattr(t, "stops", None),
        }
        # Compute derived distance/duration from pickup/dropoff coordinates
        # so the frontend always has values even when raw DB columns are NULL.
        if d.get("pickup_lat") and d.get("dropoff_lat"):
            # A trip with a stop measures pickup → stop → dropoff — the
            # straight pickup→dropoff haversine would under-quote the detour
            # in the offer push ("mi · min") and the Live Activity card.
            _legs = [(d["pickup_lat"], d["pickup_lng"])]
            try:
                _st = json.loads(d["stops"]) if d.get("stops") else []
            except Exception:
                _st = []
            for _s in _st:
                if isinstance(_s, dict) and _s.get("lat") and _s.get("lng"):
                    _legs.append((_s["lat"], _s["lng"]))
            _legs.append((d["dropoff_lat"], d["dropoff_lng"]))
            _km = 0.0
            for _i in range(len(_legs) - 1):
                _km += _haversine(
                    _legs[_i][0], _legs[_i][1], _legs[_i + 1][0], _legs[_i + 1][1])
            computed_miles = round(_km * 0.621371, 1)
            computed_minutes = max(round(computed_miles * 2.5), 3) if computed_miles else None
            d["distance_miles"] = d["distance"] if d.get("distance") is not None else computed_miles
            d["duration_minutes"] = d["duration"] if d.get("duration") is not None else computed_minutes
            # Backfill the raw fields that Flutter reads when the DB values are NULL
            if d.get("distance") is None:
                d["distance"] = computed_miles
            if d.get("duration") is None:
                d["duration"] = computed_minutes
        return d
    except Exception as e:
        import logging
        logging.error(f"_trip_dict error for trip {getattr(t, 'id', '?')}: {e}")
        return {"id": getattr(t, "id", None), "status": getattr(t, "status", None), "error": str(e)}


async def _compute_user_rating(db, user_id: int) -> tuple[float | None, int]:
    """Read a user's rating score and how many ratings they have.

    Returns (score, ratings_count). The score is None until somebody has
    rated them; the count is always >= 0.

    This used to average the stars in the ratings table. It no longer can:
    a score now moves by a fixed step per rating and is clamped at both
    ends (services/rating_engine.py), so it depends on the order ratings
    arrived in and on how often it hit the ceiling — none of which an
    AVG() can reconstruct. The stored column is the only truth, and every
    screen must read the same number the rules act on.
    """
    from sqlalchemy import select, func
    from models.database import Rating, User

    cnt_q = await db.execute(
        select(func.count(Rating.id)).where(Rating.to_user_id == user_id)
    )
    cnt = int(cnt_q.scalar() or 0)

    score_q = await db.execute(
        select(User.average_rating).where(User.id == user_id)
    )
    score = score_q.scalar_one_or_none()
    return (round(float(score), 1) if score is not None else None), cnt


def _vehicle_dict(v) -> dict:
    return {
        "id": v.id, "make": v.make, "model": v.model, "year": v.year,
        "color": v.color, "plate": v.plate, "vin": v.vin,
        "vehicle_type": v.vehicle_type,
        "plate_state": getattr(v, "plate_state", None),
        "inspection_valid": getattr(v, "inspection_valid", False) or False,
        "insurance_valid": getattr(v, "insurance_valid", False) or False,
        "registration_valid": getattr(v, "registration_valid", False) or False,
        # True while a plate change is waiting on dispatch to approve a
        # registration that names the new plate.
        "plate_pending_review": getattr(v, "plate_pending_review", False) or False,
        "is_active": getattr(v, "is_active", False) or False,
        "archived_at": (v.archived_at.isoformat()
                        if getattr(v, "archived_at", None) else None),
        "approval_status": getattr(v, "approval_status", "pending"),
        "doors": getattr(v, "doors", None),
        "seatbelts": getattr(v, "seatbelts", None),
    }


def _doc_dict(d) -> dict:
    return {
        "id": d.id,
        "doc_type": d.doc_type,
        "status": d.status,
        "file_path": d.file_path,
        "doc_number": d.doc_number,
        "expiry_date": d.expiry_date.isoformat() if d.expiry_date else None,
        "expiry_suggested_at": (d.expiry_suggested_at.isoformat()
                                if getattr(d, "expiry_suggested_at", None)
                                else None),
        "rejection_reason": d.rejection_reason,
        "vehicle_id": getattr(d, "vehicle_id", None),
        "created_at": d.created_at.isoformat() if d.created_at else None,
    }


def _support_msg_dict(m, sender_name=""):
    return {
        "id": m.id,
        "chat_id": m.chat_id,
        "sender_id": m.sender_id,
        "sender_role": m.sender_role,
        "sender_name": sender_name,
        "message": m.message,
        "is_read": m.is_read,
        "created_at": m.created_at.isoformat() if m.created_at else None,
    }


# ═══════════════════════════════════════════════════════
#  Minimum-age validation (riders 18+ / drivers 25+) / Edad mínima
# ═══════════════════════════════════════════════════════

# User spec 2026-09-27: drivers 25+ (was 21 — raised at the owner's call),
# riders 18+. One source of truth; the schema validator, /auth/register,
# PATCH /auth/me and the background-check endpoint all read these.
MIN_DRIVER_AGE = 25
MIN_RIDER_AGE = 18


def parse_date_of_birth(value) -> date:
    """Parse a date of birth given as 'YYYY-MM-DD' (str) or date/datetime.

    Raises ValueError with a clear message on missing/invalid input.
    """
    if isinstance(value, datetime):
        return value.date()
    if isinstance(value, date):
        return value
    if not value or not isinstance(value, str):
        raise ValueError("Date of birth is required")
    try:
        return datetime.strptime(value.strip(), "%Y-%m-%d").date()
    except ValueError:
        raise ValueError("Invalid date of birth — expected format YYYY-MM-DD")


def compute_age(dob: date, today: date | None = None) -> int:
    """Return the age in full years at `today` (defaults to the current UTC date)."""
    if today is None:
        today = datetime.now(timezone.utc).date()
    years = today.year - dob.year
    if (today.month, today.day) < (dob.month, dob.day):
        years -= 1
    return years


def validate_minimum_age(value, minimum_age: int, who: str) -> date:
    """Parse a DOB and ensure the person is at least `minimum_age` years old.

    Returns the parsed date. Raises ValueError with a clear message otherwise.
    """
    dob = parse_date_of_birth(value)
    age = compute_age(dob)
    if age < 0:
        raise ValueError("Date of birth cannot be in the future")
    if age < minimum_age:
        raise ValueError(
            f"{who} must be at least {minimum_age} years old to use Cruise"
        )
    return dob


def validate_driver_minimum_age(value, minimum_age: int = MIN_DRIVER_AGE) -> date:
    return validate_minimum_age(value, minimum_age, "Drivers")


def validate_rider_minimum_age(value, minimum_age: int = MIN_RIDER_AGE) -> date:
    return validate_minimum_age(value, minimum_age, "Riders")


def user_lang(user) -> str:
    """"es" | "en" — the phone language the app reported (users.locale).
    Spanish default = the historical behaviour for users on old builds."""
    return "es" if (getattr(user, "locale", None) or "es").lower().startswith("es") else "en"


def is_real_reservation(trip) -> bool:
    """Booked ahead: pickup at least 3 min after it was created. A web ride
    "for now" also carries scheduled_at and is not one (rule #57)."""
    from datetime import timedelta as _td, timezone as _tz

    def _aw(dt):
        if dt is not None and dt.tzinfo is None:
            return dt.replace(tzinfo=_tz.utc)
        return dt

    sched = _aw(getattr(trip, "scheduled_at", None))
    created = _aw(getattr(trip, "created_at", None))
    if sched is None:
        return False
    return created is None or sched - created >= _td(minutes=3)


def pickup_clock(trip) -> str:
    """"5:30 AM" — the reservation's pickup time in the PICKUP's zone
    (rule #68), for the rider's pushes."""
    from datetime import timezone as _tz
    from services import local_zone

    sched = trip.scheduled_at
    if sched.tzinfo is None:
        sched = sched.replace(tzinfo=_tz.utc)
    local = sched.astimezone(local_zone.zone_for(
        getattr(trip, "pickup_lat", None), getattr(trip, "pickup_lng", None)))
    return local.strftime("%I:%M %p").lstrip("0")


def reservation_on_the_way_copy(first_name: str, trip) -> dict:
    """The rider's push when their reservation starts — the driver confirmed
    and is heading to the pickup, maybe an hour early (owner 2026-11-08,
    Lyft-style: who, and the pickup time; never "your wait starts")."""
    who = (first_name or "").strip()
    clock = pickup_clock(trip)
    return {
        "title": f"{who} va en camino a tu reserva" if who
                 else "Tu conductor va en camino a tu reserva",
        "body": f"Tu recogida es a las {clock}. Te avisamos cuando llegue.",
        "title_en": f"{who} is on the way for your reservation" if who
                    else "Your driver is on the way for your reservation",
        "body_en": f"Your pickup is at {clock}. We'll let you know when they arrive.",
    }


# The color word a driver registered (EN or ES) → (English, Spanish).
# Mirrors _kVehicleColorWords in lib/widgets/tracking/vehicle_identity.dart.
VEHICLE_COLOR_WORDS = {
    "black": ("Black", "negro"), "negro": ("Black", "negro"),
    "white": ("White", "blanco"), "blanco": ("White", "blanco"),
    "silver": ("Silver", "plateado"), "plata": ("Silver", "plateado"),
    "plateado": ("Silver", "plateado"),
    "gray": ("Gray", "gris"), "grey": ("Gray", "gris"), "gris": ("Gray", "gris"),
    "red": ("Red", "rojo"), "rojo": ("Red", "rojo"),
    "blue": ("Blue", "azul"), "azul": ("Blue", "azul"),
    "navy": ("Navy", "azul marino"), "dark blue": ("Navy", "azul marino"),
    "green": ("Green", "verde"), "verde": ("Green", "verde"),
    "beige": ("Beige", "beige"), "champagne": ("Champagne", "champán"),
    "brown": ("Brown", "marrón"), "marrón": ("Brown", "marrón"),
    "marron": ("Brown", "marrón"), "café": ("Brown", "marrón"),
    "cafe": ("Brown", "marrón"),
    "gold": ("Gold", "dorado"), "dorado": ("Gold", "dorado"),
    "yellow": ("Yellow", "amarillo"), "amarillo": ("Yellow", "amarillo"),
    "orange": ("Orange", "naranja"), "naranja": ("Orange", "naranja"),
    "maroon": ("Maroon", "vino"), "burgundy": ("Maroon", "vino"),
    "vino": ("Maroon", "vino"),
    "purple": ("Purple", "morado"), "morado": ("Purple", "morado"),
}


def vehicle_car_line(make, model, color, lang: str) -> str:
    """"Toyota Camry gris" (es) / "Gray Toyota Camry" (en) — the car the
    rider looks for, as Lyft writes it (owner 2026-11-09). Same output as
    vehicleCarLine in the app, so the lock-screen card reads the same
    whether the app or the server painted it. An unknown color word stays
    as the driver typed it; empty parts drop out."""
    raw = (color or "").strip()
    known = VEHICLE_COLOR_WORDS.get(raw.lower())
    word = raw if known is None else (known[1] if lang == "es" else known[0])
    car = " ".join(p for p in ((make or "").strip(), (model or "").strip()) if p)
    parts = (car, word) if lang == "es" else (word, car)
    return " ".join(p for p in parts if p)


def driver_arrived_live_alert(first_name: str, car_line: str, plate: str,
                              lang: str) -> dict:
    """The lock-screen banner when the driver arrives (the ride card's one
    alert): who is here and the car to look for, in the rider's language —
    it was always "Your driver is here" in English."""
    who = (first_name or "").strip()
    car = " · ".join(p for p in ((car_line or "").strip(),
                                 (plate or "").strip().upper()) if p)
    if lang == "es":
        title = f"{who} llegó" if who else "Tu conductor llegó"
        body = f"Busca el {car}" if car else "Te espera en la recogida."
    else:
        title = f"{who} is here" if who else "Your driver is here"
        body = f"Look for the {car}" if car else "Waiting at the pickup."
    return {"title": title, "body": body}


def wait_clock_start(trip):
    """When the pickup wait starts counting: the driver's arrival — never
    before a reservation's own pickup time (2026-11-03). A driver who
    confirmed an hour ahead and got there early is not waiting on the rider
    yet: no wait fee, no no-show slider, no auto-cancel until that time.
    None while the driver has not arrived."""
    from datetime import timezone as _tz

    def _aw(dt):
        if dt is not None and dt.tzinfo is None:
            return dt.replace(tzinfo=_tz.utc)
        return dt

    arrived = _aw(getattr(trip, "arrived_at", None))
    if arrived is None:
        return None
    sched = _aw(getattr(trip, "scheduled_at", None))
    return sched if sched is not None and sched > arrived else arrived
