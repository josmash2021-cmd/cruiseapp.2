"""Deleting a finished trip takes its money back from the driver (2026-12-10,
owner: trip #846 was finished by mistake — "eliminalo y actualiza las
ganancias de rodrigo"). The panel's delete used to leave the money on the
driver: Monday paid a trip that no longer existed and the nightly reconcile
(pending_balance vs completed trips) reported drift.
"""
import pytest
from sqlalchemy import select

from models.database import Trip, User
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio


def _panel():
    return _make_auth_headers("test-dispatch-key")


async def _driver(db, email, balance):
    d = User(first_name="Rodrigo", last_name="O", email=email, password_hash="h", role="driver",
             pending_balance=balance, total_earnings=balance)
    db.add(d)
    await db.commit()
    await db.refresh(d)
    return d


def _trip(driver_id, earnings, status="completed", trip_id=None, **kw):
    fields = dict(driver_id=driver_id, pickup_address="A", dropoff_address="B", pickup_lat=26.0,
                  pickup_lng=-80.1, dropoff_lat=26.01, dropoff_lng=-80.12, status=status, fare=22.4,
                  driver_earnings=earnings, vehicle_type="vip")
    fields.update(kw)
    if trip_id is not None:
        fields["id"] = trip_id
    return Trip(**fields)


async def test_deleting_a_finished_trip_takes_its_earnings_back(client, db):
    d = await _driver(db, "del-earn@x.com", 60.48)
    keep1, gone, keep2 = _trip(d.id, 20.16), _trip(d.id, 20.16), _trip(d.id, 20.16)
    db.add_all([keep1, gone, keep2])
    await db.commit()
    await db.refresh(gone)

    r = await client.delete(f"/admin/trips/{gone.id}", headers=_panel())
    assert r.status_code == 200, r.text
    assert r.json()["driver_earnings_taken_back"] == 20.16
    await db.refresh(d)
    assert d.pending_balance == 40.32 and d.total_earnings == 40.32
    assert (await db.execute(select(Trip).where(Trip.id == gone.id))).scalar_one_or_none() is None


async def test_a_trip_that_paid_nothing_takes_nothing(client, db):
    d = await _driver(db, "del-none@x.com", 10.0)
    excluded = _trip(d.id, 15.0, payout_excluded=True)
    cancelled_free = _trip(d.id, 0.0, status="cancelled")
    db.add_all([excluded, cancelled_free])
    await db.commit()
    for t in (excluded, cancelled_free):
        await db.refresh(t)
        r = await client.delete(f"/admin/trips/{t.id}", headers=_panel())
        assert r.status_code == 200, r.text
        assert r.json()["driver_earnings_taken_back"] == 0.0
    await db.refresh(d)
    assert d.pending_balance == 10.0


async def test_a_live_trip_still_cannot_be_deleted(client, db):
    d = await _driver(db, "del-live@x.com", 5.0)
    live = _trip(d.id, 0.0, status="in_trip")
    db.add(live)
    await db.commit()
    await db.refresh(live)
    r = await client.delete(f"/admin/trips/{live.id}", headers=_panel())
    assert r.status_code == 400


async def test_the_one_off_removes_only_trip_846_as_named(db):
    from services import remove_trip_846 as one_off
    rodrigo = await _driver(db, "rodrigo-846@x.com", 60.48)
    rider = User(first_name="Review", last_name="R", email="rider-846@x.com", password_hash="h", role="rider")
    db.add(rider)
    await db.commit()
    await db.refresh(rider)
    expect = dict(one_off.EXPECT, driver_id=rodrigo.id, rider_id=rider.id)

    # Not exactly the trip the owner named: left alone.
    db.add(_trip(rodrigo.id, 20.16, trip_id=one_off.TRIP_ID, rider_id=rider.id, funding_source="rider"))
    await db.commit()
    one_off.EXPECT = expect
    try:
        assert await one_off.remove_once() is None
        still = (await db.execute(select(Trip).where(Trip.id == one_off.TRIP_ID))).scalar_one()
        still.funding_source = "review_test"
        await db.commit()

        result = await one_off.remove_once()
        assert result and result["driver_earnings_taken_back"] == 20.16
        rid = expect["driver_id"]
        db.expire_all()
        d = (await db.execute(select(User).where(User.id == rid))).scalar_one()
        assert d.pending_balance == 40.32 and d.total_earnings == 40.32
        assert await one_off.remove_once() is None, "once it is gone, nothing more"
    finally:
        one_off.EXPECT = dict(expect, driver_id=242, rider_id=51)
