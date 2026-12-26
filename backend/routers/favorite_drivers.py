"""Favorite drivers — the rider's list, asking for one on a reservation, and
the driver's "No puedo ese día". All the rules live in
services/favorite_drivers.py; these are the doors.

Reservations only: a ride for now never goes through here.
"""
import logging
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import Trip, User, get_db
from services import favorite_drivers as fav
from utils.helpers import user_lang
from utils.security import _get_current_user, _verify_api_key

router = APIRouter(tags=["favorite-drivers"])


def _rider_only(user: User) -> None:
    if (user.role or "") != "rider":
        raise HTTPException(403, "Only riders keep favorite drivers")


async def _body(request: Request) -> dict:
    try:
        body = await request.json()
    except Exception:
        raise HTTPException(400, "Expected an object")
    if not isinstance(body, dict):
        raise HTTPException(400, "Expected an object")
    return body


def _int(value, name: str) -> int:
    try:
        if isinstance(value, bool):
            raise ValueError
        return int(value)
    except (TypeError, ValueError):
        raise HTTPException(422, name)


# ── the list ─────────────────────────────────────────────────────────────

@router.get("/favorite-drivers", dependencies=[Depends(_verify_api_key)])
async def my_favorite_drivers(vehicle_type: Optional[str] = Query(None, max_length=40),
                              user: User = Depends(_get_current_user),
                              db: AsyncSession = Depends(get_db)):
    _rider_only(user)
    return await fav.list_favorites(db, user, vehicle_type)


@router.post("/favorite-drivers", dependencies=[Depends(_verify_api_key)])
async def save_favorite_driver(request: Request, user: User = Depends(_get_current_user),
                               db: AsyncSession = Depends(get_db)):
    _rider_only(user)
    body = await _body(request)
    if body.get("driver_id") is not None:
        return await fav.save_favorite(db, user, driver_id=_int(body["driver_id"], "driver_id"))
    if body.get("trip_id") is not None:
        return await fav.save_favorite(db, user, trip_id=_int(body["trip_id"], "trip_id"))
    raise HTTPException(422, "driver_id")


# Declared before /favorite-drivers/{driver_id}: "intent" is not a driver.
@router.post("/favorite-drivers/intent", dependencies=[Depends(_verify_api_key)])
async def set_favorite_intent(request: Request, user: User = Depends(_get_current_user),
                              db: AsyncSession = Depends(get_db)):
    """Sent right before the reservation is created, so the favorite is
    asked first and nobody else hears about it in between."""
    _rider_only(user)
    body = await _body(request)
    return await fav.set_intent(db, user, _int(body.get("driver_id"), "driver_id"),
                                body.get("scheduled_at"), body.get("vehicle_type"))


@router.delete("/favorite-drivers/intent", dependencies=[Depends(_verify_api_key)])
async def clear_favorite_intent(user: User = Depends(_get_current_user),
                                db: AsyncSession = Depends(get_db)):
    _rider_only(user)
    return await fav.clear_intent(db, user)


@router.get("/favorite-drivers/trip/{trip_id}", dependencies=[Depends(_verify_api_key)])
async def favorite_status_for_trip(trip_id: int, user: User = Depends(_get_current_user),
                                   db: AsyncSession = Depends(get_db)):
    _rider_only(user)
    return await fav.trip_status(db, user, trip_id)


@router.delete("/favorite-drivers/{driver_id}", dependencies=[Depends(_verify_api_key)])
async def remove_favorite_driver(driver_id: int, user: User = Depends(_get_current_user),
                                 db: AsyncSession = Depends(get_db)):
    _rider_only(user)
    return await fav.remove_favorite(db, user, driver_id)


# ── asking for one on a reservation ──────────────────────────────────────

@router.post("/trips/{trip_id}/preferred-driver", dependencies=[Depends(_verify_api_key)])
async def ask_for_favorite(trip_id: int, request: Request, user: User = Depends(_get_current_user),
                           db: AsyncSession = Depends(get_db)):
    _rider_only(user)
    body = await _body(request)
    return await fav.request_driver(db, user, trip_id, _int(body.get("driver_id"), "driver_id"))


@router.get("/trips/{trip_id}/preferred-driver", dependencies=[Depends(_verify_api_key)])
async def favorite_request_of_trip(trip_id: int, user: User = Depends(_get_current_user),
                                   db: AsyncSession = Depends(get_db)):
    trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
    if trip is None:
        raise HTTPException(404, "Trip not found")
    if trip.rider_id != user.id and (user.role or "") not in ("admin", "dispatch"):
        raise HTTPException(403, "Not your trip")
    lang = user_lang(user)
    if trip.rider_id != user.id:
        rider = (await db.execute(select(User).where(User.id == trip.rider_id))).scalar_one_or_none()
        lang = user_lang(rider) if rider is not None else lang
    return await fav.view(db, trip, lang)


@router.delete("/trips/{trip_id}/preferred-driver", dependencies=[Depends(_verify_api_key)])
async def change_to_any_driver(trip_id: int, user: User = Depends(_get_current_user),
                               db: AsyncSession = Depends(get_db)):
    _rider_only(user)
    return await fav.cancel_request(db, user, trip_id)


# ── the driver ───────────────────────────────────────────────────────────

@router.post("/scheduled-trips/{trip_id}/favorite-decline", dependencies=[Depends(_verify_api_key)])
async def favorite_cannot_that_day(trip_id: int, user: User = Depends(_get_current_user),
                                   db: AsyncSession = Depends(get_db)):
    if (user.role or "") != "driver":
        raise HTTPException(403, "Only drivers answer a reservation")
    try:
        return await fav.decline(db, user, trip_id)
    except HTTPException:
        raise
    except Exception:
        logging.exception("[Favorites] decline failed (trip %s, driver %s)", trip_id, user.id)
        raise HTTPException(503, "Try again")
