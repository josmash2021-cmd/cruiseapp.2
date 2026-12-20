"""Driver profile (owner 2026-12-11, design B with a page per part):
achievements always have a next goal and add 100 level points once,
compliments come only with a 5-star rating, "About you" never carries a
phone or a link, comments are anonymous, and a rider sees only the public
card of THEIR driver.
"""
from datetime import datetime, timedelta, timezone

import pytest

from models.database import Rating, Trip, User
from services import driver_achievements as ach
from services import driver_levels as dl
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio
MIAMI = (25.7617, -80.1918)


@pytest.fixture(autouse=True)
def _fresh():
    dl.clear_caches()
    yield
    dl.clear_caches()


def _h(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


async def _trips(db, rider_id, driver_id, n, start, *, airport_every=0, earned=10.0):
    out = []
    for i in range(n):
        when = start + timedelta(hours=i)
        t = Trip(rider_id=rider_id, driver_id=driver_id, pickup_address="1 A St", dropoff_address="2 B St",
                 pickup_lat=MIAMI[0], pickup_lng=MIAMI[1], dropoff_lat=25.78, dropoff_lng=-80.2, fare=15.0,
                 vehicle_type="standard", status="completed", payment_status="paid", driver_earnings=earned,
                 started_at=when, completed_at=when, created_at=when,
                 is_airport=bool(airport_every and i % airport_every == 0))
        db.add(t)
        out.append(t)
    await db.commit()
    return out


async def _rate(db, trip, rider_id, stars, comment=None, when=None):
    db.add(Rating(trip_id=trip.id, from_user_id=rider_id, to_user_id=trip.driver_id, stars=stars,
                  comment=comment, created_at=when or datetime.now(timezone.utc)))
    await db.commit()


async def test_achievements_always_have_a_next_goal(db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    await _trips(db, rider.id, driver.id, 52, datetime(2025, 11, 1, tzinfo=timezone.utc), airport_every=4)
    data = await ach.achievements(db, driver.id, now=datetime(2026, 12, 11, tzinfo=timezone.utc), fresh=True)
    fam = {f["key"]: f for f in data["families"]}
    assert [e["n"] for e in fam["trips"]["earned"]] == [1, 50]
    assert fam["trips"]["next"] == {"n": 100, "progress": 52, "goal": 100}
    assert [e["n"] for e in fam["airports"]["earned"]] == [10]          # 13 airport trips
    assert fam["airports"]["next"]["n"] == 25
    assert [e["n"] for e in fam["years"]["earned"]] == [1]               # first trip 2025-11-01
    assert fam["years"]["next"]["n"] == 2
    assert fam["five_star"]["next"] == {"n": 25, "progress": 0, "goal": 25}


async def test_each_achievement_adds_100_points_once_in_its_month(db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    driver.drive_state, driver.average_rating = "FL", 4.95
    await db.commit()
    # 49 trips in November (before the program: no bonus), the 50th in December.
    await _trips(db, rider.id, driver.id, 49, datetime(2026, 11, 2, 15, tzinfo=timezone.utc), earned=0.01)
    await _trips(db, rider.id, driver.id, 1, datetime(2026, 12, 15, 18, tzinfo=timezone.utc), earned=0.01)
    st = await dl.driver_status(db, driver, now=datetime(2026, 12, 16, 15, tzinfo=timezone.utc), fresh=True)
    assert st["breakdown"]["achievements"] == 100, "the 50th trip, earned in December"
    assert st["points"] == 100


async def test_compliments_only_with_five_stars(client, db, test_rider, test_driver):
    rider, r_tok = test_rider
    driver, d_tok = test_driver
    t5, t4 = await _trips(db, rider.id, driver.id, 2, datetime(2026, 12, 1, tzinfo=timezone.utc))
    await _rate(db, t5, rider.id, 5)
    await _rate(db, t4, rider.id, 4)

    r = await client.post(f"/trips/{t5.id}/compliments", headers=_h(r_tok),
                          json={"compliments": ["clean_car", "friendly", "hacker", "friendly"]})
    assert r.status_code == 200, r.text
    assert r.json()["compliments"] == ["friendly", "clean_car"]
    again = await client.post(f"/trips/{t5.id}/compliments", headers=_h(r_tok), json={"compliments": ["music"]})
    assert again.status_code == 409
    four = await client.post(f"/trips/{t4.id}/compliments", headers=_h(r_tok), json={"compliments": ["music"]})
    assert four.status_code == 400
    by_driver = await client.post(f"/trips/{t5.id}/compliments", headers=_h(d_tok), json={"compliments": ["music"]})
    assert by_driver.status_code == 403

    me = await client.get("/driver-profile/me", headers=_h(d_tok))
    assert me.status_code == 200, me.text
    c = me.json()["compliments"]
    assert c["total"] == 2 and c["counts"]["friendly"] == 1 and c["counts"]["clean_car"] == 1


async def test_comments_are_anonymous_and_only_good_ones(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, d_tok = test_driver
    a, b, c = await _trips(db, rider.id, driver.id, 3, datetime(2026, 12, 1, tzinfo=timezone.utc))
    await _rate(db, a, rider.id, 5, "Muy amable")
    await _rate(db, b, rider.id, 2, "Llegó tarde")
    await _rate(db, c, rider.id, 4, "   ")
    body = (await client.get("/driver-profile/me", headers=_h(d_tok))).json()
    ratings = body["ratings"]
    assert ratings["count"] == 3 and ratings["distribution"]["2"] == 1
    assert [x["text"] for x in ratings["comments"]] == ["Muy amable"]
    assert set(ratings["comments"][0]) == {"stars", "text", "date"}, "no rider name or id"


async def test_about_you_never_carries_contact(client, db, test_driver):
    driver, tok = test_driver
    ok = await client.put("/driver-profile/me/about", headers=_h(tok),
                          json={"languages": ["es", "EN", "xx", "es"], "hometown": "  Barranquilla,   Colombia ",
                                "bio": "Me encanta la salsa."})
    assert ok.status_code == 200, ok.text
    assert ok.json()["about"] == {"languages": ["es", "en"], "hometown": "Barranquilla, Colombia",
                                  "bio": "Me encanta la salsa."}
    for bad in ("Llámame al 305 555 1234", "Sígueme en www.mipagina.com", "IG @jhon.driver"):
        r = await client.put("/driver-profile/me/about", headers=_h(tok), json={"bio": bad})
        assert r.status_code == 400, bad
    assert (await client.get("/driver-profile/me", headers=_h(tok))).json()["about"]["bio"] == "Me encanta la salsa."


async def test_rider_sees_only_the_public_card_of_their_driver(client, db, test_rider, test_driver):
    rider, r_tok = test_rider
    driver, _ = test_driver
    (trip,) = await _trips(db, rider.id, driver.id, 1, datetime(2026, 12, 1, tzinfo=timezone.utc))
    r = await client.get(f"/trips/{trip.id}/driver-profile", headers=_h(r_tok))
    assert r.status_code == 200, r.text
    card = r.json()
    assert card["first_name"] == driver.first_name and card["last_initial"] == "D."
    assert "phone" not in card and "last_name" not in card and card["trips"] == 1

    other = User(first_name="Otra", last_name="Persona", email="o@test.com", phone="+15550001111",
                 password_hash="x", role="rider", status="active", created_at=datetime.now(timezone.utc))
    db.add(other)
    await db.commit()
    import jwt as _jwt
    tok = _jwt.encode({"sub": str(other.id), "role": "rider", "type": "access"}, "test-jwt-secret", algorithm="HS256")
    assert (await client.get(f"/trips/{trip.id}/driver-profile", headers=_h(tok))).status_code == 403


async def test_only_drivers_have_a_profile(client, test_rider):
    _, r_tok = test_rider
    assert (await client.get("/driver-profile/me", headers=_h(r_tok))).status_code == 403


async def test_the_profile_car_is_never_an_archived_one(db, test_driver):
    # Owner 2026-12-20: driver 469's profile showed an archived Alfa Romeo
    # (still flagged is_active) instead of the Suburban he drives.
    from models.database import Vehicle
    from services import driver_profile
    driver, _ = test_driver
    now = datetime.now(timezone.utc)
    db.add(Vehicle(user_id=driver.id, make="Chevrolet", model="Suburban", year=2022,
                   plate="REAL1", is_active=True, approval_status="approved",
                   created_at=now - timedelta(days=30)))
    db.add(Vehicle(user_id=driver.id, make="Alfa Romeo", model="Stelvio", year=2025,
                   plate="OLD1", is_active=True, approval_status="approved",
                   archived_at=now - timedelta(days=5), created_at=now - timedelta(days=10)))
    await db.commit()
    car = await driver_profile._vehicle(db, driver.id)
    assert car["model"] == "Suburban" and car["plate"] == "REAL1"
