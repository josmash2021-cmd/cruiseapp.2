"""What the new trip receipt shows around its money lines (owner
2026-12-14, drawing UYudYaqArtSnUrpsRJ3FRt "Recibo nuevo y Waybill en las
apps"): the route to draw, the pickup and drop-off hours in the pickup's own
time (rule #68), the tier, the driver as the rider knows him ("Carlos M.",
photo, stars), his car and plate, and the stars the viewer gave the trip.

Added to GET /trips/{id}/fare-breakdown as extra keys; the money lines
themselves stay services/fare_receipt.py's (they add up to the total).

Never the driver's phone, surname or licence, never the rider's phone.
"""
from __future__ import annotations

import json
import logging
from datetime import datetime, timezone
from typing import Optional

from sqlalchemy import select

from models.database import Rating, Trip, User
from services import local_zone
from services.rider_pricing import canonical_tier
from utils.helpers import _abs_photo_url


def _local(trip: Trip, dt: Optional[datetime]) -> Optional[str]:
    """"2026-12-13T15:42:00" — the wall clock at the pickup, no zone suffix,
    so the app prints exactly this hour wherever the phone is."""
    if dt is None:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    local = dt.astimezone(local_zone.zone_for(trip.pickup_lat, trip.pickup_lng))
    return local.replace(tzinfo=None, microsecond=0).isoformat()


def _short_name(first, last) -> str:
    first = (first or "").strip()
    last = (last or "").strip()
    if not first:
        return ""
    return f"{first} {last[0].upper()}." if last else first


def _stops(trip: Trip) -> list[dict]:
    try:
        parsed = json.loads(trip.stops) if trip.stops else []
    except (TypeError, ValueError):
        return []
    out = []
    for stop in parsed if isinstance(parsed, list) else []:
        if not isinstance(stop, dict):
            continue
        try:
            out.append({"lat": float(stop["lat"]), "lng": float(stop["lng"])})
        except (KeyError, TypeError, ValueError):
            continue
    return out


async def receipt_context(db, trip: Trip, viewer: User) -> dict:
    """The extra receipt keys. Each part is best-effort: a failure leaves
    that part empty and is logged, never the whole receipt."""
    out: dict = {
        "tier": canonical_tier(trip.vehicle_type),
        "trip_status": (trip.status or "").lower(),
        "payment_status": trip.payment_status or "unpaid",
        "pickup_lat": trip.pickup_lat,
        "pickup_lng": trip.pickup_lng,
        "dropoff_lat": trip.dropoff_lat,
        "dropoff_lng": trip.dropoff_lng,
        "stop_points": _stops(trip),
        "local_times": {
            "requested": _local(trip, trip.created_at),
            "pickup": _local(trip, trip.started_at),
            "dropoff": _local(trip, trip.completed_at),
        },
        "driver": None,
        "my_rating": None,
        # "Enviar por correo · maria•••@gmail.com": only the rider's own
        # address, masked; the email itself goes to the account's address.
        "receipt_email_masked": "",
    }
    if trip.rider_id is not None and trip.rider_id == viewer.id:
        from services.trip_receipt_doc import mask_email
        out["receipt_email_masked"] = mask_email(getattr(viewer, "email", None))

    if trip.driver_id:
        try:
            from routers.drivers import _get_active_vehicle
            from routers.trips import _plate_state

            driver = (await db.execute(
                select(User).where(User.id == trip.driver_id)
            )).scalar_one_or_none()
            if driver is not None:
                veh = await _get_active_vehicle(db, driver.id)
                plate = ((veh.plate if veh else None)
                         or getattr(driver, "plate_number", None) or "").strip().upper()
                avg = getattr(driver, "average_rating", None)
                out["driver"] = {
                    "name": _short_name(driver.first_name, driver.last_name),
                    "photo_url": _abs_photo_url(driver.photo_url) or "",
                    "rating": round(float(avg), 1) if avg is not None else None,
                    "vehicle_make": (veh.make or "") if veh else "",
                    "vehicle_model": (veh.model or "") if veh else "",
                    "vehicle_color": (veh.color or "") if veh else "",
                    "plate": plate,
                    "plate_state": _plate_state(veh, driver) if plate else "",
                }
        except Exception:
            logging.exception("[Receipt] trip %s: driver part failed", trip.id)

    try:
        stars = (await db.execute(
            select(Rating.stars).where(Rating.trip_id == trip.id,
                                       Rating.from_user_id == viewer.id)
            .order_by(Rating.id.desc()).limit(1)
        )).scalar_one_or_none()
        out["my_rating"] = int(stars) if stars is not None else None
    except Exception:
        logging.exception("[Receipt] trip %s: rating part failed", trip.id)
    return out
