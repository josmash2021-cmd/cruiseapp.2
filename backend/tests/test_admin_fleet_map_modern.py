"""The modern Mapa page (owner 2026-12-14, panel redesign "Mapa"): glass
panels over the live map, the list with "Sin conductor · urgente" first and
the selected driver's card on the right. GET /admin/fleet/map grew what that
design shows, all batched:

- each driver: his car's category (the five the app sells; its picture is
  /static/tiers/{tier}.png), year and plate state; his level (#109, from a
  background fill the poll never waits for, except for the driver open in
  the card: `focus`); this month's acceptance (one grouped query per time
  zone, never one per driver);
- each trip: the rider's name, photo and rating — never his position (#67);
- each ride searching for a driver: how many free drivers of its category
  are near and the closest one's minutes by road (OSRM, free: only shown);
- each reservation without a driver: its hour in the pickup's zone (#68);
- the city with the most demand, from the ~400 m cells (never a rider).
"""
import asyncio
import json
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
import pytest_asyncio
from sqlalchemy import event

from models.database import DispatchOffer, Trip, User, Vehicle
from routers import admin_fleet_map, admin_home
from services import driver_levels
from services.nearest_city import nearest_city
from tests.test_dispatch_trip_booking import _dispatch_headers

BACKEND = Path(__file__).resolve().parents[1]
ASSETS = BACKEND / "dispatch_panel" / "assets"
HOLLYWOOD = (26.0112, -80.1495)
BIRMINGHAM = (33.52, -86.80)


@pytest_asyncio.fixture(autouse=True)
async def _fresh(monkeypatch):
    admin_home._eta_cache.clear()
    admin_home._heat_cache = None
    admin_fleet_map._levels.clear()
    admin_fleet_map._near_cache.clear()
    admin_fleet_map._level_fill = None

    async def no_router(*a, **k):  # never the network in tests
        return None

    monkeypatch.setattr(admin_home.pickup_eta, "road_table", no_router)
    yield
    task = admin_fleet_map._level_fill
    if task is not None and not task.done():
        try:
            await asyncio.wait_for(task, 5)
        except Exception:
            pass
    admin_fleet_map._level_fill = None
    admin_fleet_map._levels.clear()


def _driver(n, at, **kw):
    now = datetime.now(timezone.utc)
    u = User(first_name=f"Driver{n}", last_name="Moderno", email=f"fmm{n}@test.com", phone=f"+1555020{n:04d}",
             password_hash="x", role="driver", status="active", is_online=True, lat=at[0], lng=at[1],
             last_active_at=now, online_since=now - timedelta(hours=1), created_at=now)
    for k, v in kw.items():
        setattr(u, k, v)
    return u


def _car(user_id, tier, **kw):
    v = Vehicle(user_id=user_id, make="Toyota", model="Camry", year=2021, color="Gray",
                plate=f"T{user_id:03d} 1", vehicle_type=tier, is_active=True)
    for k, val in kw.items():
        setattr(v, k, val)
    return v


def _trip(rider_id, driver_id, status, at=HOLLYWOOD, **kw):
    now = datetime.now(timezone.utc)
    t = Trip(rider_id=rider_id, driver_id=driver_id, status=status,
             pickup_address="1111 N Ocean Dr, Hollywood, FL 33019, USA",
             dropoff_address="Fort Lauderdale-Hollywood International Airport, Fort Lauderdale, FL",
             pickup_lat=at[0], pickup_lng=at[1], dropoff_lat=26.0726, dropoff_lng=-80.1527,
             fare=38.1, vehicle_type="standard", created_at=now - timedelta(minutes=2))
    for k, v in kw.items():
        setattr(t, k, v)
    return t


async def _get(client, **params):
    r = await client.get("/admin/fleet/map", headers=_dispatch_headers(), params=params)
    assert r.status_code == 200, r.text
    return r.json()


@pytest.mark.asyncio
async def test_car_category_plate_and_the_rider_without_his_position(client, db, test_rider, monkeypatch):
    async def no_levels(users, focus):
        return {}
    monkeypatch.setattr(admin_fleet_map, "_levels_for", no_levels)
    rider, _ = test_rider
    rider.lat, rider.lng = 26.0301, -80.1777             # a rider's position must never leave
    rider.photo_url = "https://firebasestorage.googleapis.com/v0/b/x/o/riders%2Fluis.jpg"
    rider.average_rating = 4.8
    maria = _driver(1, (26.0035, -80.1395), drive_state="FL")
    bare = _driver(2, (26.03, -80.15))
    db.add_all([maria, bare])
    await db.commit()
    db.add(_car(maria.id, "premium", make="Chevrolet", model="Traverse", year=2022, plate="QRT 482", plate_state="fl"))
    db.add(_trip(rider.id, maria.id, "driver_en_route", vehicle_type="suv_xl",
                 driver_assigned_at=datetime.now(timezone.utc) - timedelta(minutes=3)))
    await db.commit()

    body = await _get(client)
    drv = {d["id"]: d for d in body["drivers"]}
    m = drv[maria.id]
    # `vehicle` keeps its four keys; the new car facts sit beside it.
    assert m["vehicle"] == {"make": "Chevrolet", "model": "Traverse", "color": "Gray", "plate": "QRT 482"}
    assert (m["tier"], m["tier_label"], m["car_year"], m["plate_state"]) == ("premium", "Premium", 2022, "FL")
    t = m["trip"]
    assert t["rider"] == "Test R." and t["rider_rating"] == 4.8 and t["fare"] == 38.1
    assert t["rider_photo"].endswith("riders%2Fluis.jpg")
    assert t["tier_key"] == "premium"            # suv_xl is Premium in the app's five
    # No car on file: no category, no year, nothing invented.
    b = drv[bare.id]
    assert b["vehicle"] is None and b["tier"] is None and b["car_year"] is None
    assert m["acceptance"] is None and m["level"] is None
    raw = json.dumps(body)
    assert "26.0301" not in raw and "-80.1777" not in raw
    # The picture of every category is served where the page asks for it.
    for key in ("standard", "compact", "electric_pro", "premium", "vip"):
        assert (BACKEND / "static" / "tiers" / f"{key}.png").is_file(), key


@pytest.mark.asyncio
async def test_acceptance_is_one_query_per_time_zone(client, db, test_rider, monkeypatch):
    async def no_levels(users, focus):
        return {}
    monkeypatch.setattr(admin_fleet_map, "_levels_for", no_levels)
    rider, _ = test_rider
    now = datetime.now(timezone.utc)
    a = _driver(1, HOLLYWOOD, drive_state="FL")
    b = _driver(2, (26.05, -80.14), drive_state="FL")
    c = _driver(3, BIRMINGHAM, drive_state="AL")
    db.add_all([a, b, c])
    await db.commit()
    trip = _trip(rider.id, None, "cancelled")
    db.add(trip)
    await db.commit()
    rows = [(a, "accepted")] * 3 + [(a, "rejected"), (a, "expired"), (a, "reassigned"), (c, "accepted"), (c, "rejected")]
    for who, st in rows:
        db.add(DispatchOffer(trip_id=trip.id, driver_id=who.id, status=st, created_at=now - timedelta(seconds=30)))
    db.add(DispatchOffer(trip_id=trip.id, driver_id=a.id, status="rejected", created_at=now - timedelta(days=40)))
    await db.commit()

    from main import engine
    seen = []

    def count(conn, cursor, statement, params, context, executemany):
        if "dispatch_offers" in statement:
            seen.append(statement)
    event.listen(engine.sync_engine, "before_cursor_execute", count)
    try:
        body = await _get(client)
    finally:
        event.remove(engine.sync_engine, "before_cursor_execute", count)
    acc = {d["id"]: d["acceptance"] for d in body["drivers"]}
    assert acc[a.id] == 0.6          # 3 of 5 decided this month; reassigned and last month don't count
    assert acc[b.id] is None          # no offers = no number, never 0 %
    assert acc[c.id] == 0.5
    assert len(seen) == 2             # Eastern + Central: one grouped query each, not one per driver


@pytest.mark.asyncio
async def test_a_ride_searching_says_who_is_near_and_how_far(client, db, test_rider, monkeypatch):
    async def no_levels(users, focus):
        return {}
    monkeypatch.setattr(admin_fleet_map, "_levels_for", no_levels)
    asked = []

    async def table(many, one, *, many_are_sources, low_priority=False, use_mapbox=True):
        asked.append((list(many), one, use_mapbox))
        return admin_fleet_map.pickup_eta.TableResult("osrm", [(600, 5000), (420, 3000)][:len(many)])

    monkeypatch.setattr(admin_home.pickup_eta, "road_table", table)
    rider, _ = test_rider
    now = datetime.now(timezone.utc)
    near1 = _driver(1, (26.02, -80.15))
    near2 = _driver(2, (26.00, -80.14))
    far = _driver(3, (26.30, -80.15))                                   # ~32 km: past Florida's reach
    sedan = _driver(4, (26.012, -80.15))                                 # close, other category
    busy = _driver(5, (26.013, -80.149))
    quiet = _driver(6, (26.014, -80.149), last_active_at=now - timedelta(minutes=10))
    db.add_all([near1, near2, far, sedan, busy, quiet])
    await db.commit()
    for d in (near1, near2, far, busy, quiet):
        db.add(_car(d.id, "compact", model="RAV4"))
    db.add(_car(sedan.id, "standard"))
    searching = _trip(rider.id, None, "requested", vehicle_type="compact")
    db.add_all([searching, _trip(rider.id, busy.id, "in_trip", started_at=now)])
    await db.commit()

    w = {x["id"]: x for x in (await _get(client))["waiting"]}[searching.id]
    assert w["tier_key"] == "compact" and w["tier_label"] == "Compact" and w["eligible"] == ["compact"]
    assert w["near"] == {"count": 2, "eta_min": 7}
    # One free OSRM call with the closest few, never Mapbox for a number only shown.
    mine = [x for x in asked if x[1] == HOLLYWOOD]        # (the busy driver's own minutes are another call)
    assert len(mine) == 1 and len(mine[0][0]) == 2 and all(x[2] is False for x in asked)
    assert w["reservation"] is False and w["at_clock"] is None


@pytest.mark.asyncio
async def test_a_reservation_without_driver_reads_in_its_pickups_hour(client, db, test_rider, monkeypatch):
    async def no_levels(users, focus):
        return {}
    monkeypatch.setattr(admin_fleet_map, "_levels_for", no_levels)
    rider, _ = test_rider
    now = datetime.now(timezone.utc)
    at = now + timedelta(minutes=90)
    resv = _trip(rider.id, None, "scheduled", at=BIRMINGHAM, scheduled_at=at,
                 created_at=now - timedelta(hours=5), vehicle_type="premium")
    db.add(resv)
    await db.commit()
    w = {x["id"]: x for x in (await _get(client))["waiting"]}[resv.id]
    day, clock = admin_home._day_time(at, BIRMINGHAM[0], BIRMINGHAM[1], now)
    assert w["reservation"] is True and w["near"] is None
    assert (w["at_day"], f'{w["at_clock"]} {w["at_zone"]}') == (day, clock)
    assert w["at_zone"] in ("CST", "CDT")          # Alabama's hour, not the browser's
    assert w["eligible"] == ["premium", "vip"]      # a VIP car can serve a Premium request


@pytest.mark.asyncio
async def test_levels_come_from_a_fill_the_poll_never_waits_for_but_the_card(client, db, monkeypatch):
    order = []

    async def fake_status(s, d):
        order.append(d.id)
        if d.id == boom.id:
            raise RuntimeError("lookup failed")
        return {"level": "oro" if d.id == card.id else "plata"}

    monkeypatch.setattr(driver_levels, "driver_status", fake_status)
    other = _driver(1, HOLLYWOOD)
    card = _driver(2, (26.02, -80.15))
    boom = _driver(3, (26.03, -80.15))
    db.add_all([other, card, boom])
    await db.commit()

    # Nobody open in the card: the poll answers with what it knows (nothing yet).
    first = {d["id"]: d["level"] for d in (await _get(client))["drivers"]}
    assert set(first.values()) == {None}
    await admin_fleet_map._level_fill
    second = {d["id"]: d["level"] for d in (await _get(client))["drivers"]}
    assert second[card.id] == {"key": "oro", "label": "Oro"}
    assert second[other.id] == {"key": "plata", "label": "Plata"}
    assert second[boom.id] is None                    # a failed lookup is no level, never a made-up one
    calls = len(order)
    await _get(client)
    assert len(order) == calls                        # known (or just failed): not asked again

    # The driver open in the card is asked first and waited for.
    admin_fleet_map._levels.clear()
    order.clear()
    got = {d["id"]: d["level"] for d in (await _get(client, focus=card.id))["drivers"]}
    assert order[0] == card.id
    assert got[card.id] == {"key": "oro", "label": "Oro"}


@pytest.mark.asyncio
async def test_most_demand_is_a_city_never_a_point(client, db, monkeypatch):
    cells = [{"lat": 26.0195, "lng": -80.1195, "w": 3.0, "market": "FL"},
             {"lat": 26.12, "lng": -80.14, "w": 1.0, "market": "FL"},
             {"lat": 33.52, "lng": -86.80, "w": 2.0, "market": "AL"}]

    async def heat(db):
        return cells
    monkeypatch.setattr(admin_fleet_map, "_heat", heat)
    body = await _get(client)
    assert body["heat_top"]["FL"] == nearest_city(26.0195, -80.1195)[1]
    assert body["heat_top"]["AL"] == nearest_city(33.52, -86.80)[1]
    assert body["heat_top"]["all"] == body["heat_top"]["FL"]


def test_the_page_is_the_approved_design():
    src = (ASSETS / "fleet-map-Cruise2026.js").read_text(encoding="utf-8")
    assert src.count("guard-pin panel_fleet_map:") == 1
    # The card's driver is the poll's focus (his level is waited for).
    assert 'apiGet("/admin/fleet/map",{query:f!=null?{focus:f}:undefined' in src
    # Glass panels; the map is its own stacking context so no marker or
    # callout ever draws over a panel.
    assert "backdrop-filter:blur(22px) saturate(150%)" in src
    assert ".fm-canvas{position:absolute;inset:0;z-index:0}" in src
    # The category pictures the app uses.
    assert "/static/tiers/${" in src
    # "Sin conductor · urgente" first, with the existing reassign endpoint.
    assert "SIN CONDUCTOR · " in src and '"urgente"' in src
    assert "apiPost(`/admin/trips/${w.id}/reassign`,chosen?{mode:\"driver\",driver_id:chosen.d.id}:{mode:\"nearest\"}" in src
    assert "apiPost(`/admin/trips/${w.id}/reassign`,{mode:\"nearest\"}" in src
    # Layers, legend, buttons and the old features stay.
    for text in ('"Conductores"', '"Viajes"', '"Demanda"', '"Zonas"', '"Llamar"', '"Escribir"', '"Ficha"',
                 '"Ofrecer viaje"', "Nivel ", '"Aceptación"', '"La línea es"', "más cerca primero",
                 "STALE_MS=180000", 'classList.add("fm-full")', "fetchStreetRoute(from,target,token)"):
        assert text in src, text
    # No silent failures, and still no pasajero points (#67).
    assert 'console.warn("[FleetMap] "' in src
    assert "riders" not in src.lower()
    # Marker roots out of the page flow (CLAUDE.md #87); the pin's foot has
    # its own class (".fm-foot" is the list's footer).
    assert ".fm-wait{display:flex;flex-direction:column;align-items:center;cursor:pointer;position:absolute;top:0;left:0}" in src
    assert ".fm-end{width:19px;height:19px;" in src and "position:absolute;top:0;left:0}" in src
    assert 'class="fm-pfoot"' in src and 'class="fm-foot"' not in src
    # What rides ON the map (callout, hover card, pickup/destination labels)
    # is solid: a backdrop blur re-done under a moving marker costs every
    # frame for hours, and Chrome may skip painting it.
    import re
    for rule in ("fm-pill", "fm-peek", "fm-lbl"):
        css = re.search(r"\." + rule + r"\{[^}]*\}", src).group(0)
        assert "backdrop-filter" not in css, rule
    # The hover card stays while the mouse is on the arrow or on the card.
    assert ".fm-drv.peek:not(.sel) .fm-peek{display:block}" in src
