"""The robot waits for the person to finish and answers everything at once
(owner 2026-12-14, drawing https://claude.ai/artifact/WScY7v9wH9VSBf8uEviVkE).

Before: the app said "typing" only on the first keystroke, so 8 s later the
robot believed the person was done and answered on top of them — one answer
per message, on the web too. Now the reply waits until the person has been
quiet AND not typing for _BOT_READ_SETTLE_SECONDS (the app refreshes typing
every 3 s), never more than _BOT_MAX_WAIT_SECONDS after the first unanswered
message, then ONE reply covers everything said since support last spoke.
The clock and the pauses are faked: no real waiting in these tests.
"""
import asyncio
from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import select

from models.database import SupportChat, SupportMessage
from routers import support as support_router
from routers.support import _background_bot_reply
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio

T0 = datetime(2026, 12, 14, 15, 0, 0, tzinfo=timezone.utc)


class Clock:
    def __init__(self, start):
        self.now = start
        self.on_pause = None

    def utcnow(self):
        return self.now

    async def pause(self, seconds):
        self.now = self.now + timedelta(seconds=seconds)
        if self.on_pause:
            await self.on_pause(self.now)


@pytest.fixture
def clock(monkeypatch):
    c = Clock(T0)
    monkeypatch.setattr(support_router, "_utcnow", c.utcnow)
    monkeypatch.setattr(support_router, "_pause", c.pause)
    monkeypatch.setattr(support_router, "_user_still_typing", lambda _cid: False)
    return c


async def _chat(db, user, phase="agent_active"):
    chat = SupportChat(user_id=user.id, subject="t", bot_phase=phase, agent_name="Sofia",
                       status="open", locale="es")
    db.add(chat)
    await db.commit()
    await db.refresh(chat)
    return chat


async def _msg(db, chat_id, user_id, text, at, role="rider"):
    m = SupportMessage(chat_id=chat_id, sender_id=user_id if role in ("rider", "driver") else None,
                       sender_role=role, message=text, created_at=at)
    db.add(m)
    await db.commit()
    await db.refresh(m)
    return m


def _recorder(clock, calls):
    async def _gen(chat, user_msg, user_name, db):
        calls.append({"at": clock.now, "msg": user_msg})
        return [{"role": "bot", "message": "una sola respuesta", "sender_name": "Sofia"}]
    return _gen


async def _bots(db, chat_id):
    return (await db.execute(select(SupportMessage).where(
        SupportMessage.chat_id == chat_id, SupportMessage.sender_role == "bot"))).scalars().all()


async def test_waits_while_typing_then_one_reply_for_the_whole_turn(db, test_rider, clock, monkeypatch):
    rider, _ = test_rider
    chat = await _chat(db, rider)
    # Answered before: this old message is NOT part of the new turn.
    await _msg(db, chat.id, rider.id, "mensaje viejo", T0 - timedelta(minutes=5))
    await _msg(db, chat.id, None, "¿En qué te ayudo?", T0 - timedelta(minutes=4), role="bot")
    await _msg(db, chat.id, rider.id, "Hola", T0)
    await _msg(db, chat.id, rider.id, "me cobraron $5 de cancelación", T0 + timedelta(seconds=3))
    last = await _msg(db, chat.id, rider.id, "y el conductor nunca llegó", T0 + timedelta(seconds=6))
    clock.now = T0 + timedelta(seconds=6)
    # Still typing until T0+20 (the app refreshes it every 3 s).
    monkeypatch.setattr(support_router, "_user_still_typing",
                        lambda _cid: clock.now < T0 + timedelta(seconds=20))
    calls = []
    monkeypatch.setattr(support_router, "_generate_bot_replies", _recorder(clock, calls))

    await _background_bot_reply(chat.id, last.message, "Test", "agent_active", anchor_msg_id=last.id)

    assert len(calls) == 1, "one answer for the whole turn"
    # Not before 10 s of quiet after the typing stopped (polled every 2.5 s).
    waited_after_typing = (calls[0]["at"] - (T0 + timedelta(seconds=20))).total_seconds()
    assert waited_after_typing >= support_router._BOT_READ_SETTLE_SECONDS - support_router._BOT_TYPING_STEP_SECONDS
    assert calls[0]["at"] < T0 + timedelta(seconds=support_router._BOT_MAX_WAIT_SECONDS)
    assert calls[0]["msg"] == "Hola\nme cobraron $5 de cancelación\ny el conductor nunca llegó"
    assert "mensaje viejo" not in calls[0]["msg"]
    assert [b.message for b in await _bots(db, chat.id)] == ["¿En qué te ayudo?", "una sola respuesta"]


async def test_never_waits_more_than_a_minute(db, test_rider, clock, monkeypatch):
    rider, _ = test_rider
    chat = await _chat(db, rider)
    first = await _msg(db, chat.id, rider.id, "hola", T0)
    monkeypatch.setattr(support_router, "_user_still_typing", lambda _cid: True)   # forever
    calls = []
    monkeypatch.setattr(support_router, "_generate_bot_replies", _recorder(clock, calls))

    await _background_bot_reply(chat.id, first.message, "Test", "agent_active", anchor_msg_id=first.id)

    assert len(calls) == 1
    assert calls[0]["at"] == T0 + timedelta(seconds=support_router._BOT_MAX_WAIT_SECONDS)


async def test_quiet_person_gets_the_answer_after_the_settle(db, test_rider, clock, monkeypatch):
    rider, _ = test_rider
    chat = await _chat(db, rider)
    m = await _msg(db, chat.id, rider.id, "hola", T0)
    calls = []
    monkeypatch.setattr(support_router, "_generate_bot_replies", _recorder(clock, calls))
    await _background_bot_reply(chat.id, m.message, "Test", "agent_active", anchor_msg_id=m.id)
    assert calls and calls[0]["at"] == T0 + timedelta(seconds=support_router._BOT_READ_SETTLE_SECONDS)


async def test_an_older_task_leaves_the_turn_to_the_newest_message(db, test_rider, clock, monkeypatch):
    """The reply anchored to message 1 (maybe on another worker) stands down
    when message 2 exists: message 2's task answers the whole turn."""
    rider, _ = test_rider
    chat = await _chat(db, rider)
    m1 = await _msg(db, chat.id, rider.id, "uno", T0)
    await _msg(db, chat.id, rider.id, "dos", T0 + timedelta(seconds=2))
    calls = []
    monkeypatch.setattr(support_router, "_generate_bot_replies", _recorder(clock, calls))
    await _background_bot_reply(chat.id, m1.message, "Test", "agent_active", anchor_msg_id=m1.id)
    assert calls == [] and await _bots(db, chat.id) == []


async def test_a_person_taking_the_chat_mid_wait_silences_the_robot(db, test_rider, clock, monkeypatch):
    rider, _ = test_rider
    chat = await _chat(db, rider)
    m = await _msg(db, chat.id, rider.id, "hola", T0)
    calls = []
    monkeypatch.setattr(support_router, "_generate_bot_replies", _recorder(clock, calls))

    async def _take(now):
        async with support_router.SessionLocal() as s:
            c = (await s.execute(select(SupportChat).where(SupportChat.id == chat.id))).scalar_one()
            c.bot_phase = "dispatch_takeover"
            await s.commit()
    clock.on_pause = _take
    await _background_bot_reply(chat.id, m.message, "Test", "agent_active", anchor_msg_id=m.id)
    assert calls == [] and await _bots(db, chat.id) == []


async def test_no_artificial_delays_left():
    """The wait is real now: no random "slow agent", no reading pause, no
    typing pause between bubbles."""
    import pathlib
    src = pathlib.Path(support_router.__file__).read_text(encoding="utf-8")
    fn = src.index("async def _background_bot_reply")
    body = src[fn:src.index("async def _check_chat_inactivity")]
    assert "_rng" not in body and "asyncio.sleep" not in body
    gen = src[src.index("async def _generate_bot_replies"):src.index("async def _followup_task")]
    assert "asyncio.sleep" not in gen
    assert "_realistic_typing_delay" not in src


async def test_typing_flag_only_on_your_own_chat(client, db, test_rider, test_driver):
    rider, rtoken = test_rider
    _driver, dtoken = test_driver
    chat = await _chat(db, rider)
    ok = await client.post(f"/support/chats/{chat.id}/typing",
                           headers={**_make_auth_headers(), "Authorization": f"Bearer {rtoken}"},
                           json={"typing": True})
    assert ok.status_code == 200, ok.text
    other = await client.post(f"/support/chats/{chat.id}/typing",
                              headers={**_make_auth_headers(), "Authorization": f"Bearer {dtoken}"},
                              json={"typing": True})
    assert other.status_code == 403


async def test_web_messages_get_one_anchored_reply(client, db, test_rider, monkeypatch):
    """The web chat started an unanchored reply per message (each one
    answered apart). Now a new message supersedes the reply still waiting
    and the new one is anchored to it."""
    rider, token = test_rider
    chat = await _chat(db, rider)
    started, cancelled = [], []

    async def _fake_reply(chat_id, user_msg, user_name, bot_phase, anchor_msg_id=None):
        started.append(anchor_msg_id)
        try:
            await asyncio.sleep(30)
        except asyncio.CancelledError:
            cancelled.append(anchor_msg_id)
            raise
    monkeypatch.setattr(support_router, "_background_bot_reply", _fake_reply)
    headers = lambda: {**_make_auth_headers(), "Authorization": f"Bearer {token}",
                       "Origin": "https://www.cruiseinride.com"}
    for text in ("hola", "me cobraron de más"):
        r = await client.post(f"/auth/web/support/chat/{chat.id}/messages", headers=headers(),
                              json={"message": text})
        assert r.status_code == 200, r.text
        await asyncio.sleep(0)
    await asyncio.sleep(0.05)
    ids = [m.id for m in (await db.execute(select(SupportMessage).where(
        SupportMessage.chat_id == chat.id).order_by(SupportMessage.id))).scalars().all()]
    assert started == ids
    assert cancelled == ids[:1], "the first reply is superseded by the second message"
    for registry in (support_router._reply_tasks, support_router._inactivity_tasks):
        t = registry.pop(chat.id, None)
        if t is not None:
            t.cancel()
