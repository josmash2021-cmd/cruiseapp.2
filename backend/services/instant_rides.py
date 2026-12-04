"""Reservations only (owner 2026-12-04: "solo puedan hacer reservas no viajes
instantáneos los riders por el momento").

While the switch is on, a rider can only book ahead:
  * GET /drivers/nearby answers a rider with nobody near — the installed apps
    already turn that into "Sin conductores cerca · Reserva" and send
    "Seleccionar" to the day-and-time page (rule #60), no update needed;
  * every rider booking path (POST /trips, POST /dispatch/request, the
    website's /bookings/web/create) refuses a ride for now — anything without
    a pickup time at least MIN_LEAD_MIN ahead — with 409 and a plain message.
Dispatch (the panel's "Crear viaje") is not a rider path and is not touched.
App Review's tester riders (TEST_MODE_RIDER_IDS) are exempt, so a review is
never blocked.

Switch = AppConfig `instant_rides_paused` ("1" on / "0" off), set from the
panel with POST /admin/feature-flags. A row never written reads ON in
production (the owner turned it on before any row existed), OFF elsewhere.
"""
import os
from datetime import datetime, timedelta, timezone

from fastapi import HTTPException
from sqlalchemy import select

from models.database import AppConfig

FLAG = "instant_rides_paused"
MIN_LEAD_MIN = 30
MESSAGE = ("Por ahora solo puedes reservar tu viaje: elige el día y la hora. "
           "For now you can only book ahead: pick a day and time.")


def default_on() -> bool:
    """A row never written: ON in production (the owner's switch), OFF
    anywhere else so tests and sandboxes keep booking rides for now."""
    return os.environ.get("RAILWAY_ENVIRONMENT_NAME", "") == "production"


async def instant_rides_paused(db) -> bool:
    value = (await db.execute(
        select(AppConfig.value).where(AppConfig.key == FLAG)
    )).scalar_one_or_none()
    if value is None:
        return default_on()
    return str(value).strip() == "1"


def _testers() -> set[int]:
    raw = os.environ.get("TEST_MODE_RIDER_IDS", "")
    return {int(p) for p in (s.strip() for s in raw.split(",")) if p.isdigit()}


def is_exempt(user) -> bool:
    return user is not None and getattr(user, "id", None) in _testers()


def as_utc(raw) -> datetime | None:
    if raw is None or raw == "":
        return None
    if isinstance(raw, datetime):
        return raw if raw.tzinfo else raw.replace(tzinfo=timezone.utc)
    try:
        parsed = datetime.fromisoformat(str(raw).strip().replace("Z", "+00:00"))
    except ValueError:
        return None
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)


def is_instant(scheduled_at) -> bool:
    when = as_utc(scheduled_at)
    return when is None or when < datetime.now(timezone.utc) + timedelta(minutes=MIN_LEAD_MIN)


async def guard_rider_booking(db, user, scheduled_at) -> None:
    """409 for a ride-now while reservations only is on."""
    if is_exempt(user) or not is_instant(scheduled_at):
        return
    if await instant_rides_paused(db):
        raise HTTPException(409, MESSAGE)
