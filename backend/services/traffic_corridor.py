"""Google's road choice with live traffic, for the DRIVER navigation (owner
2026-12-15: Google's traffic in Miami beats Mapbox's).

Mapbox keeps drawing the route — its steps/voice, maxspeed, intersections
(lights/stops, rule #53) and incidents (rule #130) only exist in a Mapbox
answer — but WHICH roads it takes comes from Google: we ask Google for the
fastest route now and hand the app 2–6 VIA points sampled along it. The app
passes them to Mapbox `driving-traffic` as SILENT waypoints (no legs, no
arrival steps), so Mapbox draws Google's corridor.

  1. Routes API v2 `computeRoutes` (TRAFFIC_AWARE_OPTIMAL, departure = now)
  2. legacy Directions (departure_time=now, traffic_model=best_guess) when
     the Routes API is denied on the key

Cost rule (owner): one Google call per navigation route computation, only
for drivers, never for rider quotes. A denial (API not enabled on the key,
billing off) is remembered for 10 minutes — until the owner enables the
API this is a quick, silent `available: false`. The key never goes into a
log line, a response or an exception message.
"""
from __future__ import annotations

import asyncio
import json
import logging
import math
import time
from collections import OrderedDict, deque
from typing import Optional
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request as UrlRequest, urlopen

ROUTES_URL = "https://routes.googleapis.com/directions/v2:computeRoutes"
DIRECTIONS_URL = "https://maps.googleapis.com/maps/api/directions/json"
# Billing: duration/distance/polyline are basic fields; TRAFFIC_AWARE_OPTIMAL
# is what makes the call "Compute Routes Pro". Never ask for
# travelAdvisory.speedReadingIntervals (that is the Enterprise SKU).
ROUTES_FIELD_MASK = ("routes.duration,routes.distanceMeters,"
                     "routes.polyline.encodedPolyline,routes.legs.polyline.encodedPolyline")

BUDGET_S = 2.2            # the app waits 2.5 s; Google gets the rest
DENIED_TTL_S = 600.0      # API not enabled / key refused / billing off
THROTTLED_TTL_S = 60.0    # quota answers
CACHE_TTL_S = 60.0        # a retry from the same spot never pays twice
CACHE_MAX = 500

EDGE_SKIP_M = 300.0       # no via in the first/last 300 m of a leg
MIN_USABLE_M = 500.0      # a leg needs this much road left to pin
VIA_SPACING_M = 4000.0    # roughly one via per 4 km
MIN_VIA, MAX_VIA = 2, 6
MIN_VIA_GAP_M = 300.0
STRAIGHT_LOOK_M = 25.0    # heading measured 25 m before / after the point
STRAIGHT_MAX_TURN = 15.0  # degrees — a via never sits on a corner or ramp
SEARCH_M = 150.0          # how far a via may slide to find a straight spot

# Per-driver ceiling on Google calls (per process; 4 workers).
PER_MINUTE = 6
PER_HOUR = 40

_routes_off_until = 0.0
_legacy_off_until = 0.0
_cache: "OrderedDict[str, tuple[float, dict]]" = OrderedDict()
_calls: dict[int, deque] = {}


def _api_key() -> str:
    try:
        from config import GOOGLE_MAPS_API_KEY
        return GOOGLE_MAPS_API_KEY or ""
    except Exception:
        return ""


# ── HTTP (sync, run in a thread; tests replace these two) ─────────────────

def _post_json(url: str, body: dict, headers: dict, timeout: float) -> tuple[int, dict]:
    data = json.dumps(body).encode()
    req = UrlRequest(url, data=data, method="POST",
                     headers={"Content-Type": "application/json", **headers})
    try:
        with urlopen(req, timeout=timeout) as resp:
            return resp.status, json.loads(resp.read().decode() or "{}")
    except HTTPError as exc:
        try:
            payload = json.loads(exc.read().decode() or "{}")
        except Exception:
            payload = {}
        return exc.code, payload


def _get_json(url: str, timeout: float) -> tuple[int, dict]:
    try:
        with urlopen(UrlRequest(url, method="GET"), timeout=timeout) as resp:
            return resp.status, json.loads(resp.read().decode() or "{}")
    except HTTPError as exc:
        try:
            payload = json.loads(exc.read().decode() or "{}")
        except Exception:
            payload = {}
        return exc.code, payload


# ── geometry ───────────────────────────────────────────────────────────────

def decode_polyline(encoded: str) -> list[tuple[float, float]]:
    """Google encoded polyline (precision 5) → [(lat, lng), …]."""
    points: list[tuple[float, float]] = []
    index = lat = lng = 0
    n = len(encoded or "")
    while index < n:
        for which in (0, 1):
            shift = result = 0
            while True:
                if index >= n:
                    return points
                b = ord(encoded[index]) - 63
                index += 1
                result |= (b & 0x1F) << shift
                shift += 5
                if b < 0x20:
                    break
            delta = ~(result >> 1) if result & 1 else result >> 1
            if which == 0:
                lat += delta
            else:
                lng += delta
        points.append((lat / 1e5, lng / 1e5))
    return points


def _dist_m(a: tuple[float, float], b: tuple[float, float]) -> float:
    r = 6371000.0
    p1, p2 = math.radians(a[0]), math.radians(b[0])
    dp = p2 - p1
    dl = math.radians(b[1] - a[1])
    h = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * r * math.asin(min(1.0, math.sqrt(h)))


def _bearing(a: tuple[float, float], b: tuple[float, float]) -> float:
    p1, p2 = math.radians(a[0]), math.radians(b[0])
    dl = math.radians(b[1] - a[1])
    y = math.sin(dl) * math.cos(p2)
    x = math.cos(p1) * math.sin(p2) - math.sin(p1) * math.cos(p2) * math.cos(dl)
    return (math.degrees(math.atan2(y, x)) + 360.0) % 360.0


def _turn(a: float, b: float) -> float:
    d = abs(a - b) % 360.0
    return 360.0 - d if d > 180.0 else d


class _Line:
    """A leg polyline measured in metres along it."""

    def __init__(self, pts: list[tuple[float, float]]):
        clean: list[tuple[float, float]] = []
        for p in pts:
            if not clean or _dist_m(clean[-1], p) > 0.5:
                clean.append(p)
        self.pts = clean
        self.cum = [0.0]
        for i in range(1, len(clean)):
            self.cum.append(self.cum[-1] + _dist_m(clean[i - 1], clean[i]))
        self.length = self.cum[-1] if self.cum else 0.0

    def at(self, s: float) -> tuple[float, float]:
        s = max(0.0, min(self.length, s))
        lo, hi = 0, len(self.cum) - 1
        while lo < hi - 1:
            mid = (lo + hi) // 2
            if self.cum[mid] <= s:
                lo = mid
            else:
                hi = mid
        seg = self.cum[hi] - self.cum[lo]
        t = 0.0 if seg <= 0 else (s - self.cum[lo]) / seg
        a, b = self.pts[lo], self.pts[hi]
        return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)

    def heading(self, s0: float, s1: float) -> float:
        return _bearing(self.at(s0), self.at(s1))


def _straight_spot(line: _Line, target: float, lo: float, hi: float) -> Optional[float]:
    """The nearest place to [target] (within ±SEARCH_M, inside [lo, hi])
    where the road runs straight for 25 m each way — never a corner, a ramp
    curve or a roundabout, where Mapbox could snap onto the cross street."""
    step = 10.0
    for k in range(int(SEARCH_M / step) + 1):
        for s in ((target,) if k == 0 else (target + k * step, target - k * step)):
            if s < lo or s > hi:
                continue
            before = line.heading(s - STRAIGHT_LOOK_M, s)
            after = line.heading(s, s + STRAIGHT_LOOK_M)
            if _turn(before, after) <= STRAIGHT_MAX_TURN:
                return s
    return None


def via_points(legs: list[list[tuple[float, float]]]) -> list[dict]:
    """2–6 via points along the legs' polylines, evenly spread by distance,
    none in the first/last 300 m of a leg, each on a straight stretch with
    the direction of travel there (Mapbox `bearings`, so it never snaps to
    the opposite carriageway). `leg` = which leg it belongs to (0 = origin
    to the first stop). Empty when the route is too short to pin."""
    lines = [_Line(p) for p in legs]
    usable = [max(0.0, ln.length - 2 * EDGE_SKIP_M) if len(ln.pts) >= 2 else 0.0
              for ln in lines]
    usable = [u if u >= MIN_USABLE_M else 0.0 for u in usable]
    total = sum(usable)
    if total <= 0:
        return []
    n = min(MAX_VIA, max(MIN_VIA, math.ceil(total / VIA_SPACING_M)))
    # Largest-remainder share per leg.
    raw = [n * u / total for u in usable]
    share = [int(r) for r in raw]
    for i in sorted(range(len(raw)), key=lambda i: raw[i] - share[i], reverse=True):
        if sum(share) >= n:
            break
        if usable[i] > 0:
            share[i] += 1
    out: list[dict] = []
    for leg_i, (line, u, k) in enumerate(zip(lines, usable, share)):
        if k <= 0 or u <= 0:
            continue
        lo, hi = EDGE_SKIP_M, line.length - EDGE_SKIP_M
        last_s = -1e9
        for j in range(k):
            target = lo + u * (j + 0.5) / k
            s = _straight_spot(line, target, lo, hi)
            if s is None or s - last_s < MIN_VIA_GAP_M:
                continue
            last_s = s
            lat, lng = line.at(s)
            out.append({
                "lat": round(lat, 6),
                "lng": round(lng, 6),
                "bearing": int(round(line.heading(s - 15.0, s + 15.0))) % 360,
                "leg": leg_i,
            })
    return out


# ── Google ─────────────────────────────────────────────────────────────────

def _latlng(p: dict) -> dict:
    return {"latitude": float(p["lat"]), "longitude": float(p["lng"])}


def _routes_body(origin: dict, destination: dict, waypoints: list[dict],
                 heading: Optional[float]) -> dict:
    o: dict = {"location": {"latLng": _latlng(origin)}}
    if heading is not None:
        # Leaving the way the car goes (a reroute): never a U-turn behind it.
        o["location"]["heading"] = int(round(heading)) % 360
    body = {
        "origin": o,
        "destination": {"location": {"latLng": _latlng(destination)}},
        "travelMode": "DRIVE",
        "routingPreference": "TRAFFIC_AWARE_OPTIMAL",
        "computeAlternativeRoutes": False,
        "polylineEncoding": "ENCODED_POLYLINE",
        "units": "METRIC",
    }
    if waypoints:
        # The rider's stops are real stopovers (via=false): one leg each.
        body["intermediates"] = [{"location": {"latLng": _latlng(w)}, "via": False}
                                 for w in waypoints]
    return body


def _parse_routes(payload: dict, n_waypoints: int) -> Optional[dict]:
    routes = payload.get("routes") or []
    if not routes:
        return None
    r = routes[0]
    meters = int(r.get("distanceMeters") or 0)
    dur = str(r.get("duration") or "").rstrip("s")
    try:
        seconds = int(float(dur)) if dur else 0
    except ValueError:
        seconds = 0
    legs = [decode_polyline(((leg.get("polyline") or {}).get("encodedPolyline")) or "")
            for leg in (r.get("legs") or [])]
    if len(legs) != n_waypoints + 1 or any(len(p) < 2 for p in legs):
        whole = decode_polyline(((r.get("polyline") or {}).get("encodedPolyline")) or "")
        # Without per-leg lines a multi-stop route cannot place its vias.
        legs = [whole] if n_waypoints == 0 and len(whole) >= 2 else []
    if meters <= 0 or not legs:
        return None
    return {"meters": meters, "seconds": seconds, "legs": legs}


def _legacy_url(origin: dict, destination: dict, waypoints: list[dict],
                heading: Optional[float], key: str) -> str:
    o = f"{float(origin['lat']):.6f},{float(origin['lng']):.6f}"
    if heading is not None:
        o = f"heading={int(round(heading)) % 360}:{o}"
    params = {
        "origin": o,
        "destination": f"{float(destination['lat']):.6f},{float(destination['lng']):.6f}",
        "mode": "driving",
        "departure_time": "now",
        "traffic_model": "best_guess",
        "key": key,
    }
    if waypoints:
        params["waypoints"] = "|".join(f"{float(w['lat']):.6f},{float(w['lng']):.6f}"
                                       for w in waypoints)
    return f"{DIRECTIONS_URL}?{urlencode(params)}"


def _parse_legacy(payload: dict, n_waypoints: int) -> Optional[dict]:
    routes = payload.get("routes") or []
    if not routes:
        return None
    legs_raw = routes[0].get("legs") or []
    if len(legs_raw) != n_waypoints + 1:
        return None
    meters = seconds = 0
    legs: list[list[tuple[float, float]]] = []
    for leg in legs_raw:
        meters += int((leg.get("distance") or {}).get("value") or 0)
        seconds += int(((leg.get("duration_in_traffic") or leg.get("duration") or {})
                        .get("value")) or 0)
        pts: list[tuple[float, float]] = []
        for step in leg.get("steps") or []:
            pts.extend(decode_polyline((step.get("polyline") or {}).get("points") or ""))
        legs.append(pts)
    if meters <= 0 or any(len(p) < 2 for p in legs):
        return None
    return {"meters": meters, "seconds": seconds, "legs": legs}


def _is_denial(status: int, payload: dict) -> bool:
    err = payload.get("error") if isinstance(payload, dict) else None
    if not isinstance(err, dict):
        err = {}
    if status in (401, 403) or err.get("status") in ("PERMISSION_DENIED", "UNAUTHENTICATED"):
        return True
    # A key Google does not know at all answers 400 API_KEY_INVALID.
    for d in err.get("details") or []:
        if isinstance(d, dict) and d.get("reason") == "API_KEY_INVALID":
            return True
    return False


async def _ask_routes(origin, destination, waypoints, heading, key, timeout) -> tuple[str, Optional[dict]]:
    """('ok', route) | ('denied', None) | ('throttled', None) | ('fail', None)."""
    loop = asyncio.get_running_loop()
    headers = {"X-Goog-Api-Key": key, "X-Goog-FieldMask": ROUTES_FIELD_MASK}
    body = _routes_body(origin, destination, waypoints, heading)
    status, payload = await asyncio.wait_for(
        loop.run_in_executor(None, _post_json, ROUTES_URL, body, headers, timeout),
        timeout=timeout + 0.1)
    if status == 200:
        route = _parse_routes(payload, len(waypoints))
        return ("ok", route) if route else ("fail", None)
    if _is_denial(status, payload):
        return "denied", None
    if status == 429:
        return "throttled", None
    return "fail", None


async def _ask_legacy(origin, destination, waypoints, heading, key, timeout) -> tuple[str, Optional[dict]]:
    loop = asyncio.get_running_loop()
    url = _legacy_url(origin, destination, waypoints, heading, key)
    status, payload = await asyncio.wait_for(
        loop.run_in_executor(None, _get_json, url, timeout), timeout=timeout + 0.1)
    st = str((payload or {}).get("status") or "")
    if status == 200 and st == "OK":
        route = _parse_legacy(payload, len(waypoints))
        return ("ok", route) if route else ("fail", None)
    if st in ("REQUEST_DENIED", "OVER_DAILY_LIMIT") or status in (401, 403):
        return "denied", None
    if st == "OVER_QUERY_LIMIT" or status == 429:
        return "throttled", None
    return "fail", None


# ── the one entry ──────────────────────────────────────────────────────────

def _cache_key(origin, destination, waypoints, heading) -> str:
    def p(x):
        return f"{float(x['lat']):.4f},{float(x['lng']):.4f}"
    h = "" if heading is None else str(int(round(heading / 45.0)) % 8)
    return "|".join([p(origin), p(destination), *[p(w) for w in waypoints], h])


def _allow_driver(driver_id: int, now: float) -> bool:
    q = _calls.setdefault(driver_id, deque())
    while q and now - q[0] > 3600:
        q.popleft()
    last_minute = sum(1 for t in q if now - t <= 60)
    if last_minute >= PER_MINUTE or len(q) >= PER_HOUR:
        return False
    q.append(now)
    return True


def _unavailable(reason: str) -> dict:
    return {"available": False, "reason": reason}


async def corridor(driver_id: int, origin: dict, destination: dict,
                   waypoints: list[dict], heading: Optional[float] = None) -> dict:
    """Google's fastest-with-traffic corridor as via points, or
    `{"available": false, "reason": …}`. Never raises."""
    global _routes_off_until, _legacy_off_until
    try:
        key = _api_key()
        if not key:
            return _unavailable("no_key")
        now = time.monotonic()
        if now < _routes_off_until and now < _legacy_off_until:
            return _unavailable("denied")
        ck = _cache_key(origin, destination, waypoints, heading)
        hit = _cache.get(ck)
        if hit and now - hit[0] <= CACHE_TTL_S:
            _cache.move_to_end(ck)
            return hit[1]
        if not _allow_driver(driver_id, now):
            return _unavailable("rate_limited")

        deadline = now + BUDGET_S
        route = None
        source = ""
        outcome = "fail"
        throttled = False
        for name, ask in (("google_routes", _ask_routes), ("google_directions", _ask_legacy)):
            off_until = _routes_off_until if name == "google_routes" else _legacy_off_until
            if time.monotonic() < off_until:
                continue
            left = deadline - time.monotonic()
            if left <= 0.2:
                break
            try:
                outcome, route = await ask(origin, destination, waypoints, heading, key, left)
            except Exception as exc:  # timeout, network — transient, no backoff
                outcome, route = "fail", None
                logging.info("[TrafficCorridor] %s failed: %s", name, type(exc).__name__)
            if outcome == "ok" and route:
                source = name
                break
            if outcome in ("denied", "throttled"):
                ttl = DENIED_TTL_S if outcome == "denied" else THROTTLED_TTL_S
                until = time.monotonic() + ttl
                if name == "google_routes":
                    _routes_off_until = until
                else:
                    _legacy_off_until = until
                throttled = throttled or outcome == "throttled"
                logging.warning("[TrafficCorridor] %s %s — paused %d s",
                                name, outcome, int(ttl))
                continue
            # A plain failure (no route, bad answer, timeout): the legacy API
            # is only the answer to a DENIED Routes API — never a second paid
            # call for the same route.
            break

        if not route:
            if time.monotonic() < _routes_off_until and time.monotonic() < _legacy_off_until:
                return _unavailable("throttled" if throttled else "denied")
            return _unavailable("no_route")
        out = {
            "available": True,
            "source": source,
            "duration_s": int(route["seconds"]),
            "distance_m": int(route["meters"]),
            "via": via_points(route["legs"]),
        }
        _cache[ck] = (time.monotonic(), out)
        _cache.move_to_end(ck)
        while len(_cache) > CACHE_MAX:
            _cache.popitem(last=False)
        logging.info("[TrafficCorridor] driver=%s %s %.1f km %d s via=%d",
                     driver_id, source, out["distance_m"] / 1000.0,
                     out["duration_s"], len(out["via"]))
        return out
    except Exception as exc:
        logging.warning("[TrafficCorridor] unexpected %s", type(exc).__name__)
        return _unavailable("error")


def reset() -> None:
    """Tests: forget denials, cache and per-driver counters."""
    global _routes_off_until, _legacy_off_until
    _routes_off_until = 0.0
    _legacy_off_until = 0.0
    _cache.clear()
    _calls.clear()
