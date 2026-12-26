"""Reading and reviewing the reports drivers leave about a rider (owner
2026-12-26, drawing "2 · PANEL · Aviso de un reporte de 1–2 estrellas").

The report itself is written by routers/driver_trip_report.py: one AppConfig
row per trip, `driver_trip_report:{trip_id}`. This module is what the panel
reads it through:

  * `open_summary()` — the NUMBER for the menu and the bell (the panel's
    pulse). One prefix query that only brings the rows nobody reviewed,
    remembered a few seconds per process: every operator's panel asks the
    pulse every 10 s.
  * `for_user()` — the reports kept on one person's page (a rider's own;
    a driver's when the booking rode on a shared account).
  * `listing()` — GET /admin/driver-reports.
  * `mark_reviewed()` — who and when, written into the same row.

The words of a report never go to a log, and never into the pulse.
"""
from __future__ import annotations

import json
import logging
import time
from datetime import datetime, timezone
from typing import Optional

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import AppConfig, Trip, User
from utils.helpers import _resolve_rider_display

PREFIX = "driver_trip_report:"

# LIKE reads "_" as "any one character": escaped, so the prefix is exact.
_LIKE = PREFIX.replace("_", "\\_") + "%"

# A reviewed row carries this, exactly as json.dumps writes it below. It can
# not appear inside the driver's own words: there every quote is escaped
# (\"reviewed\": {), so the backslash breaks the match.
_REVIEWED_MARK = '%"reviewed": {%'

_CACHE_SECONDS = 5.0
_cache: dict = {"at": 0.0, "value": None}


def report_key(trip_id: int) -> str:
    return f"{PREFIX}{trip_id}"


def invalidate() -> None:
    """A report was filed or reviewed in this process: count again."""
    _cache["value"] = None


def _parse(key: str, value: Optional[str]) -> Optional[dict]:
    if not key.startswith(PREFIX) or not value:
        return None
    try:
        data = json.loads(value)
    except (TypeError, ValueError):
        # The key only: the value holds the driver's words.
        logging.warning("[DriverReports] unreadable row %s", key)
        return None
    if not isinstance(data, dict):
        return None
    try:
        data["trip_id"] = int(data.get("trip_id") or key[len(PREFIX):])
    except (TypeError, ValueError):
        return None
    return data


async def _load(db: AsyncSession, only_open: bool) -> list[dict]:
    q = select(AppConfig.key, AppConfig.value).where(AppConfig.key.like(_LIKE, escape="\\"))
    if only_open:
        q = q.where(AppConfig.value.notlike(_REVIEWED_MARK))
    out = []
    for key, value in (await db.execute(q)).all():
        data = _parse(key, value)
        if data is None:
            continue
        if only_open and data.get("reviewed"):
            continue
        out.append(data)
    # Oldest first: the one that has waited longest is the first to open.
    out.sort(key=lambda d: (str(d.get("at") or ""), d["trip_id"]))
    return out


def _short(first, last) -> str:
    first = (first or "").strip()
    last = (last or "").strip()
    if not first:
        return ""
    return f"{first} {last[0].upper()}." if last else first


async def _present(db: AsyncSession, raw: list[dict], with_text: bool = True) -> list[dict]:
    """The stored rows as the panel shows them: names resolved in two
    grouped queries, however many reports there are."""
    if not raw:
        return []
    trip_ids = {d["trip_id"] for d in raw}
    trips = {t.id: t for t in (await db.execute(
        select(Trip).where(Trip.id.in_(trip_ids))
    )).scalars().all()}
    user_ids = {x for d in raw for x in (d.get("driver_id"), d.get("rider_id")) if x}
    users: dict[int, User] = {}
    if user_ids:
        users = {u.id: u for u in (await db.execute(
            select(User).where(User.id.in_(user_ids))
        )).scalars().all()}

    out = []
    for d in raw:
        driver = users.get(d.get("driver_id"))
        rider = users.get(d.get("rider_id"))
        trip = trips.get(d["trip_id"])
        on_user = d.get("note_on_user_id")
        # Kept on the rider's own page = a person's own account; otherwise
        # the booking rode on a shared account and it sits with the driver.
        own = bool(d.get("rider_id")) and on_user == d.get("rider_id")
        if own:
            passenger = _short(rider.first_name, rider.last_name) if rider else ""
        else:
            # The passenger as the driver saw them (the guest of the booking).
            passenger = _resolve_rider_display(trip, rider)[0] if trip is not None else ""
        reviewed = d.get("reviewed") if isinstance(d.get("reviewed"), dict) else None
        row = {
            "trip_id": d["trip_id"],
            "stars": d.get("stars"),
            "at": d.get("at"),
            "driver": {"id": d.get("driver_id"),
                       "name": (_short(driver.first_name, driver.last_name) if driver else "") or "Conductor"},
            "passenger": {"id": d.get("rider_id") if own else None,
                          "name": passenger or "Pasajero",
                          "own_account": own},
            "on": {"user_id": on_user, "role": "rider" if own else "driver"},
            "reviewed": ({"by": str(reviewed.get("by") or ""), "at": reviewed.get("at")}
                         if reviewed else None),
        }
        if with_text:
            row["text"] = d.get("text") or ""
        out.append(row)
    return out


async def open_summary(db: AsyncSession) -> dict:
    """{"n": open reports, "first": the oldest one — without its words}."""
    now = time.monotonic()
    cached = _cache["value"]
    if cached is not None and now - _cache["at"] < _CACHE_SECONDS:
        return cached
    raw = await _load(db, only_open=True)
    first = (await _present(db, raw[:1], with_text=False))[0] if raw else None
    value = {"n": len(raw), "first": first}
    _cache["at"] = now
    _cache["value"] = value
    return value


async def listing(db: AsyncSession, status: str = "open") -> list[dict]:
    """Open ones oldest first; with status="all", the reviewed after them,
    newest first."""
    raw = await _load(db, only_open=(status != "all"))
    if status == "all":
        open_ = [d for d in raw if not d.get("reviewed")]
        done = [d for d in raw if d.get("reviewed")]
        done.reverse()
        raw = open_ + done
    return await _present(db, raw)


async def for_user(db: AsyncSession, user_id: int) -> list[dict]:
    """The reports kept on this person's page: open first (oldest first),
    then the reviewed, newest first."""
    raw = [d for d in await _load(db, only_open=False) if d.get("note_on_user_id") == user_id]
    open_ = [d for d in raw if not d.get("reviewed")]
    done = [d for d in raw if d.get("reviewed")]
    done.reverse()
    return await _present(db, open_ + done)


async def mark_reviewed(db: AsyncSession, trip_id: int, who: str) -> tuple[Optional[dict], bool]:
    """Write who reviewed the report and when into its row.

    Returns (the report as the panel shows it, already_reviewed) — or
    (None, False) when the trip has no report. A second review changes
    nothing: the first reviewer and time stay. Commits.
    """
    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == report_key(trip_id)).with_for_update()
    )).scalar_one_or_none()
    data = _parse(row.key, row.value) if row is not None else None
    if data is None:
        return None, False
    already = bool(data.get("reviewed"))
    if not already:
        data["reviewed"] = {"by": who, "at": datetime.now(timezone.utc).isoformat()}
        row.value = json.dumps(data, ensure_ascii=False)
        await db.commit()
        invalidate()
    return (await _present(db, [data]))[0], already
