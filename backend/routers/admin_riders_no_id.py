"""Riders who never sent an ID (owner 2026-12-10: "los pasajeros que se
registran no puedo aprobarlos y no me aparece para aprobarlos").

The app asks a rider for an ID the first time they request a ride, and the
account approves itself when the name matches the document
(auth._auto_verify_rider). A rider who never tried stays at
verification_status 'none': nothing reaches the Verificación queue, and the
panel had no way to approve them.

The owner chose "Aprobar sin ID". The Verificación tab "Sin identificación"
lists these riders (GET /admin/riders/without-id), and approving goes through
the usual PATCH /admin/verifications/{id} with `without_id: true`: the same
push ("Cuenta verificada") and the same Firestore mirror, plus one audit line
per approval. An approved rider books without scanning an ID: the app trusts
the server's 'approved' (home_screen_controller._checkBackendVerification).
"""
from __future__ import annotations

from datetime import datetime, timezone

from fastapi import APIRouter, Depends
from sqlalchemy import and_, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import Trip, User, get_db
from utils.security import _require_dispatch_auth

router = APIRouter()

_HIDDEN = ("blocked", "deactivated", "deleted", "pending_deletion")
_SYSTEM_EMAIL = "web@cruiseinride.com"   # the website's booking account (admin_riders_list)


def _iso(value) -> str | None:
    if value is None:
        return None
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    return value.isoformat()


def without_id_clause():
    """A live rider who never sent an ID and is not approved by any rule."""
    return and_(
        User.role == "rider",
        func.coalesce(User.status, "active").notin_(_HIDDEN),
        or_(User.registration_source.is_(None), User.registration_source != "system"),
        func.lower(func.coalesce(User.email, "")) != _SYSTEM_EMAIL,
        func.coalesce(func.trim(User.verification_status), "").in_(("", "none")),
        or_(User.is_verified.is_(None), User.is_verified.is_(False)),
    )


@router.get("/admin/riders/without-id", dependencies=[Depends(_require_dispatch_auth)])
async def riders_without_id(db: AsyncSession = Depends(get_db)):
    trips = (
        select(Trip.rider_id, func.count(Trip.id).label("n"))
        .group_by(Trip.rider_id).subquery()
    )
    rows = (await db.execute(
        select(User.id, User.first_name, User.last_name, User.phone, User.email,
               User.photo_url, User.created_at, User.registration_source,
               User.auth_provider, User.platform, User.app_version,
               func.coalesce(trips.c.n, 0))
        .outerjoin(trips, trips.c.rider_id == User.id)
        .where(without_id_clause())
        .order_by(User.created_at.desc().nullslast(), User.id.desc())
    )).all()
    riders = [{
        "id": uid,
        "first_name": first or "",
        "last_name": last or "",
        "phone": phone or "",
        "email": email or "",
        "photo_url": photo,
        "created_at": _iso(created),
        "registration_source": source,
        "auth_provider": provider,
        "platform": platform,
        "app_version": version,
        "trips": int(n or 0),
    } for uid, first, last, phone, email, photo, created, source, provider,
        platform, version, n in rows]
    return {"riders": riders, "count": len(riders),
            "generated_at": datetime.now(timezone.utc).isoformat()}
