"""Favorite drivers — the rider's list (owner 2026-12-26: "si el rider
quiere guardarte como conductor para los siguientes rides lo puede hacer").

Only a driver the rider completed a trip with, up to ten, and a driver who
is blocked, deactivated, deleted or no longer approved leaves the list by
himself. The rider sees of him only what a trip already shows.
"""
import json
from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import select

from main import Trip, User, Vehicle
from models.database import AppConfig
from tests.test_reservation_release_offers import _driver, _headers

pytestmark = pytest.mark.asyncio


async def _completed(db, rider_id, driver_id, days_ago=1):
    """A trip the two finished together."""
    now = datetime.now(timezone.utc)
    trip = Trip(rider_id=rider_id, driver_id=driver_id, pickup_address="1 A St",
                dropoff_address="2 B Ave", pickup_lat=25.76, pickup_lng=-80.19,
                dropoff_lat=25.79, dropoff_lng=-80.27, fare=30.0, vehicle_type="standard",
                status="completed", driver_share_rate=0.7,
                created_at=now - timedelta(days=days_ago, hours=1),
                completed_at=now - timedelta(days=days_ago))
    db.add(trip)
    await db.commit()
    await db.refresh(trip)
    return trip


async def _favorite(client, db, rider, r_tok, email, *, tier="standard"):
    """A driver the rider rode with and saved."""
    driver, d_tok = await _driver(db, email)
    if tier != "standard":
        car = (await db.execute(select(Vehicle).where(Vehicle.user_id == driver.id))).scalar_one()
        car.vehicle_type = tier
        await db.commit()
    await _completed(db, rider.id, driver.id)
    r = await client.post("/favorite-drivers", headers=_headers(r_tok), json={"driver_id": driver.id})
    assert r.status_code == 200, r.text
    return driver, d_tok


async def _list(client, r_tok, **params):
    r = await client.get("/favorite-drivers", headers=_headers(r_tok), params=params)
    assert r.status_code == 200, r.text
    return r.json()


async def test_saving_needs_a_trip_they_finished_together(client, db, test_rider):
    rider, r_tok = test_rider
    stranger, _ = await _driver(db, "stranger@test.com")

    r = await client.post("/favorite-drivers", headers=_headers(r_tok), json={"driver_id": stranger.id})
    assert r.status_code == 409 and r.json()["detail"] == "no_completed_trip"

    # A trip that was cancelled is not a trip together.
    db.add(Trip(rider_id=rider.id, driver_id=stranger.id, pickup_address="a", dropoff_address="b",
                pickup_lat=25.7, pickup_lng=-80.2, dropoff_lat=25.8, dropoff_lng=-80.3, fare=10,
                vehicle_type="standard", status="cancelled", driver_share_rate=0.7,
                created_at=datetime.now(timezone.utc)))
    await db.commit()
    r = await client.post("/favorite-drivers", headers=_headers(r_tok), json={"driver_id": stranger.id})
    assert r.status_code == 409

    await _completed(db, rider.id, stranger.id)
    r = await client.post("/favorite-drivers", headers=_headers(r_tok), json={"driver_id": stranger.id})
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["ok"] is True and body["count"] == 1
    assert body["favorite"]["driver_id"] == stranger.id
    assert body["favorite"]["name"] == "Carlos R."


async def test_saving_by_the_trip_and_twice_is_one_favorite(client, db, test_rider):
    rider, r_tok = test_rider
    driver, _ = await _driver(db, "bytrip@test.com")
    trip = await _completed(db, rider.id, driver.id)

    for _ in range(2):
        r = await client.post("/favorite-drivers", headers=_headers(r_tok), json={"trip_id": trip.id})
        assert r.status_code == 200, r.text
        assert r.json()["count"] == 1
    assert [f["driver_id"] for f in (await _list(client, r_tok))["favorites"]] == [driver.id]

    # Somebody else's trip does not open the door.
    other = User(first_name="Otra", last_name="Persona", email="otra@test.com", role="rider",
                 status="active", password_hash="x", created_at=datetime.now(timezone.utc))
    db.add(other)
    await db.commit()
    theirs = await _completed(db, other.id, driver.id)
    r = await client.post("/favorite-drivers", headers=_headers(r_tok), json={"trip_id": theirs.id})
    assert r.status_code == 404


async def test_only_riders_keep_favorites(client, db, test_rider):
    rider, _ = test_rider
    driver, d_tok = await _driver(db, "notarider@test.com")
    for call in (client.get("/favorite-drivers", headers=_headers(d_tok)),
                 client.post("/favorite-drivers", headers=_headers(d_tok), json={"driver_id": driver.id}),
                 client.delete(f"/favorite-drivers/{driver.id}", headers=_headers(d_tok)),
                 client.post("/favorite-drivers/intent", headers=_headers(d_tok),
                             json={"driver_id": driver.id, "scheduled_at": "2030-01-01T10:00:00Z"})):
        assert (await call).status_code == 403


async def test_ten_and_no_more_and_removing_frees_a_place(client, db, test_rider):
    rider, r_tok = test_rider
    drivers = []
    for i in range(10):
        d, _ = await _favorite(client, db, rider, r_tok, f"fav{i}@test.com")
        drivers.append(d)
    eleventh, _ = await _driver(db, "fav11@test.com")
    await _completed(db, rider.id, eleventh.id)

    r = await client.post("/favorite-drivers", headers=_headers(r_tok), json={"driver_id": eleventh.id})
    assert r.status_code == 409 and r.json()["detail"] == "favorites_full"
    listed = await _list(client, r_tok)
    assert listed["max"] == 10 and len(listed["favorites"]) == 10

    r = await client.delete(f"/favorite-drivers/{drivers[0].id}", headers=_headers(r_tok))
    assert r.status_code == 200 and r.json() == {"ok": True}
    r = await client.delete(f"/favorite-drivers/{drivers[0].id}", headers=_headers(r_tok))
    assert r.status_code == 200, "removing twice is still fine"
    r = await client.post("/favorite-drivers", headers=_headers(r_tok), json={"driver_id": eleventh.id})
    assert r.status_code == 200, r.text
    ids = [f["driver_id"] for f in (await _list(client, r_tok))["favorites"]]
    assert ids[0] == eleventh.id, "newest saved first"
    assert drivers[0].id not in ids and len(ids) == 10


@pytest.mark.parametrize("change", ["blocked", "deactivated", "deleted", "unapproved", "not_a_driver"])
async def test_a_driver_who_is_gone_leaves_the_list_and_frees_his_place(client, db, test_rider, change):
    rider, r_tok = test_rider
    drivers = []
    for i in range(10):
        d, _ = await _favorite(client, db, rider, r_tok, f"gone{i}@test.com")
        drivers.append(d)
    gone = drivers[3]
    if change == "unapproved":
        gone.is_verified, gone.verification_status = False, "pending"
    elif change == "not_a_driver":
        gone.role = "rider"
    else:
        gone.status = change
    await db.commit()

    ids = [f["driver_id"] for f in (await _list(client, r_tok))["favorites"]]
    assert gone.id not in ids and len(ids) == 9

    # His place is free: an eleventh driver fits.
    extra, _ = await _driver(db, "extra@test.com")
    await _completed(db, rider.id, extra.id)
    r = await client.post("/favorite-drivers", headers=_headers(r_tok), json={"driver_id": extra.id})
    assert r.status_code == 200, r.text
    assert r.json()["count"] == 10

    # And he cannot be saved again while he is gone.
    r = await client.post("/favorite-drivers", headers=_headers(r_tok), json={"driver_id": gone.id})
    assert r.status_code == 404


async def test_the_rider_sees_only_what_a_trip_already_shows(client, db, test_rider):
    rider, r_tok = test_rider
    driver, _ = await _favorite(client, db, rider, r_tok, "privado.conductor@test.com")
    driver.phone = "+13055550199"
    driver.last_name = "Zambrano"
    driver.average_rating = 4.94
    driver.photo_url = "https://example.com/p.jpg"
    car = (await db.execute(select(Vehicle).where(Vehicle.user_id == driver.id))).scalar_one()
    car.color = "gray"
    await db.commit()
    await _completed(db, rider.id, driver.id, days_ago=3)

    r = await client.get("/favorite-drivers", headers=_headers(r_tok))
    text = r.text
    for secret in ("Zambrano", "3055550199", "privado.conductor@test.com", "password", f"P{driver.id}"):
        assert secret not in text, f"{secret} leaked"
    fav = r.json()["favorites"][0]
    assert set(fav) == {"driver_id", "name", "first_name", "photo_url", "rating", "car",
                        "vehicle_make", "vehicle_model", "vehicle_color", "vehicle_type",
                        "rides_together", "last_ride_at", "saved_at", "can_take"}
    assert fav["name"] == "Carlos Z." and fav["first_name"] == "Carlos"
    assert fav["rating"] == 4.9 and fav["photo_url"] == "https://example.com/p.jpg"
    assert fav["car"] == "Toyota Camry gris", "the car line in the rider's language (Spanish default)"
    assert fav["vehicle_type"] == "standard"
    assert fav["rides_together"] == 2, "completed trips between the two"
    assert fav["last_ride_at"] is not None and fav["can_take"] is None

    rider.locale = "en"
    await db.commit()
    assert (await _list(client, r_tok))["favorites"][0]["car"] == "Gray Toyota Camry"

    # The other payloads: the save answer and the trip's status.
    r = await client.post("/favorite-drivers", headers=_headers(r_tok), json={"driver_id": driver.id})
    assert "Zambrano" not in r.text and "3055550199" not in r.text


async def test_can_take_follows_the_category(client, db, test_rider):
    rider, r_tok = test_rider
    standard, _ = await _favorite(client, db, rider, r_tok, "std@test.com")
    vip, _ = await _favorite(client, db, rider, r_tok, "vip@test.com", tier="vip")

    def can(listed):
        return {f["driver_id"]: f["can_take"] for f in listed["favorites"]}

    assert can(await _list(client, r_tok, vehicle_type="vip")) == {standard.id: False, vip.id: True}
    assert can(await _list(client, r_tok, vehicle_type="standard")) == {standard.id: True, vip.id: False}
    # VIP also serves Premium (vehicle_tiers.eligible_tiers) — the board's own rule.
    assert can(await _list(client, r_tok, vehicle_type="premium")) == {standard.id: False, vip.id: True}

    # No car in use → cannot take anything.
    car = (await db.execute(select(Vehicle).where(Vehicle.user_id == vip.id))).scalar_one()
    car.is_active = False
    await db.commit()
    assert can(await _list(client, r_tok, vehicle_type="vip"))[vip.id] is False


async def test_the_rating_screen_reads_whether_the_driver_can_be_saved(client, db, test_rider):
    rider, r_tok = test_rider
    driver, _ = await _driver(db, "rate@test.com")
    trip = await _completed(db, rider.id, driver.id)

    r = await client.get(f"/favorite-drivers/trip/{trip.id}", headers=_headers(r_tok))
    assert r.status_code == 200, r.text
    assert r.json() == {"driver_id": driver.id, "first_name": "Carlos", "name": "Carlos R.",
                        "is_favorite": False, "can_save": True, "count": 0, "max": 10}

    await client.post("/favorite-drivers", headers=_headers(r_tok), json={"trip_id": trip.id})
    body = (await client.get(f"/favorite-drivers/trip/{trip.id}", headers=_headers(r_tok))).json()
    assert body["is_favorite"] is True and body["count"] == 1

    # Not this rider's trip → nothing about it.
    other = User(first_name="Otra", last_name="Persona", email="otra2@test.com", role="rider",
                 status="active", password_hash="x", created_at=datetime.now(timezone.utc))
    db.add(other)
    await db.commit()
    theirs = await _completed(db, other.id, driver.id)
    r = await client.get(f"/favorite-drivers/trip/{theirs.id}", headers=_headers(r_tok))
    assert r.status_code == 403


async def test_the_list_is_one_app_config_row(client, db, test_rider):
    rider, r_tok = test_rider
    driver, _ = await _favorite(client, db, rider, r_tok, "row@test.com")
    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == f"rider_fav_drivers:{rider.id}"))).scalar_one()
    stored = json.loads(row.value)
    assert [s["driver_id"] for s in stored] == [driver.id] and stored[0]["saved_at"]


async def test_a_test_mode_rider_uses_it_like_anyone(client, db, test_rider, monkeypatch):
    rider, r_tok = test_rider
    monkeypatch.setenv("TEST_MODE_RIDER_IDS", str(rider.id))
    driver, _ = await _favorite(client, db, rider, r_tok, "review@test.com")
    assert [f["driver_id"] for f in (await _list(client, r_tok))["favorites"]] == [driver.id]
