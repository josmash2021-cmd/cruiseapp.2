"""Trip #846, finished by mistake (2026-12-10).

Rodrigo Ortiz (#242) drove two reservations on 2026-12-10: #847 (5:00 PM)
and #848 (6:10 PM). #846, another 6:10 PM reservation, was marked finished
from the panel at 4:59 PM by mistake and put $20.16 on his balance (Cruise
paid it; the rider paid nothing). The owner asked to delete it and leave
Rodrigo with the two real trips ($60.48 -> $40.32).

Done once, at startup, by the leader, through the panel's own delete
(routers.admin.delete_trip_and_take_back) and only while #846 is still
exactly that trip. Once it is gone this does nothing.
"""
import asyncio
import logging

from sqlalchemy import select

TRIP_ID = 846
EXPECT = {
    "driver_id": 242,
    "rider_id": 51,
    "status": "completed",
    "driver_earnings": 20.16,
    "funding_source": "review_test",
}


async def remove_once() -> dict | None:
    from models.database import SessionLocal, Trip
    from routers.admin import delete_trip_and_take_back
    async with SessionLocal() as db:
        trip = (await db.execute(select(Trip).where(Trip.id == TRIP_ID))).scalar_one_or_none()
        if trip is None:
            logging.info("[Trip846] already gone — nothing to do")
            return None
        actual = {
            "driver_id": trip.driver_id,
            "rider_id": trip.rider_id,
            "status": trip.status,
            "driver_earnings": round(float(trip.driver_earnings or 0.0), 2),
            "funding_source": trip.funding_source,
        }
        if actual != EXPECT:
            logging.warning("[Trip846] not the trip the owner named (%s) — left alone", actual)
            return None
        result = await delete_trip_and_take_back(db, TRIP_ID)
        logging.warning("[Trip846] deleted; driver %s -$%.2f",
                        result.get("driver_id"), result.get("driver_earnings_taken_back") or 0.0)
        return result


async def remove_trip_846(is_leader) -> None:
    await asyncio.sleep(50)  # let the leader election settle
    if not is_leader():
        return
    try:
        await remove_once()
    except Exception as e:
        logging.error("[Trip846] could not be deleted: %s", type(e).__name__)
