"""Shared trip links: they must resolve, and they must stop when the trip does."""

import os

import pytest

pytestmark = pytest.mark.asyncio


async def test_tracking_page_is_actually_served(client):
    """The link a rider sends must not land on a JSON error.

    Regression: the handler joined "static" onto its own routers/ directory,
    but the page lives one level up in backend/static, so every shared link
    404'd in production. The person the rider sent it to — often someone
    checking they got home — saw {"detail":"Tracking page not found"}.
    """
    resp = await client.get("/track/sometokenthatdoesnotexist")
    # Unknown token still serves the page; the page resolves the token via
    # the API and shows its own not-found state.
    assert resp.status_code == 200, resp.text
    assert "text/html" in resp.headers.get("content-type", "")


def test_page_file_is_where_the_handler_looks():
    """Pins the layout the handler depends on."""
    here = os.path.dirname(os.path.abspath(__file__))
    backend = os.path.dirname(here)
    assert os.path.isfile(os.path.join(backend, "static", "shared_trip.html"))


@pytest.mark.parametrize(
    "status,finished",
    [
        ("in_trip", False),
        ("driver_en_route", False),
        ("arrived", False),
        ("completed", True),
        ("cancelled", True),
        # driver-app spellings must normalise, or a link stays alive
        ("canceled", True),
        ("on_trip", False),
        ("", False),
        (None, False),
    ],
)
def test_share_finished_covers_alias_spellings(status, finished):
    from routers.trips import _is_share_finished

    assert _is_share_finished(status) is finished


async def test_location_stops_once_the_trip_ends(client, test_trip, db):
    """The privacy one: a finished trip must not keep streaming the driver.

    Before this, the link checked only its 24-hour expiry, so after drop-off
    it followed the DRIVER through their next fares and home, for anyone
    holding the URL.
    """
    from datetime import datetime, timedelta, timezone

    test_trip.share_token = "tok_live_share_test"
    test_trip.share_expires_at = datetime.now(timezone.utc) + timedelta(hours=24)
    test_trip.status = "in_trip"
    await db.commit()

    live = await client.get(f"/trips/shared/{test_trip.share_token}/location")
    assert live.status_code == 200, "an active trip should still resolve"

    test_trip.status = "completed"
    await db.commit()

    ended = await client.get(f"/trips/shared/{test_trip.share_token}/location")
    assert ended.status_code == 410, (
        f"completed trip still served location: {ended.status_code} {ended.text}"
    )


# ── Lyft-style shared page (owner 2026-11-10) ──────────────────────────────

async def _shared(db, trip, status="driver_en_route"):
    from datetime import datetime, timedelta, timezone

    trip.share_token = "tok_lyft_style_page"
    trip.share_expires_at = datetime.now(timezone.utc) + timedelta(hours=24)
    trip.status = status
    trip.pickup_pin = "4821"
    await db.commit()
    return trip.share_token


async def test_the_page_gets_who_drives_and_the_car_never_contact_or_price(
    client, db, test_trip, test_driver,
):
    from models.database import Vehicle

    driver, _ = test_driver
    driver.first_name, driver.last_name = "Carlos", "Ramirez"
    db.add(Vehicle(user_id=driver.id, make="Toyota", model="Camry", year=2022,
                   color="Gray", plate="7kd482", is_active=True))
    token = await _shared(db, test_trip)

    res = await client.get(f"/trips/shared/{token}?lang=es")
    assert res.status_code == 200, res.text
    body = res.json()
    d = body["driver"]
    assert d["name"] == "Carlos R." and d["first_name"] == "Carlos"
    assert d["car"] == "Toyota Camry gris" and d["plate"] == "7KD482"
    assert body["rider_first_name"] == "Test"
    assert body["map_token"].startswith("pk.")
    text = res.text
    for leak in ("Ramirez", "+1123456789", "4821", "25.5", "pickup_pin", "phone", "fare"):
        assert leak not in text, leak

    en = (await client.get(f"/trips/shared/{token}?lang=en")).json()
    assert en["driver"]["car"] == "Gray Toyota Camry"


async def test_the_page_reads_the_live_fix_before_the_heartbeat(
    client, db, test_trip, test_driver, monkeypatch,
):
    driver, _ = test_driver
    driver.lat, driver.lng = 25.0, -80.0
    token = await _shared(db, test_trip, "in_trip")

    async def none(_tid, now=None):
        return None
    monkeypatch.setattr("services.shared_trip_fix.latest_fix", none)
    old = (await client.get(f"/trips/shared/{token}/location")).json()
    assert (old["lat"], old["lng"]) == (25.0, -80.0)

    async def fresh(_tid, now=None):
        return {"lat": 25.77, "lng": -80.19, "heading": 90.0, "speed": 12.5, "age": 0.4}
    monkeypatch.setattr("services.shared_trip_fix.latest_fix", fresh)
    live = (await client.get(f"/trips/shared/{token}/location")).json()
    assert (live["lat"], live["speed"], live["age"]) == (25.77, 12.5, 0.4)
    assert live["status"] == "in_trip"


async def test_a_stale_fix_is_not_live(monkeypatch):
    from services import shared_trip_fix as stf

    store = {}

    class _Redis:
        async def set(self, k, v, ex=None):
            store[k] = v

        async def get(self, k):
            return store.get(k)

    async def _r():
        return _Redis()
    monkeypatch.setattr(stf, "_get_redis", _r)
    monkeypatch.setattr(stf, "_down_until", 0.0)
    await stf.remember_fix(7, 25.7, -80.1, 45, 10)
    import time
    assert (await stf.latest_fix(7))["lat"] == 25.7
    assert await stf.latest_fix(7, now=time.time() + stf.FRESH_SECONDS + 1) is None
    await stf.remember_fix(8, "nope", None)
    assert await stf.latest_fix(8) is None


async def test_a_cancelled_trip_cannot_be_shared(client, db, test_trip, test_rider):
    from tests.conftest import _make_auth_headers

    _, token = test_rider
    test_trip.status = "cancelled"
    await db.commit()
    res = await client.post(f"/trips/{test_trip.id}/share",
                            headers={**_make_auth_headers(), "Authorization": f"Bearer {token}"})
    assert res.status_code == 400


def test_the_page_has_a_real_map_and_no_placeholder_token():
    here = os.path.dirname(os.path.abspath(__file__))
    page = open(os.path.join(os.path.dirname(here), "static", "shared_trip.html"),
                encoding="utf-8").read()
    assert "placeholder" not in page
    assert "trip.map_token" in page
    # The car is drawn by the map (sub-pixel), not a DOM marker (whole px).
    assert "'icon-image': 'cruise-car'" in page
    assert "mapboxgl.Marker({ element: carEl()" not in page


def test_the_page_draws_the_rider_apps_car():
    here = os.path.dirname(os.path.abspath(__file__))
    static = os.path.join(os.path.dirname(here), "static")
    for kind in ("economy", "sedan", "suv"):
        assert os.path.isfile(os.path.join(static, "cars", f"{kind}.png")), kind
    page = open(os.path.join(static, "shared_trip.html"), encoding="utf-8").read()
    assert "/static/cars/${carKind()}.png" in page
