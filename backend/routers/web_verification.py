"""Identity verification from the website.

Owner 2026-12-22: "todos los que quieran hacer rides pida verificación en la
web también como en la app". The app asks an unverified rider for an ID and a
selfie the first time they try to ride; the website asked for nothing.

Two web-safe endpoints (session token only, like ``/auth/web/me`` — the
website cannot sign the app's HMAC headers):

* ``GET  /auth/web/verification`` — does this rider still have to verify?
* ``POST /auth/web/verification`` — the photos; the same handler the app
  uses stores them and resolves the review (``submit_verification``).

The website has no on-device text reading, so unlike the app it cannot
compare the name on the ID before sending: the photos reach the panel's
Verificación page exactly like the app's.
"""

import os

import jwt
from fastapi import APIRouter, Depends, HTTPException, Request
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import RevokedToken, User, get_db
from utils.security import (
    JWT_ALGORITHM,
    JWT_SECRET,
    _is_jti_revoked_memory,
    account_revocation_reason,
)

router = APIRouter()

# What a rider's check sends. Anything else (a driver's documents, an SSN)
# is refused: this door is for the rider's ID and selfie only.
_PHOTO_FIELDS = ("license_front", "license_back", "id_photo", "selfie_photo")
_ALLOWED_FIELDS = set(_PHOTO_FIELDS) | {"id_document_type"}
_DOC_TYPES = ("license", "id_card", "passport")
# One photo, base64. The website shrinks to ~1600 px before sending; this is
# only the ceiling (the shared handler recompresses anything over 4 MB).
_MAX_B64 = 12 * 1024 * 1024


def _test_rider_ids() -> set[int]:
    """Apple's review account and the owner's test rider (rule #40): they
    never scan an ID, on the website either."""
    raw = os.environ.get("TEST_MODE_RIDER_IDS", "")
    return {int(p) for p in (s.strip() for s in raw.split(",")) if p.isdigit()}


def needs_verification(user: User) -> bool:
    if user.id in _test_rider_ids():
        return False
    return not bool(user.is_verified)


async def _web_rider(request: Request, db: AsyncSession) -> User:
    """The signed-in rider behind a website session token."""
    auth = request.headers.get("authorization", "")
    if not auth.startswith("Bearer "):
        raise HTTPException(401, "Unauthorized")
    try:
        payload = jwt.decode(auth.split(" ", 1)[1], JWT_SECRET, algorithms=[JWT_ALGORITHM])
        user_id = int(payload.get("sub", 0))
    except (jwt.InvalidTokenError, TypeError, ValueError):
        raise HTTPException(401, "Invalid or expired token")
    jti = payload.get("jti", "")
    if jti:
        if _is_jti_revoked_memory(jti):
            raise HTTPException(401, "Invalid or expired token")
        revoked = await db.execute(select(RevokedToken).where(RevokedToken.jti == jti))
        if revoked.scalar_one_or_none() is not None:
            raise HTTPException(401, "Invalid or expired token")
    user = (await db.execute(select(User).where(User.id == user_id))).scalar_one_or_none()
    if user is None:
        raise HTTPException(404, "User not found")
    reason = await account_revocation_reason(db, user, payload)
    if reason:
        raise HTTPException(403, reason)
    if (user.role or "").lower() != "rider":
        raise HTTPException(403, "Only riders verify here")
    return user


async def _state(db: AsyncSession, user: User) -> dict:
    # The first two rides need no check (services/rider_free_rides.py): the
    # page asks only when the next booking would be refused.
    from services.rider_free_rides import free_rides_left, must_verify
    return {
        "needs_verification": await must_verify(db, user),
        "free_rides_left": 0 if not needs_verification(user) else await free_rides_left(db, user),
        "verification_status": user.verification_status or "none",
        "verification_reason": user.verification_reason,
        "is_verified": bool(user.is_verified),
    }


@router.get("/auth/web/verification")
async def web_verification_state(request: Request, db: AsyncSession = Depends(get_db)):
    return await _state(db, await _web_rider(request, db))


@router.post("/auth/web/verification")
async def web_submit_verification(request: Request, db: AsyncSession = Depends(get_db)):
    user = await _web_rider(request, db)
    try:
        body = await request.json()
    except Exception:
        raise HTTPException(400, "Invalid JSON body")
    if not isinstance(body, dict):
        raise HTTPException(400, "Invalid JSON body")
    extra = set(body) - _ALLOWED_FIELDS
    if extra:
        raise HTTPException(422, "Unexpected fields: " + ", ".join(sorted(extra)))
    doc = body.get("id_document_type")
    if doc not in _DOC_TYPES:
        raise HTTPException(422, "id_document_type must be license, id_card or passport")
    for field in _PHOTO_FIELDS:
        value = body.get(field)
        if value is None:
            continue
        if not isinstance(value, str) or not value:
            raise HTTPException(422, f"{field} must be a base64 image")
        if len(value) > _MAX_B64:
            raise HTTPException(413, f"{field} is too large")
    if not body.get("selfie_photo"):
        raise HTTPException(422, "selfie_photo is required")
    if doc == "license":
        if not body.get("license_front") or not body.get("license_back"):
            raise HTTPException(422, "A license needs its front and its back")
    elif not body.get("id_photo"):
        raise HTTPException(422, "id_photo is required")
    if not needs_verification(user):
        # Already verified (or a review account): nothing to store.
        return await _state(db, user)
    # The app's own handler: stores the photos, leaves the rider pending and
    # starts the review. The body is already read and cached on the request.
    from routers.auth import submit_verification
    await submit_verification(request, user, db)
    fresh = (await db.execute(select(User).where(User.id == user.id))).scalar_one()
    return await _state(db, fresh)
