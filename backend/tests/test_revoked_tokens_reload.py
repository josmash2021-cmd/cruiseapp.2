"""Revoked tokens survive a restart and reach every worker (2026-12-14).

load_revoked_tokens_from_db failed at EVERY startup — the naive expires_at
minus an aware "now" — and only logged a warning, so after each deploy a
logged-out token was valid again. And revocations live in each worker's
memory: a logout handled by one of the UVICORN_WORKERS never reached the
others. The loader now normalises the dates and every worker re-reads what
is new each minute.
"""
from datetime import datetime, timedelta, timezone

import pytest

from models.database import RevokedToken
from utils import security


@pytest.mark.asyncio
async def test_startup_load_reads_naive_rows(db, test_driver):
    driver, _ = test_driver
    exp = (datetime.now(timezone.utc) + timedelta(hours=2)).replace(tzinfo=None)  # as revoke_token writes it
    db.add(RevokedToken(jti="jti-naive-1", user_id=driver.id, expires_at=exp))
    await db.commit()
    security._revoked_jtis.pop("jti-naive-1", None)
    security._revoked_synced_at = None

    await security.load_revoked_tokens_from_db()

    assert security._is_jti_revoked_memory("jti-naive-1")


@pytest.mark.asyncio
async def test_refresh_picks_up_a_revocation_made_elsewhere(db, test_driver):
    driver, _ = test_driver
    security._revoked_synced_at = None
    await security.load_revoked_tokens_from_db(cleanup=False)  # this worker is in sync

    # Another worker revokes a token: it lands in the DB only.
    exp = (datetime.now(timezone.utc) + timedelta(hours=1)).replace(tzinfo=None)
    db.add(RevokedToken(jti="jti-other-worker", user_id=driver.id, expires_at=exp,
                        revoked_at=datetime.now(timezone.utc)))
    await db.commit()
    security._revoked_jtis.pop("jti-other-worker", None)
    assert not security._is_jti_revoked_memory("jti-other-worker")

    await security.load_revoked_tokens_from_db(cleanup=False)  # the minute refresh

    assert security._is_jti_revoked_memory("jti-other-worker")


@pytest.mark.asyncio
async def test_expired_rows_are_not_loaded(db, test_driver):
    driver, _ = test_driver
    old = (datetime.now(timezone.utc) - timedelta(minutes=5)).replace(tzinfo=None)
    db.add(RevokedToken(jti="jti-expired", user_id=driver.id, expires_at=old))
    await db.commit()
    security._revoked_jtis.pop("jti-expired", None)
    security._revoked_synced_at = None

    await security.load_revoked_tokens_from_db()

    assert not security._is_jti_revoked_memory("jti-expired")


def test_every_worker_starts_the_refresh_loop():
    from pathlib import Path
    main = (Path(__file__).resolve().parents[1] / "main.py").read_text(encoding="utf-8")
    assert "_safe_create_task(refresh_revoked_tokens_loop()" in main
