# Mapa del panel de despacho

Dónde vive cada cosa del panel, para ir directo al archivo correcto sin
buscar. Todo está en `backend/dispatch_panel/assets/`.

El panel son chunks **escritos o parchados a mano**. No se reconstruyen
desde React (regla 30 de CLAUDE.md). Los chunks `*-Cruise2026.js` están
escritos a mano. Cada uno tiene la página de antes como respaldo si falla.

**Antes de leer:** usa `grep -n` con una palabra de la sección y lee solo
esas líneas (`sed -n A,Bp`). Nunca leas un chunk entero.

## Rutas → archivo

Todas las rutas se registran en `index-CuQT_62K.js`. Ese archivo también
tiene el menú, el rol al arrancar, el warmup y los guard-pins. Exporta
`W` = GET, `L` = POST y `a8` = PATCH.

| Ruta | Página nueva (a mano) | Respaldo / viejo | Servidor |
|---|---|---|---|
| `/inicio` | home-Cruise2026.js (55K) | `kn` en index-CuQT | routers/admin_home.py |
| `/viajes`, `/viajes/categoria/:c` | trips-board-Cruise2026.js (63K) | `Ln`/`Mn` | routers/admin_trips_board.py |
| `/viajes/viaje/:tripId` | trip-page-Cruise2026.js (14K, entrada) + piezas `trip-page-*-Cruise2026.js` (abajo) + trip-route-map-Cruise2026.js | index-B68rRA9U.js (`TripDetailScreen`) | routers/admin_trip_page.py |
| `/viajes/nuevo` | new-trip-Cruise2026.js (77K) + airline-picker-Cruise2026.js + local-zone-Cruise2026.js | `CreateTripClassic` | routers/admin_new_trip.py, admin.py `POST /admin/trips` |
| `/mapa` | fleet-map-Cruise2026.js (84K) | index-OW_RZUQk.js (`Bn`) | routers/admin_fleet_map.py |
| `/pidiendo-ahora` | booking-now-Cruise2026.js | — | services/booking_now.py |
| `/reservas` | reservations-Cruise2026.js (56K) | `Vn` | routers/admin_reservations.py |
| `/soporte…` | support-inbox-Cruise2026.js (77K) | `qn`/`si`/`ri` | routers/admin_support_inbox.py |
| `/riders` | riders-list-Cruise2026.js (+ `ReportsStrip` de panel-pulse: reportes de conductores sin revisar) | `Qe role=rider` | routers/admin_riders_list.py, admin_driver_reports.py |
| `/drivers` | drivers-list-Cruise2026.js + drivers-map-Cruise2026.js | `Qe role=driver` | routers/admin_drivers_list.py |
| `/personas/:role/:id` (ficha) | user-profile-Cruise2026.js (45K; `RatingCard`, `ReportCard`: estrellas y reportes de conductores) + rider-cards-Cruise2026.js | index-azyIyM-i.js (`PersonDetailScreen`) | routers/admin_user_profile.py, admin_driver_reports.py (`/review`), services/driver_reports.py, services/rider_rating.py |
| `/verificacion` | verification-Cruise2026.js (105K) | `Wn` | admin.py `/admin/verifications`, admin_riders_no_id.py |
| `/pagos`, `/precios`, `/promos`, `/zonas`, `/actualizacion` | — | index-BmdudzzQ.js (133K) | admin.py, system.py |
| `/alertas`, `/reportes` | — | index-DLYEj9jX.js | admin.py |
| ediciones de usuario (guardar ficha) | — | users-DWu98l86.js | admin.py `PATCH /admin/users/{id}` |
| mutaciones de viaje (viejo) | — | trips-BkrykFxk.js | admin.py |

## Página del viaje por secciones

`trip-page-Cruise2026.js` es la entrada (la importa index-B68rRA9U.js y
exporta `TripPageShell`, `stage`, `isReservation`); cada sección vive en su
archivo hermano y se importan entre sí. Lee y edita solo la pieza de la
sección. Las pruebas leen todas juntas (`tests/panel_chunks.py`).

| Archivo | Qué tiene |
|---|---|
| trip-page-Cruise2026.js (14K) | `TripPageShell` (arma la página, toma los botones viejos), barra principal, menú Más ⋯, `PILL` |
| trip-page-util-Cruise2026.js (10K) | `el()`, fechas/horas (`when`, `clock`, `dayClock`, `dur`, `ago`), `ICONS`/`Ico`, `Card`/`Row`/`Avatar`, `CarPic`, `TIER`, `money`, `usePage` (GET /page), `PageCtx`, `stage`, `isReservation` |
| trip-page-css-Cruise2026.js (11K) | CSS base (clases `tp-`) y `ensureCss()` que inyecta las dos hojas |
| trip-page-css-modern-Cruise2026.js (25K) | CSS del diseño moderno (`TQ_CSS`, clases `tq-`) |
| trip-page-map-Cruise2026.js (22K) | `LiveTripMap`, `useLive` (GET /live), ruta del conductor y sugerida, marcadores |
| trip-page-timeline-Cruise2026.js (11K) | `Steps`, `Stepper`, `buildStory`, `TimelineCard`, duraciones |
| trip-page-people-Cruise2026.js (12K) | `PersonCard` (pasajero/conductor), `CallDialog`, `WriteDialog`, `ChatsCard` (chats de este viaje) |
| trip-page-money-Cruise2026.js (26K) | `MoneyCard`, recibo, Que pague Cruise, Subir precio, Cambiar %, `VipApprove` |
| trip-page-waybill-Cruise2026.js (11K) | `WaybillCard`, `WaybillDialog`, PDF y Enviar al conductor |
| trip-page-route-Cruise2026.js (11K) | `RouteCard`, aeropuerto/aerolínea, puerto/naviera, `AllTiersCard` (Quién la puede tomar) |

## Piezas compartidas

| Archivo | Qué hace |
|---|---|
| panel-pulse-Cruise2026.js | Números del menú (incluye el rojo de Pasajeros = reportes de conductores sin revisar), campana, avisos agrupados y título de la pestaña (`/admin/panel/pulse`); `ReportsStrip` |
| live-motion-Cruise2026.js | Flechas de los conductores sobre la calle en Inicio y Mapa (regla 135) |
| rider-zones-Cruise2026.js | Zonas de calor |
| index-C5JQni4U.js | Sectores y zonas, ubicaciones de conductores |
| index-jhlVlbS1.js | Usuarios, selfies pendientes |
| vendor-*.js | Librerías (Mapbox, Firebase, React, date-fns). **No tocar.** |

## Pruebas después de tocar un chunk

- `node --check` sobre una copia `.mjs`.
- `tests/test_dispatch_panel_bundle_guard.py`.
- `tests/test_panel_asset_cache.py`.
- `tests/test_panel_fast_load_guard.py`.
- Más la prueba de la página que se tocó (está en la tabla de arriba como router; se llama `test_<router>.py`).
