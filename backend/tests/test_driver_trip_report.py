"""A driver's report about the rider of a trip he just finished (owner
2026-12-25, the driver's end-of-trip page: under 3 stars a note opens and it
is sent as a report).

POST /trips/{id}/driver-report: only the trip's own driver, only once the
trip is completed, once per trip, 1-500 characters. The team reads it where
the panel already shows notes: the rider's "Notas del equipo"
(GET /admin/users/{id}/notes); a booking on a shared account keeps it on the
driver's page instead.
"""
import json

import jwt as _jwt
import pytest
from sqlalchemy import select

from models.database import AppConfig, Trip, User
from tests.conftest import _make_auth_headers
from tests.test_dispatch_trip_booking import _dispatch_headers

pytestmark = pytest.mark.asyncio


def _trip(rider_id, driver_id, status="completed", **kw):
    base = dict(
        rider_id=rider_id, driver_id=driver_id, status=status,
        pickup_address="1 Main St", dropoff_address="2 Oak Ave",
        pickup_lat=33.5, pickup_lng=-86.8, dropoff_lat=33.55, dropoff_lng=-86.85,
        fare=20.0, vehicle_type="sedan",
    )
    base.update(kw)
    return Trip(**base)


def _auth(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


async def _post(client, trip_id, token, **body):
    payload = {"stars": 2, "text": "Fumó dentro del carro y no quiso apagarlo."}
    payload.update(body)
    return await client.post(f"/trips/{trip_id}/driver-report", json=payload, headers=_auth(token))


async def _notes(client, user_id):
    r = await client.get(f"/admin/users/{user_id}/notes", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    return r.json()["notes"]


async def _other_driver(db):
    other = User(first_name="Otro", last_name="Chofer", email="other-driver@test.com",
                 phone="+11234560000", password_hash="x", role="driver", status="active")
    db.add(other)
    await db.commit()
    await db.refresh(other)
    token = _jwt.encode({"sub": str(other.id), "role": "driver", "type": "access"},
                        "test-jwt-secret", algorithm="HS256")
    return other, token


async def test_the_report_lands_on_the_riders_team_notes(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id)
    db.add(t)
    await db.commit()

    r = await _post(client, t.id, token)
    assert r.status_code == 200, r.text
    assert r.json() == {"ok": True}

    notes = await _notes(client, rider.id)
    assert len(notes) == 1
    text = notes[0]["text"]
    assert f"viaje #{t.id}" in text and "2★" in text
    assert f"conductor #{driver.id}" in text and "Test D." in text
    assert "Fumó dentro del carro" in text
    assert notes[0]["at"]
    # Nothing on the driver's own page.
    assert await _notes(client, driver.id) == []

    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == f"driver_trip_report:{t.id}")
    )).scalar_one()
    stored = json.loads(row.value)
    assert stored["trip_id"] == t.id and stored["driver_id"] == driver.id
    assert stored["rider_id"] == rider.id and stored["stars"] == 2
    assert stored["note_on_user_id"] == rider.id
    assert stored["text"].startswith("Fumó")


async def test_once_per_trip(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id)
    db.add(t)
    await db.commit()

    assert (await _post(client, t.id, token)).status_code == 200
    again = await _post(client, t.id, token, text="otra vez")
    assert again.status_code == 409
    assert again.json()["detail"] == "already_reported"
    assert len(await _notes(client, rider.id)) == 1


async def test_only_the_trips_own_driver(client, db, test_rider, test_driver):
    rider, rider_token = test_rider
    driver, _ = test_driver
    _other, other_token = await _other_driver(db)
    t = _trip(rider.id, driver.id)
    db.add(t)
    await db.commit()

    # Another driver, the rider, and nobody at all.
    assert (await _post(client, t.id, other_token)).status_code == 403
    assert (await _post(client, t.id, rider_token)).status_code == 403
    no_session = await client.post(f"/trips/{t.id}/driver-report",
                                   json={"text": "x"}, headers=_make_auth_headers())
    assert no_session.status_code in (401, 403)
    assert await _notes(client, rider.id) == []


@pytest.mark.parametrize("status", ["in_trip", "arrived", "driver_en_route", "cancelled", "requested"])
async def test_only_a_finished_trip(client, db, test_rider, test_driver, status):
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id, status=status)
    db.add(t)
    await db.commit()

    r = await _post(client, t.id, token)
    assert r.status_code == 409
    assert r.json()["detail"] == "trip_not_finished"
    assert await _notes(client, rider.id) == []


async def test_text_is_required_and_capped_at_500(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id)
    db.add(t)
    await db.commit()

    assert (await _post(client, t.id, token, text="")).status_code == 422
    assert (await _post(client, t.id, token, text="   ")).status_code == 422
    assert (await _post(client, t.id, token, text="x" * 501)).status_code == 422
    assert (await _post(client, t.id, token, stars=0)).status_code == 422
    assert (await _post(client, t.id, token, stars=6)).status_code == 422
    assert await _notes(client, rider.id) == []
    # Exactly 500 goes through, and a field a newer app adds is ignored.
    ok = await _post(client, t.id, token, text="y" * 500, something_new=True)
    assert ok.status_code == 200, ok.text
    assert ("y" * 500) in (await _notes(client, rider.id))[0]["text"]


async def test_stars_are_optional(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id)
    db.add(t)
    await db.commit()

    r = await client.post(f"/trips/{t.id}/driver-report",
                          json={"text": "Dejó basura en el asiento."}, headers=_auth(token))
    assert r.status_code == 200, r.text
    assert "sin estrellas" in (await _notes(client, rider.id))[0]["text"]


async def test_unknown_trip_is_404(client, test_driver):
    _driver, token = test_driver
    assert (await _post(client, 987654, token)).status_code == 404


async def test_a_shared_booking_account_keeps_it_on_the_drivers_page(client, db, test_driver):
    """A website booking rides on the shared web@ account: a note there is a
    note nobody reads, so it stays with the driver and names the passenger."""
    driver, token = test_driver
    shared = User(first_name="Web", last_name="Booking", email="web@cruiseinride.com",
                  phone="+10000000000", password_hash="x", role="rider", status="active")
    db.add(shared)
    await db.commit()
    await db.refresh(shared)
    t = _trip(shared.id, driver.id, guest_first_name="Maria", guest_last_name="Gomez")
    db.add(t)
    await db.commit()

    assert (await _post(client, t.id, token)).status_code == 200
    assert await _notes(client, shared.id) == []
    notes = await _notes(client, driver.id)
    assert len(notes) == 1
    assert "Maria Gomez" in notes[0]["text"] and f"viaje #{t.id}" in notes[0]["text"]
    assert "2★" in notes[0]["text"]


async def test_the_panels_own_notes_still_stack_on_top(client, db, test_rider, test_driver):
    """The report shares the notes row with the panel's own notes."""
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id)
    db.add(t)
    await db.commit()

    first = await client.post(f"/admin/users/{rider.id}/notes",
                              json={"text": "Llamó por un cargo."}, headers=_dispatch_headers())
    assert first.status_code == 200, first.text
    assert (await _post(client, t.id, token)).status_code == 200
    notes = await _notes(client, rider.id)
    assert [n["text"][:7] for n in notes] == ["Reporte", "Llamó p"]


async def test_the_words_of_the_report_are_not_logged(client, db, test_rider, test_driver, caplog):
    rider, _ = test_rider
    driver, token = test_driver
    t = _trip(rider.id, driver.id)
    db.add(t)
    await db.commit()

    with caplog.at_level("INFO"):
        assert (await _post(client, t.id, token, text="palabra-secreta-123")).status_code == 200
    assert "palabra-secreta-123" not in caplog.text
    assert "[DriverTripReport]" in caplog.text
