"""How a ride was paid shows in the panel (owner 2026-12-22: "si pagan con
apple pay o google pay debe aparecer").

A web reservation held with Google Pay saves no card and is not charged
until the ride ends: the rider's page said "no payment methods" and "has
not paid any ride yet" while Stripe was holding the money.
"""
from pathlib import Path

import pytest

from models.database import Trip
from services import trip_paid_with
from tests.conftest import _make_auth_headers
from tests.test_dispatch_trip_booking import _dispatch_headers

pytestmark = pytest.mark.asyncio

ASSETS = Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets"

# The shape Stripe answers for a web reservation held with Google Pay.
HELD_GOOGLE_PAY = {
    "id": "pi_held", "status": "requires_capture", "amount": 4520,
    "amount_capturable": 4520, "amount_received": 0,
    "payment_method": "pm_1",
    "latest_charge": {
        "id": "ch_1", "captured": False, "refunded": False,
        "amount_captured": 0, "amount_refunded": 0,
        "payment_method_details": {"type": "card", "card": {
            "brand": "mastercard", "last4": "0854", "funding": "debit", "country": "US",
            "wallet": {"type": "google_pay", "google_pay": {}},
        }},
    },
}
# A card typed in the app, charged at the end of the ride.
PAID_TYPED_CARD = {
    "id": "pi_paid", "status": "succeeded", "amount": 186, "amount_received": 186,
    "latest_charge": {
        "id": "ch_2", "captured": True, "refunded": False,
        "amount_captured": 186, "amount_refunded": 0,
        "payment_method_details": {"type": "card", "card": {
            "brand": "visa", "last4": "1425", "funding": "credit", "country": "US", "wallet": None,
        }},
    },
}


def _trip(rider_id, **kw):
    base = dict(
        rider_id=rider_id, pickup_address="3101 Collins Ave", dropoff_address="Port Everglades",
        pickup_lat=25.80, pickup_lng=-80.12, dropoff_lat=26.09, dropoff_lng=-80.12,
        fare=45.20, vehicle_type="sedan", status="scheduled_accepted", payment_status="held",
    )
    base.update(kw)
    return Trip(**base)


@pytest.fixture(autouse=True)
def _fresh_cache():
    trip_paid_with._cache.clear()
    yield
    trip_paid_with._cache.clear()


async def test_a_held_google_pay_payment_says_so():
    d = trip_paid_with.describe(HELD_GOOGLE_PAY)
    assert d["state"] == "held"
    assert d["wallet"] == "google_pay" and d["wallet_name"] == "Google Pay"
    assert d["label"] == "Google Pay · Mastercard ••0854"
    assert d["funding"] == "debit" and d["card_country"] == "US"
    assert d["amount_cents"] == 4520


async def test_a_typed_card_shows_the_card_alone_and_refunds_show():
    d = trip_paid_with.describe(PAID_TYPED_CARD)
    assert (d["state"], d["label"], d["wallet"], d["amount_cents"]) == ("paid", "Visa ••1425", None, 186)
    refunded = {**PAID_TYPED_CARD, "latest_charge": {**PAID_TYPED_CARD["latest_charge"],
                                                    "refunded": True, "amount_refunded": 186}}
    assert trip_paid_with.describe(refunded)["state"] == "refunded"
    part = {**PAID_TYPED_CARD, "latest_charge": {**PAID_TYPED_CARD["latest_charge"], "amount_refunded": 50}}
    assert trip_paid_with.describe(part)["state"] == "partially_refunded"
    assert trip_paid_with.describe({"status": "canceled", "amount": 4520})["state"] == "released"


async def test_apple_pay_with_nothing_charged_reads_the_attached_method():
    intent = {"status": "requires_payment_method", "amount": 1000, "latest_charge": None,
              "last_payment_error": {"code": "card_declined"},
              "payment_method": {"id": "pm_2", "card": {
                  "brand": "amex", "last4": "0005", "funding": "credit",
                  "wallet": {"type": "apple_pay"}}}}
    d = trip_paid_with.describe(intent)
    assert d["label"] == "Apple Pay · American Express ••0005"
    assert d["state"] == "failed"


async def test_without_a_stripe_key_nothing_is_asked():
    # The suite runs with an empty key: no network, no error, no answer.
    assert await trip_paid_with.paid_with("pi_anything") is None
    assert await trip_paid_with.paid_with(None) is None
    assert await trip_paid_with.paid_with("seti_not_a_payment") is None


async def test_stripe_is_asked_once_and_a_failure_is_an_empty_answer(monkeypatch):
    calls = []

    class _PI:
        @staticmethod
        def retrieve(pi_id, **kw):
            calls.append((pi_id, kw))
            if pi_id == "pi_down":
                raise RuntimeError("stripe is down")
            return HELD_GOOGLE_PAY

    class _Stripe:
        api_key = "sk_test_x"
        PaymentIntent = _PI

    monkeypatch.setattr(trip_paid_with, "_stripe", lambda: _Stripe)
    first = await trip_paid_with.paid_with("pi_held")
    again = await trip_paid_with.paid_with("pi_held")
    assert first == again and first["label"] == "Google Pay · Mastercard ••0854"
    assert [c[0] for c in calls] == ["pi_held"]
    assert calls[0][1]["expand"] == ["latest_charge", "payment_method"]
    assert await trip_paid_with.paid_with("pi_down") is None
    many = await trip_paid_with.paid_with_many(["pi_held", None, "pi_down", "pi_held"])
    assert set(many) == {"pi_held", "pi_down"} and many["pi_down"] is None


async def test_rider_payments_need_the_panel_session(client, test_rider):
    rider, _ = test_rider
    r = await client.get(f"/admin/users/{rider.id}/trip-payments", headers=_make_auth_headers())
    assert r.status_code in (401, 403)
    r = await client.get("/admin/users/99999999/trip-payments", headers=_dispatch_headers())
    assert r.status_code == 404


async def test_rider_page_lists_the_held_wallet_payment(client, db, test_rider, monkeypatch):
    rider, _ = test_rider
    held = _trip(rider.id, stripe_payment_intent_id="pi_held")
    free = _trip(rider.id, status="completed", payment_status="not_required")  # no payment in Stripe
    db.add_all([held, free])
    await db.commit()

    async def fake_many(ids, **kw):
        return {"pi_held": trip_paid_with.describe(HELD_GOOGLE_PAY)}

    monkeypatch.setattr(trip_paid_with, "paid_with_many", fake_many)
    r = await client.get(f"/admin/users/{rider.id}/trip-payments", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    rows = r.json()["payments"]
    assert [row["trip_id"] for row in rows] == [held.id]
    row = rows[0]
    assert row["paid_with"]["label"] == "Google Pay · Mastercard ••0854"
    assert row["paid_with"]["state"] == "held" and row["payment_status"] == "held"
    assert row["pickup_address"] == "3101 Collins Ave"


async def test_rider_page_still_opens_when_stripe_does_not_answer(client, db, test_rider, monkeypatch):
    rider, _ = test_rider
    db.add(_trip(rider.id, stripe_payment_intent_id="pi_held"))
    await db.commit()

    async def boom(ids, **kw):
        raise RuntimeError("stripe is down")

    monkeypatch.setattr(trip_paid_with, "paid_with_many", boom)
    r = await client.get(f"/admin/users/{rider.id}/trip-payments", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    assert r.json()["payments"][0]["paid_with"] is None


async def test_trip_page_says_what_the_ride_was_paid_with(client, db, test_rider, monkeypatch):
    rider, _ = test_rider
    t = _trip(rider.id, stripe_payment_intent_id="pi_held", funding_source="rider")
    db.add(t)
    await db.commit()

    async def fake_one(pi_id, **kw):
        assert pi_id == "pi_held"
        return trip_paid_with.describe(HELD_GOOGLE_PAY)

    monkeypatch.setattr(trip_paid_with, "paid_with", fake_one)
    body = (await client.get(f"/admin/trips/{t.id}/page", headers=_dispatch_headers())).json()
    assert body["paid_with"]["label"] == "Google Pay · Mastercard ••0854"

    async def boom(pi_id, **kw):
        raise RuntimeError("stripe is down")

    monkeypatch.setattr(trip_paid_with, "paid_with", boom)
    r = await client.get(f"/admin/trips/{t.id}/page", headers=_dispatch_headers())
    assert r.status_code == 200 and r.json()["paid_with"] is None


async def test_panel_draws_it_on_the_rider_page_and_the_trip_page():
    profile = (ASSETS / "user-profile-Cruise2026.js").read_text(encoding="utf-8")
    assert "/admin/users/${id}/trip-payments" in profile
    assert 'title:"Cómo pagó sus viajes"' in profile
    # Above the two old cards, only on a rider's Pagos tab; the hook reads
    # `tab`, so it must come after the tab state (a use before it is a crash).
    assert 'el(TripPaymentsCard,{rows:tripPays,onOpen:tid=>navigate(`/viajes/viaje/sql_${tid}`)}),old("pagos")' in profile
    assert profile.index("const[tab,setTab]=React.useState(") < profile.index(
        'const tripPays=useTripPayments(id,!isDriver&&tab==="pagos");')
    money = (ASSETS / "trip-page-money-Cruise2026.js").read_text(encoding="utf-8")
    assert '(page.paid_with&&page.paid_with.label)||page.card||' in money
