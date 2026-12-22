"""Driver email systems (2026-10-20, user spec "quiero los 4").

One shared branded builder + one sender per email type:

  1. Scheduled-ride reminders (24 h and 1 h before pickup).
  2. Document expiring (30/15/7/1-day thresholds).
  3. Weekly earnings summary (Monday) + payout confirmation.
  4. Account lifecycle (background check decided, account
     deactivated/blocked/reactivated, referral milestone paid).

Every email is ES/EN by ``users.locale``, carries the CRUISE IN RIDE brand
and the OPEN THE APP button (``/open-app`` — the per-platform store
redirect; an installed app shows "Abrir" there). Senders run the SYNC
``_send_email`` in the executor and are fail-soft: a mail failure never
breaks the agent loop, webhook or admin action that triggered them.
"""

import asyncio
import logging
import os
from datetime import datetime, timezone
from html import escape as _esc

from models.database import User
from services.driver_approval import _DOC_NAME

logger = logging.getLogger(__name__)

OPEN_APP_URL = os.getenv(
    "PUBLIC_BASE_URL", "https://cruiseapp2-production.up.railway.app") + "/open-app"
_LOGO_URL = "https://raw.githubusercontent.com/josmash2021-cmd/cruiseapp.2/main/assets/images/cruise_logo_email.png"


def _es(user) -> bool:
    return (getattr(user, "locale", None) or "es").lower().startswith("es")


def _first(user) -> str:
    return _esc(getattr(user, "first_name", None) or "Driver")


def _branded(headline: str, paragraphs: list[str],
             rows: list[tuple[str, str]] | None = None,
             button: str = "OPEN THE APP") -> str:
    """The shared dark/gold CRUISE IN RIDE layout. ``rows`` values are
    inserted as-is (already formatted/escaped by the caller); labels are
    escaped here."""
    rows_html = ""
    if rows:
        body = "".join(
            f'<tr><td style="color:#555;font-size:12px;padding:5px 0;">{_esc(label)}</td>'
            f'<td style="color:#e0e0e0;font-size:14px;text-align:right;padding:5px 0;">{value}</td></tr>'
            for label, value in rows)
        rows_html = (
            '<div style="background:#111;border:1px solid #1a1a1a;border-radius:10px;'
            'padding:16px 20px;margin:0 0 28px;"><table cellpadding="0" cellspacing="0" '
            f'border="0" width="100%">{body}</table></div>')
    paras = "".join(
        f'<p style="text-align:center;color:#666;font-size:14px;margin:0 0 14px;line-height:1.6;">{p}</p>'
        for p in paragraphs)
    return f"""
    <div style="font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;max-width:560px;margin:0 auto;background:#050505;border-radius:16px;overflow:hidden;border:1px solid #1a1a1a;">
      <div style="background:linear-gradient(90deg,transparent,#D4AF37,#E8C547,#D4AF37,transparent);height:2px;"></div>
      <div style="padding:44px 40px 36px;">
        <div style="text-align:center;margin-bottom:28px;">
          <img src="{_LOGO_URL}" alt="CRUISE IN RIDE" width="72" height="72" style="display:block;margin:0 auto 14px;border-radius:18px;">
          <h2 style="font-family:Georgia,'Times New Roman',serif;font-size:22px;font-weight:700;color:#E8C547;letter-spacing:4px;margin:0;text-indent:4px;">CRUISE IN RIDE</h2>
        </div>
        <h1 style="text-align:center;color:#FFFFFF;font-size:23px;font-weight:300;margin:0 0 22px;">{headline}</h1>
        {paras}
        {rows_html}
        <div style="text-align:center;margin-top:30px;">
          <a href="{OPEN_APP_URL}" style="display:inline-block;background:#D4AF37;color:#000;text-decoration:none;padding:14px 48px;border-radius:28px;font-size:14px;font-weight:700;letter-spacing:1px;">{button}</a>
        </div>
      </div>
      <div style="border-top:1px solid #111;padding:24px 40px;text-align:center;">
        <p style="color:#333;font-size:11px;letter-spacing:2px;margin:0 0 4px;">CRUISE IN RIDE</p>
        <p style="color:#252525;font-size:10px;margin:0;">Premium Rides &mdash; cruiseinride.com</p>
      </div>
    </div>
    """


async def _send_driver_email(user: User, subject: str, html: str) -> bool:
    """Fail-soft branded send. Returns True when a provider accepted it."""
    if not getattr(user, "email", None):
        return False
    try:
        from services.email_sms_service import _send_email
        loop = asyncio.get_running_loop()
        return await loop.run_in_executor(
            None, lambda: _send_email(user.email, subject, html))
    except Exception as e:
        logger.warning("[DriverEmails] send failed for user %s: %s",
                       getattr(user, "id", "?"), e)
        return False


async def _deliver_inbox_push(user: User, title: str, body: str,
                              notif_type: str, data: dict | None = None,
                              with_push: bool = True) -> bool:
    """In-app inbox row (ALWAYS) + FCM when a device is registered (SMS
    when it isn't). Fail-soft per channel — like notify_document_reviewed.
    ``with_push=False`` for senders whose flow already pushes on its own
    (payout and referral milestones already send their own FCM banners —
    duplicating them would mean two banners per event)."""
    delivered = False
    try:
        import json as _json
        from models.database import Notification, SessionLocal
        async with SessionLocal() as _db:
            _db.add(Notification(
                user_id=user.id, title=title, body=body,
                notif_type=notif_type, data=_json.dumps(data or {})))
            await _db.commit()
        delivered = True
    except Exception as e:
        logger.warning("[DriverEmails] inbox row failed for user %s: %s",
                       getattr(user, "id", "?"), e)
    if with_push:
        try:
            if getattr(user, "fcm_token", None):
                from services.fcm_service import _send_fcm_push_async
                await _send_fcm_push_async(
                    user.fcm_token, title, body,
                    {"type": notif_type, "user_id": str(user.id)})
                delivered = True
            elif getattr(user, "phone", None):
                from services.email_sms_service import send_sms_async
                await send_sms_async(
                    user.phone, f"CRUISE IN RIDE — {title}: {body}")
                delivered = True
        except Exception as e:
            logger.warning("[DriverEmails] push/sms failed for user %s: %s",
                           getattr(user, "id", "?"), e)
    return delivered


async def _deliver_multichannel(user: User, subject: str, html: str,
                                title: str, body: str, notif_type: str,
                                data: dict | None = None,
                                with_push: bool = True) -> bool:
    """Every branded email ALSO reaches the driver in-app (2026-10-20,
    user spec: multicanal — email + push + inbox)."""
    delivered = await _deliver_inbox_push(
        user, title, body, notif_type, data, with_push)
    emailed = await _send_driver_email(user, subject, html)
    return delivered or emailed


# ── 1. Scheduled-ride reminders ──────────────────────────────────────────

def _fmt_pickup(sched_at: datetime, lat=None, lng=None) -> str:
    """'Tue, Oct 21 · 7:30 AM CDT' in the PICKUP's zone, from its
    coordinates — every state its own hour (2026-11-07; it used to print
    ET and CT side by side for everyone)."""
    if sched_at.tzinfo is None:
        sched_at = sched_at.replace(tzinfo=timezone.utc)
    from services import local_zone
    local = sched_at.astimezone(local_zone.zone_for(lat, lng))
    t = local.strftime("%I:%M %p").lstrip("0")  # %-I is not portable
    return f"{local.strftime('%a, %b %d')} · {t} {local.tzname() or ''}".rstrip()


async def send_scheduled_reminder_email(user: User, trip, hours: int) -> bool:
    """24 h / 1 h before the reserved pickup. ES/EN by driver locale."""
    es = _es(user)
    when = _fmt_pickup(trip.scheduled_at, getattr(trip, "pickup_lat", None),
                       getattr(trip, "pickup_lng", None))
    rider = _esc(getattr(trip, "guest_first_name", None) or "")
    if not rider:
        rider = _esc(getattr(trip, "_rider_name", "") or "")
    pickup = _esc((trip.pickup_address or "")[:90])
    dropoff = _esc((trip.dropoff_address or "")[:90])
    fare = trip.fare
    rows = [
        ("Recogida" if es else "Pickup", _esc(when)),
        ("Desde" if es else "From", pickup),
        ("Hasta" if es else "To", dropoff),
    ]
    if rider:
        rows.append(("Rider", rider))
    if fare:
        rows.append(("Tarifa estimada" if es else "Estimated fare",
                     f"${fare:.2f}"))
    if es:
        subject = f"CRUISE IN RIDE — 📅 Recordatorio: viaje en {hours} h"
        headline = f"Viaje agendado en <strong>{hours} horas</strong>"
        paras = [f"{_first(user)}, tienes un viaje reservado. Revísalo en "
                 "la app y conéctate a tiempo — si no llegas, la reserva "
                 "puede asignarse a otro conductor."]
        btn = "ABRIR LA APP"
    else:
        subject = f"CRUISE IN RIDE — 📅 Reminder: ride in {hours}h"
        headline = f"Scheduled ride in <strong>{hours} hours</strong>"
        paras = [f"{_first(user)}, you have a reserved ride. Review it in "
                 "the app and go online on time — if you miss it, the "
                 "reservation may go to another driver."]
        btn = "OPEN THE APP"
    title = (f"📅 Viaje agendado en {hours} h" if es else
             f"📅 Scheduled ride in {hours}h")
    body = (f"Recogida {when} — revísalo en la app." if es else
            f"Pickup {when} — review it in the app.")
    return await _deliver_multichannel(
        user, subject, _branded(headline, paras, rows, btn),
        title=title, body=body, notif_type="scheduled_reminder",
        data={"trip_id": str(trip.id), "hours": str(hours)})


# ── 2. Document expiring ─────────────────────────────────────────────────

async def send_doc_expiry_email(user: User, doc_type: str,
                                expiry: datetime, days_left: int) -> bool:
    """30/15/7/1-day notices before a document expires."""
    es = _es(user)
    names = _DOC_NAME.get(doc_type, ("Documento", "Document"))
    doc_name = names[0] if es else names[1]
    exp_txt = _esc(expiry.strftime("%b %d, %Y"))
    urgency = ("¡VENCE MAÑANA!" if days_left <= 1 else
               f"Vence en {days_left} días") if es else (
               "EXPIRES TOMORROW!" if days_left <= 1 else
               f"Expires in {days_left} days")
    rows = [
        ("Documento" if es else "Document", _esc(doc_name)),
        ("Vence" if es else "Expires", exp_txt),
        ("Estado" if es else "Status", _esc(urgency)),
    ]
    if es:
        subject = f"CRUISE IN RIDE — 📄 {doc_name} por vencer"
        headline = "Documento <strong>por vencer</strong>"
        paras = [f"{_first(user)}, tu {doc_name} vence pronto. Súbelo de "
                 "nuevo desde tu lista To-do para no quedar bloqueado."]
        btn = "ABRIR LA APP"
    else:
        subject = f"CRUISE IN RIDE — 📄 {doc_name} expiring soon"
        headline = "Document <strong>expiring soon</strong>"
        paras = [f"{_first(user)}, your {doc_name} expires soon. Upload it "
                 "again from your To-do list so you don't get blocked."]
        btn = "OPEN THE APP"
    title = ("📄 Documento por vencer" if es else "📄 Document expiring soon")
    body = (f"Tu {doc_name} vence el {expiry.strftime('%b %d, %Y')}." if es
            else f"Your {doc_name} expires on {expiry.strftime('%b %d, %Y')}.")
    return await _deliver_multichannel(
        user, subject, _branded(headline, paras, rows, btn),
        title=title, body=body, notif_type="doc_expiring",
        data={"doc_type": doc_type, "days_left": str(days_left)})


# ── 3. Weekly summary + payout ───────────────────────────────────────────

async def send_weekly_summary_email(user: User, stats: dict) -> bool:
    """Monday recap: trips, earnings, tips, total for the past ISO week."""
    es = _es(user)
    trips = int(stats.get("trips", 0))
    earnings = float(stats.get("earnings", 0.0))
    tips = float(stats.get("tips", 0.0))
    total = earnings + tips
    rows = [
        ("Viajes" if es else "Trips", str(trips)),
        ("Ganancia por viajes" if es else "Trip earnings", f"${earnings:.2f}"),
        ("Propinas" if es else "Tips", f"${tips:.2f}"),
        ("Total", f"${total:.2f}"),
    ]
    if es:
        subject = "CRUISE IN RIDE — 📊 Tu resumen semanal"
        headline = "Tu semana <strong>en números</strong>"
        paras = [f"{_first(user)}, así te fue la semana pasada. El pago se "
                 "procesa los lunes y llega a tu banco en 1-2 días."]
        btn = "VER MIS GANANCIAS"
    else:
        subject = "CRUISE IN RIDE — 📊 Your weekly summary"
        headline = "Your week <strong>in numbers</strong>"
        paras = [f"{_first(user)}, here's how last week went. Payouts run "
                 "on Mondays and reach your bank in 1-2 days."]
        btn = "VIEW MY EARNINGS"
    title = ("📊 Tu resumen semanal" if es else "📊 Your weekly summary")
    body = (f"${total:.2f} en {trips} viajes la semana pasada." if es else
            f"${total:.2f} across {trips} trips last week.")
    return await _deliver_multichannel(
        user, subject, _branded(headline, paras, rows, btn),
        title=title, body=body, notif_type="weekly_summary")


async def send_payout_email(user: User, amount: float) -> bool:
    """The weekly payout left for the driver's bank."""
    es = _es(user)
    rows = [("Monto" if es else "Amount", f"${amount:.2f}"),
            ("Llega" if es else "Arrives",
             _esc("1-2 días hábiles" if es else "1-2 business days"))]
    if es:
        subject = f"CRUISE IN RIDE — 💰 Tu pago de ${amount:.2f} va en camino"
        headline = "Pago <strong>en camino</strong>"
        paras = [f"{_first(user)}, tu pago semanal ya se procesó y va "
                 "camino a tu cuenta bancaria."]
        btn = "ABRIR LA APP"
    else:
        subject = f"CRUISE IN RIDE — 💰 Your ${amount:.2f} payout is on its way"
        headline = "Payout <strong>on its way</strong>"
        paras = [f"{_first(user)}, your weekly payout was processed and is "
                 "on its way to your bank account."]
        btn = "OPEN THE APP"
    title = ("💰 Pago en camino" if es else "💰 Payout on its way")
    body = (f"Tu pago de ${amount:.2f} va camino a tu banco." if es else
            f"Your ${amount:.2f} payout is on its way to your bank.")
    return await _deliver_multichannel(
        user, subject, _branded(headline, paras, rows, btn),
        title=title, body=body, notif_type="payout_sent",
        with_push=False)  # the settle flow already sends its own FCM banner


# ── 4. Account lifecycle ─────────────────────────────────────────────────

async def send_background_check_email(user: User, clear: bool) -> bool:
    """Checkr report.completed: clear = approved, consider = under review."""
    es = _es(user)
    if es:
        subject = ("CRUISE IN RIDE — ✅ Antecedentes aprobados" if clear else
                   "CRUISE IN RIDE — 🔍 Antecedentes en revisión")
        headline = ("Antecedentes <strong>aprobados</strong>" if clear else
                    "Antecedentes <strong>en revisión</strong>")
        paras = [
            f"{_first(user)}, tu verificación de antecedentes fue aprobada."
            if clear else
            f"{_first(user)}, tu verificación de antecedentes requiere "
            "revisión adicional. Te contactaremos si necesitamos algo."]
        btn = "ABRIR LA APP"
    else:
        subject = ("CRUISE IN RIDE — ✅ Background check approved" if clear else
                   "CRUISE IN RIDE — 🔍 Background check under review")
        headline = ("Background check <strong>approved</strong>" if clear else
                    "Background check <strong>under review</strong>")
        paras = [
            f"{_first(user)}, your background check was approved."
            if clear else
            f"{_first(user)}, your background check needs additional "
            "review. We'll reach out if we need anything."]
        btn = "OPEN THE APP"
    if es:
        title = ("✅ Antecedentes aprobados" if clear else
                 "🔍 Antecedentes en revisión")
        body = ("Tu verificación de antecedentes fue aprobada." if clear else
                "Tu verificación requiere revisión adicional — te contactaremos.")
    else:
        title = ("✅ Background check approved" if clear else
                 "🔍 Background check under review")
        body = ("Your background check was approved." if clear else
                "Your check needs additional review — we'll reach out.")
    return await _deliver_multichannel(
        user, subject, _branded(headline, paras, [], btn),
        title=title, body=body, notif_type="background_check")


async def send_account_status_email(user: User, status: str) -> bool:
    """deactivated / blocked / re-activated to active."""
    es = _es(user)
    st = (status or "").lower()
    if st == "active":
        subject = "CRUISE IN RIDE — 🎉 Tu cuenta fue reactivada" if es else \
            "CRUISE IN RIDE — 🎉 Your account was reactivated"
        headline = "Cuenta <strong>reactivada</strong>" if es else \
            "Account <strong>reactivated</strong>"
        paras = [f"{_first(user)}, tu cuenta está activa de nuevo. Ya "
                 "puedes conectarte y trabajar." if es else
                 f"{_first(user)}, your account is active again. You can "
                 "go online and work."]
    elif st == "blocked":
        subject = "CRUISE IN RIDE — 🚫 Tu cuenta fue bloqueada" if es else \
            "CRUISE IN RIDE — 🚫 Your account was blocked"
        headline = "Cuenta <strong>bloqueada</strong>" if es else \
            "Account <strong>blocked</strong>"
        paras = [f"{_first(user)}, tu cuenta fue bloqueada. Si crees que "
                 "es un error, contáctanos desde el centro de ayuda."
                 if es else
                 f"{_first(user)}, your account was blocked. If you think "
                 "this is a mistake, contact us from the help center."]
    else:  # deactivated
        subject = "CRUISE IN RIDE — ⏸️ Tu cuenta fue desactivada" if es else \
            "CRUISE IN RIDE — ⏸️ Your account was deactivated"
        headline = "Cuenta <strong>desactivada</strong>" if es else \
            "Account <strong>deactivated</strong>"
        paras = [f"{_first(user)}, tu cuenta fue desactivada temporalmente. "
                 "Contáctanos si tienes preguntas." if es else
                 f"{_first(user)}, your account was temporarily deactivated. "
                 "Contact us if you have questions."]
    btn = "ABRIR LA APP" if es else "OPEN THE APP"
    title = subject.split(" — ", 1)[-1]
    body = paras[0].split(", ", 1)[-1]  # drop the "Name, " lead-in
    return await _deliver_multichannel(
        user, subject, _branded(headline, paras, [], btn),
        title=title, body=body, notif_type="account_status",
        data={"status": st})


async def send_referral_milestone_email(user: User, amount: float) -> bool:
    """A driver-referral milestone bonus landed in pending_balance."""
    es = _es(user)
    rows = [("Bono" if es else "Bonus", f"${amount:.2f}"),
            ("Dónde" if es else "Where",
             _esc("Tu balance — se paga el lunes" if es else
                  "Your balance — paid out on Monday"))]
    if es:
        subject = f"CRUISE IN RIDE — 🎁 Ganaste ${amount:.2f} por tu referido"
        headline = "Bono de referido <strong>acreditado</strong>"
        paras = [f"{_first(user)}, tu referido alcanzó un hito y el bono "
                 "ya está en tu balance. Sigue compartiendo tu código."]
        btn = "ABRIR LA APP"
    else:
        subject = f"CRUISE IN RIDE — 🎁 You earned ${amount:.2f} from your referral"
        headline = "Referral bonus <strong>credited</strong>"
        paras = [f"{_first(user)}, your referral hit a milestone and the "
                 "bonus is already in your balance. Keep sharing your code."]
        btn = "OPEN THE APP"
    title = ("🎁 Bono de referido acreditado" if es else
             "🎁 Referral bonus credited")
    body = (f"Ganaste ${amount:.2f} — ya está en tu balance." if es else
            f"You earned ${amount:.2f} — already in your balance.")
    return await _deliver_multichannel(
        user, subject, _branded(headline, paras, rows, btn),
        title=title, body=body, notif_type="referral_milestone",
        with_push=False)  # driver_referrals already pushes its own banner


# ── 5. "Completa tu cuenta" nudge ────────────────────────────────────────

# Onboarding item display names (ES, EN) — the same item keys
# _derive_onboarding_items returns.
_ITEM_NAME = {
    "plate": ("Placa del vehículo", "License plate"),
    "ssn": ("Número de seguro social (SSN)", "Social Security number"),
    "license": ("Licencia de conducir", "Driver's license"),
    "photo": ("Foto de perfil", "Profile photo"),
    "background": ("Verificación de antecedentes", "Background check"),
    "vehicle": ("Vehículo", "Vehicle"),
    "registration": ("Registración del vehículo", "Vehicle registration"),
    "insurance": ("Seguro del vehículo", "Vehicle insurance"),
    "inspection": ("Inspección del vehículo", "Vehicle inspection"),
    "contracts": ("Contratos legales", "Legal contracts"),
}


async def send_onboarding_nudge_email(user: User, missing: list[str],
                                      with_email: bool) -> bool:
    """'Completa tu cuenta' nudge carrying the driver's OWN missing items
    (2026-10-20 user spec: "recuerda completar tu cuenta / qué documentos
    faltan para que empieces a conducir"). ``with_email=False`` for the
    early touches (day 1/3: push + inbox only, per the approved cadence —
    email joins from the day-7 touch onward)."""
    es = _es(user)
    names = [_ITEM_NAME.get(k, (k, k))[0 if es else 1] for k in missing]
    missing_txt = ", ".join(_esc(n) for n in names)
    rows = [("Te falta" if es else "Missing", missing_txt)]
    if es:
        subject = "CRUISE IN RIDE — 📝 Completa tu cuenta"
        headline = "Te falta <strong>poco</strong> para conducir"
        paras = [f"{_first(user)}, completa estos pasos en tu lista To-do y "
                 "empieza a ganar con nosotros."]
        btn = "COMPLETAR MI CUENTA"
        title = "📝 Completa tu cuenta"
        body = f"Te falta: {', '.join(names)}"
    else:
        subject = "CRUISE IN RIDE — 📝 Complete your account"
        headline = "You're <strong>almost</strong> ready to drive"
        paras = [f"{_first(user)}, finish these steps in your To-do list and "
                 "start earning with us."]
        btn = "COMPLETE MY ACCOUNT"
        title = "📝 Complete your account"
        body = f"Missing: {', '.join(names)}"
    if with_email:
        return await _deliver_multichannel(
            user, subject, _branded(headline, paras, rows, btn),
            title=title, body=body, notif_type="onboarding_nudge",
            data={"missing": ",".join(missing)})
    return await _deliver_inbox_push(
        user, title, body, notif_type="onboarding_nudge",
        data={"missing": ",".join(missing)})


# ── Letter layout (owner 2026-12-21, "quiero este formato de correo": the
# welcome email — light page, white card, black logo banner, bold section
# titles, signed by Driver Support) ─────────────────────────────────────
_BANNER_LOGO_URL = os.getenv(
    "PUBLIC_BASE_URL", "https://cruiseapp2-production.up.railway.app"
) + "/tablet/img/brand_logo.png"
_SUPPORT_EMAIL = "support@cruiseinride.com"

_L_P = ('<p style="margin:0 0 14px;font-size:15px;line-height:22px;'
        'color:#222222;">{}</p>')
_L_H = ('<h3 style="margin:22px 0 8px;font-size:17px;line-height:22px;'
        'font-weight:700;color:#222222;">{}</h3>')
_L_LI = ('<li style="margin:0 0 6px;font-size:15px;line-height:22px;'
         'color:#222222;">{}</li>')


def _letter(greeting: str, blocks: list, es: bool) -> str:
    """The letter layout. ``blocks`` is a list of ("p", html), ("h", text)
    and ("ul", [html, …]); "p" and list items are inserted as-is (the caller
    escapes anything that came from a person), "h" is escaped here."""
    parts = []
    for kind, value in blocks:
        if kind == "h":
            parts.append(_L_H.format(_esc(value)))
        elif kind == "ul":
            items = "".join(_L_LI.format(v) for v in value)
            parts.append(
                f'<ul style="margin:0 0 14px;padding:0 0 0 34px;">{items}</ul>')
        else:
            parts.append(_L_P.format(value))
    sincerely = "Atentamente," if es else "Sincerely,"
    role = "Supervisor de Soporte a Conductores" if es else \
        "Driver Support Supervisor"
    link = "color:#9A7B1C;text-decoration:underline;"
    return f"""
    <div style="background:#f3f3f3;padding:24px 12px;font-family:Arial,Helvetica,sans-serif;">
      <div style="max-width:570px;margin:0 auto;background:#ffffff;border-radius:16px;padding:22px 24px 26px;">
        <div style="background:#000000;border-radius:14px;padding:26px 16px;text-align:center;margin:0 0 22px;">
          <img src="{_BANNER_LOGO_URL}" alt="CRUISE in Ride" width="424" style="display:inline-block;width:100%;max-width:424px;height:auto;border:0;">
        </div>
        {_L_P.format(greeting)}
        {"".join(parts)}
        <p style="margin:22px 0 0;font-size:15px;line-height:22px;color:#222222;">
          {sincerely}<br>{role}<br>Cruise in Ride<br>
          <a href="mailto:{_SUPPORT_EMAIL}" style="{link}">{_SUPPORT_EMAIL}</a><br>
          <a href="https://cruiseinride.com" style="{link}">cruiseinride.com</a>
        </p>
        <img src="{_LOGO_URL}" alt="Cruise in Ride" width="48" height="48" style="display:block;margin:14px 0 0;border-radius:24px;border:0;">
      </div>
    </div>
    """


def account_deleted_email(first_name: str | None, es: bool) -> tuple[str, str]:
    """(subject, html) of "your driver account was closed and deleted, as you
    asked". Only says what the delete really does: the session is closed and
    the profile, documents, car, trips and ratings are removed for good."""
    name = _esc((first_name or "").strip() or ("conductor" if es else "Driver"))
    mail = (f'<a href="mailto:{_SUPPORT_EMAIL}" style="color:#1155cc;">'
            f'{_SUPPORT_EMAIL}</a>')
    if es:
        subject = "Confirmación: tu cuenta de conductor de Cruise in Ride fue eliminada"
        greeting = f"Hola, {name}:"
        blocks = [
            ("p", "Recibimos tu solicitud y la completamos: tu cuenta de "
                  "conductor de Cruise in Ride fue cerrada y eliminada de "
                  "forma permanente."),
            ("p", "Este correo es tu confirmación. No necesitas hacer nada "
                  "más."),
            ("h", "Qué se eliminó"),
            ("ul", [
                "Tu perfil de conductor y tu acceso a la app.",
                "Los documentos y las fotos que subiste.",
                "La información de tu vehículo.",
                "Tu historial de viajes y tus calificaciones.",
            ]),
            ("p", "Tampoco recibirás más avisos de viajes ni de reservas."),
            ("h", "Es una eliminación definitiva"),
            ("p", "Por tu privacidad, la eliminación no se puede deshacer: "
                  "no podemos recuperar tu perfil, tu historial ni tus "
                  "calificaciones anteriores."),
            ("h", "¿No lo solicitaste?"),
            ("p", "Si no pediste eliminar tu cuenta o crees que se trata de "
                  f"un error, escríbenos cuanto antes a {mail} y lo "
                  "revisamos contigo."),
            ("h", "Siempre serás bienvenido"),
            ("p", "Si más adelante quieres volver a manejar con nosotros, "
                  "solo descarga la app y regístrate como conductor nuevo. "
                  "Nos encantará tenerte de vuelta."),
            ("h", "Gracias por ser parte de Cruise in Ride"),
            ("p", "Valoramos el tiempo y el esfuerzo que dedicaste a "
                  "nuestros pasajeros. Fue un gusto tenerte en el equipo y "
                  "te deseamos mucho éxito en lo que viene."),
            ("p", f"Para cualquier duda, estamos en {mail}."),
        ]
    else:
        subject = "Confirmation: Your Cruise in Ride Driver Account Has Been Deleted"
        greeting = f"Hello, {name}!"
        blocks = [
            ("p", "We received your request and it's now complete: your "
                  "Cruise in Ride driver account has been closed and "
                  "permanently deleted."),
            ("p", "This email is your confirmation. There's nothing else "
                  "you need to do."),
            ("h", "What Was Deleted"),
            ("ul", [
                "Your driver profile and your access to the app.",
                "The documents and photos you uploaded.",
                "Your vehicle information.",
                "Your trip history and ratings.",
            ]),
            ("p", "You also won't receive any more ride or reservation "
                  "notifications."),
            ("h", "This Is Permanent"),
            ("p", "To protect your privacy, a deletion can't be undone: "
                  "we're unable to restore your previous profile, history, "
                  "or ratings."),
            ("h", "Didn't Request This?"),
            ("p", "If you didn't ask to delete your account or believe this "
                  f"is a mistake, please contact us right away at {mail} "
                  "and we'll look into it with you."),
            ("h", "You're Always Welcome Back"),
            ("p", "If you'd like to drive with us again in the future, "
                  "simply download the app and sign up as a new driver. "
                  "We'd be glad to have you back."),
            ("h", "Thank You for Being Part of Cruise in Ride"),
            ("p", "We truly appreciate the time and effort you gave to our "
                  "passengers. It was a pleasure having you on the team, "
                  "and we wish you every success on the road ahead."),
            ("p", f"If you have any questions, we're here at {mail}."),
        ]
    return subject, _letter(greeting, blocks, es)


async def send_account_deleted_email(user: User) -> bool:
    """Email only (the account is gone: no inbox, no push)."""
    subject, html = account_deleted_email(
        getattr(user, "first_name", None), _es(user))
    return await _send_driver_email(user, subject, html)
