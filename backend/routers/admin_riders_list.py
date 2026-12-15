"""The panel's Pasajeros page as ONE table (owner 2026-11-18, approved drawing
https://claude.ai/artifact/3PRGKiMqbLtYVhYC8DdG5H, artboard "Pasajeros").

  GET /admin/people/riders?tab=&state=&app=&pay=&active=&sort=&q=&page=&size=
      → the tab counts, the four tiles and one page of rows, filtered,
        sorted and paginated here (the old page downloaded every rider and
        every Firestore profile into the browser to filter them there)

Tabs keep the old page's meaning (PeopleGridScreen, index-azyIyM-i.js):
  todos          every account except deleted ones (CLAUDE.md #82)
  verificados    not blocked/deactivated/deleted and verification approved
  por_verificar  not blocked/deactivated/deleted and not approved
  bloqueados / desactivados / eliminados   by the account column
"Approved" is the panel's own rule (Nt + the /admin/verifications override):
the verification word when it is set, else is_verified. Firestore is never
read — it only mirrors these columns (CLAUDE.md #61).

The zone is the city and state of the rider's latest trip ADDRESS (or the
account's city), never a GPS point (CLAUDE.md #67); AL / FL fall back to the
offline market contours of that trip's pickup. No geocoder, no Stripe: the
payment label is what the server already stores. A fixed handful of queries
whatever the number of riders.

Modern page (owner 2026-12-14, approved drawing panel_redesign/pasajeros):
each row also says whether the rider is looking for a driver right now
(`searching`), their next reservation with its time in the pickup's own zone
(`resv`, CLAUDE.md #68), the saved method's brand and last four (`card`),
whether they ride VIP (`vip`), whether they never sent an ID (`no_id`, the
same rule as GET /admin/riders/without-id, CLAUDE.md #101) and where the face
is in their photo (`photo_face`, CLAUDE.md #87). The tab "Sin identificación"
is `tab=sin_id`; its count rides in `more_counts` (the six `counts` keep
their meaning). Three more batched queries, still none per rider.
"""
from __future__ import annotations

import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Optional

from fastapi import APIRouter, Depends, Query
from sqlalchemy import and_, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import AppConfig, Document, RiderPaymentMethod, Trip, User, get_db
from routers.admin_home import _MON, _aware, _iso, _place, _short_name
from services import local_zone, photo_face
from services.market_area import market_of
from services.vehicle_tiers import LEGACY_TIER_MAP, TIER_VIP
from utils.helpers import is_real_reservation
from utils.security import _require_dispatch_auth

router = APIRouter()
logger = logging.getLogger(__name__)

TABS = ("todos", "verificados", "por_verificar", "bloqueados", "desactivados", "eliminados")
# Tabs counted outside `counts` (a subset of another tab).
MORE_TABS = ("sin_id",)
SORTS = ("recientes", "activos", "actividad", "viajes", "nombre")
SIZES = (25, 50, 100)
_DELETED = {"deleted", "pending_deletion"}
_LOCKED = {"blocked", "deactivated"} | _DELETED
_LIVE = ("accepted", "driver_en_route", "arrived", "in_trip")
_RESERVED = ("scheduled", "scheduled_accepted", "scheduled_active")   # admin_reservations
_CANCELLED = ("cancelled", "canceled")
_SEARCH_WINDOW = timedelta(hours=12)       # a 'requested' this old is still "buscando" (admin_home)
_FAR_RESERVATION = timedelta(minutes=60)   # a requested booked further ahead is a reservation
_RESV_BEHIND = timedelta(hours=3)          # an overdue reservation stays in sight (admin_reservations)
_STACK = 4                                 # faces in the "En un viaje ahora" tile
_VIP_TYPES = tuple(sorted({TIER_VIP} | {k for k, v in LEGACY_TIER_MAP.items() if v == TIER_VIP}))
# Same rule as admin_riders_no_id.without_id_clause().
_NO_ID_HIDDEN = {"blocked", "deactivated", "deleted", "pending_deletion"}
_SYSTEM_EMAIL = "web@cruiseinride.com"
# "vieja": below the store's forced minimum, or this many builds behind the
# newest build any rider reports on the same platform.
_OLD_BEHIND = 10
_MIN_BUILD_KEYS = {"ios": "force_update_min_build_ios", "android": "force_update_min_build_android"}

_STATE_NAMES = {
    "alabama": "AL", "florida": "FL", "georgia": "GA", "mississippi": "MS",
    "tennessee": "TN", "louisiana": "LA", "texas": "TX", "south carolina": "SC",
    "north carolina": "NC", "new york": "NY", "new jersey": "NJ", "illinois": "IL",
    "california": "CA", "virginia": "VA", "ohio": "OH", "pennsylvania": "PA",
}
_ST_PART = re.compile(r"^([A-Z]{2})(?:\s+\d{5}(?:-\d{4})?)?$")
_ENDING_IN = re.compile(r"^\s*(.+?)\s+(?:ending in|termina en)\s+(\d{2,4})\s*$", re.I)
_DOTS = re.compile(r"^\s*(.+?)\s*(?:•|\*|·)+\s*(\d{2,4})\s*$")
_TYPE_LABEL = {
    "apple_pay": "Apple Pay", "applepay": "Apple Pay", "google_pay": "Google Pay",
    "googlepay": "Google Pay", "cash": "Efectivo", "cruise_cash": "Cruise Cash",
    "stripe_card": "Tarjeta", "card": "Tarjeta", "credit_card": "Tarjeta", "debit_card": "Tarjeta",
}


def verification_word(u) -> str:
    """approved | rejected | waitlist | pending — the panel's own rule."""
    raw = (u.verification_status or "").strip().lower()
    if raw in ("", "none"):
        return "approved" if u.is_verified else "pending"
    return raw if raw in ("approved", "rejected", "waitlist") else "pending"


def account_word(u) -> str:
    s = (u.status or "active").strip().lower()
    if s in _DELETED:
        return "deleted"
    return s if s in ("blocked", "deactivated") else "active"


def never_sent_id(u) -> bool:
    """A live rider who never sent an ID and no rule approved — the panel's
    "Sin identificación" (admin_riders_no_id.without_id_clause, #101)."""
    return ((u.status if u.status is not None else "active") not in _NO_ID_HIDDEN
            and (u.verification_status or "").strip() in ("", "none")
            and not u.is_verified)


def tabs_of(u) -> list[str]:
    acct = (u.status or "active").strip().lower()
    if acct in _DELETED:
        return ["eliminados"]
    out = ["todos"]
    if acct == "blocked":
        out.append("bloqueados")
    elif acct == "deactivated":
        out.append("desactivados")
    else:
        out.append("verificados" if verification_word(u) == "approved" else "por_verificar")
    if never_sent_id(u):
        out.append("sin_id")
    return out


def city_state(address: Optional[str]) -> tuple[Optional[str], Optional[str]]:
    """('Margate', 'FL') from '100 Main St, Margate, FL 33063, USA'."""
    parts = [p.strip() for p in (address or "").split(",") if p.strip()]
    while parts and parts[-1].lower() in ("usa", "us", "united states", "estados unidos"):
        parts.pop()
    for i in range(len(parts) - 1, 0, -1):
        part = parts[i]
        m = _ST_PART.match(part)
        st = m.group(1) if m else _STATE_NAMES.get(re.sub(r"\s+\d{5}.*$", "", part).strip().lower())
        if st:
            city = parts[i - 1]
            if re.match(r"^\d", city) or len(city) > 40:
                return None, st
            return city, st
    return None, None


def payment_label(rows: list) -> Optional[str]:
    """'Amex •••• 9004' / 'Apple Pay' for the default (else first) method."""
    if not rows:
        return None
    pm = rows[0]
    name = (pm.display_name or "").strip()
    m = _ENDING_IN.match(name) or _DOTS.match(name)
    if m:
        return f"{m.group(1).strip()} •••• {m.group(2)}"
    typ = (pm.method_type or "").strip().lower()
    if name and name.lower() not in ("card", "tarjeta"):
        return name
    return _TYPE_LABEL.get(typ, typ.replace("_", " ").title() if typ else "Tarjeta")


_BRAND_WORDS = (("american express", "amex"), ("amex", "amex"), ("mastercard", "mastercard"),
                ("master card", "mastercard"), ("visa", "visa"), ("discover", "discover"),
                ("diners", "diners"), ("jcb", "jcb"), ("unionpay", "unionpay"))
_WALLETS = {"apple_pay": "apple_pay", "applepay": "apple_pay",
            "google_pay": "google_pay", "googlepay": "google_pay"}


def card_of(rows: list) -> Optional[dict]:
    """{'brand': 'visa', 'last4': '4242'} for the method payment_label names,
    so the panel can draw the brand's badge. Brands: visa, mastercard, amex,
    discover, diners, jcb, unionpay, apple_pay, google_pay, cash,
    cruise_cash, card (anything else)."""
    if not rows:
        return None
    pm = rows[0]
    name = (pm.display_name or "").strip()
    low = name.lower()
    typ = (pm.method_type or "").strip().lower().replace(" ", "_")
    m = _ENDING_IN.match(name) or _DOTS.match(name)
    last4 = m.group(2)[-4:] if m else None
    if typ in _WALLETS:
        return {"brand": _WALLETS[typ], "last4": last4}
    if "apple pay" in low:
        return {"brand": "apple_pay", "last4": last4}
    if "google pay" in low:
        return {"brand": "google_pay", "last4": last4}
    if typ in ("cash", "cruise_cash"):
        return {"brand": typ, "last4": None}
    head = (m.group(1) if m else name).strip().lower()
    for word, brand in _BRAND_WORDS:
        if head.startswith(word):
            return {"brand": brand, "last4": last4}
    return {"brand": "card", "last4": last4}


def reservation_parts(at: datetime, lat, lng, now: datetime) -> tuple[str, str]:
    """('', '9:30 PM') today, ('mañana', '6:15 AM'), else ('16 dic', '9:30 PM')
    — in the pickup's own zone (CLAUDE.md #68)."""
    try:
        zone = local_zone.zone_for(lat, lng)
    except Exception as exc:  # noqa: BLE001 — a label never breaks the list
        logger.warning("[Riders] zone lookup failed for reservation label: %s", exc)
        zone = timezone.utc
    local = at.astimezone(zone)
    clock = f"{local.hour % 12 or 12}:{local.minute:02d} {'AM' if local.hour < 12 else 'PM'}"
    delta = (local.date() - now.astimezone(zone).date()).days
    day = ("" if delta == 0 else "mañana" if delta == 1 else "ayer" if delta == -1
           else f"{local.day} {_MON[local.month - 1]}")
    return day, clock


def reservation_when(at: datetime, lat, lng, now: datetime) -> str:
    """'9:30 PM' today, 'mañana 6:15 AM', else '16 dic 9:30 PM'."""
    day, clock = reservation_parts(at, lat, lng, now)
    return f"{day} {clock}".strip()


def _far_reservation(t, now: datetime) -> bool:
    """A 'requested' row booked ahead and more than an hour away is a
    reservation, not a rider waiting for a driver now (rule #84)."""
    sched = _aware(t.scheduled_at)
    return bool(sched and is_real_reservation(t) and sched > now + _FAR_RESERVATION)


def build_of(app_version: Optional[str]) -> Optional[int]:
    """760 from '1.1.6+760', '1.1.6 (760)' or '760'."""
    text = (app_version or "").strip()
    if not text:
        return None
    m = re.search(r"[+(]\s*(\d{2,6})\s*\)?\s*$", text) or re.fullmatch(r"(\d{2,6})", text)
    if m is None:
        nums = re.findall(r"\d+", text)
        return int(nums[-1]) if nums and len(nums[-1]) >= 3 else None
    return int(m.group(1))


def platform_of(u) -> Optional[str]:
    p = (u.platform or "").strip().lower()
    if p in ("ios", "iphone", "ipad"):
        return "ios"
    if p == "android":
        return "android"
    if p == "web" or (not p and (u.registration_source or "").strip().lower() == "web"):
        return "web"
    return None


def _digits(text: Optional[str]) -> str:
    return re.sub(r"\D", "", text or "")


def _day(at: Optional[datetime], lat, lng) -> str:
    """'15 nov' in the pickup's own day (CLAUDE.md #68)."""
    if at is None:
        return ""
    local = at.astimezone(local_zone.zone_for(lat, lng))
    return f"{local.day} {_MON[local.month - 1]}"


@router.get("/admin/people/riders", dependencies=[Depends(_require_dispatch_auth)])
async def riders_list(
    tab: str = Query("todos"), state: str = Query("all"), app: str = Query(""),
    pay: str = Query(""), active: str = Query(""), sort: str = Query("recientes"),
    q: str = Query("", max_length=120), page: int = Query(1, ge=1, le=10000),
    size: int = Query(25), db: AsyncSession = Depends(get_db),
):
    tab = tab if tab in TABS + MORE_TABS else "todos"
    sort = sort if sort in SORTS else "recientes"
    size = size if size in SIZES else 25
    state = state.upper() if state.upper() in ("AL", "FL") else "all"
    now = datetime.now(timezone.utc)

    is_rider = and_(
        User.role == "rider",
        or_(User.registration_source.is_(None), User.registration_source != "system"),
        func.lower(func.coalesce(User.email, "")) != _SYSTEM_EMAIL,
    )
    rider_ids = select(User.id).where(is_rider).scalar_subquery()

    # 1. The riders — only the columns this page shows (never ssn/passwords).
    riders = (await db.execute(select(
        User.id, User.first_name, User.last_name, User.email, User.phone, User.photo_url,
        User.status, User.verification_status, User.is_verified, User.platform,
        User.app_version, User.registration_source, User.created_at, User.last_active_at,
        User.last_foreground_at, User.drive_city, User.drive_state, User.id_photo_url,
        User.selfie_url, User.license_front_url, User.license_back_url, User.video_url,
        User.auth_provider,
    ).where(is_rider))).all()

    # 2. Completed trips per rider.
    trip_counts = dict((await db.execute(
        select(Trip.rider_id, func.count(Trip.id))
        .where(Trip.rider_id.in_(rider_ids), Trip.status == "completed")
        .group_by(Trip.rider_id))).all())

    # 3. Latest completed trip and 4. latest trip of any kind (zone, 30 days).
    def latest(where):
        ranked = select(
            Trip.id, Trip.rider_id, Trip.status, Trip.fare, Trip.tip_amount,
            Trip.pickup_address, Trip.dropoff_address, Trip.pickup_lat, Trip.pickup_lng,
            Trip.is_airport, Trip.airport_code, Trip.created_at, Trip.completed_at,
            func.row_number().over(partition_by=Trip.rider_id,
                                   order_by=(Trip.created_at.desc(), Trip.id.desc())).label("rk"),
        ).where(Trip.rider_id.in_(rider_ids), *where).subquery()
        return select(ranked).where(ranked.c.rk == 1)
    last_done = {r.rider_id: r for r in (await db.execute(latest([Trip.status == "completed"]))).all()}
    last_any = {r.rider_id: r for r in (await db.execute(latest([]))).all()}

    # 5. Rides on the way now.
    live = {}
    for r in (await db.execute(
            select(Trip.id, Trip.rider_id, Trip.status, Trip.fare, Trip.pickup_address,
                   Trip.dropoff_address, Trip.pickup_lat, Trip.pickup_lng, Trip.is_airport,
                   Trip.airport_code)
            .where(Trip.rider_id.in_(rider_ids), Trip.status.in_(_LIVE),
                   Trip.created_at >= now - timedelta(days=2))
            .order_by(Trip.created_at.desc()))).all():
        live.setdefault(r.rider_id, r)

    # 5b. Waiting for a driver now (newest per rider), and 5c. the next
    # reservation (soonest per rider) — one query for both.
    searching, resv = {}, {}
    for r in (await db.execute(
            select(Trip.id, Trip.rider_id, Trip.status, Trip.driver_id, Trip.pickup_address,
                   Trip.dropoff_address, Trip.pickup_lat, Trip.pickup_lng, Trip.is_airport,
                   Trip.airport_code, Trip.scheduled_at, Trip.created_at)
            .where(Trip.rider_id.in_(rider_ids), or_(
                and_(Trip.status == "requested", Trip.created_at >= now - _SEARCH_WINDOW),
                and_(Trip.status.in_(_RESERVED + ("requested",)), Trip.scheduled_at.isnot(None),
                     Trip.scheduled_at >= now - _RESV_BEHIND)))
            .order_by(Trip.created_at.desc(), Trip.id.desc()))).all():
        far = r.status == "requested" and _far_reservation(r, now)
        if r.status in _RESERVED or far:
            at = _aware(r.scheduled_at)
            if at is None or at < now - _RESV_BEHIND:
                continue
            best = resv.get(r.rider_id)
            if best is None or at < _aware(best.scheduled_at):
                resv[r.rider_id] = r
        elif r.status == "requested":
            made = _aware(r.created_at)
            if made is not None and made >= now - _SEARCH_WINDOW:
                searching.setdefault(r.rider_id, r)

    # 5d. Riders who ride VIP (any VIP trip that was not cancelled).
    vip_ids = {uid for (uid,) in (await db.execute(
        select(Trip.rider_id).where(
            Trip.rider_id.in_(rider_ids),
            func.lower(func.coalesce(Trip.vehicle_type, "")).in_(_VIP_TYPES),
            Trip.status.notin_(_CANCELLED)).distinct())).all()}

    # 6. Saved payment methods, default first.
    methods: dict[int, list] = {}
    for r in (await db.execute(
            select(RiderPaymentMethod.user_id, RiderPaymentMethod.method_type,
                   RiderPaymentMethod.display_name)
            .where(RiderPaymentMethod.user_id.in_(rider_ids),
                   RiderPaymentMethod.method_type != "bank_account")
            .order_by(RiderPaymentMethod.user_id, RiderPaymentMethod.is_default.desc(),
                      RiderPaymentMethod.created_at))).all():
        methods.setdefault(r.user_id, []).append(r)

    # 7. Who uploaded documents, and the store's forced minimum builds.
    with_docs = {uid for (uid,) in (await db.execute(
        select(Document.user_id).where(Document.user_id.in_(rider_ids)).distinct())).all()}
    mins = {}
    for key, value in (await db.execute(select(AppConfig.key, AppConfig.value).where(
            AppConfig.key.in_(list(_MIN_BUILD_KEYS.values()))))).all():
        try:
            mins[key] = int((value or "0").strip())
        except ValueError:
            pass

    newest: dict[str, int] = {}
    for u in riders:
        p, b = platform_of(u), build_of(u.app_version)
        if p in ("ios", "android") and b:
            newest[p] = max(newest.get(p, 0), b)

    def trip_brief(t) -> dict:
        return {"id": t.id, "from": _place(t.pickup_address, t), "to": _place(t.dropoff_address, t)}

    items = []
    for u in riders:
        full = f"{u.first_name or ''} {u.last_name or ''}".strip()
        any_t, done_t, live_t = last_any.get(u.id), last_done.get(u.id), live.get(u.id)
        city, st = None, None
        for addr in ((any_t.pickup_address, any_t.dropoff_address) if any_t else ()):
            city, st = city_state(addr)
            if st:
                break
        if not st and (u.drive_state or u.drive_city):
            city, st = (u.drive_city or None), (u.drive_state or "").strip().upper() or None
        market = st if st in ("AL", "FL") else (
            market_of(any_t.pickup_lat, any_t.pickup_lng) if any_t else None)
        zone = ", ".join(x for x in (city, st) if x) or None
        p, b = platform_of(u), build_of(u.app_version)
        floor = mins.get(_MIN_BUILD_KEYS.get(p or "", ""), 0)
        old = bool(b and p in ("ios", "android") and (
            (floor > 0 and b < floor) or newest.get(p, 0) - b >= _OLD_BEHIND))
        has_docs = u.id in with_docs or any((u.id_photo_url, u.selfie_url, u.license_front_url,
                                             u.license_back_url, u.video_url))
        verif = verification_word(u)
        seen = max((x for x in (_aware(u.last_active_at), _aware(u.last_foreground_at)) if x),
                   default=None)
        last = None
        if done_t is not None:
            at = _aware(done_t.completed_at) or _aware(done_t.created_at)
            last = {**trip_brief(done_t), "at": _iso(at),
                    "day": _day(at, done_t.pickup_lat, done_t.pickup_lng),
                    "fare": round(float(done_t.fare or 0) + float(done_t.tip_amount or 0), 2)}
        live_row = None
        if live_t is not None:
            lc, ls = city_state(live_t.pickup_address)
            live_row = {**trip_brief(live_t), "status": live_t.status,
                        "fare": round(float(live_t.fare or 0), 2),
                        "zone": ", ".join(x for x in (lc, ls) if x) or zone}
        search_t, resv_t = searching.get(u.id), resv.get(u.id)
        search_row = ({**trip_brief(search_t), "at": _iso(_aware(search_t.created_at))}
                      if search_t is not None and live_t is None else None)
        resv_row = None
        if resv_t is not None:
            at = _aware(resv_t.scheduled_at)
            day, clock = reservation_parts(at, resv_t.pickup_lat, resv_t.pickup_lng, now)
            resv_row = {"id": resv_t.id, "at": _iso(at), "status": resv_t.status,
                        "driver": bool(resv_t.driver_id), "day": day, "clock": clock,
                        "when": f"{day} {clock}".strip()}
        provider = (u.auth_provider or "").strip().lower()
        rank = 3 if live_row else 2 if search_row else 1 if resv_row else 0
        items.append({
            "u": u, "tabs": tabs_of(u), "market": market, "platform": p,
            "pay_n": len(methods.get(u.id, [])), "seen": seen,
            "trips": int(trip_counts.get(u.id, 0)), "rank": rank,
            "any_at": _aware(any_t.created_at) if any_t else None,
            "row": {
                "id": u.id, "name": full or "Sin nombre", "short": _short_name(full) or "Sin nombre",
                "first_name": u.first_name or "", "last_name": u.last_name or "",
                "photo": u.photo_url or None, "phone": u.phone or "", "email": u.email or "",
                "since": _iso(_aware(u.created_at)), "zone": zone, "market": market,
                "trips": int(trip_counts.get(u.id, 0)), "last": last, "live": live_row,
                "ever_asked": any_t is not None, "searching": search_row, "resv": resv_row,
                "vip": u.id in vip_ids,
                "pay": payment_label(methods.get(u.id, [])), "pay_n": len(methods.get(u.id, [])),
                "card": card_of(methods.get(u.id, [])),
                "verif": "no_docs" if verif == "pending" and not has_docs else verif,
                "no_id": never_sent_id(u),
                "account": account_word(u),
                "provider": provider if provider in ("apple", "google") else None,
                "app": {"platform": p, "build": b, "old": old},
                "active_at": _iso(seen),
                "photo_face": None,
            },
        })

    # Filters other than the tab — the tab counts follow them.
    qq = q.strip().lower()
    q_id = qq.lstrip("#")
    q_digits = _digits(qq)

    def matches(it) -> bool:
        if state != "all" and it["market"] != state:
            return False
        if app in ("ios", "android", "web") and it["platform"] != app:
            return False
        if pay == "con" and it["pay_n"] == 0 or pay == "sin" and it["pay_n"] > 0:
            return False
        if active in ("7d", "30d"):
            days = 7 if active == "7d" else 30
            if it["seen"] is None or it["seen"] < now - timedelta(days=days):
                return False
        if qq:
            r = it["row"]
            if q_id.isdigit() and str(r["id"]) == q_id:
                return True
            hay = f"{r['name']} {r['email']} {r['phone']}".lower()
            if qq not in hay and not (len(q_digits) >= 3 and q_digits in _digits(r["phone"])):
                return False
        return True

    shown = [it for it in items if matches(it)]
    counts = {k: 0 for k in TABS}
    more_counts = {k: 0 for k in MORE_TABS}
    for it in shown:
        for k in it["tabs"]:
            if k in counts:
                counts[k] += 1
            elif k in more_counts:
                more_counts[k] += 1
    rows = [it for it in shown if tab in it["tabs"]]

    epoch = datetime(1970, 1, 1, tzinfo=timezone.utc)
    if sort == "activos":
        # On a ride, then waiting for a driver, then with a reservation; then
        # whoever opened the app last.
        rows.sort(key=lambda it: (it["rank"], it["seen"] or epoch, it["u"].id), reverse=True)
    elif sort == "actividad":
        rows.sort(key=lambda it: (it["seen"] or epoch, it["u"].id), reverse=True)
    elif sort == "viajes":
        rows.sort(key=lambda it: (it["trips"], it["any_at"] or epoch, it["u"].id), reverse=True)
    elif sort == "nombre":
        rows.sort(key=lambda it: (it["row"]["name"].lower(), it["u"].id))
    else:
        rows.sort(key=lambda it: (_aware(it["u"].created_at) or epoch, it["u"].id), reverse=True)

    total = len(rows)
    pages = max(1, -(-total // size))
    page = min(page, pages)
    page_rows = [it["row"] for it in rows[(page - 1) * size: page * size]]

    # The tiles — every account but deleted ones, no filters.
    alive = [it for it in items if "eliminados" not in it["tabs"]]
    live_now = sorted((it["row"] for it in alive if it["row"]["live"]),
                      key=lambda r: r["live"]["id"], reverse=True)
    cutoff = now - timedelta(days=30)
    asked = [it for it in alive if it["any_at"] and it["any_at"] >= cutoff]
    with_card = sum(1 for it in alive if it["pay_n"] > 0)
    stack = [{"id": r["id"], "name": r["short"], "photo": r["photo"], "photo_face": None,
              "trip_id": r["live"]["id"], "status": r["live"]["status"]} for r in live_now[:_STACK]]
    week = [it for it in alive if (_aware(it["u"].created_at) or epoch) >= now - timedelta(days=7)]
    src = [(it["u"].registration_source or "").strip().lower() for it in week]
    tiles = {
        "live": {"n": len(live_now),
                 "first": ({"name": live_now[0]["short"], "zone": live_now[0]["live"]["zone"],
                            "trip_id": live_now[0]["live"]["id"]} if live_now else None),
                 "riders": stack},
        "asked_30d": {"n": len(asked), "AL": sum(1 for it in asked if it["market"] == "AL"),
                      "FL": sum(1 for it in asked if it["market"] == "FL")},
        "with_card": {"n": with_card, "without": len(alive) - with_card},
        "to_verify": sum(1 for it in alive if "por_verificar" in it["tabs"]),
        "without_id": sum(1 for it in alive if "sin_id" in it["tabs"]),
        "new_week": {"n": len(week), "web": src.count("web"), "panel": src.count("dispatch"),
                     "app": sum(1 for s in src if s not in ("web", "dispatch"))},
    }

    # Where the face is in each photo shown (one AppConfig read; photos not
    # looked at yet are queued and show centred until a later poll).
    photos = {r["id"]: r["photo"] for r in page_rows + stack if r["photo"]}
    if photos:
        try:
            faces = await photo_face.faces_for(db, photos)
        except Exception as exc:  # noqa: BLE001 — a crop never breaks the list
            logger.warning("[Riders] photo faces unavailable: %s", exc)
            faces = {}
        for r in page_rows + stack:
            r["photo_face"] = faces.get(r["id"])

    return {"now": _iso(now), "tab": tab, "sort": sort, "counts": counts,
            "more_counts": more_counts, "tiles": tiles,
            "total_accounts": len(alive), "new_7d": len(week),
            "page": page, "pages": pages, "size": size, "total": total, "rows": page_rows}
