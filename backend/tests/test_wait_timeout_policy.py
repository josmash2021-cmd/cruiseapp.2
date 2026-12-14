"""No-show policy. 2026-11-16 (owner, like Lyft): the agent never cancels —
the driver decides after the free wait; the rider hears once that the free
wait is over. The per-tier minimums (and the old settlement routine) stay."""
from datetime import datetime, timedelta, timezone
from unittest.mock import patch

import pytest
from sqlalchemy import select

from tests.conftest import _make_auth_headers  # noqa: F401  (kept for parity)
from tests.test_cancellation_fee_split import _patch_hold_capture
from wait_timeout_agent import WaitTimeoutAgent, _warned_trips

pytestmark = pytest.mark.asyncio


class _SessionCM:
    """Wrap a test session as an async session-maker for the agent."""

    def __init__(self, session):
        self._s = session

    async def __aenter__(self):
        return self._s

    async def __aexit__(self, *args):
        return False


def _trip(db, rider, driver, *, vehicle_type="comfort", is_airport=False,
          arrived_minutes_ago, fare=25.50):
    from main import Trip

    trip = Trip(
        rider_id=rider.id,
        driver_id=driver.id,
        pickup_address="123 Test St",
        dropoff_address="456 Dest Ave",
        pickup_lat=25.7617,
        pickup_lng=-80.1918,
        dropoff_lat=25.7750,
        dropoff_lng=-80.2000,
        fare=fare,
        vehicle_type=vehicle_type,
        is_airport=is_airport,
        status="arrived",
        payment_status="held",
        stripe_payment_intent_id="pi_hold_policy_test",
        arrived_at=datetime.now(timezone.utc) - timedelta(minutes=arrived_minutes_ago),
        created_at=datetime.now(timezone.utc),
    )
    db.add(trip)
    return trip


class TestThresholds:
    def test_thresholds_by_tier(self, db, test_rider, test_driver):
        rider, _ = test_rider
        driver, _ = test_driver
        agent = WaitTimeoutAgent()

        class _T:
            is_airport = False
            vehicle_type = "comfort"

        t = _T()
        assert agent._get_auto_cancel_minutes(t) == 7
        t.vehicle_type = "sedan"
        assert agent._get_auto_cancel_minutes(t) == 7
        t.vehicle_type = "premium"
        assert agent._get_auto_cancel_minutes(t) == 10
        t.vehicle_type = "vip"
        assert agent._get_auto_cancel_minutes(t) == 15
        t.vehicle_type = "unknown-tier"
        assert agent._get_auto_cancel_minutes(t) == 7
        t.is_airport = True
        assert agent._get_auto_cancel_minutes(t) == 20

    def test_no_show_min_fee_by_tier(self, db, test_rider, test_driver):
        rider, _ = test_rider
        driver, _ = test_driver
        agent = WaitTimeoutAgent()

        class _T:
            is_airport = False
            vehicle_type = "comfort"

        t = _T()
        assert agent._get_no_show_min_fee(t) == 5.0
        t.vehicle_type = "premium"
        assert agent._get_no_show_min_fee(t) == 8.0
        t.vehicle_type = "vip"
        assert agent._get_no_show_min_fee(t) == 10.0
        t.vehicle_type = "unknown-tier"
        assert agent._get_no_show_min_fee(t) == 5.0
        t.is_airport = True
        assert agent._get_no_show_min_fee(t) == 10.0


async def test_min_fee_wins_over_small_accrual(db, test_rider, test_driver):
    """comfort waited 7 min → accrued (7-2)*0.40 = $2.00 < $5.00 floor → $5.00."""
    rider, _ = test_rider
    driver, _ = test_driver
    trip = _trip(db, rider, driver, vehicle_type="comfort", arrived_minutes_ago=7)
    db.add(trip)
    await db.commit()
    await db.refresh(trip)

    mock_retrieve, mock_capture = _patch_hold_capture()
    agent = WaitTimeoutAgent()
    with mock_retrieve, mock_capture:
        await agent._cancel_trip(db, trip, waited_minutes=7)
    await db.commit()
    await db.refresh(trip)

    assert trip.cancellation_fee == 5.00
    assert trip.driver_earnings == 4.50
    assert trip.platform_fee == 0.50


async def test_accrual_wins_over_min_fee(db, test_rider, test_driver):
    """vip waited 25 min → accrued (25-10)*1.00 = $15.00 > $10.00 floor → $15.00
    (VIP's free wait is 10 minutes, owner 2026-12-14)."""
    rider, _ = test_rider
    driver, _ = test_driver
    trip = _trip(db, rider, driver, vehicle_type="vip", arrived_minutes_ago=25)
    db.add(trip)
    await db.commit()
    await db.refresh(trip)

    mock_retrieve, mock_capture = _patch_hold_capture()
    agent = WaitTimeoutAgent()
    with mock_retrieve, mock_capture:
        await agent._cancel_trip(db, trip, waited_minutes=25)
    await db.commit()
    await db.refresh(trip)

    assert trip.cancellation_fee == 15.00
    assert trip.driver_earnings == 13.50
    assert trip.platform_fee == 1.50


def test_accrued_wait_counts_ten_free_minutes_on_vip():
    agent = WaitTimeoutAgent()

    class _T:
        is_airport = False
        vehicle_type = "vip"

    t = _T()
    assert agent._calculate_wait_fee(t, 10) == 0.0
    assert agent._calculate_wait_fee(t, 12) == 2.00
    t.vehicle_type = "black"
    assert agent._calculate_wait_fee(t, 12) == 2.00
    t.is_airport = True          # VIP at the airport: 10 free, $0.40/min
    assert agent._calculate_wait_fee(t, 12) == 0.80
    t.vehicle_type = "comfort"   # everyone else: 5 free
    assert agent._calculate_wait_fee(t, 12) == 2.80
    t.is_airport = False
    t.vehicle_type = "premium"
    assert agent._calculate_wait_fee(t, 12) == 4.20


def _capture(pushes):
    def _push(token, title, body, data=None, **kw):
        pushes.append((title, data, kw))
    return _push


async def test_free_wait_over_notice_fires_once_and_never_cancels(db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    rider.fcm_token = "test-rider-fcm-token"
    rider.locale = "en"
    trip = _trip(db, rider, driver, vehicle_type="comfort", arrived_minutes_ago=5.5)
    await db.commit()
    await db.refresh(trip)

    _warned_trips.clear()
    agent = WaitTimeoutAgent()
    agent._db_session_maker = lambda: _SessionCM(db)
    pushes = []
    with patch("services.fcm_service._send_fcm_push", side_effect=_capture(pushes)):
        await agent._scan()
        await agent._scan()
    notices = [p for p in pushes if (p[1] or {}).get("type") == "wait_timeout_warning"]
    assert len(notices) == 1
    title, _data, kw = notices[0]
    assert title == "Tu conductor te está esperando"
    assert kw["title_en"] == "Your driver is waiting" and kw["locale"] == "en"
    assert "cancelar" in kw.get("body_en", "") or "cancel" in kw.get("body_en", "")
    await db.refresh(trip)
    assert trip.status == "arrived"


async def test_long_wait_is_never_cancelled_by_the_agent(db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    early = _trip(db, rider, driver, vehicle_type="comfort", arrived_minutes_ago=3)
    late = _trip(db, rider, driver, vehicle_type="vip", is_airport=True, arrived_minutes_ago=90)
    await db.commit()
    await db.refresh(early)
    await db.refresh(late)

    _warned_trips.clear()
    agent = WaitTimeoutAgent()
    agent._db_session_maker = lambda: _SessionCM(db)
    pushes = []
    with patch("services.fcm_service._send_fcm_push", side_effect=_capture(pushes)):
        await agent._scan()
    await db.refresh(early)
    await db.refresh(late)
    assert early.status == "arrived" and late.status == "arrived"
    assert early.id not in _warned_trips          # still inside the free 5 min
    assert late.cancellation_fee in (None, 0)


@pytest.mark.parametrize("vehicle_type,is_airport", [
    ("vip", False), ("black", False), ("VIP", True),
])
async def test_vip_free_wait_notice_waits_ten_minutes(
        db, test_rider, test_driver, vehicle_type, is_airport):
    """Owner 2026-12-14: VIP gets 10 free minutes (a VIP airport trip too) —
    the rider is NOT told the free wait is over at 5:30, only past 10."""
    rider, _ = test_rider
    driver, _ = test_driver
    rider.fcm_token = "test-rider-fcm-token"
    rider.locale = "es"
    inside = _trip(db, rider, driver, vehicle_type=vehicle_type,
                   is_airport=is_airport, arrived_minutes_ago=5.5)
    past = _trip(db, rider, driver, vehicle_type=vehicle_type,
                 is_airport=is_airport, arrived_minutes_ago=10.5)
    await db.commit()
    await db.refresh(inside)
    await db.refresh(past)

    _warned_trips.clear()
    agent = WaitTimeoutAgent()
    agent._db_session_maker = lambda: _SessionCM(db)
    pushes = []
    with patch("services.fcm_service._send_fcm_push", side_effect=_capture(pushes)):
        await agent._scan()
    notices = [p for p in pushes if (p[1] or {}).get("type") == "wait_timeout_warning"]
    assert [n[1]["trip_id"] for n in notices] == [str(past.id)]
    assert inside.id not in _warned_trips
    _title, _data, kw = notices[0]
    assert "10 free minutes" in kw["body_en"]
    await db.refresh(inside)
    await db.refresh(past)
    assert inside.status == "arrived" and past.status == "arrived"


async def test_standard_free_wait_notice_still_fires_after_five(db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    rider.fcm_token = "test-rider-fcm-token"
    rider.locale = "en"
    for vt, airport in (("standard", False), ("premium", False), ("comfort", True)):
        _trip(db, rider, driver, vehicle_type=vt, is_airport=airport,
              arrived_minutes_ago=5.5)
    await db.commit()

    _warned_trips.clear()
    agent = WaitTimeoutAgent()
    agent._db_session_maker = lambda: _SessionCM(db)
    pushes = []
    with patch("services.fcm_service._send_fcm_push", side_effect=_capture(pushes)):
        await agent._scan()
    notices = [p for p in pushes if (p[1] or {}).get("type") == "wait_timeout_warning"]
    assert len(notices) == 3
    assert all("5 free minutes" in n[2]["body_en"] for n in notices)
