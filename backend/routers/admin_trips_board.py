"""The panel's Viajes page as ONE list with tabs (owner 2026-11-16, approved
drawing https://claude.ai/artifact/MSML67sC6y5MHc4kNF2rxQ), replacing the
hub of ten cards and the per-category pages.

  GET /admin/trips/board?tab=vivo|busca|reservas|aero|hechos|cancel
      → every tab's count per state (AL / FL / other / all) and the rows of
        the asked tab, newest first; the page asks every 8 s while visible

Tabs:
  vivo      a driver is on it: going to the pickup, at the pickup, on the trip
  busca     a ride for now that nobody accepted yet
  reservas  real reservations from 3 h ago on (with or without a driver)
  aero      any of the three above with an airport or cruise-port end
  hechos    finished today (each in its pickup's own day, CLAUDE.md #68)
  cancel    cancelled today

The modern page (owner 2026-12-14, approved design panel_redesign/viajes):
one card per trip with the category's car picture, the rider's and the
driver's REAL photos and ratings, the car and its plate (with the plate's
state), the airport / port end with its terminal, the payment, the step of
the trip and a small route map the browser draws (Mapbox Static Images with
the panel's own public token — the server only sends the two ends and, on a
trip in progress, where the DRIVER is; never where a rider is, #67). Its
"En vivo" tab also lists the rides searching for a driver
(`search_in_live=1`; the counts stay per tab, the page adds them), and the
five numbers on top come in `kpis`. Everything extra is batched: one query
each for the cars, the riders' cards, the photo faces, the boosts, the
offers and — only when a ride is searching — the free drivers near it.

Read-only. Minutes to the pickup / the drop-off (and from the closest free
driver to a ride searching) come from the free OSRM table the Inicio uses
(cached 45 s per trip).
"""
from __future__ import annotations

import logging
import math
import re
from datetime import datetime, timedelta, timezone
from typing import Optional

from fastapi import APIRouter, Depends, Query
from sqlalchemy import and_, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from models.database import AppConfig, DispatchOffer, RiderPaymentMethod, Trip, User, Vehicle, get_db
from routers.admin_home import (_aware, _day_time, _etas, _iso, _ok, _place, _short_name,
                                _tier, _user_short)
from services import airports, cruise_ports, local_zone, photo_face, trip_boost, vehicle_tiers
from services.cruise_ports_data import CRUISE_PORTS
from services.driver_share_policy import is_waiting_vip_approval
from services.market_area import market_of
from utils.helpers import (ACTIVE_ACCOUNT_STATUSES, _abs_photo_url, _resolve_rider_display,
                           is_real_reservation, wait_clock_start)
from utils.security import _require_dispatch_auth

router = APIRouter()
logger = logging.getLogger(__name__)

TABS = ("vivo", "busca", "reservas", "aero", "hechos", "cancel")
_ON_THE_WAY = ("accepted", "driver_en_route", "arrived", "in_trip")
_RESERVED = ("scheduled", "scheduled_accepted", "scheduled_active")
_CANCELLED = ("cancelled", "canceled")
_ROWS_MAX = 300
_SEARCH_WINDOW = timedelta(hours=12)
_FUTURE_RESERVATION = timedelta(minutes=60)
_RESERVE_BEHIND = timedelta(hours=3)
_MARKETS = ("all", "AL", "FL", "other")

# The five categories the app sells; the picture is /static/tiers/{key}.png.
_TIER_LABEL = {"standard": "Standard", "compact": "Compact", "electric_pro": "Electric Pro",
               "premium": "Premium", "vip": "VIP"}
# Who pays when it is not the rider's card.
_FUNDING_LABEL = {"dispatch_courtesy": "Paga Cruise", "platform_courtesy": "Paga Cruise",
                  "cruise_cash": "Cruise Cash", "review_test": "Modo prueba"}
# An offer that reached a driver (not one the panel or a release withdrew).
_OFFER_SENT = ("pending", "accepted", "rejected", "expired")
# "Near" a ride searching for a driver: what the dispatch's straight-line
# fallback allows (rule #48: 30 min = 20 mi; Florida 15 min) — the fleet
# map's same reach. A count to read at a glance, never a promise.
_NEAR_KM = {"FL": 16.0}
_NEAR_KM_DEFAULT = 32.0
_STALE_DRIVER_S = 180


def _cancel_by(reason: Optional[str]) -> str:
    low = (reason or "").lower()
    if "no_show" in low or "no show" in low:
        return "No se presentó"
    if re.search(r"rider|passenger|pasajer", low):
        return "Por el pasajero"
    if "driver" in low or "conductor" in low:
        return "Por el conductor"
    if re.search(r"dispatch|admin|panel|operator", low):
        return "Desde el panel"
    if "timeout" in low or "no driver" in low or "sin conductor" in low:
        return "Sin conductor"
    return "Cancelado"


def _airline(t: Trip) -> Optional[str]:
    """'United · Terminal 1' / 'Aeropuerto FLL' for a trip with an airport end."""
    end = airports.airport_end(t) if (t.airport_code or t.is_airport) else None
    parsed = None
    for addr in ((t.pickup_address, t.dropoff_address) if end is None
                 else ((t.pickup_address,) if end == "pickup" else (t.dropoff_address,))):
        parsed = airports.parse_label(addr)
        if parsed:
            break
    if parsed and parsed.get("airline"):
        airline = re.sub(r"\s+Airlines?$", "", parsed["airline"]).strip()
        place = parsed.get("place") or ""
        return f"{airline} · {place}" if place.lower().startswith("terminal") else airline
    if t.airport_code:
        return f"Aeropuerto {t.airport_code.upper()}"
    return None


def _airport_code(t: Trip) -> Optional[str]:
    """The airport's code for the card's chip ('MIA')."""
    if t.airport_code:
        return t.airport_code.strip().upper() or None
    for addr in (t.dropoff_address, t.pickup_address):
        parsed = airports.parse_label(addr)
        if parsed:
            return parsed["code"]
    return None


def _port_name(t: Trip) -> Optional[str]:
    """'PortMiami' when either end is a cruise port (CLAUDE.md #134): by the
    app's label, else by the port's land holding the point."""
    for end in ("dropoff", "pickup"):
        parsed = cruise_ports.parse_label(getattr(t, f"{end}_address", None))
        if parsed:
            return CRUISE_PORTS[parsed["port"]]["name"]
    for end in ("dropoff", "pickup"):
        pid = cruise_ports.port_at(getattr(t, f"{end}_lat", None), getattr(t, f"{end}_lng", None))
        if pid:
            return CRUISE_PORTS[pid]["name"]
    return None


def _end_label(address: Optional[str], t: Trip) -> str:
    """An airport or port end reads the way the apps write it ('FLL ·
    Terminal 1 — United Airlines', 'PortMiami · Terminal E — Carnival Cruise
    Line'); anything else is the short place the Inicio shows."""
    text = (address or "").strip()
    if text and (airports.parse_label(text) or cruise_ports.parse_label(text)):
        return text
    return _place(address, t)


def _card_label(display: str) -> str:
    """'Amex ending in 9004' -> 'Amex •••• 9004' (bank + last 4 only)."""
    text = (display or "").split("[ext:")[0].strip()
    if " ending in " in text:
        brand, last4 = text.rsplit(" ending in ", 1)
        return f"{brand.strip()} •••• {last4.strip()}"
    return text


def _plate_state(v: Optional[Vehicle], u: Optional[User]) -> Optional[str]:
    """The plate's state like the rider's plate drawing (routers/trips.py
    _plate_state): the car's registration, the plate given at onboarding,
    else where he drives."""
    for raw in (getattr(v, "plate_state", None), getattr(u, "plate_state", None),
                getattr(u, "drive_state", None)):
        st = (raw or "").strip().upper()
        if len(st) == 2 and st.isalpha():
            return st
    return None


def _km(a_lat, a_lng, b_lat, b_lng) -> float:
    la1, la2 = math.radians(float(a_lat)), math.radians(float(b_lat))
    dla, dln = la2 - la1, math.radians(float(b_lng) - float(a_lng))
    x = math.sin(dla / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin(dln / 2) ** 2
    return 2 * 6371.0 * math.asin(min(1.0, math.sqrt(x)))


def _rating(u: Optional[User]) -> Optional[float]:
    try:
        return round(float(u.average_rating), 2) if u is not None and u.average_rating else None
    except (TypeError, ValueError):
        return None


def _shown_price(t: Trip) -> float:
    """What the trip is worth on the card: the fare, or — on a trip Cruise
    pays (fare 0, rule #104) — the price it was quoted at."""
    fare = float(t.fare or 0)
    if fare <= 0 and (t.funding_source or "") in ("dispatch_courtesy", "platform_courtesy"):
        cents = t.original_fare_cents or t.driver_fare_cents
        if cents:
            return round(int(cents) / 100.0, 2)
    return round(fare, 2)


def _blank_kpis() -> dict:
    return {"live": {"n": 0, "arrived": 0, "pickup": 0, "ontrip": 0},
            "search": {"n": 0, "oldest": None},
            "reservas": {"n": 0, "open": 0, "next": None},
            "hechos": {"n": 0, "collected": 0.0},
            "cancel": {"n": 0, "by_rider": 0}}


@router.get("/admin/trips/board", dependencies=[Depends(_require_dispatch_auth)])
async def trips_board(
    tab: str = Query("vivo"),
    search_in_live: bool = Query(False, description="The modern page: «En vivo» also lists the rides searching for a driver."),
    db: AsyncSession = Depends(get_db),
):
    tab = tab if tab in TABS else "vivo"
    now = datetime.now(timezone.utc)
    recent = now - timedelta(hours=36)
    trips = (await db.execute(select(Trip).where(or_(
        and_(Trip.status == "requested",
             or_(Trip.created_at >= now - _SEARCH_WINDOW, Trip.scheduled_at >= now - _RESERVE_BEHIND)),
        and_(Trip.status.in_(_ON_THE_WAY),
             or_(Trip.created_at >= now - timedelta(days=2), Trip.scheduled_at >= now - timedelta(days=1))),
        and_(Trip.status.in_(_RESERVED), Trip.scheduled_at >= now - _RESERVE_BEHIND),
        and_(Trip.status == "completed", Trip.completed_at >= recent),
        and_(Trip.status.in_(_CANCELLED), Trip.updated_at >= recent),
    )))).scalars().all()

    zones: dict[tuple, object] = {}

    def today_here(t: Trip, at: Optional[datetime]) -> bool:
        if at is None:
            return False
        cell = (round(t.pickup_lat or 0, 2), round(t.pickup_lng or 0, 2))
        zone = zones.get(cell)
        if zone is None:
            zone = zones[cell] = local_zone.zone_for(t.pickup_lat, t.pickup_lng)
        return at.astimezone(zone).date() == now.astimezone(zone).date()

    def tabs_of(t: Trip) -> list[str]:
        sched = _aware(t.scheduled_at)
        if t.status in _RESERVED or (t.status == "requested" and sched is not None
                                     and is_real_reservation(t) and sched > now + _FUTURE_RESERVATION):
            out = ["reservas"]
        elif t.status == "requested":
            out = ["busca"]
        elif t.status in _ON_THE_WAY:
            out = ["vivo"]
        elif t.status == "completed":
            return ["hechos"] if today_here(t, _aware(t.completed_at)) else []
        elif t.status in _CANCELLED:
            return ["cancel"] if today_here(t, _aware(t.updated_at)) else []
        else:
            return []
        if t.airport_code or t.is_airport or _port_name(t):
            out.append("aero")
        return out

    counts = {k: {"all": 0, "AL": 0, "FL": 0, "other": 0} for k in TABS}
    kpis = {m: _blank_kpis() for m in _MARKETS}
    next_resv: dict[str, tuple[datetime, Trip]] = {}
    mine: list[tuple[Trip, str]] = []
    for t in trips:
        market = market_of(t.pickup_lat, t.pickup_lng) or "other"
        kinds = tabs_of(t)
        for k in kinds:
            counts[k]["all"] += 1
            counts[k][market] += 1
        for m in ("all", market):
            box = kpis[m]
            if "vivo" in kinds:
                box["live"]["n"] += 1
                sub = "arrived" if t.status == "arrived" else "ontrip" if t.status == "in_trip" else "pickup"
                box["live"][sub] += 1
            elif "busca" in kinds:
                box["search"]["n"] += 1
                made = _iso(_aware(t.created_at))
                if made and (box["search"]["oldest"] is None or made < box["search"]["oldest"]):
                    box["search"]["oldest"] = made
            elif "reservas" in kinds:
                box["reservas"]["n"] += 1
                if not t.driver_id:
                    box["reservas"]["open"] += 1
                sched = _aware(t.scheduled_at)
                if sched is not None and (m not in next_resv or sched < next_resv[m][0]):
                    next_resv[m] = (sched, t)
            elif "hechos" in kinds:
                box["hechos"]["n"] += 1
                box["hechos"]["collected"] += float(t.fare or 0) + float(t.tip_amount or 0)
            elif "cancel" in kinds:
                box["cancel"]["n"] += 1
                if _cancel_by(t.cancel_reason) == "Por el pasajero":
                    box["cancel"]["by_rider"] += 1
        if tab in kinds or (tab == "vivo" and search_in_live and "busca" in kinds):
            mine.append((t, market))
    for m, (sched, t) in next_resv.items():
        day, clock = _day_time(sched, t.pickup_lat, t.pickup_lng, now)
        kpis[m]["reservas"]["next"] = {"at": _iso(sched), "day": day, "clock": clock}
    for m in _MARKETS:
        kpis[m]["hechos"]["collected"] = round(kpis[m]["hechos"]["collected"], 2)

    def sort_key(pair) -> float:
        t = pair[0]
        if tab == "reservas":   # soonest pickup first
            return (_aware(t.scheduled_at) or now).timestamp()
        if tab == "hechos":
            return -(_aware(t.completed_at) or now).timestamp()
        if tab == "cancel":
            return -(_aware(t.updated_at) or now).timestamp()
        return -(_aware(t.created_at) or now).timestamp()
    mine.sort(key=sort_key)
    mine = mine[:_ROWS_MAX]

    ids = {x for t, _ in mine for x in (t.rider_id, t.driver_id) if x}
    users = {u.id: u for u in (await db.execute(select(User).where(User.id.in_(ids))))
             .scalars().all()} if ids else {}

    # ── Batched extras for the cards (one query each) ─────────────────────
    driver_ids = sorted({t.driver_id for t, _ in mine if t.driver_id})
    cars: dict[int, Vehicle] = {}
    if driver_ids:
        for v in (await db.execute(
            select(Vehicle).where(Vehicle.user_id.in_(driver_ids), Vehicle.is_active.is_(True),
                                  Vehicle.archived_at.is_(None)).order_by(Vehicle.id.desc())
        )).scalars().all():
            cars.setdefault(v.user_id, v)

    def is_guest(t: Trip) -> bool:
        # A web booking shares one system user: its photo and card are nobody's.
        return bool(t.guest_first_name or t.guest_last_name or t.guest_phone)

    card_owners = sorted({t.rider_id for t, _ in mine if t.rider_id and not is_guest(t)
                          and (t.funding_source or "rider") == "rider"})
    cards: dict[int, str] = {}
    if card_owners:
        for pm in (await db.execute(
            select(RiderPaymentMethod).where(
                RiderPaymentMethod.user_id.in_(card_owners),
                RiderPaymentMethod.method_type == "stripe_card",
            ).order_by(RiderPaymentMethod.is_default.desc(), RiderPaymentMethod.id.desc())
        )).scalars().all():
            if pm.user_id not in cards:
                cards[pm.user_id] = _card_label(pm.display_name)

    photos: dict[int, Optional[str]] = {}
    for t, _ in mine:
        rider_user = users.get(t.rider_id) if t.rider_id and not is_guest(t) else None
        for u in (rider_user, users.get(t.driver_id) if t.driver_id else None):
            if u is not None and u.photo_url:
                photos[u.id] = _abs_photo_url(u.photo_url)
    faces: dict[int, Optional[dict]] = {}
    if photos:
        try:
            faces = await photo_face.faces_for(db, photos)
        except Exception as exc:  # noqa: BLE001 — a crop never breaks the list
            logger.warning("[TripsBoard] photo faces unavailable: %s", exc)
            faces = {}

    boostable = [t.id for t, _ in mine if trip_boost.can_boost(t)]
    boosts: dict[int, float] = {}
    if boostable:
        keys = {trip_boost._key(i): i for i in boostable}
        for key, value in (await db.execute(
            select(AppConfig.key, AppConfig.value).where(AppConfig.key.in_(list(keys)))
        )).all():
            try:
                boosts[keys[key]] = max(0, int(value)) / 100.0
            except (TypeError, ValueError, KeyError):
                logger.warning("[TripsBoard] unreadable boost row %s", key)

    open_ids = [t.id for t, _ in mine if not t.driver_id and t.status in ("requested", "scheduled")]
    offers: dict[int, dict] = {}
    if open_ids:
        for trip_id, status, created in (await db.execute(
            select(DispatchOffer.trip_id, DispatchOffer.status, DispatchOffer.created_at)
            .where(DispatchOffer.trip_id.in_(open_ids))
        )).all():
            o = offers.setdefault(trip_id, {"sent": 0, "pending_since": None})
            if status in _OFFER_SENT:
                o["sent"] += 1
            if status == "pending":
                at = _iso(_aware(created))
                if at and (o["pending_since"] is None or at > o["pending_since"]):
                    o["pending_since"] = at

    from routers.trips import _wait_policy   # the wait the rider app shows (rule #57)

    rows, jobs = [], []
    searching: list[tuple[Trip, dict, str]] = []
    for t, market in mine:
        guest = is_guest(t)
        rider_user = users.get(t.rider_id) if t.rider_id else None
        rider_name, _ = _resolve_rider_display(t, rider_user)
        rider_person = None if guest else rider_user
        driver_user = users.get(t.driver_id) if t.driver_id else None
        v = cars.get(t.driver_id) if t.driver_id else None
        sched = _aware(t.scheduled_at)
        reservation = sched is not None and is_real_reservation(t)
        at = sched if reservation else _aware(t.created_at)
        if t.status == "completed":
            at = _aware(t.completed_at) or at
        elif t.status in _CANCELLED:
            at = _aware(t.updated_at) or at
        day, clock = _day_time(at, t.pickup_lat, t.pickup_lng, now) if at else ("", "")
        tier_key = vehicle_tiers.normalize_tier(t.vehicle_type)
        fund = (t.funding_source or "rider").lower()
        row = {
            "id": t.id, "status": t.status, "market": market,
            "when_day": day, "when_time": clock, "when": _iso(at),
            "rider": _short_name(rider_name) or "—",
            "driver": _user_short(driver_user) or None,
            "from": _end_label(t.pickup_address, t), "to": _end_label(t.dropoff_address, t),
            "airline": _airline(t), "tier": _tier(t.vehicle_type),
            "price": round(float(t.fare or 0), 2), "reservation": bool(reservation),
            "kind": None, "since": None, "eta_min": None, "note": None,
            # A VIP waiting for the owner's approval of the driver's %
            # (2026-12-14): the row's «Por aprobar» chip.
            "vip_pending": is_waiting_vip_approval(t),
            # ── The modern card (2026-12-14) ──
            "tier_key": tier_key, "tier_label": _TIER_LABEL.get(tier_key, "Standard"),
            "airport": _airport_code(t) if (t.airport_code or t.is_airport
                                            or airports.parse_label(t.pickup_address)
                                            or airports.parse_label(t.dropoff_address)) else None,
            "port": _port_name(t),
            "rider_id": rider_person.id if rider_person is not None else None,
            "rider_photo": (_abs_photo_url(rider_person.photo_url) or None) if rider_person is not None else None,
            "rider_face": faces.get(rider_person.id) if rider_person is not None else None,
            "rider_rating": _rating(rider_person),
            "guest": guest,
            "driver_id": t.driver_id,
            "driver_photo": (_abs_photo_url(driver_user.photo_url) or None) if driver_user is not None else None,
            "driver_face": faces.get(driver_user.id) if driver_user is not None else None,
            "driver_rating": _rating(driver_user),
            "car": ({"make": v.make, "model": v.model, "year": v.year, "color": v.color}
                    if v is not None else None),
            "plate": (v.plate or None) if v is not None else None,
            "plate_state": _plate_state(v, driver_user) if driver_user is not None else None,
            "pickup": {"lat": t.pickup_lat, "lng": t.pickup_lng} if _ok(t.pickup_lat, t.pickup_lng) else None,
            "dropoff": {"lat": t.dropoff_lat, "lng": t.dropoff_lng} if _ok(t.dropoff_lat, t.dropoff_lng) else None,
            "position": None,
            "price_shown": _shown_price(t),
            "payment": _FUNDING_LABEL.get(fund) or ("Tarjeta (web)" if guest else cards.get(t.rider_id) or "Tarjeta"),
            "can_boost": trip_boost.can_boost(t),
            "boost": boosts.get(t.id, 0.0) if trip_boost.can_boost(t) else None,
            "driver_gets": None,
            "offers": offers.get(t.id) if t.id in offers else (
                {"sent": 0, "pending_since": None} if t.id in open_ids else None),
            "near": None,
        }
        if row["can_boost"]:
            try:
                from services.platform_earnings import driver_fare_basis
                row["driver_gets"] = round(driver_fare_basis(t) * vehicle_tiers.driver_share_for_trip(t), 2)
            except ValueError:   # a VIP waiting for its % has no number yet
                row["driver_gets"] = None
        if t.status == "requested" and not (reservation and sched > now + _FUTURE_RESERVATION):
            row["kind"], row["since"] = "search", _iso(_aware(t.created_at))
            searching.append((t, row, market))
        elif t.status in ("accepted", "driver_en_route"):
            row["kind"], row["since"] = "pickup", _iso(_aware(t.driver_assigned_at or t.updated_at))
        elif t.status == "arrived":
            row["kind"], row["since"] = "wait", _iso(_aware(t.arrived_at or t.updated_at))
            free_min, rate = _wait_policy(t.vehicle_type, bool(t.is_airport))
            row["wait"] = {"from": _iso(wait_clock_start(t) or _aware(t.updated_at)),
                           "free_min": int(free_min), "rate": float(rate)}
        elif t.status == "in_trip":
            row["kind"], row["since"] = "ontrip", _iso(_aware(t.started_at or t.updated_at))
        elif t.status in _RESERVED or t.status == "requested":
            row["kind"] = "reserved" if t.driver_id else "reserved_open"
        elif t.status == "completed":
            row["kind"] = "done"
            miles = t.quoted_distance_miles if t.quoted_distance_miles is not None else t.distance
            bits = [f"{round(float(t.duration))} min" if t.duration else None,
                    f"{float(miles):.1f} mi" if miles else None]
            row["note"] = " · ".join(b for b in bits if b) or None
        else:
            row["kind"] = "cancelled"
            row["note"] = _cancel_by(t.cancel_reason)
        # Where the DRIVER is, for the card's little map — only while he is
        # on it (never a rider's position, #67).
        if row["kind"] in ("pickup", "wait", "ontrip") and driver_user is not None and _ok(driver_user.lat, driver_user.lng):
            row["position"] = {"lat": float(driver_user.lat), "lng": float(driver_user.lng),
                               "at": _iso(_aware(driver_user.last_active_at))}
        if row["kind"] in ("pickup", "ontrip") and driver_user is not None and _ok(driver_user.lat, driver_user.lng):
            to = (t.pickup_lat, t.pickup_lng) if row["kind"] == "pickup" else (t.dropoff_lat, t.dropoff_lng)
            if _ok(*to):
                jobs.append((t.id, row["kind"], (driver_user.lat, driver_user.lng), to))
        rows.append(row)

    # Rides searching: the free drivers whose car can take it near the
    # pickup (by air, the dispatch reach) and the closest one's minutes.
    if searching:
        try:
            busy = {t.driver_id for t in trips if t.driver_id and t.status in _ON_THE_WAY}
            fresh = now - timedelta(seconds=_STALE_DRIVER_S)
            free_by_tier: dict[str, list[User]] = {}
            for u, v in (await db.execute(
                select(User, Vehicle).join(
                    Vehicle, and_(Vehicle.user_id == User.id, Vehicle.is_active.is_(True)),
                ).where(User.role == "driver", User.is_online.is_(True),
                        User.status.in_(ACTIVE_ACCOUNT_STATUSES),
                        User.lat.isnot(None), User.lng.isnot(None),
                        User.last_active_at >= fresh)
            )).all():
                if u.id in busy or not _ok(u.lat, u.lng):
                    continue
                free_by_tier.setdefault(vehicle_tiers.normalize_tier(v.vehicle_type), []).append(u)
            for t, row, market in searching:
                if not _ok(t.pickup_lat, t.pickup_lng):
                    continue
                ok_tiers = {vehicle_tiers.normalize_tier(x) for x in vehicle_tiers.eligible_tiers(t.vehicle_type)}
                reach = _NEAR_KM.get(market, _NEAR_KM_DEFAULT)
                seen: set[int] = set()
                close = []
                for tier in ok_tiers:
                    for u in free_by_tier.get(tier, ()):
                        if u.id in seen:
                            continue
                        seen.add(u.id)
                        d = _km(u.lat, u.lng, t.pickup_lat, t.pickup_lng)
                        if d <= reach:
                            close.append((d, u))
                close.sort(key=lambda x: x[0])
                row["near"] = {"count": len(close), "eta_min": None}
                if close:
                    u = close[0][1]
                    jobs.append((t.id, "near", (u.lat, u.lng), (t.pickup_lat, t.pickup_lng)))
        except Exception as exc:  # noqa: BLE001 — the list draws without it
            logger.warning("[TripsBoard] near drivers unavailable: %s", exc)

    etas = await _etas(jobs)
    for row in rows:
        if row["kind"] in ("pickup", "ontrip"):
            row["eta_min"] = etas.get((row["id"], row["kind"]))
        if row.get("near") is not None:
            row["near"]["eta_min"] = etas.get((row["id"], "near"))
    return {"now": _iso(now), "tab": tab, "counts": counts, "kpis": kpis, "rows": rows}
