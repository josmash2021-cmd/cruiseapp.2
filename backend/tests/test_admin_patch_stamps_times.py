"""A trip moved from the panel stamps the same times as one moved by the
driver (2026-12-14: trips #867/#868 ended with arrived_at / started_at NULL;
the wait charge, the no-show clock and the duration read them)."""
import pytest

from models.database import Trip
from tests.test_dispatch_trip_booking import _dispatch_headers


def _trip(rider_id, driver_id, status):
    return Trip(rider_id=rider_id, driver_id=driver_id, status=status,
                pickup_address="1 Main St", dropoff_address="2 Oak Ave",
                pickup_lat=25.98, pickup_lng=-80.13, dropoff_lat=25.99, dropoff_lng=-80.12,
                fare=20.0, vehicle_type="sedan", driver_share_rate=0.7)


@pytest.mark.asyncio
async def test_panel_arrived_then_in_trip_stamps_both(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    t = _trip(rider.id, driver.id, "driver_en_route")
    db.add(t)
    await db.commit()

    r = await client.patch(f"/admin/trips/{t.id}", json={"status": "arrived"}, headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    r = await client.patch(f"/admin/trips/{t.id}", json={"status": "in_trip"}, headers=_dispatch_headers())
    assert r.status_code == 200, r.text

    await db.refresh(t)
    assert t.arrived_at is not None
    assert t.started_at is not None


@pytest.mark.asyncio
async def test_panel_never_overwrites_a_real_time(client, db, test_rider, test_driver):
    from datetime import datetime, timedelta, timezone
    rider, _ = test_rider
    driver, _ = test_driver
    t = _trip(rider.id, driver.id, "arrived")
    first = datetime.now(timezone.utc) - timedelta(minutes=7)
    t.arrived_at = first
    db.add(t)
    await db.commit()

    r = await client.patch(f"/admin/trips/{t.id}", json={"status": "arrived"}, headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    await db.refresh(t)
    got = t.arrived_at if t.arrived_at.tzinfo else t.arrived_at.replace(tzinfo=timezone.utc)
    assert abs((got - first).total_seconds()) < 1
