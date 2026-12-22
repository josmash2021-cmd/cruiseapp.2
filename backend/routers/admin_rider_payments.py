"""The rider's page in the panel: how each of their rides was paid (owner
2026-12-22, "si pagan con apple pay o google pay debe aparecer").

  GET /admin/users/{id}/trip-payments → their latest rides that have a
      payment in Stripe, each with what Stripe says about it: Google Pay /
      Apple Pay / the card, its last four, and whether the money is held,
      charged, released or refunded.

Read-only. The saved-cards list (rider_payment_methods) and the old
"Historial de pagos" card only know saved cards and rides already charged,
so a web reservation held with a wallet showed nothing at all.
"""
from __future__ import annotations

import logging
from datetime import datetime, timezone
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import Trip, User, get_db
from services import trip_paid_with
from utils.helpers import is_real_reservation
from utils.security import _require_dispatch_auth

router = APIRouter()


def _iso(value: Optional[datetime]) -> Optional[str]:
    if value is None:
        return None
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    return value.isoformat()


def _money(value) -> Optional[float]:
    try:
        return round(float(value), 2) if value is not None else None
    except (TypeError, ValueError):
        return None


@router.get("/admin/users/{user_id}/trip-payments", dependencies=[Depends(_require_dispatch_auth)])
async def admin_rider_trip_payments(
    user_id: int,
    limit: int = Query(12, ge=1, le=25),
    db: AsyncSession = Depends(get_db),
):
    user = (await db.execute(select(User).where(User.id == user_id))).scalar_one_or_none()
    if user is None:
        raise HTTPException(404, "User not found")
    trips = (await db.execute(
        select(Trip)
        .where(Trip.rider_id == user_id, Trip.stripe_payment_intent_id.isnot(None))
        .order_by(Trip.id.desc())
        .limit(limit)
    )).scalars().all()
    try:
        found = await trip_paid_with.paid_with_many(t.stripe_payment_intent_id for t in trips)
    except Exception:  # noqa: BLE001 — the list still opens
        logging.warning("[PaidWith] rider %s: Stripe lookup failed", user_id, exc_info=True)
        found = {}
    rows = []
    for t in trips:
        reservation = bool(is_real_reservation(t))
        rows.append({
            "trip_id": t.id,
            "status": t.status,
            "reservation": reservation,
            "created_at": _iso(t.created_at),
            "scheduled_at": _iso(t.scheduled_at),
            "pickup": {"lat": t.pickup_lat, "lng": t.pickup_lng},
            "pickup_address": t.pickup_address or "",
            "dropoff_address": t.dropoff_address or "",
            "fare": _money(t.fare),
            "payment_status": t.payment_status or "unpaid",
            "paid_with": found.get(str(t.stripe_payment_intent_id)),
        })
    return {"payments": rows}
