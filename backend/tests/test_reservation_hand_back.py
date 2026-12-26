"""The holder hands his reservation back inside the last hour (owner
2026-12-26, "No podré hacerla · soltar reserva").

Until now /scheduled-trips/{id}/cancel answered 400 "contact support" with
60 minutes or less to the pickup: a driver who knew he could not make it had
no way to say so, and the rider waited for the go-online deadline to pass in
silence. Now it is the server's own release (main._release_reservation):
back on the board, never offered to him again, the nearby drivers are told,
the rider hears "buscando otro conductor".
"""
from datetime import datetime, timedelta, timezone

import bcrypt as _bcrypt
import jwt as _jwt
import pytest
from sqlalchemy import select

import main
import services.scheduled_broadcast as sb
from main import DispatchOffer, Trip, User, Vehicle
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio


def _h(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


async def _driver(db, email):
    u = User(first_name="Carlos", last_name="Ruiz", email=email, phone=None,
             password_hash=_bcrypt.hashpw(b"x", _bcrypt.gensalt()).decode(),
             role="driver", status="active", is_online=False, is_verified=True,
             verification_status="approved", lat=25.76, lng=-80.19, fcm_token="tok",
             last_active_at=datetime.now(timezone.utc), created_at=datetime.now(timezone.utc))
    db.add(u)
    await db.commit()
    await db.refresh(u)
    db.add(Vehicle(user_id=u.id, make="Toyota", model="Camry", year=2022,
                   plate=f"P{u.id}", vehicle_type="standard", is_active=True))
    await db.commit()
    token = _jwt.encode({"sub": str(u.id), "role": "driver", "type": "access"},
                        "test-jwt-secret", algorithm="HS256")
    return u, token


async def _held(db, rider_id, driver_id, minutes_out, status="scheduled_accepted"):
    now = datetime.now(timezone.utc)
    trip = Trip(rider_id=rider_id, driver_id=driver_id, pickup_address="123 Test St",
                dropoff_address="MIA", pickup_lat=25.7617, pickup_lng=-80.1918,
                dropoff_lat=25.79, dropoff_lng=-80.29, fare=40.0, vehicle_type="standard",
                status=status, scheduled_at=now + timedelta(minutes=minutes_out),
                created_at=now - timedelta(days=1), reminder_sent_at=now)
    db.add(trip)
    await db.commit()
    await db.refresh(trip)
    db.add(DispatchOffer(trip_id=trip.id, driver_id=driver_id, status="accepted"))  # the claim
    await db.commit()
    return trip


async def _offers(db, trip_id):
    """(driver, status) of the trip's offer rows, as a set: the server's
    release leaves the "not for him" mark on his rows and, autoflush being
    off, adds one more of the same — what matters is that the mark is there
    and no pending/accepted row is left."""
    return set((await db.execute(
        select(DispatchOffer.driver_id, DispatchOffer.status)
        .where(DispatchOffer.trip_id == trip_id)
    )).all())


async def _row(db, trip_id):
    return (await db.execute(
        select(Trip.status, Trip.driver_id, Trip.reminder_sent_at,
               Trip.scheduled_target_driver_id).where(Trip.id == trip_id)
    )).one()


@pytest.fixture
def world(monkeypatch):
    """What the release tells the outside: the rider's push, the broadcast
    to the nearby drivers, the socket nudge. No task opens its own session
    (SQLite StaticPool shares one connection)."""
    from routers import scheduled
    seen = {"pushes": [], "broadcasts": [], "tasks": []}

    def _record(coro, name=None, **kw):
        seen["tasks"].append(name or getattr(coro, "__name__", ""))
        coro.close()

    def _push(**kw):
        seen["pushes"].append(kw)

    async def _broadcast(trip_id, exclude_driver_id=None):
        seen["broadcasts"].append((trip_id, exclude_driver_id))

    monkeypatch.setattr(scheduled, "_safe_create_task", _record)
    monkeypatch.setattr(main, "_safe_create_task", _record)
    monkeypatch.setattr(main, "_send_fcm_push", _push)
    monkeypatch.setattr(sb, "notify_new_scheduled_ride", _broadcast)
    return seen


async def test_inside_the_last_hour_it_is_the_servers_own_release(
        client, db, test_rider, world):
    rider, _ = test_rider
    rider.fcm_token = "rider-token"
    await db.commit()
    a, a_tok = await _driver(db, "a@test.com")
    trip = await _held(db, rider.id, a.id, 40)
    trip_id, a_id = trip.id, a.id

    r = await client.post(f"/scheduled-trips/{trip_id}/cancel", headers=_h(a_tok))
    assert r.status_code == 200, r.text
    assert r.json() == {"ok": True, "trip_id": trip_id, "status": "scheduled",
                        "handed_back": True}

    status, driver_id, reminder, target = await _row(db, trip_id)
    assert (status, driver_id) == ("scheduled", None), "back on the board"
    assert reminder is None, "the next holder gets his own reminder"
    assert target is None
    # His claim row became the "not for him any more" mark: no accepted row
    # is left to block the next driver's accept (409).
    assert await _offers(db, trip_id) == {(a_id, "released_offline")}

    # The rider hears "buscando otro conductor", in both languages.
    assert len(world["pushes"]) == 1
    push = world["pushes"][0]
    assert push["token"] == "rider-token"
    assert push["title"] == "Buscando otro conductor"
    assert push["title_en"] == "Finding another driver"
    assert push["data"] == {"type": "scheduled_driver_dropped", "trip_id": str(trip_id)}
    # The drivers near the pickup are told — never the one who let it go.
    assert world["broadcasts"] == [(trip_id, a_id)]


async def test_he_no_longer_sees_it_and_cannot_take_it_again(
        client, db, test_rider, world):
    rider, _ = test_rider
    a, a_tok = await _driver(db, "a@test.com")
    trip = await _held(db, rider.id, a.id, 50)
    trip_id = trip.id

    r = await client.post(f"/scheduled-trips/{trip_id}/cancel", headers=_h(a_tok))
    assert r.status_code == 200, r.text

    r = await client.get("/scheduled-trips/available?lat=25.76&lng=-80.19&radius_km=50",
                         headers=_h(a_tok))
    assert r.status_code == 200, r.text
    assert trip_id not in [t["trip_id"] for t in r.json()], "not on his board"
    r = await client.post(f"/scheduled-trips/{trip_id}/claim", headers=_h(a_tok))
    assert r.status_code == 409, r.text


async def test_another_driver_can_take_it_after(client, db, test_rider, world):
    rider, _ = test_rider
    a, a_tok = await _driver(db, "a@test.com")
    b, b_tok = await _driver(db, "b@test.com")
    b.is_online = True
    await db.commit()
    trip = await _held(db, rider.id, a.id, 55)
    trip_id, b_id = trip.id, b.id

    r = await client.post(f"/scheduled-trips/{trip_id}/cancel", headers=_h(a_tok))
    assert r.status_code == 200, r.text
    r = await client.post(f"/scheduled-trips/{trip_id}/claim", headers=_h(b_tok))
    assert r.status_code == 200, r.text
    status, driver_id, _, _ = await _row(db, trip_id)
    assert (status, driver_id) == ("scheduled_accepted", b_id)


async def test_scheduled_active_in_the_last_half_hour_too(client, db, test_rider, world):
    """30 minutes out the reservation is scheduled_active: still his to let go."""
    rider, _ = test_rider
    a, a_tok = await _driver(db, "a@test.com")
    trip = await _held(db, rider.id, a.id, 20, status="scheduled_active")
    trip_id, a_id = trip.id, a.id

    r = await client.post(f"/scheduled-trips/{trip_id}/cancel", headers=_h(a_tok))
    assert r.status_code == 200, r.text
    status, driver_id, _, _ = await _row(db, trip_id)
    assert (status, driver_id) == ("scheduled", None)
    assert await _offers(db, trip_id) == {(a_id, "released_offline")}


async def test_a_pending_confirm_offer_goes_with_it(client, db, test_rider, world):
    """The offer to leave was already on his phone: it is retired with the
    claim, so nothing is left for him to accept."""
    rider, _ = test_rider
    a, a_tok = await _driver(db, "a@test.com")
    trip = await _held(db, rider.id, a.id, 25, status="scheduled_active")
    trip_id, a_id = trip.id, a.id
    db.add(DispatchOffer(trip_id=trip_id, driver_id=a_id, status="pending"))
    await db.commit()

    r = await client.post(f"/scheduled-trips/{trip_id}/cancel", headers=_h(a_tok))
    assert r.status_code == 200, r.text
    assert await _offers(db, trip_id) == {(a_id, "released_offline")}


async def test_more_than_an_hour_out_nothing_changed(client, db, test_rider, world):
    """With notice it is the plain return to the board: no mark against
    him, the broadcast as a task (as before)."""
    rider, _ = test_rider
    a, a_tok = await _driver(db, "a@test.com")
    trip = await _held(db, rider.id, a.id, 180)
    trip_id, a_id = trip.id, a.id

    r = await client.post(f"/scheduled-trips/{trip_id}/cancel", headers=_h(a_tok))
    assert r.status_code == 200, r.text
    assert r.json() == {"ok": True, "trip_id": trip_id, "status": "scheduled"}
    assert await _offers(db, trip_id) == {(a_id, "canceled")}
    assert world["broadcasts"] == [], "that path broadcasts in a task"
    assert f"scheduled_cancel_broadcast_{trip_id}" in world["tasks"]


async def test_only_the_holder_and_only_while_it_is_held(client, db, test_rider, world):
    rider, _ = test_rider
    a, a_tok = await _driver(db, "a@test.com")
    b, b_tok = await _driver(db, "b@test.com")
    trip = await _held(db, rider.id, a.id, 30)
    trip_id, a_id = trip.id, a.id

    r = await client.post(f"/scheduled-trips/{trip_id}/cancel", headers=_h(b_tok))
    assert r.status_code == 403, r.text
    status, driver_id, _, _ = await _row(db, trip_id)
    assert (status, driver_id) == ("scheduled_accepted", a_id)

    # Already on the way: not a reservation to hand back any more.
    trip.status = "driver_en_route"
    await db.commit()
    r = await client.post(f"/scheduled-trips/{trip_id}/cancel", headers=_h(a_tok))
    assert r.status_code == 400, r.text
    assert world["pushes"] == [] and world["broadcasts"] == []


async def test_a_ride_that_moved_on_under_the_lock_is_not_released(
        client, db, test_rider, world, monkeypatch):
    """The release re-reads the row under its lock: if it is no longer his
    held reservation by then (it started, the rider cancelled), nothing is
    touched and the app is told so."""
    rider, _ = test_rider
    a, a_tok = await _driver(db, "a@test.com")
    trip = await _held(db, rider.id, a.id, 30)
    trip_id = trip.id

    async def _moved_on(db_, trip_, driver_id):
        return False

    monkeypatch.setattr(main, "_relock_reservation", _moved_on)
    r = await client.post(f"/scheduled-trips/{trip_id}/cancel", headers=_h(a_tok))
    assert r.status_code == 409, r.text
    assert world["pushes"] == [] and world["broadcasts"] == []


async def test_drop_follows_the_same_rule(client, db, test_rider, world):
    rider, _ = test_rider
    a, a_tok = await _driver(db, "a@test.com")
    trip = await _held(db, rider.id, a.id, 35)
    trip_id, a_id = trip.id, a.id

    r = await client.post(f"/scheduled-trips/{trip_id}/drop", headers=_h(a_tok))
    assert r.status_code == 200, r.text
    assert r.json()["handed_back"] is True
    assert await _offers(db, trip_id) == {(a_id, "released_offline")}
    assert world["broadcasts"] == [(trip_id, a_id)]
