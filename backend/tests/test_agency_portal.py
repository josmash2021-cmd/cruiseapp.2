"""Cruise in Ride Partners (owner 2026-12-22): an agency logs in with its own
login, books reservations only (≥ 1 h), sees ONLY its trips, every trip is a
"Paga Cruise" ride billed to the agency, VIP waits for the owner, chat with
Cruise is a person (never the robot) and shows in the panel inbox."""
from datetime import datetime, timedelta, timezone
from unittest.mock import AsyncMock

import pytest
from sqlalchemy import select

from models.database import AgencyAudit, AgencyTrip, AppConfig, SupportChat, Trip
from tests.test_dispatch_trip_booking import _dispatch_headers, _patch_route

pytestmark = pytest.mark.asyncio

W = {"X-Partners": "1"}


@pytest.fixture(autouse=True)
def _plain_http_cookie(monkeypatch):
    # The test client speaks http://test: a Secure cookie would never come back.
    monkeypatch.setattr("routers.dispatch._panel_cookie_secure", lambda _r: False)
PICK = {"address": "Brickell City Centre, 701 S Miami Ave", "lat": 25.7670, "lng": -80.1930}
DROP = {"address": "Fontainebleau Miami Beach", "lat": 25.8180, "lng": -80.1220}


def _when(minutes=120):
    return (datetime.now(timezone.utc) + timedelta(minutes=minutes)).isoformat()


async def _agency(client, name="Vega Smooth Transfers", username="vegasmooth", role="admin"):
    a = await client.post("/admin/agencies", json={"name": name, "city": "Miami", "state": "FL",
                                                  "credit_limit_cents": 200000},
                          headers=_dispatch_headers())
    assert a.status_code == 200, a.text
    u = await client.post(f"/admin/agencies/{a.json()['id']}/users",
                          json={"name": "Laura V.", "username": username, "role": role},
                          headers=_dispatch_headers())
    assert u.status_code == 200, u.text
    token = u.json()["setup_url"].split("#setup=", 1)[1]
    s = await client.post("/agency/auth/setup", json={"token": token, "password": "una-clave-larga"})
    assert s.status_code == 200, s.text
    return a.json(), s


async def _book(client, monkeypatch, **over):
    _patch_route(monkeypatch)
    q = await client.post("/agency/quote", json={"pickup": PICK, "dropoff": DROP,
                                                 "scheduled_at": over.get("scheduled_at", _when())},
                          headers=W)
    assert q.status_code == 200, q.text
    body = {"quote_id": q.json()["quote_id"], "tier": "standard", "pickup": PICK, "dropoff": DROP,
            "scheduled_at": over.pop("scheduled_at", _when()),
            "passenger": {"name": "Andrea Martínez", "phone": "(305) 555-4410"},
            "note": "Dos maletas", "flight": "AA 1234"}
    body.update(over)
    return q, await client.post("/agency/trips", json=body, headers=W)


async def test_owner_creates_agency_and_setup_link_logs_in(client, db):
    agency, s = await _agency(client)
    assert s.json()["agency"]["name"] == "Vega Smooth Transfers"
    assert "cruise_partner=" in s.headers.get("set-cookie", "")
    assert "httponly" in s.headers["set-cookie"].lower()
    me = await client.get("/agency/me")
    assert me.status_code == 200 and me.json()["user"]["username"] == "vegasmooth"
    # The link is one-time.
    rows = (await db.execute(select(AppConfig).where(AppConfig.key.like("agency_setup:%")))).scalars().all()
    assert rows == []


async def test_login_wrong_password_and_logout(client):
    await _agency(client)
    await client.post("/agency/auth/logout", headers=W)
    client.cookies.clear()
    assert (await client.get("/agency/me")).status_code == 401
    bad = await client.post("/agency/auth/login", json={"login": "vegasmooth", "password": "nope-nope-nope"})
    assert bad.status_code == 401
    ok = await client.post("/agency/auth/login", json={"login": "VegaSmooth", "password": "una-clave-larga"})
    assert ok.status_code == 200, ok.text


async def test_a_write_without_the_partners_header_is_refused(client):
    await _agency(client)
    r = await client.post("/agency/quote", json={"pickup": PICK, "dropoff": DROP, "scheduled_at": _when()})
    assert r.status_code == 403


async def test_the_dispatch_panel_token_is_not_an_agency_session(client):
    r = await client.get("/agency/me", headers=_dispatch_headers())
    assert r.status_code == 401


async def test_quote_offers_electric_pro_disabled_and_one_hour_minimum(client, monkeypatch):
    await _agency(client)
    _patch_route(monkeypatch)
    q = await client.post("/agency/quote", json={"pickup": PICK, "dropoff": DROP,
                                                 "scheduled_at": _when(30)}, headers=W)
    assert q.status_code == 400 and "1 hora" in q.json()["detail"]
    q = await client.post("/agency/quote", json={"pickup": PICK, "dropoff": DROP,
                                                 "scheduled_at": _when()}, headers=W)
    tiers = {t["tier"]: t for t in q.json()["tiers"]}
    assert tiers["electric_pro"]["available"] is False
    assert tiers["standard"]["available"] is True and tiers["standard"]["price_cents"] > 0


async def test_booking_is_a_cruise_paid_reservation_billed_to_the_agency(client, db, monkeypatch):
    monkeypatch.setattr("services.scheduled_broadcast.notify_new_scheduled_ride", AsyncMock())
    agency, _ = await _agency(client)
    q, r = await _book(client, monkeypatch)
    assert r.status_code == 200, r.text
    trip_out = r.json()["trip"]
    trip = await db.get(Trip, trip_out["id"])
    await db.refresh(trip)
    assert trip.status == "scheduled"
    assert trip.funding_source == "dispatch_courtesy" and trip.fare == 0.0
    assert trip.guest_first_name == "Andrea" and trip.guest_phone == "+13055554410"
    assert "Flight: AA 1234" in (trip.notes or "")
    at = await db.get(AgencyTrip, trip.id)
    std = next(t for t in q.json()["tiers"] if t["tier"] == "standard")
    assert at.price_cents == std["price_cents"] == trip.original_fare_cents
    assert trip_out["pickup_code"] and trip_out["passenger"]["name"] == "Andrea Martínez"
    # Electric Pro cannot be booked.
    _, r2 = await _book(client, monkeypatch, tier="electric_pro")
    assert r2.status_code == 400


async def test_an_agency_never_sees_another_agencys_trip(client, db, monkeypatch):
    monkeypatch.setattr("services.scheduled_broadcast.notify_new_scheduled_ride", AsyncMock())
    await _agency(client)
    _, r = await _book(client, monkeypatch)
    tid = r.json()["trip"]["id"]
    client.cookies.clear()
    await _agency(client, name="Otra Agencia", username="otra")
    assert (await client.get(f"/agency/trips/{tid}")).status_code == 404
    assert (await client.get(f"/agency/trips/{tid}/live")).status_code == 404
    assert (await client.post(f"/agency/trips/{tid}/cancel", headers=W)).status_code == 404
    assert (await client.get("/agency/trips")).json()["trips"] == []


async def test_vip_waits_for_the_owner(client, db, monkeypatch):
    sent = AsyncMock()
    monkeypatch.setattr("services.scheduled_broadcast.notify_new_scheduled_ride", sent)
    await _agency(client)
    _, r = await _book(client, monkeypatch, tier="vip")
    assert r.status_code == 200, r.text
    trip = await db.get(Trip, r.json()["trip"]["id"])
    await db.refresh(trip)
    assert trip.driver_share_rate is None and r.json()["trip"]["vip_pending"] is True
    sent.assert_not_called()


async def test_cancel_is_free_before_a_driver_and_share_link_lives_past_the_pickup(client, db, monkeypatch):
    monkeypatch.setattr("services.scheduled_broadcast.notify_new_scheduled_ride", AsyncMock())
    await _agency(client)
    when = _when(60 * 48)
    _, r = await _book(client, monkeypatch, scheduled_at=when)
    tid = r.json()["trip"]["id"]
    sh = await client.post(f"/agency/trips/{tid}/share", json={"send_sms": False}, headers=W)
    assert sh.status_code == 200 and sh.json()["path"].startswith("/track/")
    exp = datetime.fromisoformat(sh.json()["expires_at"])
    assert exp > datetime.fromisoformat(when) + timedelta(hours=11)
    c = await client.post(f"/agency/trips/{tid}/cancel", headers=W)
    assert c.status_code == 200 and c.json()["fee_cents"] == 0
    trip = await db.get(Trip, tid)
    await db.refresh(trip)
    assert trip.status == "cancelled"


async def test_support_chat_is_a_person_and_shows_in_the_panel_inbox(client, db):
    agency, _ = await _agency(client)
    s = await client.post("/agency/support", json={"text": "Hola, necesito ayuda"}, headers=W)
    assert s.status_code == 200, s.text
    chat = (await db.execute(select(SupportChat).where(
        SupportChat.user_id == agency["rider_user_id"]))).scalars().first()
    assert chat.bot_phase == "dispatch_takeover"
    inbox = await client.get("/admin/support/inbox", headers=_dispatch_headers())
    assert inbox.status_code == 200
    row = next(c for c in inbox.json()["chats"] if c["id"] == chat.id)
    assert row["waiting"] is True


async def test_every_action_is_audited_for_the_owner(client, db, monkeypatch):
    monkeypatch.setattr("services.scheduled_broadcast.notify_new_scheduled_ride", AsyncMock())
    agency, _ = await _agency(client)
    await _book(client, monkeypatch)
    acts = (await client.get(f"/admin/agencies/{agency['id']}/activity", headers=_dispatch_headers())).json()["items"]
    text = " ".join(a["action"] for a in acts)
    assert "creó su contraseña" in text and "reservó #" in text
    rows = (await db.execute(select(AgencyAudit))).scalars().all()
    assert rows


async def test_owner_endpoints_need_dispatch_auth(client):
    assert (await client.get("/admin/agencies")).status_code == 401
    assert (await client.post("/admin/agencies", json={"name": "X"})).status_code == 401


# ── review 2026-12-22 ─────────────────────────────────────────────────────

async def test_the_agency_cookie_is_never_an_app_or_web_token(client):
    import jwt
    from utils.security import JWT_ALGORITHM, JWT_SECRET, decode_access_token
    _, s = await _agency(client)
    tok = client.cookies.get("cruise_partner")
    assert tok
    with pytest.raises(jwt.PyJWTError):
        jwt.decode(tok, JWT_SECRET, algorithms=[JWT_ALGORITHM])
    with pytest.raises(Exception):
        decode_access_token(tok)
    r = await client.get("/auth/web/me", headers={"Authorization": f"Bearer {tok}"})
    assert r.status_code in (401, 403)


async def test_over_the_credit_limit_no_trip_exists_and_no_driver_hears(client, db, monkeypatch):
    sent = AsyncMock()
    monkeypatch.setattr("services.scheduled_broadcast.notify_new_scheduled_ride", sent)
    agency, _ = await _agency(client)
    from models.database import Agency
    a = await db.get(Agency, agency["id"])
    a.credit_limit_cents = 0
    await db.commit()
    before = len((await db.execute(select(Trip))).scalars().all())
    _, r = await _book(client, monkeypatch)
    assert r.status_code == 400 and "crédito" in r.json()["detail"]
    after = len((await db.execute(select(Trip))).scalars().all())
    assert after == before
    sent.assert_not_called()


async def test_share_sms_is_capped(client, db, monkeypatch):
    monkeypatch.setattr("services.scheduled_broadcast.notify_new_scheduled_ride", AsyncMock())
    monkeypatch.setattr("services.email_sms_service.send_sms_async", AsyncMock(return_value="SM1"))
    await _agency(client)
    _, r = await _book(client, monkeypatch)
    tid = r.json()["trip"]["id"]
    one = await client.post(f"/agency/trips/{tid}/share", json={"send_sms": True}, headers=W)
    assert one.status_code == 200 and one.json()["sms_sent"] is True
    two = await client.post(f"/agency/trips/{tid}/share", json={"send_sms": True}, headers=W)
    assert two.status_code == 429


async def test_billing_survives_a_naive_paid_date_and_rejects_bad_months(client):
    agency, _ = await _agency(client)
    p = await client.post(f"/admin/agencies/{agency['id']}/paid", json={"through": "2026-12-01T00:00"},
                          headers=_dispatch_headers())
    assert p.status_code == 200, p.text
    assert (await client.get("/agency/billing")).status_code == 200
    assert (await client.get("/agency/billing?month=2026-13")).status_code == 400


async def test_a_disabled_person_is_out_at_once_and_a_reset_kills_the_old_password(client):
    agency, s = await _agency(client)
    uid = s.json()["user"]["id"]
    off = await client.post(f"/admin/agencies/{agency['id']}/users/{uid}/status",
                            json={"status": "disabled"}, headers=_dispatch_headers())
    assert off.status_code == 200
    assert (await client.get("/agency/me")).status_code == 401
    on = await client.post(f"/admin/agencies/{agency['id']}/users/{uid}/status",
                           json={"status": "active"}, headers=_dispatch_headers())
    assert on.status_code == 200
    reset = await client.post(f"/admin/agencies/{agency['id']}/users/{uid}/setup-link",
                              headers=_dispatch_headers())
    assert reset.status_code == 200
    old = await client.post("/agency/auth/login", json={"login": "vegasmooth", "password": "una-clave-larga"})
    assert old.status_code == 401


async def test_the_pickup_wall_clock_uses_the_pickups_zone(client, monkeypatch):
    await _agency(client)
    _patch_route(monkeypatch)
    from zoneinfo import ZoneInfo
    local = (datetime.now(ZoneInfo("America/Chicago")) + timedelta(hours=3)).strftime("%Y-%m-%dT%H:%M")
    bham = {"address": "Birmingham, AL", "lat": 33.5186, "lng": -86.8104}
    q = await client.post("/agency/quote", json={"pickup": bham, "dropoff": {**bham, "lat": 33.55},
                                                 "scheduled_local": local}, headers=W)
    assert q.status_code == 200, q.text


async def test_the_portal_page_is_served_with_its_own_security_headers(client):
    r = await client.get("/partners/")
    assert r.status_code == 200 and "text/html" in r.headers["content-type"]
    assert "Partners" in r.text
    assert "frame-src 'self'" in r.headers.get("content-security-policy", "")
    js = await client.get("/partners/app.js")
    assert js.status_code == 200
