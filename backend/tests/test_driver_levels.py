"""Driver levels, Lyft-style (owner 2026-12-11): monthly points, the level
they earn, the one-level drop, the rating requirement, and the perks the
owner kept — support priority (Oro+), airport ties (Platino+), any tie and
a person in support (Elite). "Reservations earlier" was dropped on purpose.
"""
from datetime import datetime, timezone

import pytest
from sqlalchemy import select

from models.database import DispatchOffer, SupportChat, SupportMessage, Trip, User
from services import driver_levels as dl
from tests.conftest import _make_auth_headers
from tests.test_dispatch_trip_booking import _dispatch_headers

pytestmark = pytest.mark.asyncio

MIAMI = (25.7617, -80.1918)
NOW = datetime(2026, 12, 16, 15, 0, tzinfo=timezone.utc)  # Wed 10 AM in Miami


@pytest.fixture(autouse=True)
def _fresh_caches():
    dl.clear_caches()
    yield
    dl.clear_caches()


def _h(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


async def _trip(db, rider_id, driver_id, earned, started, *, completed=None, **extra):
    t = Trip(rider_id=rider_id, driver_id=driver_id, pickup_address="1 A St", dropoff_address="2 B St",
             pickup_lat=MIAMI[0], pickup_lng=MIAMI[1], dropoff_lat=25.78, dropoff_lng=-80.2,
             fare=earned / 0.7, vehicle_type="standard", status="completed", payment_status="paid",
             driver_earnings=earned, started_at=started, completed_at=completed or started,
             created_at=started, **extra)
    db.add(t)
    await db.commit()
    return t


async def _offers(db, driver_id, accepted, rejected, when):
    for i in range(accepted + rejected):
        db.add(DispatchOffer(trip_id=1, driver_id=driver_id,
                             status="accepted" if i < accepted else "rejected", created_at=when))
    await db.commit()


async def _setup(db, test_driver, rating=4.95):
    driver, token = test_driver
    driver.drive_state = "FL"
    driver.average_rating = rating
    await db.commit()
    return driver, token


async def test_points_peak_and_acceptance_bonus(db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = await _setup(db, test_driver)
    # Mon 7 AM in Miami = peak; Tue 1 PM = not.
    await _trip(db, rider.id, driver.id, 100.0, datetime(2026, 12, 14, 12, 0, tzinfo=timezone.utc))
    await _trip(db, rider.id, driver.id, 50.0, datetime(2026, 12, 15, 18, 0, tzinfo=timezone.utc))
    await _offers(db, driver.id, 9, 1, datetime(2026, 12, 10, tzinfo=timezone.utc))  # 90 %

    st = await dl.driver_status(db, driver, now=NOW, fresh=True)
    # 100 x2 +100 (bonus) = 300 ; 50 x1 +50 = 100 ; first trip ever = +100 (achievement)
    assert st["points"] == 500
    assert st["acceptance_bonus"] is True
    assert st["breakdown"] == {"base": 150.0, "peak": 100.0, "acceptance": 150.0, "achievements": 100, "trips": 2}
    assert st["level"] == "plata" and st["next_level"] == "oro" and st["points_to_next"] == 100
    assert st["days_left"] == 15  # Dec 16 -> 31
    week = {d["date"]: d["points"] for d in st["week"]}
    assert week["2026-12-14"] == 400 and week["2026-12-15"] == 100 and len(week) == 7


async def test_low_acceptance_means_no_bonus(db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = await _setup(db, test_driver)
    await _trip(db, rider.id, driver.id, 100.0, datetime(2026, 12, 15, 18, 0, tzinfo=timezone.utc))
    await _offers(db, driver.id, 8, 2, datetime(2026, 12, 10, tzinfo=timezone.utc))  # 80 %
    st = await dl.driver_status(db, driver, now=NOW, fresh=True)
    assert st["points"] == 200 and st["acceptance_bonus"] is False  # 100 + first-trip achievement


async def test_friday_and_saturday_nights_are_peak():
    from zoneinfo import ZoneInfo
    tz = ZoneInfo("America/New_York")
    assert dl.is_peak(datetime(2026, 12, 18, 22, 30, tzinfo=tz))   # Fri 10:30 PM
    assert dl.is_peak(datetime(2026, 12, 19, 1, 30, tzinfo=tz))    # Sat 1:30 AM
    assert dl.is_peak(datetime(2026, 12, 20, 1, 0, tzinfo=tz))     # Sun 1 AM
    assert not dl.is_peak(datetime(2026, 12, 20, 22, 0, tzinfo=tz))  # Sun 10 PM
    assert not dl.is_peak(datetime(2026, 12, 19, 7, 0, tzinfo=tz))   # Sat 7 AM
    assert dl.is_peak(datetime(2026, 12, 18, 17, 0, tzinfo=tz))    # Fri 5 PM


async def test_reaching_the_points_moves_up_the_same_day(db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = await _setup(db, test_driver)
    await _trip(db, rider.id, driver.id, 400.0, datetime(2026, 12, 15, 18, 0, tzinfo=timezone.utc))
    st = await dl.driver_status(db, driver, now=NOW, fresh=True)
    assert st["points"] == 900 and st["level"] == "oro"   # 400 + 400 bonus (no offers = bonus) + 100 first trip
    assert st["next_month_level"] == "oro" and st["kept_through"] == "2027-01-31"


async def test_rating_requirement_caps_the_level(db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = await _setup(db, test_driver, rating=4.79)
    await _trip(db, rider.id, driver.id, 400.0, datetime(2026, 12, 15, 18, 0, tzinfo=timezone.utc))
    st = await dl.driver_status(db, driver, now=NOW, fresh=True)
    assert st["points"] == 900 and st["level"] == "plata"
    assert st["next_rating"] == 4.80 and st["next_rating_ok"] is False


async def test_december_starts_from_november_and_drops_one_level(db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = await _setup(db, test_driver)
    # November: 1,600 earned -> 3,200 points -> December starts Elite.
    await _trip(db, rider.id, driver.id, 1600.0, datetime(2026, 11, 20, 18, 0, tzinfo=timezone.utc))
    st = await dl.driver_status(db, driver, now=NOW, fresh=True)
    assert st["month_start_level"] == "elite" and st["level"] == "elite" and st["points"] == 0
    assert st["next_month_level"] == "platino"
    assert st["kept_through"] == "2026-12-31"

    # January with nothing done in December: one level down, not to Plata.
    dl.clear_caches()
    jan = await dl.driver_status(db, driver, now=datetime(2027, 1, 10, 17, 0, tzinfo=timezone.utc), fresh=True)
    assert jan["month_start_level"] == "platino" and jan["level"] == "platino"


async def test_test_rider_and_excluded_trips_earn_nothing(db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = await _setup(db, test_driver)
    when = datetime(2026, 12, 15, 18, 0, tzinfo=timezone.utc)
    await _trip(db, rider.id, driver.id, 300.0, when, funding_source="review_test")
    await _trip(db, rider.id, driver.id, 300.0, when, payout_excluded=True)
    await _trip(db, rider.id, driver.id, 10.0, when)
    st = await dl.driver_status(db, driver, now=NOW, fresh=True)
    assert st["points"] == 120  # 10 + 10 bonus + the first COUNTED trip's achievement


async def test_levels_me_endpoint(client, db, test_rider, test_driver):
    _, rider_tok = test_rider
    driver, tok = await _setup(db, test_driver)
    r = await client.get("/levels/me", headers=_h(tok))
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["level"] in dl.LEVELS and [x["key"] for x in body["levels"]] == list(dl.LEVELS)
    assert (await client.get("/levels/me", headers=_h(rider_tok))).status_code == 403


async def test_stats_carry_the_monthly_level(client, db, test_driver):
    driver, tok = await _setup(db, test_driver)
    r = await client.get(f"/drivers/{driver.id}/stats", headers=_h(tok))
    assert r.status_code == 200, r.text
    assert r.json()["level"] == "plata"
    assert "cruise_level" in r.json(), "older builds still read it"


# ── dispatch ties ───────────────────────────────────────────────────────

class _D:
    def __init__(self, i, lat, lng, acc=100):
        self.id, self.lat, self.lng, self.role = i, lat, lng, "driver"
        self.offers_accepted, self.offers_rejected, self.offers_expired = acc, 100 - acc, 0


async def test_priority_only_reorders_inside_a_tie():
    import routers.dispatch as disp
    a = _D(1, 25.7620, -80.1920, acc=100)       # same 1 km bucket as b
    b = _D(2, 25.7625, -80.1922, acc=50)
    far = _D(3, 25.80, -80.19, acc=100)          # ~4 km: its own bucket
    order = disp._prioritize_by_acceptance([a, b, far], *MIAMI, {2: 1, 3: 1})
    assert [d.id for d in order] == [2, 1, 3], "Elite b jumps a only inside the tie; far stays last"
    assert [d.id for d in disp._prioritize_by_acceptance([a, b, far], *MIAMI)] == [1, 2, 3]


async def test_airport_ties_favour_platino_any_tie_favours_elite(monkeypatch):
    import routers.dispatch as disp
    levels = {1: dl.PLATA, 2: dl.PLATINO, 3: dl.ELITE}

    async def _levels(drivers, timeout_s=2.0):
        return {d.id: levels[d.id] for d in drivers}
    monkeypatch.setattr(dl, "levels_of", _levels)
    town = (25.7617, -80.1918)
    fll = (26.0726, -80.1527)
    ds = lambda c: [_D(1, c[0], c[1]), _D(2, c[0] + .0003, c[1]), _D(3, c[0] + .0006, c[1])]  # noqa: E731
    assert await disp._level_tie_priority(ds(town), *town) == {3: 1}
    assert await disp._level_tie_priority(ds(fll), *fll) == {2: 1, 3: 1}


# ── support ─────────────────────────────────────────────────────────────

async def test_elite_driver_talks_to_a_person_from_the_start(client, db, test_driver, monkeypatch):
    driver, tok = await _setup(db, test_driver)

    async def _elite(db_, d):
        return dl.ELITE
    monkeypatch.setattr(dl, "level_of", _elite)
    r = await client.post("/support/chats", headers=_h(tok), json={"locale": "es"})
    assert r.status_code == 200, r.text
    chat_id = r.json()["id"]
    chat = (await db.execute(select(SupportChat).where(SupportChat.id == chat_id))).scalar_one()
    await db.refresh(chat)
    assert chat.bot_phase == "dispatch_takeover"
    msgs = (await db.execute(select(SupportMessage).where(SupportMessage.chat_id == chat_id))).scalars().all()
    assert [m.sender_role for m in msgs] == ["system"]
    assert "persona" in msgs[0].message and "dispatch" not in msgs[0].message.lower()


async def test_plata_driver_still_gets_the_bot(client, db, test_driver):
    driver, tok = await _setup(db, test_driver)
    r = await client.post("/support/chats", headers=_h(tok), json={"locale": "es"})
    assert r.status_code == 200, r.text
    chat = (await db.execute(select(SupportChat).where(SupportChat.id == r.json()["id"]))).scalar_one()
    assert chat.bot_phase == "welcome"


async def test_inbox_puts_oro_and_up_first(client, db, test_rider, test_driver, monkeypatch):
    driver, _ = await _setup(db, test_driver)
    rider, _ = test_rider
    for uid in (driver.id, rider.id):
        db.add(SupportChat(user_id=uid, subject="x", status="open", bot_phase="escalated"))
    await db.commit()

    async def _levels(drivers, timeout_s=2.0):
        return {d.id: dl.PLATINO for d in drivers}
    monkeypatch.setattr(dl, "levels_of", _levels)
    r = await client.get("/admin/support/inbox", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    rows = {c["user_id"]: c for c in r.json()["chats"]}
    assert rows[driver.id]["level"] == "platino" and rows[driver.id]["priority"] == 1
    assert rows[rider.id]["level"] is None and rows[rider.id]["priority"] == 0


async def test_user_is_counted_once(db, test_driver):
    """level_of never raises and a rider is always Plata."""
    driver, _ = await _setup(db, test_driver)
    rider = User(first_name="R", role="rider")
    assert await dl.level_of(db, rider) == dl.PLATA
    assert await dl.level_of(db, driver) == dl.PLATA
