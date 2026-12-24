"""A new rider's first rides need no identity check.

Owner 2026-12-24: "abre para que puedan registrarse sin necesidad de
verificar su cuenta como pasajero pero ya después del 2ndo viaje les pedirá
verificación al igual que en la app". A rider books their first two rides
with only their account; from the third one on they must be verified, on
the website and in the app alike.

A ride counts the moment it is booked (anything not cancelled): counting
only finished rides would let somebody hold any number of reservations
before the second one ends.
"""

import os

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import Trip, User

FREE_RIDES = 2


def _test_rider_ids() -> set[int]:
    raw = os.environ.get("TEST_MODE_RIDER_IDS", "")
    return {int(p) for p in (s.strip() for s in raw.split(",")) if p.isdigit()}


def is_verified(user: User) -> bool:
    """Identity checked, or a review account that never scans an ID (#40)."""
    if user.id in _test_rider_ids():
        return True
    return bool(user.is_verified) or (user.verification_status or "") == "approved"


async def rides_used(db: AsyncSession, rider_id: int) -> int:
    q = select(func.count()).select_from(Trip).where(
        Trip.rider_id == rider_id, Trip.status != "cancelled",
    )
    return int((await db.execute(q)).scalar() or 0)


async def free_rides_left(db: AsyncSession, user: User) -> int:
    return max(0, FREE_RIDES - await rides_used(db, user.id))


async def must_verify(db: AsyncSession, user: User) -> bool:
    """Does this rider have to verify before booking one more ride?"""
    if is_verified(user):
        return False
    return await rides_used(db, user.id) >= FREE_RIDES
