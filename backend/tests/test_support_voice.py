"""Voice notes in the support chat, server side (owner 2026-12-14, drawing
https://claude.ai/artifact/WScY7v9wH9VSBf8uEviVkE). The app's recorder comes
with a store build; the server and the panel are ready now:

  POST /support/chats/{id}/voice             m4a/aac/mp3/wav, ≤ 5 MB, ≤ 120 s
  POST /support/chats/{id}/voice/transcribe  "Pasar a texto": nothing stored

The transcript is written with OpenAI (faked here) and the robot answers it
like a typed message.
"""
import struct

import pytest
from sqlalchemy import select

import routers.support as support
from models.database import SupportChat, SupportMessage
from services import support_meta, support_voice
from services import storage
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio


def wav(seconds: float, rate: int = 8000) -> bytes:
    data = b"\x80" * int(rate * seconds)            # 8-bit mono
    fmt = struct.pack("<HHIIHH", 1, 1, rate, rate, 1, 8)
    body = b"WAVE" + b"fmt " + struct.pack("<I", len(fmt)) + fmt + b"data" + struct.pack("<I", len(data)) + data
    return b"RIFF" + struct.pack("<I", len(body)) + body


def m4a(seconds: float) -> bytes:
    ftyp = struct.pack(">I4s", 20, b"ftyp") + b"M4A " + struct.pack(">I", 0) + b"isom"
    mvhd_body = bytes([0, 0, 0, 0]) + struct.pack(">II", 0, 0) + struct.pack(">II", 1000, int(seconds * 1000)) + b"\0" * 80
    mvhd = struct.pack(">I4s", 8 + len(mvhd_body), b"mvhd") + mvhd_body
    moov = struct.pack(">I4s", 8 + len(mvhd), b"moov") + mvhd
    return ftyp + moov + b"\0" * 64


def test_lengths_are_read_from_the_file():
    assert support_voice.check(wav(12.5)) == ("wav", 12.5)
    assert support_voice.check(m4a(42)) == ("m4a", 42.0)
    with pytest.raises(support_voice.VoiceError, match="too long"):
        support_voice.check(wav(130))
    with pytest.raises(support_voice.VoiceError, match="Unsupported"):
        support_voice.check(b"\x89PNG\r\n\x1a\n" + b"\0" * 64)
    with pytest.raises(support_voice.VoiceError, match="too large"):
        support_voice.check(b"RIFF" + b"\0" * (5 * 1024 * 1024 + 10))
    with pytest.raises(support_voice.VoiceError, match="Empty"):
        support_voice.check(b"")


@pytest.fixture
def fake_storage(monkeypatch):
    uploads = []

    async def _upload(data, folder, content_type, extension):
        uploads.append((len(data), folder, content_type, extension))
        return {"key": f"{folder}/abc123{extension}", "signed_url": f"https://signed/{folder}/abc123{extension}"}

    async def _sign(key, expiration=3600):
        return f"https://signed/{key}"
    monkeypatch.setattr(storage, "upload_audio", _upload)
    monkeypatch.setattr(support, "get_signed_url", _sign)
    return uploads


@pytest.fixture
def heard(monkeypatch):
    calls = []

    async def _transcribe(data, kind, lang):
        calls.append((kind, lang))
        return "me cobraron cinco dólares y el conductor nunca llegó"
    monkeypatch.setattr(support_voice, "transcribe", _transcribe)
    return calls


@pytest.fixture
def replies(monkeypatch):
    started = []

    async def _fake_reply(chat_id, user_msg, user_name, bot_phase, anchor_msg_id=None):
        started.append({"chat_id": chat_id, "msg": user_msg, "anchor": anchor_msg_id})
    monkeypatch.setattr(support, "_background_bot_reply", _fake_reply)
    yield started
    for reg in (support._reply_tasks, support._inactivity_tasks):
        for t in list(reg.values()):
            t.cancel()
        reg.clear()


async def _chat(db, user, status="open", locale="es"):
    chat = SupportChat(user_id=user.id, status=status, bot_phase="agent_active", locale=locale, agent_name="Sofia")
    db.add(chat)
    await db.commit()
    await db.refresh(chat)
    return chat


def _app(token):
    return {**_make_auth_headers(), "Authorization": f"Bearer {token}"}


async def test_voice_note_is_stored_transcribed_and_answered(client, db, test_rider, fake_storage, heard, replies):
    rider, token = test_rider
    chat = await _chat(db, rider)
    r = await client.post(f"/support/chats/{chat.id}/voice", headers=_app(token),
                          files={"file": ("nota.wav", wav(9), "audio/wav")})
    assert r.status_code == 200, r.text
    body = r.json()
    assert body["kind"] == "voice"
    assert body["voice"] == {"url": f"https://signed/support/{chat.id}/abc123.wav", "duration": 9.0,
                             "duration_s": 9.0,
                             "transcript": "me cobraron cinco dólares y el conductor nunca llegó"}
    assert body["attachment"] == {"kind": "voice", **body["voice"]}
    assert fake_storage == [(len(wav(9)), f"support/{chat.id}", "audio/wav", ".wav")]
    assert heard == [("wav", "es")]

    row = (await db.execute(select(SupportMessage).where(SupportMessage.chat_id == chat.id))).scalar_one()
    assert row.message == f"||ATT||support/{chat.id}/abc123.wav" and row.sender_role == "rider"
    assert (await support_meta.voices(db, [row.id]))[row.id]["transcript"].startswith("me cobraron")

    # The robot reads what was said.
    assert replies and replies[0]["anchor"] == row.id
    assert replies[0]["msg"] == "[Nota de voz del usuario]: me cobraron cinco dólares y el conductor nunca llegó"
    history = await support._get_chat_history(chat.id, db, lang="es")
    assert history[-1] == {"role": "user", "content": replies[0]["msg"]}

    # The app's list of messages carries the player data.
    r = await client.get(f"/support/chats/{chat.id}/messages", headers=_app(token))
    m = r.json()[0]
    assert m["kind"] == "voice" and m["voice"]["duration"] == 9.0
    assert m["voice"]["url"] == f"https://signed/support/{chat.id}/abc123.wav"
    assert m["message"].startswith("||ATT||https://signed/")
    # And the panel's.
    r = await client.get(f"/support/chats/{chat.id}/messages/dispatch",
                         headers=_make_auth_headers("test-dispatch-key"))
    assert r.json()[0]["voice"]["transcript"].startswith("me cobraron")
    r = await client.get(f"/support/chats/{chat.id}/attachment-url",
                         params={"key": f"support/{chat.id}/abc123.wav"},
                         headers=_make_auth_headers("test-dispatch-key"))
    assert r.json()["voice"] == {"duration": 9.0, "transcript": "me cobraron cinco dólares y el conductor nunca llegó"}


async def test_voice_note_checks(client, db, test_rider, test_driver, fake_storage, heard, replies):
    rider, token = test_rider
    _driver, dtoken = test_driver
    chat = await _chat(db, rider)
    url = f"/support/chats/{chat.id}/voice"
    # Not an audio file.
    r = await client.post(url, headers=_app(token), files={"file": ("x.m4a", b"%PDF-1.4 hello" * 10, "audio/mp4")})
    assert r.status_code == 400
    # Longer than 120 s.
    r = await client.post(url, headers=_app(token), files={"file": ("x.wav", wav(125), "audio/wav")})
    assert r.status_code == 400 and "too long" in r.json()["detail"]
    # Bigger than 5 MB (the server's 5 MB body cap may answer first).
    r = await client.post(url, headers=_app(token),
                          files={"file": ("x.wav", b"RIFF" + b"\0" * (5 * 1024 * 1024 + 50), "audio/wav")})
    assert r.status_code in (400, 413)
    # Someone else's chat.
    r = await client.post(url, headers=_app(dtoken), files={"file": ("x.wav", wav(3), "audio/wav")})
    assert r.status_code == 403
    # A closed chat is read-only.
    closed = await _chat(db, rider, status="closed")
    r = await client.post(f"/support/chats/{closed.id}/voice", headers=_app(token),
                          files={"file": ("x.wav", wav(3), "audio/wav")})
    assert r.status_code == 409
    assert fake_storage == [] and heard == [] and replies == []
    assert (await db.execute(select(SupportMessage))).scalars().all() == []


async def test_m4a_note_and_transcribe_only(client, db, test_rider, fake_storage, heard, replies):
    rider, token = test_rider
    chat = await _chat(db, rider, locale="en")
    r = await client.post(f"/support/chats/{chat.id}/voice/transcribe", headers=_app(token),
                          files={"file": ("x.m4a", m4a(20), "audio/mp4")})
    assert r.status_code == 200, r.text
    assert r.json() == {"transcript": "me cobraron cinco dólares y el conductor nunca llegó", "duration": 20.0}
    assert heard == [("m4a", "en")]
    # "Pasar a texto" stores nothing and starts no reply.
    assert fake_storage == [] and replies == []
    assert (await db.execute(select(SupportMessage))).scalars().all() == []


async def test_no_transcript_still_keeps_the_note(client, db, test_rider, fake_storage, replies, monkeypatch):
    rider, token = test_rider
    chat = await _chat(db, rider)

    async def _nothing(data, kind, lang):
        return ""
    monkeypatch.setattr(support_voice, "transcribe", _nothing)
    r = await client.post(f"/support/chats/{chat.id}/voice", headers=_app(token),
                          files={"file": ("x.wav", wav(4), "audio/wav")})
    assert r.status_code == 200, r.text
    assert r.json()["voice"]["transcript"] == ""
    assert "no se pudo pasar a texto" in replies[0]["msg"]


async def test_transcribe_without_a_key_logs_and_returns_nothing(monkeypatch, caplog):
    monkeypatch.delenv("OPENAI_API_KEY", raising=False)
    monkeypatch.setattr(support_voice, "_client", None)
    assert await support_voice.transcribe(wav(2), "wav", "es") == ""
    assert "OPENAI_API_KEY not set" in caplog.text
