"""PATCH /drivers/{id}/location — the hottest endpoint — with fewer DB round
trips and the same answers (2026-12-14).

Production log window: 126 of 650 location PATCHes were [SLOW] (0.9-2.1 s).
Every connected driver calls it every few seconds. On the Supabase engine
(NullPool, models/database.py) every connection checkout is a brand-new TLS
connection, and psycopg sends a BEGIN round trip per transaction, so what
costs time is (a) how many statements run and (b) how many times the request
has to check a connection out.

Counted here with SQLAlchemy engine events, one request at a time, global
flags warm (as they are between their 5 s refreshes in production), the
active-trip cache cold (it lives 30 s per worker and the 4 workers do not
share it) and the 3 s write throttle elapsed (heartbeats come every 5 s).
conn = connection checkouts, stmt = statements, com/rb = COMMIT/ROLLBACK,
redis = Redis round trips, RT = DB round trips on psycopg (one BEGIN per
connection + stmt + com + rb):

                                  BEFORE (measured on   AFTER
                                  the old code)
                                  conn stmt com rb redis RT  conn stmt com rb redis RT
  (a)  routine, trip cache cold      2    5   1  1   3    9     1    4   1  0   1    6
  (a') routine, trip cache warm      1    4   1  0   3    6     1    3   1  0   1    5
  (b)  going online                  2    5   1  1   3    9     1    4   1  0   1    6
  (c)  going offline, 1 offer        3    7   2  1   2   13     2    6   2  0   1   10
  (d)  during a trip (cache cold)    2    5   1  1   3    9     1    4   1  0   1    6

Where it went: the active-trip SELECT ran after the commit, so it checked out
a second connection (+ BEGIN + ROLLBACK at session close) — now it runs
before the commit, on the connection auth opened, and only when the pushes
use it (not on an offline heartbeat); the sector OFF read (one SELECT per
online heartbeat) is cached 5 s like the maintenance flag; the Redis geo
writes are one pipelined round trip. What is left is auth (2 SELECTs) and
the write itself (UPDATE + COMMIT).

Every case also checks the response, the DB writes, the Redis geo writes and
the pushes, so the cheaper path is proven to do the same thing; the 403
cases (approval, maintenance, sector gate, zone OFF) answer as before.
"""
import asyncio
import time
from datetime import datetime, timezone

import pytest
from sqlalchemy import event, select

from models.database import DispatchOffer, Trip, User, engine
from routers import drivers
from routers import system
from services import presence_latch, zone_polygons
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio

# A triangle sector: (IN_LAT, IN_LNG) is inside it; (GAP_LAT, GAP_LNG) is
# inside its bounding box (= sector coverage) but outside the polygon.
_SECTOR_ID = "doral"  # a real sector id: the panel endpoint validates it
_RING = [(-80.25, 25.70), (-80.10, 25.70), (-80.25, 25.85), (-80.25, 25.70)]
IN_LAT, IN_LNG = 25.72, -80.23
GAP_LAT, GAP_LNG = 25.84, -80.11


# ── Probe: what the request asks of the database ──────────────────────────

class DbProbe:
    def __init__(self):
        self.on = False
        self.statements: list[str] = []
        self.checkouts = 0
        self.commits = 0
        self.rollbacks = 0

    def _stmt(self, conn, cursor, statement, parameters, context, executemany):
        if self.on:
            self.statements.append(" ".join(statement.split())[:90])

    def _checkout(self, dbapi_conn, record, proxy):
        if self.on:
            self.checkouts += 1

    def _commit(self, conn):
        if self.on:
            self.commits += 1

    def _rollback(self, conn):
        if self.on:
            self.rollbacks += 1

    def counts(self) -> dict:
        return {
            "checkouts": self.checkouts,
            "statements": len(self.statements),
            "commits": self.commits,
            "rollbacks": self.rollbacks,
        }


@pytest.fixture
def probe():
    p = DbProbe()
    sync_engine = engine.sync_engine
    hooks = [
        (sync_engine, "before_cursor_execute", p._stmt),
        (sync_engine, "commit", p._commit),
        (sync_engine, "rollback", p._rollback),
        (sync_engine.pool, "checkout", p._checkout),
    ]
    for target, name, fn in hooks:
        event.listen(target, name, fn)
    yield p
    for target, name, fn in hooks:
        event.remove(target, name, fn)


# ── Side effects the request starts (recorded, never run) ─────────────────

class FakePipe:
    def __init__(self, log):
        self.log = log
        self.staged = []

    def geoadd(self, *a):
        self.staged.append(("geoadd",) + a)
        return self

    def sadd(self, *a):
        self.staged.append(("sadd",) + a)
        return self

    def expire(self, *a):
        self.staged.append(("expire",) + a)
        return self

    def zrem(self, *a):
        self.staged.append(("zrem",) + a)
        return self

    def srem(self, *a):
        self.staged.append(("srem",) + a)
        return self

    async def execute(self, raise_on_error=True):
        self.log.extend(self.staged)
        self.log.append(("round_trip",))
        out = [1] * len(self.staged)
        self.staged = []
        return out

    async def __aenter__(self):
        return self

    async def __aexit__(self, *exc):
        self.staged = []
        return False


class FakeRedis:
    """Answers both the one-command-at-a-time calls and a pipeline, and
    records every command plus every network round trip."""

    def __init__(self):
        self.log = []

    def pipeline(self, transaction=True):
        assert transaction is False, "geo writes need no MULTI/EXEC"
        return FakePipe(self.log)

    async def _one(self, *cmd):
        self.log.append(cmd)
        self.log.append(("round_trip",))
        return 1

    async def geoadd(self, *a):
        return await self._one("geoadd", *a)

    async def sadd(self, *a):
        return await self._one("sadd", *a)

    async def expire(self, *a):
        return await self._one("expire", *a)

    async def zrem(self, *a):
        return await self._one("zrem", *a)

    async def srem(self, *a):
        return await self._one("srem", *a)

    def commands(self):
        return [c for c in self.log if c[0] != "round_trip"]

    def round_trips(self):
        return sum(1 for c in self.log if c[0] == "round_trip")


@pytest.fixture
def side(monkeypatch):
    calls = {"approach": [], "trip_loc": [], "socket": [], "dispatch": [],
             "waitlist": [], "live_activity": []}
    redis = FakeRedis()

    async def _redis():
        return redis

    async def _approach(*a, **k):
        calls["approach"].append(a)

    async def _trip_loc(*a, **k):
        calls["trip_loc"].append(a)

    async def _socket(*a, **k):
        calls["socket"].append(k)

    async def _dispatch(*a, **k):
        calls["dispatch"].append(a)

    async def _waitlist(*a, **k):
        calls["waitlist"].append(a)
        return 0

    async def _live_activity(*a, **k):
        calls["live_activity"].append(a)

    from services.event_bus import event_bus
    monkeypatch.setattr(drivers, "_get_redis", _redis)
    monkeypatch.setattr(drivers, "maybe_notify_rider_approach", _approach)
    monkeypatch.setattr(drivers, "emit_driver_location", _socket)
    monkeypatch.setattr(drivers, "_HAS_FIRESTORE", False)
    monkeypatch.setattr(event_bus, "push_driver_location", _trip_loc)
    monkeypatch.setattr(event_bus, "push_dispatch_driver_location", _dispatch)
    monkeypatch.setattr("services.demand_waitlist.notify_waiting_riders", _waitlist)
    monkeypatch.setattr("routers.dispatch._clear_live_activity_offer", _live_activity)
    calls["redis"] = redis
    return calls


@pytest.fixture(autouse=True)
def warm_globals(monkeypatch):
    """Production between refreshes: the sector map, the maintenance flag and
    the presence latch are cached in the worker; the per-driver caches are
    cold. The sector OFF read cache (new) starts empty for every test."""
    monkeypatch.setattr(zone_polygons, "_sectors", [{
        "id": _SECTOR_ID,
        "bbox": [-80.25, 25.70, -80.10, 25.85],
        "polys": [list(_RING)],
    }])
    monkeypatch.setattr(zone_polygons, "_cache_ts", time.monotonic())
    system._set_maintenance_cache(False)
    presence_latch.reset_for_tests()
    presence_latch._cache = {}
    presence_latch._cache_at = time.monotonic()
    if hasattr(system, "_sector_off_cache"):
        monkeypatch.setattr(system, "_sector_off_cache", ())
    yield
    system._maint_cache = None
    presence_latch.reset_for_tests()


def _hdrs(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


def _cold(driver_id):
    drivers._driver_active_trip.pop(driver_id, None)
    drivers._driver_last_db_write.pop(driver_id, None)
    drivers._driver_locations.pop(driver_id, None)


async def _approve(db, driver, online):
    driver.is_verified = True
    driver.verification_status = "approved"
    driver.is_online = online
    driver.online_since = datetime.now(timezone.utc) if online else None
    await db.commit()


async def _warm_flag_reads(db):
    """The flag reads every online heartbeat makes, done once so their
    worker caches are warm (as they are for 5 s at a time in production)."""
    await system.maintenance_is_on(db)
    await system.sector_is_off(db, IN_LAT, IN_LNG)
    await db.commit()


async def _measured_patch(client, probe, driver, token, body):
    await asyncio.sleep(0)
    probe.on = True
    try:
        resp = await client.patch(f"/drivers/{driver.id}/location",
                                  headers=_hdrs(token), json=body)
    finally:
        probe.on = False
    for _ in range(3):  # let the fire-and-forget side tasks record
        await asyncio.sleep(0)
    return resp


async def _row(db, driver_id):
    db.expire_all()
    return (await db.execute(select(User).where(User.id == driver_id))).scalar_one()


# Measured on the code before 2026-12-14 (see the module docstring) and after.
# (checkouts, statements, commits, rollbacks, redis round trips)
_BEFORE = {
    "a_routine": (2, 5, 1, 1, 3),
    "a_routine_trip_cache_warm": (1, 4, 1, 0, 3),
    "b_going_online": (2, 5, 1, 1, 3),
    "c_going_offline": (3, 7, 2, 1, 2),
    "d_during_trip": (2, 5, 1, 1, 3),
}
_AFTER = {
    "a_routine": (1, 4, 1, 0, 1),
    "a_routine_trip_cache_warm": (1, 3, 1, 0, 1),
    "b_going_online": (1, 4, 1, 0, 1),
    "c_going_offline": (2, 6, 2, 0, 1),
    "d_during_trip": (1, 4, 1, 0, 1),
}
_KEYS = ("checkouts", "statements", "commits", "rollbacks", "redis_round_trips")


def _db_round_trips(c: tuple) -> int:
    """What the request costs on the production driver (psycopg): one BEGIN
    per checked-out connection + every statement + every COMMIT/ROLLBACK."""
    checkouts, statements, commits, rollbacks, _ = c
    return checkouts + statements + commits + rollbacks


def _assert_cheaper(case, probe, side):
    got = probe.counts()
    got["redis_round_trips"] = side["redis"].round_trips()
    got_t = tuple(got[k] for k in _KEYS)
    detail = f"{case}: {got} — statements: {probe.statements}"
    for key, have, limit in zip(_KEYS, got_t, _AFTER[case]):
        assert have <= limit, f"{key} went back up. {detail}"
    assert _db_round_trips(got_t) < _db_round_trips(_BEFORE[case]), detail
    assert got_t[0] <= _BEFORE[case][0], detail
    assert got_t[4] < _BEFORE[case][4], detail


# ── (a) an online driver's routine heartbeat ──────────────────────────────

async def test_routine_heartbeat(client, db, test_driver, probe, side):
    driver, token = test_driver
    await _approve(db, driver, online=True)
    await _warm_flag_reads(db)
    _cold(driver.id)
    before = datetime.now(timezone.utc)

    resp = await _measured_patch(client, probe, driver, token,
                                 {"lat": IN_LAT, "lng": IN_LNG, "is_online": True,
                                  "heading": 90.0, "speed": 8.0})

    assert resp.status_code == 200, resp.text
    assert resp.json() == {"status": "ok", "lat": IN_LAT, "lng": IN_LNG, "is_online": True}
    row = await _row(db, driver.id)
    assert (row.lat, row.lng, row.is_online) == (IN_LAT, IN_LNG, True)
    la = row.last_active_at if row.last_active_at.tzinfo else row.last_active_at.replace(tzinfo=timezone.utc)
    assert la >= before
    assert drivers._driver_locations[driver.id]["lat"] == IN_LAT
    assert drivers._driver_active_trip.get(driver.id)[1] is None
    assert side["dispatch"] == [(driver.id, IN_LAT, IN_LNG, True)]
    assert side["trip_loc"] == [] and side["socket"] == [] and side["approach"] == []
    assert side["waitlist"] == []
    assert side["redis"].commands() == [
        ("geoadd", "drivers:online", (IN_LNG, IN_LAT, str(driver.id))),
        ("sadd", "drivers:online:set", str(driver.id)),
        ("expire", "drivers:online:set", 300),
    ]
    _assert_cheaper("a_routine", probe, side)


async def test_routine_heartbeat_trip_cache_warm(client, db, test_driver, probe, side):
    driver, token = test_driver
    await _approve(db, driver, online=True)
    await _warm_flag_reads(db)
    _cold(driver.id)
    drivers._driver_active_trip[driver.id] = (time.monotonic(), None)

    resp = await _measured_patch(client, probe, driver, token,
                                 {"lat": IN_LAT, "lng": IN_LNG, "is_online": True})

    assert resp.status_code == 200, resp.text
    row = await _row(db, driver.id)
    assert (row.lat, row.lng, row.is_online) == (IN_LAT, IN_LNG, True)
    _assert_cheaper("a_routine_trip_cache_warm", probe, side)


# ── (b) going online ──────────────────────────────────────────────────────

async def test_going_online(client, db, test_driver, probe, side):
    driver, token = test_driver
    await _approve(db, driver, online=False)
    await _warm_flag_reads(db)
    _cold(driver.id)
    before = datetime.now(timezone.utc)

    resp = await _measured_patch(client, probe, driver, token,
                                 {"lat": IN_LAT, "lng": IN_LNG, "is_online": True,
                                  "explicit": True})

    assert resp.status_code == 200, resp.text
    assert resp.json() == {"status": "ok", "lat": IN_LAT, "lng": IN_LNG, "is_online": True}
    row = await _row(db, driver.id)
    assert (row.lat, row.lng, row.is_online) == (IN_LAT, IN_LNG, True)
    for col in (row.online_since, row.last_foreground_at, row.last_active_at):
        assert col is not None
        assert (col if col.tzinfo else col.replace(tzinfo=timezone.utc)) >= before
    assert side["waitlist"] == [(IN_LAT, IN_LNG)]
    assert side["dispatch"] == [(driver.id, IN_LAT, IN_LNG, True)]
    assert [c[0] for c in side["redis"].commands()] == ["geoadd", "sadd", "expire"]
    _assert_cheaper("b_going_online", probe, side)


async def test_going_online_lifts_a_latch_only_when_explicit(client, db, test_driver, side):
    """The forced-offline latch still refuses a plain heartbeat and is
    cleared (and committed) by an explicit GO."""
    driver, token = test_driver
    await _approve(db, driver, online=False)
    await presence_latch.latch(db, [driver.id])
    await db.commit()
    _cold(driver.id)

    resp = await client.patch(f"/drivers/{driver.id}/location", headers=_hdrs(token),
                              json={"lat": IN_LAT, "lng": IN_LNG, "is_online": True})
    assert resp.status_code == 403 and resp.json()["detail"] == "dispatch_offline"
    assert driver.id not in drivers._driver_locations

    resp = await client.patch(f"/drivers/{driver.id}/location", headers=_hdrs(token),
                              json={"lat": IN_LAT, "lng": IN_LNG, "is_online": True,
                                    "explicit": True})
    assert resp.status_code == 200, resp.text
    presence_latch._cache = None
    assert await presence_latch.is_latched(db, driver.id) is False
    assert (await _row(db, driver.id)).is_online is True


# ── (c) going offline ─────────────────────────────────────────────────────

async def test_going_offline(client, db, test_driver, test_rider, probe, side):
    driver, token = test_driver
    rider, _ = test_rider
    await _approve(db, driver, online=True)
    trip = Trip(rider_id=rider.id, pickup_address="a", dropoff_address="b",
                pickup_lat=IN_LAT, pickup_lng=IN_LNG, dropoff_lat=25.75,
                dropoff_lng=-80.2, fare=20.0, vehicle_type="sedan",
                status="requested", created_at=datetime.now(timezone.utc))
    db.add(trip)
    await db.commit()
    offer = DispatchOffer(trip_id=trip.id, driver_id=driver.id, status="pending")
    db.add(offer)
    await db.commit()
    offer_id, offer_driver = offer.id, driver.id
    await _warm_flag_reads(db)
    _cold(driver.id)

    resp = await _measured_patch(client, probe, driver, token,
                                 {"lat": IN_LAT, "lng": IN_LNG, "is_online": False})

    assert resp.status_code == 200, resp.text
    assert resp.json() == {"status": "ok", "lat": IN_LAT, "lng": IN_LNG, "is_online": False}
    row = await _row(db, driver.id)
    assert (row.lat, row.lng, row.is_online) == (IN_LAT, IN_LNG, False)
    assert row.online_since is None
    assert (row.offers_expired or 0) == 1
    db.expire_all()
    assert (await db.execute(select(DispatchOffer.status).where(
        DispatchOffer.id == offer_id))).scalar_one() == "expired"
    assert side["dispatch"] == [(offer_driver, IN_LAT, IN_LNG, False)]
    assert side["waitlist"] == [] and side["trip_loc"] == []
    assert side["redis"].commands() == [
        ("zrem", "drivers:online", str(offer_driver)),
        ("srem", "drivers:online:set", str(offer_driver)),
    ]
    _assert_cheaper("c_going_offline", probe, side)


# ── (d) during a trip ─────────────────────────────────────────────────────

async def test_heartbeat_during_a_trip(client, db, test_driver, test_trip, probe, side):
    driver, token = test_driver
    trip_id = test_trip.id
    await _approve(db, driver, online=True)
    await _warm_flag_reads(db)
    _cold(driver.id)

    resp = await _measured_patch(client, probe, driver, token,
                                 {"lat": IN_LAT, "lng": IN_LNG, "is_online": True,
                                  "heading": 45.0, "speed": 11.0, "eta_seconds": 240})

    assert resp.status_code == 200, resp.text
    assert resp.json() == {"status": "ok", "lat": IN_LAT, "lng": IN_LNG, "is_online": True}
    row = await _row(db, driver.id)
    assert (row.lat, row.lng, row.is_online) == (IN_LAT, IN_LNG, True)
    assert drivers._driver_active_trip.get(driver.id)[1] == trip_id
    assert side["approach"] == [(driver.id, 240, trip_id)]
    assert side["trip_loc"] == [(trip_id, driver.id, IN_LAT, IN_LNG)]
    assert side["socket"] == [{"trip_id": trip_id, "lat": IN_LAT, "lng": IN_LNG,
                               "heading": 45.0, "speed": 11.0}]
    assert side["dispatch"] == [(driver.id, IN_LAT, IN_LNG, True)]
    _assert_cheaper("d_during_trip", probe, side)


# ── The refusals answer exactly as before ─────────────────────────────────

async def test_unapproved_driver_cannot_go_online(client, db, test_driver, side):
    driver, token = test_driver
    driver.is_online = False
    await db.commit()
    drivers._driver_locations[driver.id] = {"lat": 1, "lng": 1, "is_online": True, "ts": 0}

    resp = await client.patch(f"/drivers/{driver.id}/location", headers=_hdrs(token),
                              json={"lat": IN_LAT, "lng": IN_LNG, "is_online": True})

    assert resp.status_code == 403
    assert resp.json()["detail"] == "account_not_approved"
    assert driver.id not in drivers._driver_locations
    assert (await _row(db, driver.id)).is_online is False
    assert side["redis"].commands() == []


async def test_stranded_status_heals_and_switch_refuses(client, db, test_driver, side):
    driver, token = test_driver
    await _approve(db, driver, online=True)
    driver.status = "waitlist"  # stranded review word: healed, then allowed
    await db.commit()
    resp = await client.patch(f"/drivers/{driver.id}/location", headers=_hdrs(token),
                              json={"lat": IN_LAT, "lng": IN_LNG, "is_online": True})
    assert resp.status_code == 200, resp.text
    assert (await _row(db, driver.id)).status == "active"

    driver = await _row(db, driver.id)
    driver.go_online_disabled = True
    await db.commit()
    resp = await client.patch(f"/drivers/{driver.id}/location", headers=_hdrs(token),
                              json={"lat": IN_LAT, "lng": IN_LNG, "is_online": True})
    assert resp.status_code == 403
    assert resp.json()["detail"] == "go_online_disabled"


async def test_maintenance_refuses_online(client, db, test_driver, side):
    driver, token = test_driver
    await _approve(db, driver, online=True)
    system._set_maintenance_cache(True)

    resp = await client.patch(f"/drivers/{driver.id}/location", headers=_hdrs(token),
                              json={"lat": IN_LAT, "lng": IN_LNG, "is_online": True})

    assert resp.status_code == 403
    assert resp.json()["detail"] == "maintenance"
    assert driver.id not in drivers._driver_locations
    # An offline heartbeat is still accepted while maintenance is on.
    resp = await client.patch(f"/drivers/{driver.id}/location", headers=_hdrs(token),
                              json={"lat": IN_LAT, "lng": IN_LNG, "is_online": False})
    assert resp.status_code == 200, resp.text
    assert (await _row(db, driver.id)).is_online is False


async def test_sector_gate_on_connect_only(client, db, test_driver, side):
    driver, token = test_driver
    await _approve(db, driver, online=False)

    # Connecting inside coverage but outside every sector: refused.
    resp = await client.patch(f"/drivers/{driver.id}/location", headers=_hdrs(token),
                              json={"lat": GAP_LAT, "lng": GAP_LNG, "is_online": True})
    assert resp.status_code == 403
    assert resp.json()["detail"] == "outside_service_area"
    assert (await _row(db, driver.id)).is_online is False

    # Already online, driving through the same gap: keeps reporting.
    await _approve(db, driver, online=True)
    _cold(driver.id)
    resp = await client.patch(f"/drivers/{driver.id}/location", headers=_hdrs(token),
                              json={"lat": GAP_LAT, "lng": GAP_LNG, "is_online": True})
    assert resp.status_code == 200, resp.text
    row = await _row(db, driver.id)
    assert (row.lat, row.lng, row.is_online) == (GAP_LAT, GAP_LNG, True)


async def test_zone_off_refuses_even_right_after_a_cached_read(client, db, test_driver, side):
    """The panel's OFF switch reaches the next heartbeat in the same worker
    at once, even though the previous heartbeat just cached "not off"."""
    driver, token = test_driver
    await _approve(db, driver, online=True)
    _cold(driver.id)
    resp = await client.patch(f"/drivers/{driver.id}/location", headers=_hdrs(token),
                              json={"lat": IN_LAT, "lng": IN_LNG, "is_online": True})
    assert resp.status_code == 200, resp.text

    res = await client.post("/admin/zone-demand", headers=_make_auth_headers("test-dispatch-key"),
                            json={"sector_id": _SECTOR_ID, "level": 0, "bonus": 0, "off": True})
    assert res.status_code == 200, res.text

    _cold(driver.id)
    resp = await client.patch(f"/drivers/{driver.id}/location", headers=_hdrs(token),
                              json={"lat": IN_LAT, "lng": IN_LNG, "is_online": True})
    assert resp.status_code == 403
    assert resp.json()["detail"] == "zone_disabled"
    assert driver.id not in drivers._driver_locations

    # Switched back on: allowed again at once.
    res = await client.post("/admin/zone-demand", headers=_make_auth_headers("test-dispatch-key"),
                            json={"sector_id": _SECTOR_ID, "level": 1, "bonus": 0, "off": False})
    assert res.status_code == 200, res.text
    resp = await client.patch(f"/drivers/{driver.id}/location", headers=_hdrs(token),
                              json={"lat": IN_LAT, "lng": IN_LNG, "is_online": True})
    assert resp.status_code == 200, resp.text


async def test_other_driver_is_refused(client, db, test_driver, test_rider, side):
    driver, token = test_driver
    rider, _ = test_rider
    resp = await client.patch(f"/drivers/{rider.id}/location", headers=_hdrs(token),
                              json={"lat": IN_LAT, "lng": IN_LNG, "is_online": True})
    assert resp.status_code == 403


async def test_sector_off_read_is_cached_five_seconds_per_worker(db, monkeypatch):
    """A switch written by another worker (here: straight into the row) is
    seen once this worker's 5 s window ends — the maintenance flag's rule."""
    from models.database import AppConfig

    assert await system.sector_is_off(db, IN_LAT, IN_LNG) is False
    db.add(AppConfig(key="sector_demand",
                     value='{"%s": {"level": 0, "bonus": 0, "off": true}}' % _SECTOR_ID))
    await db.commit()
    assert await system.sector_is_off(db, IN_LAT, IN_LNG) is False  # cached

    ts, demand = system._sector_off_cache
    monkeypatch.setattr(system, "_sector_off_cache",
                        (ts - system._SECTOR_OFF_CACHE_TTL_S - 0.01, demand))
    assert await system.sector_is_off(db, IN_LAT, IN_LNG) is True
    # Outside every sector there is nothing to read and nothing is off.
    assert await system.sector_is_off(db, 30.0, -90.0) is False


async def test_redis_failure_is_logged_and_the_heartbeat_still_lands(
        client, db, test_driver, side, monkeypatch, caplog):
    driver, token = test_driver
    await _approve(db, driver, online=True)
    _cold(driver.id)

    class BrokenPipe(FakePipe):
        async def execute(self, raise_on_error=True):
            raise ConnectionError("redis down")

    redis = side["redis"]
    monkeypatch.setattr(redis, "pipeline", lambda transaction=True: BrokenPipe(redis.log))

    resp = await client.patch(f"/drivers/{driver.id}/location", headers=_hdrs(token),
                              json={"lat": IN_LAT, "lng": IN_LNG, "is_online": True})

    assert resp.status_code == 200, resp.text
    row = await _row(db, driver.id)
    assert (row.lat, row.lng, row.is_online) == (IN_LAT, IN_LNG, True)
    assert any("Redis geo update failed" in r.getMessage() for r in caplog.records)


async def test_stale_reading_superseded_by_the_relay_skips_trip_work(
        client, db, test_driver, test_trip, side, monkeypatch):
    """A heartbeat whose reading is older than the live relay's fix keeps him
    online but moves nothing — no position write, no rider push — and so no
    longer needs the active-trip lookup either."""
    driver, token = test_driver  # test_trip: he IS on a trip (in_trip)
    await _approve(db, driver, online=True)
    driver.lat, driver.lng = 25.0, -80.0
    await db.commit()
    _cold(driver.id)

    async def _fresher(driver_id, captured_at):
        return True

    monkeypatch.setattr("services.driver_live_fix.fresher_live_fix", _fresher)
    old = datetime.fromtimestamp(time.time() - 120, tz=timezone.utc).isoformat()
    resp = await client.patch(f"/drivers/{driver.id}/location", headers=_hdrs(token),
                              json={"lat": IN_LAT, "lng": IN_LNG, "is_online": True,
                                    "captured_at": old})

    assert resp.status_code == 200, resp.text
    row = await _row(db, driver.id)
    assert (row.lat, row.lng, row.is_online) == (25.0, -80.0, True)
    assert side["trip_loc"] == [] and side["approach"] == [] and side["dispatch"] == []
    assert drivers._driver_active_trip.get(driver.id) is None
