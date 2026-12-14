"""Change a reservation's pickup time from the panel (owner 2026-12-14):
the wall clock is the pickup's own (rule #68), the driver keeps it, the
reminders reset, the rider's app hears it on its socket and the driver's
"Mis Reservas" refreshes through the board fingerprint."""
from datetime import datetime, timedelta, timezone
from unittest.mock import AsyncMock, patch

import pytest
from sqlalchemy import select

from models.database import Trip
from services import scheduled_board
from tests.test_dispatch_trip_booking import _dispatch_headers

pytestmark = pytest.mark.asyncio
NORTH_MIAMI = (25.91106, -80.16)


async def _resv(db, rider_id, driver_id, at, status="scheduled_accepted"):
    t = Trip(rider_id=rider_id, driver_id=driver_id, status=status,
             pickup_address="14699 NE 18th Ave, North Miami, FL 33181",
             dropoff_address="501 Three Islands Blvd, Hallandale Beach, FL 33009",
             pickup_lat=NORTH_MIAMI[0], pickup_lng=NORTH_MIAMI[1],
             dropoff_lat=25.98, dropoff_lng=-80.14, fare=40.0, vehicle_type="standard",
             scheduled_at=at, created_at=datetime.now(timezone.utc) - timedelta(days=1),
             reminder_sent_at=datetime.now(timezone.utc))
    db.add(t)
    await db.commit()
    await db.refresh(t)
    return t


async def test_moves_the_pickup_in_the_pickup_zone_and_tells_both(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    rider.fcm_token = "rider-token"
    await db.commit()
    tomorrow = datetime.now(timezone.utc) + timedelta(days=1)
    t = await _resv(db, rider.id, driver.id, tomorrow.replace(hour=21, minute=0, second=0, microsecond=0))
    local_day = (tomorrow - timedelta(hours=5)).date().isoformat()
    before = await scheduled_board.board_fingerprint(db)

    with patch("services.socketio_service.notify_rider_ride_changed", new=AsyncMock()) as sock, \
         patch("services.fcm_service._send_fcm_push_async", new=AsyncMock()) as push:
        r = await client.post(f"/admin/trips/{t.id}/reschedule",
                              json={"local": f"{local_day}T13:30"}, headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    row = (await db.execute(select(Trip).where(Trip.id == t.id))).scalar_one()
    await db.refresh(row)
    at = row.scheduled_at if row.scheduled_at.tzinfo else row.scheduled_at.replace(tzinfo=timezone.utc)
    # 1:30 PM in Miami (EST, UTC-5 in December) = 18:30 UTC.
    assert (at.hour, at.minute) == (18, 30)
    assert row.status == "scheduled_accepted" and row.driver_id == driver.id
    assert row.reminder_sent_at is None, "the reminder fires again for the new time"
    sock.assert_awaited_once()
    assert sock.await_args.args[:2] == (rider.id, t.id)
    assert push.await_count == 2, "rider and driver"
    assert "1:30 PM" in r.json()["when"]
    after = await scheduled_board.board_fingerprint(db)
    assert after[1] != before[1], "the holder's Mis Reservas refreshes"


async def test_only_reservations_that_have_not_started(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    soon = datetime.now(timezone.utc) + timedelta(hours=3)
    t = await _resv(db, rider.id, driver.id, soon, status="driver_en_route")
    r = await client.post(f"/admin/trips/{t.id}/reschedule",
                          json={"scheduled_at": (soon + timedelta(hours=1)).isoformat()},
                          headers=_dispatch_headers())
    assert r.status_code == 409


async def test_not_in_the_past_and_needs_the_panel(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    t = await _resv(db, rider.id, driver.id, datetime.now(timezone.utc) + timedelta(hours=5))
    past = (datetime.now(timezone.utc) + timedelta(minutes=5)).isoformat()
    assert (await client.post(f"/admin/trips/{t.id}/reschedule",
                              json={"scheduled_at": past})).status_code in (401, 403)
    r = await client.post(f"/admin/trips/{t.id}/reschedule",
                          json={"scheduled_at": past}, headers=_dispatch_headers())
    assert r.status_code == 400
