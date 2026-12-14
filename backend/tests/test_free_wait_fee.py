from datetime import datetime, timedelta

import pytest
from sqlalchemy import select

from models.database import Trip
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio


async def test_free_wait_fee_is_extra_and_reopens_payment_requirement(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, driver_token = test_driver
    trip = Trip(
        rider_id=rider.id,
        driver_id=driver.id,
        pickup_address="Origin",
        dropoff_address="Destination",
        pickup_lat=33.5,
        pickup_lng=-86.8,
        dropoff_lat=33.55,
        dropoff_lng=-86.85,
        vehicle_type="standard",
        status="arrived",
        arrived_at=datetime.utcnow() - timedelta(minutes=12),
        payment_status="not_required",
        fare=0,
        original_fare_cents=1350,
        rider_promo_total_cents=0,
        driver_fare_cents=1350,
        platform_credit_cents=1215,
        platform_credit_applied_cents=0,
        funding_source="platform_courtesy",
        pricing_quote_id="free-wait-quote",
    )
    db.add(trip)
    await db.commit()
    response = await client.patch(
        f"/trips/{trip.id}/status?status=in_trip",
        headers={**_make_auth_headers(), "Authorization": f"Bearer {driver_token}"},
    )
    assert response.status_code == 200, response.text
    await db.refresh(trip)
    fresh = trip
    wait_cents = int(round(fresh.wait_time_charge * 100))
    assert wait_cents > 0
    assert fresh.fare == fresh.wait_time_charge
    assert fresh.original_fare_cents == 1350 + wait_cents
    assert fresh.rider_promo_total_cents == wait_cents
    assert fresh.driver_fare_cents == 1350 + wait_cents
    assert fresh.platform_credit_cents == 1215
    assert fresh.payment_status == "unpaid"


@pytest.mark.parametrize("vehicle_type,is_airport,extra_minutes,charge", [
    # Owner 2026-12-14: 10 free minutes on VIP — a VIP airport trip too.
    ("vip", False, 2, 2.00),
    ("black", False, 2, 2.00),
    ("vip", True, 2, 0.80),
    # Every other tier keeps 5 free minutes.
    ("standard", False, 7, 2.80),
    ("premium", False, 7, 4.20),
    ("standard", True, 7, 2.80),
])
async def test_wait_charged_after_the_tiers_free_minutes(
        client, db, test_rider, test_driver,
        vehicle_type, is_airport, extra_minutes, charge):
    """12 minutes at the pickup: VIP pays 2 of them, everyone else 7."""
    # Every case reuses trip id 1: the 10 s dedup of identical PATCHes
    # would swallow the transition of the next case.
    from routers.trips import _recent_status_patches
    _recent_status_patches.clear()
    rider, _ = test_rider
    driver, driver_token = test_driver
    trip = Trip(
        rider_id=rider.id,
        driver_id=driver.id,
        pickup_address="Origin",
        dropoff_address="Destination",
        pickup_lat=33.5,
        pickup_lng=-86.8,
        dropoff_lat=33.55,
        dropoff_lng=-86.85,
        vehicle_type=vehicle_type,
        is_airport=is_airport,
        status="arrived",
        # 30 s short of 12 minutes: the open minute rounds up to the 12th.
        arrived_at=datetime.utcnow() - timedelta(minutes=11, seconds=30),
        payment_status="not_required",
        fare=0,
        original_fare_cents=1350,
        rider_promo_total_cents=0,
        driver_fare_cents=1350,
        platform_credit_cents=1215,
        platform_credit_applied_cents=0,
        funding_source="platform_courtesy",
        pricing_quote_id="free-wait-tier-quote",
    )
    db.add(trip)
    await db.commit()
    response = await client.patch(
        f"/trips/{trip.id}/status?status=in_trip",
        headers={**_make_auth_headers(), "Authorization": f"Bearer {driver_token}"},
    )
    assert response.status_code == 200, response.text
    await db.refresh(trip)
    assert trip.wait_time_minutes == extra_minutes
    assert trip.wait_time_charge == charge
