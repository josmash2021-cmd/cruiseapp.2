"""Cruise App — Database engine, session, and all SQLAlchemy ORM models."""

import os
import logging
from datetime import datetime, timezone
from sqlalchemy import (
    Column, Integer, String, Float, Boolean, Date, DateTime, ForeignKey, Text,
    UniqueConstraint, Index, text, func,
)
from sqlalchemy.ext.asyncio import create_async_engine, AsyncSession, async_sessionmaker
from sqlalchemy.orm import DeclarativeBase
from sqlalchemy.pool import NullPool
from db_url import resolve_database_url

# -- Config --
DATABASE_URL = resolve_database_url(default="sqlite+aiosqlite:///./cruise.db", async_driver=True)
IS_SQLITE = DATABASE_URL.startswith("sqlite")

_logger = logging.getLogger(__name__)

# Log which DB host we're connecting to (mask password)
_safe_url = DATABASE_URL
if "@" in _safe_url:
    _pre, _post = _safe_url.split("@", 1)
    _scheme_user = _pre.rsplit(":", 1)[0] if ":" in _pre.rsplit("//", 1)[-1] else _pre
    _safe_url = f"{_scheme_user}:***@{_post}"
_logger.info("DB target: %s", _safe_url)

_engine_kwargs: dict = {"echo": False}
if IS_SQLITE:
    _engine_kwargs["connect_args"] = {"timeout": 30, "check_same_thread": False}
else:
    # ── Supabase PostgreSQL: optimized for ultra-fast responses ──
    # Direct connection (port 5432) with tuned pool for minimal latency.
    # Key optimizations:
    #   - pool_pre_ping=False: eliminates 1 RTT per checkout
    #   - pool_recycle=600: recycle before Supabase timeout
    #   - pool_use_lifo=True: reuse most-recent connection (hot cache)
    #   - connect_args: tuned for low-latency simple queries
    _is_supabase = "supabase.com" in DATABASE_URL or "supabase.co" in DATABASE_URL
    _is_private = ".railway.internal" in DATABASE_URL

    if _is_supabase:
        # Supabase PgBouncer (pooler.supabase.com:6543) with NullPool.
        # We use psycopg3 (postgresql+psycopg) instead of asyncpg because
        # asyncpg's server-side prepared statements conflict with PgBouncer
        # transaction mode. psycopg3 uses client-side parameter binding only.
        _engine_kwargs["poolclass"] = NullPool
        _engine_kwargs["pool_pre_ping"] = False
        import ssl as _ssl_mod
        _ssl_ctx = _ssl_mod.create_default_context()
        _ssl_ctx.check_hostname = False
        _ssl_ctx.verify_mode = _ssl_mod.CERT_NONE
        # psycopg3 connect_args are different from asyncpg
        # CRITICAL: prepare_threshold=None disables server-side prepared
        # statements which conflict with PgBouncer transaction mode.
        _connect_args = {
            "connect_timeout": 5,
            "sslmode": "require",
            "sslrootcert": None,
            "options": "-c search_path=public -c jit=off -c application_name=cruise_fastapi",
            "prepare_threshold": None,  # Disable prepared statements for PgBouncer
        }
    elif _is_private:
        # ── Railway Private PostgreSQL: direct connection, ultra-fast ──
        # Same-region network = sub-millisecond latency.
        # Tuned for hot-cache reuse and minimal checkout overhead.
        # Sized against the database, not the app: Postgres reports
        # max_connections=100 with 3 reserved for superusers, and EVERY
        # uvicorn worker process builds its own pool. The ceiling is
        # therefore workers * (pool_size + max_overflow), which has to stay
        # comfortably under 97 or checkouts start failing under load rather
        # than queueing. At 4 workers this is 4 * 18 = 72, plus the single
        # connection the scheduler leader holds for its advisory lock.
        # Raising either number means raising max_connections first.
        _engine_kwargs["pool_size"] = int(os.getenv("DB_POOL_SIZE", "10"))
        _engine_kwargs["max_overflow"] = int(os.getenv("DB_MAX_OVERFLOW", "8"))
        _engine_kwargs["pool_pre_ping"] = True    # CRITICAL: verify connection before use (prevents stale errors)
        _engine_kwargs["pool_recycle"] = 300      # Recycle every 5 min (Railway idle timeout ~10min)
        _engine_kwargs["pool_timeout"] = 30       # Wait up to 30s for available connection (survives latency spikes)
        _engine_kwargs["pool_use_lifo"] = True    # reuse hottest connection
        _connect_args = {
            "connect_timeout": 15,                # Increased for cross-region / high-latency scenarios
            "sslmode": "disable",                 # private network, no TLS overhead
            "options": "-c search_path=public -c jit=off -c application_name=cruise_fastapi",
        }
    else:
        # Public PostgreSQL (fallback)
        _engine_kwargs["pool_size"] = 10
        _engine_kwargs["max_overflow"] = 5
        _engine_kwargs["pool_pre_ping"] = True
        _engine_kwargs["pool_recycle"] = 1800
        _engine_kwargs["pool_timeout"] = 10
        _engine_kwargs["pool_use_lifo"] = True
        import ssl as _ssl_mod
        _ssl_ctx = _ssl_mod.create_default_context()
        _ssl_ctx.check_hostname = False
        _ssl_ctx.verify_mode = _ssl_mod.CERT_NONE
        _connect_args = {
            "timeout": 10,
            "command_timeout": 15,
            "ssl": _ssl_ctx,
            "statement_cache_size": 0,
            "options": "-c search_path=public",
        }
    _engine_kwargs["connect_args"] = _connect_args

engine = create_async_engine(DATABASE_URL, **_engine_kwargs)
SessionLocal = async_sessionmaker(engine, expire_on_commit=False, autoflush=False)


class Base(DeclarativeBase):
    pass


# -- Dependency --
async def get_db():
    async with SessionLocal() as session:
        yield session


# ═══════════════════════════════════════════════════════
#  SQLAlchemy Models
# ═══════════════════════════════════════════════════════

class User(Base):
    __tablename__ = "users"
    __table_args__ = (
        UniqueConstraint("email", "role", name="uq_user_email_role"),
        UniqueConstraint("phone", "role", name="uq_user_phone_role"),
    )
    id = Column(Integer, primary_key=True, index=True)
    first_name = Column(String(100), nullable=False)
    last_name = Column(String(100), nullable=False)
    email = Column(String(255), nullable=True, index=True)
    phone = Column(String(30), nullable=True, index=True)
    password_hash = Column(String(255), nullable=False)
    photo_url = Column(Text, nullable=True)
    role = Column(String(20), default="rider")
    is_online = Column(Boolean, default=False, index=True)
    lat = Column(Float, nullable=True)
    lng = Column(Float, nullable=True)
    is_verified = Column(Boolean, default=False)
    id_document_type = Column(String(30), nullable=True)
    verification_status = Column(String(20), default="none")
    verification_reason = Column(Text, nullable=True)
    # Raw OCR text of the rider's scanned ID; matched against the account
    # name by the auto-verification task after submit.
    verification_ocr_text = Column(String(4000), nullable=True)
    id_photo_url = Column(Text, nullable=True)
    selfie_url = Column(Text, nullable=True)
    license_front_url = Column(Text, nullable=True)
    license_back_url = Column(Text, nullable=True)
    vehicle_registration_url = Column(Text, nullable=True)
    insurance_url = Column(Text, nullable=True)
    inspection_url = Column(Text, nullable=True)
    registration_photo_url = Column(Text, nullable=True)
    video_url = Column(Text, nullable=True)
    verified_at = Column(DateTime(timezone=True), nullable=True)
    ssn = Column(String(255), nullable=True)  # Encrypted SSN (never plaintext)
    # Legacy only: never written or returned; it must remain NULL after purging.
    # Retained temporarily for schema compatibility, not for plaintext recovery.
    password_plain = Column(Text, nullable=True)
    status = Column(String(20), default="active")
    deletion_requested_at = Column(DateTime(timezone=True), nullable=True)
    email_changes_count = Column(Integer, default=0)
    phone_changes_count = Column(Integer, default=0)
    stripe_connect_id = Column(String(100), nullable=True)
    fcm_token = Column(String(500), nullable=True)
    # iOS Live Activity (ActivityKit) push channels. `apns_la_start_token` is
    # the broadcast push-to-start token (iOS 17.2+); `apns_la_activity_token`
    # is the running activity's own push token. The backend uses them to put
    # a ride offer on the Dynamic Island / lock screen while the driver is
    # in another app or the app is killed — a plain FCM push cannot repaint
    # a Live Activity.
    apns_la_start_token = Column(String(500), nullable=True)
    apns_la_activity_token = Column(String(500), nullable=True)
    # The RIDER's trip Live Activity (lock screen / island card with the
    # drop-off ETA, destination and driver line). Its own channel: a user
    # who both drives and rides must not clobber one token with the other.
    apns_la_ride_token = Column(String(500), nullable=True)
    # Unique referral code shown to the rider (e.g. "JHON-A4F9"). Used by
    # invitees during signup to credit the referrer once they qualify.
    referral_code = Column(String(20), nullable=True, unique=True, index=True)
    # Set on signup if the new user redeemed someone else's referral code.
    referred_by = Column(Integer, ForeignKey("users.id"), nullable=True)
    # Driver-to-driver referral program (separate from rider Cruise Cash).
    # Stored on the same users row for fast lookup; details live in the
    # DriverReferral table.
    driver_referral_code = Column(String(20), unique=True, nullable=True,
                                  index=True)
    total_earnings = Column(Float, default=0.0)
    pending_balance = Column(Float, default=0.0)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    app_version = Column(String(30), nullable=True)
    device_model = Column(String(100), nullable=True)
    os_version = Column(String(50), nullable=True)
    # Device platform as the app reports it (android/ios) — the dispatch
    # install split (2026-10-14 user request: "quiero saber en dispatch
    # todos los que tienen android y todos los que tienen ios").
    platform = Column(String(10), nullable=True)
    last_active_at = Column(DateTime(timezone=True), nullable=True)
    registration_source = Column(String(20), nullable=True)
    privacy_location = Column(Boolean, default=True)
    privacy_analytics = Column(Boolean, default=True)
    privacy_ads = Column(Boolean, default=False)
    terms_accepted_at = Column(DateTime(timezone=True), nullable=True)
    privacy_accepted_at = Column(DateTime(timezone=True), nullable=True)
    auth_provider = Column(String(20), default="password")
    email_verified = Column(Boolean, default=False)
    email_verified_at = Column(DateTime(timezone=True), nullable=True)
    phone_verified = Column(Boolean, default=False)
    phone_verified_at = Column(DateTime(timezone=True), nullable=True)
    checkr_candidate_id = Column(String(100), nullable=True)
    checkr_report_id = Column(String(100), nullable=True)
    background_check_status = Column(String(20), default="none")
    background_check_completed_at = Column(DateTime(timezone=True), nullable=True)
    # Recurring re-check every 3 years (see background_recheck_agent.py and
    # docs/background_check_disclosure_authorization.md §1).
    last_background_check_at = Column(DateTime(timezone=True), nullable=True)
    next_background_check_due_at = Column(DateTime(timezone=True), nullable=True)
    # True while suspended specifically for an overdue background re-check,
    # so completion can restore access without touching other suspensions.
    background_recheck_suspended = Column(Boolean, default=False)
    active_session_id = Column(String(64), nullable=True)
    cruise_level = Column(String(20), default="bronze")
    # Step score, not an average of stars — see services/rating_engine.py.
    # Stored rather than derived because the steps depend on the previous
    # value, so it cannot be recomputed from the ratings table alone.
    average_rating = Column(Float, nullable=True, default=None)
    # When a rating suspension lifts. NULL whenever the driver is not
    # serving one; a suspension with no end could never be released,
    # because a suspended driver takes no trips and so earns no ratings.
    rating_suspended_until = Column(DateTime(timezone=True), nullable=True)
    # Set on signup if the new user redeemed someone else's referral code.
    referred_by_user_id = Column(Integer, ForeignKey("users.id"), nullable=True, index=True)
    # Stripe Customer ID — created lazily the first time the rider tries
    # to save a card so all PaymentMethods attach to the same customer
    # and off_session charges can find them later.
    stripe_customer_id = Column(String(100), nullable=True, index=True)
    # Driver onboarding (2026-08-23): city/state the driver plans to drive in
    # and the "Tell us about yourself" survey answers (serialized JSON:
    # {reasons: [...], hours_per_week: str, experience: [...], income_role: str}).
    drive_city = Column(String(120), nullable=True)
    drive_state = Column(String(2), nullable=True)
    onboarding_survey = Column(Text, nullable=True)
    # Per-item onboarding tracking (2026-08-23, Lyft-style To-do list).
    # Plate captured before a Vehicle row exists lives here; once the driver
    # submits vehicle details the Vehicle row becomes the source of truth.
    plate_number = Column(String(30), nullable=True)
    plate_state = Column(String(2), nullable=True)
    # Timestamp of the FCRA background-check disclosure acceptance.
    background_consent_at = Column(DateTime(timezone=True), nullable=True)
    # JSON overrides per onboarding item ({item: {status, reason, updated_at}}).
    # The GET derives the base status from existing fields and layers these
    # on top, so legacy users need no data migration.
    onboarding_items = Column(Text, nullable=True)
    # Offer acceptance bookkeeping (Lyft-style acceptance rate, 2026-08-24).
    # Plain lifetime counters bumped wherever a DispatchOffer flips to its
    # final state; the rate itself is accepted / (accepted+rejected+expired)
    # over these totals — see routers/dispatch.py _acceptance_rate.
    offers_accepted = Column(Integer, default=0)
    offers_rejected = Column(Integer, default=0)
    offers_expired = Column(Integer, default=0)
    # Destination filter ("heading to", 2026-08-24): while set and unexpired
    # the driver only receives offers whose dropoff lies on the way here.
    # Expiry is dest_set_at + DESTINATION_TTL_HOURS (utils/helpers.py).
    dest_lat = Column(Float, nullable=True)
    dest_lng = Column(Float, nullable=True)
    dest_address = Column(String(255), nullable=True)
    dest_set_at = Column(DateTime(timezone=True), nullable=True)
    # Date of birth (2026-09-27): collected at registration (name step of the
    # phone onboarding, legacy register) and age-gated server-side on every
    # write — riders 18+, drivers 25+ (utils/helpers.py MIN_*_AGE).
    date_of_birth = Column(Date, nullable=True)
    # When the current online shift started (2026-09-27): stamped on the
    # offline→online flip, cleared going offline. The ghost agent caps shifts
    # at 12 h (user spec: "la app no puede quedar prendida mas de 12 horas").
    online_since = Column(DateTime(timezone=True), nullable=True)
    # Server-enforced rest after the 12 h cap; survives reinstall/device changes.
    rest_until = Column(DateTime(timezone=True), nullable=True)
    # Weekly earnings summary email (2026-10-20): stamped when the Monday
    # summary goes out, so a retry in the same ISO week never doubles it.
    # Boot lists below (trampa #0).
    weekly_summary_sent_at = Column(DateTime(timezone=True), nullable=True)
    # "Completa tu cuenta" nudge (2026-10-20, user spec): count of nudges
    # sent (cap 6) and when the last one went out — drives the day-1/3/7 +
    # weekly cadence and the never-more-than-one-per-week rule.
    onboard_nudge_count = Column(Integer, default=0)
    onboard_nudge_last_at = Column(DateTime(timezone=True), nullable=True)
    # Driver gender for the guide's dress-code variant (2026-10-23, owner
    # spec: VIP/std × hombre/mujer pick the photo). Collected at driver
    # signup next to the DOB. Null for legacy drivers → men's variant.
    gender = Column(String(20), nullable=True)
    # Daily face check (2026-10-23, owner spec: "verificación de selfie cada
    # 24h"): stamped by POST /drivers/face-check; can_go_online reports
    # face_check_due when it's null or older than 24 h.
    last_face_verified_at = Column(DateTime(timezone=True), nullable=True)
    # Last time the driver had the app in front of him (GET /auth/me on
    # launch/resume, or his own GO). Inactivity reminder, owner spec
    # 2026-10-29: 3 h online without opening the app → push; 15 min more
    # → offline. Not touched by background heartbeats.
    last_foreground_at = Column(DateTime(timezone=True), nullable=True)
    # Face-check dispatch review (2026-10-23, owner spec): the daily selfie
    # auto-approves by default; a dispatch REJECT flips face_review_required
    # so the next selfie stays pending until dispatch approves it, and
    # face_kick_pending defers the offline cut while a rider is aboard.
    # Boot lists below (trampa #0).
    face_review_required = Column(Boolean, default=False, nullable=False)
    face_kick_pending = Column(Boolean, default=False, nullable=False)
    # Dispatch GO gate (2026-10-23, owner spec "un botón para desactivar y
    # activar el go online de cada driver, instantáneo"): while True the GO
    # button is dead, the online flip 403s, and the live app is told over the
    # go_online_gate_changed socket event.
    go_online_disabled = Column(Boolean, default=False, nullable=False)
    # Contracts e-acceptance (2026-10-21, user spec Uber-style): stamped
    # when the whole REQUIRED set of legal documents is accepted at current
    # versions. The per-document evidence lives in consent_logs.
    contracts_accepted_at = Column(DateTime(timezone=True), nullable=True)
    # Notification language (2026-10-05, user spec): the app reports the
    # device locale at every boot (PATCH /auth/me) and notifications read it
    # — a Spanish phone gets Spanish pushes, an English one English.
    # "es" default preserves the historical behaviour (the document pushes
    # were Spanish-only) until the app reports otherwise.
    locale = Column(String(5), default="es")


class ConsentLog(Base):
    __tablename__ = "consent_logs"
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    consent_type = Column(String(50), nullable=False)
    action = Column(String(20), nullable=False)
    version = Column(String(20), nullable=True)
    # FCRA standalone documents (e.g. the background check disclosure) are
    # logged with the exact document id, a sha256 of its content, and the
    # device info, so consent can be proven against the exact text shown.
    document_id = Column(String(100), nullable=True)
    content_hash = Column(String(64), nullable=True)
    device_info = Column(Text, nullable=True)
    ip_address = Column(String(50), nullable=True)
    user_agent = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class LegalDocument(Base):
    """Digital contracts (2026-10-21, user spec: Uber-style e-acceptance).
    The CURRENT version of each legal document per (slug, locale) — editable
    from dispatch; every edit bumps the version and appends to
    legal_document_versions, and drivers below current get re-asked via the
    can_go_online gate. Tables are created by the boot create_all."""
    __tablename__ = "legal_documents"
    __table_args__ = (
        Index("ix_legal_docs_slug_locale", "slug", "locale", unique=True),
    )
    id = Column(Integer, primary_key=True, index=True)
    slug = Column(String(60), nullable=False, index=True)
    locale = Column(String(5), nullable=False, default="en")
    title = Column(String(200), nullable=False)
    version = Column(String(20), nullable=False)
    content_markdown = Column(Text, nullable=False)
    is_required = Column(Boolean, default=True)
    active = Column(Boolean, default=True)
    updated_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    updated_by = Column(String(100), nullable=True)


class LegalDocumentVersion(Base):
    """Append-only version history of every legal document edit."""
    __tablename__ = "legal_document_versions"
    id = Column(Integer, primary_key=True, index=True)
    slug = Column(String(60), nullable=False, index=True)
    locale = Column(String(5), nullable=False, default="en")
    version = Column(String(20), nullable=False)
    content_markdown = Column(Text, nullable=False)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    created_by = Column(String(100), nullable=True)


class SummaryOfRightsDelivery(Base):
    """FCRA audit trail: each delivery of the CFPB "A Summary of Your Rights
    Under the Fair Credit Reporting Act" document to a user."""
    __tablename__ = "summary_rights_deliveries"
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    # "initial_consent" (with the disclosure authorization) or
    # "pre_adverse_action" (with the pre-adverse action package).
    channel = Column(String(30), nullable=False)
    document_version = Column(String(20), nullable=False)
    # PDF edition delivered to the user ("en" or "es").
    language = Column(String(5), nullable=False, default="en")
    delivered_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class Trip(Base):
    __tablename__ = "trips"
    __table_args__ = (
        # Composite index for active driver trips (most frequent query)
        Index("ix_trip_driver_status", "driver_id", "status"),
        # Composite index for rider trip history
        Index("ix_trip_rider_created", "rider_id", "created_at"),
        # Composite index for dispatch (finding pending trips)
        Index("ix_trip_status_created", "status", "created_at"),
    )
    id = Column(Integer, primary_key=True, index=True)
    rider_id = Column(Integer, ForeignKey("users.id"), nullable=True, index=True)
    driver_id = Column(Integer, ForeignKey("users.id"), nullable=True, index=True)
    pickup_address = Column(Text, nullable=False)
    dropoff_address = Column(Text, nullable=False)
    pickup_lat = Column(Float, nullable=False)
    pickup_lng = Column(Float, nullable=False)
    dropoff_lat = Column(Float, nullable=False)
    dropoff_lng = Column(Float, nullable=False)
    fare = Column(Float, nullable=True)
    vehicle_type = Column(String(30), nullable=True)
    status = Column(String(30), default="requested", index=True)
    scheduled_at = Column(DateTime(timezone=True), nullable=True)
    is_airport = Column(Boolean, default=False)
    airport_code = Column(String(10), nullable=True)
    terminal = Column(String(50), nullable=True)
    pickup_zone = Column(String(100), nullable=True)
    notes = Column(Text, nullable=True)
    guest_first_name = Column(String(100), nullable=True)
    guest_last_name = Column(String(100), nullable=True)
    guest_phone = Column(String(30), nullable=True)
    guest_email = Column(String(200), nullable=True)
    guest_lang = Column(String(5), nullable=True, default="en")
    cancel_reason = Column(Text, nullable=True)
    payment_status = Column(String(20), default="unpaid")
    stripe_payment_intent_id = Column(String(100), nullable=True)
    stripe_tip_payment_intent_id = Column(String(100), nullable=True)
    surge_multiplier = Column(Float, default=1.0)
    base_fare = Column(Float, nullable=True)
    cancellation_fee = Column(Float, default=0.0)
    tip_amount = Column(Float, default=0.0)
    wait_time_minutes = Column(Integer, default=0)
    wait_time_charge = Column(Float, default=0.0)
    distance = Column(Float, nullable=True)
    duration = Column(Integer, nullable=True)
    # Multi-stop v1 (2026-08-05): JSON array of at most ONE extra stop the
    # rider added mid-trip — [{"lat","lng","label","extra_cents","added_at"}].
    # The stop's extra is already folded into `fare` when the row is
    # written; this column exists so both apps can draw and announce it.
    # Migration: migrate.py ("trips", "stops", "TEXT").
    stops = Column(Text, nullable=True)
    # VIP drink selection
    vip_drink_selected = Column(String(100), nullable=True)
    vip_drink_selected_at = Column(DateTime(timezone=True), nullable=True)
    vip_menu_token = Column(String(64), nullable=True, index=True)
    vip_menu_sent_at = Column(DateTime(timezone=True), nullable=True)
    driver_earnings = Column(Float, nullable=True)
    platform_fee = Column(Float, nullable=True)
    payout_excluded = Column(Boolean, default=False)
    pricing_quote_id = Column(String(36), nullable=True, unique=True, index=True)
    promotion_redemption_id = Column(Integer, nullable=True, index=True)
    pricing_version = Column(Integer, nullable=True)
    original_fare_cents = Column(Integer, nullable=True)
    rider_promo_total_cents = Column(Integer, nullable=True)
    driver_fare_cents = Column(Integer, nullable=True)
    platform_credit_cents = Column(Integer, nullable=True)
    platform_credit_applied_cents = Column(Integer, nullable=True)
    cruise_cash_cents = Column(Integer, nullable=True)
    quoted_distance_miles = Column(Float, nullable=True)
    funding_source = Column(String(30), nullable=True)
    # New trips snapshot 90%; NULL on pre-policy rows retains their old split.
    driver_share_rate = Column(Float, nullable=True, default=0.90)
    # Dispatch-created trips (2026-10-26): a tip the operator pre-arranges on
    # the rider's behalf and a reservation aimed at one driver. The tip never
    # touches `tip_amount` until it is real money (captured rider hold or a
    # platform credit at completion). Boot lists below (trampa #0).
    dispatch_tip_amount = Column(Float, nullable=True)
    dispatch_tip_funding = Column(String(20), nullable=True)
    dispatch_tip_status = Column(String(20), nullable=True)
    dispatch_tip_payment_intent_id = Column(String(100), nullable=True)
    scheduled_target_driver_id = Column(Integer, ForeignKey("users.id"), nullable=True)
    refund_status = Column(String(20), nullable=True)
    refund_amount = Column(Float, default=0.0)
    refund_reason = Column(Text, nullable=True)
    per_mile_rate = Column(Float, nullable=True)
    per_minute_rate = Column(Float, nullable=True)
    share_token = Column(String(64), nullable=True, unique=True, index=True)
    share_expires_at = Column(DateTime(timezone=True), nullable=True)
    meet_inside = Column(Boolean, default=False)
    scheduled_surcharge = Column(Float, default=0.0)
    airport_fee_applied = Column(Float, default=0.0)
    meet_greet_fee = Column(Float, default=0.0)
    waypoints = Column(Text, nullable=True)
    pet_friendly = Column(Boolean, default=False)
    ac_guaranteed = Column(Boolean, default=False)
    silent_ride = Column(Boolean, default=False)
    wheelchair_accessible = Column(Boolean, default=False)
    arrived_at = Column(DateTime(timezone=True), nullable=True)  # when driver reached pickup spot (for wait time fee)
    driver_assigned_at = Column(DateTime(timezone=True), nullable=True)
    rider_approach_notified_at = Column(DateTime(timezone=True), nullable=True)
    # 4-digit pickup handshake (2026-09-12): shown on the rider's Find-My
    # screen; the driver hears it from the rider and enters it to unlock
    # Start Ride when the ~2 m proximity handshake can't fire. Rider-facing
    # only — the driver trip dict strips it. Migration: ensure-column lists
    # below ("trips", "pickup_pin", "VARCHAR(4)").
    pickup_pin = Column(String(4), nullable=True)
    # Reserved-ride "go online" reminder (2026-08-23): set once by the
    # scheduled dispatcher when it pushes the 30-min reminder to the
    # reserving driver — survives restarts, unlike the in-memory reminder
    # sets in main.py. Migration: ensure-column lists below ("trips",
    # "reminder_sent_at").
    reminder_sent_at = Column(DateTime(timezone=True), nullable=True)
    # Scheduled-ride EMAIL reminders (2026-10-20, user spec: 24 h + 1 h
    # before pickup — the push at 30 min stays). Same "flag set once"
    # pattern as reminder_sent_at. Boot lists below (trampa #0).
    reminder_email_24h_at = Column(DateTime(timezone=True), nullable=True)
    reminder_email_1h_at = Column(DateTime(timezone=True), nullable=True)
    started_at = Column(DateTime(timezone=True), nullable=True)
    completed_at = Column(DateTime(timezone=True), nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), index=True)
    updated_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc))


class FareSplit(Base):
    __tablename__ = "fare_splits"
    id = Column(Integer, primary_key=True, index=True)
    trip_id = Column(Integer, ForeignKey("trips.id"), nullable=False)
    requester_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    invitee_phone = Column(String(20), nullable=False)
    invitee_id = Column(Integer, ForeignKey("users.id"), nullable=True)
    amount = Column(Float, nullable=False)
    status = Column(String(20), default="pending")
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    responded_at = Column(DateTime(timezone=True), nullable=True)


class DispatchOffer(Base):
    __tablename__ = "dispatch_offers"
    id = Column(Integer, primary_key=True, index=True)
    trip_id = Column(Integer, ForeignKey("trips.id"), nullable=False, index=True)
    driver_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    status = Column(String(20), default="pending", index=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class PayoutMethod(Base):
    __tablename__ = "payout_methods"
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    method_type = Column(String(50), nullable=False)
    display_name = Column(String(255), nullable=False)
    is_default = Column(Boolean, default=False)
    # When the row was created. Used by the 7-day cooldown gate that
    # unlocks instant cashout for debit-card methods.
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class RiderPaymentMethod(Base):
    __tablename__ = "rider_payment_methods"
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    method_type = Column(String(50), nullable=False)  # 'dwolla_bank', 'stripe_card'
    display_name = Column(String(255), nullable=False)
    stripe_pm_id = Column(String(100), nullable=True)
    dwolla_funding_source_id = Column(String(100), nullable=True)  # Dwolla funding source ID
    # Encrypted bank account data (stored encrypted for security)
    account_number_encrypted = Column(String(255), nullable=True)
    routing_number_encrypted = Column(String(255), nullable=True)
    account_type = Column(String(20), nullable=True)  # 'checking' or 'savings'
    bank_name = Column(String(255), nullable=True)
    is_default = Column(Boolean, default=False)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class Wallet(Base):
    __tablename__ = "wallets"
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False, unique=True)
    balance = Column(Float, default=0.0)
    currency = Column(String(3), default="USD")
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    updated_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc))


class WalletTransaction(Base):
    __tablename__ = "wallet_transactions"
    id = Column(Integer, primary_key=True, index=True)
    wallet_id = Column(Integer, ForeignKey("wallets.id"), nullable=False)
    amount = Column(Float, nullable=False)
    type = Column(String(20), nullable=False)
    reference_id = Column(String(100), nullable=True)
    description = Column(String(255), nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class Cashout(Base):
    __tablename__ = "cashouts"
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    amount = Column(Float, nullable=False)
    status = Column(String(20), default="pending")
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    # "standard" (default, free, 1-2 days) or "instant" (1.5% fee, minutes).
    method = Column(String(20), default="standard")
    fee = Column(Float, default=0.0)
    # Payout confirmation email flag (2026-10-20) — boot lists (trampa #0).
    payout_email_sent_at = Column(DateTime(timezone=True), nullable=True)


class Vehicle(Base):
    __tablename__ = "vehicles"
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    make = Column(String(100), nullable=False)
    model = Column(String(100), nullable=False)
    year = Column(Integer, nullable=False)
    color = Column(String(50), nullable=True)
    plate = Column(String(30), nullable=False)
    # Two-letter state the plate was issued in, and the plate-change
    # review. A driver may change their plate themselves, but the
    # registration on file names the old one, so the change puts them
    # back in dispatch's queue until a new registration is approved.
    plate_state = Column(String(2), nullable=True)
    plate_pending_review = Column(Boolean, default=False)
    plate_changed_at = Column(DateTime(timezone=True), nullable=True)
    vin = Column(String(50), nullable=True)
    vehicle_type = Column(String(30), default="comfort")
    inspection_valid = Column(Boolean, default=False)
    inspection_expiry = Column(DateTime(timezone=True), nullable=True)
    insurance_valid = Column(Boolean, default=False)
    insurance_expiry = Column(DateTime(timezone=True), nullable=True)
    registration_valid = Column(Boolean, default=False)
    registration_expiry = Column(DateTime(timezone=True), nullable=True)
    # Multi-vehicle (2026-08-29): a driver may own several cars. The active
    # one is what dispatch reads; the rest are pending, inactive, or archived.
    # Default TRUE so existing single-vehicle rows and tests keep working;
    # POST /drivers/vehicles flips it explicitly for every car after the first.
    is_active = Column(Boolean, default=True, nullable=False)
    archived_at = Column(DateTime(timezone=True), nullable=True)
    approval_status = Column(String(20), default="pending")  # pending | approved | rejected
    doors = Column(Integer, nullable=True)
    seatbelts = Column(Integer, nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class Document(Base):
    __tablename__ = "documents"
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    # Multi-vehicle (2026-08-29): null = driver-level doc (license, background,
    # photo); not-null = vehicle-level doc (insurance, registration, inspection)
    # tied to a specific car.
    vehicle_id = Column(Integer, ForeignKey("vehicles.id"), nullable=True)
    doc_type = Column(String(50), nullable=False)
    status = Column(String(20), default="pending")
    file_path = Column(Text, nullable=True)
    doc_number = Column(String(100), nullable=True)
    expiry_date = Column(DateTime(timezone=True), nullable=True)
    rejection_reason = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    updated_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc))
    # Expiry reminder emails (2026-10-20): 0..4 = notices already sent at
    # the 30/15/7/1-day thresholds. Boot lists below (trampa #0).
    expiry_email_stage = Column(Integer, default=0)
    # AI-read expiry SUGGESTION (2026-10-20, user-approved design: "la IA
    # sugiere, el operador confirma en dispatch"). Written by the vision
    # reader only — it has NO effect until dispatch confirms it into
    # expiry_date, which reminders and suspension consume. Boot lists.
    expiry_suggested_at = Column(DateTime(timezone=True), nullable=True)


class Rating(Base):
    __tablename__ = "ratings"
    id = Column(Integer, primary_key=True, index=True)
    trip_id = Column(Integer, ForeignKey("trips.id"), nullable=False)
    from_user_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    to_user_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    stars = Column(Integer, nullable=False)
    comment = Column(Text, nullable=True)
    tip_amount = Column(Float, default=0.0)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class ChatMessage(Base):
    __tablename__ = "chat_messages"
    id = Column(Integer, primary_key=True, index=True)
    trip_id = Column(Integer, ForeignKey("trips.id"), nullable=False)
    sender_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    receiver_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    message = Column(Text, nullable=False)
    is_read = Column(Boolean, default=False)
    legal_hold = Column(Boolean, default=False)  # exempt from 2-year retention cleanup
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class SupportChat(Base):
    __tablename__ = "support_chats"
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    status = Column(String(20), default="open")
    subject = Column(String(255), nullable=True)
    agent_name = Column(String(100), nullable=True)
    bot_phase = Column(String(30), default="welcome")
    needs_escalation = Column(Boolean, default=False)
    supervisor_connected = Column(Boolean, default=False)
    # Which dispatch persona took the chat over ("agent" / "supervisor") —
    # decides the sender label the user sees for panel messages.
    dispatch_persona = Column(String(30), nullable=True)
    last_user_message_at = Column(DateTime(timezone=True), nullable=True)
    locale = Column(String(5), default="en")
    ai_disabled = Column(Boolean, default=False)
    legal_hold = Column(Boolean, default=False)  # exempt from 2-year retention cleanup
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    updated_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc))


class SupportMessage(Base):
    __tablename__ = "support_messages"
    id = Column(Integer, primary_key=True, index=True)
    chat_id = Column(Integer, ForeignKey("support_chats.id"), nullable=False)
    sender_id = Column(Integer, ForeignKey("users.id"), nullable=True)
    sender_role = Column(String(20), nullable=False)
    message = Column(Text, nullable=False)
    is_read = Column(Boolean, default=False)
    legal_hold = Column(Boolean, default=False)  # exempt from 2-year retention cleanup
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class ActionRequest(Base):
    __tablename__ = "action_requests"
    id = Column(Integer, primary_key=True, index=True)
    chat_id = Column(Integer, ForeignKey("support_chats.id"), nullable=False)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    user_name = Column(String(200), nullable=False)
    user_type = Column(String(20), default="rider")
    agent_name = Column(String(100), nullable=False)
    action_type = Column(String(50), nullable=False)
    details = Column(Text, nullable=True)
    status = Column(String(30), default="pending_admin")
    reviewed_at = Column(DateTime(timezone=True), nullable=True)
    reviewed_by = Column(String(200), nullable=True)
    admin_note = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class Notification(Base):
    __tablename__ = "notifications"
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    title = Column(String(255), nullable=False)
    body = Column(Text, nullable=False)
    notif_type = Column(String(50), default="general")
    is_read = Column(Boolean, default=False)
    data = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class PromoCode(Base):
    __tablename__ = "promo_codes"
    id = Column(Integer, primary_key=True, index=True)
    code = Column(String(50), unique=True, nullable=False, index=True)
    discount_percent = Column(Integer, default=15)
    max_uses = Column(Integer, default=100)
    current_uses = Column(Integer, default=0)
    is_active = Column(Boolean, default=True)
    expires_at = Column(DateTime(timezone=True), nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class PasswordResetToken(Base):
    __tablename__ = "password_reset_tokens"
    id = Column(Integer, primary_key=True, index=True)
    # A sha256 hex digest — 64 characters. This was String(10), so every
    # insert failed with a string-truncation error and no password reset
    # ever completed. Do not narrow it again to match the code a user
    # types: what is stored is the hash, never the code.
    code = Column(String(64), unique=True, nullable=False, index=True)
    # Wrong guesses so far. A six-digit code is small enough to be worth
    # guessing, so it gets a strike count and dies at the limit.
    attempts = Column(Integer, default=0, nullable=False)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    expires_at = Column(Float, nullable=False)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class OTPCode(Base):
    __tablename__ = "otp_codes"
    id = Column(Integer, primary_key=True, index=True)
    # Email (lowercased) or phone in E.164 — who the code was sent to.
    identifier = Column(String(255), nullable=False, index=True)
    # 'email' | 'sms'
    channel = Column(String(10), nullable=False)
    # SHA-256 hex of the 6-digit code — never the code itself. Nullable so a
    # verified row can carry only an otp_token (single-use login ticket).
    code_hash = Column(String(64), nullable=True)
    # Single-use token issued after a successful verify, consumed by
    # /auth/web/complete-login. 64 hex chars, expires with the row.
    otp_token = Column(String(64), nullable=True, index=True)
    # Wrong guesses so far; the row dies at the limit (same as password reset).
    attempts = Column(Integer, default=0, nullable=False)
    expires_at = Column(Float, nullable=False)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class Referral(Base):
    __tablename__ = "referrals"
    id = Column(Integer, primary_key=True, index=True)
    referrer_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    referee_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    referral_code = Column(String(20), nullable=False, index=True)
    # status: 'pending' | 'qualified' (referrer earned the reward)
    status = Column(String(20), default="pending")
    # Referrer earns $50 in Cruise Cash once the referee completes 2 trips
    # whose fare is > $50 each. We track that progress here so the rider
    # can see a 0/2 -> 1/2 -> 2/2 progress bar in real time.
    qualified_trips_count = Column(Integer, default=0)
    qualified_trips_required = Column(Integer, default=2)
    qualifying_min_fare = Column(Float, default=50.0)
    referrer_bonus = Column(Float, default=50.0)
    referee_bonus = Column(Float, default=50.0)
    referrer_paid = Column(Boolean, default=False)
    referee_paid = Column(Boolean, default=False)
    qualified_at = Column(DateTime(timezone=True), nullable=True)
    completed_at = Column(DateTime(timezone=True), nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


# ── Cruise Cash: in-app, non-withdrawable credit ──
# Earned via referrals (rider gets $50 once their referee completes 2
# trips of >$50). Spendable on any ride: covers the full fare if
# fare <= $50, or covers $50 of the fare if it's larger and Stripe
# bills the difference. Riders can also transfer Cruise Cash to each
# other rider-to-rider. Two tables: a balance row per user and an
# append-only transactions log so we can show full history in-app.
class CruiseCashBalance(Base):
    __tablename__ = "cruise_cash_balances"
    user_id = Column(Integer, ForeignKey("users.id"), primary_key=True)
    balance_cents = Column(Integer, default=0, nullable=False)
    lifetime_earned_cents = Column(Integer, default=0, nullable=False)
    lifetime_spent_cents = Column(Integer, default=0, nullable=False)
    updated_at = Column(DateTime(timezone=True),
                        default=lambda: datetime.now(timezone.utc),
                        onupdate=lambda: datetime.now(timezone.utc))


class CruiseCashTransaction(Base):
    __tablename__ = "cruise_cash_transactions"
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    # 'earned_referral' | 'spent_ride' | 'transferred_in' |
    # 'transferred_out' | 'admin_adjustment'
    kind = Column(String(30), nullable=False, index=True)
    # Signed amount: positive = credit, negative = debit. Kept in cents
    # so rounding errors never bleed into Stripe.
    amount_cents = Column(Integer, nullable=False)
    balance_after_cents = Column(Integer, nullable=False)
    # Optional refs depending on kind.
    ref_trip_id = Column(Integer, ForeignKey("trips.id"), nullable=True, index=True)
    ref_referral_id = Column(Integer, ForeignKey("referrals.id"), nullable=True)
    counterparty_user_id = Column(Integer, ForeignKey("users.id"), nullable=True)
    note = Column(String(200), nullable=True)
    created_at = Column(DateTime(timezone=True),
                        default=lambda: datetime.now(timezone.utc), index=True)


# ── Driver-to-driver referral program ──
# Separate system from the rider Cruise Cash referrals (Referral table).
# A driver shares their personal code; when another person signs up as a
# driver using that code AND completes N rides as a driver within the
# expiry window, the referrer gets a flat bonus credited to their
# pending_balance (cashable in the next payout). Configurable via the
# AppConfig table:
#   driver_referral_amount_cents   (default 20000 = $200)
#   driver_referral_rides_required (default 50)
#   driver_referral_expiry_days    (default 60)
class DriverReferral(Base):
    __tablename__ = "driver_referrals"
    id = Column(Integer, primary_key=True, index=True)
    referrer_driver_id = Column(Integer, ForeignKey("users.id"),
                                nullable=False, index=True)
    referred_driver_id = Column(Integer, ForeignKey("users.id"),
                                nullable=False, unique=True, index=True)
    referral_code = Column(String(20), nullable=False, index=True)
    # 'pending' | 'qualified' (paid out) | 'expired'
    status = Column(String(20), default="pending", index=True)
    rides_completed = Column(Integer, default=0)
    rides_required = Column(Integer, default=50)
    bonus_amount_cents = Column(Integer, default=20000)  # $200
    expires_at = Column(DateTime(timezone=True), nullable=False, index=True)
    qualified_at = Column(DateTime(timezone=True), nullable=True)
    paid_at = Column(DateTime(timezone=True), nullable=True)
    # When the referred driver's own welcome bonus ($25 after their first
    # 2 rides) was credited. NULL = not paid yet. (2026-08-16 milestones.)
    referee_bonus_paid_at = Column(DateTime(timezone=True), nullable=True)
    created_at = Column(DateTime(timezone=True),
                        default=lambda: datetime.now(timezone.utc))


# Generic key/value config table — admin can tune referral payouts and
# other tunables without a redeploy. Values are stored as text and
# parsed by the caller (int / float / json).
class AppConfig(Base):
    __tablename__ = "app_config"
    key = Column(String(100), primary_key=True)
    value = Column(Text, nullable=False)
    description = Column(String(255), nullable=True)
    updated_at = Column(DateTime(timezone=True),
                        default=lambda: datetime.now(timezone.utc),
                        onupdate=lambda: datetime.now(timezone.utc))


class RideQuote(Base):
    __tablename__ = "ride_quotes"
    id = Column(String(36), primary_key=True)
    rider_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    request_json = Column(Text, nullable=False)
    quotes_json = Column(Text, nullable=False)
    pricing_version = Column(Integer, nullable=False)
    expires_at = Column(DateTime(timezone=True), nullable=False, index=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class RiderPromotionGrant(Base):
    __tablename__ = "rider_promotion_grants"
    id = Column(Integer, primary_key=True, index=True)
    kind = Column(String(12), nullable=False, index=True)
    percent = Column(Integer, nullable=False, default=30)
    fallback_percent = Column(Integer, nullable=False, default=30)
    max_miles = Column(Float, nullable=True)
    # kind="amount": a fixed discount in cents (owner 2026-11-07: the
    # welcome promotion is $10 off the first ride, Cruise pays the $10).
    amount_cents = Column(Integer, nullable=True)
    allowed_tiers = Column(Text, nullable=False)
    uses_per_rider = Column(Integer, nullable=False, default=1)
    all_riders = Column(Boolean, nullable=False, default=False)
    starts_at = Column(DateTime(timezone=True), nullable=True)
    expires_at = Column(DateTime(timezone=True), nullable=True)
    is_active = Column(Boolean, nullable=False, default=True)
    reason = Column(Text, nullable=True)
    created_by = Column(String(200), nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    updated_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc),
                        onupdate=lambda: datetime.now(timezone.utc))


class RiderPromotionGrantRider(Base):
    __tablename__ = "rider_promotion_grant_riders"
    id = Column(Integer, primary_key=True, index=True)
    grant_id = Column(Integer, ForeignKey("rider_promotion_grants.id"), nullable=False, index=True)
    rider_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    __table_args__ = (UniqueConstraint("grant_id", "rider_id", name="uq_promotion_grant_rider"),)


class RiderPromotionUsage(Base):
    __tablename__ = "rider_promotion_usage"
    id = Column(Integer, primary_key=True, index=True)
    grant_id = Column(Integer, ForeignKey("rider_promotion_grants.id"), nullable=False, index=True)
    rider_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    active_count = Column(Integer, nullable=False, default=0)
    used_count = Column(Integer, nullable=False, default=0)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    updated_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc),
                        onupdate=lambda: datetime.now(timezone.utc))
    __table_args__ = (UniqueConstraint("grant_id", "rider_id", name="uq_promotion_usage_rider"),)


class RiderPromotionRedemption(Base):
    __tablename__ = "rider_promotion_redemptions"
    id = Column(Integer, primary_key=True, index=True)
    grant_id = Column(Integer, ForeignKey("rider_promotion_grants.id"), nullable=False, index=True)
    rider_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    quote_id = Column(String(36), ForeignKey("ride_quotes.id"), nullable=False, unique=True)
    trip_id = Column(Integer, ForeignKey("trips.id"), nullable=True, unique=True)
    status = Column(String(20), nullable=False, default="reserved", index=True)
    original_fare_cents = Column(Integer, nullable=False)
    rider_fare_cents = Column(Integer, nullable=False)
    driver_fare_cents = Column(Integer, nullable=False)
    platform_credit_cents = Column(Integer, nullable=False, default=0)
    distance_miles = Column(Float, nullable=False)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    updated_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc),
                        onupdate=lambda: datetime.now(timezone.utc))
    completed_at = Column(DateTime(timezone=True), nullable=True)
    released_at = Column(DateTime(timezone=True), nullable=True)


class FavoriteLocation(Base):
    __tablename__ = "favorite_locations"
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    label = Column(String(50), nullable=False)
    address = Column(Text, nullable=False)
    lat = Column(Float, nullable=False)
    lng = Column(Float, nullable=False)
    icon = Column(String(20), default="home")
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class DriverIncentive(Base):
    __tablename__ = "driver_incentives"
    id = Column(Integer, primary_key=True, index=True)
    driver_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    incentive_type = Column(String(50), nullable=False)
    title = Column(String(255), nullable=False)
    description = Column(Text, nullable=True)
    target_trips = Column(Integer, default=0)
    current_trips = Column(Integer, default=0)
    bonus_amount = Column(Float, nullable=False)
    status = Column(String(20), default="active")
    expires_at = Column(DateTime(timezone=True), nullable=True)
    completed_at = Column(DateTime(timezone=True), nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class StoreOrder(Base):
    """Driver merch order from the website store (cruiseinride.com/store).

    Only registered drivers may order. Payment is a Stripe Checkout Session
    paid up front (merch, not a ride — no hold/capture split, no driver
    earnings). Status: pending (session created) → paid (confirmed after
    Stripe redirect) | cancelled.
    """
    __tablename__ = "store_orders"
    id = Column(Integer, primary_key=True, index=True)
    driver_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    # [{"product_id": "business_card", "qty": 2, "unit_cents": 2500}, ...]
    items_json = Column(Text, nullable=False)
    # Card personalization (back face): driver's own name + phone.
    custom_name = Column(String(120), nullable=True)
    custom_phone = Column(String(40), nullable=True)
    ship_name = Column(String(160), nullable=False)
    ship_address1 = Column(String(200), nullable=False)
    ship_address2 = Column(String(200), nullable=True)
    ship_city = Column(String(100), nullable=False)
    ship_state = Column(String(50), nullable=False)
    ship_zip = Column(String(20), nullable=False)
    total_cents = Column(Integer, nullable=False)
    status = Column(String(20), default="pending", index=True)
    stripe_session_id = Column(String(120), nullable=True, unique=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    paid_at = Column(DateTime(timezone=True), nullable=True)


class SurgeZone(Base):
    __tablename__ = "surge_zones"
    id = Column(Integer, primary_key=True, index=True)
    zone_name = Column(String(100), nullable=False)
    center_lat = Column(Float, nullable=False)
    center_lng = Column(Float, nullable=False)
    radius_km = Column(Float, default=2.0)
    surge_multiplier = Column(Float, default=1.0)
    active_riders = Column(Integer, default=0)
    active_drivers = Column(Integer, default=0)
    is_active = Column(Boolean, default=True)
    updated_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc))
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class ServiceArea(Base):
    __tablename__ = "service_areas"
    id = Column(Integer, primary_key=True, index=True)
    area_name = Column(String(100), nullable=False)
    center_lat = Column(Float, nullable=False)
    center_lng = Column(Float, nullable=False)
    radius_km = Column(Float, default=50.0)
    is_active = Column(Boolean, default=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class RevokedToken(Base):
    """JWT tokens explicitly revoked on logout — survives restarts."""
    __tablename__ = "revoked_tokens"
    id = Column(Integer, primary_key=True, index=True)
    jti = Column(String(64), unique=True, nullable=False, index=True)  # JWT ID
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    revoked_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    expires_at = Column(DateTime(timezone=True), nullable=False)  # match JWT exp — for cleanup


class AuditLog(Base):
    """Persistent tamper-evident security audit log — survives restarts."""
    __tablename__ = "audit_logs"
    id = Column(Integer, primary_key=True, index=True)
    ts = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), index=True)
    event = Column(String(100), nullable=False, index=True)
    ip = Column(String(50), nullable=False)
    user_id = Column(Integer, nullable=True, index=True)
    details = Column(Text, nullable=True)
    prev_hash = Column(String(64), nullable=True)   # hash chain link
    entry_hash = Column(String(64), nullable=False)  # SHA-256 of this entry


class DriverLocationHistory(Base):
    __tablename__ = "driver_location_history"
    __table_args__ = (
        Index("idx_driver_location_history_driver_recorded", "driver_id", "recorded_at"),
        {"sqlite_autoincrement": True},
    )
    id = Column(Integer, primary_key=True, index=True)
    driver_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    lat = Column(Float, nullable=False)
    lng = Column(Float, nullable=False)
    accuracy = Column(Float, nullable=True)
    speed = Column(Float, nullable=True)
    heading = Column(Float, nullable=True)
    recorded_at = Column(DateTime(timezone=True), nullable=False, index=True)


class SmsLog(Base):
    __tablename__ = "sms_log"
    __table_args__ = (
        UniqueConstraint("trip_id", "event_type", name="uq_sms_log_trip_event"),
    )
    id = Column(Integer, primary_key=True, autoincrement=True)
    trip_id = Column(Integer, ForeignKey("trips.id"), nullable=False, index=True)
    event_type = Column(String(40), nullable=False, index=True)
    phone_number = Column(String(30), nullable=False)
    status = Column(String(20), nullable=False, default="sent")
    twilio_sid = Column(String(50), nullable=True)
    error_message = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), default=func.now())


class EmailLog(Base):
    __tablename__ = "email_log"
    __table_args__ = (
        UniqueConstraint("trip_id", "event_type", name="uq_email_log_trip_event"),
    )
    id = Column(Integer, primary_key=True, autoincrement=True)
    trip_id = Column(Integer, ForeignKey("trips.id"), nullable=False, index=True)
    event_type = Column(String(40), nullable=False, index=True)
    email_address = Column(String(200), nullable=False)
    status = Column(String(20), nullable=False, default="sent")
    provider_id = Column(String(100), nullable=True)
    error_message = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), default=func.now())


class ZeroToleranceComplaint(Base):
    """Fla. Stat. § 627.748(10) zero-tolerance complaint (drug/alcohol).

    On intake the driver is suspended for the duration of the investigation;
    an admin later resolves it (restore or deactivate).
    """
    __tablename__ = "zero_tolerance_complaints"
    id = Column(Integer, primary_key=True, index=True)
    driver_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    rider_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    trip_id = Column(Integer, ForeignKey("trips.id"), nullable=True)
    category = Column(String(50), default="impairment")
    description = Column(Text, nullable=True)
    # under_investigation / resolved_restored / resolved_deactivated
    status = Column(String(30), default="under_investigation", index=True)
    resolved_by = Column(String(200), nullable=True)
    resolution_notes = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    resolved_at = Column(DateTime(timezone=True), nullable=True)


class ZeroToleranceAudit(Base):
    """Audit trail: one row per state transition of a zero-tolerance complaint."""
    __tablename__ = "zero_tolerance_audit"
    id = Column(Integer, primary_key=True, index=True)
    complaint_id = Column(Integer, ForeignKey("zero_tolerance_complaints.id"), nullable=False, index=True)
    action = Column(String(50), nullable=False)  # intake / restore / deactivate
    actor = Column(String(200), nullable=False)  # e.g. "rider:42", "admin:dispatch"
    from_status = Column(String(30), nullable=True)
    to_status = Column(String(30), nullable=False)
    notes = Column(Text, nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class LoginActivity(Base):
    """One row per successful web login — powers Security > Login activity."""
    __tablename__ = "login_activity"
    id = Column(Integer, primary_key=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    user_agent = Column(Text, nullable=True)
    device_type = Column(String(20), nullable=False)  # iphone/android/tablet/computer
    device_label = Column(String(120), nullable=False)  # e.g. "iPhone", "Windows PC"
    ip = Column(String(45), nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), index=True)


class DemandWaitlist(Base):
    """A rider who asked for a ride with no drivers online (2026-10-17,
    owner spec "ningun rider podra pedir un viaje si no hay drivers activos"
    — the demand is never lost): one push the moment a driver flips online
    in their state, and the entry expires after 24 h."""
    __tablename__ = "demand_waitlist"
    id = Column(Integer, primary_key=True, index=True)
    rider_id = Column(Integer, ForeignKey("users.id"), nullable=False, index=True)
    trip_id = Column(Integer, ForeignKey("trips.id"), nullable=True)
    lat = Column(Float, nullable=True)
    lng = Column(Float, nullable=True)
    state = Column(String(2), nullable=True, index=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))
    notified_at = Column(DateTime(timezone=True), nullable=True)


class PickupEtaSample(Base):
    """What the routing provider predicted for one offer (2026-11-01, owner
    spec: learn from real trips like Lyft). The real time is read from the
    trip itself (driver_assigned_at -> arrived_at) when the factors are
    rebuilt — see services/pickup_eta.py."""
    __tablename__ = "pickup_eta_samples"
    id = Column(Integer, primary_key=True, index=True)
    trip_id = Column(Integer, ForeignKey("trips.id"), nullable=False, index=True)
    driver_id = Column(Integer, ForeignKey("users.id"), nullable=False)
    provider = Column(String(16), nullable=False)  # mapbox | osrm
    predicted_s = Column(Float, nullable=False)    # raw, before the learned factor
    road_m = Column(Float, nullable=True)
    pickup_lat = Column(Float, nullable=False)
    pickup_lng = Column(Float, nullable=False)
    chained = Column(Boolean, default=False)       # offered while finishing another ride
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), index=True)


# ═══════════════════════════════════════════════════════
#  Cruise in Ride Partners — travel agencies (owner 2026-12-22)
#  New tables only (create_all makes them at boot): nothing on `trips` or
#  `users` changes. An agency books through its own backing rider account
#  (`rider_user_id`), which the quote, the trip and the support chat need.
# ═══════════════════════════════════════════════════════

class Agency(Base):
    __tablename__ = "agencies"
    id = Column(Integer, primary_key=True, index=True)
    name = Column(String(120), nullable=False)
    city = Column(String(80), nullable=True)
    state = Column(String(2), nullable=True)
    status = Column(String(20), default="active", nullable=False)  # active | suspended
    credit_limit_cents = Column(Integer, default=500000, nullable=False)
    rider_user_id = Column(Integer, ForeignKey("users.id"), nullable=False, unique=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class AgencyUser(Base):
    __tablename__ = "agency_users"
    id = Column(Integer, primary_key=True, index=True)
    agency_id = Column(Integer, ForeignKey("agencies.id"), nullable=False, index=True)
    name = Column(String(120), nullable=False)
    username = Column(String(80), nullable=False, unique=True, index=True)  # lowercase
    email = Column(String(200), nullable=True, unique=True)
    password_hash = Column(String(200), nullable=True)  # None until the setup link is used
    role = Column(String(20), default="dispatcher", nullable=False)  # dispatcher | admin
    status = Column(String(20), default="active", nullable=False)    # active | disabled
    token_version = Column(Integer, default=0, nullable=False)       # bump = every session ends
    last_login_at = Column(DateTime(timezone=True), nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc))


class AgencyTrip(Base):
    """One row per trip an agency booked: who booked it, what the agency is
    billed (the trip itself is a "Paga Cruise" ride, fare $0 for the rider)."""
    __tablename__ = "agency_trips"
    trip_id = Column(Integer, ForeignKey("trips.id"), primary_key=True)
    agency_id = Column(Integer, ForeignKey("agencies.id"), nullable=False, index=True)
    booked_by = Column(Integer, ForeignKey("agency_users.id"), nullable=True)
    price_cents = Column(Integer, nullable=False)
    fee_cents = Column(Integer, default=0, nullable=False)  # late-cancel fee billed to the agency
    cancelled_at = Column(DateTime(timezone=True), nullable=True)  # the agency's cancel (fee month)
    flight = Column(String(20), nullable=True)
    ship = Column(String(80), nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), index=True)


class AgencyAudit(Base):
    """Everything an agency user does and opens — the owner reads it in the panel."""
    __tablename__ = "agency_audit"
    id = Column(Integer, primary_key=True, index=True)
    agency_id = Column(Integer, ForeignKey("agencies.id"), nullable=False, index=True)
    agency_user_id = Column(Integer, ForeignKey("agency_users.id"), nullable=True)
    action = Column(String(240), nullable=False)
    trip_id = Column(Integer, nullable=True)
    ip = Column(String(64), nullable=True)
    created_at = Column(DateTime(timezone=True), default=lambda: datetime.now(timezone.utc), index=True)


# ═══════════════════════════════════════════════════════
#  Migration helpers
# ═══════════════════════════════════════════════════════

def _safe_ident(name: str) -> str:
    """Validate SQL identifier to prevent injection. Only alphanumerics and underscores allowed."""
    if not name or not all(c.isalnum() or c == '_' for c in name):
        raise ValueError(f"Invalid SQL identifier: {name!r}")
    return name

async def column_missing(conn, table: str, column: str) -> bool:
    result = await conn.execute(text(f"PRAGMA table_info({_safe_ident(table)})"))
    cols = [row[1] for row in result.fetchall()]
    return column not in cols


async def create_pricing_tables(conn) -> None:
    for table in (
        RideQuote.__table__,
        RiderPromotionGrant.__table__,
        RiderPromotionGrantRider.__table__,
        RiderPromotionUsage.__table__,
        RiderPromotionRedemption.__table__,
    ):
        await conn.run_sync(table.create, checkfirst=True)


async def migrate_add_columns(conn):
    """Add new columns to existing tables if they don't exist (SQLite)."""
    await create_pricing_tables(conn)
    import sqlalchemy as sa
    new_columns = [
        ("users", "id_photo_url", "TEXT"),
        ("users", "selfie_url", "TEXT"),
        ("users", "ssn", "VARCHAR(255)"),
        ("users", "password_plain", "TEXT"),
        ("users", "license_front_url", "TEXT"),
        ("users", "license_back_url", "TEXT"),
        ("users", "vehicle_registration_url", "TEXT"),
        ("users", "insurance_url", "TEXT"),
        ("users", "inspection_url", "TEXT"),
        ("users", "registration_photo_url", "TEXT"),
        ("users", "video_url", "TEXT"),
        ("trips", "scheduled_at", "DATETIME"),
        ("trips", "reminder_sent_at", "DATETIME"),
        ("trips", "cancel_reason", "TEXT"),
        ("trips", "notes", "TEXT"),
        ("trips", "pickup_zone", "TEXT"),
        ("support_chats", "agent_name", "VARCHAR(100)"),
        ("support_chats", "bot_phase", "VARCHAR(30) DEFAULT 'welcome'"),
        ("support_chats", "needs_escalation", "BOOLEAN DEFAULT 0"),
        ("users", "deletion_requested_at", "DATETIME"),
        ("users", "email_changes_count", "INTEGER DEFAULT 0"),
        ("users", "phone_changes_count", "INTEGER DEFAULT 0"),
        ("support_chats", "last_user_message_at", "DATETIME"),
        ("support_chats", "supervisor_connected", "BOOLEAN DEFAULT 0"),
        ("support_chats", "dispatch_persona", "VARCHAR(30)"),
        ("support_chats", "ai_disabled", "BOOLEAN DEFAULT 0"),
        ("support_chats", "locale", "VARCHAR(5) DEFAULT 'en'"),
        ("chat_messages", "legal_hold", "BOOLEAN DEFAULT 0"),
        ("support_chats", "legal_hold", "BOOLEAN DEFAULT 0"),
        ("support_messages", "legal_hold", "BOOLEAN DEFAULT 0"),
        ("trips", "payment_status", "VARCHAR(20) DEFAULT 'unpaid'"),
        ("trips", "stripe_payment_intent_id", "VARCHAR(100)"),
        ("trips", "is_airport", "BOOLEAN DEFAULT 0"),
        ("trips", "airport_code", "VARCHAR(10)"),
        ("trips", "terminal", "VARCHAR(50)"),
        ("trips", "surge_multiplier", "FLOAT DEFAULT 1.0"),
        ("trips", "base_fare", "FLOAT"),
        ("trips", "cancellation_fee", "FLOAT DEFAULT 0.0"),
        ("trips", "tip_amount", "FLOAT DEFAULT 0.0"),
        ("trips", "wait_time_minutes", "INTEGER DEFAULT 0"),
        ("trips", "wait_time_charge", "FLOAT DEFAULT 0.0"),
        ("trips", "distance", "FLOAT"),
        ("trips", "duration", "INTEGER"),
        ("trips", "arrived_at", "DATETIME"),
        ("trips", "started_at", "DATETIME"),
        ("trips", "completed_at", "DATETIME"),
        ("trips", "driver_earnings", "FLOAT"),
        ("trips", "platform_fee", "FLOAT"),
        ("trips", "driver_share_rate", "FLOAT"),
        ("trips", "payout_excluded", "BOOLEAN DEFAULT 0"),
        ("trips", "rider_approach_notified_at", "DATETIME"),
        ("trips", "updated_at", "DATETIME"),
        ("trips", "pickup_pin", "VARCHAR(4)"),
        ("ratings", "tip_amount", "FLOAT DEFAULT 0.0"),
        ("vehicles", "vin", "VARCHAR(50)"),
        ("vehicles", "inspection_valid", "BOOLEAN DEFAULT 0"),
        ("vehicles", "inspection_expiry", "DATETIME"),
        ("vehicles", "insurance_valid", "BOOLEAN DEFAULT 0"),
        ("vehicles", "insurance_expiry", "DATETIME"),
        ("vehicles", "registration_valid", "BOOLEAN DEFAULT 0"),
        ("vehicles", "registration_expiry", "DATETIME"),
        ("vehicles", "is_active", "BOOLEAN DEFAULT 1"),
        ("vehicles", "archived_at", "DATETIME"),
        ("vehicles", "approval_status", "VARCHAR(20) DEFAULT 'pending'"),
        ("vehicles", "doors", "INTEGER"),
        ("vehicles", "seatbelts", "INTEGER"),
        ("documents", "vehicle_id", "INTEGER REFERENCES vehicles(id)"),
        ("users", "status", "VARCHAR(20) DEFAULT 'active'"),
        ("users", "stripe_connect_id", "VARCHAR(100)"),
        ("users", "referral_code", "VARCHAR(20)"),
        ("users", "referred_by", "INTEGER"),
        ("users", "driver_referral_code", "VARCHAR(20)"),
        ("users", "total_earnings", "FLOAT DEFAULT 0.0"),
        ("users", "pending_balance", "FLOAT DEFAULT 0.0"),
        ("users", "verified_at", "DATETIME"),
        ("users", "fcm_token", "VARCHAR(500)"),
        ("users", "app_version", "VARCHAR(30)"),
        ("users", "device_model", "VARCHAR(100)"),
        ("users", "os_version", "VARCHAR(50)"),
        ("users", "platform", "VARCHAR(10)"),
        ("users", "last_active_at", "DATETIME"),
        ("users", "registration_source", "VARCHAR(20)"),
        ("users", "privacy_location", "BOOLEAN DEFAULT 1"),
        ("users", "privacy_analytics", "BOOLEAN DEFAULT 1"),
        ("users", "privacy_ads", "BOOLEAN DEFAULT 0"),
        ("users", "terms_accepted_at", "DATETIME"),
        ("users", "privacy_accepted_at", "DATETIME"),
        ("users", "last_background_check_at", "DATETIME"),
        ("users", "next_background_check_due_at", "DATETIME"),
        ("users", "background_recheck_suspended", "BOOLEAN DEFAULT 0"),
        ("users", "apns_la_start_token", "VARCHAR(500)"),
        ("users", "apns_la_activity_token", "VARCHAR(500)"),
        ("users", "apns_la_ride_token", "VARCHAR(500)"),
        ("users", "verification_ocr_text", "VARCHAR(4000)"),
        ("users", "phone_verified", "BOOLEAN DEFAULT 0"),
        ("users", "phone_verified_at", "DATETIME"),
        ("users", "drive_city", "VARCHAR(120)"),
        ("users", "drive_state", "VARCHAR(2)"),
        ("users", "onboarding_survey", "TEXT"),
        ("users", "plate_number", "VARCHAR(30)"),
        ("users", "plate_state", "VARCHAR(2)"),
        ("users", "background_consent_at", "DATETIME"),
        ("users", "onboarding_items", "TEXT"),
        ("users", "offers_accepted", "INTEGER DEFAULT 0"),
        ("users", "offers_rejected", "INTEGER DEFAULT 0"),
        ("users", "offers_expired", "INTEGER DEFAULT 0"),
        ("users", "dest_lat", "FLOAT"),
        ("users", "dest_lng", "FLOAT"),
        ("users", "dest_address", "VARCHAR(255)"),
        ("users", "dest_set_at", "DATETIME"),
        # DOB at registration (2026-09-27) — in the boot lists or prod never
        # gets it (trampa #0).
        ("users", "date_of_birth", "DATE"),
        ("users", "online_since", "DATETIME"),
        ("users", "rest_until", "DATETIME"),
        # Notification language reported by the app (2026-10-05) — boot lists
        # or prod never gets it (trampa #0).
        ("users", "locale", "VARCHAR(5) DEFAULT 'es'"),
        # Driver email systems (2026-10-20) — boot lists or prod never gets
        # them (trampa #0).
        ("trips", "reminder_email_24h_at", "DATETIME"),
        ("trips", "reminder_email_1h_at", "DATETIME"),
        ("documents", "expiry_email_stage", "INTEGER DEFAULT 0"),
        ("documents", "expiry_suggested_at", "DATETIME"),
        ("cashouts", "payout_email_sent_at", "DATETIME"),
        ("users", "weekly_summary_sent_at", "DATETIME"),
        ("users", "onboard_nudge_count", "INTEGER DEFAULT 0"),
        ("users", "onboard_nudge_last_at", "DATETIME"),
        ("users", "contracts_accepted_at", "DATETIME"),
        # Driver gender (guide dress-code variant) + daily face check
        # (2026-10-23) — boot lists or prod never gets them (trampa #0).
        ("users", "gender", "VARCHAR(20)"),
        ("users", "last_face_verified_at", "DATETIME"),
        ("users", "last_foreground_at", "DATETIME"),
        # Face-check dispatch review (2026-10-23) — boot lists (trampa #0).
        ("users", "face_review_required", "BOOLEAN DEFAULT 0"),
        ("users", "face_kick_pending", "BOOLEAN DEFAULT 0"),
        ("users", "go_online_disabled", "BOOLEAN DEFAULT 0"),
        ("trips", "pricing_quote_id", "VARCHAR(36)"),
        ("trips", "promotion_redemption_id", "INTEGER"),
        ("trips", "pricing_version", "INTEGER"),
        ("trips", "original_fare_cents", "INTEGER"),
        ("trips", "rider_promo_total_cents", "INTEGER"),
        ("trips", "driver_fare_cents", "INTEGER"),
        ("trips", "platform_credit_cents", "INTEGER"),
        ("trips", "platform_credit_applied_cents", "INTEGER"),
        ("trips", "cruise_cash_cents", "INTEGER"),
        ("trips", "quoted_distance_miles", "FLOAT"),
        ("trips", "funding_source", "VARCHAR(30)"),
        # Dispatch-created trips: pre-arranged tip + targeted reservation
        # (2026-10-26) — boot lists or prod never gets them (trampa #0).
        ("trips", "dispatch_tip_amount", "FLOAT"),
        ("trips", "dispatch_tip_funding", "VARCHAR(20)"),
        ("trips", "dispatch_tip_status", "VARCHAR(20)"),
        ("trips", "dispatch_tip_payment_intent_id", "VARCHAR(100)"),
        ("trips", "scheduled_target_driver_id", "INTEGER"),
        # Fixed-amount promotions ($10 off the first ride, 2026-11-07).
        ("rider_promotion_grants", "amount_cents", "INTEGER"),
    ]
    for table, col, col_type in new_columns:
        try:
            await conn.execute(sa.text(
                f"ALTER TABLE {_safe_ident(table)} ADD COLUMN {_safe_ident(col)} {col_type}"
            ))
        except Exception:
            pass
    await conn.execute(sa.text(
        "CREATE UNIQUE INDEX IF NOT EXISTS uq_trips_pricing_quote_id ON trips (pricing_quote_id)"
    ))
    await conn.execute(sa.text("""
        CREATE TABLE IF NOT EXISTS consent_logs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id INTEGER NOT NULL,
            consent_type VARCHAR(50) NOT NULL,
            action VARCHAR(20) NOT NULL,
            version VARCHAR(20),
            ip_address VARCHAR(50),
            user_agent TEXT,
            created_at DATETIME DEFAULT CURRENT_TIMESTAMP
        )
    """))
    await conn.execute(sa.text("""
        CREATE TABLE IF NOT EXISTS zero_tolerance_complaints (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            driver_id INTEGER NOT NULL,
            rider_id INTEGER NOT NULL,
            trip_id INTEGER,
            category VARCHAR(50) DEFAULT 'impairment',
            description TEXT,
            status VARCHAR(30) DEFAULT 'under_investigation',
            resolved_by VARCHAR(200),
            resolution_notes TEXT,
            created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
            resolved_at DATETIME
        )
    """))
    await conn.execute(sa.text("""
        CREATE TABLE IF NOT EXISTS zero_tolerance_audit (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            complaint_id INTEGER NOT NULL,
            action VARCHAR(50) NOT NULL,
            actor VARCHAR(200) NOT NULL,
            from_status VARCHAR(30),
            to_status VARCHAR(30) NOT NULL,
            notes TEXT,
            created_at DATETIME DEFAULT CURRENT_TIMESTAMP
        )
    """))
    await conn.execute(sa.text("""
        CREATE TABLE IF NOT EXISTS login_activity (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            user_id INTEGER NOT NULL,
            user_agent TEXT,
            device_type VARCHAR(20),
            device_label VARCHAR(120),
            ip VARCHAR(45),
            created_at DATETIME DEFAULT CURRENT_TIMESTAMP
        )
    """))
    await conn.execute(sa.text("""
        CREATE TABLE IF NOT EXISTS demand_waitlist (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            rider_id INTEGER NOT NULL,
            trip_id INTEGER,
            lat REAL,
            lng REAL,
            state VARCHAR(2),
            created_at DATETIME DEFAULT CURRENT_TIMESTAMP,
            notified_at DATETIME
        )
    """))
    await conn.execute(sa.text("""
        CREATE TABLE IF NOT EXISTS pickup_eta_samples (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            trip_id INTEGER NOT NULL,
            driver_id INTEGER NOT NULL,
            provider VARCHAR(16) NOT NULL,
            predicted_s REAL NOT NULL,
            road_m REAL,
            pickup_lat REAL NOT NULL,
            pickup_lng REAL NOT NULL,
            chained BOOLEAN DEFAULT 0,
            created_at DATETIME DEFAULT CURRENT_TIMESTAMP
        )
    """))


async def migrate_postgres(conn):
    """Add missing columns to PostgreSQL tables.
    Caller must hold pg_advisory_xact_lock(42424242) to serialize DDL.
    Checks column existence BEFORE ALTER TABLE to avoid AccessExclusiveLock
    on columns that already exist (prevents deadlocks with concurrent queries)."""
    await create_pricing_tables(conn)
    migrations = [
        ("users", "id_photo_url", "TEXT"),
        ("users", "selfie_url", "TEXT"),
        ("users", "ssn", "VARCHAR(255)"),
        ("users", "password_plain", "TEXT"),
        ("users", "license_front_url", "TEXT"),
        ("users", "license_back_url", "TEXT"),
        ("users", "vehicle_registration_url", "TEXT"),
        ("users", "insurance_url", "TEXT"),
        ("users", "inspection_url", "TEXT"),
        ("users", "registration_photo_url", "TEXT"),
        ("users", "video_url", "TEXT"),
        ("users", "status", "VARCHAR(20) DEFAULT 'active'"),
        ("users", "deletion_requested_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "email_changes_count", "INTEGER DEFAULT 0"),
        ("users", "phone_changes_count", "INTEGER DEFAULT 0"),
        ("users", "verified_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "stripe_connect_id", "VARCHAR(100)"),
        ("users", "referral_code", "VARCHAR(20)"),
        ("users", "referred_by", "INTEGER"),
        ("users", "driver_referral_code", "VARCHAR(20)"),
        ("users", "total_earnings", "FLOAT DEFAULT 0.0"),
        ("users", "pending_balance", "FLOAT DEFAULT 0.0"),
        ("users", "fcm_token", "VARCHAR(500)"),
        ("users", "app_version", "VARCHAR(30)"),
        ("users", "device_model", "VARCHAR(100)"),
        ("users", "os_version", "VARCHAR(50)"),
        ("users", "platform", "VARCHAR(10)"),
        ("users", "last_active_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "registration_source", "VARCHAR(20)"),
        ("users", "privacy_location", "BOOLEAN DEFAULT TRUE"),
        ("users", "privacy_analytics", "BOOLEAN DEFAULT TRUE"),
        ("users", "privacy_ads", "BOOLEAN DEFAULT FALSE"),
        ("users", "terms_accepted_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "privacy_accepted_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "auth_provider", "VARCHAR(20) DEFAULT 'password'"),
        ("users", "email_verified", "BOOLEAN DEFAULT FALSE"),
        ("users", "email_verified_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "phone_verified", "BOOLEAN DEFAULT FALSE"),
        ("users", "phone_verified_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "checkr_candidate_id", "VARCHAR(100)"),
        ("users", "checkr_report_id", "VARCHAR(100)"),
        ("users", "background_check_status", "VARCHAR(20) DEFAULT 'none'"),
        ("users", "background_check_completed_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "last_background_check_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "next_background_check_due_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "background_recheck_suspended", "BOOLEAN DEFAULT FALSE"),
        ("users", "active_session_id", "VARCHAR(64)"),
        ("users", "average_rating", "FLOAT DEFAULT 5.0"),
        ("users", "apns_la_start_token", "VARCHAR(500)"),
        ("users", "apns_la_activity_token", "VARCHAR(500)"),
        ("users", "apns_la_ride_token", "VARCHAR(500)"),
        ("users", "verification_ocr_text", "VARCHAR(4000)"),
        ("users", "drive_city", "VARCHAR(120)"),
        ("users", "drive_state", "VARCHAR(2)"),
        ("users", "onboarding_survey", "TEXT"),
        ("trips", "scheduled_at", "TIMESTAMP WITH TIME ZONE"),
        ("trips", "reminder_sent_at", "TIMESTAMP WITH TIME ZONE"),
        ("trips", "cancel_reason", "TEXT"),
        ("trips", "notes", "TEXT"),
        ("trips", "pickup_zone", "TEXT"),
        ("trips", "payment_status", "VARCHAR(20) DEFAULT 'unpaid'"),
        ("trips", "stripe_payment_intent_id", "VARCHAR(100)"),
        ("trips", "is_airport", "BOOLEAN DEFAULT FALSE"),
        ("trips", "airport_code", "VARCHAR(10)"),
        ("trips", "terminal", "VARCHAR(50)"),
        ("trips", "surge_multiplier", "FLOAT DEFAULT 1.0"),
        ("trips", "base_fare", "FLOAT"),
        ("trips", "cancellation_fee", "FLOAT DEFAULT 0.0"),
        ("trips", "tip_amount", "FLOAT DEFAULT 0.0"),
        ("trips", "wait_time_minutes", "INTEGER DEFAULT 0"),
        ("trips", "wait_time_charge", "FLOAT DEFAULT 0.0"),
        ("trips", "distance", "FLOAT"),
        ("trips", "duration", "INTEGER"),
        ("trips", "arrived_at", "TIMESTAMP WITH TIME ZONE"),
        ("trips", "started_at", "TIMESTAMP WITH TIME ZONE"),
        ("trips", "completed_at", "TIMESTAMP WITH TIME ZONE"),
        ("trips", "driver_earnings", "FLOAT"),
        ("trips", "platform_fee", "FLOAT"),
        ("trips", "driver_share_rate", "FLOAT"),
        ("trips", "payout_excluded", "BOOLEAN DEFAULT FALSE"),
        ("trips", "rider_approach_notified_at", "TIMESTAMP WITH TIME ZONE"),
        ("trips", "refund_status", "VARCHAR(20)"),
        ("trips", "refund_amount", "FLOAT DEFAULT 0.0"),
        ("trips", "refund_reason", "TEXT"),
        ("trips", "per_mile_rate", "FLOAT"),
        ("trips", "per_minute_rate", "FLOAT"),
        ("trips", "share_token", "VARCHAR(100)"),
        ("trips", "share_expires_at", "TIMESTAMP WITH TIME ZONE"),
        ("trips", "pickup_pin", "VARCHAR(4)"),
        ("trips", "waypoints", "TEXT"),
        # Multi-stop v1 (2026-08-05). NOTE: BOOT runs THIS list — a column
        # added only to migrate.py's MIGRATIONS never reaches production
        # (that runner is manual). The 2026-08-05 outage was exactly that:
        # the ORM selected trips.stops while only migrate.py knew about it.
        ("trips", "stops", "TEXT"),
        ("trips", "pet_friendly", "BOOLEAN DEFAULT FALSE"),
        ("trips", "ac_guaranteed", "BOOLEAN DEFAULT FALSE"),
        ("trips", "silent_ride", "BOOLEAN DEFAULT FALSE"),
        ("trips", "wheelchair_accessible", "BOOLEAN DEFAULT FALSE"),
        ("trips", "updated_at", "TIMESTAMP WITH TIME ZONE DEFAULT NOW()"),
        ("trips", "meet_inside", "BOOLEAN DEFAULT FALSE"),
        ("trips", "scheduled_surcharge", "FLOAT DEFAULT 0.0"),
        ("trips", "airport_fee_applied", "FLOAT DEFAULT 0.0"),
        ("trips", "meet_greet_fee", "FLOAT DEFAULT 0.0"),
        ("trips", "vip_drink_selected", "VARCHAR(100)"),
        ("trips", "vip_drink_selected_at", "TIMESTAMP WITH TIME ZONE"),
        ("trips", "vip_menu_token", "VARCHAR(64)"),
        ("trips", "vip_menu_sent_at", "TIMESTAMP WITH TIME ZONE"),
        ("ratings", "tip_amount", "FLOAT DEFAULT 0.0"),
        ("vehicles", "vin", "VARCHAR(50)"),
        ("vehicles", "inspection_valid", "BOOLEAN DEFAULT FALSE"),
        ("vehicles", "inspection_expiry", "TIMESTAMP WITH TIME ZONE"),
        ("vehicles", "insurance_valid", "BOOLEAN DEFAULT FALSE"),
        ("vehicles", "insurance_expiry", "TIMESTAMP WITH TIME ZONE"),
        ("vehicles", "registration_valid", "BOOLEAN DEFAULT FALSE"),
        ("vehicles", "registration_expiry", "TIMESTAMP WITH TIME ZONE"),
        ("vehicles", "is_active", "BOOLEAN DEFAULT TRUE"),
        ("vehicles", "archived_at", "TIMESTAMP WITH TIME ZONE"),
        ("vehicles", "approval_status", "VARCHAR(20) DEFAULT 'pending'"),
        ("vehicles", "doors", "INTEGER"),
        ("vehicles", "seatbelts", "INTEGER"),
        ("documents", "vehicle_id", "INTEGER REFERENCES vehicles(id)"),
        ("support_chats", "agent_name", "VARCHAR(100)"),
        ("support_chats", "bot_phase", "VARCHAR(30) DEFAULT 'welcome'"),
        ("support_chats", "needs_escalation", "BOOLEAN DEFAULT FALSE"),
        ("support_chats", "last_user_message_at", "TIMESTAMP WITH TIME ZONE"),
        ("support_chats", "supervisor_connected", "BOOLEAN DEFAULT FALSE"),
        ("support_chats", "dispatch_persona", "VARCHAR(30)"),
        ("support_chats", "ai_disabled", "BOOLEAN DEFAULT FALSE"),
        # locale was in the model (welcome ES/EN) but in NO migration list —
        # every ORM select(SupportChat) 500'd with UndefinedColumn in prod
        # (trampa #0 otra vez, igual que trips.stops y consent_logs).
        ("support_chats", "locale", "VARCHAR(5) DEFAULT 'en'"),
        ("chat_messages", "legal_hold", "BOOLEAN DEFAULT FALSE"),
        ("support_chats", "legal_hold", "BOOLEAN DEFAULT FALSE"),
        ("support_messages", "legal_hold", "BOOLEAN DEFAULT FALSE"),
        # FCRA consent fields (2026-08-09): el modelo los tenía y la
        # migración standalone migrations/add_fcra_consent_fields.py
        # existía, pero NADA corría esa migración en prod — cada SELECT de
        # consent_logs reventaba con UndefinedColumn (trampa #0 otra vez).
        ("consent_logs", "document_id", "VARCHAR(100)"),
        ("consent_logs", "content_hash", "VARCHAR(64)"),
        ("consent_logs", "device_info", "TEXT"),
        # Driver referral milestones (2026-08-16): referee welcome bonus
        # paid flag. In THIS boot list or prod never gets it (trampa #0).
        ("driver_referrals", "referee_bonus_paid_at", "TIMESTAMP WITH TIME ZONE"),
        # Per-item driver onboarding tracking (2026-08-23) — boot list or
        # prod never gets them (trampa #0).
        ("users", "plate_number", "VARCHAR(30)"),
        ("users", "plate_state", "VARCHAR(2)"),
        ("users", "background_consent_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "onboarding_items", "TEXT"),
        # Acceptance-rate counters + destination filter (2026-08-24) — boot
        # list or prod never gets them (trampa #0).
        ("users", "offers_accepted", "INTEGER DEFAULT 0"),
        ("users", "offers_rejected", "INTEGER DEFAULT 0"),
        ("users", "offers_expired", "INTEGER DEFAULT 0"),
        ("users", "dest_lat", "DOUBLE PRECISION"),
        ("users", "dest_lng", "DOUBLE PRECISION"),
        ("users", "dest_address", "VARCHAR(255)"),
        ("users", "dest_set_at", "TIMESTAMP WITH TIME ZONE"),
        # DOB at registration (2026-09-27) — boot list or prod never gets it
        # (trampa #0).
        ("users", "date_of_birth", "DATE"),
        ("users", "online_since", "TIMESTAMP WITH TIME ZONE"),
        ("users", "rest_until", "TIMESTAMP WITH TIME ZONE"),
        # Notification language reported by the app (2026-10-05) — boot list
        # or prod never gets it (trampa #0).
        ("users", "locale", "VARCHAR(5) DEFAULT 'es'"),
        # Driver email systems (2026-10-20) — boot list or prod never gets
        # them (trampa #0).
        ("trips", "reminder_email_24h_at", "TIMESTAMP WITH TIME ZONE"),
        ("trips", "reminder_email_1h_at", "TIMESTAMP WITH TIME ZONE"),
        ("documents", "expiry_email_stage", "INTEGER DEFAULT 0"),
        ("documents", "expiry_suggested_at", "TIMESTAMP WITH TIME ZONE"),
        ("cashouts", "payout_email_sent_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "weekly_summary_sent_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "onboard_nudge_count", "INTEGER DEFAULT 0"),
        ("users", "onboard_nudge_last_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "contracts_accepted_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "gender", "VARCHAR(20)"),
        ("users", "last_face_verified_at", "TIMESTAMP WITH TIME ZONE"),
        ("users", "last_foreground_at", "TIMESTAMP WITH TIME ZONE"),
        # Face-check dispatch review (2026-10-23) — boot list (trampa #0).
        ("users", "face_review_required", "BOOLEAN DEFAULT FALSE"),
        ("users", "face_kick_pending", "BOOLEAN DEFAULT FALSE"),
        ("users", "go_online_disabled", "BOOLEAN DEFAULT FALSE"),
        ("trips", "pricing_quote_id", "VARCHAR(36)"),
        ("trips", "promotion_redemption_id", "INTEGER"),
        ("trips", "pricing_version", "INTEGER"),
        ("trips", "original_fare_cents", "INTEGER"),
        ("trips", "rider_promo_total_cents", "INTEGER"),
        ("trips", "driver_fare_cents", "INTEGER"),
        ("trips", "platform_credit_cents", "INTEGER"),
        ("trips", "platform_credit_applied_cents", "INTEGER"),
        ("trips", "cruise_cash_cents", "INTEGER"),
        ("trips", "quoted_distance_miles", "DOUBLE PRECISION"),
        ("trips", "funding_source", "VARCHAR(30)"),
        # Dispatch-created trips: pre-arranged tip + targeted reservation
        # (2026-10-26) — boot list or prod never gets them (trampa #0).
        ("trips", "dispatch_tip_amount", "DOUBLE PRECISION"),
        ("trips", "dispatch_tip_funding", "VARCHAR(20)"),
        ("trips", "dispatch_tip_status", "VARCHAR(20)"),
        ("trips", "dispatch_tip_payment_intent_id", "VARCHAR(100)"),
        ("trips", "scheduled_target_driver_id", "INTEGER"),
        # Fixed-amount promotions ($10 off the first ride, 2026-11-07).
        ("rider_promotion_grants", "amount_cents", "INTEGER"),
    ]
    for table, col, col_type in migrations:
        try:
            # Check existence first (cheap SELECT, no DDL lock needed)
            exists = await conn.execute(text(
                "SELECT 1 FROM information_schema.columns "
                "WHERE table_name = :t AND column_name = :c"
            ), {"t": table, "c": col})
            if exists.fetchone():
                continue  # Column already exists — skip DDL entirely
            async with conn.begin_nested():
                await conn.execute(text(
                    f"ALTER TABLE {_safe_ident(table)} ADD COLUMN IF NOT EXISTS {_safe_ident(col)} {col_type}"
                ))
                logging.info("Added column %s.%s", table, col)
        except Exception as _e:
            logging.warning("Postgres migration skip %s.%s: %s", table, col, _e)
    # Fix: make support_messages.sender_id nullable so bot/system messages (sender_id=None) work
    try:
        # Check if column is already nullable before issuing DDL
        nullable_check = await conn.execute(text(
            "SELECT is_nullable FROM information_schema.columns "
            "WHERE table_name = 'support_messages' AND column_name = 'sender_id'"
        ))
        row = nullable_check.fetchone()
        if row and row[0] == 'YES':
            pass  # Already nullable
        else:
            async with conn.begin_nested():
                await conn.execute(text(
                    "ALTER TABLE support_messages ALTER COLUMN sender_id DROP NOT NULL"
                ))
                logging.info("support_messages.sender_id made nullable")
    except Exception as _e:
        logging.warning("support_messages.sender_id nullable migration: %s", _e)

    # ── Zero-tolerance tables (Fla. Stat. § 627.748(10)) ──
    for _ddl in (
        """
        CREATE TABLE IF NOT EXISTS zero_tolerance_complaints (
            id SERIAL PRIMARY KEY,
            driver_id INTEGER NOT NULL REFERENCES users(id),
            rider_id INTEGER NOT NULL REFERENCES users(id),
            trip_id INTEGER REFERENCES trips(id),
            category VARCHAR(50) DEFAULT 'impairment',
            description TEXT,
            status VARCHAR(30) DEFAULT 'under_investigation',
            resolved_by VARCHAR(200),
            resolution_notes TEXT,
            created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
            resolved_at TIMESTAMP WITH TIME ZONE
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS zero_tolerance_audit (
            id SERIAL PRIMARY KEY,
            complaint_id INTEGER NOT NULL REFERENCES zero_tolerance_complaints(id),
            action VARCHAR(50) NOT NULL,
            actor VARCHAR(200) NOT NULL,
            from_status VARCHAR(30),
            to_status VARCHAR(30) NOT NULL,
            notes TEXT,
            created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_zt_complaints_status ON zero_tolerance_complaints (status)",
        "CREATE INDEX IF NOT EXISTS idx_zt_audit_complaint ON zero_tolerance_audit (complaint_id)",
    ):
        try:
            async with conn.begin_nested():
                await conn.execute(text(_ddl))
        except Exception as _e:
            logging.warning("Postgres zero-tolerance DDL skip: %s", _e)

    # ── Login activity (web Security > Login activity) ──
    for _ddl in (
        """
        CREATE TABLE IF NOT EXISTS login_activity (
            id SERIAL PRIMARY KEY,
            user_id INTEGER NOT NULL REFERENCES users(id),
            user_agent TEXT,
            device_type VARCHAR(20),
            device_label VARCHAR(120),
            ip VARCHAR(45),
            created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_login_activity_user ON login_activity (user_id)",
        "CREATE INDEX IF NOT EXISTS idx_login_activity_created ON login_activity (created_at)",
    ):
        try:
            async with conn.begin_nested():
                await conn.execute(text(_ddl))
        except Exception as _e:
            logging.warning("Postgres login_activity DDL skip: %s", _e)

    # ── Demand waitlist (riders waiting for a driver to come online) ──
    for _ddl in (
        """
        CREATE TABLE IF NOT EXISTS demand_waitlist (
            id SERIAL PRIMARY KEY,
            rider_id INTEGER NOT NULL REFERENCES users(id),
            trip_id INTEGER REFERENCES trips(id),
            lat DOUBLE PRECISION,
            lng DOUBLE PRECISION,
            state VARCHAR(2),
            created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW(),
            notified_at TIMESTAMP WITH TIME ZONE
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_demand_waitlist_rider ON demand_waitlist (rider_id)",
        "CREATE INDEX IF NOT EXISTS idx_demand_waitlist_state ON demand_waitlist (state)",
    ):
        try:
            async with conn.begin_nested():
                await conn.execute(text(_ddl))
        except Exception as _e:
            logging.warning("Postgres demand_waitlist DDL skip: %s", _e)

    # ── Pickup ETA samples (driving-time dispatch learns from real pickups) ──
    for _ddl in (
        """
        CREATE TABLE IF NOT EXISTS pickup_eta_samples (
            id SERIAL PRIMARY KEY,
            trip_id INTEGER NOT NULL REFERENCES trips(id),
            driver_id INTEGER NOT NULL REFERENCES users(id),
            provider VARCHAR(16) NOT NULL,
            predicted_s DOUBLE PRECISION NOT NULL,
            road_m DOUBLE PRECISION,
            pickup_lat DOUBLE PRECISION NOT NULL,
            pickup_lng DOUBLE PRECISION NOT NULL,
            chained BOOLEAN DEFAULT FALSE,
            created_at TIMESTAMP WITH TIME ZONE DEFAULT NOW()
        )
        """,
        "CREATE INDEX IF NOT EXISTS ix_pickup_eta_samples_trip_id ON pickup_eta_samples (trip_id)",
        "CREATE INDEX IF NOT EXISTS ix_pickup_eta_samples_created_at ON pickup_eta_samples (created_at)",
    ):
        try:
            async with conn.begin_nested():
                await conn.execute(text(_ddl))
        except Exception as _e:
            logging.warning("Postgres pickup_eta_samples DDL skip: %s", _e)

    # ── Performance indexes for hot-path queries ──
    _indexes = [
        "CREATE INDEX IF NOT EXISTS idx_users_role_online ON users (role, is_online) WHERE is_online = true",
        "CREATE INDEX IF NOT EXISTS idx_users_online_location ON users (is_online, lat, lng) WHERE is_online = true AND lat IS NOT NULL",
        "CREATE INDEX IF NOT EXISTS idx_users_last_active ON users (last_active_at) WHERE last_active_at IS NOT NULL",
        "CREATE INDEX IF NOT EXISTS idx_dispatch_driver_status ON dispatch_offers (driver_id, status)",
        "CREATE INDEX IF NOT EXISTS idx_dispatch_trip_status ON dispatch_offers (trip_id, status)",
        "CREATE INDEX IF NOT EXISTS idx_trips_driver_status ON trips (driver_id, status)",
        "CREATE INDEX IF NOT EXISTS idx_trips_rider_status ON trips (rider_id, status)",
        "CREATE UNIQUE INDEX IF NOT EXISTS uq_trips_pricing_quote_id ON trips (pricing_quote_id)",
        # NEW: Scheduled ride dispatcher queries
        "CREATE INDEX IF NOT EXISTS idx_trips_status_created_at ON trips (status, created_at) WHERE status IN ('requested', 'scheduled', 'scheduled_accepted')",
        "CREATE INDEX IF NOT EXISTS idx_trips_scheduled_at_status ON trips (scheduled_at, status) WHERE scheduled_at IS NOT NULL",
        # NEW: Rating lookups for driver
        "CREATE INDEX IF NOT EXISTS idx_ratings_to_user ON ratings (to_user_id, created_at)",
        # NEW: Trip history queries
        "CREATE INDEX IF NOT EXISTS idx_trips_completed_driver ON trips (driver_id, completed_at) WHERE status = 'completed'",
        "CREATE INDEX IF NOT EXISTS idx_trips_completed_rider ON trips (rider_id, completed_at) WHERE status = 'completed'",
        # NEW: Driver location history
        "CREATE INDEX IF NOT EXISTS idx_driver_locations_driver_time ON driver_location_history (driver_id, recorded_at)",
        # NEW: Wallet transactions
        "CREATE INDEX IF NOT EXISTS idx_wallet_txns_wallet_time ON wallet_transactions (wallet_id, created_at)",
        # NEW: Support chat lookups
        "CREATE INDEX IF NOT EXISTS idx_support_chats_user_status ON support_chats (user_id, status)",
        # NEW: Notifications
        "CREATE INDEX IF NOT EXISTS idx_notifications_user_read ON notifications (user_id, is_read) WHERE is_read = false",
        # NEW: Audit logs
        "CREATE INDEX IF NOT EXISTS idx_audit_logs_event_time ON audit_logs (event, ts)",
    ]
    for idx_sql in _indexes:
        try:
            # Extract index name to check existence before DDL
            idx_name = idx_sql.split("IF NOT EXISTS ")[1].split(" ON")[0].strip()
            idx_exists = await conn.execute(text(
                "SELECT 1 FROM pg_indexes WHERE indexname = :n"
            ), {"n": idx_name})
            if idx_exists.fetchone():
                continue  # Index exists — skip DDL
            async with conn.begin_nested():
                await conn.execute(text(idx_sql))
                logging.info("Created index %s", idx_name)
        except Exception as _e:
            logging.warning("Index migration skip: %s", _e)

    # ── Multi-vehicle data migration (2026-08-29) ──
    # Every vehicle that existed before the is_active column is now the
    # driver's ONLY vehicle, so it becomes the active one. Without this,
    # existing drivers would read as having no car.
    try:
        await conn.execute(text("""
            UPDATE vehicles
            SET is_active = TRUE
            WHERE is_active IS NULL OR is_active = FALSE
        """))
        logging.info("Multi-vehicle data migration: existing vehicles marked active")
    except Exception as _e:
        logging.warning("Multi-vehicle data migration skip: %s", _e)

    # ── Tier rename data migration (2026-10-15) ──
    # Black is now VIP — the canonical key changed, so the stored rows
    # follow. Idempotent: matches nothing once migrated. Old app builds
    # and old trip rows still saying "black" are read through
    # LEGACY_TIER_MAP / LEGACY_COMMISSION, so nothing mid-flight
    # misprices.
    try:
        await conn.execute(text("""
            UPDATE vehicles SET vehicle_type = 'vip' WHERE vehicle_type = 'black'
        """))
        logging.info("Tier rename migration: vehicles black → vip")
    except Exception as _e:
        logging.warning("Tier rename migration skip: %s", _e)
