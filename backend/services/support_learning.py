"""The support robot learns from how the team answered (owner 2026-12-14,
drawing https://claude.ai/artifact/WScY7v9wH9VSBf8uEviVkE).

Every night the scheduler leader reads the CLOSED chats of the last 90 days
in which a person of the team wrote (sender_role='dispatch'), strips every
personal detail (names, phones, emails, street addresses, plates, card
digits, long numbers) and keeps two AppConfig rows:

  support_learning:playbook  how the team resolves each kind of problem,
                             distilled by the same OpenAI model, in Spanish
                             and English
  support_learning:cases     up to 300 anonymized cases (problem summary,
                             what the team did, outcome) + a keyword index

At reply time `retrieve()` finds the cases most like what the person wrote
(keyword overlap + character trigrams, no paid embedding API) and
`prompt_block()` hands the 3 best and the matching playbook items to the
model as EXAMPLES of approach — never as facts about the person in the chat.

If the job or OpenAI fails, the previous rows stay as they are (a warning in
the log, never a half-written playbook).
"""
from __future__ import annotations

import asyncio
import json
import logging
import re
import time
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Iterable, Optional

from sqlalchemy import select

from models.database import AppConfig, SessionLocal, SupportChat, SupportMessage, User
from services.support_meta import fold

PLAYBOOK_KEY = "support_learning:playbook"
CASES_KEY = "support_learning:cases"
LAST_RUN_KEY = "support_learning:last_run"

LOOKBACK_DAYS = 90
MAX_CASES = 300
MAX_CHATS = 600
TOP_K = 3
MIN_SCORE = 0.16
CHUNK = 30                      # cases per distill call
RUN_HOUR_LOCAL = 3              # 3 AM Florida time
TICK_SECONDS = 600
USER_ROLES = ("rider", "driver", "user")

_ATT = "||ATT||"

# ── Anonymizer ────────────────────────────────────────────────────────────

_EMAIL = re.compile(r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+")
_URL = re.compile(r"https?://\S+|www\.\S+", re.I)
_CARD_TAIL = re.compile(
    r"(?:•{2,}|\*{2,}|x{3,}|ending in|ends in|terminada en|termina en|terminación)\s*\d{4}", re.I)
_CARD = re.compile(r"\b(?:\d[ -]?){13,19}\b")
_PHONE = re.compile(r"(?<![\w$])(?:\+?1[\s.-]?)?\(?\d{3}\)?[\s.-]?\d{3}[\s.-]?\d{4}(?!\d)")
_STREET_WORDS = (
    "street|st|avenue|ave|av|boulevard|blvd|road|rd|drive|dr|lane|ln|way|court|ct|"
    "place|pl|parkway|pkwy|highway|hwy|terrace|ter|circle|cir|trail|trl|"
    "calle|avenida|carretera|camino")
_ADDRESS = re.compile(
    r"(?<![$\d.,])\b\d{1,6}\s+(?:[NSEW]\.?\s+|(?:north|south|east|west|nw|ne|sw|se)\s+)?"
    r"(?:(?!\d+\s)[\w'.-]+\s+){0,4}?(?:" + _STREET_WORDS + r")\b\.?"
    r"(?:\s*(?:#|apt\.?|apto\.?|unit|suite|ste\.?)\s*\w+)?", re.I)
_ADDRESS_ES = re.compile(r"\b(?:calle|avenida|av\.)\s+[\w'. -]{1,40}?\s+#?\d{1,6}\b", re.I)
_ZIP = re.compile(r"\b(?:[A-Z]{2}\s+)?\d{5}(?:-\d{4})\b|\b[A-Z]{2}\s+\d{5}\b")
_LONG_NUMBER = re.compile(r"\b\d{7,}\b")
_PLATE_CTX = re.compile(r"\b(placa|plate|tag)(?:\s+(?:is|es|number|número|numero|no\.?|#))?\s*[:#-]?\s*(?=[A-Za-z0-9-]*\d)[A-Za-z0-9-]{2,8}\b", re.I)
_PLATE_TOKEN = re.compile(r"\b[A-Za-z0-9-]{5,8}\b")
_PLATE_SPACED = re.compile(r"\b[A-Z]{2,4}[ -]\d{3,4}\b")
# Plate-shaped tokens that are words people write ("10min", "covid19").
_PLATE_SAFE = re.compile(
    r"^(?:\d+(?:am|pm|min|mins|mi|km|h|hr|hrs|th|st|nd|rd|s|x)|covid\d+|mp[34]|ios\d+|\d+[a-z]?)$", re.I)
_TITLED = re.compile(r"\b(?:Sr|Sra|Srta|Mr|Mrs|Ms|Miss|Don|Doña|Dña)\.?\s+[A-ZÁÉÍÓÚÑ][\w'-]+")
# A name right after a greeting or an introduction ("Hola José", "my name is
# Ana"). The lead words match in any case; the name must be Capitalized.
_NAME_INTRO = re.compile(
    r"\b((?i:me llamo|mi nombre es|my name is|soy|i am|i'm|hola|hello|hi|hey|buenos días|buenas tardes|"
    r"buenas noches|gracias|thanks|thank you))\s*,?\s+([A-ZÁÉÍÓÚÑ][a-záéíóúñ'-]+)(\s+[A-ZÁÉÍÓÚÑ][a-záéíóúñ'-]+)?")
# Words a name pass must never remove (brand, place and product words that
# are also someone's name somewhere).
_KEEP = {
    "cruise", "lyft", "uber", "miami", "florida", "alabama", "orlando", "tampa", "kissimmee",
    "vip", "premium", "standard", "comfort", "compact", "electric", "stripe", "apple", "google",
    "android", "iphone", "visa", "mastercard", "amex", "paypal", "zelle", "waze", "maps",
    "lunes", "martes", "miercoles", "jueves", "viernes", "sabado", "domingo",
    "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
    "hola", "gracias", "soporte", "support", "robot", "equipo", "team",
}
_GREETING_WORDS = {"buenos", "buenas", "dias", "tardes", "noches", "por", "favor",
                   "senor", "senora", "sir", "madam", "there", "team", "equipo", "todos",
                   "conductor", "driver", "pasajero", "rider", "nuevo", "nueva", "new"}


def _is_plate(tok: str) -> bool:
    if _PLATE_SAFE.match(tok):
        return False
    letters = sum(ch.isalpha() for ch in tok)
    digits = sum(ch.isdigit() for ch in tok)
    return letters >= 1 and digits >= 2


def anonymize(text: str, names: Iterable[str] = (), cap_names: Iterable[str] = ()) -> str:
    """Strip personal details from one message: emails, links, card digits,
    phones, street addresses, ZIPs, long numbers, plates, titled names, names
    after a greeting or an introduction, the names of the people of the chat
    (``names``, any case) and any known name written Capitalized
    (``cap_names``). What is left is safe to keep and to send to the model."""
    if not text:
        return ""
    t = text
    t = _EMAIL.sub("[email]", t)
    t = _URL.sub("[link]", t)
    t = _CARD_TAIL.sub("[card]", t)
    t = _CARD.sub("[card]", t)
    t = _ADDRESS.sub("[address]", t)
    t = _ADDRESS_ES.sub("[address]", t)
    t = _PHONE.sub("[phone]", t)
    t = _ZIP.sub("[zip]", t)
    t = _LONG_NUMBER.sub("[number]", t)
    t = _PLATE_CTX.sub(lambda m: f"{m.group(1)} [plate]", t)
    t = _PLATE_SPACED.sub("[plate]", t)
    t = _PLATE_TOKEN.sub(lambda m: "[plate]" if _is_plate(m.group(0)) else m.group(0), t)
    t = _TITLED.sub("[name]", t)

    def _intro(m: re.Match) -> str:
        if fold(m.group(2)) in _KEEP or fold(m.group(2)) in _GREETING_WORDS:
            return m.group(0)
        return f"{m.group(1)} [name]"
    t = _NAME_INTRO.sub(_intro, t)

    own = {fold(n) for n in names if n and len(n.strip()) >= 2} - _KEEP - _STOP
    capped = {fold(n) for n in cap_names if n and len(n.strip()) >= 3} - _KEEP - _STOP - _GREETING_WORDS
    if own or capped:
        def _known(m: re.Match) -> str:
            w = m.group(0)
            f = fold(w)
            if f in own or (f in capped and w[:1].isupper()):
                return "[name]"
            return w
        t = re.sub(r"[A-Za-zÁÉÍÓÚÑáéíóúñü'-]{2,}", _known, t)
    t = re.sub(r"(\[name\])(\s+\[name\])+", r"\1", t)
    return t


# ── Keywords and similarity ───────────────────────────────────────────────

_STOP = set("""
a al algo alguien ante antes aqui asi aun bien cada como con contra cual cuando de del desde
donde dos el ella ellos en entre era es esa ese eso esta estaba estan estar este esto fue
gracias ha hace hacer hay hola le les lo los mas me mi mis mucho muy nada ni no nos o otra otro
para pero poco por porque que quiero se ser si sin sobre solo son su sus tambien te tengo ti tu
tus un una uno unos ya yo the and for you your are was were this that with have has had not but
from they them what when where which who will would can could should please hi hello thanks
thank just get got its it's i'm im me my we our us to of in on at by an or be is am do did does
ok okay yes buenas buenos dias tardes noches favor
""".split())


def keywords(text: str) -> list[str]:
    words = re.findall(r"[a-z0-9ñ]+", fold(text))
    out = []
    for w in words:
        if len(w) < 3 or w in _STOP or w.isdigit():
            continue
        # Light stemming so cobraron/cobro/cobrar and charged/charge meet.
        stem = w[:4]
        if stem not in out:
            out.append(stem)
    return out


def _trigrams(text: str) -> set[str]:
    t = " " + re.sub(r"[^a-z0-9ñ ]+", " ", fold(text)) + " "
    t = re.sub(r"\s+", " ", t)
    return {t[i:i + 3] for i in range(len(t) - 2)}


def similarity(query: str, case: dict) -> float:
    q_kw = set(keywords(query))
    c_kw = set(case.get("k") or [])
    if not q_kw or not c_kw:
        return 0.0
    kw = len(q_kw & c_kw) / (len(q_kw) * len(c_kw)) ** 0.5
    q_tri = _trigrams(query)
    c_tri = _trigrams(f"{case.get('problem_es', '')} {case.get('problem_en', '')}")
    tri = len(q_tri & c_tri) / max(1, len(q_tri | c_tri))
    return round(0.7 * min(1.0, kw) + 0.3 * tri, 4)


# ── Stored rows (cached in-process: one DB read per 10 min per worker) ────

_cache: dict[str, Any] = {"at": 0.0, "cases": None, "playbook": None}
_CACHE_SECONDS = 600


def _load_json(row: Optional[AppConfig]) -> dict:
    if row is None or not row.value:
        return {}
    try:
        data = json.loads(row.value)
    except (TypeError, ValueError):
        logging.warning("[SupportLearning] unreadable row %s", row.key)
        return {}
    return data if isinstance(data, dict) else {}


async def load(db=None, fresh: bool = False) -> tuple[list[dict], list[dict]]:
    """(cases, playbook items). Never raises."""
    now = time.monotonic()
    if not fresh and _cache["cases"] is not None and now - _cache["at"] < _CACHE_SECONDS:
        return _cache["cases"], _cache["playbook"]
    try:
        async def _read(s):
            rows = {r.key: r for r in (await s.execute(
                select(AppConfig).where(AppConfig.key.in_([CASES_KEY, PLAYBOOK_KEY]))
            )).scalars().all()}
            return (_load_json(rows.get(CASES_KEY)).get("cases") or [],
                    _load_json(rows.get(PLAYBOOK_KEY)).get("items") or [])
        if db is not None:
            cases, playbook = await _read(db)
        else:
            async with SessionLocal() as s:
                cases, playbook = await _read(s)
    except Exception as e:
        logging.warning("[SupportLearning] reading the learned cases failed: %s", e)
        return _cache["cases"] or [], _cache["playbook"] or []
    cases = [c for c in cases if isinstance(c, dict)]
    playbook = [p for p in playbook if isinstance(p, dict)]
    _cache.update(at=now, cases=cases, playbook=playbook)
    return cases, playbook


def forget_cache() -> None:
    _cache.update(at=0.0, cases=None, playbook=None)


def retrieve(query: str, cases: list[dict], role: Optional[str] = None,
             k: int = TOP_K) -> tuple[list[dict], int]:
    """The ``k`` cases most like ``query`` and how many cases in all are
    similar enough to count (the N of "en N casos parecidos")."""
    if not query or not cases:
        return [], 0
    scored = []
    for c in cases:
        s = similarity(query, c)
        if role and c.get("role") and c.get("role") != role:
            s *= 0.8
        if s >= MIN_SCORE:
            scored.append((s, c))
    scored.sort(key=lambda x: x[0], reverse=True)
    return [c for _, c in scored[:k]], len(scored)


def playbook_for(top: list[dict], playbook: list[dict]) -> list[dict]:
    topics = []
    for c in top:
        t = c.get("topic")
        if t is not None and t not in topics:
            topics.append(t)
    by_id = {p.get("id"): p for p in playbook}
    return [by_id[t] for t in topics if t in by_id]


def _lang_field(item: dict, field: str, lang: str) -> str:
    es = (lang or "es").startswith("es")
    return str(item.get(f"{field}_{'es' if es else 'en'}") or item.get(f"{field}_{'en' if es else 'es'}") or "")


def prompt_block(top: list[dict], playbook: list[dict], lang: str) -> str:
    """The examples the model reads. Explicitly NOT facts about this person."""
    if not top:
        return ""
    lines = [
        "HOW THE TEAM SOLVED SIMILAR CASES — examples of APPROACH only. They "
        "happened to OTHER people: never treat them as facts about this "
        "person, never quote names, amounts, dates or trip details from them, "
        "and never promise what the team did unless the rules above and THIS "
        "person's own data allow it (refunds and credits are still a "
        "specialized agent's call).",
    ]
    for i, c in enumerate(top, 1):
        lines.append(
            f"  Case {i}: problem: {_lang_field(c, 'problem', lang)} | what the team did: "
            f"{_lang_field(c, 'did', lang)} | outcome: {_lang_field(c, 'outcome', lang)}")
    items = playbook_for(top, playbook)
    if items:
        lines.append("TEAM PLAYBOOK for this kind of problem:")
        for p in items[:3]:
            lines.append(f"  - {_lang_field(p, 'topic', lang)}: {_lang_field(p, 'how', lang)}")
    return "\n".join(lines)


async def learned_for(query: str, role: Optional[str], lang: str) -> tuple[str, int]:
    """(prompt block, N similar cases) for a reply. Never raises."""
    try:
        cases, playbook = await load()
        top, n = retrieve(query, cases, role)
        return prompt_block(top, playbook, lang), (n if top else 0)
    except Exception as e:
        logging.warning("[SupportLearning] retrieval failed: %s", e)
        return "", 0


async def team_hint(query: str, role: Optional[str]) -> Optional[dict]:
    """The panel's "Cómo lo resolvió el equipo antes": the playbook item that
    matches this chat best and how many similar cases are behind it."""
    cases, playbook = await load()
    top, n = retrieve(query, cases, role)
    if not top:
        return None
    items = playbook_for(top, playbook)
    best = items[0] if items else None
    return {
        "topic": (best or {}).get("topic_es") or top[0].get("topic_es") or "",
        "how": (best or {}).get("how_es") or top[0].get("did_es") or "",
        "cases": n,
    }


# ── The nightly job ───────────────────────────────────────────────────────

def _transcript(msgs: list[SupportMessage], names: Iterable[str],
                cap_names: Iterable[str] = ()) -> tuple[str, str, str, str]:
    """(language guess, problem text, team text, ending) — anonymized."""
    names, cap_names = list(names), list(cap_names)
    problem, team, convo = [], [], []
    for m in msgs:
        raw = m.message or ""
        if raw.startswith(_ATT):
            body = "[adjunto]"
        else:
            body = anonymize(raw, names, cap_names)[:500]
        role = m.sender_role
        if role in USER_ROLES:
            if not team:
                problem.append(body)
            convo.append(f"Persona: {body}")
        elif role == "dispatch":
            team.append(body)
            convo.append(f"Equipo: {body}")
        elif role == "bot":
            convo.append(f"Robot: {body}")
    text = " ".join(problem)
    es = sum(1 for w in (" de ", " que ", " el ", " la ", " mi ", " no ") if w in f" {text.lower()} ")
    lang = "es" if es >= 2 else "en"
    ending = " / ".join(convo[-3:])
    return lang, " ".join(problem)[:900], " ".join(team)[:1200], ending[:600]


async def _collect(db) -> list[dict]:
    since = datetime.now(timezone.utc) - timedelta(days=LOOKBACK_DAYS)
    team_chats = select(SupportMessage.chat_id).where(SupportMessage.sender_role == "dispatch").distinct()
    chats = (await db.execute(
        select(SupportChat).where(
            SupportChat.status == "closed",
            SupportChat.updated_at >= since,
            SupportChat.id.in_(team_chats),
        ).order_by(SupportChat.updated_at.desc()).limit(MAX_CHATS)
    )).scalars().all()
    if not chats:
        return []
    ids = [c.id for c in chats]
    msgs: dict[int, list[SupportMessage]] = {}
    for m in (await db.execute(
        select(SupportMessage).where(SupportMessage.chat_id.in_(ids))
        .order_by(SupportMessage.chat_id, SupportMessage.id)
    )).scalars().all():
        msgs.setdefault(m.chat_id, []).append(m)
    users = {u.id: u for u in (await db.execute(
        select(User).where(User.id.in_({c.user_id for c in chats}))
    )).scalars().all()}
    # Every name this job could meet, written Capitalized: every account's
    # first and last name (a rider writes about "el conductor Jhon"), the
    # robot names and the names the team wrote with.
    cap_names: set[str] = set()
    for first, last in (await db.execute(select(User.first_name, User.last_name))).all():
        cap_names.update(f"{first or ''} {last or ''}".split())
    for c in chats:
        if c.agent_name:
            cap_names.add(c.agent_name)
        if c.dispatch_persona and c.dispatch_persona not in ("default", "robot", "agent", "supervisor"):
            cap_names.update(c.dispatch_persona.split())
    raw = []
    for c in chats:
        rows = msgs.get(c.id) or []
        if not any(m.sender_role in USER_ROLES for m in rows):
            continue
        u = users.get(c.user_id)
        own = f"{(u.first_name if u else '') or ''} {(u.last_name if u else '') or ''}".split()
        lang, problem, team, ending = _transcript(rows, own, cap_names)
        if not problem.strip() or not team.strip():
            continue
        raw.append({"role": (u.role if u else None) or "rider", "lang": lang,
                    "problem": problem, "team": team, "ending": ending})
    return raw[:MAX_CASES]


_DISTILL_SYSTEM = """You turn anonymized customer-support conversations of a
ride-sharing app (Cruise) into short reusable cases. The text is already
anonymized: placeholders like [name], [phone], [address], [plate], [card]
stand for removed details — never try to restore them, never invent names,
amounts, dates or places. For EVERY input case return, in Spanish AND
English, one short sentence each: the problem, what the team did, and the
outcome. Reply with JSON only: {"cases":[{"i":<input index>,"topic_es":"…",
"topic_en":"…","problem_es":"…","problem_en":"…","did_es":"…","did_en":"…",
"outcome_es":"…","outcome_en":"…"}]}. Topics are 2-4 words ("Cobro de
cancelación" / "Cancellation fee"). Never write "dispatch", "despacho",
"operador", "operator" or "admin": the team is "el equipo" / "the team"."""

_PLAYBOOK_SYSTEM = """You write the support team's playbook for a ride-sharing
app (Cruise) from short anonymized cases. Group the cases by kind of problem
(at most 25 groups) and for each write in Spanish AND English one or two
sentences on HOW the team resolves it — the steps and the tone, never names,
amounts, dates or places. Reply with JSON only: {"items":[{"topic_es":"…",
"topic_en":"…","how_es":"…","how_en":"…","cases":[<case indexes>]}]}. Never
write "dispatch", "despacho", "operador", "operator" or "admin"."""

_BANNED = re.compile(r"\b(dispatch|despacho|operador|operator|admin)\w*", re.I)


def _clean(s: Any, field: str, limit: int = 320) -> str:
    text = re.sub(r"\s+", " ", str(s or "")).strip()
    text = _BANNED.sub("team" if field.endswith("_en") else "equipo", text)
    return anonymize(text)[:limit]


async def _ask_json(system: str, payload: Any, max_tokens: int) -> dict:
    """One JSON answer from the support model. Raises on any failure."""
    from services import openai_support_service as ai
    if ai._PROVIDER != "openai" or ai._openai_client is None:
        raise RuntimeError("no OpenAI client configured")
    kwargs: dict[str, Any] = {}
    if ai._MODEL.startswith(("gpt-5", "o1", "o3", "o4")):
        kwargs.update(max_completion_tokens=max_tokens, reasoning_effort="none")
    else:
        kwargs.update(max_tokens=max_tokens, temperature=0.2)
    resp = await asyncio.wait_for(ai._openai_client.chat.completions.create(
        model=ai._MODEL,
        messages=[{"role": "system", "content": system},
                  {"role": "user", "content": json.dumps(payload, ensure_ascii=False)}],
        response_format={"type": "json_object"},
        timeout=90.0,
        **kwargs,
    ), timeout=120)
    text = (resp.choices[0].message.content or "").strip()
    data = json.loads(text)
    if not isinstance(data, dict):
        raise ValueError("model answered something that is not a JSON object")
    return data


async def distill(raw: list[dict]) -> tuple[list[dict], list[dict]]:
    """(cases, playbook) from the anonymized raw cases. Raises on failure."""
    cases: list[dict] = []
    for start in range(0, len(raw), CHUNK):
        part = raw[start:start + CHUNK]
        data = await _ask_json(_DISTILL_SYSTEM, [
            {"i": start + j, "role": r["role"], "problem": r["problem"],
             "team": r["team"], "ending": r["ending"]} for j, r in enumerate(part)
        ], max_tokens=6000)
        for item in data.get("cases") or []:
            if not isinstance(item, dict):
                continue
            try:
                i = int(item.get("i"))
            except (TypeError, ValueError):
                continue
            if not (0 <= i < len(raw)):
                continue
            case = {f: _clean(item.get(f), f) for f in (
                "topic_es", "topic_en", "problem_es", "problem_en",
                "did_es", "did_en", "outcome_es", "outcome_en")}
            if not (case["problem_es"] or case["problem_en"]) or not (case["did_es"] or case["did_en"]):
                continue
            case.update(i=i, role=raw[i]["role"], lang=raw[i]["lang"])
            cases.append(case)
    if not cases:
        raise ValueError("the model returned no usable case")
    data = await _ask_json(_PLAYBOOK_SYSTEM, [
        {"i": c["i"], "topic": c["topic_es"] or c["topic_en"],
         "problem": c["problem_es"] or c["problem_en"], "did": c["did_es"] or c["did_en"]}
        for c in cases
    ], max_tokens=6000)
    by_i = {c["i"]: c for c in cases}
    playbook = []
    for pid, item in enumerate(data.get("items") or []):
        if not isinstance(item, dict):
            continue
        members = []
        for x in item.get("cases") or []:
            try:
                x = int(x)
            except (TypeError, ValueError):
                continue
            if x in by_i and x not in members:
                members.append(x)
        entry = {"id": pid, "n": len(members),
                 **{f: _clean(item.get(f), f, 400) for f in ("topic_es", "topic_en", "how_es", "how_en")}}
        if not (entry["how_es"] or entry["how_en"]):
            continue
        playbook.append(entry)
        for x in members:
            by_i[x].setdefault("topic", pid)
    if not playbook:
        raise ValueError("the model returned no playbook")
    for c in cases:
        c["k"] = keywords(" ".join(c.get(f, "") for f in (
            "topic_es", "topic_en", "problem_es", "problem_en")))[:40]
        c.pop("i", None)
    return cases[:MAX_CASES], playbook


def build_index(cases: list[dict]) -> dict[str, list[int]]:
    index: dict[str, list[int]] = {}
    for n, c in enumerate(cases):
        for k in c.get("k") or []:
            index.setdefault(k, []).append(n)
    return index


async def _store(db, cases: list[dict], playbook: list[dict]) -> None:
    now = datetime.now(timezone.utc).isoformat()
    values = {
        CASES_KEY: (json.dumps({"updated_at": now, "cases": cases, "index": build_index(cases)},
                               ensure_ascii=False), "Casos anónimos resueltos por el equipo (robot)"),
        PLAYBOOK_KEY: (json.dumps({"updated_at": now, "items": playbook}, ensure_ascii=False),
                       "Cómo resuelve el equipo cada problema (robot)"),
    }
    rows = {r.key: r for r in (await db.execute(
        select(AppConfig).where(AppConfig.key.in_(list(values))).with_for_update()
    )).scalars().all()}
    for key, (value, desc) in values.items():
        if key in rows:
            rows[key].value = value
        else:
            db.add(AppConfig(key=key, value=value, description=desc))
    await db.commit()


async def learn_once() -> dict:
    """Read, anonymize, distill, store. On any failure the previous playbook
    and cases stay and a warning is logged."""
    try:
        async with SessionLocal() as db:
            raw = await _collect(db)
        if not raw:
            logging.info("[SupportLearning] no closed team chats in the last %d days — nothing to learn",
                         LOOKBACK_DAYS)
            return {"cases": 0, "playbook": 0, "kept_previous": True}
        cases, playbook = await distill(raw)
        async with SessionLocal() as db:
            await _store(db, cases, playbook)
        forget_cache()
        logging.info("[SupportLearning] learned %d cases and %d playbook items from %d chats",
                     len(cases), len(playbook), len(raw))
        return {"cases": len(cases), "playbook": len(playbook), "kept_previous": False}
    except Exception as e:
        logging.warning("[SupportLearning] nightly learning failed, previous playbook kept: %s", e)
        return {"cases": 0, "playbook": 0, "kept_previous": True, "error": type(e).__name__}


def _local_now() -> datetime:
    from zoneinfo import ZoneInfo
    return datetime.now(ZoneInfo("America/New_York"))


async def _ran_today(db, day: str) -> bool:
    row = (await db.execute(select(AppConfig).where(AppConfig.key == LAST_RUN_KEY))).scalar_one_or_none()
    return bool(row and row.value == day)


async def _mark_run(db, day: str) -> None:
    row = (await db.execute(
        select(AppConfig).where(AppConfig.key == LAST_RUN_KEY).with_for_update()
    )).scalar_one_or_none()
    if row is None:
        db.add(AppConfig(key=LAST_RUN_KEY, value=day, description="Última noche que el robot aprendió"))
    else:
        row.value = day
    await db.commit()


async def learning_loop(is_leader: Callable[[], bool]) -> None:
    """Leader only, once a night after 3 AM Florida time (and on the first
    leader tick of a day it was missed)."""
    await asyncio.sleep(120)
    while True:
        try:
            if is_leader():
                now = _local_now()
                day = now.date().isoformat()
                if now.hour >= RUN_HOUR_LOCAL:
                    async with SessionLocal() as db:
                        done = await _ran_today(db, day)
                    if not done:
                        # Marked first: a crash mid-run never loops every tick.
                        async with SessionLocal() as db:
                            await _mark_run(db, day)
                        await learn_once()
        except asyncio.CancelledError:
            raise
        except Exception as e:
            logging.warning("[SupportLearning] tick failed: %s", e)
        await asyncio.sleep(TICK_SECONDS)
