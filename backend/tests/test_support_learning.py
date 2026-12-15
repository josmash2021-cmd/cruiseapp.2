"""The robot learns from how the team answered (owner 2026-12-14, drawing
https://claude.ai/artifact/WScY7v9wH9VSBf8uEviVkE): a nightly leader job
anonymizes the closed chats a person of the team answered, keeps a playbook
and up to 300 cases, and each reply gets the 3 most similar cases as
EXAMPLES. The panel shows "Resuelto como lo hizo el equipo en N casos".
No real OpenAI call here: the model is faked.
"""
import json
from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import select

import routers.support as support
from models.database import AppConfig, SupportChat, SupportMessage, User
from services import openai_support_service as ai_svc
from services import support_learning as learning
from services import support_meta
from tests.conftest import _make_auth_headers

pytestmark = pytest.mark.asyncio
NOW = datetime.now(timezone.utc)


@pytest.fixture(autouse=True)
def _fresh_cache():
    learning.forget_cache()
    yield
    learning.forget_cache()


# ── Anonymizer ──────────────────────────────────────────────────────────

def test_anonymizer_strips_every_personal_detail():
    text = ("Hola José, soy Lisbeth Tosta. Me cobraron $5 en 918 NW 7th Ave, Fort Lauderdale, FL 33311. "
            "Llámame al (305) 555-0142 o escribe a lisbeth.t@gmail.com. Placa ABC1234, "
            "mi tarjeta termina en 4242 y la otra es 4242 4242 4242 4242. "
            "El conductor Jhon nunca llegó. Cuenta 123456789.")
    out = learning.anonymize(text, names=["Lisbeth", "Tosta"], cap_names=["Jhon", "Rosa"])
    for leaked in ("José", "Lisbeth", "Tosta", "918 NW 7th Ave", "33311", "555-0142", "(305)",
                   "lisbeth.t@gmail.com", "ABC1234", "4242", "Jhon", "123456789"):
        assert leaked not in out, (leaked, out)
    for kept in ("$5", "conductor", "nunca llegó", "Fort Lauderdale"):
        assert kept in out, (kept, out)
    assert "[address]" in out and "[phone]" in out and "[email]" in out and "[plate]" in out and "[card]" in out


def test_anonymizer_keeps_ordinary_words():
    out = learning.anonymize("i am waiting 10min for the driver in a 2019 Toyota at the airport",
                             cap_names=["Rosa", "Flores"])
    assert out == "i am waiting 10min for the driver in a 2019 Toyota at the airport"
    # A common word that is also a last name stays when it is not Capitalized.
    assert learning.anonymize("compré flores", cap_names=["Flores"]) == "compré flores"
    assert learning.anonymize("Hablé con Flores", cap_names=["Flores"]) == "Hablé con [name]"


# ── Retrieval ───────────────────────────────────────────────────────────

def _case(topic_es, problem_es, did_es, role="rider", topic=0):
    c = {"topic_es": topic_es, "topic_en": topic_es, "problem_es": problem_es, "problem_en": "",
         "did_es": did_es, "did_en": did_es, "outcome_es": "resuelto", "outcome_en": "solved",
         "role": role, "topic": topic}
    c["k"] = learning.keywords(f"{topic_es} {problem_es}")
    return c


CASES = [
    _case("Cobro de cancelación", "Le cobraron la cancelación y el conductor nunca llegó al punto",
          "Se revisó el viaje y se devolvió el cargo de cancelación", topic=0),
    _case("Cobro de cancelación", "Cobro de $5 por cancelar cuando el conductor no llegó",
          "Se devolvió el cargo y se le ofreció otro conductor", topic=0),
    _case("Objeto olvidado", "Olvidó su teléfono en el carro", "Se contactó al conductor", topic=1),
    _case("Documentos", "No puede subir la licencia", "Se le pidió la foto por el chat", role="driver", topic=2),
]
PLAYBOOK = [
    {"id": 0, "n": 11, "topic_es": "Cobro de cancelación", "topic_en": "Cancellation fee",
     "how_es": "Si el conductor marcó llegó lejos del punto se devuelve el cargo.",
     "how_en": "If the driver marked arrived far from the pickup, the fee is refunded."},
    {"id": 1, "n": 3, "topic_es": "Objeto olvidado", "topic_en": "Lost item",
     "how_es": "Se contacta al conductor.", "how_en": "The driver is contacted."},
]


def test_retrieval_picks_the_similar_cases():
    top, n = learning.retrieve("me cobraron 5 dólares de cancelación y el conductor nunca llegó", CASES, "rider")
    assert n == 2 and len(top) == 2
    assert all(c["topic_es"] == "Cobro de cancelación" for c in top)
    top, n = learning.retrieve("dejé mi teléfono olvidado en el carro", CASES, "rider")
    assert top and top[0]["topic_es"] == "Objeto olvidado"
    assert learning.retrieve("buenas tardes", CASES, "rider") == ([], 0)


def test_prompt_block_says_examples_never_facts():
    top, _ = learning.retrieve("me cobraron la cancelación y el conductor no llegó", CASES, "rider")
    block = learning.prompt_block(top, PLAYBOOK, "es")
    assert "examples of APPROACH only" in block and "OTHER people" in block
    assert "never treat them as facts about this" in block
    assert "Se devolvió el cargo" in block
    assert "Si el conductor marcó llegó lejos del punto" in block      # the matching playbook item
    assert "Se contacta al conductor" not in block                       # an unrelated one stays out
    assert learning.prompt_block([], PLAYBOOK, "es") == ""


async def _store(db, cases=CASES, playbook=PLAYBOOK):
    db.add(AppConfig(key=learning.CASES_KEY, value=json.dumps({"cases": cases})))
    db.add(AppConfig(key=learning.PLAYBOOK_KEY, value=json.dumps({"items": playbook})))
    await db.commit()


async def test_the_reply_gets_the_cases_and_the_chip_count(db, test_rider, monkeypatch):
    rider, _ = test_rider
    await _store(db)
    seen = {}

    async def _fake_llm(messages, ctx):
        seen["ctx"] = ctx
        return {"response": "Siento que te cobraran los $5. Ya pedí la devolución.", "escalate": False}
    monkeypatch.setattr(ai_svc, "generate_support_response", _fake_llm)
    chat = SupportChat(user_id=rider.id, status="open", bot_phase="agent_active", locale="es", agent_name="Sofia")
    db.add(chat)
    await db.commit()
    await db.refresh(chat)
    db.add(SupportMessage(chat_id=chat.id, sender_id=rider.id, sender_role="rider",
                          message="me cobraron $5 de cancelación"))
    db.add(SupportMessage(chat_id=chat.id, sender_id=rider.id, sender_role="rider",
                          message="y el conductor nunca llegó"))
    await db.commit()
    resp, _ = await support._generate_ai_response(
        chat, "me cobraron $5 de cancelación\ny el conductor nunca llegó", "Test", "Sofia", db)
    assert resp.startswith("Siento")
    assert "HOW THE TEAM SOLVED SIMILAR CASES" in seen["ctx"]["learned"]
    assert seen["ctx"]["batch_count"] == 2
    assert chat._learned_cases == 2
    text = ai_svc._format_user_context(seen["ctx"])
    assert "sent 2 messages in a row" in text and "HOW THE TEAM SOLVED SIMILAR CASES" in text


async def test_the_chip_reaches_the_panel(client, db, test_rider, monkeypatch):
    """The count is stored with the bot message (AppConfig, no schema change)
    and the panel's message list carries it as team_cases."""
    rider, _ = test_rider
    monkeypatch.setattr(support, "_BOT_READ_SETTLE_SECONDS", 0.01)
    chat = SupportChat(user_id=rider.id, status="open", bot_phase="agent_active", locale="es", agent_name="Sofia")
    db.add(chat)
    await db.commit()
    await db.refresh(chat)
    m = SupportMessage(chat_id=chat.id, sender_id=rider.id, sender_role="rider", message="me cobraron")
    db.add(m)
    await db.commit()
    await db.refresh(m)

    async def _gen(chat_, user_msg, user_name, db_):
        return [{"role": "bot", "message": "Ya pedí la devolución.", "sender_name": "Sofia", "cases": 11}]
    monkeypatch.setattr(support, "_generate_bot_replies", _gen)
    await support._background_bot_reply(chat.id, m.message, "Test", "agent_active", anchor_msg_id=m.id)

    r = await client.get(f"/support/chats/{chat.id}/messages/dispatch",
                         headers=_make_auth_headers("test-dispatch-key"))
    bot = [x for x in r.json() if x["sender_role"] == "bot"]
    assert bot and bot[0]["team_cases"] == 11
    assert "team_cases" not in [x for x in r.json() if x["sender_role"] == "rider"][0]


async def test_context_shows_how_the_team_solved_it(client, db, test_rider):
    rider, _ = test_rider
    await _store(db)
    chat = SupportChat(user_id=rider.id, status="open", bot_phase="agent_active", locale="es")
    db.add(chat)
    await db.commit()
    await db.refresh(chat)
    db.add(SupportMessage(chat_id=chat.id, sender_id=rider.id, sender_role="rider",
                          message="me cobraron la cancelación y el conductor no llegó"))
    await db.commit()
    r = await client.get(f"/admin/support/chats/{chat.id}/context",
                         headers=_make_auth_headers("test-dispatch-key"))
    assert r.status_code == 200, r.text
    team = r.json()["team"]
    assert team["how"].startswith("Si el conductor marcó") and team["cases"] == 2


# ── The nightly job ─────────────────────────────────────────────────────

async def _closed_team_chat(db, user, msgs, days_ago=3):
    chat = SupportChat(user_id=user.id, status="closed", bot_phase="dispatch_takeover", locale="es",
                       updated_at=NOW - timedelta(days=days_ago))
    db.add(chat)
    await db.commit()
    await db.refresh(chat)
    for role, text in msgs:
        db.add(SupportMessage(chat_id=chat.id, sender_id=user.id if role == "rider" else None,
                              sender_role=role, message=text))
    await db.commit()
    return chat


async def test_learn_once_anonymizes_distills_and_stores(db, test_rider, monkeypatch):
    rider, _ = test_rider
    rider.first_name, rider.last_name = "Lisbeth", "Tosta"
    await db.commit()
    await _closed_team_chat(db, rider, [
        ("rider", "Hola, soy Lisbeth, me cobraron $5 y mi conductor nunca llegó. Mi teléfono es 305-555-0142"),
        ("dispatch", "Hola Lisbeth, ya revisé tu viaje: el conductor marcó llegó lejos. Te devolví los $5."),
        ("rider", "gracias"),
    ])
    # Not learned from: no person of the team wrote / still open / too old.
    await _closed_team_chat(db, rider, [("rider", "hola"), ("bot", "¿En qué te ayudo?")])
    await _closed_team_chat(db, rider, [("rider", "viejo"), ("dispatch", "ok")], days_ago=120)
    sent = []

    async def _fake_ask(system, payload, max_tokens):
        sent.append(json.dumps(payload, ensure_ascii=False))
        if "playbook" in system:
            return {"items": [{"topic_es": "Cobro de cancelación", "topic_en": "Cancellation fee",
                               "how_es": "Se revisa el viaje y se devuelve el cargo.",
                               "how_en": "The trip is reviewed and the fee refunded.", "cases": [0]}]}
        return {"cases": [{"i": 0, "topic_es": "Cobro de cancelación", "topic_en": "Cancellation fee",
                           "problem_es": "Le cobraron $5 y el conductor no llegó", "problem_en": "Charged $5, driver never came",
                           "did_es": "Se revisó el viaje y se devolvió el cargo", "did_en": "Reviewed the trip, refunded the fee",
                           "outcome_es": "La persona agradeció", "outcome_en": "The person thanked"}]}
    monkeypatch.setattr(learning, "_ask_json", _fake_ask)

    out = await learning.learn_once()
    assert out == {"cases": 1, "playbook": 1, "kept_previous": False}
    # What went to the model is anonymized.
    assert sent and all("Lisbeth" not in s and "305-555-0142" not in s for s in sent)
    rows = {r.key: json.loads(r.value) for r in (await db.execute(
        select(AppConfig).where(AppConfig.key.in_([learning.CASES_KEY, learning.PLAYBOOK_KEY])))).scalars().all()}
    case = rows[learning.CASES_KEY]["cases"][0]
    assert case["topic"] == 0 and case["role"] == "rider" and case["k"]
    assert rows[learning.CASES_KEY]["index"]
    assert rows[learning.PLAYBOOK_KEY]["items"][0]["n"] == 1


async def test_a_failed_night_keeps_the_previous_playbook(db, test_rider, monkeypatch):
    rider, _ = test_rider
    await _store(db)
    await _closed_team_chat(db, rider, [("rider", "me cobraron"), ("dispatch", "te devolví el cargo")])

    async def _boom(system, payload, max_tokens):
        raise RuntimeError("OpenAI is down")
    monkeypatch.setattr(learning, "_ask_json", _boom)
    out = await learning.learn_once()
    assert out["kept_previous"] is True
    cases, playbook = await learning.load(fresh=True)
    assert len(cases) == len(CASES) and playbook[0]["how_es"].startswith("Si el conductor")


async def test_the_loop_is_leader_only_and_wired_in_main():
    import pathlib
    src = pathlib.Path(learning.__file__).resolve().parents[1].joinpath("main.py").read_text(encoding="utf-8")
    assert "learning_loop(lambda: _is_scheduler_leader)" in src
