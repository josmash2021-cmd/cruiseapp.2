"""The modern Viajes page's cards (owner 2026-12-14, approved design
panel_redesign/viajes): GET /admin/trips/board brings what each card shows —
the riders' and drivers' real photos and ratings, the car with its plate and
the plate's state, the category's picture key, the two ends for the little
map, the airport / port chip, the payment, the wait, and for a ride searching
the free drivers near it and the offers sent — batched (no query per trip),
and never a rider's position (CLAUDE.md #67).
"""
import json
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest
from sqlalchemy import event

from models.database import AppConfig, DispatchOffer, RiderPaymentMethod, Trip, User, Vehicle
from services import photo_face
from tests.conftest import _make_auth_headers

ASSETS = Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets"
PHOTO = "https://firebasestorage.googleapis.com/v0/b/x/o/{}.jpg"


def _now():
    return datetime.now(timezone.utc)


def _panel():
    return _make_auth_headers("test-dispatch-key")


@pytest.fixture(autouse=True)
def _no_face_downloads(monkeypatch):
    """A photo nobody looked at yet is queued for the face finder, which
    downloads it: never from a test."""
    monkeypatch.setattr(photo_face, "_schedule", lambda *a, **k: None)


async def _user(db, email, role="rider", **kw):
    u = User(first_name=kw.pop("first", "Ana"), last_name=kw.pop("last", "Perez"), email=email,
             password_hash="x", role=role, status="active", **kw)
    db.add(u)
    await db.commit()
    await db.refresh(u)
    return u


def _trip(rider_id, status, **kw):
    base = dict(rider_id=rider_id, status=status, fare=38.10, vehicle_type="premium",
                pickup_address="Margaritaville Hollywood Beach, 1111 N Ocean Dr, Hollywood, FL 33019, USA",
                dropoff_address="FLL · Terminal 1 — United Airlines", airport_code="FLL",
                pickup_lat=26.0196, pickup_lng=-80.1157, dropoff_lat=26.0742, dropoff_lng=-80.1506,
                created_at=_now() - timedelta(minutes=6))
    base.update(kw)
    return Trip(**base)


async def _board(client, tab="vivo", **params):
    r = await client.get("/admin/trips/board", headers=_panel(), params={"tab": tab, **params})
    assert r.status_code == 200, r.text
    return r.json()


@pytest.mark.asyncio
async def test_a_card_has_photos_car_plate_ends_and_payment(client, db):
    rider = await _user(db, "c1@test.com", first="Luis", last="Ramirez", photo_url=PHOTO.format("luis"),
                        average_rating=4.83, lat=26.5, lng=-80.5)   # his own GPS: never on the card
    driver = await _user(db, "c2@test.com", role="driver", first="Maria", last="Gonzalez",
                         photo_url=PHOTO.format("maria"), average_rating=4.91,
                         lat=26.01, lng=-80.12, drive_state="FL", last_active_at=_now())
    db.add(Vehicle(user_id=driver.id, make="Chevrolet", model="Traverse", year=2022, color="Gris",
                   plate="QRT 482", plate_state="fl", vehicle_type="premium", is_active=True))
    db.add(RiderPaymentMethod(user_id=rider.id, method_type="stripe_card",
                              display_name="Visa ending in 4242", is_default=True))
    db.add(AppConfig(key=photo_face._KEY.format(rider.id),
                     value=json.dumps({"url": photo_face._hash(PHOTO.format("luis")),
                                       "face": {"cx": .5, "cy": .4, "s": .2, "ar": 1.0}})))
    db.add(_trip(rider.id, "driver_en_route", driver_id=driver.id,
                 driver_assigned_at=_now() - timedelta(minutes=2)))
    await db.commit()

    d = await _board(client, "vivo")
    [row] = d["rows"]
    assert row["kind"] == "pickup"
    assert (row["rider"], row["rider_id"], row["rider_rating"]) == ("Luis R.", rider.id, 4.83)
    assert row["rider_photo"] == PHOTO.format("luis") and row["rider_face"]["s"] == .2
    assert (row["driver"], row["driver_id"], row["driver_rating"]) == ("Maria G.", driver.id, 4.91)
    assert row["driver_photo"] == PHOTO.format("maria")
    assert row["car"] == {"make": "Chevrolet", "model": "Traverse", "year": 2022, "color": "Gris"}
    assert (row["plate"], row["plate_state"]) == ("QRT 482", "FL")
    assert (row["tier_key"], row["tier_label"]) == ("premium", "Premium")
    assert row["airport"] == "FLL" and row["port"] is None
    assert row["to"] == "FLL · Terminal 1 — United Airlines"
    assert row["from"].startswith("Margaritaville Hollywood Beach")
    assert row["pickup"] == {"lat": 26.0196, "lng": -80.1157}
    assert row["dropoff"] == {"lat": 26.0742, "lng": -80.1506}
    assert row["payment"] == "Visa •••• 4242" and row["price_shown"] == 38.10
    # The driver's position is on the card (the little map); the rider's never.
    assert row["position"]["lat"] == 26.01 and row["position"]["lng"] == -80.12
    text = json.dumps(d)
    assert "26.5" not in text and "-80.5," not in text and "-80.5}" not in text


@pytest.mark.asyncio
async def test_live_tab_can_list_the_searching_rides_and_kpis_count(client, db):
    rider = await _user(db, "k1@test.com")
    driver = await _user(db, "k2@test.com", role="driver", first="Jorge", last="Lopez",
                         lat=26.02, lng=-80.12, last_active_at=_now())
    now = _now()
    db.add_all([
        _trip(rider.id, "requested", created_at=now - timedelta(minutes=3)),
        _trip(rider.id, "requested", created_at=now - timedelta(seconds=40)),
        _trip(rider.id, "arrived", driver_id=driver.id, arrived_at=now - timedelta(minutes=2)),
        _trip(rider.id, "in_trip", driver_id=driver.id, started_at=now - timedelta(minutes=5)),
        _trip(rider.id, "scheduled", scheduled_at=now + timedelta(hours=4), created_at=now - timedelta(days=1)),
        _trip(rider.id, "scheduled_accepted", driver_id=driver.id, scheduled_at=now + timedelta(hours=6),
              created_at=now - timedelta(days=1)),
        _trip(rider.id, "completed", driver_id=driver.id, fare=41.75, tip_amount=5.0,
              completed_at=now - timedelta(minutes=1)),
        _trip(rider.id, "cancelled", updated_at=now - timedelta(minutes=1), cancel_reason="rider_cancelled"),
        _trip(rider.id, "cancelled", updated_at=now - timedelta(minutes=1), cancel_reason="driver no show"),
    ])
    await db.commit()

    plain = await _board(client, "vivo")
    assert {r["kind"] for r in plain["rows"]} == {"wait", "ontrip"}
    both = await _board(client, "vivo", search_in_live="true")
    assert sorted(r["kind"] for r in both["rows"]) == ["ontrip", "search", "search", "wait"]
    # The counts stay per tab (the page adds vivo + busca for «En vivo»).
    assert both["counts"]["vivo"]["all"] == 2 and both["counts"]["busca"]["all"] == 2

    k = both["kpis"]["all"]
    assert k["live"] == {"n": 2, "arrived": 1, "pickup": 0, "ontrip": 1}
    assert k["search"]["n"] == 2 and k["search"]["oldest"] is not None
    assert k["reservas"]["n"] == 2 and k["reservas"]["open"] == 1
    assert k["reservas"]["next"]["day"] and "M" in k["reservas"]["next"]["clock"]
    assert k["hechos"] == {"n": 1, "collected": 46.75}
    assert k["cancel"] == {"n": 2, "by_rider": 1}
    assert both["kpis"]["FL"]["live"]["n"] == 2 and both["kpis"]["AL"]["live"]["n"] == 0


@pytest.mark.asyncio
async def test_wait_searching_near_offers_and_boost(client, db):
    rider = await _user(db, "w1@test.com")
    near = await _user(db, "w2@test.com", role="driver", first="Andre", last="Brooks", is_online=True,
                       lat=26.03, lng=-80.12, last_active_at=_now())
    far = await _user(db, "w3@test.com", role="driver", first="Far", last="Away", is_online=True,
                      lat=30.4, lng=-87.2, last_active_at=_now())
    other_tier = await _user(db, "w4@test.com", role="driver", first="Std", last="Car", is_online=True,
                             lat=26.02, lng=-80.12, last_active_at=_now())
    waiting = await _user(db, "w5@test.com", role="driver", first="Wait", last="Er",
                          lat=26.0197, lng=-80.1158, last_active_at=_now())
    for u, tier in ((near, "premium"), (far, "premium"), (other_tier, "standard"), (waiting, "vip")):
        db.add(Vehicle(user_id=u.id, make="Make", model="Model", year=2024, plate=f"P{u.id}",
                       vehicle_type=tier, is_active=True))
    search = _trip(rider.id, "requested", created_at=_now() - timedelta(minutes=2), driver_share_rate=0.7)
    vip_wait = _trip(rider.id, "arrived", driver_id=waiting.id, vehicle_type="vip",
                     arrived_at=_now() - timedelta(minutes=3), driver_share_rate=0.65)
    db.add_all([search, vip_wait])
    await db.commit()
    db.add_all([
        DispatchOffer(trip_id=search.id, driver_id=far.id, status="expired",
                      created_at=_now() - timedelta(seconds=90)),
        DispatchOffer(trip_id=search.id, driver_id=near.id, status="pending",
                      created_at=_now() - timedelta(seconds=25)),
        AppConfig(key=f"trip_boost:{search.id}", value="500"),
    ])
    await db.commit()

    d = await _board(client, "vivo", search_in_live="true")
    rows = {r["id"]: r for r in d["rows"]}
    s = rows[search.id]
    assert s["kind"] == "search" and s["driver_id"] is None and s["position"] is None
    # Only the free premium car within reach (not the far one, not a sedan).
    assert s["near"]["count"] == 1
    assert s["offers"]["sent"] == 2 and s["offers"]["pending_since"]
    assert s["can_boost"] is True and s["boost"] == 5.0 and s["driver_gets"] is not None
    w = rows[vip_wait.id]
    assert w["kind"] == "wait" and w["wait"]["free_min"] == 10 and w["wait"]["from"]
    assert w["position"] is not None and w["can_boost"] is False and w["offers"] is None


@pytest.mark.asyncio
async def test_ports_are_in_the_airport_tab_and_guests_have_no_account(client, db):
    web = await _user(db, "web@test.com", first="Web", last="Booking", photo_url=PHOTO.format("web"))
    port = _trip(web.id, "requested", airport_code=None, vehicle_type="standard",
                 guest_first_name="Sofia", guest_last_name="Torres", guest_phone="+13055550101",
                 pickup_address="Gulfstream Park, 901 S Federal Hwy, Hallandale Beach, FL 33009, USA",
                 dropoff_address="PortMiami · Terminal E — Carnival Cruise Line",
                 pickup_lat=25.979, pickup_lng=-80.142, dropoff_lat=25.777832, dropoff_lng=-80.173694)
    courtesy = _trip(web.id, "requested", fare=0.0, funding_source="dispatch_courtesy",
                     original_fare_cents=2930, airport_code=None, dropoff_address="Hard Rock Stadium, Miami Gardens, FL")
    db.add_all([port, courtesy])
    await db.commit()

    aero = await _board(client, "aero")
    assert [r["id"] for r in aero["rows"]] == [port.id]
    row = aero["rows"][0]
    assert row["port"] == "PortMiami" and row["airport"] is None
    assert row["to"] == "PortMiami · Terminal E — Carnival Cruise Line"
    # A web booking shares one system user: no photo, no account to write to.
    assert row["rider"] == "Sofia T." and row["guest"] is True
    assert row["rider_id"] is None and row["rider_photo"] is None
    assert row["payment"] == "Tarjeta (web)"

    busca = {r["id"]: r for r in (await _board(client, "busca"))["rows"]}
    c = busca[courtesy.id]
    assert c["payment"] == "Paga Cruise" and c["price_shown"] == 29.30 and c["price"] == 0.0


@pytest.mark.asyncio
async def test_no_query_per_trip(client, db):
    """The extras are batched: ten cards cost the same queries as one."""
    from main import engine

    async def seed(n, tag):
        rider = await _user(db, f"n{tag}r@test.com", photo_url=PHOTO.format(f"r{tag}"))
        for i in range(n):
            driver = await _user(db, f"n{tag}d{i}@test.com", role="driver", photo_url=PHOTO.format(f"d{tag}{i}"),
                                 lat=26.0, lng=-80.1, last_active_at=_now())
            db.add(Vehicle(user_id=driver.id, make="Toyota", model="Camry", year=2023, plate=f"L{tag}{i}",
                           vehicle_type="standard", is_active=True))
            db.add(RiderPaymentMethod(user_id=rider.id, method_type="stripe_card",
                                      display_name=f"Visa ending in 00{i}{tag}", is_default=False))
            db.add(_trip(rider.id, "in_trip", driver_id=driver.id, started_at=_now()))
            db.add(_trip(rider.id, "requested", created_at=_now() - timedelta(minutes=i + 1)))
        await db.commit()

    counted = []

    def count(conn, cursor, statement, *a):
        if statement.lstrip().upper().startswith("SELECT"):
            counted.append(statement)

    await seed(1, "a")
    event.listen(engine.sync_engine, "before_cursor_execute", count)
    try:
        await _board(client, "vivo", search_in_live="true")
        one = len(counted)
        counted.clear()
        await seed(9, "b")
        counted.clear()
        d = await _board(client, "vivo", search_in_live="true")
        many = len(counted)
    finally:
        event.remove(engine.sync_engine, "before_cursor_execute", count)
    assert len(d["rows"]) == 20
    assert many == one, (one, many)


def test_the_page_draws_the_cards():
    src = (ASSETS / "trips-board-Cruise2026.js").read_text(encoding="utf-8")
    assert src.count("guard-pin panel_trips_board") == 1
    assert '"/admin/trips/board"' in src and "search_in_live" in src
    # One click on a card opens the trip page; no side panel.
    assert "/viajes/viaje/sql_${" in src
    # The category pictures are the app's own.
    assert "/static/tiers/${" in src
    # The little map: Mapbox Static Images from the browser with the panel's
    # public token (never a server token), lazy and cached per trip.
    assert "api.mapbox.com/styles/v1/mapbox/dark-v11/static/" in src
    assert 'from"./mapboxToken-DDoCRQix.js"' in src and "IntersectionObserver" in src
    # Write = the support chat (rule #86); Offer and +Price = the existing flows.
    assert "/admin/users/${" in src and "/support-chat" in src
    assert "/reassign" in src and "/boost" in src
    # The money agent's VIP approval stays.
    assert "guard-pin vip_share_approval" in src and "Aprobar VIP" in src
    # No silent failures.
    assert '"[Trips]"' in src


def test_new_trip_uses_the_category_pictures():
    src = (ASSETS / "new-trip-Cruise2026.js").read_text(encoding="utf-8")
    assert "/static/tiers/${" in src
    # The drawn car stays only as the fallback when a picture fails.
    assert "function CarIcon(" in src and "onError" in src and '"[NewTrip]"' in src
