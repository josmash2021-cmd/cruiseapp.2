"""The price's road route (2026-12-04): Google Directions answers
REQUEST_DENIED since 2026-11-19 and every quote fell to a straight line.
Mapbox first, OSRM when Mapbox does not answer, the straight line last."""
import pytest

from services import rider_pricing, road_route

pytestmark = pytest.mark.asyncio

REQ = {"pickup_lat": 33.5047, "pickup_lng": -86.8869, "dropoff_lat": 33.5631, "dropoff_lng": -86.7425}


async def test_mapbox_route_prices_the_trip(monkeypatch):
    seen = []

    def fake(url):
        seen.append(url.split("?")[0])
        return {"code": "Ok", "routes": [{"distance": 18823.1, "duration": 1042.5, "geometry": "abc"}]}

    monkeypatch.setattr(road_route, "_get", fake)
    monkeypatch.setattr("services.pickup_eta._mapbox_token", lambda: "pk.test")
    out = await rider_pricing.route_metrics(REQ)
    assert out["routing_source"] == "mapbox"
    assert round(out["distance_miles"], 1) == 11.7 and out["duration_minutes"] == 17
    assert out["polyline"] == "abc"
    assert "api.mapbox.com/directions/v5/mapbox/driving-traffic" in seen[0]


async def test_osrm_when_mapbox_fails_then_straight_line(monkeypatch):
    def fake(url):
        if "mapbox" in url:
            raise OSError("down")
        return {"code": "Ok", "routes": [{"distance": 18000, "duration": 1000, "geometry": "xyz"}]}

    monkeypatch.setattr(road_route, "_get", fake)
    monkeypatch.setattr("services.pickup_eta._mapbox_token", lambda: "pk.test")
    out = await rider_pricing.route_metrics(REQ)
    assert out["routing_source"] == "osrm"

    def dead(url):
        raise OSError("down")

    monkeypatch.setattr(road_route, "_get", dead)
    monkeypatch.setattr(rider_pricing, "GOOGLE_MAPS_API_KEY", "")
    out = await rider_pricing.route_metrics(REQ)
    assert out["routing_source"] == "haversine"
