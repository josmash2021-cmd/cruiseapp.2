"""Release card holds that never became a trip (2026-12-05).

Evelin booked two reservations on the website for 9:15 and 9:30 AM; the
widget's time was read as UTC, the rides counted as "for now", and the
reservations-only lock (services/instant_rides.py) refused them AFTER the
page had placed its hold. Five holds stayed pinned to her card. The refusal
now releases its hold (routers/payments.py); these five are released once, at
startup, by the leader — only while Stripe still says requires_capture and no
trip points at them.
"""
import asyncio
import logging

from sqlalchemy import or_, select

STUCK_HOLDS = (
    "pi_3UjJI2IO4JMEXI8b14bBhnKN",
    "pi_3UjJKfIO4JMEXI8b1OfLT74W",
    "pi_3UjJNqIO4JMEXI8b1hZm0ADY",
    "pi_3UjJPhIO4JMEXI8b0ONjqPSV",
    "pi_3UjJQHIO4JMEXI8b1mRBRR3h",
)


async def release_stuck_holds(is_leader) -> None:
    await asyncio.sleep(45)  # let the leader election settle
    if not is_leader():
        return
    from config import _HAS_STRIPE, _stripe_mod
    from models.database import SessionLocal, Trip
    if not _HAS_STRIPE or _stripe_mod is None:
        return
    async with SessionLocal() as db:
        used = set((await db.execute(select(Trip.stripe_payment_intent_id).where(or_(
            Trip.stripe_payment_intent_id.in_(STUCK_HOLDS),
            Trip.dispatch_tip_payment_intent_id.in_(STUCK_HOLDS),
        )))).scalars().all())
    loop = asyncio.get_running_loop()
    for pi in STUCK_HOLDS:
        if pi in used:
            logging.warning("[StuckHolds] %s belongs to a trip — left alone", pi)
            continue
        try:
            intent = await loop.run_in_executor(None, _stripe_mod.PaymentIntent.retrieve, pi)
            status = getattr(intent, "status", "")
            if status != "requires_capture":
                logging.info("[StuckHolds] %s is %s — nothing to release", pi, status)
                continue
            await loop.run_in_executor(None, _stripe_mod.PaymentIntent.cancel, pi)
            logging.warning("[StuckHolds] %s released ($%.2f)", pi, (getattr(intent, "amount", 0) or 0) / 100)
        except Exception as e:
            logging.error("[StuckHolds] %s could not be released: %s", pi, type(e).__name__)
