"""The modern trip page (owner 2026-12-14, approved drawing): ONE timeline
for the stepper and the vertical timeline, the trip's support chats, the
rider's receipt in the panel, and /live's speed + drivers near a trip that
has none (services/trip_page_story.py, routers/admin_trip_page.py)."""
from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import event

from models.database import (AuditLog, DispatchOffer, SmsLog, SupportChat, SupportMessage,
                             Trip, Vehicle)
from tests.conftest import _make_auth_headers
from tests.test_dispatch_trip_booking import _dispatch_headers

NOW = datetime.now(timezone.utc)


def _trip(rider_id, driver_id, status, **kw):
    t = Trip(rider_id=rider_id, driver_id=driver_id, status=status,
             pickup_address="401 N Fort Lauderdale Beach Blvd, Fort Lauderdale, FL 33304",
             dropoff_address="Eller Dr, Fort Lauderdale, FL 33316",
             pickup_lat=26.1265, pickup_lng=-80.1046, dropoff_lat=26.0897, dropoff_lng=-80.1220,
             fare=30.0, vehicle_type="sedan", driver_share_rate=0.7)
    for k, v in kw.items():
        setattr(t, k, v)
    return t


async def _page(client, trip_id):
    r = await client.get(f"/admin/trips/{trip_id}/page", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    return r.json()


@pytest.mark.asyncio
async def test_completed_trip_has_every_step_and_its_durations(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    t0 = NOW - timedelta(hours=2)
    t = _trip(rider.id, driver.id, "completed", created_at=t0,
              driver_assigned_at=t0 + timedelta(minutes=1), arrived_at=t0 + timedelta(minutes=7),
              started_at=t0 + timedelta(minutes=10), completed_at=t0 + timedelta(minutes=29))
    db.add(t)
    await db.commit()
    db.add(DispatchOffer(trip_id=t.id, driver_id=driver.id, status="accepted",
                         created_at=t0 + timedelta(seconds=22)))
    db.add(DispatchOffer(trip_id=t.id, driver_id=driver.id + 999, status="expired",
                         created_at=t0 + timedelta(seconds=5)))
    await db.commit()
    body = await _page(client, t.id)
    keys = [e["key"] for e in body["events"]]
    assert keys == ["requested", "assigned", "en_route", "arrived", "started", "completed"]
    assert all(e["done"] and e["at"] and e["src"] == "trip" for e in body["events"])
    d = body["durations"]
    assert d["to_accept_s"] == 60 and d["to_pickup_s"] == 360
    assert d["waited_s"] == 180 and d["ride_s"] == 19 * 60 and d["total_s"] == 29 * 60
    assert body["offers"]["drivers"] == 2
    assigned = body["events"][1]
    assert assigned["sub"] == "Test D. aceptó en 38 s"
    assert body["events"][0]["sub"] == "Desde la app"
    assert body["receipt_ready"] is True
    assert body["zone"] == "America/New_York" and body["market"] == "FL"
    assert body["state_name"] == "Florida"


@pytest.mark.asyncio
async def test_missing_times_fall_back_never_pending(client, db, test_rider, test_driver):
    """#867/#868: moved from the panel before 2026-12-14, arrived_at and
    started_at NULL. The arrival comes from the rider's SMS log; the start
    has no time anywhere but is still done (the panel uses the mirror)."""
    rider, _ = test_rider
    driver, _ = test_driver
    t0 = NOW - timedelta(hours=3)
    t = _trip(rider.id, driver.id, "completed", created_at=t0,
              driver_assigned_at=t0 + timedelta(minutes=2), completed_at=t0 + timedelta(minutes=40))
    db.add(t)
    await db.commit()
    sms_at = t0 + timedelta(minutes=12)
    db.add(SmsLog(trip_id=t.id, event_type="driver_arrived", phone_number="+15550000000",
                  created_at=sms_at))
    await db.commit()
    ev = {e["key"]: e for e in (await _page(client, t.id))["events"]}
    assert ev["arrived"]["src"] == "sms" and ev["arrived"]["at"][:16] == sms_at.isoformat()[:16]
    assert ev["started"]["done"] is True and ev["started"]["at"] is None


@pytest.mark.asyncio
async def test_panel_created_and_cancelled(client, db, test_rider):
    rider, _ = test_rider
    t = _trip(rider.id, None, "cancelled", created_at=NOW - timedelta(minutes=30),
              updated_at=NOW - timedelta(minutes=5), cancel_reason="Tu viaje fue cancelado")
    db.add(t)
    await db.commit()
    for ev in ("ADMIN_TRIP_CREATED", "ADMIN_TRIP_CANCELLED"):
        db.add(AuditLog(event=ev, ip="admin", details=f"trip_id={t.id}" + (" reason=x" if "CANCEL" in ev else ""),
                        entry_hash="h", ts=NOW - timedelta(minutes=20)))
    # Another trip's row must not count (trip_id=1 vs trip_id=10).
    db.add(AuditLog(event="ADMIN_TRIP_CREATED", ip="admin", details=f"trip_id={t.id}0", entry_hash="h"))
    await db.commit()
    body = await _page(client, t.id)
    keys = [e["key"] for e in body["events"]]
    assert keys == ["requested", "cancelled"]
    assert body["events"][0]["sub"] == "Creado en el panel"
    assert body["events"][1]["sub"].startswith("Desde el panel")
    assert body["receipt_ready"] is True


@pytest.mark.asyncio
async def test_chats_around_the_trip_only(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    t0 = NOW - timedelta(hours=5)
    t = _trip(rider.id, driver.id, "completed", created_at=t0, completed_at=t0 + timedelta(minutes=30))
    db.add(t)
    old = SupportChat(user_id=rider.id, status="closed", agent_name="Sofia", created_at=t0 - timedelta(days=3))
    near = SupportChat(user_id=rider.id, status="open", agent_name="Sofia", bot_phase="dispatch_takeover",
                       created_at=t0)
    mine = SupportChat(user_id=driver.id, status="closed", agent_name="Diego", created_at=t0)
    db.add_all([old, near, mine])
    await db.commit()
    db.add(SupportMessage(chat_id=old.id, sender_role="rider", message="x", created_at=t0 - timedelta(days=3)))
    for i in range(3):
        db.add(SupportMessage(chat_id=near.id, sender_role="rider" if i != 1 else "dispatch",
                              message="x", created_at=t0 + timedelta(minutes=5 + i)))
    db.add(SupportMessage(chat_id=mine.id, sender_role="driver", message="x", created_at=t0 + timedelta(hours=2)))
    await db.commit()
    chats = (await _page(client, t.id))["chats"]
    got = {c["id"]: c for c in chats}
    assert set(got) == {near.id, mine.id}
    assert got[near.id]["messages"] == 3 and got[near.id]["state"] == "waiting"
    assert got[near.id]["role"] == "rider"
    assert got[mine.id]["role"] == "driver" and got[mine.id]["with"] == "Diego (robot)"
    assert "message" not in got[near.id]   # never the text


@pytest.mark.asyncio
async def test_page_queries_do_not_grow_with_chats(client, db, test_rider, test_driver):
    from main import engine
    rider, _ = test_rider
    driver, _ = test_driver

    async def count_for(n_chats):
        t0 = NOW - timedelta(hours=1)
        t = _trip(rider.id, driver.id, "completed", created_at=t0, completed_at=t0 + timedelta(minutes=20))
        db.add(t)
        await db.commit()
        for _ in range(n_chats):
            c = SupportChat(user_id=rider.id, status="closed")
            db.add(c)
            await db.commit()
            db.add(SupportMessage(chat_id=c.id, sender_role="rider", message="x", created_at=t0 + timedelta(minutes=2)))
        await db.commit()
        seen = []

        def _count(*a, **k):
            seen.append(1)
        event.listen(engine.sync_engine, "before_cursor_execute", _count)
        try:
            await _page(client, t.id)
        finally:
            event.remove(engine.sync_engine, "before_cursor_execute", _count)
        return len(seen)

    assert await count_for(1) == await count_for(6)


@pytest.mark.asyncio
async def test_people_carry_app_level_trips_and_plate(client, db, test_rider, test_driver, monkeypatch):
    rider, _ = test_rider
    driver, _ = test_driver
    rider.platform, rider.app_version, rider.locale = "ios", "1.1.9+788", "en"
    driver.plate_state = "FL"
    db.add(Vehicle(user_id=driver.id, make="Chevrolet", model="Suburban", year=2024, color="Black",
                   plate="KVN281", vehicle_type="vip", is_active=True))
    db.add(_trip(rider.id, driver.id, "completed"))
    t = _trip(rider.id, driver.id, "driver_en_route")
    db.add(t)
    await db.commit()

    async def levels(drivers, timeout_s=2.0):
        return {d.id: 1 for d in drivers}
    monkeypatch.setattr("services.driver_levels.levels_of", levels)
    body = await _page(client, t.id)
    assert body["rider"]["app"] == {"platform": "ios", "version": "1.1.9", "build": 788}
    assert body["rider"]["trips"] == 1 and body["driver"]["trips"] == 1
    assert body["driver"]["level"] == "oro"
    assert body["driver"]["plate_state"] == "FL"
    assert body["driver"]["vehicle"]["tier"] == "vip"

    async def broken(drivers, timeout_s=2.0):
        raise RuntimeError("down")
    monkeypatch.setattr("services.driver_levels.levels_of", broken)
    assert (await _page(client, t.id))["driver"]["level"] is None   # fail-open: no badge


@pytest.mark.asyncio
async def test_receipt_in_the_panel(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    live = _trip(rider.id, driver.id, "in_trip")
    done = _trip(rider.id, driver.id, "completed", completed_at=NOW, payment_status="paid")
    db.add_all([live, done])
    await db.commit()
    r = await client.get(f"/admin/trips/{done.id}/receipt", headers=_make_auth_headers())
    assert r.status_code in (401, 403)
    r = await client.get(f"/admin/trips/{done.id}/receipt", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    b = r.json()
    assert b["ended"] is True and "receipt_email_masked" not in b
    assert sum(i["amount_cents"] for i in b["items"]) == b["total_cents"]
    r = await client.get(f"/admin/trips/{done.id}/receipt.pdf", headers=_dispatch_headers())
    assert r.status_code == 200 and r.headers["content-type"] == "application/pdf"
    assert r.content[:4] == b"%PDF"
    r = await client.get(f"/admin/trips/{live.id}/receipt.pdf", headers=_dispatch_headers())
    assert r.status_code == 409


@pytest.mark.asyncio
async def test_live_speed_and_vip_drivers_near(client, db, test_rider, test_driver, monkeypatch):
    rider, _ = test_rider
    driver, _ = test_driver
    driver.lat, driver.lng = 26.1300, -80.1100
    driver.last_active_at = NOW
    db.add(Vehicle(user_id=driver.id, make="Cadillac", model="Escalade", year=2024, plate="VIP1",
                   vehicle_type="vip", is_active=True))
    t = _trip(rider.id, driver.id, "driver_en_route")
    db.add(t)
    await db.commit()

    async def fix(trip_id, now=None):
        return {"lat": 26.13, "lng": -80.11, "speed": 13.9, "age": 1.6}
    monkeypatch.setattr("services.shared_trip_fix.latest_fix", fix)
    body = (await client.get(f"/admin/trips/{t.id}/live", headers=_dispatch_headers())).json()
    assert body["driver"]["speed_mph"] == 31 and body["driver"]["fix_age_s"] == 1.6
    assert body["near"] is None and "rider" not in body

    # A VIP waiting for the owner's approval: how many VIP cars are free nearby.
    vip = _trip(rider.id, None, "requested", vehicle_type="vip", driver_share_rate=None,
                created_at=NOW)
    db.add(vip)
    await db.commit()
    driver_busy = t
    driver_busy.status = "completed"
    await db.commit()

    async def etas(jobs):
        return {(j[0], j[1]): 9 for j in jobs}
    monkeypatch.setattr("routers.admin_home._etas", etas)
    body = (await client.get(f"/admin/trips/{vip.id}/live", headers=_dispatch_headers())).json()
    assert body["near"] == {"count": 1, "eta_min": 9, "tier": "vip"}


def test_chunk_draws_the_modern_page():
    from pathlib import Path
    chunk = (Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets"
             / "trip-page-Cruise2026.js").read_text(encoding="utf-8")
    for pin in ("guard-pin trip_page_modern", "guard-pin trip_page_one_timeline",
                "guard-pin trip_page_chats", "guard-pin trip_page_waybill_card",
                "guard-pin trip_page_receipt"):
        assert pin in chunk, pin
    assert "/admin/trips/${tripId}/receipt" in chunk and "/admin/trips/${page.id}/receipt.pdf" in chunk
    assert "/static/tiers/${f}.png" in chunk
    # Text on the map's labels goes in with textContent, never innerHTML.
    i = chunk.index("const labKey=")
    assert "innerHTML" not in chunk[i:i + 2500]
    # Old buttons keep their own handlers (same dialogs).
    assert "onClick:pr.onClick" in chunk
