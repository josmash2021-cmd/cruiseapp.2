"""A reservation that goes back to the board must not keep its old offers.

Claiming a reservation writes an ACCEPTED DispatchOffer for that driver. If
the reservation is released and that row stays "accepted", accept_offer
(dispatch.py) answers every later driver with 409 "Trip already accepted by
another driver": the scheduler's offer and the 1-hour confirm offer of the
next driver both fail, and nobody can take the reservation again (found
2026-11-16 — the driver app's /cancel never retired it; /drop and the
panel's reassign only retired pending rows; only _release_reservation did).

So every path that sends a reservation back to the board retires its
pending and accepted rows, and the two paths that hand it to a new driver
(the board's /claim and the scheduler's offer) first retire any accepted row
left behind — which also heals reservations already stuck that way.
"""
from __future__ import annotations

from typing import Iterable

from sqlalchemy import select

from models.database import DispatchOffer

RETIRED = "canceled"

# "Ya para él no" (owner 2026-10-31 and 2026-12-10): a reservation taken from
# a driver never shows up for him again — not on his reservations map, not
# claimable, no "new reservation" push, never offered to him by the
# scheduler. released_offline = the server took it (not online 30 min
# before); removed_by_panel = dispatch took it ("Ofrecer a otro conductor"
# or "Avisar a los demás conductores"). One row per driver and trip.
RELEASED_OFFLINE = "released_offline"
REMOVED_BY_PANEL = "removed_by_panel"
# favorite_declined = the rider asked for him as their favorite and he
# answered "No puedo ese día" (services/favorite_drivers.py, 2026-12-26).
# Not a rejection: it never counts in his acceptance rate.
FAVORITE_DECLINED = "favorite_declined"
NOT_FOR_DRIVER = (RELEASED_OFFLINE, REMOVED_BY_PANEL, FAVORITE_DECLINED)


async def retire_offers(db, trip_id: int, statuses: Iterable[str] = ("pending", "accepted")) -> int:
    """Mark the trip's offers in ``statuses`` as canceled (no commit)."""
    rows = (await db.execute(
        select(DispatchOffer).where(
            DispatchOffer.trip_id == trip_id,
            DispatchOffer.status.in_(list(statuses)),
        )
    )).scalars().all()
    for offer in rows:
        offer.status = RETIRED
    return len(rows)


async def mark_removed_by_panel(db, trip_id: int, driver_id: int) -> None:
    """Dispatch took this reservation from ``driver_id``: hide it from him."""
    exists = (await db.execute(select(DispatchOffer.id).where(
        DispatchOffer.trip_id == trip_id,
        DispatchOffer.driver_id == driver_id,
        DispatchOffer.status.in_(NOT_FOR_DRIVER),
    ).limit(1))).scalar_one_or_none()
    if exists is None:
        db.add(DispatchOffer(trip_id=trip_id, driver_id=driver_id, status=REMOVED_BY_PANEL))


async def clear_not_for_driver(db, trip_id: int, driver_id: int) -> int:
    """Dispatch offers it to this driver ON PURPOSE: lift his "not for him"
    mark, or the aimed reservation would stay invisible to him."""
    return await _retire_for(db, trip_id, driver_id, NOT_FOR_DRIVER)


async def _retire_for(db, trip_id: int, driver_id: int, statuses: Iterable[str]) -> int:
    rows = (await db.execute(
        select(DispatchOffer).where(
            DispatchOffer.trip_id == trip_id,
            DispatchOffer.driver_id == driver_id,
            DispatchOffer.status.in_(list(statuses)),
        )
    )).scalars().all()
    for offer in rows:
        offer.status = RETIRED
    return len(rows)


async def retire_stale_claims(db, trip_id: int) -> int:
    """For a reservation with NO driver: any accepted row is left over from a
    driver who no longer holds it (no commit)."""
    return await retire_offers(db, trip_id, ("accepted",))
