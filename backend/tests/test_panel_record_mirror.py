"""Every account has its panel record (2026-12-10, owner: "en el servidor a
veces hay pero en el dispatch no aparecen").

Ten riders from September-October existed in Postgres with no Firestore
clients/sql_N: the signup mirror is best-effort (a Firestore hiccup is logged
and never retried), and the app's Google / Apple sign-in never wrote one. The
panel opened them as "solo existe en el servidor" and would not edit them.
"""
from types import SimpleNamespace

import pytest
from httpx import AsyncClient

from models.database import User
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio


def _acct(uid, role="rider"):
    return SimpleNamespace(id=uid, role=role)


@pytest.mark.filterwarnings("ignore::pytest.PytestWarning")
def test_only_accounts_without_their_record_are_missing():
    from services.web_account_mirror import missing_records
    have = {"clients": {"sql_1", "sql_3"}, "drivers": {"sql_2"}}
    users = [_acct(1), _acct(2, "driver"), _acct(3, "driver"), _acct(4), _acct(5, "driver")]
    # 3 is a driver whose only record is the old rider one: the panel's
    # driver pages read drivers/, so he still needs his.
    assert [u.id for u in missing_records(users, have)] == [3, 4, 5]


async def test_the_healer_writes_only_missing_records(db, monkeypatch):
    from services import web_account_mirror as wam
    mine = []
    for first, role, status, src, email in (
        ("Has", "rider", "active", "app", "has@x.com"),
        ("Lost", "rider", "active", None, "lost@x.com"),
        ("LostDriver", "driver", "active", "app", "lostd@x.com"),
        ("Gone", "rider", "deleted", "app", "gone@x.com"),
        ("Web", "rider", "active", "system", "web@cruiseinride.com"),
    ):
        u = User(first_name=first, last_name="T", email=email, password_hash="h",
                 role=role, status=status, registration_source=src)
        db.add(u)
        mine.append(u)
    await db.commit()
    for u in mine:
        await db.refresh(u)
    has, lost, lost_driver, gone, web = mine
    everyone_else = {f"sql_{i}" for i in range(1, 100000)} - {f"sql_{u.id}" for u in mine}
    have = {"clients": everyone_else | {f"sql_{has.id}"}, "drivers": set(everyone_else)}
    monkeypatch.setattr(wam, "_record_ids", lambda: have)
    written = []
    monkeypatch.setattr(wam, "mirror_account", lambda u: written.append(u.id))

    healed = await wam.heal_missing_records()

    assert sorted(healed) == sorted([lost.id, lost_driver.id])
    assert sorted(written) == sorted([lost.id, lost_driver.id]), \
        "never rewrite a record the panel holds, a deleted account, or the website's booking account"


async def test_no_firestore_writes_nothing(db, monkeypatch):
    from services import web_account_mirror as wam
    monkeypatch.setattr(wam, "_record_ids", lambda: None)
    monkeypatch.setattr(wam, "mirror_account", lambda u: (_ for _ in ()).throw(AssertionError("wrote")))
    assert await wam.heal_missing_records() == []


async def test_app_google_signup_writes_the_panel_record(client: AsyncClient, db, monkeypatch):
    from google.oauth2 import id_token as google_id_token
    from services import web_account_mirror as wam

    email = "panel-record-social@test.com"
    monkeypatch.setenv("GOOGLE_CLIENT_IDS", "")
    monkeypatch.setenv("GOOGLE_CLIENT_ID", "")
    monkeypatch.setattr(google_id_token, "verify_oauth2_token",
                        lambda token, request: {"email": email, "given_name": "Ana", "family_name": "P"})
    written = []
    monkeypatch.setattr(wam, "mirror_account", lambda u: written.append(u.id))
    payload = {"provider": "google", "id_token": "valid", "role": "rider"}

    r = await client.post("/auth/social", json=payload, headers=_make_auth_headers())
    assert r.status_code == 200, r.text
    uid = r.json()["user"]["id"]
    assert written == [uid], "a new account gets its panel record at once"

    again = await client.post("/auth/social", json=payload, headers=_make_auth_headers())
    assert again.status_code == 200, again.text
    assert written == [uid], "a plain login does not rewrite the record"
