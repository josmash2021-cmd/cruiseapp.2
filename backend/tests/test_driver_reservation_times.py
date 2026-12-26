"""GET /driver-reservations/times (owner 2026-12-26): the time a driver must
be online by follows his distance — "siempre debe de guiarlo para que llegue
10 minutos antes" — and the app re-reads it every minute, so it changes as he
moves without closing and reopening the app."""
from datetime import datetime, timedelta, timezone

import pytest

import main
from models.database import DispatchOffer, Trip
from routers import driver_reservation_times as T
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio


def _h(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


def _resv(rider_id, driver_id, minutes_out, status="scheduled_accepted"):
    now = datetime.now(timezone.utc)
    return Trip(rider_id=rider_id, driver_id=driver_id, status=status,
                pickup_address="1601 Collins Ave", dropoff_address="MIA",
                pickup_lat=25.7907, pickup_lng=-80.13, dropoff_lat=25.79, dropoff_lng=-80.29,
                fare=40.0, vehicle_type="standard",
                scheduled_at=now + timedelta(minutes=minutes_out),
                created_at=now - timedelta(hours=5))


@pytest.fixture
def drive(monkeypatch):
    seen = {"min": 50.0, "from": []}

    async def _minutes(driver, trip):
        seen["from"].append((driver.lat, driver.lng))
        return seen["min"]

    monkeypatch.setattr(main, "_minutes_to_pickup", _minutes)
    return seen


def test_far_the_distance_sets_the_time_close_the_deadline_does():
    at = datetime(2026, 12, 26, 16, 0, tzinfo=timezone.utc)
    far = T.times_for(at, 50)
    assert far["far"] is True and far["drive_min"] == 50
    assert far["leave_lead_min"] == 60 and far["go_online_lead_min"] == 60
    assert far["go_online_by"] == "2026-12-26T15:00:00Z" == far["leave_at"]
    assert far["arrive_early_min"] == 10

    near = T.times_for(at, 8)
    assert near["far"] is False
    assert near["go_online_lead_min"] == 30, "the 30-minute deadline"
    assert near["go_online_by"] == "2026-12-26T15:30:00Z"
    assert near["leave_at"] == "2026-12-26T15:42:00Z", "8 + 10 = 18 min before"

    unknown = T.times_for(at, None)
    assert unknown["go_online_lead_min"] == 30 and unknown["leave_at"] is None
    assert unknown["drive_min"] is None and unknown["far"] is False

    # The window the offer to leave always falls in, for the app's
    # "Entre las 2:30 y las 3:45, según qué tan lejos estés".
    for row in (far, near, unknown):
        assert row["offer_earliest_min"] == main.RESERVATION_OFFER_EARLIEST_MIN == 90
        assert row["offer_latest_min"] == main.RESERVATION_OFFER_LATEST_MIN == 15
        assert row["taken_at"] is None, "the endpoint fills it in"


async def test_a_far_driver_is_told_to_connect_when_he_has_to_leave(
        client, db, test_rider, test_driver, drive):
    rider, _ = test_rider
    driver, token = test_driver
    trip = _resv(rider.id, driver.id, 120)
    db.add(trip)
    await db.commit()
    await db.refresh(trip)

    r = await client.get("/driver-reservations/times", headers=_h(token))
    assert r.status_code == 200, r.text
    rows = r.json()["reservations"]
    assert [x["trip_id"] for x in rows] == [trip.id]
    assert rows[0]["far"] is True and rows[0]["go_online_lead_min"] == 60

    # He drove closer: the next read moves the time — nothing to reopen.
    drive["min"] = 12.0
    r = await client.get("/driver-reservations/times", headers=_h(token))
    row = r.json()["reservations"][0]
    assert row["far"] is False and row["go_online_lead_min"] == 30
    assert row["leave_lead_min"] == 22


async def test_the_phones_position_wins_over_the_stored_one(
        client, db, test_rider, test_driver, drive):
    rider, _ = test_rider
    driver, token = test_driver
    driver.lat, driver.lng = 33.5, -86.8  # where he last went offline
    db.add(_resv(rider.id, driver.id, 90))
    await db.commit()

    r = await client.get("/driver-reservations/times?lat=25.8&lng=-80.2", headers=_h(token))
    assert r.status_code == 200, r.text
    assert drive["from"] == [(25.8, -80.2)]


async def test_days_away_the_drive_is_not_measured(
        client, db, test_rider, test_driver, drive):
    rider, _ = test_rider
    driver, token = test_driver
    db.add(_resv(rider.id, driver.id, 60 * 30))
    await db.commit()

    r = await client.get("/driver-reservations/times", headers=_h(token))
    row = r.json()["reservations"][0]
    assert drive["from"] == [], "no routing call for a pickup tomorrow"
    assert row["go_online_lead_min"] == 30 and row["drive_min"] is None


async def test_only_his_own_held_reservations(
        client, db, test_rider, test_driver, drive):
    rider, rider_token = test_rider
    driver, token = test_driver
    db.add(_resv(rider.id, None, 60, status="scheduled"))            # nobody's
    db.add(_resv(rider.id, driver.id + 999, 60))                      # another driver's
    db.add(_resv(rider.id, driver.id, 60, status="driver_en_route"))  # already started
    await db.commit()

    r = await client.get("/driver-reservations/times", headers=_h(token))
    assert r.status_code == 200 and r.json()["reservations"] == []
    r = await client.get("/driver-reservations/times", headers=_h(rider_token))
    assert r.status_code == 403


async def test_a_routing_failure_keeps_the_old_time(
        client, db, test_rider, test_driver, monkeypatch):
    rider, _ = test_rider
    driver, token = test_driver
    db.add(_resv(rider.id, driver.id, 60))
    await db.commit()

    async def _boom(d, t):
        raise RuntimeError("routing down")
    monkeypatch.setattr(main, "_minutes_to_pickup", _boom)

    r = await client.get("/driver-reservations/times", headers=_h(token))
    assert r.status_code == 200, r.text
    assert r.json()["reservations"][0]["go_online_lead_min"] == 30


async def test_when_he_took_it_comes_from_his_claim(
        client, db, test_rider, test_driver, drive):
    """ "Reservada · La tomaste hoy a las 4:04 PM" on the reservation card."""
    rider, _ = test_rider
    driver, token = test_driver
    mine = _resv(rider.id, driver.id, 60 * 20)
    panel = _resv(rider.id, driver.id, 60 * 30)  # given to him: no claim row
    db.add_all([mine, panel])
    await db.commit()
    await db.refresh(mine)
    await db.refresh(panel)
    took = datetime(2026, 12, 25, 21, 4, tzinfo=timezone.utc)
    db.add_all([
        # an offer he let run out before taking it on the board: not the take
        DispatchOffer(trip_id=mine.id, driver_id=driver.id, status="expired",
                      created_at=took - timedelta(hours=2)),
        DispatchOffer(trip_id=mine.id, driver_id=driver.id, status="accepted",
                      created_at=took),
        # another driver's old claim on the same ride is not his
        DispatchOffer(trip_id=mine.id, driver_id=driver.id + 999, status="accepted",
                      created_at=took + timedelta(hours=1)),
    ])
    await db.commit()

    r = await client.get("/driver-reservations/times", headers=_h(token))
    assert r.status_code == 200, r.text
    rows = {x["trip_id"]: x for x in r.json()["reservations"]}
    assert rows[mine.id]["taken_at"] == "2026-12-25T21:04:00Z"
    assert rows[panel.id]["taken_at"] is None
