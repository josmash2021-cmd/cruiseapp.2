"""The driving route between points, for the PRICE (owner 2026-12-04).

Google Directions answers REQUEST_DENIED on the key since 2026-11-19, so every
quote fell back to a straight line (miles × 2.5 for the minutes) — a price
for a distance nobody drives. Now:

  1. Mapbox Directions `driving-traffic` (live traffic; the same token the
     dispatch ETAs use, services/pickup_eta._mapbox_token)
  2. OSRM public router (free, no traffic) when Mapbox does not answer

Each returns meters, seconds and the overview polyline (precision 5, the
same encoding Google used). None = nobody answered; the caller keeps its
own last resort. The token never goes into a log line.
"""
import asyncio
import json
import logging
from urllib.parse import urlencode
from urllib.request import Request as UrlRequest, urlopen

_TIMEOUT_S = 6


def _get(url: str) -> dict:
    with urlopen(UrlRequest(url, method="GET"), timeout=_TIMEOUT_S) as response:
        return json.loads(response.read().decode())


def _coords(points) -> str:
    return ";".join(f"{float(lng):.6f},{float(lat):.6f}" for lat, lng in points)


def _first_route(payload: dict, source: str) -> dict | None:
    routes = payload.get("routes") or []
    if not routes:
        return None
    route = routes[0]
    meters = float(route.get("distance") or 0)
    seconds = float(route.get("duration") or 0)
    if meters <= 0:
        return None
    return {"meters": meters, "seconds": seconds,
            "polyline": route.get("geometry") or "", "source": source}


async def road_route(points) -> dict | None:
    """[(lat, lng), …] in driving order → {meters, seconds, polyline, source}."""
    if len(points) < 2:
        return None
    loop = asyncio.get_running_loop()
    coords = _coords(points)
    try:
        from services.pickup_eta import _mapbox_token
        token = _mapbox_token()
    except Exception:
        token = ""
    if token:
        url = (f"https://api.mapbox.com/directions/v5/mapbox/driving-traffic/{coords}?"
               + urlencode({"geometries": "polyline", "overview": "full", "access_token": token}))
        try:
            payload = await loop.run_in_executor(None, _get, url)
            route = _first_route(payload, "mapbox")
            if route:
                return route
            logging.warning("[RoadRoute] Mapbox answered without a route: %s", payload.get("code"))
        except Exception as exc:
            logging.warning("[RoadRoute] Mapbox failed: %s", type(exc).__name__)
    url = (f"https://router.project-osrm.org/route/v1/driving/{coords}?"
           + urlencode({"geometries": "polyline", "overview": "full"}))
    try:
        payload = await loop.run_in_executor(None, _get, url)
        route = _first_route(payload, "osrm")
        if route:
            return route
        logging.warning("[RoadRoute] OSRM answered without a route: %s", payload.get("code"))
    except Exception as exc:
        logging.warning("[RoadRoute] OSRM failed: %s", type(exc).__name__)
    return None
