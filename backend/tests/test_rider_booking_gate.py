"""Gate test: a rider whose account is not approved cannot create a trip.

Covers the one endpoint every booking flow goes through — immediate,
scheduled (scheduled_at) and airport rides are all POST /trips.
"""
import pytest

from tests.conftest import _make_auth_headers

_BODY = {
    "rider_id": 0,  # overwritten server-side from the JWT
    "pickup_address": "123 Test St",
    "dropoff_address": "456 Dest Ave",
    "pickup_lat": 25.7617,
    "pickup_lng": -80.1918,
    "dropoff_lat": 25.7750,
    "dropoff_lng": -80.2000,
    "fare": 25.50,
    "vehicle_type": "comfort",
}


@pytest.mark.asyncio
async def test_unverified_rider_books_their_first_ride(client, db, test_rider):
    # Owner 2026-12-24: the first two rides need no identity check; the gate
    # closes from the third one on (services/rider_free_rides.py).
    from models.database import Trip
    rider, token = test_rider
    rider.is_verified = False
    rider.verification_status = "pending"
    await db.commit()
    def headers():  # a fresh nonce per request
        return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}

    first = await client.post("/trips", headers=headers(), json=_BODY)
    assert first.status_code in (200, 201), first.text


@pytest.mark.asyncio
async def test_unverified_rider_is_stopped_at_the_third_ride(client, db, test_rider):
    from models.database import Trip
    rider, token = test_rider
    rider.is_verified = False
    rider.verification_status = "pending"
    for status in ("completed", "scheduled"):
        db.add(Trip(rider_id=rider.id, status=status,
                    pickup_address="A", dropoff_address="B",
                    pickup_lat=25.76, pickup_lng=-80.19,
                    dropoff_lat=25.77, dropoff_lng=-80.20))
    await db.commit()
    third = await client.post(
        "/trips",
        headers={**_make_auth_headers(), "Authorization": f"Bearer {token}"},
        json=_BODY,
    )
    assert third.status_code == 403, third.text


@pytest.mark.asyncio
async def test_approved_rider_can_book(client, db, test_rider):
    # The fixture is approved (is_verified=True, verification_status=approved).
    _, token = test_rider

    resp = await client.post(
        "/trips",
        headers={
            **_make_auth_headers(),
            "Authorization": f"Bearer {token}",
        },
        json=_BODY,
    )
    assert resp.status_code in (200, 201), resp.text
