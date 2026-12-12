"""Pickup PIN handshake (2026-09-12): the rider's Find-My screen shows a
4-character code — 4 LETTERS since 2026-09-19 (no O/I/L look-alikes); the
driver types it to write rider_confirmed_pickup when the ~2 m proximity
handshake can't fire. Guards the endpoint, the lockout, and who can see the
code."""
import re

import pytest

from models.database import Trip
from tests.conftest import _make_auth_headers
from routers import trips as trips_router
from utils.helpers import _gen_pickup_pin, _trip_dict


class _FakeFirestore:
    def __init__(self):
        self.confirmed = []
        self.pins = []

    def sync_rider_confirmed_pickup(self, trip_id):
        self.confirmed.append(trip_id)
        return True

    def sync_pickup_pin(self, trip_id, pin):
        self.pins.append((trip_id, pin))
        return True


async def _noop_fcm(*args, **kwargs):
    return None


@pytest.fixture
def fs_fake(monkeypatch):
    fake = _FakeFirestore()
    monkeypatch.setattr(trips_router, "firestore_sync", fake)
    monkeypatch.setattr(trips_router, "_HAS_FIRESTORE", True)
    monkeypatch.setattr(trips_router, "_send_fcm_push_async", _noop_fcm)
    trips_router._pin_attempts.clear()
    return fake


async def _make_trip(db, rider, driver, status="arrived", pin="KMFE"):
    trip = Trip(
        rider_id=rider.id,
        driver_id=driver.id,
        pickup_address="123 Test St",
        dropoff_address="456 Dest Ave",
        pickup_lat=25.7617,
        pickup_lng=-80.1918,
        dropoff_lat=25.7750,
        dropoff_lng=-80.2000,
        fare=25.50,
        vehicle_type="comfort",
        status=status,
        payment_status="held",
        pickup_pin=pin,
    )
    db.add(trip)
    await db.commit()
    await db.refresh(trip)
    return trip


def _driver_headers(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


@pytest.mark.asyncio
async def test_mirror_fires_on_every_arrival_not_just_the_first(
        client, db, test_rider, test_driver, fs_fake):
    """User report 2026-10-02: "driver pressed arrived and the rider never
    saw the code". The mirror used to sit behind `not trip.arrived_at`, so
    a trip that had arrived before — a resurrected trip keeps its first
    arrived_at, a second tap, a status bounce — never got its pickup_pin
    onto the rider's doc. It must mirror on EVERY arrival."""
    from datetime import datetime, timedelta
    rider, _ = test_rider
    driver, dtoken = test_driver

    # A resurrected trip: arrived once before, back in driver_en_route.
    trip = Trip(
        rider_id=rider.id,
        driver_id=driver.id,
        pickup_address="123 Test St",
        dropoff_address="456 Dest Ave",
        pickup_lat=25.7617,
        pickup_lng=-80.1918,
        dropoff_lat=25.7750,
        dropoff_lng=-80.2000,
        fare=25.50,
        vehicle_type="comfort",
        status="driver_en_route",
        payment_status="held",
        arrived_at=datetime.utcnow() - timedelta(minutes=30),
    )
    db.add(trip)
    await db.commit()
    await db.refresh(trip)

    resp = await client.patch(
        f"/trips/{trip.id}/status?status=arrived",
        headers=_driver_headers(dtoken))
    assert resp.status_code == 200, resp.text
    assert fs_fake.pins, (
        "second arrival must STILL mirror the code — the rider's doc "
        "would otherwise carry status=arrived with no pickup_pin forever")
    assert fs_fake.pins[-1][0] == trip.id
    assert len(fs_fake.pins[-1][1]) == 4


class TestPinGeneration:
    def test_format_four_letters(self):
        for _ in range(50):
            pin = _gen_pickup_pin()
            assert re.fullmatch(r"[A-Z]{4}", pin)
            assert not set(pin) & set("OIL"), "no look-alike letters"

    def test_always_four_chars(self):
        seen = {_gen_pickup_pin() for _ in range(200)}
        assert all(len(p) == 4 for p in seen)

    def test_rider_payload_carries_pin(self):
        class _T:
            id = 7
            pickup_pin = "KMFE"
        assert _trip_dict(_T())["pickup_pin"] == "KMFE"

    def test_driver_payload_hides_pin(self):
        class _T:
            id = 7
            pickup_pin = "KMFE"
            tip_amount = 0.0
            driver_earnings = None
            status = "arrived"
            payment_status = "held"
            fare = 25.50
            vehicle_type = "comfort"
            guest_first_name = None
            guest_last_name = None
            guest_phone = None
        data = trips_router._driver_visible_trip_dict(_T())
        assert "pickup_pin" not in data


@pytest.mark.asyncio
async def test_confirm_answers_before_the_push(
        client, db, test_rider, test_driver, fs_fake, monkeypatch):
    """Owner 2026-12-12, "cuando el conductor mete el código se tarda": the
    answer waited for an FCM round trip to the driver's OWN phone, and the
    blocking Firestore write ran on the event loop. The driver is answered
    first; the write runs in a worker thread and the push goes after."""
    import asyncio
    import threading
    rider, _ = test_rider
    driver, dtoken = test_driver
    driver.fcm_token = "tok-driver"
    await db.commit()
    trip = await _make_trip(db, rider, driver)

    push_started = asyncio.Event()
    release_push = asyncio.Event()

    async def _slow_push(*args, **kwargs):
        push_started.set()
        await release_push.wait()

    monkeypatch.setattr(trips_router, "_send_fcm_push_async", _slow_push)
    loop_thread = threading.get_ident()
    write_threads = []
    real_sync = fs_fake.sync_rider_confirmed_pickup

    def _sync(trip_id):
        write_threads.append(threading.get_ident())
        return real_sync(trip_id)

    monkeypatch.setattr(fs_fake, "sync_rider_confirmed_pickup", _sync)

    resp = await asyncio.wait_for(client.post(
        f"/trips/{trip.id}/pickup-pin/confirm",
        json={"pin": "KMFE"},
        headers=_driver_headers(dtoken),
    ), timeout=5)
    assert resp.status_code == 200, resp.text
    assert fs_fake.confirmed == [trip.id]
    assert write_threads and write_threads[0] != loop_thread, (
        "the Firestore write must run off the event loop")
    # The push was launched, and it never held the answer above.
    await asyncio.wait_for(push_started.wait(), timeout=2)
    release_push.set()


@pytest.mark.asyncio
async def test_confirm_happy_path(client, db, test_rider, test_driver, fs_fake):
    rider, _ = test_rider
    driver, dtoken = test_driver
    trip = await _make_trip(db, rider, driver)

    resp = await client.post(
        f"/trips/{trip.id}/pickup-pin/confirm",
        json={"pin": "KMFE"},
        headers=_driver_headers(dtoken),
    )
    assert resp.status_code == 200, resp.text
    assert resp.json()["status"] == "ok"
    # The same flag the proximity write sets landed on the trip doc.
    assert fs_fake.confirmed == [trip.id]


@pytest.mark.asyncio
async def test_confirm_lowercase_normalized(client, db, test_rider, test_driver, fs_fake):
    """The driver app uppercases as you type; a lowercase submit still matches."""
    rider, _ = test_rider
    driver, dtoken = test_driver
    trip = await _make_trip(db, rider, driver)

    resp = await client.post(
        f"/trips/{trip.id}/pickup-pin/confirm",
        json={"pin": "kmfe"},
        headers=_driver_headers(dtoken),
    )
    assert resp.status_code == 200, resp.text
    assert fs_fake.confirmed == [trip.id]


@pytest.mark.asyncio
async def test_confirm_legacy_digit_pin_still_works(client, db, test_rider, test_driver, fs_fake):
    """Codes issued before the letters cutover (2026-09-19) stay confirmable."""
    rider, _ = test_rider
    driver, dtoken = test_driver
    trip = await _make_trip(db, rider, driver, pin="1234")

    resp = await client.post(
        f"/trips/{trip.id}/pickup-pin/confirm",
        json={"pin": "1234"},
        headers=_driver_headers(dtoken),
    )
    assert resp.status_code == 200, resp.text
    assert fs_fake.confirmed == [trip.id]


@pytest.mark.asyncio
async def test_confirm_wrong_pin_403(client, db, test_rider, test_driver, fs_fake):
    rider, _ = test_rider
    driver, dtoken = test_driver
    trip = await _make_trip(db, rider, driver)

    resp = await client.post(
        f"/trips/{trip.id}/pickup-pin/confirm",
        json={"pin": "ZZZZ"},
        headers=_driver_headers(dtoken),
    )
    assert resp.status_code == 403
    assert fs_fake.confirmed == []


@pytest.mark.asyncio
async def test_confirm_rider_forbidden(client, db, test_rider, test_driver, fs_fake):
    rider, rtoken = test_rider
    driver, _ = test_driver
    trip = await _make_trip(db, rider, driver)

    resp = await client.post(
        f"/trips/{trip.id}/pickup-pin/confirm",
        json={"pin": "KMFE"},
        headers=_driver_headers(rtoken),
    )
    assert resp.status_code == 403
    assert fs_fake.confirmed == []


@pytest.mark.asyncio
async def test_confirm_lockout_after_max_attempts(client, db, test_rider, test_driver, fs_fake):
    rider, _ = test_rider
    driver, dtoken = test_driver
    trip = await _make_trip(db, rider, driver)

    for _ in range(trips_router._PIN_MAX_ATTEMPTS):
        resp = await client.post(
            f"/trips/{trip.id}/pickup-pin/confirm",
            json={"pin": "ZZZZ"},
            headers=_driver_headers(dtoken),
        )
        assert resp.status_code == 403

    resp = await client.post(
        f"/trips/{trip.id}/pickup-pin/confirm",
        json={"pin": "KMFE"},  # even the RIGHT pin is locked out now
        headers=_driver_headers(dtoken),
    )
    assert resp.status_code == 429
    assert fs_fake.confirmed == []


@pytest.mark.asyncio
async def test_confirm_seeds_pin_lazily(client, db, test_rider, test_driver, fs_fake):
    """Trips created before the column existed get their code on first use."""
    rider, _ = test_rider
    driver, dtoken = test_driver
    trip = await _make_trip(db, rider, driver, pin=None)

    resp = await client.post(
        f"/trips/{trip.id}/pickup-pin/confirm",
        json={"pin": "AAAA"},
        headers=_driver_headers(dtoken),
    )
    assert resp.status_code == 403  # seeded a random one, can't guess it

    await db.refresh(trip)
    assert re.fullmatch(r"[A-Z]{4}", trip.pickup_pin or "")

    # ...and the freshly seeded code works on the next attempt
    resp = await client.post(
        f"/trips/{trip.id}/pickup-pin/confirm",
        json={"pin": trip.pickup_pin},
        headers=_driver_headers(dtoken),
    )
    assert resp.status_code == 200, resp.text
    assert fs_fake.confirmed == [trip.id]


@pytest.mark.asyncio
async def test_confirm_bad_format_422(client, db, test_rider, test_driver, fs_fake):
    rider, _ = test_rider
    driver, dtoken = test_driver
    trip = await _make_trip(db, rider, driver)

    resp = await client.post(
        f"/trips/{trip.id}/pickup-pin/confirm",
        json={"pin": "AB"},  # too short — must be exactly 4
        headers=_driver_headers(dtoken),
    )
    assert resp.status_code == 422


# ── The code off Firestore for builds that read it from the API ──────────
# (2026-11-03) Every signed-in account can read trips/sql_<id>
# (firestore.rules: `|| isAuthenticated()`), so the code mirrored there could
# be lifted by a driver to start the ride without the rider. From build 757
# the rider's Find-My screen reads it from GET /trips/{id}; older builds read
# only the doc and must keep getting it, or their ride cannot start.

@pytest.mark.parametrize("version,mirrored", [
    (None, True),            # app never reported: keep the old behaviour
    ("", True),
    ("1.0.0", True),         # no build number to read
    ("1.1.6+742", True),
    ("1.1.8+756", True),
    ("1.1.8+757", False),
    ("1.2.0+801", False),
])
@pytest.mark.asyncio
async def test_arrival_mirrors_the_code_only_for_builds_that_need_it(
        client, db, test_rider, test_driver, fs_fake, version, mirrored):
    rider, _ = test_rider
    driver, dtoken = test_driver
    rider.app_version = version
    await db.commit()
    trip = await _make_trip(db, rider, driver, status="driver_en_route")
    # Each case gets trip id 1 on a fresh DB: the 10 s duplicate-PATCH
    # cache would swallow every arrival after the first.
    trips_router._recent_status_patches.clear()

    resp = await client.patch(
        f"/trips/{trip.id}/status?status=arrived",
        headers=_driver_headers(dtoken))
    assert resp.status_code == 200, resp.text
    assert bool(fs_fake.pins) is mirrored, (version, fs_fake.pins)


@pytest.mark.asyncio
async def test_the_lazy_seed_follows_the_same_rule(
        client, db, test_rider, test_driver, fs_fake):
    rider, _ = test_rider
    driver, dtoken = test_driver
    rider.app_version = "1.1.8+757"
    await db.commit()
    trip = await _make_trip(db, rider, driver, status="arrived", pin=None)

    resp = await client.post(
        f"/trips/{trip.id}/pickup-pin/confirm",
        json={"pin": "ZZZZ"},
        headers=_driver_headers(dtoken))
    assert resp.status_code in (403, 200), resp.text
    await db.refresh(trip)
    assert trip.pickup_pin, "the code is still seeded"
    assert fs_fake.pins == [], "but never mirrored for a build that reads the API"


def test_only_the_gate_writes_the_code_to_firestore():
    import inspect
    src = inspect.getsource(trips_router)
    assert src.count("firestore_sync.sync_pickup_pin(") == 1
    gate = inspect.getsource(trips_router._mirror_pickup_pin)
    assert "firestore_sync.sync_pickup_pin(" in gate


def test_app_build_parsing():
    assert trips_router._app_build("1.1.8+757") == 757
    assert trips_router._app_build("1.1.8") is None
    assert trips_router._app_build(None) is None
    assert trips_router._app_build("1.1.8+abc") is None
