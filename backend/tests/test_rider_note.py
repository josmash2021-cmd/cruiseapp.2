"""The rider's note for the driver, editable until the pickup (owner
2026-12-10, reserved-trip page https://claude.ai/artifact/V4tCR3LP9QgMZht1fg39p2).

`notes` is shared: the booking's "Stop:" / "Flight:" lines, the wait
timer's "Wait started:" stamp and the web widget's "Web booking" line stay;
only the rider's own words are replaced.
"""

from datetime import datetime, timedelta, timezone

import pytest
from httpx import AsyncClient

from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio


async def _trip(db, rider, *, status="scheduled", notes=None):
    from main import Trip

    trip = Trip(
        rider_id=rider.id,
        pickup_address="Crunch Fitness - Hallandale, 1761 E Hallandale Beach Blvd",
        dropoff_address="Gulfstream Park Racing, 901 S Federal Hwy",
        pickup_lat=25.9868725,
        pickup_lng=-80.1299479,
        dropoff_lat=25.97861,
        dropoff_lng=-80.139608,
        fare=22.40,
        vehicle_type="standard",
        status=status,
        scheduled_at=datetime.now(timezone.utc) + timedelta(hours=14),
        notes=notes,
        created_at=datetime.now(timezone.utc),
    )
    db.add(trip)
    await db.commit()
    await db.refresh(trip)
    return trip


def test_only_the_riders_words_are_replaced():
    from routers.trips import _with_rider_note

    notes = "Stop: AutoZone\nFlight: AA 123\nPortón azul\nWait started: 2026-12-10T10:00:00Z"
    assert _with_rider_note(notes, "Estoy en la puerta principal") == (
        "Stop: AutoZone\nFlight: AA 123\nWait started: 2026-12-10T10:00:00Z\n"
        "Estoy en la puerta principal"
    )
    assert _with_rider_note("Portón azul", "") is None
    assert _with_rider_note(None, "Hola") == "Hola"
    assert _with_rider_note("Web booking — Ana\nOld", "New") == "Web booking — Ana\nNew"


async def test_rider_sets_and_clears_the_note(client: AsyncClient, db, test_rider):
    rider, token = test_rider
    trip = await _trip(db, rider, notes="Stop: AutoZone\nPortón azul")
    headers = {**_make_auth_headers(), "Authorization": f"Bearer {token}"}

    resp = await client.put(f"/trips/{trip.id}/rider-note",
                            json={"note": "  Estoy en la   puerta principal "},
                            headers=headers)
    assert resp.status_code == 200, resp.text
    assert resp.json()["notes"] == "Stop: AutoZone\nEstoy en la puerta principal"

    # A fresh nonce: the security middleware refuses a replayed one.
    headers = {**_make_auth_headers(), "Authorization": f"Bearer {token}"}
    resp = await client.put(f"/trips/{trip.id}/rider-note", json={"note": ""},
                            headers=headers)
    assert resp.status_code == 200
    assert resp.json()["notes"] == "Stop: AutoZone"


async def test_only_the_trips_rider(client: AsyncClient, db, test_rider, test_driver):
    rider, _ = test_rider
    _, driver_token = test_driver
    trip = await _trip(db, rider)
    headers = {**_make_auth_headers(), "Authorization": f"Bearer {driver_token}"}
    resp = await client.put(f"/trips/{trip.id}/rider-note", json={"note": "x"},
                            headers=headers)
    assert resp.status_code == 403


async def test_not_after_the_pickup(client: AsyncClient, db, test_rider):
    rider, token = test_rider
    trip = await _trip(db, rider, status="in_trip")
    headers = {**_make_auth_headers(), "Authorization": f"Bearer {token}"}
    resp = await client.put(f"/trips/{trip.id}/rider-note", json={"note": "x"},
                            headers=headers)
    assert resp.status_code == 409


async def test_note_length_is_capped(client: AsyncClient, db, test_rider):
    rider, token = test_rider
    trip = await _trip(db, rider)
    headers = {**_make_auth_headers(), "Authorization": f"Bearer {token}"}
    resp = await client.put(f"/trips/{trip.id}/rider-note", json={"note": "x" * 61},
                            headers=headers)
    assert resp.status_code == 422
