"""The panel's support page, Lyft style (owner 2026-11-16, drawing
https://claude.ai/artifact/TjCu3xTTJmcDPvH4VgQV1K): inbox, conversation and
the person's context side by side.

  GET  /admin/support/inbox                  → every open chat + the ones closed
                                               in the last 30 days, one call
  GET  /admin/support/chats/{id}/context     → the person, their trip now, last
                                               trips, past chats and the notes
  GET  /admin/support/chats/{id}/notes       → the team's internal notes
  POST /admin/support/chats/{id}/notes       → add one
  POST /admin/support/chats/{id}/reopen      → reopen a closed chat (only the
                                               panel can; 2026-12-14)
  POST /admin/support/chats/{id}/take        → a person takes the chat from
                                               the robot ("Tomar el chat")

The messages themselves still come from Firestore + /support/chats/{id}/
messages/dispatch, and a reply still goes through /messages/dispatch (push,
mirror, bot off) — this router only reads, except the notes.

Internal notes live in one AppConfig row per chat (`support_notes:{id}`,
oldest first, at most 100). They never reach Firestore, a push or the app:
the person never sees them.
"""
from __future__ import annotations

import json
import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, ConfigDict, Field
from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import AppConfig, SupportChat, SupportMessage, User, get_db
from routers.admin_user_profile import admin_user_profile
from services import photo_face, support_meta, support_persona
from utils.security import _require_dispatch_auth, _security_audit_log

router = APIRouter()

_CLOSED_DAYS = 30
_INBOX_MAX = 300
_NOTES_MAX = 100
_PAST_CHATS = 5
# Who is the person on the other side (vs support: dispatch, bot, system).
_USER_ROLES = ("rider", "driver", "user", "agency")
_REPLY_ROLES = ("dispatch", "bot")
# A person of support owns the chat: the bot no longer answers.
_PERSON_PHASES = ("dispatch_takeover", "escalated")
_STATE_ZIP = re.compile(r"^([A-Z]{2})(?:\s+\d{5}(?:-\d{4})?)?$")


def _aware(dt: Optional[datetime]) -> Optional[datetime]:
    if dt is None:
        return None
    return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)


def _iso(dt: Optional[datetime]) -> Optional[str]:
    dt = _aware(dt)
    return dt.isoformat() if dt else None


def _with_person(chat: SupportChat) -> bool:
    return bool(
        (chat.bot_phase or "") in _PERSON_PHASES
        or chat.needs_escalation
        or chat.supervisor_connected
        # A name chosen in "Escribes como" is not a takeover; the old
        # connect-agent / connect-supervisor buttons are (support_persona).
        or support_persona.is_takeover(chat.dispatch_persona)
    )


def city_of(address: Optional[str]) -> Optional[str]:
    """'918 NW 7th Ave, Fort Lauderdale, FL 33311, USA' → 'Fort Lauderdale, FL'.
    The city of a trip address, never a live position (CLAUDE.md #67)."""
    if not address:
        return None
    parts = [p.strip() for p in address.split(",") if p.strip()]
    for i in range(len(parts) - 1, 0, -1):
        m = _STATE_ZIP.match(parts[i])
        if m:
            city = parts[i - 1]
            if any(ch.isdigit() for ch in city):
                return None
            return f"{city}, {m.group(1)}"
    return None


@router.get("/admin/support/inbox", dependencies=[Depends(_require_dispatch_auth)])
async def support_inbox(db: AsyncSession = Depends(get_db)):
    now = datetime.now(timezone.utc)
    rows = (await db.execute(
        select(SupportChat, User)
        .join(User, User.id == SupportChat.user_id, isouter=True)
        .where(or_(SupportChat.status == "open",
                   SupportChat.updated_at >= now - timedelta(days=_CLOSED_DAYS)))
        .order_by(SupportChat.updated_at.desc(), SupportChat.id.desc())
        .limit(_INBOX_MAX)
    )).all()
    ids = [c.id for c, _ in rows]
    last: dict[int, SupportMessage] = {}
    unread: dict[int, int] = {}
    last_reply: dict[int, datetime] = {}
    if ids:
        last_ids = select(func.max(SupportMessage.id)).where(
            SupportMessage.chat_id.in_(ids)).group_by(SupportMessage.chat_id)
        for m in (await db.execute(
            select(SupportMessage).where(SupportMessage.id.in_(last_ids))
        )).scalars().all():
            last[m.chat_id] = m
        unread = dict((await db.execute(
            select(SupportMessage.chat_id, func.count(SupportMessage.id))
            .where(SupportMessage.chat_id.in_(ids),
                   SupportMessage.sender_role.in_(_USER_ROLES),
                   SupportMessage.is_read == False)  # noqa: E712
            .group_by(SupportMessage.chat_id)
        )).all())
        last_reply = dict((await db.execute(
            select(SupportMessage.chat_id, func.max(SupportMessage.created_at))
            .where(SupportMessage.chat_id.in_(ids),
                   SupportMessage.sender_role.in_(_REPLY_ROLES))
            .group_by(SupportMessage.chat_id)
        )).all())

    meta = await support_meta.metas(db, ids)
    titles = await support_meta.titles(db, ids, meta)
    out = []
    waiting_ids = []
    for chat, user in rows:
        m = last.get(chat.id)
        person = _with_person(chat)
        cmeta = meta.get(chat.id) or {}
        closed = (chat.status or "open") == "closed"
        last_role = m.sender_role if m else None
        waiting = chat.status == "open" and person and last_role in _USER_ROLES
        if waiting:
            waiting_ids.append(chat.id)
        out.append({
            "id": chat.id,
            "user_id": chat.user_id,
            "user_name": (f"{user.first_name or ''} {user.last_name or ''}".strip()
                          if user else "") or "Sin nombre",
            "user_role": (user.role if user else None) or "rider",
            "user_photo": user.photo_url if user else None,
            "user_phone": (user.phone or "") if user else "",
            "status": chat.status or "open",
            "subject": chat.subject or "",
            "bot_phase": chat.bot_phase,
            "with_person": person,
            "persona": support_persona.describe(chat),
            # What the chat is about ("Cobro de cancelación") and the robot's
            # name in it (header "Con el robot (Sofía)"), 2026-12-14.
            "title": support_meta.title_for(titles, chat.id, "es"),
            "title_en": support_meta.title_for(titles, chat.id, "en"),
            "agent_name": chat.agent_name,
            "locale": chat.locale,
            "closed_at": ((cmeta.get("closed_at") or _iso(chat.updated_at)) if closed else None),
            "closed_by": (cmeta.get("closed_by") if closed else None),
            "waiting": waiting,
            "waiting_since": None,
            "unread": int(unread.get(chat.id, 0)),
            "last_message": m.message if m else "",
            "last_sender_role": last_role,
            "last_message_at": _iso(m.created_at) if m else None,
            "created_at": _iso(chat.created_at),
            "updated_at": _iso(chat.updated_at),
        })

    # Where the face is in each photo, so the circle shows it (open chats
    # first: they are the ones on screen).
    photos: dict[int, Optional[str]] = {}
    for open_first in (True, False):
        for chat, user in rows:
            if user is not None and (chat.status != "closed") == open_first:
                photos.setdefault(user.id, user.photo_url)
    faces = await photo_face.faces_for(db, photos)
    for row in out:
        row["user_photo_face"] = faces.get(row["user_id"])

    # Level perk (services/driver_levels.py): Oro and up go first among the
    # people waiting; the panel sorts by "priority" and shows the level.
    from services import driver_levels
    open_drivers = {u.id: u for c, u in rows
                    if u is not None and (u.role or "") == "driver" and (c.status or "open") != "closed"}
    levels = await driver_levels.levels_of(open_drivers.values(), timeout_s=2.0)
    for row in out:
        lvl = levels.get(row["user_id"], 0)
        row["level"] = driver_levels.LEVELS[lvl] if lvl >= driver_levels.ORO else None
        row["priority"] = 1 if lvl >= driver_levels.ORO else 0

    # How long each waiting person has waited: since their first message
    # after the last reply (not their last one — three messages in 10 min
    # is a 10-min wait).
    if waiting_ids:
        since: dict[int, datetime] = {}
        for chat_id, at in (await db.execute(
            select(SupportMessage.chat_id, SupportMessage.created_at)
            .where(SupportMessage.chat_id.in_(waiting_ids),
                   SupportMessage.sender_role.in_(_USER_ROLES))
            .order_by(SupportMessage.chat_id, SupportMessage.created_at.asc())
        )).all():
            at = _aware(at)
            reply = _aware(last_reply.get(chat_id))
            if at is None or (reply is not None and at <= reply):
                continue
            since.setdefault(chat_id, at)
        for row in out:
            if row["id"] in since:
                row["waiting_since"] = since[row["id"]].isoformat()

    return {"now": now.isoformat(), "chats": out}


async def waiting_chats(db: AsyncSession) -> list[dict]:
    """Who waits for a PERSON right now — the inbox's "Esperan respuesta"
    rule, so the panel's notice, menu count and Soporte page always agree:
    an open chat a person owns whose last message is the user's. Oldest
    first, each with the time of its first unanswered message."""
    chats = [c for c in (await db.execute(
        select(SupportChat).where(SupportChat.status == "open")
    )).scalars().all() if _with_person(c)]
    if not chats:
        return []
    ids = [c.id for c in chats]
    last_ids = select(func.max(SupportMessage.id)).where(
        SupportMessage.chat_id.in_(ids)).group_by(SupportMessage.chat_id)
    last = {m.chat_id: m for m in (await db.execute(
        select(SupportMessage).where(SupportMessage.id.in_(last_ids))
    )).scalars().all()}
    waiting = [c for c in chats if last.get(c.id) is not None and last[c.id].sender_role in _USER_ROLES]
    if not waiting:
        return []
    wids = [c.id for c in waiting]
    last_reply = dict((await db.execute(
        select(SupportMessage.chat_id, func.max(SupportMessage.created_at))
        .where(SupportMessage.chat_id.in_(wids), SupportMessage.sender_role.in_(_REPLY_ROLES))
        .group_by(SupportMessage.chat_id)
    )).all())
    since: dict[int, datetime] = {}
    for chat_id, at in (await db.execute(
        select(SupportMessage.chat_id, SupportMessage.created_at)
        .where(SupportMessage.chat_id.in_(wids), SupportMessage.sender_role.in_(_USER_ROLES))
        .order_by(SupportMessage.chat_id, SupportMessage.created_at.asc())
    )).all():
        at, reply = _aware(at), _aware(last_reply.get(chat_id))
        if at is not None and (reply is None or at > reply):
            since.setdefault(chat_id, at)
    users = {u.id: u for u in (await db.execute(
        select(User).where(User.id.in_({c.user_id for c in waiting}))
    )).scalars().all()}
    out = []
    for c in waiting:
        u = users.get(c.user_id)
        name = f"{u.first_name or ''} {u.last_name or ''}".strip() if u else ""
        bits = name.split()
        short = bits[0] if len(bits) == 1 else (f"{bits[0]} {bits[-1][0].upper()}." if bits else "Un usuario")
        out.append({"chat_id": c.id, "user_id": c.user_id, "name": short,
                    "role": (u.role if u else None) or "rider",
                    "since": _iso(since.get(c.id) or _aware(last[c.id].created_at))})
    out.sort(key=lambda r: r["since"] or "")
    return out


def _notes_key(chat_id: int) -> str:
    return f"support_notes:{chat_id}"


def _load_notes(row: Optional[AppConfig]) -> list[dict]:
    if row is None or not row.value:
        return []
    try:
        data = json.loads(row.value)
    except (TypeError, ValueError):
        logging.warning("[SupportNotes] unreadable row %s", row.key)
        return []
    return [n for n in data if isinstance(n, dict)] if isinstance(data, list) else []


async def _chat_or_404(db: AsyncSession, chat_id: int) -> SupportChat:
    chat = (await db.execute(
        select(SupportChat).where(SupportChat.id == chat_id)
    )).scalar_one_or_none()
    if chat is None:
        raise HTTPException(404, "Chat not found")
    return chat


@router.get("/admin/support/chats/{chat_id}/context", dependencies=[Depends(_require_dispatch_auth)])
async def support_chat_context(chat_id: int, db: AsyncSession = Depends(get_db)):
    chat = await _chat_or_404(db, chat_id)
    notes = _load_notes((await db.execute(
        select(AppConfig).where(AppConfig.key == _notes_key(chat_id))
    )).scalar_one_or_none())
    past = (await db.execute(
        select(SupportChat).where(SupportChat.user_id == chat.user_id, SupportChat.id != chat.id)
        .order_by(SupportChat.id.desc()).limit(_PAST_CHATS)
    )).scalars().all()
    meta = await support_meta.metas(db, [chat.id] + [c.id for c in past])
    titles = await support_meta.titles(db, [chat.id] + [c.id for c in past], meta)
    cmeta = meta.get(chat.id) or {}
    closed = (chat.status or "open") == "closed"
    owner = (await db.execute(select(User.role).where(User.id == chat.user_id))).scalar_one_or_none()
    # "Cómo lo resolvió el equipo antes": the team's playbook for chats like
    # this one (services/support_learning.py), from what the person wrote.
    said = " ".join(t for t in (await db.execute(
        select(SupportMessage.message).where(
            SupportMessage.chat_id == chat.id, SupportMessage.sender_role.in_(_USER_ROLES))
        .order_by(SupportMessage.id.asc()).limit(8)
    )).scalars().all() if t and not t.startswith("||ATT||"))
    team = None
    if said:
        try:
            from services import support_learning
            team = await support_learning.team_hint(said, owner)
        except Exception as e:
            logging.warning("[SupportInbox] team hint for chat %s failed: %s", chat.id, e)
    base = {
        "chat": {"id": chat.id, "status": chat.status, "bot_phase": chat.bot_phase,
                 "with_person": _with_person(chat), "locale": chat.locale,
                 "persona": support_persona.describe(chat),
                 "title": support_meta.title_for(titles, chat.id, "es"),
                 "agent_name": chat.agent_name,
                 "closed_at": (cmeta.get("closed_at") or _iso(chat.updated_at)) if closed else None,
                 "closed_by": cmeta.get("closed_by") if closed else None,
                 "reopened_at": cmeta.get("reopened_at"),
                 "created_at": _iso(chat.created_at)},
        "past_chats": [{"id": c.id, "status": c.status, "subject": c.subject or "",
                        "title": support_meta.title_for(titles, c.id, "es"),
                        "created_at": _iso(c.created_at), "updated_at": _iso(c.updated_at)}
                       for c in past],
        "notes": notes,
        "team": team,
    }
    try:
        profile = await admin_user_profile(user_id=chat.user_id, limit=8, db=db)
    except HTTPException:
        return {**base, "person": None, "stats": {}, "current": None, "next": None, "recent": [],
                "chat_trip": None}

    person = dict(profile["user"])
    person["rating"] = profile["stats"].get("rating")
    person["vehicle"] = profile.get("vehicle")
    trips = profile["trips"]
    if person.get("role") == "driver" and person.get("drive_city"):
        place = ", ".join(x for x in (person.get("drive_city"), person.get("drive_state")) if x)
    else:
        place = next((c for c in (city_of(t.get("pickup_address")) for t in trips) if c), None)
    person["place"] = place
    person["photo_face"] = (await photo_face.faces_for(db, {person["id"]: person.get("photo_url")})).get(person["id"])
    upcoming = profile.get("upcoming") or []
    person["trips_total"] = profile.get("trips_total")
    return {
        **base,
        "person": person,
        "stats": profile.get("stats") or {},
        "current": profile.get("current"),
        "next": upcoming[0] if upcoming else None,
        "recent": [t for t in trips if t.get("status") in ("completed", "cancelled", "canceled")][:3],
        "chat_trip": chat_trip_of(chat, profile.get("current"), trips),
    }


def chat_trip_of(chat: SupportChat, current: Optional[dict], trips: list[dict]) -> Optional[dict]:
    """"Viaje del chat": the trip the conversation is most likely about —
    the one in progress, else the newest trip that started before the chat
    (up to two hours after it opened, a trip asked about while booking)."""
    if current:
        return current
    opened = _aware(chat.created_at)
    if opened is None:
        return trips[0] if trips else None
    limit = opened + timedelta(hours=2)
    best = None
    for t in trips:
        try:
            at = datetime.fromisoformat(str(t.get("created_at")))
        except (TypeError, ValueError):
            continue
        at = _aware(at)
        if at is not None and at <= limit and (best is None or at > best[0]):
            best = (at, t)
    if best is None or opened - best[0] > timedelta(days=30):
        return None
    return best[1]


@router.get("/admin/support/chats/{chat_id}/notes", dependencies=[Depends(_require_dispatch_auth)])
async def support_chat_notes(chat_id: int, db: AsyncSession = Depends(get_db)):
    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == _notes_key(chat_id))
    )).scalar_one_or_none()
    return {"notes": _load_notes(row)}


class SupportNoteIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    text: str = Field(min_length=1, max_length=2000)


@router.post("/admin/support/chats/{chat_id}/notes", dependencies=[Depends(_require_dispatch_auth)])
async def add_support_chat_note(chat_id: int, body: SupportNoteIn, db: AsyncSession = Depends(get_db)):
    text = body.text.strip()
    if not text:
        raise HTTPException(400, "La nota está vacía")
    await _chat_or_404(db, chat_id)
    key = _notes_key(chat_id)
    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == key).with_for_update()
    )).scalar_one_or_none()
    notes = _load_notes(row)
    seq = max((int(n.get("id") or 0) for n in notes), default=0) + 1
    notes.append({"id": seq, "text": text, "at": datetime.now(timezone.utc).isoformat()})
    notes = notes[-_NOTES_MAX:]
    value = json.dumps(notes, ensure_ascii=False)
    if row is None:
        db.add(AppConfig(key=key, value=value, description="Notas internas del chat (panel)"))
    else:
        row.value = value
    await db.commit()
    _security_audit_log("ADMIN_SUPPORT_NOTE", "admin", f"chat_id={chat_id} len={len(text)}")
    return {"notes": notes}


class SupportPersonaIn(BaseModel):
    model_config = ConfigDict(extra="forbid")
    kind: str = Field(min_length=1, max_length=20)
    name: Optional[str] = Field(default=None, max_length=60)


@router.post("/admin/support/chats/{chat_id}/persona", dependencies=[Depends(_require_dispatch_auth)])
async def set_support_chat_persona(chat_id: int, body: SupportPersonaIn, db: AsyncSession = Depends(get_db)):
    """ "Escribes como" (owner 2026-11-17): the name the person sees on the
    panel's messages in this chat — all of them, the earlier ones too. It
    does not take the chat from the robot; the first message does."""
    try:
        value = support_persona.encode(body.kind, body.name)
    except ValueError as e:
        raise HTTPException(400, str(e))
    chat = await _chat_or_404(db, chat_id)
    chat.dispatch_persona = value
    await db.commit()
    from routers.support import _relabel_panel_messages
    await _relabel_panel_messages(db, chat)
    _security_audit_log("ADMIN_SUPPORT_PERSONA", "admin", f"chat_id={chat_id} kind={body.kind}")
    return {"persona": support_persona.describe(chat)}


_REOPEN_LINE = {"es": "Soporte reabrió tu conversación", "en": "Support reopened your conversation"}
_REOPEN_PUSH = {
    "es": ("Soporte Cruise", "Reabrimos tu conversación · Toca para verla"),
    "en": ("Cruise Support", "We reopened your conversation · Tap to see it"),
}
_TAKE_LINE = {"es": "Una persona de soporte se ha conectado al chat.",
              "en": "A support person has joined the chat."}


def _lang_of(chat: SupportChat, user: Optional[User]) -> str:
    loc = (chat.locale or (getattr(user, "locale", None) if user else None) or "es").lower()
    return "es" if loc.startswith("es") else "en"


async def _mirror_and_push(chat: SupportChat, user: Optional[User], sys_msg: SupportMessage,
                           lang: str, push: Optional[tuple[str, str, dict]]) -> None:
    from routers import support as _support
    if _support._HAS_FIRESTORE:
        try:
            _support.firestore_sync.sync_support_chat(
                chat.id, chat.user_id, user.first_name if user else "", user.last_name if user else "",
                user.photo_url if user else None, user.role if user else None,
                chat.subject, chat.status, needs_escalation=bool(chat.needs_escalation),
                bot_phase=chat.bot_phase or "dispatch_takeover")
            _support.firestore_sync.sync_support_message(
                chat.id, sys_msg.id, 0, "Sistema" if lang == "es" else "System", "system", sys_msg.message)
        except Exception as e:
            logging.warning("[SupportInbox] mirror for chat %s failed: %s", chat.id, e)
    if push is None:
        return
    if not user or not user.fcm_token:
        logging.info("[SupportInbox] chat %s: no push token for its owner", chat.id)
        return
    title, body, data = push
    try:
        await _support._send_fcm_push_async(token=user.fcm_token, title=title, body=body, data=data)
    except Exception as e:
        logging.warning("[SupportInbox] push for chat %s failed: %s", chat.id, e)


@router.post("/admin/support/chats/{chat_id}/reopen", dependencies=[Depends(_require_dispatch_auth)])
async def reopen_support_chat(chat_id: int, db: AsyncSession = Depends(get_db)):
    """Reopen a CLOSED chat — the same chat, with everything that was said
    (owner 2026-12-14; only the panel can: the apps have no way to reopen).
    A person reopened it, so the robot stays quiet (dispatch_takeover). The
    person sees "Soporte reabrió tu conversación" in the chat and gets a push
    that opens this conversation (type support_reopened + chat_id)."""
    chat = (await db.execute(
        select(SupportChat).where(SupportChat.id == chat_id).with_for_update()
    )).scalar_one_or_none()
    if chat is None:
        raise HTTPException(404, "Chat not found")
    if (chat.status or "open") != "closed":
        raise HTTPException(409, "El chat ya está abierto")
    user = (await db.execute(select(User).where(User.id == chat.user_id))).scalar_one_or_none()

    # One open chat per person (the app opens THE open one). Another open
    # chat with a real conversation wins; one holding only the robot's
    # greeting is closed so this one can come back.
    others = (await db.execute(
        select(SupportChat).where(SupportChat.user_id == chat.user_id,
                                  SupportChat.status == "open",
                                  SupportChat.id != chat.id)
    )).scalars().all()
    for other in others:
        talked = (await db.execute(
            select(func.count(SupportMessage.id)).where(
                SupportMessage.chat_id == other.id,
                SupportMessage.sender_role.in_(_USER_ROLES + ("dispatch",)))
        )).scalar() or 0
        if talked:
            raise HTTPException(409, f"Ya tiene otro chat abierto (#{other.id}). Escríbele ahí.")
    now = datetime.now(timezone.utc)
    for other in others:
        other.status = "closed"
        other.updated_at = now

    lang = _lang_of(chat, user)
    chat.status = "open"
    chat.bot_phase = "dispatch_takeover"
    chat.updated_at = now
    sys_msg = SupportMessage(chat_id=chat.id, sender_id=None, sender_role="system",
                             message=_REOPEN_LINE[lang])
    db.add(sys_msg)
    await support_meta.update_meta(db, chat.id, reopened_at=now.isoformat(),
                                   closed_by=None, closed_at=None)
    for other in others:
        await support_meta.update_meta(db, other.id, closed_by="auto", closed_at=now.isoformat())
    await db.commit()
    await db.refresh(sys_msg)
    from routers import support as _support
    _support._cancel_chat_tasks(chat.id)
    for other in others:
        _support._cancel_chat_tasks(other.id)
        if _support._HAS_FIRESTORE:
            try:
                _support.firestore_sync.sync_support_chat(
                    other.id, other.user_id, "", "", None, None, other.subject, "closed")
            except Exception as e:
                logging.warning("[SupportInbox] mirror close of chat %s failed: %s", other.id, e)
    title, body = _REOPEN_PUSH[lang]
    await _mirror_and_push(chat, user, sys_msg, lang,
                           (title, body, {"type": "support_reopened", "chat_id": str(chat.id)}))
    _security_audit_log("ADMIN_SUPPORT_REOPEN", "admin", f"chat_id={chat.id}")
    return {"status": "open", "chat_id": chat.id, "message_id": sys_msg.id,
            "closed_other": [o.id for o in others]}


@router.post("/admin/support/chats/{chat_id}/take", dependencies=[Depends(_require_dispatch_auth)])
async def take_support_chat(chat_id: int, db: AsyncSession = Depends(get_db)):
    """"Tomar el chat": a person takes it from the robot without changing the
    name chosen in "Escribes como" (unlike connect-agent / -supervisor). The
    person sees that someone from support joined and gets the usual push."""
    chat = (await db.execute(select(SupportChat).where(SupportChat.id == chat_id))).scalar_one_or_none()
    if chat is None:
        raise HTTPException(404, "Chat not found")
    if (chat.status or "open") == "closed":
        raise HTTPException(409, "El chat está cerrado: reábrelo primero")
    if (chat.bot_phase or "") == "dispatch_takeover":
        return {"status": "taken", "message_id": None}
    user = (await db.execute(select(User).where(User.id == chat.user_id))).scalar_one_or_none()
    lang = _lang_of(chat, user)
    chat.bot_phase = "dispatch_takeover"
    chat.updated_at = datetime.now(timezone.utc)
    sys_msg = SupportMessage(chat_id=chat.id, sender_id=None, sender_role="system",
                             message=_TAKE_LINE[lang])
    db.add(sys_msg)
    await db.commit()
    await db.refresh(sys_msg)
    from routers import support as _support
    _support._cancel_chat_tasks(chat.id)
    await _mirror_and_push(chat, user, sys_msg, lang, None)
    try:
        await _support._push_support_message(db, chat)
    except Exception as e:
        logging.warning("[SupportInbox] take push for chat %s failed: %s", chat.id, e)
    _security_audit_log("ADMIN_SUPPORT_TAKE", "admin", f"chat_id={chat.id}")
    return {"status": "taken", "message_id": sys_msg.id}
