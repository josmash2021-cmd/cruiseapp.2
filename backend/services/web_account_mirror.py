"""The panel's record of an account made on the website (2026-12-05, Evelin).

Signing up on the website with Google / Apple created the account in Postgres
but never its panel record (Firestore clients/sql_N) — the e-mail sign-up and
the app always did. The panel then said "solo existe en el servidor" and would
not edit or approve her. mirror_account() writes the record from the database
(Firestore is only the mirror, CLAUDE.md #61); mirror_web_accounts() does it
once at startup for every website account that may be missing one.
"""
import asyncio
import logging

from sqlalchemy import select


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


async def mirror_web_accounts(is_leader) -> None:
    await asyncio.sleep(60)  # after the leader election
    if not is_leader():
        return
    from models.database import SessionLocal, User
    async with SessionLocal() as db:
        users = (await db.execute(select(User).where(
            User.registration_source == "web",
            User.status.notin_(("deleted", "pending_deletion")),
        ))).scalars().all()
    done = 0
    for u in users:
        try:
            mirror_account(u)
            done += 1
        except Exception as e:
            logging.warning("[WebMirror] user %s not mirrored: %s", u.id, type(e).__name__)
    logging.warning("[WebMirror] %d website account(s) mirrored to the panel", done)
