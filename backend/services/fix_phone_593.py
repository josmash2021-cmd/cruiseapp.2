"""Frances (#593) could not log in with her number (owner 2026-12-12,
"arréglalo tú").

Her account stored "+3854612042" — no country code — and phone login only
searches the +1XXXXXXXXXX shapes (routers.auth._phone_lookup_variants), so
logging in with 385-461-2042 found nothing and opened a second, empty rider
account (#630) that has held +13854612042 since. The panel can now save the
number correctly (rule #118), but it refuses while #630 still has it.

The owner asked to fix it: #630 lets go of the number (the account is kept,
not deleted) and #593 gets it as +13854612042. Done once, at startup, by the
leader, and only while the data is still exactly that — #593 a rider whose
phone is that number in another shape, #630 a newer rider with the +1 shape
and no trips. Anything else is left alone and logged.
"""
import asyncio
import logging

from sqlalchemy import func, select

KEEP_ID = 593      # Frances, the real account
DUP_ID = 630       # the empty account phone login opened
DIGITS = "3854612042"
PHONE = "+1" + DIGITS


def _digits(phone) -> str:
    d = "".join(ch for ch in str(phone or "") if ch.isdigit())
    return d[1:] if len(d) == 11 and d.startswith("1") else d


async def fix_once() -> bool:
    from models.database import SessionLocal, Trip, User
    async with SessionLocal() as db:
        keep = (await db.execute(select(User).where(User.id == KEEP_ID))).scalar_one_or_none()
        dup = (await db.execute(select(User).where(User.id == DUP_ID))).scalar_one_or_none()
        if keep is None or keep.role != "rider" or _digits(keep.phone) != DIGITS:
            logging.info("[Phone593] #%s is not the account the owner named — left alone", KEEP_ID)
            return False
        if keep.phone == PHONE and (dup is None or _digits(dup.phone) != DIGITS):
            logging.info("[Phone593] already fixed — nothing to do")
            return False
        if dup is None or dup.role != "rider" or dup.phone != PHONE:
            logging.warning("[Phone593] #%s does not hold %s as expected — left alone",
                            DUP_ID, PHONE)
            return False
        if keep.created_at and dup.created_at and dup.created_at <= keep.created_at:
            logging.warning("[Phone593] #%s is older than #%s — left alone", DUP_ID, KEEP_ID)
            return False
        trips = (await db.execute(
            select(func.count()).select_from(Trip).where(Trip.rider_id == DUP_ID)
        )).scalar() or 0
        if trips:
            logging.warning("[Phone593] #%s has %d trip(s) — left alone", DUP_ID, trips)
            return False

        # One number per role (unique index): release it first.
        dup.phone = None
        await db.flush()
        keep.phone = PHONE
        await db.commit()
        await db.refresh(keep)
        await db.refresh(dup)
        logging.warning("[Phone593] %s moved from #%s to #%s", PHONE, DUP_ID, KEEP_ID)

        # The panel's cards follow (Firestore mirror, same call as an edit).
        try:
            import firestore_sync
            for u in (keep, dup):
                await asyncio.to_thread(
                    firestore_sync.sync_client,
                    user_id=u.id, first_name=u.first_name or "",
                    last_name=u.last_name or "", phone=u.phone or "",
                    email=u.email, photo_url=u.photo_url, role=u.role,
                    has_password=bool(u.password_hash),
                    is_verified=u.is_verified or False,
                    id_photo_url=u.id_photo_url, selfie_url=u.selfie_url,
                    status=u.status or "active", is_online=u.is_online or False,
                )
        except Exception as e:
            logging.warning("[Phone593] Firestore mirror failed: %s", type(e).__name__)
        return True


async def fix_phone_593(is_leader) -> None:
    await asyncio.sleep(55)  # let the leader election settle
    if not is_leader():
        return
    try:
        await fix_once()
    except Exception as e:
        logging.error("[Phone593] could not be fixed: %s", type(e).__name__)
