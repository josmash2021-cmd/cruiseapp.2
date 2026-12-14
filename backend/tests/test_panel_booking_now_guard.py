"""Panel "Pidiendo ahora" (owner 2026-11-07, drawing
https://claude.ai/artifact/3JUCi2rj3pLnXiYArMAzYA). The panel bundle is
patched by hand (CLAUDE.md #30): these pins fail if a rebuild drops the menu
item, the route, the badge, the page or the "Crear viaje" prefill.
"""
from pathlib import Path

ASSETS = Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets"
ENTRY = (ASSETS / "index-CuQT_62K.js").read_text(encoding="utf-8")
TRIPS = (ASSETS / "index-B68rRA9U.js").read_text(encoding="utf-8")
PAGE = (ASSETS / "booking-now-Cruise2026.js").read_text(encoding="utf-8")


def test_menu_item_route_and_lazy_page():
    assert ('U({id:"pidiendo-ahora",title:"Pidiendo ahora",icon:cruiseBookingIcon,'
            'group:"operacion",permission:"trips"})') in ENTRY
    assert ('n.jsx(A,{path:"/pidiendo-ahora",element:n.jsx(M,{permission:"trips",'
            'children:n.jsx(cruiseBookingNow,{})})})') in ENTRY
    assert 'import("./booking-now-Cruise2026.js")' in ENTRY
    assert "default:e.BookingNowScreen" in ENTRY


def test_badge_is_one_shared_poll_of_the_counts():
    # The menu row (2026-11-16, panel_pulse_menu): Pidiendo keeps its own
    # shared poll; every other row asks the panel pulse.
    assert 'e.id==="pidiendo-ahora"?(rl?null:n.jsx(cruiseBookingBadge,{})):cruisePulse(CruisePulseBadge,{id:e.id,rail:!!rl})' in ENTRY
    assert 'se("/admin/riders/booking-now",{query:{counts_only:!0}' in ENTRY
    assert 'document.visibilityState!=="visible"' in ENTRY
    # One poller for every badge on the page; it stops with the last one.
    assert "cruiseBnStore.subs.size===0" in ENTRY
    # No new fetch site: the badge goes through the panel's own client.
    assert ENTRY.count('credentials:"same-origin"') == 3


def test_page_reads_the_list_and_writes_first_through_the_chat():
    assert 'apiGet("/admin/riders/booking-now"' in PAGE
    assert "apiPost(`/admin/users/${rider.id}/support-chat`" in PAGE
    assert "navigate(`/soporte/chat/${id}`)" in PAGE
    assert "navigate(`/personas/rider/sql_${x.id}`)" in PAGE
    assert "navigate(`/viajes/viaje/sql_${id}`)" in PAGE
    # An open app is a number, never a point on the map.
    assert "Solo los contamos; su ubicación no se muestra." in PAGE
    assert "if(!hasPoint(r.pickup))continue" in PAGE
    # Polls only while the tab is visible.
    assert 'document.visibilityState==="visible"' in PAGE


def test_create_trip_form_takes_the_prefill():
    assert "bookingPrefill=(loc.state&&loc.state.bookingPrefill)||null" in TRIPS
    assert "[rider,setRider]=a.useState(()=>bookingPrefill&&bookingPrefill.rider" in TRIPS
    assert "[pickupLat,setPickupLat]=a.useState(()=>bookingFix(bookingPrefill?.pickup?.lat))" in TRIPS
    assert "[dropoffLat,setDropoffLat]=a.useState(()=>bookingFix(bookingPrefill?.dropoff?.lat))" in TRIPS
    assert "bookingPrefill:{rider:{id:r.id" in PAGE


ROUTE_MAP = (ASSETS / "trip-route-map-Cruise2026.js").read_text(encoding="utf-8")


def test_new_trip_form_has_the_route_map_and_no_lat_lng():
    """Owner 2026-11-07: "debajo de las direcciones un mapa como el de la
    app mostrando la ruta, quita eso de lat y lng"."""
    assert 'label:"Lat"' not in TRIPS and 'label:"Lng"' not in TRIPS
    assert 'import("./trip-route-map-Cruise2026.js")' in TRIPS
    assert "children:e.jsx(TripRouteMapLazy,{" in TRIPS
    # With the inputs gone, the point comes only from a picked suggestion:
    # typing clears it, and an address without one cannot be sent.
    assert 'if(isPickup){setPickupAddress(value);setPickupLat("");setPickupLng("")}' in TRIPS
    assert TRIPS.count('"Elige la dirección de la lista"') == 2
    # Like the app: street route, gold→white, gold ring pickup, white dropoff.
    # Live traffic, like the server (#868: no-traffic said 46-49 min for 28).
    assert "api.mapbox.com/directions/v5/mapbox/driving-traffic/" in ROUTE_MAP
    assert "mapbox/driving/" not in ROUTE_MAP
    assert '"line-gradient":["interpolate",["linear"],["line-progress"],0,GOLD,1,"#FFFFFF"]' in ROUTE_MAP
    assert "lineMetrics:true" in ROUTE_MAP
    assert ".trm-ring.pick{border:3.5px solid ${GOLD}}" in ROUTE_MAP
    assert ".trm-ring.drop{border:3.5px solid #fff}" in ROUTE_MAP


def test_payment_choice_reads_charged_or_free():
    assert 'chip({value:"rider",label:"Se le cobra al pasajero"}' in TRIPS
    assert 'chip({value:"platform",label:"Gratis (lo paga Cruise)"}' in TRIPS


def test_booking_now_line_follows_the_streets():
    # Owner 2026-11-15 ("debe aparecer la línea de la ruta dibujada bien"):
    # the pickup→destination line is the street route, once per pair and
    # cached (the page polls every 3 s), never the hand-drawn curve.
    page = (ASSETS / "booking-now-Cruise2026.js").read_text(encoding="utf-8")
    assert 'import{fetchStreetRoute}from"./trip-route-map-Cruise2026.js";' in page
    assert "guard-pin panel_booking_now_street_route" in page
    assert "coordinates:arc(" not in page
    assert "fetchStreetRoute(p,d,token).then(" in page
    assert "ROUTE_CACHE.set(key,{pending:true})" in page
    assert "[riders,selectedId,ready,routeTick]" in page


def test_booking_now_card_shows_minutes_miles_and_now_or_reservation():
    # Owner 2026-11-15: "quiero ver cuántos minutos y millas es y ver si es
    # reserva o book instantáneo". Minutes/miles come from the same cached
    # street route as the map line; the reservation time is the pickup's.
    page = (ASSETS / "booking-now-Cruise2026.js").read_text(encoding="utf-8")
    assert "guard-pin panel_booking_now_trip_facts" in page
    assert 'import{ZoneTime}from"./local-zone-Cruise2026.js";' in page
    assert "coords:x.coords,meters:x.meters,seconds:x.seconds" in page
    assert "trip?null:h(TripFacts,{rider})" in page
    assert '"Viaje para ahora"' in page
    assert "h(ZoneTime,{date:rider.scheduled_at,lat:rider.pickup.lat,lng:rider.pickup.lng})" in page
    # Older builds: now / reservation from the price quote, no time.
    assert '["Reserva · eligiendo la hora"]:["Reserva"]' in page
    assert 'rider.when_from==="app"' in page
