"""The driver's share of a new trip, and the owner's approval of a VIP's
(owner 2026-12-14: "Quiero que el porcentaje de los viajes para los VIP sea
60% a 70%, pero yo debo de aprobarlo en el panel antes que salga mientras
entreno el sistema; y para las demás categorías será 70%; si sobrepasa los
$60 el viaje será 60% para el driver y 40% para la plataforma").

The numbers live in services/vehicle_tiers.py (POLICY_*, VIP_*), one named
constant each. This module applies them:

* **Every booking path** (app, web, `/dispatch/request`, the panel) runs
  `stamp_new_trip` before the trip's first flush. Standard / Compact /
  Electric Pro / Premium: 70 %, 60 % when the basis (the price before a
  promotion, `platform_earnings.driver_fare_basis`) is over $60.00. Decided
  once; a reprice, a boost or a route change never moves it.
* **A VIP booked by a rider** is created with `driver_share_rate = NULL` and
  an AppConfig row `vip_share_pending:{trip_id}`: it waits for the owner and
  reaches NO driver — `is_waiting_vip_approval(trip)` is the one test every
  offer path runs (the offer helper, the cascade, the guardian, the boards,
  the claims, the reservation push and dispatcher, the panel's offers).
  `vehicle_tiers.commission_for_trip` raises SharePendingApproval on it
  instead of guessing; Cruise's credit that follows the % (promo, Cruise
  Cash, courtesy) is sized at VIP_PROVISIONAL_SHARE meanwhile.
* **The panel approves** (`POST /admin/trips/{id}/vip-approve`): 60-70 %,
  the credit is rescaled to it, the marker goes, an audit line
  ADMIN_VIP_SHARE_APPROVED, and the trip is released exactly as if it had
  just been created (a reservation: the new-reservation push and the board;
  a ride for now: the normal dispatch pass).
* A VIP created IN the panel carries the operator's % (60-70) and counts as
  approved.

A NULL rate on a row older than vehicle_tiers.SHARE_POLICY_START is a
pre-snapshot row and keeps its old 60 % (rule #120's fallback).
"""
from __future__ import annotations

import json
import logging
from datetime import datetime, timezone
from types import SimpleNamespace

from fastapi import HTTPException
from sqlalchemy import and_, delete, or_, select

from models.database import AppConfig, Trip
from services import vehicle_tiers

PENDING_PREFIX = "vip_share_pending:"
WAITING_MESSAGE = ("Este viaje VIP espera tu aprobación del % del conductor: "
                   "ningún conductor lo ve todavía.")
# Statuses a waiting trip can still be released from.
_OPEN = ("requested", "scheduled")


def pending_key(trip_id: int) -> str:
    return f"{PENDING_PREFIX}{int(trip_id)}"


def is_waiting_vip_approval(trip) -> bool:
    """True while the trip's % waits for the owner. Every path that could
    put the trip in front of a driver asks this first."""
    return trip is not None and vehicle_tiers.share_pending(trip)


class AwaitingVipApproval(HTTPException):
    """A path tried to offer a trip that waits for the owner's approval.
    An HTTPException so a request handler answers 409 on its own; the
    background loops catch it like any other error."""

    def __init__(self, trip_id=None):
        super().__init__(409, WAITING_MESSAGE)
        self.trip_id = trip_id


def guard_offerable(trip, where: str) -> None:
    """Raise AwaitingVipApproval (logged) if the trip waits for approval."""
    if is_waiting_vip_approval(trip):
        logging.warning("[VipShare] trip=%s held back at %s: waiting for the owner's approval",
                        getattr(trip, "id", None), where)
        raise AwaitingVipApproval(getattr(trip, "id", None))


def waiting_clause():
    """SQL: the trip waits for approval (same test as share_pending)."""
    return and_(Trip.driver_share_rate.is_(None),
                Trip.created_at >= vehicle_tiers.SHARE_POLICY_START)


def offerable_clause():
    """SQL: the trip does NOT wait for approval (NULL-safe negation)."""
    return or_(Trip.driver_share_rate.isnot(None),
               Trip.created_at.is_(None),
               Trip.created_at < vehicle_tiers.SHARE_POLICY_START)


def _basis_cents(trip) -> int:
    from services.platform_earnings import driver_fare_basis
    return int(round(driver_fare_basis(trip) * 100))


def _resize_credit(trip, rate: float) -> None:
    """Cruise's credit at booking, at the trip's rate. Same rule as the
    quote (rider_pricing._select_promotion) and the panel: $10 off → off ×
    rate, a free ride → the whole fare × rate, a percent promo or none → 0.
    Cruise Cash is added later by apply_cruise_cash_to_trip at this rate."""
    fare = getattr(trip, "driver_fare_cents", None)
    promo = getattr(trip, "rider_promo_total_cents", None)
    if fare is None or promo is None:
        return
    trip.platform_credit_cents = int(round(max(0, int(fare) - int(promo)) * rate))


async def stamp_new_trip(db, trip, *, source: str) -> bool:
    """Apply the policy to a trip the caller has added but NOT flushed yet.
    Returns True when it waits for the owner's approval (a VIP). A rate the
    caller already set (the panel's %) is kept as it is."""
    if getattr(trip, "driver_share_rate", None) is not None:
        return False
    basis = _basis_cents(trip)
    rate = vehicle_tiers.policy_driver_share(trip.vehicle_type, basis)
    _resize_credit(trip, rate if rate is not None else vehicle_tiers.VIP_PROVISIONAL_SHARE)
    if rate is not None:
        trip.driver_share_rate = rate
        return False
    # A VIP: NULL = "waiting for the owner". The column's ORM default (0.90)
    # fills an unset value on INSERT, so the row goes in first and the NULL
    # is written over it in the same transaction — nobody else ever sees it.
    db.add(trip)
    await db.flush()
    trip.driver_share_rate = None
    db.add(AppConfig(
        key=pending_key(trip.id),
        value=json.dumps({"since": datetime.now(timezone.utc).isoformat(),
                          "source": source, "tier": trip.vehicle_type,
                          "basis_cents": basis}),
        description="VIP trip waiting for the owner's approval of the driver's %",
    ))
    await db.flush()
    logging.warning("[VipShare] trip=%s VIP from %s ($%.2f) waits for the owner's approval — "
                    "no driver sees it until then", trip.id, source, basis / 100.0)
    return True


async def waiting_trips(db) -> list:
    """Open trips (searching or a reservation, no driver) waiting for
    approval, oldest first — the pulse's count and the panel's chips."""
    return list((await db.execute(
        select(Trip).where(waiting_clause(), Trip.status.in_(_OPEN),
                           Trip.driver_id.is_(None))
        .order_by(Trip.created_at.asc(), Trip.id.asc())
    )).scalars().all())


class ApprovalError(Exception):
    def __init__(self, status: int, message: str):
        super().__init__(message)
        self.status = status
        self.message = message


def _check_percent(trip, percent: int) -> None:
    lo, hi = vehicle_tiers.percent_range(trip.vehicle_type)
    if not lo <= int(percent) <= hi:
        word = "un VIP" if vehicle_tiers.is_vip(trip.vehicle_type) else "este viaje"
        raise ApprovalError(400, f"Para {word} el % va de {lo} a {hi}.")


def _check_waiting(trip) -> None:
    if trip is None:
        raise ApprovalError(404, "Trip not found")
    if not is_waiting_vip_approval(trip):
        raise ApprovalError(409, "Este viaje no espera aprobación: su % ya está puesto.")
    if (trip.status or "").lower() not in _OPEN or trip.driver_id is not None:
        raise ApprovalError(409, "Este viaje ya no está esperando conductor.")


async def preview(db, trip_id: int, percent: int) -> tuple:
    """(trip, the plan, a copy of the trip as it would be). Nothing written."""
    from services import trip_driver_share
    trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
    _check_waiting(trip)
    _check_percent(trip, percent)
    try:
        plan = await trip_driver_share.plan_share_change(db, trip, percent, approving=True)
    except trip_driver_share.ShareChangeError as exc:
        raise ApprovalError(exc.status, exc.message) from None
    after = SimpleNamespace(**{c.key: getattr(trip, c.key) for c in Trip.__mapper__.column_attrs})
    trip_driver_share.apply_to(after, plan)
    return trip, plan, after


async def approve(db, trip_id: int, percent: int, *, actor: str) -> dict:
    """The owner's approval: the % is set, the credit rescaled, the marker
    removed and the trip released to the drivers. Commits."""
    from services import trip_driver_share
    trip = (await db.execute(
        select(Trip).where(Trip.id == trip_id).with_for_update()
        .execution_options(populate_existing=True)
    )).scalar_one_or_none()
    _check_waiting(trip)
    _check_percent(trip, percent)
    try:
        plan = await trip_driver_share.plan_share_change(db, trip, percent, approving=True)
    except trip_driver_share.ShareChangeError as exc:
        raise ApprovalError(exc.status, exc.message) from None
    trip_driver_share.apply_to(trip, plan)
    await db.execute(delete(AppConfig).where(AppConfig.key == pending_key(trip.id)))
    status = (trip.status or "").lower()
    facts = (f"trip_id={trip.id} tier={trip.vehicle_type} status={status} share={int(percent)}% "
             f"basis_cents={_basis_cents(trip)} credit_cents={trip.platform_credit_cents}")
    await db.commit()

    from utils.security import _security_audit_log
    _security_audit_log("ADMIN_VIP_SHARE_APPROVED", actor, facts)
    logging.warning("[VipShare] approved by %s: %s", actor, facts)

    from utils.helpers import _safe_create_task
    _safe_create_task(release(trip.id), name=f"vip_share_release_{trip.id}")
    return {"approved": True, "trip_id": trip.id, "percent": int(percent), "status": status}


async def release(trip_id: int) -> None:
    """After the approval: exactly what the trip's creation does. A
    reservation → the new-reservation push (the board shows it on its own
    and main.py's dispatcher offers it at its time); a ride for now → the
    dispatch pass that POST /trips runs. Never raises."""
    try:
        from models.database import SessionLocal
        async with SessionLocal() as db:
            trip = (await db.execute(select(Trip).where(Trip.id == trip_id))).scalar_one_or_none()
        if trip is None or trip.driver_id is not None:
            return
        status = (trip.status or "").lower()
        if status == "scheduled" and trip.scheduled_at is not None:
            from services.scheduled_broadcast import notify_new_scheduled_ride
            await notify_new_scheduled_ride(trip_id)
        elif status == "requested":
            from guardian_agent import guardian_agent
            await guardian_agent.unmatched_retry_agent.dispatch_pending_now(session_maker=SessionLocal)
        logging.info("[VipShare] trip=%s released to the drivers (%s)", trip_id, status)
    except Exception as exc:
        logging.error("[VipShare] release of trip %s failed: %s", trip_id, exc, exc_info=True)
