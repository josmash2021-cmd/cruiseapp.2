"""The plate's state reaches the rider (owner 2026-12-11: "diseño de placa
de Florida para los drivers de Florida, de Alabama para los de Alabama").
The reservation page draws the plate of the state it was issued in: the
vehicle's registration, else the plate given at onboarding, else where the
driver drives."""
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import pytest

from main import Trip
from models.database import Vehicle
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio


def test_the_registration_wins_then_onboarding_then_where_they_drive():
    from routers.trips import _plate_state

    drv = SimpleNamespace(plate_state="al", drive_state="FL")
    assert _plate_state(SimpleNamespace(plate_state="fl"), drv) == "FL"
    assert _plate_state(SimpleNamespace(plate_state=None), drv) == "AL"
    assert _plate_state(None, SimpleNamespace(plate_state="", drive_state="fl")) == "FL"
    assert _plate_state(None, SimpleNamespace(plate_state=None, drive_state=None)) == ""
    # Never a made-up word.
    assert _plate_state(SimpleNamespace(plate_state="Florida"), None) == ""


async def test_reservation_list_and_trip_carry_the_plate_state(
    client, db, test_rider, test_driver
):
    rider, token = test_rider
    driver, _ = test_driver
    driver.drive_state = "AL"
    db.add(Vehicle(user_id=driver.id, make="Toyota", model="Camry", year=2022,
                   color="Gray", plate="QXR4821", plate_state="FL", is_active=True))
    trip = Trip(
        rider_id=rider.id,
        driver_id=driver.id,
        pickup_address="Crunch Fitness, 1761 E Hallandale Beach Blvd",
        dropoff_address="Gulfstream Park Racing",
        pickup_lat=25.9868725, pickup_lng=-80.1299479,
        dropoff_lat=25.97861, dropoff_lng=-80.139608,
        fare=22.4,
        vehicle_type="Comfort",
        status="scheduled_accepted",
        scheduled_at=datetime.now(timezone.utc) + timedelta(hours=14),
    )
    db.add(trip)
    await db.commit()
    await db.refresh(trip)

    r = await client.get(
        f"/trips/scheduled/rider/{rider.id}",
        headers={**_make_auth_headers(), "Authorization": f"Bearer {token}"},
    )
    assert r.status_code == 200, r.text
    assert r.json()[0]["vehicle_plate_state"] == "FL"

    r = await client.get(
        f"/trips/{trip.id}",
        headers={**_make_auth_headers(), "Authorization": f"Bearer {token}"},
    )
    assert r.status_code == 200, r.text
    assert r.json()["vehicle_plate_state"] == "FL"
