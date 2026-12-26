"""The stars drivers give a rider (owner 2026-12-26: "las estrellas que ponen
los conductores quedan guardadas en la ficha del pasajero").

Where they live — nothing new in the schema:

  * a rider with an account of their own: one `ratings` row per trip
    (from the driver, to the rider) and the step on `users.average_rating`
    (services/rating_actions.apply_rider_rating). That is the storage the
    rider's ★ was always read from (`utils.helpers._compute_user_rating`:
    the stored score, shown only once somebody has rated them), so the
    rider's Account screen and the ★ a driver sees on an offer follow with
    no other change.
  * every rated trip: one AppConfig row, `driver_rating:{trip_id}` — the
    trip's own record (stars, the chips, who, when, whether it counted) and
    what makes the rating once per trip.
  * a booking on a shared account (the website's booking account, an
    agency's backing account): ONLY the trip's record. That account is not
    a person; an average on it would be an average of strangers.

`summary()` is the one place the panel reads the number from.
"""
from __future__ import annotations

import json
import logging
from typing import Optional

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import AppConfig, Rating, User

PREFIX = "driver_rating:"


def rating_key(trip_id: int) -> str:
    return f"{PREFIX}{trip_id}"


async def stored(db: AsyncSession, trip_id: int) -> Optional[dict]:
    """What the driver gave the passenger of this trip, or None."""
    value = (await db.execute(
        select(AppConfig.value).where(AppConfig.key == rating_key(trip_id))
    )).scalar_one_or_none()
    if not value:
        return None
    try:
        data = json.loads(value)
    except (TypeError, ValueError):
        logging.warning("[RiderRating] unreadable row %s", rating_key(trip_id))
        return None
    return data if isinstance(data, dict) else None


async def summary(db: AsyncSession, rider_id: int) -> dict:
    """The ratings drivers gave this rider.

    `average` is the plain mean of the stars (one decimal) and goes with
    `distribution`; `app_score` is the number the apps show — the stored
    step score, which moves by a fixed step per rating and so is not the
    mean. Both None until a driver has rated them.
    """
    rows = (await db.execute(
        select(Rating.stars, func.count(Rating.id))
        .where(Rating.to_user_id == rider_id)
        .group_by(Rating.stars)
    )).all()
    distribution = {str(s): 0 for s in (5, 4, 3, 2, 1)}
    total = 0
    weighted = 0
    for stars, n in rows:
        try:
            s = int(stars)
        except (TypeError, ValueError):
            continue
        if not 1 <= s <= 5:
            continue
        distribution[str(s)] += int(n or 0)
        total += int(n or 0)
        weighted += s * int(n or 0)

    app_score = None
    if total:
        score = (await db.execute(
            select(User.average_rating).where(User.id == rider_id)
        )).scalar_one_or_none()
        app_score = round(float(score), 1) if score is not None else None

    return {
        "average": round(weighted / total, 1) if total else None,
        "count": total,
        "distribution": distribution,
        "app_score": app_score,
    }
