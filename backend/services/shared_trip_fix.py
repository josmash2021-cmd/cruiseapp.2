"""The driver's latest fix for a trip, for the shared-trip web page.

The page a rider's link opens (static/shared_trip.html) used to read
users.lat/lng, which only the online heartbeat writes — every several
seconds, so the car jumped. During a trip the driver app sends every fix
over Socket.IO (services/socketio_service.driver_location, ~1/s while
moving); the handler keeps the newest one here and the page reads it.

Redis, because the server runs several worker processes and the socket
and the page's request rarely land on the same one. A short TTL: a link
must never show a position from a minute ago as if it were live.
"""

from __future__ import annotations

import json
import math
import time
from typing import Any, Optional

from services.dispatch_sessions import _forget_redis, _get_redis

FIX_TTL_SECONDS = 60
# Older than this, the page falls back to the heartbeat position.
FRESH_SECONDS = 20.0
# After a Redis failure, stop trying for a while: this runs on every fix
# and each attempt can wait out a 2 s connect timeout.
_RETRY_AFTER_SECONDS = 30.0
_down_until = 0.0


def _key(trip_id: int) -> str:
    return f"cruise:share-fix:{int(trip_id)}"


def _num(v: Any) -> Optional[float]:
    try:
        f = float(v)
    except (TypeError, ValueError):
        return None
    return f if math.isfinite(f) else None


def _unavailable(client: Any) -> None:
    global _down_until
    _down_until = time.monotonic() + _RETRY_AFTER_SECONDS
    if client is not None:
        _forget_redis(client)


async def remember_fix(trip_id: int, lat: Any, lng: Any, heading: Any = None,
                       speed: Any = None) -> None:
    """Keep the newest fix for this trip. Never raises."""
    la, ln = _num(lat), _num(lng)
    if la is None or ln is None or not (-90 <= la <= 90 and -180 <= ln <= 180):
        return
    if time.monotonic() < _down_until:
        return
    row = {"lat": la, "lng": ln, "heading": _num(heading), "speed": _num(speed),
           "at": time.time()}
    client = None
    try:
        client = await _get_redis()
        await client.set(_key(trip_id), json.dumps(row), ex=FIX_TTL_SECONDS)
    except Exception:
        _unavailable(client)


async def latest_fix(trip_id: int, now: Optional[float] = None) -> Optional[dict]:
    """The newest fix if it is fresh, else None. Never raises."""
    if time.monotonic() < _down_until:
        return None
    client = None
    try:
        client = await _get_redis()
        raw = await client.get(_key(trip_id))
    except Exception:
        _unavailable(client)
        return None
    try:
        row = json.loads(raw) if raw else None
    except (TypeError, ValueError):
        return None
    if not isinstance(row, dict) or _num(row.get("lat")) is None:
        return None
    age = (now if now is not None else time.time()) - float(row.get("at") or 0)
    if not 0 <= age <= FRESH_SECONDS:
        return None
    return {**row, "age": round(age, 2)}
