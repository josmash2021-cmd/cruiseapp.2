"""A fixed latest time for ONE reservation's leave-now offer (owner
2026-12-20, trip #880: "que le salga a las 9 AM para aceptarla").

The offer goes out when the driver has to leave: his drive to the pickup + 10
minutes, 15 to 90 minutes before it (main.reservation_leave_lead). A driver
who is close gets it 15 minutes out. Dispatch can ask for it earlier on one
trip; the distance still wins when it asks for more, so a far driver is never
told to leave late.

Stored as an AppConfig row `resv_offer_lead:{trip_id}` = minutes before the
pickup. No schema change, every worker reads the same answer, and a row for a
finished trip is inert.
"""
import logging

from sqlalchemy import select

from models.database import AppConfig

_PREFIX = "resv_offer_lead:"
MIN_LEAD = 15
MAX_LEAD = 60


def _key(trip_id: int) -> str:
    return f"{_PREFIX}{int(trip_id)}"


async def pinned_lead(db, trip_id: int) -> float:
    """Minutes before the pickup dispatch fixed for this trip, or 0. A value
    nobody could have meant is ignored, never an error: the reservation loop
    must go on with the distance rule."""
    raw = (await db.execute(
        select(AppConfig.value).where(AppConfig.key == _key(trip_id))
    )).scalar_one_or_none()
    if raw is None:
        return 0.0
    try:
        lead = float(raw)
    except (TypeError, ValueError):
        lead = -1.0
    if not MIN_LEAD <= lead <= MAX_LEAD:
        logging.warning("[Reserved] trip=%s: fixed offer time %r ignored", trip_id, raw)
        return 0.0
    return lead


async def set_pinned_lead(db, trip_id: int, minutes: int) -> None:
    """Fix it (15-60 minutes before the pickup). The caller commits."""
    if not MIN_LEAD <= int(minutes) <= MAX_LEAD:
        raise ValueError(f"minutes must be {MIN_LEAD}-{MAX_LEAD}")
    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == _key(trip_id))
    )).scalar_one_or_none()
    if row is None:
        db.add(AppConfig(key=_key(trip_id), value=str(int(minutes)),
                         description="latest minutes before pickup for the leave-now offer"))
    else:
        row.value = str(int(minutes))
    await db.flush()
