"""The modern Reservas page (owner 2026-12-14, approved drawing
panel_redesign/reservas): "Por aprobar VIP" is its own tab, five numbers on
top, and every row carries what the cards and the 36-hour timeline draw —
photos (+ face), the category picture, the airport / port end the way the
apps write it, when the server offers it and when its driver must be
online, the pickup's wall clock for "Cambiar hora" and the payment. All of
it in batched reads: the number of queries does not grow with the rows.
"""
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from sqlalchemy import event

from main import app, engine
from models.database import AppConfig, RiderPaymentMethod, Trip, User, Vehicle
from routers.admin_reservations import router as _reservations_router
from services import driver_share_policy as policy
from services import local_zone, photo_face
from tests.conftest import _make_auth_headers

if not any(getattr(r, "path", None) == "/admin/reservations/board" for r in app.routes):
    app.include_router(_reservations_router)

ASSETS = Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets"
MIAMI = dict(pickup_lat=25.7617, pickup_lng=-80.1918, dropoff_lat=25.7959, dropoff_lng=-80.2870)
PHOTO = "https://firebasestorage.googleapis.com/v0/b/cruise/o/{}.jpg?alt=media"


@pytest.fixture(autouse=True)
def _no_face_fetch(monkeypatch):
    """faces_for queues a download for an unseen photo: never in a test."""
    seen = []
    monkeypatch.setattr(photo_face, "_schedule", lambda uid, url: seen.append(uid))
    return seen


def _panel():
    return _make_auth_headers("test-dispatch-key")


def _now():
    return datetime.now(timezone.utc)


async def _user(db, email, role="rider", **kw):
    u = User(first_name=kw.pop("first", "Ana"), last_name=kw.pop("last", "Perez"), email=email,
             password_hash="x", role=role, status=kw.pop("status", "active"), **kw)
    db.add(u)
    await db.commit()
    await db.refresh(u)
    return u


def _trip(rider_id, status, **kw):
    base = dict(rider_id=rider_id, status=status, fare=34.02, vehicle_type="comfort",
                pickup_address="Hoover Met Complex, 100 Ben Chapman Dr, Hoover, AL 35244, USA",
                dropoff_address="2100 Riverchase Galleria, Hoover, AL 35244, USA",
                pickup_lat=33.40, pickup_lng=-86.81, dropoff_lat=33.38, dropoff_lng=-86.80,
                created_at=_now() - timedelta(days=1))
    base.update(kw)
    return Trip(**base)


async def _vip_waiting(db, rider_id, hours_out=10):
    """A VIP booked by a rider: stamped like a booking path does (#136)."""
    now = _now()
    trip = Trip(rider_id=rider_id, status="scheduled", vehicle_type="vip", fare=142.0,
                pickup_address="Fisher Island, Miami Beach, FL 33109, USA",
                dropoff_address="PortMiami · Terminal A — Royal Caribbean",
                pickup_lat=25.7609, pickup_lng=-80.1428, dropoff_lat=25.7745, dropoff_lng=-80.1700,
                scheduled_at=now + timedelta(hours=hours_out),
                original_fare_cents=14200, driver_fare_cents=14200, rider_promo_total_cents=14200,
                platform_credit_cents=0, platform_credit_applied_cents=0, funding_source="rider")
    db.add(trip)
    assert await policy.stamp_new_trip(db, trip, source="test") is True
    await db.commit()
    await db.refresh(trip)
    return trip


def _rows(d):
    return [r for g in d["groups"] for r in g["rows"]]


@pytest.mark.asyncio
async def test_vip_waiting_for_approval_is_its_own_tab(client, db):
    rider = await _user(db, "rvm1@test.com", first="Grace", last="Miller")
    vip = await _vip_waiting(db, rider.id)
    plain = _trip(rider.id, "scheduled", scheduled_at=_now() + timedelta(hours=5), **MIAMI,
                  pickup_address="1200 Brickell Ave, Miami, FL 33131, USA")
    db.add(plain)
    await db.commit()

    d = (await client.get("/admin/reservations/board", headers=_panel())).json()
    # The six tabs the first page read keep their shape; the new one is apart.
    assert d["counts"]["sin_conductor"] == 1 and "por_aprobar" not in d["counts"]
    assert d["tab_counts"]["por_aprobar"] == 1 and d["tab_counts"]["proximas"] == 2
    assert d["states"]["FL"] == 2
    k = d["kpis"]
    assert k["sin_conductor"]["n"] == 1 and k["por_aprobar"]["n"] == 1
    assert k["por_aprobar"]["next"]["place"] == "PortMiami"
    assert k["por_aprobar"]["next"]["time"].endswith(("EST", "EDT"))
    assert {c["code"] for c in k["terminal"]["codes"]} == {"PortMiami"}

    by = {r["id"]: r for r in _rows(d)}
    row = by[vip.id]
    assert row["kind"] == "por_aprobar" and row["vip_pending"] is True
    assert row["pill"]["text"] == "Por aprobar"
    assert row["chip"] == {"text": "Por aprobar VIP", "tone": "vip"}
    assert row["can_offer"] is False and row["can_cancel"] is True and row["can_reschedule"] is True
    assert row["tier_key"] == "vip" and row["tier_label"] == "VIP"
    assert row["to_kind"] == "port" and row["to_label"] == "PortMiami · Terminal A — Royal Caribbean"
    assert row["to_sub"] == "Miami, FL"
    # Nobody sees it yet: the step that offers it waits, the approval is next.
    states = {s["t"]: s["state"] for s in row["steps"]}
    assert states["Espera tu aprobación del % (VIP)"] == "next"
    assert states["Se ofrece al conductor más cercano en línea"] == "later"

    only = (await client.get("/admin/reservations/board", params={"tab": "por_aprobar"},
                             headers=_panel())).json()
    assert [r["id"] for r in _rows(only)] == [vip.id]
    open_ = (await client.get("/admin/reservations/board", params={"tab": "sin_conductor"},
                              headers=_panel())).json()
    assert [r["id"] for r in _rows(open_)] == [plain.id]


@pytest.mark.asyncio
async def test_rows_carry_photos_car_and_the_server_times(client, db):
    rider = await _user(db, "rvm2@test.com", first="Valeria", last="Soto", average_rating=4.9,
                        photo_url=PHOTO.format("valeria"))
    drv = await _user(db, "rvm3@test.com", role="driver", first="Marcus", last="Hill",
                      is_online=False, verification_status="approved", average_rating=4.8,
                      photo_url=PHOTO.format("marcus"), drive_state="AL")
    aimed_at = await _user(db, "rvm4@test.com", role="driver", first="Pedro", last="Martin",
                           verification_status="approved", photo_url=PHOTO.format("pedro"))
    db.add(Vehicle(user_id=drv.id, make="Toyota", model="Camry", year=2022, color="Gris",
                   plate="KXW J19", plate_state="AL", vehicle_type="comfort", is_active=True))
    db.add(RiderPaymentMethod(user_id=rider.id, method_type="stripe_card",
                              display_name="Visa ending in 4242", is_default=True))
    db.add(AppConfig(key=f"photo_face:{rider.id}",
                     value=f'{{"url": "{photo_face._hash(PHOTO.format("valeria"))}", '
                           f'"face": {{"cx": 0.5, "cy": 0.4, "s": 0.2, "ar": 1.0}}}}'))
    sched = (_now() + timedelta(hours=7)).replace(second=0, microsecond=0)
    held = _trip(rider.id, "scheduled_accepted", driver_id=drv.id, scheduled_at=sched,
                 dropoff_address="BHM · Birmingham-Shuttlesworth — Delta Air Lines",
                 airport_code="BHM", is_airport=True, dropoff_lat=33.5629, dropoff_lng=-86.7535)
    untaken = _trip(rider.id, "scheduled", scheduled_at=sched + timedelta(hours=2),
                    created_at=_now() - timedelta(hours=1), funding_source="dispatch_courtesy",
                    scheduled_target_driver_id=aimed_at.id, **MIAMI,
                    pickup_address="1200 Brickell Ave, Miami, FL 33131, USA",
                    dropoff_address="MIA · Concourse D — American Airlines", airport_code="MIA",
                    is_airport=True)
    db.add_all([held, untaken])
    await db.commit()

    d = (await client.get("/admin/reservations/board", headers=_panel())).json()
    by = {r["id"]: r for r in _rows(d)}
    h, u = by[held.id], by[untaken.id]

    assert h["rider"]["photo"] == PHOTO.format("valeria")
    assert h["rider"]["photo_face"] == {"cx": 0.5, "cy": 0.4, "s": 0.2, "ar": 1.0}
    assert h["driver"] == {"id": drv.id, "name": "Marcus H.", "online": False, "phone": None}
    m = h["driver_more"]
    assert m["photo"] == PHOTO.format("marcus") and m["rating"] == 4.8
    assert (m["car"], m["color"], m["plate"], m["plate_state"]) == ("Toyota Camry", "Gris", "KXW J19", "AL")
    assert u["target"]["photo"] == PHOTO.format("pedro")
    assert u["driver_more"] is None

    # The airport end written the way the apps write it, the category picture.
    assert h["to_kind"] == "airport" and h["to_label"] == "BHM · Delta Air Lines"
    assert h["to_sub"] == "Birmingham-Shuttlesworth"
    assert h["from_kind"] is None and h["from_label"] == "Hoover Met Complex" and h["from_sub"] == "Hoover, AL"
    assert u["to_label"] == "MIA · Concourse D — American Airlines" and u["to_sub"] == "Miami"
    assert h["tier_key"] == "standard" and h["tier_label"] == "Standard"

    # Times are the server's rules (#103): online 30 min before; an untaken
    # one booked >= 3 h ahead is offered 2 h before; the wall clock is the pickup's.
    zone = local_zone.zone_for(held.pickup_lat, held.pickup_lng)
    assert datetime.fromisoformat(h["online_by"]) == sched - timedelta(minutes=30)
    assert h["offer_at"] is None
    assert h["pickup_local"] == sched.astimezone(zone).strftime("%Y-%m-%dT%H:%M")
    assert datetime.fromisoformat(u["offer_at"]) == untaken.scheduled_at.replace(tzinfo=timezone.utc) - timedelta(hours=2)
    assert h["chip"] == {"text": "Con conductor", "tone": "green"}
    assert h["card_note"].startswith("En línea antes de las ") or h["card_note"].startswith("Debe conectarse")
    assert u["chip"]["text"] == "Ofrecida a Pedro M."
    assert h["can_reschedule"] is True and u["can_reschedule"] is True

    # Payment: the card's label, or who pays; nothing when it is not known.
    assert u["payment"] == "Paga Cruise"
    assert h["payment"] == "Visa •••• 4242"
    # "Aeropuerto o puerto": both airports.
    assert {c["code"] for c in d["kpis"]["terminal"]["codes"]} == {"BHM", "MIA"}


@pytest.mark.asyncio
async def test_a_driver_late_to_go_online_is_counted(client, db):
    rider = await _user(db, "rvm5@test.com")
    off = await _user(db, "rvm6@test.com", role="driver", first="Luis", last="Mora",
                      is_online=False, verification_status="approved")
    db.add(_trip(rider.id, "scheduled_accepted", driver_id=off.id,
                 scheduled_at=_now() + timedelta(minutes=20)))
    await db.commit()
    d = (await client.get("/admin/reservations/board", headers=_panel())).json()
    assert d["kpis"]["con_conductor"] == {"n": 1, "online": 0, "offline": 1, "late": 1}
    row = _rows(d)[0]
    assert row["card_note"].startswith("Debe conectarse antes de las ")
    assert row["payment"] is None          # no card on file: never a guess


@pytest.mark.asyncio
async def test_live_search_and_history_cannot_be_rescheduled(client, db):
    rider = await _user(db, "rvm7@test.com")
    live = _trip(rider.id, "requested", scheduled_at=_now() + timedelta(minutes=25))
    gone = _trip(rider.id, "cancelled", scheduled_at=_now() - timedelta(hours=5),
                 updated_at=_now() - timedelta(hours=6), cancel_reason="rider_cancelled")
    db.add_all([live, gone])
    await db.commit()
    d = (await client.get("/admin/reservations/board", headers=_panel())).json()
    row = _rows(d)[0]
    assert row["id"] == live.id and row["can_reschedule"] is False and row["can_cancel"] is True
    assert row["offer_at"] is None and row["chip"]["text"] == "Buscando conductor"
    hist = (await client.get("/admin/reservations/board", params={"tab": "canceladas"},
                             headers=_panel())).json()
    row = _rows(hist)[0]
    assert row["can_reschedule"] is False and row["can_cancel"] is False and row["online_by"] is None


@pytest.mark.asyncio
async def test_queries_do_not_grow_with_the_rows(client, db):
    """No N+1: the board reads the same number of times for 2 rows or 8."""
    rider = await _user(db, "rvm8@test.com", photo_url=PHOTO.format("r"))

    async def add(n, base):
        for i in range(n):
            drv = await _user(db, f"rvm-d{base + i}@test.com", role="driver", first="D", last=str(i),
                              verification_status="approved", photo_url=PHOTO.format(f"d{base + i}"))
            db.add(Vehicle(user_id=drv.id, make="Kia", model="K5", year=2023, plate=f"P{base + i}",
                           vehicle_type="comfort", is_active=True))
            db.add(_trip(rider.id, "scheduled_accepted", driver_id=drv.id,
                         scheduled_at=_now() + timedelta(hours=3 + base + i)))
        await db.commit()

    async def count():
        n = 0

        def seen(*_a, **_k):
            nonlocal n
            n += 1
        event.listen(engine.sync_engine, "before_cursor_execute", seen)
        try:
            r = await client.get("/admin/reservations/board", headers=_panel())
        finally:
            event.remove(engine.sync_engine, "before_cursor_execute", seen)
        assert r.status_code == 200, r.text
        return n, len(_rows(r.json()))

    await add(2, 0)
    few, rows_few = await count()
    await add(6, 10)
    many, rows_many = await count()
    assert (rows_few, rows_many) == (2, 8)
    assert many == few, (few, many)


@pytest.mark.asyncio
async def test_driver_picker_carries_the_photo(client, db):
    rider = await _user(db, "rvm9@test.com")
    await _user(db, "rvm10@test.com", role="driver", first="Jorge", last="Vidal",
                verification_status="approved", photo_url="/photos/user_9.jpg")
    trip = _trip(rider.id, "scheduled", scheduled_at=_now() + timedelta(hours=6))
    db.add(trip)
    await db.commit()
    ds = (await client.get(f"/admin/reservations/{trip.id}/drivers", headers=_panel())).json()["drivers"]
    assert ds[0]["photo"].startswith("http") and ds[0]["photo"].endswith("/photos/user_9.jpg")


def test_modern_chunk_contract():
    src = (ASSETS / "reservations-Cruise2026.js").read_text(encoding="utf-8")
    assert "guard-pin panel_reservations_modern" in src
    assert "export{ReservationsBoard}" in src
    # The five numbers, the tabs (VIP included) and the timeline.
    assert "d.kpis" in src or "data.kpis" in src
    for tab in ('"por_aprobar","Por aprobar VIP"', "Próximas 36 horas", "eje en hora de Miami"):
        assert tab in src, tab
    assert 'timeZone:"America/New_York"' in src
    # Real photos with the face centred, initials only without one.
    assert "faceBox(" in src and "photo_face" in src
    # The category pictures are the app's own.
    assert "/static/tiers/${" in src
    # Every action stays on its own endpoint (rules 88, 96a, 97).
    assert "/admin/trips/${r.id}/reschedule" in src and "local:" in src
    assert "/admin/reservations/${r.id}/drivers" in src and "can_take" in src
    assert "/admin/trips/${x.id}/all-tiers" in src
    assert "trips-BkrykFxk" not in src
    # No silent failures.
    assert 'console.warn("[Reservations]' in src
