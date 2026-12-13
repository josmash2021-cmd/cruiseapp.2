"""Socket.io server for real-time communication.

Replaces Firebase RTDB as the primary channel for:
  - driver GPS updates  (driver → server → rider)
  - trip status updates (driver/rider → server → all parties)

Firebase RTDB remains as a passive backup (written to but not read from
when Socket.io is healthy).

Architecture:
  - Rooms per trip:  "trip:{trip_id}"
  - Rooms per user:  "user:{user_id}"
  - Auth via JWT in handshake query param (same JWT as REST API)
"""

import time
import logging
import os
from typing import Dict, Set, Optional

import socketio
import jwt

logger = logging.getLogger(__name__)

# ── Config (mirrors utils.security) ───────────────────────────────────
_JWT_SECRET = ""
_JWT_ALGORITHM = "HS256"


def configure(jwt_secret: str, algorithm: str = "HS256"):
    global _JWT_SECRET, _JWT_ALGORITHM
    if not jwt_secret:
        raise ValueError(
            "JWT secret cannot be empty. Ensure JWT_SECRET env var is set "
            "and loaded before socketio_service.configure() is called."
        )
    _JWT_SECRET = jwt_secret
    _JWT_ALGORITHM = algorithm


# ── Redis adapter for horizontal scaling ──────────────────────────────
# If REDIS_URL is set AND the deployment runs multiple uvicorn workers,
# use Redis as the message broker so emits/broadcasts reach clients whose
# connection lives on another worker. A single-worker deploy keeps the
# in-memory adapter: emits then never depend on Redis being up.
_redis_manager = None


def _multi_worker() -> bool:
    try:
        return int(os.environ.get("UVICORN_WORKERS", "1")) > 1
    except ValueError:
        return False


def _get_redis_url() -> Optional[str]:
    """Return Redis URL from environment, or None if not configured."""
    url = (os.environ.get("REDIS_URL") or "").strip()
    if url and url.startswith(("redis://", "rediss://", "unix://")):
        return url
    return os.environ.get("REDIS_TLS_URL")


def _create_manager():
    """Create Socket.io manager with Redis adapter if available.

    AsyncRedisManager, not the sync RedisManager that was once wired here:
    the sync one ran its Redis I/O inline and blocked the event loop (that
    is why the adapter was disabled in the first place). The async manager
    talks to the same redis.asyncio client family the rest of the backend
    uses. Manager creation is lazy about connecting — with no workers to
    fan out to (single-worker) we skip it entirely above.
    """
    global _redis_manager
    redis_url = _get_redis_url()
    if redis_url:
        try:
            _redis_manager = socketio.AsyncRedisManager(redis_url)
            logger.info("[Socket.io] AsyncRedisManager configured: %s", redis_url.split("@")[-1])
            return _redis_manager
        except Exception as e:
            logger.warning("[Socket.io] Redis adapter failed, falling back to in-memory: %s", e)
    return None


# ── CORS origins ──────────────────────────────────────────────────────
def _get_cors_origins():
    """Return allowed Socket.io CORS origins based on environment.

    Production defaults to the known app origins. Development defaults to
    wildcard.  Override with SOCKETIO_CORS_ORIGINS (comma-separated).
    """
    env_origins = os.environ.get("SOCKETIO_CORS_ORIGINS")
    if env_origins:
        return [o.strip() for o in env_origins.split(",") if o.strip()]

    if os.environ.get("RAILWAY_ENVIRONMENT") == "production":
        return [
            "https://cruiseapp2-production.up.railway.app",
            "https://cruiseinride.com",
            # The Flutter web build served from a developer's machine. The
            # browser sends this Origin, it was not on the list, and the CORS
            # layer answered 403 to the WebSocket handshake *before* connect()
            # ever looked at the token — every socket from the local review
            # build was rejected while the phones (no Origin header) went
            # through. Auth is unchanged: the JWT check in connect() still
            # decides who gets in, so this only stops the rejection from
            # happening one layer too early.
            "http://localhost:8080",
            "http://127.0.0.1:8080",
        ]

    # Development / unknown environment — allow all
    return "*"


# ── Socket.io server ──────────────────────────────────────────────────
# async_mode='asgi' lets us mount inside the existing FastAPI app.
# Uses Redis adapter when available for multi-server deployments.
sio = socketio.AsyncServer(
    async_mode="asgi",
    cors_allowed_origins=_get_cors_origins(),
    logger=False,                      # toggle True for debug
    engineio_logger=False,
    ping_timeout=20,                   # Allow 20s for pong (mobile networks can be slow)
    ping_interval=10,                  # Ping every 10s (was 5s — less battery drain)
    max_http_buffer_size=1_000_000,
    client_manager=_create_manager() if _multi_worker() else None,
)

logger.warning(
    "[Socket.io] client manager: %s (UVICORN_WORKERS=%s)",
    type(sio.manager).__name__, os.environ.get("UVICORN_WORKERS", "1"),
)

# In-memory connection registry
# sid → {"user_id": int, "role": str, "rooms": set}
_connection_meta: Dict[str, dict] = {}


# ── Who may use a trip room (2026-11-03 review) ──────────────────────
# Any logged-in socket could join ANY trip's room by number — and follow
# that car live — or broadcast a fake position into it. The JWT's user id
# is the only trusted identity here (the authenticate event's user_type is
# the client's own claim), so membership is checked against the trip row.

def _as_trip_id(raw) -> Optional[int]:
    try:
        v = int(str(raw).replace("sql_", ""))
    except (TypeError, ValueError):
        return None
    return v if v > 0 else None


async def _trip_parties(trip_id: int):
    """(rider_id, driver_id) of the trip, or None when it does not exist."""
    from sqlalchemy import select
    from models.database import SessionLocal, Trip
    async with SessionLocal() as db:
        row = (await db.execute(
            select(Trip.rider_id, Trip.driver_id).where(Trip.id == trip_id)
        )).first()
    return (row[0], row[1]) if row else None


async def _is_staff(user_id: int) -> bool:
    from sqlalchemy import select
    from models.database import SessionLocal, User
    async with SessionLocal() as db:
        role = (await db.execute(
            select(User.role).where(User.id == user_id)
        )).scalar()
    return role in ("admin", "dispatch")


# A "yes" is remembered this long, then asked again (2026-11-03 review):
# remembered for the socket's life, a driver taken off the trip by a
# reassign kept moving the car on the rider's map and kept hearing the
# rider's room. Positions come several times a second; one lookup every
# 30 s per socket and trip is nothing.
_PUBLISH_OK_TTL_S = 30.0
_clock = time.monotonic  # module-level so a test can move time


async def _may_publish(sid: str, trip_id: int, side: int) -> bool:
    """May this socket publish a position into the trip's room — as its
    rider (side 0) or its driver (side 1)? A yes is remembered for
    _PUBLISH_OK_TTL_S. A socket that is no longer one of the trip's parties
    at all also leaves the room, so it stops hearing it too."""
    meta = _connection_meta.get(sid)
    if meta is None:
        return False
    ok = meta.setdefault("publish_ok", {})
    key = (trip_id, side)
    if ok.get(key, 0.0) > _clock():
        return True
    ok.pop(key, None)
    try:
        parties = await _trip_parties(trip_id)
    except Exception as e:
        logger.warning("[Socket.io] trip %s lookup failed: %s", trip_id, e)
        return False
    uid = meta.get("user_id")
    if parties is None or parties[side] != uid:
        denied = meta.setdefault("publish_denied", set())
        if key not in denied:
            denied.add(key)
            logger.warning(
                "[Socket.io] %s (user=%s) is not trip %s's %s — position dropped",
                sid, uid, trip_id, "driver" if side == 1 else "rider",
            )
        # Out of the room only when no longer a party in any role: the
        # rider posing as the driver keeps hearing their own trip.
        room = f"trip:{trip_id}"
        if (room in meta.get("rooms", set())
                and (parties is None or uid not in parties)):
            try:
                staff = await _is_staff(uid)
            except Exception as e:
                logger.warning("[Socket.io] staff lookup failed for %s: %s", uid, e)
                staff = True  # unknown: leave it be, the next check retries
            if not staff:
                await sio.leave_room(sid, room)
                meta["rooms"].discard(room)
                logger.warning("[Socket.io] %s (user=%s) removed from %s — "
                               "no longer on that trip", sid, uid, room)
        return False
    ok[key] = _clock() + _PUBLISH_OK_TTL_S
    return True

# Quick lookups
_drivers_online: Set[str] = set()
_riders_online: Set[str] = set()


# ═══════════════════════════════════════════════════════════════════════
#  Lifecycle
# ═══════════════════════════════════════════════════════════════════════

@sio.event
async def connect(sid: str, environ: dict, auth: Optional[dict] = None):
    """Client connected — validate JWT immediately; reject unauthenticated connections.

    The token can be provided either:
      1. In the handshake query string: ?token=<jwt>
      2. In the auth payload during the Socket.io handshake

    Unauthenticated connections are rejected to prevent socket exhaustion attacks.
    """
    logger.info("[Socket.io] Connect: %s", sid)

    # Try to extract token from query string or auth payload
    token = ""
    if auth and isinstance(auth, dict):
        token = auth.get("token", "")
    if not token and environ:
        # Query-string fallback, kept only for app versions still in the
        # wild. It is the insecure path: the query string is part of the
        # request line, so uvicorn's access log prints the whole JWT in
        # clear text. Warn every time one arrives so the tail of old
        # clients is visible and this branch can eventually be deleted.
        query_string = environ.get("QUERY_STRING", "")
        if query_string:
            from urllib.parse import parse_qs
            params = parse_qs(query_string)
            token = params.get("token", [""])[0]
            if token:
                logger.warning(
                    "[Socket.io] %s sent its token in the query string — that "
                    "token is now in the access log. Client needs updating.",
                    sid,
                )

    # Reject connections without a valid token — no anonymous access
    if not token or token == "null":
        logger.warning("[Socket.io] Rejected anonymous connection: %s", sid)
        await sio.emit("auth_error", {"message": "Authentication required"}, to=sid)
        return False

    if not _JWT_SECRET:
        logger.error("[Socket.io] JWT secret not configured — rejecting auth")
        await sio.emit("auth_error", {"message": "Server misconfigured"}, to=sid)
        return False

    try:
        from utils.security import decode_access_token  # same grace as REST
        payload = decode_access_token(token)
        user_id = int(payload["sub"])
    except (jwt.InvalidTokenError, ValueError, KeyError) as e:
        logger.warning("[Socket.io] Invalid JWT from %s: %s", sid, e)
        await sio.emit("auth_error", {"message": "Invalid or expired token"}, to=sid)
        return False

    # Store metadata immediately so the connection is usable without
    # requiring a separate 'authenticate' event.
    _connection_meta[sid] = {"user_id": user_id, "role": None, "rooms": set()}
    await sio.enter_room(sid, f"user:{user_id}")
    logger.info("[Socket.io] Authenticated on connect: %s user=%s", sid, user_id)
    return True


@sio.event
async def disconnect(sid: str):
    """Clean up registry."""
    meta = _connection_meta.pop(sid, None)
    if meta:
        _drivers_online.discard(sid)
        _riders_online.discard(sid)
        logger.info(
            "[Socket.io] Disconnect: %s (user=%s)",
            sid, meta.get("user_id"),
        )


# ═══════════════════════════════════════════════════════════════════════
#  Auth
# ═══════════════════════════════════════════════════════════════════════

@sio.event
async def authenticate(sid: str, data: dict):
    """Client must emit this immediately after connect.

    Payload:
        {"token": "<jwt>", "user_type": "driver|rider|dispatch"}
    """
    token = data.get("token", "")
    user_type = data.get("user_type", "")

    if not _JWT_SECRET:
        logger.error("[Socket.io] JWT secret not configured — rejecting auth")
        await sio.emit("auth_error", {"reason": "server_misconfig"}, to=sid)
        return

    try:
        from utils.security import decode_access_token  # same grace as REST
        payload = decode_access_token(token)
        user_id = int(payload["sub"])
    except (jwt.InvalidTokenError, ValueError, KeyError) as e:
        logger.warning("[Socket.io] Invalid JWT from %s: %s", sid, e)
        await sio.emit("auth_error", {"reason": "invalid_token"}, to=sid)
        # Do NOT force disconnect — let the client handle the auth_error
        # and decide whether to reconnect with a fresh token.
        # Forced disconnect causes a reconnect loop storm.
        return

    # Store metadata
    meta = _connection_meta.get(sid)
    if meta is None:
        return  # stale
    meta["user_id"] = user_id
    meta["role"] = user_type

    # Join user-specific room for targeted pushes
    await sio.enter_room(sid, f"user:{user_id}")

    if user_type == "driver":
        _drivers_online.add(sid)
    elif user_type == "rider":
        _riders_online.add(sid)

    logger.info("[Socket.io] Authenticated: %s user=%s role=%s", sid, user_id, user_type)
    await sio.emit("authenticated", {"status": "success", "user_id": user_id}, to=sid)


# ═══════════════════════════════════════════════════════════════════════
#  Trip rooms
# ═══════════════════════════════════════════════════════════════════════

@sio.event
async def join_trip(sid: str, data: dict):
    """Join a trip room to receive real-time updates.

    Payload: {"trip_id": 123}
    """
    trip_id = data.get("trip_id") if isinstance(data, dict) else data
    if trip_id is None:
        await sio.emit("error", {"reason": "missing_trip_id"}, to=sid)
        return
    tid = _as_trip_id(trip_id)
    meta = _connection_meta.get(sid)
    if tid is None or meta is None:
        await sio.emit("error", {"reason": "invalid_trip"}, to=sid)
        return

    # Only the trip's own rider and driver (or staff) hear its live
    # positions and chat. Fails closed: the rider app re-arms its RTDB
    # feed when the socket stays quiet.
    uid = meta.get("user_id")
    try:
        parties = await _trip_parties(tid)
        allowed = parties is not None and (
            uid in parties or await _is_staff(uid))
    except Exception as e:
        logger.warning("[Socket.io] join trip %s lookup failed: %s", tid, e)
        allowed = False
    if not allowed:
        logger.warning("[Socket.io] %s (user=%s) refused room trip:%s",
                       sid, uid, tid)
        await sio.emit("error", {"reason": "forbidden"}, to=sid)
        return

    room = f"trip:{tid}"
    await sio.enter_room(sid, room)
    meta["rooms"].add(room)

    logger.info("[Socket.io] %s joined %s", sid, room)
    await sio.emit("trip_joined", {"trip_id": trip_id}, to=sid)


@sio.event
async def leave_trip(sid: str, data: dict):
    """Leave a trip room."""
    trip_id = data.get("trip_id") if isinstance(data, dict) else data
    if trip_id is None:
        return
    # Same id as join_trip used ("sql_42" and 42 are one room), or the
    # socket stays in the room it asked to leave.
    tid = _as_trip_id(trip_id)
    if tid is None:
        return

    room = f"trip:{tid}"
    await sio.leave_room(sid, room)

    meta = _connection_meta.get(sid)
    if meta:
        meta["rooms"].discard(room)

    logger.info("[Socket.io] %s left %s", sid, room)


# ═══════════════════════════════════════════════════════════════════════
#  Driver GPS
# ═══════════════════════════════════════════════════════════════════════

@sio.event
async def driver_location(sid: str, data: dict):
    """Receive driver GPS update and broadcast to trip room.

    Expected payload:
    {
        "trip_id": 123,
        "lat": 34.0522,
        "lng": -118.2437,
        "heading": 90.5,
        "speed": 15.3,
        "timestamp": 1704067200000,
        "captured_at": 1704067199600  # optional, GPS fix capture time (ms)
    }
    """
    trip_id = data.get("trip_id")
    tid = _as_trip_id(trip_id)
    # Only the trip's own driver moves its car on the rider's map.
    if tid is None or not await _may_publish(sid, tid, 1):
        return

    room = f"trip:{tid}"
    payload = {
        "trip_id": trip_id,
        "lat": data.get("lat"),
        "lng": data.get("lng"),
        "heading": data.get("heading", 0),
        "speed": data.get("speed", 0),
        "timestamp": data.get("timestamp", int(time.time() * 1000)),
    }
    # GPS capture time (client clock). The rider's motion engine paces the
    # car's glide by this, not by send time — and re-sends of the same fix
    # share one captured_at, so the rider dedups them. Optional: old app
    # builds don't send it and the rider falls back to `timestamp`.
    captured_at = data.get("captured_at")
    if isinstance(captured_at, (int, float)) and captured_at > 0:
        payload["captured_at"] = captured_at

    await sio.emit("driver_location_update", payload, room=room, skip_sid=sid)
    # The panel's maps follow this same fix (owner 2026-11-17: while he
    # navigates, the app's heartbeat repeats the reading from before it
    # started navigating; this relay is the live one) - driver_live_fix.py.
    try:
        from services.driver_live_fix import note_trip_fix
        await note_trip_fix((_connection_meta.get(sid) or {}).get("user_id"),
                            payload["lat"], payload["lng"], payload["heading"],
                            payload["speed"], captured_at)
    except Exception as e:
        logger.warning("[Socket.io] panel live-fix feed failed: %s", e)
    # The rider's shared link reads the newest fix (shared_trip_fix.py).
    from services.shared_trip_fix import remember_fix
    await remember_fix(tid, payload["lat"], payload["lng"],
                       payload["heading"], payload["speed"])


@sio.event
async def rider_location(sid: str, data: dict):
    """Receive rider GPS update and broadcast to trip room.

    The mirror of driver_location, for the pickup window (user spec
    2026-08-22): the driver's navigation view paints the rider as a gold
    walking figure so a rider who moved away from the pin is still found.
    The rider app only publishes while the trip is pre-pickup and honours
    its privacy toggle client-side; the relay stays dumb on purpose, same
    as the driver's.

    Expected payload: same shape as driver_location.
    """
    trip_id = data.get("trip_id")
    tid = _as_trip_id(trip_id)
    # Only the trip's own rider shows up on the driver's map.
    if tid is None or not await _may_publish(sid, tid, 0):
        return

    room = f"trip:{tid}"
    payload = {
        "trip_id": trip_id,
        "lat": data.get("lat"),
        "lng": data.get("lng"),
        "heading": data.get("heading", 0),
        "speed": data.get("speed", 0),
        "timestamp": data.get("timestamp", int(time.time() * 1000)),
    }
    # Same captured_at contract as the driver path: the driver-side motion
    # engine paces the figure's glide by fix capture time and dedups
    # re-sends of the same fix.
    captured_at = data.get("captured_at")
    if isinstance(captured_at, (int, float)) and captured_at > 0:
        payload["captured_at"] = captured_at

    await sio.emit("rider_location_update", payload, room=room, skip_sid=sid)


# ═══════════════════════════════════════════════════════════════════════
#  Trip status
# ═══════════════════════════════════════════════════════════════════════

@sio.event
async def trip_status(sid: str, data: dict):
    """Receive trip status update and broadcast to trip room.

    Expected payload:
    {
        "trip_id": 123,
        "status": "arrived",
        "timestamp": 1704067200000
    }
    """
    trip_id = data.get("trip_id")
    status = data.get("status")
    if trip_id is None or status is None:
        return
    tid = _as_trip_id(trip_id)
    # The rider app acts on these (a "completed" moves it to rating): only
    # the trip's own driver may announce one (2026-11-03 review). No app
    # build sends it today; the server's own emit_trip_status is unaffected.
    if tid is None or not await _may_publish(sid, tid, 1):
        return

    room = f"trip:{tid}"
    payload = {
        "trip_id": trip_id,
        "status": status,
        "timestamp": data.get("timestamp", int(time.time() * 1000)),
    }

    await sio.emit("trip_status_update", payload, room=room)
    logger.info("[Socket.io] Trip %s status → %s", trip_id, status)


# ═══════════════════════════════════════════════════════════════════════
#  Helper emitters (called from REST routers / agents)
# ═══════════════════════════════════════════════════════════════════════

async def emit_driver_location(
    trip_id: int,
    lat: float,
    lng: float,
    heading: float = 0.0,
    speed: float = 0.0,
) -> None:
    """Emit driver location from backend code (e.g. after REST update)."""
    await sio.emit(
        "driver_location_update",
        {
            "trip_id": trip_id,
            "lat": lat,
            "lng": lng,
            "heading": heading,
            "speed": speed,
            "timestamp": int(time.time() * 1000),
        },
        room=f"trip:{trip_id}",
    )


async def emit_trip_status(
    trip_id: int,
    status: str,
    extra: Optional[dict] = None,
) -> None:
    """Emit trip status change from backend code."""
    payload = {
        "trip_id": trip_id,
        "status": status,
        "timestamp": int(time.time() * 1000),
    }
    if extra:
        payload.update(extra)
    await sio.emit("trip_status_update", payload, room=f"trip:{trip_id}")


async def notify_rider_ride_changed(rider_id, trip_id, status) -> None:
    """One of this rider's rides changed (2026-12-13, owner: "debe
    actualizarse en tiempo real sin necesidad de cerrar y abrir la
    aplicación"). Sent to the rider's own room: Inicio, the reservation page
    and Programar re-read the ride at once — a reservation that started opens
    even when the push is late or never comes. Ids and status only."""
    if not rider_id:
        return
    try:
        await sio.emit(
            "ride_changed",
            {"trip_id": trip_id, "status": status,
             "timestamp": int(time.time() * 1000)},
            room=f"user:{int(rider_id)}",
        )
    except Exception as e:
        logger.warning("[Socket.io] ride_changed for rider %s failed: %s", rider_id, e)


async def notify_user(user_id: int, event: str, data: dict) -> None:
    """Send a targeted notification to a specific user."""
    await sio.emit(event, data, room=f"user:{user_id}")


async def notify_driver_assigned(trip_id: int, driver_id: int, driver_info: dict) -> None:
    """Notify rider that a driver has been assigned."""
    await sio.emit(
        "driver_assigned",
        {"trip_id": trip_id, "driver_id": driver_id, **driver_info},
        room=f"trip:{trip_id}",
    )


async def emit_chat_message(trip_id: int, sender_id: int, sender_role: str, message: str, timestamp: int) -> None:
    """Broadcast a chat message to all participants in a trip room.

    Used as a sub-100ms real-time channel alongside Firebase RTDB.
    When both rider and driver have the app open, Socket.IO delivers
    the message instantly without waiting for RTDB sync.
    """
    await sio.emit(
        "chat_message",
        {
            "trip_id": trip_id,
            "sender_id": sender_id,
            "sender_role": sender_role,
            "message": message,
            "timestamp": timestamp,
        },
        room=f"trip:{trip_id}",
    )


# ═══════════════════════════════════════════════════════════════════════
#  Metrics / health
# ═══════════════════════════════════════════════════════════════════════

def get_stats() -> dict:
    return {
        "total_connections": len(_connection_meta),
        "drivers_online": len(_drivers_online),
        "riders_online": len(_riders_online),
        "active_trip_rooms": len(
            {r for sid in _connection_meta for r in _connection_meta[sid].get("rooms", set())
             if r.startswith("trip:")}
        ),
    }
