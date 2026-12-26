"""The pickup wait's clock comes from the server (owner 2026-12-25).

Reported: closing and reopening the app, or sending it to the background,
restarted the wait at a fresh 5:00 — each screen counted from when IT first
saw "arrived". The server times (and charges) the wait from one place; these
tests pin that the screens get that same clock, and that the charge starts
at the reservation's pickup time plus the free minutes, never at an early
arrival.
"""
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import pytest

from services.pickup_wait import wait_fields
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio


@pytest.fixture(autouse=True)
def _fresh_status_dedup():
    """The 10 s status-patch dedup is per process: without this the next
    test file's PATCH for the same trip id is swallowed as a repeat."""
    from routers.trips import _recent_status_patches

    _recent_status_patches.clear()
    yield
    _recent_status_patches.clear()


def _h(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


def _now():
    return datetime.now(timezone.utc)


def _trip(**kw):
    base = dict(status="arrived", arrived_at=None, scheduled_at=None,
                vehicle_type="standard")
    base.update(kw)
    return SimpleNamespace(**base)


def test_nothing_until_the_driver_is_waiting_at_the_pickup():
    now = _now()
    assert wait_fields(_trip(status="driver_en_route", arrived_at=None)) == {}
    assert wait_fields(_trip(status="arrived", arrived_at=None)) == {}
    # After the pickup the wait is over: no clock to draw.
    assert wait_fields(_trip(status="in_trip", arrived_at=now)) == {}


def test_the_clock_counts_from_the_arrival_not_from_the_read():
    now = _now()
    t = _trip(arrived_at=now - timedelta(seconds=100))
    first = wait_fields(t, now=now)
    assert first["wait_elapsed_seconds"] == 100
    assert first["free_wait_seconds"] == 300
    # The app is closed and opened again 90 s later: same start, 190 s run.
    later = wait_fields(t, now=now + timedelta(seconds=90))
    assert later["wait_started_at"] == first["wait_started_at"]
    assert later["wait_elapsed_seconds"] == 190


def test_vip_gets_ten_free_minutes():
    now = _now()
    for vip in ("vip", "black"):
        f = wait_fields(_trip(arrived_at=now, vehicle_type=vip), now=now)
        assert f["free_wait_seconds"] == 600, vip
    assert wait_fields(_trip(arrived_at=now, vehicle_type="premium"),
                       now=now)["free_wait_seconds"] == 300


def test_early_at_a_reservation_the_clock_has_not_started():
    now = _now()
    sched = now + timedelta(minutes=12)
    f = wait_fields(_trip(arrived_at=now - timedelta(minutes=20),
                          scheduled_at=sched), now=now)
    assert f["wait_elapsed_seconds"] == -12 * 60, "starts in 12 minutes"
    assert datetime.fromisoformat(f["wait_started_at"]) == sched


def test_early_arrival_then_the_pickup_time_passes():
    now = _now()
    f = wait_fields(_trip(arrived_at=now - timedelta(minutes=40),
                          scheduled_at=now - timedelta(minutes=2)), now=now)
    assert f["wait_elapsed_seconds"] == 120, "from the pickup time, not the arrival"


def test_late_to_a_reservation_counts_from_the_arrival():
    now = _now()
    f = wait_fields(_trip(arrived_at=now - timedelta(seconds=30),
                          scheduled_at=now - timedelta(minutes=9)), now=now)
    assert f["wait_elapsed_seconds"] == 30


async def test_the_trip_read_hands_both_sides_the_same_clock(
        client, db, test_trip, test_rider, test_driver):
    _, rider_token = test_rider
    _, driver_token = test_driver
    test_trip.status = "arrived"
    test_trip.arrived_at = _now() - timedelta(seconds=140)
    await db.commit()

    seen = []
    for token in (driver_token, rider_token, driver_token):
        r = await client.get(f"/trips/{test_trip.id}", headers=_h(token))
        assert r.status_code == 200, r.text
        seen.append(r.json())

    for d in seen:
        assert 139 <= d["wait_elapsed_seconds"] <= 145, d["wait_elapsed_seconds"]
        assert d["free_wait_seconds"] == 300
    assert len({d["wait_started_at"] for d in seen}) == 1, (
        "every read, by either side, names the same start")


async def test_no_clock_on_the_way_to_the_pickup(client, db, test_trip, test_driver):
    _, token = test_driver
    test_trip.status = "driver_en_route"
    await db.commit()

    r = await client.get(f"/trips/{test_trip.id}", headers=_h(token))

    assert r.status_code == 200, r.text
    assert "wait_elapsed_seconds" not in r.json()


async def test_the_website_gets_the_clock_too(db, test_trip):
    from routers.payments import _web_trip_status_payload

    test_trip.status = "arrived"
    test_trip.arrived_at = _now() - timedelta(seconds=75)
    await db.commit()

    resp = await _web_trip_status_payload(test_trip, db)

    assert 74 <= resp["wait_elapsed_seconds"] <= 80
    assert resp["free_wait_seconds"] == 300


async def test_charging_starts_at_the_pickup_time_plus_the_free_minutes(
        client, db, test_trip, test_driver):
    """Driver 31 min early; the rider comes out 8 min after their time.
    Paid wait = 8 - 5 free = 3 minutes — never the 39 the driver sat there."""
    from routers.trips import _wait_policy

    _, token = test_driver
    test_trip.status = "arrived"
    test_trip.arrived_at = _now() - timedelta(minutes=39)
    test_trip.scheduled_at = _now() - timedelta(minutes=8)
    await db.commit()
    free_min, rate = _wait_policy(test_trip.vehicle_type, False)
    assert free_min == 5

    r = await client.patch(f"/trips/{test_trip.id}/status?status=in_trip",
                           headers=_h(token))

    assert r.status_code == 200, r.text
    await db.refresh(test_trip)
    # 8 min and a few test seconds past the pickup time: the 4th paid minute
    # has just begun (the fee rounds up to the started minute).
    assert test_trip.wait_time_minutes in (3, 4), test_trip.wait_time_minutes
    assert test_trip.wait_time_charge == round(test_trip.wait_time_minutes * rate, 2)
    assert test_trip.wait_time_charge < 5 * rate, "nothing for the early 31 minutes"
