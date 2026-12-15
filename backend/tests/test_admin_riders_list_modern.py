"""The modern Pasajeros page (owner 2026-12-14, approved drawing
panel_redesign/pasajeros): GET /admin/people/riders also says, per row,
whether the rider is waiting for a driver, their next reservation (time in
the pickup's own zone, CLAUDE.md #68), the saved method's brand and last four,
VIP, "Sin identificación" (the rule of GET /admin/riders/without-id, #101) and
where the face is in the photo (#87) — all batched, never a query per rider.
"""
from datetime import datetime, timedelta, timezone
from pathlib import Path
import re

import pytest
from sqlalchemy import event

from main import app, engine
from models.database import RiderPaymentMethod, Trip, User
from routers import admin_riders_list as rl
from tests.conftest import _make_auth_headers

ASSETS = Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets"

if not any(getattr(r, "path", None) == "/admin/people/riders" for r in app.routes):
    app.include_router(rl.router)


def _now():
    return datetime.now(timezone.utc)


def _panel():
    return _make_auth_headers("test-dispatch-key")


async def _rider(db, email, first="Ana", last="Torres", **kw):
    u = User(first_name=first, last_name=last, email=email, password_hash="x", role="rider",
             status=kw.pop("status", "active"), **kw)
    db.add(u)
    await db.commit()
    await db.refresh(u)
    return u


def _trip(rider_id, status="completed", **kw):
    now = _now()
    base = dict(rider_id=rider_id, status=status, fare=38.10, vehicle_type="sedan",
                pickup_address="100 Main St, Margate, FL 33063, USA",
                dropoff_address="Fort Lauderdale Airport, Fort Lauderdale, FL",
                pickup_lat=26.24, pickup_lng=-80.21, dropoff_lat=26.07, dropoff_lng=-80.15,
                created_at=now - timedelta(days=3), completed_at=now - timedelta(days=3))
    base.update(kw)
    return Trip(**base)


async def _get(client, **query):
    r = await client.get("/admin/people/riders", params=query, headers=_panel())
    assert r.status_code == 200, r.text
    return r.json()


def _by_email(d):
    return {r["email"]: r for r in d["rows"]}


@pytest.mark.asyncio
async def test_sin_identificacion_tab_matches_the_without_id_list(client, db):
    fresh = await _rider(db, "noid@t.com", verification_status="none")
    blank = await _rider(db, "blank@t.com")
    await _rider(db, "pend@t.com", verification_status="pending")
    await _rider(db, "ok@t.com", verification_status="approved", is_verified=True)
    await _rider(db, "old@t.com", verification_status="none", is_verified=True)
    await _rider(db, "blk@t.com", verification_status="none", status="blocked")

    d = await _get(client)
    assert d["more_counts"] == {"sin_id": 2}
    assert d["tiles"]["without_id"] == 2
    assert set(d["counts"]) == set(rl.TABS), "the six tab counts keep their keys"
    by = _by_email(d)
    assert by["noid@t.com"]["no_id"] is True and by["blank@t.com"]["no_id"] is True
    assert by["pend@t.com"]["no_id"] is False and by["old@t.com"]["no_id"] is False
    assert by["blk@t.com"]["no_id"] is False

    tab = await _get(client, tab="sin_id")
    assert tab["tab"] == "sin_id"
    assert {r["id"] for r in tab["rows"]} == {fresh.id, blank.id}

    # The same riders the Verificación tab lists (#101).
    r = await client.get("/admin/riders/without-id", headers=_panel())
    if r.status_code == 200:
        assert {x["id"] for x in r.json()["riders"]} == {fresh.id, blank.id}


def test_card_brand_and_last_four():
    class PM:
        def __init__(self, t, n):
            self.method_type, self.display_name = t, n
    assert rl.card_of([]) is None
    assert rl.card_of([PM("stripe_card", "Visa ending in 4242")]) == {"brand": "visa", "last4": "4242"}
    assert rl.card_of([PM("stripe_card", "Amex ending in 9004")]) == {"brand": "amex", "last4": "9004"}
    assert rl.card_of([PM("stripe_card", "American Express ending in 1009")])["brand"] == "amex"
    assert rl.card_of([PM("stripe_card", "Mastercard ending in 8812")]) == {
        "brand": "mastercard", "last4": "8812"}
    assert rl.card_of([PM("stripe_card", "Discover •••• 1117")]) == {"brand": "discover", "last4": "1117"}
    assert rl.card_of([PM("apple_pay", "Apple Pay")]) == {"brand": "apple_pay", "last4": None}
    assert rl.card_of([PM("google_pay", "Google Pay")])["brand"] == "google_pay"
    assert rl.card_of([PM("stripe_card", "Card ending in ????")]) == {"brand": "card", "last4": None}
    assert rl.card_of([PM("stripe_card", "Card")]) == {"brand": "card", "last4": None}


@pytest.mark.asyncio
async def test_live_searching_reservation_vip_and_activos_order(client, db):
    now = _now()
    on = await _rider(db, "on@t.com", first="Ana", last="Pérez", last_active_at=now - timedelta(days=9))
    wait = await _rider(db, "wait@t.com", first="Luis", last="Ramírez",
                        last_active_at=now - timedelta(days=8))
    booked = await _rider(db, "booked@t.com", first="Valeria", last="Soto",
                          last_active_at=now - timedelta(days=7))
    idle = await _rider(db, "idle@t.com", first="Kevin", last="Nguyen",
                        last_active_at=now - timedelta(minutes=5))
    # Tomorrow 6:15 PM in Miami (pickup zone), booked days ago.
    miami = datetime.now(timezone.utc).astimezone(rl.local_zone.zone_for(25.79, -80.13))
    tomorrow = (miami + timedelta(days=1)).replace(hour=18, minute=15, second=0, microsecond=0)
    db.add_all([
        _trip(on.id, status="in_trip", completed_at=None, created_at=now - timedelta(minutes=12),
              vehicle_type="black"),
        _trip(wait.id, status="requested", completed_at=None, created_at=now - timedelta(minutes=3)),
        # A web ride "for now" carries scheduled_at = created_at: still waiting.
        _trip(idle.id, status="requested", completed_at=None, created_at=now - timedelta(minutes=2),
              scheduled_at=now - timedelta(minutes=2)),
        _trip(booked.id, status="scheduled", completed_at=None, created_at=now - timedelta(days=2),
              scheduled_at=tomorrow.astimezone(timezone.utc), pickup_lat=25.79, pickup_lng=-80.13),
        # A requested booked 5 h ahead is a reservation, not "buscando".
        _trip(booked.id, status="requested", completed_at=None, created_at=now - timedelta(hours=1),
              scheduled_at=now + timedelta(days=3)),
        _trip(idle.id, status="cancelled", completed_at=None, vehicle_type="vip"),
    ])
    await db.commit()

    d = await _get(client, sort="activos")
    # On a ride, then waiting (most recently seen first), then booked.
    assert [r["email"] for r in d["rows"]] == ["on@t.com", "idle@t.com", "wait@t.com", "booked@t.com"]
    by = _by_email(d)
    assert by["on@t.com"]["live"]["status"] == "in_trip" and by["on@t.com"]["searching"] is None
    assert by["on@t.com"]["vip"] is True, "black is the old name of VIP"
    assert by["idle@t.com"]["vip"] is False, "a cancelled VIP ride does not count"
    assert by["wait@t.com"]["searching"]["id"] and by["wait@t.com"]["resv"] is None
    assert by["idle@t.com"]["searching"] is not None
    rv = by["booked@t.com"]["resv"]
    assert by["booked@t.com"]["searching"] is None
    assert rv["status"] == "scheduled" and rv["driver"] is False
    assert rv["when"] == "mañana 6:15 PM", rv
    assert rv["day"] == "mañana" and rv["clock"] == "6:15 PM"
    assert by["wait@t.com"]["ever_asked"] is True and by["on@t.com"]["ever_asked"] is True
    stack = d["tiles"]["live"]["riders"]
    assert d["tiles"]["live"]["n"] == 1 and stack[0]["id"] == on.id and stack[0]["name"] == "Ana P."
    assert stack[0]["status"] == "in_trip" and stack[0]["trip_id"] == by["on@t.com"]["live"]["id"]
    assert "phone" not in stack[0] and "email" not in stack[0]


def test_reservation_label_in_the_pickup_zone():
    now = datetime(2026, 12, 14, 20, 0, tzinfo=timezone.utc)          # 3 PM in Miami
    at = datetime(2026, 12, 15, 2, 30, tzinfo=timezone.utc)           # 9:30 PM Miami, 8:30 PM Birmingham
    assert rl.reservation_when(at, 25.79, -80.13, now) == "9:30 PM"
    assert rl.reservation_when(at, 33.52, -86.80, now) == "8:30 PM"
    assert rl.reservation_when(at + timedelta(days=1), 25.79, -80.13, now) == "mañana 9:30 PM"
    assert rl.reservation_when(at + timedelta(days=5), 25.79, -80.13, now) == "19 dic 9:30 PM"


@pytest.mark.asyncio
async def test_card_provider_new_week_and_faces(client, db, monkeypatch):
    now = _now()
    a = await _rider(db, "a@t.com", registration_source="app", auth_provider="apple",
                     photo_url="https://firebasestorage.googleapis.com/v0/b/x/o/a.jpg")
    b = await _rider(db, "b@t.com", registration_source="web")
    await _rider(db, "c@t.com", registration_source="dispatch", phone="+13055550142")
    await _rider(db, "d@t.com", created_at=now - timedelta(days=20))
    db.add_all([
        RiderPaymentMethod(user_id=a.id, method_type="stripe_card", display_name="Visa ending in 4242",
                           is_default=True),
        RiderPaymentMethod(user_id=b.id, method_type="apple_pay", display_name="Apple Pay",
                           is_default=True),
    ])
    await db.commit()

    face = {"cx": 0.5, "cy": 0.4, "s": 0.2, "ar": 1.0}
    seen = {}

    async def fake_faces(_db, photos):
        seen.update(photos)
        return {uid: face for uid in photos}
    monkeypatch.setattr(rl.photo_face, "faces_for", fake_faces)

    d = await _get(client)
    by = _by_email(d)
    assert by["a@t.com"]["card"] == {"brand": "visa", "last4": "4242"}
    assert by["a@t.com"]["pay"] == "Visa •••• 4242"
    assert by["b@t.com"]["card"]["brand"] == "apple_pay"
    assert by["c@t.com"]["card"] is None
    assert by["a@t.com"]["provider"] == "apple" and by["b@t.com"]["provider"] is None
    assert d["tiles"]["new_week"] == {"n": 3, "web": 1, "panel": 1, "app": 1}
    assert d["new_7d"] == 3
    assert seen == {a.id: "https://firebasestorage.googleapis.com/v0/b/x/o/a.jpg"}
    assert by["a@t.com"]["photo_face"] == face and by["b@t.com"]["photo_face"] is None

    async def broken(_db, photos):
        raise RuntimeError("storage down")
    monkeypatch.setattr(rl.photo_face, "faces_for", broken)
    d2 = await _get(client)
    assert _by_email(d2)["a@t.com"]["photo_face"] is None, "a crop never breaks the list"


@pytest.mark.asyncio
async def test_no_query_per_rider(client, db):
    """The same number of statements for 2 riders and for 14."""
    async def count_for(n_new):
        for i in range(n_new):
            u = await _rider(db, f"q{i}-{n_new}@t.com", first=f"Q{i}")
            db.add_all([_trip(u.id), _trip(u.id, status="scheduled", completed_at=None,
                                          scheduled_at=_now() + timedelta(days=2),
                                          created_at=_now() - timedelta(days=1)),
                        RiderPaymentMethod(user_id=u.id, method_type="stripe_card",
                                           display_name="Visa ending in 1111", is_default=True)])
            await db.commit()
        stmts = []

        def on_exec(conn, cursor, statement, *a):
            stmts.append(statement)
        event.listen(engine.sync_engine, "before_cursor_execute", on_exec)
        try:
            await _get(client, sort="activos")
        finally:
            event.remove(engine.sync_engine, "before_cursor_execute", on_exec)
        return len([s for s in stmts if re.match(r"\s*SELECT", s, re.I)])

    await _get(client)          # anything the first request warms up
    few = await count_for(2)
    many = await count_for(12)
    assert many == few, (few, many)


def test_the_chunk_draws_the_new_page():
    src = (ASSETS / "riders-list-Cruise2026.js").read_text(encoding="utf-8")
    assert "guard-pin panel_riders_modern" in src
    # Still the old contract (test_admin_riders_list.test_chunk_guard).
    assert 'import{W as apiGet,L as apiPost}from"./index-CuQT_62K.js"' in src
    assert "export{RidersList}" in src
    for label in ("Nuevos · 7 días", "Sin identificación", "Aprobar sin ID", "activos primero",
                  "FICHA · LLAMAR · ESCRIBIR", "Agregar pasajero", "en viaje ahora", "Reserva "):
        assert label in src, label
    # Aprobar sin ID = the same call as the ficha and Verificación (#101).
    assert "without_id:true" in src and "/admin/verifications/" in src
    # Escribir = the support chat (#86), + Viaje = Nuevo viaje prefilled.
    assert "/support-chat" in src and "bookingPrefill" in src and '"/viajes/nuevo"' in src
    # Brands drawn in code, never a remote logo.
    for brand in ("visa", "mastercard", "amex", "apple_pay", "google_pay"):
        assert brand in src, brand
    assert not re.search(r"https?://[^\"'`]*(visa|mastercard|amex|apple|google)[^\"'`]*\.(png|svg)", src, re.I)
    # Nothing typed into the search (a phone, an email) is kept in storage.
    assert not re.search(r"localStorage\.setItem", src)
    save = src.split("function saveView", 1)[1].split("\n", 1)[0]
    assert "sessionStorage.setItem(VIEW_KEY,JSON.stringify(keep))" in save
    keep = save.split("const keep={", 1)[1].split("}", 1)[0]
    assert "q:" not in keep and "tab:v.tab" in keep
    # No silent failures: every catch logs with the [Riders] prefix.
    assert "console.warn('[Riders]'" in src
    assert "catch{}" not in src.replace(" ", "")
    # A slim ⋯ at the end of each row opens the same menu as right-click
    # (the Conductores page keeps one too); no footer note about right-click.
    assert '"aria-haspopup":"menu"' in src and "openMenu(e,r,true)" in src
    assert "onContextMenu:e=>openMenu(e,r)" in src
    assert "clic derecho en una fila para" not in src
    # Escape must reach the dialogs and the menu: no handler swallows keys.
    assert "onKeyDown:e=>e.stopPropagation()" not in src and "onKeyDown:stop" not in src
