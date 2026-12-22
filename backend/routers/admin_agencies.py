"""Owner side of Cruise in Ride Partners (owner 2026-12-22): create agencies,
give their people a login (a one-time link to set the password — Cruise never
picks or sees it), see what each agency does, mark invoices paid.
Dispatch-panel auth only. The agency side is routers/agency_portal.py."""

import json
import logging
import re
import secrets
from datetime import datetime, timedelta, timezone
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Request
from pydantic import BaseModel, Field
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from config import PUBLIC_URL
from models.database import (
    Agency, AgencyAudit, AgencyTrip, AgencyUser, AppConfig, Trip, User, get_db,
)
from routers.agency_portal import _aware, credit_used_cents, setup_key
from sqlalchemy import delete
from sqlalchemy.exc import IntegrityError
from utils.security import _require_dispatch_auth, _security_audit_log, pwd

router = APIRouter()

SETUP_DAYS = 7


class AgencyIn(BaseModel):
    name: str = Field(min_length=2, max_length=120)
    city: Optional[str] = Field(default=None, max_length=80)
    state: Optional[str] = Field(default=None, min_length=2, max_length=2)
    credit_limit_cents: int = Field(default=500000, ge=0, le=100_000_000)


class AgencyUserIn(BaseModel):
    name: str = Field(min_length=2, max_length=120)
    username: str = Field(min_length=3, max_length=40, pattern=r"^[a-zA-Z0-9._-]+$")
    email: Optional[str] = Field(default=None, max_length=200)
    role: str = Field(default="dispatcher", pattern="^(dispatcher|admin)$")


def _iso(dt) -> Optional[str]:
    if dt is None:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.isoformat()


async def _agency_row(db: AsyncSession, a: Agency) -> dict:
    users = (await db.execute(select(AgencyUser).where(AgencyUser.agency_id == a.id)
                              .order_by(AgencyUser.id))).scalars().all()
    trips = (await db.execute(select(func.count()).select_from(AgencyTrip)
                              .where(AgencyTrip.agency_id == a.id))).scalar() or 0
    return {
        "id": a.id, "name": a.name, "city": a.city, "state": a.state, "status": a.status,
        "credit_limit_cents": int(a.credit_limit_cents or 0),
        "credit_used_cents": await credit_used_cents(db, a.id),
        "trips": int(trips), "rider_user_id": a.rider_user_id, "created_at": _iso(a.created_at),
        "users": [{"id": u.id, "name": u.name, "username": u.username, "role": u.role,
                   "status": u.status, "has_password": bool(u.password_hash),
                   "last_login_at": _iso(u.last_login_at)} for u in users],
    }


@router.get("/admin/agencies", dependencies=[Depends(_require_dispatch_auth)])
async def list_agencies(db: AsyncSession = Depends(get_db)):
    rows = (await db.execute(select(Agency).order_by(Agency.id))).scalars().all()
    return {"agencies": [await _agency_row(db, a) for a in rows]}


@router.post("/admin/agencies", dependencies=[Depends(_require_dispatch_auth)])
async def create_agency(body: AgencyIn, db: AsyncSession = Depends(get_db)):
    name = body.name.strip()
    exists = (await db.execute(select(Agency).where(func.lower(Agency.name) == name.lower()))).scalars().first()
    if exists:
        raise HTTPException(409, "Ya existe una agencia con ese nombre.")
    # The agency's own rider account: the quote, the trip and the support
    # chat all need one. Approved, never a promotion, never a phone or
    # password (nobody logs into it), marked "system" so the riders lists
    # skip it like web@.
    slug = re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-")[:40] or "agencia"
    backing = User(
        first_name=name[:60], last_name="(agencia)", role="rider", status="active",
        email=f"agency-{slug}-{secrets.token_hex(3)}@partners.cruiseinride.com",
        is_verified=True, verification_status="approved", registration_source="system",
        # A random password nobody knows: the column is NOT NULL and nobody
        # ever logs into this account.
        password_hash=pwd.hash(secrets.token_urlsafe(32)),
    )
    db.add(backing)
    await db.flush()
    agency = Agency(name=name, city=(body.city or "").strip() or None,
                    state=(body.state or "").strip().upper() or None,
                    credit_limit_cents=body.credit_limit_cents, rider_user_id=backing.id)
    db.add(agency)
    await db.commit()
    await db.refresh(agency)
    _security_audit_log("ADMIN_AGENCY_CREATED", "owner", f"agency_id={agency.id} name={name}")
    logging.warning("[Agency] created #%s %s (rider account %s)", agency.id, name, backing.id)
    return await _agency_row(db, agency)


async def _drop_setup_links(db: AsyncSession, user_id: int) -> None:
    rows = (await db.execute(select(AppConfig).where(AppConfig.key.like("agency_setup:%")))).scalars().all()
    for row in rows:
        try:
            if int(json.loads(row.value).get("user_id") or 0) == user_id:
                await db.delete(row)
        except (ValueError, AttributeError):
            continue


async def _setup_link(db: AsyncSession, user: AgencyUser) -> str:
    token = secrets.token_urlsafe(24)
    exp = datetime.now(timezone.utc) + timedelta(days=SETUP_DAYS)
    db.add(AppConfig(key=setup_key(token), value=json.dumps({"user_id": user.id, "exp": exp.isoformat()}),
                     description="Agency user: one-time link to set the password"))
    await db.commit()
    return f"{PUBLIC_URL.rstrip('/')}/partners/#setup={token}"


@router.post("/admin/agencies/{agency_id}/users", dependencies=[Depends(_require_dispatch_auth)])
async def create_agency_user(agency_id: int, body: AgencyUserIn, db: AsyncSession = Depends(get_db)):
    agency = await db.get(Agency, agency_id)
    if agency is None:
        raise HTTPException(404, "Agency not found")
    username = body.username.strip().lower()
    taken = (await db.execute(select(AgencyUser).where(AgencyUser.username == username))).scalars().first()
    if taken:
        raise HTTPException(409, "Ese usuario ya existe.")
    email = (body.email or "").strip().lower() or None
    if email and (await db.execute(select(AgencyUser).where(AgencyUser.email == email))).scalars().first():
        raise HTTPException(409, "Ese correo ya tiene un acceso.")
    user = AgencyUser(agency_id=agency.id, name=body.name.strip(), username=username,
                      email=email, role=body.role)
    db.add(user)
    try:
        await db.flush()
    except IntegrityError:
        await db.rollback()
        raise HTTPException(409, "Ese usuario ya existe.") from None
    link = await _setup_link(db, user)
    _security_audit_log("ADMIN_AGENCY_USER_CREATED", "owner",
                        f"agency_id={agency.id} user_id={user.id} username={username} role={body.role}")
    return {"user": {"id": user.id, "name": user.name, "username": user.username, "role": user.role},
            "setup_url": link, "expires_days": SETUP_DAYS}


@router.post("/admin/agencies/{agency_id}/users/{user_id}/setup-link",
             dependencies=[Depends(_require_dispatch_auth)])
async def new_setup_link(agency_id: int, user_id: int, db: AsyncSession = Depends(get_db)):
    """A forgotten password: a new one-time link; every open session of that person ends."""
    user = await db.get(AgencyUser, user_id)
    if user is None or user.agency_id != agency_id:
        raise HTTPException(404, "User not found")
    # The old password stops working, every session ends, older links die.
    user.token_version = int(user.token_version or 0) + 1
    user.password_hash = None
    await _drop_setup_links(db, user.id)
    link = await _setup_link(db, user)
    _security_audit_log("ADMIN_AGENCY_SETUP_LINK", "owner", f"agency_id={agency_id} user_id={user_id}")
    return {"setup_url": link, "expires_days": SETUP_DAYS}


class UserStatusIn(BaseModel):
    status: str = Field(pattern="^(active|disabled)$")


@router.post("/admin/agencies/{agency_id}/users/{user_id}/status",
             dependencies=[Depends(_require_dispatch_auth)])
async def set_agency_user_status(agency_id: int, user_id: int, body: UserStatusIn,
                                 db: AsyncSession = Depends(get_db)):
    """Turn a person's access off (someone who left the agency): every
    session ends at once and no link or password works."""
    user = await db.get(AgencyUser, user_id)
    if user is None or user.agency_id != agency_id:
        raise HTTPException(404, "User not found")
    user.status = body.status
    user.token_version = int(user.token_version or 0) + 1
    if body.status == "disabled":
        await _drop_setup_links(db, user.id)
    await db.commit()
    _security_audit_log("ADMIN_AGENCY_USER_STATUS", "owner",
                        f"agency_id={agency_id} user_id={user_id} status={body.status}")
    return {"id": user.id, "status": user.status}


class StatusIn(BaseModel):
    status: str = Field(pattern="^(active|suspended|disabled)$")


@router.post("/admin/agencies/{agency_id}/status", dependencies=[Depends(_require_dispatch_auth)])
async def set_agency_status(agency_id: int, body: StatusIn, db: AsyncSession = Depends(get_db)):
    agency = await db.get(Agency, agency_id)
    if agency is None:
        raise HTTPException(404, "Agency not found")
    agency.status = "suspended" if body.status != "active" else "active"
    await db.commit()
    _security_audit_log("ADMIN_AGENCY_STATUS", "owner", f"agency_id={agency_id} status={agency.status}")
    return {"id": agency.id, "status": agency.status}


class PaidIn(BaseModel):
    through: str = Field(min_length=10, max_length=40)  # ISO: everything booked before is paid


@router.post("/admin/agencies/{agency_id}/paid", dependencies=[Depends(_require_dispatch_auth)])
async def mark_paid(agency_id: int, body: PaidIn, db: AsyncSession = Depends(get_db)):
    agency = await db.get(Agency, agency_id)
    if agency is None:
        raise HTTPException(404, "Agency not found")
    try:
        through = _aware(datetime.fromisoformat(body.through.replace("Z", "+00:00")))
    except ValueError:
        raise HTTPException(400, "through must be ISO") from None
    key = f"agency_paid_through:{agency_id}"
    row = await db.get(AppConfig, key)
    if row is None:
        db.add(AppConfig(key=key, value=through.isoformat(), description="Agency invoices paid through"))
    else:
        row.value = through.isoformat()
    await db.commit()
    _security_audit_log("ADMIN_AGENCY_PAID", "owner", f"agency_id={agency_id} through={through.isoformat()}")
    return {"ok": True, "credit_used_cents": await credit_used_cents(db, agency_id)}


@router.get("/admin/agencies/{agency_id}/activity", dependencies=[Depends(_require_dispatch_auth)])
async def agency_activity_owner(agency_id: int, db: AsyncSession = Depends(get_db)):
    rows = (await db.execute(
        select(AgencyAudit, AgencyUser.name).outerjoin(AgencyUser, AgencyUser.id == AgencyAudit.agency_user_id)
        .where(AgencyAudit.agency_id == agency_id).order_by(AgencyAudit.id.desc()).limit(300))).all()
    return {"items": [{"at": _iso(a.created_at), "user": n or "", "action": a.action,
                       "trip_id": a.trip_id, "ip": a.ip} for a, n in rows]}


@router.get("/admin/agencies/{agency_id}/trips", dependencies=[Depends(_require_dispatch_auth)])
async def agency_trips_owner(agency_id: int, db: AsyncSession = Depends(get_db)):
    rows = (await db.execute(
        select(Trip, AgencyTrip).join(AgencyTrip, AgencyTrip.trip_id == Trip.id)
        .where(AgencyTrip.agency_id == agency_id).order_by(Trip.id.desc()).limit(200))).all()
    return {"trips": [{"id": t.id, "status": t.status, "scheduled_at": _iso(t.scheduled_at),
                       "passenger": f"{t.guest_first_name or ''} {t.guest_last_name or ''}".strip(),
                       "pickup": t.pickup_address, "dropoff": t.dropoff_address,
                       "tier": t.vehicle_type, "price_cents": int(a.price_cents or 0),
                       "fee_cents": int(a.fee_cents or 0), "driver_id": t.driver_id}
                      for t, a in rows]}
