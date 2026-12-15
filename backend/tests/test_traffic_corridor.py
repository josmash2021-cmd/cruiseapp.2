"""Google's traffic corridor for the driver navigation (owner 2026-12-15).

POST /routing/traffic-corridor asks Google (Routes API v2, legacy Directions
when the Routes API is denied) for the fastest route now and returns 2–6 via
points along it; the app hands them to Mapbox as silent waypoints. Until the
owner enables the API on the key it is a quick `available: false`. No test
reaches Google: the two HTTP helpers are faked.
"""
import math

import pytest

from services import traffic_corridor as tc
from tests.conftest import _make_auth_headers

ORIGIN = {"lat": 25.9850, "lng": -80.1485}      # Hallandale
DEST = {"lat": 25.7900, "lng": -80.1300}        # Miami Beach


def _encode(points):
    """Google polyline encoder (precision 5) for the fixtures."""
    out = []
    plat = plng = 0
    for lat, lng in points:
        ilat, ilng = int(round(lat * 1e5)), int(round(lng * 1e5))
        for d in (ilat - plat, ilng - plng):
            v = ~(d << 1) if d < 0 else d << 1
            while v >= 0x20:
                out.append(chr((0x20 | (v & 0x1F)) + 63))
                v >>= 5
            out.append(chr(v + 63))
        plat, plng = ilat, ilng
    return "".join(out)


def _straight_south(start, km, step_m=50.0):
    lat, lng = start
    n = int(km * 1000 / step_m)
    return [(lat - i * step_m / 111_195.0, lng) for i in range(n + 1)]


ROUTE_PTS = _straight_south((25.9850, -80.1485), 22.0)


def _routes_ok(pts=ROUTE_PTS, meters=22000, seconds="1500s", legs=None):
    legs = legs if legs is not None else [pts]
    return 200, {"routes": [{
        "distanceMeters": meters, "duration": seconds,
        "polyline": {"encodedPolyline": _encode(pts)},
        "legs": [{"polyline": {"encodedPolyline": _encode(p)}} for p in legs],
    }]}


@pytest.fixture(autouse=True)
def fresh(monkeypatch):
    tc.reset()
    monkeypatch.setattr(tc, "_api_key", lambda: "test-google-key")
    yield
    tc.reset()


def _driver_headers(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


@pytest.mark.asyncio
async def test_routes_api_gives_vias_on_the_route(monkeypatch):
    seen = {}

    def post(url, body, headers, timeout):
        seen.update(url=url, body=body, headers=headers, timeout=timeout)
        return _routes_ok()

    def get(url, timeout):
        raise AssertionError("legacy Directions must not be called when Routes answers")

    monkeypatch.setattr(tc, "_post_json", post)
    monkeypatch.setattr(tc, "_get_json", get)
    out = await tc.corridor(7, ORIGIN, DEST, [])
    assert out["available"] is True and out["source"] == "google_routes"
    assert out["duration_s"] == 1500 and out["distance_m"] == 22000
    assert seen["url"].endswith("/directions/v2:computeRoutes")
    assert seen["body"]["routingPreference"] == "TRAFFIC_AWARE_OPTIMAL"
    assert "departureTime" not in seen["body"]  # unset = now (a past time is an error)
    assert seen["headers"]["X-Goog-FieldMask"].startswith(
        "routes.duration,routes.distanceMeters,routes.polyline.encodedPolyline")
    assert "speedReadingIntervals" not in seen["headers"]["X-Goog-FieldMask"]
    assert seen["timeout"] <= 2.5
    via = out["via"]
    assert 2 <= len(via) <= 6
    total = 22000
    for v in via:
        # On the polyline (straight south along lng −80.1485)…
        assert abs(v["lng"] - (-80.1485)) < 1e-4
        # …never in the first/last 300 m…
        d_start = (ORIGIN["lat"] - v["lat"]) * 111_195.0
        assert 300 - 1 <= d_start <= total - 300 + 1
        # …with the direction of travel (south).
        assert v["bearing"] == 180 and v["leg"] == 0


@pytest.mark.asyncio
async def test_heading_and_stops_reach_google(monkeypatch):
    seen = {}
    stop = {"lat": 25.90, "lng": -80.1485}
    leg1 = [p for p in ROUTE_PTS if p[0] >= 25.90]
    leg2 = [p for p in ROUTE_PTS if p[0] <= 25.90]

    def post(url, body, headers, timeout):
        seen["body"] = body
        return _routes_ok(legs=[leg1, leg2])

    monkeypatch.setattr(tc, "_post_json", post)
    out = await tc.corridor(7, ORIGIN, DEST, [stop], heading=181.6)
    o = seen["body"]["origin"]["location"]
    assert o["heading"] == 182
    inter = seen["body"]["intermediates"]
    assert inter == [{"location": {"latLng": {"latitude": 25.90, "longitude": -80.1485}},
                      "via": False}]
    legs = {v["leg"] for v in out["via"]}
    assert legs == {0, 1}, "each stop leg gets its own vias"
    # In route order: leg 0's vias before the stop, leg 1's after.
    for v in out["via"]:
        assert (v["lat"] > 25.90) == (v["leg"] == 0)


@pytest.mark.asyncio
async def test_denied_routes_api_falls_to_legacy_directions(monkeypatch):
    calls = {"post": 0, "get": 0}

    def post(url, body, headers, timeout):
        calls["post"] += 1
        return 403, {"error": {"code": 403, "status": "PERMISSION_DENIED",
                               "message": "Routes API has not been used in project"}}

    def get(url, timeout):
        calls["get"] += 1
        assert "departure_time=now" in url and "traffic_model=best_guess" in url
        leg = {"distance": {"value": 22000}, "duration": {"value": 1300},
               "duration_in_traffic": {"value": 1600},
               "steps": [{"polyline": {"points": _encode(ROUTE_PTS)}}]}
        return 200, {"status": "OK", "routes": [{"legs": [leg]}]}

    monkeypatch.setattr(tc, "_post_json", post)
    monkeypatch.setattr(tc, "_get_json", get)
    out = await tc.corridor(7, ORIGIN, DEST, [])
    assert out["available"] and out["source"] == "google_directions"
    assert out["duration_s"] == 1600, "the traffic duration, not the free-flow one"
    assert len(out["via"]) >= 2
    # The denial is remembered: the next route goes straight to legacy.
    await tc.corridor(7, {"lat": 25.98, "lng": -80.1485}, DEST, [])
    assert calls == {"post": 1, "get": 2}


@pytest.mark.asyncio
async def test_both_denied_is_a_quiet_no_op_for_ten_minutes(monkeypatch):
    calls = {"n": 0}

    def post(url, body, headers, timeout):
        calls["n"] += 1
        return 403, {"error": {"status": "PERMISSION_DENIED"}}

    def get(url, timeout):
        calls["n"] += 1
        return 200, {"status": "REQUEST_DENIED", "error_message": "not authorized"}

    monkeypatch.setattr(tc, "_post_json", post)
    monkeypatch.setattr(tc, "_get_json", get)
    out = await tc.corridor(7, ORIGIN, DEST, [])
    assert out == {"available": False, "reason": "denied"}
    assert calls["n"] == 2
    for i in range(5):
        out = await tc.corridor(8 + i, {"lat": 25.9 + i / 100, "lng": -80.14}, DEST, [])
        assert out == {"available": False, "reason": "denied"}
    assert calls["n"] == 2, "a denied key is not asked again for 10 minutes"


@pytest.mark.asyncio
async def test_no_key_and_failures_never_raise(monkeypatch):
    monkeypatch.setattr(tc, "_api_key", lambda: "")
    assert (await tc.corridor(7, ORIGIN, DEST, [])) == {"available": False, "reason": "no_key"}

    monkeypatch.setattr(tc, "_api_key", lambda: "k")

    def boom(*a, **k):
        raise OSError("network down")

    monkeypatch.setattr(tc, "_post_json", boom)
    monkeypatch.setattr(tc, "_get_json", lambda *a, **k: pytest.fail("no second paid call"))
    out = await tc.corridor(7, ORIGIN, DEST, [])
    assert out == {"available": False, "reason": "no_route"}


@pytest.mark.asyncio
async def test_slow_google_is_cut_at_the_budget(monkeypatch):
    import time as _time

    def slow(url, body, headers, timeout):
        _time.sleep(timeout + 0.5)
        return _routes_ok()

    monkeypatch.setattr(tc, "BUDGET_S", 0.4)
    monkeypatch.setattr(tc, "_post_json", slow)
    monkeypatch.setattr(tc, "_get_json", lambda *a, **k: pytest.fail("no legacy call"))
    t0 = _time.monotonic()
    out = await tc.corridor(7, ORIGIN, DEST, [])
    assert _time.monotonic() - t0 < 1.0
    assert out["available"] is False


@pytest.mark.asyncio
async def test_same_spot_is_cached_and_drivers_are_rate_limited(monkeypatch):
    calls = {"n": 0}

    def post(url, body, headers, timeout):
        calls["n"] += 1
        return _routes_ok()

    monkeypatch.setattr(tc, "_post_json", post)
    a = await tc.corridor(7, ORIGIN, DEST, [])
    b = await tc.corridor(7, ORIGIN, DEST, [])
    assert a == b and calls["n"] == 1, "a retry from the same spot is not paid twice"
    for i in range(1, tc.PER_MINUTE):
        await tc.corridor(7, {"lat": 25.98 - i / 100, "lng": -80.1485}, DEST, [])
    assert calls["n"] == tc.PER_MINUTE
    out = await tc.corridor(7, {"lat": 25.5, "lng": -80.1485}, DEST, [])
    assert out == {"available": False, "reason": "rate_limited"}
    assert calls["n"] == tc.PER_MINUTE
    # Another driver is not held back by him.
    out = await tc.corridor(9, {"lat": 25.5, "lng": -80.1485}, DEST, [])
    assert out["available"] is True


@pytest.mark.asyncio
async def test_short_route_has_no_vias(monkeypatch):
    pts = _straight_south((25.9850, -80.1485), 0.9)
    monkeypatch.setattr(tc, "_post_json", lambda *a, **k: _routes_ok(pts=pts, meters=900))
    out = await tc.corridor(7, ORIGIN, {"lat": pts[-1][0], "lng": pts[-1][1]}, [])
    assert out["available"] is True and out["via"] == []


def test_vias_avoid_corners():
    # 3 km east, a right-angle turn, 3 km south: no via within 25 m of the corner.
    east = [(25.80, -80.20 + i * 50 / (111_320 * math.cos(math.radians(25.8))))
            for i in range(61)]
    corner = east[-1]
    south = [(corner[0] - i * 50 / 111_195.0, corner[1]) for i in range(1, 61)]
    vias = tc.via_points([east + south])
    assert 2 <= len(vias) <= 6
    for v in vias:
        d = math.hypot((v["lat"] - corner[0]) * 111_195.0,
                       (v["lng"] - corner[1]) * 111_320 * math.cos(math.radians(25.8)))
        assert d > 20, "a via on a corner could snap onto the cross street"
        assert v["bearing"] in (90, 180)


def test_decode_polyline_roundtrip():
    pts = [(25.98501, -80.14853), (25.9, -80.2), (25.79, -80.13)]
    out = tc.decode_polyline(_encode(pts))
    assert all(abs(a[0] - b[0]) < 1e-5 and abs(a[1] - b[1]) < 1e-5 for a, b in zip(out, pts))
    # Google's documentation example.
    ex = tc.decode_polyline("_p~iF~ps|U_ulLnnqC_mqNvxq`@")
    assert ex == [(38.5, -120.2), (40.7, -120.95), (43.252, -126.453)]


@pytest.mark.asyncio
async def test_endpoint_drivers_only(client, test_rider, test_driver, monkeypatch):
    monkeypatch.setattr(tc, "_post_json", lambda *a, **k: _routes_ok())
    body = {"origin": ORIGIN, "destination": DEST, "heading": 90}
    _, rider_token = test_rider
    r = await client.post("/routing/traffic-corridor", json=body,
                          headers=_driver_headers(rider_token))
    assert r.status_code == 403
    _, driver_token = test_driver
    r = await client.post("/routing/traffic-corridor", json=body,
                          headers=_driver_headers(driver_token))
    assert r.status_code == 200, r.text
    data = r.json()
    assert data["available"] is True and len(data["via"]) >= 2
    assert "test-google-key" not in r.text


@pytest.mark.asyncio
async def test_endpoint_unavailable_is_200(client, test_driver, monkeypatch):
    monkeypatch.setattr(tc, "_api_key", lambda: "")
    _, token = test_driver
    r = await client.post("/routing/traffic-corridor",
                          json={"origin": ORIGIN, "destination": DEST},
                          headers=_driver_headers(token))
    assert r.status_code == 200 and r.json()["available"] is False


@pytest.mark.asyncio
async def test_key_never_logged(monkeypatch, caplog):
    def post(url, body, headers, timeout):
        return 403, {"error": {"status": "PERMISSION_DENIED"}}

    def get(url, timeout):
        return 200, {"status": "REQUEST_DENIED"}

    monkeypatch.setattr(tc, "_post_json", post)
    monkeypatch.setattr(tc, "_get_json", get)
    caplog.set_level("INFO")
    await tc.corridor(7, ORIGIN, DEST, [])
    assert "test-google-key" not in caplog.text
