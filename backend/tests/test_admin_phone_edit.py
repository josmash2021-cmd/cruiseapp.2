"""A phone typed in the panel is stored the way login finds it (owner
2026-12-12, Frances #593: "no lo guarda si quiero entrar a esa cuenta con ese
número"). The panel wrote "+3854612042" verbatim — no country code — and
phone login only searches +1XXXXXXXXXX shapes, so the code landed in another
rider (#630) that already had the number."""
import pytest

from models.database import User
from tests.conftest import _make_auth_headers
from utils.security import pwd


def _headers():
    return _make_auth_headers("test-dispatch-key")


async def _rider(db, phone, *, first="Otro", status="active", role="rider"):
    u = User(first_name=first, last_name="Rider", email=None, phone=phone,
             password_hash=pwd.hash("x"), role=role, status=status)
    db.add(u)
    await db.commit()
    await db.refresh(u)
    return u


@pytest.mark.asyncio
@pytest.mark.parametrize("typed", [
    "+3854612042",        # what the panel had: no country code
    "(385) 461-2042",
    "385 461 2042",
    "+1 385-461-2042",
    "13854612042",
])
async def test_any_us_shape_is_stored_as_login_finds_it(client, db, test_rider, typed):
    rider, _ = test_rider
    resp = await client.patch(f"/admin/users/{rider.id}", headers=_headers(),
                              json={"phone": typed})
    assert resp.status_code == 200, resp.text
    await db.refresh(rider)
    assert rider.phone == "+13854612042"


@pytest.mark.asyncio
async def test_not_a_us_number_is_refused(client, db, test_rider):
    rider, _ = test_rider
    resp = await client.patch(f"/admin/users/{rider.id}", headers=_headers(),
                              json={"phone": "46120"})
    assert resp.status_code == 400
    assert "10 dígitos" in resp.json()["detail"]
    await db.refresh(rider)
    assert rider.phone == "+11234567890"


@pytest.mark.asyncio
async def test_a_number_another_rider_has_is_a_409_that_names_it(client, db, test_rider):
    rider, _ = test_rider
    other = await _rider(db, "+13854612042", first="Ana")
    resp = await client.patch(f"/admin/users/{rider.id}", headers=_headers(),
                              json={"first_name": "Frances", "phone": "+3854612042"})
    assert resp.status_code == 409
    assert f"#{other.id}" in resp.json()["detail"]
    assert "Ana" in resp.json()["detail"]
    await db.refresh(rider)
    assert rider.phone == "+11234567890", "nothing is half-saved"


@pytest.mark.asyncio
async def test_a_driver_or_a_deleted_account_does_not_clash(client, db, test_rider):
    rider, _ = test_rider
    await _rider(db, "+13854612042", role="driver")
    await _rider(db, "3854612042", status="deleted")
    resp = await client.patch(f"/admin/users/{rider.id}", headers=_headers(),
                              json={"phone": "385-461-2042"})
    assert resp.status_code == 200, resp.text


@pytest.mark.asyncio
async def test_an_old_odd_value_sent_back_untouched_never_blocks_a_name_edit(
        client, db, test_rider):
    rider, _ = test_rider
    rider.phone = "ext 12"
    await db.commit()
    resp = await client.patch(f"/admin/users/{rider.id}", headers=_headers(),
                              json={"first_name": "Mariana", "phone": "ext 12"})
    assert resp.status_code == 200, resp.text
    await db.refresh(rider)
    assert rider.first_name == "Mariana" and rider.phone == "ext 12"
