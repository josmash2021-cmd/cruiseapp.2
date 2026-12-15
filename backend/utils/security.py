"""Cruise App â€” Security utilities: JWT, password hashing, auth dependencies, audit logging."""

import os
import re
import time
import hmac
import hashlib
import secrets
import logging
import json
import collections
import asyncio
from datetime import datetime, timedelta, timezone
from typing import Optional
from urllib.parse import urlsplit

import bcrypt as _bcrypt
import jwt
from fastapi import Depends, HTTPException, Header, Request
from sqlalchemy import select, delete, text
from sqlalchemy.ext.asyncio import AsyncSession

from config import DISPATCH_ALLOWED_IPS
from models.database import User, RevokedToken, AuditLog, SessionLocal, get_db
from services import dispatch_sessions
from utils.bounded_cache import TTLCache

# -- Config --
API_KEY = os.getenv("API_KEY") or ""
HMAC_SECRET = os.getenv("HMAC_SECRET") or ""
JWT_SECRET = os.getenv("JWT_SECRET") or ""
DISPATCH_API_KEY = os.getenv("DISPATCH_API_KEY") or ""

# Validate secrets at import time — refuse to start with empty/default keys
# Always require explicit secrets. Auto-generation is disabled to prevent
# token invalidation on restart and weak secrets in misidentified environments.
if not API_KEY or not HMAC_SECRET or not JWT_SECRET:
    _is_railway = bool(os.getenv("RAILWAY_ENVIRONMENT") or os.getenv("RAILWAY_PROJECT_ID"))
    _is_production = os.getenv("ENV", "").lower() in ("production", "prod", "staging")
    if _is_railway or _is_production:
        raise RuntimeError(
            "FATAL: API_KEY, HMAC_SECRET, and JWT_SECRET must be set in production. "
            "Configure them in Railway Variables."
        )
    else:
        # Local development only: require explicit secrets or DEBUG=1
        _is_debug = os.getenv("DEBUG", "").lower() in ("1", "true", "yes")
        if not _is_debug:
            raise RuntimeError(
                "FATAL: API_KEY, HMAC_SECRET, and JWT_SECRET must be set. "
                "For local development, set DEBUG=1 to use auto-generated secrets."
            )
        import secrets as _sec
        API_KEY = API_KEY or _sec.token_hex(32)
        HMAC_SECRET = HMAC_SECRET or _sec.token_hex(32)
        JWT_SECRET = JWT_SECRET or _sec.token_hex(32)
        logging.warning("[SECURITY] Using auto-generated secrets for LOCAL dev. Set env vars for production.")

JWT_ALGORITHM = "HS256"
# Sessions persist (owner spec 2026-10-29: "si inicio sesion no deberia
# salirse"). Access 30 days so the app rarely needs a refresh at all —
# old builds treated a refresh timeout as a logout. Refresh 10 years and
# rotated on every use, so an active driver never expires. Logout (jti
# revocation), blocked accounts and the single-session check are
# enforced per request and are unaffected by these lifetimes.
JWT_EXPIRE_HOURS = 24 * 30
JWT_REFRESH_HOURS = 24 * 365 * 10


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  Password hashing
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

class _Pwd:
    @staticmethod
    def hash(password: str) -> str:
        pw = password[:72].encode("utf-8")
        return _bcrypt.hashpw(pw, _bcrypt.gensalt()).decode("utf-8")

    @staticmethod
    def verify(password: str, hashed: str) -> bool:
        try:
            pw = password[:72].encode("utf-8")
            return _bcrypt.checkpw(pw, hashed.encode("utf-8"))
        except Exception:
            return False

pwd = _Pwd()


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  Brute force protection
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

_login_attempts: dict[str, list] = {}
_LOGIN_MAX_ATTEMPTS = 5
_LOGIN_LOCKOUT_SECONDS = 300

# Credential stuffing detection â€” many accounts tried from same IP
_ip_unique_accounts: dict[str, set] = {}  # IP â†’ set of emails tried
_CREDENTIAL_STUFFING_THRESHOLD = 10  # 10+ different accounts = stuffing attempt


def _check_login_throttle(client_ip: str) -> bool:
    now = time.monotonic()
    record = _login_attempts.get(client_ip)
    if not record:
        return False
    _login_attempts[client_ip] = [
        (ts, cnt) for ts, cnt in record if now - ts < _LOGIN_LOCKOUT_SECONDS
    ]
    record = _login_attempts.get(client_ip, [])
    total = sum(cnt for _, cnt in record)
    return total >= _LOGIN_MAX_ATTEMPTS


def _record_login_failure(client_ip: str, email: str = ""):
    now = time.monotonic()
    _login_attempts.setdefault(client_ip, []).append((now, 1))
    # Track credential stuffing
    if email:
        _ip_unique_accounts.setdefault(client_ip, set()).add(email.lower())
        if len(_ip_unique_accounts[client_ip]) >= _CREDENTIAL_STUFFING_THRESHOLD:
            # Directly blacklist â€” don't wait for 20 violations
            _ip_blacklist.add(client_ip)
            _security_audit_log("credential_stuffing", client_ip, f"accounts_tried={len(_ip_unique_accounts[client_ip])}")
            logging.warning("[SECURITY] Credential stuffing BANNED: %s", client_ip)


def _clear_login_failures(client_ip: str):
    _login_attempts.pop(client_ip, None)
    _ip_unique_accounts.pop(client_ip, None)


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  IP blacklist
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

_ip_blacklist: set[str] = set()
_ip_violations: dict[str, int] = {}
_IP_BAN_THRESHOLD = 20


def _record_violation(client_ip: str):
    _ip_violations[client_ip] = _ip_violations.get(client_ip, 0) + 1
    if _ip_violations[client_ip] >= _IP_BAN_THRESHOLD:
        _ip_blacklist.add(client_ip)
        logging.warning("[BANNED] IP auto-banned: %s (violations: %d)", client_ip, _ip_violations[client_ip])


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  Nonce replay protection
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

_used_nonces: collections.OrderedDict[str, float] = collections.OrderedDict()
_NONCE_TTL = 600
_MAX_NONCE_CACHE = 100000


def _check_nonce_replay(nonce: str) -> bool:
    now = time.monotonic()
    while _used_nonces and next(iter(_used_nonces.values())) < now - _NONCE_TTL:
        _used_nonces.popitem(last=False)
    if nonce in _used_nonces:
        return True
    _used_nonces[nonce] = now
    if len(_used_nonces) > _MAX_NONCE_CACHE:
        _used_nonces.popitem(last=False)
    return False


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  JWT revocation (logout invalidation)
#  In-memory fast cache + DB persistent store
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

# In-memory revoked JTI set (fast path â€” survives until restart)
_revoked_jtis: collections.OrderedDict[str, float] = collections.OrderedDict()
_MAX_REVOKED_CACHE = 200_000

# Password reset rate limiting per email
_password_reset_attempts: dict[str, list] = {}  # email â†’ [timestamps]
_PASSWORD_RESET_MAX = 3   # max 3 resets per window
_PASSWORD_RESET_WINDOW = 3600  # 1 hour window


def _add_revoked_jti(jti: str, exp: float):
    """Mark a JTI as revoked in memory."""
    now = time.monotonic()
    # Evict expired JTIs
    while _revoked_jtis and next(iter(_revoked_jtis.values())) < now:
        _revoked_jtis.popitem(last=False)
    _revoked_jtis[jti] = exp
    if len(_revoked_jtis) > _MAX_REVOKED_CACHE:
        _revoked_jtis.popitem(last=False)


def _is_jti_revoked_memory(jti: str) -> bool:
    """Fast in-memory check."""
    exp = _revoked_jtis.get(jti)
    if exp is None:
        return False
    if time.monotonic() > exp:
        _revoked_jtis.pop(jti, None)
        return False
    return True


async def revoke_token(jti: str, user_id: int, exp_timestamp: float):
    """Revoke a token: add to memory + persist to DB."""
    _add_revoked_jti(jti, exp_timestamp)
    try:
        expires_dt = datetime.fromtimestamp(exp_timestamp, tz=timezone.utc).replace(tzinfo=None)
        async with SessionLocal() as db:
            db.add(RevokedToken(jti=jti, user_id=user_id, expires_at=expires_dt))
            await db.commit()
    except Exception as e:
        logging.warning("[REVOKE] DB persist failed (token still revoked in memory): %s", e)


async def revoke_account_sessions(db: AsyncSession, user_id: int):
    """Revoke every JWT issued before the current account-status change."""
    now = datetime.now(timezone.utc)
    result = await db.execute(
        select(RevokedToken).where(RevokedToken.jti == f"account:{user_id}")
    )
    marker = result.scalar_one_or_none()
    if marker is None:
        db.add(RevokedToken(
            jti=f"account:{user_id}",
            user_id=user_id,
            revoked_at=now,
            expires_at=now + timedelta(days=365),
        ))
    else:
        marker.revoked_at = now
        marker.expires_at = now + timedelta(days=365)
    await db.commit()


async def account_revocation_reason(db: AsyncSession, user: User, payload: dict):
    status = user.status or "active"
    if status in ("blocked", "inactive", "suspended"):
        return "account_blocked"
    if status in ("deleted", "pending_deletion"):
        return "account_deleted"
    if status == "deactivated":
        return "account_deactivated"

    result = await db.execute(
        select(RevokedToken).where(RevokedToken.jti == f"account:{user.id}")
    )
    marker = result.scalar_one_or_none()
    if marker is None:
        return None
    issued_at = payload.get("iat")
    if issued_at is None:
        return "account_revoked"
    issued_ts = issued_at.timestamp() if isinstance(issued_at, datetime) else float(issued_at)
    revoked_at = marker.revoked_at
    if revoked_at.tzinfo is None:
        revoked_at = revoked_at.replace(tzinfo=timezone.utc)
    if int(issued_ts) < int(revoked_at.timestamp()):
        return "account_revoked"
    return None


def _aware_utc(dt: datetime) -> datetime:
    """Rows written by revoke_token carry a naive UTC datetime (and older
    schemas return it naive): treat it as UTC so it can be compared."""
    return dt.replace(tzinfo=timezone.utc) if dt.tzinfo is None else dt


# The newest revocation this process has read from the DB. Revocations are
# kept in each worker's memory (_revoked_jtis) and the server runs several
# workers (UVICORN_WORKERS): a logout handled by one worker must reach the
# others, so every worker re-reads what is new (refresh_revoked_tokens_loop).
_revoked_synced_at: datetime | None = None
REVOKED_REFRESH_SECONDS = 60


async def load_revoked_tokens_from_db(*, cleanup: bool = True):
    """Load non-expired revoked tokens from the DB into this worker's memory:
    all of them at startup, then only those revoked since the last read.

    2026-12-14: this failed at EVERY startup ("can't subtract offset-naive
    and offset-aware datetimes", the naive expires_at minus an aware now) and
    only logged a warning — after each deploy, logged-out tokens were valid
    again until they expired."""
    global _revoked_synced_at
    async with SessionLocal() as db:
        now = datetime.now(timezone.utc)
        query = select(RevokedToken).where(RevokedToken.expires_at > now)
        since = _revoked_synced_at
        if since is not None:
            # A small overlap: a row committed at the edge is read twice
            # rather than missed.
            query = query.where(RevokedToken.revoked_at >= since - timedelta(seconds=5))
        tokens = (await db.execute(query)).scalars().all()
        mono_now = time.monotonic()
        for t in tokens:
            if t.expires_at is None:
                continue
            exp_mono = mono_now + (_aware_utc(t.expires_at) - now).total_seconds()
            _revoked_jtis[t.jti] = exp_mono
        _revoked_synced_at = now
        if since is None or tokens:
            logging.info("[SECURITY] Loaded %d revoked tokens from DB into memory", len(tokens))
        if cleanup:
            # Expired rows are useless: tokens past exp are rejected anyway.
            # synchronize_session=False: the ORM would otherwise compare the
            # rows already in this session (naive expires_at) with the aware
            # `now` in Python and raise the same naive/aware TypeError.
            await db.execute(
                delete(RevokedToken)
                .where(RevokedToken.expires_at <= now)
                .execution_options(synchronize_session=False)
            )
            await db.commit()


async def refresh_revoked_tokens_loop():
    """Every worker: pick up revocations made by the other workers."""
    while True:
        await asyncio.sleep(REVOKED_REFRESH_SECONDS)
        try:
            await load_revoked_tokens_from_db(cleanup=False)
        except asyncio.CancelledError:
            raise
        except Exception as e:
            logging.warning("[SECURITY] Revoked-token refresh failed (will retry in %ds): %s",
                            REVOKED_REFRESH_SECONDS, type(e).__name__)


def _check_password_reset_rate(email: str) -> bool:
    """Returns True if rate limit exceeded (deny the request)."""
    now = time.monotonic()
    attempts = _password_reset_attempts.get(email.lower(), [])
    attempts = [t for t in attempts if now - t < _PASSWORD_RESET_WINDOW]
    _password_reset_attempts[email.lower()] = attempts
    return len(attempts) >= _PASSWORD_RESET_MAX


def _record_password_reset(email: str):
    now = time.monotonic()
    _password_reset_attempts.setdefault(email.lower(), []).append(now)


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  Security audit logging (hash-chain + DB persistence)
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

_audit_chain: list[dict] = []
_audit_last_hash = ""
_MAX_AUDIT_LOG = 10000
_audit_db_queue: list[dict] = []  # buffered for async DB write
_MAX_AUDIT_QUEUE = 500

# High-volume success events (2026-10-01, 7500-sim load test): one stdout
# line per REQUEST saturates Railway's ~500 lines/s drain, the pipe fills,
# and every logging call then blocks its request behind the handler lock —
# measured as a uniform ~2.5s on every endpoint at ~1.5k req/s while CPU,
# DB and Redis idled (py-spy caught workers parked in logging.acquire).
# The hash chain and the DB queue below still see EVERY event; only the
# stdout copy of these is aggregated into one summary line per minute.
_QUIET_EVENTS = frozenset({"auth_ok"})
_quiet_counts: dict = {}
_quiet_flush_at: float = 0.0


def _security_audit_log(event: str, ip: str, details: str = "", user_id: Optional[int] = None):
    global _audit_last_hash, _quiet_flush_at
    entry = {
        "ts": datetime.now(timezone.utc).isoformat(),
        "event": event,
        "ip": ip,
        "details": details,
        "prev": _audit_last_hash,
    }
    entry_json = json.dumps(entry, sort_keys=True)
    _audit_last_hash = hashlib.sha256(entry_json.encode()).hexdigest()
    entry["hash"] = _audit_last_hash
    _audit_chain.append(entry)
    if len(_audit_chain) > _MAX_AUDIT_LOG:
        _audit_chain.pop(0)
    if event in _QUIET_EVENTS:
        _quiet_counts[event] = _quiet_counts.get(event, 0) + 1
        now = time.monotonic()
        if now >= _quiet_flush_at:
            summary = ", ".join(f"{k} ×{v}" for k, v in sorted(_quiet_counts.items()))
            logging.info("[AUDIT] quiet-minute | %s | %s", summary, _audit_last_hash[:12])
            _quiet_counts.clear()
            _quiet_flush_at = now + 60
    else:
        logging.info("[AUDIT] %s | %s | %s | %s", event, ip, details, _audit_last_hash[:12])
    # Buffer for async DB persistence
    _audit_db_queue.append({
        "event": event, "ip": ip, "user_id": user_id,
        "details": details[:500] if details else "",
        "prev_hash": entry["prev"],
        "entry_hash": _audit_last_hash,
    })
    if len(_audit_db_queue) > _MAX_AUDIT_QUEUE:
        _audit_db_queue.pop(0)


async def flush_audit_logs_to_db():
    """Flush buffered audit logs to DB. Called by background task."""
    if not _audit_db_queue:
        return
    batch = _audit_db_queue.copy()
    _audit_db_queue.clear()
    try:
        async with SessionLocal() as db:
            now = datetime.now(timezone.utc)
            for entry in batch:
                db.add(AuditLog(
                    ts=now,
                    event=entry["event"],
                    ip=entry["ip"],
                    user_id=entry.get("user_id"),
                    details=entry.get("details", ""),
                    prev_hash=entry.get("prev_hash", ""),
                    entry_hash=entry["entry_hash"],
                ))
            await db.commit()
    except Exception as e:
        logging.warning("[AUDIT] DB flush failed: %s", e)
        # Re-queue (limited size)
        _audit_db_queue.extend(batch[:50])


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  Advanced attack pattern detection
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

# Suspicious user-agent patterns (scanners, exploit tools)
_MALICIOUS_UA_PATTERN = re.compile(
    r"(sqlmap|nikto|nessus|masscan|zgrab|nuclei|dirsearch|gobuster|"
    r"wfuzz|burpsuite|metasploit|acunetix|nmap|shodan|censys|python-requests/2\.[01])",
    re.IGNORECASE
)

# Path traversal detection
_PATH_TRAVERSAL_PATTERN = re.compile(
    r"\.\./|\.\.\\\ |%2e%2e|%252e%252e|\.\.[%/\\]",
    re.IGNORECASE
)

# Command injection detection
_CMD_INJECTION_PATTERN = re.compile(
    r"[;&|`$]|\$\(|`.*`|\beval\b|\bexec\b|\bpasswd\b|\b/etc/\b|\bwget\b|\bcurl\b.*\|",
    re.IGNORECASE
)

# SSRF prevention â€” block internal/private IP ranges in URL params
_SSRF_INTERNAL_PATTERN = re.compile(
    r"(localhost|127\.|10\.|172\.(1[6-9]|2\d|3[01])\.|192\.168\.|0\.0\.0\.0|::1|"
    r"169\.254\.|file://|gopher://|dict://|ftp://|ldap://)",
    re.IGNORECASE
)

# Module-level exports for backward compat (also used by main.py and security_guardian.py)
_SQL_INJECTION_PATTERN = re.compile(
    r"(\b(SELECT|INSERT|UPDATE|DELETE|DROP|UNION|ALTER|CREATE|EXEC)\b.*\b(FROM|INTO|TABLE|SET|WHERE)\b)|"
    r"(--|;.*--|/\*|\*/|xp_|0x[0-9a-fA-F]{8,})|"
    r"(\bOR\b\s+['\"]?\w+['\"]?\s*=\s*['\"]?\w+['\"]?)|"
    r"(\bAND\b\s+['\"]?\w+['\"]?\s*=\s*['\"]?\w+['\"]?\s*--)|"
    r"('\s*OR\s+[0-9]|'\s*AND\s+[0-9])",
    re.IGNORECASE
)
_XSS_PATTERN = re.compile(r"<\s*script|javascript\s*:|on\w+\s*=", re.IGNORECASE)


def _check_malicious_user_agent(ua: str) -> bool:
    """Returns True if user agent looks like a scanning/exploit tool."""
    if not ua:
        return False
    return bool(_MALICIOUS_UA_PATTERN.search(ua))


def _sanitize_string(value: str) -> str:
    """Sanitize string against SQL injection, XSS, path traversal, command injection."""
    if not value:
        return value
    # SQL injection
    if _SQL_INJECTION_PATTERN.search(value):
        raise HTTPException(400, "Invalid input detected")
    # XSS
    if _XSS_PATTERN.search(value):
        raise HTTPException(400, "Invalid input detected")
    # Path traversal
    if _PATH_TRAVERSAL_PATTERN.search(value):
        raise HTTPException(400, "Invalid input detected")
    # Command injection
    if _CMD_INJECTION_PATTERN.search(value):
        raise HTTPException(400, "Invalid input detected")
    return value.strip()


def _check_ssrf(url: str) -> bool:
    """Returns True if URL targets an internal/private address (block it)."""
    if not url:
        return False
    return bool(_SSRF_INTERNAL_PATTERN.search(url))


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  JWT token creation
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

def _create_token(user_id: int, device_fp: str = "", role: str = "", status: str = "active", session_id: str = "") -> str:
    expire = datetime.now(timezone.utc) + timedelta(hours=JWT_EXPIRE_HOURS)
    payload = {
        "sub": str(user_id),
        "exp": expire,
        "iat": datetime.now(timezone.utc),
        "jti": secrets.token_hex(16),
        "type": "access",
    }
    if device_fp:
        payload["dfp"] = device_fp[:16]
    if role:
        payload["role"] = role
    if status:
        payload["st"] = status
    if session_id:
        payload["sid"] = session_id
    return jwt.encode(payload, JWT_SECRET, algorithm=JWT_ALGORITHM)


# Session id minted for a driver in THIS request, so the refresh token
# created right after the access token carries the same sid without
# touching every login handler (routers/auth.py _create_driver_aware_token).
_last_issued_sid: dict[int, str] = {}


def remember_issued_sid(user_id: int, session_id: str) -> None:
    _last_issued_sid[int(user_id)] = session_id


def _create_refresh_token(user_id: int) -> str:
    expire = datetime.now(timezone.utc) + timedelta(hours=JWT_REFRESH_HOURS)
    payload = {
        "sub": str(user_id),
        "exp": expire,
        "iat": datetime.now(timezone.utc),
        "jti": secrets.token_hex(16),
        "type": "refresh",
    }
    sid = _last_issued_sid.pop(int(user_id), None)
    if sid:
        payload["sid"] = sid
    return jwt.encode(payload, JWT_SECRET, algorithm=JWT_ALGORITHM)


def _create_login_token(user_id: int) -> str:
    expire = datetime.now(timezone.utc) + timedelta(minutes=10)
    return jwt.encode({"sub": str(user_id), "type": "login", "exp": expire}, JWT_SECRET, algorithm=JWT_ALGORITHM)


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  Auth dependencies (with in-memory user cache for hot paths)
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•

_user_cache = TTLCache[int, tuple](ttl_seconds=300, max_size=2000, name="user_cache")

def invalidate_user_cache(user_id: int):
    """Call when user status/role changes (block, delete, role upgrade)."""
    _user_cache.pop(user_id, None)

# Old app builds (Android 1.1.6+740) never refresh: when their 24 h access
# token expired they looped on 401 with a dead session and the driver was
# sent back to sign-in (owner report 2026-10-29). New tokens last 30 days;
# tokens that expired recently are still honoured for the same window.
# Signature, token type, revocation and account status are still checked
# on every request, so a logout or a blocked account ends the session.
ACCESS_TOKEN_EXPIRED_GRACE_S = 30 * 24 * 3600


def decode_access_token(token: str) -> dict:
    """jwt.decode for access tokens with the expired-token grace window."""
    payload = jwt.decode(token, JWT_SECRET, algorithms=[JWT_ALGORITHM],
                         options={"verify_exp": False})
    exp = payload.get("exp")
    if exp is not None and float(exp) + ACCESS_TOKEN_EXPIRED_GRACE_S < time.time():
        raise jwt.ExpiredSignatureError("access token expired beyond grace")
    return payload


async def _get_current_user(
    request: Request,
    authorization: str = Header(None),
    db: AsyncSession = Depends(get_db),
):
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(401, "Not authenticated")
    token = authorization.split(" ")[1]
    try:
        payload = decode_access_token(token)
        if payload.get("type") != "access":
            raise HTTPException(401, "Invalid token type")
        jti = payload.get("jti", "")
        user_id = int(payload["sub"])
    except (jwt.InvalidTokenError, ValueError):
        raise HTTPException(401, "Invalid token")

    # Check JWT revocation (fast memory check first)
    if jti and _is_jti_revoked_memory(jti):
        raise HTTPException(401, "Token has been revoked")

    # Check malicious user agent
    ua = request.headers.get("user-agent", "")
    if _check_malicious_user_agent(ua):
        client_ip = request.client.host if request.client else "unknown"
        _security_audit_log("malicious_ua", client_ip, ua[:100], user_id=None)
        _record_violation(client_ip)
        raise HTTPException(403, "Access denied")

    # Always query DB — no cache. User status/role can change anytime.
    # Use raw SQL to avoid ORM failing on missing columns (e.g. new migrations
    # not yet applied). Only the columns that were present at launch are safe.
    try:
        result = await db.execute(select(User).where(User.id == user_id))
        user = result.scalar_one_or_none()
    except Exception as _col_err:
        # Likely a missing column — fall back to a minimal raw SQL query
        _err_str = str(_col_err).lower()
        if "column" in _err_str or "does not exist" in _err_str or "undefined column" in _err_str:
            logging.warning("[Auth] ORM query failed (%s) — falling back to raw SQL", _col_err)
            _raw = await db.execute(
                text("SELECT id, email, role, status, active_session_id FROM users WHERE id = :uid"),
                {"uid": user_id},
            )
            row = _raw.fetchone()
            if not row:
                raise HTTPException(401, "User not found")
            # Build a minimal User-like object from the raw row
            user = User(id=row.id, email=row.email, role=row.role, status=row.status)
            setattr(user, "active_session_id", row.active_session_id)
            setattr(user, "fcm_token", None)
        else:
            raise
    if not user:
        raise HTTPException(401, "User not found")
    reason = await account_revocation_reason(db, user, payload)
    if reason:
        raise HTTPException(403, reason)

    # Driver single-device enforcement: check session_id matches
    jwt_sid = payload.get("sid")
    if (user.role or "") == "driver":
        db_sid = getattr(user, "active_session_id", None)
        # A token without a sid (issued before one-phone-per-driver) is as
        # stale as one with an old sid once the driver signed in elsewhere.
        if db_sid and db_sid != jwt_sid:
            raise HTTPException(401, "session_expired_new_device")

    return user


async def _require_admin(
    authorization: str = Header(None),
    db: AsyncSession = Depends(get_db),
):
    if not authorization or not authorization.startswith("Bearer "):
        raise HTTPException(401, "Not authenticated")
    token = authorization.split(" ")[1]
    try:
        payload = decode_access_token(token)
        if payload.get("type") != "access":
            raise HTTPException(401, "Invalid token type")
        jti = payload.get("jti", "")
        user_id = int(payload["sub"])
    except (jwt.InvalidTokenError, ValueError):
        raise HTTPException(401, "Invalid token")
    if jti and _is_jti_revoked_memory(jti):
        raise HTTPException(401, "Token has been revoked")
    result = await db.execute(select(User).where(User.id == user_id))
    user = result.scalar_one_or_none()
    if not user:
        raise HTTPException(401, "User not found")
    if user.role != "admin":
        raise HTTPException(403, "Admin access required")
    return user


def _verify_api_key(
    request: Request,
    x_api_key: str = Header(...),
    x_timestamp: str = Header(...),
    x_nonce: str = Header(...),
    x_signature: str = Header(...),
    x_device_fp: str = Header(""),
    x_client_version: str = Header(""),
):
    client_ip = request.client.host if request.client else "unknown"

    # Block malicious scanners
    ua = request.headers.get("user-agent", "")
    if _check_malicious_user_agent(ua):
        _security_audit_log("malicious_ua_apikey", client_ip, ua[:100])
        _record_violation(client_ip)
        raise HTTPException(403, "Access denied")

    valid_keys = {API_KEY}
    if DISPATCH_API_KEY:
        valid_keys.add(DISPATCH_API_KEY)
    if x_api_key not in valid_keys:
        logging.warning("[AUTH-DBG] invalid_api_key from %s key=%s", client_ip, x_api_key[:12])
        _record_violation(client_ip)
        _security_audit_log("invalid_api_key", client_ip)
        raise HTTPException(401, "Invalid API key")

    try:
        ts = int(x_timestamp)
        now = int(time.time())
        if abs(now - ts) > 1800:
            logging.warning("[AUTH-DBG] expired_timestamp from %s drift=%ds", client_ip, abs(now - ts))
            # A phone clock 30 min off is a misconfiguration, not an attack:
            # it used to count toward the 20-strike IP ban, and one such
            # phone behind a carrier NAT banned every driver on that IP
            # (owner decision 2026-10-29). Refuse the request, keep the IP.
            _security_audit_log("expired_timestamp", client_ip, f"drift={abs(now - ts)}s")
            raise HTTPException(401, "Timestamp expired")
    except ValueError:
        raise HTTPException(401, "Invalid timestamp")

    if _check_nonce_replay(x_nonce):
        logging.warning("[AUTH-DBG] nonce_replay from %s nonce=%s", client_ip, x_nonce[:8])
        _record_violation(client_ip)
        _security_audit_log("nonce_replay", client_ip, f"nonce={x_nonce[:8]}...")
        raise HTTPException(401, "Replay detected")

    _msg_primary = f"{x_api_key}:{x_timestamp}:{x_nonce}:{x_device_fp}"
    _sig_primary = hmac.new(HMAC_SECRET.encode(), _msg_primary.encode(), hashlib.sha256).hexdigest()
    if hmac.compare_digest(_sig_primary, x_signature):
        _security_audit_log("auth_ok", client_ip, f"v={x_client_version}")
        return

    if len(x_device_fp) > 16:
        _msg = f"{x_api_key}:{x_timestamp}:{x_nonce}:{x_device_fp[:16]}"
        if hmac.compare_digest(hmac.new(HMAC_SECRET.encode(), _msg.encode(), hashlib.sha256).hexdigest(), x_signature):
            _security_audit_log("auth_ok", client_ip, f"v={x_client_version}")
            return

    _msg_disp = f"{x_api_key}:{x_timestamp}:{x_nonce}:dispatch"
    if hmac.compare_digest(hmac.new(HMAC_SECRET.encode(), _msg_disp.encode(), hashlib.sha256).hexdigest(), x_signature):
        _security_audit_log("auth_ok", client_ip, f"v={x_client_version}")
        return

    _msg_bare = f"{x_api_key}:{x_timestamp}:{x_nonce}"
    if hmac.compare_digest(hmac.new(HMAC_SECRET.encode(), _msg_bare.encode(), hashlib.sha256).hexdigest(), x_signature):
        _security_audit_log("auth_ok", client_ip, f"v={x_client_version}")
        return

    logging.warning("[HMAC-DBG] key=%s ts=%s nonce=%s fp=%s sig=%s",
                    x_api_key[:8], x_timestamp, x_nonce[:8], x_device_fp[:16],
                    x_signature[:16])
    _record_violation(client_ip)
    _security_audit_log("sig_mismatch", client_ip, f"fp={x_device_fp[:8]}")
    raise HTTPException(401, "Invalid signature")


# Kept only so main.py's legacy import does not fail. This is not a session store.
_dispatch_sessions = None


def _dispatch_client_ip(request: Request) -> str:
    return request.client.host if request.client else "unknown"


def _enforce_dispatch_ip(client_ip: str) -> None:
    allowed = {ip.strip() for ip in DISPATCH_ALLOWED_IPS.split(",") if ip.strip()}
    if allowed and client_ip not in allowed:
        _security_audit_log("dispatch_ip_blocked", client_ip, "dispatch IP allowlist")
        raise HTTPException(403, "Access denied from this IP address")


def _require_dispatch_cookie_origin(request: Request) -> None:
    fetch_site = request.headers.get("sec-fetch-site", "").strip().lower()
    origin = request.headers.get("origin", "").strip()
    if not fetch_site and not origin:
        raise HTTPException(403, "Same-origin verification required")
    if fetch_site and fetch_site != "same-origin":
        raise HTTPException(403, "Cross-site request rejected")
    if origin.lower() == "null":
        # Browsers may suppress Origin for privacy; Fetch Metadata is the proof.
        if fetch_site != "same-origin":
            raise HTTPException(403, "Origin null requires same-origin fetch metadata")
        return
    if not origin:
        return

    try:
        supplied = urlsplit(origin)
        expected = urlsplit(str(request.base_url))
        supplied_port = supplied.port or (443 if supplied.scheme == "https" else 80)
        expected_port = expected.port or (443 if expected.scheme == "https" else 80)
    except ValueError:
        raise HTTPException(403, "Invalid request origin") from None
    if (
        supplied.scheme.lower() != expected.scheme.lower()
        or (supplied.hostname or "").lower() != (expected.hostname or "").lower()
        or supplied_port != expected_port
        or supplied.path not in ("", "/")
        or supplied.query
        or supplied.fragment
    ):
        raise HTTPException(403, "Request origin does not match")


def _decode_dispatch_token(token: str, client_ip: str) -> dict:
    try:
        payload = jwt.decode(token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
        if payload.get("type") != "dispatch":
            raise HTTPException(401, "Invalid token type")
        if payload.get("role") != "owner":
            raise HTTPException(403, "Owner access required")
        jti = payload.get("jti", "")
        if not isinstance(jti, str) or not re.fullmatch(r"[0-9a-f]{64}", jti):
            raise HTTPException(401, "Invalid dispatch session")
        lifetime = int(payload["exp"]) - int(payload["iat"])
        if lifetime <= 0 or lifetime > dispatch_sessions.DISPATCH_SESSION_TTL_SECONDS:
            raise HTTPException(401, "Invalid dispatch session lifetime")
    except HTTPException:
        raise
    except (jwt.InvalidTokenError, KeyError, TypeError, ValueError):
        _security_audit_log("dispatch_jwt_error", client_ip, "invalid token on admin endpoint")
        raise HTTPException(401, "Invalid token") from None
    if _is_jti_revoked_memory(jti):
        raise HTTPException(401, "Token has been revoked")
    return payload


async def _validate_dispatch_token(token: str, client_ip: str) -> dict:
    payload = _decode_dispatch_token(token, client_ip)
    try:
        active = await dispatch_sessions.is_session_active(payload["jti"])
    except dispatch_sessions.DispatchSessionUnavailableError:
        _security_audit_log("dispatch_session_store_unavailable", client_ip, "validation failed closed")
        raise HTTPException(503, "Dispatch session store unavailable") from None
    if not active:
        _security_audit_log("dispatch_invalid_session", client_ip, "session is not active")
        raise HTTPException(401, "Session expired - please login again")
    return payload


async def _require_dispatch_auth(
    request: Request,
    authorization: str = Header(None),
    x_api_key: str = Header(default=""),
    x_timestamp: str = Header(default=""),
    x_nonce: str = Header(default=""),
    x_signature: str = Header(default=""),
    x_device_fp: str = Header(default=""),
    x_client_version: str = Header(default=""),
):
    client_ip = _dispatch_client_ip(request)
    _enforce_dispatch_ip(client_ip)

    # Legacy external HMAC integrations remain available only until cutover.
    if x_api_key and x_timestamp and x_nonce and x_signature:
        try:
            _verify_api_key(request, x_api_key, x_timestamp, x_nonce,
                            x_signature, x_device_fp, x_client_version)
        except HTTPException:
            pass
        else:
            if not DISPATCH_API_KEY or not hmac.compare_digest(
                x_api_key.encode("utf-8"), DISPATCH_API_KEY.encode("utf-8"),
            ):
                _record_violation(client_ip)
                _security_audit_log("admin_unauthorized", client_ip, "non-dispatch key on admin endpoint")
                raise HTTPException(403, "Admin access required — dispatch key only")
            _security_audit_log("dispatch_legacy_hmac", client_ip, "retire at cutover")
            return {"type": "legacy_dispatch_hmac"}

    bearer = authorization.startswith("Bearer ") if authorization else False
    token = authorization[7:].strip() if bearer else request.cookies.get(dispatch_sessions.DISPATCH_PANEL_COOKIE, "")
    if not token:
        raise HTTPException(401, "Owner authorization required")
    if not bearer and request.method.upper() not in {"GET", "HEAD", "OPTIONS"}:
        _require_dispatch_cookie_origin(request)
    return await _validate_dispatch_token(token, client_ip)


async def _verify_dispatch_key(
    request: Request,
    authorization: str = Header(None),
    x_api_key: str = Header(default=""),
    x_timestamp: str = Header(default=""),
    x_nonce: str = Header(default=""),
    x_signature: str = Header(default=""),
    x_device_fp: str = Header(default=""),
    x_client_version: str = Header(default=""),
):
    return await _require_dispatch_auth(
        request, authorization, x_api_key, x_timestamp, x_nonce,
        x_signature, x_device_fp, x_client_version,
    )


# NOTE: API_KEY, HMAC_SECRET, JWT_SECRET, DISPATCH_API_KEY are defined at the top of this file (lines 24-43).
# Do NOT re-declare them here — it would overwrite the auto-generated dev secrets.
# (JWT_REFRESH_HOURS lives at the top too; a second assignment here used to
# override it silently.)


# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
#  Password hashing
# â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•â•
