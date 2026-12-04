"""Reservations only (owner 2026-12-04: "solo puedan hacer reservas no viajes
instantáneos los riders por el momento")."""
from datetime import datetime, timedelta, timezone

import pytest

from models.database import AppConfig
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio


async def _switch(db, on: bool):
    row = await db.get(AppConfig, "instant_rides_paused")
    if row is None:
        db.add(AppConfig(key="instant_rides_paused", value="1" if on else "0"))
    else:
        row.value = "1" if on else "0"
    await db.commit()


def _h(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


async def test_rider_cannot_book_a_ride_for_now(client, db, test_rider):
    rider, token = test_rider
    rider.is_verified = True
    await db.commit()
    await _switch(db, True)
    body = {"rider_id": rider.id, "pickup_address": "A", "dropoff_address": "B", "pickup_lat": 33.5, "pickup_lng": -86.8,
            "dropoff_lat": 33.56, "dropoff_lng": -86.74, "vehicle_type": "standard", "fare": 20.0}
    for path in ("/trips", "/dispatch/request"):
        r = await client.post(path, json=body, headers=_h(token))
        assert r.status_code == 409, (path, r.text)
        assert "reservar" in r.json()["detail"]
    soon = (datetime.now(timezone.utc) + timedelta(minutes=10)).isoformat()
    r = await client.post("/trips", json={**body, "scheduled_at": soon}, headers=_h(token))
    assert r.status_code == 409, "10 minutes ahead is a ride for now"


async def test_rider_sees_nobody_near_so_the_app_reserves(client, db, test_rider, test_driver):
    rider, token = test_rider
    await _switch(db, True)
    r = await client.get("/drivers/nearby", params={"lat": 25.76, "lng": -80.19}, headers=_h(token))
    assert r.status_code == 200 and r.json() == {"count": 0, "drivers": []}


async def test_switch_off_brings_rides_for_now_back(client, db, test_rider):
    rider, token = test_rider
    await _switch(db, False)
    from services.instant_rides import guard_rider_booking
    await guard_rider_booking(db, rider, None)  # no 409
    r = await client.get("/feature-flags", headers=_make_auth_headers())
    assert r.json()["instant_rides_paused"] is False


async def test_a_reservation_still_goes_through_the_guard(db, test_rider):
    rider, _ = test_rider
    await _switch(db, True)
    from services.instant_rides import guard_rider_booking
    later = datetime.now(timezone.utc) + timedelta(hours=3)
    await guard_rider_booking(db, rider, later.isoformat())  # no 409
