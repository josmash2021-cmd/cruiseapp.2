"""Identity verification on the website (owner 2026-12-22: "todos los que
quieran hacer rides pida verificación en la web también como en la app")."""

import base64
import types

import pytest

from routers import auth as auth_router
from routers import web_verification as wv
from utils.security import _create_token

pytestmark = pytest.mark.asyncio

# A real 1×1 PNG: the shared handler checks the bytes are an image.
_PNG = base64.b64encode(base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=="
)).decode()


def _auth(user):
    return {"Authorization": "Bearer " + _create_token(user.id, role=user.role)}


@pytest.fixture
def stored(monkeypatch):
    """Fake photo storage; the review task never runs by itself in a test."""
    saved = []

    def _upload(data, path, content_type):
        saved.append(path)
        return f"https://storage.test/{path}"

    fake = types.SimpleNamespace(
        upload_to_firebase_storage=_upload,
        sync_verification=lambda *a, **k: None,
        sync_verification_doc_url=lambda *a, **k: None,
        sync_client=lambda *a, **k: None,
        update_field=lambda *a, **k: None,
        write_approval=lambda *a, **k: None,
    )
    monkeypatch.setattr(auth_router, "firestore_sync", fake)
    monkeypatch.setattr(auth_router, "_safe_create_task", lambda coro, **k: coro.close())
    return saved


async def _unverified(db, rider, rides=2):
    """Not verified, with the two free rides already used (the check is
    asked from the third ride on, services/rider_free_rides.py)."""
    from models.database import Trip
    rider.is_verified = False
    rider.verification_status = "none"
    for _ in range(rides):
        db.add(Trip(rider_id=rider.id, status="completed",
                    pickup_address="A", dropoff_address="B",
                    pickup_lat=26.1, pickup_lng=-80.2,
                    dropoff_lat=26.2, dropoff_lng=-80.3))
    await db.commit()


async def test_a_verified_rider_is_not_asked(client, test_rider):
    rider, _ = test_rider
    r = await client.get("/auth/web/verification", headers=_auth(rider))
    assert r.status_code == 200, r.text
    assert r.json()["needs_verification"] is False


async def test_an_unverified_rider_is_asked(client, db, test_rider):
    rider, _ = test_rider
    await _unverified(db, rider)
    r = await client.get("/auth/web/verification", headers=_auth(rider))
    assert r.json() == {
        "needs_verification": True, "free_rides_left": 0,
        "verification_status": "none",
        "verification_reason": None, "is_verified": False,
    }


async def test_the_first_two_rides_need_no_check(client, db, test_rider):
    # Owner 2026-12-24: register and ride without verifying; from the third
    # ride on the check is asked. A cancelled ride does not count.
    from models.database import Trip
    rider, _ = test_rider
    await _unverified(db, rider, rides=0)
    r = await client.get("/auth/web/verification", headers=_auth(rider))
    assert r.json()["needs_verification"] is False
    assert r.json()["free_rides_left"] == 2
    for status, left, need in (("cancelled", 2, False), ("scheduled", 1, False), ("completed", 0, True)):
        db.add(Trip(rider_id=rider.id, status=status,
                    pickup_address="A", dropoff_address="B",
                    pickup_lat=26.1, pickup_lng=-80.2,
                    dropoff_lat=26.2, dropoff_lng=-80.3))
        await db.commit()
        got = (await client.get("/auth/web/verification", headers=_auth(rider))).json()
        assert (got["free_rides_left"], got["needs_verification"]) == (left, need), status


async def test_the_app_and_the_website_share_the_rule():
    # POST /trips (the app) and /bookings/web/create (the website) both ask
    # services/rider_free_rides.must_verify; the app's home reads the same
    # answer from /auth/dashboard.
    from pathlib import Path
    root = Path(__file__).resolve().parents[1] / "routers"
    for name in ("trips.py", "payments.py", "auth.py", "web_verification.py"):
        assert "must_verify(db," in (root / name).read_text(encoding="utf-8"), name


async def test_the_review_accounts_are_never_asked(client, db, test_rider, monkeypatch):
    # Rule #40: Apple's review account enters the website too.
    rider, _ = test_rider
    await _unverified(db, rider)
    monkeypatch.setenv("TEST_MODE_RIDER_IDS", f"51, {rider.id}")
    r = await client.get("/auth/web/verification", headers=_auth(rider))
    assert r.json()["needs_verification"] is False


async def test_only_a_signed_in_rider_gets_in(client, test_rider, test_driver):
    assert (await client.get("/auth/web/verification")).status_code == 401
    bad = await client.get("/auth/web/verification", headers={"Authorization": "Bearer nope"})
    assert bad.status_code == 401
    driver, _ = test_driver
    assert (await client.get("/auth/web/verification", headers=_auth(driver))).status_code == 403


async def test_the_photos_leave_the_rider_in_review(client, db, test_rider, stored):
    rider, _ = test_rider
    await _unverified(db, rider)
    r = await client.post("/auth/web/verification", headers=_auth(rider), json={
        "id_document_type": "license", "license_front": _PNG,
        "license_back": _PNG, "selfie_photo": _PNG,
    })
    assert r.status_code == 200, r.text
    assert r.json()["verification_status"] == "pending"
    assert r.json()["needs_verification"] is True
    await db.refresh(rider)
    assert rider.verification_status == "pending" and rider.is_verified is False
    kinds = sorted(p.split("_")[2] for p in (s.rsplit("/", 1)[1] for s in stored))
    assert kinds == ["license", "license", "selfie"], stored


async def test_an_id_card_needs_its_photo_and_a_selfie(client, db, test_rider, stored):
    rider, _ = test_rider
    await _unverified(db, rider)
    ok = await client.post("/auth/web/verification", headers=_auth(rider), json={
        "id_document_type": "passport", "id_photo": _PNG, "selfie_photo": _PNG,
    })
    assert ok.status_code == 200, ok.text
    for body in (
        {"id_document_type": "passport", "id_photo": _PNG},                      # no selfie
        {"id_document_type": "id_card", "selfie_photo": _PNG},                    # no ID
        {"id_document_type": "license", "license_front": _PNG, "selfie_photo": _PNG},  # no back
        {"id_document_type": "visa", "id_photo": _PNG, "selfie_photo": _PNG},     # unknown document
        {"id_document_type": "passport", "id_photo": 7, "selfie_photo": _PNG},    # not a photo
    ):
        r = await client.post("/auth/web/verification", headers=_auth(rider), json=body)
        assert r.status_code == 422, (body.keys(), r.text)


async def test_nothing_but_the_riders_id_goes_through_this_door(client, db, test_rider, stored):
    # A driver's documents or an SSN belong to the app's signed endpoint.
    rider, _ = test_rider
    await _unverified(db, rider)
    r = await client.post("/auth/web/verification", headers=_auth(rider), json={
        "id_document_type": "passport", "id_photo": _PNG, "selfie_photo": _PNG,
        "ssn": "123-45-6789",
    })
    assert r.status_code == 422 and "ssn" in r.text
    assert stored == []


async def test_a_verified_rider_sending_photos_changes_nothing(client, db, test_rider, stored):
    rider, _ = test_rider
    r = await client.post("/auth/web/verification", headers=_auth(rider), json={
        "id_document_type": "passport", "id_photo": _PNG, "selfie_photo": _PNG,
    })
    assert r.status_code == 200 and r.json()["needs_verification"] is False
    await db.refresh(rider)
    assert rider.is_verified is True and rider.verification_status == "approved"
    assert stored == []


async def test_the_web_booking_refuses_an_unverified_rider():
    # The page asks first; the server is what cannot be skipped. A refusal
    # there gives the page's card hold back (web_create_booking's except).
    from pathlib import Path
    src = (Path(__file__).resolve().parents[1] / "routers" / "payments.py").read_text(encoding="utf-8")
    impl = src[src.index("async def _web_create_booking_impl"):]
    gate = impl.index('raise HTTPException(403, "verification_required")')
    assert "must_verify(db, rider_user)" in impl[gate - 300:gate]
    assert gate < impl.index("if not rider_id and WEB_SYSTEM_USER_ID"), "checked as soon as the rider is known"
    wrapper = src[src.index("async def web_create_booking("):src.index("async def _web_create_booking_impl")]
    assert "_release_web_hold_safely(db, body.get(\"payment_intent_id\"), cents)" in wrapper


async def test_needs_verification_is_the_same_rule_everywhere():
    user = types.SimpleNamespace(id=9, is_verified=False)
    assert wv.needs_verification(user) is True
    user.is_verified = True
    assert wv.needs_verification(user) is False
