"""The Inicio and Mapa polls say WHEN each live trip's driver nav line last
changed (owner 2026-12-14, drawing
https://claude.ai/artifact/3yHLcHAqHwHpN2JNQfxamn): `nav_at`, never the
coordinates — the panel asks GET /admin/trips/{id}/live for the line only
when the stamp changes, so the 10 s / 8 s polls stay small.

Same rules as /live (CLAUDE.md #127): only his line, only fresh (15 min),
only for the leg the trip is on; one MGET for every trip of the poll.
"""
import json
from datetime import datetime, timedelta, timezone

import pytest

from models.database import Trip
from routers import admin_home
from services import trip_nav_route
from tests.test_dispatch_trip_booking import _dispatch_headers

ROUTE = [[-80.14, 26.12], [-80.141, 26.121], [-80.142, 26.123], [-80.145, 26.125]]
FORT_LAUDERDALE = (26.12, -80.14)


class FakeRedis:
    def __init__(self):
        self.kv = {}
        self.mgets = 0
        self.gets = 0

    async def set(self, k, v, ex=None):
        self.kv[k] = v

    async def get(self, k):
        self.gets += 1
        return self.kv.get(k)

    async def mget(self, keys):
        self.mgets += 1
        return [self.kv.get(k) for k in keys]


@pytest.fixture
def fake_redis(monkeypatch):
    r = FakeRedis()

    async def _get():
        return r

    monkeypatch.setattr(trip_nav_route, "_get_redis", _get)
    monkeypatch.setattr(trip_nav_route, "_down_until", 0.0)
    return r


@pytest.fixture(autouse=True)
def _no_router(monkeypatch):
    admin_home._eta_cache.clear()
    admin_home._heat_cache = None
    admin_home._today_cache = None

    async def no_router(*a, **k):  # never the network in tests
        return None

    monkeypatch.setattr(admin_home.pickup_eta, "road_table", no_router)
    yield


def _trip(rider_id, driver_id, status, **kw):
    now = datetime.now(timezone.utc)
    t = Trip(rider_id=rider_id, driver_id=driver_id, status=status,
             pickup_address="2500 N Federal Hwy, Fort Lauderdale, FL 33305, USA",
             dropoff_address="1 Las Olas Blvd, Fort Lauderdale, FL 33301, USA",
             pickup_lat=FORT_LAUDERDALE[0], pickup_lng=FORT_LAUDERDALE[1],
             dropoff_lat=FORT_LAUDERDALE[0] - 0.03, dropoff_lng=FORT_LAUDERDALE[1] - 0.01,
             fare=22.0, vehicle_type="sedan", created_at=now - timedelta(minutes=10),
             driver_assigned_at=now - timedelta(minutes=5))
    for k, v in kw.items():
        setattr(t, k, v)
    return t


async def _setup(db, rider, driver, status="driver_en_route"):
    driver.lat, driver.lng = FORT_LAUDERDALE[0] + 0.01, FORT_LAUDERDALE[1]
    driver.last_active_at = datetime.now(timezone.utc)
    t = _trip(rider.id, driver.id, status)
    db.add(t)
    await db.commit()
    await db.refresh(t)
    return t


def _store(fake, trip_id, driver_id, leg, at):
    fake.kv[trip_nav_route._key(trip_id)] = json.dumps({
        "leg": leg, "driver_id": driver_id, "coords": ROUTE,
        "eta_s": 300, "meters": 2100.0, "at": at.isoformat()})


async def _home_item(client, trip_id):
    r = await client.get("/admin/home", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    return {t["id"]: t for t in r.json()["live"]}[trip_id]


async def _fleet_trip(client, trip_id):
    r = await client.get("/admin/fleet/map", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    trips = {d["trip"]["id"]: d["trip"] for d in r.json()["drivers"] if d.get("trip")}
    return trips[trip_id]


@pytest.mark.asyncio
async def test_fresh_line_of_his_leg_gives_its_stamp(client, db, test_rider, test_driver, fake_redis):
    rider, _ = test_rider
    driver, token = test_driver
    t = await _setup(db, rider, driver)
    assert await trip_nav_route.remember_route(t.id, driver.id, "pickup", ROUTE, eta_s=300, meters=2100)
    at = json.loads(fake_redis.kv[trip_nav_route._key(t.id)])["at"]

    item = await _home_item(client, t.id)
    assert item["nav_at"] == at
    # Only the stamp: the line itself stays out of the poll.
    assert "coords" not in json.dumps(item) and "nav_route" not in item
    trip = await _fleet_trip(client, t.id)
    assert trip["nav_at"] == at
    assert "coords" not in json.dumps(trip)
    # The stamp is exactly what /live hands back with the line.
    r = await client.get(f"/admin/trips/{t.id}/live", headers=_dispatch_headers())
    assert r.json()["nav_route"]["at"] == at


@pytest.mark.asyncio
async def test_no_line_no_stamp(client, db, test_rider, test_driver, fake_redis):
    rider, _ = test_rider
    driver, _ = test_driver
    t = await _setup(db, rider, driver)
    assert (await _home_item(client, t.id))["nav_at"] is None
    assert (await _fleet_trip(client, t.id))["nav_at"] is None


@pytest.mark.asyncio
async def test_stale_line_no_stamp(client, db, test_rider, test_driver, fake_redis):
    rider, _ = test_rider
    driver, _ = test_driver
    t = await _setup(db, rider, driver)
    _store(fake_redis, t.id, driver.id, "pickup", datetime.now(timezone.utc) - timedelta(minutes=16))
    assert (await _home_item(client, t.id))["nav_at"] is None
    assert (await _fleet_trip(client, t.id))["nav_at"] is None
    # 14 minutes old is still his line.
    fresh = datetime.now(timezone.utc) - timedelta(minutes=14)
    _store(fake_redis, t.id, driver.id, "pickup", fresh)
    assert (await _home_item(client, t.id))["nav_at"] == fresh.isoformat()


@pytest.mark.asyncio
async def test_another_drivers_line_no_stamp(client, db, test_rider, test_driver, fake_redis):
    """A reassigned trip never shows the old driver's line."""
    rider, _ = test_rider
    driver, _ = test_driver
    t = await _setup(db, rider, driver)
    _store(fake_redis, t.id, driver.id + 999, "pickup", datetime.now(timezone.utc))
    assert (await _home_item(client, t.id))["nav_at"] is None
    assert (await _fleet_trip(client, t.id))["nav_at"] is None


@pytest.mark.asyncio
async def test_other_leg_no_stamp(client, db, test_rider, test_driver, fake_redis):
    """With the rider aboard, the line to the pickup is not his line any more."""
    rider, _ = test_rider
    driver, _ = test_driver
    t = await _setup(db, rider, driver, status="in_trip")
    _store(fake_redis, t.id, driver.id, "pickup", datetime.now(timezone.utc))
    assert (await _home_item(client, t.id))["nav_at"] is None
    at = datetime.now(timezone.utc)
    _store(fake_redis, t.id, driver.id, "dropoff", at)
    assert (await _home_item(client, t.id))["nav_at"] == at.isoformat()
    assert (await _fleet_trip(client, t.id))["nav_at"] == at.isoformat()


@pytest.mark.asyncio
async def test_one_round_trip_for_every_trip(client, db, test_rider, test_driver, fake_redis):
    rider, _ = test_rider
    driver, _ = test_driver
    t = await _setup(db, rider, driver)
    searching = _trip(rider.id, None, "requested")
    db.add(searching)
    await db.commit()
    _store(fake_redis, t.id, driver.id, "pickup", datetime.now(timezone.utc))
    r = await client.get("/admin/home", headers=_dispatch_headers())
    live = {x["id"]: x for x in r.json()["live"]}
    assert live[searching.id]["nav_at"] is None       # nobody drives it yet
    assert fake_redis.mgets == 1 and fake_redis.gets == 0


@pytest.mark.asyncio
async def test_store_down_the_polls_still_answer(client, db, test_rider, test_driver, monkeypatch):
    rider, _ = test_rider
    driver, _ = test_driver
    t = await _setup(db, rider, driver)

    async def down():
        raise ConnectionError("redis down")

    monkeypatch.setattr(trip_nav_route, "_get_redis", down)
    monkeypatch.setattr(trip_nav_route, "_down_until", 0.0)
    assert (await _home_item(client, t.id))["nav_at"] is None
    assert (await _fleet_trip(client, t.id))["nav_at"] is None


@pytest.mark.asyncio
async def test_route_stamps_rules(fake_redis):
    now = datetime.now(timezone.utc)
    _store(fake_redis, 1, 10, "pickup", now)
    _store(fake_redis, 2, 20, "dropoff", now - timedelta(minutes=30))
    _store(fake_redis, 3, 30, "pickup", now)
    fake_redis.kv[trip_nav_route._key(4)] = "not json"
    got = await trip_nav_route.route_stamps(
        [(1, 10, "pickup"), (2, 20, "dropoff"), (3, 31, "pickup"), (4, 40, "pickup"), (5, 50, "nowhere")],
        now=now)
    assert got == {1: now.isoformat()}
    assert await trip_nav_route.route_stamps([]) == {}
