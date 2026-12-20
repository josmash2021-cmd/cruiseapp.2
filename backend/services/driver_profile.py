"""The driver's profile (owner 2026-12-11, design B "cards", each part with
its own page): compliments riders give with 5 stars, the "About you" the
driver writes for riders, and everything the profile pages read.

Stored in AppConfig rows (no schema change):

  * compliment:{driver_id}:{trip_id} = "friendly,clean_car"  (one per trip)
  * driver_about:{driver_id}          = {"languages": [...], "hometown": "...", "bio": "..."}

Rider comments are shown to the driver ANONYMOUSLY (no rider name), only
4-5 star ones, like Lyft — a name next to a 1-star comment invites
retaliation.
"""
from __future__ import annotations

import json
import re
from datetime import datetime, timezone
from typing import Optional

from sqlalchemy import func, select

COMPLIMENTS = ("friendly", "clean_car", "smooth_driving", "great_route", "conversation", "music")
LANGUAGES = ("es", "en", "pt", "fr", "ht", "it", "de", "ru", "zh", "ar")
HOMETOWN_MAX = 60
BIO_MAX = 160

_PHONE = re.compile(r"(?:\d[\s\-.()]*){7,}")
_LINK = re.compile(r"(https?://|www\.|\.com\b|\.net\b|@\w)", re.IGNORECASE)


def _clean(text: Optional[str], limit: int) -> str:
    t = re.sub(r"\s+", " ", (text or "").strip())
    return t[:limit]


class AboutError(ValueError):
    pass


def validate_about(body: dict) -> dict:
    """What a driver may show riders. No phone numbers, links, e-mails or
    handles: contact goes through the app."""
    langs = []
    for code in body.get("languages") or []:
        c = str(code).lower().strip()
        if c in LANGUAGES and c not in langs:
            langs.append(c)
    hometown = _clean(body.get("hometown"), HOMETOWN_MAX)
    bio = _clean(body.get("bio"), BIO_MAX)
    for field, text in (("hometown", hometown), ("bio", bio)):
        if _PHONE.search(text) or _LINK.search(text):
            raise AboutError(f"{field}: no phone numbers, links or handles")
    return {"languages": langs, "hometown": hometown, "bio": bio}


async def _config(db, key: str):
    from models.database import AppConfig
    return (await db.execute(select(AppConfig).where(AppConfig.key == key))).scalar_one_or_none()


async def get_about(db, driver_id: int) -> Optional[dict]:
    row = await _config(db, f"driver_about:{driver_id}")
    if row is None:
        return None
    try:
        data = json.loads(row.value)
        return data if isinstance(data, dict) else None
    except (TypeError, ValueError):
        return None


async def set_about(db, driver_id: int, body: dict) -> dict:
    from models.database import AppConfig
    data = validate_about(body)
    key = f"driver_about:{driver_id}"
    row = await _config(db, key)
    value = json.dumps(data, ensure_ascii=False)
    if row is None:
        db.add(AppConfig(key=key, value=value, description="Driver 'About you' shown to riders"))
    else:
        row.value = value
        row.updated_at = datetime.now(timezone.utc)
    await db.commit()
    return data


async def add_compliments(db, trip, keys: list) -> list[str]:
    """Store the compliments a rider gave on a 5-star trip. Unknown keys are
    dropped; one set per trip (a second call is refused by the caller)."""
    from models.database import AppConfig
    clean = [k for k in COMPLIMENTS if k in {str(x) for x in (keys or [])}]
    if not clean:
        return []
    db.add(AppConfig(key=f"compliment:{trip.driver_id}:{trip.id}", value=",".join(clean),
                     description="Rider compliments (5 stars)"))
    await db.commit()
    return clean


async def has_compliments(db, trip) -> bool:
    return await _config(db, f"compliment:{trip.driver_id}:{trip.id}") is not None


async def compliment_counts(db, driver_id: int) -> dict[str, int]:
    from models.database import AppConfig
    values = (await db.execute(
        select(AppConfig.value).where(AppConfig.key.like(f"compliment:{driver_id}:%"))
    )).scalars().all()
    counts = {k: 0 for k in COMPLIMENTS}
    for v in values:
        for k in (v or "").split(","):
            if k in counts:
                counts[k] += 1
    return counts


async def ratings_summary(db, driver_id: int, *, comments: int = 20) -> dict:
    from models.database import Rating
    dist = dict((await db.execute(
        select(Rating.stars, func.count(Rating.id)).where(Rating.to_user_id == driver_id).group_by(Rating.stars)
    )).all())
    rows = (await db.execute(
        select(Rating.stars, Rating.comment, Rating.created_at)
        .where(Rating.to_user_id == driver_id, Rating.stars >= 4,
               Rating.comment.isnot(None), func.length(func.trim(Rating.comment)) > 0)
        .order_by(Rating.created_at.desc(), Rating.id.desc()).limit(comments)
    )).all()
    return {
        "count": int(sum(dist.values())),
        "distribution": {str(s): int(dist.get(s, 0)) for s in (5, 4, 3, 2, 1)},
        "comments": [
            {"stars": int(s), "text": (c or "").strip()[:400],
             "date": (at if at.tzinfo else at.replace(tzinfo=timezone.utc)).date().isoformat() if at else None}
            for s, c, at in rows
        ],
    }


async def _vehicle(db, driver_id: int) -> Optional[dict]:
    from models.database import Vehicle
    v = (await db.execute(
        # The car he drives: the same one dispatch and the Waybill use
        # (drivers._get_active_vehicle). An ARCHIVED car can still carry
        # is_active — driver 469's profile showed an Alfa Romeo he had
        # archived instead of his Suburban (owner 2026-12-20).
        select(Vehicle).where(Vehicle.user_id == driver_id,
                              Vehicle.archived_at.is_(None))
        .order_by(Vehicle.is_active.desc(), Vehicle.created_at.asc(),
                  Vehicle.id.asc()).limit(1)
    )).scalar_one_or_none()
    if v is None:
        return None
    return {"make": v.make, "model": v.model, "year": v.year, "color": v.color,
            "plate": v.plate, "vehicle_type": v.vehicle_type}


async def _since(db, driver) -> Optional[str]:
    from models.database import Trip
    first = (await db.execute(
        select(func.min(Trip.completed_at)).where(Trip.driver_id == driver.id, Trip.status == "completed")
    )).scalar()
    when = first or driver.created_at
    return (when if when.tzinfo else when.replace(tzinfo=timezone.utc)).date().isoformat() if when else None


async def driver_profile(db, driver) -> dict:
    """Everything the driver's own profile pages show (beyond /stats)."""
    from services import driver_achievements, driver_levels
    level = await driver_levels.driver_status(db, driver)
    counts = await compliment_counts(db, driver.id)
    return {
        "driver_id": driver.id,
        "first_name": driver.first_name,
        "last_name": driver.last_name,
        "photo_url": driver.photo_url,
        "city": driver.drive_city,
        "state": driver.drive_state,
        "since": await _since(db, driver),
        "rating": round(float(driver.average_rating), 2) if driver.average_rating is not None else None,
        "ratings": await ratings_summary(db, driver.id),
        "compliments": {"total": sum(counts.values()), "counts": counts},
        "achievements": await driver_achievements.achievements(db, driver.id),
        "about": await get_about(db, driver.id),
        "vehicle": await _vehicle(db, driver.id),
        "level": {k: level[k] for k in ("level", "points", "next_level", "next_points", "points_to_next")},
    }


async def public_profile(db, driver) -> dict:
    """What a rider sees about their driver: first name and initial, photo,
    rating, trips, since, level, top compliments, About, top achievement.
    Never the phone, the last name or the exact numbers of anything else."""
    from services import driver_achievements, driver_levels
    counts = await compliment_counts(db, driver.id)
    top = sorted(((k, n) for k, n in counts.items() if n > 0), key=lambda kv: -kv[1])[:3]
    ach = await driver_achievements.achievements(db, driver.id)
    trips_family = next((f for f in ach["families"] if f["key"] == "trips"), None)
    last = (driver.last_name or "").strip()
    return {
        "first_name": driver.first_name,
        "last_initial": (last[:1] + ".") if last else "",
        "photo_url": driver.photo_url,
        "rating": round(float(driver.average_rating), 2) if driver.average_rating is not None else None,
        "trips": trips_family["count"] if trips_family else 0,
        "since": await _since(db, driver),
        "level": driver_levels.LEVELS[await driver_levels.level_of(db, driver)],
        "compliments": [{"key": k, "count": n} for k, n in top],
        "about": await get_about(db, driver.id),
        "vehicle": await _vehicle(db, driver.id),
    }
