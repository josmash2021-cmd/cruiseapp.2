"""A reservation dispatch takes from a driver never shows up for him again
(owner 2026-12-10, reserva #850: "no quiero que la vea si se le da a ese
también"): with "Ofrecer a otro conductor" and with "Avisar a los demás
conductores" alike — not on his reservations map, not claimable, no push,
never offered by the scheduler. Offering it back to him on purpose lifts it.
"""
import pytest

import services.scheduled_broadcast as sb
from main import DispatchOffer
from tests.test_dispatch_trip_booking import _dispatch_headers
from tests.test_reservation_release_offers import (
    _driver, _headers, _held, _offers, broadcasts, quiet_tasks,  # noqa: F401 (fixtures)
)

pytestmark = pytest.mark.asyncio


@pytest.fixture(autouse=True)
def _florida(monkeypatch):
    async def _state(lat, lng):
        return "FL"
    import routers.dispatch as disp
    monkeypatch.setattr(disp, "_state_for", _state)


async def _board_ids(client, token, trip):
    r = await client.get("/scheduled-trips/available",
                         params={"lat": trip.pickup_lat, "lng": trip.pickup_lng},
                         headers=_headers(token))
    assert r.status_code == 200, r.text
    return [c.get("trip_id", c.get("id")) for c in r.json()]


async def test_avisar_hides_it_from_the_driver_it_was_taken_from(client, db, test_rider, quiet_tasks, broadcasts):
    rider, _ = test_rider
    wilfredo, w_tok = await _driver(db, "wilfredo@test.com")
    other, o_tok = await _driver(db, "other@test.com")
    trip = await _held(db, rider.id, wilfredo.id)

    r = await client.post(f"/admin/trips/{trip.id}/reassign", headers=_dispatch_headers(),
                          json={"mode": "nearest"})
    assert r.status_code == 200, r.text
    assert (wilfredo.id, "removed_by_panel") in await _offers(db, trip.id)

    assert trip.id not in await _board_ids(client, w_tok, trip)
    assert trip.id in await _board_ids(client, o_tok, trip), "everyone else sees it"
    claim = await client.post(f"/scheduled-trips/{trip.id}/claim", headers=_headers(w_tok))
    assert claim.status_code == 409


async def test_ofrecer_a_otro_hides_it_too(client, db, test_rider, quiet_tasks, broadcasts):
    rider, _ = test_rider
    wilfredo, w_tok = await _driver(db, "wilfredo2@test.com")
    chosen, c_tok = await _driver(db, "chosen@test.com")
    trip = await _held(db, rider.id, wilfredo.id)

    r = await client.post(f"/admin/trips/{trip.id}/reassign", headers=_dispatch_headers(),
                          json={"mode": "driver", "driver_id": chosen.id})
    assert r.status_code == 200, r.text
    assert trip.id not in await _board_ids(client, w_tok, trip)
    assert trip.id in await _board_ids(client, c_tok, trip)

    # The chosen one never takes it; at its dispatch window the aim is
    # cleared and it opens to all — still not to Wilfredo.
    await db.refresh(trip)
    trip.scheduled_target_driver_id = None
    await db.commit()
    assert trip.id not in await _board_ids(client, w_tok, trip)
    claim = await client.post(f"/scheduled-trips/{trip.id}/claim", headers=_headers(w_tok))
    assert claim.status_code == 409


async def test_offering_it_back_to_him_on_purpose_lifts_it(client, db, test_rider, quiet_tasks, broadcasts):
    rider, _ = test_rider
    wilfredo, w_tok = await _driver(db, "wilfredo3@test.com")
    trip = await _held(db, rider.id, wilfredo.id)
    await client.post(f"/admin/trips/{trip.id}/reassign", headers=_dispatch_headers(),
                      json={"mode": "nearest"})
    assert trip.id not in await _board_ids(client, w_tok, trip)

    r = await client.post(f"/admin/trips/{trip.id}/reassign", headers=_dispatch_headers(),
                          json={"mode": "driver", "driver_id": wilfredo.id})
    assert r.status_code == 200, r.text
    assert trip.id in await _board_ids(client, w_tok, trip)
    claim = await client.post(f"/scheduled-trips/{trip.id}/claim", headers=_headers(w_tok))
    assert claim.status_code == 200, claim.text


async def test_no_push_to_the_driver_dispatch_took_it_from(db, test_rider, monkeypatch):
    rider, _ = test_rider
    sent = []

    async def _fcm(token=None, **kw):
        sent.append(token)

    monkeypatch.setattr(sb, "_send_fcm_push_async", _fcm)
    a, _ = await _driver(db, "pa@test.com", fcm="tok-a")
    b, _ = await _driver(db, "pb@test.com", fcm="tok-b")
    trip = await _held(db, rider.id, a.id)
    trip.driver_id, trip.status = None, "scheduled"
    db.add(DispatchOffer(trip_id=trip.id, driver_id=a.id, status="removed_by_panel"))
    await db.commit()

    await sb.notify_new_scheduled_ride(trip.id)
    assert set(sent) == {"tok-b"}


def test_the_scheduler_never_offers_it_to_him_again():
    from pathlib import Path
    src = (Path(__file__).resolve().parents[1] / "main.py").read_text(encoding="utf-8")
    i = src.index('DispatchOffer.status.in_((RELEASED_OFFLINE, "rejected", "expired",')
    assert '"removed_by_panel"' in src[i:i + 200]
