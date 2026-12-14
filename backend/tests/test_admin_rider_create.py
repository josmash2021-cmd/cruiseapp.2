"""Pasajeros → "+ Agregar pasajero" (2026-12-14): the panel's own door,
POST /admin/riders. The old button called /auth/register, which needs the
app's signed headers, so the panel always got 422 and made no account."""
import pytest
from sqlalchemy import select

from models.database import User
from tests.test_dispatch_trip_booking import _dispatch_headers

pytestmark = pytest.mark.asyncio


async def test_panel_creates_a_rider_with_the_login_phone(client, db):
    assert (await client.post("/admin/riders", json={"first_name": "K", "last_name": "P",
                                                     "phone": "2147384164"})).status_code in (401, 403)
    r = await client.post("/admin/riders", json={"first_name": "Kristin", "last_name": "PTP",
                                                 "phone": "(214) 738-4164"}, headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    u = r.json()["user"]
    assert u["phone"] == "+12147384164", "stored the way login looks it up (rule #118)"
    row = (await db.execute(select(User).where(User.id == u["id"]))).scalar_one()
    assert row.role == "rider" and row.registration_source == "dispatch"

    again = await client.post("/admin/riders", json={"first_name": "Otra", "last_name": "Persona",
                                                     "phone": "+1 214 738 4164"}, headers=_dispatch_headers())
    assert again.status_code == 409, "one account per phone"
    bad = await client.post("/admin/riders", json={"first_name": "A", "last_name": "B", "phone": "12345"},
                            headers=_dispatch_headers())
    assert bad.status_code in (400, 422)


def test_the_panel_button_uses_it():
    src = open("dispatch_panel/assets/riders-list-Cruise2026.js", encoding="utf-8").read()
    assert 'apiPost("/admin/riders"' in src
    assert 'mod.a("rider"' not in src
