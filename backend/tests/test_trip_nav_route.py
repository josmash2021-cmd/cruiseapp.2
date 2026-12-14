"""The driver's navigation route reaches the panel's trip map (owner
2026-12-14, "quiero ver la ruta exacta que está haciendo, cómo le aparece a
él en el mapa de navegación").

POST /trips/{id}/nav-route keeps it (only the trip's driver, only while he
drives it); GET /admin/trips/{id}/live returns it while it is fresh, his
and for the leg the trip is on.
"""
import json
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

from models.database import Trip, User
from services import trip_nav_route
from tests.conftest import _make_auth_headers
from tests.test_dispatch_trip_booking import _dispatch_headers

ROUTE = [[-86.8, 33.5], [-86.81, 33.51], [-86.82, 33.53], [-86.85, 33.55]]


class FakeRedis:
    def __init__(self):
        self.kv = {}
        self.ttl = {}

    async def set(self, k, v, ex=None):
        self.kv[k] = v
        self.ttl[k] = ex

    async def get(self, k):
        return self.kv.get(k)


@pytest.fixture
def fake_redis(monkeypatch):
    r = FakeRedis()

    async def _get():
        return r

    monkeypatch.setattr(trip_nav_route, "_get_redis", _get)
    monkeypatch.setattr(trip_nav_route, "_down_until", 0.0)
    return r


def _trip(rider_id, driver_id, status):
    return Trip(rider_id=rider_id, driver_id=driver_id, status=status,
                pickup_address="1 Main St", dropoff_address="2 Oak Ave",
                pickup_lat=33.5, pickup_lng=-86.8, dropoff_lat=33.55, dropoff_lng=-86.85,
                fare=20.0, vehicle_type="sedan")


def _driver_headers(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


async def _post(client, trip_id, token, **body):
    payload = {"leg": "pickup", "coords": ROUTE, "eta_s": 420, "meters": 3100.5}
    payload.update(body)
    return await client.post(f"/trips/{trip_id}/nav-route", json=payload,
                             headers=_driver_headers(token))


async def _live(client, trip_id):
    r = await client.get(f"/admin/trips/{trip_id}/live", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    return r.json()


@pytest.mark.asyncio
async def test_driver_posts_and_the_panel_sees_it(client, db, test_rider, test_driver, fake_redis):
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id, "driver_en_route")
    db.add(t)
    await db.commit()

    r = await _post(client, t.id, token)
    assert r.status_code == 200, r.text
    assert r.json() == {"ok": True, "stored": True}
    key = f"cruise:nav-route:v1:{t.id}"
    assert fake_redis.ttl[key] == 3 * 60 * 60
    stored = json.loads(fake_redis.kv[key])
    assert stored["leg"] == "pickup" and stored["driver_id"] == driver.id
    assert stored["coords"] == ROUTE and stored["eta_s"] == 420 and stored["meters"] == 3100.5
    assert datetime.fromisoformat(stored["at"]).tzinfo is not None

    body = await _live(client, t.id)
    nav = body["nav_route"]
    assert nav["leg"] == "pickup" and nav["coords"] == ROUTE
    assert nav["eta_s"] == 420 and nav["meters"] == 3100.5
    assert 0 <= nav["age_s"] < 60
    # Everything the page read before is still there.
    assert body["status"] == "driver_en_route" and body["live"] is True


@pytest.mark.asyncio
async def test_newest_route_wins(client, db, test_rider, test_driver, fake_redis):
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id, "accepted")
    db.add(t)
    await db.commit()
    await _post(client, t.id, token)
    newer = [[-86.8, 33.5], [-86.79, 33.52], [-86.85, 33.55]]
    assert (await _post(client, t.id, token, coords=newer, eta_s=None, meters=None)).status_code == 200
    nav = (await _live(client, t.id))["nav_route"]
    assert nav["coords"] == newer and nav["eta_s"] is None and nav["meters"] is None


@pytest.mark.asyncio
async def test_another_driver_is_refused(client, db, test_rider, test_driver, fake_redis):
    import jwt as _jwt
    rider, _ = test_rider
    driver, _ = test_driver
    other = User(first_name="Otro", last_name="Driver", email="other-nav@test.com",
                 phone="+11234567899", password_hash="x", role="driver", status="active",
                 created_at=datetime.now(timezone.utc))
    db.add(other)
    t = _trip(rider.id, driver.id, "driver_en_route")
    db.add(t)
    await db.commit()
    await db.refresh(other)
    other_token = _jwt.encode({"sub": str(other.id), "role": "driver", "type": "access"},
                              "test-jwt-secret", algorithm="HS256")
    r = await _post(client, t.id, other_token)
    assert r.status_code == 403, r.text
    assert fake_redis.kv == {}


@pytest.mark.asyncio
async def test_the_rider_is_refused(client, db, test_rider, test_driver, fake_redis):
    rider, rider_token = test_rider
    driver, _ = test_driver
    t = _trip(rider.id, driver.id, "in_trip")
    db.add(t)
    await db.commit()
    r = await _post(client, t.id, rider_token, leg="dropoff")
    assert r.status_code == 403, r.text


@pytest.mark.parametrize("status", ["requested", "scheduled", "scheduled_accepted",
                                    "completed", "cancelled"])
@pytest.mark.asyncio
async def test_not_driving_the_trip_is_409(client, db, test_rider, test_driver, fake_redis, status):
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id, status)
    db.add(t)
    await db.commit()
    r = await _post(client, t.id, token)
    assert r.status_code == 409, r.text
    assert fake_redis.kv == {}


@pytest.mark.asyncio
async def test_missing_trip_is_404(client, test_driver, fake_redis):
    _, token = test_driver
    r = await _post(client, 987654, token)
    assert r.status_code == 404


@pytest.mark.parametrize("body", [
    {"coords": [[-86.8, 33.5]]},                                  # one point
    {"coords": [[-86.8, 33.5]] * 801},                            # too many
    {"coords": [[-86.8, 33.5], [-86.8, 91.0]]},                   # lat out of range
    {"coords": [[-86.8, 33.5], [181.0, 33.5]]},                   # lng out of range
    {"coords": [[-86.8, 33.5], [-86.8]]},                         # not a pair
    {"coords": [[-86.8, 33.5], ["x", 33.5]]},                     # not a number
    {"leg": "stop"},
    {"eta_s": -1},
    {"eta_s": 86401},
    {"meters": 5_000_001},
])
@pytest.mark.asyncio
async def test_bad_body_is_422(client, db, test_rider, test_driver, fake_redis, body):
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id, "driver_en_route")
    db.add(t)
    await db.commit()
    r = await _post(client, t.id, token, **body)
    assert r.status_code == 422, r.text
    assert fake_redis.kv == {}


@pytest.mark.asyncio
async def test_non_finite_coords_are_422(client, db, test_rider, test_driver, fake_redis):
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id, "driver_en_route")
    db.add(t)
    await db.commit()
    raw = '{"leg":"pickup","coords":[[-86.8,33.5],[NaN,33.5]]}'
    r = await client.post(f"/trips/{t.id}/nav-route", content=raw,
                          headers={**_driver_headers(token), "Content-Type": "application/json"})
    assert r.status_code == 422, r.text
    assert fake_redis.kv == {}


@pytest.mark.asyncio
async def test_stale_route_is_not_shown(client, db, test_rider, test_driver, fake_redis):
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id, "driver_en_route")
    db.add(t)
    await db.commit()
    await _post(client, t.id, token)
    key = f"cruise:nav-route:v1:{t.id}"
    row = json.loads(fake_redis.kv[key])
    row["at"] = (datetime.now(timezone.utc) - timedelta(minutes=16)).isoformat()
    fake_redis.kv[key] = json.dumps(row)
    assert (await _live(client, t.id))["nav_route"] is None
    # 14 minutes old still counts.
    row["at"] = (datetime.now(timezone.utc) - timedelta(minutes=14)).isoformat()
    fake_redis.kv[key] = json.dumps(row)
    assert (await _live(client, t.id))["nav_route"] is not None


@pytest.mark.asyncio
async def test_wrong_leg_is_not_shown(client, db, test_rider, test_driver, fake_redis):
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id, "driver_en_route")
    db.add(t)
    await db.commit()
    # The app flipped to the drop-off a moment before the server's status:
    # kept, but not shown until the trip is in_trip.
    assert (await _post(client, t.id, token, leg="dropoff")).json()["stored"] is True
    assert (await _live(client, t.id))["nav_route"] is None
    t.status = "in_trip"
    await db.commit()
    assert (await _live(client, t.id))["nav_route"]["leg"] == "dropoff"
    # …and a pickup line is not shown on the drop-off leg.
    await _post(client, t.id, token, leg="pickup")
    assert (await _live(client, t.id))["nav_route"] is None


@pytest.mark.asyncio
async def test_finished_or_reassigned_trip_shows_no_route(client, db, test_rider, test_driver, fake_redis):
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id, "driver_en_route")
    db.add(t)
    await db.commit()
    await _post(client, t.id, token)
    t.status = "completed"
    await db.commit()
    assert (await _live(client, t.id))["nav_route"] is None
    # Reassigned to someone else: never the old driver's line.
    t.status = "driver_en_route"
    t.driver_id = None
    await db.commit()
    assert (await _live(client, t.id))["nav_route"] is None


@pytest.mark.asyncio
async def test_without_the_store_nothing_breaks(client, db, test_rider, test_driver, monkeypatch):
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id, "driver_en_route")
    db.add(t)
    await db.commit()

    async def _down():
        raise RuntimeError("no redis")

    monkeypatch.setattr(trip_nav_route, "_get_redis", _down)
    monkeypatch.setattr(trip_nav_route, "_down_until", 0.0)
    # Never a 5xx: the app's circuit breaker would count it as the backend down.
    r = await _post(client, t.id, token)
    assert r.status_code == 200 and r.json() == {"ok": True, "stored": False}
    body = await _live(client, t.id)
    assert body["nav_route"] is None and body["status"] == "driver_en_route"


def test_route_registered_once():
    root = Path(__file__).resolve().parents[1]
    main = (root / "main.py").read_text(encoding="utf-8")
    assert main.count("app.include_router(trip_nav_route_router)") == 1
    hits = [p.name for p in (root / "routers").glob("*.py")
            if '"/trips/{trip_id}/nav-route"' in p.read_text(encoding="utf-8")]
    assert hits == ["trip_nav_route.py"]


def test_coordinates_are_never_logged():
    root = Path(__file__).resolve().parents[1]
    for rel in ("routers/trip_nav_route.py", "services/trip_nav_route.py"):
        src = (root / rel).read_text(encoding="utf-8")
        assert "print(" not in src
        for line in src.splitlines():
            if "logging." in line:
                assert "coords" not in line, line
