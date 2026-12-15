"""A reservation open to EVERY car category (owner 2026-11-30, reserva #840:
"cómo hago para que les salga a todos cuando quiero enviárselo a todos
aunque no sean de esa categoría").

The tier rule (vehicle_tiers.eligible_tiers) keeps a Premium ride off a
Standard car everywhere a reservation reaches a driver: the board, the push,
the claim, the 1-hour offer and the panel's "Ofrecer a un conductor".
Dispatch can lift it for ONE reservation; then any approved driver with an
active car may see it, hear about it and take it. The fare and the category
the rider booked do not change.

Stored as an AppConfig row `resv_all_tiers:{trip_id}` — no schema change,
and every uvicorn worker reads the same answer. A row for a finished trip is
inert: nothing reads it once the reservation is no longer being offered.
"""
from sqlalchemy import delete, select

from models.database import AppConfig, Vehicle

_PREFIX = "resv_all_tiers:"


def _key(trip_id: int) -> str:
    return f"{_PREFIX}{int(trip_id)}"


async def is_open(db, trip_id: int) -> bool:
    return (await db.execute(
        select(AppConfig.key).where(AppConfig.key == _key(trip_id))
    )).scalar_one_or_none() is not None


async def open_ids(db, trip_ids) -> set[int]:
    """Of these trips, the ones dispatch opened to every category."""
    keys = [_key(t) for t in trip_ids if t]
    if not keys:
        return set()
    rows = (await db.execute(
        select(AppConfig.key).where(AppConfig.key.in_(keys))
    )).scalars().all()
    return {int(k[len(_PREFIX):]) for k in rows}


async def set_open(db, trip_id: int, on: bool) -> None:
    """Open or close the reservation to every category. The caller commits."""
    key = _key(trip_id)
    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == key)
    )).scalar_one_or_none()
    if on and row is None:
        db.add(AppConfig(key=key, value="1",
                         description="reservation open to every car category"))
        # The session does not autoflush: without this the check right after
        # (drivers_who_can_take in the same request) would not see the row.
        await db.flush()
    elif not on and row is not None:
        await db.execute(delete(AppConfig).where(AppConfig.key == key))


async def drivers_who_can_take(db, driver_ids, trip) -> set[int]:
    """Of these drivers, the ones whose car may take this reservation.

    Normally the tier rule (`_filter_drivers_by_vehicle_tier`, the same one
    live dispatch uses). Opened to every category: anyone with an active car
    — a driver with no car still cannot drive it.
    """
    ids = [int(d) for d in driver_ids if d]
    if not ids:
        return set()
    # A VIP waiting for the owner's approval of the driver's % (2026-12-14):
    # no car may take it yet.
    from services.driver_share_policy import is_waiting_vip_approval
    if is_waiting_vip_approval(trip):
        return set()
    if await is_open(db, trip.id):
        rows = (await db.execute(
            select(Vehicle.user_id).where(
                Vehicle.user_id.in_(ids),
                Vehicle.is_active == True,  # noqa: E712
            )
        )).scalars().all()
        return set(rows)
    from routers.dispatch import _filter_drivers_by_vehicle_tier  # lazy: import cycle
    return await _filter_drivers_by_vehicle_tier(db, ids, trip.vehicle_type or "standard")
