"""The driver's Waybill (services/driver_waybill.py).

  GET /driver-waybill/me                  the driver's own waybill
  GET /admin/drivers/{driver_id}/license  the licence on file (panel)
  POST /admin/drivers/{driver_id}/license set it {number, state} (panel)

Its own prefix: under /drivers/{driver_id}/... a literal "me" would be read
as the id and answered 422.
"""
from __future__ import annotations

import logging

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import User, get_db
from services import driver_waybill
from utils.security import (_get_current_user, _require_dispatch_auth,
                            _security_audit_log, _verify_api_key)

router = APIRouter()


@router.get("/driver-waybill/me", dependencies=[Depends(_verify_api_key)])
async def my_waybill(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    if (user.role or "") != "driver":
        raise HTTPException(403, "Only drivers have a waybill")
    try:
        return await driver_waybill.waybill_for(db, user)
    except Exception:
        logging.exception("[Waybill] driver %s waybill failed", user.id)
        raise HTTPException(503, "Waybill is not available right now")


async def _driver(db: AsyncSession, driver_id: int) -> User:
    user = (await db.execute(select(User).where(User.id == driver_id))).scalar_one_or_none()
    if user is None or (user.role or "") != "driver":
        raise HTTPException(404, "Driver not found")
    return user


@router.get("/admin/drivers/{driver_id}/license", dependencies=[Depends(_require_dispatch_auth)])
async def admin_driver_license(driver_id: int, db: AsyncSession = Depends(get_db)):
    await _driver(db, driver_id)
    return {"license": await driver_waybill.get_license(db, driver_id)}


class LicenseIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    number: str = Field(min_length=1, max_length=40)
    state: str = Field(min_length=2, max_length=2)


@router.post("/admin/drivers/{driver_id}/license", dependencies=[Depends(_require_dispatch_auth)])
async def admin_set_driver_license(driver_id: int, body: LicenseIn,
                                   db: AsyncSession = Depends(get_db)):
    await _driver(db, driver_id)
    try:
        lic = await driver_waybill.set_license(db, driver_id, body.number, body.state)
    except driver_waybill.LicenseError as exc:
        raise HTTPException(400, str(exc))
    await db.commit()
    # Never the number itself in the audit log.
    _security_audit_log("ADMIN_DRIVER_LICENSE_SET", "admin",
                        f"driver_id={driver_id} state={lic['state']}")
    return {"license": lic}
