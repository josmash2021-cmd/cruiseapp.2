"""The driver's Waybill (owner 2026-12-14, "como el de Lyft"): Lyft's fields
in English, the trip on the road or else the last completed one, the
licence the panel wrote, "Cruiseinride, Inc." as Requested Via, and only
for Florida drivers for now.
"""
from datetime import datetime, timezone

import pytest

from models.database import Trip, Vehicle
from services import driver_waybill
from tests.conftest import _make_auth_headers
from tests.test_dispatch_trip_booking import _dispatch_headers

pytestmark = pytest.mark.asyncio
MIAMI_BEACH = (25.7907, -80.1300)
PORTMIAMI = (25.7781, -80.1794)
BIRMINGHAM = (33.5186, -86.8104)


def _h(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


async def _car(db, driver_id):
    db.add(Vehicle(user_id=driver_id, make="Toyota", model="Highlander", year=2022,
                   color="Black", plate="rbn k42", plate_state="FL", is_active=True))
    await db.commit()


def _trip(rider_id, driver_id, status, *, at, pickup=MIAMI_BEACH, dropoff=PORTMIAMI, **kw):
    return Trip(rider_id=rider_id, driver_id=driver_id, status=status,
                pickup_address="1601 Collins Ave, Miami Beach, FL 33139",
                dropoff_address="PortMiami · Terminal A — Royal Caribbean",
                pickup_lat=pickup[0], pickup_lng=pickup[1],
                dropoff_lat=dropoff[0], dropoff_lng=dropoff[1],
                fare=38.4, vehicle_type="premium", created_at=at, **kw)


async def test_live_trip_waybill_has_lyfts_fields(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    rider.first_name, rider.last_name = "Maria", "Gomez"
    driver.first_name, driver.last_name, driver.drive_state = "Yohender", "Martinez", "FL"
    await db.commit()
    await _car(db, driver.id)
    await driver_waybill.set_license(db, driver.id, "m246-213-46-000-0", "fl")
    # An older completed trip must not win over the one on the road.
    db.add(_trip(rider.id, driver.id, "completed", at=datetime(2026, 12, 13, 15, tzinfo=timezone.utc),
                 completed_at=datetime(2026, 12, 13, 16, tzinfo=timezone.utc)))
    db.add(_trip(rider.id, driver.id, "in_trip", at=datetime(2026, 12, 15, 0, 12, tzinfo=timezone.utc)))
    await db.commit()

    r = await client.get("/driver-waybill/me", headers=_h(token))
    assert r.status_code == 200, r.text
    w = r.json()
    assert w["enabled"] is True
    assert w["driver_name"] == "Yohender Martinez"
    assert w["plate"] == "FL RBN K42"
    assert w["license"] == "FL M246-213-46-000-0"
    assert w["vehicle"] == "Black Toyota Highlander"
    assert w["requested_via"] == "Cruiseinride, Inc."
    t = w["trip"]
    assert t["status"] == "in_progress"
    assert t["passenger_name"] == "Maria Gomez", "the whole name: what the officer compares with the ID"
    assert t["from"].startswith("1601 Collins Ave")
    assert t["to"].startswith("PortMiami")
    # 00:12 UTC on Dec 15 = 7:12 PM in Miami on Dec 14 (pickup's zone).
    assert t["requested_at"] == "Dec 14, 2026 · 7:12 PM"


async def test_without_a_live_trip_it_shows_the_last_completed(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    driver.drive_state = "FL"
    await db.commit()
    db.add(_trip(rider.id, driver.id, "completed", at=datetime(2026, 12, 1, 15, tzinfo=timezone.utc),
                 completed_at=datetime(2026, 12, 1, 16, tzinfo=timezone.utc)))
    last = _trip(rider.id, driver.id, "completed", at=datetime(2026, 12, 10, 15, tzinfo=timezone.utc),
                 completed_at=datetime(2026, 12, 10, 16, tzinfo=timezone.utc))
    db.add(last)
    db.add(_trip(rider.id, driver.id, "cancelled", at=datetime(2026, 12, 12, 15, tzinfo=timezone.utc)))
    await db.commit()

    w = (await client.get("/driver-waybill/me", headers=_h(token))).json()
    assert w["trip"]["id"] == last.id
    assert w["trip"]["status"] == "completed"
    assert w["license"] == "", "no licence on file yet"


async def test_only_florida_for_now(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    driver.drive_state, driver.lat, driver.lng = "AL", BIRMINGHAM[0], BIRMINGHAM[1]
    await db.commit()
    db.add(_trip(rider.id, driver.id, "completed", at=datetime(2026, 12, 10, 15, tzinfo=timezone.utc),
                 pickup=BIRMINGHAM, dropoff=(33.56, -86.75),
                 completed_at=datetime(2026, 12, 10, 16, tzinfo=timezone.utc)))
    await db.commit()
    assert (await client.get("/driver-waybill/me", headers=_h(token))).json() == {"enabled": False}

    # An Alabama driver on a trip in Florida gets it.
    db.add(_trip(rider.id, driver.id, "driver_en_route", at=datetime(2026, 12, 14, 15, tzinfo=timezone.utc)))
    await db.commit()
    assert (await client.get("/driver-waybill/me", headers=_h(token))).json()["enabled"] is True


async def test_riders_have_no_waybill(client, test_rider):
    _, token = test_rider
    assert (await client.get("/driver-waybill/me", headers=_h(token))).status_code == 403


async def test_panel_sets_and_reads_the_licence(client, db, test_driver, test_rider):
    driver, _ = test_driver
    rider, _ = test_rider
    path = f"/admin/drivers/{driver.id}/license"
    assert (await client.get(path)).status_code in (401, 403)
    assert (await client.get(path, headers=_dispatch_headers())).json() == {"license": None}

    r = await client.post(path, json={"number": "M246 213 46 000 0", "state": "fl"},
                         headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    assert r.json()["license"] == {"number": "M246 213 46 000 0", "state": "FL"}
    got = (await client.get(path, headers=_dispatch_headers())).json()["license"]
    assert got == {"number": "M246 213 46 000 0", "state": "FL"}

    bad = await client.post(path, json={"number": "<script>", "state": "FL"}, headers=_dispatch_headers())
    assert bad.status_code == 400
    assert (await client.post(f"/admin/drivers/{rider.id}/license", json={"number": "X1234", "state": "FL"},
                             headers=_dispatch_headers())).status_code == 404, "riders have no licence here"
