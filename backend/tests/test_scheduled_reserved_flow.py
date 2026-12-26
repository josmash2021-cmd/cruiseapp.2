"""Reserved scheduled rides — dispatcher end-to-end (2026-08-23).

A driver who CLAIMED a reservation (status scheduled_accepted/scheduled_active,
driver_id set) never entered the unclaimed dispatch pass, so at ride time the
trip depended on the driver manually starting it. The dispatcher now owns the
reserved lifecycle:

  (a) reserved + driver online at window -> DIRECT assignment (canonical
      "accepted", driver_assigned_at stamped) with NO DispatchOffer to accept;
  (b) reserved + driver offline at window -> reservation released
      (driver_id NULL, status "scheduled", stale accepted offer cancelled) so
      the normal cascade can take it, rider gets the existing
      scheduled_driver_dropped push;
  (c) 30-min go-online reminder is sent exactly once (trip.reminder_sent_at);
  (d) unclaimed scheduled rides are untouched by this pass.
"""

from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import select

import main
from main import Trip, DispatchOffer, User

pytestmark = pytest.mark.asyncio


def _reserved_trip(rider_id, driver_id, minutes_out, **kw):
    now = datetime.now(timezone.utc)
    trip = Trip(
        rider_id=rider_id,
        driver_id=driver_id,
        pickup_address="123 Test St",
        dropoff_address="456 Dest Ave",
        pickup_lat=25.7617,
        pickup_lng=-80.1918,
        dropoff_lat=25.7750,
        dropoff_lng=-80.2000,
        fare=30.0,
        vehicle_type="standard",
        status="scheduled_accepted",
        scheduled_at=now + timedelta(minutes=minutes_out),
        created_at=now - timedelta(hours=3),
    )
    for k, v in kw.items():
        setattr(trip, k, v)
    return trip


@pytest.fixture
def fcm_spy(monkeypatch):
    calls = []
    monkeypatch.setattr(
        main, "_send_fcm_push",
        lambda token=None, title=None, body=None, data=None, **kw: calls.append(
            {"token": token, "title": title, "body": body, "data": data}
        ),
    )
    return calls


async def _run_pass(db):
    await main._dispatch_reserved_scheduled_rides(db, datetime.now(timezone.utc))


async def test_reserved_online_driver_gets_direct_assignment(
    db, test_rider, test_driver, fcm_spy, monkeypatch
):
    """(a) reserved + online -> assigned directly, no pending offer — now
    only the FALLBACK when the confirm offer could not be sent (owner
    2026-11-03; the confirm flow is test_reservation_confirm_offer.py). 14 min
    out the offer is due whatever his drive (never later than 15 min)."""
    from routers import dispatch as D

    async def _send_fails(*_a, **_k):
        raise RuntimeError("offer could not be sent")

    monkeypatch.setattr(D, "send_reservation_confirm_offer", _send_fails)
    rider, _ = test_rider
    driver, _ = test_driver
    driver.is_online = True
    driver.last_active_at = datetime.now(timezone.utc)

    trip = _reserved_trip(rider.id, driver.id, minutes_out=14)
    db.add(trip)
    await db.commit()
    await db.refresh(trip)
    # The claim wrote an already-ACCEPTED offer — it must not become pending.
    db.add(DispatchOffer(trip_id=trip.id, driver_id=driver.id, status="accepted"))
    await db.commit()

    await _run_pass(db)

    await db.refresh(trip)
    assert trip.status == "accepted"
    assert trip.driver_id == driver.id
    assert trip.driver_assigned_at is not None

    offers = (await db.execute(
        select(DispatchOffer).where(DispatchOffer.trip_id == trip.id)
    )).scalars().all()
    assert all(o.status != "pending" for o in offers), (
        "direct assignment must NOT leave an offer to accept"
    )

    driver_pushes = [c for c in fcm_spy if c["token"] == driver.fcm_token]
    assert any(c["data"]["type"] == "driver_assigned" for c in driver_pushes), (
        f"reserving driver should get the 'reservation starts now' push: {fcm_spy}"
    )
    # The rider must NOT get a new push type at activation.
    assert all(c["token"] != rider.fcm_token for c in fcm_spy if rider.fcm_token)


async def test_reserved_driver_out_of_state_releases_instead_of_assigning(
    db, test_rider, test_driver, fcm_spy
):
    """2026-10-02, user report: claimed in-state, but the driver crossed a
    state line before the window — released to the in-state pool, never
    directly assigned."""
    from routers import dispatch as D

    rider, _ = test_rider
    driver, _ = test_driver
    rider.fcm_token = "rider-fcm-token"
    driver.is_online = True
    driver.last_active_at = datetime.now(timezone.utc)
    AL = (33.5186, -86.8104)   # pickup (Alabama)
    FL = (25.7617, -80.1918)   # where the driver actually stands (Miami)
    try:
        D._state_cache[D._state_cell(*AL)] = "AL"
        D._state_cache[D._state_cell(*FL)] = "FL"

        trip = _reserved_trip(rider.id, driver.id, minutes_out=20,
                              pickup_lat=AL[0], pickup_lng=AL[1])
        db.add(trip)
        await db.commit()

        await _run_pass(db)

        await db.refresh(trip)
        assert trip.status == "scheduled"
        assert trip.driver_id is None, (
            "a driver standing in another state must NOT be directly assigned"
        )
        assigned_pushes = [
            c for c in fcm_spy
            if c["token"] == driver.fcm_token
            and c["data"].get("type") == "driver_assigned"
        ]
        assert not assigned_pushes
        # The rider hears the usual "back to the marketplace" instead.
        assert any(
            c["token"] == rider.fcm_token
            and c["data"].get("type") == "scheduled_driver_dropped"
            for c in fcm_spy
        )
    finally:
        D._state_cache.clear()


async def test_reserved_offline_driver_releases_to_cascade(
    db, test_rider, test_driver, fcm_spy
):
    """(b) reserved + offline at window -> driver_id NULL, trip back to
    'scheduled', stale accepted offer cancelled, rider gets the existing
    scheduled_driver_dropped push."""
    rider, _ = test_rider
    driver, _ = test_driver
    rider.fcm_token = "rider-fcm-token"
    driver.is_online = False
    driver.last_active_at = datetime.now(timezone.utc) - timedelta(hours=2)

    trip = _reserved_trip(rider.id, driver.id, minutes_out=20)
    db.add(trip)
    await db.commit()
    await db.refresh(trip)
    db.add(DispatchOffer(trip_id=trip.id, driver_id=driver.id, status="accepted"))
    await db.commit()

    await _run_pass(db)

    await db.refresh(trip)
    assert trip.driver_id is None
    assert trip.status == "scheduled", (
        "released reservation must re-enter the normal unclaimed dispatch"
    )

    offers = (await db.execute(
        select(DispatchOffer).where(DispatchOffer.trip_id == trip.id)
    )).scalars().all()
    assert not any(o.status in ("accepted", "pending") for o in offers), (
        "the claim's accepted offer would block accept_offer's "
        "'already accepted by another driver' guard for the next driver"
    )
    # 2026-10-31: the released driver's row is the "not for you" marker.
    assert any(o.driver_id == driver.id and o.status == "released_offline"
               for o in offers)

    assert any(
        c["token"] == "rider-fcm-token"
        and c["data"]["type"] == "scheduled_driver_dropped"
        for c in fcm_spy
    ), f"rider should get the existing driver-dropped push: {fcm_spy}"
    # No assignment push to the offline driver.
    assert all(
        c["data"]["type"] != "driver_assigned" for c in fcm_spy
    )


async def test_go_online_reminder_sent_exactly_once(
    db, test_rider, test_driver, fcm_spy
):
    """(c) The go-online reminder fires once — 15 min BEFORE the 30-minute
    deadline (45 min out; owner 2026-12-10, "como Lyft") — and a second pass
    does not re-send."""
    rider, _ = test_rider
    driver, _ = test_driver
    driver.is_online = False
    driver.last_active_at = datetime.now(timezone.utc) - timedelta(hours=2)

    trip = _reserved_trip(rider.id, driver.id, minutes_out=45)
    db.add(trip)
    await db.commit()
    await db.refresh(trip)

    # 45 min out -> reminder window (deadline at 30).
    trip.scheduled_at = datetime.now(timezone.utc) + timedelta(minutes=45)
    await db.commit()

    await _run_pass(db)
    await db.refresh(trip)
    assert trip.reminder_sent_at is not None
    reminders = [
        c for c in fcm_spy
        if c["data"].get("reminder") == "go_online"
    ]
    assert len(reminders) == 1, fcm_spy

    # Second pass (reminder_sent_at already set) -> no re-send.
    await _run_pass(db)
    reminders = [
        c for c in fcm_spy
        if c["data"].get("reminder") == "go_online"
    ]
    assert len(reminders) == 1, f"reminder re-sent: {fcm_spy}"


async def test_a_far_offline_driver_is_reminded_before_he_has_to_leave(
    db, test_rider, test_driver, fcm_spy, monkeypatch
):
    """Owner 2026-12-26: "siempre debe de guiarlo para que llegue 10 minutos
    antes". 50 minutes away he has to leave 60 min out, so the reminder goes
    15 min before that — not at 45 min out, when he is already late — and it
    says how far he is and when to leave."""
    rider, _ = test_rider
    driver, _ = test_driver
    driver.is_online = False
    driver.fcm_token = "tok"

    async def _far(d, t):
        return 50.0
    monkeypatch.setattr(main, "_minutes_to_pickup", _far)

    trip = _reserved_trip(rider.id, driver.id, minutes_out=80)
    db.add(trip)
    await db.commit()
    await _run_pass(db)
    await db.refresh(trip)
    assert trip.reminder_sent_at is None, "80 min out: 20 min before leaving, not yet"

    trip.scheduled_at = datetime.now(timezone.utc) + timedelta(minutes=75)
    await db.commit()
    await _run_pass(db)
    await db.refresh(trip)
    assert trip.reminder_sent_at is not None
    sent = [c for c in fcm_spy if c["data"].get("reminder") == "go_online"]
    assert len(sent) == 1, fcm_spy
    await db.refresh(trip)
    assert trip.status == "scheduled_accepted" and trip.driver_id == driver.id


# ── "Si no está o no llega a tiempo, sí" (owner 2026-12-26) ──

async def test_far_and_still_offline_at_his_leave_time_loses_it_then(
    db, test_rider, test_driver, fcm_spy, monkeypatch
):
    """50 minutes away he has to leave 60 min out. Still offline then — and
    told at least 10 minutes before — the ride goes back to the board at
    once, not at the 30-minute deadline when nobody else has time left."""
    rider, _ = test_rider
    driver, _ = test_driver
    driver.is_online = False

    async def _far(d, t):
        return 50.0
    monkeypatch.setattr(main, "_minutes_to_pickup", _far)

    trip = _reserved_trip(rider.id, driver.id, minutes_out=75)
    db.add(trip)
    await db.commit()
    await _run_pass(db)                      # the reminder goes now
    await db.refresh(trip)
    assert trip.reminder_sent_at is not None and trip.driver_id == driver.id

    # 62 min out: his time to leave has not come.
    trip.scheduled_at = datetime.now(timezone.utc) + timedelta(minutes=62)
    trip.reminder_sent_at = datetime.now(timezone.utc) - timedelta(minutes=13)
    await db.commit()
    await _run_pass(db)
    await db.refresh(trip)
    assert trip.driver_id == driver.id, "62 min out: still his"

    # 59 min out, reminded 16 minutes ago, still offline.
    trip.scheduled_at = datetime.now(timezone.utc) + timedelta(minutes=59)
    trip.reminder_sent_at = datetime.now(timezone.utc) - timedelta(minutes=16)
    await db.commit()
    await _run_pass(db)
    await db.refresh(trip)
    assert trip.status == "scheduled" and trip.driver_id is None
    assert trip.reminder_sent_at is None, "the next holder gets his own reminder"


async def test_he_always_gets_10_minutes_after_the_reminder(
    db, test_rider, test_driver, fcm_spy, monkeypatch
):
    """He took it late, offline and far: the reminder goes at once and the
    ride is not taken from him on the same breath."""
    rider, _ = test_rider
    driver, _ = test_driver
    driver.is_online = False

    async def _far(d, t):
        return 50.0
    monkeypatch.setattr(main, "_minutes_to_pickup", _far)

    trip = _reserved_trip(rider.id, driver.id, minutes_out=55)
    db.add(trip)
    await db.commit()
    await _run_pass(db)
    await db.refresh(trip)
    assert trip.reminder_sent_at is not None
    assert trip.driver_id == driver.id, "past his leave time, but only just told"
    await _run_pass(db)
    await db.refresh(trip)
    assert trip.driver_id == driver.id


async def test_close_and_offline_keeps_it_until_the_30_minute_deadline(
    db, test_rider, test_driver, fcm_spy, monkeypatch
):
    rider, _ = test_rider
    driver, _ = test_driver
    driver.is_online = False

    async def _near(d, t):
        return 8.0
    monkeypatch.setattr(main, "_minutes_to_pickup", _near)

    trip = _reserved_trip(rider.id, driver.id, minutes_out=33)
    trip.reminder_sent_at = datetime.now(timezone.utc) - timedelta(minutes=20)
    db.add(trip)
    await db.commit()
    await _run_pass(db)
    await db.refresh(trip)
    assert trip.driver_id == driver.id, "8 min away: the 30-minute rule is his deadline"


async def test_a_new_holder_is_reminded_even_if_the_last_one_was(
    db, test_rider, test_driver, fcm_spy
):
    """The stamp on the trip was the last holder's: the driver who took the
    ride after it must still get his reminder."""
    rider, _ = test_rider
    driver, _ = test_driver
    driver.is_online = False

    trip = _reserved_trip(rider.id, driver.id, minutes_out=45)
    trip.reminder_sent_at = datetime.now(timezone.utc) - timedelta(hours=2)
    db.add(trip)
    await db.commit()
    await db.refresh(trip)
    db.add(DispatchOffer(trip_id=trip.id, driver_id=driver.id, status="accepted"))
    await db.commit()

    await _run_pass(db)
    sent = [c for c in fcm_spy if c["data"].get("reminder") == "go_online"]
    assert len(sent) == 1, fcm_spy


def test_cannot_make_it_only_with_time_left_to_find_another():
    late = main.reservation_cannot_make_it
    assert late(100, 90) is True, "100 min away, 90 to go: 10 late"
    assert late(93, 90) is False, "3 late is inside the tolerance"
    assert late(40, 60) is False
    assert late(40, 15) is False, "15 min out: a late driver beats none"
    assert late(None, 60) is False, "drive unknown: never"


def test_the_drive_is_always_measured_with_traffic():
    import inspect
    src = inspect.getsource(main._minutes_to_pickup)
    assert "low_priority=False" in src, (
        "low priority falls to OSRM (no traffic) once half the Mapbox share is used")


def test_the_reminder_says_when_to_leave_to_be_10_minutes_early():
    es_t, es_b, en_t, en_b = main.reservation_go_online_copy(75, 50)
    assert "50 min" in es_b and "Sal en 15 minutos" in es_b and "10 minutos antes" in es_b
    assert "50 min" in en_b and "Leave in 15 minutes" in en_b and "10 minutes early" in en_b
    _, late_es, _, late_en = main.reservation_go_online_copy(58, 50)
    assert "Sal ahora" in late_es and "Leave now" in late_en
    # Close by or drive unknown: the 30-minute deadline, as before.
    for eta in (None, 8):
        _, es, _, en = main.reservation_go_online_copy(45, eta)
        assert "próximos 15 minutos" in es and "next 15 minutes" in en
        assert "Sal " not in es
    for text in (es_t, es_b, en_t, en_b):
        assert "dispatch" not in text.lower() and "despacho" not in text.lower()


async def test_unclaimed_scheduled_ride_untouched(
    db, test_rider, test_driver, fcm_spy
):
    """(d) an unclaimed scheduled ride (driver_id NULL, status 'scheduled')
    is not the reserved pass's business: no release, no reminder, no push."""
    rider, _ = test_rider
    driver, _ = test_driver

    now = datetime.now(timezone.utc)
    trip = Trip(
        rider_id=rider.id,
        driver_id=None,
        pickup_address="123 Test St",
        dropoff_address="456 Dest Ave",
        pickup_lat=25.7617,
        pickup_lng=-80.1918,
        dropoff_lat=25.7750,
        dropoff_lng=-80.2000,
        fare=30.0,
        vehicle_type="standard",
        status="scheduled",
        scheduled_at=now + timedelta(minutes=30),
        created_at=now,
    )
    db.add(trip)
    await db.commit()
    await db.refresh(trip)

    await _run_pass(db)

    await db.refresh(trip)
    assert trip.status == "scheduled"
    assert trip.driver_id is None
    assert trip.reminder_sent_at is None
    assert fcm_spy == [], (
        f"reserved pass must not touch unclaimed rides: {fcm_spy}"
    )


# ── 2026-10-31 owner rules: online by 1 hour before, or it is gone ──────

async def test_offline_at_the_30_minute_deadline_releases_silently(
    db, test_rider, test_driver, fcm_spy
):
    """Not online 30 min before pickup (owner 2026-12-10, "como Lyft"; it was
    1 hour) → back on the board, NOT for this driver, and the driver hears
    nothing (no push of any kind)."""
    rider, _ = test_rider
    driver, _ = test_driver
    driver.fcm_token = "driver-fcm-token"
    driver.is_online = False
    trip = _reserved_trip(rider.id, driver.id, minutes_out=29)
    db.add(trip)
    await db.commit()
    await db.refresh(trip)
    db.add(DispatchOffer(trip_id=trip.id, driver_id=driver.id, status="accepted"))
    await db.commit()

    await _run_pass(db)

    await db.refresh(trip)
    assert trip.driver_id is None and trip.status == "scheduled"
    offers = (await db.execute(
        select(DispatchOffer).where(DispatchOffer.trip_id == trip.id)
    )).scalars().all()
    assert any(o.driver_id == driver.id and o.status == "released_offline"
               for o in offers)
    assert not any(c["token"] == "driver-fcm-token" for c in fcm_spy), (
        f"the released driver must hear nothing: {fcm_spy}")


async def test_online_by_the_deadline_keeps_the_reservation(
    db, test_rider, test_driver, fcm_spy
):
    rider, _ = test_rider
    driver, _ = test_driver
    driver.is_online = True
    # A locked phone's stale heartbeat does not cost the reservation.
    driver.last_active_at = datetime.now(timezone.utc) - timedelta(minutes=40)
    trip = _reserved_trip(rider.id, driver.id, minutes_out=55)
    db.add(trip)
    await db.commit()
    await db.refresh(trip)

    await _run_pass(db)

    await db.refresh(trip)
    assert trip.driver_id == driver.id
    assert trip.status in ("scheduled_accepted", "scheduled_active")


async def test_more_than_an_hour_out_offline_is_left_alone(
    db, test_rider, test_driver, fcm_spy
):
    rider, _ = test_rider
    driver, _ = test_driver
    driver.is_online = False
    trip = _reserved_trip(rider.id, driver.id, minutes_out=90)
    db.add(trip)
    await db.commit()
    await db.refresh(trip)

    await _run_pass(db)

    await db.refresh(trip)
    assert trip.driver_id == driver.id, "the deadline is 30 min, not earlier"


async def test_offline_45_minutes_out_still_has_time(
    db, test_rider, test_driver, fcm_spy
):
    """Between 1 hour and the 30-minute deadline an offline holder keeps it
    (owner 2026-12-10: the deadline moved from 60 to 30)."""
    rider, _ = test_rider
    driver, _ = test_driver
    driver.is_online = False
    trip = _reserved_trip(rider.id, driver.id, minutes_out=45)
    db.add(trip)
    await db.commit()
    await db.refresh(trip)

    await _run_pass(db)

    await db.refresh(trip)
    assert trip.driver_id == driver.id
    assert trip.status in ("scheduled_accepted", "scheduled_active")


async def test_a_lost_reservation_never_comes_back_to_that_driver(
    client, db, test_rider, test_driver
):
    """The board hides it from the driver who lost it, and a claim is
    refused — "ya para él no"."""
    from tests.conftest import _make_auth_headers
    from main import Vehicle

    rider, _ = test_rider
    driver, token = test_driver
    driver.is_verified = True
    driver.verification_status = "approved"
    driver.lat, driver.lng = 25.77, -80.19
    db.add(Vehicle(user_id=driver.id, make="Toyota", model="Camry", year=2022,
                   plate="LOST1", vehicle_type="standard", is_active=True,
                   approval_status="approved"))
    trip = Trip(
        rider_id=rider.id, driver_id=None,
        pickup_address="x", dropoff_address="y",
        pickup_lat=25.78, pickup_lng=-80.20, dropoff_lat=25.80, dropoff_lng=-80.22,
        fare=30.0, vehicle_type="standard", status="scheduled",
        scheduled_at=datetime.now(timezone.utc) + timedelta(hours=3),
        created_at=datetime.now(timezone.utc),
    )
    db.add(trip)
    await db.commit()
    await db.refresh(trip)
    db.add(DispatchOffer(trip_id=trip.id, driver_id=driver.id,
                         status="released_offline"))
    await db.commit()

    headers = {**_make_auth_headers(), "Authorization": f"Bearer {token}"}
    res = await client.get(
        "/scheduled-trips/available?lat=25.77&lng=-80.19&radius_km=50",
        headers=headers)
    assert res.status_code == 200, res.text
    body = res.json()
    ids = [t.get("id") for t in (body if isinstance(body, list)
                                 else body.get("trips", []))]
    assert trip.id not in ids

    headers = {**_make_auth_headers(), "Authorization": f"Bearer {token}"}
    res = await client.post(f"/scheduled-trips/{trip.id}/claim", headers=headers)
    assert res.status_code == 409, res.text


async def test_an_offline_claim_inside_the_last_45_minutes_is_refused(
    client, db, test_rider, test_driver, monkeypatch
):
    """2026-11-03 review: claims open 30 min before pickup, but an offline
    holder is released at the 30-minute deadline — silently. So inside 45 min
    (the reminder's moment, owner 2026-12-10) an offline claim is refused with
    a code the app words itself."""
    from tests.conftest import _make_auth_headers
    from main import Vehicle
    from routers import dispatch as D

    monkeypatch.setattr(D, "GOOGLE_MAPS_API_KEY", "")  # state fails open
    rider, _ = test_rider
    driver, token = test_driver
    driver.is_verified = True
    driver.verification_status = "approved"
    driver.is_online = False
    db.add(Vehicle(user_id=driver.id, make="Toyota", model="Camry", year=2022,
                   plate="LATE1", vehicle_type="standard", is_active=True,
                   approval_status="approved"))
    trip = _reserved_trip(rider.id, None, minutes_out=40, status="scheduled")
    db.add(trip)
    await db.commit()
    await db.refresh(trip)

    def _headers():
        return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}

    res = await client.post(f"/scheduled-trips/{trip.id}/claim", headers=_headers())
    assert res.status_code == 409, res.text
    assert res.json()["detail"] == "go_online_first"
    await db.refresh(trip)
    assert trip.driver_id is None and trip.status == "scheduled"

    # Online, the same claim goes through.
    driver.is_online = True
    await db.commit()
    res = await client.post(f"/scheduled-trips/{trip.id}/claim", headers=_headers())
    assert res.status_code == 200, res.text
