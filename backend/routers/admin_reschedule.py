"""Change a reservation's pickup time from the panel (owner 2026-12-14:
"cambia la hora de reserva… a la 1:30 pickup y actualiza para driver y
rider en su app").

  POST /admin/trips/{trip_id}/reschedule  {"local": "2026-12-14T13:30"}
                                       or {"scheduled_at": "<ISO with zone>"}

`local` is the wall-clock time at the PICKUP (rule #68: a reservation's
hour is the pickup's own). Only a reservation that has not started
(scheduled / scheduled_accepted / scheduled_active); the driver keeps it.

What the apps see:
- Rider: `ride_changed` on their socket room (rule #122) — Inicio, the
  reservation page and Programar re-read it at once — plus a push.
- Driver: the held-reservations part of the board fingerprint now carries
  the pickup time (services/scheduled_board.py), so ScheduledBoardWatcher
  refreshes "Mis Reservas" and the gold card by itself — plus a push.
Reminder flags tied to the old time are cleared so they fire for the new
one. The price does not change.
"""
from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import Trip, User, get_db
from services import local_zone
from utils.security import _require_dispatch_auth, _security_audit_log

router = APIRouter()

RESCHEDULABLE = ("scheduled", "scheduled_accepted", "scheduled_active")
MIN_LEAD = timedelta(minutes=15)
MAX_AHEAD = timedelta(days=60)


class RescheduleIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    local: str | None = Field(default=None, max_length=40)
    scheduled_at: str | None = Field(default=None, max_length=40)


def _aware(dt: datetime | None) -> datetime | None:
    if dt is not None and dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt


def new_pickup_utc(trip: Trip, body: RescheduleIn) -> datetime:
    """The new pickup instant in UTC, from the pickup's wall clock or an
    ISO time with its zone. 400 when neither parses."""
    if body.local:
        try:
            wall = datetime.fromisoformat(body.local.strip())
        except ValueError:
            raise HTTPException(400, "Hora no válida (usa AAAA-MM-DDTHH:MM)")
        if wall.tzinfo is not None:
            return wall.astimezone(timezone.utc)
        zone = local_zone.zone_for(trip.pickup_lat, trip.pickup_lng)
        return wall.replace(tzinfo=zone).astimezone(timezone.utc)
    if body.scheduled_at:
        try:
            at = datetime.fromisoformat(body.scheduled_at.strip().replace("Z", "+00:00"))
        except ValueError:
            raise HTTPException(400, "Hora no válida")
        if at.tzinfo is None:
            raise HTTPException(400, "scheduled_at necesita la zona horaria")
        return at.astimezone(timezone.utc)
    raise HTTPException(400, "Falta la hora nueva")


def when_words(trip: Trip, now: datetime) -> tuple[str, str]:
    """("hoy a las 1:30 PM", "today at 1:30 PM") in the pickup's zone."""
    zone = local_zone.zone_for(trip.pickup_lat, trip.pickup_lng)
    at = _aware(trip.scheduled_at).astimezone(zone)
    today = now.astimezone(zone).date()
    clock = at.strftime("%I:%M %p").lstrip("0")
    days = (at.date() - today).days
    if days == 0:
        return f"hoy a las {clock}", f"today at {clock}"
    if days == 1:
        return f"mañana a las {clock}", f"tomorrow at {clock}"
    es_m = ["ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic"]
    return (f"el {at.day} {es_m[at.month - 1]} a las {clock}",
            f"on {at.strftime('%b')} {at.day} at {clock}")


@router.post("/admin/trips/{trip_id}/reschedule", dependencies=[Depends(_require_dispatch_auth)])
async def admin_reschedule_trip(trip_id: int, body: RescheduleIn,
                                db: AsyncSession = Depends(get_db)):
    trip = (await db.execute(
        select(Trip).where(Trip.id == trip_id).with_for_update()
    )).scalar_one_or_none()
    if trip is None:
        raise HTTPException(404, "Trip not found")
    if trip.status not in RESCHEDULABLE or trip.scheduled_at is None:
        raise HTTPException(409, "Solo una reserva que no ha empezado cambia de hora")
    at = new_pickup_utc(trip, body)
    now = datetime.now(timezone.utc)
    if at < now + MIN_LEAD:
        raise HTTPException(400, "La hora nueva debe ser al menos 15 minutos en el futuro")
    if at > now + MAX_AHEAD:
        raise HTTPException(400, "La hora nueva está demasiado lejos")
    old = _aware(trip.scheduled_at)
    trip.scheduled_at = at
    # Reminders sent for the old time fire again for the new one.
    trip.reminder_sent_at = None
    trip.reminder_email_1h_at = None
    if at - now > timedelta(hours=24):
        trip.reminder_email_24h_at = None
    if trip.status == "scheduled_active" and at - now > timedelta(minutes=30):
        # Locked out for the last 30 min of the OLD time; the new one is
        # further away, so the driver is a plain holder again (#103).
        trip.status = "scheduled_accepted"
    await db.commit()
    await db.refresh(trip)
    _security_audit_log("ADMIN_TRIP_RESCHEDULED", "admin",
                        f"trip_id={trip.id} from={old.isoformat() if old else None} to={at.isoformat()}")

    es, en = when_words(trip, now)
    try:
        from services.socketio_service import notify_rider_ride_changed
        await notify_rider_ride_changed(trip.rider_id, trip.id, trip.status)
    except Exception as e:
        logging.warning("[Reschedule] socket notify failed for trip %s: %s", trip.id, e)
    try:
        from services.fcm_service import _send_fcm_push_async
        ids = [i for i in (trip.rider_id, trip.driver_id) if i]
        users = {u.id: u for u in (await db.execute(
            select(User).where(User.id.in_(ids)))).scalars().all()} if ids else {}
        rider = users.get(trip.rider_id)
        if rider is not None and rider.fcm_token:
            await _send_fcm_push_async(
                token=rider.fcm_token,
                title="Tu reserva cambió de hora",
                body=f"Tu recogida ahora es {es}.",
                title_en="Your reservation has a new time",
                body_en=f"Your pickup is now {en}.",
                locale=rider.locale,
                data={"type": "scheduled_time_changed", "trip_id": str(trip.id)},
            )
        driver = users.get(trip.driver_id) if trip.driver_id else None
        if driver is not None and driver.fcm_token:
            await _send_fcm_push_async(
                token=driver.fcm_token,
                title="Tu viaje reservado cambió de hora",
                body=f"La recogida ahora es {es}. Revisa Mis Reservas.",
                title_en="Your reserved ride has a new time",
                body_en=f"The pickup is now {en}. Check My Reservations.",
                locale=driver.locale,
                data={"type": "scheduled_time_changed", "trip_id": str(trip.id)},
            )
    except Exception as e:
        logging.warning("[Reschedule] push failed for trip %s: %s", trip.id, e)
    return {"trip_id": trip.id, "status": trip.status,
            "scheduled_at": at.isoformat(), "when": es}
