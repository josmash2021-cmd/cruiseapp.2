"""Dispatch sets a trip's price and the driver's share, and raises a trip
nobody takes (owner 2026-12-12: "si desde el dispatch yo creo un viaje
también poder modificar el precio y el porcentaje para el driver que la tome
y si no la toman por un tiempo yo igual poder subir de precio el viaje";
the owner chose that Cruise pays the raise, and a share of 50-100 %)."""
import inspect
from datetime import datetime, timezone
from unittest.mock import AsyncMock

import pytest
from sqlalchemy import select

from models.database import AppConfig, Trip, User
from tests.test_dispatch_trip_booking import (
    _create_trip,
    _dispatch_headers,
    _patch_route,
    _patch_stripe,
    _payable_rider,
    _reload,
)

pytestmark = pytest.mark.asyncio


@pytest.fixture
def quiet_dispatch(monkeypatch):
    monkeypatch.setattr("routers.dispatch._find_nearest_drivers", AsyncMock(return_value=[]))
    from guardian_agent import guardian_agent
    monkeypatch.setattr(guardian_agent.unmatched_retry_agent, "dispatch_pending_now", AsyncMock())


# ── Price and share at creation ─────────────────────────────────────────

async def test_custom_price_and_share_on_a_card_trip(client, db, test_rider, monkeypatch, quiet_dispatch):
    rider, _ = test_rider
    await _payable_rider(db, rider)
    _patch_route(monkeypatch)
    store = _patch_stripe(monkeypatch)
    resp = await _create_trip(client, rider, custom_fare=25.0, driver_share_percent=80)
    assert resp.status_code == 200, resp.text
    trip = await _reload(Trip, resp.json()["id"])
    assert trip.fare == 25.0
    assert trip.driver_fare_cents == 2500
    assert trip.platform_credit_cents == 0
    assert trip.driver_share_rate == 0.80
    assert trip.funding_source == "rider"
    assert trip.promotion_redemption_id is None
    assert store["pis"][trip.stripe_payment_intent_id].amount == 2500


async def test_custom_price_on_a_cruise_paid_trip(client, db, test_rider, monkeypatch, quiet_dispatch):
    rider, _ = test_rider
    _patch_route(monkeypatch)
    _patch_stripe(monkeypatch)
    resp = await _create_trip(client, rider, funding_mode="platform",
                              custom_fare=30.0, driver_share_percent=70)
    assert resp.status_code == 200, resp.text
    trip = await _reload(Trip, resp.json()["id"])
    assert trip.fare == 0.0
    assert trip.driver_fare_cents == 3000
    assert trip.platform_credit_cents == 2100  # 70 % of $30, Cruise pays it
    assert trip.driver_share_rate == 0.70
    assert trip.funding_source == "dispatch_courtesy"


@pytest.mark.parametrize("over", [
    {"driver_share_percent": 40},
    {"driver_share_percent": 101},
    {"custom_fare": 1.0},
])
async def test_out_of_range_values_are_refused(client, test_rider, monkeypatch, over):
    rider, _ = test_rider
    _patch_route(monkeypatch)
    resp = await _create_trip(client, rider, **over)
    assert resp.status_code == 422


async def test_without_overrides_nothing_changes(client, db, test_rider, monkeypatch, quiet_dispatch):
    rider, _ = test_rider
    await _payable_rider(db, rider)
    _patch_route(monkeypatch)
    _patch_stripe(monkeypatch)
    resp = await _create_trip(client, rider)
    trip = await _reload(Trip, resp.json()["id"])
    assert trip.fare == 10.90 and trip.driver_fare_cents == 1090
    assert trip.driver_share_rate == 0.70  # policy 2026-12-14: 70 %, 60 % over $60


# ── Raising a trip nobody takes ─────────────────────────────────────────

async def _waiting_trip(client, db, rider, monkeypatch):
    await _payable_rider(db, rider)
    _patch_route(monkeypatch)
    _patch_stripe(monkeypatch)
    resp = await _create_trip(client, rider)
    assert resp.status_code == 200, resp.text
    return resp.json()["id"]


async def test_raise_shows_in_every_offer_and_costs_the_rider_nothing(
        client, db, test_rider, monkeypatch, quiet_dispatch):
    rider, _ = test_rider
    trip_id = await _waiting_trip(client, db, rider, monkeypatch)
    resp = await client.post(f"/admin/trips/{trip_id}/boost", json={"amount": 5},
                             headers=_dispatch_headers())
    assert resp.status_code == 200, resp.text
    body = resp.json()
    assert body["boost"] == 5.0
    # 70 % of $10.90 = $7.63 (policy 2026-12-14), plus the $5 Cruise puts in.
    assert body["driver_gets"] == 12.63
    trip = await _reload(Trip, trip_id)
    assert trip.fare == 10.90, "the rider pays the same"
    assert trip.platform_credit_cents == 500
    from services.platform_earnings import driver_offer_dict
    assert driver_offer_dict(trip)["driver_earnings"] == 12.63
    page = (await client.get(f"/admin/trips/{trip_id}/page", headers=_dispatch_headers())).json()
    assert page["money"]["boost"] == 5.0 and page["money"]["can_boost"] is True


async def test_raise_limits(client, db, test_rider, monkeypatch, quiet_dispatch):
    rider, _ = test_rider
    trip_id = await _waiting_trip(client, db, rider, monkeypatch)
    url = f"/admin/trips/{trip_id}/boost"
    assert (await client.post(url, json={"amount": 100}, headers=_dispatch_headers())).status_code == 200
    assert (await client.post(url, json={"amount": 100}, headers=_dispatch_headers())).status_code == 200
    over = await client.post(url, json={"amount": 1}, headers=_dispatch_headers())
    assert over.status_code == 409 and "$200" in over.json()["detail"]
    assert (await client.post(url, json={"amount": 150}, headers=_dispatch_headers())).status_code == 422
    assert (await client.post(url, json={"amount": 0.5}, headers=_dispatch_headers())).status_code == 400


async def test_no_raise_once_a_driver_has_it(client, db, test_rider, test_driver, monkeypatch, quiet_dispatch):
    rider, _ = test_rider
    driver, _ = test_driver
    trip_id = await _waiting_trip(client, db, rider, monkeypatch)
    trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one()
    trip.driver_id = driver.id
    trip.status = "accepted"
    await db.commit()
    resp = await client.post(f"/admin/trips/{trip_id}/boost", json={"amount": 5},
                             headers=_dispatch_headers())
    assert resp.status_code == 409


# ── The raise is paid when the trip ends ────────────────────────────────

async def _completed(db, driver, *, credit, boost):
    trip = Trip(rider_id=None, driver_id=driver.id, pickup_address="a", dropoff_address="b",
                pickup_lat=33.5, pickup_lng=-86.8, dropoff_lat=33.55, dropoff_lng=-86.85,
                fare=10.90, driver_fare_cents=1090 + round(boost / 0.9),
                platform_credit_cents=credit, platform_credit_applied_cents=0,
                funding_source="rider", status="completed", vehicle_type="standard",
                driver_earnings=9.81, completed_at=datetime.now(timezone.utc))
    db.add(trip)
    await db.commit()
    await db.refresh(trip)
    if boost:
        db.add(AppConfig(key=f"trip_boost:{trip.id}", value=str(boost)))
        await db.commit()
    return trip


async def test_a_card_trip_with_a_raise_pays_it(db, test_driver):
    from services.platform_earnings import credit_platform_funded_earnings
    driver, _ = test_driver
    before = float(driver.pending_balance or 0)
    trip = await _completed(db, driver, credit=500, boost=500)
    assert await credit_platform_funded_earnings(db, trip) is True
    await db.commit()
    trip = (await db.execute(select(Trip).where(Trip.id == trip.id))).scalar_one()
    assert trip.driver_earnings == 14.81
    assert trip.platform_credit_applied_cents == 500
    drv = (await db.execute(select(User).where(User.id == driver.id))).scalar_one()
    assert round(float(drv.pending_balance or 0) - before, 2) == 5.0
    # Twice pays nothing more.
    assert await credit_platform_funded_earnings(db, trip) is False


async def test_without_a_raise_a_card_trip_still_owes_nothing(db, test_driver):
    from services.platform_earnings import credit_platform_funded_earnings
    driver, _ = test_driver
    trip = await _completed(db, driver, credit=300, boost=0)
    assert await credit_platform_funded_earnings(db, trip) is False


async def test_a_route_change_keeps_the_raise():
    from services import trip_route_pricing
    src = inspect.getsource(trip_route_pricing.reprice_quoted_trip)
    assert "_boost = await boost_cents(db, trip.id)" in src
    assert "trip.platform_credit_cents = int(trip.platform_credit_cents or 0) + _boost" in src


# ── The panel ───────────────────────────────────────────────────────────

async def test_quote_gives_the_drivers_basis(client, db, test_rider, monkeypatch):
    """The form shows "El conductor ve $X (N %)" from the same basis the
    server takes the driver's % from."""
    from tests.test_dispatch_trip_booking import _quote_payload
    rider, _ = test_rider
    await _payable_rider(db, rider)
    _patch_route(monkeypatch)
    resp = await client.post("/admin/trips/quote", json=_quote_payload(rider.id),
                             headers=_dispatch_headers())
    assert resp.status_code == 200, resp.text
    body = resp.json()
    assert body["driver_fare_cents"] > 0
    assert body["driver_estimate_cents"] == round(body["driver_fare_cents"] * 0.70)  # policy 2026-12-14: 70 %, 60 % over $60


def _asset(name):
    import pathlib
    return (pathlib.Path(__file__).resolve().parents[1]
            / "dispatch_panel" / "assets" / name).read_text(encoding="utf-8")


async def test_panel_form_sends_price_and_share():
    js = _asset("index-B68rRA9U.js")
    assert "guard-pin panel_dispatch_price_share" in js
    assert "body.custom_fare=input.customFare" in js
    assert "body.driver_share_percent=input.driverPct" in js
    assert "driverFareCents:cents(raw.driver_fare_cents)" in js
    assert '"% para el conductor"' in js
    assert "El conductor ve " in js


async def test_panel_trip_page_raises_the_price():
    from tests.panel_chunks import trip_page_files, trip_page_text
    js = trip_page_text()
    assert "guard-pin trip_boost" in js
    assert "/admin/trips/${page.id}/boost" in js
    assert "m.can_boost?" in js
    assert '"Subir precio"' in js


# ── Review 2026-12-12 ───────────────────────────────────────────────────

async def test_a_hundred_percent_works_everywhere(client, db, test_rider, monkeypatch, quiet_dispatch):
    """100 % used to be stored and then refused by every share lookup: no
    offer, no pay at close, the boost a 500."""
    rider, _ = test_rider
    await _payable_rider(db, rider)
    _patch_route(monkeypatch)
    _patch_stripe(monkeypatch)
    resp = await _create_trip(client, rider, driver_share_percent=100)
    assert resp.status_code == 200, resp.text
    trip = await _reload(Trip, resp.json()["id"])
    from services import vehicle_tiers
    from services.platform_earnings import driver_offer_dict
    assert vehicle_tiers.commission_for_trip(trip) == (0.0, 1.0)
    assert driver_offer_dict(trip)["driver_earnings"] == 10.90
    boost = await client.post(f"/admin/trips/{trip.id}/boost", json={"amount": 2},
                              headers=_dispatch_headers())
    assert boost.status_code == 200, boost.text
    assert boost.json()["driver_gets"] == 12.90


async def test_another_share_moves_the_promo_credit_with_it(
        client, db, test_rider, monkeypatch, quiet_dispatch):
    """$10 off at 70 %: the offer says 70 % of the fare and Cruise's credit is
    70 % of the $10, so the driver is paid exactly what the offer said."""
    import json as _json
    from models.database import RiderPromotionGrant
    rider, _ = test_rider
    await _payable_rider(db, rider)
    db.add(RiderPromotionGrant(
        kind="amount", amount_cents=500, percent=0, fallback_percent=0, max_miles=None,
        allowed_tiers=_json.dumps(["standard"]), uses_per_rider=1,
        all_riders=True, is_active=True,
    ))
    await db.commit()
    _patch_route(monkeypatch)
    _patch_stripe(monkeypatch)
    resp = await _create_trip(client, rider, driver_share_percent=70)
    assert resp.status_code == 200, resp.text
    trip = await _reload(Trip, resp.json()["id"])
    assert trip.driver_fare_cents == 1090 and trip.rider_promo_total_cents == 590
    assert trip.platform_credit_cents == 350  # 70 % of the $5 off (was 90 %)
    from services.platform_earnings import driver_offer_dict
    offer = driver_offer_dict(trip)["driver_earnings"]
    paid_at_close = round(5.90 * 0.70 + 3.50, 2)
    assert offer == round(10.90 * 0.70, 2) == paid_at_close


async def test_a_route_change_keeps_the_hand_set_price(client, db, test_rider, monkeypatch, quiet_dispatch):
    """$25 by hand on a $10.90 route: a change that adds $3 of route makes it
    $28, never back to the engine's price."""
    from services.trip_boost import custom_route_cents
    rider, _ = test_rider
    await _payable_rider(db, rider)
    _patch_route(monkeypatch)
    _patch_stripe(monkeypatch)
    resp = await _create_trip(client, rider, custom_fare=25.0)
    trip_id = resp.json()["id"]
    assert await custom_route_cents(db, trip_id, 1390) == 2800
    assert await custom_route_cents(db, trip_id, 1090) == 2500
    assert await custom_route_cents(db, trip_id, 0) == 1410
    plain = await _create_trip(client, rider)
    assert await custom_route_cents(db, plain.json()["id"], 1390) is None
    src = inspect.getsource(__import__("services.trip_route_pricing", fromlist=["x"]).reprice_quoted_trip)
    assert "custom_route_cents(db, trip.id, route_original_cents)" in src
