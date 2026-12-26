"""Asking for a favorite driver on a reservation (owner 2026-12-26).

The favorite is asked FIRST: the reservation is his alone for 30 minutes —
never past the 2-hour mark before the pickup — and then, or as soon as he
says "No puedo ese día", it opens to everyone exactly as any reservation
does. With the pickup under 2 hours away nobody waits: everyone hears at
once and he gets his own push. Nothing promises that driver will come.

The exclusivity is the column the panel's "Ofrecer a un conductor" already
uses (trips.scheduled_target_driver_id); the request row is the rest.
"""
import json
from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import select

import services.favorite_drivers as fav
import services.scheduled_broadcast as sb
from main import DispatchOffer, Trip, Vehicle
from models.database import AppConfig
from tests.test_dispatch_trip_booking import _dispatch_headers
from tests.test_favorite_drivers import _completed, _favorite
from tests.test_reservation_release_offers import _driver, _headers, _offers

pytestmark = pytest.mark.asyncio


@pytest.fixture(autouse=True)
def _florida(monkeypatch):
    async def _state(lat, lng):
        return "FL"
    import routers.dispatch as disp
    monkeypatch.setattr(disp, "_state_for", _state)


class _World:
    """Everything that leaves the server, recorded; background tasks are
    held until the request is over (SQLite shares one connection — see
    quiet_tasks in test_reservation_release_offers.py)."""

    def __init__(self):
        self.pushes = []        # every FCM push: dict(token, title, body, title_en, body_en, locale, data)
        self.broadcasts = []    # (trip_id, exclude_driver_id) when the broadcast is faked
        self.page = []          # ride_changed events to the rider's page
        self._pending = []

    def spawn(self, coro, name=None, **kw):
        self._pending.append((name or "", coro))

    async def settle(self):
        while self._pending:
            name, coro = self._pending.pop(0)
            if name.startswith(("favorite_", "scheduled_claim_push_")):
                await coro
            else:
                coro.close()

    def to(self, token):
        return [p for p in self.pushes if p["token"] == token]


@pytest.fixture
def world(monkeypatch):
    from routers import scheduled
    w = _World()

    async def _fcm(token=None, title=None, body=None, data=None, is_offer=False, **kw):
        w.pushes.append({"token": token, "title": title, "body": body, "data": data or {}, **kw})

    async def _page(rider_id, trip_id, status):
        w.page.append((rider_id, trip_id, status))

    monkeypatch.setattr(fav, "_send_fcm_push_async", _fcm)
    monkeypatch.setattr(sb, "_send_fcm_push_async", _fcm)
    monkeypatch.setattr(scheduled, "_send_fcm_push_async", _fcm)
    monkeypatch.setattr(fav, "_tell_rider_page", _page)
    monkeypatch.setattr(fav, "_safe_create_task", w.spawn)
    monkeypatch.setattr(scheduled, "_safe_create_task", w.spawn)
    return w


@pytest.fixture
def fake_broadcast(monkeypatch, world):
    async def _fake(trip_id, exclude_driver_id=None, **kw):
        world.broadcasts.append((trip_id, exclude_driver_id))
    monkeypatch.setattr(sb, "notify_new_scheduled_ride", _fake)
    return world.broadcasts


async def _reservation(db, rider_id, *, minutes_out=24 * 60, tier="standard", share=0.7):
    now = datetime.now(timezone.utc)
    trip = Trip(rider_id=rider_id, pickup_address="1601 Collins Ave, Miami Beach",
                dropoff_address="MIA · Miami Intl — Iberia",
                pickup_lat=25.7907, pickup_lng=-80.1300, dropoff_lat=25.7954, dropoff_lng=-80.2788,
                fare=134.05, vehicle_type=tier, status="scheduled", driver_share_rate=share,
                scheduled_at=now + timedelta(minutes=minutes_out), created_at=now)
    db.add(trip)
    await db.commit()
    if share is None:  # the column's default would fill it in on insert
        trip.driver_share_rate = None
        await db.commit()
    await db.refresh(trip)
    return trip


async def _board(client, token, trip):
    r = await client.get("/scheduled-trips/available",
                         params={"lat": trip.pickup_lat, "lng": trip.pickup_lng},
                         headers=_headers(token))
    assert r.status_code == 200, r.text
    return {c["id"]: c for c in r.json()}


async def _ask(client, r_tok, trip, driver):
    return await client.post(f"/trips/{trip.id}/preferred-driver", headers=_headers(r_tok),
                             json={"driver_id": driver.id})


async def _page(client, r_tok, trip):
    r = await client.get(f"/trips/{trip.id}/preferred-driver", headers=_headers(r_tok))
    assert r.status_code == 200, r.text
    return r.json()


async def _aim(db, trip_id):
    return (await db.execute(
        select(Trip.scheduled_target_driver_id).where(Trip.id == trip_id))).scalar_one()


async def _stored(db, trip_id):
    raw = (await db.execute(
        select(AppConfig.value).where(AppConfig.key == f"fav_request:{trip_id}"))).scalar_one_or_none()
    return json.loads(raw) if raw else None


_FLAGS = {"favorite_request", "favorite_until", "favorite_seconds_left", "rides_together"}


# ── who may ask, and for whom ────────────────────────────────────────────

async def test_only_the_rider_of_a_reservation_nobody_holds_may_ask(client, db, test_rider, world, fake_broadcast):
    rider, r_tok = test_rider
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos@test.com")
    trip = await _reservation(db, rider.id)

    # A driver cannot ask; another rider cannot ask for this trip.
    assert (await _ask(client, c_tok, trip, carlos)).status_code == 403
    import jwt as _jwt
    from main import User
    other = User(first_name="Otra", last_name="Persona", email="otra3@test.com", role="rider",
                 status="active", password_hash="x", created_at=datetime.now(timezone.utc))
    db.add(other)
    await db.commit()
    o_tok = _jwt.encode({"sub": str(other.id), "role": "rider", "type": "access"},
                        "test-jwt-secret", algorithm="HS256")
    assert (await _ask(client, o_tok, trip, carlos)).status_code == 403
    assert (await client.get(f"/trips/{trip.id}/preferred-driver", headers=_headers(o_tok))).status_code == 403
    assert (await client.delete(f"/trips/{trip.id}/preferred-driver", headers=_headers(o_tok))).status_code == 403

    # Not a favorite.
    stranger, _ = await _driver(db, "stranger2@test.com")
    r = await _ask(client, r_tok, trip, stranger)
    assert r.status_code == 409 and r.json()["detail"] == "not_favorite"

    # A favorite whose car cannot take the category.
    vip_trip = await _reservation(db, rider.id, tier="vip")
    r = await _ask(client, r_tok, vip_trip, carlos)
    assert r.status_code == 409 and r.json()["detail"] == "cannot_take_category"

    # A ride for now, a held reservation, a finished one: not open.
    for status, driver_id in (("requested", None), ("scheduled_accepted", stranger.id), ("completed", stranger.id)):
        t = await _reservation(db, rider.id)
        t.status, t.driver_id = status, driver_id
        await db.commit()
        r = await _ask(client, r_tok, t, carlos)
        assert r.status_code == 409 and r.json()["detail"] == "not_open", status

    # Aimed at someone by hand already.
    aimed = await _reservation(db, rider.id)
    aimed.scheduled_target_driver_id = stranger.id
    await db.commit()
    r = await _ask(client, r_tok, aimed, carlos)
    assert r.status_code == 409 and r.json()["detail"] == "not_open"

    assert (await _ask(client, r_tok, trip, carlos)).status_code == 200
    assert await _aim(db, trip.id) == carlos.id
    assert await _aim(db, vip_trip.id) is None


async def test_asking_makes_it_his_alone_and_tells_only_him(client, db, test_rider, world, fake_broadcast):
    rider, r_tok = test_rider
    rider.first_name, rider.last_name = "María", "González"
    await db.commit()
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos2@test.com")
    other, o_tok = await _driver(db, "other2@test.com")
    for _ in range(13):
        await _completed(db, rider.id, carlos.id, days_ago=5)
    trip = await _reservation(db, rider.id)

    r = await _ask(client, r_tok, trip, carlos)
    assert r.status_code == 200, r.text
    page = r.json()
    assert page["state"] == "waiting"
    assert 29 * 60 <= page["seconds_left"] <= 30 * 60 and page["until"]
    assert page["rides_together"] == 14
    assert page["driver"]["name"] == "Carlos R." and page["driver"]["car"] == "Toyota Camry"
    assert set(page["driver"]) == {"driver_id", "name", "first_name", "photo_url", "rating", "car",
                                   "vehicle_make", "vehicle_model", "vehicle_color", "vehicle_type"}
    assert "Ruiz" not in r.text and "carlos2@test.com" not in r.text

    # The board: his card with the flags; nobody else sees the trip at all.
    mine = await _board(client, c_tok, trip)
    assert trip.id in mine
    card = mine[trip.id]
    assert card["favorite_request"] is True and card["rides_together"] == 14
    assert card["favorite_until"] == page["until"]
    assert 29 * 60 <= card["favorite_seconds_left"] <= 30 * 60
    assert trip.id not in await _board(client, o_tok, trip)

    # The push: only to him, his own copy, the existing type.
    await world.settle()
    assert fake_broadcast == [], "nobody else is told while it is his"
    [push] = world.pushes
    assert push["token"] == carlos.fcm_token
    assert push["title"] == "María G. quiere viajar contigo"
    assert push["title_en"] == "María G. wants to ride with you"
    assert push["body"].startswith("Reserva de mañana ") and push["body"].endswith("Solo tú la ves por 30 min.")
    assert push["body_en"].startswith("Reservation tomorrow ")
    assert push["body_en"].endswith("Only you can see it for 30 min.")
    assert push["data"] == {"type": "scheduled_ride", "trip_id": str(trip.id), "favorite": "1"}
    assert "González" not in json.dumps(push, ensure_ascii=False)
    assert world.page and world.page[-1][:2] == (rider.id, trip.id)

    # Asking again changes nothing and pushes nobody a second time.
    again = await _ask(client, r_tok, trip, carlos)
    assert again.status_code == 200 and again.json()["until"] == page["until"]
    await world.settle()
    assert len(world.pushes) == 1


async def test_the_flags_never_reach_another_driver(client, db, test_rider, world, fake_broadcast):
    rider, r_tok = test_rider
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos3@test.com")
    other, o_tok = await _driver(db, "other3@test.com")
    soon = await _reservation(db, rider.id, minutes_out=100)   # open mode: everyone sees it
    plain = await _reservation(db, rider.id)                    # nobody was asked
    assert (await _ask(client, r_tok, soon, carlos)).status_code == 200

    theirs = await _board(client, o_tok, soon)
    assert soon.id in theirs and plain.id in theirs
    for card in theirs.values():
        assert not (_FLAGS & set(card)), "another driver never learns a favorite was asked"
    mine = await _board(client, c_tok, soon)
    assert mine[soon.id]["favorite_request"] is True
    assert mine[soon.id]["favorite_until"] is None and mine[soon.id]["favorite_seconds_left"] is None
    assert not (_FLAGS & set(mine[plain.id]))


# ── the claim ────────────────────────────────────────────────────────────

async def test_only_he_can_take_it_and_the_rider_hears_their_favorite_confirmed(
        client, db, test_rider, world, fake_broadcast):
    rider, r_tok = test_rider
    rider.fcm_token, rider.locale = "rider-tok", "en"
    await db.commit()
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos4@test.com")
    other, o_tok = await _driver(db, "other4@test.com")
    trip = await _reservation(db, rider.id)
    assert (await _ask(client, r_tok, trip, carlos)).status_code == 200
    await world.settle()
    world.pushes.clear()

    r = await client.post(f"/scheduled-trips/{trip.id}/claim", headers=_headers(o_tok))
    assert r.status_code == 403, "it is his alone while the window is open"
    assert (await _page(client, r_tok, trip))["state"] == "waiting"

    r = await client.post(f"/scheduled-trips/{trip.id}/claim", headers=_headers(c_tok))
    assert r.status_code == 200, r.text
    await world.settle()
    page = await _page(client, r_tok, trip)
    assert page["state"] == "taken" and page["driver"]["driver_id"] == carlos.id
    assert page["until"] is None and page["seconds_left"] is None
    assert await _aim(db, trip.id) is None
    assert (await _stored(db, trip.id))["state"] == "taken"

    [push] = world.to("rider-tok")
    assert push["title"] == "Tu conductor favorito confirmó"
    assert push["body"] == "Carlos R. tomó tu reserva. Te avisaremos cuando vaya en camino."
    assert push["title_en"] == "Your favorite driver confirmed"
    assert push["body_en"] == "Carlos R. took your reservation. We'll let you know when they're on the way."
    assert push["locale"] == "en"
    assert push["data"] == {"type": "scheduled_claimed", "trip_id": str(trip.id)}


async def test_a_normal_claim_keeps_its_own_push(client, db, test_rider, world, fake_broadcast):
    rider, r_tok = test_rider
    rider.fcm_token = "rider-tok"
    await db.commit()
    driver, d_tok = await _driver(db, "plain@test.com")
    trip = await _reservation(db, rider.id)
    r = await client.post(f"/scheduled-trips/{trip.id}/claim", headers=_headers(d_tok))
    assert r.status_code == 200, r.text
    await world.settle()
    [push] = world.to("rider-tok")
    assert push["title"] == "Conductor asignado a tu viaje reservado"
    assert (await _page(client, r_tok, trip))["state"] == "none"


async def test_he_lets_it_go_later_and_the_page_stops_saying_he_confirmed(
        client, db, test_rider, world, fake_broadcast):
    rider, r_tok = test_rider
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos5@test.com")
    trip = await _reservation(db, rider.id)
    await _ask(client, r_tok, trip, carlos)
    assert (await client.post(f"/scheduled-trips/{trip.id}/claim", headers=_headers(c_tok))).status_code == 200
    assert (await _page(client, r_tok, trip))["state"] == "taken"
    await db.refresh(trip)
    trip.driver_id, trip.status = None, "scheduled"
    await db.commit()
    assert (await _page(client, r_tok, trip))["state"] == "passed"


async def test_he_holds_it_through_another_door_and_the_page_still_says_he_confirmed(
        client, db, test_rider, world, fake_broadcast):
    """An offer he accepted or a hand assignment gives him the reservation
    without the board's claim: the page reads the trip, not only the row."""
    rider, r_tok = test_rider
    carlos, _ = await _favorite(client, db, rider, r_tok, "carlos24@test.com")
    other, _ = await _driver(db, "other24@test.com")
    trip = await _reservation(db, rider.id)
    await _ask(client, r_tok, trip, carlos)
    await db.refresh(trip)
    trip.driver_id, trip.status, trip.scheduled_target_driver_id = carlos.id, "scheduled_accepted", None
    await db.commit()
    assert (await _page(client, r_tok, trip))["state"] == "taken"
    trip.driver_id = other.id
    await db.commit()
    assert (await _page(client, r_tok, trip))["state"] == "passed"


# ── the 30 minutes ───────────────────────────────────────────────────────

async def test_after_30_minutes_it_opens_to_everyone(client, db, test_rider, world, fake_broadcast):
    rider, r_tok = test_rider
    rider.fcm_token, rider.locale = "rider-tok", "es"
    await db.commit()
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos6@test.com")
    other, o_tok = await _driver(db, "other6@test.com")
    trip = await _reservation(db, rider.id)
    await _ask(client, r_tok, trip, carlos)
    await world.settle()
    world.pushes.clear()
    now = datetime.now(timezone.utc)

    # 29 minutes in: still his.
    assert await fav.expire_due(now + timedelta(minutes=29)) == 0
    assert await _aim(db, trip.id) == carlos.id and fake_broadcast == []

    # 31 minutes in (any worker, after any restart: it reads the rows).
    assert await fav.expire_due(now + timedelta(minutes=31)) == 1
    assert await _aim(db, trip.id) is None
    assert fake_broadcast == [(trip.id, None)], "everyone is told — he is one of everyone now"
    assert (await _stored(db, trip.id))["state"] == "passed"
    assert (await _page(client, r_tok, trip))["state"] == "passed"

    [push] = world.to("rider-tok")
    assert push["title"] == "Buscando otro conductor" and push["title_en"] == "Finding another driver"
    assert push["body"] == ("Carlos no tomó tu reserva. Ya la ven otros conductores y te avisamos "
                            "cuando tenga conductor.")
    assert push["body_en"] == ("Carlos did not take your reservation. Other drivers can see it now "
                               "and we'll let you know when it has one.")
    assert push["data"] == {"type": "scheduled_driver_dropped", "trip_id": str(trip.id)}
    assert "dispatch" not in json.dumps(push).lower() and "despacho" not in json.dumps(push).lower()
    assert world.page[-1][:2] == (rider.id, trip.id)

    # Open like any reservation: both see it, no flags, anyone eligible takes it.
    assert trip.id in await _board(client, o_tok, trip)
    his = await _board(client, c_tok, trip)
    assert trip.id in his and not (_FLAGS & set(his[trip.id]))
    assert (await client.post(f"/scheduled-trips/{trip.id}/claim", headers=_headers(o_tok))).status_code == 200

    # A second pass does nothing.
    assert await fav.expire_due(now + timedelta(minutes=40)) == 0
    assert len(fake_broadcast) == 1


async def test_the_real_broadcast_reaches_the_others_after_the_30_minutes(client, db, test_rider, world):
    rider, r_tok = test_rider
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos7@test.com")
    other, _ = await _driver(db, "other7@test.com", fcm="tok-other")
    carlos.fcm_token = "tok-carlos"
    await db.commit()
    trip = await _reservation(db, rider.id)
    await _ask(client, r_tok, trip, carlos)
    await world.settle()
    world.pushes.clear()

    assert await fav.expire_due(datetime.now(timezone.utc) + timedelta(minutes=31)) == 1
    generic = [p for p in world.pushes if p["title"] == "Nuevo viaje programado disponible"]
    assert {p["token"] for p in generic} == {"tok-other", "tok-carlos"}


async def test_the_window_never_passes_the_2_hour_mark(client, db, test_rider, world, fake_broadcast):
    rider, r_tok = test_rider
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos8@test.com")
    trip = await _reservation(db, rider.id, minutes_out=135)  # the 2-hour mark is 15 min away

    page = (await _ask(client, r_tok, trip, carlos)).json()
    assert page["state"] == "waiting"
    assert 14 * 60 <= page["seconds_left"] <= 15 * 60
    await world.settle()
    assert world.pushes[0]["body"].endswith("Solo tú la ves por 15 min.")

    now = datetime.now(timezone.utc)
    assert await fav.expire_due(now + timedelta(minutes=14)) == 0
    assert await fav.expire_due(now + timedelta(minutes=16)) == 1
    assert fake_broadcast == [(trip.id, None)]

    # The pure rule.
    sched = now + timedelta(hours=10)
    assert fav.window_until(now, sched) == now + timedelta(minutes=30)
    assert fav.window_until(now, now + timedelta(minutes=140)) == now + timedelta(minutes=20)
    assert fav.window_until(now, now + timedelta(minutes=124)) is None, "under 5 minutes is no wait"
    assert fav.window_until(now, now + timedelta(minutes=90)) is None


async def test_under_2_hours_nobody_waits_everyone_hears_and_he_gets_his_own_push(client, db, test_rider, world):
    rider, r_tok = test_rider
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos9@test.com")
    other, o_tok = await _driver(db, "other9@test.com", fcm="tok-other")
    carlos.fcm_token = "tok-carlos"
    await db.commit()

    # The app's order: the intent, then the reservation, then its broadcast.
    when = datetime.now(timezone.utc) + timedelta(minutes=100)
    r = await client.post("/favorite-drivers/intent", headers=_headers(r_tok),
                          json={"driver_id": carlos.id, "scheduled_at": when.isoformat(),
                                "vehicle_type": "standard"})
    assert r.status_code == 200 and r.json() == {"ok": True, "exclusive": False, "wait_minutes": 0}
    trip = await _reservation(db, rider.id, minutes_out=100)
    await sb.notify_new_scheduled_ride(trip.id)

    assert await _aim(db, trip.id) is None, "no exclusive wait"
    page = await _page(client, r_tok, trip)
    assert page["state"] == "open" and page["until"] is None and page["seconds_left"] is None
    assert page["driver"]["driver_id"] == carlos.id

    [his] = world.to("tok-carlos")
    assert his["title"] == "Test R. quiere viajar contigo"
    assert his["body"].endswith("Tómala en la app.") and his["body_en"].endswith("Take it in the app.")
    assert his["data"]["favorite"] == "1"
    [theirs] = world.to("tok-other")
    assert theirs["title"].startswith("Reserva disponible"), "the others get the usual push"

    assert trip.id in await _board(client, o_tok, trip)
    assert (await _board(client, c_tok, trip))[trip.id]["favorite_request"] is True

    # Someone else takes it first: nothing was promised.
    assert (await client.post(f"/scheduled-trips/{trip.id}/claim", headers=_headers(o_tok))).status_code == 200
    assert (await _page(client, r_tok, trip))["state"] == "passed"
    assert await fav.expire_due(datetime.now(timezone.utc) + timedelta(hours=1)) == 0


async def test_under_2_hours_and_he_takes_it(client, db, test_rider, world, fake_broadcast):
    rider, r_tok = test_rider
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos10@test.com")
    trip = await _reservation(db, rider.id, minutes_out=100)
    assert (await _ask(client, r_tok, trip, carlos)).json()["state"] == "open"
    assert (await client.post(f"/scheduled-trips/{trip.id}/claim", headers=_headers(c_tok))).status_code == 200
    assert (await _page(client, r_tok, trip))["state"] == "taken"


# ── "No puedo ese día" ───────────────────────────────────────────────────

async def test_he_cannot_that_day_and_it_opens_to_the_others(client, db, test_rider, world, fake_broadcast):
    rider, r_tok = test_rider
    rider.fcm_token = "rider-tok"
    await db.commit()
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos11@test.com")
    other, o_tok = await _driver(db, "other11@test.com")
    trip = await _reservation(db, rider.id)
    await _ask(client, r_tok, trip, carlos)
    await world.settle()
    world.pushes.clear()

    # Only the driver who was asked may answer.
    r = await client.post(f"/scheduled-trips/{trip.id}/favorite-decline", headers=_headers(o_tok))
    assert r.status_code == 403
    r = await client.post(f"/scheduled-trips/{trip.id}/favorite-decline", headers=_headers(r_tok))
    assert r.status_code == 403

    r = await client.post(f"/scheduled-trips/{trip.id}/favorite-decline", headers=_headers(c_tok))
    assert r.status_code == 200 and r.json() == {"ok": True}
    await world.settle()

    assert await _aim(db, trip.id) is None
    offers = await _offers(db, trip.id)
    assert offers == {(carlos.id, "favorite_declined")}, "not a rejection: his acceptance rate is untouched"
    assert fake_broadcast == [(trip.id, carlos.id)], "the others are told, never him"
    assert (await _page(client, r_tok, trip))["state"] == "declined"
    [push] = world.to("rider-tok")
    assert push["title"] == "Buscando otro conductor"
    assert push["data"]["type"] == "scheduled_driver_dropped"

    # Gone from his board, not his to take; everyone else sees it.
    assert trip.id not in await _board(client, c_tok, trip)
    assert trip.id in await _board(client, o_tok, trip)
    assert (await client.post(f"/scheduled-trips/{trip.id}/claim", headers=_headers(c_tok))).status_code == 409

    # Twice → there is nothing left to answer; the rider cannot ask him again.
    r = await client.post(f"/scheduled-trips/{trip.id}/favorite-decline", headers=_headers(c_tok))
    assert r.status_code == 409
    r = await _ask(client, r_tok, trip, carlos)
    assert r.status_code == 409 and r.json()["detail"] == "driver_unavailable"
    assert await fav.expire_due(datetime.now(timezone.utc) + timedelta(minutes=31)) == 0


async def test_the_real_broadcast_skips_the_driver_who_declined(client, db, test_rider, world):
    rider, r_tok = test_rider
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos12@test.com")
    other, _ = await _driver(db, "other12@test.com", fcm="tok-other")
    carlos.fcm_token = "tok-carlos"
    await db.commit()
    trip = await _reservation(db, rider.id)
    await _ask(client, r_tok, trip, carlos)
    await world.settle()
    world.pushes.clear()
    assert (await client.post(f"/scheduled-trips/{trip.id}/favorite-decline",
                              headers=_headers(c_tok))).status_code == 200
    await world.settle()
    generic = [p for p in world.pushes if p["title"] == "Nuevo viaje programado disponible"]
    assert [p["token"] for p in generic] == ["tok-other"]
    # And a later broadcast (a boost, a release) never reaches him either.
    world.pushes.clear()
    await sb.notify_new_scheduled_ride(trip.id)
    assert [p["token"] for p in world.pushes] == ["tok-other"]


# ── "Cambiar a cualquier conductor" ──────────────────────────────────────

async def test_the_rider_changes_to_any_driver(client, db, test_rider, world, fake_broadcast):
    rider, r_tok = test_rider
    rider.fcm_token = "rider-tok"
    await db.commit()
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos13@test.com")
    other, o_tok = await _driver(db, "other13@test.com")
    trip = await _reservation(db, rider.id)
    await _ask(client, r_tok, trip, carlos)
    await world.settle()
    world.pushes.clear()

    r = await client.delete(f"/trips/{trip.id}/preferred-driver", headers=_headers(r_tok))
    assert r.status_code == 200 and r.json()["state"] == "cancelled"
    await world.settle()
    assert await _aim(db, trip.id) is None
    assert fake_broadcast == [(trip.id, None)], "everyone is told"
    assert world.to("rider-tok") == [], "the rider did it: no push to them"
    assert await _offers(db, trip.id) == set(), "he is not marked: he may still take it like anyone"

    assert trip.id in await _board(client, o_tok, trip)
    his = await _board(client, c_tok, trip)
    assert trip.id in his and not (_FLAGS & set(his[trip.id]))

    # Twice is fine and tells nobody again.
    r = await client.delete(f"/trips/{trip.id}/preferred-driver", headers=_headers(r_tok))
    assert r.status_code == 200 and r.json()["state"] == "cancelled"
    await world.settle()
    assert len(fake_broadcast) == 1
    assert await fav.expire_due(datetime.now(timezone.utc) + timedelta(minutes=31)) == 0


async def test_changing_to_another_favorite_moves_the_aim(client, db, test_rider, world, fake_broadcast):
    rider, r_tok = test_rider
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos14@test.com")
    rosa, ro_tok = await _favorite(client, db, rider, r_tok, "rosa14@test.com")
    trip = await _reservation(db, rider.id)
    await _ask(client, r_tok, trip, carlos)
    page = (await _ask(client, r_tok, trip, rosa)).json()
    assert page["state"] == "waiting" and page["driver"]["driver_id"] == rosa.id
    assert await _aim(db, trip.id) == rosa.id
    assert trip.id not in await _board(client, c_tok, trip)
    assert (await _board(client, ro_tok, trip))[trip.id]["favorite_request"] is True


# ── what the rider's page reads ──────────────────────────────────────────

async def test_the_page_with_no_request_and_after_dispatch_aims_it_elsewhere(
        client, db, test_rider, world, fake_broadcast):
    rider, r_tok = test_rider
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos15@test.com")
    chosen, _ = await _driver(db, "chosen15@test.com")
    trip = await _reservation(db, rider.id)

    assert await _page(client, r_tok, trip) == {
        "state": "none", "driver": None, "until": None, "seconds_left": None, "rides_together": 0}

    await _ask(client, r_tok, trip, carlos)
    assert (await _page(client, r_tok, trip))["state"] == "waiting"

    # The panel offers it to someone else: for the rider it has passed.
    r = await client.post(f"/admin/trips/{trip.id}/reassign", headers=_dispatch_headers(),
                          json={"mode": "driver", "driver_id": chosen.id})
    assert r.status_code == 200, r.text
    page = await _page(client, r_tok, trip)
    assert page["state"] == "passed" and page["until"] is None and page["seconds_left"] is None
    assert trip.id not in await _board(client, c_tok, trip)

    # The minute loop files it away without telling anybody.
    world.pushes.clear()
    fake_broadcast.clear()
    assert await fav.expire_due(datetime.now(timezone.utc) + timedelta(minutes=31)) == 0
    assert (await _stored(db, trip.id))["state"] == "passed"
    assert await _aim(db, trip.id) == chosen.id, "the panel's aim is untouched"
    assert fake_broadcast == [] and world.pushes == []



async def test_a_cancelled_reservation_is_not_waiting(client, db, test_rider, world, fake_broadcast):
    rider, r_tok = test_rider
    carlos, _ = await _favorite(client, db, rider, r_tok, "carlos16@test.com")
    trip = await _reservation(db, rider.id)
    await _ask(client, r_tok, trip, carlos)
    await db.refresh(trip)
    trip.status = "cancelled"
    await db.commit()
    assert (await _page(client, r_tok, trip))["state"] == "passed"
    assert await fav.expire_due(datetime.now(timezone.utc) + timedelta(minutes=31)) == 0
    assert fake_broadcast == []


# ── the creation race ────────────────────────────────────────────────────

async def _intent(client, r_tok, driver, when, tier="standard"):
    return await client.post("/favorite-drivers/intent", headers=_headers(r_tok),
                             json={"driver_id": driver.id, "scheduled_at": when.isoformat(),
                                   "vehicle_type": tier})


async def test_the_intent_checks_the_favorite_and_the_category(client, db, test_rider, world):
    rider, r_tok = test_rider
    carlos, _ = await _favorite(client, db, rider, r_tok, "carlos17@test.com")
    stranger, _ = await _driver(db, "stranger17@test.com")
    when = datetime.now(timezone.utc) + timedelta(days=1)

    r = await _intent(client, r_tok, stranger, when)
    assert r.status_code == 409 and r.json()["detail"] == "not_favorite"
    r = await _intent(client, r_tok, carlos, when, tier="vip")
    assert r.status_code == 409 and r.json()["detail"] == "cannot_take_category"
    r = await _intent(client, r_tok, carlos, when)
    assert r.status_code == 200 and r.json() == {"ok": True, "exclusive": True, "wait_minutes": 30}
    r = await client.delete("/favorite-drivers/intent", headers=_headers(r_tok))
    assert r.status_code == 200 and r.json() == {"ok": True}


async def test_between_creation_and_its_broadcast_it_is_already_his(client, db, test_rider, world):
    """The app sends the intent, then creates the reservation. Before the
    broadcast that creation fires has run, the board and the claim of every
    other driver already treat it as the favorite's."""
    rider, r_tok = test_rider
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos18@test.com")
    other, o_tok = await _driver(db, "other18@test.com", fcm="tok-other")
    carlos.fcm_token = "tok-carlos"
    await db.commit()
    when = datetime.now(timezone.utc) + timedelta(days=1)
    assert (await _intent(client, r_tok, carlos, when)).status_code == 200
    trip = await _reservation(db, rider.id)  # POST /trips committed it; its broadcast has NOT run

    assert await _aim(db, trip.id) is None and await _stored(db, trip.id) is None
    assert trip.id not in await _board(client, o_tok, trip), "hidden from the others at once"
    his = await _board(client, c_tok, trip)
    assert his[trip.id]["favorite_request"] is True and his[trip.id]["favorite_seconds_left"] > 0
    r = await client.post(f"/scheduled-trips/{trip.id}/claim", headers=_headers(o_tok))
    assert r.status_code == 403, "the claim refuses everyone else before the broadcast ran"
    assert world.pushes == []

    # Now the broadcast runs: it adopts the intent and tells only him.
    await sb.notify_new_scheduled_ride(trip.id)
    assert await _aim(db, trip.id) == carlos.id
    assert (await _stored(db, trip.id))["state"] == "waiting"
    assert [p["token"] for p in world.pushes] == ["tok-carlos"], "nobody else hears about it"
    assert world.pushes[0]["title"] == "Test R. quiere viajar contigo"
    assert (await db.execute(select(AppConfig.key).where(
        AppConfig.key == f"fav_intent:{rider.id}"))).scalar_one_or_none() is None, "one intent, one trip"

    # The app's own call afterwards changes nothing and pushes nobody again.
    r = await _ask(client, r_tok, trip, carlos)
    assert r.status_code == 200 and r.json()["state"] == "waiting"
    await world.settle()
    assert len(world.pushes) == 1

    # A second reservation of the same rider is a normal one.
    second = await _reservation(db, rider.id)
    await sb.notify_new_scheduled_ride(second.id)
    assert await _aim(db, second.id) is None
    assert "tok-other" in [p["token"] for p in world.pushes]


async def test_the_favorite_can_take_it_before_its_broadcast_ran(client, db, test_rider, world, fake_broadcast):
    rider, r_tok = test_rider
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos19@test.com")
    when = datetime.now(timezone.utc) + timedelta(days=1)
    await _intent(client, r_tok, carlos, when)
    trip = await _reservation(db, rider.id)
    r = await client.post(f"/scheduled-trips/{trip.id}/claim", headers=_headers(c_tok))
    assert r.status_code == 200, r.text
    assert (await _page(client, r_tok, trip))["state"] == "taken"


async def test_an_intent_that_is_stale_or_for_another_time_adopts_nothing(client, db, test_rider, world):
    rider, r_tok = test_rider
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos20@test.com")
    other, o_tok = await _driver(db, "other20@test.com", fcm="tok-other")
    carlos.fcm_token = "tok-carlos"
    await db.commit()
    when = datetime.now(timezone.utc) + timedelta(days=1)

    async def _set_intent(**changes):
        await _intent(client, r_tok, carlos, when)
        row = (await db.execute(select(AppConfig).where(
            AppConfig.key == f"fav_intent:{rider.id}"))).scalar_one()
        data = json.loads(row.value)
        data.update(changes)
        row.value = json.dumps(data)
        await db.commit()

    # Sent four minutes ago: the rider gave up on that reservation.
    await _set_intent(at=(datetime.now(timezone.utc) - timedelta(minutes=4)).isoformat())
    trip = await _reservation(db, rider.id)
    assert trip.id in await _board(client, o_tok, trip)
    await sb.notify_new_scheduled_ride(trip.id)
    assert await _aim(db, trip.id) is None and await _stored(db, trip.id) is None
    assert {p["token"] for p in world.pushes} == {"tok-other", "tok-carlos"}, "a normal reservation"

    # For another pickup time: it is not this reservation.
    world.pushes.clear()
    await _set_intent(scheduled_at=(when + timedelta(hours=3)).isoformat())
    trip2 = await _reservation(db, rider.id)
    assert trip2.id in await _board(client, o_tok, trip2)
    assert (await client.post(f"/scheduled-trips/{trip2.id}/claim", headers=_headers(o_tok))).status_code == 200

    # Made BEFORE the intent was sent: not the one the rider meant.
    trip3 = await _reservation(db, rider.id)
    trip3.created_at = datetime.now(timezone.utc) - timedelta(minutes=1)
    await db.commit()
    await _set_intent()
    await sb.notify_new_scheduled_ride(trip3.id)
    assert await _aim(db, trip3.id) is None

    # Cleared by the app ("any driver" after all): nothing to adopt.
    await client.delete("/favorite-drivers/intent", headers=_headers(r_tok))
    trip4 = await _reservation(db, rider.id)
    await sb.notify_new_scheduled_ride(trip4.id)
    assert await _aim(db, trip4.id) is None


async def test_an_intent_for_a_driver_who_left_since_is_a_normal_reservation(client, db, test_rider, world):
    rider, r_tok = test_rider
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos21@test.com")
    when = datetime.now(timezone.utc) + timedelta(days=1)
    await _intent(client, r_tok, carlos, when)
    carlos.status = "blocked"
    await db.commit()
    trip = await _reservation(db, rider.id)
    await sb.notify_new_scheduled_ride(trip.id)
    assert await _aim(db, trip.id) is None and await _stored(db, trip.id) is None


async def test_a_vip_waiting_for_approval_starts_his_30_minutes_when_it_is_approved(client, db, test_rider, world):
    """A rider's VIP is on no board until the owner approves the driver's %
    (rule #136). The favorite's clock starts when a driver can see it."""
    rider, r_tok = test_rider
    carlos, c_tok = await _favorite(client, db, rider, r_tok, "carlos22@test.com", tier="vip")
    carlos.fcm_token = "tok-carlos"
    await db.commit()
    when = datetime.now(timezone.utc) + timedelta(days=1)
    await _intent(client, r_tok, carlos, when, tier="vip")
    trip = await _reservation(db, rider.id, tier="vip", share=None)  # waits for the owner

    await sb.notify_new_scheduled_ride(trip.id)
    assert world.pushes == [], "nobody hears about a VIP that is not approved"
    assert await _aim(db, trip.id) == carlos.id
    page = await _page(client, r_tok, trip)
    assert page["state"] == "waiting" and page["until"] is None and page["seconds_left"] is None
    assert await fav.expire_due(datetime.now(timezone.utc) + timedelta(hours=5)) == 0, "no clock yet"

    # Approved: the release runs the broadcast again.
    await db.refresh(trip)
    trip.driver_share_rate = 0.65
    await db.commit()
    await sb.notify_new_scheduled_ride(trip.id)
    [push] = world.pushes
    assert push["token"] == "tok-carlos" and push["body"].endswith("Solo tú la ves por 30 min.")
    page = await _page(client, r_tok, trip)
    assert page["state"] == "waiting" and 29 * 60 <= page["seconds_left"] <= 30 * 60
    assert (await _board(client, c_tok, trip))[trip.id]["favorite_request"] is True


# ── the board signal ─────────────────────────────────────────────────────

async def test_the_board_signal_moves_when_the_window_opens_and_closes(client, db, test_rider, world, fake_broadcast):
    from services import scheduled_board
    rider, r_tok = test_rider
    carlos, _ = await _favorite(client, db, rider, r_tok, "carlos23@test.com")
    trip = await _reservation(db, rider.id)
    _, before = await scheduled_board.board_fingerprint(db)
    await _ask(client, r_tok, trip, carlos)
    _, asked = await scheduled_board.board_fingerprint(db)
    assert asked != before, "the other drivers' boards drop the card at once"
    await fav.expire_due(datetime.now(timezone.utc) + timedelta(minutes=31))
    _, opened = await scheduled_board.board_fingerprint(db)
    assert opened == before, "and get it back when it opens"


async def test_the_declined_mark_is_one_of_the_not_for_him_marks():
    from services.reservation_claims import FAVORITE_DECLINED, NOT_FOR_DRIVER
    import inspect
    import main
    assert FAVORITE_DECLINED == fav.FAVORITE_DECLINED == "favorite_declined"
    assert FAVORITE_DECLINED in NOT_FOR_DRIVER
    assert len(FAVORITE_DECLINED) <= 20, "dispatch_offers.status is VARCHAR(20)"
    # The scheduler never offers the ride to a driver who declined it, and
    # the 30 minutes end in the leader's minute loop.
    src = inspect.getsource(main._scheduled_ride_dispatcher)
    assert '"favorite_declined"' in src
    assert src.index("favorite_drivers.expire_due(now)") < src.index("_dispatch_reserved_scheduled_rides(db, now)")
