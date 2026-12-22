"""The website never shows a rider a car the driver archived (2026-12-22).

A driver kept two archived test cars flagged active; the status endpoint
picked the newest car of the ride's category, so a rider who booked
Standard saw an old silver test car instead of the SUV coming for her.
"""
from datetime import datetime, timedelta, timezone

import pytest

from models.database import Trip, Vehicle
from routers import payments

pytestmark = pytest.mark.asyncio


@pytest.fixture(autouse=True)
def _web_open(monkeypatch):
    monkeypatch.setattr(payments, "_web_key_check", lambda request: None)


def _car(driver_id, **kw):
    base = dict(user_id=driver_id, make="Chevrolet", model="Suburban", year=2022,
                color="Black", plate="REAL123", vehicle_type="vip", is_active=True)
    base.update(kw)
    return Vehicle(**base)


async def _trip(db, rider, driver):
    t = Trip(rider_id=rider.id, driver_id=driver.id, status="scheduled_accepted",
             pickup_address="A", dropoff_address="B", pickup_lat=25.8, pickup_lng=-80.1,
             dropoff_lat=26.0, dropoff_lng=-80.1, fare=45.2, vehicle_type="standard",
             scheduled_at=datetime.now(timezone.utc) + timedelta(hours=3))
    db.add(t)
    await db.commit()
    return t


async def test_an_archived_car_is_not_shown_even_if_it_matches_the_category(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    old = datetime.now(timezone.utc) - timedelta(days=50)
    db.add_all([
        _car(driver.id),
        _car(driver.id, make="Alfa Romeo", model="Stelvio", year=2025, color="Silver",
             plate="TEST", vehicle_type="standard", archived_at=old),
    ])
    t = await _trip(db, rider, driver)
    body = (await client.get(f"/bookings/web/{t.id}/status")).json()
    assert (body["vehicle_make"], body["vehicle_model"], body["vehicle_plate"]) == ("Chevrolet", "Suburban", "REAL123")


async def test_a_car_in_use_of_the_ride_category_still_wins(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    db.add_all([
        _car(driver.id),
        _car(driver.id, make="Toyota", model="Camry", year=2023, color="Gray",
             plate="STD456", vehicle_type="standard"),
    ])
    t = await _trip(db, rider, driver)
    body = (await client.get(f"/bookings/web/{t.id}/status")).json()
    assert (body["vehicle_make"], body["vehicle_plate"]) == ("Toyota", "STD456")


async def test_with_only_archived_cars_the_rider_still_sees_one(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    db.add(_car(driver.id, plate="ONLY789", vehicle_type="standard",
                archived_at=datetime.now(timezone.utc) - timedelta(days=5)))
    t = await _trip(db, rider, driver)
    body = (await client.get(f"/bookings/web/{t.id}/status")).json()
    assert body["vehicle_plate"] == "ONLY789"


async def test_status_says_where_the_face_is_in_the_drivers_photo(client, db, test_rider, test_driver, monkeypatch):
    """The page crops the photo into a circle: without the face box a tall
    selfie showed the wall above the head (owner 2026-12-22)."""
    from services import photo_face
    rider, _ = test_rider
    driver, _ = test_driver
    driver.photo_url = "https://firebasestorage.googleapis.com/v0/b/x/o/p.jpg"
    db.add(_car(driver.id))
    t = await _trip(db, rider, driver)
    face = {"cx": 0.5, "cy": 0.48, "s": 0.36, "ar": 0.56}

    async def fake_faces(_db, photos):
        assert list(photos) == [driver.id]
        return {driver.id: face}

    monkeypatch.setattr(photo_face, "faces_for", fake_faces)
    body = (await client.get(f"/bookings/web/{t.id}/status")).json()
    assert body["driver_photo_face"] == face

    async def boom(_db, photos):
        raise RuntimeError("no detector")

    monkeypatch.setattr(photo_face, "faces_for", boom)
    r = await client.get(f"/bookings/web/{t.id}/status")
    assert r.status_code == 200 and r.json()["driver_photo_face"] is None
