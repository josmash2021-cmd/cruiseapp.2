import os, time, math, secrets, logging, json, re, base64, asyncio, collections, hashlib, hmac
import urllib.request, urllib.parse, urllib.error
from datetime import datetime, timedelta, timezone
from typing import Optional, List
from fastapi import APIRouter, Depends, HTTPException, Header, Request, Query, Body, UploadFile, File
from fastapi.responses import JSONResponse, FileResponse, Response
from sqlalchemy import select, func, and_, or_, text
from sqlalchemy.ext.asyncio import AsyncSession
from models.database import (
    get_db, SessionLocal, User, Trip, RiderPaymentMethod, Vehicle, DispatchOffer, Rating,
    OTPCode, SupportChat, SupportMessage,
)
from models.schemas import PaymentIntentIn, PayPalOrderIn, PayPalCaptureIn, RiderPaymentMethodIn, BankAccountAttachIn, SaveWalletMethodIn
from utils.security import (
    HMAC_SECRET,

    _get_current_user, _verify_api_key, _require_dispatch_auth,
    pwd, _create_token, _create_refresh_token, _create_login_token,
    _check_login_throttle, _record_login_failure, _clear_login_failures,
    JWT_SECRET, JWT_ALGORITHM,
)
from utils.helpers import _safe_create_task, _haversine, _abs_photo_url, _user_dict, _resolve_rider_display, _gen_pickup_pin, user_lang, _driver_cancel_copy
from services.fcm_service import _send_fcm_push
from services import vehicle_tiers, web_pricing
from services.payment_security import (
    claim_stripe_event,
    execute_trip_refund,
    mark_stripe_event_processed,
    release_stripe_event,
)
from services.sms_service import notify_guest_welcome
from services.email_service import email_guest_welcome, email_vip_drink_menu
from services.email_sms_service import _send_email, _send_sms
from routers.vip import generate_vip_menu_token
from sqlalchemy.exc import IntegrityError
import jwt
from config import (
    STRIPE_SECRET, _HAS_STRIPE, _stripe_mod, STRIPE_WEBHOOK_SECRET,
    PAYPAL_CLIENT_ID, PAYPAL_SECRET, PAYPAL_SANDBOX,
    PAYPAL_CLIENT_SECRET, PAYPAL_MODE,
    firestore_sync, _HAS_FIRESTORE,
    TWILIO_ACCOUNT_SID, TWILIO_AUTH_TOKEN, TWILIO_SERVICE_SID,
)
try:
    from utils.n8n_trigger import trigger_welcome_email
except ImportError:
    trigger_welcome_email = None

router = APIRouter()


# ─────────────────────────────────────────────────────────────────
#  Stripe Customer helper
# ─────────────────────────────────────────────────────────────────

async def _get_or_create_stripe_customer(user: User, db: AsyncSession) -> Optional[str]:
    """Return the Stripe customer_id for this user, creating one on
    first use. Stored on users.stripe_customer_id so we don't hit the
    Stripe API every request. Returns None if Stripe is not configured.

    All saved cards / SetupIntents / off_session charges hang off this
    customer — without it PaymentMethods are orphaned and unusable.

    The incoming `user` may be detached from `db` (different session
    from the one that resolved the dependency), so we always re-fetch
    the row inside this session before mutating it. Without the
    re-fetch, db.commit() raised:
        Instance '<User>' is not persistent within this Session
    in production logs 2026-04-27.
    """
    if not _HAS_STRIPE:
        return None
    if user.stripe_customer_id:
        return user.stripe_customer_id
    try:
        customer = _stripe_mod.Customer.create(
            email=user.email or None,
            phone=user.phone or None,
            name=" ".join([(user.first_name or ""), (user.last_name or "")]).strip() or None,
            metadata={"user_id": str(user.id)},
        )
        # Re-fetch user inside THIS session so it's attached and
        # commit() can persist the new stripe_customer_id.
        rs = await db.execute(select(User).where(User.id == user.id))
        attached_user = rs.scalar_one_or_none()
        if attached_user is None:
            # User vanished between auth and now — extremely unlikely
            # but bail out cleanly rather than crashing.
            return customer.id
        attached_user.stripe_customer_id = customer.id
        await db.commit()
        # Sync the in-memory user instance the caller is holding so the
        # next access doesn't re-trigger the create path.
        user.stripe_customer_id = customer.id
        return customer.id
    except Exception as e:
        logging.error("[stripe] Customer.create failed for user %s: %s", user.id, e)
        return None

def _is_missing_customer_error(e: Exception) -> bool:
    """True when Stripe rejected the request because the cached
    users.stripe_customer_id doesn't exist on the CURRENT Stripe account
    (e.g. production switched to a new account and every stored customer
    id is a 'cus_' from the old one)."""
    if "No such customer" in str(e):
        return True
    return (getattr(e, "code", None) == "resource_missing"
            and getattr(e, "param", None) == "customer")


async def _recover_missing_stripe_customer(user: User, db: AsyncSession) -> Optional[str]:
    """Drop the dead cached customer id and mint a fresh customer on the
    current account via the shared helper (which persists it). Returns the
    new id, or None if creation failed."""
    user.stripe_customer_id = None
    try:
        rs = await db.execute(select(User).where(User.id == user.id))
        attached = rs.scalar_one_or_none()
        if attached is not None:
            attached.stripe_customer_id = None
            await db.commit()
    except Exception as e:
        logging.warning("[stripe] could not clear dead customer id for user %s: %s", user.id, e)
    return await _get_or_create_stripe_customer(user, db)


@router.post("/payments/setup-intent", dependencies=[Depends(_verify_api_key)])
async def create_setup_intent(
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Create a Stripe SetupIntent attached to the rider's Stripe
    customer so the saved card can be charged off_session later.

    Without `customer=`, the resulting PaymentMethod is orphaned and
    every future off_session charge fails with "No customer attached".
    The helper lazily creates the customer on first call and caches the
    id on users.stripe_customer_id."""
    if not _HAS_STRIPE:
        return {"client_secret": "seti_mock_secret_for_testing"}
    customer_id = await _get_or_create_stripe_customer(user, db)
    if not customer_id:
        raise HTTPException(500, "Could not initialise payment customer")
    try:
        try:
            intent = _stripe_mod.SetupIntent.create(
                customer=customer_id,
                usage="off_session",
                payment_method_types=["card"],
                metadata={"user_id": str(user.id)},
            )
        except _stripe_mod.error.InvalidRequestError as e:
            # Cached customer belongs to a previous Stripe account — recover once.
            if not _is_missing_customer_error(e):
                raise
            fresh_id = await _recover_missing_stripe_customer(user, db)
            if not fresh_id:
                raise
            customer_id = fresh_id
            intent = _stripe_mod.SetupIntent.create(
                customer=customer_id,
                usage="off_session",
                payment_method_types=["card"],
                metadata={"user_id": str(user.id)},
            )
        return {
            "client_secret": intent.client_secret,
            "customer_id": customer_id,
        }
    except _stripe_mod.error.StripeError as e:
        # Forward structured error data so the Flutter client can map decline codes
        # to localized user-friendly messages.
        detail = {
            "message": str(getattr(e, "user_message", None) or e),
            "code": getattr(e, "code", None),
            "decline_code": getattr(e, "decline_code", None),
            "type": getattr(e, "type", None),
        }
        raise HTTPException(400, detail=detail)


# -------------------------------------------------------
#  STRIPE PAYMENT ENDPOINTS
# -------------------------------------------------------

@router.post("/payments/create-intent", dependencies=[Depends(_verify_api_key)])
async def create_payment_intent(body: PaymentIntentIn, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Create a Stripe PaymentIntent for a ride payment."""
    if body.currency.lower() != "usd":
        raise HTTPException(400, "Ride payments must be in USD")
    if body.trip_id:
        trip_r = await db.execute(select(Trip).where(Trip.id == body.trip_id))
        trip = trip_r.scalar_one_or_none()
        if not trip:
            raise HTTPException(404, "Trip not found")
        if user.role != "rider" or trip.rider_id != user.id:
            raise HTTPException(403, "Not your trip")
        if trip.stripe_payment_intent_id:
            raise HTTPException(409, "This trip already has a PaymentIntent")
        if not trip.fare or trip.fare <= 0:
            raise HTTPException(400, "Trip has no payable fare")
        expected_cents = int(round(trip.fare * 100))
        if body.amount < expected_cents:
            raise HTTPException(400, f"Payment amount cannot be less than the trip fare (${trip.fare:.2f})")
        max_allowed = int(trip.fare * 1.20 * 100) if body.hold_only else expected_cents
        if body.amount > max_allowed:
            raise HTTPException(400, "Payment amount does not match the trip fare")
    if body.amount <= 0 or body.amount > 100000:
        raise HTTPException(400, "Invalid payment amount")
    if not _HAS_STRIPE:
        # Return mock data when Stripe is not configured
        return {
            "client_secret": "mock_secret_for_testing",
            "payment_intent_id": f"pi_mock_{int(time.time())}",
            "status": "requires_payment_method",
            "amount": body.amount,
            "currency": body.currency,
        }
    try:
        intent_params = {
            "amount": body.amount,
            "currency": "usd",
            "metadata": {"rider_id": str(user.id), "kind": "fare"},
        }
        # Always pass customer when we have one — required by Stripe to
        # use a saved PaymentMethod (off_session charges) and lets the
        # rider's saved cards / bank accounts surface in payment sheets.
        customer_id = await _get_or_create_stripe_customer(user, db)
        if not customer_id:
            raise HTTPException(500, "Could not initialise payment customer")
        intent_params["customer"] = customer_id
        off_session = bool(body.payment_method_id)
        if off_session:
            intent_params["payment_method"] = body.payment_method_id
            intent_params["confirm"] = True
            intent_params["off_session"] = True
            intent_params["automatic_payment_methods"] = {
                "enabled": True,
                "allow_redirects": "never",
            }
        else:
            intent_params["automatic_payment_methods"] = {"enabled": True}

        # Hold-only: authorize but do NOT capture yet (capture on trip completion)
        if body.hold_only:
            intent_params["capture_method"] = "manual"

        # Save the payment method for future charges — but ONLY when the rider
        # is present to approve it.
        #
        # This was set unconditionally, and Stripe rejects the combination
        # outright: `setup_future_usage` together with `off_session=True` is an
        # error, not a warning. So the request never became a charge. Nothing
        # was authorised, nothing was debited, and the rider got Stripe's
        # internal explanation printed at them as if their bank had declined —
        # the same result for every rider paying with a saved method, every
        # time, which is why it looked like the button did nothing.
        #
        # The flag is also pointless in that branch: a `payment_method_id` only
        # exists because the method was already saved. There is nothing left to
        # set up. It belongs on the on-session path, where the rider is looking
        # at a payment sheet and can complete whatever the bank asks for.
        if not off_session:
            intent_params["setup_future_usage"] = "off_session"

        if body.trip_id:
            intent_params["metadata"]["trip_id"] = str(body.trip_id)

        try:
            intent = _stripe_mod.PaymentIntent.create(**intent_params)
        except _stripe_mod.error.InvalidRequestError as e:
            # Cached customer belongs to a previous Stripe account — drop it,
            # mint a fresh one on the current account and retry ONCE. Any
            # failure of the retry falls through to the generic catch below.
            if not _is_missing_customer_error(e) or "customer" not in intent_params:
                raise
            fresh_id = await _recover_missing_stripe_customer(user, db)
            if not fresh_id:
                raise
            intent_params["customer"] = fresh_id
            intent = _stripe_mod.PaymentIntent.create(**intent_params)
        return {
            "client_secret": intent.client_secret,
            "payment_intent_id": intent.id,
            "status": intent.status,
            "amount": intent.amount,
            "currency": intent.currency,
        }
    except _stripe_mod.error.StripeError as e:
        # Forward structured error data so the Flutter client can map decline codes
        # to localized user-friendly messages.
        detail = {
            "message": str(getattr(e, "user_message", None) or e),
            "code": getattr(e, "code", None),
            "decline_code": getattr(e, "decline_code", None),
            "type": getattr(e, "type", None),
        }
        raise HTTPException(400, detail=detail)


@router.get("/payments/intent/{intent_id}", dependencies=[Depends(_verify_api_key)])
async def get_payment_intent(intent_id: str, user: User = Depends(_get_current_user)):
    """Check the status of a PaymentIntent."""
    if not _HAS_STRIPE:
        return {"payment_intent_id": intent_id, "status": "succeeded", "amount": 0}
    try:
        intent = _stripe_mod.PaymentIntent.retrieve(intent_id)
        return {
            "payment_intent_id": intent.id,
            "status": intent.status,
            "amount": intent.amount,
            "currency": intent.currency,
        }
    except _stripe_mod.error.StripeError as e:
        # Forward structured error data so the Flutter client can map decline codes
        # to localized user-friendly messages.
        detail = {
            "message": str(getattr(e, "user_message", None) or e),
            "code": getattr(e, "code", None),
            "decline_code": getattr(e, "decline_code", None),
            "type": getattr(e, "type", None),
        }
        raise HTTPException(400, detail=detail)


@router.post("/payments/cancel/{intent_id}", dependencies=[Depends(_verify_api_key)])
async def cancel_payment_intent(intent_id: str, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    """Cancel a held PaymentIntent when a rider cancels before trip starts.
    Releasing the hold immediately so the rider's funds are freed."""
    # SECURITY: verify the caller owns this PaymentIntent (or is admin/dispatch)
    if user.role not in ("admin", "dispatch"):
        trip_r = await db.execute(
            select(Trip).where(Trip.stripe_payment_intent_id == intent_id)
        )
        trip = trip_r.scalar_one_or_none()
        if not trip:
            raise HTTPException(404, "No trip found for this payment intent")
        if trip.rider_id != user.id:
            logging.warning("[Payment] Unauthorized cancel attempt on %s by user %s", intent_id, user.id)
            raise HTTPException(403, "You are not authorized to cancel this payment")
        # A hold tied to an ACTIVE trip is not releasable here — the only
        # release path is the trip-cancel flow (_release_or_capture_fee_on_cancel),
        # which also settles any cancellation fee owed.
        if trip.status not in ("cancelled", "completed"):
            raise HTTPException(409, "Cannot release the hold while the trip is still active")
    if not _HAS_STRIPE:
        return {"payment_intent_id": intent_id, "status": "canceled", "cancelled": True}
    try:
        intent = _stripe_mod.PaymentIntent.cancel(intent_id)
        logging.info("[Payment] Cancelled hold %s for user %s", intent_id, user.id)
        return {
            "payment_intent_id": intent.id,
            "status": intent.status,
            "cancelled": intent.status == "canceled",
        }
    except _stripe_mod.error.StripeError as e:
        # If already captured/succeeded, log but don't crash — trip was completed
        logging.warning("[Payment] Could not cancel %s: %s", intent_id, e)
        return {"payment_intent_id": intent_id, "status": "error", "cancelled": False}


@router.post("/payments/capture/{intent_id}", dependencies=[Depends(_verify_api_key)])
async def capture_payment_intent(intent_id: str, user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    trip_r = await db.execute(
        select(Trip).where(Trip.stripe_payment_intent_id == intent_id)
    )
    trip = trip_r.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "No trip found for this payment intent")
    is_owner = user.role == "rider" and trip.rider_id == user.id
    is_driver = user.role == "driver" and trip.driver_id == user.id
    if not (is_owner or is_driver or user.role in ("admin", "dispatch")):
        raise HTTPException(403, "You are not authorized to capture this payment")
    if trip.status != "completed":
        raise HTTPException(409, "Only a completed trip can be captured here")

    from routers.trips import _charge_trip
    from services.completed_trip_settlement import settle_completed_trip
    result = await _charge_trip(trip, db)
    collected = result.get("collected_cents")
    amount = collected / 100.0 if collected is not None else None
    await settle_completed_trip(db, trip, collected_amount=amount)
    await db.commit()
    return {
        "payment_intent_id": intent_id,
        "status": result.get("status"),
        "payment_status": trip.payment_status,
        "amount": result.get("amount", 0),
        "captured": trip.payment_status in ("paid", "partial", "not_required"),
    }


# ═══════════════════════════════════════════════════════════════════
#  RIDER PAYMENT METHOD SYNC
# ═══════════════════════════════════════════════════════════════════

@router.post("/users/me/payment-methods/sync", dependencies=[Depends(_verify_api_key)])
async def sync_payment_method(
    body: RiderPaymentMethodIn,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Sync a Stripe PaymentMethod to the backend after client-side tokenization.
    Creates or updates a RiderPaymentMethod row so the card is available for
    off-session charging and survives app reinstalls."""
    if not body.stripe_pm_id:
        raise HTTPException(400, "stripe_pm_id is required")
    # Check if already exists
    existing_r = await db.execute(
        select(RiderPaymentMethod).where(
            RiderPaymentMethod.user_id == user.id,
            RiderPaymentMethod.stripe_pm_id == body.stripe_pm_id,
        )
    )
    existing = existing_r.scalar_one_or_none()
    if existing:
        return {"status": "already_exists", "method_id": existing.id}

    # Unset previous default if this one should be default
    if body.set_default:
        await db.execute(
            text("""
                UPDATE rider_payment_methods
                SET is_default = FALSE
                WHERE user_id = :uid
            """),
            {"uid": user.id},
        )

    method = RiderPaymentMethod(
        user_id=user.id,
        method_type=body.method_type or "stripe_card",
        display_name=body.display_name or "Card",
        stripe_pm_id=body.stripe_pm_id,
        is_default=body.set_default,
    )
    db.add(method)
    await db.commit()
    await db.refresh(method)
    return {"status": "created", "method_id": method.id}


@router.post("/payments/save-wallet-method", dependencies=[Depends(_verify_api_key)])
async def save_wallet_method(
    body: SaveWalletMethodIn,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Persist the card behind a confirmed Apple Pay / Google Pay payment.

    The wallet sheet confirms a PaymentIntent created with the rider's
    customer and setup_future_usage=off_session, so Stripe attaches the
    underlying card to that customer — but without a rider_payment_methods
    ROW the booking gate ("No payment method on file") and the scheduled
    dispatcher's off-session hold cannot see it. This endpoint reads the
    PaymentMethod off the confirmed intent and files the row.
    """
    if body.method_type not in ("apple_pay", "google_pay"):
        raise HTTPException(400, "method_type must be apple_pay or google_pay")
    if not _HAS_STRIPE:
        return {"status": "skipped"}
    if not body.payment_intent_id and not body.setup_intent_id:
        raise HTTPException(400, "payment_intent_id or setup_intent_id is required")
    try:
        if body.setup_intent_id:
            si = _stripe_mod.SetupIntent.retrieve(body.setup_intent_id)
            metadata = getattr(si, "metadata", None) or {}
            pm_id = getattr(si, "payment_method", None)
            customer_on_intent = getattr(si, "customer", None)
        else:
            intent = _stripe_mod.PaymentIntent.retrieve(body.payment_intent_id)
            metadata = getattr(intent, "metadata", None) or {}
            pm_id = getattr(intent, "payment_method", None)
            customer_on_intent = getattr(intent, "customer", None)
    except _stripe_mod.error.StripeError as e:
        raise HTTPException(400, str(getattr(e, "user_message", None) or e))
    # The intent must belong to the caller — the rider/user id metadata is
    # written at creation and cannot be edited from the client.
    owner = metadata.get("rider_id") or metadata.get("user_id")
    if owner != str(user.id):
        raise HTTPException(403, "Not your payment intent")
    if not pm_id:
        raise HTTPException(400, "Intent carries no payment method")
    # And the card must actually be parked on the rider's customer, or an
    # off-session charge against it will fail later.
    customer_id = await _get_or_create_stripe_customer(user, db)
    if customer_id and customer_on_intent not in (None, customer_id):
        raise HTTPException(400, "Payment method is not attached to your account")

    display = "Apple Pay" if body.method_type == "apple_pay" else "Google Pay"
    existing_r = await db.execute(
        select(RiderPaymentMethod).where(
            RiderPaymentMethod.user_id == user.id,
            RiderPaymentMethod.stripe_pm_id == pm_id,
        )
    )
    existing = existing_r.scalar_one_or_none()
    if existing:
        return {"status": "already_exists", "method_id": existing.id}
    method = RiderPaymentMethod(
        user_id=user.id,
        method_type=body.method_type,
        display_name=display,
        stripe_pm_id=pm_id,
        is_default=False,
    )
    db.add(method)
    await db.commit()
    await db.refresh(method)
    logging.info("[Wallet] Saved %s pm for rider %s", body.method_type, user.id)
    return {"status": "created", "method_id": method.id}


@router.get("/users/me/payment-methods", dependencies=[Depends(_verify_api_key)])
async def get_my_payment_methods(
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Return all saved payment methods for the current rider.
    Used by the Flutter app to restore cards after reinstall."""
    result = await db.execute(
        select(RiderPaymentMethod).where(RiderPaymentMethod.user_id == user.id)
            .order_by(RiderPaymentMethod.is_default.desc(), RiderPaymentMethod.created_at.desc())
    )
    methods = result.scalars().all()
    return [
        {
            "id": m.id,
            "method_type": m.method_type,
            "display_name": m.display_name,
            "stripe_pm_id": m.stripe_pm_id,
            "is_default": m.is_default,
            "created_at": m.created_at.isoformat() if m.created_at else None,
        }
        for m in methods
    ]


# ═══════════════════════════════════════════════════════════════════
#  STRIPE LINK / FINANCIAL CONNECTIONS (BANK ACCOUNT)
# ═══════════════════════════════════════════════════════════════════

@router.post("/stripe/financial-connections", dependencies=[Depends(_verify_api_key)])
async def create_financial_connections_session(
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Create a Stripe Financial Connections session so the rider can link
    a bank account for ACH payments. Returns a URL to open in a WebView
    or external browser."""
    if not _HAS_STRIPE:
        raise HTTPException(503, "Stripe not configured on this server")

    customer_id = await _get_or_create_stripe_customer(user, db)
    if not customer_id:
        raise HTTPException(500, "Could not initialise payment customer")

    try:
        session = _stripe_mod.financial_connections.Session.create(
            account_holder={"type": "customer", "customer": customer_id},
            permissions=["payment_method"],
            return_url=f"{os.environ.get('PUBLIC_URL', 'https://cruiseinride.com')}/bank-connected",
        )
        # NOTE: FC Sessions have NO hosted `url` — the object only carries a
        # client_secret that the native SDK (flutter_stripe
        # collectFinancialConnectionsAccounts) uses to launch the bank
        # linking sheet. Returning session.url here 500'd in production.
        return {"client_secret": session.client_secret, "session_id": session.id}
    except _stripe_mod.error.StripeError as e:
        logging.error("[Stripe] Financial Connections session failed: %s", e)
        raise HTTPException(400, str(getattr(e, "user_message", None) or e))


@router.post("/stripe/bank-accounts/attach", dependencies=[Depends(_verify_api_key)])
async def attach_bank_account(
    payload: BankAccountAttachIn,
    request: Request,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Convert a Financial Connections account (collected client-side by the
    native Stripe SDK) into a us_bank_account PaymentMethod, attach it to the
    rider's Stripe customer and register it in rider_payment_methods so it
    shows in settings and can be charged via ACH."""
    if not _HAS_STRIPE:
        raise HTTPException(503, "Stripe not configured on this server")

    customer_id = await _get_or_create_stripe_customer(user, db)
    if not customer_id:
        raise HTTPException(500, "Could not initialise payment customer")

    # Stripe REQUIRES billing_details[name] on us_bank_account PaymentMethods
    # (it's the ACH account-holder name on the mandate). Omitting it returned
    # 400 "Missing required param: billing_details[name]" and the rider bounced
    # back to the vehicle sheet with a generic payment error.
    holder_name = " ".join(
        [(user.first_name or ""), (user.last_name or "")]
    ).strip()
    if not holder_name:
        # Last-resort fallbacks so the call never 400s on a nameless profile.
        holder_name = (user.email or "").split("@")[0].strip() or (
            user.phone or ""
        ).strip() or f"Cruise Rider {user.id}"

    billing_details = {"name": holder_name}
    if user.email:
        billing_details["email"] = user.email

    try:
        pm = _stripe_mod.PaymentMethod.create(
            type="us_bank_account",
            us_bank_account={
                "financial_connections_account": payload.account_id,
            },
            billing_details=billing_details,
        )
        _stripe_mod.PaymentMethod.attach(pm.id, customer=customer_id)
    except _stripe_mod.error.StripeError as e:
        logging.error("[Stripe] Attach bank account failed: %s", e)
        raise HTTPException(400, str(getattr(e, "user_message", None) or e))

    # ACH MANDATE. Attaching the PaymentMethod is not enough: Stripe refuses
    # any off_session debit against a us_bank_account without a mandate on
    # record. Confirming a SetupIntent with online customer_acceptance creates
    # it, and Stripe then links it automatically to every later
    # PaymentIntent(customer=..., payment_method=..., off_session=True).
    #
    # Financial Connections returns an already-verified account, so this
    # normally lands on 'succeeded' immediately. If it lands on
    # requires_action, Stripe wants microdeposit verification and the account
    # is NOT chargeable yet — we say so instead of letting the rider pick a
    # bank that will decline at request time.
    setup_status = None
    try:
        setup_intent = _stripe_mod.SetupIntent.create(
            customer=customer_id,
            payment_method=pm.id,
            payment_method_types=["us_bank_account"],
            confirm=True,
            usage="off_session",
            mandate_data={
                "customer_acceptance": {
                    "type": "online",
                    "online": {
                        "ip_address": (
                            request.client.host if request.client else "0.0.0.0"
                        ),
                        "user_agent": request.headers.get("user-agent", "CruiseApp"),
                    },
                }
            },
            metadata={"user_id": str(user.id)},
        )
        setup_status = getattr(setup_intent, "status", None)
        logging.info(
            "[Stripe] ACH mandate SetupIntent %s for user %s → %s",
            setup_intent.id, user.id, setup_status,
        )
    except _stripe_mod.error.StripeError as e:
        # Roll the PaymentMethod back off the customer so a bank we cannot
        # actually debit never shows up as a usable method in the picker.
        try:
            _stripe_mod.PaymentMethod.detach(pm.id)
        except Exception:
            pass
        logging.error("[Stripe] ACH mandate setup failed: %s", e)
        raise HTTPException(400, str(getattr(e, "user_message", None) or e))

    bank = getattr(pm, "us_bank_account", None)
    bank_name = getattr(bank, "bank_name", None) if bank else None
    last4 = getattr(bank, "last4", None) if bank else None
    display = f"{bank_name} •••• {last4}" if bank_name else f"Bank •••• {last4}"

    if setup_status != "succeeded":
        # Mandate not live (microdeposit verification pending). Detach and skip
        # the rider_payment_methods insert — otherwise GET /stripe/bank-accounts
        # would list it again on the next app resume and the client would cache
        # it as a usable method behind the picker's back.
        try:
            _stripe_mod.PaymentMethod.detach(pm.id)
        except Exception:
            pass
        logging.warning(
            "[Stripe] Bank for user %s not chargeable yet (setup_status=%s)",
            user.id, setup_status,
        )
        return {
            "stripe_pm_id": None,
            "bank_name": bank_name,
            "last4": last4,
            "display_name": display,
            "requires_verification": True,
            "setup_status": setup_status,
        }

    existing_r = await db.execute(
        select(RiderPaymentMethod).where(
            RiderPaymentMethod.user_id == user.id,
            RiderPaymentMethod.stripe_pm_id == pm.id,
        )
    )
    if existing_r.scalar_one_or_none() is None:
        db.add(
            RiderPaymentMethod(
                user_id=user.id,
                method_type="bank_account",
                display_name=display,
                stripe_pm_id=pm.id,
                is_default=False,
            )
        )
        await db.commit()

    return {
        "stripe_pm_id": pm.id,
        "bank_name": bank_name,
        "last4": last4,
        "display_name": display,
        # Mandate is live — the account can be debited off_session right away.
        "requires_verification": False,
        "setup_status": setup_status,
    }


@router.get("/stripe/bank-accounts", dependencies=[Depends(_verify_api_key)])
async def list_bank_accounts(
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """List the rider's linked US bank accounts (ACH) and upsert them into
    rider_payment_methods so they survive reinstall and appear in settings.

    Returns an empty list (never 503) when Stripe is not configured so the
    app doesn't break in dev environments."""
    if not _HAS_STRIPE:
        return {"accounts": []}

    customer_id = await _get_or_create_stripe_customer(user, db)
    if not customer_id:
        return {"accounts": []}

    try:
        pms = _stripe_mod.PaymentMethod.list(
            customer=customer_id, type="us_bank_account"
        )
        accounts = []
        for pm in pms.data:
            bank = getattr(pm, "us_bank_account", None)
            bank_name = getattr(bank, "bank_name", None) if bank else None
            last4 = getattr(bank, "last4", None) if bank else None
            display = (
                f"{bank_name} •••• {last4}" if bank_name else f"Bank •••• {last4}"
            )

            # Upsert into rider_payment_methods (same pattern as
            # sync_payment_method: skip if this stripe_pm_id already exists).
            existing_r = await db.execute(
                select(RiderPaymentMethod).where(
                    RiderPaymentMethod.user_id == user.id,
                    RiderPaymentMethod.stripe_pm_id == pm.id,
                )
            )
            if existing_r.scalar_one_or_none() is None:
                db.add(
                    RiderPaymentMethod(
                        user_id=user.id,
                        method_type="bank_account",
                        display_name=display,
                        stripe_pm_id=pm.id,
                        is_default=False,
                    )
                )
            accounts.append(
                {"stripe_pm_id": pm.id, "bank_name": bank_name, "last4": last4}
            )
        await db.commit()
        return {"accounts": accounts}
    except _stripe_mod.error.StripeError as e:
        logging.error("[Stripe] List bank accounts failed: %s", e)
        raise HTTPException(400, str(getattr(e, "user_message", None) or e))


@router.post("/stripe/link-session", dependencies=[Depends(_verify_api_key)])
async def create_link_session(
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Create a Stripe Billing Portal session for the rider to manage
    payment methods (including Link). Falls back to Financial Connections
    if the customer has no existing Link setup."""
    if not _HAS_STRIPE:
        raise HTTPException(503, "Stripe not configured on this server")

    customer_id = await _get_or_create_stripe_customer(user, db)
    if not customer_id:
        raise HTTPException(500, "Could not initialise payment customer")

    try:
        session = _stripe_mod.billing_portal.Session.create(
            customer=customer_id,
            return_url=f"{os.environ.get('PUBLIC_URL', 'https://cruiseinride.com')}/payment-success",
        )
        return {"url": session.url}
    except _stripe_mod.error.StripeError as e:
        logging.error("[Stripe] Billing portal session failed: %s", e)
        raise HTTPException(400, str(getattr(e, "user_message", None) or e))


# -- PayPal token exchange (proxied through backend -- never expose secret to client) --

PAYPAL_RAIL_ENABLED = False


@router.post("/payments/paypal/create-order", dependencies=[Depends(_verify_api_key)])
async def paypal_create_order(body: PayPalOrderIn, user: User = Depends(_get_current_user)):
    """Create a PayPal order � client secret stays on the server."""
    if not PAYPAL_RAIL_ENABLED:
        raise HTTPException(410, "PayPal is temporarily paused")
    if not PAYPAL_CLIENT_ID or not PAYPAL_SECRET:
        return {"order_id": f"mock_paypal_{int(time.time())}", "approval_url": "", "status": "mock"}

    import httpx
    base = "https://api-m.sandbox.paypal.com" if PAYPAL_SANDBOX else "https://api-m.paypal.com"
    async with httpx.AsyncClient() as client:
        # Get access token
        auth_resp = await client.post(
            f"{base}/v1/oauth2/token",
            data={"grant_type": "client_credentials"},
            auth=(PAYPAL_CLIENT_ID, PAYPAL_SECRET),
            headers={"Content-Type": "application/x-www-form-urlencoded"},
        )
        if auth_resp.status_code != 200:
            raise HTTPException(502, "PayPal auth failed")
        token = auth_resp.json()["access_token"]

        # Create order
        order_resp = await client.post(
            f"{base}/v2/checkout/orders",
            json={
                "intent": "CAPTURE",
                "purchase_units": [{
                    "amount": {"currency_code": body.currency, "value": body.amount},
                }],
            },
            headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
        )
        if order_resp.status_code not in (200, 201):
            raise HTTPException(502, "PayPal order creation failed")
        order = order_resp.json()
        approval_url = next((l["href"] for l in order.get("links", []) if l["rel"] == "approve"), "")
        return {"order_id": order["id"], "approval_url": approval_url, "status": order["status"]}


# -- PayPal capture (after user approves the order) --

@router.post("/payments/paypal/capture-order", dependencies=[Depends(_verify_api_key)])
async def paypal_capture_order(body: PayPalCaptureIn, user: User = Depends(_get_current_user)):
    """Capture a PayPal order after the user has approved payment."""
    if not PAYPAL_CLIENT_ID or not PAYPAL_SECRET:
        return {"order_id": body.order_id, "status": "COMPLETED", "mock": True}

    import httpx
    base = "https://api-m.sandbox.paypal.com" if PAYPAL_SANDBOX else "https://api-m.paypal.com"
    async with httpx.AsyncClient() as client:
        auth_resp = await client.post(
            f"{base}/v1/oauth2/token",
            data={"grant_type": "client_credentials"},
            auth=(PAYPAL_CLIENT_ID, PAYPAL_SECRET),
            headers={"Content-Type": "application/x-www-form-urlencoded"},
        )
        if auth_resp.status_code != 200:
            raise HTTPException(502, "PayPal auth failed")
        token = auth_resp.json()["access_token"]

        capture_resp = await client.post(
            f"{base}/v2/checkout/orders/{body.order_id}/capture",
            headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
        )
        if capture_resp.status_code not in (200, 201):
            raise HTTPException(502, "PayPal capture failed")
        data = capture_resp.json()
        return {"order_id": data["id"], "status": data["status"]}


# -------------------------------------------------------
#  WEB CHECKOUT — Stripe Checkout Session (for website)
# -------------------------------------------------------

WEB_CHECKOUT_KEY = os.getenv("WEB_CHECKOUT_KEY", "")
WEB_ALLOWED_ORIGINS = os.getenv("WEB_ALLOWED_ORIGINS", "https://cruiseinride.com,https://www.cruiseinride.com").split(",")

def _verify_web_origin(request: Request):
    """Block requests not from allowed origins."""
    origin = request.headers.get("origin", "")
    referer = request.headers.get("referer", "")
    if origin and not any(origin.startswith(o.strip()) for o in WEB_ALLOWED_ORIGINS):
        raise HTTPException(403, "Origin not allowed")
    if not origin and referer and not any(referer.startswith(o.strip()) for o in WEB_ALLOWED_ORIGINS):
        raise HTTPException(403, "Referer not allowed")


# ─────────────────────────────────────────────────────────────────
#  WEB QUOTES — the server prices the ride, the browser only shows it
#
#  book.html computes the fare in JavaScript, so the amount reaching
#  /payments/web/* was whatever the page chose to send: edit it and the ride
#  is authorized for less. /bookings/web/quote runs the same engine here,
#  over a route this server fetched, and hands back a short-lived signed
#  token. The payment endpoints accept the amount only with a token that
#  matches it.
# ─────────────────────────────────────────────────────────────────

MAPBOX_TOKEN = os.getenv(
    "MAPBOX_TOKEN",
    "pk.eyJ1Ijoiam9zbWFzaDMzIiwiYSI6ImNtcmt5YTZpazAxMjcyd3E1aDFoeTQ5dHgifQ.EsikYLhcdCRwxDNDwe9ALg",
)
QUOTE_TTL_SECONDS = 30 * 60
# Tip / rounding headroom: a rider may pay above the quote, never below.
QUOTE_MAX_OVER_PCT = 1.20
# Kill switch. "0" downgrades rejection to a logged warning — for use only if a
# pricing bug starts refusing legitimate rides in production.
WEB_PRICING_ENFORCE = os.getenv("WEB_PRICING_ENFORCE", "1").strip() not in ("0", "false", "no")


def _quote_sign(payload: dict) -> str:
    return jwt.encode({**payload, "typ": "web_quote"}, JWT_SECRET, algorithm=JWT_ALGORITHM)


def _quote_decode(token: str) -> Optional[dict]:
    """Return the quote claims, or None when the token is absent/invalid/expired."""
    if not token or not isinstance(token, str):
        return None
    try:
        claims = jwt.decode(token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
    except jwt.InvalidTokenError:
        return None
    if claims.get("typ") != "web_quote":
        return None
    return claims


def _enforce_quote(amount: int, quote_token: Optional[str], where: str) -> None:
    """Reject an amount the server did not quote.

    Under-paying is always refused. Paying over the quote is allowed up to
    QUOTE_MAX_OVER_PCT so a tip or a rounding difference never blocks a ride.
    A missing token is refused too — otherwise dropping the field would be the
    way around the check.
    """
    claims = _quote_decode(quote_token or "")
    if claims is None:
        msg = "no valid quote" if quote_token else "quote missing"
        if not WEB_PRICING_ENFORCE:
            logging.error("[WebPricing] %s: %s — ALLOWED (WEB_PRICING_ENFORCE=0), amount=%s", where, msg, amount)
            return
        logging.warning("[WebPricing] %s rejected: %s (amount=%s)", where, msg, amount)
        raise HTTPException(400, "Price could not be verified. Please refresh and try again.")
    quoted = int(claims.get("cents") or 0)
    if quoted <= 0 or amount < quoted or amount > int(quoted * QUOTE_MAX_OVER_PCT):
        if not WEB_PRICING_ENFORCE:
            logging.error("[WebPricing] %s: amount=%s vs quote=%s — ALLOWED (WEB_PRICING_ENFORCE=0)", where, amount, quoted)
            return
        logging.warning("[WebPricing] %s rejected: amount=%s does not match quote=%s", where, amount, quoted)
        raise HTTPException(400, "The price changed. Please refresh and try again.")


async def _mapbox_route(p_lat: float, p_lng: float, d_lat: float, d_lng: float):
    """Driving distance (m) and duration (s) between two points, or None."""
    import httpx
    url = (
        f"https://api.mapbox.com/directions/v5/mapbox/driving/"
        f"{p_lng},{p_lat};{d_lng},{d_lat}"
        f"?overview=false&access_token={MAPBOX_TOKEN}"
    )
    try:
        async with httpx.AsyncClient(timeout=10.0) as client:
            r = await client.get(url)
        if r.status_code != 200:
            logging.warning("[WebQuote] Mapbox HTTP %s", r.status_code)
            return None
        routes = (r.json() or {}).get("routes") or []
        if not routes:
            return None
        return float(routes[0].get("distance") or 0), float(routes[0].get("duration") or 0)
    except Exception as e:
        logging.warning("[WebQuote] Mapbox call failed: %s", e)
        return None


@router.post("/bookings/web/quote")
async def web_quote(request: Request, db: AsyncSession = Depends(get_db)):
    """Price a website ride and return a signed quote.

    Body: {pickup:{lat,lng}, dropoff:{lat,lng}, vehicle_type, mode:'ride'|'hourly',
           hours, is_airport, airport_code, user_token?}
    Returns every tier's price (the page shows four cards) plus a token per
    tier; the page sends back the token for whichever the rider picks. With a
    valid rider JWT in user_token the response also carries a persistent
    RideQuote (`quote_id`) and the promotion result per tier (a new rider's
    $10 off the first ride; older riders' free rides); guests get the exact
    same shape as before.
    """
    _verify_web_origin(request)
    client_ip = request.client.host if request.client else "unknown"
    if _check_web_rate_limit(client_ip):
        raise HTTPException(429, "Too many requests — try again in a minute")
    _web_key_check(request)

    try:
        body = await request.json()
    except Exception:
        raise HTTPException(400, "Invalid JSON body")
    if not isinstance(body, dict):
        raise HTTPException(400, "Body must be an object")

    mode = (body.get("mode") or "ride").lower()
    airport_code = body.get("airport_code")
    is_airport = bool(body.get("is_airport"))
    now = int(time.time())
    tiers = list(web_pricing.TIERS.keys())
    out = {"mode": mode, "expires_in": QUOTE_TTL_SECONDS, "tiers": {}}

    if mode == "hourly":
        hours = body.get("hours") or 0
        for tier in tiers:
            cents = web_pricing.total_cents(
                tier, hours=hours, mode="hourly",
                airport_code=airport_code, is_airport=is_airport,
            )
            if cents <= 0:
                continue
            out["tiers"][tier] = {
                "cents": cents,
                "quote_token": _quote_sign({
                    "cents": cents, "tier": tier, "mode": "hourly",
                    "iat": now, "exp": now + QUOTE_TTL_SECONDS,
                }),
            }
        if not out["tiers"]:
            raise HTTPException(400, "Invalid hours for an hourly booking")
        return out

    pickup = body.get("pickup") or {}
    dropoff = body.get("dropoff") or {}
    try:
        p_lat, p_lng = float(pickup.get("lat")), float(pickup.get("lng"))
        d_lat, d_lng = float(dropoff.get("lat")), float(dropoff.get("lng"))
    except (TypeError, ValueError):
        raise HTTPException(400, "pickup and dropoff coordinates are required")

    route = await _mapbox_route(p_lat, p_lng, d_lat, d_lng)
    if not route:
        raise HTTPException(503, "Could not calculate the route. Please try again.")
    meters, seconds = route

    quote_record = None
    promo_by_tier = {}
    user_token = body.get("user_token") or ""
    if user_token:
        uid = _decode_user_from_token(user_token)
        if uid:
            r = await db.execute(select(User).where(User.id == uid, User.role == "rider"))
            rider = r.scalar_one_or_none()
            if rider is not None and rider.status not in ("deleted", "pending_deletion"):
                from services.web_signup_promotion import create_web_ride_quote
                quote_record, promo_by_tier = await create_web_ride_quote(
                    db, rider,
                    p_lat=p_lat, p_lng=p_lng, d_lat=d_lat, d_lng=d_lng,
                    meters=meters, seconds=seconds,
                    airport_code=airport_code, is_airport=is_airport,
                )
                await db.commit()

    # A persistent RideQuote outlives nothing: the signed per-tier token must
    # expire with it, or the page could create a Stripe hold against a quote
    # the booking endpoint already considers gone.
    token_exp = now + QUOTE_TTL_SECONDS
    token_iat = now
    if quote_record is not None:
        expires_at = quote_record.expires_at
        if expires_at.tzinfo is None:
            expires_at = expires_at.replace(tzinfo=timezone.utc)
        token_exp = int(expires_at.timestamp())
        # iat must be the quote's own creation time, not the request's start:
        # the route fetch and rider lookup sit between `now` and
        # create_web_ride_quote, so using `now` let exp-iat drift past the TTL
        # by the request latency (601s > 600 on slow runs).
        created_at = quote_record.created_at
        if created_at is not None:
            if created_at.tzinfo is None:
                created_at = created_at.replace(tzinfo=timezone.utc)
            token_iat = int(created_at.timestamp())
        out["expires_in"] = max(0, token_exp - now)

    for tier in tiers:
        cents = web_pricing.total_cents(
            tier, seconds=seconds, meters=meters, mode="ride",
            airport_code=airport_code, is_airport=is_airport,
        )
        if cents <= 0:
            continue
        final_cents = cents
        promo_fields = {}
        if tier in promo_by_tier:
            original_cents, selection = promo_by_tier[tier]
            final_cents = int(selection["promo_total_cents"])
            promo_fields = {
                "original_cents": original_cents,
                "is_free": bool(selection["is_free"]),
                "discount_percent": selection["discount_percent"],
                # "$10 OFF" on the web (2026-11-07): what kind and how much.
                "discount_kind": selection.get("discount_kind"),
                "discount_cents": int(original_cents) - final_cents,
                "free_max_miles": selection["free_max_miles"],
                "free_ineligible_reason": selection["free_ineligible_reason"],
                "pricing_quote_id": quote_record.id,
            }
        out["tiers"][tier] = {
            "cents": final_cents,
            "quote_token": _quote_sign({
                "cents": final_cents, "tier": tier, "mode": "ride",
                "mi": round(meters / web_pricing.METERS_PER_MILE, 2),
                "min": round(seconds / 60.0),
                "iat": token_iat, "exp": token_exp,
            }),
            **promo_fields,
        }
    if not out["tiers"]:
        raise HTTPException(400, "Could not price this route")
    if quote_record is not None:
        out["quote_id"] = quote_record.id
        out["quote_expires_at"] = quote_record.expires_at.isoformat()
    out["distance_meters"] = round(meters)
    out["duration_seconds"] = round(seconds)
    return out


@router.post("/payments/web/checkout")
async def create_web_checkout(request: Request):
    """Create a Stripe Checkout Session for website payments."""
    _verify_web_origin(request)
    client_ip = request.client.host if request.client else "unknown"
    if _check_web_rate_limit(client_ip):
        raise HTTPException(429, "Too many requests — try again in a minute")
    _web_key_check(request)

    if not _HAS_STRIPE or not STRIPE_SECRET:
        raise HTTPException(503, "Stripe not configured")

    body = await request.json()
    amount = body.get("amount", 0)
    currency = body.get("currency", "usd")
    description = body.get("description", "Cruise Ride")
    success_url = body.get("success_url", "https://ridecruise.app/success")
    cancel_url = body.get("cancel_url", "https://ridecruise.app/cancel")
    customer_email = body.get("customer_email")
    metadata = body.get("metadata", {})

    if amount <= 0 or amount > 100000:
        raise HTTPException(400, "Invalid amount")
    _enforce_quote(amount, body.get("quote_token"), "checkout")

    # Determine payment methods based on what the client selected
    pm_types = ["card"]

    try:
        session_params = {
            "payment_method_types": pm_types,
            "line_items": [{
                "price_data": {
                    "currency": currency,
                    "unit_amount": amount,
                    "product_data": {"name": description},
                },
                "quantity": 1,
            }],
            "mode": "payment",
            "payment_intent_data": {
                "capture_method": "manual",  # HOLD — authorize only, capture on trip completion
                "metadata": metadata,
            },
            "success_url": success_url + "?session_id={CHECKOUT_SESSION_ID}",
            "cancel_url": cancel_url,
            "metadata": metadata,
        }
        if customer_email:
            session_params["customer_email"] = customer_email

        session = _stripe_mod.checkout.Session.create(**session_params)
        logging.info("[WebCheckout] Session created: %s (amount=%d %s)", session.id, amount, currency)
        return {"session_id": session.id, "url": session.url}
    except _stripe_mod.error.StripeError as e:
        logging.error("[WebCheckout] Stripe error: %s", e)
        raise HTTPException(400, str(getattr(e, "user_message", None) or e))


# -------------------------------------------------------
async def _reject_driver_web_token(user_token: str, db: AsyncSession):
    if not user_token:
        return
    try:
        payload = jwt.decode(user_token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
        uid = int(payload.get("sub") or 0)
    except Exception:
        return
    if not uid:
        return
    result = await db.execute(select(User).where(User.id == uid))
    user = result.scalar_one_or_none()
    if user is not None and user.role == "driver":
        raise HTTPException(403, "rider_required")


#  WEB PAYMENT INTENT — for Apple Pay / Google Pay native sheets
# -------------------------------------------------------

@router.post("/payments/web/create-intent")
async def create_web_payment_intent(request: Request, db: AsyncSession = Depends(get_db)):
    """Create a Stripe PaymentIntent for native Apple Pay / Google Pay."""
    _verify_web_origin(request)
    client_ip = request.client.host if request.client else "unknown"
    if _check_web_rate_limit(client_ip):
        raise HTTPException(429, "Too many requests — try again in a minute")
    _web_key_check(request)

    if not _HAS_STRIPE or not STRIPE_SECRET:
        raise HTTPException(503, "Stripe not configured")

    body = await request.json()
    await _reject_driver_web_token(body.get("user_token") or "", db)
    amount = body.get("amount", 0)
    currency = body.get("currency", "usd")
    description = body.get("description", "Cruise Ride")
    metadata = body.get("metadata", {})
    if not isinstance(metadata, dict):
        metadata = {}

    if amount <= 0 or amount > 100000:
        raise HTTPException(400, "Invalid amount")
    _enforce_quote(amount, body.get("quote_token"), "create-intent")

    # If the web flow forwards a rider JWT in `user_token`, resolve the rider
    # and attach their Stripe customer so the saved PaymentMethod stays usable
    # for off-session charges (shortfall on completion, hold re-auth) — same
    # as the app's /payments/create-intent.
    customer_id = None
    user_token = body.get("user_token") or ""
    if user_token:
        try:
            payload = jwt.decode(user_token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
            uid = int(payload.get("sub") or 0)
            if uid:
                r = await db.execute(select(User).where(User.id == uid, User.role == "rider"))
                u = r.scalar_one_or_none()
                if u and u.status not in ("deleted", "pending_deletion"):
                    customer_id = await _get_or_create_stripe_customer(u, db)
                    # Ownership is stamped server-side — client metadata is
                    # never trusted for the rider binding validate_trip_hold
                    # enforces when the booking is created.
                    metadata = {
                        **metadata,
                        "kind": "fare",
                        "rider_id": str(u.id),
                        "user_id": str(u.id),
                    }
        except Exception as _e:
            logging.warning("[WebPayIntent] user_token decode failed: %s", _e)

    try:
        intent_params = {
            "amount": amount,
            "currency": currency,
            "automatic_payment_methods": {"enabled": True},
            "capture_method": "manual",  # HOLD — authorize only, capture later
            "description": description,
            "metadata": metadata,
        }
        if customer_id:
            intent_params["customer"] = customer_id
            # setup_future_usage is only valid when a customer is attached.
            intent_params["setup_future_usage"] = "off_session"
        intent = _stripe_mod.PaymentIntent.create(**intent_params)
        logging.info("[WebPayIntent] HOLD created: %s (amount=%d %s)", intent.id, amount, currency)
        return {
            "client_secret": intent.client_secret,
            "payment_intent_id": intent.id,
        }
    except _stripe_mod.error.StripeError as e:
        logging.error("[WebPayIntent] Stripe error: %s", e)
        raise HTTPException(400, str(getattr(e, "user_message", None) or e))


# -------------------------------------------------------
#  WEB CAPTURE / CANCEL HOLD — called when trip completes or cancels
# -------------------------------------------------------

@router.post("/payments/web/capture/{intent_id}")
async def capture_web_hold(intent_id: str, request: Request):
    """Capture a held PaymentIntent — charge the customer after trip completion."""
    _verify_web_origin(request)
    _web_key_check(request)
    if not _HAS_STRIPE:
        raise HTTPException(503, "Stripe not configured")
    try:
        intent = _stripe_mod.PaymentIntent.capture(intent_id)
        logging.info("[WebCapture] Captured: %s (amount=%d)", intent.id, intent.amount_received)
        return {"status": intent.status, "amount_captured": intent.amount_received}
    except _stripe_mod.error.StripeError as e:
        # Forward structured error data so the Flutter client can map decline codes
        # to localized user-friendly messages.
        detail = {
            "message": str(getattr(e, "user_message", None) or e),
            "code": getattr(e, "code", None),
            "decline_code": getattr(e, "decline_code", None),
            "type": getattr(e, "type", None),
        }
        raise HTTPException(400, detail=detail)


@router.post("/payments/web/cancel/{intent_id}")
async def cancel_web_hold(intent_id: str, request: Request):
    """Cancel a held PaymentIntent — release the hold if trip is cancelled."""
    _verify_web_origin(request)
    _web_key_check(request)
    if not _HAS_STRIPE:
        raise HTTPException(503, "Stripe not configured")
    try:
        intent = _stripe_mod.PaymentIntent.cancel(intent_id)
        logging.info("[WebCancel] Cancelled hold: %s", intent.id)
        return {"status": intent.status}
    except _stripe_mod.error.StripeError as e:
        # Forward structured error data so the Flutter client can map decline codes
        # to localized user-friendly messages.
        detail = {
            "message": str(getattr(e, "user_message", None) or e),
            "code": getattr(e, "code", None),
            "decline_code": getattr(e, "decline_code", None),
            "type": getattr(e, "type", None),
        }
        raise HTTPException(400, detail=detail)


# -------------------------------------------------------
#  WEB PAYPAL v2 — create + capture orders for Shopify checkout
# -------------------------------------------------------

def _verify_web_key(request: Request):
    """Shared auth helper for /payments/web/paypal/* endpoints."""
    _verify_web_origin(request)
    if _verify_web_hmac(request):
        return
    auth = request.headers.get("authorization", "")
    if not WEB_CHECKOUT_KEY or not auth.startswith("Bearer "):
        raise HTTPException(401, "Unauthorized")
    if auth.split(" ", 1)[1] != WEB_CHECKOUT_KEY:
        raise HTTPException(401, "Invalid web checkout key")


async def _paypal_token() -> str:
    """Get a PayPal OAuth access token for REST API calls."""
    import httpx
    base = "https://api-m.sandbox.paypal.com" if PAYPAL_SANDBOX else "https://api-m.paypal.com"
    async with httpx.AsyncClient(timeout=15) as client:
        r = await client.post(
            f"{base}/v1/oauth2/token",
            data={"grant_type": "client_credentials"},
            auth=(PAYPAL_CLIENT_ID, PAYPAL_SECRET),
            headers={"Content-Type": "application/x-www-form-urlencoded"},
        )
        if r.status_code != 200:
            logging.error("[WebPayPal] auth failed: %s", r.text)
            raise HTTPException(502, "PayPal auth failed")
        return r.json()["access_token"]


@router.post("/payments/web/paypal/create-order")
async def create_web_paypal_order(request: Request):
    """Create a PayPal order for a Shopify checkout (Authorize, capture later)."""
    if not PAYPAL_RAIL_ENABLED:
        raise HTTPException(410, "PayPal is temporarily paused")
    _verify_web_key(request)
    client_ip = request.client.host if request.client else "unknown"
    if _check_web_rate_limit(client_ip):
        raise HTTPException(429, "Too many requests — try again in a minute")

    if not PAYPAL_CLIENT_ID or not PAYPAL_SECRET:
        raise HTTPException(503, "PayPal not configured")

    body = await request.json()
    amount_cents = int(body.get("amount", 0))
    currency = str(body.get("currency", "USD")).upper()
    description = body.get("description", "Cruise Ride")

    if amount_cents <= 0 or amount_cents > 10_000_00:
        raise HTTPException(400, "Invalid amount")

    amount_str = f"{amount_cents / 100:.2f}"

    import httpx
    base = "https://api-m.sandbox.paypal.com" if PAYPAL_SANDBOX else "https://api-m.paypal.com"
    token = await _paypal_token()

    async with httpx.AsyncClient(timeout=15) as client:
        # Use AUTHORIZE so we hold funds and capture only when trip completes
        r = await client.post(
            f"{base}/v2/checkout/orders",
            json={
                "intent": "AUTHORIZE",
                "purchase_units": [{
                    "amount": {"currency_code": currency, "value": amount_str},
                    "description": description[:127],
                }],
                "application_context": {
                    "shipping_preference": "NO_SHIPPING",
                    "user_action": "PAY_NOW",
                    "brand_name": "Cruise",
                    "locale": "en-US",
                    "return_url": "https://cruiseinride.com/products/vip-service?paypal_return=1",
                    "cancel_url": "https://cruiseinride.com/products/vip-service?paypal_cancel=1",
                },
            },
            headers={
                "Authorization": f"Bearer {token}",
                "Content-Type": "application/json",
                "Prefer": "return=representation",
            },
        )
        if r.status_code not in (200, 201):
            logging.error("[WebPayPal] create failed: %s %s", r.status_code, r.text)
            raise HTTPException(502, "PayPal order creation failed")
        data = r.json()
        # Extract approve link, fallback to constructing it from order_id
        approve_url = next((l["href"] for l in data.get("links", []) if l.get("rel") in ("approve", "payer-action")), "")
        if not approve_url and data.get("id"):
            checkout_base = "https://www.sandbox.paypal.com" if PAYPAL_SANDBOX else "https://www.paypal.com"
            approve_url = f"{checkout_base}/checkoutnow?token={data['id']}"
        logging.info("[WebPayPal] order created: %s amount=$%s approve=%s", data.get("id"), amount_str, approve_url[:80])
        return {
            "order_id": data["id"],
            "status": data.get("status", ""),
            "approve_url": approve_url,
        }


@router.post("/payments/web/paypal/capture-order")
async def capture_web_paypal_order(request: Request):
    """Authorize (hold) the approved PayPal order — final capture happens when trip completes."""
    _verify_web_key(request)

    if not PAYPAL_CLIENT_ID or not PAYPAL_SECRET:
        raise HTTPException(503, "PayPal not configured")

    body = await request.json()
    order_id = body.get("order_id", "")
    if not order_id:
        raise HTTPException(400, "Missing order_id")

    import httpx
    base = "https://api-m.sandbox.paypal.com" if PAYPAL_SANDBOX else "https://api-m.paypal.com"
    token = await _paypal_token()

    async with httpx.AsyncClient(timeout=15) as client:
        # Authorize (hold). We'll capture server-side when trip completes.
        r = await client.post(
            f"{base}/v2/checkout/orders/{order_id}/authorize",
            headers={
                "Authorization": f"Bearer {token}",
                "Content-Type": "application/json",
                "Prefer": "return=representation",
            },
        )
        if r.status_code not in (200, 201):
            logging.error("[WebPayPal] authorize failed: %s %s", r.status_code, r.text)
            raise HTTPException(502, "PayPal authorize failed")
        data = r.json()
        # Extract the authorization_id (used later to capture or void)
        auth_id = ""
        try:
            auth_id = data["purchase_units"][0]["payments"]["authorizations"][0]["id"]
        except (KeyError, IndexError):
            pass
        logging.info("[WebPayPal] authorized: order=%s auth_id=%s", order_id, auth_id)
        return {
            "order_id": order_id,
            "status": data.get("status", ""),
            "authorization_id": auth_id,
        }


@router.post("/payments/web/paypal/capture-auth/{authorization_id}")
async def capture_web_paypal_auth(authorization_id: str, request: Request):
    """Capture a held PayPal authorization — called when trip completes."""
    _verify_web_key(request)

    if not PAYPAL_CLIENT_ID or not PAYPAL_SECRET:
        raise HTTPException(503, "PayPal not configured")

    import httpx
    base = "https://api-m.sandbox.paypal.com" if PAYPAL_SANDBOX else "https://api-m.paypal.com"
    token = await _paypal_token()

    async with httpx.AsyncClient(timeout=15) as client:
        r = await client.post(
            f"{base}/v2/payments/authorizations/{authorization_id}/capture",
            headers={
                "Authorization": f"Bearer {token}",
                "Content-Type": "application/json",
                "Prefer": "return=representation",
            },
        )
        if r.status_code not in (200, 201):
            logging.error("[WebPayPal] capture failed: %s %s", r.status_code, r.text)
            raise HTTPException(502, "PayPal capture failed")
        data = r.json()
        logging.info("[WebPayPal] captured: auth=%s capture_id=%s", authorization_id, data.get("id"))
        return {"capture_id": data.get("id"), "status": data.get("status", "")}


@router.post("/payments/web/paypal/void-auth/{authorization_id}")
async def void_web_paypal_auth(authorization_id: str, request: Request):
    """Void (release) a held PayPal authorization — called on trip cancel."""
    _verify_web_key(request)

    if not PAYPAL_CLIENT_ID or not PAYPAL_SECRET:
        raise HTTPException(503, "PayPal not configured")

    import httpx
    base = "https://api-m.sandbox.paypal.com" if PAYPAL_SANDBOX else "https://api-m.paypal.com"
    token = await _paypal_token()

    async with httpx.AsyncClient(timeout=15) as client:
        r = await client.post(
            f"{base}/v2/payments/authorizations/{authorization_id}/void",
            headers={"Authorization": f"Bearer {token}"},
        )
        if r.status_code not in (200, 204):
            logging.error("[WebPayPal] void failed: %s %s", r.status_code, r.text)
            raise HTTPException(502, "PayPal void failed")
        logging.info("[WebPayPal] voided: auth=%s", authorization_id)
        return {"status": "voided"}


from fastapi.responses import RedirectResponse

from utils.bounded_cache import TTLCache

# Rate limiting for web checkout — max 10 requests per IP per minute
# Bounded: max 5,000 IPs, entries expire after 1 minute
_web_checkout_hits = TTLCache[str, list](ttl_seconds=60, max_size=5000, name="web_checkout_hits")
_WEB_CHECKOUT_MAX = 10
_WEB_CHECKOUT_WINDOW = 60  # seconds

def _check_web_rate_limit(ip: str) -> bool:
    now = time.monotonic()
    hits = _web_checkout_hits.get(ip, [])
    hits = [t for t in hits if now - t < _WEB_CHECKOUT_WINDOW]
    _web_checkout_hits[ip] = hits
    if len(hits) >= _WEB_CHECKOUT_MAX:
        return True  # blocked
    hits.append(now)
    return False

@router.get("/payments/web/book")
async def web_book_redirect(
    request: Request,
    amount: int = Query(..., description="Amount in cents"),
    key: str = Query(..., description="WEB_CHECKOUT_KEY"),
    description: str = Query("Cruise Ride"),
    currency: str = Query("usd"),
    success_url: str = Query("https://ridecruise.app/success"),
    cancel_url: str = Query("https://ridecruise.app/cancel"),
    email: str = Query(None),
):
    """GET endpoint that creates a Stripe Checkout Session and redirects
    the user directly to Stripe's payment page. Designed for Shopify —
    just link to this URL, no JavaScript needed."""
    client_ip = request.client.host if request.client else "unknown"
    if _check_web_rate_limit(client_ip):
        raise HTTPException(429, "Too many requests — try again in a minute")
    if not WEB_CHECKOUT_KEY or key != WEB_CHECKOUT_KEY:
        raise HTTPException(401, "Invalid key")
    if not _HAS_STRIPE or not STRIPE_SECRET:
        raise HTTPException(503, "Stripe not configured")
    if amount <= 0 or amount > 100000:
        raise HTTPException(400, "Invalid amount")

    try:
        session_params = {
            "payment_method_types": ["card"],
            "line_items": [{
                "price_data": {
                    "currency": currency,
                    "unit_amount": amount,
                    "product_data": {"name": description},
                },
                "quantity": 1,
            }],
            "mode": "payment",
            "success_url": success_url + "?session_id={CHECKOUT_SESSION_ID}",
            "cancel_url": cancel_url,
        }
        if email:
            session_params["customer_email"] = email

        session = _stripe_mod.checkout.Session.create(**session_params)
        logging.info("[WebBook] Redirect to Stripe: %s (amount=%d)", session.id, amount)
        return RedirectResponse(url=session.url, status_code=303)
    except _stripe_mod.error.StripeError as e:
        logging.error("[WebBook] Stripe error: %s", e)
        raise HTTPException(400, str(getattr(e, "user_message", None) or e))


# -------------------------------------------------------
#  STRIPE WEBHOOK
# -------------------------------------------------------

@router.post("/payments/stripe/webhook")
@router.post("/payments/webhook")
async def stripe_webhook(request: Request, db: AsyncSession = Depends(get_db)):
    payload = await request.body()
    sig_header = request.headers.get("stripe-signature", "")
    if not sig_header:
        raise HTTPException(400, "Missing stripe-signature")
    if not STRIPE_WEBHOOK_SECRET:
        raise HTTPException(500, "Webhook secret not configured")
    if not _HAS_STRIPE or _stripe_mod is None:
        raise HTTPException(500, "Stripe not available")
    try:
        event = _stripe_mod.Webhook.construct_event(payload, sig_header, STRIPE_WEBHOOK_SECRET)
    except ValueError:
        raise HTTPException(400, "Invalid payload")
    except _stripe_mod.error.SignatureVerificationError:
        raise HTTPException(400, "Invalid signature")

    event_type = event.get("type", "")
    event_id = event.get("id", "")
    if not event_id:
        raise HTTPException(400, "Stripe event id is required")
    if not await claim_stripe_event(db, event_id):
        return {"status": "duplicate_skipped"}
    try:
        from routers.webhooks import process_stripe_event
        client_ip = request.client.host if request.client else "unknown"
        await process_stripe_event(event_type, event.get("data", {}).get("object", {}), client_ip)
        await mark_stripe_event_processed(db, event_id)
    except Exception as exc:
        await release_stripe_event(db, event_id)
        logging.error("[Stripe Webhook] Event %s failed and was released for retry: %s", event_id, exc)
        raise HTTPException(500, "Stripe event processing failed") from None
    return {"status": "ok"}


# ═══════════════════════════════════════════════════════
#  DISPATCH ADMIN — REFUND & TRIP PAYMENT DETAIL
# ═══════════════════════════════════════════════════════

@router.post("/payments/refund", dependencies=[Depends(_require_dispatch_auth)])
async def admin_refund_trip(request: Request, db: AsyncSession = Depends(get_db)):
    body = await request.json()
    trip_id = body.get("trip_id")
    reason = str(body.get("reason") or "requested_by_customer")[:255]
    if not trip_id:
        raise HTTPException(400, "trip_id is required")
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    raw_amount = body.get("amount")
    amount_cents = None
    if raw_amount is not None:
        try:
            amount = float(raw_amount)
        except (TypeError, ValueError):
            raise HTTPException(400, "Invalid refund amount") from None
        if not math.isfinite(amount) or amount <= 0:
            raise HTTPException(400, "Refund amount must be positive and finite")
        amount_cents = int(round(amount * 100))
    if not _HAS_STRIPE or not STRIPE_SECRET:
        raise HTTPException(503, "Stripe not configured")
    refund = await execute_trip_refund(
        db,
        trip,
        amount_cents=amount_cents,
        reason=reason,
        stripe_module=_stripe_mod,
    )
    refund["ok"] = True
    return refund


@router.get("/payments/trip/{trip_id}", dependencies=[Depends(_require_dispatch_auth)])
async def get_trip_payment_details(trip_id: int, db: AsyncSession = Depends(get_db)):
    """Get payment details for a specific trip. For dispatch admin app."""
    result = await db.execute(select(Trip).where(Trip.id == trip_id))
    trip = result.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    return {
        "trip_id": trip.id,
        "fare": trip.fare,
        "payment_status": trip.payment_status or "unpaid",
        "stripe_payment_intent_id": trip.stripe_payment_intent_id,
        "refund_status": trip.refund_status,
        "refund_amount": float(trip.refund_amount or 0.0),
        "driver_earnings": float(trip.driver_earnings or 0.0),
        "platform_fee": float(trip.platform_fee or 0.0),
        "original_fare_cents": trip.original_fare_cents,
        "rider_promo_total_cents": trip.rider_promo_total_cents,
        "driver_fare_cents": trip.driver_fare_cents,
        "platform_credit_cents": trip.platform_credit_cents,
        "platform_credit_applied_cents": trip.platform_credit_applied_cents,
        "cruise_cash_cents": trip.cruise_cash_cents,
        "funding_source": trip.funding_source,
        "pricing_version": trip.pricing_version,
        "quoted_distance_miles": trip.quoted_distance_miles,
        "tip_amount": float(trip.tip_amount or 0.0),
    }


# -------------------------------------------------------
#  PAYPAL PAYMENTS
# -------------------------------------------------------

def _paypal_base_url() -> str:
    return (
        "https://api-m.paypal.com"
        if PAYPAL_MODE == "live"
        else "https://api-m.sandbox.paypal.com"
    )

async def _get_paypal_access_token() -> str:
    """Obtain a PayPal OAuth2 access token using client_credentials grant."""
    import base64, urllib.request, urllib.parse
    url   = f"{_paypal_base_url()}/v1/oauth2/token"
    creds = base64.b64encode(f"{PAYPAL_CLIENT_ID}:{PAYPAL_CLIENT_SECRET}".encode()).decode()
    data  = urllib.parse.urlencode({"grant_type": "client_credentials"}).encode()
    req   = urllib.request.Request(url, data=data, method="POST")
    req.add_header("Authorization", f"Basic {creds}")
    req.add_header("Content-Type",  "application/x-www-form-urlencoded")
    loop  = asyncio.get_event_loop()
    def _fetch():
        with urllib.request.urlopen(req, timeout=15) as r:
            return json.loads(r.read().decode())
    result = await loop.run_in_executor(None, _fetch)
    return result["access_token"]

@router.post("/paypal/create-order", dependencies=[Depends(_verify_api_key)])
async def create_paypal_order(body: PayPalOrderIn):
    """Create a PayPal order and return the approval URL for the WebView."""
    if not PAYPAL_RAIL_ENABLED:
        raise HTTPException(410, "PayPal is temporarily paused")
    if not PAYPAL_CLIENT_ID or not PAYPAL_CLIENT_SECRET:
        raise HTTPException(503, "PayPal is not configured on this server")
    try:
        access_token = await _get_paypal_access_token()
        return_url   = "https://cruise-app.com/paypal/success"
        cancel_url   = "https://cruise-app.com/paypal/cancel"
        order_payload = {
            "intent": "CAPTURE",
            "purchase_units": [{
                "amount":      {"currency_code": body.currency, "value": body.amount},
                "description": body.description,
            }],
            "application_context": {
                "return_url": return_url,
                "cancel_url": cancel_url,
                "user_action": "PAY_NOW",
                "brand_name":  "Cruise",
            },
        }
        import urllib.request
        url  = f"{_paypal_base_url()}/v2/checkout/orders"
        data = json.dumps(order_payload).encode()
        req  = urllib.request.Request(url, data=data, method="POST")
        req.add_header("Authorization", f"Bearer {access_token}")
        req.add_header("Content-Type",  "application/json")
        loop = asyncio.get_event_loop()
        def _create():
            with urllib.request.urlopen(req, timeout=15) as r:
                return json.loads(r.read().decode())
        result = await loop.run_in_executor(None, _create)
        approval_url = next(
            (lnk["href"] for lnk in result.get("links", []) if lnk["rel"] == "approve"),
            None,
        )
        if not approval_url:
            raise HTTPException(500, "PayPal did not return an approval URL")
        logging.info("[PayPal] Order created: %s", result.get("id"))
        return {"order_id": result["id"], "approval_url": approval_url}
    except HTTPException:
        raise
    except Exception as e:
        logging.error("[PayPal] create_paypal_order failed: %s", e)
        raise HTTPException(502, f"PayPal error: {str(e)}")


# -------------------------------------------------------
#  WEB BOOKING — Create trip from Shopify & dispatch to drivers
# -------------------------------------------------------

WEB_SYSTEM_USER_ID = int(os.getenv("WEB_SYSTEM_USER_ID", "0"))


def _verify_web_hmac(request: Request) -> bool:
    """Validate HMAC-SHA256 signed request for web checkout.
    Expected headers: x-api-key, x-timestamp, x-signature
    """
    x_api_key = request.headers.get("x-api-key", "")
    x_timestamp = request.headers.get("x-timestamp", "")
    x_signature = request.headers.get("x-signature", "")
    if not x_api_key or not x_timestamp or not x_signature:
        return False
    if x_api_key != WEB_CHECKOUT_KEY:
        return False
    try:
        ts = int(x_timestamp)
        if abs(int(time.time()) - ts) > 300:
            return False
    except ValueError:
        return False
    msg = f"{x_api_key}:{x_timestamp}"
    expected = hmac.new(HMAC_SECRET.encode(), msg.encode(), hashlib.sha256).hexdigest()
    return hmac.compare_digest(expected, x_signature)


def _web_key_check(request: Request):
    if _verify_web_hmac(request):
        return
    auth = request.headers.get("authorization", "")
    logging.debug("[WebKeyCheck] auth_header=%r key_set=%s", auth[:40] if auth else "", bool(WEB_CHECKOUT_KEY))
    if not WEB_CHECKOUT_KEY or not auth.startswith("Bearer "):
        raise HTTPException(401, "Unauthorized")
    received = auth.split(" ", 1)[1]
    if received != WEB_CHECKOUT_KEY:
        logging.warning("[WebKeyCheck] MISMATCH received=%r expected_len=%d", received[:10], len(WEB_CHECKOUT_KEY))
        raise HTTPException(401, "Invalid web checkout key")


async def _release_web_hold_safely(db, payment_intent_id, amount_cents) -> None:
    """A booking that failed after the page placed its hold gives the money
    back (2026-12-05, Evelin). The id comes from the request, so it is only
    released when it is still a hold, recent, the exact amount the page sent,
    and no trip points at it — a code read off someone's screen cannot
    release another rider's hold."""
    if not payment_intent_id or not _HAS_STRIPE or not str(payment_intent_id).startswith("pi_"):
        return
    try:
        used = (await db.execute(
            select(Trip.id).where(Trip.stripe_payment_intent_id == payment_intent_id).limit(1)
        )).scalar_one_or_none()
        if used is not None:
            return
        from services.payment_security import stripe_call
        intent = await stripe_call(_stripe_mod.PaymentIntent.retrieve, payment_intent_id)
        status = getattr(intent, "status", "")
        created = int(getattr(intent, "created", 0) or 0)
        amount = int(getattr(intent, "amount", 0) or 0)
        if status != "requires_capture" or time.time() - created > 2 * 3600:
            return
        if not amount_cents or amount != int(amount_cents):
            logging.warning("[WebBooking] hold %s not released: amount %s != page %s",
                            payment_intent_id, amount, amount_cents)
            return
        await stripe_call(_stripe_mod.PaymentIntent.cancel, payment_intent_id)
        logging.warning("[WebBooking] booking failed — hold %s released ($%.2f)",
                        payment_intent_id, amount / 100)
    except Exception as e:
        logging.error("[WebBooking] hold %s NOT released: %s", payment_intent_id, type(e).__name__)


@router.post("/bookings/web/create")
async def web_create_booking(request: Request, db: AsyncSession = Depends(get_db)):
    """Create a trip from the Shopify booking widget and dispatch to nearby drivers.

    The page places its hold BEFORE this call: any refusal or error gives
    that hold back (_release_web_hold_safely)."""
    try:
        return await _web_create_booking_impl(request, db)
    except Exception:
        try:
            body = await request.json()
        except Exception:
            body = {}
        if isinstance(body, dict) and body.get("payment_intent_id"):
            try:
                await db.rollback()
            except Exception:
                pass
            try:
                cents = int(body.get("amount_cents") or 0)
            except (TypeError, ValueError):
                cents = 0
            await _release_web_hold_safely(db, body.get("payment_intent_id"), cents)
        raise


async def _web_create_booking_impl(request: Request, db: AsyncSession):
    """The booking itself (see web_create_booking)."""
    _verify_web_origin(request)
    _web_key_check(request)

    body = await request.json()
    await _reject_driver_web_token(body.get("user_token") or "", db)
    logging.info(
        "[WebBooking] RAW scheduled fields: scheduled_at=%r scheduled_date=%r scheduled_time=%r",
        body.get("scheduled_at"), body.get("scheduled_date"), body.get("scheduled_time"),
    )
    # Accept both flat and nested payload shapes (Shopify widget sends nested)
    pickup_obj = body.get("pickup") if isinstance(body.get("pickup"), dict) else {}
    dropoff_obj = body.get("dropoff") if isinstance(body.get("dropoff"), dict) else {}
    pickup_address = body.get("pickup_address") or pickup_obj.get("address") or ""
    pickup_lat = float(body.get("pickup_lat") or pickup_obj.get("lat") or 0)
    pickup_lng = float(body.get("pickup_lng") or pickup_obj.get("lng") or 0)
    dropoff_address = body.get("dropoff_address") or dropoff_obj.get("address") or ""
    dropoff_lat = float(body.get("dropoff_lat") or dropoff_obj.get("lat") or 0)
    dropoff_lng = float(body.get("dropoff_lng") or dropoff_obj.get("lng") or 0)
    vehicle_type = (body.get("vehicle_type") or "comfort").lower()
    fare_cents = int(body.get("amount_cents", 0))
    payment_intent_id = body.get("payment_intent_id")
    pricing_quote_id = body.get("pricing_quote_id") or body.get("quote_id") or None
    # trip.fare is what gets captured when the ride completes, so it must be a
    # number this server stands behind. Prefer the signed quote; fall back to
    # re-running the engine over a route we fetch ourselves. Only if both are
    # unavailable do we keep the client's figure, and then it is logged.
    # With a persistent pricing_quote_id the fare comes from the stored
    # RideQuote selection instead (resolved below, once the rider is known).
    _quote_claims = None if pricing_quote_id else _quote_decode(body.get("quote_token") or "")
    if pricing_quote_id:
        _server_cents = 0
    elif _quote_claims and int(_quote_claims.get("cents") or 0) > 0:
        _server_cents = int(_quote_claims["cents"])
    else:
        _server_cents = 0
        _mode = (body.get("trip_type") or "ride").lower()
        try:
            if _mode == "hourly":
                _server_cents = web_pricing.total_cents(
                    vehicle_type, hours=body.get("hours") or 0, mode="hourly",
                    airport_code=body.get("airport_code"), is_airport=bool(body.get("is_airport")),
                )
            elif pickup_lat and pickup_lng and dropoff_lat and dropoff_lng:
                _r = await _mapbox_route(pickup_lat, pickup_lng, dropoff_lat, dropoff_lng)
                if _r:
                    _server_cents = web_pricing.total_cents(
                        vehicle_type, seconds=_r[1], meters=_r[0], mode="ride",
                        airport_code=body.get("airport_code"), is_airport=bool(body.get("is_airport")),
                    )
        except Exception as e:
            logging.warning("[WebBooking] server-side repricing failed: %s", e)
    if pricing_quote_id:
        pass  # fare and promotion come from the stored RideQuote below
    elif _server_cents > 0:
        if fare_cents and fare_cents < _server_cents and WEB_PRICING_ENFORCE:
            logging.warning(
                "[WebBooking] rejected: client fare %s below server fare %s (%s)",
                fare_cents, _server_cents, vehicle_type,
            )
            raise HTTPException(400, "The price changed. Please refresh and try again.")
        if fare_cents != _server_cents:
            logging.info("[WebBooking] fare %s → %s (server)", fare_cents, _server_cents)
        # Never bill above the quote; a larger client figure is not a tip here.
        fare_cents = _server_cents
    else:
        logging.warning("[WebBooking] could not reprice — keeping client fare %s", fare_cents)
    scheduled_date = body.get("scheduled_date")
    scheduled_time = body.get("scheduled_time")
    contact_name = body.get("contact_name") or "Web Booking"
    contact_phone = body.get("contact_phone") or ""

    # Preferred: the Shopify widget now sends discrete guest fields via the
    # "Continue as Guest" flow. Legacy clients still send contact_name /
    # contact_phone, so we fall back to splitting contact_name on the first
    # space when the new fields are absent.
    guest_first_name = (body.get("rider_first_name") or "").strip()
    guest_last_name = (body.get("rider_last_name") or "").strip()
    guest_phone = (body.get("rider_phone") or "").strip()
    guest_email = (body.get("rider_email") or "").strip().lower()
    guest_lang = (body.get("rider_lang") or "en").strip().lower()[:2]
    if guest_lang not in ("en", "es"):
        guest_lang = "en"
    if not guest_first_name and not guest_last_name and contact_name and contact_name != "Web Booking":
        _parts = contact_name.strip().split(" ", 1)
        guest_first_name = _parts[0]
        guest_last_name = _parts[1] if len(_parts) > 1 else ""
    if not guest_phone:
        guest_phone = contact_phone

    if not pickup_address or not dropoff_address:
        raise HTTPException(400, "pickup_address and dropoff_address are required")

    # Resolve the rider:
    #   1) If the Shopify widget forwards a rider JWT in `user_token`, use that user.
    #   2) Else fall back to WEB_SYSTEM_USER_ID env var.
    #   3) Else look up/auto-create a shared web@cruiseinride.com account.
    rider_id = 0
    rider_user = None
    user_token = body.get("user_token") or ""
    if user_token:
        try:
            payload = jwt.decode(user_token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
            uid = int(payload.get("sub") or 0)
            if uid:
                r = await db.execute(select(User).where(User.id == uid, User.role == "rider"))
                u = r.scalar_one_or_none()
                if u and u.status not in ("deleted", "pending_deletion"):
                    rider_id = u.id
                    rider_user = u
        except Exception as _e:
            logging.warning("[WebBooking] user_token decode failed: %s", _e)

    # A signed-in rider who has not verified their identity cannot book on the
    # website either (owner 2026-12-22: "pida verificación en la web también
    # como en la app"; POST /trips already refuses them). The page asks
    # first; this is what makes it impossible to skip. Raising here gives the
    # page's hold back (web_create_booking).
    # The first two rides need no check (owner 2026-12-24,
    # services/rider_free_rides.py); from the third on, this refuses.
    if rider_user is not None:
        from services.rider_free_rides import must_verify
        if await must_verify(db, rider_user):
            raise HTTPException(403, "verification_required")

    if not rider_id and WEB_SYSTEM_USER_ID:
        r = await db.execute(select(User).where(User.id == WEB_SYSTEM_USER_ID))
        if r.scalar_one_or_none():
            rider_id = WEB_SYSTEM_USER_ID

    if not rider_id:
        r = await db.execute(select(User).where(User.email == "web@cruiseinride.com"))
        sys_user = r.scalar_one_or_none()
        if sys_user:
            rider_id = sys_user.id

    if not rider_id:
        # Auto-create a shared web system user so first-time deploys don't 503
        try:
            _sys_pw = secrets.token_urlsafe(24)
            sys_user = User(
                first_name="Web",
                last_name="Booking",
                email="web@cruiseinride.com",
                password_hash=pwd.hash(_sys_pw),
                role="rider",
                status="active",
                registration_source="system",
            )
            db.add(sys_user)
            await db.commit()
            await db.refresh(sys_user)
            rider_id = sys_user.id
            logging.info("[WebBooking] Auto-created system user web@cruiseinride.com id=%d", rider_id)
        except Exception as _e:
            await db.rollback()
            logging.error("[WebBooking] Failed to auto-create system user: %s", _e)
            raise HTTPException(503, "Web booking system user could not be created")

    # Resolve scheduled_at with two guards:
    #   1) The Shopify widget pre-fills scheduled_date / scheduled_time with
    #      the current date/time even when the rider taps "Book now", so we
    #      treat anything within 3 minutes of now as an immediate booking
    #      and clear scheduled_at — otherwise the driver offer card would
    #      render with a "VIAJE RESERVADO" badge for a normal on-demand ride.
    #   2) Hardcoding "+00:00" assumed the widget always sent UTC; we try
    #      a couple of timezone interpretations so local-time payloads do
    #      not end up shifted.
    # Prefer the widget-computed ISO string (which carries the user's local
    # timezone offset). Fall back to scheduled_date + scheduled_time, which
    # the old widget sent without timezone info — we interpret those as UTC
    # which is wrong but kept as a safety net for legacy clients.
    scheduled_at = None
    raw_iso = (body.get("scheduled_at") or "").strip()
    parsed: datetime | None = None
    if raw_iso:
        try:
            parsed = datetime.fromisoformat(raw_iso.replace("Z", "+00:00"))
        except Exception:
            parsed = None
    # The page of today (cruisewebsite book.html) ALWAYS sends the
    # `scheduled_at` key: an ISO time for a reservation, null for a ride now —
    # and for a ride now it still fills scheduled_date/time 30-44 min ahead.
    # Reading those would turn a ride now into a silent reservation while the
    # page shows "searching for a driver" (2026-12-05). They only count for
    # an old widget that never sends the key.
    if parsed is None and "scheduled_at" not in body and scheduled_date and scheduled_time:
        raw = f"{scheduled_date}T{scheduled_time}"
        for candidate in (raw, f"{raw}:00", f"{raw}:00+00:00"):
            try:
                parsed = datetime.fromisoformat(candidate)
                break
            except Exception:
                continue
        # The widget's date + time is the PICKUP's wall clock (2026-12-05,
        # Evelin: 9:15 AM in Alabama read as 9:15 UTC = 3:15 AM, already
        # past, so her reservation became a ride for now). Same zone rule as
        # every reservation (CLAUDE.md #68, services/local_zone.py).
        if parsed is not None and parsed.tzinfo is None:
            try:
                from services.local_zone import zone_for
                parsed = parsed.replace(tzinfo=zone_for(pickup_lat, pickup_lng))
            except Exception as _tz_err:
                logging.warning("[WebBooking] pickup zone failed, keeping UTC: %s", _tz_err)
    if parsed is not None:
        if parsed.tzinfo is None:
            parsed = parsed.replace(tzinfo=timezone.utc)
        now_utc = datetime.now(timezone.utc)
        if parsed - now_utc < timedelta(minutes=3):
            logging.info(
                "[WebBooking] scheduled_at %s is within 3 min of now — treating as immediate",
                parsed.isoformat(),
            )
            scheduled_at = None
        else:
            scheduled_at = parsed

    # Reservations only (2026-12-04): the website books ahead too. The page
    # placed its hold BEFORE this call — release it on a refusal, or the
    # rider's money sits pinned for days (2026-12-05: Evelin, three holds).
    # The refusal's hold goes back in web_create_booking.
    from services.instant_rides import guard_rider_booking
    await guard_rider_booking(db, None, scheduled_at)

    # A future scheduled booking must enter the scheduled-ride marketplace
    # rather than the live dispatch path — otherwise the driver offer card
    # fires right now for a trip that is not actually ready to pick up.
    # The scheduled-ride dispatcher in main.py handles the hand-off when
    # the pickup time gets close enough.
    is_future_scheduled = scheduled_at is not None
    trip_status = "scheduled" if is_future_scheduled else "requested"

    selection = None
    if pricing_quote_id:
        if rider_user is None:
            raise HTTPException(409, "Quote requires the signed-in rider. Please sign in and refresh prices.")
        from services.rider_pricing import load_quote_selection
        from services.promotion_redemptions import quote_snapshot_fields
        selection = await load_quote_selection(
            db,
            rider_user.id,
            pricing_quote_id,
            vehicle_type,
            {
                "pickup_lat": pickup_lat,
                "pickup_lng": pickup_lng,
                "dropoff_lat": dropoff_lat,
                "dropoff_lng": dropoff_lng,
                "is_airport": bool(body.get("is_airport")),
            },
        )
        fare_cents = int(selection["promo_total_cents"])
        vehicle_type = selection["tier"]
        if selection["is_free"]:
            # Free courtesy ride: no Stripe, no PaymentIntent, no hold.
            payment_intent_id = None

    fare = fare_cents / 100.0 if fare_cents else (0.0 if selection and selection["is_free"] else None)
    notes_text = f"Web booking \u2014 {contact_name}"
    if contact_phone:
        notes_text += f" \u00b7 {contact_phone}"

    try:
        trip_kwargs = dict(
            rider_id=rider_id,
            pickup_address=pickup_address,
            pickup_lat=pickup_lat,
            pickup_lng=pickup_lng,
            dropoff_address=dropoff_address,
            dropoff_lat=dropoff_lat,
            dropoff_lng=dropoff_lng,
            vehicle_type=vehicle_type,
            fare=fare,
            status=trip_status,
            stripe_payment_intent_id=payment_intent_id,
            scheduled_at=scheduled_at,
            notes=notes_text,
            guest_first_name=guest_first_name or None,
            guest_last_name=guest_last_name or None,
            guest_phone=guest_phone or None,
            guest_email=guest_email or None,
            guest_lang=guest_lang or "en",
            payment_status="held" if payment_intent_id else "unpaid",
            pickup_pin=_gen_pickup_pin(),
        )
        if selection:
            trip_kwargs.update(quote_snapshot_fields(selection))
            _is_sandbox = os.environ.get("RAILWAY_ENVIRONMENT_NAME", "") != "production"
            _tester_ids = {
                int(p) for p in (s.strip() for s in os.environ.get("TEST_MODE_RIDER_IDS", "").split(","))
                if p.isdigit()
            }
            _payment_exempt = _is_sandbox or rider_user.id in _tester_ids
            # Retrieve the hold so finalize_booking can validate it — and so
            # its compensation path can cancel the hold if booking fails.
            hold_intent = None
            if payment_intent_id and not _payment_exempt:
                if not _HAS_STRIPE:
                    raise HTTPException(503, "Stripe not configured")
                from services.payment_security import stripe_call
                try:
                    hold_intent = await stripe_call(_stripe_mod.PaymentIntent.retrieve, payment_intent_id)
                except Exception as _hold_err:
                    logging.warning("[WebBooking] hold retrieve failed for %s: %s", payment_intent_id, _hold_err)
                    raise HTTPException(402, "Payment hold could not be verified. Please retry payment.")
            from services.booking_pricing import finalize_booking
            trip, _ = await finalize_booking(
                db,
                Trip(**trip_kwargs),
                selection,
                rider_user,
                hold_intent,
                payment_exempt=_payment_exempt,
                # Web holds are only retrieved above — ownership/amount still
                # must be proven inside finalize (the app paths pre-validate).
                hold_prevalidated=False,
            )
        else:
            trip = Trip(**trip_kwargs)
            db.add(trip)
            # The driver's % (owner 2026-12-14), as on every booking path.
            from services.driver_share_policy import stamp_new_trip
            await stamp_new_trip(db, trip, source="web")
            await db.commit()
            await db.refresh(trip)
    except HTTPException:
        await db.rollback()
        raise
    except Exception as e:
        await db.rollback()
        logging.error("[WebBooking] Create trip failed: %s", e)
        raise HTTPException(500, f"Failed to create booking: {e}")

    # Guest SMS: welcome message (no-op if trip.guest_phone is empty).
    # Fired AFTER commit so a rolled-back transaction cannot trigger an SMS.
    logging.warning(
        "[WebBooking-DIAG] trip=%d guest_first=%r guest_last=%r guest_email=%r guest_phone=%r",
        trip.id,
        getattr(trip, "guest_first_name", None),
        getattr(trip, "guest_last_name", None),
        getattr(trip, "guest_email", None),
        getattr(trip, "guest_phone", None),
    )
    try:
        await notify_guest_welcome(db, trip)
    except Exception as _sms_err:
        logging.warning("[SMS] notify_guest_welcome failed for trip %s: %s", trip.id, _sms_err)
    try:
        await email_guest_welcome(db, trip)
    except Exception as _email_err:
        logging.warning("[EMAIL] email_guest_welcome failed for trip %s: %s", trip.id, _email_err)

    # The drink menu goes to the top tier, whatever it is called this
    # month. normalize_tier maps the old "black" rows onto "vip", so an
    # unmigrated trip still fires.
    if vehicle_tiers.normalize_tier(trip.vehicle_type) == vehicle_tiers.TIER_VIP:
        try:
            from config import PUBLIC_URL
            trip.vip_menu_token = generate_vip_menu_token()
            trip.vip_menu_sent_at = datetime.now(timezone.utc)
            db.add(trip)
            await db.commit()
            # Use the Vercel-deployed VIP menu page
            menu_url = f"https://rides-vip-menu.vercel.app?token={trip.vip_menu_token}"
            await email_vip_drink_menu(db, trip, menu_url)
            logging.info("[VIP] Drink menu email sent for trip %s", trip.id)
        except Exception as _vip_err:
            logging.warning("[VIP] Failed to send drink menu for trip %s: %s", trip.id, _vip_err)

    _rider_for_mirror = None
    if trip.rider_id:
        rider_result = await db.execute(select(User).where(User.id == trip.rider_id))
        _rider_for_mirror = rider_result.scalar_one_or_none()

    if is_future_scheduled:
        logging.info(
            "[WebBooking] Created SCHEDULED trip %d for %s (%.2f %s) — marketplace will pick it up",
            trip.id, scheduled_at.isoformat(), fare or 0, vehicle_type,
        )
        # Mirror the rider-app /trips path: sync Firestore and broadcast to drivers
        # so web-scheduled bookings enter the exact same marketplace pipeline.
        _rn, _rp = _resolve_rider_display(trip, _rider_for_mirror)
        _trip_snap = {
            "id": trip.id, "rider_id": trip.rider_id or 0, "rider_name": _rn, "rider_phone": _rp,
            "pickup_address": trip.pickup_address, "pickup_lat": trip.pickup_lat, "pickup_lng": trip.pickup_lng,
            "dropoff_address": trip.dropoff_address, "dropoff_lat": trip.dropoff_lat, "dropoff_lng": trip.dropoff_lng,
            "status": trip.status, "fare": trip.fare, "vehicle_type": trip.vehicle_type,
            "created_at": trip.created_at, "scheduled_at": trip.scheduled_at,
            "is_airport": getattr(trip, "is_airport", False) or False,
            "airport_code": getattr(trip, "airport_code", None),
            "terminal": getattr(trip, "terminal", None),
            "pickup_zone": getattr(trip, "pickup_zone", None),
            "notes": trip.notes,
        }
        async def _bg_sched_firestore_sync():
            try:
                if _HAS_FIRESTORE and firestore_sync:
                    firestore_sync.sync_trip(
                        trip_id=_trip_snap["id"], rider_id=_trip_snap["rider_id"],
                        rider_name=_trip_snap["rider_name"], rider_phone=_trip_snap["rider_phone"],
                        pickup_address=_trip_snap["pickup_address"], pickup_lat=_trip_snap["pickup_lat"], pickup_lng=_trip_snap["pickup_lng"],
                        dropoff_address=_trip_snap["dropoff_address"], dropoff_lat=_trip_snap["dropoff_lat"], dropoff_lng=_trip_snap["dropoff_lng"],
                        status=_trip_snap["status"], fare=_trip_snap["fare"], vehicle_type=_trip_snap["vehicle_type"],
                        created_at=_trip_snap["created_at"], scheduled_at=_trip_snap["scheduled_at"],
                        is_airport=_trip_snap["is_airport"], airport_code=_trip_snap["airport_code"],
                        terminal=_trip_snap["terminal"], pickup_zone=_trip_snap["pickup_zone"], notes=_trip_snap["notes"],
                    )
            except Exception as _e:
                logging.warning("[WebBooking] Firestore sync scheduled trip %d failed: %s", trip.id, _e)
        _safe_create_task(_bg_sched_firestore_sync())
        # Same per-driver fan-out as the rider-app create path (user spec
        # 2026-09-27): state + tier targeted, bare body.
        from services.scheduled_broadcast import notify_new_scheduled_ride
        _safe_create_task(
            notify_new_scheduled_ride(trip.id),
            name=f"scheduled_broadcast_web_{trip.id}",
        )
    else:
        # Mirror the rider-app path: sync immediate web bookings to Firestore
        # so the dispatch panel and any other real-time listeners see them
        # appear as soon as they're created — with the guest's real name.
        try:
            _rn_imm, _rp_imm = _resolve_rider_display(trip, _rider_for_mirror)
            _trip_imm_snap = {
                "id": trip.id, "rider_id": trip.rider_id or 0,
                "rider_name": _rn_imm, "rider_phone": _rp_imm,
                "pickup_address": trip.pickup_address, "pickup_lat": trip.pickup_lat, "pickup_lng": trip.pickup_lng,
                "dropoff_address": trip.dropoff_address, "dropoff_lat": trip.dropoff_lat, "dropoff_lng": trip.dropoff_lng,
                "status": trip.status, "fare": trip.fare, "vehicle_type": trip.vehicle_type,
                "created_at": trip.created_at, "scheduled_at": None,
                "is_airport": getattr(trip, "is_airport", False) or False,
                "airport_code": getattr(trip, "airport_code", None),
                "terminal": getattr(trip, "terminal", None),
                "pickup_zone": getattr(trip, "pickup_zone", None),
                "notes": trip.notes,
            }
            async def _bg_imm_firestore_sync():
                try:
                    if _HAS_FIRESTORE and firestore_sync:
                        firestore_sync.sync_trip(
                            trip_id=_trip_imm_snap["id"], rider_id=_trip_imm_snap["rider_id"],
                            rider_name=_trip_imm_snap["rider_name"], rider_phone=_trip_imm_snap["rider_phone"],
                            pickup_address=_trip_imm_snap["pickup_address"], pickup_lat=_trip_imm_snap["pickup_lat"], pickup_lng=_trip_imm_snap["pickup_lng"],
                            dropoff_address=_trip_imm_snap["dropoff_address"], dropoff_lat=_trip_imm_snap["dropoff_lat"], dropoff_lng=_trip_imm_snap["dropoff_lng"],
                            status=_trip_imm_snap["status"], fare=_trip_imm_snap["fare"], vehicle_type=_trip_imm_snap["vehicle_type"],
                            created_at=_trip_imm_snap["created_at"], scheduled_at=_trip_imm_snap["scheduled_at"],
                            is_airport=_trip_imm_snap["is_airport"], airport_code=_trip_imm_snap["airport_code"],
                            terminal=_trip_imm_snap["terminal"], pickup_zone=_trip_imm_snap["pickup_zone"], notes=_trip_imm_snap["notes"],
                        )
                except Exception as _e:
                    logging.warning("[WebBooking] Firestore sync immediate trip %d failed: %s", trip.id, _e)
            _safe_create_task(_bg_imm_firestore_sync())
        except Exception as _fs_err:
            logging.warning("[WebBooking] Failed to schedule Firestore sync for trip %d: %s", trip.id, _fs_err)

        # Immediate booking — dispatch to nearest driver INLINE so the offer
        # hits the driver app before the widget's first poll. Auto-cascade to
        # subsequent drivers (if the first doesn't accept) still runs in the
        # background so we don't block on offer timeouts.
        try:
            await asyncio.wait_for(
                _web_dispatch_to_drivers(trip.id, pickup_lat, pickup_lng, vehicle_type, fare),
                timeout=3.0,
            )
        except asyncio.TimeoutError:
            logging.warning("[WebBooking] dispatch inline timeout for trip %d — continuing", trip.id)
        except Exception as _dx:
            logging.warning("[WebBooking] dispatch inline error for trip %d: %s", trip.id, _dx)
        logging.info(
            "[WebBooking] Created trip %d (%.2f %s) → dispatched",
            trip.id, fare or 0, vehicle_type,
        )
    return {"booking_id": trip.id, "status": trip.status}


async def _web_dispatch_to_drivers(
    trip_id: int, pickup_lat: float, pickup_lng: float, vehicle_type: str, fare: float | None
):
    """Find the nearest online driver and send an offer using the SAME dispatch
    path as the mobile app (SSE event_bus push + FCM offer notification +
    auto-cascade to next driver if unanswered). This ensures a web booking
    behaves identically to an app booking from the driver's perspective."""
    try:
        # Import here to avoid a circular import at module load
        from routers.dispatch import _send_offer_to_driver, _auto_cascade

        async with SessionLocal() as db:
            r = await db.execute(select(Trip).where(Trip.id == trip_id))
            trip = r.scalar_one_or_none()
            if not trip:
                return
            # A VIP waits for the owner's approval of the driver's % (owner
            # 2026-12-14): approving it dispatches it.
            from services.driver_share_policy import is_waiting_vip_approval
            if is_waiting_vip_approval(trip):
                logging.info("[WebDispatch] trip %d waits for the VIP approval — not offered yet", trip_id)
                return

            # Guest info takes priority — rider_id on web bookings points to
            # the shared web@cruiseinride.com system user, whose "name" would
            # otherwise overwrite the actual guest name collected at checkout.
            # _resolve_rider_display centralises this preference.
            rider = None
            if trip.rider_id:
                rr = await db.execute(select(User).where(User.id == trip.rider_id))
                rider = rr.scalar_one_or_none()
            rider_name, rider_phone = _resolve_rider_display(trip, rider)
            rider_photo = (
                _abs_photo_url(rider.photo_url) if rider else ""
            ) or ""

            # Fetch online drivers with known location (match vehicle_type if possible)
            # Same activity bar as live dispatch (dispatch.py: active_cutoff):
            # a stale is_online flag alone is not proof the driver is on shift.
            active_cutoff = datetime.now(timezone.utc) - timedelta(minutes=15)
            result = await db.execute(
                select(User).where(
                    User.role == "driver",
                    User.is_online == True,
                    User.lat != None,
                    User.lng != None,
                    User.status == "active",
                    User.last_active_at != None,
                    User.last_active_at >= active_cutoff,
                )
            )
            all_drivers = result.scalars().all()
            if not all_drivers:
                logging.info("[WebDispatch] No online drivers for trip %d — rider will see searching state", trip_id)
                return

            # Tier guard — same rule as live dispatch
            # (vehicle_tiers.eligible_tiers). This path used to offer any
            # tier's work to the nearest car whatever it was.
            from routers.dispatch import _filter_drivers_by_vehicle_tier  # lazy: import cycle
            tier_ok = await _filter_drivers_by_vehicle_tier(
                db, [d.id for d in all_drivers],
                trip.vehicle_type or "standard",
            )
            all_drivers = [d for d in all_drivers if d.id in tier_ok]
            if not all_drivers:
                logging.info(
                    "[WebDispatch] Trip %d: no eligible driver for tier %s",
                    trip_id, trip.vehicle_type,
                )
                return

            # Sort by distance
            nearby = sorted(
                [(d, _haversine(pickup_lat, pickup_lng, d.lat, d.lng)) for d in all_drivers],
                key=lambda x: x[1],
            )
            first_driver = nearby[0][0]

            # Send offer via the SAME mechanism as the app dispatch
            offer = await _send_offer_to_driver(
                db, trip, first_driver, rider_name, rider_phone, rider_photo,
            )
            logging.info(
                "[WebDispatch] Trip %d offered to driver %d (%.2f km away) — cascade enabled",
                trip_id, first_driver.id, nearby[0][1],
            )

            # Auto-cascade to next drivers if not accepted
            _safe_create_task(_auto_cascade(trip_id, offer.id, first_driver.id))

    except Exception as e:
        logging.exception("[WebDispatch] Error for trip %d: %s", trip_id, e)


@router.post("/bookings/web/nearby-driver")
async def web_nearby_driver(request: Request, db: AsyncSession = Depends(get_db)):
    """How far (in minutes) is the nearest online driver from a point?

    The booking page polls this for its "Faster" badge, shown when a driver
    is ~10 min or less from the rider's pickup. Same web-key auth as the
    other web endpoints. Returns only coarse data (minutes + a count) — never
    the drivers' actual positions.

    Lives under /bookings/web/ because the Cloudflare Worker in front only
    proxies allowlisted path prefixes (/drivers/* answered path_not_allowed)."""
    _verify_web_origin(request)
    client_ip = request.client.host if request.client else "unknown"
    if _check_web_rate_limit(client_ip):
        raise HTTPException(429, "Too many requests — try again in a minute")
    _web_key_check(request)

    try:
        body = await request.json()
    except Exception:
        raise HTTPException(400, "Invalid JSON body")
    try:
        lat, lng = float(body.get("lat")), float(body.get("lng"))
    except (TypeError, ValueError):
        raise HTTPException(400, "lat and lng are required")

    # reservations_only (2026-12-05): book.html reads it to keep a ride now
    # from ever reaching the payment step while rides now are paused.
    from services.instant_rides import instant_rides_paused
    if await instant_rides_paused(db):
        return {"eta_minutes": None, "online_drivers": 0, "reservations_only": True}
    r = await db.execute(
        select(User).where(
            User.role == "driver",
            User.is_online == True,
            User.lat != None,
            User.lng != None,
            User.status == "active",
        )
    )
    drivers = r.scalars().all()
    if not drivers:
        return {"eta_minutes": None, "online_drivers": 0, "reservations_only": False}

    km = min(_haversine(lat, lng, float(d.lat), float(d.lng)) for d in drivers)
    # Same 40 km/h average city speed the live tracker uses for its ETA.
    eta_min = max(1, int(round((km / 40.0) * 60.0)))
    return {"eta_minutes": eta_min, "online_drivers": len(drivers), "reservations_only": False}


async def _web_trip_status_payload(trip: Trip, db: AsyncSession) -> dict:
    """Serialise a trip exactly the way GET /bookings/web/{id}/status does —
    shared with /auth/web/active-trip so the web tracker resumes with the
    same payload shape it already polls."""
    # Normalise internal trip states into the simple vocabulary the
    # Shopify widget understands (requested / accepted / in_progress /
    # completed / cancelled). The widget flips to the "Driver Found"
    # screen as soon as it sees "accepted" or "driver_assigned".
    _raw = (trip.status or "").lower()
    if _raw in ("requested", "pending", "searching"):
        _web_status = "requested"
    elif _raw in ("driver_en_route", "driver_enroute", "accepted", "driver_assigned", "arrived", "arrived_at_pickup"):
        _web_status = "accepted"
    elif _raw in ("in_trip", "in_progress", "on_trip"):
        _web_status = "in_progress"
    elif _raw in ("completed", "ended"):
        _web_status = "completed"
    elif _raw in ("canceled", "cancelled", "no_driver"):
        _web_status = "cancelled"
    else:
        _web_status = _raw or "requested"

    resp: dict = {
        "status": _web_status,
        "raw_status": trip.status,
        "booking_id": trip.id,
        # The rating card needs the real fare to offer honest 15/20/25% tips,
        # and tip_amount tells it whether this trip was tipped already.
        "fare": round(float(trip.fare or 0.0), 2),
        "tip_amount": round(float(trip.tip_amount or 0.0), 2),
        # Pickup/dropoff so the web tracker can redraw the route when it
        # resumes from /auth/web/active-trip instead of a fresh booking.
        "pickup_address": trip.pickup_address or "",
        "dropoff_address": trip.dropoff_address or "",
        "pickup_lat": float(trip.pickup_lat) if trip.pickup_lat is not None else None,
        "pickup_lng": float(trip.pickup_lng) if trip.pickup_lng is not None else None,
        "dropoff_lat": float(trip.dropoff_lat) if trip.dropoff_lat is not None else None,
        "dropoff_lng": float(trip.dropoff_lng) if trip.dropoff_lng is not None else None,
    }
    # The pickup wait from the server's clock: a reloaded page counts from
    # the real arrival, never from when the page first saw it (2026-12-25).
    from services.pickup_wait import wait_fields
    resp.update(wait_fields(trip))

    if trip.driver_id:
        # Fetch driver user
        dr = await db.execute(select(User).where(User.id == trip.driver_id))
        driver = dr.scalar_one_or_none()
        if driver:
            resp["driver_name"] = f"{driver.first_name or ''} {driver.last_name or ''}".strip()
            resp["driver_phone"] = driver.phone or ""
            resp["driver_photo_url"] = _abs_photo_url(driver.photo_url) or ""
            # Where the face is in that photo, so the page's round crop shows
            # the face and not the wall above it (same cache as the panel,
            # CLAUDE.md #87). Unknown yet = None: the page centers the photo.
            resp["driver_photo_face"] = None
            if resp["driver_photo_url"]:
                try:
                    from services import photo_face
                    resp["driver_photo_face"] = (await photo_face.faces_for(
                        db, {driver.id: resp["driver_photo_url"]})).get(driver.id)
                except Exception as exc:  # noqa: BLE001 — a crop never breaks the status
                    logging.warning("[WebStatus] photo face unavailable: %s", exc)

            # Live ETA + distance based on driver's last known GPS vs the
            # relevant destination (pickup if en route/arrived, dropoff if in trip).
            try:
                if driver.lat is not None and driver.lng is not None:
                    # The website tracker draws the driver's car on the map with
                    # these — same freshness the ETA below is computed from
                    # (driver app persists GPS every ≤3s while online).
                    resp["driver_lat"] = float(driver.lat)
                    resp["driver_lng"] = float(driver.lng)
                    raw_lower = (trip.status or "").lower()
                    if raw_lower in ("in_trip", "on_trip", "in_progress") and trip.dropoff_lat is not None:
                        tgt_lat, tgt_lng = float(trip.dropoff_lat), float(trip.dropoff_lng or 0)
                    elif trip.pickup_lat is not None:
                        tgt_lat, tgt_lng = float(trip.pickup_lat), float(trip.pickup_lng or 0)
                    else:
                        tgt_lat = tgt_lng = None
                    if tgt_lat is not None:
                        km = _haversine(float(driver.lat), float(driver.lng), tgt_lat, tgt_lng)
                        resp["distance_km"] = round(km, 2)
                        resp["distance_miles"] = round(km * 0.621371, 2)
                        # Assume 40 km/h average city speed; floor at 1 min so
                        # the UI never shows "0 min" while the driver is still moving.
                        eta_min = max(1, int(round((km / 40.0) * 60.0)))
                        resp["eta_minutes"] = eta_min
            except Exception:
                pass
            # Only expose the driver rating if they have been rated at least once
            drv_cnt_res = await db.execute(
                select(func.count(Rating.id)).where(Rating.to_user_id == driver.id)
            )
            drv_ratings_count = int(drv_cnt_res.scalar() or 0)
            resp["driver_ratings_count"] = drv_ratings_count
            resp["driver_is_new"] = drv_ratings_count == 0
            if drv_ratings_count > 0 and driver.average_rating is not None:
                resp["driver_rating"] = round(float(driver.average_rating), 1)
            else:
                resp["driver_rating"] = None

            # Fetch driver's ACTIVE vehicle — prefer matching vehicle_type when
            # the trip asks for a specific tier, else fall back to the active car.
            # A car the driver archived is never shown to a rider (2026-12-22:
            # a rider saw an old test car instead of the one coming for her).
            # Only if every active car is archived does the old rule apply.
            in_use = (Vehicle.user_id == driver.id, Vehicle.is_active == True,
                      Vehicle.archived_at.is_(None))
            vq = (
                select(Vehicle)
                .where(*in_use)
                .order_by(Vehicle.id.desc())
                .limit(1)
            )
            if trip.vehicle_type:
                vq_typed = (
                    select(Vehicle)
                    .where(*in_use, Vehicle.vehicle_type == trip.vehicle_type)
                    .order_by(Vehicle.id.desc())
                    .limit(1)
                )
                vr = await db.execute(vq_typed)
                vehicle = vr.scalar_one_or_none()
                if not vehicle:
                    vr = await db.execute(vq)
                    vehicle = vr.scalar_one_or_none()
            else:
                vr = await db.execute(vq)
                vehicle = vr.scalar_one_or_none()
            if not vehicle:
                vr = await db.execute(
                    select(Vehicle)
                    .where(Vehicle.user_id == driver.id, Vehicle.is_active == True)
                    .order_by(Vehicle.id.desc())
                    .limit(1)
                )
                vehicle = vr.scalar_one_or_none()

            if vehicle:
                resp["vehicle_make"] = vehicle.make or ""
                resp["vehicle_model"] = vehicle.model or ""
                resp["vehicle_plate"] = vehicle.plate or ""
                resp["vehicle_year"] = vehicle.year or ""
                resp["vehicle_color"] = vehicle.color or ""

    return resp


@router.get("/bookings/web/{booking_id}/status")
async def web_booking_status(booking_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Poll status of a web booking. Returns driver + vehicle info once a driver accepts."""
    _verify_web_origin(request)
    _web_key_check(request)

    r = await db.execute(select(Trip).where(Trip.id == booking_id))
    trip = r.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Booking not found")
    return await _web_trip_status_payload(trip, db)


@router.get("/bookings/web/{booking_id}/chat")
async def web_booking_chat_get(booking_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Fetch all chat messages for a web-booked trip. Guest side only — the
    rider (guest) can read all messages in the trip conversation."""
    _verify_web_origin(request)
    _web_key_check(request)
    from models.database import ChatMessage
    trip_res = await db.execute(select(Trip).where(Trip.id == booking_id))
    trip = trip_res.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Booking not found")
    msgs_res = await db.execute(
        select(ChatMessage).where(ChatMessage.trip_id == booking_id).order_by(ChatMessage.created_at.asc())
    )
    msgs = msgs_res.scalars().all()
    out = []
    for m in msgs:
        out.append({
            "id": m.id,
            "sender_role": "driver" if (trip.driver_id and m.sender_id == trip.driver_id) else "rider",
            "message": m.message,
            "created_at": m.created_at.isoformat() if m.created_at else None,
        })
    return {"messages": out}


@router.post("/bookings/web/{booking_id}/chat")
async def web_booking_chat_post(booking_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Send a chat message as the guest rider on a web-booked trip.
    The sender is the trip's rider_id (shared web@cruiseinride.com system user);
    the driver app's existing chat UI will render it seamlessly."""
    _verify_web_origin(request)
    _web_key_check(request)
    body = await request.json()
    msg_text = (body.get("message") or "").strip()
    if not msg_text:
        raise HTTPException(400, "Message cannot be empty")
    if len(msg_text) > 2000:
        msg_text = msg_text[:2000]
    from models.database import ChatMessage
    trip_res = await db.execute(select(Trip).where(Trip.id == booking_id))
    trip = trip_res.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Booking not found")
    if not trip.driver_id:
        raise HTTPException(409, "No driver assigned yet")
    if not trip.rider_id:
        raise HTTPException(500, "Trip has no rider_id; cannot send message")
    msg = ChatMessage(
        trip_id=booking_id,
        sender_id=trip.rider_id,
        receiver_id=trip.driver_id,
        message=msg_text,
    )
    db.add(msg)
    await db.commit()
    await db.refresh(msg)
    # Realtime Database mirror — THE channel the driver's chat actually reads
    # for a trip (chats/{tripId}/messages); the REST poll below is only its
    # fallback. Without this the driver got the push and an empty thread.
    try:
        if _HAS_FIRESTORE and firestore_sync:
            _safe_create_task(asyncio.to_thread(
                firestore_sync.send_chat_message_rtdb,
                booking_id, trip.rider_id, "rider", msg_text))
    except Exception as _rtdb_err:
        logging.warning("[WebChat] RTDB mirror failed for trip %d: %s", booking_id, _rtdb_err)
    # Socket.IO instant broadcast — the driver app listens on trip:{id} and
    # renders the bubble in <100ms. Without this the driver only saw the
    # message on its next poll, which is why web chat felt delayed.
    try:
        from services.socketio_service import emit_chat_message
        _safe_create_task(emit_chat_message(
            trip_id=booking_id,
            sender_id=trip.rider_id,
            sender_role="rider",
            message=msg_text,
            timestamp=int(msg.created_at.timestamp() * 1000) if msg.created_at
            else int(datetime.now(timezone.utc).timestamp() * 1000),
        ))
    except Exception as _sock_err:
        logging.warning("[WebChat] socket emit failed for trip %d: %s", booking_id, _sock_err)
    # FCM push to driver so the chat bubble pops in the driver app
    try:
        drv_res = await db.execute(select(User).where(User.id == trip.driver_id))
        drv = drv_res.scalar_one_or_none()
        if drv and drv.fcm_token:
            guest_name = (getattr(trip, "guest_first_name", None) or "Rider").strip()
            _send_fcm_push(
                drv.fcm_token,
                title=f"Message from {guest_name}",
                body=msg_text[:200],
                data={"type": "chat_message", "trip_id": str(booking_id), "sender_role": "rider"},
            )
    except Exception:
        pass
    return {
        "id": msg.id,
        "sender_role": "rider",
        "message": msg.message,
        "created_at": msg.created_at.isoformat() if msg.created_at else None,
    }


@router.post("/bookings/web/{booking_id}/cancel")
async def web_booking_cancel(booking_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Cancel a web booking end-to-end:
    - Mark trip cancelled in Postgres
    - Expire any pending DispatchOffers for this trip (so driver app stops showing it)
    - Invalidate pending-offer cache for affected drivers
    - Push empty offer list + trip_update via SSE so the driver app reflects the
      cancellation instantly (no polling delay)
    - Send FCM "booking_cancelled" push to drivers who had pending offers OR to
      the driver who already accepted
    - Refund Stripe payment intent if the booking was on hold
    - Sync status to Firestore so any other listeners see it
    """
    _verify_web_origin(request)
    _web_key_check(request)

    # A cancel with a driver assigned costs what it costs in the app (owner
    # 2026-12-25, services/cancel_fee.py) — only when the page showed the
    # amount first: `quote_token` is what GET …/cancel-quote signed for it.
    # Valid, that exact amount; stale, today's amount (priced BEFORE the row
    # lock, it may ask the routing provider); absent, an older page that
    # promised a free cancel.
    _web_quote = None
    _quoted_status = None
    _shown_fee = None
    try:
        _cancel_body = await request.json()
    except Exception:
        _cancel_body = None
    _quote_token = _cancel_body.get("quote_token") if isinstance(_cancel_body, dict) else None
    from services import cancel_fee as _cancel_fee
    if _quote_token:
        _pre = (await db.execute(select(Trip).where(Trip.id == booking_id))).scalar_one_or_none()
        # The web key is in every visitor's page: a fee is only ever charged
        # to the account that proves the trip is its own (`user_token`).
        if _pre is not None and _cancel_fee.web_rider_is(_pre, _cancel_body.get("user_token")):
            _quoted_status = (_cancel_fee.status_class(_pre.status), _pre.driver_id)
            _shown_fee = _cancel_fee.read_quote(_quote_token, _pre)
            if _shown_fee is None:
                try:
                    _web_quote = await _cancel_fee.rider_cancel_quote(db, _pre)
                except Exception as _q_err:
                    logging.warning("[WebCancel] quote failed for trip %s: %s", booking_id, _q_err)
        elif _pre is not None:
            logging.warning("[WebCancel] trip %s: quote token without the rider's proof — no fee", booking_id)

    r = await db.execute(
        select(Trip).where(Trip.id == booking_id).with_for_update()
        .execution_options(populate_existing=True))
    trip = r.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Booking not found")

    # Idempotent: already cancelled/completed is a no-op success response
    _current = (trip.status or "").lower()
    if _current in ("cancelled", "canceled", "completed"):
        return {"ok": True, "status": _current, "already": True}

    # Can't cancel if the ride is already in progress — refund window closed
    if _current in ("in_trip", "in_progress", "on_trip"):
        raise HTTPException(409, "Cannot cancel a ride that is in progress")

    previous_status = trip.status
    previous_driver_id = trip.driver_id
    had_driver = bool(previous_driver_id or trip.driver_assigned_at)
    _web_fee = 0.0
    # The amount was worked out for a stage and a driver: it only stands
    # while the locked row still shows both.
    _still_as_quoted = _quoted_status == (
        _cancel_fee.status_class(trip.status), trip.driver_id)
    if _shown_fee is not None and _still_as_quoted:
        _web_fee = float(_shown_fee)
    elif (_web_quote and _still_as_quoted
            and _web_quote["rule"] in ("distance", "vip_at_pickup", "reservation")):
        _web_fee = float(_web_quote["fee"] or 0.0)
    if _web_fee > 0:
        trip.cancellation_fee = _web_fee
    _web_fee_credited = False

    # Gather drivers to notify BEFORE we expire offers (needed for FCM fan-out)
    affected_driver_ids: set[int] = set()
    if previous_driver_id:
        affected_driver_ids.add(previous_driver_id)
    try:
        from models.database import DispatchOffer
        pending_q = await db.execute(
            select(DispatchOffer).where(
                DispatchOffer.trip_id == trip.id,
                DispatchOffer.status == "pending",
            )
        )
        for off in pending_q.scalars().all():
            affected_driver_ids.add(off.driver_id)
            off.status = "canceled"
    except Exception as _off_err:
        logging.warning("[WebCancel] Failed to expire pending offers for trip %d: %s", trip.id, _off_err)

    # Stripe release / refund (best-effort — fall back to pending_refund for manual review)
    refunded = False
    new_payment_status = trip.payment_status
    if trip.stripe_payment_intent_id and _HAS_STRIPE:
        try:
            import stripe as _stripe_mod
            if trip.payment_status == "held":
                # Uncaptured hold: settle through the shared helper —
                # partial-captures any cancellation fee and releases the
                # remainder instantly (2026-08-05).
                from routers.trips import _release_or_capture_fee_on_cancel
                new_payment_status = await _release_or_capture_fee_on_cancel(trip)
                refunded = True
                logging.info("[WebCancel] trip=%d hold settled via Stripe (%s)", trip.id, new_payment_status)
            elif trip.payment_status == "paid":
                # Already captured: refund everything but the fee. The
                # driver's share is credited first, while the charge still
                # reads "paid" (a refunded status credits nothing).
                _refund_cents = int(round((float(trip.fare or 0.0) - _web_fee) * 100))
                if _web_fee > 0:
                    from routers.trips import _credit_driver_cancellation_fee
                    await _credit_driver_cancellation_fee(db, trip)
                    _web_fee_credited = True
                if _web_fee > 0 and _refund_cents <= 0:
                    logging.info("[WebCancel] trip=%d: the fee covers the charge, no refund", trip.id)
                else:
                    _stripe_mod.Refund.create(
                        payment_intent=trip.stripe_payment_intent_id,
                        reason="requested_by_customer",
                        **({"amount": _refund_cents} if _web_fee > 0 else {}),
                    )
                    refunded = True
                    new_payment_status = "refunded"
                    logging.info("[WebCancel] trip=%d refunded via Stripe", trip.id)
        except Exception as _refund_err:
            new_payment_status = "pending_refund"
            logging.warning("[WebCancel] trip=%d refund/cancel failed, marking pending_refund: %s", trip.id, _refund_err)
    elif _web_fee > 0:
        # No hold on file (a reservation holds nothing): the fee goes to
        # the saved card; a missing or declined card never blocks the cancel.
        from routers.trips import _release_or_capture_fee_on_cancel
        new_payment_status = await _release_or_capture_fee_on_cancel(trip)

    trip.status = "cancelled"
    trip.cancel_reason = "rider_web_cancel"
    trip.payment_status = new_payment_status
    trip.updated_at = datetime.now(timezone.utc)
    if _web_fee > 0 and not _web_fee_credited:
        # The driver's share, only of money actually collected.
        from routers.trips import _credit_driver_cancellation_fee
        await _credit_driver_cancellation_fee(db, trip)
    from services.promotion_redemptions import settle_promotion_on_cancel
    await settle_promotion_on_cancel(db, trip, had_driver=had_driver)
    await db.commit()
    # "Último viaje" (2026-11-02): the driver goes offline with this trip.
    from services import chain_pause
    await chain_pause.apply_last_trip(db, trip.driver_id, trip.id)

    # Invalidate cache + SSE push to affected drivers
    try:
        from routers.dispatch import _pending_cache as _dispatch_pending_cache
        for drv_id in affected_driver_ids:
            _dispatch_pending_cache.pop(drv_id, None)
    except Exception:
        pass

    try:
        from services.event_bus import event_bus as _ev_bus
        for drv_id in affected_driver_ids:
            _safe_create_task(_ev_bus.push_driver_offer(drv_id, []))
        # Also push a trip_update so rider-tracking-style listeners notice
        _safe_create_task(_ev_bus.push_trip_update(trip.id, {
            "status": "cancelled",
            "cancel_reason": "rider_web_cancel",
            "cancelled_by": "rider",
        }))
    except Exception as _ev_err:
        logging.warning("[WebCancel] SSE broadcast failed for trip %d: %s", trip.id, _ev_err)

    # FCM push to each affected driver so the driver app banner/toast appears
    # even if they don't have an SSE session open.
    try:
        from services.fcm_service import _send_fcm_push_async
        if affected_driver_ids:
            drv_q = await db.execute(select(User).where(User.id.in_(list(affected_driver_ids))))
            for drv in drv_q.scalars().all():
                if not drv.fcm_token:
                    continue
                copy = _driver_cancel_copy(trip)
                _safe_create_task(_send_fcm_push_async(
                    drv.fcm_token,
                    title=copy["title"],
                    body=copy["body"],
                    data={
                        "type": "booking_cancelled",
                        "trip_id": str(trip.id),
                        "cancelled_by": "rider",
                    },
                    title_en=copy["title_en"],
                    body_en=copy["body_en"],
                    locale=user_lang(drv),
                ))
    except Exception as _fcm_err:
        logging.warning("[WebCancel] FCM fan-out failed for trip %d: %s", trip.id, _fcm_err)

    # Firestore sync so any mirroring listeners pick it up
    if _HAS_FIRESTORE and firestore_sync:
        try:
            firestore_sync.sync_trip_status(
                trip_id=trip.id,
                status="cancelled",
                cancel_reason="rider_web_cancel",
                cancelled_by="rider",
                payment_status=new_payment_status,
            )
        except Exception as _fs_err:
            logging.warning("[WebCancel] Firestore sync failed for trip %d: %s", trip.id, _fs_err)

    logging.info(
        "[WebCancel] trip=%d previous_status=%r driver=%s affected_drivers=%s refunded=%s",
        trip.id, previous_status, previous_driver_id, sorted(affected_driver_ids), refunded,
    )

    return {
        "ok": True,
        "status": "cancelled",
        "refunded": refunded,
        "payment_status": new_payment_status,
        "affected_drivers": len(affected_driver_ids),
        "cancellation_fee": _web_fee,
    }


@router.post("/bookings/web/{booking_id}/rate")
async def web_booking_rate(booking_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Rate the driver of a finished web booking — the guest counterpart of
    /trips/{id}/rate. Stars + optional comment only: a web guest has no saved
    card on file, so there is nothing to charge a tip against and we do not
    pretend otherwise."""
    _verify_web_origin(request)
    _web_key_check(request)
    body = await request.json()
    try:
        stars = int(body.get("stars"))
    except (TypeError, ValueError):
        raise HTTPException(400, "stars is required")
    if stars < 1 or stars > 5:
        raise HTTPException(400, "Stars must be 1-5")
    comment = str(body.get("comment") or "").strip()[:500]

    r = await db.execute(select(Trip).where(Trip.id == booking_id))
    trip = r.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Booking not found")
    if (trip.status or "").lower() not in ("completed", "cancelled", "canceled"):
        raise HTTPException(400, "Trip must be completed before rating")
    if not trip.driver_id:
        raise HTTPException(400, "Cannot rate - no driver on this trip")
    if not trip.rider_id:
        raise HTTPException(500, "Trip has no rider_id")

    # One rating per trip, same as the app endpoint.
    dup = await db.execute(
        select(Rating).where(Rating.trip_id == booking_id, Rating.from_user_id == trip.rider_id)
    )
    if dup.scalar_one_or_none():
        return {"status": "ok", "already": True}

    rating = Rating(
        trip_id=booking_id,
        from_user_id=trip.rider_id,
        to_user_id=trip.driver_id,
        stars=stars,
        comment=comment or None,
    )
    db.add(rating)
    await db.commit()

    # Recompute the driver's average so the next rider sees it immediately.
    try:
        avg_res = await db.execute(
            select(func.avg(Rating.stars)).where(Rating.to_user_id == trip.driver_id)
        )
        avg = avg_res.scalar()
        if avg is not None:
            drv = (await db.execute(select(User).where(User.id == trip.driver_id))).scalar_one_or_none()
            if drv:
                drv.average_rating = round(float(avg), 2)
                await db.commit()
    except Exception as _avg_err:
        logging.warning("[WebRate] average recompute failed for trip %d: %s", booking_id, _avg_err)

    logging.info("[WebRate] Trip %s rated %s stars from web", booking_id, stars)
    return {"status": "ok", "stars": stars}


# ── Tips from the website (2026-08-12) ─────────────────────────────────
#    The app tips off the rider's saved card (/trips/{id}/rate → tip_amount)
#    and credits 100% of it to the driver. A web rider may have no card on
#    file, so this endpoint has two doors:
#      1. saved card  → charged off_session right here, one tap, like the app
#      2. no card     → returns a PaymentIntent the browser confirms, and the
#                       page calls back with its id so we can verify and credit
#    Money is only credited once Stripe says the charge succeeded.

_WEB_TIP_MIN_CENTS = 100
_WEB_TIP_MAX_CENTS = 10000


async def _web_tip_credit(db, trip, amount_cents: int, intent_id: str):
    """100% of the tip goes to the driver — same split the app applies."""
    if trip.stripe_tip_payment_intent_id:
        logging.warning("[WebTip] Trip %s already credited (%s), skipping",
                        trip.id, trip.stripe_tip_payment_intent_id)
        return
    amt = round(amount_cents / 100.0, 2)
    trip.tip_amount = round((trip.tip_amount or 0.0) + amt, 2)
    trip.stripe_tip_payment_intent_id = intent_id
    if trip.driver_earnings:
        trip.driver_earnings = round(trip.driver_earnings + amt, 2)
    drv = (await db.execute(select(User).where(User.id == trip.driver_id))).scalar_one_or_none()
    if drv:
        drv.pending_balance = round((drv.pending_balance or 0.0) + amt, 2)
        drv.total_earnings = round((drv.total_earnings or 0.0) + amt, 2)
    # The web rating already inserted the Rating row; hang the tip on it so
    # the driver's history shows the same shape an app tip does.
    if trip.rider_id:
        rating = (await db.execute(select(Rating).where(
            Rating.trip_id == trip.id, Rating.from_user_id == trip.rider_id
        ))).scalar_one_or_none()
        if rating:
            rating.tip_amount = round((rating.tip_amount or 0.0) + amt, 2)
    await db.commit()
    logging.info("[WebTip] Trip %s: $%.2f credited to driver %s", trip.id, amt, trip.driver_id)

    try:
        from models.database import Notification
        db.add(Notification(
            user_id=trip.driver_id,
            title="New tip",
            body=f"Your rider left you a ${amt:.2f} tip!",
            notif_type="trip",
        ))
        await db.commit()
    except Exception as e:
        logging.warning("[WebTip] notification failed for trip %s: %s", trip.id, e)
    try:
        if drv and drv.fcm_token:
            _send_fcm_push(
                drv.fcm_token,
                title="Recibiste una propina 🎉",
                body=f"Tu pasajero te dejó una propina de ${amt:.2f}.",
                data={"type": "tip", "trip_id": str(trip.id)},
                title_en="You got a tip 🎉",
                body_en=f"Your rider left you a ${amt:.2f} tip.",
                locale=user_lang(drv),
            )
    except Exception as e:
        logging.warning("[WebTip] FCM failed for trip %s: %s", trip.id, e)


@router.post("/bookings/web/{booking_id}/tip")
async def web_booking_tip(booking_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Tip the driver of a finished web booking. Two-step for guests."""
    _verify_web_origin(request)
    _web_key_check(request)
    body = await request.json()
    try:
        cents = int(body.get("amount_cents"))
    except (TypeError, ValueError):
        raise HTTPException(400, "amount_cents is required")
    if cents < _WEB_TIP_MIN_CENTS or cents > _WEB_TIP_MAX_CENTS:
        raise HTTPException(400, "Tip must be between $1 and $100")

    trip = (await db.execute(select(Trip).where(Trip.id == booking_id))).scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Booking not found")
    if (trip.status or "").lower() not in ("completed", "ended"):
        raise HTTPException(409, "Trip must be completed before tipping")
    if not trip.driver_id:
        raise HTTPException(409, "Trip has no driver")
    if trip.stripe_tip_payment_intent_id or (trip.tip_amount or 0.0) > 0:
        raise HTTPException(409, "This trip was already tipped")
    if not _HAS_STRIPE or not _stripe_mod:
        raise HTTPException(503, "Stripe not configured")

    loop = asyncio.get_event_loop()

    # Door 2, second half: the browser already paid — verify with Stripe and credit.
    pi_id = str(body.get("payment_intent_id") or "").strip()
    if pi_id:
        try:
            pi = await asyncio.wait_for(
                loop.run_in_executor(None, lambda: _stripe_mod.PaymentIntent.retrieve(pi_id)),
                timeout=15.0,
            )
        except Exception as e:
            logging.error("[WebTip] retrieve %s failed: %s", pi_id, e)
            raise HTTPException(502, "Could not verify the tip payment")
        meta = pi.get("metadata") or {}
        if str(meta.get("trip_id")) != str(trip.id) or meta.get("type") != "tip":
            raise HTTPException(400, "That payment does not belong to this trip")
        if pi.get("status") != "succeeded":
            raise HTTPException(402, "Tip payment not completed")
        paid = int(pi.get("amount_received") or pi.get("amount") or 0)
        if paid < _WEB_TIP_MIN_CENTS:
            raise HTTPException(400, "Tip amount too small")
        await _web_tip_credit(db, trip, paid, pi_id)
        return {"status": "ok", "paid": True, "tip_cents": paid}

    # Door 1: rider with a session and a card on file → charge it off_session.
    user = None
    tok = str(body.get("user_token") or "").strip()
    if tok:
        try:
            payload = jwt.decode(tok, JWT_SECRET, algorithms=[JWT_ALGORITHM])
            uid = int(payload.get("sub") or 0)
            if uid:
                user = (await db.execute(
                    select(User).where(User.id == uid, User.role == "rider")
                )).scalar_one_or_none()
        except Exception as e:
            logging.warning("[WebTip] user_token decode failed: %s", e)
    if user and user.stripe_customer_id:
        pm = (await db.execute(
            select(RiderPaymentMethod).where(
                RiderPaymentMethod.user_id == user.id,
                RiderPaymentMethod.method_type.in_(
                    ("stripe_card", "apple_pay", "google_pay")),
                RiderPaymentMethod.stripe_pm_id.isnot(None),
            ).order_by(RiderPaymentMethod.is_default.desc())
        )).scalars().first()
        if pm:
            try:
                intent = await asyncio.wait_for(
                    loop.run_in_executor(None, lambda: _stripe_mod.PaymentIntent.create(
                        amount=cents,
                        currency="usd",
                        customer=user.stripe_customer_id,
                        payment_method=pm.stripe_pm_id,
                        confirm=True,
                        off_session=True,
                        automatic_payment_methods={"enabled": True, "allow_redirects": "never"},
                        description=f"Tip - Cruise trip {trip.id}",
                        metadata={"trip_id": str(trip.id), "type": "tip",
                                  "rider_id": str(user.id), "source": "web"},
                    )),
                    timeout=20.0,
                )
                if intent.status == "succeeded":
                    await _web_tip_credit(db, trip, cents, intent.id)
                    return {"status": "ok", "paid": True, "tip_cents": cents,
                            "card": pm.display_name}
                logging.warning("[WebTip] saved card ended in %s for trip %s",
                                intent.status, trip.id)
            except Exception as e:
                # Expired card, 3DS required, anything: fall through to the
                # browser flow instead of losing the tip.
                logging.warning("[WebTip] saved-card charge failed for trip %s: %s", trip.id, e)

    # Door 2, first half: no usable card on file — the browser pays.
    try:
        intent = await asyncio.wait_for(
            loop.run_in_executor(None, lambda: _stripe_mod.PaymentIntent.create(
                amount=cents,
                currency="usd",
                automatic_payment_methods={"enabled": True},
                description=f"Tip - Cruise trip {trip.id}",
                metadata={"trip_id": str(trip.id), "type": "tip", "source": "web"},
            )),
            timeout=20.0,
        )
    except Exception as e:
        logging.error("[WebTip] intent create failed for trip %s: %s", trip.id, e)
        raise HTTPException(502, "Could not start the tip payment")
    return {"status": "requires_payment", "client_secret": intent.client_secret,
            "payment_intent_id": intent.id, "tip_cents": cents}


# ── Rider ↔ driver handshake at the pickup (2026-08-12) ────────────────
#    The driver's screen sits on "Waiting for your rider" until the trip doc
#    carries rider_confirmed_pickup; only then does the Start Trip slider
#    unlock. In the app the rider writes that flag itself; a rider booking
#    from cruiseinride.com has no Firebase session, so its "I'm with my
#    driver" button lands here and we write the same flag on its behalf.

_WEB_RIDER_CONFIRM_STATUSES = (
    "accepted", "driver_assigned", "driver_en_route", "driver_enroute",
    "arrived", "arrived_at_pickup", "arrived_pickup", "driver_arrived",
)


@router.post("/bookings/web/{booking_id}/rider-confirmed")
async def web_booking_rider_confirmed(booking_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Rider confirms they are with the driver — unlocks the driver's Start Trip."""
    _verify_web_origin(request)
    _web_key_check(request)

    r = await db.execute(select(Trip).where(Trip.id == booking_id))
    trip = r.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Booking not found")
    raw = (trip.status or "").lower()
    # Already rolling: the driver started without waiting for us. Nothing to
    # unlock, and no reason to make the website show an error for it.
    if raw in ("in_trip", "on_trip", "in_progress", "trip_started", "rider_onboard"):
        return {"status": "ok", "already": True}
    if raw not in _WEB_RIDER_CONFIRM_STATUSES:
        raise HTTPException(409, f"Trip cannot be confirmed from status {trip.status}")
    if not trip.driver_id:
        raise HTTPException(409, "Trip has no driver yet")

    synced = False
    if _HAS_FIRESTORE and firestore_sync:
        try:
            synced = bool(firestore_sync.sync_rider_confirmed_pickup(trip.id))
        except Exception as e:
            logging.error("[WebRiderConfirm] Firestore sync failed for %s: %s", trip.id, e)

    # Push as well: the flag alone only shows if the driver has the trip screen
    # open. The banner is what gets them to look at the phone.
    try:
        drv = (await db.execute(select(User).where(User.id == trip.driver_id))).scalar_one_or_none()
        if drv and drv.fcm_token:
            _send_fcm_push(
                drv.fcm_token,
                title="Tu pasajero está contigo",
                body="El pasajero confirmó que está en el carro — puedes iniciar el viaje.",
                data={"type": "rider_confirmed_pickup", "trip_id": str(trip.id)},
                title_en="Your rider is with you",
                body_en="The rider confirmed they are in the car — you can start the trip.",
                locale=user_lang(drv),
            )
    except Exception as _fcm_err:
        logging.warning("[WebRiderConfirm] FCM failed for trip %d: %s", trip.id, _fcm_err)

    logging.info("[WebRiderConfirm] Trip %s: rider confirmed pickup from web (synced=%s)",
                 trip.id, synced)
    if not synced:
        # Without the Firestore write the driver never sees it — say so, so the
        # website can fall back to the chat message instead of lying to the rider.
        raise HTTPException(503, "Could not notify the driver")
    return {"status": "ok", "synced": True}


# ── Web route changes (2026-08-12): mirrors /trips/{id}/stops and
#    /trips/{id}/destination from routers/trips.py, but authenticated the
#    web way (origin + WEB_CHECKOUT_KEY) like the other /bookings/web/*.
#    The extra/new fare comes from the client's anchored math (same table
#    as the app: stop_pricing.dart) and is clamped to the same honest
#    bands the app endpoints enforce.

_WEB_ROUTE_CHANGE_STATUSES = ("accepted", "driver_en_route", "arrived", "in_trip")


async def _web_notify_driver_route_change(db, trip, title: str, body_text: str,
                                          title_en: str = None, body_en: str = None):
    """FCM to the driver — same banner the app's route-change endpoints send."""
    if not trip.driver_id:
        return
    try:
        drv = (await db.execute(select(User).where(User.id == trip.driver_id))).scalar_one_or_none()
        if drv and drv.fcm_token:
            _send_fcm_push(
                drv.fcm_token,
                title=title,
                body=body_text,
                data={"type": "route_change", "trip_id": str(trip.id)},
                title_en=title_en,
                body_en=body_en,
                locale=user_lang(drv),
            )
    except Exception as _fcm_err:
        logging.warning("[WebStops] FCM failed for trip %d: %s", trip.id, _fcm_err)


@router.post("/bookings/web/{booking_id}/stops")
async def web_booking_add_stop(booking_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Add ONE stop to a web-booked trip (one per trip, like the app)."""
    _verify_web_origin(request)
    _web_key_check(request)
    body = await request.json()
    try:
        lat = float(body.get("lat"))
        lng = float(body.get("lng"))
        extra = int(body.get("extra_cents"))
    except (TypeError, ValueError):
        raise HTTPException(400, "lat, lng and extra_cents are required")
    label = str(body.get("label") or "").strip()[:200]
    if not (-90.0 <= lat <= 90.0 and -180.0 <= lng <= 180.0):
        raise HTTPException(400, "Invalid coordinates")

    r = await db.execute(select(Trip).where(Trip.id == booking_id).with_for_update())
    trip = r.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Booking not found")
    if (trip.status or "") not in _WEB_ROUTE_CHANGE_STATUSES:
        raise HTTPException(409, f"Trip cannot add a stop from status {trip.status}")
    existing = []
    if trip.stops:
        try:
            existing = json.loads(trip.stops) or []
        except Exception:
            existing = []
    if existing:
        raise HTTPException(409, "Trip already has a stop (one per trip)")

    # Money band: floor at the $2.50 stop fee, cap at $200 of extra —
    # outside that the client math is broken, not the road.
    if extra < 250:
        extra = 250
    if extra > 20000:
        raise HTTPException(400, "Stop extra out of range")

    stop = {
        "lat": lat,
        "lng": lng,
        "label": label,
        "extra_cents": extra,
        "added_at": datetime.now(timezone.utc).isoformat(),
    }
    trip.stops = json.dumps([stop])
    trip.fare = round((trip.fare or 0.0) + extra / 100.0, 2)
    await db.commit()

    if _HAS_FIRESTORE and firestore_sync:
        try:
            firestore_sync.sync_trip_route_change(
                trip.id, stops=[stop], fare=trip.fare, change_type="stop_added")
        except Exception as e:
            logging.error("[WebStops] Firestore sync failed for %s: %s", trip.id, e)
    await _web_notify_driver_route_change(
        db, trip, "Nueva parada agregada",
        label or "El pasajero agregó una parada — abre Cruise",
        title_en="New stop added",
        body_en=label or "The rider added a stop — open Cruise")
    logging.info("[WebStops] Trip %s: stop added (+$%.2f) via web", trip.id, extra / 100.0)
    return {"status": "ok", "stops": [stop], "fare": trip.fare}


@router.post("/bookings/web/{booking_id}/destination")
async def web_booking_change_destination(booking_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Change the destination of a web-booked trip. The client sends the
    SIGNED fare delta in cents (negative when the new drop-off is closer)."""
    _verify_web_origin(request)
    _web_key_check(request)
    body = await request.json()
    try:
        lat = float(body.get("lat"))
        lng = float(body.get("lng"))
    except (TypeError, ValueError):
        raise HTTPException(400, "lat and lng are required")
    label = str(body.get("label") or "").strip()[:300]
    if not (-90.0 <= lat <= 90.0 and -180.0 <= lng <= 180.0):
        raise HTTPException(400, "Invalid coordinates")
    try:
        delta = int(body.get("extra_cents"))
    except (TypeError, ValueError):
        delta = None

    r = await db.execute(select(Trip).where(Trip.id == booking_id).with_for_update())
    trip = r.scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Booking not found")
    if (trip.status or "") not in _WEB_ROUTE_CHANGE_STATUSES:
        raise HTTPException(409, f"Trip cannot change destination from status {trip.status}")

    trip.dropoff_lat = lat
    trip.dropoff_lng = lng
    if label:
        trip.dropoff_address = label
    if delta is not None:
        # Same honest band every fare in this codebase lives in.
        if not (-20000 <= delta <= 20000):
            raise HTTPException(400, "Fare delta out of range")
        new_fare = round((trip.fare or 0.0) + delta / 100.0, 2)
        if not (3.0 <= new_fare <= 500.0):
            raise HTTPException(400, "Fare out of range")
        trip.fare = new_fare
    await db.commit()

    if _HAS_FIRESTORE and firestore_sync:
        try:
            firestore_sync.sync_trip_route_change(
                trip.id,
                dropoff={"lat": lat, "lng": lng, "label": trip.dropoff_address},
                fare=trip.fare,
                change_type="destination_changed")
        except Exception as e:
            logging.error("[WebStops] Firestore sync failed for %s: %s", trip.id, e)
    await _web_notify_driver_route_change(
        db, trip, "Destino cambiado",
        trip.dropoff_address or "El pasajero cambió el destino — abre Cruise",
        title_en="Destination changed",
        body_en=trip.dropoff_address or "The rider changed the destination — open Cruise")
    logging.info("[WebStops] Trip %s: destination changed via web", trip.id)
    return {"status": "ok", "dropoff_address": trip.dropoff_address, "fare": trip.fare}


# -------------------------------------------------------
#  WEB AUTH — Register / Login / Social (for Shopify widget)
#  Uses WEB_CHECKOUT_KEY instead of HMAC-based _verify_api_key
# -------------------------------------------------------

# ── Web OTP (login verification) ────────────────────────────────────────
# In-memory send throttles, same pattern as utils/security.py
# _check_password_reset_rate. Per-code guess attempts live on the DB row.
_WEB_OTP_TTL = 600               # 10 minutes, code and otp_token alike
_WEB_OTP_MAX_ATTEMPTS = 5        # wrong guesses before the code dies
_WEB_OTP_SEND_WINDOW = 900       # 15 min
_WEB_OTP_MAX_SENDS = 3           # per identifier per window
_WEB_OTP_IP_WINDOW = 3600        # 1 hour
_WEB_OTP_IP_MAX_SENDS = 10       # per IP per window
_web_otp_send_tracker: dict = {}  # identifier -> [monotonic timestamps]
_web_otp_ip_tracker: dict = {}    # ip -> [monotonic timestamps]


def _web_otp_rate_limited(identifier: str, ip: str) -> bool:
    """True if this send should be denied (3/identifier/15min + 10/IP/hour)."""
    now = time.monotonic()
    sends = [t for t in _web_otp_send_tracker.get(identifier, []) if now - t < _WEB_OTP_SEND_WINDOW]
    _web_otp_send_tracker[identifier] = sends
    ip_sends = [t for t in _web_otp_ip_tracker.get(ip, []) if now - t < _WEB_OTP_IP_WINDOW]
    _web_otp_ip_tracker[ip] = ip_sends
    return len(sends) >= _WEB_OTP_MAX_SENDS or len(ip_sends) >= _WEB_OTP_IP_MAX_SENDS


def _record_web_otp_send(identifier: str, ip: str):
    now = time.monotonic()
    _web_otp_send_tracker.setdefault(identifier, []).append(now)
    _web_otp_ip_tracker.setdefault(ip, []).append(now)


def _web_normalize_phone_e164(identifier: str) -> str:
    """+1XXXXXXXXXX — same normalization the mobile OTP flow uses."""
    digits = re.sub(r"\D", "", identifier)
    if digits.startswith("1") and len(digits) == 11:
        digits = digits[1:]
    return f"+1{digits}"


# Apple review account on the web (owner decision 2026-10-29, ONLY this
# account): the app logs the Apple demo number straight in (routers/auth.py
# phone_login); the web sent a real SMS, Twilio rejected the non-routable
# number with a 400, and no code ever came. Here: no SMS, any 6-digit code,
# RIDER role only. Every other number keeps the normal SMS check.
_WEB_REVIEW_OTP_SENTINEL = "apple_review"


def _web_is_apple_review_phone(identifier_e164: str) -> bool:
    # + the owner's test rider (2026-12-10, "igual que la de apple review").
    from routers.auth import APPLE_REVIEW_PHONE, TEST_RIDER_PHONE
    return identifier_e164 in (APPLE_REVIEW_PHONE, TEST_RIDER_PHONE)


def _web_mask_email(addr: str) -> str:
    """j•••h@gmail.com — enough to recognise, not enough to read out."""
    name, _, domain = addr.partition("@")
    if not domain:
        return addr
    if len(name) <= 2:
        return f"{name[:1]}•••@{domain}"
    return f"{name[0]}•••{name[-1]}@{domain}"


def _web_mask_phone(phone: str) -> str:
    """+1 (•••) •••-7890 — last four only, enough to recognise."""
    digits = re.sub(r"\D", "", phone)
    if len(digits) < 4:
        return "+1 (•••) •••-••••"
    return f"+1 (•••) •••-{digits[-4:]}"


def _web_otp_email_html(code: str) -> str:
    """Same template the mobile /auth/send-otp uses (routers/auth.py)."""
    return f"""<!DOCTYPE html>
<html lang="en">
<head><meta charset="UTF-8"/><meta name="viewport" content="width=device-width,initial-scale=1.0"/></head>
<body style="margin:0;padding:0;background-color:#f0f0f0;font-family:'Helvetica Neue',Arial,sans-serif">
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="background-color:#f0f0f0;padding:40px 0"><tr><td align="center">
<table role="presentation" width="600" cellpadding="0" cellspacing="0"><tr><td align="center" style="padding-bottom:24px">
<img src="https://raw.githubusercontent.com/josmash2021-cmd/cruiseapp.2/main/assets/images/cruise_logo_email.png" alt="CRUISE IN RIDE" width="72" style="display:block;margin:0 auto 14px;border-radius:18px"/>
<h1 style="margin:0;font-size:24px;font-weight:700;color:#d4a843;letter-spacing:2px">CRUISE IN RIDE</h1>
</td></tr></table>
<table role="presentation" width="600" cellpadding="0" cellspacing="0" style="background-color:#ffffff;border-radius:8px;overflow:hidden"><tr><td style="padding:48px 40px;text-align:center">
<h2 style="margin:0 0 8px;font-size:26px;font-weight:700;color:#1a1a2e">Verify your email address</h2>
<p style="margin:0 0 32px;font-size:16px;color:#6b6b6b">Use the code below, which expires in 10 minutes.</p>
<table role="presentation" cellpadding="0" cellspacing="0" style="margin:0 auto"><tr>
<td style="background-color:#f7f7f7;border:1px solid #e0e0e0;border-radius:8px;padding:20px 48px">
<span style="font-size:40px;font-weight:800;letter-spacing:12px;color:#1a1a2e">{code}</span>
</td></tr></table>
</td></tr></table>
<table role="presentation" width="600" cellpadding="0" cellspacing="0"><tr>
<td style="padding:24px 40px;text-align:center;background-color:#f7f7f7;border-radius:0 0 8px 8px">
<p style="margin:0;font-size:14px;color:#999999">If you didn't request this code, you can safely ignore this email.</p>
</td></tr><tr><td align="center" style="padding-top:24px">
<p style="margin:0;font-size:12px;color:#bbbbbb">&mdash; CRUISE IN RIDE</p>
</td></tr></table>
</td></tr></table>
</body></html>"""


def _web_verify_api_send(phone: str) -> bool:
    """Send a login code through Twilio Verify (2026-08-26).

    The direct Messages API from our own number is A2P-blocked — carriers
    answer 30034 and silently drop every code (proven against production).
    Twilio Verify sends through Twilio's own registered sender pool, the
    same service the mobile app uses, and it ARRIVES. Verify generates
    the code itself, so the OTP row only carries a mode marker.
    """
    try:
        creds = base64.b64encode(
            f"{TWILIO_ACCOUNT_SID}:{TWILIO_AUTH_TOKEN}".encode()).decode()
        url = f"https://verify.twilio.com/v2/Services/{TWILIO_SERVICE_SID}/Verifications"
        data = urllib.parse.urlencode({"To": phone, "Channel": "sms"}).encode()
        req = urllib.request.Request(url, data=data, headers={
            "Authorization": f"Basic {creds}",
            "Content-Type": "application/x-www-form-urlencoded",
        }, method="POST")
        with urllib.request.urlopen(req, timeout=15) as resp:
            return resp.status in (200, 201)
    except Exception as e:
        logging.warning("[WebOTP] Twilio Verify send error for %s: %s",
                        _web_mask_phone(phone), e)
        return False


@router.post("/auth/web/send-otp")
async def web_send_otp(request: Request, db: AsyncSession = Depends(get_db)):
    """Send a 6-digit login code by SMS or email for the web flow.

    Only the SHA-256 of the code is stored (TTL 10 min); previous live codes
    for the same identifier are deleted. The answer is always the same shape
    whether or not the identifier belongs to an account, so this endpoint
    cannot be used to enumerate users.
    """
    _verify_web_origin(request)
    _web_key_check(request)
    body = await request.json()
    identifier = (body.get("identifier") or "").strip()
    lang = (body.get("lang") or "es").strip().lower()
    if not identifier:
        raise HTTPException(400, "identifier required")

    # Normalise and pick the channel from the identifier shape.
    if "@" in identifier:
        channel = "email"
        identifier = identifier.lower()
        masked = _web_mask_email(identifier)
    else:
        channel = "sms"
        identifier = _web_normalize_phone_e164(identifier)
        masked = _web_mask_phone(identifier)

    client_ip = request.client.host if request.client else "unknown"
    if _web_otp_rate_limited(identifier, client_ip):
        raise HTTPException(429, "Too many attempts. Try again in a few minutes.")
    _record_web_otp_send(identifier, client_ip)

    review = channel == "sms" and _web_is_apple_review_phone(identifier)
    code = f"{secrets.randbelow(1000000):06d}"
    code_hash = (_WEB_REVIEW_OTP_SENTINEL if review
                 else hashlib.sha256(code.encode()).hexdigest())

    # One live code per identifier: wipe previous codes and stale tokens.
    await db.execute(
        OTPCode.__table__.delete().where(OTPCode.identifier == identifier)
    )
    db.add(OTPCode(
        identifier=identifier,
        channel=channel,
        code_hash=code_hash,
        expires_at=time.time() + _WEB_OTP_TTL,
    ))
    await db.commit()
    if review:
        logging.info("[WebOTP] Apple review number %s — no SMS, any code", masked)
        # no_code: the page skips the code screen and signs these test
        # accounts straight in, as the app does (owner 2026-12-25). Nothing
        # new is given away: any 6 digits already passed for them.
        return {"ok": True, "channel": channel, "masked": masked,
                "no_code": True}

    # Deliver. Both senders are blocking — run them off the event loop.
    # A delivery failure is logged but never leaked to the caller.
    try:
        loop = asyncio.get_event_loop()
        if channel == "email":
            sent = await loop.run_in_executor(None, lambda: _send_email(
                identifier,
                "CRUISE IN RIDE — Verification Code",
                _web_otp_email_html(code),
                template_params={"code": code},
            ))
        else:
            # Twilio Verify first (2026-08-26): the Messages API from our
            # own number is A2P-blocked (30034) — carriers silently drop
            # every code. Verify sends through Twilio's registered pool,
            # the same service the mobile app uses, and it ARRIVES. A
            # Verify failure degrades to the old direct-SMS path rather
            # than leaving the rider with no code at all.
            sent = False
            if TWILIO_SERVICE_SID and TWILIO_SERVICE_SID.startswith("VA"):
                sent = await loop.run_in_executor(
                    None, lambda: _web_verify_api_send(identifier))
                if sent:
                    # Verify generates the code — the row only marks the mode.
                    row = await db.execute(
                        select(OTPCode).where(OTPCode.identifier == identifier))
                    otp_row = row.scalars().first()
                    if otp_row is not None:
                        otp_row.code_hash = "twilio_verify"
                        await db.commit()
            if not sent:
                if lang.startswith("en"):
                    msg = f"Your CruiseInRide code is: {code}"
                else:
                    msg = f"Tu código CruiseInRide es: {code}"
                sent = await loop.run_in_executor(None, lambda: _send_sms(identifier, msg))
        if not sent:
            logging.warning("[WebOTP] %s delivery failed for %s", channel, masked)
    except Exception as e:
        logging.warning("[WebOTP] %s send error for %s: %s", channel, masked, e)

    logging.info("[WebOTP] Code sent via %s to %s (hash=%s)",
                 channel, masked, code_hash[:8])
    return {"ok": True, "channel": channel, "masked": masked}


@router.post("/auth/web/verify-otp")
async def web_verify_otp(request: Request, db: AsyncSession = Depends(get_db)):
    """Check a web login code. On success returns a single-use otp_token
    (TTL 10 min) that /auth/web/complete-login requires. Failures are
    generic and count against the row, which dies at 5 attempts."""
    _verify_web_origin(request)
    _web_key_check(request)
    body = await request.json()
    identifier = (body.get("identifier") or "").strip()
    code = (body.get("code") or "").strip()
    if not identifier or not code:
        raise HTTPException(400, "identifier and code required")

    if "@" in identifier:
        identifier = identifier.lower()
    else:
        identifier = _web_normalize_phone_e164(identifier)

    r = await db.execute(
        select(OTPCode).where(
            OTPCode.identifier == identifier,
            OTPCode.code_hash.isnot(None),
            OTPCode.expires_at > time.time(),
        ).order_by(OTPCode.created_at.desc())
    )
    row = r.scalars().first()
    if not row or row.attempts >= _WEB_OTP_MAX_ATTEMPTS:
        return {"ok": False}

    if row.code_hash == _WEB_REVIEW_OTP_SENTINEL:
        if not (code.isdigit() and len(code) == 6):
            row.attempts += 1
            await db.commit()
            return {"ok": False}
    elif row.code_hash == "twilio_verify":
        # The code lives in Twilio Verify, not in our hash — check it with
        # the same helper the mobile app uses.
        from routers.auth import _twilio_verify_check
        ok = await _twilio_verify_check(identifier, code)
        if not ok:
            row.attempts += 1
            await db.commit()
            logging.warning("[WebOTP] Invalid Verify code for %s (attempt %d/%d)",
                            identifier, row.attempts, _WEB_OTP_MAX_ATTEMPTS)
            return {"ok": False}
    elif row.code_hash != hashlib.sha256(code.encode()).hexdigest():
        row.attempts += 1
        await db.commit()
        logging.warning("[WebOTP] Invalid code for %s (attempt %d/%d)",
                        identifier, row.attempts, _WEB_OTP_MAX_ATTEMPTS)
        return {"ok": False}

    # Verified: replace the code row with a single-use otp_token row.
    otp_token = secrets.token_hex(32)
    await db.delete(row)
    db.add(OTPCode(
        identifier=identifier,
        channel=row.channel,
        code_hash=None,
        otp_token=otp_token,
        expires_at=time.time() + _WEB_OTP_TTL,
    ))
    await db.commit()
    logging.info("[WebOTP] Verified for %s, otp_token issued", identifier)

    # Post-OTP the caller has proven control of the identifier, so it's safe
    # to disclose whether the account still needs its first password —
    # app/social-created accounts go straight to "create your password"
    # instead of a password prompt they can't answer (user spec 2026-10-04).
    password_set = None
    if "@" in identifier:
        uq = await db.execute(
            select(User).where(func.lower(User.email) == identifier.lower()))
    else:
        from routers.auth import _phone_lookup_variants
        uq = await db.execute(
            select(User).where(User.phone.in_(_phone_lookup_variants(identifier))))
    u = uq.scalars().first()
    if u is not None:
        password_set = (u.auth_provider or "") not in ("phone", "google", "apple")
    from routers.auth import _otp_users_for_identifier, _otp_account_summaries
    users = await _otp_users_for_identifier(db, identifier)
    return {
        "ok": True,
        "otp_token": otp_token,
        "password_set": password_set,
        "accounts": _otp_account_summaries(users),
    }


@router.post("/auth/web/otp-login")
async def web_otp_login(request: Request, db: AsyncSession = Depends(get_db)):
    """Exchange a verified OTP for a role-specific web session, without a password."""
    _verify_web_origin(request)
    _web_key_check(request)
    body = await request.json()
    identifier = (body.get("identifier") or "").strip()
    otp_token = (body.get("otp_token") or "").strip()
    role = body.get("role") or ""
    if role not in ("rider", "driver"):
        raise HTTPException(400, "role must be rider or driver")
    if not identifier or not otp_token:
        raise HTTPException(400, "identifier and otp_token required")
    if "@" in identifier:
        identifier = identifier.lower()
    else:
        identifier = _web_normalize_phone_e164(identifier)

    if ("@" not in identifier and role != "rider"
            and _web_is_apple_review_phone(identifier)):
        raise HTTPException(403, "Review account is rider-only")
    from routers.auth import _otp_users_for_identifier, _consume_otp_proof
    users = await _otp_users_for_identifier(db, identifier, include_inactive=True)
    user = next((u for u in users if u.role == role), None)
    if user is None:
        raise HTTPException(404, "Account not found")
    if not (user.first_name or "").strip():
        raise HTTPException(409, "registration_required")
    if user.status in ("deleted", "pending_deletion"):
        raise HTTPException(403, "Account has been deleted")
    if user.status == "blocked":
        raise HTTPException(403, "Account blocked")
    if not await _consume_otp_proof(db, identifier, otp_token):
        raise HTTPException(401, "otp_required")

    token = _create_token(user.id, role=user.role, status=user.status or "active")
    refresh = _create_refresh_token(user.id)
    return {
        "ok": True,
        "access_token": token,
        "refresh_token": refresh,
        "token_type": "bearer",
        "user": _user_dict(user),
        "is_new_user": False,
    }


@router.post("/auth/web/check-exists")
async def web_check_exists(request: Request, db: AsyncSession = Depends(get_db)):
    """Check if email or phone already exists (web-safe, no HMAC needed)."""
    _verify_web_origin(request)
    _web_key_check(request)
    body = await request.json()
    identifier = (body.get("identifier") or "").strip().lower()
    role = body.get("role", "rider")
    if not identifier:
        raise HTTPException(400, "identifier required")
    # Sin filtro de rol: la web es multi-rol (la tienda es de drivers y el
    # resto del sitio de riders) y quien entra por /auth a secas no declara
    # rol — con el filtro, un driver existente caía al registro como si la
    # cuenta no existiera. El rol pedido solo ordena la preferencia.
    base = select(User).where(User.status.notin_(["deleted", "pending_deletion"]))
    if "@" in identifier:
        base = base.where(func.lower(User.email) == identifier)
    else:
        base = base.where(User.phone == identifier)
    r = await db.execute(base)
    candidates = r.scalars().all()
    user = next((u for u in candidates if u.role == role), candidates[0] if candidates else None)
    # first_name solo cuando la cuenta existe: la web lo usa para el saludo
    # "Bienvenido de nuevo, <nombre>" en vez de derivarlo del correo.
    return {"exists": user is not None, "first_name": (user.first_name or "") if user else ""}


# -------------------------------------------------------
#  WEB PAYMENT METHODS — list / add card from cruiseinride.com
#  JWT-authenticated (the rider's vr_at token), no HMAC. The mobile
#  equivalents (/riders/payment-methods, /payments/setup-intent,
#  /users/me/payment-methods/sync) all hang off _verify_api_key, whose
#  X-Timestamp/X-Nonce/X-Signature triple the browser cannot produce.
# -------------------------------------------------------

async def _web_jwt_user(request: Request, db: AsyncSession) -> User:
    """Resolve the signed-in rider for /auth/web/* endpoints that act on an
    account: origin check + the user JWT (not the web checkout key)."""
    _verify_web_origin(request)
    auth = request.headers.get("authorization", "")
    if not auth.startswith("Bearer "):
        raise HTTPException(401, "Unauthorized")
    token = auth.split(" ", 1)[1]
    try:
        payload = jwt.decode(token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
        user_id = int(payload.get("sub", 0))
        jti = payload.get("jti", "")
    except (jwt.InvalidTokenError, ValueError):
        raise HTTPException(401, "Invalid or expired token")
    if not user_id:
        raise HTTPException(401, "Invalid token")
    if jti:
        from utils.security import _is_jti_revoked_memory
        if _is_jti_revoked_memory(jti):
            raise HTTPException(401, "Invalid or expired token")
        from models.database import RevokedToken
        revoked = await db.execute(select(RevokedToken).where(RevokedToken.jti == jti))
        if revoked.scalar_one_or_none() is not None:
            raise HTTPException(401, "Invalid or expired token")
    try:
        r = await db.execute(select(User).where(User.id == user_id))
        user = r.scalar_one_or_none()
    except Exception as _col_err:
        # Same schema-drift guard as _get_current_user in utils/security.py:
        # prod has lagged the User model before, and without this every
        # /auth/web/* endpoint 500s on a valid token while the app survives
        # on its raw-SQL fallback. A transient User reads None for unset
        # attributes, which downstream code already tolerates.
        _err_str = str(_col_err).lower()
        if not ("column" in _err_str or "does not exist" in _err_str):
            raise
        logging.warning("[web-auth] ORM user query failed (%s) — raw SQL fallback", _col_err)
        # Postgres aborts the whole transaction on a failed statement; without
        # this rollback the fallback SELECT dies with InFailedSqlTransaction.
        try:
            await db.rollback()
        except Exception:
            pass
        user = None
        for _cols in (
            "id, email, phone, first_name, last_name, role, status, stripe_customer_id, active_session_id",
            "id, email, role, status, active_session_id",
        ):
            try:
                _raw = await db.execute(
                    text(f"SELECT {_cols} FROM users WHERE id = :uid"), {"uid": user_id}
                )
                row = _raw.fetchone()
            except Exception:
                continue
            if not row:
                break  # user genuinely gone
            user = User(id=row.id, email=row.email, role=row.role, status=row.status)
            for _attr in ("phone", "first_name", "last_name", "stripe_customer_id", "active_session_id"):
                setattr(user, _attr, getattr(row, _attr, None))
            setattr(user, "fcm_token", None)
            break
    if not user:
        raise HTTPException(404, "User not found")
    from utils.security import account_revocation_reason
    reason = await account_revocation_reason(db, user, payload)
    if reason:
        raise HTTPException(403, reason)
    return user


@router.post("/auth/web/logout")
async def web_logout(request: Request, db: AsyncSession = Depends(get_db)):
    """Revoke the current web JWT before switching accounts."""
    user = await _web_jwt_user(request, db)
    auth = request.headers.get("authorization", "")
    token = auth.split(" ", 1)[1]
    try:
        payload = jwt.decode(token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
        jti = payload.get("jti", "")
        exp = payload.get("exp", 0)
        if jti:
            from utils.security import revoke_token
            await revoke_token(jti, user.id, float(exp))
    except Exception:
        pass
    try:
        user.fcm_token = None
        await db.commit()
    except Exception:
        pass
    return {"ok": True}


@router.get("/auth/web/active-trip")
async def web_active_trip(request: Request, db: AsyncSession = Depends(get_db)):
    """The signed-in rider's most recent live trip, serialised exactly like
    GET /bookings/web/{id}/status so the web tracker can resume mid-ride.
    Returns {"active": false} when there is nothing in flight."""
    user = await _web_jwt_user(request, db)
    # Same "live" vocabulary as GET /trips/active in routers/trips.py —
    # completed/cancelled/no_show states are excluded by construction.
    from routers.trips import _ACTIVE_TRIP_STATUSES
    r = await db.execute(
        select(Trip)
        .where(and_(Trip.rider_id == user.id, Trip.status.in_(_ACTIVE_TRIP_STATUSES)))
        .order_by(Trip.id.desc())
        .limit(1)
    )
    trip = r.scalar_one_or_none()
    if not trip:
        # Fallback for web bookings created before rider-attribution: they
        # hang off the shared web@cruiseinride.com system user, so match on
        # the guest fields instead (guest_email, or the last 10 digits of
        # guest_phone inside the stored phone string).
        conditions = []
        user_email = (user.email or "").strip().lower()
        if user_email:
            conditions.append(func.lower(Trip.guest_email) == user_email)
        phone_digits = re.sub(r"\D", "", user.phone or "")[-10:]
        if len(phone_digits) >= 7:
            conditions.append(Trip.guest_phone.contains(phone_digits))
        if conditions:
            r = await db.execute(
                select(Trip)
                .where(and_(or_(*conditions), Trip.status.in_(_ACTIVE_TRIP_STATUSES)))
                .order_by(Trip.id.desc())
                .limit(1)
            )
            trip = r.scalar_one_or_none()
    if not trip:
        return {"active": False}
    payload = await _web_trip_status_payload(trip, db)
    payload.setdefault("booking_id", trip.id)
    return {"active": True, "trip": payload}


# ── Web support chat (JWT web, misma tabla SupportChat/SupportMessage que la app) ──

@router.post("/auth/web/support/chat")
async def web_support_chat(request: Request, db: AsyncSession = Depends(get_db)):
    """Create or return the signed-in rider's open support chat. Same
    create/reuse logic as POST /support/chats (fresh after 6h idle, bot
    welcome message), shared via routers.support._get_or_create_support_chat."""
    from routers.support import _get_or_create_support_chat
    user = await _web_jwt_user(request, db)
    # idioma inicial desde la página (es/en); luego el bot sigue el idioma
    # de cada mensaje del cliente automáticamente
    try:
        body = await request.json()
    except Exception:
        body = {}
    locale = (body.get("locale") or "en").strip()[:5]
    chat = await _get_or_create_support_chat(user, db, locale=locale)
    return {"chat_id": chat["id"]}


@router.get("/auth/web/support/chat/{chat_id}/messages")
async def web_support_messages(chat_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Poll the rider's own support chat. Same ordering and created_at
    (isoformat) as GET /support/chats/{id}/messages in routers/support.py."""
    user = await _web_jwt_user(request, db)
    chat_r = await db.execute(select(SupportChat).where(SupportChat.id == chat_id))
    chat = chat_r.scalar_one_or_none()
    if not chat or chat.user_id != user.id:
        raise HTTPException(404, "Chat not found")
    r = await db.execute(
        select(SupportMessage).where(SupportMessage.chat_id == chat_id)
        .order_by(SupportMessage.created_at.asc())
    )
    messages = r.scalars().all()
    _flipped = []
    for m in messages:
        if m.sender_id != user.id and not m.is_read:
            m.is_read = True
            _flipped.append(m.id)
    await db.commit()
    # Read receipts: the panel's blue ✓✓ read the Firestore mirror, not SQL.
    # The app's GET mirrors its flips; this one didn't, so every message a
    # web rider read stayed grey in the panel (2026-11-15, chat 247).
    if _flipped:
        from routers import support as _support
        if _support._HAS_FIRESTORE:
            try:
                _support.firestore_sync.mark_support_messages_read(chat_id, _flipped)
            except Exception as e:
                logging.warning("[web-support] mirror read-mark failed: %s", e)
    from routers.support import _ATTACH_PREFIX, support_attachment_key
    from services import support_meta
    from services.storage import get_signed_url
    voices = await support_meta.voices(db, [
        m.id for m in messages if support_meta.is_audio_key(m.message or "")])
    out_messages = []
    for m in messages:
        d = {
            "id": m.id,
            "sender_role": m.sender_role,
            "message": m.message,
            "created_at": m.created_at.isoformat() if m.created_at else None,
            "attachment_url": None,
            "attachment_type": None,
        }
        # Attachments ride in the message text as "||ATT||<s3 key>" (see
        # routers/support.py). Swap the stored key for a fresh signed URL —
        # never expose the raw key to the browser.
        raw = m.message or ""
        if raw.startswith(_ATTACH_PREFIX):
            d["message"] = ""
            key = support_attachment_key(chat_id, raw[len(_ATTACH_PREFIX):])
            if key is not None:
                ext = key.rsplit(".", 1)[-1].lower() if "." in key else ""
                d["attachment_type"] = ("image" if ext in ("jpg", "jpeg", "png", "webp", "heic")
                                        else "audio" if m.id in voices or support_meta.is_audio_key(key)
                                        else "pdf")
                if m.id in voices:
                    d["voice"] = {"duration": voices[m.id].get("duration"),
                                  "transcript": voices[m.id].get("transcript") or ""}
                try:
                    d["attachment_url"] = await get_signed_url(key)
                except Exception as e:
                    logging.warning("[web-support] presign failed for %s: %s", key, e)
        out_messages.append(d)
    return {
        "messages": out_messages,
        "bot_phase": chat.bot_phase or "welcome",
    }


@router.post("/auth/web/support/chat/{chat_id}/messages")
async def web_support_send(chat_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Send a rider message from the browser. Same rate limit (10/min per
    user) and same bot-reply trigger as POST /support/chats/{id}/messages."""
    from routers import support as _support
    user = await _web_jwt_user(request, db)

    # Rate limit: max 60 messages per minute per user (shared bucket with the app)
    _now = time.monotonic()
    _uid_key = f"support_msg_{user.id}"
    _msg_timestamps = _support._support_msg_rate.get(_uid_key, [])
    _msg_timestamps = [t for t in _msg_timestamps if _now - t < 60]
    if len(_msg_timestamps) >= 60:
        raise HTTPException(429, "Too many messages. Please wait a moment.")
    _msg_timestamps.append(_now)
    _support._support_msg_rate[_uid_key] = _msg_timestamps

    body = await request.json()
    msg_text = (body.get("message") or "").strip()
    if not msg_text:
        raise HTTPException(400, "Message cannot be empty")
    if len(msg_text) > 1000:
        raise HTTPException(400, "Message too long (max 1000 characters)")
    if _support._ATTACH_PREFIX in msg_text:
        raise HTTPException(400, "Attachment marker is reserved")

    chat_r = await db.execute(select(SupportChat).where(SupportChat.id == chat_id))
    chat = chat_r.scalar_one_or_none()
    if not chat or chat.user_id != user.id:
        raise HTTPException(404, "Chat not found")

    msg = SupportMessage(chat_id=chat_id, sender_id=user.id, sender_role="rider", message=msg_text)
    db.add(msg)
    chat.updated_at = datetime.now(timezone.utc)
    chat.last_user_message_at = datetime.now(timezone.utc)
    await db.commit()
    await db.refresh(msg)

    # Cancel any existing inactivity task for this chat
    old_task = _support._inactivity_tasks.pop(chat_id, None)
    if old_task and not old_task.done():
        old_task.cancel()

    # Sync to Firestore + notify dispatch, like the app endpoint does
    user_full = f"{user.first_name} {user.last_name}".strip()
    if _support._HAS_FIRESTORE:
        try:
            _support.firestore_sync.sync_support_message(chat_id, msg.id, user.id,
                                                          user_full, "rider", msg_text)
            _support.firestore_sync.sync_dispatch_notification(
                chat_id, user_full, "new_message",
                f"{user_full}: {msg_text[:100]}"
            )
        except Exception as e:
            logging.error("Firestore web support msg sync failed: %s", e)

    # AI bot reply (24/7) unless real dispatch took over the chat. Same
    # debounce as the app (2026-12-14): the reply still waiting for the
    # person to finish is superseded, and the new one is anchored to this
    # message, so the whole turn gets ONE answer (before, every web message
    # started its own unanchored reply and each one was answered apart).
    bot_phase_snapshot = chat.bot_phase
    if bot_phase_snapshot != "dispatch_takeover":
        _old = _support._reply_tasks.pop(chat_id, None)
        if _old is not None and not _old.done():
            _old.cancel()
        _support._reply_task_started[chat_id] = time.monotonic()
        _support._reply_tasks[chat_id] = _safe_create_task(_support._background_bot_reply(
            chat_id, msg_text, user.first_name or "Cliente", bot_phase_snapshot,
            anchor_msg_id=msg.id))

    # Start inactivity timer
    _support._inactivity_tasks[chat_id] = _safe_create_task(_support._check_chat_inactivity(chat_id))

    return {"ok": True}


@router.post("/auth/web/support/chat/{chat_id}/end")
async def web_support_end(chat_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """Close the rider's own support chat from the browser. Same owner check
    and side effects as PATCH /support/chats/{id}/close-user in
    routers/support.py. Idempotent: an already-closed chat returns ok too,
    and POST /auth/web/support/chat will open a fresh one afterwards
    (_get_or_create_support_chat only reuses chats with status == "open")."""
    from routers import support as _support
    user = await _web_jwt_user(request, db)
    chat_r = await db.execute(select(SupportChat).where(SupportChat.id == chat_id))
    chat = chat_r.scalar_one_or_none()
    if not chat or chat.user_id != user.id:
        raise HTTPException(404, "Chat not found")
    if chat.status != "closed":
        chat.status = "closed"
        chat.updated_at = datetime.now(timezone.utc)
        await db.commit()

        # Cancel any pending inactivity task
        task = _support._inactivity_tasks.pop(chat_id, None)
        if task and not task.done():
            task.cancel()

        if _support._HAS_FIRESTORE:
            try:
                _support.firestore_sync.sync_support_chat(
                    chat.id, chat.user_id,
                    user.first_name, user.last_name,
                    getattr(user, "photo_url", None), user.role,
                    chat.subject, "closed",
                )
            except Exception as e:
                logging.error("Firestore web close chat sync failed: %s", e)

        # Agent 2 (Follow-up): schedule satisfaction check 24h from now
        _chat_lang = getattr(chat, "locale", "en") or "en"
        _safe_create_task(_support._followup_task(chat_id, user.id, _chat_lang))

    return {"ok": True}


@router.post("/auth/web/support/chat/{chat_id}/attachments")
async def web_support_attachment(chat_id: int, request: Request, file: UploadFile = File(...), db: AsyncSession = Depends(get_db)):
    """Attach a photo or PDF to the rider's own support chat from the
    browser. Stores the SupportMessage EXACTLY like
    POST /support/chats/{id}/attachments in routers/support.py (message =
    "||ATT||<s3 key>"), so dispatch and the app render it identically. Type
    and size are enforced inside upload_file, which sniffs magic bytes."""
    from routers import support as _support
    from services.storage import upload_file
    user = await _web_jwt_user(request, db)
    chat_r = await db.execute(select(SupportChat).where(SupportChat.id == chat_id))
    chat = chat_r.scalar_one_or_none()
    if not chat or chat.user_id != user.id:
        raise HTTPException(404, "Chat not found")

    data = await file.read()
    if not data:
        raise HTTPException(400, "Empty file")

    try:
        result = await upload_file(
            data,
            folder=f"support/{chat_id}",
            content_type=file.content_type or "application/octet-stream",
        )
    except ValueError as e:
        raise HTTPException(400, str(e))
    except RuntimeError as e:
        raise HTTPException(503, str(e))

    stored_key = _support.support_attachment_key(chat_id, result.get("key"))
    if stored_key is None:
        raise HTTPException(500, "Attachment storage returned an invalid key")
    row = SupportMessage(
        chat_id=chat_id,
        sender_id=user.id,
        sender_role="rider",
        message=f"{_support._ATTACH_PREFIX}{stored_key}",
    )
    db.add(row)
    chat.updated_at = datetime.now(timezone.utc)
    chat.last_user_message_at = datetime.now(timezone.utc)
    await db.commit()
    await db.refresh(row)

    if _support._HAS_FIRESTORE:
        try:
            _support.firestore_sync.sync_support_message(
                chat_id, row.id, user.id,
                f"{user.first_name or ''}".strip(),
                row.sender_role, row.message,
            )
        except Exception as e:
            logging.warning("[web-support] attachment sync failed for %s: %s", chat_id, e)

    return {"ok": True}


@router.get("/auth/web/payment-methods")
async def web_list_payment_methods(request: Request, db: AsyncSession = Depends(get_db)):
    """Saved payment methods for the signed-in rider. Card details
    (brand/last4/exp) come from Stripe by customer, so cards saved from the
    app and from the web both show up with the same data."""
    user = await _web_jwt_user(request, db)
    r = await db.execute(
        select(RiderPaymentMethod).where(RiderPaymentMethod.user_id == user.id)
        .order_by(RiderPaymentMethod.is_default.desc(), RiderPaymentMethod.created_at.desc())
    )
    rows = r.scalars().all()
    default_ids = {m.stripe_pm_id for m in rows if m.is_default}
    stripe_cards = []
    if _HAS_STRIPE and user.stripe_customer_id:
        try:
            listing = _stripe_mod.PaymentMethod.list(
                customer=user.stripe_customer_id, type="card", limit=20
            )
            stripe_cards = list(getattr(listing, "data", []) or [])
        except Exception as e:
            logging.warning("[/auth/web/payment-methods] Stripe list failed for %s: %s", user.id, e)
    out, seen = [], set()
    for pm in stripe_cards:
        card = getattr(pm, "card", None)
        out.append({
            "stripe_pm_id": pm.id,
            "method_type": "stripe_card",
            "brand": getattr(card, "brand", None),
            "last4": getattr(card, "last4", None),
            "exp_month": getattr(card, "exp_month", None),
            "exp_year": getattr(card, "exp_year", None),
            "is_default": pm.id in default_ids,
        })
        seen.add(pm.id)
    for m in rows:
        if m.stripe_pm_id in seen:
            continue
        out.append({
            "stripe_pm_id": m.stripe_pm_id,
            "method_type": m.method_type,
            "display_name": m.display_name,
            "brand": None, "last4": None, "exp_month": None, "exp_year": None,
            "is_default": m.is_default,
        })
    return out


@router.post("/auth/web/payments/setup-intent")
async def web_create_setup_intent(request: Request, db: AsyncSession = Depends(get_db)):
    """SetupIntent so the website can save a card (or US bank account when
    the Stripe account has it enabled) for off-session charging."""
    user = await _web_jwt_user(request, db)
    if not _HAS_STRIPE:
        raise HTTPException(503, "Stripe not configured")
    customer_id = await _get_or_create_stripe_customer(user, db)
    if not customer_id:
        raise HTTPException(500, "Could not initialise payment customer")
    last_err = None
    for types in (["card", "us_bank_account"], ["card"]):
        try:
            intent = _stripe_mod.SetupIntent.create(
                customer=customer_id,
                usage="off_session",
                payment_method_types=types,
                metadata={"user_id": str(user.id), "source": "web"},
            )
            return {"client_secret": intent.client_secret, "customer_id": customer_id}
        except _stripe_mod.error.StripeError as e:
            # us_bank_account may not be enabled on the account — retry card-only
            last_err = e
            continue
    raise HTTPException(400, str(getattr(last_err, "user_message", None) or last_err))


@router.post("/auth/web/payment-methods/sync")
async def web_sync_payment_method(request: Request, db: AsyncSession = Depends(get_db)):
    """Persist a Stripe PaymentMethod the browser just confirmed, mirroring
    POST /users/me/payment-methods/sync so web-added cards appear in the app.
    Verifies the PM hangs off this rider's Stripe customer before saving."""
    user = await _web_jwt_user(request, db)
    try:
        body = await request.json()
    except Exception:
        raise HTTPException(400, "Invalid JSON body")
    if not isinstance(body, dict):
        raise HTTPException(400, "Body must be an object")
    pm_id = (body.get("stripe_pm_id") or "").strip()
    if not pm_id:
        raise HTTPException(400, "stripe_pm_id is required")
    display_name = (body.get("display_name") or "Card").strip()[:60] or "Card"
    set_default = bool(body.get("set_default"))
    if _HAS_STRIPE:
        try:
            pm = _stripe_mod.PaymentMethod.retrieve(pm_id)
            pm_customer = getattr(pm, "customer", None)
            if pm_customer and user.stripe_customer_id and pm_customer != user.stripe_customer_id:
                raise HTTPException(403, "Payment method belongs to another customer")
        except HTTPException:
            raise
        except Exception as e:
            logging.warning("[/auth/web/payment-methods/sync] PM retrieve failed: %s", e)
    existing_r = await db.execute(
        select(RiderPaymentMethod).where(
            RiderPaymentMethod.user_id == user.id,
            RiderPaymentMethod.stripe_pm_id == pm_id,
        )
    )
    existing = existing_r.scalar_one_or_none()
    if existing:
        return {"status": "already_exists", "method_id": existing.id}
    if set_default:
        await db.execute(
            text("UPDATE rider_payment_methods SET is_default = FALSE WHERE user_id = :uid"),
            {"uid": user.id},
        )
    method = RiderPaymentMethod(
        user_id=user.id,
        method_type=(body.get("method_type") or "stripe_card"),
        display_name=display_name,
        stripe_pm_id=pm_id,
        is_default=set_default,
    )
    db.add(method)
    await db.commit()
    await db.refresh(method)
    return {"status": "created", "method_id": method.id}


@router.post("/auth/web/register")
async def web_register(request: Request, db: AsyncSession = Depends(get_db)):
    """Register a verified Rider or Driver from the website."""
    _verify_web_origin(request)
    _web_key_check(request)
    body = await request.json()
    first_name = (body.get("first_name") or "").strip()
    last_name = (body.get("last_name") or "").strip()
    email = (body.get("email") or "").strip().lower() or None
    phone = (body.get("phone") or "").strip() or None
    password = body.get("password", "")
    role = body.get("role") or "rider"
    otp_token = (body.get("otp_token") or "").strip()

    if role not in ("rider", "driver"):
        raise HTTPException(400, "role must be rider or driver")
    if not first_name or not last_name:
        raise HTTPException(400, "first_name and last_name required")
    if not email and not phone:
        raise HTTPException(400, "email or phone required")
    if len(password) < 8:
        raise HTTPException(400, "Password must be at least 8 characters")

    from utils.helpers import validate_driver_minimum_age, validate_rider_minimum_age
    dob = None
    dob_raw = (body.get("date_of_birth") or "").strip()
    try:
        if role == "driver":
            dob = validate_driver_minimum_age(dob_raw)
        elif dob_raw:
            dob = validate_rider_minimum_age(dob_raw)
    except ValueError as e:
        raise HTTPException(400, str(e))

    if phone:
        phone = _web_normalize_phone_e164(phone) or phone
    identifier = email or phone
    from routers.auth import _consume_otp_proof
    if not otp_token or not await _consume_otp_proof(db, identifier, otp_token):
        raise HTTPException(401, "otp_required")

    if email:
        r = await db.execute(select(User).where(func.lower(User.email) == email, User.role == role))
        existing = r.scalar_one_or_none()
        if existing:
            if existing.status in ("deleted", "pending_deletion") or not (existing.first_name or "").strip():
                existing.first_name = first_name
                existing.last_name = last_name
                existing.password_hash = pwd.hash(password)
                existing.status = "active"
                existing.deletion_requested_at = None
                if dob is not None:
                    existing.date_of_birth = dob
                await db.commit()
                await db.refresh(existing)
                token = _create_token(existing.id, role=existing.role, status="active")
                refresh = _create_refresh_token(existing.id)
                return {"access_token": token, "refresh_token": refresh, "token_type": "bearer", "user": _user_dict(existing)}
            raise HTTPException(409, "Email already registered")

    if phone:
        r = await db.execute(select(User).where(User.phone == phone, User.role == role))
        existing = r.scalar_one_or_none()
        if existing:
            if existing.status in ("deleted", "pending_deletion") or not (existing.first_name or "").strip():
                existing.first_name = first_name
                existing.last_name = last_name
                existing.password_hash = pwd.hash(password)
                existing.status = "active"
                existing.deletion_requested_at = None
                if dob is not None:
                    existing.date_of_birth = dob
                await db.commit()
                await db.refresh(existing)
                token = _create_token(existing.id, role=existing.role, status="active")
                refresh = _create_refresh_token(existing.id)
                return {"access_token": token, "refresh_token": refresh, "token_type": "bearer", "user": _user_dict(existing)}
            raise HTTPException(409, "Phone already registered")

    user = User(
        first_name=first_name, last_name=last_name,
        email=email, phone=phone,
        password_hash=pwd.hash(password),
        role=role,
        date_of_birth=dob,
        registration_source="web",
    )
    db.add(user)
    try:
        await db.flush()
        from services.web_signup_promotion import grant_web_signup_promotion
        await grant_web_signup_promotion(db, user)
        await db.commit()
        await db.refresh(user)
    except IntegrityError:
        await db.rollback()
        raise HTTPException(409, "Email or phone already registered")
    except HTTPException:
        await db.rollback()
        raise
    except Exception as _signup_err:
        await db.rollback()
        logging.error("[WebAuth] Registration aborted — welcome promotion failed: %s", _signup_err)
        raise HTTPException(500, "Could not complete registration")

    # Handle profile photo upload (base64 data URL from wizard)
    photo_data = body.get("photo_data") or ""
    if photo_data and photo_data.startswith("data:image"):
        try:
            # Parse "data:image/jpeg;base64,XXXX" format
            header, b64 = photo_data.split(",", 1)
            if len(b64) > 4 * 1024 * 1024:
                logging.warning("[WebAuth] Photo data too large for user %d", user.id)
            else:
                photo_bytes = base64.b64decode(b64, validate=True)
                if len(photo_bytes) <= 3 * 1024 * 1024:
                    if photo_bytes[:2] == b'\xff\xd8':
                        ext, content_type = "jpg", "image/jpeg"
                    elif photo_bytes[:8] == b'\x89PNG\r\n\x1a\n':
                        ext, content_type = "png", "image/png"
                    else:
                        ext, content_type = None, None

                    if ext and _HAS_FIRESTORE and firestore_sync:
                        storage_path = f"photos/user_{user.id}/profile.{ext}"
                        firebase_url = firestore_sync.upload_to_firebase_storage(
                            data=photo_bytes, path=storage_path, content_type=content_type
                        )
                        if firebase_url:
                            user.photo_url = firebase_url
                            await db.commit()
                            await db.refresh(user)
                            logging.info("[WebAuth] Photo uploaded for user %d: %s", user.id, firebase_url)
        except Exception as _photo_err:
            logging.warning("[WebAuth] Photo upload failed for user %d: %s", user.id, _photo_err)

    try:
        from routers.referrals import _ensure_referral_code
        await _ensure_referral_code(user, db)
        if role == "driver":
            from routers.driver_referrals import _ensure_driver_code
            await _ensure_driver_code(user, db)
    except Exception as e:
        logging.warning("[WebAuth] referral code mint failed for %s: %s", user.id, e)
    try:
        await db.refresh(user)
    except Exception:
        pass

    if _HAS_FIRESTORE and firestore_sync:
        try:
            if role == "driver":
                firestore_sync.sync_driver(
                    user_id=user.id,
                    first_name=user.first_name,
                    last_name=user.last_name,
                    phone=user.phone or "",
                    email=user.email,
                    photo_url=user.photo_url,
                    is_online=False,
                    created_at=user.created_at,
                    is_verified=False,
                )
            else:
                firestore_sync.sync_client(
                    user_id=user.id,
                    first_name=user.first_name,
                    last_name=user.last_name,
                    phone=user.phone or "",
                    email=user.email,
                    photo_url=user.photo_url,
                    role=user.role,
                    created_at=user.created_at,
                    is_verified=False,
                )
        except Exception as _fs_err:
            logging.warning("[WebAuth] Firestore sync failed: %s", _fs_err)

    # Trigger welcome email via n8n (same as mobile app register)
    if trigger_welcome_email and user.email:
        try:
            await trigger_welcome_email(user.email, user.first_name)
        except Exception as _n8n_err:
            logging.warning("[WebAuth] Welcome email trigger failed: %s", _n8n_err)

    token = _create_token(user.id, role=user.role, status="active")
    refresh = _create_refresh_token(user.id)
    logging.info("[WebAuth] New %s registered via website: %s (id=%d)", role, email or phone, user.id)
    return {"access_token": token, "refresh_token": refresh, "token_type": "bearer", "user": _user_dict(user)}


@router.post("/auth/web/login")
async def web_login(request: Request, db: AsyncSession = Depends(get_db)):
    """Login from the Shopify widget — returns login_token for complete-login step."""
    _verify_web_origin(request)
    _web_key_check(request)
    body = await request.json()
    identifier = (body.get("identifier") or "").strip()
    password = body.get("password", "")
    role = body.get("role", "rider")

    if not identifier or not password:
        raise HTTPException(400, "identifier and password required")

    client_ip = request.client.host if request.client else "unknown"
    if _check_login_throttle(client_ip):
        raise HTTPException(429, "Too many attempts. Try again in a few minutes.")

    # Find user by email or phone — sin filtro de rol (mismo motivo que
    # /auth/web/check-exists): la web es multi-rol y el rol pedido solo fija
    # la preferencia cuando el mismo correo/teléfono tiene cuenta en ambos.
    if "@" in identifier:
        r = await db.execute(
            select(User).where(func.lower(User.email) == identifier.lower())
        )
    else:
        # The same US number can sit in the users table as +1XXXXXXXXXX,
        # 1XXXXXXXXXX, XXXXXXXXXX or '+1 (XXX) XXX-XXXX' (the mobile flows
        # have written all four over time). Matching the raw string meant
        # every web login with a typed phone bounced as "Invalid
        # credentials" on a perfectly good account (2026-08-26).
        from routers.auth import _phone_lookup_variants
        variants = _phone_lookup_variants(identifier)
        if not variants:
            raise HTTPException(401, "Invalid credentials")
        r = await db.execute(select(User).where(User.phone.in_(variants)))
    candidates = r.scalars().all()
    candidates.sort(key=lambda u: 0 if u.role == role else 1)
    user = None
    for u in candidates:
        if pwd.verify(password, u.password_hash):
            user = u
            break

    if not user:
        _record_login_failure(client_ip)
        # App-created (phone OTP) accounts never set a password — the web
        # page must offer "create your password", not "invalid" (user spec
        # 2026-10-04). Same rule as /auth/login for the app.
        phoneish = next(
            (u for u in candidates if (u.auth_provider or "") == "phone"),
            None,
        )
        if phoneish is not None:
            raise HTTPException(409, "password_not_set")
        raise HTTPException(401, "Invalid credentials")

    if user.status in ("deleted", "pending_deletion"):
        raise HTTPException(403, "Account has been deleted")

    _clear_login_failures(client_ip)
    login_token = _create_login_token(user.id)
    return {"login_token": login_token, "method": "web", "requires_otp": True}


@router.post("/auth/web/complete-login")
async def web_complete_login(request: Request, db: AsyncSession = Depends(get_db)):
    """Exchange login_token + otp_token for full JWT. The web flow requires
    OTP: the otp_token comes from /auth/web/verify-otp and is single-use —
    it is deleted here whether the rest of the exchange succeeds or not."""
    _verify_web_origin(request)
    _web_key_check(request)
    body = await request.json()
    login_token = body.get("login_token", "")
    otp_token = (body.get("otp_token") or "").strip()
    if not login_token:
        raise HTTPException(400, "login_token required")
    if not otp_token:
        raise HTTPException(401, "otp_required")

    r = await db.execute(
        select(OTPCode).where(
            OTPCode.otp_token == otp_token,
            OTPCode.expires_at > time.time(),
        )
    )
    otp_row = r.scalar_one_or_none()
    if not otp_row:
        raise HTTPException(401, "otp_required")
    await db.delete(otp_row)
    await db.commit()

    try:
        payload = jwt.decode(login_token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
        if payload.get("type") != "login":
            raise HTTPException(401, "Invalid token type")
        user_id = int(payload.get("sub", 0))
    except jwt.InvalidTokenError:
        raise HTTPException(401, "Invalid or expired login token")

    r = await db.execute(select(User).where(User.id == user_id))
    user = r.scalar_one_or_none()
    if not user:
        raise HTTPException(404, "User not found")

    token = _create_token(user.id, role=user.role, status=user.status or "active")
    refresh = _create_refresh_token(user.id)
    logging.info("[WebAuth] Login complete: user %d", user.id)
    return {"access_token": token, "refresh_token": refresh, "token_type": "bearer", "user": _user_dict(user)}


@router.post("/auth/web/set-password")
async def web_set_password(request: Request, db: AsyncSession = Depends(get_db)):
    """First password for an app-created account, web edition (user spec
    2026-10-04): /auth/web/login answers 409 password_not_set, the widget
    runs send-otp → verify-otp → otp_token, and this endpoint writes the
    hash once the token checks out — then logs them in straight away.

    The single-use otp_token IS the identity proof, and the account comes
    from the token's own identifier — never from a client-supplied string.
    """
    _verify_web_origin(request)
    _web_key_check(request)
    body = await request.json()
    otp_token = (body.get("otp_token") or "").strip()
    new_password = body.get("new_password") or ""
    if not otp_token or not new_password:
        raise HTTPException(400, "otp_token and new_password required")

    import re as _re
    if (len(new_password) < 8
            or not _re.search(r'[0-9]', new_password)
            or not _re.search(r'[A-Z]', new_password)
            or not _re.search(r'[!@#$%^&*(),.?":{}|<>_\-+=\[\]\\/~`]', new_password)):
        raise HTTPException(400, "Password must be at least 8 characters with a number, uppercase letter, and special character")

    # Single-use: the token row dies here whether the rest succeeds or not
    # (same rule as complete-login).
    r = await db.execute(
        select(OTPCode).where(
            OTPCode.otp_token == otp_token,
            OTPCode.expires_at > time.time(),
        )
    )
    otp_row = r.scalar_one_or_none()
    if not otp_row:
        raise HTTPException(401, "otp_required")
    identifier = otp_row.identifier
    await db.delete(otp_row)
    await db.commit()

    r = await db.execute(
        select(User).where(
            (func.lower(User.email) == identifier.lower()) | (User.phone == identifier)))
    user = r.scalars().first()
    if not user:
        raise HTTPException(404, "No account found with that email/phone")

    # This endpoint exists for accounts that never had a password. Accounts
    # with a real one keep the reset-password flow instead.
    if (user.auth_provider or "") not in ("phone", "google", "apple"):
        raise HTTPException(409, "This account already has a password — use forgot-password instead")

    user.password_hash = pwd.hash(new_password)
    # It has a real password now — a future typo must read "invalid",
    # not "you never set one".
    user.auth_provider = "password"
    await db.commit()

    token = _create_token(user.id, role=user.role, status=user.status or "active")
    refresh = _create_refresh_token(user.id)
    logging.info("[WebAuth] First password set: user %d", user.id)
    return {"access_token": token, "refresh_token": refresh, "token_type": "bearer", "user": _user_dict(user)}


@router.post("/auth/web/social")
async def web_social_auth(request: Request, db: AsyncSession = Depends(get_db)):
    """Google / Apple social auth from the Shopify widget."""
    _verify_web_origin(request)
    _web_key_check(request)
    body = await request.json()
    provider = body.get("provider", "")
    id_token_str = body.get("id_token", "")
    role = body.get("role", "rider")
    login_only = body.get("login_only", False)
    first_name = body.get("first_name", "")
    last_name = body.get("last_name", "")

    if provider not in ("google", "apple") or not id_token_str:
        raise HTTPException(400, "provider and id_token required")

    email = None
    # Verify token based on provider
    if provider == "google":
        try:
            import requests as _req
            # Verify Google ID token via Google's tokeninfo endpoint
            g = _req.get(f"https://oauth2.googleapis.com/tokeninfo?id_token={id_token_str}", timeout=10)
            if g.status_code != 200:
                raise HTTPException(401, "Invalid Google token")
            g_data = g.json()
            email = g_data.get("email", "").lower()
            if not first_name:
                first_name = g_data.get("given_name", "")
            if not last_name:
                last_name = g_data.get("family_name", "")
        except HTTPException:
            raise
        except Exception as e:
            logging.error("[WebSocial] Google verify error: %s", e)
            raise HTTPException(401, "Could not verify Google token")

    elif provider == "apple":
        try:
            # Decode Apple ID token header to get key ID
            header = jwt.get_unverified_header(id_token_str)
            kid = header.get("kid")
            import requests as _req
            apple_keys = _req.get("https://appleid.apple.com/auth/keys", timeout=10).json()
            key_data = next((k for k in apple_keys.get("keys", []) if k["kid"] == kid), None)
            if not key_data:
                raise HTTPException(401, "Apple key not found")
            from jwt import PyJWK
            public_key = PyJWK(key_data).key
            decoded = jwt.decode(id_token_str, public_key, algorithms=["RS256"], audience=body.get("client_id", ""))
            email = decoded.get("email", "").lower()
        except HTTPException:
            raise
        except Exception as e:
            logging.error("[WebSocial] Apple verify error: %s", e)
            raise HTTPException(401, "Could not verify Apple token")

    if not email:
        raise HTTPException(400, "Could not extract email from token")

    # Find or create user. Se busca en TODOS los roles (preferencia al rol
    # pedido): antes, un driver entrando con Google desde /auth a secas no
    # aparecía por el filtro de rol y se le creaba una cuenta rider duplicada
    # con el mismo correo.
    r = await db.execute(
        select(User).where(func.lower(User.email) == email)
    )
    candidates = r.scalars().all()
    user = next((u for u in candidates if u.role == role), candidates[0] if candidates else None)

    if user:
        if user.status in ("deleted", "pending_deletion"):
            user.status = "active"
            user.deletion_requested_at = None
            await db.commit()
            await db.refresh(user)
        token = _create_token(user.id, role=user.role, status=user.status or "active")
        refresh = _create_refresh_token(user.id)
        return {"access_token": token, "refresh_token": refresh, "token_type": "bearer", "user": _user_dict(user)}

    if login_only:
        raise HTTPException(401, "No account found. Please create an account first.")

    # Create new user
    _generated_pw = secrets.token_hex(16)
    user = User(
        first_name=first_name or "User",
        last_name=last_name or "",
        email=email,
        password_hash=pwd.hash(_generated_pw),
        role=role,
        registration_source="web",
    )
    db.add(user)
    try:
        await db.flush()
        from services.web_signup_promotion import grant_web_signup_promotion
        await grant_web_signup_promotion(db, user)
        await db.commit()
        await db.refresh(user)
    except IntegrityError:
        await db.rollback()
        raise HTTPException(409, "Account already exists")
    except HTTPException:
        await db.rollback()
        raise
    except Exception as _signup_err:
        await db.rollback()
        logging.error("[WebAuth] Social registration aborted — welcome promotion failed: %s", _signup_err)
        raise HTTPException(500, "Could not complete registration")

    # The panel's record (2026-12-05, Evelin): the e-mail sign-up and the app
    # always wrote it; this one never did — "solo existe en el servidor".
    try:
        from services.web_account_mirror import mirror_account
        mirror_account(user)
    except Exception as _fs_err:
        logging.warning("[WebAuth] Firestore sync failed: %s", _fs_err)
    token = _create_token(user.id, role=user.role, status="active")
    refresh = _create_refresh_token(user.id)
    logging.info("[WebAuth] Social %s register: %s (id=%d)", provider, email, user.id)
    return {"access_token": token, "refresh_token": refresh, "token_type": "bearer", "user": _user_dict(user)}


# -------------------------------------------------------
#  WEB DEFAULT PAYMENT METHOD
# -------------------------------------------------------

def _decode_user_from_token(token: str) -> int:
    """Extract user_id from a JWT access token. Returns 0 if invalid."""
    try:
        payload = jwt.decode(token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
        return int(payload.get("sub", 0))
    except Exception:
        return 0


@router.post("/auth/web/set-default-payment")
async def web_set_default_payment(request: Request, db: AsyncSession = Depends(get_db)):
    """Save the user's chosen payment method as default.
    Authenticated via the user's JWT access token (not WEB_CHECKOUT_KEY)."""
    _verify_web_origin(request)
    auth = request.headers.get("authorization", "")
    if not auth.startswith("Bearer "):
        raise HTTPException(401, "Unauthorized")
    token = auth.split(" ", 1)[1]
    user_id = _decode_user_from_token(token)
    if not user_id:
        raise HTTPException(401, "Invalid token")

    body = await request.json()
    method_type = (body.get("method_type") or "").strip()  # 'apple_pay','google_pay','card','cash','test_mode'
    display_name = (body.get("display_name") or method_type.replace("_", " ").title()).strip()
    stripe_pm_id = body.get("stripe_pm_id") or None

    if not method_type:
        raise HTTPException(400, "method_type required")

    r = await db.execute(select(User).where(User.id == user_id))
    user = r.scalar_one_or_none()
    if not user:
        raise HTTPException(404, "User not found")

    # Clear any existing defaults
    existing = await db.execute(
        select(RiderPaymentMethod).where(RiderPaymentMethod.user_id == user_id, RiderPaymentMethod.is_default == True)
    )
    for m in existing.scalars().all():
        m.is_default = False

    # Find or create this method
    lookup = await db.execute(
        select(RiderPaymentMethod).where(
            RiderPaymentMethod.user_id == user_id,
            RiderPaymentMethod.method_type == method_type
        )
    )
    pm = lookup.scalar_one_or_none()
    if pm:
        pm.is_default = True
        pm.display_name = display_name
        if stripe_pm_id:
            pm.stripe_pm_id = stripe_pm_id
    else:
        pm = RiderPaymentMethod(
            user_id=user_id,
            method_type=method_type,
            display_name=display_name,
            stripe_pm_id=stripe_pm_id,
            is_default=True,
        )
        db.add(pm)

    await db.commit()
    logging.info("[WebAuth] Default payment set for user %d: %s", user_id, method_type)
    return {"ok": True, "method_type": method_type}


@router.get("/auth/web/default-payment")
async def web_get_default_payment(request: Request, db: AsyncSession = Depends(get_db)):
    """Return the user's default payment method (if any)."""
    _verify_web_origin(request)
    auth = request.headers.get("authorization", "")
    if not auth.startswith("Bearer "):
        raise HTTPException(401, "Unauthorized")
    token = auth.split(" ", 1)[1]
    user_id = _decode_user_from_token(token)
    if not user_id:
        raise HTTPException(401, "Invalid token")

    r = await db.execute(
        select(RiderPaymentMethod).where(
            RiderPaymentMethod.user_id == user_id,
            RiderPaymentMethod.is_default == True
        ).order_by(RiderPaymentMethod.id.desc()).limit(1)
    )
    pm = r.scalar_one_or_none()
    if not pm:
        return {"default": None}
    return {
        "default": {
            "method_type": pm.method_type,
            "display_name": pm.display_name,
            "stripe_pm_id": pm.stripe_pm_id or "",
        }
    }


# -----------------------------------------------------------------
# SCHEDULED RIDE EMAIL NOTIFICATIONS (SMTP) — use shared Cruise template
# -----------------------------------------------------------------
from services.email_sms_service import _send_email as _send_email_smtp
from services.email_service import (
    _shell, _h1, _h2, _p, _badge, _info_card, _row, _route_block
)
import asyncio as _asyncio_email


def _sched_summary(pickup, dropoff, when, vehicle, booking_id, lang="en"):
    lbl_sched = "Programado para" if lang == "es" else "Scheduled for"
    lbl_vehicle = "Vehículo" if lang == "es" else "Vehicle"
    lbl_booking = "Reserva" if lang == "es" else "Booking"
    lbl_details = "Detalles del viaje" if lang == "es" else "Ride details"
    info_rows = _row(lbl_sched, when) + _row(lbl_vehicle, vehicle) + _row(lbl_booking, str(booking_id), last=True)
    return _route_block(pickup, dropoff, lang) + _h2(lbl_details) + _info_card(info_rows)


@router.post("/emails/web/sched-confirm")
async def email_sched_confirm(request: Request):
    """Send 'Ride reserved' confirmation email (scheduled only)."""
    _verify_web_origin(request)
    auth = request.headers.get("authorization", "")
    if not WEB_CHECKOUT_KEY or not auth.startswith("Bearer "):
        raise HTTPException(401, "Unauthorized")
    if auth.split(" ", 1)[1] != WEB_CHECKOUT_KEY:
        raise HTTPException(401, "Invalid key")

    body = await request.json()
    to = (body.get("to_email") or "").strip()
    if not to:
        raise HTTPException(400, "Missing email")
    name = body.get("to_name") or "Guest"
    lang = (body.get("lang") or "en").lower()
    vehicle = body.get("vehicle") or "Cruise"
    pickup = body.get("pickup") or "—"
    dropoff = body.get("dropoff") or "—"
    when = body.get("scheduled_when") or "—"
    booking_id = body.get("booking_id") or "—"

    if lang == "es":
        subject = f"Tu viaje está reservado — {booking_id}"
        preheader = "Te notificaremos cuando un conductor sea asignado."
        heading = "Tu reserva está confirmada"
        intro = (f"Hola {name}, hemos confirmado tu viaje programado. "
                 "Te avisaremos por email en cuanto un conductor acepte tu viaje.")
        status_badge = _badge("Ride Reserved", "#E8C547")
        hold_note = ("Tu tarjeta tiene un monto en espera (hold). "
                     "Solo se cobrará cuando el viaje se complete.")
    else:
        subject = f"Your ride is reserved — {booking_id}"
        preheader = "We'll email you the moment a driver is assigned."
        heading = "Your reservation is confirmed"
        intro = (f"Hi {name}, we've locked in your scheduled ride. "
                 "We'll email you as soon as a driver accepts.")
        status_badge = _badge("Ride Reserved", "#E8C547")
        hold_note = ("A hold has been placed on your card. "
                     "You'll only be charged when the trip is completed.")

    body_html = (
        f'<div style="text-align:center;margin-bottom:20px;">{status_badge}</div>'
        + _h1(heading)
        + _p(intro)
        + _sched_summary(pickup, dropoff, when, vehicle, booking_id, lang)
        + _p(hold_note)
    )
    html = _shell(subject, preheader, body_html)

    loop = _asyncio_email.get_event_loop()
    try:
        sent = await loop.run_in_executor(None, lambda: _send_email_smtp(to, subject, html, skip_emailjs=True))
        return {"ok": bool(sent), "to": to}
    except Exception as e:
        logging.error("[email sched-confirm] %s", e)
        raise HTTPException(500, "email send failed")


@router.post("/emails/web/sched-driver")
async def email_sched_driver(request: Request):
    """Send 'Driver confirmed' email for scheduled rides."""
    _verify_web_origin(request)
    auth = request.headers.get("authorization", "")
    if not WEB_CHECKOUT_KEY or not auth.startswith("Bearer "):
        raise HTTPException(401, "Unauthorized")
    if auth.split(" ", 1)[1] != WEB_CHECKOUT_KEY:
        raise HTTPException(401, "Invalid key")

    body = await request.json()
    to = (body.get("to_email") or "").strip()
    if not to:
        raise HTTPException(400, "Missing email")
    name = body.get("to_name") or "Guest"
    lang = (body.get("lang") or "en").lower()
    vehicle = body.get("vehicle") or "Cruise"
    pickup = body.get("pickup") or "—"
    dropoff = body.get("dropoff") or "—"
    when = body.get("scheduled_when") or "—"
    driver_name = body.get("driver_name") or ("Tu conductor" if lang == "es" else "Your driver")
    driver_rating = body.get("driver_rating") or ""
    vehicle_make = body.get("vehicle_make") or ""
    vehicle_model = body.get("vehicle_model") or ""
    vehicle_plate = body.get("vehicle_plate") or ""
    booking_id = body.get("booking_id") or "—"

    car_desc = " ".join([p for p in [vehicle_make, vehicle_model] if p]).strip() or "—"
    rating_str = f"⭐ {driver_rating}" if driver_rating else ""
    plate_str = vehicle_plate or "—"

    if lang == "es":
        subject = f"Tu conductor está confirmado — {booking_id}"
        preheader = f"{driver_name} te recogerá a la hora programada."
        heading = "Tu conductor está listo"
        intro = (f"Hola {name}, tu conductor para el viaje programado ha sido asignado. "
                 "Te enviaremos otra notificación cuando esté en camino.")
        status_badge = _badge("Driver Confirmed", "#22c55e")
        lbl_driver = "Tu conductor"
        lbl_car = "Vehículo del conductor"
        lbl_plate = "Placa"
    else:
        subject = f"Your driver is confirmed — {booking_id}"
        preheader = f"{driver_name} will pick you up at your scheduled time."
        heading = "Your driver is ready"
        intro = (f"Hi {name}, a driver has been assigned to your scheduled ride. "
                 "We'll email you again when they're on their way.")
        status_badge = _badge("Driver Confirmed", "#22c55e")
        lbl_driver = "Your driver"
        lbl_car = "Driver's vehicle"
        lbl_plate = "Plate"

    driver_rows = _row(lbl_driver, f"{driver_name}  {rating_str}".strip()) + _row(lbl_car, car_desc) + _row(lbl_plate, plate_str, last=True)
    driver_card = _h2(lbl_driver) + _info_card(driver_rows)

    body_html = (
        f'<div style="text-align:center;margin-bottom:20px;">{status_badge}</div>'
        + _h1(heading)
        + _p(intro)
        + driver_card
        + _sched_summary(pickup, dropoff, when, vehicle, booking_id, lang)
    )
    html = _shell(subject, preheader, body_html)

    loop = _asyncio_email.get_event_loop()
    try:
        sent = await loop.run_in_executor(None, lambda: _send_email_smtp(to, subject, html, skip_emailjs=True))
        return {"ok": bool(sent), "to": to}
    except Exception as e:
        logging.error("[email sched-driver] %s", e)
        raise HTTPException(500, "email send failed")


@router.post("/emails/web/sched-enroute")
async def email_sched_enroute(request: Request):
    """Send 'Driver on the way' email (scheduled rides only)."""
    _verify_web_origin(request)
    auth = request.headers.get("authorization", "")
    if not WEB_CHECKOUT_KEY or not auth.startswith("Bearer "):
        raise HTTPException(401, "Unauthorized")
    if auth.split(" ", 1)[1] != WEB_CHECKOUT_KEY:
        raise HTTPException(401, "Invalid key")

    body = await request.json()
    to = (body.get("to_email") or "").strip()
    if not to:
        raise HTTPException(400, "Missing email")
    name = body.get("to_name") or "Guest"
    lang = (body.get("lang") or "en").lower()
    vehicle = body.get("vehicle") or "Cruise"
    pickup = body.get("pickup") or "—"
    driver_name = body.get("driver_name") or ("Tu conductor" if lang == "es" else "Your driver")
    booking_id = body.get("booking_id") or "—"
    tracking_url = body.get("live_tracking_url") or "https://cruiseinride.com/products/vip-service"

    if lang == "es":
        subject = f"Tu conductor está en camino — {booking_id}"
        preheader = f"{driver_name} va hacia tu punto de recogida ahora."
        heading = "Tu conductor está en camino"
        intro = (f"Hola {name}, <b style=\"color:#E8C547\">{driver_name}</b> está yendo a tu punto de recogida. "
                 "Por favor asegúrate de estar listo.")
        status_badge = _badge("● Live — On The Way", "#E8C547")
        cta_label = "Ver en vivo"
        lbl_pickup = "Recogida"
        lbl_vehicle = "Vehículo"
        lbl_booking = "Reserva"
    else:
        subject = f"Your driver is on the way — {booking_id}"
        preheader = f"{driver_name} is heading to your pickup now."
        heading = "Your driver is on the way"
        intro = (f"Hi {name}, <b style=\"color:#E8C547\">{driver_name}</b> is heading to your pickup. "
                 "Please be ready at your pickup location.")
        status_badge = _badge("● Live — On The Way", "#E8C547")
        cta_label = "Track live"
        lbl_pickup = "Pickup"
        lbl_vehicle = "Vehicle"
        lbl_booking = "Booking"

    cta_html = (
        f'<div style="text-align:center;margin:24px 0;">'
        f'<a href="{tracking_url}" style="display:inline-block;background:#E8C547;color:#0a0a0a;text-decoration:none;padding:14px 36px;border-radius:100px;font-weight:800;font-size:13px;letter-spacing:1.5px;text-transform:uppercase">{cta_label}</a>'
        '</div>'
    )

    info_rows = _row(lbl_pickup, pickup) + _row(lbl_vehicle, vehicle) + _row(lbl_booking, str(booking_id), last=True)

    body_html = (
        f'<div style="text-align:center;margin-bottom:20px;">{status_badge}</div>'
        + _h1(heading)
        + _p(intro)
        + cta_html
        + _info_card(info_rows)
    )
    html = _shell(subject, preheader, body_html)

    loop = _asyncio_email.get_event_loop()
    try:
        sent = await loop.run_in_executor(None, lambda: _send_email_smtp(to, subject, html, skip_emailjs=True))
        return {"ok": bool(sent), "to": to}
    except Exception as e:
        logging.error("[email sched-enroute] %s", e)
        raise HTTPException(500, "email send failed")


# ═══════════════════════════════════════════════════════════════════════
#  STRIPE TERMINAL - TAP TO PAY (NFC Contactless Payments)
# ═══════════════════════════════════════════════════════════════════════

from pydantic import BaseModel, Field

class ConnectionTokenResponse(BaseModel):
    secret: str

class CreatePaymentIntentRequest(BaseModel):
    amount: int = Field(..., gt=0, description="Amount in cents (e.g., 1000 = $10.00)")
    currency: str = Field(default="usd", pattern="^[a-z]{3}$")
    description: Optional[str] = Field(default="Cruise Ride Payment")

class CreatePaymentIntentResponse(BaseModel):
    id: str
    client_secret: str
    status: str
    amount: int
    currency: str

class CapturePaymentIntentRequest(BaseModel):
    payment_intent_id: str

class PaymentStatusResponse(BaseModel):
    id: str
    status: str
    amount: int
    currency: str
    charges: List[dict] = []


TAP_TO_PAY_RAIL_ENABLED = False


@router.post("/stripe/connection-token", response_model=ConnectionTokenResponse)
async def get_stripe_connection_token(
    user: User = Depends(_get_current_user),
):
    """Generate a ConnectionToken for Stripe Terminal SDK.
    
    The Terminal SDK uses this token to authenticate with Stripe's servers
    and establish a secure connection for processing in-person payments.
    Tokens are short-lived and should be generated fresh for each session.
    """
    if not TAP_TO_PAY_RAIL_ENABLED:
        raise HTTPException(410, "Tap to Pay is temporarily paused")
    if not _HAS_STRIPE:
        # Return mock token for testing without Stripe configured
        return ConnectionTokenResponse(secret="pst_mock_token_for_testing")
    
    try:
        # Create a ConnectionToken using Stripe's API
        token = _stripe_mod.terminal.ConnectionToken.create()
        return ConnectionTokenResponse(secret=token.secret)
    except Exception as e:
        logging.error("[stripe terminal] Failed to create connection token: %s", e)
        raise HTTPException(500, "Failed to initialize payment terminal")


@router.post("/stripe/create-payment-intent", response_model=CreatePaymentIntentResponse)
async def create_tap_to_pay_payment_intent(
    request: CreatePaymentIntentRequest,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    """Create a PaymentIntent for Tap to Pay (NFC card-present transaction).
    
    This creates a PaymentIntent configured for card-present payments using
    Stripe Terminal. The client_secret is used by the Terminal SDK to
    collect the payment method from the NFC card.
    """
    if not TAP_TO_PAY_RAIL_ENABLED:
        raise HTTPException(410, "Tap to Pay is temporarily paused")
    if not _HAS_STRIPE:
        # Return mock response for testing
        mock_id = f"pi_mock_{secrets.token_hex(12)}"
        return CreatePaymentIntentResponse(
            id=mock_id,
            client_secret=f"{mock_id}_secret_mock",
            status="requires_payment_method",
            amount=request.amount,
            currency=request.currency,
        )
    
    try:
        # Get or create Stripe customer
        customer_id = await _get_or_create_stripe_customer(user, db)
        
        # Create PaymentIntent for card-present payment
        intent = _stripe_mod.PaymentIntent.create(
            amount=request.amount,
            currency=request.currency,
            customer=customer_id,
            description=request.description,
            payment_method_types=["card_present"],
            capture_method="automatic",
            metadata={
                "user_id": str(user.id),
                "payment_type": "tap_to_pay",
                "integration_type": "terminal",
            },
        )
        
        return CreatePaymentIntentResponse(
            id=intent.id,
            client_secret=intent.client_secret,
            status=intent.status,
            amount=intent.amount,
            currency=intent.currency,
        )
        
    except Exception as e:
        logging.error("[stripe terminal] Failed to create payment intent: %s", e)
        raise HTTPException(500, "Failed to create payment")


@router.post("/stripe/capture-payment-intent")
async def capture_tap_to_pay_payment(
    request: CapturePaymentIntentRequest,
    user: User = Depends(_get_current_user),
):
    """Capture a PaymentIntent after card-present payment is confirmed.
    
    For automatic capture, this endpoint verifies the payment succeeded.
    For manual capture, this would capture the authorized funds.
    """
    if not _HAS_STRIPE:
        return {"status": "succeeded", "payment_intent_id": request.payment_intent_id}
    
    try:
        # Retrieve the PaymentIntent to check status
        intent = _stripe_mod.PaymentIntent.retrieve(request.payment_intent_id)
        
        # If not captured and requires capture, capture it
        if intent.status == "requires_capture":
            intent = _stripe_mod.PaymentIntent.capture(request.payment_intent_id)
        
        return {
            "status": intent.status,
            "payment_intent_id": intent.id,
            "amount": intent.amount,
            "currency": intent.currency,
            "charges": [
                {
                    "id": charge.id,
                    "status": charge.status,
                    "receipt_url": charge.receipt_url,
                }
                for charge in intent.charges.data
            ] if intent.charges else [],
        }
        
    except Exception as e:
        logging.error("[stripe terminal] Failed to capture payment: %s", e)
        raise HTTPException(500, "Failed to process payment")


@router.get("/stripe/payment-status/{payment_intent_id}", response_model=PaymentStatusResponse)
async def get_tap_to_pay_payment_status(
    payment_intent_id: str,
    user: User = Depends(_get_current_user),
):
    """Get the current status of a PaymentIntent.
    
    Used to verify payment status after Tap to Pay transaction.
    """
    if not _HAS_STRIPE:
        return PaymentStatusResponse(
            id=payment_intent_id,
            status="succeeded",
            amount=0,
            currency="usd",
        )
    
    try:
        intent = _stripe_mod.PaymentIntent.retrieve(payment_intent_id)
        
        return PaymentStatusResponse(
            id=intent.id,
            status=intent.status,
            amount=intent.amount,
            currency=intent.currency,
            charges=[
                {
                    "id": charge.id,
                    "status": charge.status,
                    "receipt_url": charge.receipt_url,
                    "payment_method_details": charge.payment_method_details.to_dict() if charge.payment_method_details else None,
                }
                for charge in intent.charges.data
            ] if intent.charges else [],
        )
        
    except Exception as e:
        logging.error("[stripe terminal] Failed to retrieve payment status: %s", e)
        raise HTTPException(500, "Failed to retrieve payment status")

