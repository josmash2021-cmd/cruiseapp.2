"""The rider's receipt as a PDF and as an email (owner 2026-12-14, drawing
UYudYaqArtSnUrpsRJ3FRt: "Descargar PDF" and "Enviar por correo" under the
receipt's options).

Both are built from the SAME dict GET /trips/{id}/fare-breakdown returns
(routers/trips.get_fare_breakdown), so the lines and the total are the
receipt's own: they add up to the total (rule #56e). Nothing here prices
anything.

The PDF uses fpdf2's core fonts (latin-1, like the contract receipts in
routers/legal.py): typographic characters are folded, Spanish accents stay.
The email goes through services/email_sms_service._send_email with the
brand shell of services/email_service.py. The address is never logged in
full.
"""
from __future__ import annotations

import html
from datetime import datetime
from typing import Optional

_PDF_CHAR_MAP = str.maketrans({
    "—": "-", "–": "-", "−": "-", "“": '"', "”": '"',
    "‘": "'", "’": "'", "•": "*", "…": "...", "·": "-",
    " ": " ",
})

_TIER_NAMES = {"vip": "VIP", "premium": "Premium", "electric_pro": "Electric Pro",
               "compact": "Compact", "standard": "Standard"}

_WORDS = {
    "es": {
        "title": "Recibo", "total": "Total", "paid_with": "Pagado con",
        "pickup": "Recogida", "dropoff": "Destino", "driver": "Conductor",
        "vehicle": "Vehículo", "plate": "Placa", "trip": "Viaje",
        "saved": "Ahorraste {amount} con tu promoción",
        "footer": "Cruiseinride, Inc. · Recibo {number}",
        "subject": "Tu recibo de Cruise — {date}",
        "intro": "Gracias por viajar con Cruise. Este es el recibo de tu viaje.",
        "months": ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio",
                   "agosto", "septiembre", "octubre", "noviembre", "diciembre"],
    },
    "en": {
        "title": "Receipt", "total": "Total", "paid_with": "Paid with",
        "pickup": "Pickup", "dropoff": "Drop-off", "driver": "Driver",
        "vehicle": "Vehicle", "plate": "Plate", "trip": "Trip",
        "saved": "You saved {amount} with your promotion",
        "footer": "Cruiseinride, Inc. · Receipt {number}",
        "subject": "Your Cruise receipt — {date}",
        "intro": "Thanks for riding with Cruise. Here is your trip receipt.",
        "months": ["January", "February", "March", "April", "May", "June", "July",
                   "August", "September", "October", "November", "December"],
    },
}


def _latin1(text: str) -> str:
    return str(text or "").translate(_PDF_CHAR_MAP).encode("latin-1", "replace").decode("latin-1")


def money(cents: int) -> str:
    sign = "−" if cents < 0 else ""
    cents = abs(int(cents))
    return f"{sign}${cents // 100:,}.{cents % 100:02d}"


def _wall(value) -> Optional[datetime]:
    try:
        return datetime.fromisoformat(str(value)) if value else None
    except ValueError:
        return None


def _clock(dt: datetime) -> str:
    return f"{dt.hour % 12 or 12}:{dt.minute:02d} {'AM' if dt.hour < 12 else 'PM'}"


def _date(dt: Optional[datetime], lang: str) -> str:
    if dt is None:
        return ""
    w = _WORDS[lang]
    if lang == "es":
        return f"{dt.day} de {w['months'][dt.month - 1]}, {dt.year}"
    return f"{w['months'][dt.month - 1]} {dt.day}, {dt.year}"


def mask_email(email: Optional[str]) -> str:
    """"maria•••@gmail.com" — enough for the rider to recognise it."""
    email = (email or "").strip()
    if "@" not in email:
        return ""
    local, _, domain = email.partition("@")
    return f"{local[:5]}•••@{domain}"


def _lines(b: dict, lang: str) -> list[tuple[str, Optional[str], int]]:
    out = []
    for item in b.get("items") or []:
        if not isinstance(item, dict):
            continue
        label = item.get("label_es" if lang == "es" else "label_en") or item.get("key") or ""
        cents = item.get("amount_cents")
        if not isinstance(cents, int):
            cents = int(round(float(item.get("amount") or 0) * 100))
        out.append((str(label), item.get("detail"), cents))
    return out


def _facts(b: dict, lang: str) -> dict:
    w = _WORDS[lang]
    times = b.get("local_times") or {}
    pickup_at = _wall(times.get("pickup")) or _wall(times.get("requested"))
    dropoff_at = _wall(times.get("dropoff"))
    lines = _lines(b, lang)
    total = b.get("total_cents")
    if not isinstance(total, int):
        total = sum(c for _, _, c in lines)
    saved = sum(-int(item.get("amount_cents") or 0) for item in b.get("items") or []
                if isinstance(item, dict) and item.get("key") in ("promo", "courtesy")
                and int(item.get("amount_cents") or 0) < 0)
    driver = b.get("driver") or {}
    car = " ".join(p for p in (driver.get("vehicle_make"), driver.get("vehicle_model")) if p)
    plate = " ".join(p for p in (driver.get("plate_state"), driver.get("plate")) if p)
    hours = " – ".join(_clock(t) for t in (pickup_at, dropoff_at) if t is not None)
    tier = _TIER_NAMES.get(str(b.get("tier") or "standard"), "Standard")
    return {
        "date": _date(pickup_at, lang),
        "sub": " · ".join(p for p in (hours, tier) if p),
        "lines": lines,
        "total": total,
        "saved": saved,
        "pickup": str(b.get("pickup_address") or ""),
        "dropoff": str(b.get("dropoff_address") or ""),
        "driver": str(driver.get("name") or ""),
        "car": car,
        "plate": plate,
        # Only once a card actually paid (a cancelled trip may charge nothing).
        "paid_with": (str(b.get("payment_method") or "").replace("****", "••••")
                      if str(b.get("payment_status") or "").lower()
                      in ("paid", "refunded", "partial", "pending_refund") else ""),
        "number": str(b.get("receipt_number") or ""),
        "w": w,
    }


def receipt_pdf(b: dict, lang: str) -> bytes:
    from fpdf import FPDF

    f = _facts(b, lang)
    w = f["w"]
    pdf = FPDF()
    pdf.set_auto_page_break(auto=True, margin=18)
    pdf.add_page()
    pdf.set_font("helvetica", "B", 18)
    pdf.cell(0, 10, _latin1(f"CRUISE IN RIDE - {w['title']}"), new_x="LMARGIN", new_y="NEXT")
    pdf.set_font("helvetica", "", 11)
    for text in (f["date"], f["sub"]):
        if text:
            pdf.cell(0, 6, _latin1(text), new_x="LMARGIN", new_y="NEXT")
    pdf.ln(3)

    def row(label: str, value: str, bold: bool = False) -> None:
        pdf.set_font("helvetica", "B" if bold else "", 11)
        pdf.cell(130, 7, _latin1(label))
        pdf.cell(0, 7, _latin1(value), align="R", new_x="LMARGIN", new_y="NEXT")

    def field(label: str, value: str) -> None:
        if not value:
            return
        pdf.set_font("helvetica", "B", 10)
        pdf.cell(32, 6, _latin1(f"{label}:"))
        pdf.set_font("helvetica", "", 10)
        pdf.multi_cell(0, 6, _latin1(value), new_x="LMARGIN", new_y="NEXT")

    field(w["pickup"], f["pickup"])
    field(w["dropoff"], f["dropoff"])
    field(w["driver"], f["driver"])
    field(w["vehicle"], f["car"])
    field(w["plate"], f["plate"])
    pdf.ln(3)
    for label, detail, cents in f["lines"]:
        row(f"{label} - {detail}" if detail else label, money(cents))
    pdf.ln(1)
    row(w["total"], money(f["total"]), bold=True)
    if f["saved"] > 0:
        pdf.set_font("helvetica", "", 10)
        pdf.cell(0, 6, _latin1(w["saved"].format(amount=money(f["saved"]))), new_x="LMARGIN", new_y="NEXT")
    if f["paid_with"]:
        pdf.set_font("helvetica", "", 10)
        pdf.cell(0, 6, _latin1(f"{w['paid_with']} {f['paid_with']}"), new_x="LMARGIN", new_y="NEXT")
    pdf.ln(6)
    pdf.set_font("helvetica", "", 9)
    pdf.cell(0, 5, _latin1(w["footer"].format(number=f["number"])), new_x="LMARGIN", new_y="NEXT")
    return bytes(pdf.output())


def receipt_email(b: dict, lang: str) -> tuple[str, str, str]:
    """(subject, html, text)."""
    from services.email_service import _shell

    f = _facts(b, lang)
    w = f["w"]
    e = html.escape
    def line_html(label: str, detail, cents: int) -> str:
        extra = f" <span style='color:#8a8a8a'>· {e(str(detail))}</span>" if detail else ""
        color = "#1e9e4a" if cents < 0 else "#1a1a1a"
        return ('<tr><td style="padding:7px 0;font-size:14px;color:#1a1a1a;">'
                f'{e(label)}{extra}</td>'
                f'<td align="right" style="padding:7px 0;font-size:14px;font-weight:700;color:{color};">'
                f'{e(money(cents))}</td></tr>')

    rows = "".join(line_html(label, detail, cents) for label, detail, cents in f["lines"])
    saved = (f'<div style="color:#1e9e4a;font-weight:700;font-size:14px;margin-top:4px;">'
             f'{e(w["saved"].format(amount=money(f["saved"])))}</div>') if f["saved"] > 0 else ""
    paid = (f'<div style="color:#6b6b6b;font-size:13px;margin-top:10px;">'
            f'{e(w["paid_with"])} {e(f["paid_with"])}</div>') if f["paid_with"] else ""
    route = "".join(
        f'<div style="font-size:12px;color:#a08b3f;font-weight:700;letter-spacing:.1em;'
        f'text-transform:uppercase;margin-top:10px;">{e(label)}</div>'
        f'<div style="font-size:14px;color:#1a1a1a;">{e(value)}</div>'
        for label, value in ((w["pickup"], f["pickup"]), (w["dropoff"], f["dropoff"])) if value
    )
    body = (
        f'<div style="font-size:20px;font-weight:800;color:#1a1a1a;">{e(f["date"])}</div>'
        f'<div style="font-size:13px;color:#6b6b6b;margin-top:2px;">{e(f["sub"])}</div>'
        f'<p style="font-size:14px;color:#1a1a1a;">{e(w["intro"])}</p>'
        f'{route}'
        f'<div style="margin-top:18px;font-size:13px;color:#6b6b6b;">{e(w["total"])}</div>'
        f'<div style="font-size:34px;font-weight:900;color:#1a1a1a;">{e(money(f["total"]))}</div>'
        f'{saved}'
        f'<table role="presentation" width="100%" cellpadding="0" cellspacing="0" '
        f'style="margin-top:12px;border-top:1px solid #eee8db;">{rows}</table>'
        f'{paid}'
        f'<div style="font-size:11px;color:#999;margin-top:18px;">'
        f'{e(w["footer"].format(number=f["number"]))}</div>'
    )
    subject = w["subject"].format(date=f["date"] or f["number"])
    text_lines = [f["date"], f["sub"], ""] + [
        f"{label}{(' · ' + str(detail)) if detail else ''}: {money(cents)}"
        for label, detail, cents in f["lines"]
    ] + [f"{w['total']}: {money(f['total'])}", "", w["footer"].format(number=f["number"])]
    return subject, _shell(w["title"], subject, body), "\n".join(text_lines)
