"""«Paga Cruise» on a trip the rider was going to pay (owner 2026-12-10).

Before this, "Paga Cruise" only existed when dispatch CREATED the trip. A
rider-paid trip could only be cancelled (the hold is released, the driver
earns nothing) or refunded after the charge (execute_trip_refund takes the
driver's share back). Here the operator turns it into a Cruise courtesy
BEFORE it is charged:

  * the card hold is cancelled in Stripe;
  * a promotion reserved on the trip goes back to the rider, and the Cruise
    Cash it spent returns to the rider's balance;
  * a tip dispatch pre-arranged on the rider's card is paid by Cruise too
    (unless Stripe already took it from the card);
  * the trip ends up like one dispatch created with "Paga Cruise"
    (funding_source="dispatch_courtesy"): fare 0, nothing to charge, and at
    completion credit_platform_funded_earnings pays the driver his share of
    the fare he was shown (driver_fare_cents × his trip's rate — the number
    driver_offer_dict puts on his screen).

Order (review 2026-12-10): Stripe is only READ first; then every database
change, flushed; then the one Stripe write (cancel the hold); then commit.
A Stripe failure raises before the commit, so the session rolls back and
nothing changed — the hold and the trip stay as they were.

A trip that already ended with a failed charge is credited to the driver
right away. Once the fare is collected the answer is 409: that is a refund.
"""
import asyncio
import logging

from fastapi import HTTPException
from sqlalchemy import select

from models.database import CruiseCashBalance, CruiseCashTransaction, Trip
from services.payment_security import stripe_call, stripe_value
from utils.helpers import utc_now

COURTESY_FUNDING_SOURCE = "dispatch_courtesy"

# Who pays today: the rider's card, maybe with Cruise Cash (any Cruise Cash
# spent marks the trip "cruise_cash").
RIDER_FUNDED = {"rider", "cruise_cash"}

# payment_status values where nothing has been collected. "pending" and
# "processing" are NOT here: a timed-out charge can still succeed at Stripe.
UNCHARGED = {None, "", "unpaid", "held", "failed", "expired", "cancelled"}

# PaymentIntent statuses Stripe lets us cancel (it refuses succeeded/processing).
_CANCELLABLE = {"requires_capture", "requires_payment_method",
                "requires_confirmation", "requires_action"}
_TAKEN = {"succeeded", "processing"}


def can_cruise_pay(trip) -> bool:
    """True while the rider still pays and nothing has been collected."""
    return ((trip.funding_source or "rider") in RIDER_FUNDED
            and trip.status != "cancelled"
            and (trip.payment_status or None) in UNCHARGED)


def driver_rate(trip) -> float:
    from services import vehicle_tiers
    try:
        # A VIP waiting for the owner's approval (2026-12-14): the
        # provisional %; approving rescales the credit to the approved one.
        return vehicle_tiers.credit_share_for_trip(trip)
    except ValueError:
        return vehicle_tiers.DRIVER_SHARE_RATE


def cruise_pay_driver_cents(trip) -> int:
    """What Cruise will pay the driver: his share of the fare he was shown."""
    from services.platform_earnings import driver_fare_basis
    return int(round(int(round(driver_fare_basis(trip) * 100)) * driver_rate(trip)))


def _stripe():
    from config import _HAS_STRIPE, _stripe_mod  # late binding — tests patch it
    if not _HAS_STRIPE or _stripe_mod is None:
        raise HTTPException(503, "Stripe no está configurado")
    return _stripe_mod


async def _intent_status(stripe_mod, pi_id: str, trip_id: int) -> str:
    try:
        intent = await stripe_call(stripe_mod.PaymentIntent.retrieve, pi_id)
    except Exception as exc:
        logging.warning("[CruisePays] trip=%s retrieve %s failed: %s", trip_id, pi_id, exc)
        raise HTTPException(502, "No se pudo revisar el cobro en Stripe. Reintenta.") from None
    return stripe_value(intent, "status", "") or ""


async def _check_no_lost_charge(stripe_mod, trip) -> None:
    """A finished trip with no PaymentIntent on file may still have one at
    Stripe: a direct charge whose answer never got recorded. Ask Stripe by
    the trip id the charge carries in its metadata."""
    try:
        found = await stripe_call(
            stripe_mod.PaymentIntent.search,
            query=f"metadata['trip_id']:'{trip.id}'",
        )
    except Exception as exc:
        logging.warning("[CruisePays] trip=%s charge search failed: %s", trip.id, exc)
        raise HTTPException(502, "No se pudo confirmar en Stripe que no se cobró. Reintenta.") from None
    for intent in (stripe_value(found, "data", None) or []):
        if stripe_value(intent, "status", "") in _TAKEN | {"requires_capture"}:
            raise HTTPException(409, "Stripe tiene un cobro de este viaje. Revísalo antes; si se cobró, usa Reembolso.")


async def _cancel_fare_hold(stripe_mod, trip_id: int, pi_id: str) -> None:
    try:
        await stripe_call(stripe_mod.PaymentIntent.cancel, pi_id)
        return
    except Exception as exc:
        # The driver may have finished at this very moment (Stripe
        # serializes the two), or Stripe answered late: ask again.
        logging.warning("[CruisePays] trip=%s cancel %s failed: %s", trip_id, pi_id, exc)
        timed_out = isinstance(exc, asyncio.TimeoutError)
    try:
        now = await _intent_status(stripe_mod, pi_id, trip_id)
    except HTTPException:
        now = ""
    if now == "canceled":
        return
    if now in _TAKEN:
        raise HTTPException(409, "Ya se le cobró al pasajero. Usa Reembolso.")
    if timed_out:
        raise HTTPException(502, "Stripe no contestó a tiempo: puede que la retención se haya soltado. Reintenta.")
    raise HTTPException(502, "Stripe no soltó la retención. No se cambió nada.")


async def _lock_cash_balance(db, trip):
    if int(trip.cruise_cash_cents or 0) <= 0:
        return None
    balance = (await db.execute(
        select(CruiseCashBalance).where(CruiseCashBalance.user_id == trip.rider_id).with_for_update()
    )).scalar_one_or_none()
    if balance is None:
        raise HTTPException(409, "No se pudo devolver el Cruise Cash del pasajero.")
    return balance


def _return_cruise_cash(db, trip, balance) -> int:
    cents = int(trip.cruise_cash_cents or 0)
    if cents <= 0 or balance is None:
        return 0
    balance.balance_cents += cents
    balance.lifetime_spent_cents = max(0, balance.lifetime_spent_cents - cents)
    balance.updated_at = utc_now()
    db.add(CruiseCashTransaction(
        user_id=trip.rider_id,
        kind="refund_ride",
        amount_cents=cents,
        balance_after_cents=balance.balance_cents,
        ref_trip_id=trip.id,
        note=f"Cruise paid ride {trip.id}",
    ))
    return cents


def _rider_tip_pending(trip) -> bool:
    return (float(trip.dispatch_tip_amount or 0) > 0
            and trip.dispatch_tip_funding == "rider"
            and trip.dispatch_tip_status in ("pending", "held"))


async def make_cruise_pay(db, trip_id: int) -> dict:
    trip = (await db.execute(
        select(Trip).where(Trip.id == trip_id).with_for_update()
        .execution_options(populate_existing=True)
    )).scalar_one_or_none()
    if trip is None:
        raise HTTPException(404, "Trip not found")
    if trip.funding_source == COURTESY_FUNDING_SOURCE:
        return {"trip_id": trip.id, "changed": False, "message": "Este viaje ya lo paga Cruise."}
    if (trip.funding_source or "rider") not in RIDER_FUNDED:
        raise HTTPException(409, "Este viaje no lo paga el pasajero.")
    if trip.status == "cancelled":
        raise HTTPException(409, "El viaje está cancelado: no hay nada que pagar.")
    if trip.payment_status in ("pending", "processing"):
        raise HTTPException(409, "El cobro está en proceso en Stripe. Reintenta en unos minutos.")
    if (trip.payment_status or None) not in UNCHARGED:
        raise HTTPException(409, "Ya se le cobró al pasajero. Usa Reembolso.")

    # 1) Read Stripe. Nothing is written anywhere yet.
    fare_pi = trip.stripe_payment_intent_id
    cancel_fare = False
    tip_pi = trip.dispatch_tip_payment_intent_id if _rider_tip_pending(trip) else None
    move_tip = _rider_tip_pending(trip)
    cancel_tip = False
    if fare_pi or tip_pi or trip.status == "completed":
        stripe_mod = _stripe()
        if fare_pi:
            status = await _intent_status(stripe_mod, fare_pi, trip.id)
            if status in _TAKEN:
                raise HTTPException(409, "Ya se le cobró al pasajero (o se está cobrando). Usa Reembolso.")
            if status not in _CANCELLABLE and status != "canceled":
                raise HTTPException(409, f"El cobro está en un estado raro en Stripe ({status}). Reintenta.")
            cancel_fare = status in _CANCELLABLE
        elif trip.status == "completed":
            await _check_no_lost_charge(stripe_mod, trip)
        if tip_pi:
            tip_status = await _intent_status(stripe_mod, tip_pi, trip.id)
            if tip_status in _TAKEN:
                move_tip = False          # the rider already paid it: leave it
            cancel_tip = move_tip and tip_status in _CANCELLABLE

    # 2) Every database change, flushed (a later failure rolls all of it back).
    from services.platform_earnings import credit_platform_funded_earnings, driver_fare_basis
    from services.promotion_redemptions import release_promotion

    balance = await _lock_cash_balance(db, trip)
    cash_back = _return_cruise_cash(db, trip, balance)
    await release_promotion(db, trip.id)
    if move_tip:
        trip.dispatch_tip_funding = "platform"
        trip.dispatch_tip_status = "pending"
        trip.dispatch_tip_payment_intent_id = None

    basis_cents = int(round(driver_fare_basis(trip) * 100))
    credit_cents = cruise_pay_driver_cents(trip)   # before fare goes to 0
    # The Dinero card reads the fare from here once fare is 0 (an older trip
    # without it would show "Tarifa $0.00").
    trip.original_fare_cents = trip.original_fare_cents or basis_cents
    trip.fare = 0.0
    trip.payment_status = "not_required"
    trip.stripe_payment_intent_id = None
    trip.rider_promo_total_cents = 0
    trip.cruise_cash_cents = 0
    trip.driver_fare_cents = basis_cents
    trip.platform_credit_cents = credit_cents
    trip.platform_credit_applied_cents = int(trip.platform_credit_applied_cents or 0)
    trip.funding_source = COURTESY_FUNDING_SOURCE

    credited_now = False
    if trip.status == "completed":
        credited_now = await credit_platform_funded_earnings(db, trip)
        if move_tip and not float(trip.tip_amount or 0):
            from services.dispatch_tips import settle_dispatch_tip_on_complete
            await settle_dispatch_tip_on_complete(db, trip)
    await db.flush()

    # 3) The one Stripe write that matters: release the card hold. If it
    #    fails, undo step 2 here — never leave it to whoever owns the session.
    if cancel_fare:
        try:
            await _cancel_fare_hold(_stripe(), trip.id, fare_pi)
        except HTTPException:
            await db.rollback()
            raise
    if cancel_tip:
        try:
            await stripe_call(_stripe().PaymentIntent.cancel, tip_pi)
        except Exception as exc:
            # Never captured from here on (funding is "platform"); a hold
            # left behind expires by itself.
            logging.warning("[CruisePays] trip=%s tip hold %s not released: %s", trip.id, tip_pi, exc)

    # 4) Save. The hold is already gone: a failure here must be seen.
    try:
        await db.commit()
    except Exception:
        logging.critical(
            "[CruisePays] trip=%d hold %s RELEASED but the trip was NOT saved as Cruise-paid "
            "— retry Paga Cruise (a released hold is skipped)", trip.id, fare_pi or "-")
        raise

    logging.warning(
        "[CruisePays] trip=%d rider=%s hold=%s released, cruise_cash_back=%d, "
        "tip_to_cruise=%s, driver_credit=$%.2f%s",
        trip.id, trip.rider_id, fare_pi or "-", cash_back, move_tip,
        credit_cents / 100.0, " (credited now)" if credited_now else "",
    )
    when = "ya se le acreditó" if credited_now else "se le acredita al terminar"
    message = (f"Listo: Cruise paga este viaje. Al pasajero no se le cobra nada"
               f"{' y se soltó la retención de su tarjeta' if fare_pi else ''}. "
               f"Al conductor {when} ${credit_cents / 100:.2f}.")
    return {"trip_id": trip.id, "changed": True, "hold_released": bool(fare_pi),
            "cruise_cash_returned_cents": cash_back, "driver_credit_cents": credit_cents,
            "credited_now": credited_now, "message": message}
