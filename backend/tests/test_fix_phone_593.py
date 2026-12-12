"""The one-time fix for Frances (#593, owner 2026-12-12 "arréglalo tú"): the
number moves from the empty account phone login opened (#630) to hers — and
only while the data is still exactly that."""
from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import select

from models.database import Trip, User
from services import fix_phone_593 as fix
from utils.security import pwd


@pytest.fixture(autouse=True)
def _use_test_db(monkeypatch, db):
    """fix_once opens its own session: hand it the test one."""
    import models.database as database

    class _Ctx:
        async def __aenter__(self):
            return db

        async def __aexit__(self, *a):
            return False

    monkeypatch.setattr(database, "SessionLocal", lambda: _Ctx())
    import sys
    monkeypatch.setitem(sys.modules, "firestore_sync", type(sys)("firestore_sync"))
    sys.modules["firestore_sync"].sync_client = lambda **k: True


async def _user(db, uid, phone, *, created_days_ago, role="rider", first="Frances"):
    u = User(id=uid, first_name=first, last_name="Blue", email=None, phone=phone,
             password_hash=pwd.hash("x"), role=role, status="active",
             created_at=datetime.now(timezone.utc) - timedelta(days=created_days_ago))
    db.add(u)
    await db.commit()
    return u


async def _phones(db):
    rows = (await db.execute(select(User.id, User.phone).where(User.id.in_([593, 630])))).all()
    return dict(rows)


@pytest.mark.asyncio
async def test_the_number_moves_to_frances(db):
    await _user(db, 593, "+3854612042", created_days_ago=30)
    await _user(db, 630, "+13854612042", created_days_ago=10, first="")
    assert await fix.fix_once() is True
    assert await _phones(db) == {593: "+13854612042", 630: None}
    # Twice is a no-op.
    assert await fix.fix_once() is False


@pytest.mark.asyncio
async def test_an_account_with_trips_is_left_alone(db):
    await _user(db, 593, "+3854612042", created_days_ago=30)
    await _user(db, 630, "+13854612042", created_days_ago=10)
    db.add(Trip(rider_id=630, pickup_address="a", dropoff_address="b",
                pickup_lat=25.0, pickup_lng=-80.0, dropoff_lat=25.1, dropoff_lng=-80.1,
                fare=10.0, vehicle_type="standard", status="completed"))
    await db.commit()
    assert await fix.fix_once() is False
    assert await _phones(db) == {593: "+3854612042", 630: "+13854612042"}


@pytest.mark.asyncio
async def test_other_data_is_left_alone(db):
    await _user(db, 593, "+13055550000", created_days_ago=30)   # another number
    await _user(db, 630, "+13854612042", created_days_ago=10)
    assert await fix.fix_once() is False
    assert await _phones(db) == {593: "+13055550000", 630: "+13854612042"}
