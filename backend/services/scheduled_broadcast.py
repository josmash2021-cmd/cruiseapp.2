"""Fan-out for the "new scheduled ride" marketplace push (user spec 2026-09-27).

This used to be ONE FCM topic message to `drivers_available`: every
subscribed device in the country — drivers three states away got pinged for
a ride they could never claim — and the body carried the fare and both
addresses. Now it is a per-driver send, only to the drivers who can actually
claim the ride, with a deliberately bare body ("Open to accept the ride" —
no price, no addresses; the marketplace card carries all of that).

The account and vehicle gates mirror GET /scheduled-trips/available. The
state rule is stricter for pushes: the driver's last known position and the
pickup must resolve to the same state. An unresolved state on either side
means no notification, so a geocoder outage can never cause cross-state spam.
"""

import asyncio
import logging

from sqlalchemy import or_, select

from models.database import DispatchOffer, SessionLocal, Trip, User, Vehicle
from services.fcm_service import _send_fcm_push_async
from services.market_area import market_of
from utils.helpers import ACTIVE_ACCOUNT_STATUSES, _haversine, user_lang

# Spanish is the default (old phones report no locale); English rides in
# title_en/body_en and fcm_service picks by the driver's users.locale.
_TITLE = "Nuevo viaje programado disponible"
_BODY = "Abre la app para aceptar el viaje"
_TITLE_EN = "New Scheduled Ride Available"
_BODY_EN = "Open to accept the ride"

# Only drivers this close to the pickup (owner 2026-11-16, "como Lyft":
# Lyft shows reservations by region; before this it reached all of Florida,
# Key West to Pensacola). 50 km is the same radius in which the driver app's
# reservations board (GET /scheduled-trips/available) lists the ride, so
# whoever gets the push can see it and take it.
NOTIFY_RADIUS_KM = 50.0

# A reservation that comes back to the board this close to its pickup (its
# driver did not go online 1 hour before, owner 2026-11-17: "avisarle a los
# conductores que en 1 hora es la reserva") says WHEN, not just "new ride":
# the driver who reads it has to go online and take it now. Still no fare,
# no addresses — only the pickup time, in the pickup's zone (#68).
SOON_MINUTES = 120


def _copy(trip, now):
    """(title, body, title_en, body_en) for this trip right now."""
    from datetime import timezone as _tz
    sched = trip.scheduled_at
    if sched is not None and sched.tzinfo is None:
        sched = sched.replace(tzinfo=_tz.utc)
    left = (sched - now).total_seconds() / 60 if sched is not None else None
    if left is None or left > SOON_MINUTES or left < 0:
        return _TITLE, _BODY, _TITLE_EN, _BODY_EN
    from utils.helpers import pickup_clock
    clock = pickup_clock(trip)
    if left >= 50:
        hours = max(1, round(left / 60))
        es_in = "en 1 hora" if hours == 1 else f"en {hours} horas"
        en_in = "in 1 hour" if hours == 1 else f"in {hours} hours"
    else:
        m = max(1, round(left))
        es_in, en_in = f"en {m} min", f"in {m} min"
    return (f"Reserva disponible {es_in}",
            f"Recogida a las {clock}. Conéctate y tómala en la app.",
            f"Reserved ride available {en_in}",
            f"Pickup at {clock}. Go online and take it in the app.")


async def notify_new_scheduled_ride(trip_id: int, exclude_driver_id: int | None = None,
                                    only_other_tiers: bool = False) -> None:
    """Push the marketplace card to the drivers who can actually claim it.

    Also when a reservation comes BACK to the board (a driver let it go,
    dispatch took it away): ``exclude_driver_id`` is that driver — he is not
    told about the ride he just left — and drivers marked released_offline
    on it never hear about it (the board hides it from them too).

    ``only_other_tiers``: dispatch just opened the reservation to every
    category (services/reservation_all_tiers.py) — tell only the drivers
    whose car could NOT take it before; the others already heard.

    Fire-and-forget from the trip-create paths; never raises — a push
    failure must not fail the booking that triggered it.
    """
    # The rider asked for a favorite driver (services/favorite_drivers.py,
    # 2026-12-26): he is asked first. Exclusive → he alone got his own push
    # and nobody else hears yet; open (pickup under 2 hours away) → everyone
    # else hears now and he is not told twice. Never raises.
    from services import favorite_drivers
    fav_mode, fav_driver_id = await favorite_drivers.before_broadcast(trip_id)
    if fav_mode in ("exclusive", "held"):
        logging.info("[ScheduledPush] trip %s — asked of the rider's favorite driver %s first",
                     trip_id, fav_driver_id)
        return
    try:
        async with SessionLocal() as db:
            trip = (
                await db.execute(select(Trip).where(Trip.id == trip_id))
            ).scalar_one_or_none()
            if (
                trip is None
                or trip.status != "scheduled"
                or trip.scheduled_at is None
                or trip.driver_id is not None
            ):
                return
            # A VIP waiting for the owner's approval of the driver's % (owner
            # 2026-12-14) reaches no driver: approving it sends this push.
            from services.driver_share_policy import is_waiting_vip_approval
            if is_waiting_vip_approval(trip):
                logging.info("[ScheduledPush] trip %d — no notifications: the VIP waits for approval",
                             trip.id)
                return

            from routers.dispatch import _state_for  # lazy: import cycle
            from services.vehicle_tiers import eligible_tiers, normalize_tier

            pickup_state = None
            if trip.pickup_lat and trip.pickup_lng:
                pickup_state = await _state_for(trip.pickup_lat, trip.pickup_lng)
            if not pickup_state:
                logging.info(
                    "[ScheduledPush] trip %d — no notifications: pickup state unresolved",
                    trip.id,
                )
                return
            request_tier = normalize_tier(trip.vehicle_type or "standard")
            from services.reservation_all_tiers import is_open as _all_open
            all_tiers = await _all_open(db, trip.id)

            # Dispatch-aimed reservation (2026-10-26): while
            # scheduled_target_driver_id stands, only that driver gets the
            # push — offline is fine (FCM), the claim is theirs alone. The
            # same approved/tier/state gates below still apply to them.
            target_id = getattr(trip, "scheduled_target_driver_id", None)
            if target_id:
                res = await db.execute(
                    select(User).where(
                        User.id == target_id,
                        User.role == "driver",
                        User.fcm_token.isnot(None),
                        User.status.in_(ACTIVE_ACCOUNT_STATUSES),
                    )
                )
                drivers = res.scalars().all()
            else:
                res = await db.execute(
                    select(User).where(
                        User.role == "driver",
                        User.fcm_token.isnot(None),
                        User.status.in_(ACTIVE_ACCOUNT_STATUSES),
                    )
                )
                drivers = res.scalars().all()

            # Vehicle tier per driver, one batch query (same rule as the
            # browse: a Standard driver must not be pushed a VIP ride —
            # the tap would 403 and read as a bug).
            veh_res = await db.execute(
                select(Vehicle.user_id, Vehicle.vehicle_type).where(
                    Vehicle.is_active == True  # noqa: E712
                )
            )
            driver_vtypes: dict[int, str] = {}
            for uid, vt in veh_res.all():
                if uid not in driver_vtypes:
                    driver_vtypes[uid] = (vt or "standard").strip().lower()

            from services.reservation_claims import NOT_FOR_DRIVER
            skip_ids = set((await db.execute(
                select(DispatchOffer.driver_id).where(
                    DispatchOffer.trip_id == trip.id,
                    DispatchOffer.status.in_(NOT_FOR_DRIVER),  # lost it / dispatch took it
                )
            )).scalars().all())
            if exclude_driver_id:
                skip_ids.add(exclude_driver_id)
            if fav_mode == "open" and fav_driver_id:
                skip_ids.add(fav_driver_id)  # he got "… quiere viajar contigo"

            from datetime import datetime as _dt, timezone as _tz
            title, body, title_en, body_en = _copy(trip, _dt.now(_tz.utc))
            tasks = []
            skipped_state = 0
            skipped_far = 0
            # Every skip is counted (2026-11-30, reserva #840): the line used
            # to say only "notified 0" and nobody could tell that the one
            # driver in reach had the wrong car.
            skipped_nopos = 0
            skipped_tier = 0
            skipped_unapproved = 0
            # Drivers of THIS state by name, so "why didn't X get it" has an
            # answer in the log: told without a position, and too far.
            no_pos_home: list[int] = []
            far_home: list[int] = []
            for d in drivers:
                if d.id in skip_ids:
                    continue
                home = (getattr(d, "drive_state", None) or "").strip().upper()
                located = d.lat is not None and d.lng is not None
                if not located:
                    # Never went online, so no position — but registered to
                    # drive in this state (2026-11-30, owner: "hay 9
                    # conductores aprobados en alabama"; the panel counts
                    # drivers by drive_state, the push used to skip them all).
                    # Their board measures the 50 km from the phone's GPS when
                    # they open it, so a driver who is really far still does
                    # not see a ride they cannot reach.
                    if home != pickup_state:
                        skipped_nopos += 1
                        continue
                    no_pos_home.append(d.id)
                elif _haversine(d.lat, d.lng, trip.pickup_lat, trip.pickup_lng) > NOTIFY_RADIUS_KM:
                    skipped_far += 1
                    if home == pickup_state or market_of(d.lat, d.lng) == pickup_state:
                        far_home.append(d.id)
                    continue
                approved = (
                    d.is_verified is True
                    or (d.verification_status or "").strip().lower() == "approved"
                )
                if not approved:
                    skipped_unapproved += 1
                    continue
                vtier = driver_vtypes.get(d.id, "standard")
                own_tier = vtier in eligible_tiers(request_tier)
                if all_tiers:
                    # Any active car — but one with no car cannot drive it,
                    # and on the "opened just now" pass the drivers of the
                    # ride's own category already got their push.
                    if d.id not in driver_vtypes or (only_other_tiers and own_tier):
                        skipped_tier += 1
                        continue
                elif not own_tier:
                    skipped_tier += 1
                    continue
                if located:
                    d_state = (
                        await _state_for(d.lat, d.lng) if d.lat and d.lng else None
                    )
                    if d_state != pickup_state:
                        skipped_state += 1
                        continue
                token = (d.fcm_token or "").strip()
                if not token:
                    continue
                tasks.append(
                    asyncio.create_task(
                        _send_fcm_push_async(
                            token=token,
                            title=title,
                            body=body,
                            title_en=title_en,
                            body_en=body_en,
                            locale=user_lang(d),
                            data={
                                "type": "scheduled_ride",
                                "trip_id": str(trip.id),
                            },
                        )
                    )
                )
            if tasks:
                # Bounded fan-out: the helper only returns once every send
                # settled, so a hung FCM call cannot leak tasks beyond the
                # create path's own lifetime.
                await asyncio.gather(*tasks, return_exceptions=True)
            # The state's approved drivers no push can reach at all (no token:
            # they never opened the app since signing up, or the token died).
            silent = (await db.execute(
                select(User.id).where(
                    User.role == "driver",
                    User.fcm_token.is_(None),
                    User.status.in_(ACTIVE_ACCOUNT_STATUSES),
                    User.drive_state == pickup_state,
                    or_(User.is_verified == True,  # noqa: E712
                        User.verification_status == "approved"),
                )
            )).scalars().all() if not target_id else []
            if no_pos_home or far_home or silent:
                logging.info(
                    "[ScheduledPush] trip %d %s drivers — told with no position: %s; "
                    "beyond %.0f km: %s; no push token: %s",
                    trip.id, pickup_state, no_pos_home or "-", NOTIFY_RADIUS_KM,
                    far_home or "-", list(silent) or "-",
                )
            logging.info(
                "[ScheduledPush] trip %d (%s%s%s) — notified %d driver(s) in %s, "
                "skipped %d unresolved/out-of-state, %d beyond %.0f km, "
                "%d no position, %d wrong car tier, %d not approved, %d excluded",
                trip.id,
                request_tier,
                ", all categories" if all_tiers else "",
                f", aimed at {target_id}" if target_id else "",
                len(tasks),
                pickup_state or "unknown-state",
                skipped_state,
                skipped_far,
                NOTIFY_RADIUS_KM,
                skipped_nopos,
                skipped_tier,
                skipped_unapproved,
                len(skip_ids),
            )
    except Exception as e:
        logging.warning("[ScheduledPush] fan-out failed for trip %s: %s", trip_id, e)
