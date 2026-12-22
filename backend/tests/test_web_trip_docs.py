"""The website's rider sees the receipt and the waybill of their own ride
(owner 2026-12-22: "falta que vean su recibo y waybill")."""
from datetime import datetime, timedelta, timezone

import pytest

from models.database import Trip, Vehicle
from services import trip_paid_with
from tests.test_web_verification import _auth

pytestmark = pytest.mark.asyncio


async def _ride(db, rider, driver, **kw):
    base = dict(
        rider_id=rider.id, driver_id=driver.id, status="completed",
        pickup_address="3101 Collins Avenue, Miami Beach", dropoff_address="Port Everglades Terminal 25",
        pickup_lat=25.8067, pickup_lng=-80.1238, dropoff_lat=26.0868, dropoff_lng=-80.1148,
        fare=45.20, tip_amount=5.0, vehicle_type="standard", payment_status="paid",
        funding_source="rider", driver_earnings=30.0, platform_fee=15.2,
        created_at=datetime.now(timezone.utc) - timedelta(hours=2),
        started_at=datetime.now(timezone.utc) - timedelta(hours=1),
        completed_at=datetime.now(timezone.utc) - timedelta(minutes=20),
    )
    base.update(kw)
    t = Trip(**base)
    db.add(t)
    db.add(Vehicle(user_id=driver.id, make="Chevrolet", model="Suburban", year=2022,
                   color="Black", plate="REAL123", vehicle_type="vip", is_active=True))
    await db.commit()
    return t


async def test_receipt_lines_add_up_and_carry_no_driver_money(client, db, test_rider, test_driver, monkeypatch):
    rider, _ = test_rider
    driver, _ = test_driver
    t = await _ride(db, rider, driver, stripe_payment_intent_id="pi_x")

    async def fake_paid(pi_id, **kw):
        return {"state": "paid", "label": "Google Pay · Mastercard ••0854", "wallet_name": "Google Pay",
                "brand": "Mastercard", "last4": "0854", "card_country": "US", "funding": "debit",
                "amount_cents": 5020, "wallet": "google_pay"}

    monkeypatch.setattr(trip_paid_with, "paid_with", fake_paid)
    r = await client.get(f"/auth/web/trips/{t.id}/receipt", headers=_auth(rider))
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["receipt_number"] == f"CR-{t.id:08d}"
    assert body["items"] and sum(i["amount_cents"] for i in body["items"]) == body["total_cents"]
    assert body["total_cents"] == 5020  # the fare and the tip
    assert body["paid_with"]["label"] == "Google Pay · Mastercard ••0854"
    assert "card_country" not in body["paid_with"]
    # Nothing about the driver's pay or Cruise's share on this route.
    for secret in ("driver_earnings", "platform_fee", "driver_fare", "platform_credit", "pricing_inputs"):
        assert secret not in body, secret
    assert body["driver"]["plate"] == "REAL123"


async def test_waybill_is_the_riders_copy(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    t = await _ride(db, rider, driver)
    r = await client.get(f"/auth/web/trips/{t.id}/waybill", headers=_auth(rider))
    assert r.status_code == 200, r.text
    w = r.json()
    assert w["license"] is None                      # never the driver's licence
    assert w["requested_via"] == "Cruiseinride, Inc."
    assert w["trip"]["id"] == t.id and w["trip"]["status"] == "completed"
    # "Carlos M.": the first name and one initial, never the surname.
    assert w["driver_name"] == f"{driver.first_name} {(driver.last_name or ' ')[0]}."
    assert "REAL123" in w["plate"]


async def test_only_the_rider_of_the_ride_with_a_session(client, db, test_rider, test_driver):
    from models.database import User
    rider, _ = test_rider
    driver, _ = test_driver
    t = await _ride(db, rider, driver)
    other = User(first_name="Otra", last_name="Persona", email="otra@example.com",
                 phone="+13055550199", role="rider", password_hash="x")
    db.add(other)
    await db.commit()
    for doc in ("receipt", "waybill"):
        path = f"/auth/web/trips/{t.id}/{doc}"
        assert (await client.get(path)).status_code == 401
        assert (await client.get(path, headers={"Authorization": "Bearer nope"})).status_code == 401
        assert (await client.get(path, headers=_auth(other))).status_code == 403
        assert (await client.get(path, headers=_auth(driver))).status_code == 403
        assert (await client.get(f"/auth/web/trips/99999999/{doc}", headers=_auth(rider))).status_code == 404
