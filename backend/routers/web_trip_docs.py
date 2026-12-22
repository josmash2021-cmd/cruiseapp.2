"""The website's rider sees the receipt and the waybill of their own ride,
like in the app (owner 2026-12-22: "falta que vean su recibo y waybill").

  GET /auth/web/trips/{id}/receipt → the same lines the app's receipt shows
      (they add up to the total, services/fare_receipt.py), the hours in the
      pickup's clock, the driver and car, and what the ride was paid with
      as Stripe has it (Google Pay / Apple Pay / the card)
  GET /auth/web/trips/{id}/waybill → the trip's waybill, the rider's copy:
      never the driver's licence, the driver as "Carlos M."

Both need the website's session token and the ride must be that rider's
own (trip.rider_id). A guest booking has no account behind it, so it has
no receipt here. Read-only.
"""
from __future__ import annotations

import logging

from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import Trip, User, get_db
from routers.web_verification import _web_rider

router = APIRouter()

# What the page draws. Nothing about the driver's pay or Cruise's share
# leaves the server on this route.
_RECEIPT_KEYS = (
    "trip_id", "receipt_number", "driver_first_name", "items", "taxes", "currency",
    "issued_at", "is_final", "subtotal_cents", "total_cents", "subtotal", "total",
    "tip_amount", "original_fare", "promo_total", "promotion_discount", "is_courtesy",
    "cruise_cash", "refund_amount", "payment_method", "pickup_address",
    "dropoff_address", "completed_at", "tier", "trip_status", "payment_status",
    "local_times", "driver", "distance_miles", "duration_minutes",
)


async def _own_trip(trip_id: int, user: User, db: AsyncSession) -> Trip:
    trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
    if trip is None:
        raise HTTPException(404, "Trip not found")
    if trip.rider_id != user.id:
        raise HTTPException(403, "Not your trip")
    return trip


@router.get("/auth/web/trips/{trip_id}/receipt")
async def web_trip_receipt(trip_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    user = await _web_rider(request, db)
    trip = await _own_trip(trip_id, user, db)
    from routers.trips import get_fare_breakdown  # lazy: import cycle
    full = await get_fare_breakdown(trip_id, user=user, db=db)
    out = {k: full.get(k) for k in _RECEIPT_KEYS}
    out["scheduled_at"] = trip.scheduled_at.isoformat() if trip.scheduled_at else None
    paid = None
    if trip.stripe_payment_intent_id and (trip.funding_source or "rider") == "rider":
        try:
            from services import trip_paid_with
            found = await trip_paid_with.paid_with(trip.stripe_payment_intent_id)
            if found:
                paid = {k: found.get(k) for k in ("state", "label", "wallet_name", "brand", "last4")}
        except Exception:  # noqa: BLE001 — the receipt opens without it
            logging.warning("[WebReceipt] trip %s: payment lookup failed", trip.id, exc_info=True)
    out["paid_with"] = paid
    return out


@router.get("/auth/web/trips/{trip_id}/waybill")
async def web_trip_waybill(trip_id: int, request: Request, db: AsyncSession = Depends(get_db)):
    user = await _web_rider(request, db)
    trip = await _own_trip(trip_id, user, db)
    from services import driver_waybill
    return await driver_waybill.waybill_for_trip(db, trip, include_license=False)
