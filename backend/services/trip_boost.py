"""Dispatch raises what a trip pays its driver (owner 2026-12-12, "si no la
toman por un tiempo yo igual poder subir de precio el viaje"; the owner chose that
Cruise pays it).

The rider pays the same. The driver's offer, and what they earn when the trip
ends, go up by the boost; Cruise pays it, like a bonus.

How it is carried, with no schema change:
- `driver_fare_cents` — the basis EVERY offer path multiplies by the trip's
  rate (driver_offer_dict, the pending list, the guardian push…) — grows by
  boost / rate, so every offer shows the new amount as it is.
- `platform_credit_cents` — what Cruise owes the driver beyond the fare —
  grows by the boost; `credit_platform_funded_earnings` pays it at the end.
- An AppConfig row `trip_boost:{trip_id}` keeps the total: the completion
  credit pays it on ANY trip (the platform credit otherwise only pays a
  promo, Cruise Cash or a courtesy), and a route change keeps it
  (`trip_route_pricing.reprice_quoted_trip` rebuilds both columns).
"""
from sqlalchemy import select

from models.database import AppConfig

_PREFIX = "trip_boost:"
# One raise at most $100, a trip at most $200 in all.
MAX_STEP_CENTS = 10_000
MAX_TOTAL_CENTS = 20_000
# Nobody has it yet: a live trip still searching, or a reservation on the
# board. Once a driver took it the price is settled.
BOOSTABLE_STATUSES = frozenset({"requested", "scheduled"})


def _key(trip_id: int) -> str:
    return f"{_PREFIX}{int(trip_id)}"


async def boost_cents(db, trip_id: int) -> int:
    """The trip's total boost in cents (0 when dispatch never raised it)."""
    raw = (await db.execute(
        select(AppConfig.value).where(AppConfig.key == _key(trip_id))
    )).scalar_one_or_none()
    try:
        return max(0, int(raw)) if raw is not None else 0
    except (TypeError, ValueError):
        return 0


def can_boost(trip) -> bool:
    # A VIP waiting for the owner's approval of the driver's % (2026-12-14)
    # is approved first: a raise is dollars over a % that does not exist yet.
    from services import vehicle_tiers
    return (trip.driver_id is None
            and (trip.status or "").lower() in BOOSTABLE_STATUSES
            and not vehicle_tiers.share_pending(trip))


def basis_cents(trip) -> int:
    """What the driver's share is taken from (platform_earnings.driver_fare_basis)."""
    cents = getattr(trip, "driver_fare_cents", None)
    if cents is not None:
        return int(cents)
    return int(round(float(getattr(trip, "fare", None) or 0.0) * 100))


async def add_boost(db, trip, amount_cents: int, rate: float) -> int:
    """Raises a trip the caller holds locked (FOR UPDATE). Returns the new
    total. The caller checks `can_boost` and the limits, and commits."""
    amount = int(amount_cents)
    trip.driver_fare_cents = basis_cents(trip) + int(round(amount / rate))
    trip.platform_credit_cents = int(trip.platform_credit_cents or 0) + amount
    key = _key(trip.id)
    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == key)
    )).scalar_one_or_none()
    total = (int(row.value) if row is not None and str(row.value).isdigit() else 0) + amount
    if row is None:
        db.add(AppConfig(key=key, value=str(total),
                         description="Cruise-paid raise of a trip's driver pay"))
    else:
        row.value = str(total)
    await db.flush()
    return total


# Dispatch's hand-set price (2026-12-12): the price it typed and what the
# engine priced that same route at, so a route change can move the hand-set
# price by what the change costs instead of dropping it.
_CUSTOM_PREFIX = "trip_custom_fare:"
_MIN_CUSTOM_CENTS = 300


async def remember_custom_fare(db, trip_id: int, custom_cents: int, engine_cents: int) -> None:
    db.add(AppConfig(key=f"{_CUSTOM_PREFIX}{int(trip_id)}",
                     value=f"{int(custom_cents)}:{int(engine_cents)}",
                     description="Dispatch's hand-set price : engine price of that route"))
    await db.flush()


async def custom_route_cents(db, trip_id: int, new_engine_cents: int) -> int | None:
    """The route price for a reprice of a hand-priced trip: dispatch's price
    plus what the new route costs over the old one (never under $3).
    None = the trip was priced by the engine."""
    raw = (await db.execute(
        select(AppConfig.value).where(AppConfig.key == f"{_CUSTOM_PREFIX}{int(trip_id)}")
    )).scalar_one_or_none()
    try:
        custom, engine = (int(x) for x in str(raw).split(":"))
    except (TypeError, ValueError):
        return None
    return max(_MIN_CUSTOM_CENTS, custom + int(new_engine_cents) - engine)


def reapply_on_reprice(trip, boost: int, rate: float) -> None:
    """A route change rebuilt driver_fare_cents and platform_credit_cents
    from the new price: put the boost back on both."""
    if boost <= 0:
        return
    trip.driver_fare_cents = basis_cents(trip) + int(round(boost / rate))
    trip.platform_credit_cents = int(trip.platform_credit_cents or 0) + boost
