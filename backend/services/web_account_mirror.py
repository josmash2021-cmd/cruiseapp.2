"""The panel's record of every account (Firestore clients/sql_N, drivers/sql_N).

2026-12-05 (Evelin): signing up on the website with Google / Apple created the
account in Postgres but never its panel record. The panel then said "solo
existe en el servidor" and would not edit or approve her.

2026-12-10 (owner: "en el servidor a veces hay pero en el dispatch no
aparecen"): ten riders from September-October had no record either. Every
signup writes it best-effort — a Firestore hiccup is logged and never retried
— and the app's own Google / Apple sign-in never wrote it at all.

mirror_account() writes the record from the database (Firestore is only the
mirror, CLAUDE.md #61). mirror_missing_accounts() is the safety net: at
startup and every few hours the leader lists the record ids the panel has and
writes the ones an account is missing. Only MISSING records are written, so a
record the panel already holds is never touched.
"""
import asyncio
import logging

from sqlalchemy import func, or_, select


def mirror_account(user) -> None:
    try:
        from config import _HAS_FIRESTORE, firestore_sync
    except Exception:
        return
    if not _HAS_FIRESTORE or firestore_sync is None:
        return
    has_pw = bool(getattr(user, "password_hash", None))
    if user.role == "driver":
        firestore_sync.sync_driver(
            user_id=user.id, first_name=user.first_name, last_name=user.last_name,
            phone=user.phone or "", email=user.email, photo_url=user.photo_url,
            has_password=has_pw, is_verified=bool(user.is_verified),
            created_at=user.created_at, status=user.status or "active",
            verification_status=user.verification_status or "none",
        )
    else:
        firestore_sync.sync_client(
            user_id=user.id, first_name=user.first_name, last_name=user.last_name,
            phone=user.phone or "", email=user.email, photo_url=user.photo_url,
            role=user.role, created_at=user.created_at, has_password=has_pw,
            is_verified=bool(user.is_verified), status=user.status or "active",
            verification_status=user.verification_status or "none",
        )


_HEAL_EVERY_S = 6 * 3600
_GONE = ("deleted", "pending_deletion")
_SYSTEM_EMAIL = "web@cruiseinride.com"   # the website's booking account (admin_riders_list)


def _collection(user) -> str:
    return "drivers" if user.role == "driver" else "clients"


def missing_records(users, have: dict) -> list:
    """The accounts whose panel record is not among `have` ({collection: ids})."""
    return [u for u in users if f"sql_{u.id}" not in have.get(_collection(u), set())]


def _record_ids() -> dict | None:
    """{collection: {doc ids}} of the panel's people records; None = no Firestore."""
    try:
        from config import _HAS_FIRESTORE, firestore_sync
    except Exception:
        return None
    if not _HAS_FIRESTORE or firestore_sync is None:
        return None
    firestore_sync._ensure_init()
    fdb = firestore_sync._db
    if fdb is None:
        return None
    return {c: {d.id for d in fdb.collection(c).select([]).stream()} for c in ("clients", "drivers")}


async def heal_missing_records() -> list[int]:
    """Write the panel record of every live account that has none. The ids."""
    from models.database import SessionLocal, User
    async with SessionLocal() as db:
        users = (await db.execute(select(User).where(
            User.role.in_(("rider", "driver")),
            User.status.notin_(_GONE),
            or_(User.registration_source.is_(None), User.registration_source != "system"),
            func.lower(func.coalesce(User.email, "")) != _SYSTEM_EMAIL,
        ))).scalars().all()
    have = await asyncio.to_thread(_record_ids)
    if have is None:
        return []
    healed = []
    for u in missing_records(users, have):
        try:
            await asyncio.to_thread(mirror_account, u)
            healed.append(u.id)
        except Exception as e:
            logging.warning("[PanelMirror] user %s not mirrored: %s", u.id, type(e).__name__)
    if healed:
        logging.warning("[PanelMirror] %d account(s) had no panel record, written: %s",
                        len(healed), healed)
    return healed


async def mirror_missing_accounts(is_leader) -> None:
    await asyncio.sleep(60)  # after the leader election
    while True:
        if is_leader():
            try:
                await heal_missing_records()
            except Exception as e:
                logging.warning("[PanelMirror] pass failed: %s", type(e).__name__)
        await asyncio.sleep(_HEAL_EVERY_S)
