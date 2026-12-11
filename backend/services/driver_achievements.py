"""Driver achievements (owner 2026-12-11): there is ALWAYS a next goal, and
each achievement adds 100 points ONCE to the driver's level points in the
month it is earned (services/driver_levels.py). No money.

Families, each a chain of goals:

  * trips     — completed trips: 1, 50, 100, 250, 500, 1,000, 2,500, 5,000, 10,000
  * airports  — completed airport trips: 10, 25, 50, 100, 250, 500
  * five_star — 5-star ratings received: 25, 100, 250, 500, 1,000
  * years     — years since the first completed trip: 1, 2, 3, …

Everything is DERIVED from trips and ratings (the date of the Nth trip, the
Nth five-star rating, the anniversary), so nothing has to be stored and
nothing can drift. Test riders' trips (review_test) and payout-excluded
trips never count, like for level points.
"""
from __future__ import annotations

import time
from datetime import datetime, timezone
from typing import Optional

from sqlalchemy import or_, select

FAMILIES: dict[str, tuple[int, ...]] = {
    "trips": (1, 50, 100, 250, 500, 1000, 2500, 5000, 10000),
    "airports": (10, 25, 50, 100, 250, 500),
    "five_star": (25, 100, 250, 500, 1000),
    "years": (),  # 1, 2, 3, … open-ended
}
ORDER = ("trips", "five_star", "airports", "years")
POINTS_EACH = 100

_TTL_S = 120.0
_cache: dict[int, tuple[float, dict]] = {}


def clear_cache() -> None:
    _cache.clear()


def _utc(dt: Optional[datetime]) -> Optional[datetime]:
    if dt is None:
        return None
    return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)


def _anniversary(anchor: datetime, years: int) -> datetime:
    try:
        return anchor.replace(year=anchor.year + years)
    except ValueError:  # Feb 29
        return anchor.replace(year=anchor.year + years, day=28)


async def _facts(db, driver_id: int) -> dict:
    from models.database import Rating, Trip
    trips = (await db.execute(
        select(Trip.completed_at, Trip.is_airport)
        .where(Trip.driver_id == driver_id, Trip.status == "completed",
               Trip.completed_at.isnot(None),
               or_(Trip.payout_excluded.is_(None), Trip.payout_excluded == False),  # noqa: E712
               or_(Trip.funding_source.is_(None), Trip.funding_source != "review_test"))
        .order_by(Trip.completed_at.asc(), Trip.id.asc())
    )).all()
    fives = (await db.execute(
        select(Rating.created_at).where(Rating.to_user_id == driver_id, Rating.stars == 5)
        .order_by(Rating.created_at.asc(), Rating.id.asc())
    )).scalars().all()
    trip_dates = [_utc(t) for t, _ in trips]
    airport_dates = [_utc(t) for t, airport in trips if airport]
    return {"trips": trip_dates, "airports": airport_dates, "five_star": [_utc(d) for d in fives]}


async def achievements(db, driver_id: int, *, now: Optional[datetime] = None, fresh: bool = False) -> dict:
    """Earned achievements (with the date each was earned) and the next goal
    of every family, with progress."""
    now = _utc(now) or datetime.now(timezone.utc)
    if not fresh:
        hit = _cache.get(driver_id)
        if hit and hit[0] > time.monotonic():
            return hit[1]
    facts = await _facts(db, driver_id)
    families = []
    earned_all = []
    for fam in ORDER:
        if fam == "years":
            first = facts["trips"][0] if facts["trips"] else None
            earned = []
            if first is not None:
                n = 1
                while _anniversary(first, n) <= now:
                    earned.append({"n": n, "at": _anniversary(first, n).isoformat()})
                    n += 1
            nxt_n = len(earned) + 1
            if first is None:
                nxt = {"n": 1, "progress": 0, "goal": 365, "at": None}
            else:
                prev = first if nxt_n == 1 else _anniversary(first, nxt_n - 1)
                due = _anniversary(first, nxt_n)
                nxt = {"n": nxt_n, "progress": max(0, (now - prev).days),
                       "goal": max(1, (due - prev).days), "at": due.isoformat()}
            families.append({"key": fam, "earned": earned, "next": nxt,
                             "count": (now - first).days if first else 0})
        else:
            dates = facts[fam]
            earned = [{"n": n, "at": dates[n - 1].isoformat()} for n in FAMILIES[fam] if len(dates) >= n]
            nxt_n = next((n for n in FAMILIES[fam] if len(dates) < n), None)
            nxt = {"n": nxt_n, "progress": len(dates), "goal": nxt_n} if nxt_n else None
            families.append({"key": fam, "earned": earned, "next": nxt, "count": len(dates)})
        earned_all += [{"family": fam, **e} for e in families[-1]["earned"]]
    earned_all.sort(key=lambda e: e["at"], reverse=True)
    out = {
        "families": families,
        "earned": earned_all,
        "earned_count": len(earned_all),
        "points_each": POINTS_EACH,
    }
    _cache[driver_id] = (time.monotonic() + _TTL_S, out)
    return out


async def points_between(db, driver_id: int, start: datetime, end: datetime) -> tuple[int, list[datetime]]:
    """Level points from achievements earned in [start, end): 100 each, and
    when each one landed (for the per-day chart)."""
    data = await achievements(db, driver_id)
    whens = []
    for e in data["earned"]:
        at = datetime.fromisoformat(e["at"])
        if start <= at < end:
            whens.append(at)
    return POINTS_EACH * len(whens), whens
