"""Rate limits count per signed-in account, not per address (2026-12-13).

Nearly every driver reaches the server through the same two addresses, so a
per-address bucket was one bucket for the whole fleet: a reservation pushed
to many drivers made every app refresh at once and everyone got 429 for a
minute (going online, claiming reservation #862, notifications)."""
from unittest.mock import AsyncMock

import pytest

from main import _rate_limit_check, _rate_limit_subject
from utils import security


def _scope(token=None):
    headers = [(b"accept", b"application/json")]
    if token is not None:
        headers.append((b"authorization", f"Bearer {token}".encode()))
    return {"type": "http", "headers": headers}


def _access_token(user_id):
    import jwt
    from datetime import datetime, timedelta, timezone
    return jwt.encode(
        {"sub": str(user_id), "type": "access",
         "exp": datetime.now(timezone.utc) + timedelta(hours=1)},
        security.JWT_SECRET, algorithm=security.JWT_ALGORITHM)


def test_a_signed_in_driver_counts_on_their_own():
    assert _rate_limit_subject(_scope(_access_token(221))) == "user221"
    assert _rate_limit_subject(_scope(_access_token(519))) == "user519"


@pytest.mark.parametrize("token", [None, "made-up", "a.b.c"])
def test_anything_unsigned_stays_per_address(token):
    assert _rate_limit_subject(_scope(token)) is None


def test_a_token_signed_elsewhere_stays_per_address():
    import jwt
    forged = jwt.encode({"sub": "1", "type": "access"}, "not-our-secret", algorithm="HS256")
    assert _rate_limit_subject(_scope(forged)) is None


def test_a_login_token_is_not_an_identity_here():
    import jwt
    login = jwt.encode({"sub": "5", "type": "login"}, security.JWT_SECRET,
                       algorithm=security.JWT_ALGORITHM)
    assert _rate_limit_subject(_scope(login)) is None


@pytest.mark.asyncio
async def test_two_drivers_on_one_address_have_their_own_buckets(monkeypatch):
    check = AsyncMock(return_value=None)
    monkeypatch.setattr("main._tiered_rate_limiter.check", check)
    shared_ip = "152.233.23.194"
    await _rate_limit_check("/notifications", "GET", shared_ip, "user221")
    await _rate_limit_check("/notifications", "GET", shared_ip, "user519")
    keys = [c.args[0] for c in check.await_args_list]
    assert keys == ["api:user221", "ddos:user221", "api:user519", "ddos:user519"]


@pytest.mark.asyncio
async def test_sign_in_and_payments_stay_per_address(monkeypatch):
    check = AsyncMock(return_value=None)
    monkeypatch.setattr("main._tiered_rate_limiter.check", check)
    await _rate_limit_check("/panel/login", "POST", "10.0.0.1", "user221")
    await _rate_limit_check("/payments/intent", "POST", "10.0.0.1", "user221")
    keys = [c.args[0] for c in check.await_args_list]
    assert keys[0] == "auth:10.0.0.1"
    assert keys[2] == "pay:10.0.0.1"


@pytest.mark.asyncio
async def test_without_a_token_nothing_changes(monkeypatch):
    check = AsyncMock(return_value=None)
    monkeypatch.setattr("main._tiered_rate_limiter.check", check)
    await _rate_limit_check("/notifications", "GET", "10.0.0.9")
    assert [c.args[0] for c in check.await_args_list] == ["api:10.0.0.9", "ddos:10.0.0.9"]
