"""Verificación (2026-12-14 redesign): the panel shows what the app read from
a rider's ID ("Lo que la app leyó del documento coincide con el nombre de la
cuenta") next to the photo.

The text comes ONLY from the dispatch-authenticated GET /admin/verifications,
ONLY for one person at a time (`user_id` + `include_ocr=true`): the live
queue polls the same list every few seconds with up to 500 rows and must not
start carrying every rider's ID text. It is never logged.
"""
import logging
from pathlib import Path

import pytest

from models.database import User
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio
ASSETS = Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets"
OCR = "FLORIDA DRIVER LICENSE\nCASTRO, ELENA M\nDOB 03/14/1991\nEXP 03/14/2029\n1234 SAMPLE ST"


def _panel():
    return _make_auth_headers("test-dispatch-key")


async def _rider(db, email, **kw):
    u = User(first_name=kw.pop("first", "Elena"), last_name=kw.pop("last", "Castro"), email=email,
             password_hash="h", role=kw.pop("role", "rider"),
             verification_status=kw.pop("verification_status", "pending"), **kw)
    db.add(u)
    await db.commit()
    await db.refresh(u)
    return u


async def test_one_person_with_include_ocr_gets_the_text_and_the_name_check(client, db):
    rider = await _rider(db, "ocr-match@x.com", verification_ocr_text=OCR)
    r = await client.get("/admin/verifications",
                         params={"user_id": rider.id, "include_ocr": "true"}, headers=_panel())
    assert r.status_code == 200, r.text
    rows = r.json()
    assert [row["user_id"] for row in rows] == [rider.id]
    assert rows[0]["verification_ocr_text"] == OCR
    assert rows[0]["ocr_name_matches"] is True


async def test_a_name_that_is_not_on_the_id_says_so(client, db):
    rider = await _rider(db, "ocr-nomatch@x.com", first="Gabriel", last="Soto", verification_ocr_text=OCR)
    r = await client.get("/admin/verifications",
                         params={"user_id": rider.id, "include_ocr": "true"}, headers=_panel())
    assert r.status_code == 200, r.text
    assert r.json()[0]["ocr_name_matches"] is False


async def test_no_text_read_means_nulls_not_a_guess(client, db):
    rider = await _rider(db, "ocr-empty@x.com")
    r = await client.get("/admin/verifications",
                         params={"user_id": rider.id, "include_ocr": "true"}, headers=_panel())
    row = r.json()[0]
    assert row["verification_ocr_text"] is None and row["ocr_name_matches"] is None


async def test_the_queue_list_never_carries_the_text(client, db):
    await _rider(db, "ocr-queue@x.com", verification_ocr_text=OCR)
    # The live queue's call (limit 500, no user_id) and include_ocr without a
    # user_id: no row carries the ID text.
    for params in ({"limit": 500}, {"limit": 500, "include_ocr": "true"}):
        r = await client.get("/admin/verifications", params=params, headers=_panel())
        assert r.status_code == 200, r.text
        assert r.json(), "the rider must be in the list"
        for row in r.json():
            assert "verification_ocr_text" not in row and "ocr_name_matches" not in row
    # A user_id alone (without include_ocr) narrows the list but adds nothing.
    rider = await _rider(db, "ocr-noflag@x.com", verification_ocr_text=OCR)
    r = await client.get("/admin/verifications", params={"user_id": rider.id}, headers=_panel())
    assert [row["user_id"] for row in r.json()] == [rider.id]
    assert "verification_ocr_text" not in r.json()[0]


async def test_the_text_is_panel_only(client, db):
    rider = await _rider(db, "ocr-auth@x.com", verification_ocr_text=OCR)
    r = await client.get("/admin/verifications",
                         params={"user_id": rider.id, "include_ocr": "true"}, headers=_make_auth_headers())
    assert r.status_code in (401, 403)
    assert "CASTRO" not in r.text


async def test_the_text_is_never_logged(client, db, caplog):
    rider = await _rider(db, "ocr-log@x.com", verification_ocr_text=OCR)
    with caplog.at_level(logging.DEBUG):
        r = await client.get("/admin/verifications",
                             params={"user_id": rider.id, "include_ocr": "true"}, headers=_panel())
    assert r.status_code == 200
    assert "CASTRO" not in caplog.text and "SAMPLE ST" not in caplog.text


def test_the_page_asks_for_one_person_and_never_logs_the_text():
    src = (ASSETS / "verification-Cruise2026.js").read_text(encoding="utf-8")
    assert 'query:{user_id:req.userId,include_ocr:"true"}' in src
    # The warning on failure carries only the error, never the text.
    assert 'console.warn("[Verification] ID text not loaded",vqMsg(x))' in src
    assert "console.log(" not in src and "console.warn(ocr" not in src


def test_the_page_keeps_the_drawn_review_tools():
    src = (ASSETS / "verification-Cruise2026.js").read_text(encoding="utf-8")
    # Keyboard: never while typing in a field or with a dialog open.
    assert "/^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName" in src
    assert ".up-modal-bg,[role=\"dialog\"],[aria-modal=\"true\"]" in src
    for key in ('k==="a"', 'k==="r"', 'k==="s"', 'k==="j"', 'k==="k"', 'k==="l"', 'k==="/"'):
        assert key in src, key
    # Viewer: ID and selfie side by side, zoom, rotate, loupe, full screen.
    for bit in ('"Lado a lado"', "VQ_Z=[", "rotate(${v.r}deg)", "vq-loupe", "requestFullscreen"):
        assert bit in src, bit
    # "Aprobar sin ID" for a queued rider = the same marked PATCH + the mirror.
    assert "vqApproveQueuedWithoutId(req)" in src
    assert 'ge(`/admin/verifications/${req.userId}`,{action:"approve",reason:"",without_id:!0})' in src
