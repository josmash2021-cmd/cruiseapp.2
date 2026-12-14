"""The comeback re-offer stands down when someone else offered the trip
while it slept (trip #868, 2026-12-14).

_reoffer_tasks is per process (UVICORN_WORKERS=4): the panel's reassign
in one worker cannot cancel the re-offer sleeping in another. That one woke,
offered the ride to the previous driver again, expired the panel's offer
and the driver the panel chose got 409 on Accept.
"""
import asyncio

import pytest
from sqlalchemy import select

from models.database import DispatchOffer, Trip
from routers import dispatch


def _trip(rider_id):
    return Trip(rider_id=rider_id, status="requested",
                pickup_address="1 Main St", dropoff_address="2 Oak Ave",
                pickup_lat=25.91, pickup_lng=-80.16, dropoff_lat=25.98, dropoff_lng=-80.12,
                fare=30.0, vehicle_type="premium")


def _sleep_that_lets(action):
    """asyncio.sleep stand-in: runs `action` on the re-offer's own wait."""
    real = asyncio.sleep
    done = {"ran": False}

    async def fake(delay, *a, **kw):
        if delay == dispatch._REOFFER_DELAY_SECONDS and not done["ran"]:
            done["ran"] = True
            await action()
            return None
        return await real(0)
    return fake


@pytest.mark.asyncio
async def test_panel_offer_while_sleeping_is_left_alone(db, test_rider, test_driver, monkeypatch):
    rider, _ = test_rider
    driver, _ = test_driver
    t = _trip(rider.id)
    db.add(t)
    await db.commit()
    db.add(DispatchOffer(trip_id=t.id, driver_id=driver.id, status="expired"))
    await db.commit()

    async def panel_offers_it():
        async with dispatch.SessionLocal() as s:
            s.add(DispatchOffer(trip_id=t.id, driver_id=driver.id, status="pending"))
            await s.commit()

    called = {"requeue": 0, "send": 0}

    async def no_requeue(*a, **kw):
        called["requeue"] += 1

    async def no_send(*a, **kw):
        called["send"] += 1
        raise AssertionError("must not offer again")

    monkeypatch.setattr(dispatch.asyncio, "sleep", _sleep_that_lets(panel_offers_it))
    monkeypatch.setattr(dispatch, "_requeue_trip_to_next_driver", no_requeue)
    monkeypatch.setattr(dispatch, "_send_offer_to_driver", no_send)
    dispatch._reoffer_rounds.pop(t.id, None)

    await dispatch._reoffer_after_delay(t.id)

    assert called == {"requeue": 0, "send": 0}
    offers = (await db.execute(
        select(DispatchOffer).where(DispatchOffer.trip_id == t.id).order_by(DispatchOffer.id)
    )).scalars().all()
    assert [o.status for o in offers] == ["expired", "pending"]
    assert t.id not in dispatch._reoffer_rounds


@pytest.mark.asyncio
async def test_nothing_new_still_reoffers(db, test_rider, test_driver, monkeypatch):
    """Without a newer offer the comeback runs as before."""
    rider, _ = test_rider
    driver, _ = test_driver
    t = _trip(rider.id)
    db.add(t)
    await db.commit()
    db.add(DispatchOffer(trip_id=t.id, driver_id=driver.id, status="expired"))
    await db.commit()

    async def nothing():
        return None

    requeued = []

    async def fake_nearby(*a, **kw):
        return True

    async def fake_requeue(_db, trip):
        requeued.append(trip.id)

    monkeypatch.setattr(dispatch.asyncio, "sleep", _sleep_that_lets(nothing))
    monkeypatch.setattr(dispatch, "_has_other_drivers_nearby", fake_nearby)
    monkeypatch.setattr(dispatch, "_requeue_trip_to_next_driver", fake_requeue)
    dispatch._reoffer_rounds.pop(t.id, None)

    await dispatch._reoffer_after_delay(t.id)

    assert requeued == [t.id]
    dispatch._reoffer_rounds.pop(t.id, None)
