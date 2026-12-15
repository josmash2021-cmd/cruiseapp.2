"""Dispatch changes the driver's % of a trip that already exists (owner
2026-12-14, drawing https://claude.ai/artifact/37WViDaQheBzUET5cmvJie: the
Dinero card's "Cambiar %", 50-100 %).

Rule #120 sets the % when the panel creates a trip; this is the same rule
afterwards, on any trip:

* **Not finished** (searching, a reservation, on the way, on board): only
  what the driver is going to earn moves. `driver_share_rate` takes the new
  %; every offer and the close of the trip read it
  (`vehicle_tiers.commission_for_trip`). Cruise's credit that follows the %
  (a $10-off promo, Cruise Cash, a courtesy — `(cash + off) x %`) is
  rescaled to the new %. Dispatch's raise (`trip_boost`) is dollars, not a
  %: it stays exactly what it was — `driver_fare_cents` carries it as
  boost / rate, so that part is rebuilt for the new rate. The rider pays
  the same: nothing is charged, held or told to them.

* **Completed**: the driver was already credited at the old %.
  `driver_earnings`, `pending_balance` and `total_earnings` move by the
  difference in one transaction, the trip and then the driver locked (lock
  order: trips first). Already paid out (owner 2026-12-14, as drawn): the
  difference goes on his balance all the same — it may go negative — and
  his next payouts settle it, the rule of
  `admin.delete_trip_and_take_back` (rule #102).

A VIP stays inside 60-70 % (owner 2026-12-14, vehicle_tiers.percent_range);
a VIP still waiting for the owner's approval is approved with «Aprobar y
enviar» (services/driver_share_policy.py), which reuses this plan with
`approving=True`.

Refused (409): cancelled trips, a completed trip with a refund (the refund
clawback ledger is built on the old split) or excluded from the driver's
pay, a completed trip with no driver, and a payout of his in flight
(`pending`/`processing`: the balance it claimed must not move under a
transfer).
"""
from __future__ import annotations

import logging
from dataclasses import dataclass
from typing import Optional

from sqlalchemy import select

from models.database import AppConfig, Cashout, Trip, User
from services import trip_boost, vehicle_tiers

MIN_PERCENT = 50
MAX_PERCENT = 100
_CANCELLED = ("cancelled", "canceled")
# A cashout in these states gave the balance back (or never took it).
_NOT_A_PAYOUT = ("failed", "cancelled", "canceled", "reversed")
# A cashout that claimed his balance and is still moving money.
_IN_FLIGHT = ("pending", "processing")
_REFUNDED = ("refunded", "pending_refund")


class ShareChangeError(Exception):
    def __init__(self, status: int, message: str):
        super().__init__(message)
        self.status = status
        self.message = message


@dataclass
class SharePlan:
    old_rate: float
    new_rate: float
    completed: bool
    boost_cents: int
    driver_fare_cents: Optional[int]
    platform_credit_cents: int
    platform_credit_applied_cents: int
    earnings_delta: float          # dollars, only on a completed trip
    platform_fee: Optional[float]  # completed trip: Cruise's share of the fare
    paid_out: bool = False         # completed and already paid: next payout settles it


def _rescale(cents: int, old_rate: float, new_rate: float) -> int:
    if cents <= 0:
        return 0
    return int(round(cents * new_rate / old_rate))


def current_rate(trip) -> float:
    try:
        return vehicle_tiers.commission_for_trip(trip)[1]
    except vehicle_tiers.SharePendingApproval:
        raise ShareChangeError(
            409, "Este VIP espera tu aprobación: usa «Aprobar y enviar».") from None
    except ValueError:
        raise ShareChangeError(
            409, "El % guardado en este viaje no es válido; hay que revisarlo a mano.") from None


async def _collected_cents(db, trip) -> int:
    """The fare the driver was already credited on (the collection ledger
    `_credit_driver_earnings` keeps); 0 = nothing collected yet, so a later
    capture credits at the new % on its own."""
    from services.payment_security import fare_collected_key
    raw = (await db.execute(
        select(AppConfig.value).where(AppConfig.key == fare_collected_key(trip.id))
    )).scalar_one_or_none()
    if raw is not None:
        try:
            return max(0, int(raw))
        except (TypeError, ValueError):
            logging.warning("[DriverShare] trip %s has an unreadable fare ledger %r", trip.id, raw)
            return 0
    # Rows older than the ledger: credited when the fare was collected.
    if (trip.payment_status or "") == "paid" and trip.platform_fee is not None:
        return int(round(float(trip.fare or 0.0) * 100))
    return 0


async def paid_out_since_close(db, trip) -> bool:
    """A cashout of the driver's that took his balance after this trip
    ended — the trip's money is then already on its way to his bank."""
    if not trip.driver_id:
        return False
    since = trip.completed_at or trip.updated_at
    query = select(Cashout.id).where(
        Cashout.user_id == trip.driver_id,
        Cashout.status.notin_(_NOT_A_PAYOUT),
    )
    if since is not None:
        query = query.where(Cashout.created_at >= since)
    return (await db.execute(query.limit(1))).scalar_one_or_none() is not None


async def payout_in_flight(db, driver_id) -> bool:
    if not driver_id:
        return False
    return (await db.execute(
        select(Cashout.id).where(Cashout.user_id == driver_id,
                                 Cashout.status.in_(_IN_FLIGHT)).limit(1)
    )).scalar_one_or_none() is not None


async def lock_reason(db, trip) -> Optional[str]:
    """Why the % of this trip can no longer change (None = it can). The
    page shows it before the operator opens the dialog."""
    status = (trip.status or "").lower()
    if status in _CANCELLED:
        return "El viaje está cancelado: no hay ganancia que repartir."
    # A VIP waiting for the owner (2026-12-14) gets its % from «Aprobar y
    # enviar», which also releases it to the drivers.
    if vehicle_tiers.share_pending(trip):
        return "Este VIP espera tu aprobación: usa «Aprobar y enviar»."
    if status != "completed":
        return None
    if not trip.driver_id:
        return "El viaje terminó sin conductor."
    if getattr(trip, "payout_excluded", False):
        return "Este viaje está excluido del pago al conductor."
    if float(trip.refund_amount or 0.0) > 0 or (trip.payment_status or "") in _REFUNDED:
        return "Este viaje tuvo un reembolso: el % ya no se puede cambiar desde aquí."
    if await payout_in_flight(db, trip.driver_id):
        return ("Hay un pago al conductor en camino: espera a que termine para "
                "cambiar el % de este viaje.")
    return None


async def plan_share_change(db, trip, percent: int, *, approving: bool = False) -> SharePlan:
    """What changing this trip to `percent` writes. No writes here.

    `approving`: the owner's approval of a VIP that waits for it
    (services/driver_share_policy.py). Its credit was sized at
    VIP_PROVISIONAL_SHARE, so that is the rate it is rescaled from."""
    if not MIN_PERCENT <= int(percent) <= MAX_PERCENT:
        raise ShareChangeError(400, f"El % debe estar entre {MIN_PERCENT} y {MAX_PERCENT}.")
    # VIP 60-70 (owner 2026-12-14), the rest 50-100.
    lo, hi = vehicle_tiers.percent_range(trip.vehicle_type)
    if not lo <= int(percent) <= hi:
        raise ShareChangeError(400, f"Para un VIP el % va de {lo} a {hi}.")
    if approving:
        if not vehicle_tiers.share_pending(trip):
            raise ShareChangeError(409, "Este viaje no espera aprobación.")
        old = vehicle_tiers.VIP_PROVISIONAL_SHARE
    else:
        reason = await lock_reason(db, trip)
        if reason is not None:
            raise ShareChangeError(409, reason)
        old = current_rate(trip)
    new = int(percent) / 100.0
    boost = await trip_boost.boost_cents(db, trip.id)

    # The basis every offer multiplies by the rate: the boost part keeps its
    # dollars (boost / rate), the rest is the fare's and does not move.
    if trip.driver_fare_cents is None and boost <= 0:
        driver_fare = None
    else:
        basis = trip_boost.basis_cents(trip)
        base = max(0, basis - (int(round(boost / old)) if boost > 0 else 0))
        driver_fare = base + (int(round(boost / new)) if boost > 0 else 0)

    # Cruise's credit: the boost stays, the rest follows the %.
    credit = int(trip.platform_credit_cents or 0)
    credit_boost = min(boost, credit)
    new_credit = credit_boost + _rescale(credit - credit_boost, old, new)

    applied = int(trip.platform_credit_applied_cents or 0)
    new_applied = applied
    earnings_delta = 0.0
    platform_fee = trip.platform_fee
    completed = (trip.status or "").lower() == "completed"
    paid_out = False
    if completed:
        paid_out = await paid_out_since_close(db, trip)
        applied_boost = min(boost, applied)
        new_applied = applied_boost + _rescale(applied - applied_boost, old, new)
        collected = await _collected_cents(db, trip)
        fare_delta = round(round(collected / 100.0 * new, 2) - round(collected / 100.0 * old, 2), 2)
        earnings_delta = round(fare_delta + (new_applied - applied) / 100.0, 2)
        if platform_fee is not None:
            platform_fee = round(float(platform_fee) - fare_delta, 2)
    return SharePlan(
        old_rate=old, new_rate=new, completed=completed, boost_cents=boost,
        driver_fare_cents=driver_fare, platform_credit_cents=new_credit,
        platform_credit_applied_cents=new_applied, earnings_delta=earnings_delta,
        platform_fee=platform_fee, paid_out=paid_out,
    )


def apply_to(target, plan: SharePlan) -> None:
    """The plan's trip columns on `target` (the locked trip, or a copy for
    the panel's preview). The driver's balance is written by the caller."""
    target.driver_share_rate = plan.new_rate
    if plan.driver_fare_cents is not None:
        target.driver_fare_cents = plan.driver_fare_cents
    target.platform_credit_cents = plan.platform_credit_cents
    if plan.completed:
        target.platform_credit_applied_cents = plan.platform_credit_applied_cents
        if plan.earnings_delta:
            target.driver_earnings = round(float(target.driver_earnings or 0.0) + plan.earnings_delta, 2)
        target.platform_fee = plan.platform_fee


async def change_driver_share(db, trip_id: int, percent: int, *, actor: str = "dispatch") -> dict:
    """Write the change: the trip locked, then (completed) its driver. The
    caller commits nothing — this commits."""
    trip = (await db.execute(
        select(Trip).where(Trip.id == trip_id).with_for_update()
        .execution_options(populate_existing=True)
    )).scalar_one_or_none()
    if trip is None:
        raise ShareChangeError(404, "Trip not found")
    plan = await plan_share_change(db, trip, percent)
    old_pct, new_pct = round(plan.old_rate * 100), int(percent)
    if abs(plan.new_rate - plan.old_rate) < 1e-9:
        await db.rollback()
        return {"changed": False, "trip_id": int(trip_id), "percent": new_pct,
                "earnings_delta": 0.0}
    old_earnings = trip.driver_earnings
    driver = None
    if plan.completed and plan.earnings_delta:
        driver = (await db.execute(
            select(User).where(User.id == trip.driver_id).with_for_update()
        )).scalar_one_or_none()
        if driver is None:
            await db.rollback()
            raise ShareChangeError(409, "No se encontró al conductor de este viaje.")
    apply_to(trip, plan)
    if driver is not None:
        driver.pending_balance = round(float(driver.pending_balance or 0.0) + plan.earnings_delta, 2)
        driver.total_earnings = round(float(driver.total_earnings or 0.0) + plan.earnings_delta, 2)
    # Read before the commit expires them.
    facts = (f"trip_id={trip.id} driver_id={trip.driver_id} status={trip.status} "
             f"share={old_pct}%->{new_pct}% driver_earnings={old_earnings}->{trip.driver_earnings} "
             f"balance_delta={plan.earnings_delta:+.2f} paid_out={plan.paid_out}")
    await db.commit()

    from utils.security import _security_audit_log
    _security_audit_log("ADMIN_TRIP_DRIVER_SHARE", actor, facts)
    logging.info("[DriverShare] %s", facts)
    return {"changed": True, "trip_id": int(trip_id), "percent": new_pct,
            "earnings_delta": plan.earnings_delta, "paid_out": plan.paid_out}
