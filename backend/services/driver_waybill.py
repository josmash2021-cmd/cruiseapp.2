"""The driver's Waybill (owner 2026-12-14, "hazlo como el de Lyft").

What an airport or port officer asks to see: the driver, the car and the
trip in progress or the last completed one. Miami International's TNC
policy (Operational Directive 18-03, section I) asks for the driver's
identity and colour photo, the car's make and model, its plate, and for that
trip the rider's name and the pickup (section M adds the drop-off). The
fields follow Lyft's own waybill, in its order, and stay in English: the
page is read by the officer, not by the driver.

Florida only for now (owner 2026-12-14): a driver who drives in Florida,
is in Florida right now, or whose trip starts or ends there. That gate is
the driver's "current trip" waybill (`waybill_for`); every trip also has
its own (`waybill_for_trip`) in any state, for the driver, the rider
(without the licence) and the panel.

The driver's licence number lives in an AppConfig row
(`driver_license:{id}` = {"number", "state"}), no schema change: the panel
writes it, and so does the background-check form when the driver types it.
"""
from __future__ import annotations

import json
import logging
import re
from datetime import datetime, timezone
from typing import Optional

from sqlalchemy import select

from models.database import AppConfig, Trip, User, Vehicle
from services import cruise_ports, local_zone
from services.market_area import market_of
from utils.helpers import _abs_photo_url, _resolve_rider_display, vehicle_car_line

REQUESTED_VIA = "Cruiseinride, Inc."  # owner 2026-12-14

# A trip on the road: from the driver's yes until the rider gets out.
LIVE_STATUSES = ("accepted", "driver_en_route", "arrived", "in_trip")

_LICENSE_RE = re.compile(r"^[A-Z0-9][A-Z0-9 -]{3,24}$")


class LicenseError(ValueError):
    pass


def _key(driver_id: int) -> str:
    return f"driver_license:{int(driver_id)}"


def clean_license(number, state) -> tuple[str, str]:
    """("M246-213-46-000-0", "FL") or LicenseError — letters, digits,
    spaces and dashes, as printed on the card."""
    num = re.sub(r"\s+", " ", str(number or "").strip().upper())
    st = str(state or "").strip().upper()
    if not _LICENSE_RE.match(num):
        raise LicenseError("El número de licencia no es válido")
    if not (len(st) == 2 and st.isalpha()):
        raise LicenseError("El estado debe ser de 2 letras (FL, AL…)")
    return num, st


async def get_license(db, driver_id: int) -> Optional[dict]:
    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == _key(driver_id))
    )).scalar_one_or_none()
    if row is None or not row.value:
        return None
    try:
        data = json.loads(row.value)
    except (TypeError, ValueError):
        logging.warning("[Waybill] unreadable licence row for driver %s", driver_id)
        return None
    if not isinstance(data, dict) or not data.get("number"):
        return None
    return {"number": str(data["number"]), "state": str(data.get("state") or "")}


async def set_license(db, driver_id: int, number, state) -> dict:
    """Stores (or replaces) the licence; the caller commits."""
    num, st = clean_license(number, state)
    value = json.dumps({"number": num, "state": st,
                        "updated_at": datetime.now(timezone.utc).isoformat()})
    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == _key(driver_id)).with_for_update()
    )).scalar_one_or_none()
    if row is None:
        db.add(AppConfig(key=_key(driver_id), value=value,
                         description="Driver licence number (waybill)"))
    else:
        row.value = value
    return {"number": num, "state": st}


def _aware(dt: Optional[datetime]) -> Optional[datetime]:
    if dt is not None and dt.tzinfo is None:
        return dt.replace(tzinfo=timezone.utc)
    return dt


def _when(trip: Trip, dt: Optional[datetime]) -> str:
    """"Dec 14, 2026 · 7:12 PM" in the pickup's own time (rule #68)."""
    dt = _aware(dt)
    if dt is None:
        return ""
    local = dt.astimezone(local_zone.zone_for(trip.pickup_lat, trip.pickup_lng))
    clock = local.strftime("%I:%M %p").lstrip("0")
    return f"{local.strftime('%b')} {local.day}, {local.year} · {clock}"


def _full_name(full: str) -> str:
    """"Maria Gomez" — the passenger's whole name on the driver's and the
    panel's copy (owner 2026-12-20, looking at his own Waybill: "no aparece
    el apellido de la pasajera"): it is what an officer compares with the
    passenger's ID."""
    return " ".join(p for p in (full or "").split() if p)


def _short_name(full: str) -> str:
    """"Maria G" — first name and last initial: the rider's own copy."""
    parts = [p for p in (full or "").split() if p]
    if not parts:
        return ""
    if len(parts) == 1:
        return parts[0]
    return f"{parts[0]} {parts[-1][0].upper()}"


def _in_florida(driver: User, trip: Optional[Trip]) -> bool:
    if (getattr(driver, "drive_state", None) or "").strip().upper() == "FL":
        return True
    if market_of(getattr(driver, "lat", None), getattr(driver, "lng", None)) == "FL":
        return True
    if trip is not None:
        if market_of(trip.pickup_lat, trip.pickup_lng) == "FL":
            return True
        if market_of(getattr(trip, "dropoff_lat", None),
                     getattr(trip, "dropoff_lng", None)) == "FL":
            return True
    return False


async def _trip_for(db, driver_id: int) -> tuple[Optional[Trip], bool]:
    """(trip, live): the one on the road now, else the last completed."""
    live = (await db.execute(
        select(Trip).where(Trip.driver_id == driver_id,
                           Trip.status.in_(LIVE_STATUSES))
        .order_by(Trip.id.desc()).limit(1)
    )).scalar_one_or_none()
    if live is not None:
        return live, True
    done = (await db.execute(
        select(Trip).where(Trip.driver_id == driver_id, Trip.status == "completed")
        .order_by(Trip.completed_at.desc().nullslast(), Trip.id.desc()).limit(1)
    )).scalar_one_or_none()
    return done, False


def _short_driver_name(first, last) -> str:
    """"Carlos M." — what the rider sees of the driver (never the surname)."""
    first = (first or "").strip()
    last = (last or "").strip()
    if not first:
        return f"{last[0].upper()}." if last else ""
    return f"{first} {last[0].upper()}." if last else first


def _trip_status_word(trip: Trip) -> str:
    """The Status line of a trip's waybill, whatever state it is in."""
    status = (trip.status or "").strip().lower()
    if status == "completed":
        return "completed"
    if status.startswith("cancel"):
        return "cancelled"
    if status in LIVE_STATUSES:
        return "in_progress"
    return "upcoming"


async def waybill_for_trip(db, trip: Trip, *, include_license: bool) -> dict:
    """The waybill of ONE trip (owner 2026-12-14: "el waybill para todos los
    viajes debe de existir en el panel y en la app también para los drivers
    y riders"): any status, any state — no Florida gate here.

    `include_license` is the driver's own copy and the panel's: the full
    name and the licence on file. The rider's copy never carries the
    licence and shows the driver as "Carlos M.".

    The car is the driver's active vehicle (a trip does not keep which car
    drove it).
    """
    from routers.drivers import _get_active_vehicle
    from routers.trips import _plate_state

    driver: Optional[User] = None
    if trip.driver_id:
        driver = (await db.execute(
            select(User).where(User.id == trip.driver_id)
        )).scalar_one_or_none()

    veh: Optional[Vehicle] = await _get_active_vehicle(db, driver.id) if driver else None
    plate = ""
    plate_state = ""
    if driver is not None:
        plate = ((veh.plate if veh else None) or getattr(driver, "plate_number", None) or "").strip().upper()
        plate_state = _plate_state(veh, driver)
    lic = await get_license(db, driver.id) if (driver is not None and include_license) else None

    if driver is None:
        driver_name = ""
    elif include_license:
        driver_name = f"{driver.first_name or ''} {driver.last_name or ''}".strip()
    else:
        driver_name = _short_driver_name(driver.first_name, driver.last_name)

    rider = None
    if trip.rider_id:
        rider = (await db.execute(
            select(User).where(User.id == trip.rider_id)
        )).scalar_one_or_none()
    name, _phone = _resolve_rider_display(trip, rider)
    status = _trip_status_word(trip)
    return {
        "enabled": True,
        "driver_name": driver_name,
        "driver_photo_url": (_abs_photo_url(driver.photo_url) or "") if driver is not None else "",
        "plate": f"{plate_state} {plate}".strip() if plate else "",
        "license": {"number": lic["number"], "state": lic["state"]} if lic else None,
        "vehicle": vehicle_car_line(veh.make, veh.model, veh.color, "en") if veh else "",
        "requested_via": REQUESTED_VIA,
        "trip": {
            "id": trip.id,
            "status": status,
            "passenger_name": _full_name(name) if include_license else _short_name(name),
            "from": cruise_ports.waybill_text(trip.pickup_address),
            "to": cruise_ports.waybill_text(trip.dropoff_address),
            "requested_at": _when(trip, trip.created_at),
            "completed_at": _when(trip, trip.completed_at) if status == "completed" else "",
        },
    }


async def waybill_for(db, driver: User) -> dict:
    trip, live = await _trip_for(db, driver.id)
    if not _in_florida(driver, trip):
        return {"enabled": False}

    from routers.drivers import _get_active_vehicle
    from routers.trips import _plate_state

    veh: Optional[Vehicle] = await _get_active_vehicle(db, driver.id)
    plate = ((veh.plate if veh else None) or getattr(driver, "plate_number", None) or "").strip().upper()
    plate_state = _plate_state(veh, driver)
    lic = await get_license(db, driver.id)

    out = {
        "enabled": True,
        "driver_name": f"{driver.first_name or ''} {driver.last_name or ''}".strip(),
        "driver_photo_url": driver.photo_url or "",
        "plate": f"{plate_state} {plate}".strip() if plate else "",
        "license": f"{lic['state']} {lic['number']}".strip() if lic else "",
        "vehicle": vehicle_car_line(veh.make, veh.model, veh.color, "en") if veh else "",
        "requested_via": REQUESTED_VIA,
        "trip": None,
    }
    if trip is not None:
        rider = None
        if trip.rider_id:
            rider = (await db.execute(
                select(User).where(User.id == trip.rider_id)
            )).scalar_one_or_none()
        name, _phone = _resolve_rider_display(trip, rider)
        out["trip"] = {
            "id": trip.id,
            "status": "in_progress" if live else "completed",
            "passenger_name": _full_name(name),
            "from": cruise_ports.waybill_text(trip.pickup_address),
            "to": cruise_ports.waybill_text(trip.dropoff_address),
            "requested_at": _when(trip, trip.created_at),
            "completed_at": "" if live else _when(trip, trip.completed_at),
        }
    return out
