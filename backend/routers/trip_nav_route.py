"""The driver's navigation route, for the panel (owner 2026-12-14, "quiero ver
la ruta exacta que está haciendo, cómo le aparece a él en el mapa de
navegación").

  POST /trips/{trip_id}/nav-route  the line the driver's navigation shows
                                   now (services/trip_nav_route.py)

Only the trip's driver, only while he drives it. The app sends it
fire-and-forget from the navigation: this endpoint never answers 5xx for a
store problem (the app's circuit breaker counts 5xx as the backend being
down) — it answers 200 with `stored: false` and the server logs it.
"""
from __future__ import annotations

import logging
import math
from typing import List, Literal, Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, ConfigDict, Field, field_validator
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import Trip, User, get_db
from services import trip_nav_route
from utils.security import _get_current_user, _verify_api_key

router = APIRouter()

MIN_POINTS = 2
MAX_POINTS = 800


class NavRouteIn(BaseModel):
    # A newer app may send more fields: ignored, never a 422.
    model_config = ConfigDict(extra="ignore", allow_inf_nan=False)
    leg: Literal["pickup", "dropoff"]
    # [lng, lat] pairs, as GeoJSON.
    coords: List[List[float]] = Field(..., min_length=MIN_POINTS, max_length=MAX_POINTS)
    eta_s: Optional[int] = Field(None, ge=0, le=86400)
    meters: Optional[float] = Field(None, ge=0, le=5_000_000)

    @field_validator("coords")
    @classmethod
    def _valid_coords(cls, v: List[List[float]]) -> List[List[float]]:
        for pair in v:
            if len(pair) != 2:
                raise ValueError("each point is [lng, lat]")
            lng, lat = pair
            if not (math.isfinite(lng) and math.isfinite(lat)):
                raise ValueError("coordinates must be finite")
            if abs(lat) > 90 or abs(lng) > 180:
                raise ValueError("coordinates out of range")
        return v


@router.post("/trips/{trip_id}/nav-route", dependencies=[Depends(_verify_api_key)])
async def post_nav_route(trip_id: int, body: NavRouteIn,
                         user: User = Depends(_get_current_user),
                         db: AsyncSession = Depends(get_db)):
    trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
    if trip is None:
        raise HTTPException(404, "Trip not found")
    if (user.role or "") != "driver" or trip.driver_id != user.id:
        raise HTTPException(403, "Only the trip's driver can send its route")
    status = (trip.status or "").lower()
    if status not in trip_nav_route.LEG_FOR_STATUS:
        raise HTTPException(409, f"Trip is not being driven (status {trip.status})")
    # The leg is kept as sent: the app flips to the drop-off a moment before
    # the server's status says in_trip; the panel only shows the route whose
    # leg matches the status it reads.
    stored = await trip_nav_route.remember_route(
        trip.id, user.id, body.leg, body.coords, body.eta_s, body.meters)
    if stored:
        logging.info("[NavRoute] trip=%s driver=%s leg=%s points=%d eta_s=%s",
                     trip.id, user.id, body.leg, len(body.coords), body.eta_s)
    else:
        logging.warning("[NavRoute] trip=%s driver=%s leg=%s not stored",
                        trip.id, user.id, body.leg)
    return {"ok": True, "stored": stored}
