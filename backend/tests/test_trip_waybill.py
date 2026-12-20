"""Every trip has its waybill (owner 2026-12-14, "el waybill para todos los
viajes debe de existir en el panel y en la app también para los drivers y
riders"): GET /trips/{id}/waybill for the trip's driver (with the licence)
and its rider (never the licence, the driver as "Carlos M."), and
GET /admin/trips/{id}/waybill for the panel — any status, any state.

Also the extra keys the new receipt reads from /trips/{id}/fare-breakdown
(services/trip_receipt_context.py).
"""
from datetime import datetime, timezone

import jwt as _jwt
import pytest

from models.database import Rating, Trip, User, Vehicle
from services import driver_waybill
from tests.conftest import _make_auth_headers
from tests.test_dispatch_trip_booking import _dispatch_headers

pytestmark = pytest.mark.asyncio
MIAMI = (25.7617, -80.1918)
LINCOLN_RD = (25.7907, -80.1390)
BIRMINGHAM = (33.5186, -86.8104)
HOMEWOOD = (33.4718, -86.8008)

PANEL_SHAPE = {"enabled", "driver_name", "driver_photo_url", "plate", "license",
               "vehicle", "requested_via", "trip"}
TRIP_SHAPE = {"id", "status", "passenger_name", "from", "to", "requested_at", "completed_at"}


def _h(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


async def _setup(db, rider, driver):
    rider.first_name, rider.last_name = "Maria", "Gomez"
    driver.first_name, driver.last_name, driver.drive_state = "Carlos", "Mendoza", "FL"
    db.add(Vehicle(user_id=driver.id, make="Chevrolet", model="Suburban", year=2024,
                   color="Black", plate="rbn k42", plate_state="FL", is_active=True))
    await db.commit()
    await driver_waybill.set_license(db, driver.id, "M253-118-79-402-0", "FL")
    await db.commit()


def _trip(rider_id, driver_id, status, *, pickup=MIAMI, dropoff=LINCOLN_RD, **kw):
    return Trip(rider_id=rider_id, driver_id=driver_id, status=status,
                pickup_address="Brickell City Centre, 701 S Miami Ave, Miami, FL 33131",
                dropoff_address="Lincoln Road, 1100 Lincoln Rd, Miami Beach, FL 33139",
                pickup_lat=pickup[0], pickup_lng=pickup[1],
                dropoff_lat=dropoff[0], dropoff_lng=dropoff[1],
                fare=134.05, vehicle_type="vip",
                created_at=datetime(2026, 12, 13, 20, 42, tzinfo=timezone.utc), **kw)


async def _stranger(db):
    other = User(first_name="Otro", last_name="Usuario", email="other@test.com",
                 phone="+11234567899", password_hash="x", role="rider", status="active",
                 created_at=datetime.now(timezone.utc))
    db.add(other)
    await db.commit()
    await db.refresh(other)
    token = _jwt.encode({"sub": str(other.id), "role": "rider", "type": "access"},
                        "test-jwt-secret", algorithm="HS256")
    return other, token


async def test_driver_gets_his_trip_waybill_with_the_licence(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    await _setup(db, rider, driver)
    trip = _trip(rider.id, driver.id, "completed",
                 completed_at=datetime(2026, 12, 13, 21, 2, tzinfo=timezone.utc))
    db.add(trip)
    await db.commit()

    r = await client.get(f"/trips/{trip.id}/waybill", headers=_h(token))
    assert r.status_code == 200, r.text
    w = r.json()
    assert set(w) == PANEL_SHAPE and set(w["trip"]) == TRIP_SHAPE
    assert w["enabled"] is True
    assert w["driver_name"] == "Carlos Mendoza"
    assert w["license"] == {"number": "M253-118-79-402-0", "state": "FL"}
    assert w["plate"] == "FL RBN K42"
    assert w["vehicle"] == "Black Chevrolet Suburban"
    assert w["requested_via"] == "Cruiseinride, Inc."
    t = w["trip"]
    assert t["id"] == trip.id
    assert t["status"] == "completed"
    assert t["passenger_name"] == "Maria Gomez", "the driver's copy carries the whole name"
    # 20:42 UTC = 3:42 PM in Miami; 21:02 UTC = 4:02 PM.
    assert t["requested_at"] == "Dec 13, 2026 · 3:42 PM"
    assert t["completed_at"] == "Dec 13, 2026 · 4:02 PM"


async def test_rider_copy_never_has_the_licence(client, db, test_rider, test_driver):
    rider, token = test_rider
    driver, _ = test_driver
    await _setup(db, rider, driver)
    trip = _trip(rider.id, driver.id, "in_trip")
    db.add(trip)
    await db.commit()

    r = await client.get(f"/trips/{trip.id}/waybill", headers=_h(token))
    assert r.status_code == 200, r.text
    w = r.json()
    assert set(w) == PANEL_SHAPE
    assert w["license"] is None
    assert "M253" not in r.text, "the licence number never reaches a rider"
    assert w["driver_name"] == "Carlos M.", "the rider sees the driver's first name and initial"
    assert w["plate"] == "FL RBN K42"
    assert w["trip"]["status"] == "in_progress"
    assert w["trip"]["completed_at"] == ""


async def test_any_state_and_any_status(client, db, test_rider, test_driver):
    """No Florida gate on a trip's own waybill: an Alabama trip, cancelled
    or waiting for a driver, still has one."""
    rider, rider_token = test_rider
    driver, driver_token = test_driver
    rider.first_name, rider.last_name = "Ana", "Lopez"
    driver.drive_state, driver.lat, driver.lng = "AL", BIRMINGHAM[0], BIRMINGHAM[1]
    await db.commit()
    cancelled = _trip(rider.id, driver.id, "cancelled", pickup=BIRMINGHAM, dropoff=HOMEWOOD)
    waiting = _trip(rider.id, None, "requested", pickup=BIRMINGHAM, dropoff=HOMEWOOD)
    db.add_all([cancelled, waiting])
    await db.commit()

    assert (await client.get("/driver-waybill/me", headers=_h(driver_token))).json() == {"enabled": False}
    w = (await client.get(f"/trips/{cancelled.id}/waybill", headers=_h(driver_token))).json()
    assert w["enabled"] is True and w["trip"]["status"] == "cancelled"
    assert w["license"] is None, "no licence on file yet"
    # 20:42 UTC in Birmingham = 2:42 PM (Central).
    assert w["trip"]["requested_at"] == "Dec 13, 2026 · 2:42 PM"

    w = (await client.get(f"/trips/{waiting.id}/waybill", headers=_h(rider_token))).json()
    assert w["enabled"] is True and w["trip"]["status"] == "upcoming"
    assert w["driver_name"] == "" and w["plate"] == "" and w["vehicle"] == ""
    assert w["trip"]["passenger_name"] == "Ana L"


async def test_only_the_trips_people(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    await _setup(db, rider, driver)
    trip = _trip(rider.id, driver.id, "completed")
    db.add(trip)
    await db.commit()
    _, stranger = await _stranger(db)

    assert (await client.get(f"/trips/{trip.id}/waybill", headers=_h(stranger))).status_code == 403
    assert (await client.get("/trips/999999/waybill", headers=_h(stranger))).status_code == 404
    assert (await client.get(f"/trips/{trip.id}/waybill")).status_code in (401, 403)


async def test_panel_gets_any_trip_with_the_licence(client, db, test_rider, test_driver):
    rider, rider_token = test_rider
    driver, _ = test_driver
    await _setup(db, rider, driver)
    trip = _trip(rider.id, driver.id, "completed")
    db.add(trip)
    await db.commit()
    path = f"/admin/trips/{trip.id}/waybill"

    assert (await client.get(path)).status_code in (401, 403)
    assert (await client.get(path, headers=_h(rider_token))).status_code in (401, 403)
    r = await client.get(path, headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    w = r.json()
    assert set(w) == PANEL_SHAPE
    assert w["license"] == {"number": "M253-118-79-402-0", "state": "FL"}
    assert w["driver_name"] == "Carlos Mendoza"
    assert (await client.get("/admin/trips/999999/waybill", headers=_dispatch_headers())).status_code == 404


async def test_receipt_gets_the_drawings_extra_keys(client, db, test_rider, test_driver):
    rider, token = test_rider
    driver, _ = test_driver
    await _setup(db, rider, driver)
    driver.average_rating = 4.93
    await db.commit()
    trip = _trip(rider.id, driver.id, "completed", payment_status="paid",
                 started_at=datetime(2026, 12, 13, 20, 42, tzinfo=timezone.utc),
                 completed_at=datetime(2026, 12, 13, 21, 2, tzinfo=timezone.utc))
    db.add(trip)
    await db.commit()
    db.add(Rating(trip_id=trip.id, from_user_id=rider.id, to_user_id=driver.id, stars=5))
    await db.commit()

    r = await client.get(f"/trips/{trip.id}/fare-breakdown", headers=_h(token))
    assert r.status_code == 200, r.text
    b = r.json()
    assert b["tier"] == "vip"
    assert b["local_times"] == {"requested": "2026-12-13T15:42:00",
                                "pickup": "2026-12-13T15:42:00",
                                "dropoff": "2026-12-13T16:02:00"}
    d = b["driver"]
    assert d["name"] == "Carlos M." and d["rating"] == 4.9
    assert (d["vehicle_make"], d["vehicle_model"], d["vehicle_color"]) == ("Chevrolet", "Suburban", "Black")
    assert (d["plate"], d["plate_state"]) == ("RBN K42", "FL")
    assert "phone" not in d and "Mendoza" not in str(d)
    assert b["my_rating"] == 5
    assert (b["pickup_lat"], b["dropoff_lng"]) == (MIAMI[0], LINCOLN_RD[1])
    # The money lines are untouched: they still add up to the total.
    assert sum(i["amount_cents"] for i in b["items"]) == b["total_cents"]


# ── The receipt's "Descargar PDF" and "Enviar por correo" ────────────────

async def _ended(db, rider, driver, status="completed"):
    await _setup(db, rider, driver)
    trip = _trip(rider.id, driver.id, status, payment_status="paid",
                 started_at=datetime(2026, 12, 13, 20, 42, tzinfo=timezone.utc),
                 completed_at=datetime(2026, 12, 13, 21, 2, tzinfo=timezone.utc))
    db.add(trip)
    await db.commit()
    return trip


async def test_receipt_pdf_is_the_riders_once_the_trip_ended(client, db, test_rider, test_driver):
    rider, token = test_rider
    driver, driver_token = test_driver
    trip = await _ended(db, rider, driver)

    r = await client.get(f"/trips/{trip.id}/receipt.pdf?lang=es", headers=_h(token))
    assert r.status_code == 200, r.text
    assert r.headers["content-type"] == "application/pdf"
    assert r.content.startswith(b"%PDF")
    assert (await client.get(f"/trips/{trip.id}/receipt.pdf", headers=_h(driver_token))).status_code == 403

    live = _trip(rider.id, driver.id, "in_trip")
    db.add(live)
    await db.commit()
    assert (await client.get(f"/trips/{live.id}/receipt.pdf", headers=_h(token))).status_code == 409


async def test_receipt_email_goes_to_the_accounts_own_address(client, db, test_rider, test_driver, monkeypatch):
    import services.email_sms_service as mail

    rider, token = test_rider
    driver, _ = test_driver
    trip = await _ended(db, rider, driver)
    sent = []
    monkeypatch.setattr(mail, "_send_email", lambda to, subject, html, data=None, skip=False:
                        sent.append((to, subject, html)) or True)

    r = await client.post(f"/trips/{trip.id}/receipt/email?lang=es", headers=_h(token))
    assert r.status_code == 200, r.text
    assert r.json() == {"sent": True, "to": "rider•••@test.com"}
    to, subject, html = sent[0]
    assert to == "rider@test.com"
    assert subject.startswith("Tu recibo de Cruise")
    assert "$134.05" in html and "Brickell City Centre" in html
    assert "M253" not in html

    # The receipt says where it will go, masked.
    b = (await client.get(f"/trips/{trip.id}/fare-breakdown", headers=_h(token))).json()
    assert b["receipt_email_masked"] == "rider•••@test.com"

    monkeypatch.setattr(mail, "_send_email", lambda *a, **k: False)
    assert (await client.post(f"/trips/{trip.id}/receipt/email", headers=_h(token))).status_code == 502
    rider.email = None
    await db.commit()
    assert (await client.post(f"/trips/{trip.id}/receipt/email", headers=_h(token))).status_code == 409
