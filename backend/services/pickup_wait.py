"""The pickup wait's clock, for the screens that draw it (owner 2026-12-25).

The driver's bar, the rider's ring and the website's ring each counted from
the moment THAT screen first saw "arrived": closing and reopening the app (or
reloading the page) gave a fresh 5:00, and a phone in the background fell
behind. The server already times the wait from one place — wait_clock_start:
the driver's arrival, never before a reservation's own pickup time — and
charges from it. These fields hand that same clock to the screens.

`wait_elapsed_seconds` is how long the wait has run on the SERVER's clock
(negative = it starts in that many seconds: the driver came early). A screen
counts from `its own now - elapsed`, so a phone whose clock is wrong still
shows the right time.
"""
from datetime import datetime, timezone

from utils.helpers import wait_clock_start


def wait_fields(trip, now: datetime | None = None) -> dict:
    """{} unless the driver is waiting at the pickup right now."""
    if (getattr(trip, "status", None) or "") != "arrived":
        return {}
    start = wait_clock_start(trip)
    if start is None:
        return {}
    from routers.trips import _free_wait_minutes  # lazy: import cycle

    now = now or datetime.now(timezone.utc)
    return {
        "wait_started_at": start.isoformat(),
        "wait_elapsed_seconds": int((now - start).total_seconds()),
        "free_wait_seconds": _free_wait_minutes(
            getattr(trip, "vehicle_type", None)) * 60,
    }
