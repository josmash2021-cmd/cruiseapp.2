"""The owner's test rider (2026-12-10, "otra cuenta igual que la de apple
review"): the fictitious 0123456789 logs in without a real code — in the
app (with or without the digits in _reviewDigits) and on the web. Rider
role only; its id lives in TEST_MODE_RIDER_IDS so its trips are free."""

import pytest
from httpx import AsyncClient
from sqlalchemy import select

from routers import payments
from routers.auth import TEST_RIDER_PHONE
from tests.conftest import _make_auth_headers
from tests.test_web_otp_role_flow import _seed_user, _web_noop

pytestmark = pytest.mark.asyncio


async def test_test_rider_logs_in_without_code(client: AsyncClient, db):
    first = await client.post(
        "/auth/phone-login",
        json={"phone": "0123456789", "code": "", "role": "rider"},
        headers=_make_auth_headers(),
    )
    assert first.status_code == 200, first.text
    data = first.json()
    assert data["is_new_user"] is False
    assert data["user"]["role"] == "rider"
    assert data["user"]["phone"] == TEST_RIDER_PHONE

    # Old builds send the E.164 form plus whatever the code screen got.
    again = await client.post(
        "/auth/phone-login",
        json={"phone": TEST_RIDER_PHONE, "code": "000000", "role": "rider"},
        headers=_make_auth_headers(),
    )
    assert again.status_code == 200, again.text
    assert again.json()["user"]["id"] == data["user"]["id"]

    from main import User
    user = (await db.execute(select(User).where(User.id == data["user"]["id"]))).scalar_one()
    assert user.first_name == "Test" and user.phone_verified is True


async def test_send_otp_sends_nothing_for_the_test_rider(client: AsyncClient, db):
    r = await client.post(
        "/auth/send-otp", json={"phone": "0123456789"}, headers=_make_auth_headers())
    assert r.status_code == 200, r.text
    assert r.json() == {"ok": True, "method": "review"}

    from models.database import OTPCode
    rows = (await db.execute(
        select(OTPCode).where(OTPCode.identifier == TEST_RIDER_PHONE))).scalars().all()
    assert rows == []


async def test_test_rider_is_never_a_driver(client: AsyncClient, db):
    resp = await client.post(
        "/auth/phone-login",
        json={"phone": "0123456789", "code": "123456", "role": "driver"},
        headers=_make_auth_headers(),
    )
    assert resp.status_code == 401

    from main import User
    r = await db.execute(select(User).where(User.phone == TEST_RIDER_PHONE))
    assert r.scalars().first() is None


async def test_test_rider_on_the_web(client: AsyncClient, db, monkeypatch):
    sent = []
    monkeypatch.setattr(payments, "_send_sms", lambda to, msg: sent.append(to) or True)
    monkeypatch.setattr(payments, "TWILIO_SERVICE_SID", "")
    _web_noop(monkeypatch)
    await _seed_user(db, role="rider", phone=TEST_RIDER_PHONE, first_name="Test")

    r = await client.post("/auth/web/send-otp", json={"identifier": "0123456789"})
    assert r.status_code == 200, r.text
    assert sent == []
    assert r.json().get("no_code") is True, "the page skips the code screen"
    v = await client.post("/auth/web/verify-otp", json={"identifier": "0123456789", "code": "482913"})
    token = v.json().get("otp_token")
    assert token, v.text
    login = await client.post("/auth/web/otp-login", json={
        "identifier": "0123456789", "otp_token": token, "role": "rider"})
    assert login.status_code == 200, login.text


async def test_a_real_number_still_gets_the_code_screen(client: AsyncClient, db, monkeypatch):
    monkeypatch.setattr(payments, "_send_sms", lambda to, msg: True)
    monkeypatch.setattr(payments, "TWILIO_SERVICE_SID", "")
    _web_noop(monkeypatch)

    r = await client.post("/auth/web/send-otp", json={"identifier": "2055550143"})

    assert r.status_code == 200, r.text
    assert "no_code" not in r.json()


async def test_user_payload_flags_test_mode_only_for_tester_riders(client: AsyncClient, db, monkeypatch):
    """The app shows "Test Mode" as a payment only when the server says so."""
    login = await client.post(
        "/auth/phone-login",
        json={"phone": "0123456789", "code": "", "role": "rider"},
        headers=_make_auth_headers(),
    )
    user = login.json()["user"]
    assert user["test_mode"] is False, "not in TEST_MODE_RIDER_IDS yet"

    monkeypatch.setenv("TEST_MODE_RIDER_IDS", f"51, {user['id']}")
    again = await client.post(
        "/auth/phone-login",
        json={"phone": "0123456789", "code": "", "role": "rider"},
        headers=_make_auth_headers(),
    )
    assert again.json()["user"]["test_mode"] is True

    from utils.helpers import _user_dict
    from main import User
    driver = User(id=user["id"], role="driver", first_name="D", last_name="X")
    assert _user_dict(driver)["test_mode"] is False, "riders only"
