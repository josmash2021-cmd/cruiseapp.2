"""Riders who never sent an ID can be approved from the panel (owner
2026-12-10: "los pasajeros que se registran no puedo aprobarlos y no me
aparece para aprobarlos"; he chose "Aprobar sin ID").

The app asks for the ID at the first ride request and approves by itself
when the name matches; a rider who never tried stays at 'none', so nothing
reached the Verificación queue and the panel had no approve button.
"""
from pathlib import Path

import pytest

from models.database import Trip, User
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio
ASSETS = Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets"


def _panel():
    return _make_auth_headers("test-dispatch-key")


async def _user(db, email, **kw):
    u = User(first_name=kw.pop("first", "Ana"), last_name=kw.pop("last", "Torres"), email=email,
             password_hash="h", role=kw.pop("role", "rider"), **kw)
    db.add(u)
    await db.commit()
    await db.refresh(u)
    return u


async def test_the_list_holds_only_riders_who_never_sent_an_id(client, db):
    fresh = await _user(db, "noid-fresh@x.com", verification_status="none", phone="+12055550101")
    blank = await _user(db, "noid-blank@x.com", verification_status=None)
    pending = await _user(db, "noid-pending@x.com", verification_status="pending")
    approved = await _user(db, "noid-ok@x.com", verification_status="approved", is_verified=True)
    old_rule = await _user(db, "noid-oldrule@x.com", verification_status="none", is_verified=True)
    blocked = await _user(db, "noid-blocked@x.com", verification_status="none", status="blocked")
    driver = await _user(db, "noid-driver@x.com", verification_status="none", role="driver")
    system = await _user(db, "web@cruiseinride.com", verification_status="none")
    db.add(Trip(rider_id=fresh.id, pickup_address="A", dropoff_address="B", pickup_lat=33.5,
                pickup_lng=-86.8, dropoff_lat=33.6, dropoff_lng=-86.7, status="cancelled"))
    await db.commit()

    r = await client.get("/admin/riders/without-id", headers=_panel())
    assert r.status_code == 200, r.text
    rows = {row["id"]: row for row in r.json()["riders"]}
    assert fresh.id in rows and blank.id in rows
    for gone in (pending, approved, old_rule, blocked, driver, system):
        assert gone.id not in rows, gone.email
    assert rows[fresh.id]["trips"] == 1
    assert rows[fresh.id]["phone"] == "+12055550101"
    assert "ssn" not in rows[fresh.id] and "password_hash" not in rows[fresh.id]


async def test_the_list_is_panel_only(client):
    r = await client.get("/admin/riders/without-id", headers=_make_auth_headers())
    assert r.status_code in (401, 403)


async def test_approving_without_id_approves_and_leaves_an_audit_line(client, db, monkeypatch):
    from routers import admin as admin_router
    audit = []
    monkeypatch.setattr(admin_router, "_security_audit_log", lambda *a, **k: audit.append(a))
    rider = await _user(db, "noid-approve@x.com", verification_status="none")

    r = await client.patch(f"/admin/verifications/{rider.id}",
                           json={"action": "approve", "reason": "", "without_id": True}, headers=_panel())
    assert r.status_code == 200, r.text
    await db.refresh(rider)
    assert rider.verification_status == "approved" and rider.is_verified is True
    assert any(a[0] == "ADMIN_RIDER_APPROVED_NO_ID" and f"user_id={rider.id}" in a[2] for a in audit)

    gone = await client.get("/admin/riders/without-id", headers=_panel())
    assert rider.id not in {row["id"] for row in gone.json()["riders"]}


async def test_a_normal_approval_writes_no_no_id_line(client, db, monkeypatch):
    from routers import admin as admin_router
    audit = []
    monkeypatch.setattr(admin_router, "_security_audit_log", lambda *a, **k: audit.append(a))
    rider = await _user(db, "noid-normal@x.com", verification_status="pending")
    r = await client.patch(f"/admin/verifications/{rider.id}", json={"action": "approve"}, headers=_panel())
    assert r.status_code == 200, r.text
    assert not any(a[0] == "ADMIN_RIDER_APPROVED_NO_ID" for a in audit)


async def test_the_profile_says_whether_the_old_rule_verified_him(client, db):
    rider = await _user(db, "noid-profile@x.com", verification_status="none", is_verified=True)
    r = await client.get(f"/admin/users/{rider.id}/profile", headers=_panel())
    assert r.status_code == 200, r.text
    assert r.json()["user"]["is_verified"] is True, "the panel must not offer 'Aprobar sin ID' to him"


def test_the_panel_wires_the_tab_and_the_profile_button():
    verif = (ASSETS / "verification-Cruise2026.js").read_text(encoding="utf-8")
    assert '["noid","Sin identificación"]' in verif
    assert '"/admin/riders/without-id"' in verif
    assert 'without_id:!0' in verif, "the approval must be marked as without ID"
    profile = (ASSETS / "user-profile-Cruise2026.js").read_text(encoding="utf-8")
    assert "a8 as apiPatch" in profile
    assert '"Aprobar sin ID"' in profile and "without_id:true" in profile
    assert "riderWithoutId(u)" in profile
