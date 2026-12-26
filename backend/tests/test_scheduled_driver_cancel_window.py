"""A driver lets his claimed scheduled ride go (/cancel and /drop).

With more than 1 hour of notice it simply returns to the board (user spec
2026-09-27). Inside the last hour the server used to refuse (400 "contact
support"); since 2026-12-26 the holder can hand it back there too, and it is
the server's own release — see test_reservation_hand_back.py. This file
keeps the window's edges: where the plain release ends and the hand-back
begins, with aware and naive (SQLite) pickup times.
"""

from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import select

from main import DispatchOffer, Trip
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio


async def _claimed_trip(db, rider_id, driver_id, minutes_out, naive=False):
    now = datetime.now(timezone.utc)
    sched = now + timedelta(minutes=minutes_out)
    trip = Trip(
        rider_id=rider_id,
        driver_id=driver_id,
        pickup_address="123 Test St",
        dropoff_address="456 Dest Ave",
        pickup_lat=25.7617,
        pickup_lng=-80.1918,
        dropoff_lat=25.7750,
        dropoff_lng=-80.2000,
        fare=30.0,
        vehicle_type="standard",
        status="scheduled_accepted",
        # SQLite round-trips datetimes naive — the gate must handle both.
        scheduled_at=sched.replace(tzinfo=None) if naive else sched,
        created_at=now,
    )
    db.add(trip)
    await db.commit()
    await db.refresh(trip)
    return trip


def _headers(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


@pytest.fixture(autouse=True)
def quiet(monkeypatch):
    """No pushes, no broadcast, no fire-and-forget task with its own
    session (SQLite StaticPool shares one connection)."""
    import main
    import services.scheduled_broadcast as sb
    from routers import scheduled

    def _record(coro, name=None, **kw):
        coro.close()

    async def _no_broadcast(trip_id, exclude_driver_id=None):
        return None

    monkeypatch.setattr(scheduled, "_safe_create_task", _record)
    monkeypatch.setattr(main, "_safe_create_task", _record)
    monkeypatch.setattr(main, "_send_fcm_push", lambda **kw: None)
    monkeypatch.setattr(sb, "notify_new_scheduled_ride", _no_broadcast)


async def _marks(db, trip_id):
    return set((await db.execute(
        select(DispatchOffer.driver_id, DispatchOffer.status)
        .where(DispatchOffer.trip_id == trip_id)
    )).all())


async def _fresh_trip(db, trip):
    # The endpoint committed through its own session — expire the local
    # identity-map copy or the select below returns the stale pre-request
    # entity. Capture the id FIRST: expire() also expires trip.id, and
    # reading it afterwards would trigger lazy IO outside a greenlet.
    # Expire only the trip for the same reason (driver.id lives in asserts).
    trip_id = trip.id
    db.expire(trip)
    res = await db.execute(select(Trip).where(Trip.id == trip_id))
    return res.scalar_one()


async def test_cancel_over_60min_releases_to_marketplace(
    client, db, test_rider, test_driver
):
    rider, _ = test_rider
    driver, token = test_driver
    trip = await _claimed_trip(db, rider.id, driver.id, 120)

    res = await client.post(
        f"/scheduled-trips/{trip.id}/cancel", headers=_headers(token)
    )
    assert res.status_code == 200, res.text

    fresh = await _fresh_trip(db, trip)
    assert fresh.status == "scheduled"
    assert fresh.driver_id is None


async def test_cancel_within_60min_hands_it_back(client, db, test_rider, test_driver):
    """Inside the last hour: back on the board AND marked "not for him"."""
    rider, _ = test_rider
    driver, token = test_driver
    trip = await _claimed_trip(db, rider.id, driver.id, 30)

    res = await client.post(
        f"/scheduled-trips/{trip.id}/cancel", headers=_headers(token)
    )
    assert res.status_code == 200, res.text
    assert res.json()["handed_back"] is True

    fresh = await _fresh_trip(db, trip)
    assert fresh.status == "scheduled"
    assert fresh.driver_id is None
    assert (driver.id, "released_offline") in await _marks(db, trip.id)


async def test_cancel_just_inside_60min_hands_it_back(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    # 59.x minutes once the request lands — safely inside the window.
    trip = await _claimed_trip(db, rider.id, driver.id, 59)

    res = await client.post(
        f"/scheduled-trips/{trip.id}/cancel", headers=_headers(token)
    )
    assert res.status_code == 200, res.text
    assert (driver.id, "released_offline") in await _marks(db, trip.id)


async def test_cancel_over_60min_is_not_marked(client, db, test_rider, test_driver):
    """With notice he is not shut out of it: no "not for him" mark."""
    rider, _ = test_rider
    driver, token = test_driver
    trip = await _claimed_trip(db, rider.id, driver.id, 61)

    res = await client.post(
        f"/scheduled-trips/{trip.id}/cancel", headers=_headers(token)
    )
    assert res.status_code == 200, res.text
    assert "handed_back" not in res.json()
    assert (driver.id, "released_offline") not in await _marks(db, trip.id)


async def test_cancel_naive_scheduled_at_within_window_hands_it_back(
    client, db, test_rider, test_driver
):
    """A naive scheduled_at (SQLite round-trip) must not TypeError — it
    reads as UTC and the window still applies."""
    rider, _ = test_rider
    driver, token = test_driver
    trip = await _claimed_trip(db, rider.id, driver.id, 30, naive=True)

    res = await client.post(
        f"/scheduled-trips/{trip.id}/cancel", headers=_headers(token)
    )
    assert res.status_code == 200, res.text
    assert res.json()["handed_back"] is True


async def test_cancel_naive_scheduled_at_over_60min_ok(
    client, db, test_rider, test_driver
):
    rider, _ = test_rider
    driver, token = test_driver
    trip = await _claimed_trip(db, rider.id, driver.id, 180, naive=True)

    res = await client.post(
        f"/scheduled-trips/{trip.id}/cancel", headers=_headers(token)
    )
    assert res.status_code == 200, res.text


async def test_drop_within_60min_hands_it_back(client, db, test_rider, test_driver):
    """/drop is the same driver-initiated release — same rule."""
    rider, _ = test_rider
    driver, token = test_driver
    trip = await _claimed_trip(db, rider.id, driver.id, 45)

    res = await client.post(
        f"/scheduled-trips/{trip.id}/drop", headers=_headers(token)
    )
    assert res.status_code == 200, res.text
    assert res.json()["handed_back"] is True

    fresh = await _fresh_trip(db, trip)
    assert fresh.status == "scheduled"
    assert fresh.driver_id is None
    assert (driver.id, "released_offline") in await _marks(db, trip.id)


async def test_drop_over_60min_ok(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    trip = await _claimed_trip(db, rider.id, driver.id, 90)

    res = await client.post(
        f"/scheduled-trips/{trip.id}/drop", headers=_headers(token)
    )
    assert res.status_code == 200, res.text

    fresh = await _fresh_trip(db, trip)
    assert fresh.status == "scheduled"
    assert fresh.driver_id is None


async def test_cancel_other_drivers_trip_forbidden(
    client, db, test_rider, test_driver
):
    """The window check never leaks existence: ownership 403 comes first."""
    rider, rider_token = test_rider
    driver, _ = test_driver
    trip = await _claimed_trip(db, rider.id, driver.id, 120)

    res = await client.post(
        f"/scheduled-trips/{trip.id}/cancel", headers=_headers(rider_token)
    )
    assert res.status_code == 403, res.text
