"""How far a rider can book (owner 2026-12-12, "el límite para pedir viaje
quiero que sea más de 1500 millas como dropoff"). It was 500 miles and 12
hours — a 1,600-mile trip got "A valid route under 500 miles is required".
Now any road trip across the lower 48 (≤ 3,500 mi, ≤ 4,000 min) prices."""
import pytest
from httpx import AsyncClient

from services import rider_pricing
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio


def _headers(token: str) -> dict:
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


# Miami → Denver-ish: far beyond the old 500-mile wall.
_BODY = {
    "pickup_lat": 25.77,
    "pickup_lng": -80.19,
    "dropoff_lat": 39.74,
    "dropoff_lng": -104.99,
}


def _route(miles: float, minutes: int):
    async def fake(request):
        return {
            "distance_miles": miles,
            "duration_minutes": minutes,
            "polyline": "",
            "routing_source": "test",
        }
    return fake


@pytest.mark.parametrize("miles,minutes", [
    (1600.0, 1500),   # past 1,500 mi and past the old 12 h
    (3400.0, 3300),   # Key West → Seattle class
])
async def test_long_trips_price(client: AsyncClient, test_rider, monkeypatch,
                                miles, minutes):
    _, token = test_rider
    monkeypatch.setattr(rider_pricing, "route_metrics", _route(miles, minutes))
    resp = await client.post("/pricing/quote", json=_BODY, headers=_headers(token))
    assert resp.status_code == 200, resp.text
    data = resp.json()
    assert round(data["distance_miles"]) == round(miles)
    standard = next(q for q in data["quotes"] if q["tier"] == "standard")
    # Priced by the mile like any trip, not clamped.
    assert standard["original_total_cents"] > 100_000


@pytest.mark.parametrize("miles,minutes", [
    (3600.0, 3400),   # beyond the lower 48
    (1600.0, 5000),   # a router answer too slow to trust
])
async def test_beyond_the_cap_is_refused(client: AsyncClient, test_rider,
                                         monkeypatch, miles, minutes):
    _, token = test_rider
    monkeypatch.setattr(rider_pricing, "route_metrics", _route(miles, minutes))
    resp = await client.post("/pricing/quote", json=_BODY, headers=_headers(token))
    assert resp.status_code == 400, resp.text


def test_every_route_check_uses_the_same_cap():
    """The quote, a route change on a booked trip, the receipt and the
    no-show leg all read the one constant — no stray 500 left behind."""
    import inspect
    from routers import trips
    from services import fare_receipt, trip_route_pricing
    assert rider_pricing.MAX_ROUTE_MILES > 1500
    assert fare_receipt._MAX_ROUTE_MINUTES == rider_pricing.MAX_ROUTE_MINUTES
    for mod in (rider_pricing, trip_route_pricing, trips):
        src = inspect.getsource(mod)
        assert '["distance_miles"] <= 500' not in src
        assert '["duration_minutes"] <= 720' not in src
