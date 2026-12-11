"""GET /levels/me — the driver's Levels page (services/driver_levels.py).

Its own short path: under /drivers/{driver_id}/... a literal "me" would be
parsed as the int id and answered 422 by whichever route matched first.
"""
from __future__ import annotations

import logging

from fastapi import APIRouter, Depends, HTTPException
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import User, get_db
from services import driver_levels
from utils.security import _get_current_user, _verify_api_key

router = APIRouter()


@router.get("/levels/me", dependencies=[Depends(_verify_api_key)])
async def my_level(user: User = Depends(_get_current_user), db: AsyncSession = Depends(get_db)):
    if (user.role or "") != "driver":
        raise HTTPException(403, "Only drivers have levels")
    try:
        return await driver_levels.driver_status(db, user)
    except Exception:
        logging.exception("[Levels] status for driver %s failed", user.id)
        raise HTTPException(503, "Levels are not available right now")
