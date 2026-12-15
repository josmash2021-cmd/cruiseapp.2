"""System administration endpoints — health, metrics, API key rotation."""

import asyncio
import os
import time
import logging
from datetime import datetime, timezone
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Header, Request
from pydantic import BaseModel, Field

from utils.security import _verify_api_key, _require_admin, _require_dispatch_auth, _security_audit_log
from models.database import get_db, SessionLocal, AppConfig
from services.query_cache import stats as cache_stats
from middleware.rate_limit import rate_limiter

logger = logging.getLogger(__name__)
router = APIRouter()


# ═══════════════════════════════════════════════════════════════════════
#  Health Check (Deep)
# ═══════════════════════════════════════════════════════════════════════

class HealthResponse(BaseModel):
    status: str
    version: str = "2.0"
    timestamp: str
    checks: dict


# ── Hardening notes for GET /health ───────────────────────────────────
#
# This endpoint is UNAUTHENTICATED and is listed in main.py's _HOT_PATHS,
# which means it bypasses BOTH rate limiters. Anyone who knows the URL can
# loop it. Three consequences had to be closed off:
#
# 1. It blocked the event loop. _check_stripe() and _check_twilio() call
#    SYNCHRONOUS network clients (stripe.Balance.retrieve(),
#    client.api.accounts(sid).fetch()) from inside `async def`, pinning the
#    single uvicorn worker for the full round trip. They now run in a thread
#    with a hard timeout.
# 2. It amplified. One request in became five third-party requests out, on an
#    unthrottled path, burning Stripe/Twilio quota. Results are now cached, so
#    a flood costs at most one dependency sweep per _HEALTH_CACHE_TTL.
# 3. It leaked. Raw exception strings from SQLAlchemy/asyncpg routinely carry
#    host, port, database name and username. The public body now carries only
#    {"ok": bool} per dependency; detail goes to the server log.
#
# Railway's healthcheckPath is /ping (railway.toml), NOT /health, so this
# endpoint is not load-bearing for deploys. The response SHAPE is unchanged
# because something external may be scraping it, and no auth was added for
# the same reason - main.py's /health/full remains the API-key-gated place
# to get detail.
_HEALTH_CACHE_TTL = 30.0   # seconds; dependency results reused this long
_DEP_TIMEOUT = 2.0         # seconds; per-dependency ceiling

_health_cache: Optional[dict] = None
_health_cache_at: float = 0.0
_health_lock = asyncio.Lock()


def _public_checks(checks: dict) -> dict:
    """Strip internal detail from dependency results.

    Any entry carrying an "ok" flag is reduced to exactly {"ok": bool}, which
    drops "error" (raw exception text: DSNs, credentials, hostnames) and
    "project_id". Entries without an "ok" key - cache, rate_limiter - are
    pure counters and pass through so the response shape is preserved.
    """
    public: dict = {}
    for name, result in checks.items():
        if isinstance(result, dict) and "ok" in result:
            public[name] = {"ok": bool(result.get("ok"))}
        else:
            public[name] = result
    return public


def _log_check_failures(checks: dict) -> None:
    """Log dependency failure detail server-side (once per cache refresh)."""
    for name, result in checks.items():
        if isinstance(result, dict) and result.get("ok") is False:
            logger.warning(
                "[Health] dependency %s unhealthy: %s",
                name, str(result.get("error", "unknown"))[:200],
            )


async def _dependency_checks() -> dict:
    """Return dependency results, cached for _HEALTH_CACHE_TTL seconds.

    Single-flight: concurrent callers arriving on a cold cache wait on the
    lock and reuse one sweep rather than each firing their own.
    """
    global _health_cache, _health_cache_at

    now = time.monotonic()
    cached = _health_cache
    if cached is not None and (now - _health_cache_at) < _HEALTH_CACHE_TTL:
        return cached

    async with _health_lock:
        # Re-check: another caller may have refreshed while we waited.
        now = time.monotonic()
        if _health_cache is not None and (now - _health_cache_at) < _HEALTH_CACHE_TTL:
            return _health_cache

        names = ("database", "redis", "stripe", "twilio", "fcm")
        results = await asyncio.gather(
            _check_database(),
            _check_redis(),
            _check_stripe(),
            _check_twilio(),
            _check_fcm(),
            return_exceptions=True,
        )
        checks: dict = {}
        for name, result in zip(names, results):
            if isinstance(result, BaseException):
                checks[name] = {"ok": False, "error": f"{type(result).__name__}: {result}"}
            else:
                checks[name] = result

        _health_cache = checks
        _health_cache_at = time.monotonic()
        _log_check_failures(checks)
        return checks


@router.get("/health", response_model=HealthResponse)
async def health_check(request: Request):
    """Deep health check with external service connectivity."""
    # copy(): the cached dict is shared, so the live counters below must not
    # be written into it.
    checks = dict(await _dependency_checks())
    checks["cache"] = cache_stats()
    checks["rate_limiter"] = rate_limiter.get_stats()

    # Overall status: degraded if any critical check fails
    critical = ["database"]
    failed_critical = [c for c in critical if not checks[c].get("ok", False)]

    status = "degraded" if failed_critical else "ok"

    return HealthResponse(
        status=status,
        timestamp=datetime.now(timezone.utc).isoformat(),
        checks=_public_checks(checks),
    )


async def _check_database() -> dict:
    """Check database connectivity.

    Detail in the returned dict is for server-side logging only - the public
    response is sanitised by _public_checks().
    """
    try:
        async with asyncio.timeout(_DEP_TIMEOUT):
            async with SessionLocal() as db:
                from sqlalchemy import text
                result = await db.execute(text("SELECT 1"))
                row = result.fetchone()
                if row:
                    return {"ok": True}
                return {"ok": False, "error": "No row returned"}
    except asyncio.TimeoutError:
        return {"ok": False, "error": f"timeout after {_DEP_TIMEOUT}s"}
    except Exception as e:
        return {"ok": False, "error": str(e)}


async def _check_redis() -> dict:
    """Check Redis connectivity."""
    try:
        from services.redis_cache import _get_redis
        async with asyncio.timeout(_DEP_TIMEOUT):
            redis = await _get_redis()
            if redis is None:
                return {"ok": False, "error": "Redis not configured or unavailable"}
            await redis.ping()
        return {"ok": True}
    except asyncio.TimeoutError:
        return {"ok": False, "error": f"timeout after {_DEP_TIMEOUT}s"}
    except Exception as e:
        return {"ok": False, "error": str(e)}


async def _check_stripe() -> dict:
    """Check Stripe API connectivity.

    stripe-python is a SYNCHRONOUS client. Called directly from `async def`
    it blocks the single uvicorn worker for the whole round trip, so an
    unauthenticated /health flood could stall all trip traffic. Run it in a
    worker thread with a hard timeout instead.

    Caveat: a thread cannot be cancelled, so on timeout the call keeps
    running in the executor until the socket returns. The result is
    discarded. Bounded by the /health cache, that is at most one stray
    thread per _HEALTH_CACHE_TTL, not one per request.
    """
    api_key = os.getenv("STRIPE_SECRET_KEY", "")
    if not api_key:
        return {"ok": False, "error": "No API key"}

    def _probe() -> None:
        import stripe
        stripe.api_key = api_key
        # Lightweight check: retrieve balance (fast, no objects created)
        stripe.Balance.retrieve()

    try:
        await asyncio.wait_for(asyncio.to_thread(_probe), timeout=_DEP_TIMEOUT)
        return {"ok": True}
    except asyncio.TimeoutError:
        return {"ok": False, "error": f"timeout after {_DEP_TIMEOUT}s"}
    except Exception as e:
        return {"ok": False, "error": str(e)}


async def _check_twilio() -> dict:
    """Check Twilio API connectivity.

    Same blocking-client problem as Stripe - see _check_stripe().
    """
    sid = os.getenv("TWILIO_ACCOUNT_SID", "")
    token = os.getenv("TWILIO_AUTH_TOKEN", "")
    if not sid or not token:
        return {"ok": False, "error": "No credentials"}

    def _probe() -> None:
        from twilio.rest import Client
        # Twilio's HTTP client logs full request/response headers at DEBUG.
        # On a public, unthrottled endpoint that dumps auth-adjacent headers
        # into the logs at request rate. Scoped to Twilio's own logger only.
        logging.getLogger("twilio.http_client").setLevel(logging.WARNING)
        client = Client(sid, token)
        # Lightweight: fetch account info
        client.api.accounts(sid).fetch()

    try:
        await asyncio.wait_for(asyncio.to_thread(_probe), timeout=_DEP_TIMEOUT)
        return {"ok": True}
    except asyncio.TimeoutError:
        return {"ok": False, "error": f"timeout after {_DEP_TIMEOUT}s"}
    except Exception as e:
        return {"ok": False, "error": str(e)}


async def _check_fcm() -> dict:
    """Check Firebase/FCM deliverability.

    This used to assert only that `firebase_admin._apps` was non-empty - that
    an app OBJECT exists. services/fcm_service.py gates real sends behind its
    own flag, so /health could report {"fcm": {"ok": true}} while every ride
    offer was being dropped with no log: a health check that stays green
    during the exact outage it exists to detect.

    fcm_enabled() reports whether pushes will actually be delivered, so we
    consult it as well. It is imported lazily and run off the event loop -
    when Firebase is down it may attempt a (throttled) real init, which is
    not work we want inline on an unauthenticated endpoint.
    """
    def _probe() -> dict:
        import firebase_admin
        # fcm_enabled() FIRST, before looking at _apps.
        #
        # Firebase initialises lazily: in a container that has not served a
        # trip yet nothing has created the default app, so an _apps check up
        # front returned "not initialized" and left early — skipping the one
        # call that knows how to initialise it. The result was a check that
        # went red on every fresh deploy and could not tell "no push has been
        # needed yet" apart from "pushes are broken", which is the exact
        # question it exists to answer. It also explained the silence in the
        # logs: fcm_service never ran, so it never reported why.
        try:
            from services.fcm_service import fcm_enabled
            sends_enabled = fcm_enabled()
        except Exception as e:
            return {"ok": False, "error": f"fcm_enabled() probe failed: {e}"}

        if not firebase_admin._apps:
            return {"ok": False, "error": "FCM not initialized"}
        app = firebase_admin.get_app()

        if not sends_enabled:
            return {
                "ok": False,
                "error": "Firebase app exists but fcm_service reports sends disabled",
                "project_id": app.project_id,
            }
        return {"ok": True, "project_id": app.project_id}

    try:
        return await asyncio.wait_for(asyncio.to_thread(_probe), timeout=_DEP_TIMEOUT)
    except asyncio.TimeoutError:
        return {"ok": False, "error": f"timeout after {_DEP_TIMEOUT}s"}
    except Exception as e:
        return {"ok": False, "error": str(e)}


# ═══════════════════════════════════════════════════════════════════════
#  API Key Rotation
# ═══════════════════════════════════════════════════════════════════════

class RotateKeyRequest(BaseModel):
    key_type: str  # "api_key", "hmac_secret", "jwt_secret", "dispatch_api_key"
    new_value: Optional[str] = None  # If None, auto-generate


class RotateKeyResponse(BaseModel):
    key_type: str
    rotated_at: str
    preview: str  # First 8 chars + ... for verification


@router.post("/admin/rotate-key", response_model=RotateKeyResponse)
async def rotate_api_key(
    req: RotateKeyRequest,
    request: Request,
    admin=Depends(_require_admin),
    x_api_key: str = Header(..., alias="X-API-Key"),
):
    """Rotate an API key or secret.
    
    Requires admin authentication. The new key is stored in the database
    (AppConfig table) and takes effect immediately without restart.
    """
    valid_types = {"api_key", "hmac_secret", "jwt_secret", "dispatch_api_key"}
    if req.key_type not in valid_types:
        raise HTTPException(400, f"Invalid key_type. Must be one of: {valid_types}")
    
    # Generate new value if not provided
    new_value = req.new_value
    if not new_value:
        import secrets
        new_value = secrets.token_urlsafe(48)
    
    # Store in AppConfig for persistence
    async with SessionLocal() as db:
        from sqlalchemy import select
        stmt = select(AppConfig).where(AppConfig.key == f"rotated_{req.key_type}")
        result = await db.execute(stmt)
        existing = result.scalar_one_or_none()
        
        if existing:
            existing.value = new_value
            existing.updated_at = datetime.now(timezone.utc)
        else:
            db.add(AppConfig(
                key=f"rotated_{req.key_type}",
                value=new_value,
                description=f"Rotated {req.key_type}",
            ))
        await db.commit()
    
    # Update in-memory cache
    os.environ[req.key_type.upper()] = new_value
    
    # Audit log
    _security_audit_log(
        event="api_key_rotated",
        ip=request.client.host if request.client else "unknown",
        user_id=admin.id if hasattr(admin, "id") else None,
        details={"key_type": req.key_type},
    )
    
    logger.warning("API key rotated: %s by admin", req.key_type)
    
    return RotateKeyResponse(
        key_type=req.key_type,
        rotated_at=datetime.now(timezone.utc).isoformat(),
        preview=new_value[:8] + "...",
    )


# ═══════════════════════════════════════════════════════════════════════
#  System Metrics
# ═══════════════════════════════════════════════════════════════════════

@router.get("/admin/metrics")
async def system_metrics(admin=Depends(_require_admin)):
    """Return system metrics for monitoring dashboards."""
    return {
        "cache": cache_stats(),
        "rate_limiter": rate_limiter.get_stats(),
        "timestamp": datetime.now(timezone.utc).isoformat(),
    }


# ═══════════════════════════════════════════════════════════════════════
#  Force-update switch — dispatch flips it, the app checks it at boot
#  (2026-10-10, user spec: a panel button sends users to the store;
#  v2 same day: min build per platform so users who ALREADY updated walk
#  straight in, and a socket broadcast flips live apps in real time;
#  v3 2026-10-11: PER-ROLE switches — drivers and riders gate separately,
#  spec "también debe salir un botón para pasajero")
# ═══════════════════════════════════════════════════════════════════════

_FORCE_UPDATE_KEY = "force_update_required"  # legacy global: everyone
_FORCE_UPDATE_ROLE_KEYS = {
    "driver": "force_update_required_driver",
    "rider": "force_update_required_rider",
}
_MAINTENANCE_KEY = "maintenance_mode"  # 2026-10-11: dispatch kill page
_MIN_BUILD_KEYS = {
    "ios": "force_update_min_build_ios",
    "android": "force_update_min_build_android",
}
_STORE_URLS = {
    "ios": "https://apps.apple.com/app/id6760517086",
    "android": "https://play.google.com/store/apps/details?id=com.cruiseinride.app",
}


async def _read_app_update_state(db) -> dict:
    """Raw + effective gate state. Raises on DB error; callers decide their
    failure mode (public endpoint fails OPEN, admin fails LOUD)."""
    from sqlalchemy import select

    keys = [_FORCE_UPDATE_KEY, *_FORCE_UPDATE_ROLE_KEYS.values(),
            _MAINTENANCE_KEY, *_MIN_BUILD_KEYS.values()]
    r = await db.execute(
        select(AppConfig.key, AppConfig.value).where(AppConfig.key.in_(keys)))
    rows = {k: v for k, v in r.all()}

    def _on(key: str) -> bool:
        return (rows.get(key) or "").strip() == "1"

    def _min_build(platform: str) -> int:
        try:
            return int((rows.get(_MIN_BUILD_KEYS[platform]) or "0").strip())
        except ValueError:
            return 0

    legacy = _on(_FORCE_UPDATE_KEY)
    return {
        # Legacy global switch still gates everyone until the panel clears
        # it by writing the per-role keys.
        "all": legacy,
        "driver": legacy or _on(_FORCE_UPDATE_ROLE_KEYS["driver"]),
        "rider": legacy or _on(_FORCE_UPDATE_ROLE_KEYS["rider"]),
        "maintenance": _on(_MAINTENANCE_KEY),
        "mins": {p: _min_build(p) for p in _MIN_BUILD_KEYS},
    }


@router.get("/app-update-status", dependencies=[Depends(_verify_api_key)])
async def app_update_status(platform: str = "", build: int = 0,
                            role: str = "", db=Depends(get_db)):
    """Boot gate for the app: update_required=true means the store page is
    the only screen the user gets.

    Fail-open BY DESIGN: a DB hiccup answers update_required=false rather
    than locking every user out of the app over our own outage.

    Version-aware: a client on build >= the required minimum is NOT gated
    (the user who already updated must not loop back to the store page).
    build=0 (clients too old to report it) and min_build=0 (never set from
    the panel) both fall back to the plain switch: enabled = everyone gated.

    Role-aware (v3): the driver switch gates drivers, the rider switch
    gates riders; a client whose role is unknown (logged out) is gated when
    EITHER switch is on — dispatch is forcing that build out of service.
    """
    required = False
    maintenance = False
    try:
        state = await _read_app_update_state(db)
        maintenance = state["maintenance"]
        r = (role or "").lower()
        if r == "driver":
            enabled = state["driver"]
        elif r == "rider":
            enabled = state["rider"]
        else:
            enabled = state["driver"] or state["rider"]
        min_build = state["mins"].get((platform or "").lower(), 0)
        required = enabled and (
            min_build <= 0 or build <= 0 or build < min_build)
    except Exception as e:
        logger.warning("[AppUpdate] status read failed: %s", e)
    return {
        "update_required": required,
        # Maintenance kill page (2026-10-11): dispatch flips it when the app
        # is having a bad day; the whole app then shows "Something went
        # wrong" until it is turned back off. Fail-open with the rest.
        "maintenance": maintenance,
        "store_url": _STORE_URLS.get((platform or "").lower(),
                                     _STORE_URLS["android"]),
    }


class AppUpdateSwitch(BaseModel):
    # Any flag left null is not touched — the panel sends all three.
    enabled: Optional[bool] = None  # legacy global (everyone)
    driver_enabled: Optional[bool] = None
    rider_enabled: Optional[bool] = None
    maintenance_enabled: Optional[bool] = None  # the kill page
    min_build_ios: int = Field(0, ge=0, le=100000)
    min_build_android: int = Field(0, ge=0, le=100000)


@router.get("/admin/app-update", dependencies=[Depends(_require_dispatch_auth)])
async def get_app_update_switch(db=Depends(get_db)):
    state = await _read_app_update_state(db)
    return {
        "all_enabled": state["all"],
        # Legacy field name kept for the pre-role panel/tests.
        "enabled": state["all"],
        "driver_enabled": state["driver"],
        "rider_enabled": state["rider"],
        "maintenance_enabled": state["maintenance"],
        "min_build_ios": state["mins"]["ios"],
        "min_build_android": state["mins"]["android"],
        "store_urls": _STORE_URLS,
    }


async def _notify_update_available(role: str) -> None:
    """Fan-out FCM "nueva actualización disponible" a TODOS los usuarios del
    rol con token (2026-10-17, user spec: al activar el gate, las apps
    CERRADAS también se enteran — el gate solo habla dentro de la app). El
    tap abre la app y el gate la lleva a la tienda; quien ya actualizó
    (build >= min) pasa directo.
    """
    from sqlalchemy import select as _select
    from models.database import User
    from services.fcm_service import _send_fcm_push_async
    try:
        async with SessionLocal() as s:
            r = await s.execute(
                _select(User.id, User.fcm_token, User.locale).where(
                    User.role == role,
                    User.fcm_token.isnot(None),
                    User.fcm_token != "",
                ))
            rows = r.all()
        sent = 0
        for uid, token, locale in rows:
            es = (locale or "es").lower().startswith("es")
            try:
                _send_fcm_push_async(
                    token,
                    "Nueva actualización disponible 🚀" if es
                    else "Update available 🚀",
                    "Actualiza Cruise para ver los nuevos cambios." if es
                    else "Update Cruise to see what's new.",
                    {"type": "app_update", "role": role},
                )
                sent += 1
            except Exception as e:
                logger.warning(
                    "[AppUpdate] update push failed for user %s: %s", uid, e)
        logger.warning(
            "[AppUpdate] update-available fan-out role=%s sent=%d", role, sent)
    except Exception as e:
        logger.warning("[AppUpdate] update-available fan-out failed: %s", e)


# ── Maintenance mode: drivers off the road (owner spec 2026-10-29) ────────
# The kill page already blanks every live app; this is the server side of
# it. Flipping maintenance ON forces every online driver offline, retires
# their pending offers and tells them why. While it stays on nobody can flip
# back online (PATCH location is_online=true, drivers.py), GO reads as
# disabled (can-go-online) and scheduled rides cannot be claimed. A 5 s
# cache keeps the flag read off the hot location path.
_MAINT_CACHE_TTL_S = 5.0
_maint_cache: tuple[bool, float] | None = None


def _set_maintenance_cache(on: bool) -> None:
    global _maint_cache
    _maint_cache = (bool(on), time.monotonic())


async def maintenance_is_on(db) -> bool:
    """True while dispatch has the maintenance kill page on. Cached 5 s."""
    if (_maint_cache is not None
            and time.monotonic() - _maint_cache[1] < _MAINT_CACHE_TTL_S):
        return _maint_cache[0]
    try:
        from sqlalchemy import select as _select
        row = (await db.execute(
            _select(AppConfig.value).where(AppConfig.key == _MAINTENANCE_KEY)
        )).scalar_one_or_none()
        on = (row or "0").strip() == "1"
    except Exception as e:
        logger.warning("[Maintenance] flag read failed (treating as off): %s", e)
        on = False
    _set_maintenance_cache(on)
    return on


async def _force_drivers_offline_for_maintenance(announce: bool = True) -> int:
    """Every online driver goes offline, loses pending offers and is told.
    Returns how many were kicked."""
    from sqlalchemy import select as _select
    from models.database import User
    from routers.dispatch import expire_pending_offers_for_driver  # lazy: import cycle
    from services.fcm_service import _send_fcm_push_async
    from utils.helpers import _safe_create_task
    kicked = 0
    try:
        async with SessionLocal() as s:
            rows = (await s.execute(
                _select(User).where(User.role == "driver", User.is_online == True)
            )).scalars().all()
            for u in rows:
                try:
                    await expire_pending_offers_for_driver(s, u.id, "maintenance mode")
                except Exception as e:
                    logger.warning("[Maintenance] offers for driver %s: %s", u.id, e)
            # A plain UPDATE, not ORM attributes: SessionLocal runs with
            # autoflush=False and the counter UPDATE inside the offer
            # expiry synchronises the identity map, which silently dropped
            # the pending is_online=False (caught by the test).
            if rows:
                from sqlalchemy import update as _update
                await s.execute(
                    _update(User)
                    .where(User.id.in_([u.id for u in rows]))
                    .values(is_online=False, online_since=None)
                )
                # Stale heartbeats must not revive them; only an explicit GO.
                from services import presence_latch
                await presence_latch.latch(s, [u.id for u in rows])
            await s.commit()
            for u in rows:
                kicked += 1
                try:
                    import firestore_sync
                    firestore_sync.sync_driver_location(u.id, u.lat or 0, u.lng or 0, False)
                except Exception:
                    pass
                if announce and u.fcm_token:
                    es = (u.locale or "es").lower().startswith("es")
                    _safe_create_task(_send_fcm_push_async(
                        u.fcm_token,
                        "Cruise en mantenimiento" if es else "Cruise is under maintenance",
                        ("Te desconectamos temporalmente. Te avisaremos cuando vuelva el servicio."
                         if es else
                         "You were taken offline for now. We will let you know when service is back."),
                        {"type": "maintenance_on"},
                    ), name=f"maintenance_push_{u.id}")
    except Exception as e:
        logger.warning("[Maintenance] force-offline failed: %s", e)
    logger.warning("[Maintenance] ON — %d driver(s) forced offline", kicked)
    return kicked


@router.post("/admin/app-update", dependencies=[Depends(_require_dispatch_auth)])
async def set_app_update_switch(req: AppUpdateSwitch, request: Request,
                                db=Depends(get_db)):
    from sqlalchemy import select

    # Estado previo — la notificación push solo sale en la transición
    # off→on de cada rol (re-guardar un switch ya ON no espamea).
    prev = await _read_app_update_state(db)

    async def _upsert(key: str, value: str, description: str) -> None:
        r = await db.execute(select(AppConfig).where(AppConfig.key == key))
        row = r.scalar_one_or_none()
        if row:
            row.value = value
            row.updated_at = datetime.now(timezone.utc)
        else:
            db.add(AppConfig(key=key, value=value, description=description))

    wrote_role = False
    if req.enabled is not None:
        await _upsert(_FORCE_UPDATE_KEY, "1" if req.enabled else "0",
                      "Force-update gate — legacy global (everyone)")
    if req.driver_enabled is not None:
        wrote_role = True
        await _upsert(_FORCE_UPDATE_ROLE_KEYS["driver"],
                      "1" if req.driver_enabled else "0",
                      "Force-update gate — drivers")
    if req.rider_enabled is not None:
        wrote_role = True
        await _upsert(_FORCE_UPDATE_ROLE_KEYS["rider"],
                      "1" if req.rider_enabled else "0",
                      "Force-update gate — riders")
    # Role keys are now explicit: the legacy global must not keep gating
    # everyone from behind them.
    if wrote_role and req.enabled is None:
        await _upsert(_FORCE_UPDATE_KEY, "0",
                      "Force-update gate — legacy global (everyone)")
    if req.maintenance_enabled is not None:
        await _upsert(_MAINTENANCE_KEY, "1" if req.maintenance_enabled else "0",
                      "Maintenance kill page — '1' = the app shows "
                      "'Something went wrong'")
    await _upsert(_MIN_BUILD_KEYS["ios"], str(req.min_build_ios),
                  "Min iOS build before the gate applies (0 = all builds)")
    await _upsert(_MIN_BUILD_KEYS["android"], str(req.min_build_android),
                  "Min Android build before the gate applies (0 = all builds)")
    await db.commit()
    if req.maintenance_enabled is not None:
        _set_maintenance_cache(bool(req.maintenance_enabled))
        # ON takes every driver off the road. OFF does it again (owner spec
        # 2026-10-29: coming back from maintenance, everyone starts offline
        # and reconnects with their own GO) — anyone a stale heartbeat
        # slipped back online during the window is caught here.
        if bool(req.maintenance_enabled) != bool(prev["maintenance"]):
            from utils.helpers import _safe_create_task
            _safe_create_task(
                _force_drivers_offline_for_maintenance(
                    announce=bool(req.maintenance_enabled)),
                name="maintenance_force_offline")
    _security_audit_log(
        "app_update_switch",
        request.client.host if request.client else "unknown",
        f"enabled={req.enabled} driver={req.driver_enabled} "
        f"rider={req.rider_enabled} min_ios={req.min_build_ios} "
        f"min_android={req.min_build_android}",
    )
    logger.warning(
        "[AppUpdate] force-update switch -> all=%s driver=%s rider=%s",
        req.enabled, req.driver_enabled, req.rider_enabled)

    # Wake live apps so the gate flips in real time (socket broadcast reaches
    # every worker via the Redis manager; offline apps catch it at boot, and
    # the blocked page polls every 15 s as the final fallback).
    any_on = bool(req.enabled) or bool(req.driver_enabled) \
        or bool(req.rider_enabled) or bool(req.maintenance_enabled)
    try:
        from services.socketio_service import sio
        await sio.emit("app_update_gate_changed", {"required": any_on})
    except Exception as e:
        logger.warning("[AppUpdate] socket broadcast failed: %s", e)

    state = await _read_app_update_state(db)

    # Push a las apps CERRADAS (2026-10-17, user spec "que les llegue una
    # notificación de actualiza tu aplicación"): el gate solo habla dentro
    # de la app — al activarlo, cada rol que acaba de pasar a ON recibe el
    # FCM "Nueva actualización disponible" (ES/EN por users.locale). Solo
    # en la transición off→on: re-guardar un switch ya ON no reenvía.
    try:
        from utils.helpers import _safe_create_task
        if state["driver"] and not prev["driver"]:
            _safe_create_task(_notify_update_available("driver"),
                              name="app_update_push_driver")
        if state["rider"] and not prev["rider"]:
            _safe_create_task(_notify_update_available("rider"),
                              name="app_update_push_rider")
    except Exception as e:
        logger.warning("[AppUpdate] update push schedule failed: %s", e)

    return {
        "all_enabled": state["all"],
        "enabled": state["all"],
        "driver_enabled": state["driver"],
        "rider_enabled": state["rider"],
        "maintenance_enabled": state["maintenance"],
    }


# ═══════════════════════════════════════════════════════════════════════
#  Feature flags — tiny remote kill switches (2026-10-11)
#  Born for the zone layers: the driver map drawing can be switched off
#  from the server while a live issue is diagnosed, and back on without a
#  new build or patch.
# ═══════════════════════════════════════════════════════════════════════

_FLAG_KEYS = {
    "zones_map_enabled": "Municipal zone shading + highlight on the driver map",
    # Reservations only for riders (2026-12-04, services/instant_rides.py).
    # A row never written reads ON there; here too, so the panel shows it.
    "instant_rides_paused": "Riders can only book ahead (no ride-for-now)",
}
_FLAG_DEFAULT_ON = {"instant_rides_paused"}


@router.get("/feature-flags", dependencies=[Depends(_verify_api_key)])
async def feature_flags(db=Depends(get_db)):
    """Public read for the app. Missing key = OFF (a flag that was never
    written reads as off — fail to the SAFE side)."""
    from sqlalchemy import select

    r = await db.execute(
        select(AppConfig.key, AppConfig.value)
        .where(AppConfig.key.in_(list(_FLAG_KEYS))))
    rows = {k: v for k, v in r.all()}
    from services.instant_rides import default_on
    return {k: ((rows.get(k) or "").strip() == "1") if k in rows or k not in _FLAG_DEFAULT_ON else default_on()
            for k in _FLAG_KEYS}


class FeatureFlagIn(BaseModel):
    key: str
    enabled: bool


@router.post("/admin/feature-flags",
             dependencies=[Depends(_require_dispatch_auth)])
async def set_feature_flag(req: FeatureFlagIn, request: Request,
                           db=Depends(get_db)):
    from sqlalchemy import select

    if req.key not in _FLAG_KEYS:
        raise HTTPException(400, f"unknown flag: {req.key}")
    r = await db.execute(
        select(AppConfig).where(AppConfig.key == req.key))
    row = r.scalar_one_or_none()
    value = "1" if req.enabled else "0"
    if row:
        row.value = value
        row.updated_at = datetime.now(timezone.utc)
    else:
        db.add(AppConfig(key=req.key, value=value,
                         description=_FLAG_KEYS[req.key]))
    await db.commit()
    _security_audit_log(
        "feature_flag",
        request.client.host if request.client else "unknown",
        f"{req.key}={req.enabled}",
    )
    logger.warning("[Flags] %s -> %s", req.key, req.enabled)
    return {"key": req.key, "enabled": req.enabled}


# ═══════════════════════════════════════════════════════════════════════
#  Client breadcrumbs — the app's taps report to the server log so a dead
#  button on a phone is diagnosable WITHOUT the device (2026-10-11, born
#  for the offline recenter FAB that "does nothing" on the user's phone)
# ═══════════════════════════════════════════════════════════════════════

class ClientEventIn(BaseModel):
    event: str = Field(min_length=1, max_length=60)
    detail: Optional[str] = Field(None, max_length=300)


@router.post("/diag/client-event", dependencies=[Depends(_verify_api_key)])
async def client_event(req: ClientEventIn, request: Request):
    # A log line, nothing else — this is a diag instrument, not a data pipe.
    logger.warning(
        "[ClientEvent] %s | %s | %s",
        req.event,
        req.detail or "",
        request.client.host if request.client else "unknown",
    )
    return {"ok": True}


# ═══════════════════════════════════════════════════════════════════════
#  Sector demand heat (2026-10-12, user spec): the driver map paints big
#  sectors (not mini-cities) — always visible in gray with their boundary,
#  and dispatch turns individual sectors "on" in gold, three levels deep
#  (semi / Ocupado / Muy ocupado) with an optional +$ bonus pill. Phase 1 is
#  display + control only; the bonus is NOT charged or paid yet.
# ═══════════════════════════════════════════════════════════════════════

_SECTOR_DEMAND_KEY = "sector_demand"
# Live-editable sector map (panel → apps over socket): the GeoJSON rides in
# app_config, the baked FL+AL data is only the seed/fallback until the
# first PUT. The version is the change signal for the apps.
_SECTORS_GEOJSON_KEY = "fl_sectors_geojson"
_SECTORS_VERSION_KEY = "fl_sectors_version"
_SECTOR_IDS: frozenset = frozenset()
_sector_demand_cache: tuple = ()  # (monotonic_ts, payload_dict)

# The sector OFF switch is read by EVERY online heartbeat (PATCH
# /drivers/{id}/location, the hottest endpoint: one DB round trip per
# heartbeat for a row the panel changes by hand). Cached 5 s per worker, the
# same window as the maintenance flag (2026-12-14). set_zone_demand clears it
# in its own worker at once; the other workers see the change within 5 s,
# and since every online heartbeat checks again, a driver who connected in
# that window is refused on his next heartbeat (403 zone_disabled).
_SECTOR_OFF_CACHE_TTL_S = 5.0
_sector_off_cache: tuple = ()  # (monotonic_ts, parsed sector_demand dict)


def _sectors_version_from(raw: Optional[str]) -> int:
    try:
        return int((raw or "0").strip())
    except ValueError:
        return 0


def _load_sector_ids() -> frozenset:
    """Sector ids from the combined baked seed, validated once per process."""
    global _SECTOR_IDS
    if _SECTOR_IDS:
        return _SECTOR_IDS
    try:
        from services.sector_defaults import load_baked_sector_collection
        data = load_baked_sector_collection()
        _SECTOR_IDS = frozenset(
            f["properties"]["id"] for f in data.get("features", []))
    except Exception as e:  # fail-open: empty set rejects nothing below
        logger.warning("[Zones] sector id load failed: %s", e)
        _SECTOR_IDS = frozenset()
    return _SECTOR_IDS


async def _live_sector_ids(db) -> frozenset:
    """Ids of the LIVE sector map: the panel-edited app_config copy wins,
    the baked file is the fallback. The demand writer validates against
    this — validating against the baked file alone 400'd the heat of
    panel-added sectors (e.g. Alabama's) after every server restart until
    the next PUT re-primed _SECTOR_IDS."""
    from sqlalchemy import select
    r = await db.execute(
        select(AppConfig.value).where(AppConfig.key == _SECTORS_GEOJSON_KEY))
    raw = r.scalar_one_or_none()
    if raw:
        try:
            import json as _json
            data = _json.loads(raw)
            ids = frozenset(
                str((f.get("properties") or {}).get("id") or "")
                for f in data.get("features", []))
            ids = frozenset(i for i in ids if i)
            if ids:
                return ids
        except Exception as e:
            logger.warning("[Zones] stored sectors unreadable for id "
                           "validation, baked file applies: %s", e)
    return _load_sector_ids()


def _parse_sector_demand(raw: str) -> dict:
    """'{"sunrise_plantation": {"level": 2, "bonus": 1.5}, ...}' → dict.
    Anything malformed drops out entry by entry — one bad row must never
    blank the whole heat layer."""
    import json as _json
    out = {}
    try:
        data = _json.loads(raw) if raw else {}
    except Exception:
        return out
    if not isinstance(data, dict):
        return out
    for sid, cfg in data.items():
        if not isinstance(cfg, dict):
            continue
        try:
            level = int(cfg.get("level", 0))
            bonus = float(cfg.get("bonus", 0) or 0)
        except (TypeError, ValueError):
            continue
        if level < 0 or level > 3 or bonus < 0 or bonus > 50:
            continue
        # A switched-OFF sector survives the parse even at level 0
        # (2026-10-17, owner spec: dispatch can turn a zone OFF and its
        # drivers cannot connect) — without this, level 0 is dropped as
        # noise and the off flag would never reach the gate.
        if cfg.get("off"):
            out[sid] = {"level": 0, "bonus": 0, "off": True}
            continue
        if level == 0:
            continue  # level 0 is the gray base — storing it is noise
        out[sid] = {"level": level, "bonus": round(bonus, 2)}
    return out


@router.get("/zones/demand", dependencies=[Depends(_verify_api_key)])
async def zone_demand(db=Depends(get_db)):
    """Public read for the app (drivers): sector -> {level, bonus}.
    Cached 30 s in-process — the app polls it every minute and the value
    changes by hand, never hot. `sectors_version` rides along so the same
    poll doubles as the change detector for the live sector map when the
    socket is down (a bump means refetch /zones/sectors)."""
    import time as _time
    global _sector_demand_cache
    now = _time.monotonic()
    if _sector_demand_cache and now - _sector_demand_cache[0] < 30:
        return _sector_demand_cache[1]
    from sqlalchemy import select
    r = await db.execute(
        select(AppConfig.key, AppConfig.value)
        .where(AppConfig.key.in_([_SECTOR_DEMAND_KEY, _SECTORS_VERSION_KEY])))
    rows = {k: v for k, v in r.all()}
    payload = {"sectors": _parse_sector_demand(
                   rows.get(_SECTOR_DEMAND_KEY) or ""),
               "sectors_version": _sectors_version_from(
                   rows.get(_SECTORS_VERSION_KEY))}
    _sector_demand_cache = (now, payload)
    return payload


class ZoneDemandIn(BaseModel):
    sector_id: str = Field(min_length=1, max_length=40)
    level: int = Field(ge=0, le=3)
    bonus: float = Field(0, ge=0, le=50)
    # 2026-10-17 (owner spec): dispatch can switch a sector OFF — its
    # drivers cannot connect while it is off.
    off: bool = False


@router.get("/admin/zone-demand", dependencies=[Depends(_require_dispatch_auth)])
async def get_zone_demand(db=Depends(get_db)):
    """Dispatch read (the panel paints the current heat map)."""
    from sqlalchemy import select
    r = await db.execute(
        select(AppConfig.value).where(AppConfig.key == _SECTOR_DEMAND_KEY))
    raw = r.scalar_one_or_none() or ""
    return {"sectors": _parse_sector_demand(raw)}


@router.post("/admin/zone-demand", dependencies=[Depends(_require_dispatch_auth)])
async def set_zone_demand(req: ZoneDemandIn, request: Request,
                          db=Depends(get_db)):
    """Dispatch sets/clears one sector's heat. The whole map lives in ONE
    AppConfig row (JSON) so a write is a read-modify-write — two dispatchers
    editing at once keep each other's sectors."""
    import json as _json
    from sqlalchemy import select

    known = await _live_sector_ids(db)
    if known and req.sector_id not in known:
        raise HTTPException(400, f"unknown sector: {req.sector_id}")
    global _sector_demand_cache, _sector_off_cache
    r = await db.execute(
        select(AppConfig).where(AppConfig.key == _SECTOR_DEMAND_KEY))
    row = r.scalar_one_or_none()
    current = _parse_sector_demand(row.value if row else "")
    if req.off:
        # The OFF flag survives level 0 in the parse (see _parse_sector_demand).
        current[req.sector_id] = {"level": 0, "bonus": 0, "off": True}
    elif req.level == 0:
        current.pop(req.sector_id, None)
    else:
        current[req.sector_id] = {"level": req.level,
                                  "bonus": round(req.bonus, 2)}
    value = _json.dumps(current, separators=(",", ":"))
    if row:
        row.value = value
        row.updated_at = datetime.now(timezone.utc)
    else:
        db.add(AppConfig(key=_SECTOR_DEMAND_KEY, value=value,
                         description="Sector heat set by dispatch "
                                     "{sector_id: {level, bonus}}"))
    await db.commit()
    _sector_demand_cache = ()  # bust the read cache this instant
    _sector_off_cache = ()  # and the heartbeat's OFF gate (this worker)
    _security_audit_log(
        "zone_demand",
        request.client.host if request.client else "unknown",
        f"{req.sector_id}={'OFF' if req.off else f'lvl{req.level}/${req.bonus}'}",
    )
    logger.warning("[Zones] demand %s -> %s", req.sector_id,
                   "OFF" if req.off else f"lvl {req.level}, ${req.bonus:.2f}")
    return {"sector_id": req.sector_id, "level": req.level,
            "bonus": round(req.bonus, 2)}


async def sector_is_off(db, lat: float, lng: float) -> bool:
    """True when the point falls in a sector dispatch switched OFF
    (2026-10-17, owner spec: a switched-off zone blocks its drivers from
    connecting). Fail-open like every zone gate: no sector under the point
    or unreadable data → False, never a lockout."""
    from services.zone_polygons import sector_id_at
    sid = await sector_id_at(db, lat, lng)
    if not sid:
        return False
    demand = await _sector_demand_for_gate(db)
    return (demand.get(sid) or {}).get("off") is True


async def _sector_demand_for_gate(db) -> dict:
    """The parsed sector_demand row for the OFF gate, cached
    _SECTOR_OFF_CACHE_TTL_S per worker (see _sector_off_cache). A failed read
    raises exactly as the uncached read did and caches nothing."""
    global _sector_off_cache
    now = time.monotonic()
    if (_sector_off_cache
            and now - _sector_off_cache[0] < _SECTOR_OFF_CACHE_TTL_S):
        return _sector_off_cache[1]
    from sqlalchemy import select
    r = await db.execute(
        select(AppConfig.value).where(AppConfig.key == _SECTOR_DEMAND_KEY))
    demand = _parse_sector_demand(r.scalar_one_or_none() or "")
    _sector_off_cache = (now, demand)
    return demand


# ═══════════════════════════════════════════════════════════════════════
#  Live sector map (user spec: dispatch edits the driver-map sectors from
#  the panel and every app updates over the socket — no redeploy, no app
#  restart). The edited copy lives in app_config; the baked FL+AL data
#  stays the seed/fallback until the first PUT. A monotonically increasing
#  version is the change signal: the "zones_updated" socket event live,
#  /zones/demand's sectors_version as the polling fallback.
# ═══════════════════════════════════════════════════════════════════════

_SECTOR_MAX_FEATURES = 60
_SECTOR_MAX_POINTS = 50000
_sectors_file_cache: tuple = ()  # (file signature, geojson_dict)


def _load_sectors_file() -> Optional[dict]:
    """Combined baked sectors, cached from both static file signatures."""
    global _sectors_file_cache
    try:
        from services.sector_defaults import (
            baked_sectors_signature, load_baked_sector_collection)
        signature = baked_sectors_signature()
        if _sectors_file_cache and _sectors_file_cache[0] == signature:
            return _sectors_file_cache[1]
        data = load_baked_sector_collection()
        _sectors_file_cache = (signature, data)
        return data
    except Exception as e:  # the endpoint turns this into a clean 503
        logger.warning("[Zones] sector files load failed: %s", e)
        return None


def _clean_position(pos, label: str) -> list:
    if (not isinstance(pos, (list, tuple)) or len(pos) != 2
            or any(isinstance(v, bool) or not isinstance(v, (int, float))
                   for v in pos)):
        raise HTTPException(
            400, f"{label}: anillo inválido — cada posición debe ser "
                 "[lng, lat]")
    lng, lat = float(pos[0]), float(pos[1])
    # NaN/inf fall out here: every comparison against them is False.
    if not (-180.0 <= lng <= 180.0 and -90.0 <= lat <= 90.0):
        raise HTTPException(
            400, f"{label}: anillo inválido — coordenada fuera de rango")
    return [lng, lat]


def _clean_ring(ring, label: str) -> list:
    """A valid ring ends closed (first == last — auto-closed here when the
    editor left it open) with >= 4 positions and >= 3 DISTINCT ones. The
    1-position and repeated-point rings are all degenerate by that rule.
    Messages go in Spanish with the sector name: the dispatch panel shows
    them verbatim."""
    if not isinstance(ring, list) or len(ring) < 3:
        raise HTTPException(
            400, f"{label}: anillo inválido — un anillo necesita al menos "
                 "3 posiciones")
    pts = [_clean_position(p, label) for p in ring]
    if pts[0] != pts[-1]:
        pts.append(list(pts[0]))  # close the ring server-side
    if len(pts) < 4 or len({(p[0], p[1]) for p in pts}) < 3:
        raise HTTPException(
            400, f"{label}: anillo inválido — un anillo necesita al menos "
                 "3 posiciones distintas")
    return pts


def _slugify_sector(name: str, taken: set) -> str:
    """id = slug of the name (server-assigned, never client-sent):
    lowercase, accents stripped, non [a-z0-9] runs -> _, unique via _2, _3…"""
    import re
    import unicodedata
    base = unicodedata.normalize("NFKD", name) \
        .encode("ascii", "ignore").decode()
    base = re.sub(r"[^a-z0-9]+", "_", base.lower()).strip("_") or "sector"
    slug, n = base, 2
    while slug in taken:
        slug = f"{base}_{n}"
        n += 1
    taken.add(slug)
    return slug


class SectorsGeojsonIn(BaseModel):
    # The envelope only — the deep ring structure is validated strictly in
    # _validate_sector_collection (nested lists don't map to field types).
    type: str
    features: list


def _validate_sector_collection(req: SectorsGeojsonIn) -> list:
    """Strict structural validation + normalization. Raises 400 with the
    specific reason on the first violation; returns clean features whose
    id/bbox/center are ALWAYS recomputed here — the client is never trusted
    for them. bbox = [w, s, e, n]; center = centroid of the bbox."""
    if req.type != "FeatureCollection":
        raise HTTPException(400, "type must be FeatureCollection")
    features = req.features
    if not isinstance(features, list) \
            or not (1 <= len(features) <= _SECTOR_MAX_FEATURES):
        raise HTTPException(
            400, f"features must be 1..{_SECTOR_MAX_FEATURES}")
    out, taken, total = [], set(), 0
    for i, feat in enumerate(features):
        # Label for error messages: the panel shows them verbatim, so once
        # the name is known it identifies the sector ("sector 'Doral'...");
        # before that, the 1-based index ("sector #2: ...").
        label = f"sector #{i + 1}"
        if not isinstance(feat, dict):
            raise HTTPException(400, f"{label}: no es un objeto")
        props = feat.get("properties")
        if not isinstance(props, dict):
            raise HTTPException(
                400, f"{label}: properties debe ser un objeto")
        raw_name = props.get("name")
        if not isinstance(raw_name, str) or not raw_name.strip():
            raise HTTPException(
                400, f"{label}: properties.name es requerido")
        name = raw_name.strip()
        if len(name) > 100:
            raise HTTPException(
                400, f"{label}: el nombre es demasiado largo")
        label = f"sector '{name}'"
        geom = feat.get("geometry")
        if not isinstance(geom, dict):
            raise HTTPException(400, f"{label}: geometry debe ser un objeto")
        gtype, coords = geom.get("type"), geom.get("coordinates")
        if not isinstance(coords, list) or not coords:
            raise HTTPException(
                400, f"{label}: geometry.coordinates vacío o ausente")
        if gtype == "Polygon":
            polys = [coords]
        elif gtype == "MultiPolygon":
            polys = coords
        else:
            raise HTTPException(
                400, f"{label}: geometry debe ser Polygon|MultiPolygon")
        clean_polys = []
        for poly in polys:
            if not isinstance(poly, list) or not poly:
                raise HTTPException(
                    400, f"{label}: un polígono necesita al menos un anillo")
            clean_polys.append([_clean_ring(r, label) for r in poly])
        total += sum(len(r) for poly in clean_polys for r in poly)
        if total > _SECTOR_MAX_POINTS:
            raise HTTPException(
                400, f"too many points (>{_SECTOR_MAX_POINTS})")
        pts = [p for poly in clean_polys for ring in poly for p in ring]
        lngs = [p[0] for p in pts]
        lats = [p[1] for p in pts]
        w, s, e, n = min(lngs), min(lats), max(lngs), max(lats)
        new_props = {k: v for k, v in props.items()
                     if k not in ("id", "bbox", "center")}
        new_props["name"] = name
        new_props["id"] = _slugify_sector(name, taken)
        new_props["bbox"] = [w, s, e, n]
        new_props["center"] = [(w + e) / 2, (s + n) / 2]
        # GeoJSON nesting differs by type: Polygon coordinates are the list
        # of rings itself, MultiPolygon wraps one list per polygon. Storing
        # the working list verbatim wrote MultiPolygon-shaped coordinates
        # under a Polygon type — invalid GeoJSON the apps can't render.
        stored_coords = clean_polys[0] if gtype == "Polygon" else clean_polys
        out.append({"type": "Feature", "properties": new_props,
                    "geometry": {"type": gtype, "coordinates": stored_coords}})
    return out


@router.get("/zones/sectors", dependencies=[Depends(_verify_api_key)])
async def get_zone_sectors(db=Depends(get_db)):
    """Live sector map for the apps. The dispatch-edited copy in app_config
    wins; until the first PUT the baked FL+AL data is served. The version
    is the client's cache key — refetch only when it changes.

    The stored row is re-validated with the SAME rules the PUT applies
    before it is served: a bypass write (SQL console, hand edit) must never
    reach the apps. Garbage falls back to the baked file at the FILE's
    version (0), never the corrupt row's."""
    import json as _json
    from sqlalchemy import select

    r = await db.execute(
        select(AppConfig.key, AppConfig.value)
        .where(AppConfig.key.in_([_SECTORS_GEOJSON_KEY,
                                  _SECTORS_VERSION_KEY])))
    rows = {k: v for k, v in r.all()}
    geojson = None
    version = 0
    raw = rows.get(_SECTORS_GEOJSON_KEY)
    if raw:
        try:
            parsed = _json.loads(raw)
            _validate_sector_collection(SectorsGeojsonIn(
                type=parsed.get("type", ""),
                features=parsed.get("features", [])))
            geojson = parsed
            version = _sectors_version_from(rows.get(_SECTORS_VERSION_KEY))
        except Exception as e:
            logger.warning(
                "[Zones] stored sectors invalid, serving the baked file: %s",
                getattr(e, "detail", e))
    if geojson is None:
        geojson = _load_sectors_file()  # version stays 0 — the file's
    if geojson is None:
        raise HTTPException(503, "sector map unavailable")
    return {"version": version, "geojson": geojson}


@router.put("/admin/zones/sectors",
            dependencies=[Depends(_require_dispatch_auth)])
async def put_zone_sectors(req: SectorsGeojsonIn, request: Request,
                           db=Depends(get_db)):
    """Dispatch replaces the whole sector map. Strictly validated, ids and
    bbox/center recomputed server-side, version bumped, live apps woken over
    the socket."""
    import json as _json
    from sqlalchemy import select

    global _sector_demand_cache
    cleaned = _validate_sector_collection(req)
    r = await db.execute(
        select(AppConfig).where(
            AppConfig.key.in_([_SECTORS_GEOJSON_KEY, _SECTORS_VERSION_KEY])))
    rows = {row.key: row for row in r.scalars().all()}
    prev = rows.get(_SECTORS_VERSION_KEY)
    version = _sectors_version_from(prev.value if prev else None) + 1
    collection = {"type": "FeatureCollection", "features": cleaned}

    def _upsert(key: str, value: str, description: str) -> None:
        row = rows.get(key)
        if row:
            row.value = value
            row.updated_at = datetime.now(timezone.utc)
        else:
            db.add(AppConfig(key=key, value=value, description=description))

    _upsert(_SECTORS_GEOJSON_KEY,
            _json.dumps(collection, ensure_ascii=False,
                        separators=(",", ":")),
            "Live FL sector map (GeoJSON FeatureCollection)")
    _upsert(_SECTORS_VERSION_KEY, str(version),
            "Sector map version — bumped on every PUT")
    await db.commit()
    _sector_demand_cache = ()  # sectors_version rides that payload
    # No _SECTOR_IDS priming here anymore: the heat writer validates against
    # _live_sector_ids (the app_config row this PUT just wrote), so a stale
    # process-global set can neither 400 a rename nor leak into other maps.
    _security_audit_log(
        "zone_sectors",
        request.client.host if request.client else "unknown",
        f"version={version} features={len(cleaned)}",
    )
    logger.warning("[Zones] sectors replaced -> v%d (%d features)",
                   version, len(cleaned))

    # Wake live apps so the map flips in real time (same pattern as the
    # app-update gate above; offline apps catch the version bump on the
    # /zones/demand poll).
    try:
        from services.socketio_service import sio
        await sio.emit("zones_updated", {"version": version})
    except Exception as e:
        logger.warning("[Zones] socket broadcast failed: %s", e)
    return {"ok": True, "version": version, "count": len(cleaned)}
