"""The new-scheduled-ride push fan-out (user spec 2026-09-27).

Used to be ONE topic message to `drivers_available`: every subscribed
device in the country, with fare + addresses in the body. Now it is a
per-driver send — only drivers of the ride's STATE whose tier can serve it,
with a bare body ("Open to accept the ride"). These tests pin the strict
same-state audience and the payload contract the app's tap handler routes on.
"""

from datetime import datetime, timedelta, timezone

import pytest

import services.scheduled_broadcast as sb
from main import Trip, User
from models.database import Vehicle

pytestmark = pytest.mark.asyncio


@pytest.fixture
def fcm_spy(monkeypatch):
    calls = []

    async def fake(token=None, title=None, body=None, data=None, **kw):
        calls.append({"token": token, "title": title, "body": body, "data": data,
                      "title_en": kw.get("title_en"), "body_en": kw.get("body_en"),
                      "locale": kw.get("locale")})

    monkeypatch.setattr(sb, "_send_fcm_push_async", fake)
    return calls


@pytest.fixture
def state_fake(monkeypatch):
    """Deterministic _state_for: lat >= 40 is 'TX', below is 'AL'."""

    async def fake(lat, lng):
        if lat is None or lng is None:
            return None
        return "TX" if lat >= 40 else "AL"

    import routers.dispatch as disp
    monkeypatch.setattr(disp, "_state_for", fake)
    return fake


async def _driver(db, *, email, lat=33.0, approved=True, tier="standard",
                  token="tok"):
    u = User(
        first_name="Dee",
        last_name="Driver",
        email=email,
        phone=None,
        password_hash="x",
        role="driver",
        status="active",
        is_verified=approved,
        verification_status="approved" if approved else "none",
        lat=lat,
        lng=-86.4,
        fcm_token=token,
        created_at=datetime.now(timezone.utc),
    )
    db.add(u)
    await db.commit()
    await db.refresh(u)
    db.add(Vehicle(
        user_id=u.id, make="Toyota", model="Camry", year=2021,
        plate=f"PL{u.id}", vehicle_type=tier, is_active=True,
    ))
    await db.commit()
    return u


async def _scheduled_trip(db, *, rider_id, pickup_lat=33.2, pickup_lng=-86.5,
                          vtype="standard", status="scheduled"):
    now = datetime.now(timezone.utc)
    t = Trip(
        rider_id=rider_id,
        pickup_address="100 Main St",
        dropoff_address="200 Oak Ave",
        pickup_lat=pickup_lat,
        pickup_lng=pickup_lng,
        dropoff_lat=33.6,
        dropoff_lng=-86.6,
        fare=30.0,
        vehicle_type=vtype,
        status=status,
        scheduled_at=now + timedelta(hours=5),
        created_at=now,
    )
    db.add(t)
    await db.commit()
    await db.refresh(t)
    return t


def _tokens(calls):
    return {c["token"] for c in calls}


async def test_only_same_state_drivers_are_notified(db, fcm_spy, state_fake):
    """The headline ask: no cross-state spam."""
    same = await _driver(db, email="al@test.com", lat=33.0, token="tok-al")
    other = await _driver(db, email="tx@test.com", lat=41.0, token="tok-tx")
    trip = await _scheduled_trip(db, rider_id=999, pickup_lat=33.2)  # AL

    await sb.notify_new_scheduled_ride(trip.id)

    assert _tokens(fcm_spy) == {"tok-al"}
    assert same.id != other.id  # both really existed


async def test_body_is_bare_and_payload_routes(db, fcm_spy, state_fake):
    """No fare, no addresses — and the tap handler gets what it routes on."""
    await _driver(db, email="al2@test.com", lat=33.0, token="tok-al2")
    trip = await _scheduled_trip(db, rider_id=999, pickup_lat=33.2)

    await sb.notify_new_scheduled_ride(trip.id)

    assert len(fcm_spy) == 1
    call = fcm_spy[0]
    # Phone-language contract (2026-10-05): the bare copy goes out in the
    # recipient's language — Spanish default (title/body), English via the
    # service's title_en/body_en. Both stay bare: no fare, no addresses.
    assert call["title"] == "Nuevo viaje programado disponible"
    assert call["body"] == "Abre la app para aceptar el viaje"
    assert call["title_en"] == "New Scheduled Ride Available"
    assert call["body_en"] == "Open to accept the ride"
    assert call["locale"] == "es"
    assert "Main St" not in call["body"] and "Oak Ave" not in call["body"]
    assert "$" not in call["body"] and "$" not in call["body_en"]
    assert call["data"] == {"type": "scheduled_ride", "trip_id": str(trip.id)}


async def test_unapproved_wrong_tier_and_tokenless_excluded(
    db, fcm_spy, state_fake
):
    """Same audience as the browse: approved + tier-eligible + reachable."""
    await _driver(db, email="pending@test.com", lat=33.0, approved=False,
                  token="tok-pending")
    await _driver(db, email="std@test.com", lat=33.0, tier="standard",
                  token="tok-std")
    await _driver(db, email="blk@test.com", lat=33.0, tier="black",
                  token="tok-blk")
    await _driver(db, email="notok@test.com", lat=33.0, token=None)
    trip = await _scheduled_trip(db, rider_id=999, pickup_lat=33.2,
                                 vtype="black")

    await sb.notify_new_scheduled_ride(trip.id)

    assert _tokens(fcm_spy) == {"tok-blk"}


async def test_unknown_pickup_state_notifies_nobody(db, fcm_spy, state_fake):
    """An unresolved pickup can never justify a cross-state notification."""
    await _driver(db, email="al3@test.com", lat=33.0, token="tok-al3")
    await _driver(db, email="tx3@test.com", lat=41.0, token="tok-tx3")
    now = datetime.now(timezone.utc)
    t = Trip(
        rider_id=999,
        pickup_address="100 Main St",
        dropoff_address="200 Oak Ave",
        pickup_lat=0,
        pickup_lng=0,
        dropoff_lat=33.6,
        dropoff_lng=-86.6,
        fare=30.0,
        vehicle_type="standard",
        status="scheduled",
        scheduled_at=now + timedelta(hours=5),
        created_at=now,
    )
    db.add(t)
    await db.commit()
    await db.refresh(t)

    await sb.notify_new_scheduled_ride(t.id)

    assert fcm_spy == []


async def test_unknown_driver_state_is_not_notified(db, fcm_spy, state_fake):
    await _driver(db, email="unknown@test.com", lat=None, token="tok-unknown")
    await _driver(db, email="known@test.com", lat=33.0, token="tok-known")
    trip = await _scheduled_trip(db, rider_id=999, pickup_lat=33.2)

    await sb.notify_new_scheduled_ride(trip.id)

    assert _tokens(fcm_spy) == {"tok-known"}


async def test_non_scheduled_trip_sends_nothing(db, fcm_spy, state_fake):
    await _driver(db, email="al4@test.com", lat=33.0, token="tok-al4")
    trip = await _scheduled_trip(db, rider_id=999, pickup_lat=33.2,
                                 status="cancelled")

    await sb.notify_new_scheduled_ride(trip.id)

    assert fcm_spy == []


async def test_only_drivers_within_50_km_are_notified(db, fcm_spy, state_fake):
    """Owner 2026-11-16 ("como Lyft", by region): it used to reach the whole
    state. Now only drivers within 50 km of the pickup — the same radius in
    which the app's reservations board lists the ride."""
    near = await _driver(db, email="near@test.com", lat=33.0, token="tok-near")  # ~24 km
    await _driver(db, email="far@test.com", lat=34.0, token="tok-far")  # same state, ~90 km
    trip = await _scheduled_trip(db, rider_id=999)

    await sb.notify_new_scheduled_ride(trip.id)

    assert _tokens(fcm_spy) == {"tok-near"}
    assert near.id


async def test_a_ride_back_on_the_board_this_close_says_when(db, fcm_spy, state_fake):
    """Owner 2026-11-17: "que en 1 hora es la reserva" — the push says when
    the pickup is (the pickup's own clock), still no fare and no address."""
    await _driver(db, email="soon@test.com", lat=33.0, token="tok-soon")
    trip = await _scheduled_trip(db, rider_id=999, pickup_lat=33.2)
    trip.scheduled_at = datetime.now(timezone.utc) + timedelta(minutes=59)
    await db.commit()

    await sb.notify_new_scheduled_ride(trip.id)

    [call] = fcm_spy
    assert call["title"] == "Reserva disponible en 1 hora"
    assert call["title_en"] == "Reserved ride available in 1 hour"
    assert call["body"].startswith("Recogida a las ") and call["body"].endswith("Conéctate y tómala en la app.")
    assert call["body_en"].startswith("Pickup at ") and call["body_en"].endswith("Go online and take it in the app.")
    assert call["body"].split("a las ")[1].split(".")[0].endswith(("AM", "PM"))
    assert "$" not in call["body"] and "Main St" not in call["body"]

    fcm_spy.clear()
    trip.scheduled_at = datetime.now(timezone.utc) + timedelta(minutes=20, seconds=10)
    await db.commit()
    await sb.notify_new_scheduled_ride(trip.id)
    assert fcm_spy[0]["title"] == "Reserva disponible en 20 min"


async def test_log_says_why_each_driver_was_skipped(db, fcm_spy, state_fake, caplog):
    """2026-11-30, reserva #840: the line said "notified 0" and nobody could
    tell the one driver in reach had the wrong car."""
    import logging
    await _driver(db, email="why-sedan@test.com", tier="standard", token="tok-sedan")
    t = await _scheduled_trip(db, rider_id=999, vtype="premium")
    with caplog.at_level(logging.INFO):
        await sb.notify_new_scheduled_ride(t.id)
    assert fcm_spy == []
    line = next(r.getMessage() for r in caplog.records if "[ScheduledPush]" in r.getMessage())
    assert "(premium)" in line and "1 wrong car tier" in line, line


def test_dead_iphone_token_is_recognised():
    """FCM answers "NotRegistered" for an iPhone whose app is gone; the
    cleanup only knew the other two spellings, so the dead token stayed and
    every push to it "succeeded" in the count."""
    from services.fcm_service import _is_dead_token_error
    assert _is_dead_token_error(Exception("NotRegistered"), "NotRegistered")
    assert _is_dead_token_error(Exception("x"), "Requested entity was not found.")
    assert not _is_dead_token_error(Exception("x"), "Internal error")

    class UnregisteredError(Exception):
        pass
    assert _is_dead_token_error(UnregisteredError("whatever"), "whatever")


async def test_opened_to_every_category_reaches_the_other_cars_once(db, fcm_spy, state_fake):
    """Dispatch opened a Premium reservation to every category: the Standard
    car hears about it now, the Premium one (who already did) does not hear
    it twice, and a driver with no car at all never does."""
    from services.reservation_all_tiers import set_open
    await _driver(db, email="open-std@test.com", tier="standard", token="tok-std")
    await _driver(db, email="open-prem@test.com", tier="premium", token="tok-prem")
    t = await _scheduled_trip(db, rider_id=999, vtype="premium")
    await set_open(db, t.id, True)
    await db.commit()

    await sb.notify_new_scheduled_ride(t.id, only_other_tiers=True)
    assert _tokens(fcm_spy) == {"tok-std"}

    fcm_spy.clear()
    await sb.notify_new_scheduled_ride(t.id)
    assert _tokens(fcm_spy) == {"tok-std", "tok-prem"}, "a later release tells every car"


async def test_a_driver_who_never_went_online_counts_by_the_state_he_registered_in(
        db, fcm_spy, state_fake):
    """2026-11-30 (owner: "hay 9 conductores aprobados en alabama"): the
    panel counts drivers by drive_state; the push skipped every driver with
    no position — the ones who never went online — so most of them never
    heard of any reservation."""
    al = await _driver(db, email="nopos-al@test.com", token="tok-nopos-al")
    fl = await _driver(db, email="nopos-fl@test.com", token="tok-nopos-fl")
    for u, st in ((al, "AL"), (fl, "FL")):
        u.lat = None
        u.lng = None
        u.drive_state = st
    await db.commit()
    trip = await _scheduled_trip(db, rider_id=999)  # pickup in AL

    await sb.notify_new_scheduled_ride(trip.id)
    assert _tokens(fcm_spy) == {"tok-nopos-al"}
