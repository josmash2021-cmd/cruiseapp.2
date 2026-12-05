"""The website's reservation time (2026-12-05, Evelin): the widget sends the
pickup's wall clock without a zone; it was read as UTC, 9:15 AM in Alabama
became 3:15 AM (already past), the reservation counted as a ride for now and
the reservations-only lock refused it after the page had placed its hold."""
from datetime import datetime, timedelta
from types import SimpleNamespace
from zoneinfo import ZoneInfo

import pytest

from models.database import AppConfig

pytestmark = pytest.mark.asyncio

BHM = {"pickup": {"address": "2000 Goldwire Trace, Birmingham, AL", "lat": 33.5047, "lng": -86.8869},
       "dropoff": {"address": "521 85th St S, Birmingham, AL", "lat": 33.5631, "lng": -86.7425},
       "vehicle_type": "comfort", "amount_cents": 2550}


def _web(monkeypatch, cancelled):
    from routers import payments
    monkeypatch.setattr(payments, "_verify_web_origin", lambda request: None)
    monkeypatch.setattr(payments, "_web_key_check", lambda request: None)
    monkeypatch.setattr(payments, "_check_web_rate_limit", lambda ip: False)
    monkeypatch.setattr(payments, "_HAS_STRIPE", True)
    import time as _t
    monkeypatch.setattr(payments, "_stripe_mod", SimpleNamespace(PaymentIntent=SimpleNamespace(
        retrieve=lambda pi: SimpleNamespace(id=pi, status="requires_capture", created=int(_t.time()),
                                            amount=2550),
        cancel=lambda pi: cancelled.append(pi))))


async def _paused(db):
    db.add(AppConfig(key="instant_rides_paused", value="1"))
    await db.commit()


def _wall(dt):
    return {"scheduled_date": dt.strftime("%Y-%m-%d"), "scheduled_time": dt.strftime("%H:%M")}


async def test_a_ride_for_now_is_refused_and_its_hold_released(client, db, monkeypatch):
    cancelled = []
    _web(monkeypatch, cancelled)
    await _paused(db)
    now_local = datetime.now(ZoneInfo("America/Chicago"))
    r = await client.post("/bookings/web/create",
                          json={**BHM, **_wall(now_local), "payment_intent_id": "pi_test_hold"})
    assert r.status_code == 409, r.text
    assert cancelled == ["pi_test_hold"], "the page's hold goes back to the rider"


async def test_the_widget_time_is_the_pickups_clock_not_utc(client, db, monkeypatch):
    cancelled = []
    _web(monkeypatch, cancelled)
    await _paused(db)
    later_local = datetime.now(ZoneInfo("America/Chicago")) + timedelta(hours=2)
    r = await client.post("/bookings/web/create", json={**BHM, **_wall(later_local)})
    assert r.status_code != 409, "2 hours ahead in Birmingham is a reservation, not a ride for now"
    assert cancelled == []


def test_website_accounts_get_their_panel_record(monkeypatch):
    """Google/Apple sign-up on the website never wrote the panel record
    (Firestore clients/sql_N): "solo existe en el servidor", no approve."""
    import config
    from services import web_account_mirror
    calls = []
    fake = SimpleNamespace(sync_client=lambda **kw: calls.append(kw), sync_driver=lambda **kw: None)
    monkeypatch.setattr(config, "_HAS_FIRESTORE", True, raising=False)
    monkeypatch.setattr(config, "firestore_sync", fake, raising=False)
    user = SimpleNamespace(id=619, role="rider", first_name="Evelin", last_name="X", phone=None,
                           email="e@x.com", photo_url=None, created_at=None, password_hash="h",
                           is_verified=False, status="active", verification_status="pending")
    web_account_mirror.mirror_account(user)
    assert calls and calls[0]["user_id"] == 619
    assert calls[0]["verification_status"] == "pending", "the real status, never a blind 'none'"
    src = (__import__("pathlib").Path(__file__).resolve().parents[1] / "routers" / "payments.py").read_text(encoding="utf-8")
    social = src[src.index('logging.info("[WebAuth] Social %s register'):][:10]
    assert "mirror_account(user)" in src[:src.index('logging.info("[WebAuth] Social %s register')][-900:]



async def test_a_hold_with_another_amount_is_not_released(client, db, monkeypatch):
    """The id comes from the request: a code read off someone's screen must
    not release that rider's hold — the amount has to match the page's."""
    cancelled = []
    _web(monkeypatch, cancelled)
    await _paused(db)
    now_local = datetime.now(ZoneInfo("America/Chicago"))
    r = await client.post("/bookings/web/create",
                          json={**BHM, **_wall(now_local), "amount_cents": 999,
                                "payment_intent_id": "pi_someone_else"})
    assert r.status_code in (400, 409), r.text
    assert cancelled == []


async def test_any_failure_after_the_hold_releases_it(client, db, monkeypatch):
    """Not only the reservations-only refusal: a missing address too."""
    cancelled = []
    _web(monkeypatch, cancelled)
    later_local = datetime.now(ZoneInfo("America/Chicago")) + timedelta(hours=2)
    body = {**BHM, **_wall(later_local), "payment_intent_id": "pi_test_hold2"}
    body["pickup"] = {**BHM["pickup"], "address": ""}
    r = await client.post("/bookings/web/create", json=body)
    assert r.status_code == 400, r.text
    assert cancelled == ["pi_test_hold2"]



async def test_todays_page_ride_now_is_a_ride_now(client, db, monkeypatch):
    """book.html sends scheduled_at: null for a ride now but still fills a
    date/time 30-44 min ahead — that must not become a silent reservation."""
    cancelled = []
    _web(monkeypatch, cancelled)
    await _paused(db)
    later_local = datetime.now(ZoneInfo("America/Chicago")) + timedelta(hours=2)
    r = await client.post("/bookings/web/create", json={**BHM, **_wall(later_local), "scheduled_at": None})
    assert r.status_code == 409, "a ride now while reservations only is on"



async def test_nearby_driver_tells_the_page_rides_now_are_paused(client, db, monkeypatch):
    cancelled = []
    _web(monkeypatch, cancelled)
    await _paused(db)
    r = await client.post("/bookings/web/nearby-driver", json={"lat": 33.5, "lng": -86.8})
    assert r.status_code == 200 and r.json()["reservations_only"] is True
