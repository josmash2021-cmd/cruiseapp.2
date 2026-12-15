"""Google's traffic corridor for the driver navigation (owner 2026-12-15).

  POST /routing/traffic-corridor  {origin, destination, waypoints?, heading?}
      → {available: true, source, duration_s, distance_m,
         via: [{lat, lng, bearing, leg}]}
      | {available: false, reason}

Drivers only (rider quotes and booking estimates never pay a Google call).
Always 200 — "Google has nothing" is an ordinary answer the app turns into
its plain Mapbox route; a 5xx would feed the app's circuit breaker.
See services/traffic_corridor.py.
"""
from __future__ import annotations

import math
from typing import List, Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, ConfigDict, Field, field_validator

from models.database import User
from services import traffic_corridor
from utils.security import _get_current_user, _verify_api_key

router = APIRouter()


class _Point(BaseModel):
    model_config = ConfigDict(extra="ignore", allow_inf_nan=False)
    lat: float = Field(..., ge=-90, le=90)
    lng: float = Field(..., ge=-180, le=180)


class CorridorIn(BaseModel):
    # A newer app may send more fields: ignored, never a 422.
    model_config = ConfigDict(extra="ignore", allow_inf_nan=False)
    origin: _Point
    destination: _Point
    # The rider's stops, in visit order (real stopovers, one leg each).
    waypoints: List[_Point] = Field(default_factory=list, max_length=8)
    # Which way the car is moving (reroutes): Google leaves that way.
    heading: Optional[float] = None

    @field_validator("heading")
    @classmethod
    def _heading(cls, v: Optional[float]) -> Optional[float]:
        if v is None or not math.isfinite(v):
            return None
        return v % 360.0


@router.post("/routing/traffic-corridor", dependencies=[Depends(_verify_api_key)])
async def traffic_corridor_route(body: CorridorIn, user: User = Depends(_get_current_user)):
    if (user.role or "") != "driver":
        raise HTTPException(403, "Drivers only")
    return await traffic_corridor.corridor(
        user.id,
        body.origin.model_dump(),
        body.destination.model_dump(),
        [w.model_dump() for w in body.waypoints],
        body.heading,
    )
