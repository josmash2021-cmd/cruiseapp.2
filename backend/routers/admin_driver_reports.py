"""The panel's side of a driver's report about a rider (owner 2026-12-26,
drawing "2 · PANEL · Aviso de un reporte de 1–2 estrellas").

  GET  /admin/driver-reports?status=open|all   → the reports (open ones
                                                 oldest first) and how many
                                                 are still open
  POST /admin/driver-reports/{trip_id}/review  → marks one reviewed: who and
                                                 when, in the report's own
                                                 row. Doing it twice changes
                                                 nothing.

A report is a NUMBER in the panel (its pulse: the menu and the bell), never
a notice window, a sound or a push — the owner's rule for what interrupts
(CLAUDE.md #89). The panel does not poll this router: the count rides on
GET /admin/panel/pulse and the cards on GET /admin/users/{id}/profile.

Panel only: no app endpoint returns a report, and the rider never sees one.
The words of a report are never logged.
"""
from __future__ import annotations

from fastapi import APIRouter, Depends, HTTPException, Query
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import get_db
from services import driver_reports
from utils.security import _require_dispatch_auth, _security_audit_log

router = APIRouter()


def _who(actor) -> str:
    actor = actor if isinstance(actor, dict) else {}
    # The panel's session names its operator; anything else is "panel".
    return str(actor.get("email") or actor.get("sub") or "panel")


@router.get("/admin/driver-reports", dependencies=[Depends(_require_dispatch_auth)])
async def admin_driver_reports(
    status: str = Query("open", pattern="^(open|all)$"),
    db: AsyncSession = Depends(get_db),
):
    reports = await driver_reports.listing(db, status)
    return {"reports": reports,
            "open": sum(1 for r in reports if r["reviewed"] is None)}


@router.post("/admin/driver-reports/{trip_id}/review")
async def admin_review_driver_report(
    trip_id: int,
    actor: dict = Depends(_require_dispatch_auth),
    db: AsyncSession = Depends(get_db),
):
    who = _who(actor)
    report, already = await driver_reports.mark_reviewed(db, trip_id, who)
    if report is None:
        raise HTTPException(404, "Este viaje no tiene un reporte")
    if not already:
        # Facts only — never the driver's words.
        _security_audit_log(
            "ADMIN_DRIVER_REPORT_REVIEWED", who,
            f"trip_id={trip_id} driver_id={report['driver']['id']} "
            f"on_user_id={report['on']['user_id']} stars={report['stars']}")
    # What is still open, counted fresh: the panel's menu drops the number
    # at once instead of waiting for its next poll.
    still = await driver_reports.open_summary(db)
    return {"ok": True, "already": already, "report": report, "open": still}
