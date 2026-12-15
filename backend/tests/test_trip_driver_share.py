"""«Cambiar %» on a trip that already exists (owner 2026-12-14, drawing
https://claude.ai/artifact/37WViDaQheBzUET5cmvJie): the driver's % of a trip,
50-100. The rider pays the same; Cruise's raise stays in dollars; the promo
credit follows the %; a completed trip moves the driver's balance by the
difference only while it is not paid out to him."""
import pathlib
from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import select

from models.database import AppConfig, Cashout, Trip, User
from tests.test_dispatch_price_and_boost import quiet_dispatch  # noqa: F401 (fixture)
from tests.test_dispatch_trip_booking import (
    _create_trip,
    _dispatch_headers,
    _patch_route,
    _patch_stripe,
    _payable_rider,
    _reload,
)

pytestmark = pytest.mark.asyncio


async def _share(client, trip_id, percent, dry_run=False):
    return await client.post(f"/admin/trips/{trip_id}/driver-share",
                             json={"percent": percent, "dry_run": dry_run},
                             headers=_dispatch_headers())


async def _waiting(client, db, rider, monkeypatch, **over):
    await _payable_rider(db, rider)
    _patch_route(monkeypatch)
    _patch_stripe(monkeypatch)
    resp = await _create_trip(client, rider, **over)
    assert resp.status_code == 200, resp.text
    return resp.json()["id"]


def _offer(trip):
    from services.platform_earnings import driver_offer_dict
    return driver_offer_dict(trip)["driver_earnings"]


# ── A trip nobody finished yet ──────────────────────────────────────────

async def test_waiting_trip_changes_what_the_driver_will_earn(
        client, db, test_rider, monkeypatch, quiet_dispatch):
    rider, _ = test_rider
    trip_id = await _waiting(client, db, rider, monkeypatch)
    resp = await _share(client, trip_id, 80)
    assert resp.status_code == 200, resp.text
    assert resp.json()["changed"] is True and resp.json()["earnings_delta"] == 0.0
    trip = await _reload(Trip, trip_id)
    assert trip.driver_share_rate == 0.80
    assert trip.fare == 10.90, "the rider pays the same"
    assert trip.driver_fare_cents == 1090
    assert _offer(trip) == round(10.90 * 0.80, 2)
    assert resp.json()["money"]["driver_gets"] == round(10.90 * 0.80, 2)


async def test_preview_writes_nothing(client, db, test_rider, monkeypatch, quiet_dispatch):
    rider, _ = test_rider
    trip_id = await _waiting(client, db, rider, monkeypatch)
    resp = await _share(client, trip_id, 95, dry_run=True)
    assert resp.status_code == 200, resp.text
    body = resp.json()
    assert body["percent_before"] == 70 and body["percent"] == 95  # policy 2026-12-14: 70 %, 60 % over $60
    assert body["before"]["driver_gets"] == round(10.90 * 0.70, 2)
    assert body["after"]["driver_gets"] == round(10.90 * 0.95, 2)
    assert body["before"]["rider_pays"] == body["after"]["rider_pays"] == 10.90
    trip = await _reload(Trip, trip_id)
    assert trip.driver_share_rate == 0.70


async def test_the_raise_keeps_its_dollars(client, db, test_rider, monkeypatch, quiet_dispatch):
    """$5 raised at 90 %, then 100 %: the driver gets the whole fare plus the
    same $5 — never $5 / 0.9."""
    rider, _ = test_rider
    trip_id = await _waiting(client, db, rider, monkeypatch)
    assert (await client.post(f"/admin/trips/{trip_id}/boost", json={"amount": 5},
                              headers=_dispatch_headers())).status_code == 200
    resp = await _share(client, trip_id, 100)
    assert resp.status_code == 200, resp.text
    trip = await _reload(Trip, trip_id)
    from services import vehicle_tiers
    assert vehicle_tiers.commission_for_trip(trip) == (0.0, 1.0)
    assert trip.platform_credit_cents == 500
    assert trip.driver_fare_cents == 1090 + 500
    assert _offer(trip) == 15.90
    # Back down to 70 %: still the same $5 on top.
    assert (await _share(client, trip_id, 70)).status_code == 200
    trip = await _reload(Trip, trip_id)
    assert abs(_offer(trip) - (round(10.90 * 0.70, 2) + 5.0)) <= 0.01


async def test_the_promo_credit_follows_the_new_share(
        client, db, test_rider, monkeypatch, quiet_dispatch):
    import json as _json
    from models.database import RiderPromotionGrant
    rider, _ = test_rider
    db.add(RiderPromotionGrant(
        kind="amount", amount_cents=500, percent=0, fallback_percent=0, max_miles=None,
        allowed_tiers=_json.dumps(["standard"]), uses_per_rider=1,
        all_riders=True, is_active=True,
    ))
    await db.commit()
    trip_id = await _waiting(client, db, rider, monkeypatch)
    trip = await _reload(Trip, trip_id)
    assert trip.platform_credit_cents == 350  # 70 % of the $5 off (policy 2026-12-14)
    assert (await _share(client, trip_id, 80)).status_code == 200
    trip = await _reload(Trip, trip_id)
    assert trip.platform_credit_cents == 400
    assert trip.fare == 5.90
    assert _offer(trip) == round(5.90 * 0.80 + 4.00, 2)


async def test_cruise_paid_trip(client, db, test_rider, monkeypatch, quiet_dispatch):
    rider, _ = test_rider
    trip_id = await _waiting(client, db, rider, monkeypatch, funding_mode="platform",
                             custom_fare=70.0)
    trip = await _reload(Trip, trip_id)
    assert trip.platform_credit_cents == 4200  # $70 is over $60: 60 % (policy 2026-12-14)
    assert (await _share(client, trip_id, 95)).status_code == 200
    trip = await _reload(Trip, trip_id)
    assert trip.platform_credit_cents == 6650 and trip.fare == 0.0
    assert _offer(trip) == 66.50


async def test_reservation(client, db, test_rider, monkeypatch, quiet_dispatch):
    rider, _ = test_rider
    when = (datetime.now(timezone.utc) + timedelta(days=1)).isoformat()
    trip_id = await _waiting(client, db, rider, monkeypatch, scheduled_at=when)
    trip = await _reload(Trip, trip_id)
    assert trip.status == "scheduled"
    assert (await _share(client, trip_id, 85)).status_code == 200
    trip = await _reload(Trip, trip_id)
    from services.platform_earnings import driver_fare_basis
    assert trip.driver_share_rate == 0.85
    assert _offer(trip) == round(driver_fare_basis(trip) * 0.85, 2)


async def test_out_of_range_and_unknown(client):
    assert (await _share(client, 1, 49)).status_code == 422
    assert (await _share(client, 1, 101)).status_code == 422
    assert (await _share(client, 987654, 80)).status_code == 404


async def test_requires_dispatch_auth(client):
    resp = await client.post("/admin/trips/1/driver-share", json={"percent": 80})
    assert resp.status_code == 401


async def test_cancelled_trip_is_refused(client, db, test_rider, monkeypatch, quiet_dispatch):
    rider, _ = test_rider
    trip_id = await _waiting(client, db, rider, monkeypatch)
    trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one()
    trip.status = "cancelled"
    await db.commit()
    resp = await _share(client, trip_id, 80)
    assert resp.status_code == 409 and "cancelado" in resp.json()["detail"]


# ── A completed trip ────────────────────────────────────────────────────

async def _done(db, driver, *, fare=10.90, credit=0, applied=0, earnings=9.81,
                funding="rider", collected=True, completed_at=None, tip=0.0):
    trip = Trip(rider_id=None, driver_id=driver.id, pickup_address="a", dropoff_address="b",
                pickup_lat=33.5, pickup_lng=-86.8, dropoff_lat=33.55, dropoff_lng=-86.85,
                fare=fare, driver_fare_cents=int(round((fare or 0) * 100)) or 7000,
                original_fare_cents=int(round((fare or 0) * 100)) or 7000,
                platform_credit_cents=credit, platform_credit_applied_cents=applied,
                funding_source=funding, status="completed", vehicle_type="standard",
                payment_status="paid" if fare else "not_required",
                driver_earnings=earnings, platform_fee=round((fare or 0) * 0.10, 2),
                tip_amount=tip, driver_share_rate=0.90,
                completed_at=completed_at or (datetime.now(timezone.utc) - timedelta(hours=2)))
    db.add(trip)
    await db.commit()
    await db.refresh(trip)
    if collected and fare:
        from services.payment_security import fare_collected_key
        db.add(AppConfig(key=fare_collected_key(trip.id), value=str(int(round(fare * 100)))))
        await db.commit()
    return trip


async def _balance(driver_id):
    u = await _reload(User, driver_id)
    return round(float(u.pending_balance or 0), 2), round(float(u.total_earnings or 0), 2)


async def test_completed_courtesy_like_the_drawing(client, db, test_driver):
    """#867 in the drawing: a $70 VIP Cruise paid at 90 % = $63; at 95 % he
    earns $66.50 and $3.50 goes onto what he is owed."""
    driver, _ = test_driver
    trip = await _done(db, driver, fare=0.0, credit=6300, applied=6300, earnings=63.0,
                       funding="dispatch_courtesy")
    before = await _balance(driver.id)
    preview = (await _share(client, trip.id, 95, dry_run=True)).json()
    assert preview["completed"] is True and preview["balance_delta"] == 3.50
    assert preview["before"]["driver_gets"] == 63.0 and preview["after"]["driver_gets"] == 66.50
    assert preview["after"]["cruise_puts"] == 66.50
    resp = await _share(client, trip.id, 95)
    assert resp.status_code == 200, resp.text
    assert resp.json()["earnings_delta"] == 3.50
    t = await _reload(Trip, trip.id)
    assert t.driver_earnings == 66.50 and t.platform_credit_applied_cents == 6650
    assert t.platform_credit_cents == 6650
    after = await _balance(driver.id)
    assert after[0] - before[0] == pytest.approx(3.50) and after[1] - before[1] == pytest.approx(3.50)
    # The completion credit cannot pay it again.
    from services.platform_earnings import credit_platform_funded_earnings
    assert await credit_platform_funded_earnings(db, t) is False


async def test_completed_card_trip_lower_share_takes_the_difference(client, db, test_driver):
    driver, _ = test_driver
    trip = await _done(db, driver, tip=2.0, earnings=round(9.81 + 2.0, 2))
    before = await _balance(driver.id)
    resp = await _share(client, trip.id, 80)
    assert resp.status_code == 200, resp.text
    delta = round(round(10.90 * 0.80, 2) - 9.81, 2)
    assert resp.json()["earnings_delta"] == delta
    t = await _reload(Trip, trip.id)
    assert t.driver_earnings == round(9.81 + 2.0 + delta, 2), "the tip never moves"
    assert t.platform_fee == round(1.09 - delta, 2)
    after = await _balance(driver.id)
    assert round(after[0] - before[0], 2) == delta


async def test_completed_hundred_percent(client, db, test_driver):
    driver, _ = test_driver
    trip = await _done(db, driver)
    resp = await _share(client, trip.id, 100)
    assert resp.status_code == 200, resp.text
    assert resp.json()["earnings_delta"] == round(10.90 - 9.81, 2)
    assert (await _reload(Trip, trip.id)).driver_earnings == 10.90


async def test_completed_and_already_paid_out_settles_in_the_next_payout(client, db, test_driver):
    """Owner 2026-12-14, as drawn: the trip was already paid, so the
    difference goes on his balance and his next payout settles it — a cut
    can take the balance below zero (rule #102's rule)."""
    driver, _ = test_driver
    trip = await _done(db, driver)
    db.add(Cashout(user_id=driver.id, amount=9.81, status="completed",
                   created_at=datetime.now(timezone.utc) - timedelta(minutes=30)))
    drv = (await db.execute(select(User).where(User.id == driver.id))).scalar_one()
    drv.pending_balance = 0.0
    await db.commit()
    page = (await client.get(f"/admin/trips/{trip.id}/page", headers=_dispatch_headers())).json()
    assert page["money"]["share_lock"] is None
    preview = (await _share(client, trip.id, 80, dry_run=True)).json()
    assert preview["paid_out"] is True
    resp = await _share(client, trip.id, 80)
    assert resp.status_code == 200, resp.text
    delta = round(round(10.90 * 0.80, 2) - 9.81, 2)
    assert resp.json()["earnings_delta"] == delta < 0 and resp.json()["paid_out"] is True
    assert (await _reload(Trip, trip.id)).driver_earnings == round(9.81 + delta, 2)
    assert (await _balance(driver.id))[0] == delta, "negative: the next payout settles it"
    # Raising it back pays it on the next payout too.
    assert (await _share(client, trip.id, 95)).status_code == 200
    assert (await _reload(Trip, trip.id)).driver_earnings == round(10.90 * 0.95, 2)


async def test_a_payout_in_flight_blocks_the_change(client, db, test_driver):
    driver, _ = test_driver
    trip = await _done(db, driver)
    db.add(Cashout(user_id=driver.id, amount=9.81, status="processing",
                   created_at=datetime.now(timezone.utc) - timedelta(minutes=1)))
    await db.commit()
    before = await _balance(driver.id)
    resp = await _share(client, trip.id, 95)
    assert resp.status_code == 409 and "pago" in resp.json()["detail"]
    assert (await _reload(Trip, trip.id)).driver_earnings == 9.81
    assert await _balance(driver.id) == before
    page = (await client.get(f"/admin/trips/{trip.id}/page", headers=_dispatch_headers())).json()
    assert page["money"]["share_lock"] and "en camino" in page["money"]["share_lock"]


async def test_a_payout_before_the_trip_or_a_failed_one_does_not_block(client, db, test_driver):
    driver, _ = test_driver
    trip = await _done(db, driver)
    db.add(Cashout(user_id=driver.id, amount=50, status="completed",
                   created_at=datetime.now(timezone.utc) - timedelta(days=3)))
    db.add(Cashout(user_id=driver.id, amount=9.81, status="failed",
                   created_at=datetime.now(timezone.utc) - timedelta(minutes=10)))
    await db.commit()
    page = (await client.get(f"/admin/trips/{trip.id}/page", headers=_dispatch_headers())).json()
    assert page["money"]["share_lock"] is None
    assert (await _share(client, trip.id, 95)).status_code == 200


async def test_completed_with_a_refund_is_refused(client, db, test_driver):
    driver, _ = test_driver
    trip = await _done(db, driver)
    trip.refund_amount = 5.0
    trip.payment_status = "refunded"
    await db.commit()
    resp = await _share(client, trip.id, 95)
    assert resp.status_code == 409 and "reembolso" in resp.json()["detail"]


async def test_every_change_is_audited(client, db, test_driver, monkeypatch):
    driver, _ = test_driver
    trip = await _done(db, driver)
    seen = []
    import utils.security as security
    monkeypatch.setattr(security, "_security_audit_log",
                        lambda event, ip, details="", user_id=None: seen.append((event, details)))
    assert (await _share(client, trip.id, 95)).status_code == 200
    assert seen and seen[-1][0] == "ADMIN_TRIP_DRIVER_SHARE"
    assert f"trip_id={trip.id}" in seen[-1][1] and "share=90%->95%" in seen[-1][1]
    delta = round(round(10.90 * 0.95, 2) - 9.81, 2)
    assert f"balance_delta={delta:+.2f}" in seen[-1][1]


async def test_same_share_changes_nothing(client, db, test_driver):
    driver, _ = test_driver
    trip = await _done(db, driver)
    resp = await _share(client, trip.id, 90)
    assert resp.status_code == 200 and resp.json()["changed"] is False


# ── The panel ───────────────────────────────────────────────────────────

async def test_panel_money_card_changes_the_share_and_opens_the_waybill():
    js = (pathlib.Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets"
          / "trip-page-Cruise2026.js").read_text(encoding="utf-8")
    assert "guard-pin trip_driver_share" in js
    assert "/admin/trips/${page.id}/driver-share" in js
    assert "dry_run:true" in js
    assert '"Cambiar %"' in js
    assert "m.share_lock" in js
    assert "guard-pin trip_waybill" in js
    assert "/admin/trips/${tripId}/waybill" in js
    for label in ("Driver’s Name", "Plate #", "Drivers License", "Vehicle", "Requested Via",
                  "Passenger Name", "From", "To", "Requested At", "Status"):
        assert f'"{label}"' in js, label
    assert "Descargar PDF" in js and "Enviar al conductor" in js
    assert "a diferencia se suma en su próximo pago" in js
    assert "a diferencia se descuenta en su próximo pago" in js
