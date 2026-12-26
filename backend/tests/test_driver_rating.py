"""The stars a driver gives the rider of a trip he just finished (owner
2026-12-26: "las estrellas que ponen los conductores quedan guardadas").

POST /trips/{id}/rate has answered 403 to every driver since 9b57da97
(2026-10-24, a security fix): the driver's stars were stored nowhere. Their
own door is POST /trips/{id}/driver-rating — only the trip's own driver,
only a completed trip, once per trip, no money and no comment. The rider's
average is the one that was always there (a `ratings` row + the step on
users.average_rating); a booking on a shared account keeps the stars on the
trip's record only.
"""
import json

import jwt as _jwt
import pytest
from sqlalchemy import func, select

from models.database import AppConfig, Notification, Rating, Trip, User
from services import rider_rating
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


async def _rate(client, trip_id, token, **body):
    payload = {"stars": 5}
    payload.update(body)
    return await client.post(f"/trips/{trip_id}/driver-rating", json=payload, headers=_auth(token))


async def _add_trip(db, rider_id, driver_id, **kw):
    t = _trip(rider_id, driver_id, **kw)
    db.add(t)
    await db.commit()
    await db.refresh(t)
    return t


async def _other_driver(db, n=1):
    other = User(first_name="Otro", last_name="Chofer", email=f"other-driver{n}@test.com",
                 phone=f"+1123456000{n}", password_hash="x", role="driver", status="active")
    db.add(other)
    await db.commit()
    await db.refresh(other)
    token = _jwt.encode({"sub": str(other.id), "role": "driver", "type": "access"},
                        "test-jwt-secret", algorithm="HS256")
    return other, token


async def _rows(db, trip_id):
    return (await db.execute(select(Rating).where(Rating.trip_id == trip_id))).scalars().all()


async def _score(db, user_id):
    # A fresh read: the endpoint wrote through another session.
    return (await db.execute(
        select(User.average_rating).where(User.id == user_id).execution_options(populate_existing=True)
    )).scalar_one()


async def test_the_stars_are_stored_where_the_riders_average_lives(client, db, test_rider, test_driver):
    rider, rider_token = test_rider
    driver, token = test_driver
    t = await _add_trip(db, rider.id, driver.id)

    r = await _rate(client, t.id, token, stars=4, tags=["Puntual", "Amable"])
    assert r.status_code == 200, r.text
    assert r.json() == {"ok": True, "already": False, "stars": 4, "counted": True}

    rows = await _rows(db, t.id)
    assert len(rows) == 1
    row = rows[0]
    assert (row.from_user_id, row.to_user_id, row.stars) == (driver.id, rider.id, 4)
    # No words on the row the rider's own list could read, and no money.
    assert row.comment is None and not row.tip_amount

    # The trip's own record: the chips live here.
    kept = json.loads((await db.execute(
        select(AppConfig.value).where(AppConfig.key == f"driver_rating:{t.id}")
    )).scalar_one())
    assert kept["stars"] == 4 and kept["tags"] == ["Puntual", "Amable"]
    assert kept["driver_id"] == driver.id and kept["rider_id"] == rider.id
    assert kept["counted"] is True and kept["at"]

    # What the rider's Account screen reads: a real, counted rating.
    # (GET /auth/me → utils.helpers._compute_user_rating: the app shows the
    # star only with ratings_count > 0.)
    me = await client.get("/auth/me", headers=_auth(rider_token))
    assert me.status_code == 200, me.text
    assert me.json()["ratings_count"] == 1
    assert me.json()["average_rating"] == 5.0


async def test_the_riders_score_moves_by_the_riders_own_steps(client, db, test_rider, test_driver):
    """+1.0 for 4-5 stars, -0.3 for less, between 1.0 and 5.0 — the rule the
    old driver path applied (services/rating_engine.py)."""
    rider, _ = test_rider
    driver, token = test_driver
    assert await _score(db, rider.id) is None

    t1 = await _add_trip(db, rider.id, driver.id)
    assert (await _rate(client, t1.id, token, stars=2)).status_code == 200
    assert await _score(db, rider.id) == 4.7

    t2 = await _add_trip(db, rider.id, driver.id)
    assert (await _rate(client, t2.id, token, stars=3)).status_code == 200
    assert await _score(db, rider.id) == 4.4

    t3 = await _add_trip(db, rider.id, driver.id)
    assert (await _rate(client, t3.id, token, stars=5)).status_code == 200
    assert await _score(db, rider.id) == 5.0


async def test_once_per_trip_a_second_call_changes_nothing(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    t = await _add_trip(db, rider.id, driver.id)

    assert (await _rate(client, t.id, token, stars=1)).json()["already"] is False
    again = await _rate(client, t.id, token, stars=5, tags=["Amable"])
    assert again.status_code == 200, again.text
    # The stored value comes back; the 5 was not taken.
    assert again.json() == {"ok": True, "already": True, "stars": 1, "counted": True}

    assert len(await _rows(db, t.id)) == 1
    assert (await _rows(db, t.id))[0].stars == 1
    assert await _score(db, rider.id) == 4.7     # one step, not two
    kept = json.loads((await db.execute(
        select(AppConfig.value).where(AppConfig.key == f"driver_rating:{t.id}")
    )).scalar_one())
    assert kept["stars"] == 1 and kept["tags"] == []


async def test_a_rating_left_before_october_is_not_counted_twice(client, db, test_rider, test_driver):
    """The old endpoint wrote the same kind of row: a trip that has one is
    already rated."""
    rider, _ = test_rider
    driver, token = test_driver
    t = await _add_trip(db, rider.id, driver.id)
    db.add(Rating(trip_id=t.id, from_user_id=driver.id, to_user_id=rider.id, stars=3))
    await db.commit()

    r = await _rate(client, t.id, token, stars=5)
    assert r.status_code == 200
    assert r.json() == {"ok": True, "already": True, "stars": 3, "counted": True}
    assert len(await _rows(db, t.id)) == 1
    assert await _score(db, rider.id) is None


async def test_the_riders_own_rating_of_the_driver_does_not_block_it(client, db, test_rider, test_driver):
    """Two rows per trip is the normal state: one each way."""
    rider, _ = test_rider
    driver, token = test_driver
    t = await _add_trip(db, rider.id, driver.id)
    db.add(Rating(trip_id=t.id, from_user_id=rider.id, to_user_id=driver.id, stars=5))
    await db.commit()

    r = await _rate(client, t.id, token, stars=2)
    assert r.json() == {"ok": True, "already": False, "stars": 2, "counted": True}
    rows = await _rows(db, t.id)
    assert sorted((x.from_user_id, x.to_user_id, x.stars) for x in rows) == sorted(
        [(rider.id, driver.id, 5), (driver.id, rider.id, 2)])
    # The rider's summary only counts what was given TO the rider.
    assert (await rider_rating.summary(db, rider.id))["count"] == 1


async def test_only_the_trips_own_driver(client, db, test_rider, test_driver):
    rider, rider_token = test_rider
    driver, _ = test_driver
    _other, other_token = await _other_driver(db)
    t = await _add_trip(db, rider.id, driver.id)

    assert (await _rate(client, t.id, other_token)).status_code == 403
    assert (await _rate(client, t.id, rider_token)).status_code == 403
    no_session = await client.post(f"/trips/{t.id}/driver-rating", json={"stars": 5},
                                   headers=_make_auth_headers())
    assert no_session.status_code in (401, 403)
    # The panel's key is not a driver either.
    panel = await client.post(f"/trips/{t.id}/driver-rating", json={"stars": 5},
                              headers=_dispatch_headers())
    assert panel.status_code in (401, 403)

    assert await _rows(db, t.id) == []
    assert await _score(db, rider.id) is None
    assert await rider_rating.stored(db, t.id) is None


@pytest.mark.parametrize("status", ["in_trip", "arrived", "driver_en_route", "cancelled", "requested"])
async def test_only_a_finished_trip(client, db, test_rider, test_driver, status):
    """The old endpoint took cancelled trips too; this one does not."""
    rider, _ = test_rider
    driver, token = test_driver
    t = await _add_trip(db, rider.id, driver.id, status=status)

    r = await _rate(client, t.id, token)
    assert r.status_code == 409
    assert r.json()["detail"] == "trip_not_finished"
    assert await _rows(db, t.id) == []
    assert await rider_rating.stored(db, t.id) is None


async def test_stars_are_1_to_5_and_unknown_fields_are_ignored(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    t = await _add_trip(db, rider.id, driver.id)

    for bad in (0, 6, -1, "x", None):
        assert (await _rate(client, t.id, token, stars=bad)).status_code == 422, bad
    missing = await client.post(f"/trips/{t.id}/driver-rating", json={}, headers=_auth(token))
    assert missing.status_code == 422
    assert await _rows(db, t.id) == []

    # Odd chips from a newer app are cleaned, never refused; money and
    # words in the body do nothing.
    ok = await _rate(client, t.id, token, stars=5,
                     tags=["Puntual", 7, "", "  Buen   trato ", "Puntual", "x" * 90, None],
                     tip_amount=500, comment="palabras", something_new=True)
    assert ok.status_code == 200, ok.text
    kept = await rider_rating.stored(db, t.id)
    assert kept["tags"] == ["Puntual", "Buen trato", "x" * 40]
    row = (await _rows(db, t.id))[0]
    assert row.comment is None and not row.tip_amount


async def test_unknown_trip_is_404(client, test_driver):
    _driver, token = test_driver
    assert (await _rate(client, 987654, token)).status_code == 404


async def test_no_money_moves_and_the_rider_is_not_told(client, db, test_rider, test_driver):
    """What 9b57da97 closed stays closed: a rating credits nobody, and the
    rider gets no notice that could point at the driver."""
    rider, _ = test_rider
    driver, token = test_driver
    t = await _add_trip(db, rider.id, driver.id)

    assert (await _rate(client, t.id, token, stars=1, tip_amount=250.0)).status_code == 200

    fresh = (await db.execute(
        select(User).where(User.id == driver.id).execution_options(populate_existing=True)
    )).scalar_one()
    assert not fresh.pending_balance and not fresh.total_earnings
    trip = (await db.execute(
        select(Trip).where(Trip.id == t.id).execution_options(populate_existing=True)
    )).scalar_one()
    assert not trip.tip_amount
    notes = (await db.execute(
        select(func.count(Notification.id)).where(Notification.user_id == rider.id)
    )).scalar()
    assert notes == 0


async def test_a_shared_booking_account_keeps_the_stars_on_the_trip_only(client, db, test_driver):
    """The website's booking account is not a person: no ratings row, no
    average — the trip's record only."""
    driver, token = test_driver
    shared = User(first_name="Web", last_name="Booking", email="web@cruiseinride.com",
                  phone="+10000000000", password_hash="x", role="rider", status="active")
    db.add(shared)
    await db.commit()
    await db.refresh(shared)
    t = await _add_trip(db, shared.id, driver.id, guest_first_name="Maria", guest_last_name="Gomez")

    r = await _rate(client, t.id, token, stars=2)
    assert r.status_code == 200, r.text
    assert r.json() == {"ok": True, "already": False, "stars": 2, "counted": False}

    assert await _rows(db, t.id) == []
    assert await _score(db, shared.id) is None
    kept = await rider_rating.stored(db, t.id)
    assert kept["stars"] == 2 and kept["counted"] is False and kept["rider_id"] == shared.id
    assert (await rider_rating.summary(db, shared.id))["count"] == 0

    # Still once per trip.
    again = await _rate(client, t.id, token, stars=5)
    assert again.json() == {"ok": True, "already": True, "stars": 2, "counted": False}


async def test_an_agencys_backing_account_is_shared_too(client, db, test_driver):
    driver, token = test_driver
    backing = User(first_name="Vega", last_name="Transfers", email="agency-1@partners.test",
                   phone="+10000000001", password_hash="x", role="rider", status="active",
                   registration_source="system")
    db.add(backing)
    await db.commit()
    await db.refresh(backing)
    t = await _add_trip(db, backing.id, driver.id, guest_first_name="Ana", guest_last_name="Paz")

    assert (await _rate(client, t.id, token, stars=5)).json()["counted"] is False
    assert await _rows(db, t.id) == []
    assert await _score(db, backing.id) is None


async def test_average_and_distribution(client, db, test_rider, test_driver):
    """What the panel's card shows: the plain mean with one decimal, how
    many, and how they spread; `app_score` is the number the apps show."""
    rider, _ = test_rider
    driver, token = test_driver
    empty = await rider_rating.summary(db, rider.id)
    assert empty == {"average": None, "count": 0, "app_score": None,
                     "distribution": {"5": 0, "4": 0, "3": 0, "2": 0, "1": 0}}

    for stars in (5, 5, 4, 2):
        t = await _add_trip(db, rider.id, driver.id)
        assert (await _rate(client, t.id, token, stars=stars)).status_code == 200
    _other, other_token = await _other_driver(db, 2)
    t = await _add_trip(db, rider.id, _other.id)
    assert (await _rate(client, t.id, other_token, stars=1)).status_code == 200

    got = await rider_rating.summary(db, rider.id)
    assert got["count"] == 5
    assert got["distribution"] == {"5": 2, "4": 1, "3": 0, "2": 1, "1": 1}
    assert got["average"] == 3.4          # 17 / 5
    # 5 → 5 → 5 → 4.7 → 4.4 by steps: not the mean, and labelled apart.
    assert got["app_score"] == 4.4

    # The same thing on the rider's page in the panel.
    page = await client.get(f"/admin/users/{rider.id}/profile", headers=_dispatch_headers())
    assert page.status_code == 200, page.text
    assert page.json()["driver_ratings"] == got
    # A driver's page has no such card.
    dpage = await client.get(f"/admin/users/{driver.id}/profile", headers=_dispatch_headers())
    assert dpage.json()["driver_ratings"] is None


async def test_the_old_rate_endpoint_still_refuses_a_driver(client, db, test_rider, test_driver):
    """The security fix is not reopened: the driver's stars go through their
    own door, and /rate stays the rider's."""
    rider, _ = test_rider
    driver, token = test_driver
    t = await _add_trip(db, rider.id, driver.id)
    r = await client.post(f"/trips/{t.id}/rate", json={"stars": 5, "tip_amount": 100},
                          headers=_auth(token))
    assert r.status_code == 403
    assert await _rows(db, t.id) == []


async def test_only_the_count_is_logged(client, db, test_rider, test_driver, caplog):
    rider, _ = test_rider
    driver, token = test_driver
    t = await _add_trip(db, rider.id, driver.id)
    with caplog.at_level("INFO"):
        assert (await _rate(client, t.id, token, stars=3, tags=["chip-secreto-123"])).status_code == 200
    assert "[DriverRating]" in caplog.text
    assert "chip-secreto-123" not in caplog.text
