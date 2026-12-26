"""When a driver has to go online and leave for each reservation he holds.

  GET /driver-reservations/times?lat=&lng=

Owner 2026-12-26: "siempre debe de guiarlo para que llegue 10 minutos antes"
and "si el driver está lejos… la hora que se debe conectar… se debe
actualizar sin necesidad de que cierre y abra la app". Until now the app
printed a fixed "pickup − 30 min" whatever his distance, so a driver 50
minutes away was told to connect when it was already too late to be on time.

The rule is the dispatcher's own (main.reservation_leave_lead): the offer to
leave goes out his drive + 10 minutes before the pickup, 15 to 90 minutes
out. The time he must be online by is the earlier of that and the 30-minute
deadline (main.RESERVATION_GO_ONLINE_LEAD_MIN). The app asks again every
minute while a reservation is on screen, so the time follows him as he moves.

Read only. The drive is measured only for pickups in the next 3 hours — the
only ones where his distance changes anything — with the dispatcher's own
ruler (60 s cache), so the page and the offer agree. The phone's position
(`lat`/`lng`) wins over the stored one: an offline driver's stored position
is from the last time he was online.
"""
from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import DispatchOffer, Trip, User, get_db
from utils.security import _get_current_user, _verify_api_key

router = APIRouter()

_HELD = ("scheduled_accepted", "scheduled_active")
_MEASURE_WITHIN = timedelta(hours=3)
_MAX_ROWS = 10


def _aware(dt):
    if dt is not None and dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt


def _iso(dt) -> str:
    return dt.astimezone(timezone.utc).isoformat().replace("+00:00", "Z")


def times_for(sched_at, eta_min) -> dict:
    """The answer for one reservation. `eta_min` None = drive unknown: only
    the 30-minute deadline, as before."""
    import main  # lazy: main imports the routers
    go_online = float(main.RESERVATION_GO_ONLINE_LEAD_MIN)
    leave = main.reservation_leave_lead(eta_min) if eta_min is not None else None
    lead = max(go_online, leave) if leave is not None else go_online
    out = {
        "scheduled_at": _iso(sched_at),
        "drive_min": None if eta_min is None else max(1, int(round(eta_min))),
        "arrive_early_min": main.RESERVATION_LEAVE_MARGIN_MIN,
        "go_online_lead_min": int(round(lead)),
        "go_online_by": _iso(sched_at - timedelta(minutes=lead)),
        "leave_lead_min": None if leave is None else int(round(leave)),
        "leave_at": None if leave is None else _iso(sched_at - timedelta(minutes=leave)),
        # Far = his distance, not the 30-minute rule, sets the time.
        "far": leave is not None and leave > go_online,
        # The offer to leave always comes inside this window before the
        # pickup ("Entre las 9:30 y las 10:45, según qué tan lejos estés").
        "offer_earliest_min": main.RESERVATION_OFFER_EARLIEST_MIN,
        "offer_latest_min": main.RESERVATION_OFFER_LATEST_MIN,
        # When he took it (the endpoint fills it in from his claim).
        "taken_at": None,
    }
    return out


async def _taken_at(db, driver_id: int, trip_ids) -> dict:
    """When this driver took each reservation: his claim's accepted offer
    row (the newest one). A reservation given to him without one (assigned
    in the panel) has no entry — the app then prints no time."""
    ids = [i for i in trip_ids if i is not None]
    if not ids:
        return {}
    rows = (await db.execute(
        select(DispatchOffer.trip_id, func.max(DispatchOffer.created_at))
        .where(DispatchOffer.trip_id.in_(ids),
               DispatchOffer.driver_id == driver_id,
               DispatchOffer.status == "accepted")
        .group_by(DispatchOffer.trip_id)
    )).all()
    return {tid: _aware(at) for tid, at in rows if at is not None}


@router.get("/driver-reservations/times", dependencies=[Depends(_verify_api_key)])
async def my_reservation_times(
    lat: float | None = Query(None, ge=-90, le=90),
    lng: float | None = Query(None, ge=-180, le=180),
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    if (user.role or "") != "driver":
        raise HTTPException(403, "Only drivers hold reservations")
    now = datetime.now(timezone.utc)
    trips = (await db.execute(
        select(Trip).where(
            Trip.driver_id == user.id,
            Trip.status.in_(_HELD),
            Trip.scheduled_at.isnot(None),
        ).order_by(Trip.scheduled_at).limit(_MAX_ROWS)
    )).scalars().all()

    # The phone's own position when it sent one; else the stored one.
    here = user
    if lat is not None and lng is not None:
        here = SimpleNamespace(id=user.id, lat=lat, lng=lng)

    import main  # lazy: main imports the routers
    taken = await _taken_at(db, user.id, [t.id for t in trips])
    out = []
    for trip in trips:
        sched = _aware(trip.scheduled_at)
        if sched < now - timedelta(minutes=5):
            continue
        eta_min = None
        if sched - now <= _MEASURE_WITHIN:
            try:
                eta_min = await main._minutes_to_pickup(here, trip)
            except Exception as e:  # never an error to the app: the old time stands
                logging.warning("[Reserved] times: trip=%s drive unknown: %s",
                                trip.id, type(e).__name__)
        row = times_for(sched, eta_min)
        row["trip_id"] = trip.id
        if trip.id in taken:
            row["taken_at"] = _iso(taken[trip.id])
        out.append(row)
    return {"reservations": out, "now": _iso(now)}
