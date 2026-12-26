"""The panel's side of a driver's report about a rider (owner 2026-12-26,
drawing "2 · PANEL · Aviso de un reporte de 1–2 estrellas").

A report is a NUMBER in the panel — the pulse's count for the menu and the
bell — and cards on the person's page; never a notice window. Reviewing one
writes who and when into the report's own row and takes it off the count.
The rider never sees any of it and the words are never logged.
"""
import json
import pytest
from sqlalchemy import select

from models.database import AppConfig, Trip, User
from services import driver_reports
from tests.conftest import _make_auth_headers
from tests.test_dispatch_trip_booking import _dispatch_headers

pytestmark = pytest.mark.asyncio

WORDS = "Fumó dentro del carro y no quiso apagarlo."


@pytest.fixture(autouse=True)
def _fresh_count():
    # The count is remembered a few seconds per process; each test has its
    # own database.
    driver_reports.invalidate()
    yield
    driver_reports.invalidate()


def _auth(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


async def _trip(db, rider_id, driver_id, **kw):
    base = dict(
        rider_id=rider_id, driver_id=driver_id, status="completed",
        pickup_address="1 Main St", dropoff_address="2 Oak Ave",
        pickup_lat=33.5, pickup_lng=-86.8, dropoff_lat=33.55, dropoff_lng=-86.85,
        fare=20.0, vehicle_type="sedan",
    )
    base.update(kw)
    t = Trip(**base)
    db.add(t)
    await db.commit()
    await db.refresh(t)
    return t


async def _report(client, trip_id, token, stars=2, text=WORDS):
    r = await client.post(f"/trips/{trip_id}/driver-report",
                          json={"stars": stars, "text": text}, headers=_auth(token))
    assert r.status_code == 200, r.text


async def _pulse(client):
    r = await client.get("/admin/panel/pulse", headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    return r.json()


async def _list(client, status=None):
    params = {"status": status} if status else None
    r = await client.get("/admin/driver-reports", headers=_dispatch_headers(), params=params)
    assert r.status_code == 200, r.text
    return r.json()


async def _review(client, trip_id):
    return await client.post(f"/admin/driver-reports/{trip_id}/review", headers=_dispatch_headers())


async def _shared_account(db):
    shared = User(first_name="Web", last_name="Booking", email="web@cruiseinride.com",
                  phone="+10000000000", password_hash="x", role="rider", status="active")
    db.add(shared)
    await db.commit()
    await db.refresh(shared)
    return shared


async def test_the_panel_only(client, db, test_rider, test_driver):
    rider, rider_token = test_rider
    driver, driver_token = test_driver
    t = await _trip(db, rider.id, driver.id)
    await _report(client, t.id, driver_token)

    for headers in (_make_auth_headers(), _auth(rider_token), _auth(driver_token)):
        assert (await client.get("/admin/driver-reports", headers=headers)).status_code in (401, 403)
        r = await client.post(f"/admin/driver-reports/{t.id}/review", headers=headers)
        assert r.status_code in (401, 403)
    # Nobody but the panel reviewed it.
    assert (await _list(client))["open"] == 1


async def test_the_list_names_who_and_which_trip(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    t = await _trip(db, rider.id, driver.id)
    await _report(client, t.id, token)

    body = await _list(client)
    assert body["open"] == 1 and len(body["reports"]) == 1
    rep = body["reports"][0]
    assert rep["trip_id"] == t.id and rep["stars"] == 2 and rep["text"] == WORDS
    assert rep["driver"] == {"id": driver.id, "name": "Test D."}
    assert rep["passenger"] == {"id": rider.id, "name": "Test R.", "own_account": True}
    assert rep["on"] == {"user_id": rider.id, "role": "rider"}
    assert rep["reviewed"] is None and rep["at"]

    assert (await client.get("/admin/driver-reports", headers=_dispatch_headers(),
                             params={"status": "zzz"})).status_code == 422


async def test_review_writes_who_and_when_and_is_idempotent(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    t = await _trip(db, rider.id, driver.id)
    await _report(client, t.id, token)

    first = await _review(client, t.id)
    assert first.status_code == 200, first.text
    body = first.json()
    assert body["ok"] is True and body["already"] is False
    assert body["open"] == {"n": 0, "first": None}
    stamp = body["report"]["reviewed"]
    assert stamp["by"] and stamp["at"]
    assert body["report"]["text"] == WORDS

    # In the report's own row, with everything it had.
    stored = json.loads((await db.execute(
        select(AppConfig.value).where(AppConfig.key == f"driver_trip_report:{t.id}")
    )).scalar_one())
    assert stored["reviewed"] == stamp
    assert stored["text"] == WORDS and stored["stars"] == 2
    assert stored["driver_id"] == driver.id and stored["note_on_user_id"] == rider.id

    # A second time: the same answer, the first reviewer and time stay.
    again = await _review(client, t.id)
    assert again.status_code == 200
    assert again.json()["already"] is True
    assert again.json()["report"]["reviewed"] == stamp

    # Open by default; "all" keeps the reviewed one listed.
    assert await _list(client) == {"reports": [], "open": 0}
    everything = await _list(client, "all")
    assert everything["open"] == 0
    assert [r["trip_id"] for r in everything["reports"]] == [t.id]
    assert everything["reports"][0]["reviewed"] == stamp

    # The driver still cannot report the trip a second time.
    r = await client.post(f"/trips/{t.id}/driver-report", json={"text": "otra"}, headers=_auth(token))
    assert r.status_code == 409 and r.json()["detail"] == "already_reported"


async def test_review_of_a_trip_without_a_report_is_404(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, _ = test_driver
    t = await _trip(db, rider.id, driver.id)
    assert (await _review(client, t.id)).status_code == 404
    assert (await _review(client, 987654)).status_code == 404


async def test_the_pulse_count_goes_up_with_a_report_and_down_on_review(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    assert (await _pulse(client))["driver_reports"] == {"n": 0, "first": None}

    t1 = await _trip(db, rider.id, driver.id)
    await _report(client, t1.id, token, stars=2)
    p = await _pulse(client)
    assert p["driver_reports"]["n"] == 1
    first = p["driver_reports"]["first"]
    assert first["trip_id"] == t1.id and first["stars"] == 2
    assert first["driver"]["name"] == "Test D." and first["passenger"]["name"] == "Test R."
    assert first["on"] == {"user_id": rider.id, "role": "rider"}

    t2 = await _trip(db, rider.id, driver.id)
    await _report(client, t2.id, token, stars=1, text="Otra cosa distinta.")
    p = await _pulse(client)
    assert p["driver_reports"]["n"] == 2
    # The one that has waited longest is the one the bell opens.
    assert p["driver_reports"]["first"]["trip_id"] == t1.id

    assert (await _review(client, t1.id)).status_code == 200
    p = await _pulse(client)
    assert p["driver_reports"]["n"] == 1
    assert p["driver_reports"]["first"]["trip_id"] == t2.id

    assert (await _review(client, t2.id)).status_code == 200
    assert (await _pulse(client))["driver_reports"] == {"n": 0, "first": None}


async def test_the_pulse_never_carries_the_words(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    t = await _trip(db, rider.id, driver.id)
    await _report(client, t.id, token, text="palabra-secreta-123 en el carro")

    r = await client.get("/admin/panel/pulse", headers=_dispatch_headers())
    assert "palabra-secreta-123" not in r.text
    assert "text" not in r.json()["driver_reports"]["first"]


async def test_a_report_is_a_number_not_a_notice(client, db, test_rider, test_driver):
    """Rule #89: only support and trips without a driver interrupt. A report
    changes none of the counts that raise a window, a sound or a push."""
    from services import panel_push

    rider, _ = test_rider
    driver, token = test_driver
    before = await _pulse(client)
    t = await _trip(db, rider.id, driver.id)
    await _report(client, t.id, token)
    after = await _pulse(client)

    for key in ("support", "unassigned", "vip_approval"):
        assert after[key] == before[key], key
    # The phone pushes decide on the same snapshot: nothing to send.
    state: dict = {}
    assert panel_push.decide(state, before, 0.0) == []       # the baseline tick
    assert panel_push.decide(state, after, 600.0) == []


async def test_the_count_is_one_query_remembered_a_few_seconds(client, db, test_rider, test_driver, monkeypatch):
    """Every operator's panel asks the pulse every 10 s: the reports are
    counted once per process for a few seconds, not once per poll."""
    rider, _ = test_rider
    driver, token = test_driver
    t = await _trip(db, rider.id, driver.id)
    await _report(client, t.id, token)

    calls = []
    real = driver_reports._load

    async def counting(session, only_open):
        calls.append(only_open)
        return await real(session, only_open)

    monkeypatch.setattr(driver_reports, "_load", counting)
    for _ in range(4):
        assert (await _pulse(client))["driver_reports"]["n"] == 1
    assert calls == [True]            # one query, and only the open rows

    # Past the few seconds it counts again.
    monkeypatch.setattr(driver_reports, "_cache",
                        {"at": driver_reports._cache["at"] - 60, "value": driver_reports._cache["value"]})
    assert (await _pulse(client))["driver_reports"]["n"] == 1
    assert calls == [True, True]


async def test_the_open_query_leaves_reviewed_rows_in_the_database(db, client, test_rider, test_driver):
    """The count's query brings back only rows nobody reviewed — however
    many reviewed ones pile up — and words that look like the marker do not
    hide an open report."""
    rider, _ = test_rider
    driver, token = test_driver
    tricky = 'dijo "reviewed": {"by": "yo"} y se bajó'
    t1 = await _trip(db, rider.id, driver.id)
    t2 = await _trip(db, rider.id, driver.id)
    await _report(client, t1.id, token, text=tricky)
    await _report(client, t2.id, token)
    assert (await _review(client, t2.id)).status_code == 200

    q = select(AppConfig.key).where(
        AppConfig.key.like(driver_reports._LIKE, escape="\\"),
        AppConfig.value.notlike(driver_reports._REVIEWED_MARK))
    assert (await db.execute(q)).scalars().all() == [f"driver_trip_report:{t1.id}"]
    listed = await _list(client)
    assert [r["trip_id"] for r in listed["reports"]] == [t1.id]
    assert listed["reports"][0]["text"] == tricky

    # Another per-trip row whose key only differs where LIKE's "_" would
    # match anything is not a report.
    db.add(AppConfig(key=f"driverXtripXreport:{t1.id}", value=json.dumps({"trip_id": t1.id})))
    await db.commit()
    driver_reports.invalidate()
    assert (await _list(client, "all"))["open"] == 1
    assert len((await _list(client, "all"))["reports"]) == 2


async def test_the_riders_page_shows_its_reports_open_first(client, db, test_rider, test_driver):
    rider, _ = test_rider
    driver, token = test_driver
    t1 = await _trip(db, rider.id, driver.id)
    t2 = await _trip(db, rider.id, driver.id)
    t3 = await _trip(db, rider.id, driver.id)
    for t, words in ((t1, "uno"), (t2, "dos"), (t3, "tres")):
        await _report(client, t.id, token, text=words)
    assert (await _review(client, t1.id)).status_code == 200

    page = await client.get(f"/admin/users/{rider.id}/profile", headers=_dispatch_headers())
    assert page.status_code == 200, page.text
    reports = page.json()["driver_reports"]
    # Open ones oldest first, then the reviewed.
    assert [r["trip_id"] for r in reports] == [t2.id, t3.id, t1.id]
    assert [bool(r["reviewed"]) for r in reports] == [False, False, True]
    assert reports[0]["text"] == "dos" and reports[0]["driver"]["name"] == "Test D."

    # Nothing of it on the driver's own page: these sit with the rider.
    dpage = await client.get(f"/admin/users/{driver.id}/profile", headers=_dispatch_headers())
    assert dpage.json()["driver_reports"] == []


async def test_a_shared_account_report_shows_on_the_drivers_page(client, db, test_driver):
    """A website booking rides on the shared web@ account: the report sits
    on the DRIVER's page, labelled with the passenger as the booking named
    them, and counts like any other."""
    driver, token = test_driver
    shared = await _shared_account(db)
    t = await _trip(db, shared.id, driver.id, guest_first_name="Maria", guest_last_name="Gomez")
    await _report(client, t.id, token)

    dpage = await client.get(f"/admin/users/{driver.id}/profile", headers=_dispatch_headers())
    reports = dpage.json()["driver_reports"]
    assert len(reports) == 1
    rep = reports[0]
    assert rep["trip_id"] == t.id and rep["text"] == WORDS
    assert rep["on"] == {"user_id": driver.id, "role": "driver"}
    assert rep["passenger"] == {"id": None, "name": "Maria Gomez", "own_account": False}

    # Not on the shared account's page.
    spage = await client.get(f"/admin/users/{shared.id}/profile", headers=_dispatch_headers())
    assert spage.json()["driver_reports"] == []

    p = await _pulse(client)
    assert p["driver_reports"]["n"] == 1
    assert p["driver_reports"]["first"]["on"] == {"user_id": driver.id, "role": "driver"}
    assert (await _review(client, t.id)).status_code == 200
    assert (await _pulse(client))["driver_reports"]["n"] == 0
    assert (await client.get(f"/admin/users/{driver.id}/profile",
                             headers=_dispatch_headers())).json()["driver_reports"][0]["reviewed"]


async def test_the_rider_never_sees_a_report(client, db, test_rider, test_driver):
    """No app endpoint returns it: the rider's own trip, receipt, profile
    and ratings carry neither the words nor that a report exists."""
    rider, rider_token = test_rider
    driver, token = test_driver
    t = await _trip(db, rider.id, driver.id)
    secret = "palabra-secreta-456"
    await _report(client, t.id, token, text=secret)
    assert (await client.post(f"/trips/{t.id}/driver-rating", json={"stars": 2},
                              headers=_auth(token))).status_code == 200

    for path in (f"/trips/{t.id}", f"/trips/{t.id}/fare-breakdown", f"/trips/{t.id}/driver-profile",
                 "/auth/me", "/auth/dashboard", f"/users/{rider.id}/ratings", "/trips/history",
                 f"/admin/users/{rider.id}/profile", f"/admin/users/{rider.id}/notes",
                 "/admin/driver-reports", "/admin/panel/pulse"):
        r = await client.get(path, headers=_auth(rider_token))
        assert secret not in r.text, path
        assert "driver_trip_report" not in r.text and "driver_reports" not in r.text, path
        if path.startswith("/admin/"):
            assert r.status_code in (401, 403), path


async def test_the_words_are_not_logged_on_list_or_review(client, db, test_rider, test_driver, caplog):
    rider, _ = test_rider
    driver, token = test_driver
    t = await _trip(db, rider.id, driver.id)
    secret = "palabra-secreta-789"
    await _report(client, t.id, token, text=secret)

    from utils import security
    with caplog.at_level("INFO"):
        await _list(client, "all")
        await _pulse(client)
        await client.get(f"/admin/users/{rider.id}/profile", headers=_dispatch_headers())
        assert (await _review(client, t.id)).status_code == 200
    assert secret not in caplog.text

    # The audit line says who and which trip — never what was written.
    lines = [e for e in security._audit_chain if e["event"] == "ADMIN_DRIVER_REPORT_REVIEWED"]
    assert lines and f"trip_id={t.id}" in lines[-1]["details"]
    assert f"driver_id={driver.id}" in lines[-1]["details"]
    assert secret not in json.dumps(lines)

    # Reviewing it again adds no second audit line.
    n = len(lines)
    assert (await _review(client, t.id)).status_code == 200
    assert len([e for e in security._audit_chain if e["event"] == "ADMIN_DRIVER_REPORT_REVIEWED"]) == n


async def test_a_broken_row_is_skipped_and_its_value_is_not_logged(client, db, test_rider, test_driver, caplog):
    rider, _ = test_rider
    driver, token = test_driver
    t = await _trip(db, rider.id, driver.id)
    await _report(client, t.id, token)
    db.add(AppConfig(key="driver_trip_report:555555", value="{no es json palabra-rota-1"))
    await db.commit()
    driver_reports.invalidate()

    with caplog.at_level("WARNING"):
        assert (await _pulse(client))["driver_reports"]["n"] == 1
        assert (await _list(client, "all"))["open"] == 1
    assert "palabra-rota-1" not in caplog.text
    assert "driver_trip_report:555555" in caplog.text


async def test_routes_are_registered_once():
    from pathlib import Path
    root = Path(__file__).resolve().parents[1]
    main = (root / "main.py").read_text(encoding="utf-8")
    assert main.count("app.include_router(admin_driver_reports_router)") == 1
    for needle in ('"/admin/driver-reports"', '"/admin/driver-reports/{trip_id}/review"',
                   '"/trips/{trip_id}/driver-rating"'):
        hits = [p.name for p in (root / "routers").glob("*.py") if needle in p.read_text(encoding="utf-8")]
        assert len(hits) == 1, (needle, hits)
    # The panel does not poll the list: it is not a read-poll path.
    assert '"/admin/driver-reports"' not in main
