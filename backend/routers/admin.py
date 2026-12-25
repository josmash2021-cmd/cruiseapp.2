import os, time, math, secrets, logging, json, re, base64, asyncio, collections, hashlib
from datetime import datetime, timedelta, timezone
from typing import Optional, List
from fastapi import APIRouter, Depends, HTTPException, Header, Request, Query, Body, UploadFile, Form, File
from fastapi.responses import JSONResponse, FileResponse, Response, StreamingResponse
from pydantic import ValidationError
from sqlalchemy import select, func, and_, or_, text, case, cast, Date, String, delete, update
from sqlalchemy.orm import aliased
from sqlalchemy.ext.asyncio import AsyncSession
from models.database import (
    get_db, SessionLocal, User, Trip, Vehicle, Document, Rating,
    SupportChat, SupportMessage, ActionRequest, RiderPaymentMethod, SurgeZone,
    DispatchOffer, DriverIncentive, AuditLog, Cashout,
    FareSplit, PayoutMethod, Wallet, ChatMessage, Notification,
    PasswordResetToken, Referral, CruiseCashBalance, CruiseCashTransaction,
    DriverReferral, FavoriteLocation, RevokedToken, DriverLocationHistory,
    SmsLog, EmailLog, ZeroToleranceComplaint, ConsentLog,
    LegalDocument, LegalDocumentVersion,
    SummaryOfRightsDelivery, WalletTransaction, ZeroToleranceAudit,
    LoginActivity, StoreOrder, RideQuote, RiderPromotionGrantRider,
    RiderPromotionUsage, RiderPromotionRedemption,
)

# Process uptime anchor — set once at module import
_SERVER_START_TIME = datetime.now(timezone.utc)
from models.schemas import (
    AdminStatsResponse, AdminTripQuoteIn, AdminCreateTripIn, AdminUpdateTripIn, AdminCancelTripIn,
    AdminNotificationIn, AdminVehicleUpdateIn,
)
from utils.security import (
    _get_current_user, _require_admin, _verify_api_key,
    _require_dispatch_auth, _security_audit_log,
    pwd, _sanitize_string, revoke_account_sessions,
)
from utils.helpers import (
    utc_now, utc_today_start, utc_month_start,
    _user_dict, _trip_dict, _doc_dict, _vehicle_dict, _haversine, _resolve_rider_display, _safe_create_task,
    _abs_photo_url, user_lang, _driver_cancel_copy, rider_safe_cancel_reason,
    SETTABLE_ACCOUNT_STATUSES, ACTIVE_ACCOUNT_STATUSES, normalise_account_status,
    STRANDED_REVIEW_STATUSES, _strip_accents,
)
from utils.ssn_encryption import is_ssn_provided, decrypt_ssn, get_ssn_masked, format_ssn_for_display
from services.fcm_service import _send_fcm_push_async
from services.email_sms_service import send_sms_async
from services.socketio_service import notify_user, emit_trip_status, sio
from services.event_bus import event_bus
from services import rider_presence_registry
from services.nearest_city import city_centers, nearest_city
from services.rider_pricing import (
    PricingConfigPatch, get_pricing_config, update_pricing_config,
)
from config import (
    PUBLIC_URL, UPLOADS_DIR,
    firestore_sync, _HAS_FIRESTORE,
)

router = APIRouter()

_ACCOUNT_TERMINAL_STATUSES = {"blocked", "deleted", "deactivated", "pending_deletion", "inactive", "suspended"}


async def _admin_phone_or_raise(db: AsyncSession, user: User, raw) -> str:
    """A phone typed in the panel, stored the way login looks it up.

    Owner 2026-12-12 (Frances, #593): the panel wrote whatever was typed —
    "+3854612042", no country code — and phone login searches only the
    +1XXXXXXXXXX shapes (_phone_lookup_variants), so the number never found
    her account: the code went to another rider (#630) that already had it.
    Now: 10 US digits or 400, stored as +1XXXXXXXXXX, and a number another
    live account of the same role already uses is a 409 that names it —
    two accounts on one number means login picks one of them at random.
    """
    from routers.auth import _normalize_phone_e164, _phone_lookup_variants
    text = str(raw or "").strip()
    variants = _phone_lookup_variants(text)
    if not variants:
        # An old value sent back untouched (the panel resends every field)
        # never blocks editing the name.
        if text == (user.phone or "").strip():
            return user.phone
        raise HTTPException(
            400, "Teléfono inválido: escribe los 10 dígitos de EE. UU., "
                 "por ejemplo 385 461 2042.")
    phone = _normalize_phone_e164(text)
    clash = (await db.execute(
        select(User).where(
            User.id != user.id,
            User.role == user.role,
            User.phone.in_(variants),
            ~User.status.in_(["deleted", "pending_deletion"]),
        ).order_by(User.id)
    )).scalars().first()
    if clash is not None:
        name = f"{clash.first_name or ''} {clash.last_name or ''}".strip()
        who = f"la cuenta #{clash.id}" + (f" ({name})" if name else " (sin nombre)")
        raise HTTPException(
            409, f"Ese número ya lo tiene {who}. Cámbialo o borra esa "
                 f"cuenta primero; si no, al entrar con ese número la app "
                 f"no sabe cuál abrir.")
    return phone


async def _tell_app_profile_changed(user_id: int, fields) -> None:
    """The panel changed this person's profile: their app re-reads /auth/me
    now (owner 2026-12-12, "si cambio una info del perfil desde el dispatcher
    no se cambia en la app live"). Before, the app only saw it after a cold
    start. A phone in the background catches up when it comes back
    (UserSession.refreshProfile on resume). Never fails the edit."""
    try:
        await notify_user(user_id, "profile_updated", {"fields": sorted(fields)})
    except Exception as e:
        logging.warning("[Admin] profile_updated socket failed for %s: %s", user_id, e)


async def _terminate_account_session(db: AsyncSession, user: User, status: str):
    if status not in _ACCOUNT_TERMINAL_STATUSES:
        return
    await revoke_account_sessions(db, user.id)
    role = user.role or "rider"
    try:
        await notify_user(user.id, "account_status_changed", {
            "status": status,
            "role": role,
        })
    except Exception as e:
        logging.warning("[Admin] account status socket failed for %s: %s", user.id, e)
    if user.fcm_token:
        es = user_lang(user) == "es"
        if status in ("deleted", "pending_deletion"):
            title = "Cuenta eliminada" if es else "Account deleted"
        elif status == "deactivated":
            title = "Cuenta desactivada" if es else "Account deactivated"
        else:
            title = "Cuenta bloqueada" if es else "Account blocked"
        body = "Tu sesión fue cerrada por seguridad." if es else "Your session was closed for security."
        _safe_create_task(
            _send_fcm_push_async(
                user.fcm_token,
                title,
                body,
                {"type": "account_status_changed", "status": status, "role": role},
            ),
            name=f"account_terminated_{user.id}",
        )

# ══════════════════════════════════════════════════════════
#  Legacy quote surcharges; Dispatch pricing now lives in rider_pricing.py + AppConfig
# ══════════════════════════════════════════════════════════
_pricing_config: dict = {
    "base_fare": 5.0,
    "per_mile": 2.0,
    "per_minute": 0.35,
    "minimum_fare": 8.0,
    "cancellation_fee": 5.0,
    "airport_fee": 10.0,
    "booking_fee": 2.0,
    "scheduled_surcharge_pct": 0.12,
    "airport_meet_greet_fee": 5.00,
    "vehicle_multipliers": {"sedan": 1.0, "suv": 1.5, "luxury": 2.0},
    "surge": {"night": 1.25, "holiday": 1.35},
    "driver_commission": 0.80,
}

# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  HELPER: Calculate driver rating from reviews
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
async def _get_driver_rating(driver_id: int, db: AsyncSession) -> float:
    """Calculate average rating for a driver from completed trips."""
    result = await db.execute(
        select(func.avg(Rating.stars)).where(Rating.from_user_id != Rating.to_user_id)
        .where(Rating.to_user_id == driver_id)  # Ratings given TO this driver
    )
    avg_rating = result.scalar()
    return round(avg_rating, 1) if avg_rating else 0.0

@router.get("/admin/users", dependencies=[Depends(_require_dispatch_auth)])
async def admin_list_users(
    role: Optional[str] = None, status: Optional[str] = None,
    search: Optional[str] = Query(None, max_length=120),
    limit: int = 200, offset: int = Query(0, ge=0, le=10000),
    db: AsyncSession = Depends(get_db),
):
    """List users with optional role/status/text filters for dispatch."""
    query = select(User)
    if role:
        query = query.where(User.role == role)
    if status:
        query = query.where(User.status == status)
    if search and search.strip():
        term = search.strip().lower()
        full_name = (
            func.coalesce(User.first_name, "") + " " +
            func.coalesce(User.last_name, "")
        )
        query = query.where(or_(
            func.lower(full_name).contains(term, autoescape=True),
            func.lower(func.coalesce(User.first_name, "")).contains(term, autoescape=True),
            func.lower(func.coalesce(User.last_name, "")).contains(term, autoescape=True),
            func.lower(func.coalesce(User.email, "")).contains(term, autoescape=True),
            func.lower(func.coalesce(User.phone, "")).contains(term, autoescape=True),
        ))
    limit = min(limit, 500)  # Cap max results
    query = query.order_by(User.id.desc()).offset(offset).limit(limit)
    result = await db.execute(query)
    users = result.scalars().all()
    rows = [_user_dict(u) for u in users]
    # users has no vehicle_type column — the tier lives on the active car.
    # The panel's "Cambiar conductor" picker for reservations lists drivers
    # from here and labels each one by tier.
    driver_ids = [u.id for u in users if u.role == "driver"]
    if driver_ids:
        vehicles = await db.execute(
            select(Vehicle.user_id, Vehicle.vehicle_type, Vehicle.plate)
            .where(
                Vehicle.user_id.in_(driver_ids),
                Vehicle.is_active == True,
                Vehicle.archived_at.is_(None),
            )
            .order_by(Vehicle.created_at.asc(), Vehicle.id.asc())
        )
        active: dict[int, tuple] = {}
        for user_id, vehicle_type, plate in vehicles.all():
            active.setdefault(user_id, (vehicle_type, plate))
        for row in rows:
            car = active.get(row["id"])
            if car is not None:
                row["vehicle_type"] = car[0]
                row["vehicle_plate"] = car[1]
    return rows

@router.patch("/admin/users/{user_id}/status", dependencies=[Depends(_require_dispatch_auth)])
async def admin_update_user_status(user_id: int, status: str = Body(..., embed=True), db: AsyncSession = Depends(get_db)):
    """Update a user's status (active/blocked/deleted). Syncs to Firestore."""
    if status not in ("active", "blocked", "deleted", "deactivated", "pending_deletion"):
        raise HTTPException(400, "Status must be active, blocked, deleted, deactivated, or pending_deletion")
    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalar_one_or_none()
    if not user:
        raise HTTPException(404, "User not found")
    old_status = (user.status or "").lower()
    user.status = status
    await db.commit()
    await _terminate_account_session(db, user, status)
    # Account lifecycle email (2026-10-20, user spec "los 4") — drivers
    # only, and only on an actual flip (deactivated / blocked / back to
    # active). Fail-soft: the status change itself already committed.
    if user.role == "driver" and status != old_status and status in (
            "active", "blocked", "deactivated"):
        try:
            from services.driver_emails import send_account_status_email
            await send_account_status_email(user, status)
        except Exception as e:
            logging.warning("[Admin] account-status email failed for user %s: %s",
                            user_id, e)
    # Sync to Firestore
    if _HAS_FIRESTORE:
        try:
            collection = "drivers" if user.role == "driver" else "clients"
            firestore_sync.update_field(collection, user.id, "status", status)
        except Exception as e:
            logging.warning("Firestore status sync failed: %s", e)
    _security_audit_log("ADMIN_STATUS_CHANGE", "admin", f"user_id={user_id} new_status={status}")
    return {"status": status, "user": _user_dict(user)}


@router.post("/admin/users/{user_id}/photo", dependencies=[Depends(_require_dispatch_auth)])
async def admin_set_user_photo(user_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Dispatch replaces any user's profile photo (owner spec 2026-10-29).

    Body: {"photo": "<base64 or data URL>"} — JPEG/PNG, max 3 MB. Stored
    under that user's own path (photos/user_{id}), same validation and
    Firestore sync as the user's own upload. The app picks it up from
    /auth/me on its next open/resume.
    """
    from routers.auth import decode_profile_photo, store_profile_photo
    exists = (await db.execute(select(User.id).where(User.id == user_id))).scalar_one_or_none()
    if exists is None:
        raise HTTPException(404, "User not found")
    body = await request.json()
    photo_bytes, ext = decode_profile_photo(body.get("photo"))
    url = await store_profile_photo(db, user_id, photo_bytes, ext)
    await db.commit()
    _security_audit_log("ADMIN_PHOTO_CHANGE", "admin", f"user_id={user_id}")
    await _tell_app_profile_changed(user_id, ["photo_url"])
    return {"ok": True, "user_id": user_id, "photo_url": url}

@router.get("/admin/trips", dependencies=[Depends(_require_dispatch_auth)])
async def admin_list_trips(
    status: Optional[str] = None,
    limit: int = 100, offset: int = Query(0, ge=0, le=10000),
    include_auto_cancelled: bool = False,
    db: AsyncSession = Depends(get_db),
):
    """List all trips with optional status filter. For dispatch admin panel.

    By default, trips that were auto-cancelled by the system because no
    driver was ever assigned (10 min on-demand timeout, 30 min scheduled
    timeout) are HIDDEN — from the dispatch panel's perspective they
    never actually happened and would just be noise. Pass
    `include_auto_cancelled=true` to see them (for audit / analytics).
    """
    limit = min(limit, 500)  # Cap max results
    query = select(Trip)
    if status:
        query = query.where(Trip.status == status)
    if not include_auto_cancelled:
        # Hide no-driver auto-cancels from the default list. Trips that
        # did have a driver assigned (ghost cleanup, scheduler reminder,
        # explicit cancels) stay visible regardless.
        query = query.where(
            ~(
                (Trip.driver_id.is_(None))
                & (
                    Trip.cancel_reason.in_([
                        "auto:no_driver_found_10min",
                        "auto:scheduled_no_driver_30min",
                    ])
                )
            )
        )
    query = query.order_by(Trip.id.desc()).offset(offset).limit(limit)
    result = await db.execute(query)
    trips = result.scalars().all()

    # Batch-load rider and driver names in 2 queries instead of N+1
    rider_ids = {t.rider_id for t in trips if t.rider_id}
    driver_ids = {t.driver_id for t in trips if t.driver_id}
    target_ids = {
        t.scheduled_target_driver_id for t in trips
        if getattr(t, "scheduled_target_driver_id", None)
    }
    all_user_ids = rider_ids | driver_ids | target_ids

    users_map = {}
    users_obj_map = {}
    if all_user_ids:
        users_r = await db.execute(
            select(User).where(User.id.in_(all_user_ids))
        )
        for u in users_r.scalars().all():
            users_obj_map[u.id] = u
            users_map[u.id] = (f"{u.first_name or ''} {u.last_name or ''}".strip(), u.phone or "")

    out = []
    for t in trips:
        td = _trip_dict(t)
        # Rider: prefer guest_* fields (web bookings) so dispatch sees the real
        # booker's name instead of the shared "Web Booking" system user.
        rider_obj = users_obj_map.get(t.rider_id) if t.rider_id else None
        _rn, _rp = _resolve_rider_display(t, rider_obj)
        td["rider_name"] = _rn
        td["rider_phone"] = _rp
        # Kept for API compatibility — web bookings are intentionally
        # indistinguishable from app bookings, so this is always False.
        td["is_web_booking"] = False
        if t.driver_id and t.driver_id in users_map:
            td["driver_name"] = users_map[t.driver_id][0]
            td["driver_phone"] = users_map[t.driver_id][1]
        _target_id = getattr(t, "scheduled_target_driver_id", None)
        if _target_id and _target_id in users_map:
            td["target_driver_name"] = users_map[_target_id][0]
        out.append(td)
    return out

@router.post("/admin/trips/quote", dependencies=[Depends(_require_dispatch_auth)])
async def admin_quote_trip(body: AdminTripQuoteIn, db: AsyncSession = Depends(get_db)):
    """Server-side quote for the dispatch trip builder (2026-10-26)."""
    from services.dispatch_trip_booking import create_admin_quote
    result = await create_admin_quote(db, body)
    _security_audit_log("ADMIN_TRIP_QUOTED", "admin", f"rider_id={body.rider_id}")
    return result

@router.post("/admin/trips", dependencies=[Depends(_require_dispatch_auth)])
async def admin_create_trip(body: AdminCreateTripIn, db: AsyncSession = Depends(get_db)):
    """Create a trip from the dispatch panel (no JWT user required).

    Quote-driven (2026-10-26): pricing comes from services.rider_pricing —
    the payload carries no fare. See services/dispatch_trip_booking.py for
    the funding/courtesy/tip/targeting rules.
    """
    from services.dispatch_trip_booking import create_dispatch_trip
    trip = await create_dispatch_trip(db, body)
    # Sync to Firestore
    if _HAS_FIRESTORE:
        try:
            rider_r = await db.execute(select(User).where(User.id == trip.rider_id))
            rider = rider_r.scalar_one_or_none()
            firestore_sync.sync_trip(
                trip_id=trip.id, rider_id=trip.rider_id,
                rider_name=f"{rider.first_name} {rider.last_name}" if rider else "Unknown",
                rider_phone=rider.phone or "" if rider else "",
                pickup_address=trip.pickup_address, pickup_lat=trip.pickup_lat, pickup_lng=trip.pickup_lng,
                dropoff_address=trip.dropoff_address, dropoff_lat=trip.dropoff_lat, dropoff_lng=trip.dropoff_lng,
                status=trip.status, fare=trip.fare, vehicle_type=trip.vehicle_type,
                created_at=trip.created_at, scheduled_at=trip.scheduled_at,
                pickup_zone=trip.pickup_zone, notes=trip.notes,
            )
        except Exception as e:
            logging.warning("Firestore trip sync failed: %s", e)
    _security_audit_log("ADMIN_TRIP_CREATED", "admin", f"trip_id={trip.id}")
    return _trip_dict(trip)

@router.patch("/admin/trips/{trip_id}", dependencies=[Depends(_require_dispatch_auth)])
async def admin_update_trip(trip_id: int, body: AdminUpdateTripIn, db: AsyncSession = Depends(get_db)):
    """Update trip fields from the dispatch panel."""
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    update_data = body.model_dump(exclude_unset=True)
    had_driver = bool(trip.driver_id or trip.driver_assigned_at)
    # A VIP waiting for the owner's approval of the driver's % (2026-12-14)
    # gets no driver by hand either: «Aprobar y enviar» first.
    from services.driver_share_policy import guard_offerable
    _new_status = (update_data.get("status") or "").lower()
    if update_data.get("driver_id") or _new_status in (
            "accepted", "driver_en_route", "arrived", "in_trip", "completed",
            "scheduled_accepted", "scheduled_active"):
        guard_offerable(trip, "admin_patch")
    for key, value in update_data.items():
        setattr(trip, key, value)

    # The panel moves a trip like the driver does, so it stamps the same
    # times (2026-12-14: trips moved from the panel — "Conductor llegó",
    # status changes — ended with arrived_at / started_at NULL; the wait
    # charge, the no-show clock and the trip's duration all read them).
    _stamp_now = datetime.now(timezone.utc)
    if _new_status == "arrived" and not trip.arrived_at:
        trip.arrived_at = _stamp_now
    elif _new_status == "in_trip" and not trip.started_at:
        trip.started_at = _stamp_now
    if _new_status in ("arrived", "in_trip", "completed"):
        trip.updated_at = _stamp_now

    # Dispatch-completing a trip runs the same money pipeline as the driver
    # finishing it: commission split + driver balances. A bare PATCH used to
    # leave platform_fee/driver_earnings null and the driver unpaid for a
    # trip dispatch closed by hand. Guarded on not-already-computed so a
    # second PATCH can't pay twice. Since 2026-08-17 the split goes through
    # the shared helper, which credits ONLY when the fare was collected
    # (payment_status == "paid").
    new_status = (update_data.get("status") or "").lower()
    if new_status == "completed":
        from services.completed_trip_settlement import settle_completed_trip
        await settle_completed_trip(db, trip)
        if not trip.completed_at:
            trip.completed_at = datetime.now(timezone.utc)
    elif new_status == "cancelled":
        from services.promotion_redemptions import settle_promotion_on_cancel
        await settle_promotion_on_cancel(db, trip, had_driver=had_driver)

    await db.commit()
    await db.refresh(trip)
    if _HAS_FIRESTORE:
        try:
            firestore_sync.sync_trip_status(
                trip_id=trip.id, status=trip.status,
                cancel_reason=trip.cancel_reason,
            )
        except Exception as e:
            logging.warning("Firestore trip sync failed: %s", e)

    # ── Real-time sync for status changes ──
    # `"status" in body` was ALWAYS False — a Pydantic model is not a dict,
    # `in` compares against its (name, value) pairs — so a status set from
    # the panel never reached Socket.io, the SSE bus or the rider's phone:
    # the apps only learned it from the Firestore mirror or their polls
    # (owner 2026-11-05: "funciona lento, no responde a veces").
    if "status" in update_data or "driver_id" in update_data:
        from services.socketio_service import notify_rider_ride_changed
        _safe_create_task(notify_rider_ride_changed(trip.rider_id, trip.id, trip.status))
    if "status" in update_data:
        try:
            _safe_create_task(emit_trip_status(
                trip_id=trip.id,
                status=trip.status,
                extra={
                    "driver_id": trip.driver_id,
                    "cancel_reason": trip.cancel_reason,
                },
            ))
        except Exception as _socket_err:
            logging.warning("[Socket.io] trip_status emit failed on admin update: %s", _socket_err)

        try:
            from services.event_bus import event_bus as _ev_bus
            _safe_create_task(_ev_bus.push_trip_update(trip.id, {
                "status": trip.status,
                "trip_id": trip.id,
                "driver_id": trip.driver_id,
                "cancel_reason": trip.cancel_reason,
            }))
        except Exception as _sse_err:
            logging.warning("[SSE] trip update push failed on admin update: %s", _sse_err)

        # FCM push for terminal or important status changes
        try:
            rider_res = await db.execute(select(User).where(User.id == trip.rider_id))
            rider = rider_res.scalar_one_or_none()
            # The rider's language and the same types as the driver's own
            # status path (routers/trips.py), never a word about dispatch.
            _copy = {
                "cancelled": ("Viaje cancelado", "Tu viaje fue cancelado.",
                              "Trip Canceled", "Your trip has been canceled.",
                              "trip_canceled"),
                "completed": ("Viaje completado", "Tu viaje ha terminado.",
                              "Trip Completed", "Your trip is complete.",
                              "trip_completed"),
                "driver_en_route": ("Conductor en camino",
                                    "Tu conductor se dirige a tu punto de recogida.",
                                    "Driver On The Way",
                                    "Your driver is heading to your pickup location.",
                                    "driver_en_route"),
                "arrived": ("El conductor llegó",
                            "¡Tu conductor llegó al punto de recogida!",
                            "Driver Arrived",
                            "Your driver has arrived at the pickup point!",
                            "driver_arrived"),
                "in_trip": ("Viaje iniciado",
                            "Tu viaje ha comenzado. ¡Disfruta el recorrido!",
                            "Trip Started",
                            "Your trip has started. Enjoy your ride!",
                            "trip_started"),
            }.get(trip.status)
            if rider and rider.fcm_token and _copy:
                _safe_create_task(_send_fcm_push_async(
                    rider.fcm_token,
                    title=_copy[0],
                    body=_copy[1],
                    title_en=_copy[2],
                    body_en=_copy[3],
                    locale=user_lang(rider),
                    data={"type": _copy[4], "trip_id": str(trip.id)},
                ))
        except Exception as _fcm_err:
            logging.warning("[FCM] push failed on admin update: %s", _fcm_err)

    _security_audit_log("ADMIN_TRIP_UPDATED", "admin", f"trip_id={trip_id} changes={list(update_data.keys())}")
    return _trip_dict(trip)


@router.get("/admin/stripe/instant-payouts-status", dependencies=[Depends(_require_dispatch_auth)])
async def admin_check_instant_payouts():
    """Verify whether Instant Payouts is enabled at the platform level.

    Lists the Connect platform's capabilities and surfaces whether
    ``instant_payouts`` is granted. Use this before promising drivers
    instant cashout in production — a platform without the capability
    will get every Stripe.Payout(method="instant") rejected.
    """
    from config import STRIPE_SECRET
    if not STRIPE_SECRET:
        return {"ok": False, "error": "STRIPE_SECRET not configured"}
    try:
        import stripe as _s
        _s.api_key = STRIPE_SECRET
        # Retrieve the platform's own account (no id arg = the calling
        # account, i.e. your platform).
        acct = _s.Account.retrieve()
        caps = acct.get("capabilities", {}) or {}
        country = acct.get("country")
        # On Express, Stripe also exposes a top-level `payouts_enabled`
        # and a per-capability dict. We surface both for clarity.
        return {
            "ok": True,
            "platform_country": country,
            "platform_charges_enabled": acct.get("charges_enabled"),
            "platform_payouts_enabled": acct.get("payouts_enabled"),
            "instant_payouts_capability": caps.get("instant_payouts"),
            "all_capabilities": caps,
            "guidance": (
                "If 'instant_payouts_capability' is null or 'inactive', request it "
                "via Stripe support: https://support.stripe.com/contact "
                "(category: Connect → request capability instant_payouts). "
                "Without it, Stripe.Payout(method='instant') will fail at "
                "request time with a clear error."
            ),
        }
    except Exception as e:
        return {"ok": False, "error": str(e)[:300]}


@router.post("/admin/cancel-all-active", dependencies=[Depends(_require_dispatch_auth)])
async def admin_cancel_all_active(db: AsyncSession = Depends(get_db)):
    """Emergency: cancel ALL active trips. Requires API key auth.

    Per-trip Firestore sync is fired after commit so every driver app
    listening on trips/sql_<id> is notified and can tear its trip screen
    down. Without this sync the drivers stay visually stuck on a dead
    trip until the next manual refresh.
    """
    active = ["requested", "accepted", "driver_en_route", "arrived", "in_trip"]
    result = await db.execute(select(Trip).where(Trip.status.in_(active)))
    trips = result.scalars().all()
    canceled = []
    from services.promotion_redemptions import settle_promotion_on_cancel
    for t in trips:
        had_driver = bool(t.driver_id or t.driver_assigned_at)
        t.status = "cancelled"
        t.cancel_reason = "cancelled"
        await settle_promotion_on_cancel(db, t, had_driver=had_driver)
        # Free the rider's card hold, like every other cancel (2026-11-18).
        from routers.trips import _release_or_capture_fee_on_cancel
        t.payment_status = await _release_or_capture_fee_on_cancel(t)
        canceled.append(t.id)
    await db.commit()
    if _HAS_FIRESTORE:
        for trip_id in canceled:
            try:
                firestore_sync.sync_trip_status(
                    trip_id=trip_id,
                    status="cancelled",
                    cancel_reason="cancelled",
                    cancelled_by="admin",
                )
            except Exception as e:
                logging.warning(
                    "Firestore bulk-cancel sync failed for trip %d: %s", trip_id, e
                )

    # ── Real-time sync: Socket.IO + FCM per canceled trip ──
    for t in trips:
        # The rider's lock-screen trip card dies with the trip (2026-09-23).
        try:
            from routers.trips import _push_ride_live_activity
            _safe_create_task(_push_ride_live_activity(t.id, "cancelled"))
        except Exception as _la_err:
            logging.warning("[Admin] ride LA end push failed on bulk cancel trip %d: %s", t.id, _la_err)
        try:
            _safe_create_task(emit_trip_status(
                trip_id=t.id,
                status="cancelled",
                extra={
                    "cancel_reason": "cancelled",
                    "cancelled_by": "admin",
                },
            ))
        except Exception as _socket_err:
            logging.warning("[Socket.io] trip_status emit failed on bulk cancel trip %d: %s", t.id, _socket_err)

        try:
            from services.event_bus import event_bus as _ev_bus
            _safe_create_task(_ev_bus.push_trip_update(t.id, {
                "status": "cancelled",
                "trip_id": t.id,
                "cancel_reason": "cancelled",
                "cancelled_by": "admin",
            }))
        except Exception as _sse_err:
            logging.warning("[SSE] trip update push failed on bulk cancel trip %d: %s", t.id, _sse_err)

        try:
            if t.rider_id:
                rider_res = await db.execute(select(User).where(User.id == t.rider_id))
                rider = rider_res.scalar_one_or_none()
                if rider and rider.fcm_token:
                    _safe_create_task(_send_fcm_push_async(
                        rider.fcm_token,
                        title="Viaje cancelado",
                        body="Tu viaje fue cancelado.",
                        title_en="Trip Canceled",
                        body_en="Your trip has been canceled.",
                        locale=user_lang(rider),
                        data={"type": "trip_canceled", "trip_id": str(t.id)},
                    ))
            if t.driver_id:
                driver_res = await db.execute(select(User).where(User.id == t.driver_id))
                driver = driver_res.scalar_one_or_none()
                if driver and driver.fcm_token:
                    copy = _driver_cancel_copy(t)
                    _safe_create_task(_send_fcm_push_async(
                        driver.fcm_token,
                        title=copy["title"],
                        body=copy["body"],
                        title_en=copy["title_en"],
                        body_en=copy["body_en"],
                        locale=user_lang(driver),
                        data={"type": "trip_canceled", "trip_id": str(t.id)},
                    ))
        except Exception as _fcm_err:
            logging.warning("[FCM] push failed on bulk cancel trip %d: %s", t.id, _fcm_err)

    _security_audit_log("ADMIN_BULK_CANCEL", "api", f"canceled={canceled}")
    return {"canceled_count": len(canceled), "trip_ids": canceled}

@router.post("/admin/trips/{trip_id}/cancel", dependencies=[Depends(_require_dispatch_auth)])
async def admin_cancel_trip(trip_id: int, body: AdminCancelTripIn, db: AsyncSession = Depends(get_db)):
    """Dedicated cancel endpoint for the dispatch admin app."""
    reason = body.reason or ""
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.status in ("completed", "cancelled", "canceled"):
        raise HTTPException(400, f"Trip already in terminal state '{trip.status}'")
    had_driver = bool(trip.driver_id or trip.driver_assigned_at)
    # A RESERVATION cancelled from the panel just disappears from the driver's
    # app — no push (owner spec 2026-10-31). A live trip still tells them.
    was_reservation = trip.status in (
        "scheduled", "scheduled_accepted", "scheduled_active")
    trip.status = "cancelled"
    # The rider app shows cancel_reason as-is (older builds verbatim): it
    # must never name dispatch, an operator or admin (owner rule
    # 2026-10-31) — the panel's default "Cancelado por dispatch" included.
    trip.cancel_reason = rider_safe_cancel_reason(reason)
    from services.promotion_redemptions import settle_promotion_on_cancel
    await settle_promotion_on_cancel(db, trip, had_driver=had_driver)
    # Free the rider's card hold (2026-11-18): every other cancel path
    # already did; the panel's Cancelar left the money pinned for ~7 days.
    from routers.trips import _release_or_capture_fee_on_cancel
    trip.payment_status = await _release_or_capture_fee_on_cancel(trip)
    await db.commit()
    # "Último viaje": the driver who marked this trip as their last goes
    # offline now (2026-11-02).
    from services import chain_pause
    await chain_pause.apply_last_trip(db, trip.driver_id, trip.id)
    await db.refresh(trip)
    # The rider's lock-screen trip card dies with the trip (2026-09-23).
    try:
        from routers.trips import _push_ride_live_activity
        _safe_create_task(_push_ride_live_activity(trip.id, "cancelled"))
    except Exception as _la_err:
        logging.warning("[Admin] ride LA end push failed for trip %d: %s",
                        trip.id, _la_err)
    if _HAS_FIRESTORE:
        try:
            firestore_sync.sync_trip_status(
                trip_id=trip.id, status=trip.status,
                cancel_reason=trip.cancel_reason,
                cancelled_by="admin",
            )
        except Exception as e:
            logging.warning("Firestore cancel sync failed: %s", e)

    # ── Real-time sync: Socket.IO + FCM + SSE ──
    # Notify rider and driver (if assigned) that the trip was cancelled
    try:
        _safe_create_task(emit_trip_status(
            trip_id=trip.id,
            status="cancelled",
            extra={
                "cancel_reason": trip.cancel_reason,
                "cancelled_by": "admin",
            },
        ))
    except Exception as _socket_err:
        logging.warning("[Socket.io] trip_status emit failed on admin cancel: %s", _socket_err)

    try:
        from services.event_bus import event_bus as _ev_bus
        _safe_create_task(_ev_bus.push_trip_update(trip.id, {
            "status": "cancelled",
            "trip_id": trip.id,
            "cancel_reason": trip.cancel_reason,
            "cancelled_by": "admin",
        }))
    except Exception as _sse_err:
        logging.warning("[SSE] trip update push failed on admin cancel: %s", _sse_err)

    try:
        rider_res = await db.execute(select(User).where(User.id == trip.rider_id))
        rider = rider_res.scalar_one_or_none()
        if rider and rider.fcm_token:
            _safe_create_task(_send_fcm_push_async(
                rider.fcm_token,
                title="Viaje cancelado",
                body="Tu viaje fue cancelado.",
                title_en="Trip Canceled",
                body_en="Your trip has been canceled.",
                locale=user_lang(rider),
                data={"type": "trip_canceled", "trip_id": str(trip.id)},
            ))
        if trip.driver_id and not was_reservation:
            driver_res = await db.execute(select(User).where(User.id == trip.driver_id))
            driver = driver_res.scalar_one_or_none()
            if driver and driver.fcm_token:
                copy = _driver_cancel_copy(trip)
                _safe_create_task(_send_fcm_push_async(
                    driver.fcm_token,
                    title=copy["title"],
                    body=copy["body"],
                    title_en=copy["title_en"],
                    body_en=copy["body_en"],
                    locale=user_lang(driver),
                    data={"type": "trip_canceled", "trip_id": str(trip.id)},
                ))
    except Exception as _fcm_err:
        logging.warning("[FCM] push failed on admin cancel: %s", _fcm_err)

    _security_audit_log("ADMIN_TRIP_CANCELLED", "admin", f"trip_id={trip_id} reason={reason}")
    return _trip_dict(trip)


@router.post("/admin/trips/{trip_id}/accept", dependencies=[Depends(_require_dispatch_auth)])
async def admin_accept_trip(trip_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Dedicated accept/assign-driver endpoint for the dispatch admin app."""
    body = await request.json()
    driver_id = body.get("driver_id")
    if not driver_id:
        raise HTTPException(400, "driver_id is required")
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    # A VIP waiting for the owner's approval of the driver's % (2026-12-14).
    from services.driver_share_policy import guard_offerable
    guard_offerable(trip, "admin_accept")
    # Verify driver exists and is a driver
    driver_r = await db.execute(select(User).where(User.id == driver_id))
    driver = driver_r.scalar_one_or_none()
    if not driver or driver.role != "driver":
        raise HTTPException(404, "Driver not found")

    # Priority OFFER instead of force-accept: the trip is only assigned if
    # the driver affirmatively accepts (independent-contractor requirement,
    # Fla. Stat. § 627.748(9) — no unilateral assignment of work).
    from routers.dispatch import _send_offer_to_driver  # lazy: dispatch imports _pricing_config from this module
    rider_r = await db.execute(select(User).where(User.id == trip.rider_id))
    rider = rider_r.scalar_one_or_none()
    rider_name = (f"{rider.first_name or ''} {rider.last_name or ''}".strip() if rider else "") or "Rider"
    rider_phone = (rider.phone or "") if rider else ""
    rider_photo = (_abs_photo_url(rider.photo_url) or "") if rider else ""

    offer = await _send_offer_to_driver(
        db, trip, driver, rider_name, rider_phone, rider_photo,
    )
    logging.info("[Admin] Priority offer for trip %d sent to driver %d (accept endpoint)", trip_id, driver_id)
    _security_audit_log("ADMIN_TRIP_OFFERED", "admin", f"trip_id={trip_id} driver_id={driver_id}")
    return {
        "status": "offer_sent",
        "trip_id": trip.id,
        "driver_id": driver_id,
        "offer_id": offer.id,
    }


# ── Cascade deletes ───────────────────────────────────────────
# Postgres enforces every ForeignKey with NO ACTION, so deleting a trip or
# a user that anything points at died with an IntegrityError and the panel
# showed a bare 500. These helpers remove the children first, inside the
# caller's transaction.

_ACTIVE_TRIP_STATES = ("requested", "driver_en_route", "arrived", "in_trip")


async def _purge_trips_cascade(db: AsyncSession, trip_ids: list) -> None:
    """Delete trips and every row that references them (children first)."""
    if not trip_ids:
        return
    # An agency's billing row (2026-12-22): a billed trip (completed or with a
    # late-cancel fee) is on an invoice and must not vanish; any other one
    # (an unbilled cancel) takes its row with it.
    from models.database import AgencyTrip
    billed = (await db.execute(
        select(AgencyTrip.trip_id).join(Trip, Trip.id == AgencyTrip.trip_id).where(
            AgencyTrip.trip_id.in_(trip_ids),
            or_(Trip.status == "completed", AgencyTrip.fee_cents > 0)))).scalars().all()
    if billed:
        raise HTTPException(409, f"Viaje de agencia ya facturado ({', '.join(f'#{i}' for i in billed)}): no se puede borrar.")
    await db.execute(delete(AgencyTrip).where(AgencyTrip.trip_id.in_(trip_ids)))
    # The cruise-cash ledger keeps its history — just unlink the trip.
    await db.execute(
        update(CruiseCashTransaction)
        .where(CruiseCashTransaction.ref_trip_id.in_(trip_ids))
        .values(ref_trip_id=None)
    )
    # Promotion redemptions and their usage counters keep their history too;
    # only the trip link goes away (prod: rider_promotion_redemptions_trip_id_fkey).
    await db.execute(
        update(RiderPromotionRedemption)
        .where(RiderPromotionRedemption.trip_id.in_(trip_ids))
        .values(trip_id=None)
    )
    # Zero-tolerance audit rows hang off the complaints about these trips.
    complaint_ids = select(ZeroToleranceComplaint.id).where(
        ZeroToleranceComplaint.trip_id.in_(trip_ids)).scalar_subquery()
    await db.execute(delete(ZeroToleranceAudit).where(
        ZeroToleranceAudit.complaint_id.in_(complaint_ids)))
    for model in (FareSplit, DispatchOffer, Rating, ChatMessage,
                  SmsLog, EmailLog, ZeroToleranceComplaint):
        await db.execute(delete(model).where(model.trip_id.in_(trip_ids)))
    await db.execute(delete(Trip).where(Trip.id.in_(trip_ids)))


async def _purge_user_cascade(db: AsyncSession, user_id: int) -> None:
    """Delete every row that references this user, then their trips' rows."""
    # Other users may point at this one through the referral self-FKs.
    await db.execute(
        update(User).where(User.referred_by == user_id).values(referred_by=None)
    )
    await db.execute(
        update(User)
        .where(User.referred_by_user_id == user_id)
        .values(referred_by_user_id=None)
    )
    # Support threads: messages and action requests hang off the chat.
    chat_ids = select(SupportChat.id).where(
        SupportChat.user_id == user_id).scalar_subquery()
    await db.execute(delete(SupportMessage).where(
        or_(SupportMessage.chat_id.in_(chat_ids),
            SupportMessage.sender_id == user_id)))
    await db.execute(delete(ActionRequest).where(
        or_(ActionRequest.chat_id.in_(chat_ids),
            ActionRequest.user_id == user_id)))
    await db.execute(delete(SupportChat).where(SupportChat.user_id == user_id))
    # Rows that reference the user on either side of a relationship.
    await db.execute(delete(FareSplit).where(
        or_(FareSplit.requester_id == user_id, FareSplit.invitee_id == user_id)))
    await db.execute(delete(DispatchOffer).where(DispatchOffer.driver_id == user_id))
    await db.execute(delete(Rating).where(
        or_(Rating.from_user_id == user_id, Rating.to_user_id == user_id)))
    await db.execute(delete(ChatMessage).where(
        or_(ChatMessage.sender_id == user_id, ChatMessage.receiver_id == user_id)))
    # Other users' cruise-cash entries may point at this user's referrals —
    # unlink them before the Referral rows go.
    referral_ids = select(Referral.id).where(
        or_(Referral.referrer_id == user_id,
            Referral.referee_id == user_id)).scalar_subquery()
    await db.execute(
        update(CruiseCashTransaction)
        .where(CruiseCashTransaction.ref_referral_id.in_(referral_ids))
        .values(ref_referral_id=None)
    )
    await db.execute(delete(Referral).where(
        or_(Referral.referrer_id == user_id, Referral.referee_id == user_id)))
    await db.execute(delete(DriverReferral).where(
        or_(DriverReferral.referrer_driver_id == user_id,
            DriverReferral.referred_driver_id == user_id)))
    await db.execute(delete(CruiseCashTransaction).where(
        or_(CruiseCashTransaction.user_id == user_id,
            CruiseCashTransaction.counterparty_user_id == user_id)))
    # Audit rows hang off the complaints filed by/against this user.
    user_complaint_ids = select(ZeroToleranceComplaint.id).where(
        or_(ZeroToleranceComplaint.driver_id == user_id,
            ZeroToleranceComplaint.rider_id == user_id)).scalar_subquery()
    await db.execute(delete(ZeroToleranceAudit).where(
        ZeroToleranceAudit.complaint_id.in_(user_complaint_ids)))
    await db.execute(delete(ZeroToleranceComplaint).where(
        or_(ZeroToleranceComplaint.driver_id == user_id,
            ZeroToleranceComplaint.rider_id == user_id)))
    await db.execute(delete(DriverIncentive).where(
        DriverIncentive.driver_id == user_id))
    await db.execute(delete(DriverLocationHistory).where(
        DriverLocationHistory.driver_id == user_id))
    await db.execute(delete(StoreOrder).where(StoreOrder.driver_id == user_id))
    # Wallet history references the wallet, not the user directly.
    wallet_ids = select(Wallet.id).where(
        Wallet.user_id == user_id).scalar_subquery()
    await db.execute(delete(WalletTransaction).where(
        WalletTransaction.wallet_id.in_(wallet_ids)))
    # Plain user_id children. Document must precede Vehicle: the prod DB
    # carries a documents.vehicle_id FK the ORM never declared, so deleting
    # the vehicle first died on a FK violation and the panel got a bare 500.
    for model in (ConsentLog, SummaryOfRightsDelivery, PayoutMethod,
                  RiderPaymentMethod, Wallet, Cashout, Document, Vehicle,
                  Notification, PasswordResetToken, FavoriteLocation,
                  RevokedToken, CruiseCashBalance, LoginActivity):
        await db.execute(delete(model).where(model.user_id == user_id))
    # Pricing/promotion rows and targeted reservations also reference the user.
    await db.execute(
        update(Trip)
        .where(or_(
            Trip.rider_id == user_id,
            Trip.driver_id == user_id,
            Trip.scheduled_target_driver_id == user_id,
        ))
        .values(
            pricing_quote_id=None,
            promotion_redemption_id=None,
            scheduled_target_driver_id=None,
        )
    )
    await db.execute(delete(RiderPromotionRedemption).where(
        RiderPromotionRedemption.rider_id == user_id))
    await db.execute(delete(RiderPromotionUsage).where(
        RiderPromotionUsage.rider_id == user_id))
    await db.execute(delete(RiderPromotionGrantRider).where(
        RiderPromotionGrantRider.rider_id == user_id))
    await db.execute(delete(RideQuote).where(RideQuote.rider_id == user_id))
    # Trips they rode or drove, and everything hanging off those trips
    # (counterparty ratings, chat messages, offers to other drivers…).
    trip_ids = (await db.execute(
        select(Trip.id).where(
            or_(Trip.rider_id == user_id, Trip.driver_id == user_id))
    )).scalars().all()
    await _purge_trips_cascade(db, trip_ids)


def earnings_to_take_back(trip) -> float:
    """What this trip put on the driver's balance — the nightly reconcile's
    own rule (completed, or cancelled with earnings; never payout_excluded).
    driver_earnings already holds the tip and any platform credit."""
    if not trip.driver_id or getattr(trip, "payout_excluded", False):
        return 0.0
    amount = round(float(trip.driver_earnings or 0.0), 2)
    if amount <= 0 or trip.status not in ("completed", "cancelled"):
        return 0.0
    return amount


async def delete_trip_and_take_back(db: AsyncSession, trip_id: int) -> dict:
    """Delete one trip and take back from its driver what it paid him
    (2026-12-10, owner: trip #846 was finished by mistake — "eliminalo y
    actualiza las ganancias de rodrigo"). Before this the delete left the
    money on the driver: the Monday payout paid a trip that no longer exists
    and the nightly reconcile reported drift. A balance already paid out goes
    negative and the next trips settle it."""
    trip = (await db.execute(
        select(Trip).where(Trip.id == trip_id).with_for_update()
    )).scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    if trip.status in _ACTIVE_TRIP_STATES:
        raise HTTPException(
            400, f"Trip is '{trip.status}' — cancel it before deleting")
    taken_back = earnings_to_take_back(trip)
    driver_id = trip.driver_id
    if taken_back > 0:
        driver = (await db.execute(
            select(User).where(User.id == driver_id).with_for_update()
        )).scalar_one_or_none()
        if driver is None:
            taken_back = 0.0
        else:
            driver.pending_balance = round(float(driver.pending_balance or 0.0) - taken_back, 2)
            driver.total_earnings = round(float(driver.total_earnings or 0.0) - taken_back, 2)
    await _purge_trips_cascade(db, [trip_id])
    await db.commit()
    if _HAS_FIRESTORE:
        try:
            firestore_sync.delete_trip(trip_id)
        except Exception as e:
            logging.error("Firestore trip delete sync failed: %s", e)
    _security_audit_log(
        "ADMIN_TRIP_DELETED", "admin",
        f"trip_id={trip_id} driver_id={driver_id} earnings_taken_back={taken_back:.2f}")
    return {"deleted": True, "driver_id": driver_id, "driver_earnings_taken_back": taken_back}


@router.delete("/admin/trips/{trip_id}", dependencies=[Depends(_require_dispatch_auth)])
async def admin_delete_trip(trip_id: int, db: AsyncSession = Depends(get_db)):
    """Delete a trip from the dispatch panel, with all its dependent rows,
    and take back from the driver what it paid him."""
    return await delete_trip_and_take_back(db, trip_id)

@router.get("/admin/stats", dependencies=[Depends(_require_dispatch_auth)])
async def admin_dashboard_stats(db: AsyncSession = Depends(get_db)):
    """Dashboard statistics for the dispatch panel. Uses SQL aggregates for speed."""
    now = datetime.now(timezone.utc)
    today_start = now.replace(hour=0, minute=0, second=0, microsecond=0)
    week_start = today_start - timedelta(days=today_start.weekday())
    month_start = now.replace(day=1, hour=0, minute=0, second=0, microsecond=0)

    # â”€â”€ All trip stats in ONE query using conditional aggregates â”€â”€
    trip_stats_q = await db.execute(
        select(
            # Today
            func.sum(case((Trip.created_at >= today_start, 1), else_=0)).label("today_trips"),
            func.sum(case((and_(Trip.created_at >= today_start, Trip.status == "completed"), 1), else_=0)).label("today_completed"),
            func.sum(case((and_(Trip.created_at >= today_start, Trip.status.in_(["canceled", "cancelled"])), 1), else_=0)).label("today_cancelled"),
            func.coalesce(func.sum(case((and_(Trip.created_at >= today_start, Trip.status == "completed"), Trip.fare), else_=0)), 0).label("today_revenue"),
            # Week
            func.sum(case((Trip.created_at >= week_start, 1), else_=0)).label("week_trips"),
            func.coalesce(func.sum(case((and_(Trip.created_at >= week_start, Trip.status == "completed"), Trip.fare), else_=0)), 0).label("week_revenue"),
            # Month
            func.sum(case((Trip.created_at >= month_start, 1), else_=0)).label("month_trips"),
            func.coalesce(func.sum(case((and_(Trip.created_at >= month_start, Trip.status == "completed"), Trip.fare), else_=0)), 0).label("month_revenue"),
            # Active
            func.sum(case((Trip.status.in_(["requested", "driver_en_route", "arrived", "in_trip"]), 1), else_=0)).label("active_trips"),
            # Total
            func.count().label("total_trips"),
        )
    )
    ts = trip_stats_q.one()

    # â”€â”€ User counts in ONE query â”€â”€
    user_stats_q = await db.execute(
        select(
            func.count().label("total_users"),
            func.sum(case((User.role == "rider", 1), else_=0)).label("total_riders"),
            func.sum(case((User.role == "driver", 1), else_=0)).label("total_drivers"),
            func.sum(case((and_(User.role == "driver", User.is_online == True), 1), else_=0)).label("online_drivers"),
            func.sum(case((User.verification_status == "pending", 1), else_=0)).label("pending_verifications"),
        )
    )
    us = user_stats_q.one()

    # Open chats
    open_chats_q = await db.execute(select(func.count()).select_from(SupportChat).where(SupportChat.status == "open"))
    open_chats = open_chats_q.scalar() or 0

    return {
        "total_users": us.total_users or 0,
        "total_drivers": us.total_drivers or 0,
        "total_riders": us.total_riders or 0,
        "open_chats": open_chats,
        "pending_verifications": us.pending_verifications or 0,
        "total_trips": ts.total_trips or 0,
        "today_trips": ts.today_trips or 0,
        "today_revenue": float(ts.today_revenue or 0),
        "today_completed": ts.today_completed or 0,
        "today_cancelled": ts.today_cancelled or 0,
        "week_trips": ts.week_trips or 0,
        "week_revenue": float(ts.week_revenue or 0),
        "month_trips": ts.month_trips or 0,
        "month_revenue": float(ts.month_revenue or 0),
        "active_trips": ts.active_trips or 0,
        "online_drivers": us.online_drivers or 0,
        "completion_rate": round((ts.today_completed or 0) / max(ts.today_trips or 0, 1) * 100, 1),
    }

@router.post("/admin/dispatch", dependencies=[Depends(_require_dispatch_auth)])
async def admin_dispatch_trip(request: Request, db: AsyncSession = Depends(get_db)):
    """Dispatch a trip to the nearest available driver. Uses haversine distance."""
    body = await request.json()
    trip_id = body.get("trip_id")
    if not trip_id:
        raise HTTPException(400, "trip_id required")
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")

    # Find nearest online driver â€” bounding box pre-filter in SQL
    _search_radius = 30  # km
    _lat_delta = _search_radius / 111.0
    _lng_delta = _search_radius / (111.0 * max(math.cos(math.radians(trip.pickup_lat)), 0.01))
    drivers_q = await db.execute(
        select(User).where(
            User.role == "driver", User.is_online == True,
            User.status.in_(ACTIVE_ACCOUNT_STATUSES),
            User.lat.isnot(None), User.lng.isnot(None),
            User.lat >= trip.pickup_lat - _lat_delta, User.lat <= trip.pickup_lat + _lat_delta,
            User.lng >= trip.pickup_lng - _lng_delta, User.lng <= trip.pickup_lng + _lng_delta,
        )
    )
    drivers = drivers_q.scalars().all()
    if not drivers:
        raise HTTPException(404, "No drivers available")

    def haversine(lat1, lng1, lat2, lng2):
        R = 6371
        dlat = math.radians(lat2 - lat1)
        dlng = math.radians(lng2 - lng1)
        a = math.sin(dlat/2)**2 + math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) * math.sin(dlng/2)**2
        return R * 2 * math.asin(math.sqrt(a))

    best = None
    best_dist = float('inf')
    for d in drivers:
        if d.lat and d.lng:
            dist = haversine(trip.pickup_lat, trip.pickup_lng, d.lat, d.lng)
            if dist < best_dist:
                best_dist = dist
                best = d

    if not best:
        raise HTTPException(404, "No drivers with location available")

    # Assign driver
    trip.driver_id = best.id
    trip.status = "driver_en_route"
    await db.commit()
    await db.refresh(trip)
    from services import cancel_fee as _cancel_fee
    _cancel_fee.remember_approach(trip.id, best.id)

    if _HAS_FIRESTORE:
        try:
            rider_r = await db.execute(select(User).where(User.id == trip.rider_id))
            rider = rider_r.scalar_one_or_none()
            firestore_sync.sync_trip(
                trip_id=trip.id, rider_id=trip.rider_id,
                rider_name=f"{rider.first_name} {rider.last_name}" if rider else "Unknown",
                rider_phone=rider.phone or "" if rider else "",
                pickup_address=trip.pickup_address, pickup_lat=trip.pickup_lat, pickup_lng=trip.pickup_lng,
                dropoff_address=trip.dropoff_address, dropoff_lat=trip.dropoff_lat, dropoff_lng=trip.dropoff_lng,
                status=trip.status, fare=trip.fare, vehicle_type=trip.vehicle_type,
                created_at=trip.created_at, scheduled_at=trip.scheduled_at,
                driver_id=best.id,
                driver_name=f"{best.first_name} {best.last_name}",
                driver_phone=best.phone or "",
                pickup_zone=trip.pickup_zone, notes=trip.notes,
            )
        except Exception as e:
            logging.warning("Firestore dispatch sync failed: %s", e)

    _security_audit_log("ADMIN_DISPATCH", "admin", f"trip_id={trip_id} driver_id={best.id} distance_km={round(best_dist, 2)}")
    return {
        "trip": _trip_dict(trip),
        "driver": _user_dict(best),
        "distance_km": round(best_dist, 2),
    }


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  ADMIN ï¿½ Verification Review
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

@router.get("/admin/verifications", dependencies=[Depends(_require_dispatch_auth)])
async def admin_list_verifications(
    status: Optional[str] = None,
    limit: int = 100, offset: int = Query(0, ge=0, le=10000),
    user_id: Optional[int] = Query(None, ge=1),
    include_ocr: bool = False,
    db: AsyncSession = Depends(get_db),
):
    """List verification requests. Optionally filter by status (pending/approved/rejected).

    `user_id` narrows the list to one person. With `include_ocr=true` AND a
    `user_id` (Verificación, 2026-12-14) that one row also carries the text
    the app read from the rider's ID and whether the account name is in it —
    never for the whole queue (the live queue polls this list every few
    seconds) and never logged.
    """
    query = select(User).where(User.verification_status != "none")
    if user_id is not None:
        query = query.where(User.id == user_id)
    if status:
        query = query.where(User.verification_status == status)
    query = query.order_by(User.id.desc()).offset(offset).limit(limit)
    result = await db.execute(query)
    users = result.scalars().all()
    if include_ocr and user_id is not None:
        from utils.helpers import _name_matches

        def _ocr_fields(u) -> dict:
            text = (getattr(u, "verification_ocr_text", None) or "").strip()
            if not text:
                return {"verification_ocr_text": None, "ocr_name_matches": None}
            account = f"{u.first_name or ''} {u.last_name or ''}".strip()
            return {
                "verification_ocr_text": text,
                "ocr_name_matches": _name_matches(account, text) if account else None,
            }
    else:
        def _ocr_fields(u) -> dict:
            return {}
    return [{
        "user_id": u.id,
        "first_name": u.first_name,
        "last_name": u.last_name,
        "email": u.email,
        "phone": u.phone,
        "photo_url": u.photo_url,
        "role": u.role,
        "verification_status": u.verification_status,
        "verification_reason": u.verification_reason,
        "id_document_type": u.id_document_type,
        "id_photo_url": u.id_photo_url,
        "selfie_url": u.selfie_url,
        "license_front_url": u.license_front_url,
        "license_back_url": u.license_back_url,
        "vehicle_registration_url": u.vehicle_registration_url,
        "insurance_url": u.insurance_url,
        "registration_photo_url": getattr(u, 'registration_photo_url', None),
        "video_url": u.video_url,
        "is_verified": u.is_verified,
        "verified_at": u.verified_at.isoformat() if u.verified_at else None,
        # Panel: la ficha de Verificación muestra la ciudad de trabajo y la
        # fecha de nacimiento del driver (2026-10-17 user spec) — el roster
        # /admin/users ya los lleva; esta cola los necesita igual.
        "drive_city": getattr(u, 'drive_city', None),
        "drive_state": getattr(u, 'drive_state', None),
        "date_of_birth": u.date_of_birth.isoformat() if getattr(u, 'date_of_birth', None) else None,
        # The panel sorts its verification queue by submission date; without
        # the account creation date these rows carried submittedAt=null and
        # sank to the bottom of the list regardless of how recent they were.
        "created_at": u.created_at.isoformat() if u.created_at else None,
        **_ocr_fields(u),
    } for u in users]


@router.patch("/admin/verifications/{user_id}", dependencies=[Depends(_require_dispatch_auth)])
async def admin_review_verification(user_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Approve or reject a user's verification. Body: {action: 'approve'|'reject', reason: '...'}"""
    body = await request.json()
    action = body.get("action")
    reason = body.get("reason", "")
    if action not in ("approve", "reject"):
        raise HTTPException(400, "action must be 'approve' or 'reject'")

    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalar_one_or_none()
    if not user:
        raise HTTPException(404, "User not found")

    if action == "approve":
        user.verification_status = "approved"
        user.is_verified = True
        user.verified_at = datetime.now(timezone.utc)
        user.verification_reason = None
        # A rider approved from "Sin identificación" (owner 2026-12-10) never
        # sent an ID: say so in the audit log, one line per approval.
        if body.get("without_id") is True:
            _security_audit_log(
                "ADMIN_RIDER_APPROVED_NO_ID", "admin",
                f"user_id={user_id} role={user.role or '?'}")
        # Same as /auth/dispatch-approve: a stranded waitlist word in the
        # account column would keep refusing every GO.
        if (user.status or "").lower() in STRANDED_REVIEW_STATUSES:
            user.status = "active"
    else:
        user.verification_status = "rejected"
        user.is_verified = False
        user.verification_reason = reason

    await db.commit()

    # Sync to Firestore (atomic batch write to ALL 3 collections)
    if _HAS_FIRESTORE:
        try:
            firestore_sync.write_approval(
                user_id=user_id,
                action=action,
                reason=user.verification_reason,
                role=user.role or "driver",
            )
        except Exception as e:
            logging.warning("Firestore verification sync failed: %s", e)

    # Fire-and-forget real-time push (Socket.IO + FCM) so the user's device
    # sees the decision instantly, even when backgrounded or the Firestore
    # listener is not attached (e.g. home screen after reinstall).
    is_driver = (user.role or "") == "driver"
    es = user_lang(user) == "es"
    try:
        await notify_user(
            user_id,
            "account_status_changed",
            {
                "status": action,
                "role": user.role or "driver",
                "reason": reason if action == "reject" else None,
                "message": (
                    ("¡Tu solicitud de driver fue aprobada!" if es
                     else "Your driver application has been approved!")
                    if action == "approve" and is_driver
                    else ("¡Tu cuenta fue verificada!" if es
                          else "Your account has been verified!")
                    if action == "approve"
                    else ("Tu solicitud no fue aprobada." if es
                          else "Your application was not approved.")
                ),
            },
        )
        logging.info("[ADMIN-VERIFY] Socket.IO push sent to user %d (%s)", user_id, action)
    except Exception as e:
        logging.warning("[ADMIN-VERIFY] Socket.IO push failed: %s", e)

    try:
        # title/body se resuelven ANTES del canal — el SMS fallback (sin
        # token) los necesita igual que el push.
        if action == "approve":
            if is_driver:
                title = "¡Aprobado! 🎉" if es else "You're Approved! 🎉"
                body = ("¡Bienvenido a la familia Cruise! Abre la app para empezar a manejar." if es
                        else "Welcome to the Cruise family! Open the app to start driving.")
            else:
                title = "Cuenta verificada ✓" if es else "Account Verified ✓"
                body = ("Tu identidad ha sido verificada. Ya puedes pedir viajes." if es
                        else "Your identity has been verified. You can now request rides.")
            payload_type = "driver_approved" if is_driver else "rider_approved"
        else:
            title = "Actualización de verificación" if es else "Verification Update"
            body = reason or ("Tu verificación no fue aprobada. Inténtalo de nuevo." if es
                              else "Your verification was not approved. Please try again.")
            payload_type = "driver_rejected" if is_driver else "rider_rejected"
        if user.fcm_token:
            # NOTE: the `await` that used to sit here made this
            # _safe_create_task(None) — _send_fcm_push_async returns None — which
            # raised TypeError on every approval and got logged by the handler
            # below as "FCM push failed", masking the real outcome and skipping
            # the info log. Pass the coroutine itself, as the log wording implies.
            _safe_create_task(
                _send_fcm_push_async(
                    user.fcm_token,
                    title,
                    body,
                    {"type": payload_type, "user_id": str(user_id), "reason": reason or ""},
                ),
                name=f"admin_verify_push_{user_id}",
            )
            logging.info("[ADMIN-VERIFY] FCM push queued for user %d (%s)", user_id, action)
        elif user.phone:
            # Sin token (app nunca abierta, permiso negado, token en otra
            # cuenta del mismo teléfono): el SMS es el canal que siempre
            # tiene — el signup es OTP por teléfono (2026-10-17 user spec).
            await send_sms_async(user.phone, f"Cruise — {title}: {body}")
            logging.info("[ADMIN-VERIFY] SMS fallback sent to user %d (%s)", user_id, action)
    except Exception as e:
        logging.warning("[ADMIN-VERIFY] FCM/SMS failed: %s", e)

    _security_audit_log("ADMIN_VERIFICATION", "admin", f"user_id={user_id} action={action} reason={reason}")
    return {
        "user_id": user_id,
        "verification_status": user.verification_status,
        "is_verified": user.is_verified,
        "status": user.verification_status,
        "approval_status": user.verification_status,
    }


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  ADMIN ï¿½ User Detail, Edit, Delete, Documents, Photos
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

# Identity uploads that live as plain User fields → the Document row each
# should have so dispatch can review them one by one. The liveness video is
# its OWN row (biometric_video) — it used to be shadowed by the selfie still.
# The license enters from license_front_url so legacy drivers whose license
# only ever landed on the user columns (the /auth/verify flow) get a
# reviewable row too; one row covers the whole license (front + back).
_IDENTITY_DOC_SOURCES = (
    ("profile_photo", "photo_url"),
    ("drivers_license", "license_front_url"),
    ("id_document", "id_photo_url"),
    ("selfie", "selfie_url"),
    ("biometric_video", "video_url"),
)


async def _ensure_identity_doc_rows(db, user) -> None:
    """Create missing pending identity rows and refresh the profile-photo
    URL from User.photo_url. Existing review decisions and rejection reasons
    are never changed.

    Dedup (2026-10-14, panel report "aparece doble"): for a DRIVER the
    identity document IS the driver's license — id_photo_url carries the
    license photo. A license-type row already exists → no id_document row;
    and a duplicate created by this backfill earlier (same file as the
    license row) is removed on read. Riders have no license row — their
    id_document stays (it's their whole KYC).

    Concurrency guard (2026-10-17, prod: 18 drivers with the profile_photo
    row DUPLICATED 3 ms apart): the panel opens the person page with
    parallel GET /admin/users/{id} requests — both read "no row" before
    either commits and both inserted. A per-user advisory xact lock
    serializes the backfill: the second request waits, then sees the row
    the first created. SQLite (tests) has no advisory locks — no-op there."""
    try:
        from sqlalchemy import text as _text
        await db.execute(
            _text("SELECT pg_advisory_xact_lock(:k)"),
            {"k": 770_000_000 + int(user.id)},
        )
    except Exception:
        pass
    try:
        result = await db.execute(
            select(Document).where(Document.user_id == user.id))
        existing = result.scalars().all()
        have = {d.doc_type for d in existing}
        license_paths = {
            d.file_path for d in existing
            if d.doc_type in ("drivers_license", "driver_license", "license")
        }
        # The license photo on the user columns counts as "has license" too:
        # the backfill below turns license_front_url into the license row, so
        # the id_document row must never appear beside it (same photo — the
        # "aparece doble" panel report).
        user_license_files = {
            p for p in (getattr(user, "license_front_url", None),
                        getattr(user, "license_back_url", None)) if p
        }
        has_license = bool(license_paths) or bool(user_license_files)

        # Remove a duplicate id_document that is literally the license file.
        removed = False
        for d in existing:
            if (d.doc_type == "id_document"
                    and d.file_path
                    and (d.file_path in license_paths
                         or d.file_path in user_license_files)):
                await db.delete(d)
                have.discard("id_document")
                removed = True
        if removed:
            await db.commit()

        changed = False
        current_photo = getattr(user, "photo_url", None)
        if current_photo:
            for d in existing:
                if (d.doc_type == "profile_photo"
                        and d.vehicle_id is None
                        and d.file_path != current_photo):
                    d.file_path = current_photo
                    d.updated_at = datetime.now(timezone.utc)
                    changed = True
        for doc_type, attr in _IDENTITY_DOC_SOURCES:
            if doc_type in have:
                continue
            # A driver with a license on file never gets an id_document row.
            if doc_type == "id_document" and has_license:
                continue
            url = getattr(user, attr, None)
            if not url:
                continue
            db.add(Document(
                user_id=user.id,
                vehicle_id=None,
                doc_type=doc_type,
                status="pending",
                file_path=url,
            ))
            have.add(doc_type)
            changed = True
        if changed:
            await db.commit()
    except Exception as e:
        logging.warning("[Admin] identity doc backfill failed (user %s): %s",
                        getattr(user, "id", "?"), e)


@router.get("/admin/users/{user_id}", dependencies=[Depends(_require_dispatch_auth)])
async def admin_get_user(user_id: int, db: AsyncSession = Depends(get_db)):
    """Get full user detail including documents and photo URL."""
    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalar_one_or_none()
    if not user:
        raise HTTPException(404, "User not found")
    # The identity uploads (profile photo, ID, biometric selfie) live as
    # plain user fields with no Document row, so dispatch could never approve
    # them separately (2026-10-14 user spec: "poder aprobar todos los
    # documentos por separado, así como está seguro, registración y
    # licencia"). Read-time backfill: every present upload gets its pending
    # row and the existing per-document approve/reject + push machinery
    # covers it. Idempotent, fail-soft — a write failure never breaks the
    # read.
    await _ensure_identity_doc_rows(db, user)
    # Get documents
    docs_result = await db.execute(
        select(Document).where(Document.user_id == user_id).order_by(Document.created_at.desc())
    )
    docs = docs_result.scalars().all()
    # Deleted vehicles stay in history, but never in the editable fleet.
    veh_result = await db.execute(
        select(Vehicle).where(
            Vehicle.user_id == user_id,
            Vehicle.archived_at.is_(None),
        ).order_by(Vehicle.created_at.asc())
    )
    vehicles = veh_result.scalars().all()
    archived_result = await db.execute(
        select(Vehicle).where(
            Vehicle.user_id == user_id,
            Vehicle.archived_at.is_not(None),
        ).order_by(Vehicle.created_at.asc())
    )
    archived_vehicles = archived_result.scalars().all()
    ud = _user_dict(user)
    ud["documents"] = [_doc_dict(d) for d in docs]
    from services.vehicle_eligibility import vehicle_document_status
    single_vehicle = len(vehicles) <= 1
    vehicle_payload = []
    for vehicle in vehicles:
        data = _vehicle_dict(vehicle)
        if getattr(vehicle, "plate_pending_review", False):
            status = await vehicle_document_status(db, user, vehicle, single_vehicle)
            data["plate_pending_review"] = "registration" not in status["approved_document_types"]
        vehicle_payload.append(data)
    ud["vehicles"] = vehicle_payload
    ud["archived_vehicles"] = [_vehicle_dict(v) for v in archived_vehicles]
    ud["has_password"] = user.password_hash is not None and len(user.password_hash) > 0
    ud["created_at"] = user.created_at.isoformat() if user.created_at else None
    # Password reset available but never expose plaintext (security best practice)
    ud["password_reset_available"] = True  # Admin can send password reset link
    # SSN is encrypted on backend, never exposed to admin (compliance)
    ud["ssn_provided"] = is_ssn_provided(user.ssn)  # Just indicate if SSN was collected
    ud["ssn_masked"] = get_ssn_masked(user.ssn)  # ***-**-1234, safe to display
    # Dispatch bank card (2026-10-27, owner spec): the ficha must show the
    # driver's weekly-ACH bank (or its absence) — display_name only ever has
    # bank + last4, never full numbers.
    if (user.role or "").lower() == "driver":
        pm_result = await db.execute(
            select(PayoutMethod).where(PayoutMethod.user_id == user_id)
        )
        ud["payout_methods"] = [
            {
                "id": p.id,
                "method_type": p.method_type,
                # Bank + last 4 only — the internal [ext:ba_...] id is ours.
                "display_name": (p.display_name or "").split("[ext:")[0].strip(),
                "is_default": bool(p.is_default),
                "created_at": p.created_at.isoformat() if p.created_at else None,
            }
            for p in pm_result.scalars().all()
        ]
        ud["has_connect"] = bool(user.stripe_connect_id)
    return ud


@router.post("/admin/users/{user_id}/payout-bank", dependencies=[Depends(_require_dispatch_auth)])
async def admin_attach_payout_bank(
    user_id: int, request: Request, db: AsyncSession = Depends(get_db),
):
    """Dispatch-assisted bank link (2026-10-27, owner spec): attach or REPLACE
    the driver's weekly-ACH bank from the ficha, reusing the exact pipeline
    the app uses (server-side tokenization in routers.drivers). The operator
    types the numbers over TLS; they are never logged and never stored —
    only the Stripe external account and the bank+last4 display survive.
    """
    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalar_one_or_none()
    if user is None:
        raise HTTPException(404, "User not found")
    if (user.role or "").lower() != "driver":
        raise HTTPException(400, "Only drivers have payout banks")
    body = await request.json()
    if not isinstance(body, dict):
        raise HTTPException(400, "Body must be an object")
    body.setdefault("set_default", True)

    if body.get("replace"):
        # One bank at a time, same rule as the app: detach the old external
        # account (its id rides in display_name as [ext:ba_...]) and drop the
        # local row BEFORE the new attach, so no duplicate banks linger.
        import stripe as _stripe
        from config import STRIPE_SECRET
        _stripe.api_key = STRIPE_SECRET
        old_rows = (await db.execute(
            select(PayoutMethod).where(
                PayoutMethod.user_id == user.id,
                PayoutMethod.method_type == "bank_account",
            )
        )).scalars().all()
        for row in old_rows:
            display = row.display_name or ""
            ext_id = (
                display.split("[ext:", 1)[1].rstrip("]")
                if "[ext:" in display else None
            )
            if ext_id and user.stripe_connect_id:
                try:
                    _stripe.Account.delete_external_account(
                        user.stripe_connect_id, ext_id)
                except Exception as exc:
                    # Fail-soft: an already-gone external account must not
                    # block the replacement.
                    logging.warning(
                        "[AdminBank] detach %s for user %s failed: %s",
                        ext_id, user.id, exc)
            await db.delete(row)
        await db.commit()

    from routers.drivers import add_bank_account_payout
    pm = await add_bank_account_payout(request, body, user=user, db=db)
    _security_audit_log(
        "ADMIN_BANK_LINK", "admin",
        f"user_id={user.id} replace={bool(body.get('replace'))} "
        f"display={pm.get('display_name', '')}",
    )
    return pm


@router.get("/admin/users/{user_id}/ssn", dependencies=[Depends(_require_dispatch_auth)])
async def admin_get_user_ssn(user_id: int, db: AsyncSession = Depends(get_db)):
    """Reveal a user's full SSN. Restricted to dispatch superadmin (enforced
    client-side by role + re-authentication). Every reveal is audit-logged.
    NEVER log the decrypted value."""
    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalar_one_or_none()
    if not user:
        raise HTTPException(404, "User not found")
    if not is_ssn_provided(user.ssn):
        return {"ssn": None, "ssn_masked": None, "ssn_provided": False}
    full = decrypt_ssn(user.ssn)
    if not full:
        raise HTTPException(500, "SSN could not be decrypted")
    _security_audit_log("ADMIN_SSN_REVEAL", "admin", f"user_id={user_id}")
    return {
        "ssn": format_ssn_for_display(full),
        "ssn_masked": get_ssn_masked(user.ssn),
        "ssn_provided": True,
    }


@router.patch("/admin/users/{user_id}", dependencies=[Depends(_require_dispatch_auth)])
async def admin_update_user(user_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Update user fields from dispatch admin. Syncs changes to Firestore."""
    body = await request.json()
    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalar_one_or_none()
    if not user:
        raise HTTPException(404, "User not found")
    if "phone" in body:
        body["phone"] = await _admin_phone_or_raise(db, user, body["phone"])
    # Allowed editable fields
    for key in ("first_name", "last_name", "email", "phone", "status"):
        if key in body:
            _sanitize_string(str(body[key]))
            if key == "status":
                # This endpoint used to write `status` verbatim, unlike
                # PATCH /admin/users/{id}/status which whitelists it. That is
                # how "approved" — a verification word — ended up in the
                # account-status column, and an approved driver silently lost
                # the right to go online. Fold it to what it meant; refuse
                # anything that is not a status at all.
                normalised = normalise_account_status(body[key])
                if normalised is None:
                    raise HTTPException(
                        400,
                        f"Invalid status '{body[key]}'. Allowed: "
                        f"{', '.join(SETTABLE_ACCOUNT_STATUSES)}",
                    )
                user.status = normalised
                continue
            if key in ("first_name", "last_name"):
                setattr(user, key, _strip_accents(str(body[key])))
            else:
                setattr(user, key, body[key])
    # Handle password reset — requires explicit confirmation flag
    # to prevent accidental or malicious password changes
    if "password" in body and body["password"]:
        if not body.get("confirm_password_change"):
            raise HTTPException(400, "Password changes require confirm_password_change=true")
        # NOTE: the password is deliberately NOT passed through
        # _sanitize_string(). That filter rejects ; & | ` $ as command
        # injection, which is the right check for a name or an address but
        # wrong for a password: this value is never interpolated into a shell
        # or a query, it goes straight to pwd.hash(). Running it here meant the
        # panel answered "Invalid input detected" to exactly the strongest
        # passwords an operator could pick.
        pw = body["password"]
        if len(pw) < 8:
            raise HTTPException(400, "Password must be at least 8 characters")
        if not any(c.isupper() for c in pw):
            raise HTTPException(400, "Password must contain at least one uppercase letter")
        if not any(c.isdigit() for c in pw):
            raise HTTPException(400, "Password must contain at least one digit")
        user.password_hash = pwd.hash(body["password"])
    if any(key in body for key in ("vehicle_type", "plate_number", "plate_state")):
        payload_data = {}
        if "vehicle_type" in body:
            payload_data["vehicle_type"] = body["vehicle_type"]
        if "plate_number" in body:
            payload_data["plate"] = body["plate_number"]
        if "plate_state" in body:
            payload_data["plate_state"] = body["plate_state"]
        try:
            payload = AdminVehicleUpdateIn(**payload_data)
        except ValidationError as exc:
            raise HTTPException(400, str(exc)) from exc
        data = payload.model_dump(exclude_unset=True)
        for key in ("vehicle_type", "plate"):
            if key in data and data[key] is None:
                raise HTTPException(400, f"{key} cannot be null")
        result = await db.execute(select(Vehicle).where(
            Vehicle.user_id == user.id,
            Vehicle.is_active == True,
            Vehicle.archived_at.is_(None),
        ))
        vehicle = result.scalar_one_or_none()
        if not vehicle:
            raise HTTPException(404, "No active vehicle to update")
        for key, value in data.items():
            setattr(vehicle, key, value)
        user.plate_number = vehicle.plate
        user.plate_state = vehicle.plate_state
    await db.commit()
    await db.refresh(user)
    # Sync to Firestore
    if _HAS_FIRESTORE:
        try:
            collection = "drivers" if user.role == "driver" else "clients"
            if user.role == "driver":
                firestore_sync.sync_driver(
                    user_id=user.id, first_name=user.first_name,
                    last_name=user.last_name, phone=user.phone or "",
                    email=user.email, photo_url=user.photo_url,
                    has_password=user.password_hash is not None and len(user.password_hash or "") > 0,
                    is_verified=user.is_verified or False,
                    id_photo_url=user.id_photo_url,
                    selfie_url=user.selfie_url,
                    license_front_url=user.license_front_url,
                    license_back_url=user.license_back_url,
                    insurance_url=user.insurance_url,
                    video_url=user.video_url,
                    status=user.status or "active",
                )
            else:
                firestore_sync.sync_client(
                    user_id=user.id, first_name=user.first_name,
                    last_name=user.last_name, phone=user.phone or "",
                    email=user.email, photo_url=user.photo_url,
                    role=user.role,
                    has_password=user.password_hash is not None and len(user.password_hash or "") > 0,
                    is_verified=user.is_verified or False,
                    id_photo_url=user.id_photo_url,
                    selfie_url=user.selfie_url,
                    status=user.status or "active",
                    is_online=user.is_online or False,
                )
        except Exception as e:
            logging.warning("Firestore user edit sync failed: %s", e)
    _security_audit_log("ADMIN_USER_EDIT", "admin", f"user_id={user_id} fields={list(body.keys())}")
    shown = {"first_name", "last_name", "email", "phone",
             "vehicle_type", "plate_number", "plate_state"} & set(body.keys())
    if shown:
        await _tell_app_profile_changed(user.id, shown)
    return _user_dict(user)


@router.delete("/admin/users/{user_id}", dependencies=[Depends(_require_dispatch_auth)])
async def admin_delete_user(user_id: int, db: AsyncSession = Depends(get_db)):
    """Permanently delete a user, their documents and every row that
    references them (trips, ratings, chats, wallets…). Syncs to Firestore."""
    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalar_one_or_none()
    if not user:
        raise HTTPException(404, "User not found")
    role = user.role
    # Remove uploaded files from disk before their rows go.
    docs_result = await db.execute(
        select(Document).where(Document.user_id == user_id))
    for doc in docs_result.scalars().all():
        if doc.file_path:
            fpath = os.path.join(os.path.dirname(os.path.abspath(__file__)), doc.file_path.lstrip("/"))
            if os.path.exists(fpath):
                os.remove(fpath)
    if user.photo_url:
        photo_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), user.photo_url.lstrip("/"))
        if os.path.exists(photo_path):
            os.remove(photo_path)
    await _terminate_account_session(db, user, "deleted")
    await _purge_user_cascade(db, user_id)
    await db.execute(delete(User).where(User.id == user_id))
    await db.commit()
    # Sync to Firestore
    if _HAS_FIRESTORE:
        try:
            collection = "drivers" if role == "driver" else "clients"
            firestore_sync.delete_user(user_id, collection)
        except Exception as e:
            logging.warning("Firestore delete sync failed: %s", e)
    _security_audit_log("ADMIN_USER_DELETED", "admin", f"user_id={user_id}")
    return {"deleted": True}


@router.delete("/admin/users", dependencies=[Depends(_require_dispatch_auth)])
async def admin_delete_all_users(db: AsyncSession = Depends(get_db)):
    """DISABLED â€” Mass deletion is too dangerous for a single API call."""
    raise HTTPException(403, "Mass user deletion is disabled. Delete users individually.")


@router.post("/admin/users/bulk-status", dependencies=[Depends(_require_dispatch_auth)])
async def admin_bulk_update_user_status(
    request: Request,
    db: AsyncSession = Depends(get_db),
):
    """Bulk update status for multiple users."""
    data = await request.json()
    user_ids = data.get("user_ids", [])
    status = data.get("status", "")

    if not user_ids or not status:
        raise HTTPException(400, "user_ids and status are required")

    _ALLOWED_STATUSES = ("active", "inactive", "suspended", "blocked", "deleted", "deactivated", "pending_deletion")
    if status not in _ALLOWED_STATUSES:
        raise HTTPException(400, f"Invalid status: {status}. Must be one of: {', '.join(_ALLOWED_STATUSES)}")

    updated = 0
    for user_id in user_ids:
        result = await db.execute(select(User).where(User.id == user_id))
        user = result.scalar_one_or_none()
        if user:
            user.status = status
            db.add(user)
            updated += 1

            # Sync to Firestore
            if _HAS_FIRESTORE:
                try:
                    collection = "drivers" if user.role == "driver" else "clients"
                    firestore_sync.sync_user_status(user_id, status, collection)
                except Exception as e:
                    logging.warning("Firestore bulk status sync failed: %s", e)

    await db.commit()
    for user_id in user_ids:
        result = await db.execute(select(User).where(User.id == user_id))
        user = result.scalar_one_or_none()
        if user:
            await _terminate_account_session(db, user, status)
    _security_audit_log("ADMIN_BULK_STATUS_UPDATE", "admin", f"updated={updated}, status={status}")
    return {"updated": updated, "status": status}


@router.get("/admin/users/{user_id}/chats", dependencies=[Depends(_require_dispatch_auth)])
async def admin_get_user_chats(user_id: int, db: AsyncSession = Depends(get_db)):
    """Get all support chats for a specific user (history)."""
    result = await db.execute(
        select(SupportChat).where(SupportChat.user_id == user_id)
        .order_by(SupportChat.created_at.desc())
    )
    chats = result.scalars().all()
    out = []
    for c in chats:
        last_msg_r = await db.execute(
            select(SupportMessage).where(SupportMessage.chat_id == c.id)
            .order_by(SupportMessage.created_at.desc()).limit(1)
        )
        last_msg = last_msg_r.scalar_one_or_none()
        out.append({
            "id": c.id, "user_id": c.user_id, "status": c.status,
            "subject": c.subject, "agent_name": c.agent_name,
            "last_message": last_msg.message if last_msg else None,
            "last_message_at": last_msg.created_at.isoformat() if last_msg and last_msg.created_at else None,
            "created_at": c.created_at.isoformat() if c.created_at else None,
            "updated_at": c.updated_at.isoformat() if c.updated_at else None,
        })
    return out


@router.get("/admin/users/{user_id}/documents", dependencies=[Depends(_require_dispatch_auth)])
async def admin_get_user_documents(user_id: int, db: AsyncSession = Depends(get_db)):
    """Get all documents for a specific user."""
    result = await db.execute(
        select(Document).where(Document.user_id == user_id).order_by(Document.created_at.desc())
    )
    docs = result.scalars().all()
    return [_doc_dict(d) for d in docs]


@router.get("/admin/users/{user_id}/payment-methods", dependencies=[Depends(_require_dispatch_auth)])
async def admin_get_rider_payment_methods(user_id: int, db: AsyncSession = Depends(get_db)):
    """Get all saved payment methods for a specific rider (dispatch view)."""
    result = await db.execute(
        select(RiderPaymentMethod).where(RiderPaymentMethod.user_id == user_id).order_by(RiderPaymentMethod.created_at)
    )
    return [{"id": p.id, "method_type": p.method_type, "display_name": p.display_name,
             "is_default": p.is_default,
             "created_at": p.created_at.isoformat() if p.created_at else None}
            for p in result.scalars().all()]

@router.post("/admin/surge/update", dependencies=[Depends(_require_dispatch_auth)])
async def update_surge_zone(zone_name: str = Body(...), center_lat: float = Body(...), center_lng: float = Body(...), surge_multiplier: float = Body(...), radius_km: float = Body(2.0), db: AsyncSession = Depends(get_db)):
    """Admin: Update or create surge zone."""
    result = await db.execute(select(SurgeZone).where(SurgeZone.zone_name == zone_name))
    zone = result.scalar_one_or_none()
    if zone:
        zone.surge_multiplier = surge_multiplier
        zone.center_lat = center_lat
        zone.center_lng = center_lng
        zone.radius_km = radius_km
        zone.updated_at = datetime.now(timezone.utc)
    else:
        zone = SurgeZone(zone_name=zone_name, center_lat=center_lat, center_lng=center_lng, surge_multiplier=surge_multiplier, radius_km=radius_km)
        db.add(zone)
    await db.commit()
    return {"status": "ok", "zone": zone_name, "multiplier": surge_multiplier}


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  ADMIN DASHBOARD ENDPOINTS
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

_LIVE_MAP_TRIP_STATUSES = (
    "requested", "accepted", "driver_en_route", "arrived", "in_trip",
    "scheduled_active",
)


_RIDER_PRESENCE_MAX_AGE = timedelta(seconds=120)


def _rider_display_name(user: User) -> str:
    return f"{user.first_name or ''} {user.last_name or ''}".strip()


def _as_utc(value: datetime) -> datetime:
    if value.tzinfo is None:
        return value.replace(tzinfo=timezone.utc)
    return value.astimezone(timezone.utc)


async def _online_riders_snapshot(db: AsyncSession):
    now = datetime.now(timezone.utc)
    rider_ids = await rider_presence_registry.recent_rider_ids(now.timestamp())
    if not rider_ids:
        return []
    rows = (await db.execute(
        select(User).where(
            User.id.in_(rider_ids),
            User.role == "rider",
            User.status.in_(ACTIVE_ACCOUNT_STATUSES),
            User.is_online == True,
            User.privacy_location == True,
            User.lat.isnot(None),
            User.lng.isnot(None),
            User.last_active_at.isnot(None),
        )
    )).scalars().all()
    riders = []
    for user in rows:
        last_seen = _as_utc(user.last_active_at)
        if now - last_seen > _RIDER_PRESENCE_MAX_AGE:
            continue
        riders.append({
            "id": user.id,
            "name": _rider_display_name(user),
            "lat": round(user.lat, 2),
            "lng": round(user.lng, 2),
            "last_seen": last_seen.isoformat(),
            "photo_url": _abs_photo_url(user.photo_url) or None,
        })
    return riders


async def _online_drivers_snapshot(db: AsyncSession):
    rows = (await db.execute(
        select(User, Vehicle).outerjoin(
            Vehicle, and_(
                Vehicle.user_id == User.id,
                Vehicle.is_active == True,
            )
        ).where(and_(User.role == "driver", User.is_online == True))
    )).all()
    driver_ids = [user.id for user, _vehicle in rows]
    trip_by_driver: dict[int, int] = {}
    rating_by_driver: dict[int, float] = {}
    if driver_ids:
        trip_rows = (await db.execute(
            select(Trip.id, Trip.driver_id)
            .where(
                Trip.driver_id.in_(driver_ids),
                Trip.status.in_(_LIVE_MAP_TRIP_STATUSES),
            )
            .order_by(Trip.id.desc())
        )).all()
        for trip_id, driver_id in trip_rows:
            trip_by_driver.setdefault(driver_id, trip_id)
        rating_rows = (await db.execute(
            select(Rating.to_user_id, func.avg(Rating.stars))
            .where(
                Rating.to_user_id.in_(driver_ids),
                Rating.from_user_id != Rating.to_user_id,
            )
            .group_by(Rating.to_user_id)
        )).all()
        rating_by_driver = {
            driver_id: round(float(average), 1) if average else 0.0
            for driver_id, average in rating_rows
        }
        # The fleet panel's "Buscando viaje" list waits since the later of
        # going online and the end of the driver's last trip.
        finished_rows = (await db.execute(
            select(Trip.driver_id,
                   func.max(func.coalesce(Trip.completed_at, Trip.updated_at)))
            .where(
                Trip.driver_id.in_(driver_ids),
                Trip.status.in_(("completed", "cancelled")),
            )
            .group_by(Trip.driver_id)
        )).all()
        finished_by_driver = {
            driver_id: finished_at for driver_id, finished_at in finished_rows
        }
    else:
        finished_by_driver = {}

    drivers = []
    for user, vehicle in rows:
        trip_id = trip_by_driver.get(user.id)
        place = nearest_city(user.lat, user.lng)
        waiting_since = max(
            (stamp for stamp in (user.online_since,
                                 finished_by_driver.get(user.id))
             if stamp is not None),
            key=_as_utc,
            default=None,
        )
        drivers.append({
            "id": user.id,
            "name": f"{user.first_name or ''} {user.last_name or ''}".strip(),
            "phone": user.phone,
            "photo_url": _abs_photo_url(user.photo_url) or None,
            "lat": user.lat,
            "lng": user.lng,
            "rating": rating_by_driver.get(user.id, 0.0),
            "vehicle": {
                "make": vehicle.make,
                "model": vehicle.model,
                "color": vehicle.color,
                "plate": vehicle.plate,
            } if vehicle else None,
            "on_trip": trip_id is not None,
            "trip_id": trip_id,
            "last_updated": (
                user.last_active_at.isoformat() if user.last_active_at else None
            ),
            "state": place[0] if place else None,
            "city": place[1] if place else None,
            "waiting_since": (
                _as_utc(waiting_since).isoformat() if waiting_since else None
            ),
        })
    return {"drivers": drivers}


@router.get("/admin/drivers/online", dependencies=[Depends(_require_dispatch_auth)])
async def get_online_drivers(db: AsyncSession = Depends(get_db)):
    return await _online_drivers_snapshot(db)


@router.get("/admin/drivers/live", dependencies=[Depends(_require_dispatch_auth)])
async def stream_live_drivers(
    request: Request, db: AsyncSession = Depends(get_db),
):
    queue = event_bus.subscribe_dispatch()
    try:
        snapshot = await _online_drivers_snapshot(db)
        snapshot["riders"] = await _online_riders_snapshot(db)
    except Exception:
        event_bus.unsubscribe_dispatch(queue)
        raise

    async def _generate():
        # How much this stream actually carried (owner 2026-11-17: "no me
        # aparecen en tiempo real"): one line when it closes, to tell a
        # stream that delivered fixes from one that only pinged.
        opened = time.time()
        sent = {"driver_location": 0, "ping": 0, "other": 0}
        try:
            yield f"event: snapshot\ndata: {json.dumps(snapshot)}\n\n"
            while True:
                if await request.is_disconnected():
                    break
                # A queue the bus dropped (full) never gets another event:
                # end the stream so the panel reconnects with a fresh
                # snapshot instead of trusting a line that only pings.
                if not event_bus.is_dispatch_subscribed(queue) and queue.empty():
                    break
                try:
                    event = await asyncio.wait_for(queue.get(), timeout=10.0)
                    event_bus.mark_active(queue)
                    evt_type = event.get("type", "message")
                    evt_data = event.get("data", event)
                    yield f"event: {evt_type}\ndata: {json.dumps(evt_data)}\n\n"
                    sent["driver_location" if evt_type == "driver_location" else "other"] += 1
                except asyncio.TimeoutError:
                    yield f"event: ping\ndata: {{\"ts\": {time.time()}}}\n\n"
                    sent["ping"] += 1
        finally:
            event_bus.unsubscribe_dispatch(queue)
            lasted = time.time() - opened
            if lasted > 5:
                logging.info("[LiveStream] closed after %.0f s: %d positions, %d other, %d pings",
                             lasted, sent["driver_location"], sent["other"], sent["ping"])

    return StreamingResponse(
        _generate(),
        media_type="text/event-stream",
        headers={
            "Cache-Control": "no-cache",
            "Content-Encoding": "identity",
            "Connection": "keep-alive",
            "X-Accel-Buffering": "no",
        },
    )


def _live_trip_payload(trip: Trip, rider: User | None,
                       driver: User | None) -> dict:
    driver_info = None
    if driver:
        driver_info = {
            "id": driver.id,
            "name": f"{driver.first_name or ''} {driver.last_name or ''}".strip(),
            "phone": driver.phone,
            "lat": driver.lat,
            "lng": driver.lng,
        }
    rider_name, rider_phone = _resolve_rider_display(trip, rider)
    is_web = bool(
        getattr(trip, "guest_first_name", None)
        or getattr(trip, "guest_last_name", None)
        or getattr(trip, "guest_phone", None)
    )
    return {
        "id": trip.id,
        "status": trip.status,
        "pickup": {
            "address": trip.pickup_address,
            "lat": trip.pickup_lat,
            "lng": trip.pickup_lng,
        },
        "dropoff": {
            "address": trip.dropoff_address,
            "lat": trip.dropoff_lat,
            "lng": trip.dropoff_lng,
        },
        "rider": {
            "id": rider.id if rider else None,
            "name": rider_name or "Rider",
            "phone": rider_phone or "",
            "is_guest": is_web,
            "photo_url": (_abs_photo_url(rider.photo_url) or None) if rider else None,
        },
        "driver": driver_info,
        "fare": trip.fare,
        "original_fare_cents": trip.original_fare_cents,
        "rider_promo_total_cents": trip.rider_promo_total_cents,
        "driver_fare_cents": trip.driver_fare_cents,
        "platform_credit_cents": trip.platform_credit_cents,
        "platform_credit_applied_cents": trip.platform_credit_applied_cents,
        "cruise_cash_cents": trip.cruise_cash_cents,
        "funding_source": trip.funding_source,
        "pricing_version": trip.pricing_version,
        "quoted_distance_miles": trip.quoted_distance_miles,
        "created_at": trip.created_at.isoformat() if trip.created_at else None,
        "vehicle_type": trip.vehicle_type,
        "is_web_booking": False,
        "source": "app" if (rider or is_web) else "system",
    }


@router.get("/admin/trips/active", dependencies=[Depends(_require_dispatch_auth)])
async def get_active_trips(db: AsyncSession = Depends(get_db)):
    RiderAlias = aliased(User)
    DriverAlias = aliased(User)
    result = await db.execute(
        select(Trip, RiderAlias, DriverAlias)
        .outerjoin(RiderAlias, RiderAlias.id == Trip.rider_id)
        .outerjoin(DriverAlias, DriverAlias.id == Trip.driver_id)
        .where(Trip.status.in_(_LIVE_MAP_TRIP_STATUSES))
        .order_by(Trip.created_at.desc(), Trip.id.desc())
    )
    return {
        "trips": [
            _live_trip_payload(trip, rider, driver)
            for trip, rider, driver in result.all()
        ]
    }


@router.get("/admin/drivers/{driver_id}/active-trip",
            dependencies=[Depends(_require_dispatch_auth)])
async def get_driver_active_trip(driver_id: int,
                                 db: AsyncSession = Depends(get_db)):
    RiderAlias = aliased(User)
    DriverAlias = aliased(User)
    result = await db.execute(
        select(Trip, RiderAlias, DriverAlias)
        .outerjoin(RiderAlias, RiderAlias.id == Trip.rider_id)
        .outerjoin(DriverAlias, DriverAlias.id == Trip.driver_id)
        .where(
            Trip.driver_id == driver_id,
            Trip.status.in_(_LIVE_MAP_TRIP_STATUSES),
        )
        .order_by(Trip.created_at.desc(), Trip.id.desc())
        .limit(1)
    )
    row = result.first()
    if row is None:
        return {"trip": None, "route": None, "route_status": "no_trip"}
    trip, rider, driver = row
    from services import dispatch_map_routes
    try:
        route = await dispatch_map_routes.route_for_trip(trip, driver)
    except Exception as exc:
        logging.warning("[Admin] selected-trip route failed: %s",
                        type(exc).__name__)
        route = {"route": None, "route_status": "route_unavailable"}
    return {"trip": _live_trip_payload(trip, rider, driver), **route}

@router.get("/admin/zones/sectors",
            dependencies=[Depends(_require_dispatch_auth)])
async def admin_get_zone_sectors(db: AsyncSession = Depends(get_db)):
    from routers.system import get_zone_sectors
    return await get_zone_sectors(db)


@router.get("/admin/heatmap", dependencies=[Depends(_require_dispatch_auth)])
async def get_heatmap_data(
    hours: int = Query(2, description="Hours of data to include"),
    db: AsyncSession = Depends(get_db)
):
    """Get heatmap data for pickup locations."""
    try:
        since = datetime.now(timezone.utc) - timedelta(hours=hours)
        
        result = await db.execute(
            select(Trip.pickup_lat, Trip.pickup_lng, func.count(Trip.id))
            .where(Trip.created_at >= since, Trip.pickup_lat.isnot(None))
            .group_by(Trip.pickup_lat, Trip.pickup_lng)
            .order_by(func.count(Trip.id).desc())
            .limit(500)
        )
        
        heatmap_points = [
            {"lat": lat, "lng": lng, "weight": count}
            for lat, lng, count in result.all()
        ]
        
        return {
            "points": heatmap_points,
            "hours": hours,
            "total": len(heatmap_points),
        }
    except Exception as e:
        logging.error("[Admin] Error getting heatmap data: %s", e)
        raise HTTPException(500, f"Error getting heatmap: {str(e)}")


@router.post("/admin/trips/assign", dependencies=[Depends(_require_dispatch_auth)])
async def admin_assign_driver(
    trip_id: int = Query(...),
    driver_id: int = Query(...),
    db: AsyncSession = Depends(get_db)
):
    """Manually assign a driver to a trip (admin override)."""
    try:
        # Get trip with row-level lock to prevent race with auto-dispatch
        trip_result = await db.execute(
            select(Trip).where(Trip.id == trip_id).with_for_update()
        )
        trip = trip_result.scalar_one_or_none()
        if not trip:
            raise HTTPException(404, "Trip not found")
        # A VIP waiting for the owner's approval of the driver's % (2026-12-14).
        from services.driver_share_policy import guard_offerable
        guard_offerable(trip, "admin_assign")
        
        # Get driver
        driver_result = await db.execute(
            select(User).where(and_(User.id == driver_id, User.role == "driver"))
        )
        driver = driver_result.scalar_one_or_none()
        if not driver:
            raise HTTPException(404, "Driver not found")
        
        # Check if driver is online
        if not driver.is_online:
            raise HTTPException(400, "Driver is offline")
        
        # Create or update dispatch offer (also lock pending offers)
        existing = await db.execute(
            select(DispatchOffer).where(
                and_(DispatchOffer.trip_id == trip_id, DispatchOffer.status == "pending")
            ).with_for_update()
        )
        for offer in existing.scalars().all():
            offer.status = "expired"

        # Priority OFFER instead of force-assignment: the trip is only
        # assigned if the driver affirmatively accepts. Unilateral
        # assignment of work undermines the independent-contractor
        # classification (Fla. Stat. § 627.748(9)).
        from routers.dispatch import _send_offer_to_driver  # lazy: dispatch imports _pricing_config from this module
        rider_res = await db.execute(select(User).where(User.id == trip.rider_id))
        rider = rider_res.scalar_one_or_none()
        rider_name = (f"{rider.first_name or ''} {rider.last_name or ''}".strip() if rider else "") or "Rider"
        rider_phone = (rider.phone or "") if rider else ""
        rider_photo = (_abs_photo_url(rider.photo_url) or "") if rider else ""

        new_offer = await _send_offer_to_driver(
            db, trip, driver, rider_name, rider_phone, rider_photo,
        )

        logging.info("[Admin] Priority offer for trip %d sent to driver %d", trip_id, driver_id)
        _security_audit_log("ADMIN_TRIP_OFFERED", "admin", f"trip_id={trip_id} driver_id={driver_id}")
        return {
            "status": "offer_sent",
            "trip_id": trip_id,
            "driver_id": driver_id,
            "offer_id": new_offer.id,
        }
    except HTTPException:
        raise
    except Exception as e:
        logging.error("[Admin] Error assigning driver: %s", e)
        raise HTTPException(500, f"Error assigning driver: {str(e)}")

@router.post("/admin/drivers/message", dependencies=[Depends(_require_dispatch_auth)])
async def message_driver(
    driver_id: int = Query(...),
    message: str = Query(...),
    db: AsyncSession = Depends(get_db)
):
    """Send a message to a driver (stored in Firestore for real-time delivery)."""
    try:
        driver_result = await db.execute(select(User).where(User.id == driver_id))
        driver = driver_result.scalar_one_or_none()
        if not driver:
            raise HTTPException(404, "Driver not found")
        
        # Store message in Firestore for real-time sync
        if _HAS_FIRESTORE:
            try:
                firestore_sync.send_driver_message(driver_id, message)
            except Exception as e:
                logging.warning("[Admin] Firestore message failed: %s", e)
        
        logging.info("[Admin] Message sent to driver %d", driver_id)
        
        return {"status": "sent", "driver_id": driver_id, "message": message}
    except HTTPException:
        raise
    except Exception as e:
        logging.error("[Admin] Error messaging driver: %s", e)
        raise HTTPException(500, f"Error sending message: {str(e)}")

# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  ADMIN â€” INCENTIVE CREATION
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

@router.post("/admin/incentives/create", dependencies=[Depends(_require_dispatch_auth)])
async def create_driver_incentive(
    driver_id: int = Body(...), incentive_type: str = Body(...), title: str = Body(...),
    target_trips: int = Body(...), bonus_amount: float = Body(...), expires_hours: int = Body(168),
    db: AsyncSession = Depends(get_db)
):
    """Admin: Create a driver incentive/quest."""
    incentive = DriverIncentive(
        driver_id=driver_id, incentive_type=incentive_type, title=title,
        description=f"Complete {target_trips} trips to earn ${bonus_amount:.2f}",
        target_trips=target_trips, bonus_amount=bonus_amount,
        expires_at=datetime.now(timezone.utc) + timedelta(hours=expires_hours)
    )
    db.add(incentive)
    await db.commit()
    return {"status": "created", "incentive_id": incentive.id}

# ══════════════════════════════════════════════════════════
#  ADMIN — PUSH NOTIFICATIONS
# ══════════════════════════════════════════════════════════

@router.get("/admin/notification-recipients", dependencies=[Depends(_require_dispatch_auth)])
async def admin_notification_recipients(
    role: str = Query(..., pattern="^(driver|rider)$"),
    search: Optional[str] = Query(None, max_length=120),
    online: str = Query("all", pattern="^(all|online|offline)$"),
    limit: int = Query(500, ge=1, le=500),
    offset: int = Query(0, ge=0, le=10000),
    db: AsyncSession = Depends(get_db),
):
    """Return lightweight recipients for the dispatch notification picker."""
    query = (
        select(User, Vehicle)
        .outerjoin(Vehicle, and_(
            Vehicle.user_id == User.id,
            Vehicle.is_active == True,
            Vehicle.archived_at.is_(None),
        ))
        .where(User.role == role)
    )
    if online == "online":
        query = query.where(User.is_online == True)
    elif online == "offline":
        query = query.where(or_(User.is_online == False, User.is_online.is_(None)))
    if search and search.strip():
        term = search.strip().lower()
        full_name = (
            func.coalesce(User.first_name, "") + " " +
            func.coalesce(User.last_name, "")
        )
        text_columns = [
            User.first_name, User.last_name, User.email, User.phone,
            User.drive_city, User.drive_state, User.plate_number,
            User.plate_state, User.platform, User.status,
            User.verification_status, User.app_version, User.device_model,
            User.os_version, User.cruise_level, Vehicle.make, Vehicle.model,
            Vehicle.color, Vehicle.plate, Vehicle.plate_state,
            Vehicle.vehicle_type, Vehicle.vin,
        ]
        conditions = [
            func.lower(func.coalesce(column, "")).contains(term, autoescape=True)
            for column in text_columns
        ]
        conditions.extend([
            func.lower(full_name).contains(term, autoescape=True),
            cast(User.id, String).contains(term, autoescape=True),
            cast(Vehicle.year, String).contains(term, autoescape=True),
        ])
        query = query.where(or_(*conditions))

    result = await db.execute(
        query.order_by(User.id.desc(), Vehicle.id.desc()).offset(offset).limit(limit)
    )
    rows = result.all()
    recipients = []
    seen = set()
    for user, vehicle in rows:
        if user.id in seen:
            continue
        seen.add(user.id)
        recipients.append({
            "id": user.id,
            "first_name": user.first_name,
            "last_name": user.last_name,
            "email": user.email,
            "phone": user.phone,
            "role": user.role,
            "photo_url": _abs_photo_url(user.photo_url),
            "drive_city": user.drive_city,
            "drive_state": user.drive_state,
            "plate_number": user.plate_number,
            "plate_state": user.plate_state,
            "platform": user.platform,
            "status": user.status,
            "verification_status": user.verification_status,
            "app_version": user.app_version,
            "has_fcm": bool(user.fcm_token),
            "is_online": bool(user.is_online),
            "vehicle": None if vehicle is None else {
                "make": vehicle.make,
                "model": vehicle.model,
                "year": vehicle.year,
                "color": vehicle.color,
                "plate": vehicle.plate,
                "plate_state": vehicle.plate_state,
                "vehicle_type": vehicle.vehicle_type,
            },
        })
    return {"items": recipients, "has_more": len(rows) == limit}


@router.post("/admin/notifications/send", dependencies=[Depends(_require_dispatch_auth)])
async def admin_send_notification(
    payload: AdminNotificationIn,
    db: AsyncSession = Depends(get_db),
):
    """Persist a dispatch notification and dispatch its push when possible."""
    result = await db.execute(select(User).where(User.id == payload.user_id))
    user = result.scalar_one_or_none()
    if not user:
        raise HTTPException(404, "User not found")
    if user.role not in ("driver", "rider"):
        raise HTTPException(400, "Recipient must be a driver or rider")

    notification = Notification(
        user_id=user.id,
        title=payload.title,
        body=payload.body,
        notif_type="dispatch_notification",
        is_read=False,
    )
    db.add(notification)
    await db.flush()
    notification_id = notification.id
    data = dict(payload.data or {})
    data["type"] = "dispatch_notification"
    data["notification_id"] = str(notification_id)
    notification.data = json.dumps(data, ensure_ascii=False)
    await db.commit()

    delivery = "inbox_only"
    if user.fcm_token:
        # Awaiting hands the message to FCM before the panel reports success;
        # actual device delivery is still not confirmed by this response.
        try:
            await _send_fcm_push_async(user.fcm_token, payload.title, payload.body, data)
            delivery = "dispatched"
        except Exception as exc:
            logging.warning(
                "[Admin] Push failed for user %d; inbox notification %d remains available: %s",
                user.id, notification_id, exc,
            )
    logging.info(
        "[Admin] Notification %d saved for user %d (%s)",
        notification_id, user.id, delivery,
    )
    _security_audit_log(
        "ADMIN_NOTIFICATION_SENT", "admin",
        f"user_id={user.id} role={user.role} delivery={delivery} notification_id={notification_id}",
    )
    return {"ok": True, "delivery": delivery, "notification_id": notification_id}


@router.post("/admin/notifications/broadcast/drivers", dependencies=[Depends(_require_dispatch_auth)])
async def admin_broadcast_drivers(
    title: str = Body(...),
    body: str = Body(...),
    data: Optional[dict] = Body(None),
    db: AsyncSession = Depends(get_db),
):
    """Broadcast a push notification to every driver with an FCM token.

    Online AND offline (2026-10-26, user spec): announcements like "update
    the app" must reach the whole fleet — FCM delivers to the offline phone
    when it wakes. Only ride offers stay online-gated, never announcements.
    """
    result = await db.execute(
        select(User).where(
            and_(
                User.role == "driver",
                User.fcm_token.isnot(None),
            )
        )
    )
    drivers = result.scalars().all()
    # Fire-and-forget per recipient: one slow/stale token must not stall the
    # whole broadcast request. Delivery is therefore NOT confirmed here —
    # the counter below is "queued", not "delivered".
    queued = 0
    for driver in drivers:
        _safe_create_task(
            _send_fcm_push_async(driver.fcm_token, title, body, data),
            name=f"admin_broadcast_driver_{driver.id}",
        )
        queued += 1
    logging.info("[Admin] Broadcast queued for %d drivers", queued)
    # "sent" kept for backwards compatibility with the dispatch panel.
    return {"ok": True, "sent": queued, "queued": queued, "delivery": "queued"}


@router.post("/admin/notifications/broadcast/riders", dependencies=[Depends(_require_dispatch_auth)])
async def admin_broadcast_riders(
    title: str = Body(...),
    body: str = Body(...),
    data: Optional[dict] = Body(None),
    db: AsyncSession = Depends(get_db),
):
    """Broadcast a push notification to all riders with an FCM token."""
    result = await db.execute(
        select(User).where(
            and_(
                User.role == "rider",
                User.fcm_token.isnot(None),
            )
        )
    )
    riders = result.scalars().all()
    # Fire-and-forget per recipient — see admin_broadcast_drivers for rationale.
    queued = 0
    for rider in riders:
        _safe_create_task(
            _send_fcm_push_async(rider.fcm_token, title, body, data),
            name=f"admin_broadcast_rider_{rider.id}",
        )
        queued += 1
    logging.info("[Admin] Broadcast queued for %d riders", queued)
    # "sent" kept for backwards compatibility with the dispatch panel.
    return {"ok": True, "sent": queued, "queued": queued, "delivery": "queued"}


# ══════════════════════════════════════════════════════════
#  ADMIN — Pricing Configuration
# ══════════════════════════════════════════════════════════

@router.get("/admin/pricing", dependencies=[Depends(_require_dispatch_auth)])
async def admin_get_pricing(db: AsyncSession = Depends(get_db)):
    return await get_pricing_config(db)


@router.patch("/admin/pricing", dependencies=[Depends(_require_dispatch_auth)])
async def admin_update_pricing(
    body: PricingConfigPatch,
    db: AsyncSession = Depends(get_db),
    actor: dict = Depends(_require_dispatch_auth),
):
    if not body.model_fields_set:
        raise HTTPException(400, "No pricing changes supplied")
    config = await update_pricing_config(db, body)
    await db.commit()
    _security_audit_log(
        "ADMIN_PRICING_UPDATED",
        str(actor.get("sub") or actor.get("type") or "dispatch"),
        json.dumps({"version": config["version"], "changes": body.model_dump(exclude_none=True)}),
    )
    try:
        await sio.emit("pricing_updated", {"version": config["version"]})
    except Exception as exc:
        logging.warning("[Admin] pricing socket failed: %s", exc)
    return config


# ══════════════════════════════════════════════════════════
#  ADMIN — Audit Logs
# ══════════════════════════════════════════════════════════

@router.get("/admin/audit-logs", dependencies=[Depends(_require_dispatch_auth)])
async def admin_get_audit_logs(
    action: Optional[str] = Query(None, description="Filter by event/action type"),
    limit: int = Query(50, ge=1, le=500),
    offset: int = Query(0, ge=0, le=10000),
    db: AsyncSession = Depends(get_db),
):
    """Query audit/security logs from the database."""
    query = select(AuditLog)
    if action:
        query = query.where(AuditLog.event == action)
    query = query.order_by(AuditLog.ts.desc()).offset(offset).limit(limit)
    result = await db.execute(query)
    logs = result.scalars().all()
    return [
        {
            "id": log.id,
            "timestamp": log.ts.isoformat() if log.ts else None,
            "action": log.event,
            "ip": log.ip,
            "user_id": log.user_id,
            "details": log.details,
            "entry_hash": log.entry_hash,
        }
        for log in logs
    ]


# ══════════════════════════════════════════════════════════
#  ADMIN — Revenue Report
# ══════════════════════════════════════════════════════════

@router.get("/admin/reports/revenue", dependencies=[Depends(_require_dispatch_auth)])
async def admin_revenue_report(
    period: str = Query("week", description="Report period: today, week, or month"),
    db: AsyncSession = Depends(get_db),
):
    """Revenue report: total revenue, trip count, and daily breakdown."""
    if period not in ("today", "week", "month"):
        raise HTTPException(400, "period must be 'today', 'week', or 'month'")

    now = datetime.now(timezone.utc)
    today_start = now.replace(hour=0, minute=0, second=0, microsecond=0)

    if period == "today":
        since = today_start
    elif period == "week":
        since = today_start - timedelta(days=today_start.weekday())
    else:  # month
        since = now.replace(day=1, hour=0, minute=0, second=0, microsecond=0)

    # Total revenue and trip count for the period
    totals_q = await db.execute(
        select(
            func.coalesce(func.sum(Trip.fare), 0).label("total_revenue"),
            func.coalesce(func.sum(Trip.platform_credit_applied_cents), 0).label("promotional_cost_cents"),
            func.count(Trip.id).label("total_trips"),
        ).where(
            and_(
                Trip.status == "completed",
                Trip.created_at >= since,
            )
        )
    )
    totals = totals_q.one()

    # Daily breakdown — cast created_at to date for grouping
    daily_q = await db.execute(
        select(
            cast(func.date(Trip.created_at), String).label("day"),
            func.coalesce(func.sum(Trip.fare), 0).label("revenue"),
            func.coalesce(func.sum(Trip.platform_credit_applied_cents), 0).label("promotional_cost_cents"),
            func.count(Trip.id).label("trips"),
        ).where(
            and_(
                Trip.status == "completed",
                Trip.created_at >= since,
            )
        ).group_by(cast(func.date(Trip.created_at), String))
        .order_by(cast(func.date(Trip.created_at), String))
    )
    daily_rows = daily_q.all()

    return {
        "period": period,
        "total_revenue": round(float(totals.total_revenue or 0), 2),
        "promotional_cost": round(float(totals.promotional_cost_cents or 0) / 100.0, 2),
        "total_trips": totals.total_trips or 0,
        "daily": [
            {
                "date": str(row.day),
                "revenue": round(float(row.revenue or 0), 2),
                "promotional_cost": round(float(row.promotional_cost_cents or 0) / 100.0, 2),
                "trips": row.trips or 0,
            }
            for row in daily_rows
        ],
    }


# ══════════════════════════════════════════════════════════
#  ADMIN — Commission Report
# ══════════════════════════════════════════════════════════

@router.get("/admin/reports/commission", dependencies=[Depends(_require_dispatch_auth)])
async def admin_commission_report(
    db: AsyncSession = Depends(get_db),
):
    """Platform commission report across all completed trips."""
    result = await db.execute(
        select(
            func.coalesce(func.sum(Trip.platform_fee), 0).label("total_commission"),
            func.coalesce(func.sum(Trip.driver_earnings), 0).label("total_driver_earnings"),
            func.count(Trip.id).label("trips_count"),
        ).where(Trip.status == "completed")
    )
    row = result.one()
    return {
        "total_commission": round(float(row.total_commission or 0), 2),
        "total_driver_earnings": round(float(row.total_driver_earnings or 0), 2),
        "trips_count": row.trips_count or 0,
    }


# ══════════════════════════════════════════════════════════
#  ADMIN — Wipe Firestore Collections (fresh start)
# ══════════════════════════════════════════════════════════

# ══════════════════════════════════════════════════════════
#  SYSTEM HEALTH ENDPOINT
# ══════════════════════════════════════════════════════════

@router.get("/admin/health", dependencies=[Depends(_require_dispatch_auth)])
async def admin_system_health(db: AsyncSession = Depends(get_db)):
    """Detailed system health for the dispatch dashboard."""
    from config import _SERVER_START_TIME, _watchdog_stats
    from services.event_bus import event_bus

    # DB latency
    db_ok = True
    db_latency_ms = 0
    try:
        t0 = time.time()
        await db.execute(text("SELECT 1"))
        db_latency_ms = round((time.time() - t0) * 1000)
    except Exception:
        db_ok = False

    # Uptime
    uptime = datetime.now(timezone.utc) - _SERVER_START_TIME
    hours = int(uptime.total_seconds() // 3600)
    mins = int((uptime.total_seconds() % 3600) // 60)

    # SSE stats
    sse = event_bus.get_stats()

    # Request stats
    try:
        from guardian_agent import guardian_agent
        rg = guardian_agent.request_guardian
        total_req = rg.successful_requests + rg.failed_requests
        error_rate = (rg.failed_requests / max(total_req, 1)) * 100
        req_stats = {
            "total": total_req,
            "successful": rg.successful_requests,
            "failed": rg.failed_requests,
            "timeouts": rg.timeout_requests,
            "slow": rg.slow_requests,
            "error_rate": round(error_rate, 1),
        }
    except Exception:
        req_stats = {"total": 0, "error_rate": 0}

    # Active counts
    drivers_online = (await db.execute(
        select(func.count(User.id)).where(User.role == "driver", User.is_online == True)
    )).scalar() or 0

    active_trips = (await db.execute(
        select(func.count(Trip.id)).where(Trip.status.notin_(["completed", "cancelled"]))
    )).scalar() or 0

    return {
        "status": "healthy" if db_ok else "degraded",
        "uptime": f"{hours}h {mins}m",
        "uptime_seconds": int(uptime.total_seconds()),
        "database": {
            "status": "ok" if db_ok else "down",
            "latency_ms": db_latency_ms,
            "failures": _watchdog_stats.get("db_failures", 0),
            "reconnects": _watchdog_stats.get("db_reconnects", 0),
        },
        "requests": req_stats,
        "sse": {
            "driver_streams": sse.get("active_driver_streams", 0),
            "trip_streams": sse.get("active_trip_streams", 0),
            "total_events": sse.get("total_events_pushed", 0),
        },
        "drivers_online": drivers_online,
        "active_trips": active_trips,
        "firebase_failures": _watchdog_stats.get("firebase_failures", 0),
    }


# ══════════════════════════════════════════════════════════
#  OPERATIONAL HEALTH DASHBOARD (dispatch panel)
# ══════════════════════════════════════════════════════════

@router.get("/admin/health/dashboard", dependencies=[Depends(_require_dispatch_auth)])
async def admin_health_dashboard(db: AsyncSession = Depends(get_db)):
    """Single-shot operational snapshot for the dispatch panel.

    Returns JSON with server uptime, driver/trip counts, money totals for
    today (UTC), and a handful of critical alerts (stuck trips, ghost
    trips, drivers with stale FCM tokens). All DB work is done in a
    handful of aggregate queries — no full-table scans into memory.
    """
    try:
        now = datetime.now(timezone.utc)
        uptime = now - _SERVER_START_TIME
        today_start = func.cast(func.now(), Date)

        # ---- Drivers ----------------------------------------------------
        active_statuses = [
            "requested", "accepted", "driver_en_route",
            "arrived", "in_trip",
            "scheduled_accepted", "scheduled_active",
        ]

        drivers_online = (await db.execute(
            select(func.count(User.id)).where(
                User.role == "driver", User.is_online == True,
            )
        )).scalar() or 0

        drivers_online_with_trip = (await db.execute(
            select(func.count(func.distinct(User.id))).select_from(User).join(
                Trip, Trip.driver_id == User.id,
            ).where(
                User.role == "driver",
                User.is_online == True,
                Trip.status.in_(active_statuses),
            )
        )).scalar() or 0

        drivers_offline = (await db.execute(
            select(func.count(User.id)).where(
                User.role == "driver",
                or_(User.is_online == False, User.is_online.is_(None)),
            )
        )).scalar() or 0

        # ---- Trips ------------------------------------------------------
        trips_active = (await db.execute(
            select(func.count(Trip.id)).where(Trip.status.in_(active_statuses))
        )).scalar() or 0

        # Today aggregates in one query using conditional SUMs
        today_row = (await db.execute(
            select(
                func.count(case((Trip.status == "completed", 1))).label("completed"),
                func.count(case((Trip.status == "cancelled", 1))).label("cancelled"),
                func.count(case((
                    and_(
                        Trip.status == "cancelled",
                        Trip.cancel_reason.like("auto:%"),
                    ), 1,
                ))).label("auto_cancelled"),
                func.avg(case((Trip.status == "completed", Trip.fare))).label("avg_fare"),
                func.coalesce(func.sum(case((Trip.status == "completed", Trip.fare))), 0.0).label("gross"),
                func.coalesce(func.sum(case((Trip.status == "completed", Trip.driver_earnings))), 0.0).label("driver_earn"),
                func.coalesce(func.sum(case((Trip.status == "completed", Trip.platform_fee))), 0.0).label("platform_earn"),
            ).where(Trip.created_at >= today_start)
        )).one()

        completed_today = int(today_row.completed or 0)
        cancelled_today = int(today_row.cancelled or 0)
        auto_cancelled_today = int(today_row.auto_cancelled or 0)
        avg_fare_today = round(float(today_row.avg_fare or 0.0), 2)
        gross_today = round(float(today_row.gross or 0.0), 2)
        driver_earn_today = round(float(today_row.driver_earn or 0.0), 2)
        platform_earn_today = round(float(today_row.platform_earn or 0.0), 2)

        # ---- Money: cashouts still in flight ----------------------------
        #
        # "pending" is the column default and nothing writes it any more:
        # the weekly scheduler opens rows at "processing" and the cash-out
        # endpoint does too, settling them to "completed" or "scheduled".
        # Counting only "pending" pinned this tile at 0 exactly as the two
        # states worth watching appeared — a payout stuck mid-flight is the
        # one money alert an operator actually needs.
        pending_cashouts = (await db.execute(
            select(func.count(Cashout.id)).where(
                Cashout.status.in_(("pending", "processing"))
            )
        )).scalar() or 0

        # ---- Alerts -----------------------------------------------------
        stuck_cutoff = now - timedelta(minutes=10)
        trips_stuck = (await db.execute(
            select(func.count(Trip.id)).where(
                Trip.status == "requested",
                Trip.driver_id.is_(None),
                Trip.scheduled_at.is_(None),
                Trip.created_at < stuck_cutoff,
            )
        )).scalar() or 0

        ghost_cutoff = now - timedelta(hours=3)
        ghost_trips = (await db.execute(
            select(func.count(Trip.id)).where(
                Trip.status.in_(["driver_en_route", "arrived", "in_trip"]),
                Trip.updated_at < ghost_cutoff,
            )
        )).scalar() or 0

        stale_fcm = (await db.execute(
            select(func.count(User.id)).where(
                User.role == "driver",
                User.is_online == True,
                or_(User.fcm_token.is_(None), User.fcm_token == ""),
            )
        )).scalar() or 0

        return {
            "timestamp": now.isoformat(),
            "server": {
                "status": "healthy",
                "uptime_seconds": int(uptime.total_seconds()),
            },
            "drivers": {
                "online": int(drivers_online),
                "online_with_active_trip": int(drivers_online_with_trip),
                "offline": int(drivers_offline),
            },
            "trips": {
                "active_now": int(trips_active),
                "completed_today": completed_today,
                "cancelled_today": cancelled_today,
                "auto_cancelled_today": auto_cancelled_today,
                "avg_fare_today": avg_fare_today,
            },
            "money": {
                "gross_fares_today": gross_today,
                "driver_earnings_today": driver_earn_today,
                "platform_earnings_today": platform_earn_today,
                "pending_cashouts": int(pending_cashouts),
            },
            "alerts": {
                "trips_stuck_requested": int(trips_stuck),
                "ghost_trips": int(ghost_trips),
                "drivers_with_stale_fcm": int(stale_fcm),
            },
        }
    except Exception as e:
        logging.error("[admin_health_dashboard] failed: %s", e)
        return JSONResponse(status_code=500, content={"error": str(e)})


# ══════════════════════════════════════════════════════════
#  PROMO CODES ENDPOINTS
# ══════════════════════════════════════════════════════════

@router.get("/admin/promos", dependencies=[Depends(_require_dispatch_auth)])
async def list_promos(db: AsyncSession = Depends(get_db)):
    """List all promo codes (Firestore-based for now)."""
    if not _HAS_FIRESTORE:
        return []
    from firebase_admin import firestore as _fs
    fdb = _fs.client()
    docs = fdb.collection("promo_codes").order_by("createdAt", direction=_fs.Query.DESCENDING).get()
    return [{"id": d.id, **d.to_dict()} for d in docs]


@router.post("/admin/promos", dependencies=[Depends(_require_dispatch_auth)])
async def create_promo(body: dict = Body(...)):
    """Create a promo code."""
    if not _HAS_FIRESTORE:
        raise HTTPException(503, "Firestore not available")
    from firebase_admin import firestore as _fs
    fdb = _fs.client()
    doc_data = {
        "code": body.get("code", "").upper().strip(),
        "discountType": body.get("discountType", "percentage"),
        "discountValue": float(body.get("discountValue", 0)),
        "maxUses": int(body.get("maxUses", 0)),
        "currentUses": 0,
        "minFare": float(body.get("minFare", 0)),
        "expiresAt": body.get("expiresAt"),
        "isActive": True,
        "description": body.get("description", ""),
        "createdAt": _fs.SERVER_TIMESTAMP,
    }
    ref = fdb.collection("promo_codes").add(doc_data)
    _security_audit_log("PROMO_CREATED", "admin", json.dumps({"code": doc_data["code"]}))
    return {"status": "ok", "id": ref[1].id}


@router.patch("/admin/promos/{promo_id}", dependencies=[Depends(_require_dispatch_auth)])
async def update_promo(promo_id: str, body: dict = Body(...)):
    """Update a promo code."""
    if not _HAS_FIRESTORE:
        raise HTTPException(503, "Firestore not available")
    from firebase_admin import firestore as _fs
    fdb = _fs.client()
    fdb.collection("promo_codes").document(promo_id).update(body)
    return {"status": "ok"}


@router.delete("/admin/promos/{promo_id}", dependencies=[Depends(_require_dispatch_auth)])
async def delete_promo(promo_id: str):
    """Delete a promo code."""
    if not _HAS_FIRESTORE:
        raise HTTPException(503, "Firestore not available")
    from firebase_admin import firestore as _fs
    fdb = _fs.client()
    fdb.collection("promo_codes").document(promo_id).delete()
    _security_audit_log("PROMO_DELETED", "admin", promo_id)
    return {"status": "ok"}


@router.get("/admin/driver-fleet-stats", dependencies=[Depends(_require_dispatch_auth)])
async def admin_driver_fleet_stats(db: AsyncSession = Depends(get_db)):
    """Fleet breakdown for the Drivers page (2026-10-15 user spec: "quiero
    ver cuánto hay por categorías y cuántos ya han subido los documentos y
    cuántos no han subido todos").

    Tier = the ACTIVE vehicle's vehicle_type, normalized (legacy 'black'
    counts as VIP); a driver with no active vehicle lands in "none".
    Docs complete = the driver has ON FILE (any review status — uploaded is
    uploaded): license + insurance + registration (+ inspection for Alabama
    drivers). Document rows AND the legacy user *_url columns both count.
    """
    drivers = (await db.execute(
        select(User.id, User.drive_state, User.drive_city,
               User.license_front_url,
               User.insurance_url, User.vehicle_registration_url,
               User.inspection_url)
        .where(User.role == "driver")
    )).all()
    vehicles = (await db.execute(
        select(Vehicle.user_id, Vehicle.vehicle_type).where(
            Vehicle.is_active == True))) .all()
    docs = (await db.execute(
        select(Document.user_id, Document.doc_type)
        .where(Document.doc_type.in_(
            ["drivers_license", "driver_license", "license", "insurance",
             "registration", "vehicle_registration", "vehicle_inspection",
             "inspection"]))
    )).all()

    from services import vehicle_tiers
    tier_by_driver: dict[int, str] = {}
    for v in vehicles:
        tier_by_driver[v.user_id] = vehicle_tiers.normalize_tier(
            v.vehicle_type)
    doc_types_by_driver: dict[int, set] = {}
    for d in docs:
        doc_types_by_driver.setdefault(d.user_id, set()).add(d.doc_type)

    tiers = {"standard": 0, "compact": 0, "electric_pro": 0,
             "premium": 0, "vip": 0, "none": 0}
    complete = 0
    per_driver = []
    for u in drivers:
        tier = tier_by_driver.get(u.id, "none")
        tiers[tier] += 1
        have = doc_types_by_driver.get(u.id, set())
        has_license = bool(have & {"drivers_license", "driver_license",
                                   "license"}) or bool(u.license_front_url)
        has_insurance = "insurance" in have or bool(u.insurance_url)
        has_registration = bool(have & {"registration",
                                        "vehicle_registration"}) or bool(
                                            u.vehicle_registration_url)
        needs_inspection = (u.drive_state or "").strip().upper() == "AL"
        has_inspection = (not needs_inspection or
                          bool(have & {"vehicle_inspection", "inspection"})
                          or bool(u.inspection_url))
        docs_ok = (has_license and has_insurance and has_registration
                   and has_inspection)
        complete += 1 if docs_ok else 0
        # Por driver — los chips del panel son filtros clicables (2026-10-15:
        # "si selecciono uno de esos botones debe mostrarme los usuarios").
        # drive_city/drive_state viajan para que los conteos por categoría y
        # documentos se recalculen con la ciudad elegida (2026-10-18).
        per_driver.append({"id": u.id, "tier": tier, "docs": docs_ok,
                           "drive_city": u.drive_city,
                           "drive_state": u.drive_state})

    return {
        "drivers_total": len(drivers),
        "tiers": tiers,
        "docs": {"complete": complete, "incomplete": len(drivers) - complete},
        "drivers": per_driver,
    }


@router.get("/admin/rider-insights", dependencies=[Depends(_require_dispatch_auth)])
async def admin_rider_insights(db: AsyncSession = Depends(get_db)):
    """Complete rider roster for Dispatch analytics and the Zonas page."""
    from services.rider_geography import resolve_city_state
    from services.zone_polygons import sector_id_at

    riders = (await db.execute(
        select(User)
        .where(
            User.role == "rider",
            or_(User.registration_source.is_(None),
                User.registration_source != "system"),
            func.lower(func.coalesce(User.email, "")) !=
            "web@cruiseinride.com",
        )
        .order_by(User.id.desc())
    )).scalars().all()
    rider_ids = [u.id for u in riders]
    if not rider_ids:
        return {"riders": [], "city_centers": {}, "summary": {
            "total": 0, "verified": 0, "unverified": 0,
            "with_documents": 0, "without_documents": 0,
            "with_area": 0, "without_area": 0,
        }}

    latest_trips = select(
        Trip.rider_id.label("rider_id"),
        Trip.pickup_lat.label("pickup_lat"),
        Trip.pickup_lng.label("pickup_lng"),
        Trip.created_at.label("created_at"),
        func.row_number().over(
            partition_by=Trip.rider_id,
            order_by=(Trip.created_at.desc(), Trip.id.desc()),
        ).label("trip_rank"),
    ).where(Trip.rider_id.in_(rider_ids)).subquery()
    latest_rows = (await db.execute(
        select(latest_trips).where(latest_trips.c.trip_rank == 1)
    )).all()
    latest_by_rider = {row.rider_id: row for row in latest_rows}

    favorite_rows = (await db.execute(
        select(FavoriteLocation.user_id, FavoriteLocation.label,
               FavoriteLocation.lat, FavoriteLocation.lng)
        .where(
            FavoriteLocation.user_id.in_(rider_ids),
            func.lower(FavoriteLocation.label).in_(
                ["home", "work", "casa", "trabajo"]),
        )
        .order_by(FavoriteLocation.user_id, FavoriteLocation.id)
    )).all()
    favorites_by_rider: dict[int, dict[str, tuple[float, float]]] = {}
    for row in favorite_rows:
        label = (row.label or "").strip().lower()
        source = "home" if label in ("home", "casa") else "work"
        favorites_by_rider.setdefault(row.user_id, {})[source] = (
            row.lat, row.lng)

    document_rows = (await db.execute(
        select(Document.user_id, Document.doc_type, Document.status)
        .where(Document.user_id.in_(rider_ids))
    )).all()
    documents_by_rider: dict[int, list] = {}
    for row in document_rows:
        documents_by_rider.setdefault(row.user_id, []).append(row)

    payment_rows = (await db.execute(
        select(RiderPaymentMethod.user_id, RiderPaymentMethod.method_type,
               RiderPaymentMethod.display_name,
               RiderPaymentMethod.is_default,
               RiderPaymentMethod.created_at)
        .where(RiderPaymentMethod.user_id.in_(rider_ids))
        .order_by(RiderPaymentMethod.user_id,
                  RiderPaymentMethod.is_default.desc(),
                  RiderPaymentMethod.created_at)
    )).all()
    payments_by_rider: dict[int, list] = {}
    for row in payment_rows:
        payments_by_rider.setdefault(row.user_id, []).append({
            "method_type": row.method_type,
            "display_name": row.display_name,
            "is_default": bool(row.is_default),
        })

    def _valid_point(lat, lng) -> bool:
        return (
            lat is not None and lng is not None
            and math.isfinite(lat) and math.isfinite(lng)
            and -90 <= lat <= 90 and -180 <= lng <= 180
        )

    candidates_by_rider: dict[int, list] = {}
    cells = set()
    for user in riders:
        candidates = []
        latest = latest_by_rider.get(user.id)
        if latest is not None and _valid_point(
                latest.pickup_lat, latest.pickup_lng):
            candidates.append(
                ("last_trip", latest.pickup_lat, latest.pickup_lng))
        saved = favorites_by_rider.get(user.id, {})
        for source in ("home", "work"):
            point = saved.get(source)
            if point is not None and _valid_point(*point):
                candidates.append((source, point[0], point[1]))
        candidates_by_rider[user.id] = candidates
        cells.update((round(lat, 2), round(lng, 2))
                     for _, lat, lng in candidates)

    semaphore = asyncio.Semaphore(6)

    async def _resolve(cell):
        async with semaphore:
            try:
                return cell, await resolve_city_state(cell[0], cell[1])
            except Exception as exc:
                logging.warning("[RiderInsights] geocode failed for %s: %s",
                                cell, exc)
                return cell, {"city": None, "state": None}

    geo_results = await asyncio.gather(
        *(_resolve(cell) for cell in sorted(cells)))
    geo_by_cell = dict(geo_results)

    rows = []
    city_centers: dict = {}
    summary = {
        "total": 0, "verified": 0, "unverified": 0,
        "with_documents": 0, "without_documents": 0,
        "with_area": 0, "without_area": 0,
    }
    for user in riders:
        area = None
        for source, lat, lng in candidates_by_rider[user.id]:
            geo = geo_by_cell.get((round(lat, 2), round(lng, 2)),
                                  {"city": None, "state": None})
            try:
                sector_id = await sector_id_at(db, lat, lng)
            except Exception as exc:
                logging.warning("[RiderInsights] sector lookup failed: %s", exc)
                sector_id = None
            city = geo.get("city")
            state = geo.get("state")
            if city or state or sector_id:
                area = {
                    "city": city,
                    "state": state,
                    "sector_id": sector_id,
                    "source": source,
                    "city_key": f"{state}|{city}" if city and state else None,
                }
                break

        user_docs = documents_by_rider.get(user.id, [])
        has_documents = bool(user_docs or any((
            user.id_photo_url, user.selfie_url, user.license_front_url,
            user.license_back_url, user.video_url,
        )))
        verified = bool(user.is_verified or
                        (user.verification_status or "") == "approved")
        payment_methods = payments_by_rider.get(user.id, [])
        default_payment = next(
            (p for p in payment_methods if p["is_default"]), None)
        latest = latest_by_rider.get(user.id)
        user_data = _user_dict(user)
        allowed_keys = (
            "id", "first_name", "last_name", "email", "phone", "photo_url",
            "role", "platform", "device_model", "os_version", "app_version",
            "is_verified", "id_document_type", "verification_status",
            "id_photo_url", "selfie_url", "license_front_url",
            "license_back_url", "video_url", "verified_at", "status",
            "auth_provider", "date_of_birth", "created_at", "last_active_at",
            "registration_source",
        )
        row = {key: user_data.get(key) for key in allowed_keys}
        row.update({
            "verified": verified,
            "has_documents": has_documents,
            "document_statuses": sorted({
                (doc.status or "").strip().lower()
                for doc in user_docs if (doc.status or "").strip()
            }),
            "last_trip_at": (latest.created_at.isoformat()
                             if latest is not None and latest.created_at else None),
            "payment_methods": payment_methods,
            "payment_types": sorted({
                p["method_type"] for p in payment_methods
                if p["method_type"]
            }),
            "default_payment_method": default_payment,
            "area": area,
        })
        rows.append(row)

        summary["total"] += 1
        summary["verified" if verified else "unverified"] += 1
        summary["with_documents" if has_documents else "without_documents"] += 1
        has_area = bool(area and (area["city"] or area["sector_id"]))
        summary["with_area" if has_area else "without_area"] += 1
        if area and area["city_key"]:
            key = area["city_key"]
            if key not in city_centers:
                center = _city_center(key)
                if center is not None:
                    city_centers[key] = center

    return {"riders": rows, "city_centers": city_centers,
            "summary": summary}


@router.get("/admin/driver-locations", dependencies=[Depends(_require_dispatch_auth)])
async def admin_driver_locations(db: AsyncSession = Depends(get_db)):
    """Last known position of every driver for the Zonas page map
    (2026-10-18 user spec: "en zonas ver dónde están ubicados cada uno
    seleccionando por ciudad o varias ciudades").

    The in-memory `_driver_locations` overlay (updated on every heartbeat)
    wins over the throttled `users.lat/lng` columns (written every 3 s);
    `last_active_at` is the display timestamp. Drivers with NO position at
    all are included with lat/lng null — the city view still counts them.
    """
    from routers.drivers import _driver_locations

    rows = (await db.execute(
        select(User.id, User.first_name, User.last_name, User.phone,
               User.photo_url, User.drive_city, User.drive_state,
               User.is_online, User.lat, User.lng, User.last_active_at,
               User.verification_status, User.created_at,
               User.license_front_url, User.insurance_url,
               User.vehicle_registration_url, User.inspection_url)
        .where(User.role == "driver")
    )).all()

    # Docs completeness per driver (2026-10-22, owner spec: "ver en el mapa
    # los que ya tienen documentos y los que no") — the SAME definition the
    # Drivers page fleet stats use: license + insurance + registration
    # (+ inspection in Alabama), on file in ANY review status, Document rows
    # or the legacy user *_url columns.
    doc_rows = (await db.execute(
        select(Document.user_id, Document.doc_type)
        .where(Document.doc_type.in_(
            ["drivers_license", "driver_license", "license", "insurance",
             "registration", "vehicle_registration", "vehicle_inspection",
             "inspection"]))
    )).all()
    doc_types_by_driver: dict[int, set] = {}
    for d in doc_rows:
        doc_types_by_driver.setdefault(d.user_id, set()).add(d.doc_type)

    def _docs_ok(u) -> bool:
        have = doc_types_by_driver.get(u.id, set())
        has_license = bool(have & {"drivers_license", "driver_license",
                                   "license"}) or bool(u.license_front_url)
        has_insurance = "insurance" in have or bool(u.insurance_url)
        has_registration = bool(have & {"registration",
                                        "vehicle_registration"}) or bool(
                                            u.vehicle_registration_url)
        needs_inspection = (u.drive_state or "").strip().upper() == "AL"
        has_inspection = (not needs_inspection or
                          bool(have & {"vehicle_inspection", "inspection"})
                          or bool(u.inspection_url))
        return has_license and has_insurance and has_registration \
            and has_inspection

    out = []
    for u in rows:
        live = _driver_locations.get(u.id)
        lat = live["lat"] if live is not None else u.lat
        lng = live["lng"] if live is not None else u.lng
        # is_online comes from the DB ONLY (2026-10-22, "le di offline y en
        # dispatch sigo activo"): prod runs UVICORN_WORKERS=4 and the
        # overlay is per-process — the worker serving this request may hold
        # a heartbeat from BEFORE the offline flip (TTL 1 h) and overrode
        # the DB with a ghost "online". The flip writes the DB immediately
        # (it bypasses the 3 s throttle), so the DB is always the freshest
        # truth for the flag; the overlay only freshens POSITION.
        is_online = bool(u.is_online)
        out.append({
            "id": u.id,
            "name": f"{u.first_name or ''} {u.last_name or ''}".strip(),
            "phone": u.phone,
            "photo_url": u.photo_url,
            "drive_city": u.drive_city,
            "drive_state": u.drive_state,
            "is_online": is_online,
            # Waitlist view (2026-10-22): the side panel filters by this.
            "verification_status": u.verification_status,
            "created_at": (u.created_at.isoformat()
                           if u.created_at else None),
            "docs_ok": _docs_ok(u),
            "lat": lat,
            "lng": lng,
            "last_active_at": (u.last_active_at.isoformat()
                               if u.last_active_at else None),
        })

    # The city view anchors its bubbles to the CITY coordinates (2026-10-18:
    # almost no driver had GPS rows in prod — 5 of 194 — so a bubble per
    # driver position showed nothing). Centers come from the same GeoNames
    # dump as the app's city picker (31,226 "ST|City" entries), shipped in
    # backend/data. Keys with no center simply get no bubble.
    centers: dict = {}
    for u in rows:
        st = (u.drive_state or "").strip().upper()
        city = (u.drive_city or "").strip()
        if not city:
            continue
        key = f"{st}|{city}"
        if key in centers:
            continue
        c = _city_center(key)
        if c is not None:
            centers[key] = c
    # Drivers per zone (2026-10-18, user spec: "ver en qué zona o parte del
    # sur de la Florida hay más drivers"): each driver's work-city GeoNames
    # center is tested against the SAME sector polygons the panel edits —
    # the zone choropleth works for the whole roster, GPS or not.
    zone_counts: dict = {}
    try:
        from services.zone_polygons import sector_id_at
        city_sector: dict = {}
        for u in rows:
            st = (u.drive_state or "").strip().upper()
            city = (u.drive_city or "").strip()
            key = f"{st}|{city}"
            if not city or key in city_sector:
                continue
            c = _city_center(key)
            city_sector[key] = (
                await sector_id_at(db, c[0], c[1])) if c is not None else None
        for u in rows:
            st = (u.drive_state or "").strip().upper()
            city = (u.drive_city or "").strip()
            sec = city_sector.get(f"{st}|{city}")
            if sec:
                zone_counts[sec] = zone_counts.get(sec, 0) + 1
    except Exception as e:
        logging.warning("[DriverLocations] zone counts failed: %s", e)
    return {"drivers": out, "city_centers": centers,
            "zone_counts": zone_counts}


def _city_center(key: str):
    """[lat, lng] for a "ST|City" key, or None — loaded once from the
    GeoNames-derived table in backend/geo/us_city_centers.json."""
    return city_centers().get(key)


@router.get("/admin/platform-stats", dependencies=[Depends(_require_dispatch_auth)])
async def admin_platform_stats(db: AsyncSession = Depends(get_db)):
    """Install split by device platform (2026-10-14 user request: "quiero
    saber en dispatch todos los que tienen android y todos los que tienen
    ios"). Counts come from the app-reported users.platform (every boot,
    PATCH /auth/me); NULL = never reported yet (pre-patch installs, web).
    Anything that is not literally android/ios counts as unknown."""
    from sqlalchemy import select
    rows = (await db.execute(
        select(User.id, User.first_name, User.last_name, User.phone,
               User.role, User.platform, User.device_model, User.os_version,
               User.app_version, User.last_active_at)
        .order_by(User.platform.is_(None), User.platform.asc(), User.id.asc())
    )).all()
    counts = {"android": 0, "ios": 0, "unknown": 0}
    users = []
    for r in rows:
        p = (r.platform or "").strip().lower() or None
        counts[p if p in ("android", "ios") else "unknown"] += 1
        users.append({
            "id": r.id,
            "first_name": r.first_name,
            "last_name": r.last_name,
            "phone": r.phone,
            "role": r.role,
            "platform": p,
            "device_model": r.device_model,
            "os_version": r.os_version,
            "app_version": r.app_version,
            "last_active_at":
                r.last_active_at.isoformat() if r.last_active_at else None,
        })
    return {"counts": counts, "users": users}


@router.post("/admin/firestore/prune-trips", dependencies=[Depends(_require_dispatch_auth)])
async def admin_prune_firestore_trips(db: AsyncSession = Depends(get_db)):
    """Delete Firestore `trips` mirrors whose backend row no longer exists.

    Trips deleted from the database before the mirror cleanup existed (or
    wiped directly in SQL) leave `trips/sql_<id>` docs behind, and every
    Firestore-backed counter in dispatch keeps counting the ghosts.
    """
    if not _HAS_FIRESTORE:
        raise HTTPException(503, "Firestore not available")
    live_ids = set((await db.execute(select(Trip.id))).scalars().all())
    deleted = firestore_sync.prune_trips(live_ids)
    _security_audit_log("ADMIN_PRUNE_FIRESTORE_TRIPS", "admin", f"deleted={deleted}")
    return {"status": "ok", "deleted": deleted}


@router.post("/admin/wipe-firestore", dependencies=[Depends(_require_dispatch_auth)])
async def admin_wipe_firestore():
    """Delete all documents from Firestore collections (fresh start)."""
    if not _HAS_FIRESTORE:
        raise HTTPException(503, "Firestore not available")
    from firebase_admin import firestore as _fs
    db = _fs.client()
    COLLECTIONS = [
        "verifications", "drivers", "clients", "users",
        "trips", "notifications", "support_chats",
        "admin_alerts", "driver_locations",
    ]
    results = {}
    for coll_name in COLLECTIONS:
        try:
            count = 0
            while True:
                docs = db.collection(coll_name).limit(400).get()
                batch_docs = list(docs)
                if not batch_docs:
                    break
                batch = db.batch()
                for doc in batch_docs:
                    batch.delete(doc.reference)
                    count += 1
                batch.commit()
            results[coll_name] = count
        except Exception as e:
            results[coll_name] = f"error: {e}"
    _security_audit_log("ADMIN_WIPE_FIRESTORE", "admin", json.dumps(results))
    return {"status": "ok", "deleted": results}


def _admin_trip_driver_earnings(trip: Trip) -> float:
    if trip.driver_earnings is not None:
        return float(trip.driver_earnings)
    from services import vehicle_tiers
    from services.platform_earnings import driver_fare_basis
    tip = float(trip.tip_amount or 0.0)
    # The trip's basis, not the rider's fare (a "Paga Cruise" trip has fare 0).
    base = round(
        driver_fare_basis(trip)
        * vehicle_tiers.driver_share_for_trip(trip), 2,
    )
    return round(base + tip, 2)


@router.get("/admin/drivers/{driver_id}/earnings", dependencies=[Depends(_require_dispatch_auth)])
async def admin_get_driver_earnings(
    driver_id: int,
    days: int = Query(7, ge=1, le=365),
    db: AsyncSession = Depends(get_db),
):
    """Return a driver's earnings over the last N days for the dispatch panel."""
    since = utc_now() - timedelta(days=days)
    result = await db.execute(
        select(Trip).where(
            and_(
                Trip.driver_id == driver_id,
                or_(
                    Trip.status == "completed",
                    and_(
                        Trip.status == "cancelled",
                        Trip.driver_earnings.isnot(None),
                        Trip.driver_earnings > 0,
                    ),
                ),
                Trip.created_at >= since,
            )
        )
    )
    trips = result.scalars().all()

    total = 0.0
    by_day: dict[date, float] = {}
    for t in trips:
        earn = _admin_trip_driver_earnings(t)
        total += earn
        if t.created_at:
            day = t.created_at.date()
            by_day[day] = by_day.get(day, 0.0) + earn

    day_labels = []
    daily_earnings = []
    for i in range(days - 1, -1, -1):
        day = (utc_now() - timedelta(days=i)).date()
        day_labels.append(day.strftime("%m/%d"))
        daily_earnings.append(round(by_day.get(day, 0.0), 2))

    return {
        "total": round(total, 2),
        "trips_count": len(trips),
        "daily_earnings": daily_earnings,
        "day_labels": day_labels,
    }


def _payout_row(c: Cashout, drv: Optional[User]) -> dict:
    name = f"{drv.first_name or ''} {drv.last_name or ''}".strip() if drv else ""
    done = c.status == "completed"
    return {
        "id": c.id,
        "driverId": c.user_id,
        "driverName": name or f"Driver #{c.user_id}",
        "amount": round(float(c.amount or 0.0), 2),
        "fee": round(float(c.fee or 0.0), 2),
        "status": c.status,
        "method": c.method or "standard",
        "createdAt": c.created_at.isoformat() if c.created_at else None,
        # No completed_at column: a row settles seconds after its claim.
        "completedAt": c.created_at.isoformat() if done and c.created_at else None,
    }


@router.get("/admin/payouts", dependencies=[Depends(_require_dispatch_auth)])
async def admin_list_payouts(
    limit: int = Query(100, ge=1, le=500),
    db: AsyncSession = Depends(get_db),
):
    """The Pagos page: who is owed and every payout, from Postgres.

    The page read Firestore `drivers.balance` and `payouts`, which nothing
    on the server writes (2026-11-09): it never showed a real balance or a
    real payout, and its "Pagar ahora" only wrote a Firestore doc.
    """
    owed = (
        await db.execute(
            select(User)
            .where(User.role == "driver", User.pending_balance > 0)
            .order_by(User.pending_balance.desc())
            .limit(500)
        )
    ).scalars().all()
    rows = (
        await db.execute(
            select(Cashout, User)
            .outerjoin(User, User.id == Cashout.user_id)
            .order_by(Cashout.created_at.desc(), Cashout.id.desc())
            .limit(limit)
        )
    ).all()
    return {
        "pending": [
            {
                "driverId": d.id,
                "driverName": f"{d.first_name or ''} {d.last_name or ''}".strip()
                or f"Driver #{d.id}",
                "balance": round(float(d.pending_balance or 0.0), 2),
                "phone": d.phone or "",
                "photoUrl": d.photo_url,
                "hasBank": bool(d.stripe_connect_id),
            }
            for d in owed
        ],
        "payouts": [_payout_row(c, drv) for c, drv in rows],
    }


def _payout_failure_es(err: Optional[str]) -> str:
    t = (err or "").lower()
    if "insufficient" in t:
        return ("Stripe rechazó la transferencia: la cuenta de Stripe de Cruise no "
                "tiene saldo disponible. El saldo del conductor quedó como estaba.")
    return (f"Stripe rechazó la transferencia ({(err or '')[:160]}). "
            "El saldo del conductor quedó como estaba.")


@router.post("/admin/drivers/{driver_id}/payout", dependencies=[Depends(_require_dispatch_auth)])
async def admin_pay_driver_now(
    driver_id: int,
    body: dict = Body(default={}),
    db: AsyncSession = Depends(get_db),
):
    """The panel's "Pagar ahora": the driver's whole balance to their bank.

    Same claim -> transfer -> settle as the Monday run (main.py), so a click
    can never pay a balance twice. Instant payouts stay the driver's own
    request from the app: they need the driver's debit card.
    """
    method = str((body or {}).get("method") or "bank_transfer")
    if method not in ("bank_transfer", "standard"):
        raise HTTPException(
            400, "Desde el panel solo se paga por transferencia bancaria; "
                 "el pago instantáneo lo pide el conductor desde su app.")
    from config import STRIPE_SECRET
    if not STRIPE_SECRET:
        raise HTTPException(503, "Stripe no está configurado en el servidor.")
    drv = await db.get(User, driver_id)
    if drv is None or drv.role != "driver":
        raise HTTPException(404, "Conductor no encontrado.")
    if not drv.stripe_connect_id:
        raise HTTPException(
            409, "Este conductor no tiene cuenta bancaria conectada en Stripe.")
    if float(drv.pending_balance or 0.0) <= 1.0:
        raise HTTPException(409, "Saldo de $1 o menos: no hay nada que pagar.")
    # End this read before the payout opens its own sessions and locks.
    await db.rollback()

    import stripe as _s
    _s.api_key = STRIPE_SECRET
    from main import _payout_one_driver
    out = await _payout_one_driver(driver_id, _s, source="panel")
    if out is None:
        raise HTTPException(
            409, "No se pudo tomar el saldo (otro pago en curso o ya pagado). "
                 "Recarga y revisa el historial.")
    _security_audit_log(
        "ADMIN_DRIVER_PAYOUT", "admin",
        f"driver_id={driver_id} cashout_id={out['cashout_id']} "
        f"amount={out['amount']:.2f} status={out['status']}",
    )
    if out["status"] == "failed":
        raise HTTPException(409, _payout_failure_es(out.get("error")))
    if out["status"] == "uncertain":
        return {
            "status": "processing",
            "amount": out["amount"],
            "cashoutId": out["cashout_id"],
            "message": "Stripe no respondió. El saldo queda reservado y no se "
                       "vuelve a pagar solo; revisa el historial antes de reintentar.",
        }
    return {"status": "completed", "amount": out["amount"], "cashoutId": out["cashout_id"]}


@router.patch("/admin/vehicles/{vehicle_id}", dependencies=[Depends(_require_dispatch_auth)])
async def admin_update_vehicle(
    vehicle_id: int, body: AdminVehicleUpdateIn,
    db: AsyncSession = Depends(get_db),
):
    """Edit one unarchived vehicle, including its plate and category."""
    data = body.model_dump(exclude_unset=True)
    for key in ("make", "model", "year", "plate", "vehicle_type"):
        if key in data and data[key] is None:
            raise HTTPException(400, f"{key} cannot be null")
    result = await db.execute(select(Vehicle).where(
        Vehicle.id == vehicle_id,
        Vehicle.archived_at.is_(None),
    ))
    vehicle = result.scalar_one_or_none()
    if not vehicle:
        raise HTTPException(404, "Vehicle not found")
    for key, value in data.items():
        setattr(vehicle, key, value)
    await db.commit()
    await db.refresh(vehicle)
    _security_audit_log(
        "ADMIN_VEHICLE_UPDATE", "admin",
        f"vehicle_id={vehicle.id} user_id={vehicle.user_id}",
    )
    return {"vehicle": _vehicle_dict(vehicle)}


@router.post("/admin/vehicles/{vehicle_id}/status", dependencies=[Depends(_require_dispatch_auth)])
async def admin_set_vehicle_status(vehicle_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Approve or reject a vehicle (multi-vehicle 2026-08-29).

    A pending vehicle cannot receive trips; approving it lets the driver
    mark it active with /drivers/vehicles/{id}/use.
    """
    body = await request.json()
    action = (body.get("action") or "").lower()
    if action not in ("approve", "reject"):
        raise HTTPException(400, "action must be 'approve' or 'reject'")
    reason = (body.get("reason") or "").strip()

    result = await db.execute(select(Vehicle).where(Vehicle.id == vehicle_id))
    vehicle = result.scalar_one_or_none()
    if not vehicle:
        raise HTTPException(404, "Vehicle not found")

    vehicle.approval_status = "approved" if action == "approve" else "rejected"
    if action == "reject":
        # A rejected vehicle is never active.
        vehicle.is_active = False
    await db.commit()
    await db.refresh(vehicle)
    logging.info("[Admin] Vehicle %s %s by dispatch", vehicle_id, vehicle.approval_status)

    # The vehicle is one of the reviewable items too (2026-10-17, user
    # report: "cuando apruebo cada documento no llega la notificación") —
    # the driver hears the decision instantly on every channel, same as a
    # document, and the approval recompute runs.
    u_r = await db.execute(select(User).where(User.id == vehicle.user_id))
    veh_user = u_r.scalar_one_or_none()
    if veh_user:
        from services import driver_approval
        try:
            await driver_approval.notify_document_reviewed(
                veh_user, "vehicle", action == "approve",
                reason=reason or None)
        except Exception as e:
            logging.warning("[Admin] vehicle notify failed: %s", e)
        try:
            await driver_approval.recompute_driver_approval(
                db, veh_user, vehicle_id=vehicle.id)
        except Exception as e:
            logging.warning("[Admin] approval recompute failed: %s", e)
    return {"vehicle": _vehicle_dict(vehicle)}


@router.post("/admin/documents/{document_id}/status", dependencies=[Depends(_require_dispatch_auth)])
async def admin_set_document_status(document_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Approve or reject one document. Used by dispatch for both driver-level
    and vehicle-level docs."""
    body = await request.json()
    action = (body.get("action") or "").lower()
    if action not in ("approve", "reject"):
        raise HTTPException(400, "action must be 'approve' or 'reject'")
    reason = (body.get("reason") or "").strip()

    result = await db.execute(select(Document).where(Document.id == document_id))
    doc = result.scalar_one_or_none()
    if not doc:
        raise HTTPException(404, "Document not found")

    doc.status = "approved" if action == "approve" else "rejected"
    doc.rejection_reason = reason if action == "reject" else None
    doc.updated_at = datetime.now(timezone.utc)
    await db.commit()
    await db.refresh(doc)
    logging.info("[Admin] Document %s %s by dispatch", document_id, doc.status)

    # A document decision is a live event for the driver, not a row they
    # discover on the next app open: onboarding override (the To-do hub),
    # instant FCM + socket, then re-evaluate the vehicle. The ACCOUNT is
    # approved only by an explicit dispatch decision — recompute (see
    # driver_approval.py) auto-approves the VEHICLE when its doc set turns
    # green, and never flips the account nor fires the "You're Approved"
    # push.
    u_r = await db.execute(select(User).where(User.id == doc.user_id))
    doc_user = u_r.scalar_one_or_none()
    if doc_user:
        from services import driver_approval
        item = driver_approval.doc_to_onboarding_item(doc.doc_type)
        if item:
            try:
                from routers.auth import _set_onboarding_override
                _set_onboarding_override(
                    doc_user, item, doc.status,
                    reason=doc.rejection_reason)
                await db.commit()
            except Exception as e:
                logging.warning("[Admin] onboarding override failed: %s", e)
        await driver_approval.notify_document_reviewed(
            doc_user, doc.doc_type, action == "approve",
            reason=doc.rejection_reason)
        try:
            await driver_approval.recompute_driver_approval(
                db, doc_user, vehicle_id=doc.vehicle_id)
        except Exception as e:
            logging.warning("[Admin] approval recompute failed: %s", e)
    return {"document": _doc_dict(doc)}


# ── AI expiry suggestions: dispatch confirms (2026-10-20, user-approved
# design: "la IA sugiere, yo confirmo en dispatch") ─────────────────────
# The vision reader only ever writes `expiry_suggested_at`. These endpoints
# are the ONLY path that turns a suggestion into the official `expiry_date`
# (what reminders and suspension consume). Confirm = operator approved it
# (optionally edited); dismiss = the read was wrong; confirm-all = the
# batch button for the review queue.

@router.get("/admin/documents/expiry-suggestions", dependencies=[Depends(_require_dispatch_auth)])
async def admin_list_expiry_suggestions(db: AsyncSession = Depends(get_db)):
    """Documents with an AI-read expiry date PENDING operator confirmation."""
    r = await db.execute(
        select(Document, User.first_name, User.last_name)
        .join(User, Document.user_id == User.id)
        .where(Document.expiry_suggested_at.isnot(None),
               Document.expiry_date.is_(None))
        .order_by(Document.expiry_suggested_at))
    out = []
    for doc, first, last in r.all():
        out.append({
            "id": doc.id,
            "user_id": doc.user_id,
            "driver_name": f"{first or ''} {last or ''}".strip(),
            "doc_type": doc.doc_type,
            "file_path": doc.file_path,
            "expiry_suggested_at": doc.expiry_suggested_at.isoformat(),
        })
    return {"suggestions": out}


@router.post("/admin/documents/expiry-suggestions/confirm-all", dependencies=[Depends(_require_dispatch_auth)])
async def admin_confirm_all_expiry_suggestions(db: AsyncSession = Depends(get_db)):
    """The batch button: confirm every pending suggestion as read."""
    r = await db.execute(
        select(Document).where(Document.expiry_suggested_at.isnot(None),
                               Document.expiry_date.is_(None)))
    docs = r.scalars().all()
    for doc in docs:
        doc.expiry_date = doc.expiry_suggested_at
        doc.expiry_suggested_at = None
        doc.expiry_email_stage = 0  # fresh countdown, same as single-confirm
        doc.updated_at = datetime.now(timezone.utc)
    await db.commit()
    _security_audit_log("ADMIN_EXPIRY_CONFIRM_ALL", "admin",
                        f"count={len(docs)}")
    return {"confirmed": len(docs)}


@router.post("/admin/documents/{document_id}/expiry-suggestion/confirm", dependencies=[Depends(_require_dispatch_auth)])
async def admin_confirm_expiry_suggestion(document_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Confirm (optionally edited) one AI-suggested expiry into the
    official expiry_date — the only way the AI read takes effect."""
    body = await request.json()
    override = (body.get("expiry_date") or "").strip()
    result = await db.execute(select(Document).where(Document.id == document_id))
    doc = result.scalar_one_or_none()
    if not doc:
        raise HTTPException(404, "Document not found")
    if override:
        try:
            doc.expiry_date = datetime.fromisoformat(override)
            if doc.expiry_date.tzinfo is None:
                doc.expiry_date = doc.expiry_date.replace(tzinfo=timezone.utc)
        except ValueError:
            raise HTTPException(400, "expiry_date must be ISO (YYYY-MM-DD)")
    elif doc.expiry_suggested_at is not None:
        doc.expiry_date = doc.expiry_suggested_at
    else:
        raise HTTPException(400, "No suggestion to confirm — pass expiry_date")
    doc.expiry_suggested_at = None
    # A newly confirmed date starts a FRESH reminder countdown (2026-10-20
    # self-review: the stage of the old date used to carry over, silencing
    # the 30/15-day notices for the new one).
    doc.expiry_email_stage = 0
    doc.updated_at = datetime.now(timezone.utc)
    await db.commit()
    _security_audit_log("ADMIN_EXPIRY_CONFIRM", "admin",
                        f"doc={document_id} expiry={doc.expiry_date}")
    return {"document": _doc_dict(doc)}


@router.post("/admin/documents/{document_id}/expiry-suggestion/dismiss", dependencies=[Depends(_require_dispatch_auth)])
async def admin_dismiss_expiry_suggestion(document_id: int, db: AsyncSession = Depends(get_db)):
    """The AI read was wrong (or there is no expiry on the document):
    drop the suggestion without touching anything else."""
    result = await db.execute(select(Document).where(Document.id == document_id))
    doc = result.scalar_one_or_none()
    if not doc:
        raise HTTPException(404, "Document not found")
    doc.expiry_suggested_at = None
    doc.updated_at = datetime.now(timezone.utc)
    await db.commit()
    _security_audit_log("ADMIN_EXPIRY_DISMISS", "admin", f"doc={document_id}")
    return {"document": _doc_dict(doc)}


# ── Daily face-check review (2026-10-23, owner spec): the selfie
# AUTO-APPROVES by default; dispatch reviews it here after the fact. A
# reject takes the driver offline (deferred while a rider is aboard — same
# rule as the 12 h shift cap) and puts their NEXT selfie on manual review;
# an approve clears that flag and hands the auto-approve back. ────────────

@router.get("/admin/face-checks/pending", dependencies=[Depends(_require_dispatch_auth)])
async def admin_list_pending_face_checks(db: AsyncSession = Depends(get_db)):
    """Selfies waiting on dispatch review (drivers whose last selfie was
    rejected once — their checks stop auto-approving)."""
    r = await db.execute(
        select(Document, User.first_name, User.last_name, User.photo_url)
        .join(User, Document.user_id == User.id)
        .where(Document.doc_type == "selfie_check",
               Document.status == "pending")
        .order_by(Document.created_at.desc()))
    out = []
    for doc, first, last, photo in r.all():
        out.append({
            "id": doc.id,
            "user_id": doc.user_id,
            "driver_name": f"{first or ''} {last or ''}".strip(),
            "photo_url": photo,
            "file_path": doc.file_path,
            "created_at": doc.created_at.isoformat() if doc.created_at else None,
        })
    return {"face_checks": out}


@router.post("/admin/face-checks/{document_id}/approve", dependencies=[Depends(_require_dispatch_auth)])
async def admin_approve_face_check(document_id: int, db: AsyncSession = Depends(get_db)):
    """Approve a pending selfie: stamps the daily check and hands the
    auto-approve back (a deferred kick, if any, dies with the review)."""
    result = await db.execute(select(Document).where(Document.id == document_id))
    doc = result.scalar_one_or_none()
    if not doc:
        raise HTTPException(404, "Document not found")
    if doc.doc_type != "selfie_check":
        raise HTTPException(400, "Not a face check document")
    doc.status = "approved"
    doc.rejection_reason = None
    doc.updated_at = datetime.now(timezone.utc)
    u_r = await db.execute(select(User).where(User.id == doc.user_id))
    driver = u_r.scalar_one_or_none()
    if driver:
        driver.last_face_verified_at = utc_now()
        driver.face_review_required = False
        driver.face_kick_pending = False
    await db.commit()
    _security_audit_log("ADMIN_FACE_CHECK_APPROVE", "admin",
                        f"doc={document_id} user_id={doc.user_id}")
    # Live unlock (same socket as the reject): the app's grey "Selfie en
    # revisión" GO clears now instead of waiting out the 30 s poll.
    if driver:
        try:
            await notify_user(driver.id, "face_check_reviewed",
                              {"approved": True})
        except Exception as e:
            logging.warning("[Admin] face-check approve socket failed for %s: %s",
                            driver.id, e)
    if driver and driver.fcm_token:
        es = user_lang(driver) == "es"
        _safe_create_task(
            _send_fcm_push_async(
                driver.fcm_token,
                "✅ Selfie aprobada" if es else "✅ Selfie approved",
                "Ya puedes conectarte y recibir viajes" if es
                else "You can go online and receive rides now",
                {"type": "face_check_approved"},
            ),
            name=f"face_check_approved_{driver.id}",
        )
    return {"document": _doc_dict(doc)}


@router.post("/admin/face-checks/{document_id}/reject", dependencies=[Depends(_require_dispatch_auth)])
async def admin_reject_face_check(document_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Reject a selfie (dress code): the driver goes offline NOW — unless a
    rider is aboard, in which case face_kick_pending defers the cut to the
    trip's end (trips.py applies it) — and their next selfie stops
    auto-approving until dispatch approves one."""
    try:
        body = await request.json()
        reason = body.get("reason") if isinstance(body, dict) else None
    except Exception:
        reason = None
    result = await db.execute(select(Document).where(Document.id == document_id))
    doc = result.scalar_one_or_none()
    if not doc:
        raise HTTPException(404, "Document not found")
    if doc.doc_type != "selfie_check":
        raise HTTPException(400, "Not a face check document")
    doc.status = "rejected"
    doc.rejection_reason = reason
    doc.updated_at = datetime.now(timezone.utc)
    u_r = await db.execute(select(User).where(User.id == doc.user_id))
    driver = u_r.scalar_one_or_none()
    kick_deferred = False
    if driver:
        driver.face_review_required = True
        # Rider aboard wins (the SAME set the 12 h shift cap uses to keep a
        # driver online): a committed trip defers the cut to its end —
        # trips.py applies face_kick_pending when the trip closes.
        _COMMITTED_TRIP_STATUSES = (
            "accepted", "driver_en_route", "arrived", "in_trip",
            "scheduled_accepted", "scheduled_active",
        )
        active = await db.execute(
            select(Trip.id).where(
                and_(Trip.driver_id == driver.id,
                     Trip.status.in_(_COMMITTED_TRIP_STATUSES))).limit(1))
        if active.scalar_one_or_none():
            # Rider aboard wins — the cut lands when the trip closes.
            driver.face_kick_pending = True
            kick_deferred = True
        else:
            # Same retirement as a manual offline: no pending offer outlives
            # the flip (expire also drops the Live Activity offer card).
            driver.face_kick_pending = False
            driver.is_online = False
            driver.online_since = None
            from routers.dispatch import expire_pending_offers_for_driver  # lazy: import cycle
            await expire_pending_offers_for_driver(db, driver.id, "face check rejected")
    await db.commit()
    if driver and not kick_deferred and _HAS_FIRESTORE:
        try:
            firestore_sync.sync_driver_location(driver.id, driver.lat or 0, driver.lng or 0, False)
        except Exception:
            pass
    _security_audit_log("ADMIN_FACE_CHECK_REJECT", "admin",
                        f"doc={document_id} user_id={doc.user_id} deferred={kick_deferred}")
    # Instant socket to the live app (same pattern as go_online_gate_changed)
    # — without it the driver only learned by TAPPING the push banner, and
    # their heartbeats re-onlined them against the DB write above.
    if driver:
        try:
            await notify_user(driver.id, "face_check_reviewed",
                              {"approved": False, "deferred": kick_deferred})
        except Exception as e:
            logging.warning("[Admin] face-check reject socket failed for %s: %s",
                            driver.id, e)
    if driver and driver.fcm_token:
        es = user_lang(driver) == "es"
        _safe_create_task(
            _send_fcm_push_async(
                driver.fcm_token,
                "📷 Selfie rechazada" if es else "📷 Selfie rejected",
                "No cumple con las normas de vestimenta" if es
                else "Does not meet the dress code rules",
                {"type": "face_check_rejected"},
            ),
            name=f"face_check_rejected_{driver.id}",
        )
    return {"document": _doc_dict(doc), "kick_deferred": kick_deferred}


# ── Dispatch GO switch (2026-10-23, owner spec — "un botón para desactivar
# y activar el botón de go online de cada driver y que funcione instantaneo")
@router.post("/admin/users/{user_id}/go-online-gate", dependencies=[Depends(_require_dispatch_auth)])
async def admin_go_online_gate(user_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """disabled=True kills the driver's online state on the spot (pending
    offers expire, Live Activity offer drops, Firestore goes offline) and
    the live app is told over the socket; the GO button then stays dead
    (can_go_online blocks + the online flip 403s) until re-enabled here."""
    try:
        body = await request.json()
    except Exception:
        body = {}
    disabled = body.get("disabled") if isinstance(body, dict) else None
    if not isinstance(disabled, bool):
        raise HTTPException(400, "disabled (bool) required")
    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalar_one_or_none()
    if not user:
        raise HTTPException(404, "User not found")
    user.go_online_disabled = disabled
    if disabled:
        user.is_online = False
        user.online_since = None
        from routers.dispatch import expire_pending_offers_for_driver  # lazy: import cycle
        await expire_pending_offers_for_driver(db, user.id, "go online disabled by dispatch")
    await db.commit()
    if disabled and _HAS_FIRESTORE:
        try:
            firestore_sync.sync_driver_location(user.id, user.lat or 0, user.lng or 0, False)
        except Exception:
            pass
    _security_audit_log("ADMIN_GO_ONLINE_GATE", "admin",
                        f"user_id={user_id} disabled={disabled}")
    try:
        await notify_user(user.id, "go_online_gate_changed",
                          {"disabled": disabled})
    except Exception as e:
        logging.warning("[Admin] go-online gate socket failed for %s: %s",
                        user.id, e)
    return {"ok": True, "disabled": disabled}


@router.post("/admin/drivers/{user_id}/presence", dependencies=[Depends(_require_dispatch_auth)])
async def admin_set_driver_presence(user_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Dispatch online/offline switch for one APPROVED driver (owner spec
    2026-10-29), live:

    * online=false: the driver goes offline now (DB + Firestore, pending
      offers retired), a forced-offline latch stops stale heartbeats from
      reviving him, and the live app is told to drop to its home screen.
    * online=true: the latch lifts and the live app is told to go online;
      the app runs its normal GO (location, channels) and that write puts
      him online. Nothing is faked server-side without a GPS fix.
    """
    try:
        body = await request.json()
    except Exception:
        body = {}
    online = body.get("online") if isinstance(body, dict) else None
    if not isinstance(online, bool):
        raise HTTPException(400, "online (bool) required")
    user = (await db.execute(select(User).where(User.id == user_id))).scalar_one_or_none()
    if not user or user.role != "driver":
        raise HTTPException(404, "Driver not found")
    approved = ((user.verification_status or "").lower() == "approved"
                and user.status in ACTIVE_ACCOUNT_STATUSES)
    if not approved:
        raise HTTPException(400, "Solo conductores aprobados")
    from services import presence_latch
    if online:
        if user.go_online_disabled:
            raise HTTPException(409, "El GO de este conductor está desactivado")
        from routers.system import maintenance_is_on  # lazy: import cycle
        if await maintenance_is_on(db):
            raise HTTPException(409, "Cruise está en mantenimiento")
        await presence_latch.clear(db, user.id)
        await db.commit()
    else:
        from routers.dispatch import expire_pending_offers_for_driver  # lazy: import cycle
        await expire_pending_offers_for_driver(db, user.id, "dispatch presence switch")
        await presence_latch.latch(db, [user.id])
        await db.execute(
            User.__table__.update().where(User.__table__.c.id == user.id)
            .values(is_online=False, online_since=None)
        )
        await db.commit()
        if _HAS_FIRESTORE:
            try:
                firestore_sync.sync_driver_location(user.id, user.lat or 0, user.lng or 0, False)
            except Exception:
                pass
    _security_audit_log("ADMIN_DRIVER_PRESENCE", "admin",
                        f"user_id={user_id} online={online}")
    try:
        await notify_user(user.id, "dispatch_presence_set", {"online": online})
    except Exception as e:
        logging.warning("[Admin] presence socket failed for %s: %s", user.id, e)
    # Owner copy 2026-10-29 (never mentions Dispatch).
    if user.fcm_token:
        try:
            await _send_fcm_push_async(
                user.fcm_token,
                "Estás conectado" if online else "Has sido desconectado",
                "Disponible para recibir viajes" if online else "No estás recibiendo viajes",
                {"type": "dispatch_presence_set", "online": "1" if online else "0"},
                title_en="You are online" if online else "You have been disconnected",
                body_en="Available to receive rides" if online else "You are not receiving rides",
            )
        except Exception as e:
            logging.warning("[Admin] presence push failed for %s: %s", user.id, e)
    return {"ok": True, "online": online}


# ── Digital contracts admin (2026-10-21, user spec — Uber-style): consult
# acceptances, download receipt PDFs, update the documents (version bump →
# re-acceptance wave), and read the version history ──────────────────────

@router.get("/admin/contracts", dependencies=[Depends(_require_dispatch_auth)])
async def admin_list_contracts(db: AsyncSession = Depends(get_db)):
    """The current legal documents (both locales) for the dispatch editor —
    slug, title, live version and full markdown."""
    r = await db.execute(select(LegalDocument).order_by(
        LegalDocument.slug, LegalDocument.locale))
    return {"documents": [{
        "slug": d.slug, "locale": d.locale, "title": d.title,
        "version": d.version, "is_required": bool(d.is_required),
        "content_markdown": d.content_markdown,
        "updated_at": d.updated_at.isoformat() if d.updated_at else None,
        "updated_by": d.updated_by,
    } for d in r.scalars().all()]}


@router.get("/admin/contracts/acceptances", dependencies=[Depends(_require_dispatch_auth)])
async def admin_contract_acceptances(user_id: Optional[int] = None, db: AsyncSession = Depends(get_db)):
    """Who accepted what, at which version, when, from which IP."""
    q = (select(ConsentLog, User.first_name, User.last_name)
         .join(User, ConsentLog.user_id == User.id)
         .where(ConsentLog.action == "accepted",
                ConsentLog.consent_type.in_(
                    ["contract_acceptance", "independent_contractor_agreement"]))
         .order_by(ConsentLog.created_at.desc()))
    if user_id is not None:
        q = q.where(ConsentLog.user_id == user_id)
    r = await db.execute(q.limit(500))
    out = []
    for log, first, last in r.all():
        out.append({
            "user_id": log.user_id,
            "driver_name": f"{first or ''} {last or ''}".strip(),
            "document_id": log.document_id or log.consent_type,
            "version": log.version,
            "accepted_at": log.created_at.isoformat() if log.created_at else None,
            "ip_address": log.ip_address,
            "content_hash": log.content_hash,
        })
    return {"acceptances": out}


@router.put("/admin/contracts/{slug}", dependencies=[Depends(_require_dispatch_auth)])
async def admin_update_contract(slug: str, request: Request, db: AsyncSession = Depends(get_db)):
    """Update a legal document from dispatch: bumps the version, appends to
    the version history, and every driver below the new version falls back
    to needs_acceptance (the gate re-asks them at their next GO)."""
    body = await request.json()
    content = (body.get("content_markdown") or "").strip()
    locale = (body.get("locale") or "en").strip().lower()[:5]
    notes = (body.get("notes") or "").strip()
    if not content:
        raise HTTPException(400, "content_markdown required")

    r = await db.execute(select(LegalDocument).where(
        LegalDocument.slug == slug, LegalDocument.locale == locale))
    doc = r.scalars().first()
    if doc is None:
        raise HTTPException(404, "Unknown contract")
    try:
        major, minor = doc.version.split(".")[:2]
        new_version = f"{major}.{int(minor) + 1}"
    except Exception:
        new_version = f"{doc.version}.1"

    now = datetime.now(timezone.utc)
    db.add(LegalDocumentVersion(
        slug=slug, locale=locale, version=new_version,
        content_markdown=content, created_at=now,
        created_by=f"dispatch: {notes}" if notes else "dispatch"))
    doc.content_markdown = content
    doc.version = new_version
    doc.updated_at = now
    doc.updated_by = "dispatch"
    await db.commit()
    _security_audit_log("ADMIN_CONTRACT_UPDATE", "admin",
                        f"slug={slug} locale={locale} v={new_version}")
    return {"slug": slug, "locale": locale, "version": new_version}


@router.get("/admin/contracts/versions", dependencies=[Depends(_require_dispatch_auth)])
async def admin_contract_versions(slug: Optional[str] = None, db: AsyncSession = Depends(get_db)):
    """Version history of the legal documents (append-only)."""
    q = select(LegalDocumentVersion).order_by(LegalDocumentVersion.created_at.desc())
    if slug:
        q = q.where(LegalDocumentVersion.slug == slug)
    r = await db.execute(q.limit(100))
    out = [{
        "slug": v.slug, "locale": v.locale, "version": v.version,
        "created_at": v.created_at.isoformat() if v.created_at else None,
        "created_by": v.created_by,
        "chars": len(v.content_markdown or ""),
    } for v in r.scalars().all()]
    return {"versions": out}


@router.get("/admin/contracts/{slug}/receipt.pdf", dependencies=[Depends(_require_dispatch_auth)])
async def admin_contract_receipt(slug: str, user_id: int, db: AsyncSession = Depends(get_db)):
    """Dispatch downloads the signed-copy PDF for a driver."""
    from routers.legal import _build_receipt_pdf, _receipt_for
    user_r = await db.execute(select(User).where(User.id == user_id))
    user = user_r.scalar_one_or_none()
    if not user:
        raise HTTPException(404, "User not found")
    doc, log = await _receipt_for(db, user, slug)
    pdf_bytes = _build_receipt_pdf(doc, log, user)
    _security_audit_log("ADMIN_CONTRACT_RECEIPT", "admin",
                        f"slug={slug} user_id={user_id}")
    return Response(
        content=pdf_bytes, media_type="application/pdf",
        headers={"Content-Disposition":
                 f'attachment; filename="receipt_{slug}_u{user_id}_v{doc.version}.pdf"'})


# Doc types an operator may upload FOR the user (the driver's own upload
# set + the identity docs, which live as user columns until the backfill).
_ADMIN_UPLOAD_DOC_TYPES = {
    "drivers_license", "insurance", "registration", "vehicle_inspection",
    "background_check", "profile_photo", "id_document", "selfie",
    "biometric_video",
}


@router.post("/admin/users/{user_id}/documents", dependencies=[Depends(_require_dispatch_auth)])
async def admin_upload_user_document(
    user_id: int,
    doc_type: str = Form(...),
    file: UploadFile = File(...),
    vehicle_id: Optional[int] = Form(None),
    db: AsyncSession = Depends(get_db),
):
    """Dispatch uploads or replaces a document photo FOR the user
    (2026-10-17, user spec: "si el usuario necesita ayuda para subirlos yo
    mismo lo puedo actualizar"). Same storage/upsert/mirror pipeline as the
    driver's own upload (_store_driver_document): the row lands pending for
    review and the panel mirror + user columns stay in sync.
    """
    _sanitize_string(doc_type)
    if doc_type not in _ADMIN_UPLOAD_DOC_TYPES:
        raise HTTPException(400, f"Invalid document type. Allowed: {', '.join(sorted(_ADMIN_UPLOAD_DOC_TYPES))}")

    result = await db.execute(select(User).where(User.id == user_id))
    target = result.scalar_one_or_none()
    if not target:
        raise HTTPException(404, "User not found")

    from routers.drivers import _store_driver_document
    data = await file.read()
    doc = await _store_driver_document(
        db, target, doc_type, data, vehicle_id=vehicle_id)
    # The profile-photo card IS the avatar for the operator (2026-10-29): a
    # replacement from dispatch also becomes the user's profile photo, under
    # the user's own storage path. Non-image files (PDF) only update the doc.
    if doc_type == "profile_photo" and (data[:2] == b"\xff\xd8" or data[:8] == b"\x89PNG\r\n\x1a\n"):
        from routers.auth import store_profile_photo
        try:
            await store_profile_photo(db, user_id, data, "jpg" if data[:2] == b"\xff\xd8" else "png")
            await db.commit()
        except HTTPException as e:
            logging.warning("[Admin] avatar update from profile_photo doc failed for %s: %s", user_id, e.detail)
    logging.info("[Admin] Document %s (%s) uploaded by dispatch for user %s",
                 doc.id, doc_type, user_id)
    _security_audit_log("ADMIN_DOCUMENT_UPLOAD", "admin",
                        f"user_id={user_id} doc_type={doc_type} doc_id={doc.id}")
    return {"document": _doc_dict(doc)}


@router.post("/admin/users/{user_id}/background-check-status", dependencies=[Depends(_require_dispatch_auth)])
async def admin_set_background_check_status(user_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Manual background-check decision from dispatch (2026-10-15 user spec:
    "aprobar o rechazar el social" en la ficha de la persona). Until now the
    Checkr webhook was the only writer of `background_check_status`.

    approve → "clear" (the value can_go_online / recompute_driver_approval
    gate on); reject → "consider" — Checkr's own adverse word, so every
    reader (app to-do hub, re-initiation guard) already understands it. The
    driver is notified on every channel and the account recompute runs, same
    as a document decision.
    """
    body = await request.json()
    action = (body.get("action") or "").lower()
    if action not in ("approve", "reject"):
        raise HTTPException(400, "action must be 'approve' or 'reject'")
    reason = (body.get("reason") or "").strip()

    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalar_one_or_none()
    if not user:
        raise HTTPException(404, "User not found")

    user.background_check_status = "clear" if action == "approve" else "consider"
    if action == "approve":
        user.background_check_completed_at = datetime.now(timezone.utc)
    await db.commit()
    _security_audit_log("ADMIN_BACKGROUND_CHECK_REVIEW", "admin",
                        f"user_id={user_id} action={action}")
    logging.info("[Admin] Background check %s by dispatch for user %s",
                 action, user_id)

    from services import driver_approval
    try:
        await driver_approval.notify_document_reviewed(
            user, "background_check", action == "approve",
            reason=reason or None)
    except Exception as e:
        logging.warning("[Admin] background-check notify failed: %s", e)
    try:
        await driver_approval.recompute_driver_approval(db, user)
    except Exception as e:
        logging.warning("[Admin] approval recompute failed: %s", e)
    return {"background_check_status": user.background_check_status}



# The panel writes and shows a reservation in the PICKUP's hour (owner
# 2026-11-07: "alabama y florida deben tener sus propios horarios al igual
# que para cualquier estado futuro"). Offline lookup, no cost — see
# services/local_zone.py. `at` names the abbreviation for that instant
# (CST vs CDT); without it, now.
@router.get("/admin/geo/time-zone", dependencies=[Depends(_require_dispatch_auth)])
async def admin_time_zone(
    lat: float = Query(..., ge=-90, le=90),
    lng: float = Query(..., ge=-180, le=180),
    at: Optional[datetime] = Query(default=None),
):
    from services import local_zone
    return local_zone.describe(lat, lng, at)
