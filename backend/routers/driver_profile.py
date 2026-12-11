"""Driver profile routes (services/driver_profile.py).

  GET  /driver-profile/me            the driver's own profile pages
  PUT  /driver-profile/me/about      "About you" (languages, hometown, bio)
  POST /trips/{trip_id}/compliments  the rider's compliments on a 5-star trip
  GET  /trips/{trip_id}/driver-profile  what the rider sees about the driver

Its own paths: under /drivers/{driver_id}/... a literal "me" would be read
as the id and answered 422.
"""
from __future__ import annotations

import logging

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import Rating, Trip, User, get_db
from services import driver_profile
from utils.security import _get_current_user, _verify_api_key

router = APIRouter()


def _driver_only(user: User) -> None:
    if (user.role or "") != "driver":
        raise HTTPException(403, "Only drivers have a driver profile")


@router.get("/driver-profile/me", dependencies=[Depends(_verify_api_key)])
async def my_profile(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    _driver_only(user)
    try:
        return await driver_profile.driver_profile(db, user)
    except Exception:
        logging.exception("[Profile] driver %s profile failed", user.id)
        raise HTTPException(503, "Profile is not available right now")


@router.put("/driver-profile/me/about", dependencies=[Depends(_verify_api_key)])
async def set_my_about(request: Request, user: User = Depends(_get_current_user),
                       db: AsyncSession = Depends(get_db)):
    _driver_only(user)
    body = await request.json()
    if not isinstance(body, dict):
        raise HTTPException(400, "Expected an object")
    try:
        return {"about": await driver_profile.set_about(db, user.id, body)}
    except driver_profile.AboutError as exc:
        raise HTTPException(400, str(exc))


async def _trip(db: AsyncSession, trip_id: int) -> Trip:
    trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
    if trip is None:
        raise HTTPException(404, "Trip not found")
    return trip


@router.post("/trips/{trip_id}/compliments", dependencies=[Depends(_verify_api_key)])
async def add_trip_compliments(trip_id: int, request: Request, user: User = Depends(_get_current_user),
                               db: AsyncSession = Depends(get_db)):
    trip = await _trip(db, trip_id)
    if (user.role or "") != "rider" or trip.rider_id != user.id:
        raise HTTPException(403, "Only the rider of this trip can compliment the driver")
    if not trip.driver_id:
        raise HTTPException(400, "No driver on this trip")
    five = (await db.execute(
        select(Rating.id).where(Rating.trip_id == trip_id, Rating.from_user_id == user.id, Rating.stars == 5)
    )).scalar_one_or_none()
    if five is None:
        raise HTTPException(400, "Compliments come with a 5-star rating")
    if await driver_profile.has_compliments(db, trip):
        raise HTTPException(409, "Already complimented this trip")
    body = await request.json()
    keys = body.get("compliments") if isinstance(body, dict) else None
    if not isinstance(keys, list):
        raise HTTPException(400, "compliments must be a list")
    saved = await driver_profile.add_compliments(db, trip, keys)
    return {"compliments": saved}


@router.get("/trips/{trip_id}/driver-profile", dependencies=[Depends(_verify_api_key)])
async def trip_driver_profile(trip_id: int, user: User = Depends(_get_current_user),
                              db: AsyncSession = Depends(get_db)):
    trip = await _trip(db, trip_id)
    if user.id not in (trip.rider_id, trip.driver_id):
        raise HTTPException(403, "Not your trip")
    if not trip.driver_id:
        raise HTTPException(404, "No driver yet")
    driver = (await db.execute(select(User).where(User.id == trip.driver_id))).scalar_one_or_none()
    if driver is None:
        raise HTTPException(404, "Driver not found")
    return await driver_profile.public_profile(db, driver)
