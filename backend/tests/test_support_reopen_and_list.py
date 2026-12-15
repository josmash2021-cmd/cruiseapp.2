"""Reopen from the panel, the person's conversation list, and the fixed
texts (owner 2026-12-14, drawing https://claude.ai/artifact/WScY7v9wH9VSBf8uEviVkE).

- Only the panel reopens a closed chat: the SAME chat comes back, the robot
  stays quiet (a person reopened it), a system line says so in the person's
  language and a push of type support_reopened carries the chat_id.
- The app lists every conversation, open and closed, with its topic.
- A closed chat is read-only for the person.
"""
from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import select

import routers.support as support
from models.database import AppConfig, SupportChat, SupportMessage, User
from services import support_meta
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio
NOW = datetime.now(timezone.utc)


def _panel():
    return _make_auth_headers("test-dispatch-key")


def _app(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


@pytest.fixture
def pushes(monkeypatch):
    sent = []

    async def _fake(token=None, title="", body="", data=None, **kw):
        sent.append({"token": token, "title": title, "body": body, "data": data or {}})
    monkeypatch.setattr(support, "_send_fcm_push_async", _fake)
    return sent


async def _chat(db, user, *, status="closed", phase="agent_active", locale="es", msgs=(), agent="Sofia"):
    chat = SupportChat(user_id=user.id, status=status, bot_phase=phase, subject="Soporte general",
                       locale=locale, agent_name=agent, updated_at=NOW - timedelta(days=2),
                       created_at=NOW - timedelta(days=2))
    db.add(chat)
    await db.commit()
    await db.refresh(chat)
    for i, (role, text) in enumerate(msgs):
        db.add(SupportMessage(chat_id=chat.id, sender_id=user.id if role in ("rider", "driver") else None,
                              sender_role=role, message=text,
                              created_at=NOW - timedelta(days=2) + timedelta(minutes=i)))
    await db.commit()
    return chat


# ── Reopen ──────────────────────────────────────────────────────────────

async def test_only_the_panel_reopens(client, db, test_rider):
    rider, token = test_rider
    chat = await _chat(db, rider)
    r = await client.post(f"/admin/support/chats/{chat.id}/reopen", headers=_app(token))
    assert r.status_code in (401, 403)
    # And the app has no reopen of its own: writing to a closed chat is refused.
    r = await client.post(f"/support/chats/{chat.id}/messages", headers=_app(token),
                          json={"message": "hola otra vez"})
    assert r.status_code == 409 and r.json()["detail"] == "chat_closed"


async def test_reopen_brings_the_same_chat_back_with_a_push(client, db, test_rider, pushes):
    rider, _ = test_rider
    rider.fcm_token = "tok-rider"
    rider.locale = "es"
    await db.commit()
    chat = await _chat(db, rider, msgs=[("rider", "me cobraron $5 de cancelación"),
                                        ("bot", "Ya pedí que te devuelvan los $5.")])
    await support_meta.mark_closed(db, chat.id, "robot")

    r = await client.post(f"/admin/support/chats/{chat.id}/reopen", headers=_panel())
    assert r.status_code == 200, r.text
    assert r.json()["chat_id"] == chat.id

    await db.refresh(chat)
    assert chat.status == "open"
    assert chat.bot_phase == "dispatch_takeover", "a person reopened it: the robot stays quiet"
    rows = (await db.execute(select(SupportMessage).where(SupportMessage.chat_id == chat.id)
                             .order_by(SupportMessage.id))).scalars().all()
    assert [m.message for m in rows][:2] == ["me cobraron $5 de cancelación", "Ya pedí que te devuelvan los $5."]
    assert rows[-1].sender_role == "system" and rows[-1].message == "Soporte reabrió tu conversación"
    assert pushes == [{"token": "tok-rider", "title": "Soporte Cruise",
                       "body": "Reabrimos tu conversación · Toca para verla",
                       "data": {"type": "support_reopened", "chat_id": str(chat.id)}}]
    for word in ("dispatch", "despacho", "operador", "admin"):
        assert word not in (pushes[0]["title"] + pushes[0]["body"] + rows[-1].message).lower()

    meta = (await support_meta.metas(db, [chat.id]))[chat.id]
    assert meta.get("reopened_at") and "closed_by" not in meta

    # Reopening an open chat is refused.
    r = await client.post(f"/admin/support/chats/{chat.id}/reopen", headers=_panel())
    assert r.status_code == 409


async def test_reopen_speaks_english_to_an_english_chat(client, db, test_rider, pushes):
    rider, _ = test_rider
    rider.fcm_token = "tok-en"
    await db.commit()
    chat = await _chat(db, rider, locale="en", msgs=[("rider", "they charged me twice")])
    r = await client.post(f"/admin/support/chats/{chat.id}/reopen", headers=_panel())
    assert r.status_code == 200, r.text
    last = (await db.execute(select(SupportMessage).where(SupportMessage.chat_id == chat.id)
                             .order_by(SupportMessage.id.desc()).limit(1))).scalar_one()
    assert last.message == "Support reopened your conversation"
    assert pushes[0]["body"] == "We reopened your conversation · Tap to see it"
    assert pushes[0]["data"] == {"type": "support_reopened", "chat_id": str(chat.id)}


async def test_the_robot_stays_quiet_after_a_reopen(client, db, test_rider, monkeypatch, pushes):
    """The person writes in the reopened chat: no robot reply is even started."""
    rider, token = test_rider
    chat = await _chat(db, rider, msgs=[("rider", "hola")])
    assert (await client.post(f"/admin/support/chats/{chat.id}/reopen", headers=_panel())).status_code == 200
    started = []

    async def _fake_reply(*a, **kw):
        started.append(a)
    monkeypatch.setattr(support, "_background_bot_reply", _fake_reply)
    r = await client.post(f"/support/chats/{chat.id}/messages", headers=_app(token),
                          json={"message": "gracias por reabrir"})
    assert r.status_code == 200, r.text
    assert started == []
    t = support._inactivity_tasks.pop(chat.id, None)
    if t is not None:
        t.cancel()


async def test_a_reopened_old_chat_is_not_closed_by_the_idle_rule(client, db, test_rider):
    """The 6 h idle rule used to close any chat whose last message was old —
    a chat reopened days later would vanish the moment the person opened
    support. The reopen time counts as life."""
    rider, token = test_rider
    chat = await _chat(db, rider, msgs=[("rider", "hola")])
    chat.last_user_message_at = NOW - timedelta(days=2)
    await db.commit()
    assert (await client.post(f"/admin/support/chats/{chat.id}/reopen", headers=_panel())).status_code == 200
    r = await client.post("/support/chats", headers=_app(token), json={"locale": "es"})
    assert r.status_code == 200, r.text
    assert r.json()["id"] == chat.id
    r = await client.get(f"/admin/users/{rider.id}/support-chat", headers=_panel())
    assert r.json() == {"chat_id": chat.id}


async def test_reopen_refuses_when_another_real_chat_is_open(client, db, test_rider):
    rider, _ = test_rider
    old = await _chat(db, rider, msgs=[("rider", "objeto olvidado")])
    live = await _chat(db, rider, status="open", msgs=[("rider", "otra cosa")])
    r = await client.post(f"/admin/support/chats/{old.id}/reopen", headers=_panel())
    assert r.status_code == 409 and f"#{live.id}" in r.json()["detail"]
    # A greeting-only open chat steps aside instead.
    live.status = "closed"
    await db.commit()
    greeting = await _chat(db, rider, status="open", msgs=[("bot", "Hola, ¿cómo te ayudo?")])
    r = await client.post(f"/admin/support/chats/{old.id}/reopen", headers=_panel())
    assert r.status_code == 200, r.text
    assert r.json()["closed_other"] == [greeting.id]
    await db.refresh(greeting)
    assert greeting.status == "closed"


async def test_take_the_chat_from_the_robot(client, db, test_rider, pushes):
    rider, _ = test_rider
    chat = await _chat(db, rider, status="open", msgs=[("rider", "hola")])
    chat.dispatch_persona = "Carlos"
    await db.commit()
    r = await client.post(f"/admin/support/chats/{chat.id}/take", headers=_panel())
    assert r.status_code == 200, r.text
    await db.refresh(chat)
    assert chat.bot_phase == "dispatch_takeover"
    assert chat.dispatch_persona == "Carlos", "the name from 'Escribes como' stays"
    last = (await db.execute(select(SupportMessage).where(SupportMessage.chat_id == chat.id)
                             .order_by(SupportMessage.id.desc()).limit(1))).scalar_one()
    assert last.sender_role == "system" and "se ha conectado" in last.message
    assert (await client.post(f"/admin/support/chats/{chat.id}/take",
                              headers=_make_auth_headers())).status_code in (401, 403)


async def test_every_support_push_carries_the_chat_id(db, test_rider, pushes):
    rider, _ = test_rider
    rider.fcm_token = "tok"
    await db.commit()
    chat = await _chat(db, rider, status="open")
    await support._push_support_message(db, chat)
    assert pushes[-1]["data"] == {"type": "support_message", "chat_id": str(chat.id)}


# ── The person's conversation list ──────────────────────────────────────

async def test_conversation_list_shape(client, db, test_rider):
    rider, token = test_rider
    rider.locale = "es"
    await db.commit()
    lost = await _chat(db, rider, msgs=[("rider", "olvidé mi celular en el carro"),
                                        ("dispatch", "Ya lo tiene el conductor")])
    await support_meta.mark_closed(db, lost.id, "support")
    card = await _chat(db, rider, msgs=[("rider", "quiero cambiar mi tarjeta"),
                                        ("bot", "Listo, quedó tu Visa")])
    live = await _chat(db, rider, status="open", locale="en",
                       msgs=[("rider", "they charged me a cancellation fee"),
                             ("rider", "||ATT||support/1/abc.m4a")])
    live.updated_at = NOW
    await db.commit()

    r = await client.get("/support/chats", headers=_app(token))
    assert r.status_code == 200, r.text
    rows = r.json()
    assert [c["id"] for c in rows][0] == live.id, "newest first"
    by = {c["id"]: c for c in rows}
    for c in rows:
        for key in ("id", "status", "title", "last_message", "last_sender", "updated_at", "closed_at"):
            assert key in c, key
    assert by[live.id]["status"] == "open" and by[live.id]["closed_at"] is None
    assert by[live.id]["title"] == "Cancellation fee"          # the chat's language
    assert by[live.id]["last_sender"] == "you"
    assert by[live.id]["last_message"] == "🎤 Voice note" and "||ATT||" not in by[live.id]["last_message"]
    assert by[lost.id] == {**by[lost.id], "status": "closed", "title": "Objeto olvidado",
                           "last_sender": "support", "last_message": "Ya lo tiene el conductor"}
    assert by[lost.id]["closed_at"]
    assert by[card.id]["title"] == "Tarjeta o pago" and by[card.id]["last_sender"] == "bot"
    assert by[card.id]["last_sender_name"] == "Sofia"
    # The topic is cached once per chat.
    row = (await db.execute(select(AppConfig).where(AppConfig.key == f"support_meta:{lost.id}"))).scalar_one()
    assert "Objeto olvidado" in row.value


async def test_a_closed_chat_is_readable_by_its_owner_only(client, db, test_rider, test_driver):
    rider, token = test_rider
    _driver, dtoken = test_driver
    chat = await _chat(db, rider, msgs=[("rider", "hola"), ("bot", "¿En qué te ayudo?")])
    r = await client.get(f"/support/chats/{chat.id}/messages", headers=_app(token))
    assert r.status_code == 200
    assert [m["message"] for m in r.json()] == ["hola", "¿En qué te ayudo?"]
    r = await client.get(f"/support/chats/{chat.id}/messages", headers=_app(dtoken))
    assert r.status_code == 403


async def test_topic_falls_back_and_waits_for_real_words(db, test_rider):
    rider, _ = test_rider
    chat = await _chat(db, rider, msgs=[("rider", "hola")])
    titles = await support_meta.titles(db, [chat.id])
    assert titles[chat.id] == {"es": "Soporte", "en": "Support"}
    # "hola" alone is not cached: the topic can still come with the next words.
    assert "title" not in (await support_meta.metas(db, [chat.id]))[chat.id]
    db.add(SupportMessage(chat_id=chat.id, sender_id=rider.id, sender_role="rider",
                          message="mi conductor no llegó"))
    await db.commit()
    assert (await support_meta.titles(db, [chat.id]))[chat.id]["es"] == "Conductor no llegó"


# ── The fixed texts ─────────────────────────────────────────────────────

async def test_inactivity_texts_are_clean_and_consistent():
    import pathlib
    src = pathlib.Path(support.__file__).read_text(encoding="utf-8")
    for broken in ("Â¿", " ms ", "lnea", "cerrare este chat", "enve un mensaje"):
        assert broken not in src, broken
    assert "Cerraré este chat en 30 segundos por inactividad." in src
    assert "I'll be closing this chat in 30 seconds due to inactivity." in src
    assert "¿Sigues en línea conmigo?" in src


# ── The panel page (hand-written chunk, CLAUDE.md #30) ──────────────────

def test_panel_support_page_matches_the_drawing():
    import pathlib
    page = (pathlib.Path(support.__file__).resolve().parents[1] / "dispatch_panel" / "assets"
            / "support-inbox-Cruise2026.js").read_text(encoding="utf-8")
    assert page.count("guard-pin panel_support_inbox") == 1
    assert "WScY7v9wH9VSBf8uEviVkE" in page
    # Reopen (header + the bar that replaces the composer) and take.
    assert page.count("/admin/support/chats/${chatId}/reopen") == 1
    assert page.count('"Reabrir chat"') == 2
    assert "Este chat está cerrado." in page and "con todo lo que se habló, y le llega un aviso." in page
    assert "/admin/support/chats/${chatId}/take" in page and '"Tomar el chat"' in page
    # The robot waiting for the person, in the inbox and in the conversation.
    assert '"Escribiendo · el robot espera"' in page
    assert "termine de escribir. Va a contestar todo junto, en un solo mensaje." in page
    assert '"· Si escribes tú, el robot se detiene"' in page
    # The team's cases under a robot reply and in the context column.
    assert "Resuelto como lo hizo el equipo en ${m.cases}" in page
    assert '"Cómo lo resolvió el equipo antes"' in page and '"Viaje del chat"' in page
    assert '"Chats anteriores"' in page
    # Voice notes: a player and the transcript.
    assert 'el("audio",{controls:true' in page and "meta.transcript" in page
    # Typing comes from the support_chats/{id} docs without reloading the inbox each time.
    assert "/^\\d+$/.test(x.id)" in page
