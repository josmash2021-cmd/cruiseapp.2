"""The panel's new "Nuevo viaje" page (owner 2026-12-14, drawing
https://claude.ai/artifact/MVByLnLnTB4xhuuj689Bdt): the rider's card, each
category's drivers nearby, the driver to offer it to before creating — and
the page keeps every field the old form sent."""
import pathlib
import re
from datetime import datetime, timedelta, timezone

import pytest

from models.database import RiderPaymentMethod, Trip, User
from tests.test_dispatch_trip_booking import _dispatch_headers, _make_driver

pytestmark = pytest.mark.asyncio

ASSETS = pathlib.Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets"


async def test_rider_card(client, db, test_rider):
    rider, _ = test_rider
    db.add(RiderPaymentMethod(user_id=rider.id, method_type="stripe_card",
                              display_name="Visa ending in 4242", stripe_pm_id="pm_x",
                              is_default=True))
    db.add(Trip(rider_id=rider.id, pickup_address="a", dropoff_address="b", pickup_lat=33.5,
                pickup_lng=-86.8, dropoff_lat=33.6, dropoff_lng=-86.7, status="completed",
                fare=12.0, vehicle_type="standard"))
    await db.commit()
    body = (await client.get(f"/admin/new-trip/rider/{rider.id}", headers=_dispatch_headers())).json()
    assert body["approved"] is True and body["can_approve_without_id"] is False
    assert body["trips"] == 1 and body["cards"] == 1
    assert body["first_name"] == "Test" and body["phone"] == rider.phone


async def test_a_new_rider_can_be_approved_without_id(client, db):
    u = User(first_name="Kristin", last_name="P", phone="+12147384164", password_hash="x",
             role="rider", status="active", registration_source="dispatch")
    db.add(u)
    await db.commit()
    await db.refresh(u)
    body = (await client.get(f"/admin/new-trip/rider/{u.id}", headers=_dispatch_headers())).json()
    assert body["approved"] is False and body["can_approve_without_id"] is True
    assert body["trips"] == 0 and body["cards"] == 0


async def test_rider_card_is_only_for_riders(client, db, test_driver):
    driver, _ = test_driver
    resp = await client.get(f"/admin/new-trip/rider/{driver.id}", headers=_dispatch_headers())
    assert resp.status_code == 404


async def test_endpoints_require_dispatch_auth(client):
    assert (await client.get("/admin/new-trip/rider/1")).status_code == 401
    assert (await client.get("/admin/new-trip/drivers?lat=33.5&lng=-86.8")).status_code == 401


async def test_drivers_near_the_pickup_by_category(client, db, monkeypatch):
    from services import pickup_eta
    vip, _ = await _make_driver(db, email="vip@t.com", tier="vip")
    std, _ = await _make_driver(db, email="std@t.com", tier="standard")
    off, _ = await _make_driver(db, email="off@t.com", tier="standard", online=False)
    stale, _ = await _make_driver(db, email="stale@t.com", tier="standard")
    stale.last_active_at = datetime.now(timezone.utc) - timedelta(hours=2)
    far, _ = await _make_driver(db, email="far@t.com", tier="standard")
    far.lat, far.lng = 25.77, -80.19  # Miami, not near Birmingham
    await db.commit()

    async def table(many, one, **_kw):
        # The VIP 4 min away, the Standard 9 min.
        return pickup_eta.TableResult("osrm", [(240, 1500), (540, 4000)][:len(many)])
    monkeypatch.setattr(pickup_eta, "road_table", table)
    from routers import admin_new_trip
    admin_new_trip._eta_cache.clear()

    resp = await client.get("/admin/new-trip/drivers", params={"lat": 33.5005, "lng": -86.8005},
                            headers=_dispatch_headers())
    assert resp.status_code == 200, resp.text
    body = resp.json()
    ids = [d["id"] for d in body["drivers"]]
    assert vip.id in ids and std.id in ids
    assert off.id not in ids and stale.id not in ids and far.id not in ids
    by_id = {d["id"]: d for d in body["drivers"]}
    # A VIP car serves VIP and Premium; a Standard car only Standard.
    assert set(by_id[vip.id]["can_take"]) == {"vip", "premium"}
    assert by_id[std.id]["can_take"] == ["standard"]
    assert body["tiers"]["vip"]["near"] == 1 and body["tiers"]["premium"]["near"] == 1
    assert body["tiers"]["standard"]["near"] == 1
    assert body["tiers"]["electric_pro"] == {"near": 0, "minutes": None}
    assert body["tiers"]["compact"]["near"] == 0
    mins = sorted(d["minutes"] for d in body["drivers"])
    assert mins == [4, 9]
    assert body["limit_minutes"] == 30  # Alabama


async def test_drivers_without_road_minutes_use_the_straight_line(client, db, monkeypatch):
    from services import pickup_eta
    d, _ = await _make_driver(db, email="solo@t.com", tier="compact")

    async def table(*_a, **_kw):
        return None
    monkeypatch.setattr(pickup_eta, "road_table", table)
    from routers import admin_new_trip
    admin_new_trip._eta_cache.clear()
    body = (await client.get("/admin/new-trip/drivers", params={"lat": 33.51, "lng": -86.81},
                             headers=_dispatch_headers())).json()
    row = next(x for x in body["drivers"] if x["id"] == d.id)
    assert row["minutes"] is None and row["near"] is True
    assert body["tiers"]["compact"]["near"] == 1


# ── The page ────────────────────────────────────────────────────────────

def _chunk():
    return (ASSETS / "new-trip-Cruise2026.js").read_text(encoding="utf-8")


async def test_new_trip_page_is_mounted_with_the_old_form_as_fallback():
    detail = (ASSETS / "index-B68rRA9U.js").read_text(encoding="utf-8")
    assert "guard-pin panel_new_trip_page" in detail
    assert 'import("./new-trip-Cruise2026.js")' in detail
    assert "function CreateTripClassic(){" in detail
    assert "Ra as CreateTripScreen" in detail
    # The old form is still whole (its own guards keep passing).
    assert "const[pmChoice,setPmChoice]=a.useState(null);" in detail
    # While its file downloads: a spinner, never the old form (rule #95).
    ra = detail[detail.index("function Ra(){"):detail.index("function CreateTripClassic(){")]
    assert "a.Suspense,{fallback:" in ra and "NewTripLazy" in ra and "CreateTripClassic" not in ra
    entry = (ASSETS / "index-CuQT_62K.js").read_text(encoding="utf-8")
    assert '()=>import("./new-trip-Cruise2026.js")' in entry


async def test_new_trip_page_sends_every_field_the_server_takes():
    js = _chunk()
    assert 'import{W as apiGet,L as apiPost,a8 as apiPatch,F as toast}from"./index-CuQT_62K.js";' in js
    assert "guard-pin panel_new_trip_page" in js
    # Same contract as the old form: POST /admin/trips/quote then POST /admin/trips.
    assert 'apiPost("/admin/trips/quote"' in js and 'apiPost("/admin/trips",' in js
    builders = js[js.index("function buildQuoteBody("):js.index("function ConfirmDialog(")]
    fields = set(re.findall(r"body\.([a-z_]+)=", builders))
    for key in ("rider_id", "pickup_address", "pickup_lat", "pickup_lng", "dropoff_address",
                "dropoff_lat", "dropoff_lng", "vehicle_type", "quote_id", "funding_mode",
                "allow_courtesy_when_unpaid", "scheduled_at", "target_driver_id",
                "payment_method_id", "tip_amount", "tip_funding", "notes", "airport_end",
                "airline", "custom_fare", "driver_share_percent", "stop_address", "stop_lat",
                "stop_lng"):
        assert key in fields, key
    from models.schemas import AdminCreateTripIn
    assert fields <= set(AdminCreateTripIn.model_fields), fields - set(AdminCreateTripIn.model_fields)


async def test_new_trip_page_has_the_drawing():
    js = _chunk()
    for text in ("Nuevo viaje", "Se cotiza solo mientras llenas · nada se crea hasta confirmar",
                 "Pasajero", "Ruta", "Cuándo", "Categoría", "Conductor", "Pago", "Notas",
                 "+ Crear pasajero aquí", "Recientes", "⇅ Invertir", "+ Agregar parada",
                 "Ahora", "Programar", "Automático (el más cercano)", "Se lo ofrecemos a él",
                 "Cobra al pasajero", "Lo paga Cruise", "% para el conductor",
                 "Pasajero paga", "Conductor recibe", "Cruise pone", "Borrador guardado",
                 "las ve el conductor", "Aprobar sin ID"):
        assert text in js, text
    assert "/admin/new-trip/drivers" in js and "/admin/new-trip/rider/" in js
    assert 'apiPost("/admin/riders"' in js
    assert "without_id:true" in js
    # The pickup's own clock for a reservation (rule #68) and the airline (#85).
    assert 'from"./local-zone-Cruise2026.js"' in js and "wallToIso(" in js
    assert "/admin/airports/near" in js
    # The rider's card picker and adding a card (rule #81).
    assert 'import("./rider-cards-Cruise2026.js")' in js
    # Never the rider's GPS (#67): the map is the route, nothing else.
    assert "booking-now" not in js


async def test_recent_riders_keep_only_id_and_short_name():
    """The operator's browser keeps no phone, email or full surname for
    "Recientes"; the draft goes away at create, at "Empezar de nuevo" and
    after 12 h."""
    js = _chunk()
    i = js.index("const recentOf=")
    recent_of = js[i:js.index(";", js.index("?{id:r.id", i)) + 1]
    assert "{id:r.id,name:" in recent_of
    for word in ("phone", "email", "last_name", "photo"):
        assert word not in recent_of, word
    writes = [m.start() for m in re.finditer(r"writeJson\(RECENT_KEY,", js)]
    assert len(writes) == 1
    assert "const keep=recentOf(rider);" in js[writes[0] - 200:writes[0]]
    assert "function readRecent(){const r=readJson(RECENT_KEY);return Array.isArray(r)?r.map(recentOf)" in js
    # The draft: deleted when the trip is created, when discarded, and when stale.
    assert js.count("writeJson(DRAFT_KEY,null)") >= 3
    assert "DRAFT_TTL_MS=12*3600e3" in js
