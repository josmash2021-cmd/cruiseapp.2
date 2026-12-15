"""The route the driver's navigation is showing, for the panel's trip map
(owner 2026-12-14: "quiero ver la ruta exacta que está haciendo, cómo le
aparece a él en el mapa de navegación").

The driver app posts the line its navigation draws each time it changes
(first route, reroute, the leg flip at the pickup, a new stop or
destination) to POST /trips/{id}/nav-route (routers/trip_nav_route.py); the
panel's GET /admin/trips/{id}/live hands it back while it is fresh and
belongs to the leg the trip is on.

Redis, like services/shared_trip_fix.py: the server runs several worker
processes (UVICORN_WORKERS=4) and the driver's POST and the panel's GET
rarely land on the same one. No in-memory copy: a per-process store would
make the panel flip between the driver's route and its own suggestion from
one poll to the next. Without Redis nothing is kept and the panel draws its
own suggested route, as before — and that is logged, never silent.

Coordinates are never logged.
"""

from __future__ import annotations

import json
import logging
import math
import time
from datetime import datetime, timezone
from typing import Any, Optional, Sequence

from services.dispatch_sessions import _forget_redis, _get_redis

# A long trip can take hours; the panel only trusts the last 15 minutes.
ROUTE_TTL_SECONDS = 3 * 60 * 60
FRESH_SECONDS = 15 * 60
LEGS = ("pickup", "dropoff")
# The trip statuses a driver navigates in, and the leg each one is.
LEG_FOR_STATUS = {
    "accepted": "pickup",
    "driver_en_route": "pickup",
    "arrived": "pickup",
    "in_trip": "dropoff",
}
# After a Redis failure, stop trying for a while (each attempt can wait out
# a 2 s connect timeout), and say so once per outage.
_RETRY_AFTER_SECONDS = 30.0
_down_until = 0.0
_warned_down = False


def _key(trip_id: int) -> str:
    return f"cruise:nav-route:v1:{int(trip_id)}"


def _num(v: Any) -> Optional[float]:
    if isinstance(v, bool):
        return None
    try:
        f = float(v)
    except (TypeError, ValueError):
        return None
    return f if math.isfinite(f) else None


def _unavailable(client: Any, what: str) -> None:
    global _down_until, _warned_down
    _down_until = time.monotonic() + _RETRY_AFTER_SECONDS
    if client is not None:
        _forget_redis(client)
    if not _warned_down:
        _warned_down = True
        logging.warning("[NavRoute] store unavailable (%s): the panel shows its own "
                        "suggested route until it is back", what)


def _available() -> None:
    global _warned_down
    if _warned_down:
        _warned_down = False
        logging.info("[NavRoute] store available again")


async def remember_route(trip_id: int, driver_id: int, leg: str,
                         coords: Sequence[Sequence[float]],
                         eta_s: Optional[int] = None,
                         meters: Optional[float] = None) -> bool:
    """Keep the driver's newest route for this trip. True when it was
    stored. Never raises."""
    if leg not in LEGS or len(coords) < 2:
        return False
    if time.monotonic() < _down_until:
        return False
    row = {
        "leg": leg,
        "driver_id": int(driver_id),
        "coords": [[round(float(c[0]), 6), round(float(c[1]), 6)] for c in coords],
        "eta_s": int(eta_s) if eta_s is not None else None,
        "meters": round(float(meters), 1) if meters is not None else None,
        "at": datetime.now(timezone.utc).isoformat(),
    }
    client = None
    try:
        client = await _get_redis()
        await client.set(_key(trip_id), json.dumps(row, separators=(",", ":")),
                         ex=ROUTE_TTL_SECONDS)
    except Exception as exc:
        _unavailable(client, type(exc).__name__)
        return False
    _available()
    return True


def _age_seconds(at: Any, now: datetime) -> Optional[float]:
    try:
        t = datetime.fromisoformat(str(at))
    except (TypeError, ValueError):
        return None
    if t.tzinfo is None:
        t = t.replace(tzinfo=timezone.utc)
    return (now - t).total_seconds()


def _usable(raw: Any, driver_id: Optional[int], leg: Optional[str],
            now: datetime) -> Optional[tuple[dict, float]]:
    """(row, age in seconds) when the stored value is a route the panel may
    show: at most FRESH_SECONDS old, sent by [driver_id] (a reassigned trip
    never shows the old driver's line) and for [leg]; else None."""
    try:
        row = json.loads(raw) if raw else None
    except (TypeError, ValueError):
        return None
    if not isinstance(row, dict) or row.get("leg") not in LEGS:
        return None
    coords = row.get("coords")
    if not isinstance(coords, list) or len(coords) < 2:
        return None
    if leg is not None and row["leg"] != leg:
        return None
    if driver_id is not None and row.get("driver_id") != int(driver_id):
        return None
    age = _age_seconds(row.get("at"), now)
    if age is None or not (-60 <= age <= FRESH_SECONDS):
        return None
    return row, age


async def route_stamps(wanted: Sequence[tuple[int, int, str]], *,
                       now: Optional[datetime] = None) -> dict[int, str]:
    """For the Inicio and Mapa polls (owner 2026-12-14, drawing
    https://claude.ai/artifact/3yHLcHAqHwHpN2JNQfxamn): the `at` of each
    trip's route that latest_route would hand back — fresh, his, this leg —
    and nothing else; the panel asks GET /admin/trips/{id}/live for the
    coordinates only when that changes. [wanted] = (trip_id, driver_id, leg).
    One MGET for all of them. Never raises: without the store, no stamps."""
    wanted = [w for w in wanted if w[2] in LEGS]
    if not wanted or time.monotonic() < _down_until:
        return {}
    client = None
    try:
        client = await _get_redis()
        raws = await client.mget([_key(trip_id) for trip_id, _, _ in wanted])
    except Exception as exc:
        _unavailable(client, type(exc).__name__)
        return {}
    _available()
    at_now = now or datetime.now(timezone.utc)
    out: dict[int, str] = {}
    for (trip_id, driver_id, leg), raw in zip(wanted, raws or []):
        usable = _usable(raw, driver_id, leg, at_now)
        if usable is not None and usable[0].get("at"):
            out[int(trip_id)] = str(usable[0]["at"])
    return out


async def latest_route(trip_id: int, *, driver_id: Optional[int] = None,
                       leg: Optional[str] = None,
                       now: Optional[datetime] = None) -> Optional[dict]:
    """The stored route when it is at most FRESH_SECONDS old, was sent by
    [driver_id] (a reassigned trip never shows the old driver's line) and is
    for [leg]; else None. Never raises."""
    if time.monotonic() < _down_until:
        return None
    client = None
    try:
        client = await _get_redis()
        raw = await client.get(_key(trip_id))
    except Exception as exc:
        _unavailable(client, type(exc).__name__)
        return None
    _available()
    usable = _usable(raw, driver_id, leg, now or datetime.now(timezone.utc))
    if usable is None:
        return None
    row, age = usable
    coords = row["coords"]
    eta = _num(row.get("eta_s"))
    meters = _num(row.get("meters"))
    return {
        "leg": row["leg"],
        "coords": coords,
        "eta_s": int(eta) if eta is not None else None,
        "meters": meters,
        "at": row.get("at"),
        "age_s": round(max(0.0, age), 1),
    }
