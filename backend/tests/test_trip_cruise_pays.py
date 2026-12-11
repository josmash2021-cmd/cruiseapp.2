"""«Paga Cruise» on a trip the rider was going to pay (owner 2026-12-10).

POST /admin/trips/{id}/cruise-pays: before the fare is collected the card
hold is released in Stripe, the rider pays nothing and Cruise pays the
driver his share — like a trip dispatch created with "Paga Cruise". Once
collected it is a refund (409). A Stripe failure changes nothing.
"""
from types import SimpleNamespace
from unittest.mock import MagicMock, patch

import pytest
from sqlalchemy import select

from models.database import CruiseCashBalance, CruiseCashTransaction, Trip, User
from services import vehicle_tiers
from tests.conftest import _make_auth_headers
from tests.test_dispatch_trip_booking import _dispatch_headers

pytestmark = pytest.mark.asyncio


def _pi(status):
    return SimpleNamespace(id="pi_hold", status=status)


def _trip(rider_id, driver_id, status, **kw):
    base = dict(rider_id=rider_id, driver_id=driver_id, status=status,
                pickup_address="1 Main St", dropoff_address="2 Oak Ave",
                pickup_lat=33.5, pickup_lng=-86.8, dropoff_lat=33.55, dropoff_lng=-86.85,
                fare=20.0, driver_fare_cents=2000, vehicle_type="standard",
                funding_source="rider", payment_status="held",
                stripe_payment_intent_id="pi_hold")
    base.update(kw)
    return Trip(**base)


def _share(trip):
    try:
        return vehicle_tiers.driver_share_for_trip(trip)
    except ValueError:
        return vehicle_tiers.DRIVER_SHARE_RATE


async def _reload(db, trip_id):
    return (await db.execute(
        select(Trip).where(Trip.id == trip_id).execution_options(populate_existing=True)
    )).scalar_one()


async def test_needs_the_panel_session(client, db, test_rider):
    rider, _ = test_rider
    t = _trip(rider.id, None, "requested")
    db.add(t)
    await db.commit()
    r = await client.post(f"/admin/trips/{t.id}/cruise-pays", headers=_make_auth_headers())
    assert r.status_code in (401, 403)


async def test_hold_released_and_cruise_pays_the_driver(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    t = _trip(rider.id, driver.id, "in_trip")
    db.add(t)
    await db.commit()

    page = await client.get(f"/admin/trips/{t.id}/page", headers=_dispatch_headers())
    assert page.json()["money"]["can_cruise_pay"] is True
    shown = page.json()["money"]["cruise_pay_driver"]

    with patch("stripe.PaymentIntent.retrieve", return_value=_pi("requires_capture")), \
         patch("stripe.PaymentIntent.cancel", new_callable=MagicMock) as cancel:
        r = await client.post(f"/admin/trips/{t.id}/cruise-pays", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    assert r.json()["hold_released"] is True
    cancel.assert_called_once()

    trip = await _reload(db, t.id)
    assert trip.funding_source == "dispatch_courtesy"
    assert trip.fare == 0.0 and trip.payment_status == "not_required"
    assert trip.stripe_payment_intent_id is None
    assert trip.driver_fare_cents == 2000
    assert trip.original_fare_cents == 2000, "the card keeps showing the fare"
    assert trip.platform_credit_cents == int(round(2000 * _share(trip)))
    assert shown == trip.platform_credit_cents / 100, "the dialog shows what is paid"
    assert trip.platform_credit_applied_cents == 0, "paid at completion, not now"

    page = await client.get(f"/admin/trips/{t.id}/page", headers=_dispatch_headers())
    assert page.json()["money"]["can_cruise_pay"] is False

    # Twice is harmless.
    again = await client.post(f"/admin/trips/{t.id}/cruise-pays", headers=_dispatch_headers())
    assert again.status_code == 200 and again.json()["changed"] is False


async def test_already_charged_is_a_refund(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    t = _trip(rider.id, driver.id, "completed", payment_status="paid")
    db.add(t)
    await db.commit()
    with patch("stripe.PaymentIntent.cancel", new_callable=MagicMock) as cancel:
        r = await client.post(f"/admin/trips/{t.id}/cruise-pays", headers=_dispatch_headers())
    assert r.status_code == 409
    cancel.assert_not_called()


async def test_stripe_already_captured_changes_nothing(client, db, test_rider, test_driver):
    """The driver finished at that very moment: Stripe captured first."""
    rider, _ = test_rider
    driver, _ = test_driver
    t = _trip(rider.id, driver.id, "in_trip")
    db.add(t)
    await db.commit()
    with patch("stripe.PaymentIntent.retrieve", return_value=_pi("succeeded")), \
         patch("stripe.PaymentIntent.cancel", new_callable=MagicMock) as cancel:
        r = await client.post(f"/admin/trips/{t.id}/cruise-pays", headers=_dispatch_headers())
    assert r.status_code == 409
    cancel.assert_not_called()
    trip = await _reload(db, t.id)
    assert trip.funding_source == "rider" and trip.stripe_payment_intent_id == "pi_hold"


async def test_stripe_refusing_the_cancel_changes_nothing(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    t = _trip(rider.id, driver.id, "driver_en_route")
    db.add(t)
    await db.commit()
    with patch("stripe.PaymentIntent.retrieve", return_value=_pi("requires_capture")), \
         patch("stripe.PaymentIntent.cancel", side_effect=Exception("stripe down")):
        r = await client.post(f"/admin/trips/{t.id}/cruise-pays", headers=_dispatch_headers())
    assert r.status_code == 502
    trip = await _reload(db, t.id)
    assert trip.funding_source == "rider" and trip.payment_status == "held"
    assert trip.fare == 20.0


async def test_failed_charge_after_the_ride_pays_the_driver_now(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    before = float(driver.pending_balance or 0.0)
    t = _trip(rider.id, driver.id, "completed", payment_status="failed")
    db.add(t)
    await db.commit()
    with patch("stripe.PaymentIntent.retrieve", return_value=_pi("requires_payment_method")), \
         patch("stripe.PaymentIntent.cancel", new_callable=MagicMock):
        r = await client.post(f"/admin/trips/{t.id}/cruise-pays", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    assert r.json()["credited_now"] is True
    trip = await _reload(db, t.id)
    credit = int(round(2000 * _share(trip)))
    assert trip.platform_credit_applied_cents == credit
    d = (await db.execute(
        select(User).where(User.id == driver.id).execution_options(populate_existing=True)
    )).scalar_one()
    assert round(float(d.pending_balance) - before, 2) == round(credit / 100, 2)


async def test_cruise_cash_goes_back_to_the_rider(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    db.add(CruiseCashBalance(user_id=rider.id, balance_cents=0, lifetime_spent_cents=500))
    # Any Cruise Cash spent marks the trip "cruise_cash" (booking_pricing).
    t = _trip(rider.id, driver.id, "accepted", fare=15.0, cruise_cash_cents=500,
              funding_source="cruise_cash")
    db.add(t)
    await db.commit()
    with patch("stripe.PaymentIntent.retrieve", return_value=_pi("requires_capture")), \
         patch("stripe.PaymentIntent.cancel", new_callable=MagicMock):
        r = await client.post(f"/admin/trips/{t.id}/cruise-pays", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    assert r.json()["cruise_cash_returned_cents"] == 500
    bal = (await db.execute(
        select(CruiseCashBalance).where(CruiseCashBalance.user_id == rider.id)
        .execution_options(populate_existing=True)
    )).scalar_one()
    assert bal.balance_cents == 500 and bal.lifetime_spent_cents == 0
    tx = (await db.execute(
        select(CruiseCashTransaction).where(CruiseCashTransaction.ref_trip_id == t.id)
    )).scalar_one()
    assert tx.kind == "refund_ride" and tx.amount_cents == 500


async def test_not_for_trips_the_rider_does_not_pay(client, db, test_rider):
    rider, _ = test_rider
    t = _trip(rider.id, None, "requested", funding_source="review_test",
              payment_status="not_required", stripe_payment_intent_id=None)
    db.add(t)
    await db.commit()
    r = await client.post(f"/admin/trips/{t.id}/cruise-pays", headers=_dispatch_headers())
    assert r.status_code == 409


async def test_the_trip_page_has_the_button():
    from pathlib import Path
    chunk = (Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets"
             / "trip-page-Cruise2026.js").read_text(encoding="utf-8")
    assert "/cruise-pays" in chunk and "can_cruise_pay" in chunk



async def test_a_charge_still_in_flight_is_not_touched(client, db, test_rider, test_driver):
    """A timed-out charge ("pending") can still succeed at Stripe."""
    rider, _ = test_rider
    driver, _ = test_driver
    t = _trip(rider.id, driver.id, "completed", payment_status="pending",
              stripe_payment_intent_id=None)
    db.add(t)
    await db.commit()
    r = await client.post(f"/admin/trips/{t.id}/cruise-pays", headers=_dispatch_headers())
    assert r.status_code == 409


async def test_finished_trip_without_intent_asks_stripe_first(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    t = _trip(rider.id, driver.id, "completed", payment_status="failed",
              stripe_payment_intent_id=None)
    db.add(t)
    await db.commit()
    found = SimpleNamespace(data=[_pi("succeeded")])
    with patch("stripe.PaymentIntent.search", return_value=found) as search:
        r = await client.post(f"/admin/trips/{t.id}/cruise-pays", headers=_dispatch_headers())
    assert r.status_code == 409, r.text
    assert f"metadata['trip_id']:'{t.id}'" in search.call_args.kwargs["query"]
    assert (await _reload(db, t.id)).funding_source == "rider"

    with patch("stripe.PaymentIntent.search", return_value=SimpleNamespace(data=[])):
        r = await client.post(f"/admin/trips/{t.id}/cruise-pays", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    assert r.json()["credited_now"] is True


async def test_a_tip_the_card_already_paid_stays_the_riders(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    t = _trip(rider.id, driver.id, "in_trip", dispatch_tip_amount=5.0,
              dispatch_tip_funding="rider", dispatch_tip_status="held",
              dispatch_tip_payment_intent_id="pi_tip")
    db.add(t)
    await db.commit()

    def _retrieve(pi_id, *a, **k):
        return _pi("succeeded") if pi_id == "pi_tip" else _pi("requires_capture")
    with patch("stripe.PaymentIntent.retrieve", side_effect=_retrieve), \
         patch("stripe.PaymentIntent.cancel", new_callable=MagicMock) as cancel:
        r = await client.post(f"/admin/trips/{t.id}/cruise-pays", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    assert [c.args[0] for c in cancel.call_args_list] == ["pi_hold"], "only the fare hold"
    trip = await _reload(db, t.id)
    assert trip.dispatch_tip_funding == "rider" and trip.dispatch_tip_payment_intent_id == "pi_tip"


async def test_a_held_tip_becomes_cruises(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    t = _trip(rider.id, driver.id, "in_trip", dispatch_tip_amount=5.0,
              dispatch_tip_funding="rider", dispatch_tip_status="held",
              dispatch_tip_payment_intent_id="pi_tip")
    db.add(t)
    await db.commit()
    with patch("stripe.PaymentIntent.retrieve", return_value=_pi("requires_capture")), \
         patch("stripe.PaymentIntent.cancel", new_callable=MagicMock) as cancel:
        r = await client.post(f"/admin/trips/{t.id}/cruise-pays", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    assert sorted(c.args[0] for c in cancel.call_args_list) == ["pi_hold", "pi_tip"]
    trip = await _reload(db, t.id)
    assert trip.dispatch_tip_funding == "platform" and trip.dispatch_tip_status == "pending"


async def test_stripe_failure_after_the_changes_rolls_them_back(client, db, test_rider, test_driver):
    """Promotion, Cruise Cash and the trip change before the cancel; a
    refused cancel must undo every one of them."""
    rider, _ = test_rider
    driver, _ = test_driver
    db.add(CruiseCashBalance(user_id=rider.id, balance_cents=0, lifetime_spent_cents=500))
    t = _trip(rider.id, driver.id, "accepted", fare=15.0, cruise_cash_cents=500,
              funding_source="cruise_cash")
    db.add(t)
    await db.commit()
    with patch("stripe.PaymentIntent.retrieve", return_value=_pi("requires_capture")), \
         patch("stripe.PaymentIntent.cancel", side_effect=Exception("stripe down")):
        r = await client.post(f"/admin/trips/{t.id}/cruise-pays", headers=_dispatch_headers())
    assert r.status_code == 502
    trip = await _reload(db, t.id)
    assert trip.funding_source == "cruise_cash" and trip.cruise_cash_cents == 500
    bal = (await db.execute(
        select(CruiseCashBalance).where(CruiseCashBalance.user_id == rider.id)
        .execution_options(populate_existing=True)
    )).scalar_one()
    assert bal.balance_cents == 0


async def test_a_route_change_keeps_it_cruise_paid(db, test_rider, test_driver, monkeypatch):
    """Review 2026-12-10: a stop or new destination used to put a full-fare
    hold on the rider's card and turn the trip back into rider-paid."""
    async def route(_request):
        return {"distance_miles": 10.0, "duration_minutes": 40, "polyline": "", "routing_source": "test"}
    monkeypatch.setattr("services.trip_route_pricing.route_metrics", route)
    hold = MagicMock()
    monkeypatch.setattr("services.trip_route_pricing._new_route_hold", hold)
    rider, _ = test_rider
    driver, _ = test_driver
    t = _trip(rider.id, driver.id, "in_trip", fare=0.0, payment_status="not_required",
              stripe_payment_intent_id=None, funding_source="dispatch_courtesy",
              pricing_quote_id="test-quote", original_fare_cents=1350,
              rider_promo_total_cents=0, driver_fare_cents=1350,
              platform_credit_cents=810, platform_credit_applied_cents=0)
    db.add(t)
    await db.commit()
    from services.trip_route_pricing import reprice_quoted_trip
    result = await reprice_quoted_trip(db, t, destination={"lat": 34.0, "lng": -87.0})
    hold.assert_not_called()
    assert t.funding_source == "dispatch_courtesy"
    assert t.fare == 0.0 and t.payment_status == "not_required"
    assert t.driver_fare_cents == result["original_fare_cents"] > 1350
    assert t.platform_credit_cents == int(round(t.driver_fare_cents * _share(t)))


async def test_the_wait_fee_is_cruises_too(client, db, test_rider, test_driver):
    """Review 2026-12-10: the wait fee used to open a hold on the rider's card."""
    from datetime import datetime, timedelta
    rider, _ = test_rider
    driver, driver_token = test_driver
    t = _trip(rider.id, driver.id, "arrived", fare=0.0, payment_status="not_required",
              stripe_payment_intent_id=None, funding_source="dispatch_courtesy",
              pricing_quote_id="cruise-wait-quote", original_fare_cents=1350,
              rider_promo_total_cents=0, driver_fare_cents=1350,
              platform_credit_cents=810, platform_credit_applied_cents=0,
              arrived_at=datetime.utcnow() - timedelta(minutes=12))
    db.add(t)
    await db.commit()
    with patch("services.trip_route_pricing._new_route_hold") as hold:
        r = await client.patch(
            f"/trips/{t.id}/status?status=in_trip",
            headers={**_make_auth_headers(), "Authorization": f"Bearer {driver_token}"},
        )
    assert r.status_code == 200, r.text
    hold.assert_not_called()
    trip = await _reload(db, t.id)
    wait_cents = int(round(trip.wait_time_charge * 100))
    assert wait_cents > 0
    assert trip.fare == 0.0 and trip.payment_status == "not_required"
    assert trip.driver_fare_cents == 1350 + wait_cents
    assert trip.platform_credit_cents == 810 + int(round(wait_cents * _share(trip)))


async def test_a_stale_copy_never_charges_a_cruise_paid_trip(db, test_rider, test_driver):
    """Review 2026-12-10: the completion PATCH charged from a copy read before
    its commit; «Paga Cruise» could land in between."""
    from routers.trips import _charge_trip
    rider, _ = test_rider
    driver, _ = test_driver
    t = _trip(rider.id, driver.id, "completed")
    db.add(t)
    await db.commit()
    assert t.funding_source == "rider" and t.payment_status == "held"
    # «Paga Cruise» commits from ANOTHER request (its own session), so this
    # session's copy of the trip is stale — like the completion PATCH's.
    from sqlalchemy import update
    from models.database import SessionLocal
    async with SessionLocal() as other:
        await other.execute(update(Trip).where(Trip.id == t.id).values(
            funding_source="dispatch_courtesy", fare=0.0, payment_status="not_required",
            stripe_payment_intent_id=None))
        await other.commit()
    assert t.payment_status == "held", "the copy is stale"
    with patch("stripe.PaymentIntent.retrieve") as retrieve, \
         patch("stripe.PaymentIntent.capture") as capture:
        result = await _charge_trip(t, db)
    assert result["status"] == "not_required"
    retrieve.assert_not_called(); capture.assert_not_called()
    assert t.payment_status == "not_required"


async def test_completion_push_never_says_payment_failed():
    from pathlib import Path
    src = (Path(__file__).resolve().parents[1] / "routers" / "trips.py").read_text(encoding="utf-8")
    i = src.index('elif trip.funding_source == "dispatch_courtesy":')
    assert "no se realizó ningún cargo" in src[i:i + 600]
