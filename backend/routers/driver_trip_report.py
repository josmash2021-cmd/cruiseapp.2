"""A driver's report about the rider of a trip he just finished (owner
2026-12-25, the driver's new end-of-trip page: "si colocan menos de 3
estrellas abre una nota para dejar un reporte").

  POST /trips/{trip_id}/driver-report   {stars?: 1-5, text: 1-500}

Only the trip's own driver, only once it is completed, once per trip.

Where it goes — places the panel already reads, no panel change:
  * the RIDER's team notes (AppConfig `profile_notes:{rider_id}`, the
    "Notas del equipo" card of the rider's page and the support context,
    routers/admin_user_profile.py). The rider never sees them.
  * a booking without an account of its own (the website's shared booking
    account, an agency's backing account): the note goes on the DRIVER's
    page instead, naming the passenger as the driver saw them — a note on a
    shared account would sit on a page nobody opens.
  * one AppConfig row per trip, `driver_trip_report:{trip_id}`: the report
    itself (who, stars, text, when) and what makes it once per trip.

The words of the report are never logged.
"""
from __future__ import annotations

import json
import logging
from datetime import datetime, timezone
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import AppConfig, Trip, User, get_db
from routers.admin_user_profile import append_profile_note
from utils.helpers import _resolve_rider_display
from utils.security import _get_current_user, _verify_api_key

router = APIRouter()

MAX_TEXT = 500
_SYSTEM_EMAIL = "web@cruiseinride.com"   # the website's booking account


def report_key(trip_id: int) -> str:
    return f"driver_trip_report:{trip_id}"


class DriverTripReportIn(BaseModel):
    # A newer app may send more fields: ignored, never a 422.
    model_config = ConfigDict(extra="ignore")
    stars: Optional[int] = Field(default=None, ge=1, le=5)
    text: str = Field(min_length=1, max_length=MAX_TEXT)


def _has_own_account(rider: Optional[User]) -> bool:
    """A person's own rider account — not the shared ones bookings ride on."""
    if rider is None or (rider.role or "") != "rider":
        return False
    if (rider.registration_source or "") == "system":
        return False
    return (rider.email or "").lower() != _SYSTEM_EMAIL


def _short(first, last) -> str:
    first = (first or "").strip()
    last = (last or "").strip()
    if not first:
        return ""
    return f"{first} {last[0].upper()}." if last else first


@router.post("/trips/{trip_id}/driver-report", dependencies=[Depends(_verify_api_key)])
async def post_driver_trip_report(trip_id: int, body: DriverTripReportIn,
                                  user: User = Depends(_get_current_user),
                                  db: AsyncSession = Depends(get_db)):
    text = body.text.strip()
    if not text:
        raise HTTPException(422, "The report is empty")

    # The trip row first (lock order: trips before anything else), and
    # locked: two taps of the button are one report.
    trip = (await db.execute(
        select(Trip).where(Trip.id == trip_id).with_for_update()
    )).scalar_one_or_none()
    if trip is None:
        raise HTTPException(404, "Trip not found")
    if (user.role or "") != "driver" or trip.driver_id != user.id:
        raise HTTPException(403, "Only the trip's driver can report it")
    if (trip.status or "").lower() != "completed":
        raise HTTPException(409, "trip_not_finished")

    key = report_key(trip.id)
    already = (await db.execute(
        select(AppConfig.key).where(AppConfig.key == key)
    )).scalar_one_or_none()
    if already is not None:
        raise HTTPException(409, "already_reported")

    rider = None
    if trip.rider_id is not None:
        rider = (await db.execute(
            select(User).where(User.id == trip.rider_id)
        )).scalar_one_or_none()

    now = datetime.now(timezone.utc)
    stars = f"{body.stars}★" if body.stars else "sin estrellas"
    driver_name = _short(user.first_name, user.last_name) or "conductor"
    if _has_own_account(rider):
        note_on = rider.id
        note = (f"Reporte de un conductor · viaje #{trip.id} · {stars} · "
                f"{driver_name} (conductor #{user.id}): {text}")
    else:
        # No page of their own to keep it on: the driver's page, with the
        # passenger's name as the driver saw it.
        passenger, _phone = _resolve_rider_display(trip, rider)
        note_on = user.id
        note = (f"Reportó al pasajero del viaje #{trip.id} ({passenger}, "
                f"sin cuenta propia) · {stars}: {text}")

    db.add(AppConfig(
        key=key,
        value=json.dumps({
            "trip_id": trip.id,
            "driver_id": user.id,
            "rider_id": trip.rider_id,
            "stars": body.stars,
            "text": text,
            "note_on_user_id": note_on,
            "at": now.isoformat(),
        }, ensure_ascii=False),
        description="Reporte del conductor sobre el pasajero de un viaje",
    ))
    await append_profile_note(db, note_on, note)
    await db.commit()

    logging.info("[DriverTripReport] trip=%s driver=%s rider=%s stars=%s len=%d note_on=%s",
                 trip.id, user.id, trip.rider_id, body.stars, len(text), note_on)
    return {"ok": True}
