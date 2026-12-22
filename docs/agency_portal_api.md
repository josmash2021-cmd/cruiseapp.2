# Cruise in Ride Partners — agency portal API (v1)

Portal: `GET /partners/` (static, `backend/static/partners/`), same origin as the API.
Auth: httponly cookie `cruise_partner` (SameSite=Strict, Secure). Every non-GET call sends
header `X-Partners: 1` (CSRF guard; the server rejects a cookie POST without it).
Errors: `{"detail": "<Spanish sentence for the user>"}` with 400/401/403/404/409/429.
401 on any call = session gone → show the login.
Times: ISO 8601 UTC. Money: integer cents. Phases (what the UI shows) are computed by the server:
`search` (buscando conductor) · `sched` (reserva sin/ con conductor) · `assigned` · `enroute` ·
`arrived` · `intrip` · `done` · `cancel`.

## Auth
- `POST /agency/auth/login` `{login, password}` → `{user, agency}` + cookie. 401 wrong, 429 too many tries.
  `login` = username or email.
- `POST /agency/auth/setup` `{token, password}` → `{user, agency}` + cookie. One-time link from
  Cruise (`/partners/#setup=<token>`), password ≥ 10 chars.
- `POST /agency/auth/logout` → 204.
- `GET /agency/me` → `{user:{id,name,username,role:'dispatcher'|'admin'}, agency:{id,name,city,
  credit_limit_cents,credit_used_cents}, map_token}`.

## Places
- `GET /agency/places/search?q=&lat=&lng=` → `{results:[{place_id,title,subtitle}]}`
- `GET /agency/places/details?place_id=` → `{address,title,lat,lng,kind:'addr'|'air'|'port',
  airport:{code,name,airlines:[{name,iata,logo,terminal}]}|null,
  port:{id,name,lines:[{key,name,logo,terminals:[{id,name}]}],other_terminals:[..]}|null}`
  (`logo` = absolute path like `/static/airlines/AA.png`).

## Booking (reservations only, pickup ≥ 60 min from now)
- `POST /agency/quote` `{pickup:{address,lat,lng}, dropoff:{...}, stop?:{...}, scheduled_at}` →
  `{quote_id, expires_at, distance_miles, duration_minutes, earliest_at,
  tiers:[{tier,label,price_cents,seats,available,note}]}` — `electric_pro` comes `available:false`.
- `POST /agency/trips` `{quote_id (string), tier, pickup, dropoff, stop?, scheduled_at,
  passenger:{name, phone}, note?, airport_end?:'pickup'|'dropoff', airline?, cruise_end?:'pickup'|'dropoff',
  cruise_line?, cruise_terminal?, ship?, flight?}` → `{trip}` (trip detail shape).
  400 when < 60 min, electric_pro, no airline at an airport end, over credit.

## Trips
- `GET /agency/trips?scope=active|upcoming|done|cancelled|all` → `{trips:[summary]}`
  summary = `{id, status, phase, passenger:{name}, pickup:{address}, dropoff:{address},
  scheduled_at, created_at, tier, price_cents, flight, ship, booked_by,
  driver:{name, photo_url, rating, car, plate, plate_state}|null, eta_min|null}`
- `GET /agency/trips/{id}` → summary + `{pickup:{address,lat,lng}, dropoff:{...}, stop,
  times:{requested,assigned,enroute,arrived,intrip,done,cancel}, pickup_code|null,
  note, can_cancel, cancel_fee_cents, passenger:{name, phone}}`
- `GET /agency/trips/{id}/live` → `{phase, driver:{lat,lng,heading,seen_at}|null,
  route:[[lng,lat],...]|null, eta_min|null}` (poll every 4 s while live)
- `POST /agency/trips/{id}/cancel` → `{ok, fee_cents}`
- `POST /agency/trips/{id}/share` `{send_sms:boolean}` → `{url, path, expires_at, sms_sent}`
  (`path` = `/track/<token>`; the portal shows it inside an iframe in the phone).
- `GET /agency/trips/{id}/receipt` → `{id, number, date, passenger, pickup, dropoff,
  pickup_time, dropoff_time, distance_miles, duration_min, driver, tier,
  items:[{label, amount_cents}], total_cents, booked_by}`

## Live map
- `GET /agency/map` → `{drivers:[{trip_id, phase, passenger, lat, lng, heading,
  driver_name, car, plate, eta_min, route:[[lng,lat]...]|null, target:{lat,lng}}]}` (poll 4 s)

## Billing
- `GET /agency/billing?month=YYYY-MM` → `{month, label, spent_cents, trips_count,
  credit_limit_cents, credit_available_cents, rows:[{id,date,passenger,pickup,dropoff,tier,
  price_cents,fee_cents}], invoices:[{month,label,status:'open'|'issued'|'paid',total_cents,trips_count}]}`

## Support (chat with Cruise; a person answers, never the robot)
- `GET /agency/support` → `{chat_id|null, closed, messages:[{id, from:'agency'|'cruise', name, text, at}]}`
- `POST /agency/support` `{text}` → `{message}`
- `POST /agency/support/close` · `POST /agency/support/new`

## Activity (admin role)
- `GET /agency/activity` → `{items:[{at, user, action}]}`

## Owner (dispatch panel auth)
- `GET /admin/agencies` · `POST /admin/agencies` `{name, city, state, credit_limit_cents}`
- `POST /admin/agencies/{id}/users` `{name, username, role}` → `{user, setup_url}`
- `GET /admin/agencies/{id}/activity`
