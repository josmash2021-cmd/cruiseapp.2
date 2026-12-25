"""What cancelling a trip costs right now, shown BEFORE the rider confirms
(owner 2026-12-25: "calculada en la app y en la web para el pasajero y el
conductor"). The rule itself lives in services/cancel_fee.py.

  GET /trips/{trip_id}/cancel-quote          the app: the trip's rider, its
                                             driver, or the panel
  POST /bookings/web/{booking_id}/cancel-quote the website (web key + the
                                             account's own session token)

Read only. The driver and the panel also get what the driver would receive
and, with the driver at the pickup, what a no-show would cost.
"""
from __future__ import annotations

import logging

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import Trip, User, get_db
from services import cancel_fee, vehicle_tiers
from utils.security import _get_current_user, _verify_api_key

router = APIRouter()


def _public(quote: dict, trip: Trip) -> dict:
    # A free quote inside the two free minutes is only good until they end
    # (plus the time to tap): it must not stretch the free window.
    ttl = cancel_fee.QUOTE_TTL_S
    if quote["rule"] == "free_window":
        ttl = min(ttl, int(quote["free_seconds_left"]) + 20)
    return {
        "trip_id": trip.id,
        "fee": quote["fee"],
        "rule": quote["rule"],
        "free_seconds_left": quote["free_seconds_left"],
        "miles": quote["miles"],
        "minutes": quote["minutes"],
        "min_fee": cancel_fee.MIN_FEE,
        "currency": "USD",
        # Sent back with the cancel: that exact amount is what gets charged.
        "token": cancel_fee.sign_quote(trip, quote["fee"], ttl=ttl),
        "valid_seconds": ttl,
    }


def _driver_share(trip: Trip) -> float | None:
    try:
        return float(vehicle_tiers.driver_share_for_trip(trip))
    except ValueError:
        return None  # a VIP still waiting for its % has no share yet


@router.get("/trips/{trip_id}/cancel-quote", dependencies=[Depends(_verify_api_key)])
async def trip_cancel_quote(
    trip_id: int,
    user: User = Depends(_get_current_user),
    db: AsyncSession = Depends(get_db),
):
    trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Trip not found")
    role = getattr(user, "role", None) or ""
    is_driver = trip.driver_id is not None and user.id == trip.driver_id
    privileged = role in ("admin", "dispatch")
    if not (user.id == trip.rider_id or is_driver or privileged):
        raise HTTPException(403, "Not your trip")
    out = _public(await cancel_fee.rider_cancel_quote(db, trip), trip)
    if is_driver or privileged:
        share = _driver_share(trip)
        out["driver_gets"] = round(out["fee"] * share, 2) if share is not None else None
        if (trip.status or "").lower() in cancel_fee.AT_PICKUP:
            from wait_timeout_agent import wait_timeout_agent as _wta
            floor = _wta._get_no_show_min_fee(trip)
            try:
                ns = await cancel_fee.pickup_no_show_fee(db, trip, floor)
            except Exception as exc:
                logging.warning("[CancelFee] no-show quote failed for trip %s: %s", trip.id, exc)
                ns = {"fee": floor, "rule": "distance"}
            out["no_show_fee"] = ns["fee"]
            out["no_show_rule"] = ns["rule"]
            out["no_show_driver_gets"] = round(ns["fee"] * share, 2) if share is not None else None
    return out


@router.post("/bookings/web/{booking_id}/cancel-quote")
async def web_cancel_quote(booking_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    """The website's quote. The web key is in every visitor's page, so the
    amount is only signed for the account the trip belongs to: its session
    token travels in the body (`user_token`). Anyone else gets 403 and the
    page falls back to the cancel that charges nothing."""
    from routers.payments import _verify_web_origin, _web_key_check
    _verify_web_origin(request)
    _web_key_check(request)
    try:
        body = await request.json()
    except Exception:
        body = None
    trip = (await db.execute(select(Trip).where(Trip.id == booking_id))).scalar_one_or_none()
    if not trip:
        raise HTTPException(404, "Booking not found")
    if not cancel_fee.web_rider_is(trip, body.get("user_token") if isinstance(body, dict) else None):
        raise HTTPException(403, "Sign in to see what cancelling costs")
    return _public(await cancel_fee.rider_cancel_quote(db, trip), trip)
