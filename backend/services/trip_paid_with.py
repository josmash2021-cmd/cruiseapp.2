"""How a ride was actually paid, read from Stripe (owner 2026-12-22: "si
pagan con apple pay o google pay debe aparecer").

The panel only knew the cards a rider SAVED (rider_payment_methods) and the
rides already charged. A reservation booked on the web with Google Pay or
Apple Pay saves no card and is only held until the ride ends, so the rider's
page said "no payment methods" and "has not paid any ride yet" while Stripe
was holding the money.

Read-only: one PaymentIntent.retrieve per payment, cached in the process
(a settled payment for hours, an open one for a minute). A failure, a slow
answer or a missing key is an empty answer, never an error: the pages that
use this must open the same without Stripe.
"""
from __future__ import annotations

import asyncio
import logging
import time
from typing import Any, Iterable, Optional

from services.payment_security import stripe_call, stripe_value

_WALLETS = {
    "apple_pay": "Apple Pay",
    "google_pay": "Google Pay",
    "samsung_pay": "Samsung Pay",
    "link": "Link",
    "amex_express_checkout": "Amex Express Checkout",
    "masterpass": "Masterpass",
    "visa_checkout": "Visa Checkout",
}
_BRANDS = {
    "visa": "Visa",
    "mastercard": "Mastercard",
    "amex": "American Express",
    "discover": "Discover",
    "diners": "Diners Club",
    "jcb": "JCB",
    "unionpay": "UnionPay",
    "cartes_bancaires": "Cartes Bancaires",
}
_SETTLED = {"paid", "refunded", "partially_refunded", "released"}
_SETTLED_TTL = 6 * 3600.0
_OPEN_TTL = 60.0
_MISS_TTL = 30.0
_MAX_CACHE = 2000

_cache: dict[str, tuple[float, Optional[dict]]] = {}


def _stripe():
    from config import _HAS_STRIPE, _stripe_mod  # late binding — tests patch it
    if not _HAS_STRIPE or _stripe_mod is None or not getattr(_stripe_mod, "api_key", None):
        return None
    return _stripe_mod


def _int(value: Any) -> int:
    try:
        return int(value or 0)
    except (TypeError, ValueError):
        return 0


def _card_of(intent: Any) -> Any:
    """The card as it was used: the charge's own details first (they carry
    the wallet), the attached payment method when nothing was charged."""
    charge = stripe_value(intent, "latest_charge", None)
    if charge is not None and not isinstance(charge, str):
        details = stripe_value(charge, "payment_method_details", None)
        card = stripe_value(details, "card", None) if details is not None else None
        if card is not None:
            return card
    method = stripe_value(intent, "payment_method", None)
    if method is not None and not isinstance(method, str):
        return stripe_value(method, "card", None)
    return None


def _state(intent: Any) -> str:
    status = str(stripe_value(intent, "status", "") or "")
    if status == "requires_capture":
        return "held"
    if status == "succeeded":
        charge = stripe_value(intent, "latest_charge", None)
        if charge is not None and not isinstance(charge, str):
            refunded = _int(stripe_value(charge, "amount_refunded", 0))
            captured = _int(stripe_value(charge, "amount_captured", 0))
            if stripe_value(charge, "refunded", False) or (captured and refunded >= captured):
                return "refunded"
            if refunded > 0:
                return "partially_refunded"
        return "paid"
    if status == "canceled":
        return "released"
    if status == "processing":
        return "pending"
    if stripe_value(intent, "last_payment_error", None):
        return "failed"
    return "not_paid"


def describe(intent: Any) -> dict:
    """What the panel shows for one PaymentIntent (expanded with
    latest_charge and payment_method). Pure: no network."""
    state = _state(intent)
    card = _card_of(intent)
    wallet = brand = last4 = funding = country = None
    if card is not None:
        raw_wallet = stripe_value(card, "wallet", None)
        if raw_wallet is not None:
            wallet = str(stripe_value(raw_wallet, "type", "") or "") or None
        brand = str(stripe_value(card, "brand", "") or "") or None
        last4 = str(stripe_value(card, "last4", "") or "") or None
        funding = str(stripe_value(card, "funding", "") or "") or None
        country = str(stripe_value(card, "country", "") or "") or None
    wallet_name = _WALLETS.get(wallet or "", (wallet or "").replace("_", " ").title()) if wallet else None
    brand_name = _BRANDS.get(brand or "", (brand or "").replace("_", " ").title()) if brand else None
    card_text = " ".join(p for p in (brand_name, f"••{last4}" if last4 else None) if p)
    label = " · ".join(p for p in (wallet_name, card_text) if p) or None
    if state == "paid":
        amount = _int(stripe_value(intent, "amount_received", 0)) or _int(stripe_value(intent, "amount", 0))
    elif state == "held":
        amount = _int(stripe_value(intent, "amount_capturable", 0)) or _int(stripe_value(intent, "amount", 0))
    else:
        amount = _int(stripe_value(intent, "amount", 0))
    return {
        "state": state,
        "amount_cents": amount,
        "wallet": wallet,
        "wallet_name": wallet_name,
        "brand": brand_name,
        "last4": last4,
        "funding": funding if funding in ("credit", "debit", "prepaid") else None,
        "card_country": country,
        "label": label,
    }


def _remember(pi_id: str, value: Optional[dict]) -> None:
    if len(_cache) >= _MAX_CACHE:
        _cache.clear()
    if value is None:
        ttl = _MISS_TTL
    else:
        ttl = _SETTLED_TTL if value.get("state") in _SETTLED else _OPEN_TTL
    _cache[pi_id] = (time.monotonic() + ttl, value)


async def paid_with(pi_id: Optional[str], *, timeout: float = 2.5) -> Optional[dict]:
    """How this payment was made, or None when Stripe cannot say right now."""
    if not pi_id or not str(pi_id).startswith("pi_"):
        return None
    pi_id = str(pi_id)
    hit = _cache.get(pi_id)
    if hit is not None and hit[0] > time.monotonic():
        return hit[1]
    stripe_mod = _stripe()
    if stripe_mod is None:
        return None
    try:
        intent = await stripe_call(
            stripe_mod.PaymentIntent.retrieve, pi_id,
            expand=["latest_charge", "payment_method"], timeout=timeout)
        value = describe(intent)
    except asyncio.CancelledError:
        raise
    except Exception as exc:  # noqa: BLE001 — the page opens without it
        logging.warning("[PaidWith] could not read %s: %s", pi_id, type(exc).__name__)
        value = None
    _remember(pi_id, value)
    return value


async def paid_with_many(pi_ids: Iterable[Optional[str]], *, timeout: float = 4.0) -> dict[str, Optional[dict]]:
    """The same for several payments at once (the rider's page)."""
    wanted = list(dict.fromkeys(str(p) for p in pi_ids if p))
    if not wanted:
        return {}
    answers = await asyncio.gather(*(paid_with(p, timeout=timeout) for p in wanted), return_exceptions=True)
    return {p: (a if isinstance(a, dict) else None) for p, a in zip(wanted, answers)}
