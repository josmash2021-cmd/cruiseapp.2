"""Support-chat facts that have no column of their own (no schema change):
AppConfig rows, one per chat or per message.

  support_meta:{chat_id}       {"title": {"es","en"}, "closed_by", "closed_at",
                                "reopened_at"} — the topic shown in the app's
                                conversation list and the panel header, who
                                closed it and when support reopened it.
  support_voice:{msg_id}       {"duration", "transcript", "lang"} — a voice
                                note (the message itself is ||ATT||<key>).
  support_case_refs:{chat_id}  {"<bot msg id>": n} — how many similar cases
                                the team solved before were behind a bot reply
                                ("Resuelto como lo hizo el equipo en N casos").

Every reader is fail-soft: an unreadable row is logged and treated as empty.
"""
from __future__ import annotations

import json
import logging
import re
import unicodedata
from datetime import datetime, timezone
from typing import Iterable, Optional

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import AppConfig, SupportMessage

USER_ROLES = ("rider", "driver", "user")

CLOSED_BY = ("robot", "support", "user", "auto")

_ATTACH_PREFIX = "||ATT||"
AUDIO_EXTS = (".m4a", ".aac", ".mp3", ".wav", ".mp4")


def meta_key(chat_id: int) -> str:
    return f"support_meta:{chat_id}"


def voice_key(msg_id: int) -> str:
    return f"support_voice:{msg_id}"


def case_refs_key(chat_id: int) -> str:
    return f"support_case_refs:{chat_id}"


def _load(row: Optional[AppConfig]) -> dict:
    if row is None or not row.value:
        return {}
    try:
        data = json.loads(row.value)
    except (TypeError, ValueError):
        logging.warning("[SupportMeta] unreadable row %s", row.key)
        return {}
    return data if isinstance(data, dict) else {}


async def _rows(db: AsyncSession, keys: list[str]) -> dict[str, dict]:
    if not keys:
        return {}
    out: dict[str, dict] = {}
    for i in range(0, len(keys), 400):
        chunk = keys[i:i + 400]
        for row in (await db.execute(
            select(AppConfig).where(AppConfig.key.in_(chunk))
        )).scalars().all():
            out[row.key] = _load(row)
    return out


async def _write(db: AsyncSession, key: str, data: dict, description: str) -> None:
    """Upsert one row (no commit: the caller owns the transaction)."""
    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == key).with_for_update()
    )).scalar_one_or_none()
    value = json.dumps(data, ensure_ascii=False)
    if row is None:
        db.add(AppConfig(key=key, value=value, description=description))
    else:
        row.value = value


# ── Per-chat meta ─────────────────────────────────────────────────────────

async def metas(db: AsyncSession, chat_ids: Iterable[int]) -> dict[int, dict]:
    ids = sorted({int(c) for c in chat_ids})
    rows = await _rows(db, [meta_key(c) for c in ids])
    return {c: rows.get(meta_key(c), {}) for c in ids}


async def update_meta(db: AsyncSession, chat_id: int, **fields) -> dict:
    """Merge ``fields`` into the chat's meta row (None removes a field).
    No commit."""
    key = meta_key(chat_id)
    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == key).with_for_update()
    )).scalar_one_or_none()
    data = _load(row)
    for k, v in fields.items():
        if v is None:
            data.pop(k, None)
        else:
            data[k] = v
    value = json.dumps(data, ensure_ascii=False)
    if row is None:
        db.add(AppConfig(key=key, value=value, description="Chat de soporte: tema, cierre, reapertura"))
    else:
        row.value = value
    return data


async def mark_closed(db: AsyncSession, chat_id: int, by: str, at: Optional[datetime] = None) -> None:
    """Who closed the chat and when (robot = inactivity, support = the panel,
    user = the person, auto = idle restart). Best effort: a failure here never
    blocks a close. Commits."""
    if by not in CLOSED_BY:
        by = "auto"
    try:
        await update_meta(db, chat_id, closed_by=by,
                          closed_at=(at or datetime.now(timezone.utc)).isoformat())
        await db.commit()
    except Exception as e:
        logging.warning("[SupportMeta] close marker for chat %s failed: %s", chat_id, e)
        try:
            await db.rollback()
        except Exception:
            pass


def reopened_at(meta: dict) -> Optional[datetime]:
    raw = (meta or {}).get("reopened_at")
    if not raw:
        return None
    try:
        dt = datetime.fromisoformat(str(raw))
    except ValueError:
        return None
    return dt if dt.tzinfo else dt.replace(tzinfo=timezone.utc)


# ── Topic of a chat ───────────────────────────────────────────────────────
# Deterministic (no model call per chat): the first matching topic in this
# order wins. Accents are folded before matching.

_TOPICS: list[tuple[tuple[str, ...], str, str]] = [
    (("bug report",), "Reporte de error", "Bug report"),
    (("accidente", "accident", "choque", "crash", "insegur", "unsafe", "peligro",
      "acoso", "harass", "seguridad", "safety", "police", "policia"),
     "Seguridad", "Safety"),
    (("olvid", "forgot", "left my", "lost my", "perdi mi", "deje mi", "objeto", "lost item"),
     "Objeto olvidado", "Lost item"),
    (("cancelacion", "cancellation fee", "cancel fee", "cobro de cancel", "cargo de cancel",
      "cobraron por cancelar", "charged for cancel"),
     "Cobro de cancelación", "Cancellation fee"),
    (("no llego", "nunca llego", "never came", "never arrived", "didn't arrive",
      "didnt arrive", "did not arrive", "no aparecio", "never showed", "no vino"),
     "Conductor no llegó", "Driver didn't arrive"),
    (("pasajero no", "rider no", "rider didn't", "no show", "no-show", "no sale",
      "no salio", "no aparece el pasajero"),
     "Pasajero no llegó", "Rider no-show"),
    (("reembolso", "refund", "devolu", "money back", "devuelvan"),
     "Reembolso", "Refund"),
    (("tiempo de espera", "wait fee", "waiting fee", "cargo de espera", "cobro de espera"),
     "Tiempo de espera", "Wait time"),
    (("propina", "tip "), "Propina", "Tip"),
    (("tarjeta", "card", "apple pay", "google pay", "metodo de pago", "payment method"),
     "Tarjeta o pago", "Card or payment"),
    (("cobr", "charge", "cargo", "precio", "price", "tarifa", "fare", "caro", "expensive"),
     "Cobro del viaje", "Trip charge"),
    (("banco", "bank", "payout", "deposito", "deposit", "pago semanal", "ganancia",
      "earning", "cashout", "cash out"),
     "Pagos al conductor", "Driver payouts"),
    (("reserva", "reservation", "scheduled", "programad", "agendad"),
     "Reserva", "Reservation"),
    (("aeropuerto", "airport", "terminal", "vuelo", "flight"),
     "Viaje al aeropuerto", "Airport ride"),
    (("licencia", "license", "seguro", "insurance", "registracion", "registration",
      "inspeccion", "inspection", "documento", "document", "antecedentes", "background"),
     "Documentos", "Documents"),
    (("aprob", "approv", "activar", "activate", "lista de espera", "waitlist", "revision",
      "review", "verific"),
     "Activar mi cuenta", "Account approval"),
    (("vehiculo", "vehicle", "carro", " car ", "auto ", "placa", "plate", "categoria", "tier"),
     "Mi vehículo", "My vehicle"),
    (("foto", "photo", "selfie", "picture"), "Foto de perfil", "Profile photo"),
    (("promo", "codigo", "code", "descuento", "discount", "cupon", "coupon", "referido", "referral"),
     "Promoción o código", "Promo or code"),
    (("no puedo conectar", "can't go online", "cant go online", "no me deja conectar",
      "en linea", "go online", "conectarme"),
     "No puedo conectarme", "Can't go online"),
    (("contrasena", "password", "login", "iniciar sesion", "sign in", "log in", "cuenta bloqueada",
      "account locked", "eliminar mi cuenta", "delete my account", "correo", "email", "telefono",
      "phone number"),
     "Mi cuenta", "My account"),
    (("error", "no funciona", "doesn't work", "not working", "se cierra", "crash", "app",
      "aplicacion", "bug"),
     "Problema con la app", "App problem"),
    (("conductor", "driver", "chofer", "grosero", "rude"),
     "Sobre mi conductor", "About my driver"),
    (("viaje", "trip", "ride", "carrera"), "Sobre un viaje", "About a trip"),
]

FALLBACK_TITLE = {"es": "Soporte", "en": "Support"}


def fold(text: str) -> str:
    t = unicodedata.normalize("NFD", text or "")
    t = "".join(ch for ch in t if unicodedata.category(ch) != "Mn")
    return re.sub(r"\s+", " ", t.lower())


def topic_of(texts: Iterable[str]) -> Optional[dict]:
    """The topic of a conversation from the person's first messages, or None
    when nothing says what it is about yet."""
    blob = " " + " ".join(fold(t) for t in texts if t and not t.startswith(_ATTACH_PREFIX)) + " "
    if not blob.strip():
        return None
    for keys, es, en in _TOPICS:
        if any(k in blob for k in keys):
            return {"es": es, "en": en}
    return None


_TITLE_SAMPLE = 5


async def titles(db: AsyncSession, chat_ids: Iterable[int],
                 meta: Optional[dict[int, dict]] = None) -> dict[int, dict]:
    """{chat_id: {"es","en"}} for every chat. Derived once from the person's
    first messages and cached in the chat's meta row (a chat that only said
    "hola" so far is asked again next time, until it has five messages)."""
    ids = sorted({int(c) for c in chat_ids})
    if not ids:
        return {}
    meta = meta if meta is not None else await metas(db, ids)
    out: dict[int, dict] = {}
    missing = []
    for c in ids:
        t = (meta.get(c) or {}).get("title")
        if isinstance(t, dict) and t.get("es") and t.get("en"):
            out[c] = {"es": str(t["es"]), "en": str(t["en"])}
        else:
            missing.append(c)
    if missing:
        ranked = select(
            SupportMessage.chat_id.label("cid"),
            SupportMessage.message.label("msg"),
            func.row_number().over(
                partition_by=SupportMessage.chat_id,
                order_by=SupportMessage.id.asc()).label("rn"),
        ).where(SupportMessage.chat_id.in_(missing),
                SupportMessage.sender_role.in_(USER_ROLES)).subquery()
        firsts: dict[int, list[str]] = {}
        for cid, msg, _rn in (await db.execute(
            select(ranked.c.cid, ranked.c.msg, ranked.c.rn)
            .where(ranked.c.rn <= _TITLE_SAMPLE)
            .order_by(ranked.c.cid, ranked.c.rn)
        )).all():
            firsts.setdefault(int(cid), []).append(msg or "")
        wrote = False
        for c in missing:
            texts = firsts.get(c, [])
            found = topic_of(texts)
            out[c] = found or dict(FALLBACK_TITLE)
            if found or len(texts) >= _TITLE_SAMPLE:
                try:
                    await update_meta(db, c, title=out[c])
                    wrote = True
                except Exception as e:
                    logging.warning("[SupportMeta] title cache for chat %s failed: %s", c, e)
        if wrote:
            try:
                await db.commit()
            except Exception as e:
                logging.warning("[SupportMeta] title cache commit failed: %s", e)
                await db.rollback()
    return out


def title_for(titles_by_chat: dict[int, dict], chat_id: int, lang: str) -> str:
    t = titles_by_chat.get(chat_id) or FALLBACK_TITLE
    return t["es"] if (lang or "es").lower().startswith("es") else t["en"]


# ── Voice notes ───────────────────────────────────────────────────────────

def is_audio_key(text_or_key: str) -> bool:
    raw = text_or_key or ""
    if raw.startswith(_ATTACH_PREFIX):
        raw = raw[len(_ATTACH_PREFIX):]
    return raw.split("?")[0].strip().lower().endswith(AUDIO_EXTS)


async def voices(db: AsyncSession, msg_ids: Iterable[int]) -> dict[int, dict]:
    ids = sorted({int(m) for m in msg_ids})
    rows = await _rows(db, [voice_key(m) for m in ids])
    return {m: rows[voice_key(m)] for m in ids if voice_key(m) in rows}


async def save_voice(db: AsyncSession, msg_id: int, duration: float, transcript: str, lang: str) -> None:
    """No commit."""
    await _write(db, voice_key(msg_id),
                 {"duration": round(float(duration), 1), "transcript": transcript or "", "lang": lang},
                 "Nota de voz del chat de soporte")


# ── Learned cases behind a bot reply ──────────────────────────────────────

async def case_refs(db: AsyncSession, chat_id: int) -> dict[int, int]:
    rows = await _rows(db, [case_refs_key(chat_id)])
    out: dict[int, int] = {}
    for k, v in (rows.get(case_refs_key(chat_id)) or {}).items():
        try:
            out[int(k)] = int(v)
        except (TypeError, ValueError):
            continue
    return out


async def add_case_ref(db: AsyncSession, chat_id: int, msg_id: int, n: int) -> None:
    """No commit."""
    key = case_refs_key(chat_id)
    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == key).with_for_update()
    )).scalar_one_or_none()
    data = _load(row)
    data[str(int(msg_id))] = int(n)
    # A chat never needs more than its last 200 replies marked.
    if len(data) > 200:
        for k in sorted(data, key=lambda x: int(x))[:-200]:
            data.pop(k, None)
    value = json.dumps(data)
    if row is None:
        db.add(AppConfig(key=key, value=value, description="Casos del equipo usados por el robot"))
    else:
        row.value = value
