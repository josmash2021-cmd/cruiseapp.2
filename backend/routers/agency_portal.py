"""Cruise in Ride Partners — the agency portal's API (owner 2026-12-22).

Travel agencies log in here, never into the dispatch panel. Each agency sees
ONLY its own trips (agency_trips), books reservations only (pickup ≥ 60 min
ahead), and is billed monthly: every trip is a "Paga Cruise" ride
(funding_source dispatch_courtesy — the driver is paid by Cruise exactly as
for a panel courtesy) and agency_trips.price_cents is what the agency owes.
Contract: docs/agency_portal_api.md. The owner side is routers/admin_agencies.py.
"""

import asyncio
import hashlib
import hmac as _hmac
import json
import time
import logging
import re
import secrets
from datetime import datetime, timedelta, timezone
from typing import Optional

import jwt
from fastapi import APIRouter, Depends, HTTPException, Query, Request, Response
from pydantic import BaseModel, Field
from sqlalchemy import and_, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from config import PUBLIC_URL
from models.database import (
    Agency, AgencyAudit, AgencyTrip, AgencyUser, AppConfig, RideQuote, SupportChat,
    SupportMessage, Trip, User, Vehicle, get_db,
)
from utils.helpers import _abs_photo_url, utc_now, vehicle_car_line
from utils.security import JWT_ALGORITHM, JWT_SECRET, pwd

router = APIRouter()

COOKIE = "cruise_partner"
SESSION_DAYS = 30
MIN_LEAD_MIN = 60            # every agency trip is a reservation, ≥ 1 h ahead (owner)
FREE_CANCEL_MIN = 60         # free to cancel until 1 h before the pickup
LATE_FEE_CENTS = {"vip": 1000}
LATE_FEE_DEFAULT_CENTS = 500
TIERS = (                     # what the portal offers, in this order
    ("standard", "Standard", 4, True),
    ("electric_pro", "Electric Pro", 4, False),   # owner: shown, not bookable
    ("premium", "Premium", 6, True),
    ("vip", "VIP", 7, True),
)
_SETUP_PREFIX = "agency_setup:"
_LIVE = ("accepted", "driver_en_route", "arrived", "in_trip", "scheduled_active")
_ACTIVE = ("requested", "accepted", "driver_en_route", "arrived", "in_trip", "scheduled_active")
_UPCOMING = ("scheduled", "scheduled_accepted")
_DONE = ("completed",)
_CANCELLED = ("cancelled", "canceled")


# ── session ────────────────────────────────────────────────────────────────

def _session_key() -> str:
    """Agency sessions are signed with their OWN key, derived from the app's
    secret: an agency cookie must never verify as an app/web user token —
    many web endpoints read int(sub) of anything JWT_SECRET signed (review
    2026-12-22: an agency user could act as users.id == his own id)."""
    return _hmac.new(JWT_SECRET.encode(), b"cruise-partners-session-v1", "sha256").hexdigest()


_AUD = "partners"


def mint_session(user: AgencyUser) -> str:
    now = datetime.now(timezone.utc)
    return jwt.encode({
        "sub": f"agency:{user.id}", "aud": _AUD, "type": "agency",
        "v": int(user.token_version or 0), "iat": int(now.timestamp()),
        "exp": int((now + timedelta(days=SESSION_DAYS)).timestamp()),
    }, _session_key(), algorithm=JWT_ALGORITHM)


def decode_session(token: str) -> Optional[dict]:
    """(user_id, version) of a valid agency cookie, else None."""
    try:
        payload = jwt.decode(token, _session_key(), algorithms=[JWT_ALGORITHM], audience=_AUD)
    except jwt.PyJWTError:
        return None
    sub = str(payload.get("sub") or "")
    if payload.get("type") != "agency" or not sub.startswith("agency:"):
        return None
    try:
        return {"user_id": int(sub.split(":", 1)[1]), "v": int(payload.get("v", -1))}
    except ValueError:
        return None


def _set_cookie(response: Response, request: Request, token: str) -> None:
    from routers.dispatch import _panel_cookie_secure
    response.set_cookie(COOKIE, token, max_age=SESSION_DAYS * 86400, path="/",
                        secure=_panel_cookie_secure(request), httponly=True, samesite="strict")
    response.headers["Cache-Control"] = "no-store"


class Ctx:
    def __init__(self, user: AgencyUser, agency: Agency, db: AsyncSession, ip: str):
        self.user, self.agency, self.db, self.ip = user, agency, db, ip


def _ip(request: Request) -> str:
    return request.client.host if request.client else "unknown"


async def current(request: Request, db: AsyncSession = Depends(get_db)) -> Ctx:
    token = request.cookies.get(COOKIE)
    if not token:
        raise HTTPException(401, "Inicia sesión para continuar.")
    sess = decode_session(token)
    if sess is None:
        raise HTTPException(401, "Tu sesión terminó. Vuelve a entrar.")
    user = await db.get(AgencyUser, sess["user_id"])
    if (user is None or user.status != "active"
            or sess["v"] != int(user.token_version or 0)):
        raise HTTPException(401, "Tu sesión terminó. Vuelve a entrar.")
    agency = await db.get(Agency, user.agency_id)
    if agency is None or agency.status != "active":
        raise HTTPException(403, "La cuenta de la agencia está pausada. Escribe a Cruise.")
    # CSRF: the cookie is SameSite=Strict and a write must also carry this header.
    if request.method not in ("GET", "HEAD") and request.headers.get("x-partners") != "1":
        raise HTTPException(403, "Solicitud no permitida.")
    return Ctx(user, agency, db, _ip(request))


_SEEN: dict[tuple, float] = {}


async def audit(ctx: Ctx, action: str, trip_id: Optional[int] = None) -> None:
    """The owner sees every action of every agency user. Never breaks the call.
    The same "abrió …" by the same person within 10 min is one line (the
    portal re-reads a page while it is open)."""
    if action.startswith("abrió"):
        key = (ctx.user.id, action)
        now = time.monotonic()
        if now - _SEEN.get(key, 0.0) < 600:
            return
        _SEEN[key] = now
        if len(_SEEN) > 20000:
            _SEEN.clear()
    try:
        ctx.db.add(AgencyAudit(agency_id=ctx.agency.id, agency_user_id=ctx.user.id,
                               action=action[:240], trip_id=trip_id, ip=ctx.ip))
        await ctx.db.commit()
    except Exception as exc:  # noqa: BLE001
        logging.warning("[Agency] audit write failed: %s", exc)
        await ctx.db.rollback()


def _user_out(u: AgencyUser) -> dict:
    return {"id": u.id, "name": u.name, "username": u.username, "role": u.role}


async def _agency_out(db: AsyncSession, a: Agency) -> dict:
    used = await credit_used_cents(db, a.id)
    return {"id": a.id, "name": a.name, "city": a.city or "",
            "credit_limit_cents": int(a.credit_limit_cents or 0), "credit_used_cents": used}


# ── auth ───────────────────────────────────────────────────────────────────

class LoginIn(BaseModel):
    login: str = Field(min_length=1, max_length=200)
    password: str = Field(min_length=1, max_length=200)


class SetupIn(BaseModel):
    token: str = Field(min_length=10, max_length=200)
    password: str = Field(min_length=10, max_length=200)


# Its own throttle (review 2026-12-22): the app's _record_login_failure feeds a
# global IP blacklist that would freeze every driver behind a shared address.
_FAILS: dict[str, list[float]] = {}
_WINDOW_S = 300


def _too_many(key: str, limit: int) -> bool:
    now = time.monotonic()
    hits = [t for t in _FAILS.get(key, []) if now - t < _WINDOW_S]
    if hits:
        _FAILS[key] = hits
    else:
        _FAILS.pop(key, None)
    return len(hits) >= limit


def _fail(*keys: str) -> None:
    now = time.monotonic()
    for k in keys:
        _FAILS.setdefault(k, []).append(now)
    if len(_FAILS) > 5000:  # bounded memory
        for k in list(_FAILS)[:2500]:
            _FAILS.pop(k, None)


_DUMMY_HASH = pwd.hash("cruise-partners-dummy-password")


@router.post("/agency/auth/login")
async def agency_login(body: LoginIn, request: Request, response: Response,
                       db: AsyncSession = Depends(get_db)):
    ip = _ip(request)
    login = body.login.strip().lower()
    if _too_many(f"{ip}|{login}", 5) or _too_many(ip, 30):
        raise HTTPException(429, "Demasiados intentos. Espera 5 minutos.")
    user = (await db.execute(select(AgencyUser).where(
        or_(AgencyUser.username == login, func.lower(AgencyUser.email) == login)
    ).order_by(AgencyUser.id))).scalars().first()
    # Always one bcrypt (off the event loop): the timing never says whether
    # the username exists.
    hashed = user.password_hash if (user and user.password_hash) else _DUMMY_HASH
    good = await asyncio.to_thread(pwd.verify, body.password, hashed)
    ok = bool(good and user and user.password_hash and user.status == "active")
    if not ok:
        _fail(f"{ip}|{login}", ip)
        raise HTTPException(401, "Usuario o contraseña incorrectos.")
    agency = await db.get(Agency, user.agency_id)
    if agency is None or agency.status != "active":
        raise HTTPException(403, "La cuenta de la agencia está pausada. Escribe a Cruise.")
    _FAILS.pop(f"{ip}|{login}", None)
    user.last_login_at = utc_now()
    db.add(AgencyAudit(agency_id=agency.id, agency_user_id=user.id,
                       action="inició sesión", ip=ip))
    await db.commit()
    _set_cookie(response, request, mint_session(user))
    return {"user": _user_out(user), "agency": await _agency_out(db, agency)}


def setup_key(token: str) -> str:
    return _SETUP_PREFIX + hashlib.sha256(token.encode()).hexdigest()


@router.post("/agency/auth/setup")
async def agency_setup(body: SetupIn, request: Request, response: Response,
                       db: AsyncSession = Depends(get_db)):
    ip = _ip(request)
    if _too_many(f"{ip}|setup", 10):
        raise HTTPException(429, "Demasiados intentos. Espera 5 minutos.")
    row = await db.get(AppConfig, setup_key(body.token))
    data = {}
    try:
        data = json.loads(row.value) if row else {}
    except ValueError:
        data = {}
    exp = data.get("exp")
    if not row or not exp or _aware(datetime.fromisoformat(exp)) < datetime.now(timezone.utc):
        _fail(f"{ip}|setup")
        raise HTTPException(400, "El enlace ya no sirve. Pide uno nuevo a Cruise.")
    user = await db.get(AgencyUser, int(data.get("user_id") or 0))
    if user is None or user.status != "active":
        raise HTTPException(400, "El enlace ya no sirve. Pide uno nuevo a Cruise.")
    user.password_hash = await asyncio.to_thread(pwd.hash, body.password)
    user.token_version = int(user.token_version or 0) + 1
    user.last_login_at = utc_now()
    await db.delete(row)
    db.add(AgencyAudit(agency_id=user.agency_id, agency_user_id=user.id,
                       action="creó su contraseña", ip=ip))
    await db.commit()
    agency = await db.get(Agency, user.agency_id)
    _set_cookie(response, request, mint_session(user))
    return {"user": _user_out(user), "agency": await _agency_out(db, agency)}


@router.post("/agency/auth/logout", status_code=204)
async def agency_logout(request: Request, response: Response, db: AsyncSession = Depends(get_db)):
    sess = decode_session(request.cookies.get(COOKIE) or "")
    if sess is not None:
        user = await db.get(AgencyUser, sess["user_id"])
        if user is not None and sess["v"] == int(user.token_version or 0):
            user.token_version = int(user.token_version or 0) + 1  # the cookie dies everywhere
            await db.commit()
    response.delete_cookie(COOKIE, path="/")
    response.headers["Cache-Control"] = "no-store"
    response.status_code = 204
    return response


@router.get("/agency/me")
async def agency_me(ctx: Ctx = Depends(current)):
    from routers.payments import MAPBOX_TOKEN
    return {"user": _user_out(ctx.user), "agency": await _agency_out(ctx.db, ctx.agency),
            "map_token": MAPBOX_TOKEN}


# ── places ─────────────────────────────────────────────────────────────────

@router.get("/agency/places/search")
async def agency_places_search(q: str = Query(..., min_length=2, max_length=120),
                               lat: Optional[float] = None, lng: Optional[float] = None,
                               ctx: Ctx = Depends(current)):
    from routers.misc import places_autocomplete
    try:
        data = await places_autocomplete(input=q, lat=lat if lat is not None else 25.7617,
                                         lng=lng if lng is not None else -80.1918)
    except HTTPException:
        raise HTTPException(502, "La búsqueda de direcciones no responde. Intenta otra vez.") from None
    return {"results": [
        {"place_id": p["place_id"], "title": p.get("main_text") or p.get("description") or "",
         "subtitle": p.get("secondary_text") or ""}
        for p in data.get("predictions", []) if p.get("place_id")
    ][:8]}


@router.get("/agency/places/details")
async def agency_places_details(place_id: str = Query(..., min_length=5, max_length=300),
                                ctx: Ctx = Depends(current)):
    from routers.misc import places_details
    from services import airports, cruise_ports
    try:
        d = await places_details(place_id=place_id)
    except HTTPException:
        raise HTTPException(502, "No se pudo leer esa dirección. Intenta otra vez.") from None
    lat, lng = d.get("lat"), d.get("lng")
    if lat is None or lng is None:
        raise HTTPException(400, "Esa dirección no tiene ubicación.")
    title = d.get("name") or ""
    address = d.get("address") or title
    if title and title not in address:
        address = f"{title}, {address}"
    out = {"address": address, "title": title, "lat": lat, "lng": lng,
           "kind": "addr", "airport": None, "port": None}
    code = airports.airport_near(lat, lng)
    if code:
        out["kind"], out["airport"] = "air", airports.describe(code)
    else:
        pid = cruise_ports.port_at(lat, lng)
        if pid:
            out["kind"], out["port"] = "port", cruise_ports.describe(pid)
    return out


# ── booking ────────────────────────────────────────────────────────────────

class PlaceIn(BaseModel):
    address: str = Field(min_length=3, max_length=300)
    lat: float = Field(ge=-90, le=90)
    lng: float = Field(ge=-180, le=180)


class QuoteIn(BaseModel):
    pickup: PlaceIn
    dropoff: PlaceIn
    stop: Optional[PlaceIn] = None
    scheduled_at: Optional[str] = Field(default=None, max_length=40)
    # The pickup's own wall clock ("2026-12-24T09:30"): the server turns it
    # into a moment with the pickup's zone (rule #68) — Alabama is Central.
    scheduled_local: Optional[str] = Field(default=None, max_length=20)


class PassengerIn(BaseModel):
    name: str = Field(min_length=2, max_length=80)
    phone: str = Field(min_length=7, max_length=30)
    lang: Optional[str] = Field(default=None, pattern="^(es|en)$")


class BookIn(QuoteIn):
    quote_id: str = Field(min_length=8, max_length=64)
    tier: str = Field(min_length=3, max_length=20)
    passenger: PassengerIn
    note: Optional[str] = Field(default=None, max_length=200)
    airport_end: Optional[str] = Field(default=None, pattern="^(pickup|dropoff)$")
    airline: Optional[str] = Field(default=None, max_length=80)
    cruise_end: Optional[str] = Field(default=None, pattern="^(pickup|dropoff)$")
    cruise_line: Optional[str] = Field(default=None, max_length=40)
    cruise_terminal: Optional[str] = Field(default=None, max_length=3)
    ship: Optional[str] = Field(default=None, max_length=80)
    flight: Optional[str] = Field(default=None, max_length=12)


def _earliest(now: Optional[datetime] = None) -> datetime:
    now = now or datetime.now(timezone.utc)
    t = now + timedelta(minutes=MIN_LEAD_MIN)
    return (t + timedelta(minutes=(15 - t.minute % 15) % 15)).replace(second=0, microsecond=0)


def _when_of(body) -> datetime:
    if body.scheduled_local:
        from services.local_zone import zone_for
        try:
            wall = datetime.fromisoformat(body.scheduled_local)
        except ValueError:
            raise HTTPException(400, "La fecha de recogida no es válida.") from None
        tz = zone_for(body.pickup.lat, body.pickup.lng)
        return _when(wall.replace(tzinfo=tz).isoformat())
    if not body.scheduled_at:
        raise HTTPException(400, "Elige el día y la hora de la recogida.")
    return _when(body.scheduled_at)


def _when(raw: str) -> datetime:
    try:
        dt = datetime.fromisoformat(raw.replace("Z", "+00:00"))
    except ValueError:
        raise HTTPException(400, "La fecha de recogida no es válida.") from None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    if dt < datetime.now(timezone.utc) + timedelta(minutes=MIN_LEAD_MIN - 1):
        raise HTTPException(400, "La recogida tiene que ser al menos 1 hora después de ahora.")
    if dt > datetime.now(timezone.utc) + timedelta(days=60):
        raise HTTPException(400, "Se reserva hasta con 60 días de anticipación.")
    return dt


def _phone(raw: str) -> str:
    digits = re.sub(r"\D", "", raw or "")
    if len(digits) == 11 and digits.startswith("1"):
        digits = digits[1:]
    if len(digits) != 10:
        raise HTTPException(400, "Escribe el teléfono del pasajero con 10 dígitos.")
    return "+1" + digits


async def credit_used_cents(db: AsyncSession, agency_id: int) -> int:
    """What the agency owes and has not paid yet: every trip not cancelled
    (and every late-cancel fee) since the last paid invoice. Invoices are
    marked paid by Cruise; until then everything counts."""
    paid_through = await _paid_through(db, agency_id)
    # Same basis as the invoices: a trip is billed in the month it ENDED, a
    # late-cancel fee in the month it was cancelled. Not ended yet = unpaid.
    q = (select(func.coalesce(func.sum(AgencyTrip.price_cents), 0))
         .select_from(AgencyTrip).join(Trip, Trip.id == AgencyTrip.trip_id)
         .where(AgencyTrip.agency_id == agency_id, Trip.status.notin_(_CANCELLED)))
    q2 = (select(func.coalesce(func.sum(AgencyTrip.fee_cents), 0))
          .where(AgencyTrip.agency_id == agency_id, AgencyTrip.fee_cents > 0))
    if paid_through is not None:
        q = q.where(or_(Trip.status.notin_(_DONE), Trip.completed_at >= paid_through))
        q2 = q2.where(AgencyTrip.cancelled_at >= paid_through)
    return int((await db.execute(q)).scalar() or 0) + int((await db.execute(q2)).scalar() or 0)


async def _paid_through(db: AsyncSession, agency_id: int) -> Optional[datetime]:
    row = await db.get(AppConfig, f"agency_paid_through:{agency_id}")
    if not row:
        return None
    try:
        return _aware(datetime.fromisoformat(row.value))
    except ValueError:
        return None


def _aware(dt: datetime) -> datetime:
    """A naive moment is read as Miami's wall clock (where billing lives)."""
    if dt.tzinfo is None:
        from zoneinfo import ZoneInfo
        return dt.replace(tzinfo=ZoneInfo("America/New_York")).astimezone(timezone.utc)
    return dt


@router.post("/agency/quote")
async def agency_quote(body: QuoteIn, ctx: Ctx = Depends(current)):
    from models.schemas import AdminTripQuoteIn
    from services.dispatch_trip_booking import create_admin_quote
    when = _when_of(body)
    q = AdminTripQuoteIn(
        rider_id=ctx.agency.rider_user_id,
        pickup_address=body.pickup.address, pickup_lat=body.pickup.lat, pickup_lng=body.pickup.lng,
        dropoff_address=body.dropoff.address, dropoff_lat=body.dropoff.lat, dropoff_lng=body.dropoff.lng,
        stop_address=body.stop.address if body.stop else None,
        stop_lat=body.stop.lat if body.stop else None,
        stop_lng=body.stop.lng if body.stop else None,
        scheduled_at=when.isoformat(), vehicle_type="standard",
    )
    res = await create_admin_quote(ctx.db, q)
    by_tier = {x["tier"]: x for x in res["quotes"]}
    tiers = []
    for key, label, seats, bookable in TIERS:
        item = by_tier.get(key)
        if item is None:
            continue
        tiers.append({"tier": key, "label": label, "seats": seats,
                      "price_cents": int(item["original_total_cents"]),
                      "available": bookable,
                      "note": None if bookable else "No disponible por ahora"})
    return {"quote_id": res["quote_id"], "expires_at": res["expires_at"],
            "distance_miles": res["distance_miles"], "duration_minutes": res["duration_minutes"],
            "earliest_at": _earliest().isoformat(), "tiers": tiers}


@router.post("/agency/trips")
async def agency_book(body: BookIn, ctx: Ctx = Depends(current)):
    from models.schemas import AdminCreateTripIn
    from services.dispatch_trip_booking import create_dispatch_trip
    when = _when_of(body)
    tier = body.tier.strip().lower()
    allowed = {k for k, _, _, ok in TIERS if ok}
    if tier not in allowed:
        raise HTTPException(400, "Ese carro no está disponible. Elige otro.")
    phone = _phone(body.passenger.phone)
    airline = None
    airport_end = None
    if body.airport_end:
        if not (body.airline or "").strip():
            raise HTTPException(400, "Elige la aerolínea del pasajero: así sale la terminal.")
        airport_end, airline = body.airport_end, body.airline.strip()
    elif body.cruise_end:
        if not (body.cruise_line or "").strip():
            raise HTTPException(400, "Elige la naviera del pasajero.")
        airport_end = body.cruise_end
        airline = f"cruise:{body.cruise_line.strip()}:{(body.cruise_terminal or '').strip().upper()}"
    lines = []
    if body.flight:
        flight = re.sub(r"[^A-Za-z0-9 ]", "", body.flight).upper().strip()[:10]
        if flight:
            lines.append(f"Flight: {flight}")
    note = (body.note or "").strip()
    if body.ship:
        note = (note + " · " if note else "") + f"Barco: {body.ship.strip()[:60]}"
    if note:
        lines.append(note[:200])
    first, _, last = body.passenger.name.strip().partition(" ")
    req = AdminCreateTripIn(
        rider_id=ctx.agency.rider_user_id,
        pickup_address=body.pickup.address, pickup_lat=body.pickup.lat, pickup_lng=body.pickup.lng,
        dropoff_address=body.dropoff.address, dropoff_lat=body.dropoff.lat, dropoff_lng=body.dropoff.lng,
        stop_address=body.stop.address if body.stop else None,
        stop_lat=body.stop.lat if body.stop else None,
        stop_lng=body.stop.lng if body.stop else None,
        vehicle_type=tier, scheduled_at=when.isoformat(),
        notes="\n".join(lines) or None, quote_id=body.quote_id,
        funding_mode="platform", airport_end=airport_end, airline=airline,
    )
    # Credit, BEFORE the trip exists (review 2026-12-22): the agency row is
    # locked (two bookings never both pass), the price is the quote's own,
    # and the billing row goes in the same commit as the trip — no driver
    # hears of a trip the agency could not pay, and no unbilled trip exists.
    await ctx.db.execute(select(Agency.id).where(Agency.id == ctx.agency.id).with_for_update())
    quote = await ctx.db.get(RideQuote, body.quote_id)
    if quote is None or quote.rider_id != ctx.agency.rider_user_id:
        raise HTTPException(400, "La cotización venció. Vuelve a cotizar.")
    try:
        price = next(int(x["original_total_cents"]) for x in json.loads(quote.quotes_json)
                     if x.get("tier") == tier)
    except (StopIteration, ValueError, KeyError, TypeError):
        raise HTTPException(400, "La cotización venció. Vuelve a cotizar.") from None
    used = await credit_used_cents(ctx.db, ctx.agency.id)
    if used + price > int(ctx.agency.credit_limit_cents or 0):
        raise HTTPException(400, "La agencia llegó a su límite de crédito. Escribe a Cruise.")
    flight_code = re.sub(r"[^A-Za-z0-9 ]", "", body.flight or "").upper().strip()[:10] or None
    port_label = None
    if body.airport_end and body.cruise_end and (body.cruise_line or "").strip():
        # An airport → port ride: the airline end goes through the booking,
        # the port end is written here (checked before anything exists).
        from services import cruise_ports
        end = body.cruise_end
        place = body.pickup if end == "pickup" else body.dropoff
        try:
            port_label = cruise_ports.apply_choice(
                {}, end=end, line=body.cruise_line, terminal=body.cruise_terminal,
                lat=place.lat, lng=place.lng, airport_trip=True)[f"{end}_address"]
        except ValueError as exc:
            raise HTTPException(400, str(exc)) from None

    async def _bill(trip):
        if port_label:
            setattr(trip, f"{body.cruise_end}_address", port_label)
        ctx.db.add(AgencyTrip(trip_id=trip.id, agency_id=ctx.agency.id, booked_by=ctx.user.id,
                              price_cents=int(trip.original_fare_cents or price),
                              flight=flight_code, ship=(body.ship or "").strip()[:80] or None))

    lang = (body.passenger.lang or "es").lower()
    trip = await create_dispatch_trip(
        ctx.db, req, notify_rider=False, vip_needs_approval=True, before_commit=_bill,
        extra_fields={"guest_first_name": first[:60], "guest_last_name": last[:60],
                      "guest_phone": phone, "guest_lang": "en" if lang == "en" else "es"})
    await audit(ctx, f"reservó #{trip.id} · {tier} · {when.isoformat()}", trip.id)
    logging.info("[Agency] %s (#%s) booked trip %s", ctx.agency.name, ctx.agency.id, trip.id)
    return {"trip": await _detail(ctx.db, trip, ctx)}


# ── trips ──────────────────────────────────────────────────────────────────

def phase_of(trip: Trip) -> str:
    st = (trip.status or "").lower()
    return {
        "requested": "search", "scheduled": "sched", "scheduled_accepted": "sched",
        "scheduled_active": "assigned", "accepted": "assigned", "driver_en_route": "enroute",
        "arrived": "arrived", "in_trip": "intrip", "completed": "done",
        "cancelled": "cancel", "canceled": "cancel",
    }.get(st, "sched")


def _iso(dt) -> Optional[str]:
    if dt is None:
        return None
    if dt.tzinfo is None:
        dt = dt.replace(tzinfo=timezone.utc)
    return dt.isoformat()


async def _driver(db: AsyncSession, trip: Trip) -> Optional[dict]:
    if not trip.driver_id:
        return None
    d = await db.get(User, trip.driver_id)
    if d is None:
        return None
    vehicles = (await db.execute(select(Vehicle).where(
        Vehicle.user_id == d.id, Vehicle.is_active.is_(True), Vehicle.archived_at.is_(None),
    ).order_by(Vehicle.id.desc()))).scalars().all()
    want = (trip.vehicle_type or "").lower()
    veh = next((v for v in vehicles if (v.vehicle_type or "").lower() == want), None) \
        or (vehicles[0] if vehicles else None)
    from routers.trips import _plate_state
    last = (d.last_name or "").strip()
    return {
        "name": f"{(d.first_name or '').strip()} {last[:1] + '.' if last else ''}".strip(),
        "photo_url": _abs_photo_url(d.photo_url),
        "rating": round(float(d.average_rating), 2) if d.average_rating else None,
        "car": vehicle_car_line(veh.make, veh.model, veh.color, "es") if veh else "",
        "plate": (veh.plate or "").upper() if veh else "",
        "plate_state": _plate_state(veh, d) or "FL",
    }


def _eta_min(trip: Trip, phase: str) -> Optional[int]:
    return None  # the live endpoint carries the driver's own minutes when his app sends them


async def _summary(db: AsyncSession, trip: Trip, at: AgencyTrip,
                   names: Optional[dict] = None, with_driver: bool = True) -> dict:
    from services.driver_share_policy import is_waiting_vip_approval
    phase = phase_of(trip)
    by = (names or {}).get(at.booked_by) if at.booked_by else None
    if by is None and at.booked_by:
        u = await db.get(AgencyUser, at.booked_by)
        by = u.name if u else None
    return {
        "id": trip.id, "status": trip.status, "phase": phase,
        "vip_pending": bool(is_waiting_vip_approval(trip)),
        "passenger": {"name": f"{trip.guest_first_name or ''} {trip.guest_last_name or ''}".strip()},
        "pickup": {"address": trip.pickup_address}, "dropoff": {"address": trip.dropoff_address},
        "scheduled_at": _iso(trip.scheduled_at), "created_at": _iso(trip.created_at),
        "tier": trip.vehicle_type, "price_cents": int(at.price_cents or 0),
        "fee_cents": int(at.fee_cents or 0),
        "flight": at.flight, "ship": at.ship, "booked_by": by,
        "driver": await _driver(db, trip) if with_driver else None,
        "eta_min": _eta_min(trip, phase),
    }


def cancel_fee_cents(trip: Trip) -> int:
    """Free until 1 h before the pickup; after that, once a driver has the
    reservation, $5 (VIP $10) — the riders' rule (#60c)."""
    st = (trip.status or "").lower()
    if st in _DONE + _CANCELLED:
        return 0
    if not trip.driver_id:
        return 0
    when = trip.scheduled_at
    if when is not None:
        if when.tzinfo is None:
            when = when.replace(tzinfo=timezone.utc)
        if when - datetime.now(timezone.utc) > timedelta(minutes=FREE_CANCEL_MIN):
            return 0
    tier = (trip.vehicle_type or "").lower()
    return LATE_FEE_CENTS.get("vip" if tier in ("vip", "black", "luxury") else tier, LATE_FEE_DEFAULT_CENTS)


async def _detail(db: AsyncSession, trip: Trip, ctx: Ctx) -> dict:
    at = await db.get(AgencyTrip, trip.id)
    out = await _summary(db, trip, at)
    phase = out["phase"]
    before_pickup = phase in ("search", "sched", "assigned", "enroute", "arrived")
    out.update({
        "pickup": {"address": trip.pickup_address, "lat": trip.pickup_lat, "lng": trip.pickup_lng},
        "dropoff": {"address": trip.dropoff_address, "lat": trip.dropoff_lat, "lng": trip.dropoff_lng},
        "passenger": {"name": out["passenger"]["name"], "phone": trip.guest_phone or ""},
        "times": {
            "requested": _iso(trip.created_at), "assigned": _iso(trip.driver_assigned_at),
            "arrived": _iso(trip.arrived_at), "intrip": _iso(trip.started_at),
            "done": _iso(trip.completed_at),
            "cancel": (_iso(at.cancelled_at) or _iso(trip.updated_at)) if phase == "cancel" else None,
        },
        "pickup_code": trip.pickup_pin if before_pickup else None,
        "note": "\n".join(ln for ln in (trip.notes or "").splitlines()
                          if not ln.startswith(("Flight:", "Wait started:", "Stop:"))) or None,
        "can_cancel": phase in ("search", "sched", "assigned", "enroute", "arrived"),
        "cancel_fee_cents": cancel_fee_cents(trip),
    })
    return out


async def _own_trip(ctx: Ctx, trip_id: int) -> tuple[Trip, AgencyTrip]:
    at = await ctx.db.get(AgencyTrip, trip_id)
    if at is None or at.agency_id != ctx.agency.id:
        raise HTTPException(404, "No encontramos ese viaje.")
    trip = await ctx.db.get(Trip, trip_id)
    if trip is None:
        raise HTTPException(404, "No encontramos ese viaje.")
    return trip, at


@router.get("/agency/trips")
async def agency_trips(scope: str = Query("all", pattern="^(active|upcoming|done|cancelled|all)$"),
                       limit: int = Query(80, ge=1, le=200), ctx: Ctx = Depends(current)):
    q = (select(Trip, AgencyTrip).join(AgencyTrip, AgencyTrip.trip_id == Trip.id)
         .where(AgencyTrip.agency_id == ctx.agency.id))
    statuses = {"active": _ACTIVE, "upcoming": _UPCOMING, "done": _DONE,
                "cancelled": _CANCELLED}.get(scope)
    if statuses:
        q = q.where(Trip.status.in_(statuses))
    if scope == "upcoming":
        q = q.order_by(Trip.scheduled_at.asc())
    else:
        q = q.order_by(func.coalesce(Trip.scheduled_at, Trip.created_at).desc())
    rows = (await ctx.db.execute(q.limit(limit))).all()
    names = {u.id: u.name for u in (await ctx.db.execute(
        select(AgencyUser).where(AgencyUser.agency_id == ctx.agency.id))).scalars().all()}
    return {"trips": [await _summary(ctx.db, t, at, names) for t, at in rows]}


@router.get("/agency/trips/{trip_id}")
async def agency_trip(trip_id: int, ctx: Ctx = Depends(current)):
    trip, _ = await _own_trip(ctx, trip_id)
    await audit(ctx, f"abrió el viaje #{trip_id}", trip_id)
    return await _detail(ctx.db, trip, ctx)


_POSITION_STATUSES = ("driver_en_route", "arrived", "in_trip")


async def _live_block(db: AsyncSession, trip: Trip) -> dict:
    """Where the driver is — only while he is on THIS trip (going to the
    pickup, waiting there, or carrying the passenger). Accepted-but-still-
    finishing-another-ride or a reservation locked early would show another
    passenger's position (review 2026-12-22)."""
    from services import trip_nav_route
    drv = None
    nav = None
    st = (trip.status or "").lower()
    if trip.driver_id and st in _POSITION_STATUSES:
        d = await db.get(User, trip.driver_id)
        if d is not None and d.lat is not None and d.lng is not None:
            drv = {"lat": float(d.lat), "lng": float(d.lng),
                   "seen_at": _iso(d.last_active_at)}
        leg = trip_nav_route.LEG_FOR_STATUS.get(st)
        if leg is not None:
            try:
                nav = await trip_nav_route.latest_route(trip.id, driver_id=trip.driver_id, leg=leg)
            except Exception:  # noqa: BLE001 — the car still draws
                nav = None
    route = None
    if nav and isinstance(nav.get("coords"), list):
        route = nav["coords"]
    eta = None
    if nav and nav.get("eta_s"):
        eta = max(1, int(round(float(nav["eta_s"]) / 60)))
    heading = None
    try:
        from services import shared_trip_fix
        fix = await shared_trip_fix.latest_fix(trip.id)
        if fix and isinstance(fix.get("heading"), (int, float)):
            heading = float(fix["heading"])
    except Exception:  # noqa: BLE001 — the car still draws
        heading = None
    return {
        "phase": phase_of(trip),
        "driver": ({"lat": drv["lat"], "lng": drv["lng"], "heading": heading,
                    "seen_at": drv.get("seen_at")} if drv else None),
        "route": route, "eta_min": eta,
    }


@router.get("/agency/trips/{trip_id}/live")
async def agency_trip_live(trip_id: int, ctx: Ctx = Depends(current)):
    trip, _ = await _own_trip(ctx, trip_id)
    return await _live_block(ctx.db, trip)


@router.post("/agency/trips/{trip_id}/cancel")
async def agency_cancel(trip_id: int, ctx: Ctx = Depends(current)):
    from models.schemas import AdminCancelTripIn
    from routers.admin import admin_cancel_trip
    await _own_trip(ctx, trip_id)
    # Fresh, locked: the driver may have started (or finished) the ride a
    # second ago from another worker — never cancel over that.
    trip = (await ctx.db.execute(
        select(Trip).where(Trip.id == trip_id).with_for_update()
        .execution_options(populate_existing=True))).scalar_one()
    if phase_of(trip) not in ("search", "sched", "assigned", "enroute", "arrived"):
        raise HTTPException(409, "Ese viaje ya no se puede cancelar.")
    fee = cancel_fee_cents(trip)
    driver_id = trip.driver_id
    await admin_cancel_trip(trip.id, AdminCancelTripIn(reason="La agencia canceló el viaje"), ctx.db)
    at = await ctx.db.get(AgencyTrip, trip_id)
    at.fee_cents = fee
    at.cancelled_at = utc_now()
    if fee > 0 and driver_id:
        await _pay_driver_late_fee(ctx.db, trip_id, driver_id, fee)
    await ctx.db.commit()
    await audit(ctx, f"canceló #{trip_id}" + (f" · cargo ${fee / 100:.2f}" if fee else ""), trip_id)
    return {"ok": True, "fee_cents": fee}


async def _pay_driver_late_fee(db: AsyncSession, trip_id: int, driver_id: int, fee_cents: int) -> None:
    """The agency's late-cancel fee pays the driver his share, as a rider's
    collected fee does (rule #78; the agency is billed the whole fee)."""
    from services import vehicle_tiers
    trip = (await db.execute(select(Trip).where(Trip.id == trip_id).with_for_update()
                             .execution_options(populate_existing=True))).scalar_one()
    if getattr(trip, "payout_excluded", False):
        return
    fee = round(fee_cents / 100.0, 2)
    try:
        rate = vehicle_tiers.driver_share_for_trip(trip)
    except ValueError:
        rate = vehicle_tiers.VIP_PROVISIONAL_SHARE
    share = round(fee * rate, 2)
    trip.cancellation_fee = fee
    trip.driver_earnings = share
    trip.platform_fee = round(fee - share, 2)
    drv = (await db.execute(select(User).where(User.id == driver_id).with_for_update())).scalar_one_or_none()
    if drv is not None:
        drv.pending_balance = round((drv.pending_balance or 0.0) + share, 2)
        drv.total_earnings = round((drv.total_earnings or 0.0) + share, 2)
    logging.info("[Agency] late-cancel fee trip=%s $%.2f: driver %.2f", trip_id, fee, share)


class ShareIn(BaseModel):
    send_sms: bool = False


@router.post("/agency/trips/{trip_id}/share")
async def agency_share(trip_id: int, body: ShareIn, ctx: Ctx = Depends(current)):
    trip, _ = await _own_trip(ctx, trip_id)
    if phase_of(trip) in ("done", "cancel"):
        raise HTTPException(409, "El viaje ya terminó: el enlace ya no muestra el carro.")
    now = datetime.now(timezone.utc)
    exp = trip.share_expires_at
    if exp is not None and exp.tzinfo is None:
        exp = exp.replace(tzinfo=timezone.utc)
    # A reservation's link must still work on the day: it lives until 12 h
    # after the pickup (the rider app's 24 h would die before a far booking).
    want = now + timedelta(hours=24)
    if trip.scheduled_at is not None:
        sa = trip.scheduled_at if trip.scheduled_at.tzinfo else trip.scheduled_at.replace(tzinfo=timezone.utc)
        want = max(want, sa + timedelta(hours=12))
    if not trip.share_token or exp is None or exp < now:
        trip.share_token = secrets.token_urlsafe(32)
    trip.share_expires_at = max(exp or want, want)
    await ctx.db.commit()
    path = f"/track/{trip.share_token}"
    url = PUBLIC_URL.rstrip("/") + path
    sent = False
    if body.send_sms and trip.guest_phone:
        key = f"agency_share_sms:{trip_id}"
        row = await ctx.db.get(AppConfig, key)
        info = {"n": 0, "at": 0}
        try:
            info = json.loads(row.value) if row else info
        except ValueError:
            pass
        now_s = int(time.time())
        if int(info.get("n", 0)) >= 3:
            raise HTTPException(429, "Ya se mandó el enlace 3 veces a este pasajero.")
        if now_s - int(info.get("at", 0)) < 60:
            raise HTTPException(429, "Espera un minuto para volver a mandarlo.")
        info = {"n": int(info.get("n", 0)) + 1, "at": now_s}
        if row is None:
            ctx.db.add(AppConfig(key=key, value=json.dumps(info), description="Agency share SMS count"))
        else:
            row.value = json.dumps(info)
        await ctx.db.commit()
        from services.email_sms_service import send_sms_async
        msg = (f"{ctx.agency.name}: tu viaje con Cruise in Ride. Síguelo en vivo: {url}")
        try:
            sent = bool(await send_sms_async(trip.guest_phone, msg))
        except Exception as exc:  # noqa: BLE001
            logging.warning("[Agency] share SMS for trip %s failed: %s", trip_id, exc)
            sent = False
    await audit(ctx, f"{'envió por SMS' if body.send_sms else 'abrió'} el enlace de seguimiento de #{trip_id}", trip_id)
    return {"url": url, "path": path, "expires_at": _iso(trip.share_expires_at), "sms_sent": sent}


@router.get("/agency/trips/{trip_id}/receipt")
async def agency_receipt(trip_id: int, ctx: Ctx = Depends(current)):
    trip, at = await _own_trip(ctx, trip_id)
    if (trip.status or "").lower() not in _DONE:
        raise HTTPException(409, "El recibo sale cuando el viaje termina.")
    items = []
    total = int(at.price_cents or 0)
    try:
        from services.fare_receipt import build_receipt, load_receipt_inputs
        config, qreq = await load_receipt_inputs(ctx.db, trip)
        rec = build_receipt(trip, config=config, quote_request=qreq).get("receipt") or {}
        for it in rec.get("items", []):
            if it.get("key") in ("promo", "adjustment"):
                continue
            items.append({"label": it.get("label_es") or it.get("key"), "amount_cents": int(it.get("amount_cents") or 0)})
    except Exception as exc:  # noqa: BLE001 — one line is still a true receipt
        logging.warning("[Agency] receipt lines for trip %s: %s", trip_id, exc)
        items = []
    if not items or sum(i["amount_cents"] for i in items) != total:
        items = [{"label": "Tarifa del viaje", "amount_cents": total}]
    drv = await _driver(ctx.db, trip)
    await audit(ctx, f"abrió el recibo de #{trip_id}", trip_id)
    dur = None
    if trip.started_at and trip.completed_at:
        dur = max(1, int(round((trip.completed_at - trip.started_at).total_seconds() / 60)))
    by = await ctx.db.get(AgencyUser, at.booked_by) if at.booked_by else None
    return {
        "id": trip.id, "number": f"CR-{trip.id:08d}", "date": _iso(trip.completed_at or trip.created_at),
        "passenger": f"{trip.guest_first_name or ''} {trip.guest_last_name or ''}".strip(),
        "pickup": trip.pickup_address, "dropoff": trip.dropoff_address,
        "pickup_lat": trip.pickup_lat, "pickup_lng": trip.pickup_lng,
        "dropoff_lat": trip.dropoff_lat, "dropoff_lng": trip.dropoff_lng,
        "pickup_time": _iso(trip.started_at), "dropoff_time": _iso(trip.completed_at),
        "distance_miles": round(float(trip.quoted_distance_miles or trip.distance or 0), 1),
        "duration_min": dur, "driver": drv, "tier": trip.vehicle_type,
        "items": items, "total_cents": total, "booked_by": by.name if by else None,
    }


# ── live map ───────────────────────────────────────────────────────────────

@router.get("/agency/map")
async def agency_map(ctx: Ctx = Depends(current)):
    rows = (await ctx.db.execute(
        select(Trip, AgencyTrip).join(AgencyTrip, AgencyTrip.trip_id == Trip.id)
        .where(AgencyTrip.agency_id == ctx.agency.id, Trip.status.in_(_LIVE))
        .order_by(Trip.id.desc()).limit(50))).all()
    out = []
    for trip, at in rows:
        live = await _live_block(ctx.db, trip)
        if not live["driver"]:
            continue
        drv = await _driver(ctx.db, trip) or {}
        to_pickup = live["phase"] in ("assigned", "enroute", "arrived")
        out.append({
            "trip_id": trip.id, "phase": live["phase"],
            "passenger": f"{trip.guest_first_name or ''} {trip.guest_last_name or ''}".strip(),
            "lat": live["driver"]["lat"], "lng": live["driver"]["lng"], "heading": live["driver"]["heading"],
            "driver_name": drv.get("name", ""), "car": drv.get("car", ""), "plate": drv.get("plate", ""),
            "tier": trip.vehicle_type, "eta_min": live["eta_min"], "route": live["route"],
            "target": ({"lat": trip.pickup_lat, "lng": trip.pickup_lng} if to_pickup
                       else {"lat": trip.dropoff_lat, "lng": trip.dropoff_lng}),
        })
    return {"drivers": out}


# ── billing ────────────────────────────────────────────────────────────────

_MONTHS = ("enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto",
           "septiembre", "octubre", "noviembre", "diciembre")


def _month_bounds(month: str) -> tuple[datetime, datetime]:
    from zoneinfo import ZoneInfo
    tz = ZoneInfo("America/New_York")
    y, m = (int(x) for x in month.split("-"))
    if not 1 <= m <= 12 or not 2020 <= y <= 2100:
        raise HTTPException(400, "Mes no válido.")
    start = datetime(y, m, 1, tzinfo=tz)
    end = datetime(y + (m == 12), 1 if m == 12 else m + 1, 1, tzinfo=tz)
    return start.astimezone(timezone.utc), end.astimezone(timezone.utc)


@router.get("/agency/billing")
async def agency_billing(month: Optional[str] = Query(None, pattern=r"^\d{4}-\d{2}$"),
                         ctx: Ctx = Depends(current)):
    from zoneinfo import ZoneInfo
    now_local = datetime.now(ZoneInfo("America/New_York"))
    month = month or f"{now_local.year:04d}-{now_local.month:02d}"
    start, end = _month_bounds(month)
    # A trip counts in the month it ended; a late cancel in the month it was cancelled.
    rows = (await ctx.db.execute(
        select(Trip, AgencyTrip).join(AgencyTrip, AgencyTrip.trip_id == Trip.id)
        .where(AgencyTrip.agency_id == ctx.agency.id,
               or_(and_(Trip.status.in_(_DONE), Trip.completed_at >= start, Trip.completed_at < end),
                   and_(Trip.status.in_(_CANCELLED), AgencyTrip.fee_cents > 0,
                        AgencyTrip.cancelled_at >= start, AgencyTrip.cancelled_at < end)))
        .order_by(func.coalesce(Trip.completed_at, AgencyTrip.cancelled_at).desc()))).all()
    out_rows = []
    total = 0
    for trip, at in rows:
        done = (trip.status or "").lower() in _DONE
        amount = int(at.price_cents or 0) if done else 0
        total += amount + int(at.fee_cents or 0)
        out_rows.append({
            "id": trip.id, "date": _iso(trip.completed_at if done else at.cancelled_at),
            "passenger": f"{trip.guest_first_name or ''} {trip.guest_last_name or ''}".strip(),
            "pickup": trip.pickup_address, "dropoff": trip.dropoff_address, "tier": trip.vehicle_type,
            "price_cents": amount, "fee_cents": int(at.fee_cents or 0), "cancelled": not done,
        })
    # Invoices: every month the agency has trips, newest first.
    first = (await ctx.db.execute(select(func.min(AgencyTrip.created_at))
                                  .where(AgencyTrip.agency_id == ctx.agency.id))).scalar()
    invoices = []
    if first is not None:
        fl = _aware(first).astimezone(ZoneInfo("America/New_York"))
        y, m = fl.year, fl.month
        paid_through = await _paid_through(ctx.db, ctx.agency.id)
        while (y, m) <= (now_local.year, now_local.month):
            key = f"{y:04d}-{m:02d}"
            s, e = _month_bounds(key)
            mt = (await ctx.db.execute(
                select(func.count(), func.coalesce(func.sum(AgencyTrip.price_cents), 0))
                .select_from(AgencyTrip).join(Trip, Trip.id == AgencyTrip.trip_id)
                .where(AgencyTrip.agency_id == ctx.agency.id, Trip.status.in_(_DONE),
                       Trip.completed_at >= s, Trip.completed_at < e))).one()
            fees = (await ctx.db.execute(
                select(func.coalesce(func.sum(AgencyTrip.fee_cents), 0))
                .select_from(AgencyTrip).join(Trip, Trip.id == AgencyTrip.trip_id)
                .where(AgencyTrip.agency_id == ctx.agency.id, Trip.status.in_(_CANCELLED),
                       AgencyTrip.cancelled_at >= s, AgencyTrip.cancelled_at < e))).scalar() or 0
            current_month = (y, m) == (now_local.year, now_local.month)
            status = "open" if current_month else (
                "paid" if paid_through is not None and paid_through >= e else "issued")
            invoices.append({"month": key, "label": f"{_MONTHS[m - 1].capitalize()} {y}",
                             "status": status, "total_cents": int(mt[1] or 0) + int(fees),
                             "trips_count": int(mt[0] or 0)})
            y, m = (y + 1, 1) if m == 12 else (y, m + 1)
        invoices.reverse()
    used = await credit_used_cents(ctx.db, ctx.agency.id)
    y, m = (int(x) for x in month.split("-"))
    await audit(ctx, f"abrió la facturación de {month}")
    return {"month": month, "label": f"{_MONTHS[m - 1].capitalize()} {y}", "spent_cents": total,
            "trips_count": sum(1 for r in out_rows if not r["cancelled"]),
            "credit_limit_cents": int(ctx.agency.credit_limit_cents or 0),
            "credit_available_cents": max(0, int(ctx.agency.credit_limit_cents or 0) - used),
            "rows": out_rows, "invoices": invoices}


# ── support: a chat with Cruise, answered by a person ──────────────────────

class SupportIn(BaseModel):
    text: str = Field(min_length=1, max_length=2000)


def _msg_out(m: SupportMessage, agency_name: str) -> dict:
    mine = (m.sender_role or "") == "agency"
    text, person = m.message or "", None
    if mine:
        hit = re.match(r"^\[([^\]]{1,120})\] (.*)$", text, re.S)
        if hit:
            person, text = hit.group(1), hit.group(2)
    return {"id": m.id, "from": "agency" if mine else "cruise",
            "name": agency_name if mine else "Cruise", "person": person,
            "text": text, "at": _iso(m.created_at)}


async def _open_chat(db: AsyncSession, agency: Agency) -> Optional[SupportChat]:
    return (await db.execute(select(SupportChat).where(
        SupportChat.user_id == agency.rider_user_id).order_by(SupportChat.id.desc()).limit(1)
    )).scalars().first()


@router.get("/agency/support")
async def agency_support(ctx: Ctx = Depends(current)):
    chat = await _open_chat(ctx.db, ctx.agency)
    if chat is None:
        return {"chat_id": None, "closed": False, "messages": []}
    msgs = list(reversed((await ctx.db.execute(select(SupportMessage).where(
        SupportMessage.chat_id == chat.id,
        SupportMessage.sender_role.in_(("dispatch", "agency")),
    ).order_by(SupportMessage.id.desc()).limit(400))).scalars().all()))
    changed = False
    for m in msgs:
        if (m.sender_role or "") != "agency" and not m.is_read:
            m.is_read = True
            changed = True
    if changed:
        await ctx.db.commit()
    return {"chat_id": chat.id, "closed": (chat.status or "") == "closed",
            "messages": [_msg_out(m, ctx.agency.name) for m in msgs]}


@router.post("/agency/support")
async def agency_support_send(body: SupportIn, ctx: Ctx = Depends(current)):
    chat = await _open_chat(ctx.db, ctx.agency)
    now = utc_now()
    if chat is None or (chat.status or "") == "closed":
        chat = SupportChat(user_id=ctx.agency.rider_user_id, status="open",
                           subject=f"Agencia · {ctx.agency.name}", bot_phase="dispatch_takeover", ai_disabled=True,
                           needs_escalation=True, locale="es", created_at=now, updated_at=now)
        ctx.db.add(chat)
        await ctx.db.flush()
    text = body.text.strip()
    m = SupportMessage(chat_id=chat.id, sender_id=None, sender_role="agency",
                       message=f"[{ctx.user.name}] {text}" if ctx.user.name else text,
                       is_read=False, created_at=now)
    ctx.db.add(m)
    chat.updated_at = now
    chat.last_user_message_at = now
    chat.needs_escalation = True
    chat.ai_disabled = True
    await ctx.db.commit()
    await ctx.db.refresh(m)
    await audit(ctx, "escribió a soporte de Cruise")
    return {"message": _msg_out(m, ctx.agency.name)}


@router.post("/agency/support/close")
async def agency_support_close(ctx: Ctx = Depends(current)):
    chat = await _open_chat(ctx.db, ctx.agency)
    if chat is not None and (chat.status or "") != "closed":
        chat.status = "closed"
        chat.updated_at = utc_now()
        await ctx.db.commit()
        await audit(ctx, "cerró el chat con Cruise")
    return {"ok": True}


@router.post("/agency/support/new")
async def agency_support_new(ctx: Ctx = Depends(current)):
    chat = await _open_chat(ctx.db, ctx.agency)
    if chat is not None and (chat.status or "") != "closed":
        return {"chat_id": chat.id}
    now = utc_now()
    chat = SupportChat(user_id=ctx.agency.rider_user_id, status="open",
                       subject=f"Agencia · {ctx.agency.name}", bot_phase="dispatch_takeover", ai_disabled=True,
                       needs_escalation=False, locale="es", created_at=now, updated_at=now)
    ctx.db.add(chat)
    await ctx.db.commit()
    await audit(ctx, "abrió un chat nuevo con Cruise")
    return {"chat_id": chat.id}


# ── activity (agency admins) ───────────────────────────────────────────────

@router.get("/agency/activity")
async def agency_activity(ctx: Ctx = Depends(current)):
    if ctx.user.role != "admin":
        raise HTTPException(403, "Solo el administrador de la agencia ve la actividad.")
    rows = (await ctx.db.execute(
        select(AgencyAudit, AgencyUser.name).outerjoin(AgencyUser, AgencyUser.id == AgencyAudit.agency_user_id)
        .where(AgencyAudit.agency_id == ctx.agency.id)
        .order_by(AgencyAudit.id.desc()).limit(200))).all()
    return {"items": [{"at": _iso(a.created_at), "user": n or "", "action": a.action} for a, n in rows]}
