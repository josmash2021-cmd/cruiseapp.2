"""The modern Conductores page (owner 2026-12-14, approved drawing
panel_redesign/conductores): each row's level badge (CLAUDE.md #109, never
made up and never waited on), the plate's state, the "Ahora" strip's photos,
the online count inside each stage, and "Cargar más" (size)."""
import asyncio
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

from models.database import Trip, User, Vehicle
from routers import admin_drivers_list
from services import driver_levels
from tests.conftest import _make_auth_headers

ASSETS = Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets"
CHUNK = ASSETS / "drivers-list-Cruise2026.js"
PATH = "/admin/people/drivers"


@pytest.fixture(autouse=True)
def _mounted():
    from main import app
    if not any(getattr(r, "path", None) == PATH for r in app.routes):
        app.include_router(admin_drivers_list.router)
    yield


@pytest.fixture(autouse=True)
def _fresh_levels(monkeypatch):
    """Levels are cached per process for 10 min; ids repeat across tests."""
    admin_drivers_list._levels.clear()
    monkeypatch.setattr(admin_drivers_list, "_level_fill", None)
    yield
    admin_drivers_list._levels.clear()


@pytest.fixture
def no_osrm(monkeypatch):
    async def fake(jobs):
        return {(j[0], j[1]): 9 for j in jobs}
    monkeypatch.setattr(admin_drivers_list, "_etas", fake)


def _panel():
    return _make_auth_headers("test-dispatch-key")


async def _driver(db, email, first, last="Perez", **kw):
    kw.setdefault("status", "active")
    u = User(first_name=first, last_name=last, email=email, password_hash="x", role="driver", **kw)
    db.add(u)
    await db.commit()
    await db.refresh(u)
    return u


def _approved(**kw):
    return dict(verification_status="approved", is_verified=True, drive_state="FL",
                license_front_url="https://x/l.jpg", insurance_url="https://x/i.jpg",
                vehicle_registration_url="https://x/r.jpg", **kw)


@pytest.mark.asyncio
async def test_level_badge_only_for_approved_and_never_made_up(client, db, no_osrm, monkeypatch):
    oro = await _driver(db, "oro@test.com", "Maria", **_approved())
    broken = await _driver(db, "broken@test.com", "Luis", **_approved())
    applicant = await _driver(db, "app@test.com", "Omar", verification_status="pending")
    asked = []

    async def status(_db, d, **_kw):
        asked.append(d.id)
        if d.id == broken.id:
            raise RuntimeError("boom")
        return {"level": "oro"}

    monkeypatch.setattr(driver_levels, "driver_status", status)
    r = await client.get(PATH, headers=_panel(), params={"list": "todos"})
    assert r.status_code == 200, r.text
    rows = {x["id"]: x for x in r.json()["rows"]}
    assert rows[oro.id]["level"] == "oro"
    assert rows[broken.id]["level"] is None, "a failed lookup shows no badge, not Plata"
    assert rows[applicant.id]["level"] is None
    assert applicant.id not in asked, "applicants never cost a level lookup"

    # Known levels come from the cache: the next poll asks nobody.
    asked.clear()
    r = await client.get(PATH, headers=_panel(), params={"list": "todos"})
    assert {x["id"]: x["level"] for x in r.json()["rows"]}[oro.id] == "oro"
    assert asked == [broken.id], asked  # only the one still unknown is retried


@pytest.mark.asyncio
async def test_a_slow_level_lookup_never_holds_the_page(client, db, no_osrm, monkeypatch):
    d = await _driver(db, "slow@test.com", "Pedro", **_approved())
    gate = asyncio.Event()

    async def slow(_db, drv, **_kw):
        await gate.wait()
        return {"level": "platino"}

    monkeypatch.setattr(driver_levels, "driver_status", slow)
    monkeypatch.setattr(admin_drivers_list, "_LEVEL_WAIT_S", 0.05)
    r = await client.get(PATH, headers=_panel())
    assert r.status_code == 200
    assert r.json()["rows"][0]["level"] is None  # answered without it
    gate.set()
    await asyncio.wait_for(admin_drivers_list._level_fill, 2)
    r = await client.get(PATH, headers=_panel())
    assert r.json()["rows"][0]["id"] == d.id and r.json()["rows"][0]["level"] == "platino"


@pytest.mark.asyncio
async def test_faces_stage_online_plate_state_and_size(client, db, no_osrm, monkeypatch):
    async def status(_db, d, **_kw):
        return {"level": "plata"}
    monkeypatch.setattr(driver_levels, "driver_status", status)

    now = datetime.now(timezone.utc)
    rider = User(first_name="Ana", last_name="Torres", email="at@test.com", password_hash="x",
                 role="rider", status="active")
    db.add(rider)
    busy = await _driver(db, "busy@test.com", "Samuel", **_approved(
        is_online=True, last_active_at=now, lat=25.77, lng=-80.19, photo_url="https://x/s.jpg"))
    free = await _driver(db, "free@test.com", "Thomas", **_approved(
        is_online=True, last_active_at=now, online_since=now - timedelta(minutes=12)))
    off = await _driver(db, "off@test.com", "Hector", **_approved(last_active_at=now - timedelta(hours=2)))
    await _driver(db, "wait@test.com", "Rafael", verification_status="waitlist", drive_state="AL")
    db.add(Vehicle(user_id=busy.id, make="Cadillac", model="Escalade", year=2024, color="Negra",
                   plate="VXN 904", vehicle_type="vip"))
    db.add(Vehicle(user_id=free.id, make="Toyota", model="Camry", year=2023, color="Gris",
                   plate="TRD 221", vehicle_type="standard", plate_state="GA"))
    await db.commit()
    db.add(Trip(rider_id=rider.id, driver_id=busy.id, status="in_trip", fare=40, vehicle_type="vip",
                pickup_address="a", dropoff_address="b", pickup_lat=25.76, pickup_lng=-80.19,
                dropoff_lat=25.80, dropoff_lng=-80.20, created_at=now - timedelta(minutes=20),
                started_at=now - timedelta(minutes=5)))
    await db.commit()

    r = await client.get(PATH, headers=_panel())
    d = r.json()
    # The strip's photos: who is online, busiest first, never the offline.
    assert [f["id"] for f in d["faces"]] == [busy.id, free.id]
    assert d["faces"][0] == {"id": busy.id, "short": "Samuel P.", "photo_url": "https://x/s.jpg",
                             "state": "en_viaje"}
    # The strip itself keeps its exact shape (the old test pins it).
    assert set(d["strip"]) == {"online", "libres", "yendo", "en_viaje", "sin_senal"}
    # «11 en línea ahora» on the Aprobados card; the tabs inside a stage.
    assert d["stages"]["aprobados"] == {"n": 3, "online": 2}
    assert d["stages"]["lista_espera"] == {"n": 1, "online": 0}
    rows = {x["id"]: x for x in d["rows"]}
    # The plate's state: the car's registration, else where he drives (#108).
    assert rows[free.id]["vehicle"]["plate_state"] == "GA"
    assert rows[busy.id]["vehicle"]["plate_state"] == "FL"
    assert rows[off.id]["vehicle"] is None
    assert rows[busy.id]["live"]["trip"]["eta_min"] == 9
    assert rows[free.id]["level"] == "plata"

    # "Cargar más" grows the first page; paging still works.
    for i in range(30):
        await _driver(db, f"x{i}@test.com", f"Extra{i:02d}", verification_status="pending")
    r = await client.get(PATH, headers=_panel(), params={"list": "todos", "size": 30})
    d = r.json()
    assert len(d["rows"]) == 30 and d["page_size"] == 30 and d["total"] == 34 and d["pages"] == 2
    r = await client.get(PATH, headers=_panel(), params={"list": "todos", "size": 50})
    assert len(r.json()["rows"]) == 34
    r = await client.get(PATH, headers=_panel(), params={"list": "todos"})
    assert len(r.json()["rows"]) == 25, "the default page stays 25"
    assert (await client.get(PATH, headers=_panel(), params={"size": 401})).status_code == 422


def test_modern_chunk_contract():
    src = CHUNK.read_text(encoding="utf-8")
    assert "guard-pin panel_drivers_list" in src and "export{DriversList}" in src
    # The category pictures are the app's own, served by the backend.
    assert "/static/tiers/${" in src
    for tier in ("standard", "compact", "electric_pro", "premium", "vip"):
        assert (Path(__file__).resolve().parents[1] / "static" / "tiers" / f"{tier}.png").is_file(), tier
        assert f"{tier}:" in src
    # Levels (#109) with the drawing's names, the strip's photos, size.
    for word in ('"PLATA"', '"ORO"', '"PLATINO"', '"ÉLITE"'):
        assert word in src
    assert "d.faces" in src and "size:String(view.shown)" in src
    assert "Cargar más" in src and "vieja" in src and "Ofrecer" in src
    # Every action the old menu had is still one click away.
    for label in ("Ver ficha", "Llamar", "Escribir por soporte", "Ofrecerle un viaje", "Ver en el mapa",
                  "Abrir su viaje", "Pagar ahora", "Sacarlo de línea", "Ponerlo en línea",
                  "Desactivar o bloquear"):
        assert label in src, label
    # No silent failures.
    assert 'console.warn("[Drivers]"' in src
    assert ".catch(()=>{" not in src
    # Every row is its own grid: an "auto" column would not line up.
    assert "--dl-cols:" in src and " auto}" not in src.split("@container")[0]


@pytest.mark.asyncio
async def test_real_level_lookup_on_the_snapshot(client, db, no_osrm):
    """No fake: driver_levels.driver_status runs on the request's light
    snapshot of the driver (its own session) and the badge shows up."""
    driver_levels.clear_caches()
    d = await _driver(db, "real@test.com", "Keisha", **_approved(average_rating=4.95))
    await client.get(PATH, headers=_panel())
    if admin_drivers_list._level_fill is not None:
        await asyncio.wait_for(admin_drivers_list._level_fill, 10)
    r = await client.get(PATH, headers=_panel())
    row = next(x for x in r.json()["rows"] if x["id"] == d.id)
    assert row["level"] == "plata"  # no trips yet this month
