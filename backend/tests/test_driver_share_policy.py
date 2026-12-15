"""The driver's share of a new trip and the owner's approval of a VIP's
(owner 2026-12-14: "Quiero que el porcentaje de los viajes para los VIP sea
60% a 70%, pero yo debo de aprobarlo en el panel antes que salga mientras
entreno el sistema; y para las demás categorías será 70%; si sobrepasa los
$60 el viaje será 60% para el driver y 40% para la plataforma").

* Standard / Compact / Electric Pro / Premium: 70 %, 60 % when the price
  before promotions is strictly over $60.00 — stamped once at booking.
* A VIP a rider books waits (driver_share_rate NULL + AppConfig marker) and
  reaches NO driver: not the offer helper, the guardian pass, the boards,
  the claims, the reservation push, the scheduler, nor the panel's offers.
* The panel approves 60-70 % and the trip goes out like a new one.
* Legacy NULL rows (before the policy) keep their 60 %.
"""
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from unittest.mock import AsyncMock, MagicMock

import pytest
from sqlalchemy import select

import services.scheduled_broadcast as sb
from models.database import AppConfig, DispatchOffer, Trip, User, Vehicle
from services import driver_share_policy as policy
from services import vehicle_tiers
from tests.conftest import _make_auth_headers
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


def _headers(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


def _route(miles=5.0):
    async def route(_request):
        return {"distance_miles": miles, "duration_minutes": 20, "polyline": "",
                "routing_source": "test"}
    return route


async def _new_trip(db, rider_id, *, tier="vip", status="scheduled", fare_cents=12000,
                    promo_cents=None, minutes_out=180, lat=25.7617, lng=-80.1918):
    """A trip as a booking path makes it: built, stamped, committed."""
    now = datetime.now(timezone.utc)
    trip = Trip(
        rider_id=rider_id, pickup_address="100 Brickell Ave", dropoff_address="MIA",
        pickup_lat=lat, pickup_lng=lng, dropoff_lat=25.79, dropoff_lng=-80.29,
        fare=(promo_cents if promo_cents is not None else fare_cents) / 100.0,
        vehicle_type=tier, status=status,
        scheduled_at=now + timedelta(minutes=minutes_out) if status == "scheduled" else None,
        original_fare_cents=fare_cents, driver_fare_cents=fare_cents,
        rider_promo_total_cents=promo_cents if promo_cents is not None else fare_cents,
        platform_credit_cents=0, platform_credit_applied_cents=0,
        funding_source="rider",
    )
    db.add(trip)
    await policy.stamp_new_trip(db, trip, source="test")
    await db.commit()
    await db.refresh(trip)
    return trip


async def _vip_driver(db, email, *, lat=25.7617, lng=-80.1918, tier="vip", fcm="tok-vip"):
    import bcrypt as _bcrypt
    import jwt as _jwt
    u = User(first_name="Vic", last_name="Ip", email=email, phone=None,
             password_hash=_bcrypt.hashpw(b"x", _bcrypt.gensalt()).decode(),
             role="driver", status="active", is_online=True, is_verified=True,
             verification_status="approved", lat=lat, lng=lng, fcm_token=fcm,
             last_active_at=datetime.now(timezone.utc), created_at=datetime.now(timezone.utc))
    db.add(u)
    await db.commit()
    await db.refresh(u)
    db.add(Vehicle(user_id=u.id, make="Chevrolet", model="Suburban", year=2023,
                   plate=f"V{u.id}", vehicle_type=tier, is_active=True,
                   approval_status="approved"))
    await db.commit()
    token = _jwt.encode({"sub": str(u.id), "role": "driver", "type": "access"},
                        "test-jwt-secret", algorithm="HS256")
    return u, token


@pytest.fixture
def florida(monkeypatch):
    async def _state(lat, lng):
        return "FL"
    import routers.dispatch as disp
    monkeypatch.setattr(disp, "_state_for", _state)


@pytest.fixture
def released(monkeypatch):
    """approve() hands the release to a background task; record it instead
    (SQLite StaticPool: a task opening its own session mid-request can roll
    back the endpoint's work)."""
    calls = []

    async def _fake(trip_id):
        calls.append(trip_id)

    monkeypatch.setattr(policy, "release", _fake)
    return calls


# ── The policy numbers ──────────────────────────────────────────────────

@pytest.mark.parametrize("tier", ["standard", "compact", "electric_pro", "premium",
                                  "comfort", "sedan", "suv_xl"])
def test_every_non_vip_tier_is_70(tier):
    assert vehicle_tiers.policy_driver_share(tier, 2500) == 0.70


def test_exactly_60_dollars_is_still_70_and_one_cent_more_is_60():
    assert vehicle_tiers.policy_driver_share("standard", 6000) == 0.70
    assert vehicle_tiers.policy_driver_share("standard", 6001) == 0.60
    assert vehicle_tiers.policy_driver_share("premium", 25_000) == 0.60


@pytest.mark.parametrize("tier", ["vip", "black", "luxury"])
def test_vip_has_no_automatic_share(tier):
    assert vehicle_tiers.policy_driver_share(tier, 2500) is None
    assert vehicle_tiers.percent_range(tier) == (60, 70)
    assert vehicle_tiers.percent_range("standard") == (50, 100)


def test_the_numbers_are_one_named_constant_each():
    assert vehicle_tiers.POLICY_DRIVER_SHARE == 0.70
    assert vehicle_tiers.POLICY_HIGH_FARE_DRIVER_SHARE == 0.60
    assert vehicle_tiers.POLICY_HIGH_FARE_ABOVE_CENTS == 6000
    assert (vehicle_tiers.VIP_MIN_PERCENT, vehicle_tiers.VIP_MAX_PERCENT,
            vehicle_tiers.VIP_SUGGESTED_PERCENT) == (60, 70, 65)


# ── Stamped at booking ──────────────────────────────────────────────────

async def test_non_vip_booking_is_70(db, test_rider):
    rider, _ = test_rider
    trip = await _new_trip(db, rider.id, tier="standard", status="requested", fare_cents=2500)
    assert trip.driver_share_rate == 0.70
    assert vehicle_tiers.commission_for_trip(trip) == (0.3, 0.70)
    assert not policy.is_waiting_vip_approval(trip)


async def test_boundary_at_booking(db, test_rider):
    rider, _ = test_rider
    at = await _new_trip(db, rider.id, tier="standard", status="requested", fare_cents=6000)
    over = await _new_trip(db, rider.id, tier="premium", status="requested", fare_cents=6001)
    assert at.driver_share_rate == 0.70
    assert over.driver_share_rate == 0.60


async def test_a_promotion_does_not_change_the_basis(db, test_rider):
    """$65 with $10 off: the rider pays $55, the driver's % is taken from
    $65 — over $60, so 60 %; Cruise's credit is the $10 at that 60 %."""
    rider, _ = test_rider
    trip = await _new_trip(db, rider.id, tier="standard", status="requested",
                           fare_cents=6500, promo_cents=5500)
    assert trip.driver_share_rate == 0.60
    assert trip.platform_credit_cents == 600


async def test_the_share_is_decided_once(db, test_rider):
    """A later reprice moves the basis, never the snapshotted %."""
    rider, _ = test_rider
    trip = await _new_trip(db, rider.id, tier="standard", status="requested", fare_cents=5000)
    trip.driver_fare_cents = 9000
    await db.commit()
    await db.refresh(trip)
    assert vehicle_tiers.driver_share_for_trip(trip) == 0.70


async def test_app_booking_through_the_quote(client, db, test_rider, monkeypatch):
    rider, token = test_rider
    monkeypatch.setattr("services.rider_pricing.route_metrics", _route(5.0))
    monkeypatch.setattr("routers.dispatch._find_nearest_drivers", AsyncMock(return_value=[]))
    q = await client.post("/pricing/quote", json={"pickup_lat": 33.5, "pickup_lng": -86.8,
                                                   "dropoff_lat": 33.55, "dropoff_lng": -86.85},
                          headers=_headers(token))
    assert q.status_code == 200, q.text
    r = await client.post("/dispatch/request", headers=_headers(token), json={
        "rider_id": 0, "pickup_address": "A", "dropoff_address": "B",
        "pickup_lat": 33.5, "pickup_lng": -86.8, "dropoff_lat": 33.55, "dropoff_lng": -86.85,
        "vehicle_type": "standard", "fare": 1.0, "quote_id": q.json()["quote_id"]})
    assert r.status_code == 200, r.text
    trip = await _reload(Trip, r.json()["trip_id"])
    assert trip.driver_fare_cents <= 6000
    assert trip.driver_share_rate == 0.70


async def test_long_app_booking_is_60(client, db, test_rider, monkeypatch):
    rider, token = test_rider
    monkeypatch.setattr("services.rider_pricing.route_metrics", _route(80.0))
    monkeypatch.setattr("routers.dispatch._find_nearest_drivers", AsyncMock(return_value=[]))
    q = await client.post("/pricing/quote", json={"pickup_lat": 33.5, "pickup_lng": -86.8,
                                                   "dropoff_lat": 34.5, "dropoff_lng": -86.85},
                          headers=_headers(token))
    assert q.status_code == 200, q.text
    r = await client.post("/dispatch/request", headers=_headers(token), json={
        "rider_id": 0, "pickup_address": "A", "dropoff_address": "B",
        "pickup_lat": 33.5, "pickup_lng": -86.8, "dropoff_lat": 34.5, "dropoff_lng": -86.85,
        "vehicle_type": "standard", "fare": 1.0, "quote_id": q.json()["quote_id"]})
    assert r.status_code == 200, r.text
    trip = await _reload(Trip, r.json()["trip_id"])
    assert trip.driver_fare_cents > 6000
    assert trip.driver_share_rate == 0.60


async def test_vip_from_the_app_waits_and_is_not_dispatched(client, db, test_rider, monkeypatch):
    rider, token = test_rider
    monkeypatch.setattr("services.rider_pricing.route_metrics", _route(5.0))
    nearest = AsyncMock(return_value=[SimpleNamespace(id=1, lat=33.5, lng=-86.8)])
    monkeypatch.setattr("routers.dispatch._find_nearest_drivers", nearest)
    q = await client.post("/pricing/quote", json={"pickup_lat": 33.5, "pickup_lng": -86.8,
                                                   "dropoff_lat": 33.55, "dropoff_lng": -86.85},
                          headers=_headers(token))
    r = await client.post("/dispatch/request", headers=_headers(token), json={
        "rider_id": 0, "pickup_address": "A", "dropoff_address": "B",
        "pickup_lat": 33.5, "pickup_lng": -86.8, "dropoff_lat": 33.55, "dropoff_lng": -86.85,
        "vehicle_type": "vip", "fare": 1.0, "quote_id": q.json()["quote_id"]})
    assert r.status_code == 200, r.text
    assert r.json()["dispatched_to"] is None
    nearest.assert_not_awaited()
    trip = await _reload(Trip, r.json()["trip_id"])
    assert trip.driver_share_rate is None
    assert policy.is_waiting_vip_approval(trip)
    marker = (await db.execute(select(AppConfig).where(
        AppConfig.key == policy.pending_key(trip.id)))).scalar_one_or_none()
    assert marker is not None
    with pytest.raises(vehicle_tiers.SharePendingApproval):
        vehicle_tiers.commission_for_trip(trip)


# ── A waiting VIP reaches no driver ─────────────────────────────────────

async def test_the_offer_helper_refuses_it(db, test_rider):
    from routers.dispatch import _send_offer_to_driver
    rider, _ = test_rider
    driver, _ = await _vip_driver(db, "offer@test.com")
    trip = await _new_trip(db, rider.id, status="requested")
    with pytest.raises(policy.AwaitingVipApproval):
        await _send_offer_to_driver(db, trip, driver, "R", "", "")
    offers = (await db.execute(select(DispatchOffer).where(DispatchOffer.trip_id == trip.id))).scalars().all()
    assert offers == []


async def test_the_guardian_pass_skips_it(db, test_rider, monkeypatch):
    rider, _ = test_rider
    trip = await _new_trip(db, rider.id, status="requested")
    nearest = AsyncMock(return_value=[])
    monkeypatch.setattr("routers.dispatch._find_nearest_drivers", nearest)
    from guardian_agent import guardian_agent
    from models.database import SessionLocal
    await guardian_agent.unmatched_retry_agent.dispatch_pending_now(session_maker=SessionLocal)
    nearest.assert_not_awaited()
    assert (await db.execute(select(DispatchOffer).where(DispatchOffer.trip_id == trip.id))).first() is None


async def test_the_live_board_and_claim_refuse_it(client, db, test_rider):
    rider, _ = test_rider
    driver, token = await _vip_driver(db, "board@test.com")
    trip = await _new_trip(db, rider.id, status="requested")
    # Even with an offer row (the board only lists trips someone was rung for).
    db.add(DispatchOffer(trip_id=trip.id, driver_id=999999, status="expired"))
    await db.commit()
    res = await client.get(f"/dispatch/available?driver_id={driver.id}", headers=_headers(token))
    assert res.status_code == 200
    assert all(t["trip_id"] != trip.id for t in res.json())
    res = await client.post(f"/dispatch/claim?trip_id={trip.id}&driver_id={driver.id}",
                            headers=_headers(token))
    assert res.status_code in (403, 409)
    assert (await _reload(Trip, trip.id)).driver_id is None


async def test_accepting_a_stray_offer_and_the_accept_fallback_refuse_it(client, db, test_rider):
    rider, _ = test_rider
    driver, token = await _vip_driver(db, "accept@test.com")
    trip = await _new_trip(db, rider.id, status="requested")
    offer = DispatchOffer(trip_id=trip.id, driver_id=driver.id, status="pending")
    db.add(offer)
    await db.commit()
    await db.refresh(offer)
    res = await client.post(f"/dispatch/driver/accept?offer_id={offer.id}&driver_id={driver.id}",
                            headers=_headers(token))
    assert res.status_code == 409
    res = await client.post(f"/trips/{trip.id}/accept", json={"driver_id": driver.id},
                            headers=_headers(token))
    assert res.status_code in (403, 409)
    assert (await _reload(Trip, trip.id)).driver_id is None


async def test_the_reservation_board_and_claim_refuse_it(client, db, test_rider, florida):
    rider, _ = test_rider
    driver, token = await _vip_driver(db, "resv@test.com")
    waiting = await _new_trip(db, rider.id)
    res = await client.get("/scheduled-trips/available",
                           params={"lat": waiting.pickup_lat, "lng": waiting.pickup_lng},
                           headers=_headers(token))
    assert res.status_code == 200, res.text
    assert waiting.id not in [c["id"] for c in res.json()]
    res = await client.post(f"/scheduled-trips/{waiting.id}/claim", headers=_headers(token))
    assert res.status_code == 409
    assert (await _reload(Trip, waiting.id)).driver_id is None


async def test_the_new_reservation_push_skips_it(db, test_rider, florida, monkeypatch):
    rider, _ = test_rider
    sent = []

    async def _fcm(token=None, **kw):
        sent.append(token)

    monkeypatch.setattr(sb, "_send_fcm_push_async", _fcm)
    await _vip_driver(db, "push@test.com", fcm="tok-push")
    waiting = await _new_trip(db, rider.id)
    await sb.notify_new_scheduled_ride(waiting.id)
    assert sent == []


async def test_the_scheduler_does_not_offer_it(db, test_rider, florida, monkeypatch):
    import main
    rider, _ = test_rider
    await _vip_driver(db, "sched@test.com")
    waiting = await _new_trip(db, rider.id, minutes_out=45)
    from tests.test_reservation_confirm_offer import _one_scheduler_tick
    monkeypatch.setattr(main, "_dispatch_reserved_scheduled_rides", AsyncMock())
    await _one_scheduler_tick(monkeypatch)
    rows = (await db.execute(select(DispatchOffer).where(DispatchOffer.trip_id == waiting.id))).scalars().all()
    assert rows == []
    assert (await _reload(Trip, waiting.id)).status == "scheduled"


async def test_the_panel_cannot_offer_it_before_approving(client, db, test_rider):
    rider, _ = test_rider
    driver, _ = await _vip_driver(db, "panel@test.com")
    waiting = await _new_trip(db, rider.id)
    res = await client.post(f"/admin/trips/{waiting.id}/reassign", headers=_dispatch_headers(),
                            json={"mode": "driver", "driver_id": driver.id})
    assert res.status_code == 409
    assert "aprob" in res.json()["detail"].lower()
    res = await client.post(f"/admin/trips/{waiting.id}/accept", headers=_dispatch_headers(),
                            json={"driver_id": driver.id})
    assert res.status_code == 409
    res = await client.patch(f"/admin/trips/{waiting.id}", headers=_dispatch_headers(),
                             json={"driver_id": driver.id})
    assert res.status_code == 409
    assert (await _reload(Trip, waiting.id)).driver_id is None


async def test_raising_it_waits_for_the_approval_too(client, db, test_rider):
    rider, _ = test_rider
    waiting = await _new_trip(db, rider.id)
    res = await client.post(f"/admin/trips/{waiting.id}/boost", headers=_dispatch_headers(),
                            json={"amount": 5})
    assert res.status_code == 409


# ── The panel approves ──────────────────────────────────────────────────

async def test_the_page_says_it_waits(client, db, test_rider):
    rider, _ = test_rider
    waiting = await _new_trip(db, rider.id)
    res = await client.get(f"/admin/trips/{waiting.id}/page", headers=_dispatch_headers())
    assert res.status_code == 200, res.text
    money = res.json()["money"]
    assert money["vip_pending"] is True and money["vip"] is True
    assert money["share_range"] == [60, 70] and money["vip_suggested"] == 65
    assert money["driver_gets"] is None and money["driver_rate"] is None
    assert money["can_boost"] is False
    assert "aprobación" in money["share_lock"]


async def test_preview_writes_nothing(client, db, test_rider, released):
    rider, _ = test_rider
    waiting = await _new_trip(db, rider.id, fare_cents=12000)
    res = await client.post(f"/admin/trips/{waiting.id}/vip-approve", headers=_dispatch_headers(),
                            json={"percent": 65, "dry_run": True})
    assert res.status_code == 200, res.text
    assert res.json()["driver_gets"] == 78.0
    trip = await _reload(Trip, waiting.id)
    assert trip.driver_share_rate is None and policy.is_waiting_vip_approval(trip)
    assert released == []


@pytest.mark.parametrize("percent", [59, 71, 90])
async def test_approval_is_60_to_70(client, db, test_rider, released, percent):
    rider, _ = test_rider
    waiting = await _new_trip(db, rider.id)
    res = await client.post(f"/admin/trips/{waiting.id}/vip-approve", headers=_dispatch_headers(),
                            json={"percent": percent})
    assert res.status_code in (400, 422)
    assert policy.is_waiting_vip_approval(await _reload(Trip, waiting.id))
    assert released == []


async def test_approving_sets_the_share_and_releases_it(client, db, test_rider, released):
    from utils import security
    rider, _ = test_rider
    waiting = await _new_trip(db, rider.id, fare_cents=12000)
    res = await client.post(f"/admin/trips/{waiting.id}/vip-approve", headers=_dispatch_headers(),
                            json={"percent": 62})
    assert res.status_code == 200, res.text
    assert res.json()["approved"] is True and res.json()["driver_gets"] == 74.4
    trip = await _reload(Trip, waiting.id)
    assert trip.driver_share_rate == 0.62
    assert not policy.is_waiting_vip_approval(trip)
    assert vehicle_tiers.commission_for_trip(trip)[1] == 0.62
    marker = (await db.execute(select(AppConfig.key).where(
        AppConfig.key == policy.pending_key(trip.id)))).scalar_one_or_none()
    assert marker is None
    assert released == [trip.id]
    last = security._audit_chain[-1]
    assert last["event"] == "ADMIN_VIP_SHARE_APPROVED" and f"trip_id={trip.id}" in last["details"]
    # Twice is a 409: it no longer waits.
    again = await client.post(f"/admin/trips/{trip.id}/vip-approve", headers=_dispatch_headers(),
                              json={"percent": 65})
    assert again.status_code == 409


async def test_approval_rescales_the_promo_credit(db, test_rider, released):
    """A named-rider $10 off on a VIP: the credit was sized at the
    provisional 65 % while it waited; approving at 60 % makes it $6."""
    rider, _ = test_rider
    waiting = await _new_trip(db, rider.id, fare_cents=12000, promo_cents=11000)
    assert waiting.platform_credit_cents == 650
    await policy.approve(db, waiting.id, 60, actor="test")
    trip = await _reload(Trip, waiting.id)
    assert trip.platform_credit_cents == 600 and trip.driver_share_rate == 0.60


async def test_release_sends_the_new_reservation_push(db, test_rider, monkeypatch):
    rider, _ = test_rider
    calls = []

    async def _notify(trip_id, exclude_driver_id=None, only_other_tiers=False):
        calls.append(trip_id)

    monkeypatch.setattr(sb, "notify_new_scheduled_ride", _notify)
    waiting = await _new_trip(db, rider.id)
    from utils import helpers
    spawned = []
    monkeypatch.setattr(helpers, "_safe_create_task", lambda coro, name=None: (spawned.append(name), coro.close()))
    await policy.approve(db, waiting.id, 65, actor="test")
    assert spawned == [f"vip_share_release_{waiting.id}"]
    await policy.release(waiting.id)
    assert calls == [waiting.id]


async def test_release_of_a_ride_for_now_runs_the_dispatch(db, test_rider, monkeypatch):
    rider, _ = test_rider
    waiting = await _new_trip(db, rider.id, status="requested")
    from utils import helpers
    monkeypatch.setattr(helpers, "_safe_create_task", lambda coro, name=None: coro.close())
    await policy.approve(db, waiting.id, 70, actor="test")
    from guardian_agent import guardian_agent
    run = AsyncMock()
    monkeypatch.setattr(guardian_agent.unmatched_retry_agent, "dispatch_pending_now", run)
    await policy.release(waiting.id)
    run.assert_awaited_once()


async def test_after_approval_it_is_on_the_board_and_claimable(client, db, test_rider, florida, released):
    rider, _ = test_rider
    driver, token = await _vip_driver(db, "after@test.com")
    waiting = await _new_trip(db, rider.id)
    await policy.approve(db, waiting.id, 65, actor="test")
    res = await client.get("/scheduled-trips/available",
                           params={"lat": waiting.pickup_lat, "lng": waiting.pickup_lng},
                           headers=_headers(token))
    assert waiting.id in [c["id"] for c in res.json()]
    card = next(c for c in res.json() if c["id"] == waiting.id)
    assert card["fare"] == 78.0
    res = await client.post(f"/scheduled-trips/{waiting.id}/claim", headers=_headers(token))
    assert res.status_code == 200, res.text


async def test_the_pulse_counts_them_as_one_notice(client, db, test_rider):
    rider, _ = test_rider
    for _ in range(3):
        await _new_trip(db, rider.id, minutes_out=60 * 24 * 5)   # days ahead too
    res = await client.get("/admin/panel/pulse", headers=_dispatch_headers())
    assert res.status_code == 200, res.text
    vip = res.json()["vip_approval"]
    assert vip["n"] == 3 and vip["first"]["trip_id"]
    assert res.json()["unassigned"]["n"] == 0


def test_the_phone_push_groups_them():
    from services import panel_push
    now = datetime.now(timezone.utc)
    pulse = {"support": {"n": 0}, "unassigned": {"n": 0},
             "vip_approval": {"n": 0, "oldest": None, "first": None}}
    st = {}
    assert panel_push.decide(st, pulse, 0, now) == []
    pulse["vip_approval"] = {"n": 2, "oldest": now.isoformat(),
                             "first": {"trip_id": 9, "label": "A → B"}}
    [p] = panel_push.decide(st, pulse, 100, now)
    assert p["tag"] == "cruise-vip-approval" and "2 VIP" in p["body"]


async def test_the_lists_flag_it(client, db, test_rider):
    rider, _ = test_rider
    waiting = await _new_trip(db, rider.id)
    res = await client.get("/admin/trips/board?tab=reservas", headers=_dispatch_headers())
    row = next(r for r in res.json()["rows"] if r["id"] == waiting.id)
    assert row["vip_pending"] is True
    res = await client.get("/admin/reservations/board?tab=proximas", headers=_dispatch_headers())
    assert res.status_code == 200, res.text
    rows = [r for g in res.json().get("groups", []) for r in g.get("rows", [])] or res.json().get("rows", [])
    row = next(r for r in rows if r["id"] == waiting.id)
    assert row["vip_pending"] is True and row["pill"]["text"] == "Por aprobar"
    assert row["can_offer"] is False


# ── The panel's own VIP counts as approved ──────────────────────────────

async def test_a_vip_made_in_the_panel_never_waits(client, db, test_rider, monkeypatch, quiet_dispatch):
    rider, _ = test_rider
    await _payable_rider(db, rider)
    _patch_route(monkeypatch)
    _patch_stripe(monkeypatch)
    res = await _create_trip(client, rider, vehicle_type="vip", driver_share_percent=68)
    assert res.status_code == 200, res.text
    trip = await _reload(Trip, res.json()["id"])
    assert trip.driver_share_rate == 0.68 and not policy.is_waiting_vip_approval(trip)
    res = await _create_trip(client, rider, vehicle_type="vip")
    assert res.status_code == 200, res.text
    assert (await _reload(Trip, res.json()["id"])).driver_share_rate == 0.65


@pytest.mark.parametrize("percent", [55, 75])
async def test_the_panel_keeps_a_vip_inside_60_70(client, db, test_rider, monkeypatch, quiet_dispatch, percent):
    rider, _ = test_rider
    await _payable_rider(db, rider)
    _patch_route(monkeypatch)
    _patch_stripe(monkeypatch)
    res = await _create_trip(client, rider, vehicle_type="vip", driver_share_percent=percent)
    assert res.status_code == 422


async def test_the_panel_default_is_the_policy(client, db, test_rider, monkeypatch, quiet_dispatch):
    rider, _ = test_rider
    await _payable_rider(db, rider)
    _patch_route(monkeypatch)
    _patch_stripe(monkeypatch)
    res = await _create_trip(client, rider)
    trip = await _reload(Trip, res.json()["id"])
    assert trip.driver_share_rate == 0.70
    res = await _create_trip(client, rider, custom_fare=75.0)
    assert (await _reload(Trip, res.json()["id"])).driver_share_rate == 0.60
    res = await _create_trip(client, rider, custom_fare=40.0, driver_share_percent=85)
    assert (await _reload(Trip, res.json()["id"])).driver_share_rate == 0.85


async def test_the_quote_tells_the_form_the_policy(client, db, test_rider, monkeypatch):
    rider, _ = test_rider
    await _payable_rider(db, rider)
    _patch_route(monkeypatch)
    res = await client.post("/admin/trips/quote", headers=_dispatch_headers(), json={
        "rider_id": rider.id, "pickup_address": "100 Main St", "dropoff_address": "200 Oak Ave",
        "vehicle_type": "standard", "pickup_lat": 33.5, "pickup_lng": -86.8,
        "dropoff_lat": 33.55, "dropoff_lng": -86.85})
    assert res.status_code == 200, res.text
    body = res.json()
    assert body["share_policy"] == {"standard_percent": 70, "high_fare_percent": 60,
                                    "high_fare_above_cents": 6000, "vip_min_percent": 60,
                                    "vip_max_percent": 70, "vip_suggested_percent": 65}
    assert body["driver_estimate_cents"] == round(body["driver_fare_cents"] * 0.70)


# ── «Cambiar %» keeps a VIP in 60-70 ────────────────────────────────────

async def test_cambiar_pct_on_a_vip_is_60_to_70(client, db, test_rider, monkeypatch, quiet_dispatch):
    rider, _ = test_rider
    await _payable_rider(db, rider)
    _patch_route(monkeypatch)
    _patch_stripe(monkeypatch)
    res = await _create_trip(client, rider, vehicle_type="vip", driver_share_percent=65)
    trip_id = res.json()["id"]
    for bad in (59, 75, 90):
        r = await client.post(f"/admin/trips/{trip_id}/driver-share", headers=_dispatch_headers(),
                              json={"percent": bad})
        assert r.status_code == 400, (bad, r.text)
    r = await client.post(f"/admin/trips/{trip_id}/driver-share", headers=_dispatch_headers(),
                          json={"percent": 70})
    assert r.status_code == 200, r.text
    assert (await _reload(Trip, trip_id)).driver_share_rate == 0.70


async def test_cambiar_pct_on_a_waiting_vip_says_approve_first(client, db, test_rider):
    rider, _ = test_rider
    waiting = await _new_trip(db, rider.id)
    r = await client.post(f"/admin/trips/{waiting.id}/driver-share", headers=_dispatch_headers(),
                          json={"percent": 65})
    assert r.status_code == 409
    assert policy.is_waiting_vip_approval(await _reload(Trip, waiting.id))


async def test_cambiar_pct_elsewhere_stays_50_to_100(client, db, test_rider, monkeypatch, quiet_dispatch):
    rider, _ = test_rider
    await _payable_rider(db, rider)
    _patch_route(monkeypatch)
    _patch_stripe(monkeypatch)
    res = await _create_trip(client, rider)
    r = await client.post(f"/admin/trips/{res.json()['id']}/driver-share",
                          headers=_dispatch_headers(), json={"percent": 100})
    assert r.status_code == 200, r.text


# ── Legacy rows ─────────────────────────────────────────────────────────

def test_a_pre_policy_null_row_still_reads_60():
    old = SimpleNamespace(id=42, driver_share_rate=None,
                          created_at=datetime(2026, 10, 1, tzinfo=timezone.utc))
    assert vehicle_tiers.commission_for_trip(old) == (0.4, 0.60)
    assert not vehicle_tiers.share_pending(old)
    no_date = SimpleNamespace(id=43, driver_share_rate=None)
    assert vehicle_tiers.commission_for_trip(no_date) == (0.4, 0.60)


async def test_a_pre_policy_null_row_in_the_database(db, test_rider):
    rider, _ = test_rider
    trip = Trip(rider_id=rider.id, pickup_address="A", dropoff_address="B", fare=10.0,
                pickup_lat=25.0, pickup_lng=-80.0, dropoff_lat=25.1, dropoff_lng=-80.1,
                vehicle_type="vip", status="completed",
                created_at=datetime(2026, 9, 1, tzinfo=timezone.utc))
    db.add(trip)
    await db.commit()
    trip.driver_share_rate = None
    await db.commit()
    await db.refresh(trip)
    assert trip.driver_share_rate is None
    assert not policy.is_waiting_vip_approval(trip)
    assert vehicle_tiers.driver_share_for_trip(trip) == 0.60


def test_existing_snapshots_are_kept():
    """A trip made before today keeps its 90 %: nothing rewrites rows."""
    t = SimpleNamespace(id=7, driver_share_rate=0.90, vehicle_type="standard",
                        created_at=datetime(2026, 12, 1, tzinfo=timezone.utc))
    assert vehicle_tiers.driver_share_for_trip(t) == 0.90


# ── The panel's chunks ──────────────────────────────────────────────────

def test_panel_chunks_carry_the_approval():
    from pathlib import Path
    assets = Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets"
    from tests.panel_chunks import trip_page_files, trip_page_text
    page = trip_page_text()
    assert "guard-pin vip_share_approval" in page
    assert "/vip-approve`" in page and "dry_run:true" in page
    for text in ("Este VIP espera tu aprobación", "el conductor no lo ve todavía",
                 "El conductor recibe", "Aprobar y enviar"):
        assert text in page, text
    assert "m.vip_pending&&!cancelled?el(VipApprove" in page
    assert "min:rng[0],max:rng[1]" in page
    board = (assets / "trips-board-Cruise2026.js").read_text(encoding="utf-8")
    assert "guard-pin vip_share_approval" in board and '"Por aprobar"' in board and "r.vip_pending" in board
    resv = (assets / "reservations-Cruise2026.js").read_text(encoding="utf-8")
    assert "guard-pin vip_share_approval" in resv and '"Por aprobar"' in resv and "r.vip_pending" in resv
    pulse = (assets / "panel-pulse-Cruise2026.js").read_text(encoding="utf-8")
    assert "guard-pin vip_share_approval" in pulse and "d.vip_approval" in pulse
    assert '["vip",vipOf(d)]' in pulse
    new = (assets / "new-trip-Cruise2026.js").read_text(encoding="utf-8")
    assert "guard-pin vip_share_policy" in new and "share_policy" in new
    assert 'if(typeof i.driverPct==="number")body.driver_share_percent=i.driverPct;' in new
