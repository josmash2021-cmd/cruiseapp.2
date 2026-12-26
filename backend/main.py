"""Cruise Ride � FastAPI Backend
Complete implementation matching the Flutter client's ApiService endpoints.
Hardened with 10 LAYERS OF ULTRA-STRONG SECURITY PROTECTION.

 L1   CORS � Origin allowlist + credentials
 L2   Security Headers � HSTS, CSP, X-Frame, no-sniff, no-cache
 L3   Rate Limiting � Per-IP sliding window (60 req / 60 sec)
 L4   Request Size Limit � 5 MB max body (anti-payload bomb)
 L5   Brute Force Protection � 5 attempts / 5 min lockout on login
 L6   IP Blacklist � Auto-ban after 20 violations
 L7   Input Sanitization � SQL injection + XSS regex rejection
 L8   Crash Protection � Global exception handler, zero info leakage
 L9   Nonce Replay Protection � Server-side nonce dedup with TTL
 L10  Security Audit Logging � Tamper-evident hash-chain log
"""

# ── Logging level ──────────────────────────────────────────────────────────
# Nothing configured the root logger, so Python's default of WARNING applied
# and every logging.info() in this file was silently dropped in production.
# Startup was invisible: no "Phase 1 agents started", no "FULLY OPERATIONAL",
# no indication of which worker won the scheduler lock — the state of the
# service had to be inferred from the database instead of read from its logs.
# Configured first, before any import can emit or install a handler.
import logging as _logging_boot
import os as _os_boot

_logging_boot.basicConfig(
    level=getattr(
        _logging_boot,
        (_os_boot.getenv("LOG_LEVEL") or "INFO").upper(),
        _logging_boot.INFO,
    ),
    format="%(levelname)s:%(name)s:%(message)s",
)

# ── CRITICAL: Ensure imports work regardless of working directory ──
import sys
from pathlib import Path
# Add the directory containing this file to sys.path
_backend_dir = Path(__file__).parent.resolve()
if str(_backend_dir) not in sys.path:
    sys.path.insert(0, str(_backend_dir))

import os, time, hmac, hashlib, math, secrets, logging, collections, re, json, smtplib, traceback, inspect
from email.mime.text import MIMEText
from email.mime.multipart import MIMEMultipart
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo
from contextlib import asynccontextmanager
import asyncio
from typing import Optional, List

# ── Load .env BEFORE any module that reads environment variables ──
# Modules like utils.security read os.getenv at import time. If .env
# isn't loaded first, those imports see empty values and either crash
# (Railway) or auto-generate insecure defaults (local dev).
from dotenv import load_dotenv
load_dotenv()

# Support chat AI cache & health monitoring
from support_cache import find_cached_response, add_natural_variation, claude_health, load_cache, maybe_cache_response

# Security Guardian Agent — blocks threats BEFORE they cause damage
from security_guardian import security_guardian

# Guardian Agent — keeps all systems healthy and connections alive
from guardian_agent import guardian_agent

# Autonomous Agents — ghost cleanup, safety, document expiry/approval, rating moderation
from ghost_driver_agent import ghost_driver_agent
from safety_monitor_agent import safety_monitor_agent
from document_expiry_agent import document_expiry_agent
from background_recheck_agent import background_recheck_agent
# Registers the listener that renews a document's date when its photo is
# replaced (the panel prints it on every photo card — 2026-10-31).
import services.document_photo_time  # noqa: F401
from document_approval_agent import document_approval_agent
from rating_moderator_agent import rating_moderator_agent
from cruise_level_agent import cruise_level_agent
from chat_retention_agent import chat_retention_agent
from proactive_support_agent import run_proactive_agent_loop  # noqa: F401 — agent disabled, kept for reference
from wait_timeout_agent import wait_timeout_agent

# Socket.io real-time service
from services.socketio_service import sio, configure as _configure_socketio

# Automatic PostgreSQL backup system
from db_backup import backup_scheduler as _backup_scheduler, get_status as _backup_status

import base64
import socketio
from fastapi import FastAPI, Depends, HTTPException, Header, Request, Query, Body
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import JSONResponse, FileResponse, Response
from fastapi.staticfiles import StaticFiles
from pydantic import BaseModel, field_validator, model_validator
import jwt
import bcrypt as _bcrypt
from sqlalchemy import (
    Column, Integer, String, Float, Boolean, DateTime, ForeignKey, Text, select, func, and_, text, UniqueConstraint
)
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import create_async_engine, AsyncSession, async_sessionmaker
from sqlalchemy.orm import DeclarativeBase, relationship

# ── Extracted modules ──────────────────────────────────────────────────
from models.database import (
    Base, engine, SessionLocal, get_db, IS_SQLITE, DATABASE_URL,
    User, ConsentLog, Trip, FareSplit, DispatchOffer, PayoutMethod,
    RiderPaymentMethod, Wallet, WalletTransaction, Cashout, Vehicle,
    Document, Rating, ChatMessage, SupportChat, SupportMessage,
    ActionRequest, Notification, PromoCode, PasswordResetToken, OTPCode,
    Referral, FavoriteLocation, DriverIncentive, SurgeZone, ServiceArea,
    AuditLog,
    column_missing as _column_missing,
    migrate_add_columns as _migrate_add_columns,
    migrate_postgres as _migrate_postgres,
)
from models.schemas import (
    RegisterIn, CheckExistsIn, LoginIn, CompleteLoginIn, SocialAuthIn,
    SendOtpIn, VerifyOtpIn, OwnerLogin, ApplyReferralIn,
    CreateTripIn, AcceptTripIn, DriverLocationIn, CashoutIn,
    PayoutMethodIn, RiderPaymentMethodIn, WalletTopUpIn, WalletWithdrawIn,
    PaymentIntentIn, PayPalOrderIn, PayPalCaptureIn,
    DispatchRequestIn, AdminStatsResponse,
)
from utils.security import (
    pwd, _Pwd,
    _create_token, _create_refresh_token, _create_login_token,
    _get_current_user, _require_admin, _verify_api_key,
    _require_dispatch_auth, _verify_dispatch_key,
    _check_login_throttle, _record_login_failure, _clear_login_failures,
    _ip_blacklist, _ip_violations, _record_violation,
    _used_nonces, _check_nonce_replay,
    _audit_chain, _security_audit_log,
    _sanitize_string, _SQL_INJECTION_PATTERN, _XSS_PATTERN,
    _dispatch_sessions,
    load_revoked_tokens_from_db, refresh_revoked_tokens_loop, flush_audit_logs_to_db,
    API_KEY, HMAC_SECRET, JWT_SECRET, DISPATCH_API_KEY,
    JWT_ALGORITHM, JWT_EXPIRE_HOURS, JWT_REFRESH_HOURS,
)
from utils.helpers import (
    utc_now, utc_today_start, utc_days_ago, utc_month_start, utc_year_start,
    _haversine, _user_dict, _trip_dict, _vehicle_dict, _doc_dict, _support_msg_dict,
    ACTIVE_ACCOUNT_STATUSES, _safe_create_task, user_lang,
)
from services.fcm_service import _send_fcm_push
from services.email_sms_service import _send_email

# ── Configuration (env vars, shared state) ─────────────────────
from config import (
    _SERVER_START_TIME, _watchdog_stats, _HAS_FIRESTORE, firestore_sync,
    STRIPE_SECRET, PHOTOS_DIR, UPLOADS_DIR, sweep_caches,
)

# ── Tiered rate limiter (auth vs general API) ─────────────────
from middleware.rate_limit import rate_limiter as _tiered_rate_limiter

# When the transfer is SENT, which is not when the driver sees the money.
#
# The week worked is Monday to Sunday. The run goes out Monday (weekday 0),
# and a US bank credit takes about two business days, so it lands Wednesday —
# which is the day the driver was promised. Setting this to Wednesday, as it
# briefly was, would have paid them on Friday.
#
# Monday is 0. The run fires at 00:00 local in Alabama (America/Chicago —
# the operating region is Alabama + Florida), right as the Mon–Sun week it
# pays for closes. Florida (Eastern) sees it as 1:00 AM. Computed in the
# local zone, not fixed UTC, so DST never drifts it an hour off midnight.
_PAYOUT_WEEKDAY = 0
_PAYOUT_TZ = ZoneInfo("America/Chicago")


def _next_payout_run(grace: bool = True) -> datetime:
    """Return the next payday: Monday 00:00 America/Chicago.

    A process that boots on payday within the grace window just after
    midnight still runs today (a redeploy landing at 00:00:xx must not push
    the payout a whole week out).

    The grace is for BOOT only. The loop asks again 60 s after a run, still
    inside the window, and got "now" back every minute: on 2026-11-09 the
    run fired ten times in ten minutes, each one claiming and failing the
    same balances (cashouts #76-#95). After a run the loop passes
    grace=False and the answer is next Monday.
    """
    now_local = datetime.now(_PAYOUT_TZ)
    days_ahead = (_PAYOUT_WEEKDAY - now_local.weekday()) % 7
    target = (now_local + timedelta(days=days_ahead)).replace(
        hour=0, minute=0, second=0, microsecond=0
    )
    if grace and days_ahead == 0 and now_local < target + timedelta(minutes=10):
        return datetime.now(timezone.utc)
    if target <= now_local:
        target += timedelta(days=7)
    return target.astimezone(timezone.utc)

# ── Weekly auto-payout ────────────────────────────────────────────────────
#
# Real money leaves the platform here, so everything below follows one rule:
# it is always better to pay a driver LATE than to pay them TWICE.
#
# The old order of operations was: insert the Cashout row, call Stripe, then
# commit. Railway sends SIGTERM on every redeploy, and a SIGTERM landing
# between the Stripe call and the commit left the transfer done and the
# database untouched — the row rolled back and pending_balance was never
# zeroed — so the NEXT run paid the whole balance a second time. The Stripe
# idempotency key did not stop that: it was stamped with the calendar date,
# and the next run happens on a different date.
#
# The database is written FIRST now:
#
#   1. CLAIM    under a row lock, insert the Cashout as "processing" and zero
#               pending_balance, then COMMIT. This is the point of no return:
#               from here the money is spoken for and no later run can claim
#               it again.
#   2. TRANSFER call Stripe, off the event loop.
#   3. SETTLE   mark the row "completed"; or, ONLY for errors Stripe answered
#               with a definitive rejection, "failed" + hand the balance back.
#
# An interruption anywhere after step 1 leaves the row in "processing", and
# the driver earnings ledger in routers/drivers.py already treats that as
# money spent (it sums every cashout whose status is not "failed"). So the
# stuck state costs a manual reconciliation and never a double payment.
# _report_stuck_payouts() below is the alarm for exactly that state.
#
# LIMITATION, stated plainly: closing a stuck row automatically would need
# the Stripe transfer id persisted on the cashout, and there is no column for
# it. Adding one is a schema change and out of scope here, so the recovery is
# a loud ERROR log naming the cashout id and the idempotency key, not code.

# A claim older than this that is still "processing" was interrupted.
_PAYOUT_STUCK_AFTER_MINUTES = 30
# How long a cancelled payout may keep running to finish writing its result.
# Kept well under the shutdown budget: the platform SIGKILLs a container that
# takes too long to exit, and being killed here is no worse than being killed
# anywhere else — the claim is already committed either way.
_PAYOUT_SETTLE_GRACE = 8.0
# True only while a driver is mid claim→transfer→settle (read by shutdown).
_payout_in_flight = False


def _iso_week_stamp(dt: datetime) -> str:
    """'2026W32' — the ISO year+week a payout logically belongs to."""
    iso = dt.isocalendar()
    return f"{iso[0]}W{iso[1]:02d}"


async def _report_stuck_payouts() -> None:
    """Log every payout claim that never reached a terminal state.

    Read-only. This is the alarm for an interrupted run: the driver's balance
    is claimed but nothing here can tell whether Stripe moved the money, so a
    human has to look the transfer up and close the row.
    """
    cutoff = datetime.now(timezone.utc) - timedelta(minutes=_PAYOUT_STUCK_AFTER_MINUTES)
    try:
        async with SessionLocal() as db:
            rows = (
                await db.execute(
                    select(Cashout)
                    .where(Cashout.status == "processing", Cashout.created_at < cutoff)
                    .order_by(Cashout.id.asc())
                    .limit(50)
                )
            ).scalars().all()
    except Exception as e:
        logging.error("[AutoPayout] stuck-payout scan failed: %s", e)
        return

    for c in rows:
        created = c.created_at
        # Two kinds of row land in this scan now, and they carry DIFFERENT
        # idempotency keys. Printing the weekly key for a driver-initiated
        # instant cashout would send whoever is reconciling to look up a
        # transfer that does not exist under that name — and conclude the
        # money never moved, which is exactly the wrong half of the
        # decision below.
        if (c.method or "") == "instant":
            idem = f"cashout-fund-{c.id}"
        elif (c.method or "") == "panel":
            idem = f"panel_payout_{c.id}"
        elif created:
            idem = f"auto_payout_{c.user_id}_{_iso_week_stamp(created)}"
        else:
            idem = "?"
        logging.error(
            "[AutoPayout] STUCK PAYOUT — cashout #%s driver=%s $%.2f method=%s claimed=%s "
            "is still 'processing'. The balance is claimed and will NOT be paid again "
            "automatically. Look up idempotency_key=%s in Stripe: if the transfer "
            "exists set the row to 'completed', if it does not set it to 'failed' and "
            "add $%.2f back to the driver's pending_balance.",
            c.id, c.user_id, float(c.amount or 0.0), c.method or "standard",
            created.isoformat() if created else "?",
            idem,
            float(c.amount or 0.0),
        )


async def _release_payout_claim(driver_id: int, cashout_id: int, amount: float) -> None:
    """Undo a claim Stripe definitively refused: mark it failed, give the money back.

    Called ONLY for an error Stripe answered with a 4xx — the request reached
    Stripe and was rejected, so no transfer exists. A connection error or a 5xx
    is NOT this: those are ambiguous, and handing the balance back on an
    ambiguous error is precisely how a driver gets paid twice.
    """
    async with SessionLocal() as db:
        try:
            c = await db.get(Cashout, cashout_id)
            if c is None or c.status != "processing":
                logging.error(
                    "[AutoPayout] refusing to release cashout #%s — it is %r, not 'processing'",
                    cashout_id, getattr(c, "status", None),
                )
                return
            c.status = "failed"  # 'failed' rows are excluded from the earnings ledger
            drv = (
                await db.execute(
                    select(User).where(User.id == driver_id).with_for_update()
                )
            ).scalar_one_or_none()
            if drv is not None:
                drv.pending_balance = round(float(drv.pending_balance or 0.0) + amount, 2)
            await db.commit()
            logging.warning(
                "[AutoPayout] cashout #%s marked failed — $%.2f returned to driver %s",
                cashout_id, amount, driver_id,
            )
        except Exception as e:
            await db.rollback()
            logging.error(
                "[AutoPayout] could not release claim for cashout #%s (driver %s, $%.2f): %s "
                "— the row stays 'processing', reconcile by hand",
                cashout_id, driver_id, amount, e,
            )


async def _transfer_and_settle(
    driver_id: int, cashout_id: int, amount: float,
    connect_id: str, idem_key: str, fcm_token, _s,
    description: str = "Cruise weekly auto-payout",
) -> tuple[str, Optional[str]]:
    """Steps 2 and 3: send the money, then record what happened.

    Returns ("completed" | "failed" | "uncertain", Stripe's error text) so a
    payout started from the panel can tell the operator what happened.
    """

    def _create_transfer():
        return _s.Transfer.create(
            # int() alone truncates (12.34 * 100 is 1233.9999... in binary
            # float), quietly shaving a cent off every payout while the full
            # balance was zeroed. Round first.
            amount=max(int(round(amount * 100)), 50),
            currency="usd",
            destination=connect_id,
            description=f"{description} — cashout #{cashout_id}",
            metadata={"cashout_id": str(cashout_id), "driver_id": str(driver_id)},
            idempotency_key=idem_key,
        )

    try:
        # The Stripe SDK is synchronous. Called directly it froze the whole
        # event loop for the round-trip, once per driver, serially.
        transfer = await asyncio.to_thread(_create_transfer)
    except Exception as e:
        http_status = getattr(e, "http_status", None)
        definitely_rejected = isinstance(http_status, int) and 400 <= http_status < 500
        if definitely_rejected:
            logging.error(
                "[AutoPayout] Stripe rejected driver %s cashout #%s (HTTP %s): %s "
                "— balance returned",
                driver_id, cashout_id, http_status, e,
            )
            await _release_payout_claim(driver_id, cashout_id, amount)
            return "failed", str(getattr(e, "user_message", None) or e)
        else:
            logging.error(
                "[AutoPayout] Stripe call for driver %s cashout #%s ($%.2f) failed with NO "
                "definitive answer (%s). The transfer may or may not have gone through, so "
                "the balance stays claimed and the row stays 'processing'. Reconcile against "
                "idempotency_key=%s.",
                driver_id, cashout_id, amount, e, idem_key,
            )
        return "uncertain", str(e)

    try:
        transfer_id = transfer["id"]
    except Exception:
        transfer_id = getattr(transfer, "id", None)

    drv_locale = "es"
    async with SessionLocal() as db:
        try:
            c = await db.get(Cashout, cashout_id)
            if c is not None and c.status != "completed":
                c.status = "completed"
                await db.commit()
                drv = await db.get(User, driver_id)
                if drv is not None:
                    drv_locale = (drv.locale or "es").lower()
                # Payout confirmation email (2026-10-20, user spec "los 4"):
                # after the settle commits, once per cashout row.
                if c.payout_email_sent_at is None:
                    try:
                        from services.driver_emails import send_payout_email
                        if drv is not None and await send_payout_email(drv, amount):
                            c.payout_email_sent_at = datetime.now(timezone.utc)
                            await db.commit()
                    except Exception as e:
                        logging.warning(
                            "[AutoPayout] payout email failed for driver %s: %s",
                            driver_id, e)
        except Exception as e:
            await db.rollback()
            logging.error(
                "[AutoPayout] transfer %s SUCCEEDED for driver %s but cashout #%s could not "
                "be marked completed: %s — the balance is correctly claimed, only the row "
                "status is wrong; fix it by hand",
                transfer_id, driver_id, cashout_id, e,
            )

    logging.info(
        "[AutoPayout] Driver %s — $%.2f — transfer %s", driver_id, amount, transfer_id
    )
    if fcm_token:
        try:
            # ES/EN by driver locale (2026-10-20, user spec: this push was
            # English-only — every driver gets their own language).
            _es_push = drv_locale.startswith("es")
            _send_fcm_push(
                fcm_token,
                title="💰 ¡Pago enviado!" if _es_push else "💰 Payout Sent!",
                body=(f"${amount:.2f} ha sido transferido a tu cuenta bancaria."
                      if _es_push else
                      f"${amount:.2f} has been transferred to your bank account."),
                data={"type": "auto_payout", "amount": str(amount)},
            )
        except Exception as e:
            logging.warning("[AutoPayout] payout push failed for driver %s: %s", driver_id, e)
    return "completed", None


async def _payout_one_driver(driver_id: int, _s, source: str = "auto") -> Optional[dict]:
    """Claim → transfer → settle for exactly one driver.

    source="panel" is the panel's "Pagar ahora": same claim/transfer/settle,
    its own idempotency key per row (a week key would collide with that
    Monday's run), method "panel" on the row. Returns None when nothing was
    claimed, else {"status", "amount", "cashout_id", "error"}.
    """
    global _payout_in_flight

    # ── 0. HEAL the Connect id BEFORE claiming (2026-10-16, driver 54): the
    # attach endpoints route through `_usable_connect_id`, which replaces an
    # account this key can't reach (test/live mix-ups, foreign platforms) —
    # this path used the raw stored id, so one dead account failed every
    # weekly run with PermissionError and the driver never got paid. A failed
    # heal skips the driver this week with the balance INTACT (no claim).
    try:
        from routers.drivers import _usable_connect_id
        async with SessionLocal() as heal_db:
            drv0 = (
                await heal_db.execute(select(User).where(User.id == driver_id))
            ).scalar_one_or_none()
            if drv0 is None or not drv0.stripe_connect_id:
                return
            await _usable_connect_id(_s, drv0, heal_db)
    except Exception as e:
        logging.error(
            "[AutoPayout] connect heal failed for driver %s — skipping this run: %s",
            driver_id, e)
        return

    # ── 1. CLAIM (committed before a cent moves) ──────────────────────────
    async with SessionLocal() as db:
        drv = (
            await db.execute(
                # Row-level lock, taken and released inside this one short
                # transaction. skip_locked means a concurrent run walks past a
                # driver somebody else is already claiming instead of blocking.
                select(User).where(User.id == driver_id).with_for_update(skip_locked=True)
            )
        ).scalar_one_or_none()
        if drv is None:
            logging.info("[AutoPayout] driver %s is locked by another run — skipping", driver_id)
            return
        # Re-read under the lock rather than trusting the list this run was
        # built from: a concurrent run may already have claimed this balance,
        # in which case pending_balance is now 0 and there is nothing to send.
        amount = round(float(drv.pending_balance or 0.0), 2)
        if amount <= 1.0 or not drv.stripe_connect_id:
            return
        cashout = Cashout(user_id=drv.id, amount=amount, status="processing")
        if source == "panel":
            cashout.method = "panel"
        db.add(cashout)
        drv.pending_balance = 0.0
        await db.commit()
        cashout_id = int(cashout.id)
        connect_id = drv.stripe_connect_id
        fcm_token = drv.fcm_token
        claimed_at = getattr(cashout, "created_at", None) or datetime.now(timezone.utc)

    # The idempotency key identifies the LOGICAL payout, not the attempt.
    #
    # It was driver + calendar date, which only ever protected against a
    # duplicate inside the same day — the exact case that a crash-and-retry
    # does not fall into. Driver + ISO week matches the schedule the payout
    # actually runs on (one run per driver per week, Tuesday 02:00 UTC), so
    # every retry of the same week's payout carries the same key. The week is
    # taken from the CLAIM ROW's timestamp, not from "now", so a retry stays
    # bound to the run it belongs to instead of drifting into the next week.
    #
    # Deliberately NOT keyed on cashout.id: the whole failure being fixed is a
    # second attempt for the same week, and a second attempt means a second
    # cashout row, so a row-scoped key would collide with nothing and pay
    # twice. A week-scoped key errs the other way — if two claims for one
    # driver ever existed in one week, Stripe returns the first transfer
    # instead of creating a second. That direction is an underpayment, which
    # is visible and repairable; the other direction is money that is gone.
    #
    # Note this key is a SECOND line of defence only. Stripe retains
    # idempotency keys for about 24 hours, so it cannot stop a retry a week
    # later on its own. The committed claim above is what actually guarantees
    # the balance is never claimed twice.
    idem_key = f"auto_payout_{driver_id}_{_iso_week_stamp(claimed_at)}"
    description = "Cruise weekly auto-payout"
    if source == "panel":
        # The claim row above is what stops a double payment; this key only
        # makes a retry of THIS row return the same transfer.
        idem_key = f"panel_payout_{cashout_id}"
        description = "Cruise payout"

    # ── 2+3. TRANSFER and SETTLE, shielded ────────────────────────────────
    # Shutdown must not sever this in half. If SIGTERM arrives while Stripe is
    # in flight, the shielded task keeps going and gets a bounded grace period
    # to write down what happened.
    _payout_in_flight = True
    inner = asyncio.ensure_future(
        _transfer_and_settle(
            driver_id, cashout_id, amount, connect_id, idem_key, fcm_token, _s,
            description=description,
        )
    )
    try:
        status, error = await asyncio.shield(inner)
    except asyncio.CancelledError:
        try:
            await asyncio.wait_for(asyncio.shield(inner), _PAYOUT_SETTLE_GRACE)
        except BaseException:
            logging.error(
                "[AutoPayout] shutdown interrupted cashout #%s (driver %s, $%.2f) before it "
                "could be settled. The row stays 'processing' and the balance stays claimed, "
                "so it will NOT be paid again automatically — look up idempotency_key=%s in "
                "Stripe and close the row by hand.",
                cashout_id, driver_id, amount, idem_key,
            )
        raise
    finally:
        _payout_in_flight = False
    return {"status": status, "amount": amount, "cashout_id": cashout_id, "error": error}


async def _auto_payout_all_drivers():
    """Transfer pending_balance to every eligible driver via Stripe Connect."""
    if not STRIPE_SECRET:
        logging.warning("[AutoPayout] STRIPE_SECRET not configured — skipping")
        return
    try:
        import stripe as _s
        _s.api_key = STRIPE_SECRET
    except Exception as e:
        logging.error("[AutoPayout] Stripe import failed: %s", e)
        return

    # Surface anything a previous run left half-finished before adding to it.
    await _report_stuck_payouts()

    # Leadership is re-checked here, not just at boot. If this process quietly
    # lost the advisory lock, another one is the leader and will run its own
    # payout — this one must not also run. Re-acquiring is the same authority
    # the election uses, so a transient blip does not cost a whole week.
    if not _is_scheduler_leader and not await _try_become_scheduler_leader():
        logging.error(
            "[AutoPayout] this process does not hold the scheduler lock — skipping the run "
            "rather than risking a second payer"
        )
        return

    logging.info("[AutoPayout] Starting weekly payout run")
    async with SessionLocal() as db:
        # IDs only, no locks held across the run: locks live inside each
        # driver's own short transaction below. The old code held a
        # FOR UPDATE over the whole loop, but committed inside it, so every
        # lock was released after the first driver anyway.
        driver_ids = (
            await db.execute(
                select(User.id)
                .where(
                    and_(
                        User.role == "driver",
                        User.stripe_connect_id.isnot(None),
                        User.pending_balance > 1.0,
                    )
                )
                .order_by(User.id.asc())
            )
        ).scalars().all()

    logging.info("[AutoPayout] %d driver(s) eligible for payout", len(driver_ids))
    for _idx, driver_id in enumerate(driver_ids):
        try:
            await _payout_one_driver(int(driver_id), _s)
        except asyncio.CancelledError:
            logging.error(
                "[AutoPayout] run interrupted — the remaining %d driver(s) keep their "
                "balance and are paid on the next run",
                len(driver_ids) - _idx - 1,
            )
            raise
        except Exception as e:
            logging.error("[AutoPayout] Failed for driver %s: %s", driver_id, e)

# ── Single-leader election for background tasks ──────────────────────────
# Uvicorn runs multiple worker PROCESSES (UVICORN_WORKERS). Each one executes
# lifespan(), so every scheduler below used to run once per worker: two copies
# of the weekly payout loop, the scheduled-ride dispatcher, the ghost-driver
# agent, backups and the nightly reconcile.
#
# For the payout loop that meant both workers waking at the same Tuesday
# 02:00 UTC, both reading the same pending_balance and both transferring it —
# paying every driver twice. This lock is what stops that.
#
# A session-scoped Postgres advisory lock is the right primitive here: it is
# held by ONE connection, needs no table, and the database releases it
# automatically if the process dies, so a respawned worker can take over.
_leader_conn = None  # released on shutdown, never handed back to the pool
_is_scheduler_leader = False  # True only while this process holds the lock
_leader_guard = None  # asyncio.Lock, created lazily (see _get_leader_guard)


def _get_leader_guard() -> asyncio.Lock:
    """Serialise election attempts inside this process.

    Two callers race for leadership now (the boot path and the watchdog, plus
    the payout run's re-check). Without this they could both call
    engine.connect() and stomp _leader_conn, leaking the connection that owns
    the lock. Created lazily so no event loop is needed at import time.
    """
    global _leader_guard
    if _leader_guard is None:
        _leader_guard = asyncio.Lock()
    return _leader_guard


_standby_logged_at = 0.0  # monotonic — the "standing by" line logs once per 10 min per process


async def _try_become_scheduler_leader() -> bool:
    """True if THIS worker process should run the background schedulers.

    Returns True on SQLite (tests, local single-process runs) since there are
    no sibling workers to race with. Safe to call repeatedly: a process that
    already holds the lock short-circuits, and a process that does not either
    takes it or leaves empty-handed.
    """
    global _leader_conn, _is_scheduler_leader
    if IS_SQLITE:
        _is_scheduler_leader = True
        return True
    async with _get_leader_guard():
        if _is_scheduler_leader and _leader_conn is not None:
            return True
        conn = None
        try:
            # Raw connection outside the pool: an advisory lock lives as long
            # as its connection, so it must not be handed back to the pool and
            # reused by an unrelated query.
            conn = await engine.connect()
            got = await conn.scalar(
                text("SELECT pg_try_advisory_lock(:k)"), {"k": _SCHEDULER_LOCK_KEY}
            )
            if got:
                # End the implicit transaction that SELECT opened. A
                # connection parked "idle in transaction" for days is what
                # idle_in_transaction_session_timeout and every pooler reaper
                # go looking for, and killing it would drop the lock. The lock
                # itself is SESSION-scoped (pg_advisory_lock, not the _xact_
                # variant), so committing here does not release it.
                try:
                    await conn.rollback()
                except Exception:
                    pass
                _leader_conn = conn
                _is_scheduler_leader = True
                logging.info("[Leader] This worker owns the background schedulers")
                return True
            await conn.close()
            # 2026-10-15: the standby line used to fire on EVERY check per
            # worker — thousands of lines/hour drowning every real log
            # (the support-bot diagnosis was blind under the flood). Once
            # per 10 min per process.
            global _standby_logged_at
            _now = time.monotonic()
            if _now - _standby_logged_at > 600:
                _standby_logged_at = _now
                logging.info("[Leader] Another worker owns the schedulers — standing by")
            return False
        except Exception as e:
            # Never let lock trouble take the API down. Failing closed (no
            # schedulers) is safer than two workers racing over real money: a
            # missed payout run is recoverable, a doubled one is not.
            logging.error("[Leader] Advisory lock failed, skipping schedulers: %s", e)
            if conn is not None:
                try:
                    await conn.close()
                except Exception:
                    pass
            return False


# How often leadership is re-checked. Long enough to be free, short enough
# that a container that lost the boot race takes over within a minute of the
# previous one exiting.
_LEADER_CHECK_INTERVAL = 60


async def _leader_watchdog():
    """Keep exactly one process owning the schedulers, for as long as it runs.

    Two states used to be unrecoverable without a manual redeploy:

      * A process that LOST the election at boot never tried again. Railway
        overlaps containers during a deploy, so the outgoing container still
        holds the lock while the new one starts — the new one lost the race
        and then stood by forever. Ghost cleanup, the weekly payout, backups,
        audit retention, the nightly reconcile and the scheduled-ride
        dispatcher simply did not run until somebody deployed again.
      * A LEADER whose lock connection dropped (Postgres restart, pooler
        eviction, network blip) silently stopped being the leader. Postgres
        releases an advisory lock with its connection, and nobody ever took it.

    On not creating a second leader — the property that matters more than any
    of the above: the advisory lock is the authority, exactly one connection
    can hold it, and this loop only ever starts the schedulers after
    pg_try_advisory_lock has itself returned true. _start_scheduler_agents()
    is once-per-process, so re-acquiring the lock in a process that is already
    running the agents starts nothing a second time.

    The one case this does NOT fully resolve is a leader that loses the lock
    and cannot retake it: its agents keep running while another process may
    have taken over. Stopping and restarting live agents to close that window
    is more dangerous than the window itself, so the choice here is a loud
    ERROR instead — plus _auto_payout_all_drivers() re-checks leadership at
    run time, which keeps the money path single-writer regardless, and the
    per-driver claim in the payout makes even a concurrent run non-duplicating.
    """
    global _is_scheduler_leader, _leader_conn
    while True:
        await asyncio.sleep(_LEADER_CHECK_INTERVAL)
        try:
            if not _is_scheduler_leader:
                if await _try_become_scheduler_leader():
                    logging.warning("[Leader] took over the background schedulers")
                    await _start_scheduler_agents()
                continue

            # Leader: is the connection that holds the lock still alive?
            try:
                if _leader_conn is None:
                    raise RuntimeError("leader connection is gone")
                await _leader_conn.scalar(text("SELECT 1"))
                # Leave it idle, not idle-in-transaction (see the acquire path).
                try:
                    await _leader_conn.rollback()
                except Exception:
                    pass
                continue  # still healthy
            except Exception as e:
                logging.error("[Leader] lock connection is not usable: %s", e)

            _is_scheduler_leader = False
            old_conn, _leader_conn = _leader_conn, None
            if old_conn is not None:
                try:
                    await old_conn.close()
                except Exception:
                    pass

            if await _try_become_scheduler_leader():
                logging.warning(
                    "[Leader] lock connection replaced — leadership retained, "
                    "agents left running untouched"
                )
            else:
                logging.error(
                    "[Leader] LOST the scheduler lock and could not retake it. The "
                    "background schedulers in THIS process are still running while another "
                    "process may now be the leader. Payouts are still single-writer (the "
                    "run re-checks the lock and every payout claims its balance in the "
                    "database first), but redeploy to return to one leader."
                )
        except asyncio.CancelledError:
            raise
        except Exception as e:
            logging.error("[Leader] watchdog iteration failed: %s", e)


async def _release_scheduler_leadership() -> None:
    """Drop the advisory lock on shutdown so the next container can take it."""
    global _leader_conn, _is_scheduler_leader
    _is_scheduler_leader = False
    conn, _leader_conn = _leader_conn, None
    if conn is None:
        return
    try:
        await conn.close()
        logging.info("[Leader] scheduler lock released")
    except Exception as e:
        logging.warning("[Leader] releasing the scheduler lock failed: %s", e)


# Arbitrary but fixed application-wide key for the scheduler lock.
_SCHEDULER_LOCK_KEY = 771_120_045


async def _schedule_weekly_payouts():
    """Background loop: sleep until the next run (Monday 02:00 UTC, lands Wednesday), run payouts, repeat."""
    # A redeploy that interrupted a payout run is worth hearing about now,
    # not next Tuesday — this is the closest thing to a boot-time alarm the
    # payout has. Read-only, so it cannot make anything worse.
    try:
        await _report_stuck_payouts()
    except Exception as e:
        logging.error("[AutoPayout] boot-time stuck scan failed: %s", e)
    just_ran = False
    while True:
        # Boot may still catch today's run; after a run, next Monday.
        target = _next_payout_run(grace=not just_ran)
        wait_secs = (target - datetime.now(timezone.utc)).total_seconds()
        logging.info(
            "[AutoPayout] Next run scheduled at %s (in %.0f s)",
            target.isoformat(), wait_secs,
        )
        await asyncio.sleep(max(wait_secs, 0))
        await _auto_payout_all_drivers()
        just_ran = True
        await asyncio.sleep(60)  # prevent tight re-entry at the same second


# ── Background task registry ─────────────────────────────────────────────
# Every loop below used to be launched with a bare asyncio.create_task() and
# then forgotten: no reference was kept (so the garbage collector was free to
# drop a running task), and shutdown cancelled none of them. On SIGTERM the
# engine was disposed underneath twelve loops that were still mid-query.
#
# _safe_create_task (utils/helpers.py) already holds a strong reference and
# logs whatever a task dies of, so it is reused here rather than growing a
# second mechanism; this list adds only the handle needed to cancel them.
_BACKGROUND_TASKS: List[asyncio.Task] = []


def _spawn_background(coro, name: str) -> asyncio.Task:
    """Start a long-lived background loop and remember it for shutdown."""
    task = _safe_create_task(coro, name=name)
    _BACKGROUND_TASKS.append(task)
    return task


async def _shutdown_background_tasks(timeout: float = 10.0) -> None:
    """Cancel every registered loop and give it a moment to unwind.

    MUST run before the SQLAlchemy engine is disposed: a task cancelled after
    disposal wakes up on a dead engine. The brief wait is what lets a loop
    finish the statement it is in the middle of instead of being severed —
    and, for a payout caught mid-transfer, what lets its shielded settle write
    land before the process goes (see _payout_one_driver).
    """
    tasks = [t for t in _BACKGROUND_TASKS if not t.done()]
    _BACKGROUND_TASKS.clear()
    if not tasks:
        return
    for t in tasks:
        t.cancel()
    try:
        _, pending = await asyncio.wait(tasks, timeout=timeout)
    except Exception as e:  # pragma: no cover - defensive
        logging.warning("[Shutdown] waiting on background tasks failed: %s", e)
        return
    if pending:
        logging.warning(
            "[Shutdown] %d background task(s) did not stop within %.0fs: %s",
            len(pending), timeout,
            ", ".join(sorted((t.get_name() or "unnamed") for t in pending)),
        )
    else:
        logging.info("[Shutdown] %d background task(s) stopped cleanly", len(tasks))
    if _payout_in_flight:
        logging.error(
            "[Shutdown] a driver payout was STILL in flight when shutdown stopped waiting "
            "— look for the [AutoPayout] line naming the cashout left in 'processing'"
        )


# Set the instant the schedulers are started, so they can never be started a
# second time in one process (a re-election in a process that is already the
# leader must be a no-op). Checked and set with no await in between, which in
# a single-threaded event loop makes it atomic.
_scheduler_agents_started = False


async def _start_scheduler_agents() -> None:
    """Start every leader-only background agent, staggered.

    The stagger used to sit in lifespan() BEFORE its yield. ASGI startup has
    to complete before uvicorn serves anything, so those three sleeps kept the
    container from answering /ping for 30s on top of DB init — against a
    120s healthcheck budget that the last deploy needed four attempts to meet.

    The stagger itself is worth keeping: it stops a dozen loops from opening
    connections in the same instant at boot. It just has no business running
    before the app is allowed to serve traffic, so it lives here, in a task.

    Start ORDER is unchanged from the original phases. Nothing here depends on
    anything else here — they are independent periodic loops — so the order is
    a courtesy to the connection pool, not a requirement.
    """
    global _scheduler_agents_started
    if _scheduler_agents_started:
        return
    _scheduler_agents_started = True

    # Phase 2: Critical background agents only (5s delay)
    await asyncio.sleep(5)
    wait_timeout_agent.set_db_session_maker(SessionLocal)
    await wait_timeout_agent.start()
    logging.info("[Lifespan] Phase 2 agents started (wait_timeout)")

    # Phase 3: Low-priority agents (staggered, 15s apart)
    await asyncio.sleep(10)
    ghost_driver_agent.set_db_session_maker(SessionLocal)
    await ghost_driver_agent.start()
    safety_monitor_agent.set_db_session_maker(SessionLocal)
    await safety_monitor_agent.start()
    logging.info("[Lifespan] Phase 3 agents started (ghost_driver, safety_monitor)")

    # Phase 4: Periodic tasks (30s delay) — full set with DB-smart intervals
    await asyncio.sleep(15)
    _spawn_background(_audit_flush_loop(), "audit_flush")
    _spawn_background(_audit_retention_loop(), "audit_retention")
    _spawn_background(_scheduled_ride_dispatcher(), "scheduled_ride_dispatcher")
    _spawn_background(_scheduled_ride_reminder_loop(), "scheduled_ride_reminder")
    _spawn_background(_rating_aftermath_loop(), "rating_aftermath")
    logging.info("[Lifespan] Phase 4 periodic tasks started")

    # Re-enabled agents with longer intervals to reduce PgBouncer churn
    _spawn_background(_schedule_weekly_payouts(), "weekly_payouts")
    # Only Cruise's share goes to the bank; the drivers' stays for Monday.
    from services.platform_reserve import platform_reserve_loop
    _spawn_background(platform_reserve_loop(lambda: _is_scheduler_leader), "platform_reserve")
    _spawn_background(_backup_scheduler(), "backup_scheduler")
    # Proactive support agent DISABLED (2026-08-17): it opened support chats
    # automatically (first-trip congrats to drivers, bad-trip outreach to
    # riders) and those system-created threads must not exist.
    _spawn_background(_scheduled_rides_available_notify_loop(), "scheduled_rides_notify")
    _spawn_background(_nightly_reconcile_loop(), "nightly_reconcile")
    _spawn_background(_driver_referral_expiry_loop(), "driver_referral_expiry")
    from driver_email_agent import run_driver_email_agent
    _spawn_background(run_driver_email_agent(), "driver_email_agent")

    # Class-based autonomous agents
    document_expiry_agent.set_db_session_maker(SessionLocal)
    await document_expiry_agent.start()

    background_recheck_agent.set_db_session_maker(SessionLocal)
    await background_recheck_agent.start()

    document_approval_agent.set_db_session_maker(SessionLocal)
    await document_approval_agent.start()

    rating_moderator_agent.set_db_session_maker(SessionLocal)
    await rating_moderator_agent.start()

    cruise_level_agent.set_db_session_maker(SessionLocal)
    await cruise_level_agent.start()

    chat_retention_agent.set_db_session_maker(SessionLocal)
    await chat_retention_agent.start()
    logging.info("[Lifespan] Class-based agents started")

    # Support-bot watchdog (2026-10-14, user mandate: "si 50 o 100 personas
    # escriben, el robot debe responder sin problemas y sin fallas
    # silenciosas"): every 10 min the scheduler leader hands every chat left
    # silent past the debounce grace back to the bot, which answers the
    # pending message on the spot. First run 75 s after boot (covers whatever
    # died while the server was down).
    async def _support_bot_watchdog():
        await asyncio.sleep(75)
        while True:
            if _is_scheduler_leader:
                try:
                    from routers.support import sweep_stuck_bot_chats
                    async with SessionLocal() as db:
                        res = await sweep_stuck_bot_chats(db)
                    # Every tick reports — a silent watchdog is as blind as a
                    # silent bot (2026-10-15: the leader flood hid everything).
                    logging.warning(
                        "[SupportBot] watchdog tick: reactivated=%s skipped_human=%s",
                        res["reactivated"], res["skipped_attended_by_human"])
                except Exception as e:
                    logging.warning("[SupportBot] watchdog sweep failed: %s", e)
            await asyncio.sleep(600)
    _safe_create_task(_support_bot_watchdog())

    # Live scheduled-ride board (owner 2026-10-30): bumps the Firestore doc
    # the driver app listens to whenever an open reservation appears or
    # leaves, so the GO-side badge and the scheduled page refresh at once.
    from services.scheduled_board import scheduled_board_loop
    _safe_create_task(scheduled_board_loop(lambda: _is_scheduler_leader))

    # Heat zones (owner 2026-11-05): the leader folds live rider demand into
    # 400 m cells and writes config/rider_heat when they change (~1.5 s).
    from services.rider_heat import rider_heat_loop
    _safe_create_task(rider_heat_loop(lambda: _is_scheduler_leader))
    # Evelin's five website holds refused on 2026-12-05 (one-off release).
    from services.release_stuck_holds import release_stuck_holds
    _safe_create_task(release_stuck_holds(lambda: _is_scheduler_leader))
    # Trip #846 finished by mistake (2026-12-10): delete it and take its $20.16
    # back from the driver, once, through the panel's own delete.
    from services.remove_trip_846 import remove_trip_846
    _safe_create_task(remove_trip_846(lambda: _is_scheduler_leader))
    # Frances (#593) could not log in with her number (2026-12-12): it was
    # stored without the 1 and an empty account (#630) took it. Once.
    from services.fix_phone_593 import fix_phone_593
    _safe_create_task(fix_phone_593(lambda: _is_scheduler_leader))
    # Any account without its panel record (2026-12-05 web, 2026-12-10 all):
    # at startup and every 6 h the leader writes the missing ones.
    from services.web_account_mirror import mirror_missing_accounts
    _safe_create_task(mirror_missing_accounts(lambda: _is_scheduler_leader))
    # The rider's reminder the night before a reservation (2026-11-16).
    from services.rider_reminders import rider_reminder_loop
    _spawn_background(rider_reminder_loop(lambda: _is_scheduler_leader), "rider_night_reminder")
    # Notices on the operators' phones (2026-11-16): leader only, same pulse.
    from services.panel_push import panel_push_loop
    _spawn_background(panel_push_loop(lambda: _is_scheduler_leader), "panel_push")
    # Drivers on a trip, live from RTDB to the panel (2026-11-17, #833).
    from services.rtdb_live_fix import rtdb_live_fix_loop
    _spawn_background(rtdb_live_fix_loop(lambda: _is_scheduler_leader), "rtdb_live_fix")
    # The support robot learns from how the team answered (2026-12-14):
    # leader only, once a night, anonymized closed chats → playbook + cases.
    from services.support_learning import learning_loop
    _spawn_background(learning_loop(lambda: _is_scheduler_leader), "support_learning")

    # Driving-time dispatch learns from real pickups (owner 2026-11-01): every
    # worker reloads its own correction factors; the leader prunes old rows.
    from services.pickup_eta import calibration_loop
    _spawn_background(calibration_loop(lambda: _is_scheduler_leader), "pickup_eta_calibration")

    _spawn_background(_cache_sweep(), "cache_sweep")

    logging.info("🚀 Cruise backend FULLY OPERATIONAL — all agents active")


async def _cache_sweep():
    """Sweep the in-process caches every 60s."""
    while True:
        await asyncio.sleep(60)
        try:
            sweep_caches()
        except Exception:
            pass


async def _scheduler_bootstrap() -> None:
    """Contest the leadership, then keep contesting it for as long as we run."""
    # Started FIRST, and in leader and non-leader alike: the leader watches its
    # lock, everyone else waits for it to come free. Starting it after the
    # election would tie the watchdog's existence to a path that takes 30s of
    # deliberate stagger to return — and that can itself fail.
    _spawn_background(_leader_watchdog(), "leader_watchdog")
    try:
        if await _try_become_scheduler_leader():
            await _start_scheduler_agents()
        else:
            logging.info("[Lifespan] Not the scheduler leader — serving requests only")
    except asyncio.CancelledError:
        raise
    except Exception as e:
        logging.error("[Lifespan] Scheduler bootstrap failed: %s", e, exc_info=True)


@asynccontextmanager
async def lifespan(app: FastAPI):
    """Optimized startup: critical path first, agents staggered."""
    # Thread budget, per worker (2026-10-01, 7500-sim load run). Railway
    # caps the container at 1000 pids total: anyio's default 40-token
    # thread pool + asyncio's default 32-thread executor PER WORKER x 12
    # workers is ~900 threads, and once the kernel refused new threads
    # every request needing a sync dependency (HMAC/JWT verify runs in the
    # anyio pool) died with RuntimeError("can't start new thread") → the
    # 500 storm. The sync deps are ~50µs of hashing each, so a dozen
    # tokens is still thousands of req/s of headroom per worker.
    try:
        import anyio.to_thread as _anyio_thread
        from concurrent.futures import ThreadPoolExecutor as _TPE
        _anyio_thread.current_default_thread_limiter().total_tokens = int(
            os.environ.get("ANYIO_THREAD_TOKENS", "12"))
        asyncio.get_running_loop().set_default_executor(
            _TPE(max_workers=int(os.environ.get("LOOP_EXECUTOR_THREADS", "8")),
                 thread_name_prefix="loop-exec")
        )
    except Exception as _tbudget_err:  # never block boot on pool tuning
        logging.error("[Lifespan] thread-pool budget setup failed: %s", _tbudget_err)

    from services.event_bus import event_bus as _eb
    _eb.start_heartbeat()

    # Multi-worker fan-out for SSE (2026-10-01, 5k-driver load test): with
    # more than one uvicorn worker an SSE stream only exists inside the
    # process that accepted it, so every push is also fanned through Redis
    # pub/sub. Single-worker deploys skip the bridge entirely — realtime
    # then depends on nothing but this process, exactly as before.
    try:
        if int(os.environ.get("UVICORN_WORKERS", "1")) > 1:
            _redis_url = (os.environ.get("REDIS_URL") or os.environ.get("REDIS_TLS_URL") or "").strip()
            if _redis_url:
                await _eb.start_redis_bridge(_redis_url)
            else:
                logging.error(
                    "[Lifespan] UVICORN_WORKERS>1 but no REDIS_URL — SSE "
                    "events will only reach clients on the same worker"
                )
    except Exception as _bridge_err:  # never block boot on the bridge
        logging.error("[Lifespan] SSE Redis bridge failed to start: %s", _bridge_err)

    # Resolve the support LLM provider now and say which one won.
    #
    # The module logs this at import, but routers/support.py imports it
    # lazily inside the endpoint — so the line only appeared once a rider
    # had already written in, which is exactly too late to notice that
    # the key is missing and every conversation is being handed to a
    # human. Touching it here makes a misconfigured deploy visible in the
    # startup logs. Guarded: support must degrade, never block boot.
    try:
        from services.openai_support_service import _MODEL, _PROVIDER
        if _PROVIDER == "none":
            logging.warning(
                "[Support AI] no provider configured — every support chat "
                "will be handed straight to a human. Set MOONSHOT_API_KEY."
            )
        else:
            logging.info("[Support AI] provider=%s model=%s", _PROVIDER, _MODEL)
    except Exception as _e:  # noqa: BLE001
        logging.error("[Support AI] failed to initialise: %s", _e)

    # ── CRITICAL PATH: DB init (SYNCHRONOUS - blocks startup until done) ──
    db_initialized = False
    for _attempt in range(5):
        try:
            if IS_SQLITE:
                async with engine.begin() as conn:
                    await conn.run_sync(Base.metadata.create_all)
                    await conn.execute(text("PRAGMA journal_mode=WAL"))
                    await conn.execute(text("PRAGMA synchronous=NORMAL"))
                    await conn.execute(text("PRAGMA busy_timeout=30000"))
                    await conn.execute(text("PRAGMA cache_size=-64000"))
                    await _migrate_add_columns(conn)
            else:
                # PostgreSQL: use sync SQLAlchemy for DDL
                from sqlalchemy import create_engine
                from db_url import resolve_database_url
                sync_url = resolve_database_url(async_driver=False)
                # Ensure we use plain postgresql:// for sync engine
                for prefix in ("postgresql+asyncpg://", "postgresql+psycopg://", "postgres://"):
                    if sync_url.startswith(prefix):
                        sync_url = "postgresql://" + sync_url[len(prefix):]
                        break
                logging.info("[DB Init] Using sync URL: %s", sync_url.replace("//", "//***:").rsplit("@", 1)[-1] if "@" in sync_url else sync_url)
                sync_engine = create_engine(
                    sync_url,
                    echo=False,
                    connect_args={"sslmode": "require", "connect_timeout": 15, "options": "-c search_path=public"},
                )
                # Set search_path and create tables
                with sync_engine.begin() as sync_conn:
                    sync_conn.execute(text("SET search_path TO public"))
                    Base.metadata.create_all(sync_conn, checkfirst=True)
                    logging.info("[DB Init] Tables created/verified")
                sync_engine.dispose()
                
                # Verify tables exist with async connection
                async with engine.begin() as conn:
                    result = await conn.execute(text("SELECT tablename FROM pg_tables WHERE schemaname = 'public'"))
                    tables = [row[0] for row in result.fetchall()]
                    logging.info("[DB Init] Public tables: %s", tables)
                    required = ['users', 'trips', 'dispatch_offers', 'vehicles', 'documents']
                    missing = [t for t in required if t not in tables]
                    if missing:
                        logging.error("[DB Init] MISSING tables: %s", missing)
                        raise RuntimeError(f"Missing tables: {missing}")
                    logging.info("[DB Init] All required tables present ✓")
                    
                    # CRITICAL: Verify async engine can actually query the tables
                    # (catches search_path mismatches where tables exist in public
                    # but the connection searches a different schema first)
                    for tbl in required:
                        try:
                            await conn.execute(text(f"SELECT 1 FROM {tbl} LIMIT 0"))
                            logging.info("[DB Init] Table %s accessible from async engine ✓", tbl)
                        except Exception as _verify_err:
                            logging.error("[DB Init] Table %s NOT accessible from async engine: %s", tbl, _verify_err)
                            raise RuntimeError(f"Table {tbl} exists but is not accessible: {_verify_err}")
            
            # Column migrations run at boot too (user spec 2026-09-30, "eso
            # no deberia suceder receurda"): a new ORM column must reach prod
            # WITH the deploy that carries it — never depend on someone
            # remembering /admin/run-migrations. The list is idempotent
            # (per-column information_schema existence check inside nested
            # transactions), so a healthy boot pays only the SELECTs and a
            # failed ALTER logs without blocking startup. INDEX creation
            # stays manual (heavier DDL — the note below).
            if not IS_SQLITE:
                try:
                    async with engine.begin() as conn:
                        await _migrate_postgres(conn)
                    logging.info("[DB Init] Column migrations applied (idempotent)")
                except Exception as _mig_err:
                    logging.error("[DB Init] column migration failed (non-fatal): %s", _mig_err)

            if not IS_SQLITE:
                try:
                    from services.sector_defaults import migrate_live_sector_map
                    async with engine.begin() as conn:
                        await migrate_live_sector_map(conn)
                except Exception as _sector_mig_err:
                    logging.error(
                        "[DB Init] sector map migration failed (non-fatal): %s",
                        _sector_mig_err)

            # Contracts seed (2026-10-21, user spec — Uber-style
            # e-acceptance): the 5 legal documents land in legal_documents
            # on first boot, on BOTH backends (tests run SQLite); idempotent
            # (empty-table only) so operator edits from dispatch never get
            # clobbered by a redeploy.
            try:
                from services.legal_documents import seed_legal_documents
                async with SessionLocal() as _legal_db:
                    await seed_legal_documents(_legal_db)
            except Exception as _seed_err:
                logging.error("[DB Init] legal seed failed (non-fatal): %s", _seed_err)

            # NOTE: PostgreSQL index migrations moved to standalone script
            # (backend/run_migrations.py) to avoid running DDL on every boot.
            # Indexes are created with IF NOT EXISTS, but checking pg_indexes
            # on every startup adds latency and locks. Run migrations manually
            # after schema changes instead.
            logging.info("[DB Init] Skipping on-boot index migration — use run_migrations.py for DDL changes")
            
            db_initialized = True
            logging.info("Database initialized successfully")
            break
        except Exception as _e:
            logging.warning("DB init attempt %d/5 failed: %s", _attempt + 1, _e, exc_info=_attempt == 4)
            if _attempt < 4:
                await asyncio.sleep(3)
    
    if not db_initialized:
        logging.error("[DB Init] CRITICAL: Database could not be initialized after 5 attempts")
        logging.error("[DB Init] The server will start but agents will fail")
        # Don't return - let the server start so health checks pass
        # But skip agent startup

    # ── Startup config validation (logs warnings for missing services) ──
    try:
        from config import validate_startup_config
        validate_startup_config()
    except Exception as _cfg_err:
        logging.warning("[Lifespan] Startup config validation failed: %s", _cfg_err)

    # Only start agents if DB is initialized
    if db_initialized:
        logging.info("[Lifespan] Starting agent initialization...")

        # ── Load revoked tokens (blocks JWT validation) ──
        try:
            await load_revoked_tokens_from_db()
            logging.info("[Lifespan] Revoked tokens loaded")
        except Exception as _e:
            logging.warning("[Lifespan] Revoked tokens load failed: %s", _e)
        # Every worker re-reads new revocations each minute: a logout handled
        # by one worker must reach the others (2026-12-14).
        _safe_create_task(refresh_revoked_tokens_loop(), name="revoked_tokens_refresh")

        # ── Staggered agent startup (avoid thundering herd) ──
        # Phase 1: Critical agents (0s delay)
        # These start in EVERY worker: request handlers call
        # guardian_agent.request_guardian, so a worker without it would fail
        # those requests.
        guardian_agent.set_db_session_maker(SessionLocal)
        await guardian_agent.start()
        await security_guardian.start_heartbeat()
        logging.info("[Lifespan] Phase 1 agents started (guardian, security)")

        # ── Scheduler leadership + the rest of the agents ──
        # Everything from here down is a periodic background loop, and uvicorn
        # runs several worker PROCESSES that each execute this function. Every
        # loop therefore ran once per worker — including the weekly payout,
        # which read the same pending_balance in both workers and transferred
        # it twice. Only the leader runs them.
        #
        # Handed to a task rather than awaited: ASGI lifespan startup must
        # finish before uvicorn serves a single request, and the election plus
        # the 30s of deliberate stagger inside it used to run before the yield
        # below — 30s of a 120s deploy healthcheck budget spent not answering
        # /ping, on top of a DB init that can itself take ~87s.
        _spawn_background(_scheduler_bootstrap(), "scheduler_bootstrap")
    else:
        logging.error("[Lifespan] Agents NOT started because DB initialization failed")

    yield
    # ── Cleanup ──
    # Background loops FIRST: they hold sessions, and cancelling them after the
    # engine is disposed wakes them up on a dead engine mid-statement.
    await _shutdown_background_tasks()
    await security_guardian.stop_heartbeat()
    await guardian_agent.stop()
    # Safe on agents this process never started — stop() is a no-op without a
    # task, and a non-leader only ever started the Phase 1 pair above.
    await ghost_driver_agent.stop()
    await safety_monitor_agent.stop()
    await document_expiry_agent.stop()
    await background_recheck_agent.stop()
    await document_approval_agent.stop()
    await rating_moderator_agent.stop()
    await wait_timeout_agent.stop()
    await chat_retention_agent.stop()
    # Started with the others but never stopped, so its loop outlived the
    # engine on every redeploy.
    await cruise_level_agent.stop()
    # Hand the advisory lock back before the engine goes, so the container
    # replacing this one can take over on its first attempt instead of waiting
    # for Postgres to notice the connection died.
    await _release_scheduler_leadership()
    # Dispose SQLAlchemy engine to close all pooled connections gracefully
    try:
        from models.database import engine as _engine
        await _engine.dispose()
        logging.info("[Shutdown] Database engine disposed — all connections closed")
    except Exception as _e:
        logging.warning("[Shutdown] Engine dispose warning: %s", _e)


async def _audit_flush_loop():
    """Flush audit logs to DB every 30s."""
    while True:
        await asyncio.sleep(30)
        try:
            await flush_audit_logs_to_db()
        except Exception:
            pass


async def _rating_aftermath_loop():
    """Two rating chores that have to happen on a clock, not on a request.

    One: the delayed word to a driver whose trip earned 3 stars or fewer.
    It waits half an hour on purpose — sent on the spot it would point
    straight at the rider who just got out of the car.

    Two: releasing drivers whose temporary deactivation has run out. This
    is the only way back: a suspended driver takes no trips, so no rating
    will ever arrive to lift them.

    A minute of granularity is plenty for both, and both are idempotent —
    they dedup against what they have already written, so a redeploy in
    the middle of either costs nothing.
    """
    from services import rating_actions

    while True:
        await asyncio.sleep(60)
        try:
            async with SessionLocal() as db:
                await rating_actions.deliver_due_followups(db)
                await rating_actions.release_expired_suspensions(db)
        except Exception as e:
            logging.warning("[RatingAftermath] loop iteration failed: %s", e)


# Days of audit history kept in Postgres. Older entries are archived to
# object storage and removed from the table.
AUDIT_RETENTION_DAYS = int(os.getenv("AUDIT_RETENTION_DAYS", "90"))
_AUDIT_ARCHIVE_BATCH = 5000


async def _archive_and_prune_audit_logs() -> None:
    """Move audit rows older than AUDIT_RETENTION_DAYS to object storage.

    audit_logs is the only table here that grows without bound — it is
    already the largest in the database — and nothing ever pruned it.

    Rows are ARCHIVED, never merely deleted. Each row carries prev_hash and
    entry_hash: the table is a tamper-evident chain, and dropping the oldest
    rows outright would leave the surviving ones pointing at entries that no
    longer exist anywhere, destroying exactly the property the chain was
    built to provide. The archive keeps both hashes, so history stays
    verifiable after the rows leave Postgres.

    Ordering is deliberate: upload, confirm, then delete. If the upload
    fails the rows stay in the database — losing disk space is recoverable,
    losing the audit trail is not.
    """
    from services.storage import archive_bytes

    cutoff = datetime.now(timezone.utc) - timedelta(days=AUDIT_RETENTION_DAYS)

    async with SessionLocal() as db:
        result = await db.execute(
            select(AuditLog)
            .where(AuditLog.ts < cutoff)
            .order_by(AuditLog.id.asc())
            .limit(_AUDIT_ARCHIVE_BATCH)
        )
        rows = result.scalars().all()
        if not rows:
            return

        payload = "\n".join(
            json.dumps(
                {
                    "id": r.id,
                    "ts": r.ts.isoformat() if r.ts else None,
                    "event": r.event,
                    "ip": r.ip,
                    "user_id": r.user_id,
                    "details": r.details,
                    "prev_hash": r.prev_hash,
                    "entry_hash": r.entry_hash,
                },
                sort_keys=True,
            )
            for r in rows
        ).encode()

        first_id, last_id = rows[0].id, rows[-1].id
        day = datetime.now(timezone.utc).strftime("%Y%m%d")
        key = f"audit-archive/{day}/audit_{first_id}_{last_id}.jsonl"

        try:
            await archive_bytes(payload, key)
        except Exception as e:
            # Includes S3 being unconfigured. Keep the rows.
            logging.error(
                "[AuditRetention] Archive failed for ids %s-%s — keeping rows: %s",
                first_id, last_id, e,
            )
            return

        await db.execute(
            text("DELETE FROM audit_logs WHERE id BETWEEN :a AND :b"),
            {"a": first_id, "b": last_id},
        )
        await db.commit()

    logging.info(
        "[AuditRetention] Archived %d rows (ids %s-%s) to %s and pruned them",
        len(rows), first_id, last_id, key,
    )
    # Leaves its own trace in the chain: the gap in ids is explained by an
    # entry that names the archive holding the missing rows.
    _security_audit_log(
        "audit_archive",
        "system",
        f"ids={first_id}-{last_id} count={len(rows)} key={key}",
    )


async def _audit_retention_loop():
    """Prune archived audit history daily. Leader-only, like every loop here."""
    while True:
        # Offset from startup so it never collides with the deploy itself.
        await asyncio.sleep(3600)
        try:
            await _archive_and_prune_audit_logs()
        except Exception as e:
            logging.error("[AuditRetention] Run failed: %s", e)
        await asyncio.sleep(86400 - 3600)

# Use orjson for 2-10x faster JSON serialization if available
try:
    import orjson
    from fastapi.responses import ORJSONResponse
    _default_response_class = ORJSONResponse
except ImportError:
    _default_response_class = JSONResponse

app = FastAPI(title="Cruise Ride API", lifespan=lifespan, docs_url=None, redoc_url=None, openapi_url=None, default_response_class=_default_response_class)

# Pydantic's default 422 handler echoes the request body back inside each
# error's `input` — including the plaintext password and the SSN, which then
# render straight into the client's error banner. Keep the useful part
# (what is missing or invalid), mask the sensitive keys.
from fastapi.exceptions import RequestValidationError as _RequestValidationError
from fastapi.responses import JSONResponse as _JSONResponse

_SENSITIVE_ERROR_KEYS = {
    "password", "new_password", "old_password", "current_password",
    "ssn", "token", "id_token", "access_token", "refresh_token",
}


def _mask_validation_inputs(value):
    if isinstance(value, dict):
        return {
            k: ("***" if str(k).lower() in _SENSITIVE_ERROR_KEYS else _mask_validation_inputs(v))
            for k, v in value.items()
        }
    if isinstance(value, list):
        return [_mask_validation_inputs(v) for v in value]
    # A NaN/Infinity in the request (json.loads accepts them) echoed back
    # made the 422 itself fail to encode — a 500 (2026-12-14).
    if isinstance(value, float) and not math.isfinite(value):
        return str(value)
    if isinstance(value, (str, int, float, bool)) or value is None:
        return value
    # pydantic v2 packs the raised ValueError into ctx — serialize it, never
    # fail the error response over it.
    return str(value)


@app.exception_handler(_RequestValidationError)
async def _validation_exception_handler(request: Request, exc: _RequestValidationError):
    return _JSONResponse(
        status_code=422,
        content={"detail": _mask_validation_inputs(exc.errors())},
    )

# Configure Socket.io JWT (same secret as REST API)
# Guard: if JWT_SECRET is empty/missing, fail fast with a clear message.
if not JWT_SECRET:
    raise ValueError(
        "JWT_SECRET is not set. Check Railway Variables (or .env for local dev). "
        "This is required for WebSocket authentication."
    )
_configure_socketio(jwt_secret=JWT_SECRET, algorithm=JWT_ALGORITHM)

# Wrap FastAPI with Socket.io ASGI app
socket_app = socketio.ASGIApp(sio, other_asgi_app=app, socketio_path="/socket.io")

# ── Router modules ─────────────────────────────────────────────
from routers.auth import router as auth_router
from routers.trips import router as trips_router
from routers.drivers import router as drivers_router
from routers.dispatch import router as dispatch_router
from routers.support import router as support_router, _rehydrate_pending_reminders
from routers.voice import router as voice_router
from routers.masked_calls import router as masked_calls_router
from routers.payments import router as payments_router
from routers.admin import router as admin_router
from routers.misc import router as misc_router
from routers.rider_pricing import router as rider_pricing_router
from routers.admin_promotions import router as admin_promotions_router
from routers.scheduled import router as scheduled_router
from routers.referrals import router as referrals_router
from routers.driver_referrals import (
    router as driver_referrals_router,
    expire_stale_driver_referrals,
)
from routers.vip import router as vip_router
from routers.system import router as system_router
from routers.uploads import router as uploads_router
from routers.webhooks import router as webhooks_router
from routers.worker import router as worker_router
from routers.legal import router as legal_router
from routers.store import router as store_router
from routers.zero_tolerance import router as zero_tolerance_router
from routers.heat_zones import router as heat_zones_router
from routers.admin_rider_cards import router as admin_rider_cards_router
from routers.admin_user_profile import router as admin_user_profile_router
from routers.admin_trip_page import router as admin_trip_page_router
from routers.admin_rider_payments import router as admin_rider_payments_router
from routers.web_trip_docs import router as web_trip_docs_router
from routers.admin_home import router as admin_home_router
from routers.admin_airports import router as admin_airports_router
from routers.admin_support_inbox import router as admin_support_inbox_router
from routers.admin_pulse import router as admin_pulse_router
from routers.admin_trips_board import router as admin_trips_board_router
from routers.admin_fleet_map import router as admin_fleet_map_router
from routers.admin_reservations import router as admin_reservations_router
from routers.admin_riders_list import router as admin_riders_list_router
from routers.admin_riders_no_id import router as admin_riders_no_id_router
from routers.driver_levels import router as driver_levels_router
from routers.driver_profile import router as driver_profile_router
from routers.driver_waybill import router as driver_waybill_router
from routers.driver_reservation_times import router as driver_reservation_times_router
from routers.favorite_drivers import router as favorite_drivers_router
from routers.admin_rider_create import router as admin_rider_create_router
from routers.admin_reschedule import router as admin_reschedule_router
from routers.admin_drivers_list import router as admin_drivers_list_router
from routers.trip_nav_route import router as trip_nav_route_router
from routers.driver_trip_report import router as driver_trip_report_router
from routers.admin_driver_reports import router as admin_driver_reports_router
from routers.trip_cancel_quote import router as trip_cancel_quote_router
from routers.admin_new_trip import router as admin_new_trip_router
from routers.traffic_corridor import router as traffic_corridor_router
from routers.web_verification import router as web_verification_router
from routers.agency_portal import router as agency_portal_router
from routers.admin_agencies import router as admin_agencies_router
from services.event_bus import event_bus

app.include_router(auth_router)
app.include_router(trips_router)
app.include_router(drivers_router)
app.include_router(dispatch_router)
app.include_router(support_router)
app.include_router(voice_router)
app.include_router(masked_calls_router)
app.include_router(payments_router)
app.include_router(admin_router)
app.include_router(misc_router)
app.include_router(rider_pricing_router)
app.include_router(admin_promotions_router)
app.include_router(scheduled_router)
app.include_router(referrals_router)
app.include_router(driver_referrals_router)
app.include_router(vip_router)
app.include_router(system_router)
app.include_router(uploads_router)
app.include_router(webhooks_router)
app.include_router(worker_router)
app.include_router(legal_router)
app.include_router(store_router)
app.include_router(zero_tolerance_router)
app.include_router(heat_zones_router)
app.include_router(admin_rider_cards_router)
app.include_router(admin_user_profile_router)
app.include_router(admin_trip_page_router)
app.include_router(admin_rider_payments_router)
app.include_router(web_trip_docs_router)
app.include_router(admin_home_router)
app.include_router(admin_airports_router)
app.include_router(admin_support_inbox_router)
app.include_router(admin_pulse_router)
app.include_router(admin_trips_board_router)
app.include_router(admin_fleet_map_router)
app.include_router(admin_reservations_router)
app.include_router(admin_riders_list_router)
app.include_router(admin_riders_no_id_router)
app.include_router(driver_levels_router)
app.include_router(driver_profile_router)
app.include_router(driver_waybill_router)
app.include_router(driver_reservation_times_router)
app.include_router(favorite_drivers_router)
app.include_router(admin_rider_create_router)
app.include_router(admin_reschedule_router)
app.include_router(admin_drivers_list_router)
app.include_router(trip_nav_route_router)
app.include_router(driver_trip_report_router)
app.include_router(admin_driver_reports_router)
app.include_router(trip_cancel_quote_router)
app.include_router(admin_new_trip_router)
app.include_router(traffic_corridor_router)
app.include_router(web_verification_router)
# Cruise in Ride Partners — travel agencies (owner 2026-12-22)
app.include_router(agency_portal_router)
app.include_router(admin_agencies_router)

# Load-test auth exists only on staging: mounted AND self-gated by
# LOAD_TEST=1 — production never includes it (the 404 double-check inside
# stands even if this line were ever uncommented there by mistake).
if os.environ.get("LOAD_TEST") == "1":
    from routers.loadtest import router as _loadtest_router
    app.include_router(_loadtest_router)

# Serve static legal documents (FCRA Summary of Rights PDF, disclosures, etc.)
app.mount(
    "/static",
    StaticFiles(directory=os.path.join(os.path.dirname(os.path.abspath(__file__)), "static")),
    name="static",
)

# The ad screen on the tablet behind the front seat (owner 2026-12-16):
# /tablet/ answers its index.html so the kiosk's start URL sits inside the
# service worker's scope and the screen boots with no internet.
app.mount(
    "/tablet",
    StaticFiles(
        directory=os.path.join(os.path.dirname(os.path.abspath(__file__)), "static", "tablet"),
        html=True,
    ),
    name="tablet_screen",
)

# Cruise in Ride Partners (owner 2026-12-22): the travel agencies' own portal,
# its own login — never the dispatch panel. API: routers/agency_portal.py.
app.mount(
    "/partners",
    StaticFiles(
        directory=os.path.join(os.path.dirname(os.path.abspath(__file__)), "static", "partners"),
        html=True,
    ),
    name="partners_portal",
)

# Serve the dispatch admin panel (Flutter web build lives in dispatch_panel/).
# html=True makes /panel and /panel/ answer index.html; the app uses hash
# routing, so there are no deep links to rewrite.
app.mount(
    "/panel",
    StaticFiles(
        directory=os.path.join(os.path.dirname(os.path.abspath(__file__)), "dispatch_panel"),
        html=True,
    ),
    name="dispatch_panel",
)

# ═══════════════════════════════════════════════════════
#  8 LAYERS OF SECURITY PROTECTION
# ═══════════════════════════════════════════════════════

# -- LAYER 1: CORS — Allow mobile-app + known web origins ----
# Mobile apps (Flutter) don't send browser-origin headers; CORS does not
# protect native traffic.  Real security is in L5-L10 (API key, HMAC, JWT).
# SECURITY FIX: localhost origins are ONLY included when DEBUG=1 is set AND
# ENV is not production. This prevents accidental exposure if DEBUG=1 is
# accidentally set in production.
_is_production = os.getenv("ENV", "").lower() == "production"
_is_debug_cors = (
    not _is_production
    and os.getenv("DEBUG", "").lower() in ("1", "true", "yes")
)
if os.getenv("CORS_ORIGINS"):
    _CORS_ORIGINS = [o.strip() for o in os.getenv("CORS_ORIGINS", "").split(",") if o.strip()]
else:
    _CORS_ORIGINS = [
        "https://www.cruiseinride.com",
        "https://cruiseinride.com",
        "https://cruiseapp2-production.up.railway.app",
        # Dispatch admin panel served locally with `flutter run -d web-server`
        "http://localhost:8080",
        "http://127.0.0.1:8080",
    ]
    if _is_debug_cors:
        _CORS_ORIGINS.extend(["http://localhost:3000", "http://localhost:8000"])
app.add_middleware(GZipMiddleware, minimum_size=1000, compresslevel=4)
# Any localhost port, not just 8080.
#
# The Flutter app now runs in a browser for design review, and `flutter run`
# picks a different port every time unless it is pinned. Hardcoding one port
# meant the first thing the reviewer saw was "Connection error — is the
# server running?", which is a CORS rejection wearing the wrong label.
#
# The origin is still restricted to loopback: a page has to be served from
# the reviewer's own machine to match, which is the same trust boundary the
# existing localhost:8080 entry already assumed.
_CORS_LOCALHOST_RE = r"http://(localhost|127\.0\.0\.1)(:\d+)?"

# -- LAYER 2: Security Headers -------------------------
# Paths served to browsers (dispatch dashboard, photos, uploads)
_BROWSER_PATHS = ("/dispatch", "/photos", "/uploads", "/panel")
# Public landing pages (referral invite, email open-app): tiny self-contained
# HTML with an inline <style> + an inline copy script. Under the strict
# default-src 'none' they rendered UNSTYLED with the copy button dead
# (2026-10-23, owner screenshot). They get their own relaxed CSP.
_LANDING_PATHS = ("/drive", "/open-app")
# The live trip page a rider shares (GET /track/{token}): inline script and
# style, Mapbox GL from api.mapbox.com (its workers from blob URLs, its
# tiles and the Directions route from *.mapbox.com), the driver's photo
# from wherever it is stored. Under the API's default-src 'none' the
# browser ran none of it and the link opened a dead page (owner
# 2026-12-13: "ya no se ve cuando abren el link").
_SHARE_PAGE_PATHS = ("/track/",)
# The ad screen in the car (/tablet/, 2026-12-16): its own inline style and
# script, its service worker and manifest, images and font from this host.
_TABLET_PATHS = ("/tablet",)
# The agencies' portal (/partners/, 2026-12-22): Mapbox GL like the share
# page, and the share page itself inside its phone frame (same origin).
_PARTNERS_PATHS = ("/partners",)


def _security_headers_for(path: str, method: str) -> list[tuple[bytes, bytes]]:
    """Security headers for one response, including panel asset revalidation."""
    if method == "OPTIONS":
        return []
    hdrs: list[tuple[bytes, bytes]] = [(b"x-content-type-options", b"nosniff")]
    # API paths (mobile app) + Socket.io — minimal headers, skip CSP/HSTS/cache overhead
    if (path.startswith("/api/") or path.startswith("/auth/") or path.startswith("/drivers/")
            or path.startswith("/dispatch/") or path.startswith("/trips/")
            or path.startswith("/agency/")
            or path.startswith("/socket.io") or _is_hot_path(path)):
        return hdrs
    # Browser-facing paths — full security headers
    hdrs += [
        (b"x-frame-options", b"DENY"),
        (b"x-xss-protection", b"1; mode=block"),
        (b"referrer-policy", b"strict-origin-when-cross-origin"),
        (b"cache-control", b"no-store, no-cache, must-revalidate"),
        (b"pragma", b"no-cache"),
        (b"permissions-policy", b"geolocation=(), camera=(), microphone=()"),
    ]
    if path.startswith("/panel/assets/"):
        # Public bundles can be stored and revalidated; the HTML and API stay
        # no-store. No immutable flag: hand-edited bundles keep their names.
        hdrs = [(name, value) for name, value in hdrs
                if name not in {b"cache-control", b"pragma"}]
        hdrs.append((b"cache-control", b"public, max-age=0, must-revalidate"))
    if any(path.startswith(p) for p in _BROWSER_PATHS):
        # 'wasm-unsafe-eval': Flutter's CanvasKit renderer compiles
        # canvaskit.wasm — Chrome blocks WebAssembly without it.
        # gstatic: flutterfire injects the Firebase JS SDKs from there;
        # without them Firebase never initializes and the panel renders
        # a white page. api.mapbox.com: the web fleet map's GL JS bundle.
        # worker-src blob: Mapbox GL spins its workers up from blob URLs.
        # fonts.googleapis/gstatic: the panel's Google Fonts (Inter).
        # js.stripe.com + its frames: the panel's "Agregar tarjeta" mounts
        # Stripe's own card field (2026-11-15) — the number never touches us.
        csp = (
            "default-src 'self'; "
            "script-src 'self' 'unsafe-inline' 'wasm-unsafe-eval' https://www.gstatic.com https://api.mapbox.com https://js.stripe.com; "
            "frame-src https://js.stripe.com https://hooks.stripe.com; "
            "style-src 'self' 'unsafe-inline' https://fonts.googleapis.com https://api.mapbox.com; "
            "font-src 'self' data: https://fonts.gstatic.com; "
            "worker-src 'self' blob:; "
            "img-src 'self' data: blob: *; "
            "media-src 'self' blob: *; "
            "connect-src 'self' *; "
            "frame-ancestors 'none'"
        )
    elif any(path.startswith(p) for p in _LANDING_PATHS):
        # Public invite/open pages: inline <style> + inline copy script +
        # the brand logo from the marketing domain. frame-ancestors stays
        # 'none' (they must never be framed).
        csp = (
            "default-src 'self'; "
            "script-src 'self' 'unsafe-inline'; "
            "style-src 'self' 'unsafe-inline'; "
            "img-src 'self' data: https://cruiseinride.com; "
            "frame-ancestors 'none'"
        )
    elif any(path.startswith(p) for p in _SHARE_PAGE_PATHS):
        # The agencies' portal shows this page in its phone frame: framing
        # by our own origin only (2026-12-22).
        hdrs = [(n, v) for n, v in hdrs if n != b"x-frame-options"]
        hdrs.append((b"x-frame-options", b"SAMEORIGIN"))
        csp = (
            "default-src 'self'; "
            "script-src 'self' 'unsafe-inline' https://api.mapbox.com; "
            "style-src 'self' 'unsafe-inline' https://api.mapbox.com https://fonts.googleapis.com; "
            "font-src 'self' data: https://fonts.gstatic.com; "
            "worker-src 'self' blob:; "
            "child-src blob:; "
            "img-src 'self' data: blob: https:; "
            "connect-src 'self' https://*.mapbox.com; "
            "frame-ancestors 'self'"
        )
    elif any(path.startswith(p) for p in _PARTNERS_PATHS):
        csp = (
            "default-src 'self'; "
            "script-src 'self' 'unsafe-inline' https://api.mapbox.com; "
            "style-src 'self' 'unsafe-inline' https://api.mapbox.com; "
            "font-src 'self' data:; "
            "worker-src 'self' blob:; "
            "child-src blob:; "
            "frame-src 'self'; "
            "img-src 'self' data: blob: https:; "
            "connect-src 'self' https://*.mapbox.com; "
            "frame-ancestors 'none'"
        )
    elif any(path.startswith(p) for p in _TABLET_PATHS):
        csp = (
            "default-src 'self'; "
            "script-src 'self' 'unsafe-inline'; "
            "style-src 'self' 'unsafe-inline'; "
            "img-src 'self' data:; "
            "font-src 'self'; "
            "worker-src 'self'; "
            "manifest-src 'self'; "
            "connect-src 'self'; "
            "frame-ancestors 'none'"
        )
    else:
        csp = "default-src 'none'; frame-ancestors 'none'"
    hdrs += [
        (b"content-security-policy", csp.encode()),
        (b"strict-transport-security", b"max-age=31536000; includeSubDomains"),
        (b"connection", b"keep-alive"),
    ]
    return hdrs

# Read-only endpoints the app polls on a timer while a trip is active.
#
# One rider mid-trip legitimately fires ~100+ req/min from a single device:
# trip poll every 2 s, support-chat messages every 2 s, unread-badge peek
# every 8 s, /trips/active checks. Counting those against the shared
# 100 req/min per-IP tier exhausted the bucket and the SAME tier then 429'd
# real user actions — cancel trip and support chat send included (prod
# outage 2026-08-30, trip 625). These GETs skip the tier but remain under
# the global DDoS cap; POSTs on the same paths (chat send, typing) keep it.
def _is_read_poll_path(path: str) -> bool:
    return (
        path == "/trips/active"
        or path == "/pricing/revision"
        or path == "/support/chats"
        # Panel "Pidiendo ahora" (every 3 s) + its menu badge, and the rider
        # app's support bubble (2026-11-07).
        or path == "/admin/riders/booking-now"
        or path == "/support/active"
        # Each reservation card in the panel asks its pickup's time zone
        # once (cached per point in the browser, 2026-11-07).
        or path == "/admin/geo/time-zone"
        # Panel Inicio (every 10 s while open and visible, 2026-11-16).
        or path == "/admin/home"
        # Panel Soporte inbox (every 15 s + on each Firestore change, 2026-11-16).
        or path == "/admin/support/inbox"
        # Panel menu counts + notices (10 s visible / 20 s hidden) and the
        # Viajes list (8 s) — 2026-11-16.
        or path == "/admin/panel/pulse"
        or path == "/admin/trips/board"
        # Mapa en vivo (8 s) — 2026-11-17.
        or path == "/admin/fleet/map"
        # Reservas (10 s), Pasajeros (30 s) y Conductores (15 s) — 2026-11-18.
        or path == "/admin/reservations/board"
        or path == "/admin/people/riders"
        or path == "/admin/people/drivers"
        or path == "/admin/people/drivers/map"
        or (path.startswith("/trips/") and (path.endswith("/poll") or path.endswith("/chat")))
        or (path.startswith("/support/chats/") and (path.endswith("/messages") or path.endswith("/typing")))
    )


# Browser-facing static content: the dispatch panel's page + bundles and the
# backend-hosted /static files (zone maps, hero images). NOT API traffic —
# a busy operator IP reloading the panel used to eat the 100/min API tier
# and the PANEL PAGE ITSELF answered 429 (user report 2026-10-14). Like the
# read polls, these GETs skip the tier but stay under the global DDoS cap.
def _is_static_get_path(path: str) -> bool:
    return (
        path.startswith("/panel")
        or path.startswith("/static/")
        or path.startswith("/tablet")
        or path.startswith("/partners")
        or path.startswith("/uploads")
        or path.startswith("/dispatch")
    )


# -- LAYER 3: Rate Limiting (per-IP, anti-DDoS) --------
_RATE_LIMIT = 3000        # max requests per IP per window (1500+ users + SSE + polling)
_RATE_WINDOW = 60         # per this many seconds


def _rate_limit_subject(scope) -> str | None:
    """Who a request counts against: the signed-in account, when it carries
    a valid access token (2026-12-13). Nearly every driver reaches the server
    through the same two addresses (152.233.23.193/.194), so a per-address
    bucket was ONE bucket for the whole fleet: a reservation pushed to 42
    drivers made every app refresh at once and, for a minute, everyone got
    429 — going online, claiming the reservation (#862, 2026-12-12 2:26 PM),
    notifications. Only a token signed with our secret counts (a made-up
    "Bearer" string cannot buy a fresh bucket); anything else stays per IP."""
    for name, value in scope.get("headers") or ():
        if name == b"cookie" and b"cruise_partner=" in value:
            # An agency's portal (2026-12-22): one office, several people
            # polling — each signed-in person gets their own bucket.
            try:
                raw_cookie = value.decode("latin-1")
                tok = raw_cookie.split("cruise_partner=", 1)[1].split(";", 1)[0].strip()
                from routers.agency_portal import decode_session
                sess = decode_session(tok)
                if sess is not None:
                    return f"agency{sess['user_id']}"
            except Exception:
                pass
            continue
        if name != b"authorization":
            continue
        try:
            raw = value.decode("latin-1")
        except Exception:
            return None
        if not raw.startswith("Bearer "):
            return None
        try:
            from utils.security import decode_access_token
            payload = decode_access_token(raw[7:].strip())
            if payload.get("type") != "access":
                return None
            return f"user{int(payload['sub'])}"
        except Exception:
            return None
    return None


async def _rate_limit_check(path: str, method: str, client_ip: str,
                            subject: str | None = None) -> tuple[int, dict] | None:
    """One rate-limit decision (ported verbatim from rate_limit_middleware).

    Returns (status, payload) when the request must be short-circuited,
    None when it may pass. `subject` (the signed-in account, see
    _rate_limit_subject) replaces the IP for the general API tier and the
    flood cap; sign-in and payments stay per IP.
    """
    who = subject or client_ip
    # Staging load-test escape hatch (NEVER set in prod): the per-IP tiers
    # throttle real clients, and a load test IS thousands of clients from
    # one build machine — without this we measured the limiter, not the
    # server (the 429 storm of the first staging run).
    if os.environ.get("RATE_LIMIT_OFF") == "1":
        return None
    # Let CORS middleware handle OPTIONS preflight requests
    if method == "OPTIONS":
        return None
    # IP blacklist check (merged — avoid extra middleware hop)
    if client_ip in _ip_blacklist:
        return 403, {"detail": "Access denied"}
    # Skip rate limiting for SSE streams, Socket.io, hot paths, and health checks
    if path.endswith("/stream") or path.startswith("/socket.io") or _is_hot_path(path):
        return None
    # Skip tiered limits for health/docs/static (they don't need per-endpoint throttling)
    # and for read-only poll GETs (they skip the 100/min tier but STAY under
    # the global DDoS cap below).
    if path not in ("/ping", "/docs", "/openapi.json") and not (
        method == "GET"
        and (_is_read_poll_path(path) or _is_static_get_path(path))
    ):
        # ── Tiered rate limiting (stricter for auth, moderate for general API) ──
        # This runs BEFORE the global DDoS cap below and provides per-category limits.
        # The limiter may be sync (in-memory) or async (Redis) — handle both.
        try:
            if path.startswith(_AUTH_CREDENTIAL_PATHS) or path in ("/panel/login", "/dispatch/login"):
                # Credential endpoints only: 20 req/min per IP (brute-force /
                # OTP spam). "/auth/" as a whole used to live here, so /auth/me,
                # /auth/refresh and the other session reads of every driver
                # behind one carrier IP (CGNAT) burned the bucket in a minute:
                # 429 on /auth/refresh logged drivers out and 429 on
                # phone-login read as "error al iniciar sesión" (2026-10-29).
                _check = _tiered_rate_limiter.check(f"auth:{client_ip}", max_requests=20, window_seconds=60)
            elif "/payments/" in path or "/webhooks/" in path:
                # Payment endpoints: 30 req/min per IP (prevents charge spam)
                _check = _tiered_rate_limiter.check(f"pay:{client_ip}", max_requests=30, window_seconds=60)
            else:
                # General API: 100 req/min per IP
                _check = _tiered_rate_limiter.check(f"api:{who}", max_requests=100, window_seconds=60)
            # Await if the limiter is async (Redis backend), otherwise it's already done
            if inspect.isawaitable(_check):
                await _check
        except HTTPException:
            # Re-raise 429 from tiered limiter as a JSONResponse
            return 429, {"detail": "Too many requests. Please try again later."}
    # ── Global DDoS cap (Layer 3 — all endpoints, high ceiling) ──
    # Uses the same limiter backend as tiered limits so Redis is enforced
    # in multi-instance deployments when REDIS_URL is configured.
    try:
        _check = _tiered_rate_limiter.check(
            f"ddos:{who}", max_requests=_RATE_LIMIT, window_seconds=_RATE_WINDOW
        )
        if inspect.isawaitable(_check):
            await _check
    except HTTPException:
        return 429, {"detail": "Rate limit exceeded"}
    return None



# -- LAYER 4: Request Size Limit (anti-payload bomb) ---
_MAX_BODY_SIZE = 5 * 1024 * 1024  # 5 MB max (photos are ~1-2MB base64)

# The only /auth paths that take a credential or a one-time code — the ones
# worth throttling hard. Everything else under /auth/ is a session read.
_AUTH_CREDENTIAL_PATHS = (
    "/auth/login", "/auth/phone-login", "/auth/email-login", "/auth/complete-login",
    "/auth/send-otp", "/auth/verify-otp", "/auth/register", "/auth/social",
    "/auth/forgot-password", "/auth/reset-password", "/auth/password-reset",
    "/auth/set-password", "/auth/web/login",
    "/agency/auth/login", "/agency/auth/setup",
)
_MAX_VERIFY_SIZE = 30 * 1024 * 1024  # 30 MB for verification (photos + video)
_LARGE_BODY_PATHS = {
    "/auth/verify-request", "/drivers/documents", "/drivers/documents/upload",
    # The 24 h selfie (2026-10-29): Android cameras post 3-8 MB JPEGs here;
    # the endpoint itself allows 30 MB but the 5 MB cap answered 413 first,
    # the stamp never landed and the selfie was asked on every single GO.
    "/drivers/face-check",
}


def _body_size_limit(path: str, method: str) -> int | None:
    # Preserve the existing exemptions for GET/SSE/socket.io and hot paths.
    if (method in ("GET", "HEAD", "OPTIONS") or path.startswith("/socket.io")
            or _is_hot_path(path)):
        return None
    return _MAX_VERIFY_SIZE if path in _LARGE_BODY_PATHS else _MAX_BODY_SIZE


def _body_size_check(path: str, method: str, headers) -> tuple[int, dict] | None:
    """Early Content-Length gate; the receive wrapper caps chunked bodies."""
    limit = _body_size_limit(path, method)
    if limit is None:
        return None
    content_length = None
    for k, v in headers:
        if k.lower() == b"content-length":
            content_length = v.decode("latin-1")
            break
    if content_length:
        try:
            declared = int(content_length)
            if declared < 0:
                return 400, {"detail": "Invalid content-length"}
            if declared > limit:
                return 413, {"detail": "Request body too large"}
        except ValueError:
            return 400, {"detail": "Invalid content-length"}
    return None


class _RequestBodyTooLarge(Exception):
    pass


def _body_limited_receive(receive, limit: int):
    received = 0

    async def limited_receive():
        nonlocal received
        message = await receive()
        if message.get("type") == "http.request":
            received += len(message.get("body") or b"")
            if received > limit:
                raise _RequestBodyTooLarge
        return message

    return limited_receive


# Hot paths that should skip expensive middleware operations (checksum, etc.)
_HOT_PATHS = {
    "/dispatch/driver/pending", "/drivers/nearby", "/health", "/ping",
    "/dispatch/trip/status", "/auth/me", "/auth/account-status",
    "/dispatch/driver/pending/stream",  # SSE stream for drivers
    "/drivers/vehicle", "/drivers/earnings",
    "/dispatch/driver/accept", "/dispatch/driver/reject",
}
_SSE_PREFIX = "/dispatch/driver/pending/stream", "/dispatch/trip/"
_LOCATION_PREFIX = "/drivers/"  # matches /drivers/{id}/location
_PHOTO_PREFIX = "/dispatch/user/"  # matches /dispatch/user/{id}/photo

def _is_hot_path(path: str) -> bool:
    """Fast check: returns True for high-frequency paths that should skip heavy middleware."""
    return (path in _HOT_PATHS
            or any(path.startswith(p) for p in _SSE_PREFIX)
            or (path.startswith(_LOCATION_PREFIX) and path.endswith("/location"))
            or path.startswith(_PHOTO_PREFIX))

# -- Request timing probe threshold --------------------------------------
#
# The 5k-driver load test showed client-measured p50 in the seconds while
# every server-side probe (DB RTT 0.5 ms, py-spy loop idle) looked healthy.
# Without a server-side clock there was no way to tell "the app is slow"
# from "the road between them is slow". One WARNING line per slow request,
# threshold tunable by env; fast requests log nothing.
_SLOW_REQ_MS = int(os.environ.get("SLOW_REQ_MS", "800"))

# Last-N crash ring buffer — the only place a 500 storm's tracebacks
# survive when the log drain sheds them (read via /health/crashes).
_RECENT_CRASHES = collections.deque(maxlen=50)


async def _asgi_json_response(send, payload: dict, status: int) -> None:
    """Minimal JSON reply straight onto the ASGI channel (no Response object,
    no BaseHTTPMiddleware stream)."""
    body = json.dumps(payload).encode()
    await send({
        "type": "http.response.start",
        "status": status,
        "headers": [
            (b"content-type", b"application/json"),
            (b"content-length", str(len(body)).encode()),
            (b"cache-control", b"no-store"),
            (b"x-content-type-options", b"nosniff"),
        ],
    })
    await send({"type": "http.response.body", "body": body})


class CoreGatewayMiddleware:
    """Pure-ASGI gateway: rate limit + body-size + crash guard + security
    headers + slow-request probe, in ONE layer.

    These five used to be five @app.middleware("http") functions — five
    BaseHTTPMiddleware layers, and each of those spawns an anyio task plus
    a memory stream PER REQUEST PER LAYER. In the 5k-driver load test
    (2026-10-01) every worker's event loop sat inside
    starlette/middleware/base.py call_next (py-spy): with ~600 requests in
    flight, each task hop queued behind hundreds of coroutines, and p50
    hit 3 s while CPU, DB pool and Postgres all idled. One pure-ASGI layer
    makes these decisions with zero task hops. The body gate checks both the
    declared Content-Length and the actual bytes delivered through receive.
    """

    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            await self.app(scope, receive, send)
            return

        method = scope.get("method", "GET")
        path = scope.get("path", "")
        client = scope.get("client")
        client_ip = client[0] if client else "unknown"

        # ── Layer 3: rate limiting ──
        blocked = await _rate_limit_check(
            path, method, client_ip, _rate_limit_subject(scope))
        if blocked is not None:
            await _asgi_json_response(send, blocked[1], blocked[0])
            return

        # ── Layer 4: body-size limit ──
        too_big = _body_size_check(path, method, scope.get("headers", []))
        if too_big is not None:
            await _asgi_json_response(send, too_big[1], too_big[0])
            return
        body_limit = _body_size_limit(path, method)
        if body_limit is not None:
            receive = _body_limited_receive(receive, body_limit)

        # ── Layers 0/1/2: crash guard + security headers + timing ──
        t0 = time.perf_counter()
        # Request start for endpoints that time their own stages
        # (PATCH /drivers/{id}/location: auth + body before the handler).
        scope.setdefault("state", {})["req_t0"] = t0
        headers_sent = False
        sec_hdrs = _security_headers_for(path, method)

        async def send_with_headers(message):
            nonlocal headers_sent
            if message["type"] == "http.response.start":
                headers_sent = True
                if sec_hdrs:
                    # Replace same-named headers, then append — mirrors the
                    # old response.headers[...] = ... overwrites.
                    replaced = {name.lower() for name, _ in sec_hdrs}
                    existing = [
                        (k, v) for k, v in message.get("headers", [])
                        if k.lower() not in replaced
                    ]
                    existing.extend(sec_hdrs)
                    message["headers"] = existing
            await send(message)

        try:
            await self.app(scope, receive, send_with_headers)
        except _RequestBodyTooLarge:
            if not headers_sent:
                await _asgi_json_response(
                    send, {"detail": "Request body too large"}, 413,
                )
        except Exception as e:
            import traceback as _tb
            _tb_text = _tb.format_exc()
            logging.error(
                "[CRASH] Unhandled error from %s on %s: %s\n%s",
                client_ip, path, str(e), _tb_text,
            )
            _security_audit_log("crash", client_ip, f"Unhandled: {path}")
            # Ring buffer for /health/crashes: under a 500 storm the log
            # drain sheds exactly these lines, and the exception is gone.
            _RECENT_CRASHES.appendleft({
                "ts": time.time(), "ip": client_ip, "method": method,
                "path": path, "error": f"{type(e).__name__}: {e}",
                "tb": _tb_text[-2000:],
            })
            if not headers_sent:
                try:
                    await _asgi_json_response(send, {"detail": "Internal server error"}, 500)
                except Exception:
                    pass
        finally:
            _ms = (time.perf_counter() - t0) * 1000
            # SSE/socket.io hold the request open for minutes by design —
            # their "duration" is connection life, not slowness.
            if _ms >= _SLOW_REQ_MS and not (
                path.endswith("/stream") or path.startswith("/socket.io")
            ):
                logging.warning("[SLOW] %s %s — %.0f ms", method, path, _ms)


app.add_middleware(CoreGatewayMiddleware)


# -- CORS, registered LAST so it is the OUTERMOST middleware --------------
#
# Starlette builds the stack so the last-added middleware runs outermost.
# CORS used to be added before the request middleware, which put it
# *inside* it — so every response the gateway returned without calling the
# app (403 blacklist, 429 rate limit, 413 body too large, 500 crash) went
# to the browser with no Access-Control-Allow-Origin on it.
#
# A browser rejects such a response outright. The client never sees the
# status, so a 500 and a dead server are indistinguishable to it, and the
# app reports both as "Connection error — is the server running?". A real
# 500 on /auth/login was invisible for exactly this reason: the server was
# answering, the answer was just unreadable.
#
# Registered here, every response leaves through CORS, including the ones
# that never reached a route.
app.add_middleware(
    CORSMiddleware,
    allow_origins=_CORS_ORIGINS,
    allow_origin_regex=_CORS_LOCALHOST_RE,
    allow_credentials=True,
    allow_methods=["GET", "POST", "PATCH", "DELETE", "OPTIONS"],
    # X-Web-Key is sent by the account pages on cruiseinride.com. Leaving it out
    # failed the preflight, so every request from those pages was rejected by the
    # browser before it reached an endpoint.
    allow_headers=["Authorization", "Content-Type", "X-Api-Key", "X-Web-Key", "X-Timestamp", "X-Nonce", "X-Signature", "X-Device-FP", "X-Client-Version"],
)


@app.get("/ping")
async def ping():
    """Ultra-fast connectivity check — no DB, no auth, no overhead."""
    return {"status": "ok"}


@app.get("/health/crashes")
async def health_crashes(x_api_key: str = Header("")):
    """The last ~50 unhandled exceptions per worker, newest first.

    Under a 500 storm the log drain sheds the [CRASH] lines before they can
    be read; this ring buffer is the fallback. API-key gated like the rest
    of the /health family. Note the buffer is per worker process, so a few
    calls may be needed to see every worker's slice.
    """
    if not _api_key_ok(x_api_key):
        raise HTTPException(401, "Invalid API key")
    return {"crashes": list(_RECENT_CRASHES)}


def _api_key_ok(provided: str) -> bool:
    """Constant-time API key check.

    `provided != API_KEY` returns as soon as two bytes differ, so how long the
    comparison takes tells the caller how much of the key they got right — a
    key is guessable one character at a time from timing alone. compare_digest
    always looks at everything.

    An unset API_KEY denies. utils.security refuses to boot without one, so
    this should be unreachable — but the comparison it replaces would have
    GRANTED in that state ("" != "" is False, i.e. a request with no key at
    all passing the check), and a fallback should fail the safe way.
    """
    if not API_KEY:
        return False
    return hmac.compare_digest(str(provided or ""), str(API_KEY))

# -- Full Diagnostics Endpoint --------------------------------------------
# NOTE: this used to be registered on "/health", but routers/system.py also
# declares GET /health and is included first (see include_router above), so
# FastAPI silently kept system.py's deep check and this handler never ran.
# Moved to /health/full — same family as /health/security and /health/guardian.
@app.get("/health/full")
async def health_full(x_api_key: str = Header(default="")):
    # Fast path: public response — no DB, instant
    if not _api_key_ok(x_api_key):
        return {
            "status": "ok",
            "timestamp": datetime.now(timezone.utc).isoformat(),
        }

    # Slow path: private healthcheck with full diagnostics — requires API key
    db_status = "ok"
    db_latency_ms = 0.0
    try:
        t0 = time.time()
        async with asyncio.timeout(2):
            async with SessionLocal() as db:
                await db.execute(text("SELECT 1"))
        db_latency_ms = round((time.time() - t0) * 1000, 1)
    except Exception as e:
        db_status = f"error: {str(e)[:80]}"

    uptime_s = int((datetime.now(timezone.utc) - _SERVER_START_TIME).total_seconds())
    overall = "ok" if db_status == "ok" else "degraded"

    public_response = {
        "status": overall,
        "version": "2.0",
        "timestamp": datetime.now(timezone.utc).isoformat(),
    }

    # Private response — full details (API key already verified above)
    firebase_usable = False
    if _HAS_FIRESTORE:
        try:
            firebase_usable = firestore_sync._db is not None
        except Exception:
            pass
    uptime_str = f"{uptime_s // 3600}h {(uptime_s % 3600) // 60}m {uptime_s % 60}s"
    return {
        "status": overall,
        "version": "2.0",
        "uptime": uptime_str,
        "uptime_seconds": uptime_s,
        "database": {"status": db_status, "latency_ms": db_latency_ms},
        "firebase": {
            "imported": _HAS_FIRESTORE,
            "db_initialized": firebase_usable,
            "status": "ok" if firebase_usable else ("imported_but_no_creds" if _HAS_FIRESTORE else "disabled"),
        },
        "watchdog": _watchdog_stats,
        "security": security_guardian.get_status(),
        "guardian": guardian_agent.get_status(),
        "backup": _backup_status(),
        "ghost_driver_agent": ghost_driver_agent.get_status(),
        "safety_monitor_agent": safety_monitor_agent.get_status(),
        "document_expiry_agent": document_expiry_agent.get_status(),
        "background_recheck_agent": background_recheck_agent.get_status(),
        "document_approval_agent": document_approval_agent.get_status(),
        "rating_moderator_agent": rating_moderator_agent.get_status(),
        "chat_retention_agent": chat_retention_agent.get_status(),
        "sse": event_bus.get_stats(),
        "timestamp": datetime.now(timezone.utc).isoformat(),
    }

# -- Security Guardian Health Endpoint ------------------------------------
@app.get("/health/security")
async def security_health(x_api_key: str = Header(default="")):
    """Security Guardian status — detailed threat monitoring info.
    Protected by API key for production safety."""
    if not _api_key_ok(x_api_key):
        raise HTTPException(403, "Forbidden")
    
    status = security_guardian.get_status()
    status["rate_limiter_details"] = {
        "max_requests_per_minute": security_guardian.rate_limiter.MAX_REQUESTS_PER_MINUTE,
        "max_requests_per_second": security_guardian.rate_limiter.MAX_REQUESTS_PER_SECOND,
        "max_auth_attempts_per_hour": security_guardian.rate_limiter.MAX_AUTH_ATTEMPTS_PER_HOUR,
        "block_duration_seconds": security_guardian.rate_limiter.BLOCK_DURATION_SECONDS,
    }
    return status

# -- Guardian Agent Health Endpoint ----------------------------------------
@app.get("/health/guardian")
async def guardian_health(x_api_key: str = Header(default="")):
    """Guardian Agent status — system health, connections, memory, data integrity.
    Protected by API key for production safety."""
    if not _api_key_ok(x_api_key):
        raise HTTPException(403, "Forbidden")
    
    return guardian_agent.get_status()

# -- Autonomous Agents Health Endpoints ------------------------------------
@app.get("/health/agents")
async def agents_health(x_api_key: str = Header(default="")):
    """All autonomous agents status — ghost cleanup, safety, docs, ratings.
    Protected by API key for production safety."""
    if not _api_key_ok(x_api_key):
        raise HTTPException(403, "Forbidden")
    return {
        "ghost_driver": ghost_driver_agent.get_status(),
        "safety_monitor": safety_monitor_agent.get_status(),
        "document_expiry": document_expiry_agent.get_status(),
        "background_recheck": background_recheck_agent.get_status(),
        "document_approval": document_approval_agent.get_status(),
        "rating_moderator": rating_moderator_agent.get_status(),
        "chat_retention": chat_retention_agent.get_status(),
    }

# -- One-time migration endpoint (protected by API key) ------------------
@app.post("/admin/run-migrations")
async def run_migrations(x_api_key: str = Header(default="")):
    """Run PostgreSQL column migrations manually. Call once to fix missing columns."""
    if not _api_key_ok(x_api_key):
        raise HTTPException(403, "Forbidden")
    if IS_SQLITE:
        return {"ok": False, "message": "Only needed for PostgreSQL"}
    results = []
    try:
        async with engine.begin() as conn:
            await _migrate_postgres(conn)
        results.append("migrations completed")
    except Exception as e:
        results.append(f"error: {e}")
    return {"ok": True, "results": results}

# -- Emergency schema creation endpoint (protected by API key) -----------
@app.post("/admin/create-schema")
async def create_schema(x_api_key: str = Header(default="")):
    """Create all database tables from scratch. EMERGENCY USE ONLY."""
    if not _api_key_ok(x_api_key):
        raise HTTPException(403, "Forbidden")
    if IS_SQLITE:
        return {"ok": False, "message": "Only needed for PostgreSQL"}
    
    results = []
    try:
        from sqlalchemy import create_engine
        from db_url import resolve_database_url
        sync_url = resolve_database_url(async_driver=False)
        for prefix in ("postgresql+asyncpg://", "postgresql+psycopg://", "postgres://"):
            if sync_url.startswith(prefix):
                sync_url = "postgresql://" + sync_url[len(prefix):]
                break
        
        sync_engine = create_engine(
            sync_url,
            echo=False,
            connect_args={"sslmode": "require", "connect_timeout": 15, "options": "-c search_path=public"},
        )
        
        with sync_engine.begin() as sync_conn:
            sync_conn.execute(text("SET search_path TO public"))
            Base.metadata.create_all(sync_conn, checkfirst=True)
            results.append("All tables created successfully")
        
        sync_engine.dispose()
        
        # Run migrations to add indexes and constraints
        async with engine.begin() as conn:
            await _migrate_postgres(conn)
            results.append("Migrations completed")
        
        return {"ok": True, "results": results}
    except Exception as e:
        logging.error("Schema creation failed: %s", e, exc_info=True)
        return {"ok": False, "error": str(e)}

# -------------------------------------------------------
#  SCHEDULED RIDE AUTO-DISPATCH (background task)
# -------------------------------------------------------

# A reserving driver must be ONLINE by 30 minutes before pickup, and the
# confirm offer reaches him when it is time to leave — "como Lyft" (owner
# 2026-12-10; before that: online 1 hour before and the offer at that same
# hour, so a driver 5 minutes away arrived ~50 minutes early). Lyft: online
# 30 min before, the request at least 15 min before. Offline at the deadline
# the ride goes back to the board, "ya para él no" (owner 2026-10-31): the
# offer row is marked RELEASED_OFFLINE so the board and the claim endpoint
# keep it away from that driver from then on.
RESERVATION_GO_ONLINE_LEAD_MIN = 30
# The confirm offer goes out when he has to leave: his drive to the pickup +
# RESERVATION_LEAVE_MARGIN_MIN, never later than RESERVATION_OFFER_LATEST_MIN
# before the pickup and never earlier than RESERVATION_OFFER_EARLIEST_MIN
# (routers.dispatch.RESERVATION_CONFIRM_LEAD_MIN is that window + 1 tick).
# Owner 2026-12-26: "siempre debe de guiarlo para que llegue 10 minutos
# antes" — the margin went from 5 to 10, and the window from 60 to 90 so a
# driver up to 80 minutes away is still told in time.
RESERVATION_OFFER_EARLIEST_MIN = 90
RESERVATION_OFFER_LATEST_MIN = 15
RESERVATION_LEAVE_MARGIN_MIN = 10
# An offline holder is told to go online this long before he has to leave.
RESERVATION_REMIND_BEFORE_LEAVE_MIN = 15
# Owner 2026-12-26, "si no está o no llega a tiempo, sí": a holder who is far
# and still offline when it is his time to leave loses the ride then (not at
# the 30-minute deadline, when nobody else has time left) — but never less
# than this long after the reminder told him. And one who is online but
# would get there more than RESERVATION_LATE_TOLERANCE_MIN after the pickup
# time is not offered it: it goes to a driver who can make it, while there
# are still RESERVATION_LATE_RELEASE_MIN_OUT minutes to find one (closer to
# the pickup a late driver beats none).
RESERVATION_RELEASE_AFTER_REMINDER_MIN = 10
RESERVATION_LATE_TOLERANCE_MIN = 5
RESERVATION_LATE_RELEASE_MIN_OUT = 20


def reservation_cannot_make_it(eta_min, minutes_until) -> bool:
    """He would reach the pickup too late, with time left to find another."""
    return (eta_min is not None
            and minutes_until >= RESERVATION_LATE_RELEASE_MIN_OUT
            and float(eta_min) > minutes_until + RESERVATION_LATE_TOLERANCE_MIN)
RELEASED_OFFLINE = "released_offline"


def reservation_leave_lead(eta_min) -> float:
    """Minutes before the pickup that the confirm offer goes out. No drive
    time known (no position, no routing answer): the go-online deadline."""
    if eta_min is None:
        return float(RESERVATION_GO_ONLINE_LEAD_MIN)
    return min(float(RESERVATION_OFFER_EARLIEST_MIN),
               max(float(RESERVATION_OFFER_LATEST_MIN),
                   float(eta_min) + RESERVATION_LEAVE_MARGIN_MIN))


def reservation_go_online_copy(minutes_until, eta_min):
    """(title_es, body_es, title_en, body_en) of the go-online reminder.
    With his drive known it says how far he is and when to leave to be
    there 10 minutes early; without it, only the deadline."""
    until = max(1, int(round(minutes_until)))
    keep = max(1, int(round(minutes_until - RESERVATION_GO_ONLINE_LEAD_MIN)))
    # Close by, the 30-minute deadline is what counts, not his drive.
    if (eta_min is None
            or reservation_leave_lead(eta_min) <= RESERVATION_GO_ONLINE_LEAD_MIN):
        return (
            "Conéctate para mantener tu reserva",
            f"Tu viaje reservado es en {until} minutos — conéctate en los "
            f"próximos {keep} minutos para conservarlo.",
            "Go online to keep your reservation",
            f"Your reserved ride is in {until} minutes — go online within the "
            f"next {keep} minutes to keep it.",
        )
    drive = max(1, int(round(eta_min)))
    leave_in = int(round(minutes_until - reservation_leave_lead(eta_min)))
    early = RESERVATION_LEAVE_MARGIN_MIN
    if leave_in <= 1:
        es_when, en_when = "Sal ahora", "Leave now"
    else:
        es_when, en_when = f"Sal en {leave_in} minutos", f"Leave in {leave_in} minutes"
    return (
        "Conéctate: tu reserva es pronto",
        f"Tu viaje reservado es en {until} minutos y estás a {drive} min de la "
        f"recogida. Conéctate ya. {es_when} para llegar {early} minutos antes.",
        "Go online: your reservation is soon",
        f"Your reserved ride is in {until} minutes and you are {drive} min from "
        f"the pickup. Go online now. {en_when} to be there {early} minutes early.",
    )


async def _minutes_to_pickup(driver, trip):
    """The holder's drive to the pickup in minutes, WITH TRAFFIC (owner
    2026-12-26: "debe de medir siempre el tráfico"): Mapbox driving-traffic
    at full priority — it was low priority, which fell to OSRM (no traffic)
    as soon as half the minute's Mapbox share was used. OSRM only when
    Mapbox does not answer; cached 60 s; None when nobody answers."""
    if trip.pickup_lat is None or trip.pickup_lng is None:
        return None
    try:
        from services.pickup_eta import pickup_minutes_for
        eta = await pickup_minutes_for(driver, trip.pickup_lat, trip.pickup_lng,
                                       low_priority=False)
    except Exception as e:
        logging.warning("[Reserved] trip=%s: drive time unknown: %s",
                        getattr(trip, "id", "?"), type(e).__name__)
        return None
    return eta.minutes if eta is not None else None


# The confirm offer's own countdown is the app's (OFFER_TIMEOUT_SECONDS from
# the offer's created_at); a few seconds more let an Accept tapped at the
# last moment still reach the server before the ride is handed back.
RESERVATION_CONFIRM_GRACE_S = 5


def _aware(dt):
    if dt is not None and dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt


async def _relock_reservation(db, trip, driver_id) -> bool:
    """Re-read the reservation under its row lock: True while `driver_id`
    still holds it. The dispatcher works from a snapshot read at the top of
    its tick (expire_on_commit is off), and a plain FOR UPDATE leaves an
    object already in the session as it was — populate_existing makes the
    locked row win. Without it a rider's cancel, or the driver's accept,
    that landed in between was overwritten with status="scheduled"
    (2026-11-03 review). Trips first: the canonical lock order."""
    fresh = (await db.execute(
        select(Trip).where(Trip.id == trip.id).with_for_update()
        .execution_options(populate_existing=True)
    )).scalar_one_or_none()
    return (fresh is not None
            and fresh.status in ("scheduled_accepted", "scheduled_active")
            and fresh.driver_id == driver_id)


async def _cancel_missed_reservation(db, trip, minutes_until) -> bool:
    """The reminder loop's no-show cancel: > 5 min past pickup, never picked
    up. The loop also works from the snapshot read at the top of its tick, so
    the row is re-read under its lock first (see _relock_reservation): a ride
    the driver started in between, or a rider's cancel whose fee was already
    settled, must not be cancelled (and charged) again. False when the trip
    moved on."""
    fresh = (await db.execute(
        select(Trip).where(Trip.id == trip.id).with_for_update()
        .execution_options(populate_existing=True)
    )).scalar_one_or_none()
    if (fresh is None or fresh.driver_id is None
            or fresh.status not in ("scheduled", "scheduled_accepted", "scheduled_active")):
        await db.commit()  # drops the lock
        return False
    _prev = trip.status
    had_driver = bool(trip.driver_id or trip.driver_assigned_at)
    trip.status = "cancelled"
    trip.cancel_reason = "auto:reminder_past_scheduled_no_pickup"
    trip.updated_at = datetime.now(timezone.utc)
    # Same instant hold release as the scheduler path.
    try:
        from routers.trips import _release_or_capture_fee_on_cancel
        trip.payment_status = await _release_or_capture_fee_on_cancel(trip)
    except Exception as _hold_err:
        logging.warning("[AutoCancel/Reminder] hold settle failed trip=%d: %s", trip.id, _hold_err)
    from services.promotion_redemptions import settle_promotion_on_cancel
    await settle_promotion_on_cancel(db, trip, had_driver=had_driver)
    await db.commit()
    logging.warning(
        "[AutoCancel/Reminder] trip=%d prev_status=%r driver_id=%s "
        "scheduled_at=%s (%.0f min past) — driver assigned but never picked up",
        trip.id, _prev, trip.driver_id,
        trip.scheduled_at.isoformat() if trip.scheduled_at else None,
        abs(minutes_until),
    )
    return True


async def _lock_out_reserved_driver(db, trip, driver_id) -> bool:
    """30 minutes out a reservation turns scheduled_active (its driver gets
    no new offers). Same stale-snapshot guard: flipping the tick's snapshot
    brought back a ride the rider had just cancelled, or sent a ride the
    driver had just started back to scheduled_active. False when the trip
    moved on (no 30-minute reminder then either)."""
    if not await _relock_reservation(db, trip, driver_id):
        await db.commit()  # drops the lock
        return False
    if trip.status == "scheduled_accepted":
        trip.status = "scheduled_active"
    await db.commit()
    logging.info("[Reminder] Trip %d locked: driver %d locked out of new offers", trip.id, driver_id)
    return True


async def _reservation_confirm_step(db, trip, driver, now, minutes_until,
                                    due: bool = True, eta_min=None) -> bool:
    """The confirm offer (owner 2026-11-03), for an ONLINE driver, sent when
    it is time for him to leave (`due`, reservation_leave_lead — owner
    2026-12-10, "como Lyft"). True when this tick is handled:

      * no confirm offer yet  -> not due: wait for the next tick; due: send
        it (the normal offer card) and arm its expiry, so silence releases
        the ride the moment the countdown ends; held while he is still
        driving another ride;
      * still pending         -> wait, or release once the countdown (plus
        grace) is over — the backstop for a restart that lost the timer;
      * rejected / expired    -> release (reject_offer normally already did).

    Accepting goes through accept_offer (driver_en_route), so an accepted
    reservation never reaches this loop again. False only when the offer
    could not be sent: the old 30-minute direct assignment stays the
    fallback rather than punishing the driver for a server failure."""
    from routers.dispatch import (  # lazy: import cycle
        send_reservation_confirm_offer, RESERVATION_CONFIRM_LEAD_MIN,
        _ACTIVE_TRIP_STATUSES,
    )
    from config import OFFER_TIMEOUT_SECONDS

    # Judge the row as it is now, under its lock, not this tick's snapshot.
    if not await _relock_reservation(db, trip, driver.id):
        await db.commit()  # drops the lock; the ride moved on without us
        return True

    window_start = (_aware(trip.scheduled_at)
                    - timedelta(minutes=RESERVATION_CONFIRM_LEAD_MIN))
    rows = (await db.execute(
        select(DispatchOffer).where(
            DispatchOffer.trip_id == trip.id,
            DispatchOffer.driver_id == driver.id,
        ).order_by(DispatchOffer.id.desc())
    )).scalars().all()
    # The offer to leave comes AFTER he took the ride: an offer of his from
    # before the take (one he let run out, then took the ride on the board)
    # is not the confirm, and must not hand the ride back the moment he
    # holds it. The take leaves an accepted row; older rows are history.
    # By row id, not by clock: ids only grow.
    taken_id = max((o.id for o in rows if o.status == "accepted"), default=0)
    confirm = next(
        (o for o in rows
         # "canceled" = an attempt that failed to go out (below)
         if o.status not in ("accepted", RELEASED_OFFLINE, "canceled", "removed_by_panel")
         and o.created_at is not None
         and _aware(o.created_at) >= window_start
         and o.id > taken_id),
        None,
    )
    if confirm is None and not due:
        await db.commit()  # drops the lock; not his time to leave yet
        return True
    if confirm is None:
        # Still driving another ride (2026-11-03 review): he can take a trip
        # at 61 min and be on it at 60, and accepting the confirm then would
        # put a second trip in driver_en_route. It waits for that ride to
        # end and goes out on the first tick after. Returning True also
        # keeps the 30-minute direct assignment off him meanwhile — that
        # would start this ride under him just the same. A driver who is
        # working does not lose his reservation for it — until the pickup
        # time: still on that ride then, the rider is not left waiting on
        # him and it goes to another driver (owner 2026-11-03, "a la hora
        # de recogida pase a otro conductor").
        busy_with = (await db.execute(
            select(Trip.id).where(
                Trip.driver_id == driver.id,
                Trip.id != trip.id,
                Trip.status.in_(_ACTIVE_TRIP_STATUSES),
            ).limit(1)
        )).scalar_one_or_none()
        if busy_with is not None and minutes_until <= 0:
            await _release_reservation(
                db, trip, now, minutes_until,
                f"driver still on trip {busy_with} at pickup time")
            return True
        if busy_with is not None:
            await db.commit()  # drops the lock while he drives
            logging.info(
                "[Reserved] trip=%d: confirm offer held — driver %d is on trip %d",
                trip.id, driver.id, busy_with,
            )
            return True
        # Border guard (2026-10-02), now BEFORE the ride is offered: a driver
        # who crossed a state line since the claim must not be able to
        # accept it. same_state fails open (a dead geocoder never excludes).
        from routers.dispatch import same_state  # lazy: import cycle
        if not await same_state(
                driver.lat, driver.lng, trip.pickup_lat, trip.pickup_lng):
            await _release_reservation(db, trip, now, minutes_until,
                                       "driver no longer in the pickup's state")
            return True
        # He cannot be there on time (owner 2026-12-26): not offered — the
        # ride goes to a driver who can make it.
        if reservation_cannot_make_it(eta_min, minutes_until):
            await _release_reservation(
                db, trip, now, minutes_until,
                f"driver {round(eta_min)} min away with {round(minutes_until)} "
                "min to the pickup: cannot arrive on time")
            return True
        trip_id, driver_id = trip.id, driver.id
        try:
            offer = await send_reservation_confirm_offer(db, trip, driver)
        except Exception as e:
            logging.warning("[Reserved] trip=%d: confirm offer failed: %s", trip_id, e)
            # The row may already be committed (_send_offer_to_driver saves
            # it before the push work that raised). Left pending with no
            # timer, the next tick would read it as an unanswered confirm
            # and release the ride — the opposite of "a server failure falls
            # back". Cancelled, the lookup above skips it and tries again.
            try:
                for o in (await db.execute(
                    select(DispatchOffer).where(
                        DispatchOffer.trip_id == trip_id,
                        DispatchOffer.driver_id == driver_id,
                        DispatchOffer.status == "pending",
                    )
                )).scalars().all():
                    o.status = "canceled"
                await db.commit()
            except Exception as mark_err:
                logging.warning(
                    "[Reserved] trip=%d: could not retire the failed confirm row: %s",
                    trip_id, mark_err,
                )
            return False
        _safe_create_task(_expire_reservation_confirm(trip.id, offer.id))
        return True
    if confirm.status == "pending":
        waited = (now - _aware(confirm.created_at)).total_seconds()
        if waited > OFFER_TIMEOUT_SECONDS + RESERVATION_CONFIRM_GRACE_S:
            confirm.status = "expired"
            await db.flush()  # autoflush is off; release re-reads the offers
            await _release_reservation(db, trip, now, minutes_until,
                                       "confirm offer unanswered")
        else:
            await db.commit()  # drops the lock until the next tick
        return True
    await _release_reservation(db, trip, now, minutes_until,
                               f"confirm offer {confirm.status}")
    return True


async def _expire_reservation_confirm(trip_id: int, offer_id: int) -> None:
    """No answer = released, the moment the countdown ends (owner
    2026-11-03), not on the dispatcher's next minute."""
    from config import OFFER_TIMEOUT_SECONDS
    await asyncio.sleep(OFFER_TIMEOUT_SECONDS + RESERVATION_CONFIRM_GRACE_S)
    try:
        async with SessionLocal() as db:
            # trips first, then dispatch_offers (the canonical lock order)
            trip = (await db.execute(
                select(Trip).where(Trip.id == trip_id).with_for_update()
            )).scalar_one_or_none()
            if trip is None or trip.status not in ("scheduled_accepted", "scheduled_active"):
                return
            offer = (await db.execute(
                select(DispatchOffer).where(DispatchOffer.id == offer_id).with_for_update()
            )).scalar_one_or_none()
            if offer is None or offer.status != "pending":
                return
            offer.status = "expired"
            await db.flush()  # autoflush is off; release re-reads the offers
            now = utc_now()
            minutes_until = (_aware(trip.scheduled_at) - now).total_seconds() / 60
            await _release_reservation(db, trip, now, minutes_until,
                                       "confirm offer unanswered")
    except Exception as e:
        logging.warning("[Reserved] trip=%d: confirm expiry failed: %s", trip_id, e)


async def _release_reservation(db, trip, now, minutes_until, why: str) -> bool:
    """Hand a reservation back to the board. SILENT for the driver who held
    it — no push, no inbox, no "cancelled": their card just fades away
    (owner spec 2026-10-31). The rider hears the existing "finding another
    driver" update.

    False, touching nothing, when the row under the lock is no longer this
    driver's held reservation (the rider cancelled, it started, or it was
    already released): the caller decided on a stale snapshot."""
    released_driver_id = trip.driver_id
    if not await _relock_reservation(db, trip, released_driver_id):
        await db.commit()  # drops the lock
        logging.info(
            "[Reserved] trip=%d not released (%s): it is now status=%s "
            "driver=%s, not driver %s's held reservation",
            trip.id, why, trip.status, trip.driver_id, released_driver_id,
        )
        return False
    trip.driver_id = None
    trip.reminder_sent_at = None  # the next holder gets his own reminder
    trip.rider_approach_notified_at = None
    trip.scheduled_target_driver_id = None
    trip.status = "scheduled"
    trip.updated_at = now
    # The claim wrote an ACCEPTED DispatchOffer; leaving it would trip
    # accept_offer's "already accepted by another driver" guard for the next
    # driver forever. The released driver's row becomes the "not for you
    # any more" marker.
    stale = await db.execute(
        select(DispatchOffer).where(
            DispatchOffer.trip_id == trip.id,
            DispatchOffer.status.in_(["pending", "accepted"]),
        )
    )
    for offer in stale.scalars().all():
        offer.status = (RELEASED_OFFLINE
                        if offer.driver_id == released_driver_id else "canceled")
    if released_driver_id is not None and not any(
            o.driver_id == released_driver_id for o in (await db.execute(
                select(DispatchOffer).where(
                    DispatchOffer.trip_id == trip.id,
                    DispatchOffer.driver_id == released_driver_id,
                    DispatchOffer.status == RELEASED_OFFLINE,
                ))).scalars().all()):
        db.add(DispatchOffer(trip_id=trip.id, driver_id=released_driver_id,
                             status=RELEASED_OFFLINE))
    await db.commit()
    from services.socketio_service import notify_rider_ride_changed
    _safe_create_task(notify_rider_ride_changed(trip.rider_id, trip.id, trip.status))
    logging.warning(
        "[Reserved] trip=%d released (%s): driver %s (%.0f min until pickup) "
        "— back on the board, not for that driver",
        trip.id, why, released_driver_id, minutes_until,
    )
    # Rider: the existing "driver dropped" event — no new push type, the
    # same words as routers/scheduled.py's drop (in the rider's language,
    # never "marketplace").
    try:
        rider_r = await db.execute(select(User).where(User.id == trip.rider_id))
        rider = rider_r.scalar_one_or_none()
        if rider and rider.fcm_token:
            _send_fcm_push(
                token=rider.fcm_token,
                title="Buscando otro conductor",
                body="Tu viaje reservado está buscando un nuevo conductor. Te avisaremos cuando lo tenga.",
                title_en="Finding another driver",
                body_en="Your reserved ride is looking for a new driver. We'll let you know when it has one.",
                locale=rider.locale,
                data={"type": "scheduled_driver_dropped", "trip_id": str(trip.id)},
            )
    except Exception as _fcm_err:
        logging.warning(
            "[Reserved] FCM rider release push failed trip=%d: %s",
            trip.id, _fcm_err,
        )
    if _HAS_FIRESTORE:
        try:
            firestore_sync.sync_trip_released(trip.id)
            firestore_sync.sync_trip_status(trip.id, "scheduled")
        except Exception as _fs_err:
            logging.warning(
                "[Reserved] Firestore release mirror failed for trip %d: %s",
                trip.id, _fs_err,
            )
    # The drivers near the pickup hear it is back, with WHEN ("Reserva
    # disponible en 1 hora · Recogida a las 5:00 AM", owner 2026-11-17) —
    # never the driver who lost it (excluded + released_offline). Awaited
    # here, while the trip is still on the board: the unclaimed pass of this
    # same tick may hand it to the nearest online driver right after, and
    # the broadcast skips a trip that is no longer "scheduled".
    try:
        from services.scheduled_broadcast import notify_new_scheduled_ride
        await asyncio.wait_for(
            notify_new_scheduled_ride(trip.id, exclude_driver_id=released_driver_id),
            timeout=20,
        )
    except Exception as _bc_err:
        logging.warning("[Reserved] release broadcast failed trip=%d: %s", trip.id, _bc_err)
    return True


async def _dispatch_reserved_scheduled_rides(db, now):
    """Reserved (claimed) scheduled rides: reminder + direct assignment.

    A claimed reservation sits in `scheduled_accepted` (flipped to
    `scheduled_active` by the reminder loop at ~30 min) with driver_id set,
    so the unclaimed dispatch pass below never sees it. This pass owns that
    lifecycle, once per minute, inside the same dispatcher loop:

      * 28-32 min out  -> one-time "go online" reminder to the reserving
        driver, persisted in `trip.reminder_sent_at` so a restart cannot
        re-send it (the reminder loop's in-memory sets can).
      * <= 30 min out  -> dispatch window. If the reserving driver is online
        (is_online AND last_active_at < 15 min, the same bar as live
        dispatch) the trip is assigned DIRECTLY — same landing state as
        accept_offer for a live trip: canonical "accepted" (driver_assigned
        aliases to it), driver_assigned_at stamped, Firestore mirrored, and
        a push to the driver. No DispatchOffer is created: there is nothing
        to accept, the driver already reserved the ride.
      * window + reserving driver OFFLINE -> the reservation is released
        (driver_id=NULL, status back to "scheduled", the claim's accepted
        DispatchOffer cancelled so a future accept_offer is not blocked by
        the "already accepted by another driver" guard) and the rider gets
        the existing scheduled_driver_dropped push. The unclaimed pass picks
        the trip up on the next tick and runs the normal cascade.

    Holds/charges are NOT touched here — the same re-verification rules as
    any other scheduled ride apply (claim already required a live hold).
    """
    result = await db.execute(
        select(Trip).where(
            and_(
                Trip.status.in_(["scheduled_accepted", "scheduled_active"]),
                Trip.driver_id.isnot(None),
                Trip.scheduled_at.isnot(None),
            )
        )
    )
    reserved = result.scalars().all()

    for trip in reserved:
        # SQLite returns naive datetimes; Postgres returns aware — same
        # normalisation the claim endpoint uses.
        sched_at = trip.scheduled_at
        if sched_at.tzinfo is None:
            sched_at = sched_at.replace(tzinfo=timezone.utc)
        minutes_until = (sched_at - now).total_seconds() / 60

        driver_r = await db.execute(select(User).where(User.id == trip.driver_id))
        driver = driver_r.scalar_one_or_none()
        if not driver:
            logging.warning(
                "[Reserved] trip=%d driver_id=%s not found — leaving untouched",
                trip.id, trip.driver_id,
            )
            continue

        # --------------------------------------------------
        # "Go online" reminder — once, to a driver who is not online yet,
        # 15 min before he has to be online: the 30-minute deadline, or
        # earlier when he is far and has to LEAVE before it to be there 10
        # minutes early (owner 2026-12-26; before: always at 45 min out, too
        # late for a driver 40 minutes away). Close by or drive unknown:
        # 45 min out, as before.
        # --------------------------------------------------
        lead = RESERVATION_GO_ONLINE_LEAD_MIN
        # The reminder on the trip belongs to whoever held it then. A ride
        # that changed hands since (released, dropped, moved by the panel)
        # still carried the old stamp: the new holder was never reminded.
        if (trip.reminder_sent_at is not None and not driver.is_online
                and minutes_until <= RESERVATION_OFFER_EARLIEST_MIN
                + RESERVATION_REMIND_BEFORE_LEAVE_MIN + 2):
            took_at = (await db.execute(
                select(func.max(DispatchOffer.created_at)).where(
                    DispatchOffer.trip_id == trip.id,
                    DispatchOffer.driver_id == driver.id,
                    DispatchOffer.status == "accepted",
                )
            )).scalar()
            if took_at is not None and _aware(took_at) > _aware(trip.reminder_sent_at):
                trip.reminder_sent_at = None
        if (trip.reminder_sent_at is None and not driver.is_online
                and lead + 5 <= minutes_until
                <= RESERVATION_OFFER_EARLIEST_MIN
                + RESERVATION_REMIND_BEFORE_LEAVE_MIN + 2):
            eta_min = await _minutes_to_pickup(driver, trip)
            # Online by: when he has to leave, never later than the deadline.
            go_by = max(reservation_leave_lead(eta_min), float(lead))
            if minutes_until <= go_by + RESERVATION_REMIND_BEFORE_LEAVE_MIN + 2:
                trip.reminder_sent_at = now
                await db.commit()
                es_title, es_body, en_title, en_body = reservation_go_online_copy(
                    minutes_until, eta_min)
                # No clock time in the copy: sched_at is UTC and the server has
                # no per-driver timezone (1:40 PM Miami went out as "05:40 PM").
                if driver.fcm_token:
                    try:
                        _send_fcm_push(
                            token=driver.fcm_token,
                            title=es_title, body=es_body,
                            title_en=en_title, body_en=en_body,
                            locale=user_lang(driver),
                            data={
                                "type": "scheduled_reminder",
                                "trip_id": str(trip.id),
                                "reminder": "go_online",
                            },
                        )
                    except Exception as _fcm_err:
                        logging.warning(
                            "[Reserved] FCM go-online reminder failed trip=%d: %s",
                            trip.id, _fcm_err,
                        )
                logging.info(
                    "[Reserved] go-online reminder sent to driver %d for trip %d "
                    "(%.0f min out, drive %s min)",
                    driver.id, trip.id, minutes_until,
                    "?" if eta_min is None else round(eta_min),
                )

        # Past -5 the reminder loop's no-show cancel owns the trip.
        if minutes_until > RESERVATION_OFFER_EARLIEST_MIN or minutes_until < -5:
            continue

        # --------------------------------------------------
        # The 30-minute deadline: not online (GO tapped) by now → the
        # reservation goes back to the board, silently for this driver.
        # is_online alone here — a locked phone's stale heartbeat must not
        # cost a driver who did go online their reservation. Offline before
        # the deadline: nothing yet.
        # --------------------------------------------------
        if not driver.is_online:
            if minutes_until <= lead:
                await _release_reservation(db, trip, now, minutes_until,
                                           "not online by the 30-minute deadline")
                continue
            # Far, and his time to leave has passed (owner 2026-12-26): he
            # can no longer be there on time, and at the 30-minute deadline
            # nobody else would have time either. Only after the reminder
            # told him, with RESERVATION_RELEASE_AFTER_REMINDER_MIN to react.
            reminded = _aware(trip.reminder_sent_at)
            if (reminded is not None and now - reminded >= timedelta(
                    minutes=RESERVATION_RELEASE_AFTER_REMINDER_MIN)):
                eta_off = await _minutes_to_pickup(driver, trip)
                if (eta_off is not None
                        and minutes_until <= reservation_leave_lead(eta_off)):
                    await _release_reservation(
                        db, trip, now, minutes_until,
                        f"offline at his time to leave ({round(eta_off)} min away)")
            continue

        # --------------------------------------------------
        # Online → the confirm offer when it is time to leave (his drive to
        # the pickup + 10 min, 15 to 90 min out): accept starts the ride,
        # reject or no answer hands it back.
        # --------------------------------------------------
        eta_on = await _minutes_to_pickup(driver, trip)
        leave_lead = reservation_leave_lead(eta_on)
        # Dispatch may fix a latest time for this one trip (owner 2026-12-20);
        # a far driver still gets it as early as his drive asks.
        from services.reservation_offer_time import pinned_lead
        leave_lead = max(leave_lead, await pinned_lead(db, trip.id))
        if await _reservation_confirm_step(db, trip, driver, now, minutes_until,
                                           due=minutes_until <= leave_lead,
                                           eta_min=eta_on):
            continue

        # --------------------------------------------------
        # Dispatch window: <= 30 min out.
        # --------------------------------------------------
        if minutes_until > 30:
            continue

        cutoff = now - timedelta(minutes=15)
        last_active = driver.last_active_at
        if last_active is not None and last_active.tzinfo is None:
            last_active = last_active.replace(tzinfo=timezone.utc)
        driver_online = (
            bool(driver.is_online)
            and last_active is not None
            and last_active >= cutoff
        )

        # Border guard at dispatch time (2026-10-02, user report): the claim
        # was state-filtered when it was made, but weeks pass — a driver who
        # has since crossed a state line must not be handed this pickup.
        # Routed through the release path below so an in-state driver takes
        # it instead. same_state fails open: an unresolvable side never
        # excludes (a dead geocoder must not strand reservations).
        if driver_online:
            from routers.dispatch import same_state  # lazy: import cycle
            if not await same_state(
                    driver.lat, driver.lng, trip.pickup_lat, trip.pickup_lng):
                logging.info(
                    "[Reserved] trip=%d: driver %d no longer in the pickup's "
                    "state — releasing to the in-state pool",
                    trip.id, driver.id,
                )
                driver_online = False

        if driver_online:
            # Under the row lock, against the row as it is now — the same
            # stale-snapshot guard as the release (_relock_reservation): a
            # rider's cancel must not turn into "accepted".
            if not await _relock_reservation(db, trip, driver.id):
                await db.commit()  # drops the lock
                continue
            # DIRECT ASSIGNMENT — the reserving driver is on shift, so the
            # trip becomes theirs without an offer to accept.
            trip.status = "accepted"
            trip.driver_assigned_at = now
            trip.updated_at = now
            await db.commit()
            logging.info(
                "[Reserved] trip=%d assigned directly to reserving driver %d "
                "(%.0f min until pickup, no offer created)",
                trip.id, driver.id, minutes_until,
            )
            if driver.fcm_token:
                try:
                    pickup = trip.pickup_address or "punto de recogida"
                    _send_fcm_push(
                        token=driver.fcm_token,
                        title="Tu reserva empieza ahora",
                        body=f"Tu viaje reservado hacia {pickup} ya está activo. Dirígete al punto de recogida.",
                        title_en="Your reservation starts now",
                        body_en=f"Your reserved ride to {pickup} is active. Head to the pickup.",
                        locale=user_lang(driver),
                        data={
                            "type": "driver_assigned",
                            "trip_id": str(trip.id),
                            "driver_id": str(driver.id),
                        },
                    )
                except Exception as _fcm_err:
                    logging.warning(
                        "[Reserved] FCM assignment push failed trip=%d: %s",
                        trip.id, _fcm_err,
                    )
            # Mirror into trips/sql_<id> — the doc both apps actually watch.
            if _HAS_FIRESTORE:
                try:
                    firestore_sync.sync_trip_status(
                        trip_id=trip.id, status="accepted",
                        driver_id=driver.id,
                        driver_name=f"{driver.first_name or ''} {driver.last_name or ''}".strip(),
                        driver_phone=driver.phone or "",
                    )
                except Exception as _fs_err:
                    logging.warning(
                        "[Reserved] Firestore mirror failed for trip %d: %s",
                        trip.id, _fs_err,
                    )
        else:
            # Offline (or out of state) at the 30-min window — release it so
            # the normal cascade can give the ride to someone else.
            await _release_reservation(db, trip, now, minutes_until,
                                       "offline or out of state at the 30-min window")


async def _scheduled_ride_dispatcher():
    """Smart dispatcher for scheduled rides -- sends offers at the right time.

    Dispatch timing based on how far ahead the booking is:
      * <= 30 min until ride   -> dispatch immediately (urgent)
      * 30 min - 3 hours       -> dispatch when <= 60 min remain
      * 3+ hours               -> dispatch when <= 120 min remain

    Rides that pass their scheduled time by >5 min with no driver are
    auto-cancelled and the rider is notified.
    """
    while True:
        await asyncio.sleep(60)  # Check every minute
        try:
            async with SessionLocal() as db:
                now = datetime.now(timezone.utc)

                # A reservation asked of the rider's favorite driver that he
                # did not take in his 30 minutes opens to everyone (2026-12-26).
                try:
                    from services import favorite_drivers
                    await favorite_drivers.expire_due(now)
                except Exception as _fav_err:
                    logging.error("[Favorites] expiry pass failed: %s", _fav_err)

                # Reserved (claimed) rides first: direct-assign or release
                # BEFORE the unclaimed pass runs, so a ride just released
                # from an offline reservador cascades in this same tick.
                try:
                    await _dispatch_reserved_scheduled_rides(db, now)
                except Exception as _res_err:
                    logging.error("[Reserved] dispatcher pass failed: %s", _res_err)

                # Find all scheduled rides that need dispatching
                # (status = "scheduled", no driver assigned yet)
                result = await db.execute(
                    select(Trip).where(
                        and_(
                            Trip.status == "scheduled",
                            Trip.scheduled_at.isnot(None),
                            Trip.driver_id.is_(None),
                        )
                    )
                )
                trips = result.scalars().all()

                for trip in trips:
                    minutes_until = (_aware(trip.scheduled_at) - now).total_seconds() / 60

                    # --------------------------------------------------
                    # Expired: ride is more than 5 min past scheduled time
                    # --------------------------------------------------
                    if minutes_until < -5:
                        _prev = trip.status
                        had_driver = bool(trip.driver_id or trip.driver_assigned_at)
                        trip.status = "cancelled"
                        trip.cancel_reason = "auto:scheduler_expired_no_driver"
                        trip.updated_at = datetime.now(timezone.utc)
                        # Release the payment hold NOW instead of letting it
                        # pin the rider's card for ~7 days (2026-08-05).
                        try:
                            from routers.trips import _release_or_capture_fee_on_cancel
                            trip.payment_status = await _release_or_capture_fee_on_cancel(trip)
                        except Exception as _hold_err:
                            logging.warning("[AutoCancel/Scheduler] hold settle failed trip=%d: %s", trip.id, _hold_err)
                        from services.promotion_redemptions import settle_promotion_on_cancel
                        await settle_promotion_on_cancel(db, trip, had_driver=had_driver)
                        await db.commit()
                        logging.warning(
                            "[AutoCancel/Scheduler] trip=%d prev_status=%r driver_id=%s "
                            "scheduled_at=%s (%.0f min past) — no driver picked it up",
                            trip.id, _prev, trip.driver_id,
                            trip.scheduled_at.isoformat() if trip.scheduled_at else None,
                            abs(minutes_until),
                        )
                        # Notify rider
                        try:
                            rider_r = await db.execute(
                                select(User).where(User.id == trip.rider_id)
                            )
                            rider = rider_r.scalar_one_or_none()
                            if rider and rider.fcm_token:
                                _send_fcm_push(
                                    token=rider.fcm_token,
                                    title="Reserva cancelada",
                                    body="No encontramos un conductor para tu viaje reservado. Puedes pedir un viaje nuevo.",
                                    title_en="Scheduled ride cancelled",
                                    body_en="We could not find a driver for your scheduled ride. Please try requesting a new ride.",
                                    locale=rider.locale,
                                    data={"type": "scheduled_canceled", "trip_id": str(trip.id)},
                                )
                        except Exception as _fcm_err:
                            logging.warning("[Scheduler] FCM notify rider failed for trip %d: %s", trip.id, _fcm_err)
                        # Update Firestore
                        if _HAS_FIRESTORE:
                            try:
                                # Canonical spelling, two Ls — the same one the
                                # sync_scheduled_ride call below already uses and the
                                # one every client string-compares against.
                                # firestore_sync normalises the one-L form, but the
                                # caller should not be relying on that.
                                firestore_sync.sync_trip_status(trip.id, "cancelled")
                                firestore_sync.sync_scheduled_ride(
                                    trip_id=trip.id, rider_id=trip.rider_id,
                                    status="cancelled",
                                )
                            except Exception:
                                pass
                        continue

                    # --------------------------------------------------
                    # Determine if it is time to dispatch this offer
                    #
                    # The original scheduled_at determines the "booking
                    # lead time" but the loop fires every 60 s, so we
                    # only care about how many minutes remain RIGHT NOW.
                    #
                    #   <= 30 min remain  -> dispatch (urgent)
                    #   <= 60 min remain  -> dispatch (normal)
                    #   <= 120 min remain -> dispatch (early, for long bookings)
                    #
                    # We always dispatch once <= 60 min remain.  For
                    # bookings originally >3 h out we start at 120 min.
                    # --------------------------------------------------
                    should_dispatch = False
                    if minutes_until <= 30:
                        # <= 30 min away -> dispatch NOW (urgent)
                        should_dispatch = True
                    elif minutes_until <= 60:
                        # 30-60 min away -> dispatch (standard window)
                        should_dispatch = True
                    elif minutes_until <= 120:
                        # 60-120 min away -> dispatch only for rides that
                        # were originally booked 3+ hours in advance
                        # (i.e. created_at is well before scheduled_at)
                        original_lead = (trip.scheduled_at - trip.created_at).total_seconds() / 60 if trip.created_at else 0
                        if original_lead >= 180:
                            should_dispatch = True

                    if not should_dispatch:
                        continue

                    # A VIP waiting for the owner's approval of the driver's %
                    # (2026-12-14) is offered to nobody — no hold, no offer —
                    # until it is approved. The expiry above still applies.
                    from services.driver_share_policy import is_waiting_vip_approval
                    if is_waiting_vip_approval(trip):
                        logging.info("[Scheduler] trip=%d waits for the VIP approval — not dispatched",
                                     trip.id)
                        continue

                    # A reservation offer already on a driver's screen (owner
                    # 2026-12-10, below): wait for his answer. Past its
                    # countdown it lapsed — the next nearest gets it.
                    from config import OFFER_TIMEOUT_SECONDS as _OFFER_S
                    _open = (await db.execute(
                        select(DispatchOffer).where(
                            DispatchOffer.trip_id == trip.id,
                            DispatchOffer.status == "pending",
                        )
                    )).scalars().all()
                    if _open:
                        _waiting = False
                        for _o in _open:
                            _made = _aware(_o.created_at)
                            if _made is None or (now - _made).total_seconds() > _OFFER_S + 30:
                                _o.status = "expired"
                            else:
                                _waiting = True
                        await db.commit()
                        if _waiting:
                            continue

                    # Dispatch-aimed reservation that was never claimed
                    # (2026-10-26): the target driver had the whole lead time;
                    # once the ride enters its dispatch window it opens to
                    # everyone so the rider is never stranded waiting on them.
                    if getattr(trip, "scheduled_target_driver_id", None):
                        logging.info(
                            "[Scheduler] trip=%d targeted to driver %s entered "
                            "the dispatch window unclaimed — opening to all",
                            trip.id, trip.scheduled_target_driver_id,
                        )
                        trip.scheduled_target_driver_id = None
                        await db.commit()

                    # --------------------------------------------------
                    # Authorise the fare before dispatching.
                    # Lyft model (2026-08-26): a scheduled booking holds
                    # NOTHING up front — the hold is created off-session
                    # RIGHT HERE, at dispatch time. Legacy bookings that do
                    # carry a hold are re-verified as before: issuer holds
                    # expire (~7 days), so a dead one is re-authorized
                    # off-session for the current total. Either way, a
                    # decline cancels WITHOUT fee and pushes the rider to
                    # update their payment method.
                    # --------------------------------------------------
                    _needs_hold = bool(trip.stripe_payment_intent_id) or (
                        (trip.payment_status or "unpaid") in ("unpaid", "held"))
                    # App Store review rider (test mode): never held, never
                    # charged — the platform pays the driver at completion.
                    from services.platform_earnings import review_tester_ids
                    if (not trip.stripe_payment_intent_id
                            and trip.rider_id in review_tester_ids()):
                        _needs_hold = False
                    if _needs_hold:
                        # «Paga Cruise» (services/trip_cruise_pays.py) may have
                        # released the hold after the list above was read: ask
                        # the row again, never hold a Cruise-paid trip.
                        _now_pay = (await db.execute(
                            select(Trip.funding_source, Trip.payment_status)
                            .where(Trip.id == trip.id)
                        )).first()
                        if _now_pay is not None and (
                                _now_pay[0] == "dispatch_courtesy"
                                or _now_pay[1] == "not_required"):
                            _needs_hold = False
                    if _needs_hold:
                        from config import _HAS_STRIPE, _stripe_mod
                        if _HAS_STRIPE:
                            _pi_ok = False
                            if trip.stripe_payment_intent_id:
                                try:
                                    _existing_pi = _stripe_mod.PaymentIntent.retrieve(
                                        trip.stripe_payment_intent_id)
                                    _pi_ok = getattr(_existing_pi, "status", "") == "requires_capture"
                                except Exception as _pi_err:
                                    logging.warning(
                                        "[Scheduler] hold retrieve failed trip=%d: %s", trip.id, _pi_err)
                            if not _pi_ok:
                                _reauthed = False
                                try:
                                    pm_r = await db.execute(
                                        select(RiderPaymentMethod).where(
                                            RiderPaymentMethod.user_id == trip.rider_id,
                                            # Cards saved through Apple Pay /
                                            # Google Pay are chargeable
                                            # off-session too (2026-08-29).
                                            RiderPaymentMethod.method_type.in_(
                                                ("stripe_card", "apple_pay", "google_pay")),
                                            RiderPaymentMethod.stripe_pm_id.isnot(None),
                                        ).order_by(
                                            RiderPaymentMethod.is_default.desc(),
                                            RiderPaymentMethod.created_at.asc(),
                                        )
                                    )
                                    _pm = pm_r.scalars().first()
                                    if not _pm:
                                        raise ValueError("no saved card")
                                    rider_r = await db.execute(
                                        select(User).where(User.id == trip.rider_id))
                                    _rider_row = rider_r.scalar_one_or_none()
                                    _customer_id = getattr(_rider_row, "stripe_customer_id", None)
                                    _new_pi = _stripe_mod.PaymentIntent.create(
                                        amount=max(int(round(float(trip.fare or 0) * 100)), 50),
                                        currency="usd",
                                        payment_method=_pm.stripe_pm_id,
                                        **({"customer": _customer_id} if _customer_id else {}),
                                        confirm=True,
                                        off_session=True,
                                        capture_method="manual",
                                        automatic_payment_methods={
                                            "enabled": True, "allow_redirects": "never"},
                                        metadata={
                                            "trip_id": str(trip.id),
                                            "rider_id": str(trip.rider_id),
                                            "kind": "scheduled_dispatch_hold"},
                                    )
                                    if _new_pi.status != "requires_capture":
                                        raise ValueError(f"re-auth status {_new_pi.status}")
                                    trip.stripe_payment_intent_id = _new_pi.id
                                    trip.payment_status = "held"
                                    await db.commit()
                                    _reauthed = True
                                    logging.info(
                                        "[Scheduler] trip=%d hold authorized off-session at dispatch (pi=%s)",
                                        trip.id, _new_pi.id)
                                    # Dispatch pre-arranged rider tip (2026-10-26):
                                    # reservations hold it HERE, in the same
                                    # window as the fare hold — never at booking.
                                    if (
                                        getattr(trip, "dispatch_tip_status", None) == "pending"
                                        and getattr(trip, "dispatch_tip_funding", None) == "rider"
                                        and float(getattr(trip, "dispatch_tip_amount", None) or 0) > 0
                                        and not getattr(trip, "dispatch_tip_payment_intent_id", None)
                                    ):
                                        try:
                                            from services.dispatch_tips import create_dispatch_tip_hold
                                            _tip_pi = await create_dispatch_tip_hold(
                                                db, _rider_row,
                                                int(round(float(trip.dispatch_tip_amount) * 100)),
                                                trip_id=trip.id)
                                            trip.dispatch_tip_payment_intent_id = _tip_pi
                                            trip.dispatch_tip_status = "held"
                                            await db.commit()
                                            logging.info(
                                                "[Scheduler] trip=%d dispatch tip held (pi=%s)",
                                                trip.id, _tip_pi)
                                        except Exception as _tip_err:
                                            logging.warning(
                                                "[Scheduler] trip=%d dispatch tip hold failed: %s",
                                                trip.id, _tip_err)
                                            trip.dispatch_tip_status = "failed"
                                            await db.commit()
                                except Exception as _reauth_err:
                                    logging.warning(
                                        "[Scheduler] trip=%d hold re-auth DECLINED: %s — cancelling without fee",
                                        trip.id, _reauth_err)
                                if not _reauthed:
                                    had_driver = bool(trip.driver_id or trip.driver_assigned_at)
                                    trip.status = "cancelled"
                                    trip.cancel_reason = "payment_declined"
                                    trip.payment_status = "cancelled"
                                    trip.updated_at = datetime.now(timezone.utc)
                                    from services.promotion_redemptions import settle_promotion_on_cancel
                                    await settle_promotion_on_cancel(db, trip, had_driver=had_driver)
                                    await db.commit()
                                    try:
                                        rider_r = await db.execute(
                                            select(User).where(User.id == trip.rider_id))
                                        rider = rider_r.scalar_one_or_none()
                                        if rider and rider.fcm_token:
                                            _send_fcm_push(
                                                token=rider.fcm_token,
                                                title="Reserva cancelada",
                                                body="Tu método de pago fue rechazado. Actualízalo y vuelve a reservar.",
                                                title_en="Scheduled ride cancelled",
                                                body_en="Your payment method was declined. Please update it and book again.",
                                                locale=rider.locale,
                                                data={"type": "scheduled_canceled", "trip_id": str(trip.id)},
                                            )
                                    except Exception as _fcm_err:
                                        logging.warning("[Scheduler] FCM notify rider failed for trip %d: %s", trip.id, _fcm_err)
                                    if _HAS_FIRESTORE:
                                        try:
                                            firestore_sync.sync_trip_status(trip.id, "cancelled")
                                            firestore_sync.sync_scheduled_ride(
                                                trip_id=trip.id, rider_id=trip.rider_id,
                                                status="cancelled",
                                            )
                                        except Exception:
                                            pass
                                    continue

                    # --------------------------------------------------
                    # Find nearest online driver
                    # --------------------------------------------------
                    # Same activity bar as live dispatch (dispatch.py):
                    # is_online can go stale (app killed without going
                    # offline), and last_active_at is the only proof the
                    # driver is actually on shift right now.
                    active_cutoff = utc_now() - timedelta(minutes=15)
                    drivers_r = await db.execute(
                        select(User).where(
                            User.role == "driver",
                            User.is_online == True,
                            User.status.in_(ACTIVE_ACCOUNT_STATUSES),
                            User.last_active_at.isnot(None),
                            User.last_active_at >= active_cutoff,
                        )
                    )
                    drivers = drivers_r.scalars().all()

                    # Never a driver this ride already left (2026-11-03
                    # review): one who lost it at the 1-hour deadline or let
                    # its confirm offer lapse (released_offline — owner spec
                    # "ya para él no"), or who turned it down (rejected).
                    # Without this a confirm offer rejected at 60 min handed
                    # the same ride straight back to him on the next tick.
                    # Nor one who let its reservation offer lapse (2026-12-10).
                    done_with = set((await db.execute(
                        select(DispatchOffer.driver_id).where(
                            DispatchOffer.trip_id == trip.id,
                            DispatchOffer.status.in_((RELEASED_OFFLINE, "rejected", "expired",
                                                      "removed_by_panel", "favorite_declined")),
                        )
                    )).scalars().all())
                    drivers = [d for d in drivers if d.id not in done_with]
                    if not drivers:
                        continue

                    # Tier guard — the same rule live dispatch applies
                    # (vehicle_tiers.eligible_tiers): a Standard car never
                    # sees Compact/Premium/Black work, Compact only serves
                    # Standard+Compact, Premium only Premium, Black serves
                    # Premium+Black. This path used to skip it entirely.
                    # Unless dispatch opened it to every category (2026-11-30).
                    from services.reservation_all_tiers import drivers_who_can_take
                    tier_ok = await drivers_who_can_take(
                        db, [d.id for d in drivers], trip,
                    )
                    drivers = [d for d in drivers if d.id in tier_ok]
                    if not drivers:
                        logging.info(
                            "[Scheduler] Trip %d: no eligible driver for tier %s",
                            trip.id, trip.vehicle_type,
                        )
                        continue

                    # Nearest first, and only a driver standing in the
                    # pickup's state — the border rule every other path to a
                    # reservation applies (board, claim, reserved pass); this
                    # one skipped it (2026-11-03 review). same_state fails
                    # open: a dead geocoder never excludes anyone.
                    from routers.dispatch import same_state  # lazy: import cycle
                    ranked = sorted(
                        ((_haversine(trip.pickup_lat, trip.pickup_lng, d.lat, d.lng), d)
                         for d in drivers if d.lat and d.lng),
                        key=lambda pair: pair[0],
                    )
                    best = None
                    best_dist = float("inf")
                    for dist, d in ranked:
                        if dist >= 50:
                            break
                        if await same_state(
                                d.lat, d.lng, trip.pickup_lat, trip.pickup_lng):
                            best, best_dist = d, dist
                            break

                    if best and best_dist < 50:  # Within 50 km
                        # An accepted row left by an earlier holder would make
                        # this driver's accept a 409 (reservation_claims).
                        from services.reservation_claims import retire_stale_claims
                        await retire_stale_claims(db, trip.id)
                        # Create dispatch offer.
                        # More than 30 min out it is offered AS A RESERVATION
                        # (owner 2026-12-10, "como Lyft"): the trip stays
                        # "scheduled", so accepting it means holding it
                        # (accept_offer -> scheduled_accepted; the app takes
                        # its reservation path, scheduled_at is still ahead)
                        # and the drive starts with the confirm offer when it
                        # is his time to leave. Before, accepting started the
                        # drive at once — #846 arrived over an hour early.
                        # Inside 30 min it is a ride for now, as it was.
                        as_reservation = minutes_until > RESERVATION_GO_ONLINE_LEAD_MIN
                        offer = DispatchOffer(
                            trip_id=trip.id, driver_id=best.id, status="pending",
                        )
                        db.add(offer)
                        if not as_reservation:
                            trip.status = "requested"
                            trip.driver_id = best.id
                        await db.commit()

                        is_urgent = minutes_until <= 30
                        logging.info(
                            "[Scheduler] %s scheduled trip %d to driver %d "
                            "(%.1f km away, %.0f min until ride%s)",
                            "Offered as a reservation" if as_reservation else "Dispatched",
                            trip.id, best.id, best_dist, minutes_until,
                            ", URGENT" if is_urgent else "",
                        )

                        # Notify driver via FCM
                        if best.fcm_token:
                            try:
                                driver_name = (best.first_name or "").strip() or "Conductor"
                                pickup = trip.pickup_address or "punto de recogida"
                                urgency_text = (
                                    "URGENTE: " if is_urgent else ""
                                )
                                if as_reservation:
                                    # Offered, not given: he still has to
                                    # take it (owner 2026-12-10).
                                    _title, _body = (
                                        "Reserva para ti",
                                        f"{driver_name}, hay una reserva cerca: recogida en {pickup} en {int(minutes_until)} minutos. Ábrela para tomarla.")
                                    _title_en, _body_en = (
                                        "A reservation for you",
                                        f"{driver_name}, there is a reservation nearby: pickup at {pickup} in {int(minutes_until)} minutes. Open it to take it.")
                                else:
                                    _title, _body = (
                                        f"{urgency_text}Viaje reservado asignado",
                                        f"{driver_name}, tienes un viaje programado hacia {pickup} en {int(minutes_until)} minutos.")
                                    _title_en, _body_en = (
                                        f"{'URGENT: ' if is_urgent else ''}Scheduled ride assigned",
                                        f"{driver_name}, you have a scheduled ride to {pickup} in {int(minutes_until)} minutes.")
                                _send_fcm_push(
                                    token=best.fcm_token,
                                    title=_title,
                                    body=_body,
                                    title_en=_title_en,
                                    body_en=_body_en,
                                    locale=user_lang(best),
                                    data={
                                        "type": "scheduled_offer",
                                        "trip_id": str(trip.id),
                                        "urgent": "true" if is_urgent else "false",
                                    },
                                    is_offer=True,
                                )
                            except Exception as _fcm_err:
                                logging.warning(
                                    "[Scheduler] FCM notify driver failed for trip %d: %s",
                                    trip.id, _fcm_err,
                                )

                        # Sync to Firestore scheduled_rides collection —
                        # only once someone has it: an offer is not a driver.
                        if _HAS_FIRESTORE and not as_reservation:
                            try:
                                firestore_sync.sync_scheduled_ride(
                                    trip_id=trip.id,
                                    rider_id=trip.rider_id,
                                    status="assigned",
                                    driver_id=best.id,
                                    driver_name=f"{best.first_name or ''} {best.last_name or ''}".strip(),
                                    driver_phone=best.phone or "",
                                    scheduled_at=trip.scheduled_at,
                                    pickup_address=trip.pickup_address or "",
                                    dropoff_address=trip.dropoff_address or "",
                                    pickup_lat=trip.pickup_lat or 0,
                                    pickup_lng=trip.pickup_lng or 0,
                                    dropoff_lat=trip.dropoff_lat or 0,
                                    dropoff_lng=trip.dropoff_lng or 0,
                                    fare=trip.fare or 0,
                                )
                            except Exception as _fs_err:
                                logging.warning(
                                    "[Scheduler] Firestore sync_scheduled_ride failed for trip %d: %s",
                                    trip.id, _fs_err,
                                )

        except Exception as e:
            logging.error("[Scheduler] Error in scheduled ride dispatcher: %s", e)


# -------------------------------------------------------
#  SCHEDULED RIDES AVAILABLE NOTIFIER (background task)
# -------------------------------------------------------

async def _scheduled_rides_available_notify_loop():
    """Every 30 minutes, notify online drivers who have no active trip
    that there are scheduled rides available matching their vehicle type."""
    while True:
        await asyncio.sleep(1800)  # 30 minutes (was 15m) — reduced for NullPool/PgBouncer efficiency
        try:
            async with SessionLocal() as db:
                from sqlalchemy import select as sa_select
                from models import User, Trip

                # Count unclaimed scheduled rides in the next 24h
                now = datetime.now(timezone.utc)
                cutoff = now + timedelta(hours=24)
                sched_result = await db.execute(
                    sa_select(Trip).where(
                        and_(
                            Trip.status == "scheduled",
                            Trip.driver_id.is_(None),
                            Trip.scheduled_at.isnot(None),
                            Trip.scheduled_at > now,
                            Trip.scheduled_at < cutoff,
                        )
                    )
                )
                # A VIP waiting for the owner's approval is on nobody's board.
                from services.driver_share_policy import is_waiting_vip_approval
                unclaimed = [t for t in sched_result.scalars().all()
                             if not is_waiting_vip_approval(t)]
                if not unclaimed:
                    continue

                count = len(unclaimed)

                # Get online drivers with no active trip and an FCM token
                active_statuses = ["driver_en_route", "arrived", "in_progress",
                                   "scheduled_active", "scheduled_accepted"]
                drivers_result = await db.execute(
                    sa_select(User).where(
                        and_(
                            User.role == "driver",
                            User.is_online == True,
                            User.fcm_token.isnot(None),
                        )
                    )
                )
                online_drivers = drivers_result.scalars().all()

                for driver in online_drivers:
                    # Skip drivers with an active trip
                    active_result = await db.execute(
                        sa_select(Trip).where(
                            and_(
                                Trip.driver_id == driver.id,
                                Trip.status.in_(active_statuses),
                            )
                        )
                    )
                    if active_result.scalars().first():
                        continue

                    if driver.fcm_token:
                        title = f"{count} viaje{'s' if count > 1 else ''} reservado{'s' if count > 1 else ''} disponible{'s' if count > 1 else ''}"
                        body = "Toca para ver los viajes reservados disponibles cerca de ti."
                        _send_fcm_push(
                            driver.fcm_token,
                            title=title,
                            body=body,
                            data={"type": "scheduled_rides_available", "count": str(count)},
                        )

        except Exception as e:
            logging.warning("[ScheduledNotifier] Error: %s", e)


#  SCHEDULED RIDE REMINDER LOOP (background task)
# -------------------------------------------------------

async def _scheduled_ride_reminder_loop():
    """Send timed reminders to drivers and riders who have scheduled rides.

    Reminder schedule (after a driver has accepted):
      * 1 hour before   -> driver reminder
      * 30 minutes before -> driver reminder + rider reminder
      * 15 minutes before -> driver urgent reminder

    Also cancels rides that are >5 min past scheduled time with no pickup.
    Uses an in-memory set per trip to avoid duplicate notifications.
    """
    # Track which reminders have been sent: trip_id -> set of reminder keys
    sent_reminders: dict[int, set[str]] = {}

    while True:
        await asyncio.sleep(60)
        try:
            async with SessionLocal() as db:
                now = datetime.now(timezone.utc)

                # Find trips: scheduled, driver assigned, not yet in progress
                result = await db.execute(
                    select(Trip).where(
                        and_(
                            Trip.scheduled_at.isnot(None),
                            Trip.driver_id.isnot(None),
                            # ONLY scheduled-ride statuses — "requested" and
                            # "driver_en_route" are shared with on-demand trips
                            # and must NOT be cancelled by the scheduled-ride
                            # reminder loop (was causing phantom cancellations).
                            Trip.status.in_(["scheduled", "scheduled_accepted", "scheduled_active"]),
                        )
                    )
                )
                trips = result.scalars().all()

                for trip in trips:
                    minutes_until = (trip.scheduled_at - now).total_seconds() / 60
                    trip_reminders = sent_reminders.setdefault(trip.id, set())

                    # --------------------------------------------------
                    # No-show / expired: >5 min past with no pickup
                    # --------------------------------------------------
                    if minutes_until < -5 and "no_driver_cancel" not in trip_reminders:
                        if not await _cancel_missed_reservation(db, trip, minutes_until):
                            continue
                        # Notify rider
                        try:
                            rider_r = await db.execute(
                                select(User).where(User.id == trip.rider_id)
                            )
                            rider = rider_r.scalar_one_or_none()
                            if rider and rider.fcm_token:
                                _send_fcm_push(
                                    token=rider.fcm_token,
                                    title="Reserva cancelada",
                                    body="No encontramos un conductor para tu viaje reservado. Puedes pedir un viaje nuevo.",
                                    title_en="Scheduled ride cancelled",
                                    body_en="We could not find a driver for your scheduled ride. Please try requesting a new ride.",
                                    locale=rider.locale,
                                    data={"type": "scheduled_canceled", "trip_id": str(trip.id)},
                                )
                        except Exception as _fcm_err:
                            logging.warning("[Reminder] FCM rider cancel notify failed for trip %d: %s", trip.id, _fcm_err)
                        # Update Firestore
                        if _HAS_FIRESTORE:
                            try:
                                # Canonical spelling, two Ls — the same one the
                                # sync_scheduled_ride call below already uses and the
                                # one every client string-compares against.
                                # firestore_sync normalises the one-L form, but the
                                # caller should not be relying on that.
                                firestore_sync.sync_trip_status(trip.id, "cancelled")
                                firestore_sync.sync_scheduled_ride(
                                    trip_id=trip.id, rider_id=trip.rider_id,
                                    status="cancelled",
                                )
                            except Exception:
                                pass
                        trip_reminders.add("no_driver_cancel")
                        continue

                    # --------------------------------------------------
                    # Fetch driver for push notifications
                    # --------------------------------------------------
                    driver_r = await db.execute(
                        select(User).where(User.id == trip.driver_id)
                    )
                    driver = driver_r.scalar_one_or_none()
                    if not driver or not driver.fcm_token:
                        continue

                    driver_name = (driver.first_name or "").strip() or "Conductor"
                    pickup = trip.pickup_address or "punto de recogida"
                    # Where it goes, when that is an airport (2026-11-16).
                    from services.airports import parse_label as _airport_label
                    _dest = trip.dropoff_address if _airport_label(trip.dropoff_address) else None

                    # --------------------------------------------------
                    # 1-hour reminder (driver only)
                    # --------------------------------------------------
                    if (55 <= minutes_until <= 65 and "1h" not in trip_reminders
                            and driver.is_online):
                        _send_fcm_push(
                            token=driver.fcm_token,
                            title="Viaje reservado en 1 hora",
                            body=(f"{driver_name}, tienes un viaje programado en aproximadamente 1 hora. "
                                  f"Recogida: {pickup}." + (f" Va a {_dest}." if _dest else "")),
                            title_en="Reserved ride in 1 hour",
                            body_en=(f"{driver_name}, you have a scheduled ride in about 1 hour. "
                                     f"Pickup: {pickup}." + (f" Going to {_dest}." if _dest else "")),
                            locale=user_lang(driver),
                            data={"type": "scheduled_reminder", "trip_id": str(trip.id), "reminder": "1h"},
                        )
                        trip_reminders.add("1h")
                        logging.info("[Reminder] 1h reminder sent to driver %d for trip %d", driver.id, trip.id)

                    # --------------------------------------------------
                    # 30-minute reminder + LOCKOUT (driver + rider)
                    # --------------------------------------------------
                    if 25 <= minutes_until <= 35 and "30m" not in trip_reminders:
                        # Transition to scheduled_active (lockout: no more offers)
                        if (trip.status == "scheduled_accepted"
                                and not await _lock_out_reserved_driver(db, trip, driver.id)):
                            continue
                        _send_fcm_push(
                            token=driver.fcm_token,
                            title="Tu viaje comienza en 30 minutos",
                            body=f"{driver_name}, tu viaje reservado comienza en 30 minutos. Ya no recibirás nuevos viajes hasta completar este.",
                            title_en="Your ride starts in 30 minutes",
                            body_en=f"{driver_name}, your reserved ride starts in 30 minutes. You will not get new rides until it is done.",
                            locale=user_lang(driver),
                            data={"type": "scheduled_lockout", "trip_id": str(trip.id), "reminder": "30m"},
                        )
                        trip_reminders.add("30m")
                        logging.info("[Reminder] 30m reminder sent to driver %d for trip %d", driver.id, trip.id)

                    # Rider 30-minute reminder
                    if 25 <= minutes_until <= 35 and "rider_30m" not in trip_reminders:
                        try:
                            rider_r = await db.execute(
                                select(User).where(User.id == trip.rider_id)
                            )
                            rider = rider_r.scalar_one_or_none()
                            if rider and rider.fcm_token:
                                rider_name = (rider.first_name or "").strip() or "Rider"
                                _send_fcm_push(
                                    token=rider.fcm_token,
                                    title="Tu viaje reservado empieza pronto",
                                    body=f"{rider_name}, tu viaje empieza en 30 minutos. Ya tienes conductor asignado.",
                                    title_en="Your scheduled ride starts soon",
                                    body_en=f"{rider_name}, your ride starts in 30 minutes. Your driver is assigned.",
                                    data={"type": "scheduled_reminder", "trip_id": str(trip.id), "reminder": "rider_30m"},
                                )
                                trip_reminders.add("rider_30m")
                                logging.info("[Reminder] 30m rider reminder sent to rider %d for trip %d", rider.id, trip.id)
                        except Exception as _fcm_err:
                            logging.warning("[Reminder] FCM rider 30m notify failed for trip %d: %s", trip.id, _fcm_err)

                    # --------------------------------------------------
                    # 15-minute reminder (driver + rider)
                    # --------------------------------------------------
                    if 10 <= minutes_until <= 18 and "15m" not in trip_reminders:
                        _send_fcm_push(
                            token=driver.fcm_token,
                            title="Ve al punto de recogida",
                            body=f"{driver_name}, tu viaje reservado empieza en 15 minutos. Ve a {pickup} para llegar a tiempo.",
                            title_en="Head to the pickup point now",
                            body_en=f"{driver_name}, your scheduled ride starts in 15 minutes. Head to {pickup} now to arrive on time.",
                            locale=user_lang(driver),
                            data={"type": "scheduled_reminder", "trip_id": str(trip.id), "reminder": "15m"},
                        )
                        trip_reminders.add("15m")
                        logging.info("[Reminder] 15m urgent reminder sent to driver %d for trip %d", driver.id, trip.id)

                    # Rider 15-minute reminder — opens tracking screen
                    if 10 <= minutes_until <= 18 and "rider_15m" not in trip_reminders:
                        try:
                            rider_r2 = await db.execute(
                                select(User).where(User.id == trip.rider_id)
                            )
                            rider2 = rider_r2.scalar_one_or_none()
                            if rider2 and rider2.fcm_token:
                                rider_name2 = (rider2.first_name or "").strip() or "Rider"
                                _send_fcm_push(
                                    token=rider2.fcm_token,
                                    title="Tu viaje empieza en 15 minutos",
                                    body=f"{rider_name2}, tu conductor {driver_name} va en camino. Tu viaje reservado empieza en 15 minutos.",
                                    title_en="Your ride starts in 15 minutes",
                                    body_en=f"{rider_name2}, your driver {driver_name} is on the way. Your scheduled ride starts in 15 minutes.",
                                    data={
                                        "type": "scheduled_trip_starting",
                                        "trip_id": str(trip.id),
                                        "driver_id": str(trip.driver_id),
                                        "driver_name": driver_name,
                                        "pickup_address": pickup,
                                        "reminder": "rider_15m",
                                    },
                                )
                                trip_reminders.add("rider_15m")
                                logging.info("[Reminder] 15m rider reminder sent to rider %d for trip %d", rider2.id, trip.id)
                        except Exception as _fcm_err:
                            logging.warning("[Reminder] FCM rider 15m notify failed for trip %d: %s", trip.id, _fcm_err)

                # --------------------------------------------------
                # RIDER ADVANCE NOTIFICATIONS — scheduled trips with
                # NO driver assigned yet. Nudge the rider at 2h / 1h /
                # 30min windows so they aren't surprised by a late
                # failure to match.
                # --------------------------------------------------
                try:
                    no_driver_result = await db.execute(
                        select(Trip).where(
                            and_(
                                Trip.scheduled_at.isnot(None),
                                Trip.driver_id.is_(None),
                                Trip.status.in_(["scheduled", "requested"]),
                                Trip.scheduled_at > now,
                            )
                        )
                    )
                    no_driver_trips = no_driver_result.scalars().all()
                except Exception as _adv_q_err:
                    logging.warning("[ScheduledAdvance] query error: %s", _adv_q_err)
                    no_driver_trips = []

                for adv_trip in no_driver_trips:
                    adv_minutes = (adv_trip.scheduled_at - now).total_seconds() / 60
                    adv_reminders = sent_reminders.setdefault(adv_trip.id, set())

                    # Skip if outside any relevant window
                    if not (
                        (110 <= adv_minutes <= 130 and "rider_2h" not in adv_reminders)
                        or (50 <= adv_minutes <= 70 and "rider_1h" not in adv_reminders)
                        or (20 <= adv_minutes <= 40 and "rider_30min" not in adv_reminders)
                    ):
                        continue

                    # Fetch rider
                    try:
                        adv_rider_r = await db.execute(
                            select(User).where(User.id == adv_trip.rider_id)
                        )
                        adv_rider = adv_rider_r.scalar_one_or_none()
                    except Exception as _rf:
                        logging.warning("[ScheduledAdvance] rider fetch failed trip=%d: %s", adv_trip.id, _rf)
                        continue
                    if not adv_rider or not adv_rider.fcm_token:
                        continue

                    # 2-hour advance notification
                    if 110 <= adv_minutes <= 130 and "rider_2h" not in adv_reminders:
                        try:
                            _send_fcm_push(
                                token=adv_rider.fcm_token,
                                title="Buscando conductor / Searching for driver",
                                body=(
                                    "Seguimos buscando un conductor para tu viaje reservado. "
                                    "Still looking for a driver for your scheduled ride."
                                ),
                                data={
                                    "type": "scheduled_searching",
                                    "trip_id": str(adv_trip.id),
                                    "window": "2h",
                                },
                            )
                            adv_reminders.add("rider_2h")
                            logging.info("[ScheduledAdvance] 2h trip=%d", adv_trip.id)
                        except Exception as _fe:
                            logging.warning("[ScheduledAdvance] 2h FCM failed trip=%d: %s", adv_trip.id, _fe)

                    # 1-hour advance notification
                    if 50 <= adv_minutes <= 70 and "rider_1h" not in adv_reminders:
                        try:
                            _send_fcm_push(
                                token=adv_rider.fcm_token,
                                title="Aún buscando conductor / Still searching",
                                body=(
                                    "Aún buscando conductor — si no encontramos te avisaremos. "
                                    "Still searching — we'll let you know if we can't find one."
                                ),
                                data={
                                    "type": "scheduled_searching",
                                    "trip_id": str(adv_trip.id),
                                    "window": "1h",
                                },
                            )
                            adv_reminders.add("rider_1h")
                            logging.info("[ScheduledAdvance] 1h trip=%d", adv_trip.id)
                        except Exception as _fe:
                            logging.warning("[ScheduledAdvance] 1h FCM failed trip=%d: %s", adv_trip.id, _fe)

                    # 30-minute advance notification (HIGH priority prompt)
                    if 20 <= adv_minutes <= 40 and "rider_30min" not in adv_reminders:
                        try:
                            _send_fcm_push(
                                token=adv_rider.fcm_token,
                                title="Sin conductor / No driver found",
                                body=(
                                    "No hemos encontrado conductor. ¿Quieres intentar de nuevo? "
                                    "We couldn't find a driver. Want to try again?"
                                ),
                                data={
                                    "type": "scheduled_no_driver_prompt",
                                    "trip_id": str(adv_trip.id),
                                    "action": "reschedule_or_immediate",
                                },
                                is_offer=True,
                            )
                            adv_reminders.add("rider_30min")
                            logging.info("[ScheduledAdvance] 30min trip=%d", adv_trip.id)
                        except Exception as _fe:
                            logging.warning("[ScheduledAdvance] 30min FCM failed trip=%d: %s", adv_trip.id, _fe)

                # ---- Memory cleanup ----
                # Remove entries for trips no longer in the active batch
                active_ids = {t.id for t in trips} | {t.id for t in no_driver_trips}
                for tid in list(sent_reminders.keys()):
                    if tid not in active_ids:
                        sent_reminders.pop(tid, None)

        except Exception as e:
            logging.error("[Reminder] Scheduled ride reminder loop error: %s", e)


# -------------------------------------------------------
#  DRIVER REFERRAL EXPIRY (background task, every 6h)
# -------------------------------------------------------

async def _driver_referral_expiry_loop():
    """Every 12 hours, flip pending DriverReferral rows whose 60-day
    window has elapsed to status='expired'. Pure cleanup — no money
    movement, no notifications. Safe to run concurrently with the trip
    completion hook (each row is independent)."""
    # Brief warmup so we don't compete with boot-time DB activity.
    await asyncio.sleep(180)
    while True:
        try:
            from routers.driver_referrals import expire_stale_driver_referrals
            async with SessionLocal() as db:
                n = await expire_stale_driver_referrals(db)
                if n:
                    logging.info(
                        "[driver_referrals] expired %d stale referral(s)", n
                    )
        except Exception as e:
            logging.warning(
                "[driver_referrals] expiry loop error: %s", e
            )
        await asyncio.sleep(12 * 60 * 60)  # 12 hours (was 6h) — reduced for NullPool/PgBouncer efficiency


# -------------------------------------------------------
#  NIGHTLY MONEY RECONCILIATION (background task)
# -------------------------------------------------------

async def _nightly_reconcile_loop():
    """Once every 24 hours, reconcile each driver's pending_balance against
    the ground-truth computed from payable trips.driver_earnings and cashouts.

    Reports drift but NEVER auto-fixes — a human must review because the
    root cause could be refund clawback bugs, not a simple ledger drift.
    If drift is significant (>= 3 drivers OR > $50 total), an admin_alerts
    doc is written to Firestore.
    """
    # Warmup — let the server finish booting before hammering the DB
    await asyncio.sleep(300)
    while True:
        try:
            async with SessionLocal() as db:
                # Single roundtrip: LEFT JOIN trips + cashouts per driver
                sql = text(
                    """
                    SELECT
                        u.id AS driver_id,
                        u.first_name,
                        u.last_name,
                        COALESCE(u.pending_balance, 0.0) AS ledger,
                        COALESCE(t.earned, 0.0) AS earned,
                        COALESCE(c.paid, 0.0) AS paid,
                        COALESCE(t.trip_count, 0) AS trip_count,
                        COALESCE(c.cashout_count, 0) AS cashout_count
                    FROM users u
                    LEFT JOIN (
                        SELECT driver_id,
                               SUM(COALESCE(driver_earnings, 0.0)) AS earned,
                               COUNT(*) AS trip_count
                          FROM trips
                         WHERE driver_id IS NOT NULL
                           AND payout_excluded IS NOT TRUE
                           AND (
                               status = 'completed'
                               OR (status = 'cancelled'
                                   AND driver_earnings IS NOT NULL
                                   AND driver_earnings > 0)
                           )
                         GROUP BY driver_id
                    ) t ON t.driver_id = u.id
                    LEFT JOIN (
                        SELECT user_id,
                               SUM(COALESCE(amount, 0.0)) AS paid,
                               COUNT(*) AS cashout_count
                          FROM cashouts
                         WHERE status != 'failed'
                         GROUP BY user_id
                    ) c ON c.user_id = u.id
                    WHERE u.role = 'driver'
                    """
                )
                rows = (await db.execute(sql)).all()

                checked = 0
                drifted: list[dict] = []
                total_abs_drift = 0.0

                for row in rows:
                    trip_count = int(row.trip_count or 0)
                    cashout_count = int(row.cashout_count or 0)
                    # Skip brand new signups with zero activity
                    if trip_count == 0 and cashout_count == 0:
                        continue

                    checked += 1
                    ledger = float(row.ledger or 0.0)
                    earned = float(row.earned or 0.0)
                    paid = float(row.paid or 0.0)
                    expected = round(earned - paid, 2)
                    drift = round(ledger - expected, 2)

                    if abs(drift) > 0.01:
                        first = (row.first_name or "").strip()
                        last = (row.last_name or "").strip()
                        logging.warning(
                            "[Reconcile] driver=%s name=%s %s ledger=%.2f expected=%.2f drift=%.2f",
                            row.driver_id, first, last, ledger, expected, drift,
                        )
                        drifted.append({
                            "driver_id": int(row.driver_id),
                            "name": f"{first} {last}".strip(),
                            "ledger": ledger,
                            "expected": expected,
                            "drift": drift,
                        })
                        total_abs_drift += abs(drift)

                total_abs_drift = round(total_abs_drift, 2)
                logging.info(
                    "[Reconcile] nightly pass complete - checked=%d drifted=%d total_drift=$%.2f",
                    checked, len(drifted), total_abs_drift,
                )

                # Raise Firestore alert if significant
                if _HAS_FIRESTORE and (len(drifted) >= 3 or total_abs_drift > 50.0):
                    try:
                        alert_id = f"money_reconciliation_{int(datetime.now(timezone.utc).timestamp())}"
                        firestore_sync._db.collection("admin_alerts").document(alert_id).set({
                            "severity": "high",
                            "type": "money_reconciliation",
                            "created_at": datetime.now(timezone.utc).isoformat(),
                            "checked": checked,
                            "drifted_count": len(drifted),
                            "total_abs_drift": total_abs_drift,
                            "drivers": drifted,
                        })
                        logging.warning(
                            "[Reconcile] Firestore admin_alert raised: %s (drifted=%d total=$%.2f)",
                            alert_id, len(drifted), total_abs_drift,
                        )
                    except Exception as _fs_err:
                        logging.error(
                            "[Reconcile] Failed to write Firestore admin_alert: %s", _fs_err,
                        )

        except Exception as e:
            logging.error("[Reconcile] Nightly reconcile loop error: %s", e)

        # 24 hour interval
        await asyncio.sleep(86400)


def _firestore_ping() -> None:
    """One write to the Firestore ping document. Raises if Firestore is down."""
    import firestore_sync as _fs
    _fs._db.collection("_ping").document("watchdog").set(
        {"ts": datetime.now(timezone.utc).isoformat()}, merge=True
    )


def _firestore_force_reconnect() -> None:
    """Ask firestore_sync for a genuine re-initialisation.

    Written against the CONTRACT, not against a particular signature: whether
    the repair is reconnect(), _ensure_init(force=True) or the plain no-op
    _ensure_init(), the caller cannot tell from the return value whether
    anything was actually fixed. The ping afterwards is what decides.
    """
    import firestore_sync as _fs
    reconnect = getattr(_fs, "reconnect", None)
    if callable(reconnect):
        reconnect()
        return
    try:
        _fs._ensure_init(force=True)
    except TypeError:
        # Older signature without the force flag.
        _fs._ensure_init()


async def _connection_watchdog():
    """Monitors DB + Firebase every 30 s and auto-reconnects on failure."""
    await asyncio.sleep(15)  # Give server time to fully start
    while True:
        try:
            # ── DB health check ──────────────────────────
            try:
                async with SessionLocal() as _db:
                    await _db.execute(text("SELECT 1"))
                _watchdog_stats["db_failures"] = 0
            except Exception as _e:
                _watchdog_stats["db_failures"] += 1
                logging.error("[Watchdog] DB unreachable (fail #%d): %s",
                              _watchdog_stats["db_failures"], _e)
                if _watchdog_stats["db_failures"] >= 2:
                    try:
                        await engine.dispose()
                        async with engine.begin() as _conn:
                            await _conn.execute(text("SELECT 1"))
                        _watchdog_stats["db_reconnects"] += 1
                        _watchdog_stats["db_failures"] = 0
                        logging.info("[Watchdog] ✅ DB reconnected (total: %d)",
                                     _watchdog_stats["db_reconnects"])
                    except Exception as _re:
                        logging.error("[Watchdog] ❌ DB reconnect failed: %s", _re)

            # ── Firebase health check ────────────────────
            if _HAS_FIRESTORE:
                try:
                    _firestore_ping()
                    _watchdog_stats["firebase_failures"] = 0
                except Exception as _e:
                    _watchdog_stats["firebase_failures"] += 1
                    logging.error("[Watchdog] Firebase unreachable (fail #%d): %s",
                                  _watchdog_stats["firebase_failures"], _e)
                    if _watchdog_stats["firebase_failures"] >= 2:
                        # Only the ping proves anything. The old code called
                        # _ensure_init(), which returns immediately once the
                        # client exists, then logged "✅ Firebase reconnected"
                        # and cleared the failure counter — so a real outage
                        # repaired nothing, reported success every 30s, and
                        # never counted a single failure again.
                        try:
                            _firestore_force_reconnect()
                            _firestore_ping()
                        except Exception as _re:
                            logging.error("[Watchdog] ❌ Firebase reconnect failed: %s", _re)
                        else:
                            _watchdog_stats["firebase_reconnects"] += 1
                            _watchdog_stats["firebase_failures"] = 0
                            logging.info("[Watchdog] ✅ Firebase reconnected (verified by ping)")
        except Exception as _outer:
            logging.error("[Watchdog] Unexpected error: %s", _outer)

        await asyncio.sleep(30)
# ── Stripe Webhooks ──
# Handled solely by routers/webhooks.py, registered above. There used to be a
# second router here declaring the same POST /webhooks/stripe path: FastAPI
# keeps the first route registered for a path and silently ignores later ones,
# so that module never ran a single event. Two copies of the payment-event
# logic meant a fix landing in the wrong one would do nothing, with no error
# to show for it. The duplicate module has been deleted — do not add another
# router on this path.
# -------------------------------------------------------
#  SERVER STARTUP (if run directly)
# -------------------------------------------------------

if __name__ == "__main__":
    import uvicorn
    logging.info("=" * 60)
    logging.info("CRUISE BACKEND SERVER")
    logging.info("=" * 60)
    logging.info("Started at: %s", datetime.now().strftime('%Y-%m-%d %H:%M:%S'))
    logging.info("Server URL: http://0.0.0.0:8000")
    logging.info("Socket.io:  ws://0.0.0.0:8000/socket.io")
    logging.info("=" * 60)

    uvicorn.run(
        socket_app,
        host="0.0.0.0",
        port=8000,
        log_level="info",
        access_log=True,
        timeout_keep_alive=75,
        limit_concurrency=2000,
        workers=1,
    )
