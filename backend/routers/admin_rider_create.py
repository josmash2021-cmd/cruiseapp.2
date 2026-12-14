"""Add a passenger from the panel (Pasajeros → "+ Agregar pasajero").

  POST /admin/riders  {first_name, last_name, phone, email?}

The panel used to call /auth/register, the app's own sign-up, which needs
the app's signed headers (x-api-key, x-timestamp, x-nonce, x-signature).
The panel moved to its cookie session and stopped sending them, so every
"Guardar pasajero" answered 422 and no account was ever made (found
2026-12-14 creating a port passenger). This is the panel's own door: the
dispatch session, the phone stored the way login looks it up (+1XXXXXXXXXX,
rule #118), one account per phone per role, and the panel record written
like every other account (rule #100). The passenger signs in with that
phone; the password is random and never shown.
"""
from __future__ import annotations

import logging
import re
import secrets

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import User, get_db
from utils.security import _require_dispatch_auth, _security_audit_log, pwd

router = APIRouter()


class RiderIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    first_name: str = Field(min_length=1, max_length=100)
    last_name: str = Field(min_length=1, max_length=100)
    phone: str = Field(min_length=7, max_length=30)
    email: str | None = Field(default=None, max_length=255)


def _us_phone(raw: str) -> str:
    digits = re.sub(r"\D", "", raw or "")
    if len(digits) == 11 and digits.startswith("1"):
        digits = digits[1:]
    if len(digits) != 10:
        raise HTTPException(400, "El teléfono debe tener 10 dígitos de EE. UU.")
    return "+1" + digits


@router.post("/admin/riders", dependencies=[Depends(_require_dispatch_auth)])
async def admin_create_rider(body: RiderIn, db: AsyncSession = Depends(get_db)):
    first, last = body.first_name.strip(), body.last_name.strip()
    if not first or not last:
        raise HTTPException(400, "Nombre y apellido son obligatorios")
    phone = _us_phone(body.phone)
    from routers.auth import _phone_lookup_variants
    taken = (await db.execute(
        select(User.id, User.first_name, User.last_name).where(
            User.role == "rider",
            User.phone.in_(_phone_lookup_variants(phone)),
            or_(User.status.is_(None), User.status.notin_(("deleted", "pending_deletion"))),
        ).limit(1)
    )).first()
    if taken is not None:
        raise HTTPException(409, f"Ese teléfono ya es del pasajero #{taken.id} "
                                 f"({(taken.first_name or '').strip()} {(taken.last_name or '').strip()}).")
    email = (body.email or "").strip().lower() or None
    if email is not None and "@" not in email:
        raise HTTPException(400, "Correo no válido")

    user = User(first_name=first, last_name=last, phone=phone, email=email,
                password_hash=pwd.hash(secrets.token_urlsafe(24)),
                role="rider", status="active", registration_source="dispatch")
    db.add(user)
    await db.commit()
    await db.refresh(user)
    try:
        from services.web_account_mirror import mirror_account
        mirror_account(user)
    except Exception:
        logging.exception("[AdminRider] panel record for rider %s not written", user.id)
    _security_audit_log("ADMIN_RIDER_CREATED", "admin", f"user_id={user.id}")
    return {"user": {"id": user.id, "first_name": user.first_name,
                     "last_name": user.last_name, "phone": user.phone}}
