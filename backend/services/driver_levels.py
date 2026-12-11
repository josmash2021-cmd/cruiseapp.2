"""Driver levels, Lyft-style (owner 2026-12-11; drawing
https://claude.ai/artifact/FGATyNVc5wJKP86KVSK9Zy, real Flutter captures).

A driver earns POINTS each calendar month:

  * 1 point per $1 earned on a completed trip (``trips.driver_earnings``),
  * x2 when the trip started in a peak window (Mon-Fri 6-9 AM and 4-7 PM,
    Fri and Sat nights 9 PM-2 AM, in the pickup's local time),
  * +1 per $1 when the month's acceptance is 85 % or more,

so at most 3 points per $1, like Lyft. The level follows the points:

  Plata 0 . Oro 600 (rating 4.80) . Platino 1,500 (4.85) . Elite 3,000 (4.90)

Reaching a level's points moves the driver up that same day, and the level
is kept through the whole NEXT month. Falling short drops ONE level the
next month, never more. The rating requirement always applies. The first
month of the program (December 2026) starts from what each driver did in
November.

The perks it unlocks (owner decisions 2026-12-11; "reservations earlier" was
dropped: hiding new reservations from lower levels could leave them untaken):

  * Oro and up: their support chat goes first in "Esperan respuesta".
  * Platino and up: at an AIRPORT pickup, between two equally close drivers
    the offer goes to them first (there is no airport queue to jump).
  * Elite: first in any equal-distance tie, and support straight from a
    person — no bot.

This is NOT ``users.cruise_level`` (Bronze..Diamond by lifetime trips): that
older value still gates quests and is left alone.
"""
from __future__ import annotations

import asyncio
import calendar
import logging
import time
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone
from typing import Iterable, Optional
from zoneinfo import ZoneInfo

from sqlalchemy import func, or_, select

LEVELS = ("plata", "oro", "platino", "elite")
PLATA, ORO, PLATINO, ELITE = range(4)
LEVEL_POINTS = (0, 600, 1500, 3000)
LEVEL_RATING: tuple[Optional[float], ...] = (None, 4.80, 4.85, 4.90)
START_MONTH = (2026, 12)
ACCEPT_BONUS_AT = 0.85
# Offer outcomes that are a driver's decision (the same three the profile's
# acceptance counters use). Reassigned/withdrawn/removed offers are not.
_DECIDED = ("accepted", "rejected", "expired")
_MARKET_ZONE = {"AL": "America/Chicago", "FL": "America/New_York"}
# (weekday Mon=0, start hour, end hour) in the pickup's local time.
PEAK_WINDOWS = (
    *[(d, 6, 9) for d in range(5)],
    *[(d, 16, 19) for d in range(5)],
    (4, 21, 24), (5, 0, 2),   # Friday night
    (5, 21, 24), (6, 0, 2),   # Saturday night
)

_CURRENT_TTL_S = 60.0
_CLOSED_TTL_S = 6 * 3600.0
_LOOKUP_TTL_S = 600.0


def is_peak(local: datetime) -> bool:
    wd, h = local.weekday(), local.hour
    return any(wd == d and a <= h < b for d, a, b in PEAK_WINDOWS)


def rating_ok(level: int, rating: Optional[float]) -> bool:
    need = LEVEL_RATING[level]
    # No rating yet is not a bad rating: nothing to hold against them.
    return need is None or rating is None or rating + 1e-9 >= need


def cap_by_rating(level: int, rating: Optional[float]) -> int:
    while level > PLATA and not rating_ok(level, rating):
        level -= 1
    return level


def level_for(points: float, rating: Optional[float]) -> int:
    lvl = PLATA
    for i, need in enumerate(LEVEL_POINTS):
        if points >= need:
            lvl = i
    return cap_by_rating(lvl, rating)


def _utc(dt: Optional[datetime]) -> Optional[datetime]:
    if dt is None:
        return None
    return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)


def _prev(ym: tuple[int, int]) -> tuple[int, int]:
    y, m = ym
    return (y - 1, 12) if m == 1 else (y, m - 1)


def _next(ym: tuple[int, int]) -> tuple[int, int]:
    y, m = ym
    return (y + 1, 1) if m == 12 else (y, m + 1)


def month_bounds(ym: tuple[int, int], tz: ZoneInfo) -> tuple[datetime, datetime]:
    y, m = ym
    ny, nm = _next(ym)
    start = datetime(y, m, 1, tzinfo=tz).astimezone(timezone.utc)
    end = datetime(ny, nm, 1, tzinfo=tz).astimezone(timezone.utc)
    return start, end


def last_day(ym: tuple[int, int]) -> date:
    y, m = ym
    return date(y, m, calendar.monthrange(y, m)[1])


def driver_zone(driver) -> ZoneInfo:
    """The month turns at midnight where the driver works: Alabama on
    Central time, Florida (and anywhere unknown) on Eastern; any other
    state from where the driver last was."""
    state = (getattr(driver, "drive_state", None) or "").upper()
    if state in _MARKET_ZONE:
        return ZoneInfo(_MARKET_ZONE[state])
    lat, lng = getattr(driver, "lat", None), getattr(driver, "lng", None)
    if lat is not None and lng is not None:
        try:
            from services import local_zone
            return local_zone.zone_for(lat, lng)
        except Exception:
            pass
    return ZoneInfo("America/New_York")


def _pickup_zone(lat, lng, fallback: ZoneInfo) -> ZoneInfo:
    try:
        from services import local_zone
        return local_zone.zone_for(lat, lng) if lat is not None and lng is not None else fallback
    except Exception:
        return fallback


@dataclass
class MonthPoints:
    ym: tuple[int, int]
    points: int = 0
    base: float = 0.0
    peak: float = 0.0
    acceptance: float = 0.0
    trips: int = 0
    achievements: int = 0
    acceptance_rate: Optional[float] = None
    bonus: bool = True
    # local date -> points (only filled for the days asked for)
    by_day: dict[date, float] = field(default_factory=dict)


async def _acceptance(db, driver_id: int, start: datetime, end: datetime) -> Optional[float]:
    from models.database import DispatchOffer
    rows = (await db.execute(
        select(DispatchOffer.status, func.count(DispatchOffer.id))
        .where(DispatchOffer.driver_id == driver_id,
               DispatchOffer.created_at >= start, DispatchOffer.created_at < end,
               DispatchOffer.status.in_(_DECIDED))
        .group_by(DispatchOffer.status)
    )).all()
    counts = {s: int(n) for s, n in rows}
    total = sum(counts.values())
    if total == 0:
        return None
    return counts.get("accepted", 0) / total


async def month_points(db, driver_id: int, ym: tuple[int, int], tz: ZoneInfo) -> MonthPoints:
    from models.database import Trip
    start, end = month_bounds(ym, tz)
    out = MonthPoints(ym=ym)
    out.acceptance_rate = await _acceptance(db, driver_id, start, end)
    out.bonus = out.acceptance_rate is None or out.acceptance_rate + 1e-9 >= ACCEPT_BONUS_AT
    rows = (await db.execute(
        select(Trip.driver_earnings, Trip.started_at, Trip.completed_at,
               Trip.pickup_lat, Trip.pickup_lng)
        .where(Trip.driver_id == driver_id, Trip.status == "completed",
               Trip.completed_at >= start, Trip.completed_at < end,
               or_(Trip.payout_excluded.is_(None), Trip.payout_excluded == False),  # noqa: E712
               # Test riders' rides (Apple review, the owner's test account)
               # are paid by Cruise and earn no points.
               or_(Trip.funding_source.is_(None), Trip.funding_source != "review_test"))
    )).all()
    total = 0.0
    for earned, started, completed, plat, plng in rows:
        dollars = max(0.0, float(earned or 0))
        if dollars <= 0:
            continue
        when = _utc(started) or _utc(completed)
        peak = bool(when) and is_peak(when.astimezone(_pickup_zone(plat, plng, tz)))
        pts = dollars * (2 if peak else 1) + (dollars if out.bonus else 0)
        out.base += dollars
        out.peak += dollars if peak else 0
        out.acceptance += dollars if out.bonus else 0
        out.trips += 1
        total += pts
        day = (_utc(completed) or when).astimezone(tz).date()
        out.by_day[day] = out.by_day.get(day, 0.0) + pts
    # Achievements (services/driver_achievements.py): +100 once each, in the
    # month it was earned — only from the program's first month on.
    if ym >= START_MONTH:
        try:
            from services import driver_achievements
            bonus, whens = await driver_achievements.points_between(db, driver_id, start, end)
        except Exception as exc:
            logging.warning("[Levels] achievements for driver %s skipped: %s", driver_id, exc)
            bonus, whens = 0, []
        out.achievements = bonus
        total += bonus
        for w in whens:
            d = w.astimezone(tz).date()
            out.by_day[d] = out.by_day.get(d, 0.0) + driver_achievements.POINTS_EACH
    out.points = int(total + 1e-6)
    return out


# ── caches (per worker process) ─────────────────────────────────────────
_month_cache: dict[tuple[int, tuple[int, int], str], tuple[float, MonthPoints]] = {}
_status_cache: dict[int, tuple[float, dict]] = {}
_level_cache: dict[int, tuple[float, int]] = {}


async def _cached_month(db, driver_id: int, ym, tz: ZoneInfo, current: bool) -> MonthPoints:
    key = (driver_id, ym, str(tz))
    hit = _month_cache.get(key)
    now = time.monotonic()
    if hit and hit[0] > now:
        return hit[1]
    mp = await month_points(db, driver_id, ym, tz)
    _month_cache[key] = (now + (_CURRENT_TTL_S if current else _CLOSED_TTL_S), mp)
    return mp


def clear_caches() -> None:
    try:
        from services import driver_achievements
        driver_achievements.clear_cache()
    except Exception:
        pass
    _month_cache.clear()
    _status_cache.clear()
    _level_cache.clear()


async def driver_status(db, driver, *, now: Optional[datetime] = None, fresh: bool = False) -> dict:
    """Everything the driver's Levels page shows."""
    now = _utc(now) or datetime.now(timezone.utc)
    if not fresh:
        hit = _status_cache.get(driver.id)
        if hit and hit[0] > time.monotonic():
            return hit[1]
    tz = driver_zone(driver)
    local = now.astimezone(tz)
    cur = (local.year, local.month)
    rating = getattr(driver, "average_rating", None)
    rating = round(float(rating), 2) if rating is not None else None

    # Walk the months from the program's start to now: each month starts at
    # what last month's points earned, but never more than one level below
    # what was held last month.
    first = START_MONTH if cur >= START_MONTH else cur
    seed = await _cached_month(db, driver.id, _prev(first), tz, current=False)
    held_prev = None
    ym = first
    start_lvl = held = PLATA
    pts_by_month: dict[tuple[int, int], MonthPoints] = {_prev(first): seed}
    while True:
        prev_pts = pts_by_month[_prev(ym)]
        earned_prev = level_for(prev_pts.points, rating)
        start_lvl = earned_prev if held_prev is None else max(earned_prev, held_prev - 1)
        start_lvl = cap_by_rating(start_lvl, rating)
        mp = await _cached_month(db, driver.id, ym, tz, current=(ym == cur))
        pts_by_month[ym] = mp
        held = max(start_lvl, level_for(mp.points, rating))
        if ym == cur:
            break
        held_prev = held
        ym = _next(ym)

    this = pts_by_month[cur]
    earned = level_for(this.points, rating)
    next_month_level = cap_by_rating(max(earned, held - 1), rating)
    nxt = held + 1 if held < ELITE else None

    # This week (Monday first), points per day, in the driver's time.
    monday = local.date() - timedelta(days=local.weekday())
    week_days = [monday + timedelta(days=i) for i in range(7)]
    by_day = dict(this.by_day)
    if monday < date(cur[0], cur[1], 1) and _prev(cur) in pts_by_month:
        for d, p in pts_by_month[_prev(cur)].by_day.items():
            by_day.setdefault(d, p)

    status = {
        "driver_id": driver.id,
        "level": LEVELS[held],
        "level_index": held,
        "month_start_level": LEVELS[start_lvl],
        "month": f"{cur[0]:04d}-{cur[1]:02d}",
        "month_last_day": last_day(cur).isoformat(),
        "days_left": (last_day(cur) - local.date()).days,
        "points": this.points,
        "breakdown": {
            "base": round(this.base, 2),
            "peak": round(this.peak, 2),
            "acceptance": round(this.acceptance, 2),
            "achievements": this.achievements,
            "trips": this.trips,
        },
        "level_points": LEVEL_POINTS[held],
        "next_level": LEVELS[nxt] if nxt is not None else None,
        "next_points": LEVEL_POINTS[nxt] if nxt is not None else None,
        "points_to_next": max(0, LEVEL_POINTS[nxt] - this.points) if nxt is not None else 0,
        "next_rating": LEVEL_RATING[nxt] if nxt is not None else None,
        "next_rating_ok": rating_ok(nxt, rating) if nxt is not None else True,
        # What next month starts at, and through when the current level is
        # guaranteed (end of next month once this month's points earned it).
        "next_month_level": LEVELS[next_month_level],
        "kept_through": (last_day(_next(cur)) if next_month_level >= held else last_day(cur)).isoformat(),
        "rating": rating,
        "acceptance_rate": round(this.acceptance_rate, 3) if this.acceptance_rate is not None else None,
        "acceptance_bonus": this.bonus,
        "week": [{"date": d.isoformat(), "points": int(by_day.get(d, 0.0) + 1e-6)} for d in week_days],
        "levels": [
            {"key": LEVELS[i], "points": LEVEL_POINTS[i], "rating": LEVEL_RATING[i]}
            for i in range(len(LEVELS))
        ],
    }
    _status_cache[driver.id] = (time.monotonic() + _CURRENT_TTL_S, status)
    _level_cache[driver.id] = (time.monotonic() + _LOOKUP_TTL_S, held)
    return status


async def level_of(db, driver) -> int:
    """The driver's level index right now (cached ~10 min). Never raises:
    a failure reads as Plata, so a perk is skipped, nothing breaks."""
    if driver is None or getattr(driver, "role", None) != "driver":
        return PLATA
    hit = _level_cache.get(driver.id)
    if hit and hit[0] > time.monotonic():
        return hit[1]
    try:
        st = await driver_status(db, driver)
        return int(st["level_index"])
    except Exception as exc:
        logging.warning("[Levels] level of driver %s failed: %s", getattr(driver, "id", "?"), exc)
        _level_cache[driver.id] = (time.monotonic() + 60, PLATA)
        return PLATA


async def levels_of(drivers: Iterable, *, timeout_s: float = 2.0) -> dict[int, int]:
    """Level index per driver id, for the perks (dispatch ties, support).

    Runs on its OWN session: it is called from inside dispatch, and cutting
    a slow lookup short must never cancel a query on the caller's session.
    Bounded in time: past [timeout_s] the ones not known yet read as Plata."""
    out: dict[int, int] = {}
    now = time.monotonic()
    todo = []
    for d in drivers:
        if d is None or getattr(d, "role", None) != "driver" or d.id in out:
            continue
        hit = _level_cache.get(d.id)
        if hit and hit[0] > now:
            out[d.id] = hit[1]
        else:
            todo.append(d)
    if not todo:
        return out

    async def _fill():
        from models.database import SessionLocal
        async with SessionLocal() as s:
            for d in todo:
                out[d.id] = await level_of(s, d)

    try:
        await asyncio.wait_for(_fill(), timeout=timeout_s)
    except Exception as exc:  # timeout or anything else: perks are optional
        logging.warning("[Levels] levels lookup cut short: %s", exc)
    return out


def tie_priority(level: int, airport_pickup: bool) -> int:
    """1 = goes first between equally close drivers. Elite in any tie;
    Platino and Elite at an airport pickup."""
    if level >= ELITE:
        return 1
    if airport_pickup and level >= PLATINO:
        return 1
    return 0
