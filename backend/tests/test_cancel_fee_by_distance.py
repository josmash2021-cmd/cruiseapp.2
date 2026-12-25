"""A late cancel and a no-show are priced by the road the driver drove
(owner 2026-12-25, services/cancel_fee.py).

Standard, Compact, Electric Pro and Premium: the stretch the driver has
driven towards the pickup at the category's per-mile and per-minute rate,
never less than $5, never more than the trip's price, free during the
first two minutes. VIP: the same on the way, 60 % of the price once the
driver waits at the pickup. A cancel with the rider aboard stays the full
price, and a reservation that has not started keeps its own fee.

The amount a screen showed is signed (`quote_token`) and charged exactly;
an app that never asked for a quote keeps the flat $5 its dialog promised.
"""
import json
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from unittest.mock import AsyncMock, MagicMock, patch

import pytest
from sqlalchemy import select

from models.database import AppConfig, PickupEtaSample
from services import cancel_fee, vehicle_tiers
from services.pickup_eta import PickupEta
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio

MILE = 1609.344


def _h(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


def _capture_ok():
    return (
        patch("stripe.PaymentIntent.retrieve",
              return_value=MagicMock(status="requires_capture", amount=2550)),
        patch("stripe.PaymentIntent.capture", return_value=MagicMock(status="succeeded")),
    )


async def _expected_leg(db, trip, miles, minutes):
    from services.rider_pricing import (
        _cents, _market_multiplier, canonical_tier, get_pricing_config,
    )
    rate = (await get_pricing_config(db))["rates"][canonical_tier(trip.vehicle_type)]
    value = (Decimal(str(miles)) * Decimal(str(rate["per_mile"]))
             + Decimal(str(minutes)) * Decimal(str(rate["per_minute"]))
             ) * _market_multiplier(trip.pickup_lat, trip.pickup_lng)
    return _cents(value) / 100.0


async def _approach(db, trip, miles, minutes, driver_id=None):
    db.add(AppConfig(key=f"trip_approach:{trip.id}", value=json.dumps({
        "d": driver_id or trip.driver_id, "lat": 25.70, "lng": -80.25,
        "m": miles * MILE, "s": minutes * 60.0, "p": "osrm",
        "at": datetime.now(timezone.utc).isoformat()})))
    await db.commit()


async def _set(db, trip, status, assigned_ago_s=600, **extra):
    trip.status = status
    trip.payment_status = "held"
    trip.driver_assigned_at = datetime.now(timezone.utc) - timedelta(seconds=assigned_ago_s)
    if status == "arrived":
        trip.arrived_at = datetime.now(timezone.utc) - timedelta(seconds=30)
    for key, value in extra.items():
        setattr(trip, key, value)
    await db.commit()


# ── the rule ──────────────────────────────────────────────────────────

async def test_the_first_two_minutes_are_free(db, test_trip):
    await _set(db, test_trip, "driver_en_route", assigned_ago_s=60)
    await _approach(db, test_trip, 5, 12)
    q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["fee"] == 0.0 and q["rule"] == "free_window"
    assert 50 <= q["free_seconds_left"] <= 60


async def test_at_the_pickup_the_whole_stretch_is_charged(db, test_trip):
    await _set(db, test_trip, "arrived")
    await _approach(db, test_trip, 5, 12)
    q = await cancel_fee.rider_cancel_quote(db, test_trip)
    want = await _expected_leg(db, test_trip, 5, 12)
    assert want > 5.0  # the example is above the minimum
    assert q == {"fee": want, "rule": "distance", "free_seconds_left": 0,
                 "miles": 5.0, "minutes": 12}


async def test_a_short_stretch_pays_the_five_dollar_minimum(db, test_trip):
    await _set(db, test_trip, "arrived")
    await _approach(db, test_trip, 0.4, 2)
    q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["fee"] == 5.0 and q["rule"] == "distance"


async def test_never_more_than_the_price_of_the_trip(db, test_trip):
    await _set(db, test_trip, "arrived")
    await _approach(db, test_trip, 60, 70)
    q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["fee"] == 25.50


async def test_half_way_there_pays_half_the_stretch(db, test_trip, test_driver):
    driver, _ = test_driver
    driver.last_active_at = datetime.now(timezone.utc)
    await _set(db, test_trip, "driver_en_route")
    await _approach(db, test_trip, 10, 20)
    left = PickupEta(raw_s=600.0, minutes=10.0, meters=5 * MILE, provider="osrm")
    with patch("services.pickup_eta.pickup_minutes_for", AsyncMock(return_value=left)):
        q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["miles"] == 5.0 and q["minutes"] == 10
    assert q["fee"] == max(5.0, await _expected_leg(db, test_trip, 5, 10))


async def test_a_parked_driver_is_never_charged_by_the_clock(db, test_trip, test_driver):
    """An old position still measures (he can only be closer by now); the
    time that went by never does."""
    driver, _ = test_driver
    driver.last_active_at = datetime.now(timezone.utc) - timedelta(minutes=20)
    await _set(db, test_trip, "driver_en_route", assigned_ago_s=3600)
    await _approach(db, test_trip, 10, 20)
    still = PickupEta(raw_s=1200.0, minutes=20.0, meters=10 * MILE, provider="osrm")
    with patch("services.pickup_eta.pickup_minutes_for", AsyncMock(return_value=still)):
        q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["miles"] == 0.0 and q["fee"] == 5.0


async def test_with_no_position_or_no_road_answer_nothing_is_counted(db, test_trip, test_driver):
    driver, _ = test_driver
    await _set(db, test_trip, "driver_en_route", assigned_ago_s=3600)
    await _approach(db, test_trip, 10, 20)
    with patch("services.pickup_eta.pickup_minutes_for", AsyncMock(return_value=None)):
        q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["fee"] == 5.0 and q["miles"] == 0.0
    driver.lat = None
    await db.commit()
    with patch("services.pickup_eta.pickup_minutes_for", AsyncMock()) as routed:
        q = await cancel_fee.rider_cancel_quote(db, test_trip)
    routed.assert_not_called()
    assert q["fee"] == 5.0


async def test_with_no_record_the_offer_measurement_is_used(db, test_trip):
    await _set(db, test_trip, "arrived")
    db.add(PickupEtaSample(
        trip_id=test_trip.id, driver_id=test_trip.driver_id, provider="osrm",
        predicted_s=720.0, road_m=5 * MILE,
        pickup_lat=test_trip.pickup_lat, pickup_lng=test_trip.pickup_lng))
    await db.commit()
    q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["fee"] == await _expected_leg(db, test_trip, 5, 12)


async def test_with_nothing_measured_the_fee_is_the_minimum(db, test_trip):
    await _set(db, test_trip, "arrived")
    q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["fee"] == 5.0 and q["miles"] is None


async def test_a_record_of_another_driver_is_not_used(db, test_trip):
    await _set(db, test_trip, "arrived")
    await _approach(db, test_trip, 30, 40, driver_id=test_trip.driver_id + 999)
    q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["fee"] == 5.0


@pytest.mark.parametrize("vehicle_type", ["vip", "black"])
async def test_vip_at_the_pickup_pays_sixty_percent(db, test_trip, vehicle_type):
    await _set(db, test_trip, "arrived", vehicle_type=vehicle_type, fare=120.0)
    await _approach(db, test_trip, 5, 12)
    q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["fee"] == 72.0 and q["rule"] == "vip_at_pickup"


async def test_vip_on_the_way_pays_the_distance(db, test_trip, test_driver):
    driver, _ = test_driver
    driver.last_active_at = datetime.now(timezone.utc)
    await _set(db, test_trip, "driver_en_route", vehicle_type="vip", fare=120.0)
    await _approach(db, test_trip, 10, 20)
    left = PickupEta(raw_s=0.0, minutes=0.0, meters=0.0, provider="osrm")
    with patch("services.pickup_eta.pickup_minutes_for", AsyncMock(return_value=left)):
        q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["rule"] == "distance"
    assert q["fee"] == await _expected_leg(db, test_trip, 10, 20)


async def test_aboard_it_is_the_full_price(db, test_trip):
    await _set(db, test_trip, "in_trip")
    q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["fee"] == 25.50 and q["rule"] == "full_fare"


async def test_a_reservation_not_started_keeps_its_own_fee(db, test_trip):
    await _set(db, test_trip, "scheduled_accepted", vehicle_type="vip", fare=120.0,
               scheduled_at=datetime.now(timezone.utc) + timedelta(minutes=30))
    q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["fee"] == 10.0 and q["rule"] == "reservation"
    test_trip.scheduled_at = datetime.now(timezone.utc) + timedelta(hours=5)
    await db.commit()
    q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["fee"] == 0.0 and q["rule"] == "free"


async def test_no_show_floor_and_stretch(db, test_trip):
    await _set(db, test_trip, "arrived")
    assert (await cancel_fee.pickup_no_show_fee(db, test_trip, 8.0))["fee"] == 8.0
    await _approach(db, test_trip, 9, 20)
    ns = await cancel_fee.pickup_no_show_fee(db, test_trip, 5.0)
    assert ns["fee"] == await _expected_leg(db, test_trip, 9, 20)
    assert ns["fee"] > 5.0


# ── where the driver set off from ─────────────────────────────────────

async def test_the_approach_is_written_once_per_driver(db, test_trip, test_driver):
    driver, _ = test_driver
    await _set(db, test_trip, "driver_en_route")
    first = PickupEta(raw_s=700.0, minutes=12.0, meters=8000.0, provider="osrm")
    with patch("services.pickup_eta.pickup_minutes_for", AsyncMock(return_value=first)):
        assert await cancel_fee.store_approach(db, test_trip.id, driver.id) is True
    later = PickupEta(raw_s=60.0, minutes=1.0, meters=500.0, provider="osrm")
    with patch("services.pickup_eta.pickup_minutes_for", AsyncMock(return_value=later)):
        assert await cancel_fee.store_approach(db, test_trip.id, driver.id) is False
    row = (await db.execute(select(AppConfig).where(
        AppConfig.key == f"trip_approach:{test_trip.id}"))).scalar_one()
    data = json.loads(row.value)
    assert data["m"] == 8000.0 and data["s"] == 720.0 and data["d"] == driver.id
    # A driver the trip does not have writes nothing.
    assert await cancel_fee.store_approach(db, test_trip.id, driver.id + 5) is False


# ── the endpoints ─────────────────────────────────────────────────────

async def test_cancel_charges_the_distance_when_the_app_showed_it(
        client, db, test_trip, test_rider, test_driver):
    _, token = test_rider
    driver, _ = test_driver
    await _set(db, test_trip, "arrived")
    await _approach(db, test_trip, 9, 20)
    want = await _expected_leg(db, test_trip, 9, 20)
    r1, r2 = _capture_ok()
    with r1, r2:
        q = await client.get(f"/trips/{test_trip.id}/cancel-quote", headers=_h(token))
        assert q.json()["fee"] == want
        r = await client.post(f"/trips/{test_trip.id}/cancel", headers=_h(token),
                              json={"quote_token": q.json()["token"]})
    assert r.status_code == 200, r.text
    await db.refresh(test_trip)
    assert test_trip.status == "cancelled"
    assert test_trip.cancellation_fee == want
    assert test_trip.payment_status == "paid"
    share = round(want * vehicle_tiers.driver_share_for_trip(test_trip), 2)
    await db.refresh(driver)
    assert driver.pending_balance == share


async def test_an_older_app_keeps_the_five_dollars_it_showed(
        client, db, test_trip, test_rider):
    _, token = test_rider
    await _set(db, test_trip, "arrived")
    await _approach(db, test_trip, 9, 20)
    r1, r2 = _capture_ok()
    with r1, r2:
        r = await client.post(f"/trips/{test_trip.id}/cancel", headers=_h(token), json={})
    assert r.status_code == 200, r.text
    await db.refresh(test_trip)
    assert test_trip.cancellation_fee == 5.0


async def test_cancel_in_the_free_window_costs_nothing(client, db, test_trip, test_rider):
    _, token = test_rider
    await _set(db, test_trip, "driver_en_route", assigned_ago_s=30)
    await _approach(db, test_trip, 9, 20)
    with patch("stripe.PaymentIntent.retrieve",
               return_value=MagicMock(status="requires_capture", amount=2550)), \
         patch("stripe.PaymentIntent.cancel", return_value=MagicMock(status="canceled")):
        q = await client.get(f"/trips/{test_trip.id}/cancel-quote", headers=_h(token))
        assert q.json()["rule"] == "free_window"
        r = await client.post(f"/trips/{test_trip.id}/cancel", headers=_h(token),
                              json={"quote_token": q.json()["token"]})
    assert r.status_code == 200, r.text
    await db.refresh(test_trip)
    assert (test_trip.cancellation_fee or 0.0) == 0.0


async def test_no_show_pays_the_stretch_the_driver_drove(client, db, test_trip, test_driver):
    driver, token = test_driver
    await _set(db, test_trip, "arrived")
    test_trip.arrived_at = datetime.now(timezone.utc) - timedelta(seconds=330)
    await db.commit()
    await _approach(db, test_trip, 9, 20)
    want = await _expected_leg(db, test_trip, 9, 20)
    r1, r2 = _capture_ok()
    with r1, r2:
        r = await client.post(f"/trips/{test_trip.id}/no-show", headers=_h(token))
    assert r.status_code == 200, r.text
    await db.refresh(test_trip)
    assert test_trip.cancellation_fee == want


async def test_vip_no_show_pays_sixty_percent(client, db, test_trip, test_driver):
    _, token = test_driver
    await _set(db, test_trip, "arrived", vehicle_type="vip", fare=120.0,
               driver_share_rate=0.65)
    test_trip.arrived_at = datetime.now(timezone.utc) - timedelta(seconds=630)
    await db.commit()
    with patch("stripe.PaymentIntent.retrieve",
               return_value=MagicMock(status="requires_capture", amount=12000)), \
         patch("stripe.PaymentIntent.capture", return_value=MagicMock(status="succeeded")):
        r = await client.post(f"/trips/{test_trip.id}/no-show", headers=_h(token))
    assert r.status_code == 200, r.text
    await db.refresh(test_trip)
    assert test_trip.cancellation_fee == 72.0


async def test_the_quote_the_rider_and_the_driver_see(
        client, db, test_trip, test_rider, test_driver):
    _, rider_token = test_rider
    _, driver_token = test_driver
    await _set(db, test_trip, "arrived")
    await _approach(db, test_trip, 9, 20)
    want = await _expected_leg(db, test_trip, 9, 20)

    r = await client.get(f"/trips/{test_trip.id}/cancel-quote", headers=_h(rider_token))
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["fee"] == want and body["rule"] == "distance" and body["miles"] == 9.0
    assert "driver_gets" not in body and "no_show_fee" not in body

    r = await client.get(f"/trips/{test_trip.id}/cancel-quote", headers=_h(driver_token))
    body = r.json()
    share = vehicle_tiers.driver_share_for_trip(test_trip)
    assert body["driver_gets"] == round(want * share, 2)
    assert body["no_show_fee"] == want
    assert body["no_show_driver_gets"] == round(want * share, 2)


async def test_a_stranger_gets_no_quote(client, db, test_trip):
    import jwt as _jwt
    from main import User
    other = User(first_name="Other", last_name="Rider", email="other@test.com",
                 phone="+11234560000", password_hash="x", role="rider", status="active",
                 created_at=datetime.now(timezone.utc))
    db.add(other)
    await db.commit()
    await db.refresh(other)
    token = _jwt.encode({"sub": str(other.id), "role": "rider", "type": "access"},
                        "test-jwt-secret", algorithm="HS256")
    r = await client.get(f"/trips/{test_trip.id}/cancel-quote", headers=_h(token))
    assert r.status_code == 403


def _open_web(monkeypatch):
    from routers import payments
    monkeypatch.setattr(payments, "_verify_web_origin", lambda request: None)
    monkeypatch.setattr(payments, "_web_key_check", lambda request: None)


async def test_the_website_charges_the_account_that_owns_the_trip(
        client, db, test_trip, test_rider, test_driver, monkeypatch):
    _open_web(monkeypatch)
    _, rider_token = test_rider
    driver, _ = test_driver
    await _set(db, test_trip, "arrived")
    await _approach(db, test_trip, 9, 20)
    want = await _expected_leg(db, test_trip, 9, 20)

    r = await client.post(f"/bookings/web/{test_trip.id}/cancel-quote",
                          json={"user_token": rider_token})
    assert r.status_code == 200, r.text
    assert r.json()["fee"] == want
    token = r.json()["token"]

    r1, r2 = _capture_ok()
    with r1, r2:
        r = await client.post(f"/bookings/web/{test_trip.id}/cancel",
                              json={"quote_token": token, "user_token": rider_token})
    assert r.status_code == 200, r.text
    assert r.json()["cancellation_fee"] == want
    await db.refresh(test_trip)
    assert test_trip.cancellation_fee == want and test_trip.payment_status == "paid"
    await db.refresh(driver)
    assert driver.pending_balance == round(
        want * vehicle_tiers.driver_share_for_trip(test_trip), 2)


async def test_a_stranger_with_the_web_key_cannot_make_a_rider_pay(
        client, db, test_trip, test_rider, test_driver, monkeypatch):
    """The web key is in every visitor's page and trip numbers are guessable:
    without the account's own session, no quote is signed and no fee is
    charged — the cancel is the free one the website always had."""
    _open_web(monkeypatch)
    _, driver_token = test_driver
    await _set(db, test_trip, "arrived", vehicle_type="vip", fare=120.0)
    for body in ({}, {"user_token": "nonsense"}, {"user_token": driver_token}):
        r = await client.post(f"/bookings/web/{test_trip.id}/cancel-quote", json=body)
        assert r.status_code == 403, (body, r.text)
    minted = cancel_fee.sign_quote(test_trip, 72.0)  # even a real token, without proof
    with patch("stripe.PaymentIntent.retrieve",
               return_value=MagicMock(status="requires_capture", amount=12000)), \
         patch("stripe.PaymentIntent.cancel", return_value=MagicMock(status="canceled")), \
         patch("stripe.PaymentIntent.capture") as capture:
        r = await client.post(f"/bookings/web/{test_trip.id}/cancel",
                              json={"quote_token": minted, "user_token": driver_token})
    assert r.status_code == 200, r.text
    capture.assert_not_called()
    assert r.json()["cancellation_fee"] == 0.0
    await db.refresh(test_trip)
    assert (test_trip.cancellation_fee or 0.0) == 0.0


async def test_an_older_page_still_cancels_for_free(client, db, test_trip, monkeypatch):
    _open_web(monkeypatch)
    await _set(db, test_trip, "arrived")
    await _approach(db, test_trip, 9, 20)
    with patch("stripe.PaymentIntent.retrieve",
               return_value=MagicMock(status="requires_capture", amount=2550)), \
         patch("stripe.PaymentIntent.cancel", return_value=MagicMock(status="canceled")):
        r = await client.post(f"/bookings/web/{test_trip.id}/cancel")
    assert r.status_code == 200, r.text
    await db.refresh(test_trip)
    assert (test_trip.cancellation_fee or 0.0) == 0.0


async def test_the_website_quote_needs_the_web_key(client, db, test_trip, test_rider):
    _, rider_token = test_rider
    r = await client.post(f"/bookings/web/{test_trip.id}/cancel-quote",
                          json={"user_token": rider_token})
    assert r.status_code == 401


# ── the signed amount ─────────────────────────────────────────────────

async def test_a_token_is_only_good_for_its_trip_stage_driver_and_time(db, test_trip):
    from types import SimpleNamespace as NS
    await _set(db, test_trip, "driver_en_route")
    now = datetime.now(timezone.utc)
    token = cancel_fee.sign_quote(test_trip, 7.4, now=now)
    assert cancel_fee.read_quote(token, test_trip, now=now) == 7.4
    same = dict(id=test_trip.id, status="driver_en_route", driver_id=test_trip.driver_id)
    assert cancel_fee.read_quote(token, NS(**{**same, "id": test_trip.id + 1}), now=now) is None
    # The driver arrived (on VIP that is 60 %), or the trip went to another driver.
    assert cancel_fee.read_quote(token, NS(**{**same, "status": "arrived"}), now=now) is None
    assert cancel_fee.read_quote(token, NS(**{**same, "driver_id": 999}), now=now) is None
    late = now + timedelta(seconds=cancel_fee.QUOTE_TTL_S + 1)
    assert cancel_fee.read_quote(token, test_trip, now=late) is None
    parts = token.split(".")
    edited = ".".join([parts[0], "0"] + parts[2:])
    assert cancel_fee.read_quote(edited, test_trip, now=now) is None
    for junk in ("", "x", "1.2.3", None, "1.2.3.4.5.6.7", ".".join(parts[:5] + ["ñ" * 32]), 12):
        assert cancel_fee.read_quote(junk, test_trip, now=now) is None


async def test_a_free_quote_does_not_stretch_the_free_window(
        client, db, test_trip, test_rider):
    _, token = test_rider
    await _set(db, test_trip, "driver_en_route", assigned_ago_s=110)  # 10 s left
    await _approach(db, test_trip, 9, 20)
    q = (await client.get(f"/trips/{test_trip.id}/cancel-quote", headers=_h(token))).json()
    assert q["rule"] == "free_window" and q["valid_seconds"] <= 30
    soon = datetime.now(timezone.utc) + timedelta(seconds=60)
    assert cancel_fee.read_quote(q["token"], test_trip, now=soon) is None


async def test_a_quote_made_on_the_way_does_not_stand_once_the_driver_waits(
        client, db, test_trip, test_rider):
    """VIP: $5-ish on the way, 60 % at the pickup. The token of the first is
    not the price of the second."""
    _, token = test_rider
    await _set(db, test_trip, "driver_en_route", vehicle_type="vip", fare=120.0)
    on_the_way = cancel_fee.sign_quote(test_trip, 5.0)
    await _set(db, test_trip, "arrived", vehicle_type="vip", fare=120.0)
    with patch("stripe.PaymentIntent.retrieve",
               return_value=MagicMock(status="requires_capture", amount=12000)), \
         patch("stripe.PaymentIntent.capture", return_value=MagicMock(status="succeeded")):
        r = await client.post(f"/trips/{test_trip.id}/cancel", headers=_h(token),
                              json={"quote_token": on_the_way})
    assert r.status_code == 200, r.text
    await db.refresh(test_trip)
    assert test_trip.cancellation_fee == 72.0


async def test_the_amount_shown_is_the_amount_charged(client, db, test_trip, test_rider):
    """The driver kept driving between the quote and the tap: the rider pays
    what the screen said, not the larger amount of a moment later."""
    _, token = test_rider
    await _set(db, test_trip, "arrived")
    await _approach(db, test_trip, 9, 20)
    shown = cancel_fee.sign_quote(test_trip, 6.25)
    r1, r2 = _capture_ok()
    with r1, r2:
        r = await client.post(f"/trips/{test_trip.id}/cancel", headers=_h(token),
                              json={"quote_token": shown})
    assert r.status_code == 200, r.text
    await db.refresh(test_trip)
    assert test_trip.cancellation_fee == 6.25


async def test_a_stale_or_forged_token_pays_todays_amount(client, db, test_trip, test_rider):
    _, token = test_rider
    await _set(db, test_trip, "arrived")
    await _approach(db, test_trip, 9, 20)
    want = await _expected_leg(db, test_trip, 9, 20)
    forged = (f"{test_trip.id}.0.{int(datetime.now(timezone.utc).timestamp()) + 60}"
              f".pickup.{test_trip.driver_id}.{'0' * 32}")
    r1, r2 = _capture_ok()
    with r1, r2:
        r = await client.post(f"/trips/{test_trip.id}/cancel", headers=_h(token),
                              json={"quote_token": forged})
    assert r.status_code == 200, r.text
    await db.refresh(test_trip)
    assert test_trip.cancellation_fee == want


async def test_a_token_never_lowers_the_full_price_of_a_trip_in_progress(
        client, db, test_trip, test_rider):
    _, token = test_rider
    await _set(db, test_trip, "in_trip")
    shown = cancel_fee.sign_quote(test_trip, 0.0)
    r1, r2 = _capture_ok()
    with r1, r2:
        r = await client.post(f"/trips/{test_trip.id}/cancel", headers=_h(token),
                              json={"quote_token": shown})
    assert r.status_code == 200, r.text
    await db.refresh(test_trip)
    assert test_trip.cancellation_fee == 25.50


# ── trips nobody quoted a price for, and fares already captured ───────

@pytest.mark.parametrize("fare,funding", [(0.0, None), (25.5, "dispatch_courtesy"),
                                          (25.5, "platform_courtesy"), (25.5, "review_test")])
async def test_a_trip_cruise_pays_never_quotes_its_rider_a_fee(db, test_trip, fare, funding):
    await _set(db, test_trip, "arrived", fare=fare, funding_source=funding)
    await _approach(db, test_trip, 30, 40)
    q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["fee"] == 0.0 and q["rule"] == "free"


async def test_a_no_show_on_a_trip_cruise_pays_never_charges_the_saved_card(
        client, db, test_trip, test_driver):
    _, token = test_driver
    await _set(db, test_trip, "arrived", fare=0.0, funding_source="dispatch_courtesy")
    test_trip.payment_status = "not_required"
    test_trip.stripe_payment_intent_id = None
    test_trip.arrived_at = datetime.now(timezone.utc) - timedelta(seconds=330)
    await db.commit()
    with patch("stripe.PaymentIntent.create") as charge:
        r = await client.post(f"/trips/{test_trip.id}/no-show", headers=_h(token))
    assert r.status_code == 200, r.text
    charge.assert_not_called()
    await db.refresh(test_trip)
    assert test_trip.status == "cancelled" and test_trip.payment_status != "paid"


async def test_the_fee_is_never_more_than_a_small_fare(db, test_trip):
    await _set(db, test_trip, "arrived", fare=3.0)
    assert (await cancel_fee.rider_cancel_quote(db, test_trip))["fee"] == 3.0
    assert (await cancel_fee.pickup_no_show_fee(db, test_trip, 8.0))["fee"] == 3.0


# ── a chained ride: its driver still carries another rider ────────────

async def _other_ride(db, trip, status="in_trip"):
    from models.database import Trip
    other = Trip(rider_id=trip.rider_id, driver_id=trip.driver_id,
                 pickup_address="a", dropoff_address="b",
                 pickup_lat=25.70, pickup_lng=-80.20, dropoff_lat=25.71, dropoff_lng=-80.21,
                 fare=20.0, vehicle_type="comfort", status=status,
                 created_at=datetime.now(timezone.utc))
    db.add(other)
    await db.commit()
    await db.refresh(other)
    return other


async def test_a_chained_ride_counts_nothing_until_the_other_ride_ends(db, test_trip, test_driver):
    driver, _ = test_driver
    await _set(db, test_trip, "driver_en_route")
    other = await _other_ride(db, test_trip)
    near = PickupEta(raw_s=60.0, minutes=1.0, meters=300.0, provider="osrm")
    with patch("services.pickup_eta.pickup_minutes_for", AsyncMock(return_value=near)):
        # Nothing is written down while he still has a rider aboard…
        assert await cancel_fee.store_approach(db, test_trip.id, driver.id) is False
        # …and a measurement someone else left counts for nothing yet.
        await _approach(db, test_trip, 10, 20)
        q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["fee"] == 5.0 and q["miles"] == 0.0
    # The other ride ends: from here on it is his road to this pickup.
    other.status = "completed"
    await db.commit()
    with patch("services.pickup_eta.pickup_minutes_for", AsyncMock(return_value=near)):
        q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["miles"] > 9.0


async def test_a_chained_offer_measurement_is_not_a_fallback(db, test_trip):
    await _set(db, test_trip, "arrived")
    db.add(PickupEtaSample(
        trip_id=test_trip.id, driver_id=test_trip.driver_id, provider="osrm",
        predicted_s=2400.0, road_m=30 * MILE, chained=True,
        pickup_lat=test_trip.pickup_lat, pickup_lng=test_trip.pickup_lng))
    await db.commit()
    assert (await cancel_fee.rider_cancel_quote(db, test_trip))["fee"] == 5.0


async def test_a_straight_line_answer_never_counts_road_not_driven(db, test_trip, test_driver):
    driver, _ = test_driver
    driver.last_active_at = datetime.now(timezone.utc)
    await _set(db, test_trip, "driver_en_route")
    await _approach(db, test_trip, 10, 20)
    left = PickupEta(raw_s=0.0, minutes=8.0, meters=5 * MILE, provider="straight_line")
    with patch("services.pickup_eta.pickup_minutes_for", AsyncMock(return_value=left)):
        q = await cancel_fee.rider_cancel_quote(db, test_trip)
    assert q["miles"] == 3.5  # 10 - 5 x 1.3


async def test_a_fare_already_captured_still_pays_the_driver_his_share(
        client, db, test_trip, test_rider, test_driver):
    _, token = test_rider
    driver, _ = test_driver
    await _set(db, test_trip, "arrived")
    test_trip.payment_status = "paid"
    await db.commit()
    await _approach(db, test_trip, 9, 20)
    want = await _expected_leg(db, test_trip, 9, 20)
    shown = cancel_fee.sign_quote(test_trip, want)
    with patch("stripe.Refund.create", return_value=MagicMock(id="re_1")) as refund:
        r = await client.post(f"/trips/{test_trip.id}/cancel", headers=_h(token),
                              json={"quote_token": shown})
    assert r.status_code == 200, r.text
    assert refund.call_args.kwargs["amount"] == int(round((25.50 - want) * 100))
    await db.refresh(test_trip)
    assert test_trip.payment_status == "refunded"
    await db.refresh(driver)
    assert driver.pending_balance == round(
        want * vehicle_tiers.driver_share_for_trip(test_trip), 2)
