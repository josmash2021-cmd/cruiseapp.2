"""Owner 2026-12-12: "si cambio una info del perfil desde el dispatcher no se
cambia en la app live". The panel saved the change and mirrored it to
Firestore, but never told the app — it showed the old name until a cold
start. Now every panel edit of something the app shows sends
`profile_updated` to that person's socket room."""
import pytest

from routers import admin as admin_router
from tests.conftest import _make_auth_headers


def _headers():
    return _make_auth_headers("test-dispatch-key")


@pytest.fixture
def sent(monkeypatch):
    calls = []

    async def fake_notify(user_id, event, data):
        calls.append((user_id, event, data))

    monkeypatch.setattr(admin_router, "notify_user", fake_notify)
    return calls


@pytest.mark.asyncio
async def test_name_change_reaches_the_app(client, test_rider, sent):
    rider, _ = test_rider
    resp = await client.patch(f"/admin/users/{rider.id}", headers=_headers(),
                              json={"first_name": "Mariana", "phone": "+13055550123"})
    assert resp.status_code == 200, resp.text
    profile = [c for c in sent if c[1] == "profile_updated"]
    assert profile == [(rider.id, "profile_updated",
                        {"fields": ["first_name", "phone"]})]


@pytest.mark.asyncio
async def test_password_only_sends_nothing(client, test_rider, sent):
    """Nothing the app shows changed: no refresh."""
    rider, _ = test_rider
    resp = await client.patch(f"/admin/users/{rider.id}", headers=_headers(),
                              json={"password": "Plain1Password",
                                    "confirm_password_change": True})
    assert resp.status_code == 200, resp.text
    assert not [c for c in sent if c[1] == "profile_updated"]


@pytest.mark.asyncio
async def test_a_failing_socket_never_fails_the_edit(client, test_driver, monkeypatch):
    driver, _ = test_driver

    async def boom(*_a, **_k):
        raise RuntimeError("socket down")

    monkeypatch.setattr(admin_router, "notify_user", boom)
    resp = await client.patch(f"/admin/users/{driver.id}", headers=_headers(),
                              json={"last_name": "Martinez"})
    assert resp.status_code == 200, resp.text


def test_the_panel_photo_change_tells_the_app_too():
    import inspect
    src = inspect.getsource(admin_router.admin_set_user_photo)
    assert '_tell_app_profile_changed(user_id, ["photo_url"])' in src
