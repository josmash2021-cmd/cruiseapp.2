/* Cruise in Ride Partners — the agencies' portal.
 * Contract: docs/agency_portal_api.md (every call is same-origin; every
 * non-GET sends X-Partners: 1; a 401 anywhere means the session is gone).
 * Real data only: nothing on screen is simulated. Every string that comes
 * from the server goes through esc() before it touches innerHTML. */
(() => {
'use strict';

/* ───────────────────────── basics ───────────────────────── */
const $ = (s, r) => (r || document).querySelector(s);
const $$ = (s, r) => Array.from((r || document).querySelectorAll(s));
const esc = (s) => String(s == null ? '' : s).replace(/[&<>"']/g,
  (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const TZ = 'America/New_York';
const LOGO = '/partners/img/logo.png', MARK = '/partners/img/logo_mark.png';

const IC = {
  home: '<path d="M3 11l9-8 9 8v9a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z"/>',
  trips: '<rect x="3" y="4" width="18" height="16" rx="3"/><path d="M3 9h18M8 2v4M16 2v4"/>',
  plus: '<circle cx="12" cy="12" r="9"/><path d="M12 8v8M8 12h8"/>',
  map: '<path d="M9 4L3 6v14l6-2 6 2 6-2V4l-6 2z"/><path d="M9 4v14M15 6v14"/>',
  bill: '<rect x="4" y="3" width="16" height="18" rx="2"/><path d="M8 8h8M8 12h8M8 16h5"/>',
  chat: '<path d="M4 5h16v11H9l-5 4z"/>',
  act: '<circle cx="12" cy="12" r="9"/><path d="M12 7v5l3 2"/>',
  out: '<path d="M15 4h3a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-3"/><path d="M10 17l-5-5 5-5M5 12h11"/>',
  doc: '<path d="M14 3H7a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V8z"/><path d="M14 3v5h5M9 13h6M9 17h6"/>',
  bubble: '<path d="M21 12a8 8 0 0 1-11.6 7.1L4 21l1.9-5.1A8 8 0 1 1 21 12z"/><path d="M8.5 11h7M8.5 14.5h4.5"/>',
  left: '<path d="M15 18l-6-6 6-6"/>', right: '<path d="M9 18l6-6-6-6"/>',
};
const svg = (k) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${IC[k]}</svg>`;
const NIC = {
  plane: '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M21 16v-2l-8-5V3.5c0-.83-.67-1.5-1.5-1.5S10 2.67 10 3.5V9l-8 5v2l8-2.5V19l-2 1.5V22l3.5-1 3.5 1v-1.5L13 19v-5.5l8 2.5z"/></svg>',
  ship: '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M20 21c-1.39 0-2.78-.47-4-1.32-2.44 1.71-5.56 1.71-8 0C6.78 20.53 5.39 21 4 21H2v2h2c1.38 0 2.74-.35 4-.99 2.52 1.29 5.48 1.29 8 0 1.26.65 2.62.99 4 .99h2v-2h-2zM3.95 19H4c1.6 0 3.02-.88 4-2 .98 1.12 2.4 2 4 2s3.02-.88 4-2c.98 1.12 2.4 2 4 2h.05l1.89-6.68c.08-.26.06-.54-.06-.78s-.34-.42-.6-.5L20 10.62V6c0-1.1-.9-2-2-2h-3V1H9v3H6c-1.1 0-2 .9-2 2v4.62l-1.29.42c-.26.08-.48.26-.6.5s-.15.52-.06.78L3.95 19zM6 6h12v3.97L12 8 6 9.97V6z"/></svg>',
  pin: '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M12 2C8.13 2 5 5.13 5 9c0 5.25 7 13 7 13s7-7.75 7-13c0-3.87-3.13-7-7-7zm0 9.5a2.5 2.5 0 1 1 0-5 2.5 2.5 0 0 1 0 5z"/></svg>',
  swap: '<svg viewBox="0 0 24 24" fill="currentColor"><path d="M16 17.01V10h-2v7.01h-3L15 21l4-3.99h-3zM9 3L5 6.99h3V14h2V6.99h3L9 3z"/></svg>',
  target: '<svg viewBox="0 0 24 24" fill="none" stroke="#E8C547" stroke-width="2.2" stroke-linecap="round"><circle cx="12" cy="12" r="7"/><circle cx="12" cy="12" r="2.2" fill="#E8C547"/><path d="M12 1.5v3M12 19.5v3M1.5 12h3M19.5 12h3"/></svg>',
  lock: '<svg viewBox="0 0 12 14" fill="#fff"><path d="M6 0a3.5 3.5 0 0 0-3.5 3.5V6H2a2 2 0 0 0-2 2v4a2 2 0 0 0 2 2h8a2 2 0 0 0 2-2V8a2 2 0 0 0-2-2h-.5V3.5A3.5 3.5 0 0 0 6 0zm2 6H4V3.5a2 2 0 1 1 4 0z"/></svg>',
};
const STB_ICONS = '<svg viewBox="0 0 18 12" fill="#fff"><rect x="0" y="8" width="3" height="4" rx="1"/><rect x="5" y="5.5" width="3" height="6.5" rx="1"/><rect x="10" y="3" width="3" height="9" rx="1"/><rect x="15" y="0" width="3" height="12" rx="1"/></svg><svg viewBox="0 0 16 12" fill="#fff"><path d="M8 2.2c2.3 0 4.4.9 6 2.4l1.3-1.4C13.4 1.4 10.8.3 8 .3S2.6 1.4.7 3.2L2 4.6c1.6-1.5 3.7-2.4 6-2.4zm0 3.8c1.3 0 2.5.5 3.4 1.3l1.3-1.4C11.5 4.8 9.8 4.1 8 4.1s-3.5.7-4.7 1.8l1.3 1.4C5.5 6.5 6.7 6 8 6zm0 3.8c.6 0 1.1.2 1.5.6L8 12 6.5 10.4c.4-.4.9-.6 1.5-.6z"/></svg><svg viewBox="0 0 27 12"><rect x=".5" y=".5" width="23" height="11" rx="3.2" fill="none" stroke="#fff" stroke-opacity=".4"/><rect x="2" y="2" width="17" height="8" rx="2" fill="#fff"/><rect x="24.5" y="4" width="1.6" height="4" rx=".8" fill="#fff" fill-opacity=".45"/></svg>';

/* money: integer cents → $1,234.56 */
const fmt = (c) => (c < 0 ? '-' : '') + '$' + (Math.abs(+c || 0) / 100).toLocaleString('en-US',
  { minimumFractionDigits: 2, maximumFractionDigits: 2 });
const ini = (n) => String(n || '').trim().split(/\s+/).map((w) => w[0] || '').join('').slice(0, 2).toUpperCase() || '·';
const short = (a) => String(a || '').split(',')[0].trim();
const minTxt = (m) => { m = Math.max(1, Math.round(+m || 0)); if (m < 60) return `${m} min`; const h = Math.floor(m / 60), r = m % 60; return r ? `${h} h ${r} min` : `${h} h`; };
function fmtPhone(p) {
  let d = String(p || '').replace(/\D/g, '');
  if (d.length === 11 && d[0] === '1') d = d.slice(1);
  return d.length === 10 ? `(${d.slice(0, 3)}) ${d.slice(3, 6)}-${d.slice(6)}` : String(p || '');
}

/* ───────────── time: everything in the pickup's zone (America/New_York) ───────────── */
const DAYN = ['dom', 'lun', 'mar', 'mié', 'jue', 'vie', 'sáb'];
const MON = ['ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic'];
const MONL = ['enero', 'febrero', 'marzo', 'abril', 'mayo', 'junio', 'julio', 'agosto', 'septiembre', 'octubre', 'noviembre', 'diciembre'];
const WD = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];
const _dtf = new Intl.DateTimeFormat('en-US', { timeZone: TZ, year: 'numeric', month: 'numeric', day: 'numeric',
  hour: 'numeric', minute: 'numeric', second: 'numeric', hourCycle: 'h23', weekday: 'short' });
function ny(d) {
  const o = {};
  for (const p of _dtf.formatToParts(d)) o[p.type] = p.value;
  return { y: +o.year, m: +o.month, d: +o.day, h: (+o.hour) % 24, mi: +o.minute, s: +o.second, wd: WD.indexOf(o.weekday) };
}
const toDate = (iso) => { if (!iso) return null; const d = new Date(iso); return isNaN(d) ? null : d; };
const dayIdx = (p) => Math.round(Date.UTC(p.y, p.m - 1, p.d) / 864e5);
const idxParts = (i) => { const u = new Date(i * 864e5); return { y: u.getUTCFullYear(), m: u.getUTCMonth() + 1, d: u.getUTCDate(), wd: u.getUTCDay() }; };
function clock(d) { d = d instanceof Date ? d : toDate(d); return d ? d.toLocaleTimeString('en-US', { hour: 'numeric', minute: '2-digit', timeZone: TZ }) : ''; }
function clk(min) { min = ((min % 1440) + 1440) % 1440; const h = Math.floor(min / 60), m = min % 60; return `${h % 12 || 12}:${String(m).padStart(2, '0')} ${h < 12 ? 'AM' : 'PM'}`; }
function idxLabel(i) {
  const t = dayIdx(ny(new Date()));
  if (i === t) return 'Hoy'; if (i === t + 1) return 'Mañana'; if (i === t - 1) return 'Ayer';
  const p = idxParts(i); return `${DAYN[p.wd]} ${p.d} ${MON[p.m - 1]}`;
}
function dayLabel(d) { d = d instanceof Date ? d : toDate(d); return d ? idxLabel(dayIdx(ny(d))) : ''; }
const whenText = (iso) => { const d = toDate(iso); return d ? `${dayLabel(d)} · ${clock(d)}` : '—'; };
const isToday = (iso) => { const d = toDate(iso); return !!d && dayIdx(ny(d)) === dayIdx(ny(new Date())); };
/* "9:30 AM" today, "21 dic · 9:30 AM" any other day */
function stamp(iso) { const d = toDate(iso); if (!d) return ''; if (isToday(iso)) return clock(d); const p = ny(d); return `${p.d} ${MON[p.m - 1]} · ${clock(d)}`; }
/* always with the day: "22 dic · 9:30 AM" (billing, invoices, CSV) */
function stampFull(iso) { const d = toDate(iso); if (!d) return ''; const p = ny(d); return `${p.d} ${MON[p.m - 1]} · ${clock(d)}`; }
function longDate(iso) { const d = toDate(iso); if (!d) return ''; const p = ny(d); return `${p.d} ${MON[p.m - 1]} ${p.y}`; }
/* the day + time the dispatcher picked, as the pickup's wall clock ("2026-12-23T09:30"):
   the server turns it into an instant with the pickup's own zone (Alabama is Central) */
function wallClock(i, min) { const p = idxParts(i); const z = (n) => String(n).padStart(2, '0'); return `${p.y}-${z(p.m)}-${z(p.d)}T${z(Math.floor(min / 60))}:${z(min % 60)}`; }
/* the earliest pickup: 1 hour from now on the next quarter hour, or the server's when it says later */
function earliestSlot(serverIso) {
  let d = new Date(Date.now() + 60 * 60000);
  const s = toDate(serverIso); if (s && s > d) d = s;
  const p = ny(d); let m = Math.ceil(((p.h * 60 + p.mi) * 60 + p.s) / 900) * 15, i = dayIdx(p);
  if (m >= 1440) { m -= 1440; i += 1; }
  return { i, m };
}

/* ───────────── phases ───────────── */
const PH = { search: ['Buscando conductor', 'c-search'], sched: ['Reserva', 'c-sched'], assigned: ['Conductor asignado', 'c-assigned'],
  enroute: ['En camino', 'c-enroute'], arrived: ['Llegó', 'c-arrived'], intrip: ['En viaje', 'c-intrip'],
  done: ['Terminado', 'c-done'], cancel: ['Cancelado', 'c-cancel'] };
const LIVE = ['assigned', 'enroute', 'arrived', 'intrip'];
const chip = (ph) => { const [a, c] = PH[ph] || [ph || '—', 'c-sched']; return `<span class="chip ${c}">${esc(a)}</span>`; };
const TIER_LABEL = { standard: 'Standard', compact: 'Compact', electric_pro: 'Electric Pro', premium: 'Premium', vip: 'VIP', suv_xl: 'Premium', black: 'VIP' };
const tierKey = (t) => String(t || '').toLowerCase().replace(/\s+/g, '_');
const tierLabel = (t) => TIER_LABEL[tierKey(t)] || String(t || '');
const tierImg = (t) => { const k = tierKey(t); return `/static/tiers/${['standard', 'compact', 'electric_pro', 'premium', 'vip'].includes(k) ? k : 'standard'}.png`; };
/* the rider app's top-down sprite for a category (same picks as the share page) */
function carKind(t) { t = String(t || '').toLowerCase(); if (t.includes('vip') || t.includes('suv') || t.includes('electric')) return 'suv'; if (t.includes('premium') || t.includes('sedan')) return 'sedan'; return 'economy'; }
const STATES = { FL: 'FLORIDA', AL: 'ALABAMA', GA: 'GEORGIA', NY: 'NEW YORK', TX: 'TEXAS', NJ: 'NEW JERSEY', CA: 'CALIFORNIA', TN: 'TENNESSEE', MS: 'MISSISSIPPI', SC: 'S. CAROLINA', NC: 'N. CAROLINA' };
function plateHtml(plate, st) {
  if (!plate) return '';
  st = String(st || 'FL').toUpperCase();
  const cls = st === 'FL' ? '' : st === 'AL' ? 'pl-al' : 'pl-ot';
  return `<div class="plate ${cls} ${String(plate).length > 7 ? 'long' : ''}"><small>${esc(STATES[st] || st || 'PLACA')}</small><b>${esc(plate)}</b></div>`;
}
const avatar = (name, photo, extra) => `<div class="av ${extra || ''}">${photo ? `<img src="${esc(photo)}" alt="" data-fb="${esc(ini(name))}">` : esc(ini(name))}</div>`;
/* a picture that fails to load gives way to the initials / the icon (no inline handlers: CSP) */
document.addEventListener('error', (e) => {
  const t = e.target;
  if (!t || t.tagName !== 'IMG') return;
  if (t.dataset.fb !== undefined) { const s = document.createElement('span'); s.textContent = t.dataset.fb; t.replaceWith(s); }
  else if (t.dataset.fbicon) { const s = document.createElement('i'); s.className = 'nol'; s.innerHTML = NIC[t.dataset.fbicon] || ''; t.replaceWith(s); }
  else if (t.dataset.hide !== undefined) t.remove();
}, true);

/* ───────────────────────── API ───────────────────────── */
class ApiError extends Error { constructor(status, detail) { super(detail); this.status = status; this.detail = detail; } }
const NET = 'No se pudo conectar con Cruise. Revisa tu internet e intenta de nuevo.';
function detailOf(j) {
  if (!j) return '';
  const d = j.detail;
  if (typeof d === 'string') return d;
  if (Array.isArray(d)) return 'Revisa los datos del formulario.';
  return '';
}
async function api(method, path, body, opts) {
  opts = opts || {};
  const h = { Accept: 'application/json' };
  if (method !== 'GET') { h['X-Partners'] = '1'; if (body !== undefined) h['Content-Type'] = 'application/json'; }
  let r;
  try {
    r = await fetch(path, { method, credentials: 'same-origin', cache: 'no-store', headers: h,
      body: body === undefined ? undefined : JSON.stringify(body) });
  } catch (_) { netState(false); throw new ApiError(0, NET); }
  netState(true);
  if (r.status === 204) { try { await r.text(); } catch (_) {} return null; }
  let j = null;
  try { j = await r.json(); } catch (_) { j = null; }
  if (!r.ok) {
    if (r.status === 401 && !opts.auth) sessionGone();
    const msg = detailOf(j) || (r.status === 429 ? 'Demasiados intentos. Espera un momento y vuelve a intentar.'
      : r.status >= 500 ? 'Cruise no respondió. Intenta otra vez en un momento.' : NET);
    throw new ApiError(r.status, msg);
  }
  return j;
}

/* ───────────────────────── state ───────────────────────── */
const S = {
  me: null, user: null, agency: null, token: null,
  lists: {}, known: new Map(), seenScopes: new Set(), byId: new Map(), details: new Map(),
  feed: [], sup: null, supSeen: 0, supSeenInit: false, supUnread: false, billing: null,
  cur: null, globals: [], lastOk: 0, netDown: false,
};
const isAdmin = () => !!(S.user && S.user.role === 'admin');
const agencyName = () => (S.agency && S.agency.name) || 'Tu agencia';
const store = {
  get(k, d) { try { const v = sessionStorage.getItem(k); return v == null ? d : JSON.parse(v); } catch (_) { return d; } },
  set(k, v) { try { sessionStorage.setItem(k, JSON.stringify(v)); } catch (_) {} },
  lget(k, d) { try { const v = localStorage.getItem(k); return v == null ? d : JSON.parse(v); } catch (_) { return d; } },
  lset(k, v) { try { localStorage.setItem(k, JSON.stringify(v)); } catch (_) {} },
};
function netState(ok) {
  if (ok) S.lastOk = Date.now();
  if (S.netDown === !ok) return;
  S.netDown = !ok; tickLive();
}

/* ───────────────────────── toasts + overlays ───────────────────────── */
function toast(title, sub, bad) {
  const el = document.createElement('div');
  el.className = 'toast' + (bad ? ' bad' : '');
  el.innerHTML = `<b>${esc(title)}</b><span>${esc(sub || '')}</span>`;
  const box = $('#toasts'); box.prepend(el);
  while (box.children.length > 4) box.lastChild.remove();
  setTimeout(() => { el.style.opacity = 0; el.style.transform = 'translateX(20px)'; setTimeout(() => el.remove(), 400); }, 4600);
}
const OV = [];
function overlay(html, cls, onClose) {
  const o = document.createElement('div');
  o.className = 'ov ' + (cls || '');
  o.innerHTML = `<div class="ovbg"></div><div class="ovbox" role="dialog" aria-modal="true">${html}</div>`;
  document.body.appendChild(o); OV.push(o);
  o._onClose = onClose;
  requestAnimationFrame(() => o.classList.add('in'));
  o.querySelector('.ovbg').addEventListener('click', () => closeOv(o));
  $$('[data-close]', o).forEach((b) => b.addEventListener('click', () => closeOv(o)));
  return o;
}
function closeOv(o) {
  o = o || OV[OV.length - 1];
  if (!o) return;
  const i = OV.indexOf(o); if (i < 0) return;
  OV.splice(i, 1); o.classList.remove('in');
  try { o._onClose && o._onClose(); } catch (_) {}
  setTimeout(() => o.remove(), 260);
}
const closeAllOv = () => { while (OV.length) closeOv(OV[OV.length - 1]); };
document.addEventListener('keydown', (e) => { if (e.key === 'Escape' && OV.length) closeOv(); });

/* ───────────── polling: only while the tab is visible ───────────── */
const pollers = new Set();
function poll(fn, ms, immediate) {
  const p = { fn, ms, t: null, busy: false, dead: false };
  p.run = async () => {
    if (p.dead) return;
    clearTimeout(p.t); p.t = null;
    if (document.visibilityState !== 'visible') return;   // resumes on visibilitychange
    if (p.busy) return;
    p.busy = true;
    try { await p.fn(); } catch (_) { /* the next round tries again */ } finally { p.busy = false; }
    if (!p.dead) p.t = setTimeout(p.run, typeof p.ms === 'function' ? p.ms() : p.ms);
  };
  p.stop = () => { p.dead = true; clearTimeout(p.t); pollers.delete(p); };
  pollers.add(p);
  if (immediate === false) p.t = setTimeout(p.run, typeof ms === 'function' ? ms() : ms); else p.run();
  return p;
}
document.addEventListener('visibilitychange', () => {
  if (document.visibilityState === 'visible') pollers.forEach((p) => { if (!p.busy) p.run(); });
});

/* ───────────────────────── boot / login ───────────────────────── */
function hideBoot() { const b = $('#boot'); if (b) b.remove(); }
async function boot() {
  const m = location.hash.match(/^#setup=(.+)$/);
  if (m) { showSetup(decodeURIComponent(m[1])); hideBoot(); return; }
  try {
    const me = await api('GET', '/agency/me', undefined, { auth: true });
    startApp(me);
  } catch (e) {
    showLogin(e.status === 401 ? '' : e.detail);
  }
  hideBoot();
}
function loginShell(inner) {
  $('#app').classList.add('hide'); fabSync();
  const l = $('#login');
  l.classList.remove('hide');
  l.innerHTML = `<div class="lg"><div class="brand"><img src="${LOGO}" alt="Cruise in Ride"><small>PARTNERS</small></div>${inner}</div>`;
  return l;
}
function showLogin(msg) {
  const l = loginShell(`<h1>Acceso para agencias</h1>
    <p>Entra con la cuenta que te dio Cruise para crear y seguir los viajes de tus clientes.</p>
    <form id="lgForm" novalidate>
      <label class="fld"><span>Usuario o correo</span><input id="lgUser" autocomplete="username" autocapitalize="off" spellcheck="false" maxlength="120"></label>
      <label class="fld"><span>Contraseña</span><input id="lgPass" type="password" autocomplete="current-password" maxlength="200"></label>
      <button class="btn" id="lgGo" type="submit">Entrar</button>
      <div id="lgErr"></div>
    </form>
    <div class="note">¿Olvidaste tu contraseña? Escríbele a Cruise y te manda un enlace nuevo · Este acceso no es el panel de Cruise</div>`);
  if (msg) $('#lgErr').innerHTML = `<div class="err">${esc(msg)}</div>`;
  const u = $('#lgUser'); setTimeout(() => u.focus(), 50);
  $('#lgForm', l).addEventListener('submit', async (e) => {
    e.preventDefault();
    const login = u.value.trim(), password = $('#lgPass').value;
    const err = (t) => { $('#lgErr').innerHTML = `<div class="err">${esc(t)}</div>`; };
    if (!login || !password) return err('Escribe tu usuario o correo y tu contraseña.');
    const b = $('#lgGo'); b.disabled = true; b.textContent = 'Entrando…'; $('#lgErr').innerHTML = '';
    try {
      await api('POST', '/agency/auth/login', { login, password }, { auth: true });
      const me = await api('GET', '/agency/me', undefined, { auth: true });
      startApp(me);
    } catch (ex) {
      b.disabled = false; b.textContent = 'Entrar';
      err(ex.status === 401 ? (ex.detail && ex.detail !== NET ? ex.detail : 'Usuario o contraseña incorrectos.') : ex.detail);
    }
  });
}
function showSetup(token) {
  const l = loginShell(`<h1>Crea tu contraseña</h1>
    <p>Elige una contraseña de al menos 10 caracteres. Con ella entras a Cruise in Ride Partners.</p>
    <form id="suForm" novalidate>
      <label class="fld"><span>Contraseña</span><input id="suPass" type="password" autocomplete="new-password" minlength="10" maxlength="200"></label>
      <label class="fld"><span>Repite la contraseña</span><input id="suPass2" type="password" autocomplete="new-password" maxlength="200"></label>
      <button class="btn" id="suGo" type="submit">Crear contraseña y entrar</button>
      <div id="suErr"></div>
    </form>
    <div class="note">El enlace sirve una sola vez. Si ya venció, pídele a Cruise uno nuevo.</div>`);
  setTimeout(() => $('#suPass').focus(), 50);
  $('#suForm', l).addEventListener('submit', async (e) => {
    e.preventDefault();
    const p1 = $('#suPass').value, p2 = $('#suPass2').value;
    const err = (t) => { $('#suErr').innerHTML = `<div class="err">${esc(t)}</div>`; };
    if (p1.length < 10) return err('La contraseña necesita al menos 10 caracteres.');
    if (p1 !== p2) return err('Las dos contraseñas no son iguales.');
    const b = $('#suGo'); b.disabled = true; b.textContent = 'Guardando…'; $('#suErr').innerHTML = '';
    try {
      await api('POST', '/agency/auth/setup', { token, password: p1 }, { auth: true });
      history.replaceState(null, '', location.pathname + '#/inicio');
      const me = await api('GET', '/agency/me', undefined, { auth: true });
      startApp(me);
    } catch (ex) { b.disabled = false; b.textContent = 'Crear contraseña y entrar'; err(ex.detail); }
  });
}
function startApp(me) {
  S.me = me; S.user = me.user || {}; S.agency = me.agency || {}; S.token = me.map_token || null;
  S.feed = store.get(feedKey(), []);
  S.supSeen = store.lget(seenKey(), 0);
  $('#login').classList.add('hide'); $('#login').innerHTML = '';
  $('#app').classList.remove('hide');
  if (!/^#\//.test(location.hash)) history.replaceState(null, '', location.pathname + '#/inicio');
  startGlobal();
  route();
}
function stopAll() {
  teardownPage();
  S.globals.forEach((p) => p.stop()); S.globals = [];
  pollers.forEach((p) => p.stop());
  closeAllOv();
  S.me = null; S.lists = {}; S.known = new Map(); S.seenScopes = new Set(); S.byId = new Map(); S.details = new Map();
  S.sup = null; S.supUnread = false; S.supSeenInit = false; S.billing = null; S.cur = null;
  sideBadges();
}
function sessionGone() {
  if (!S.me) return;
  stopAll();
  showLogin('Tu sesión terminó. Entra otra vez.');
}
async function logout() {
  try { await api('POST', '/agency/auth/logout', undefined, { auth: true }); } catch (_) {}
  stopAll();
  history.replaceState(null, '', location.pathname);
  showLogin('');
}
const feedKey = () => `partners-feed-${(S.agency && S.agency.id) || 0}`;
const seenKey = () => `partners-sup-seen-${(S.agency && S.agency.id) || 0}-${(S.user && S.user.id) || 0}`;

/* ───────────────────────── shell ───────────────────────── */
const NAV = [['inicio', 'Inicio', 'home'], ['viajes', 'Viajes', 'trips'], ['nuevo', 'Nuevo viaje', 'plus'],
  ['mapa', 'Mapa en vivo', 'map'], ['facturacion', 'Facturación', 'bill'], ['mensajes', 'Mensajes', 'chat']];
function renderSide() {
  const items = NAV.slice(); if (isAdmin()) items.push(['actividad', 'Actividad', 'act']);
  const cur = S.cur ? (S.cur.name === 'viaje' ? 'viajes' : S.cur.name) : '';
  const u = S.user || {};
  $('#side').innerHTML = `<div class="brand"><img src="${LOGO}" alt="Cruise in Ride"><small>PARTNERS</small><button class="mout" id="mOut" title="Salir" aria-label="Salir">${svg('out')}</button></div>
    <div class="org"><b>${esc(agencyName())}</b><span>Agencia asociada${S.agency.city ? ' · ' + esc(S.agency.city) : ''}</span></div>
    <div class="navs">${items.map(([k, l, i]) => `<button class="nv ${cur === k ? 'on' : ''}" data-p="${k}">${svg(i)}${l}</button>`).join('')}</div>
    <div class="me"><div class="av">${esc(ini(u.name))}</div><div><b>${esc(u.name || u.username || '')}</b><span>${u.role === 'admin' ? 'Admin de agencia' : 'Dispatcher'}</span></div><button class="out" id="dOut" title="Salir" aria-label="Salir">${svg('out')}</button></div>`;
  $$('.nv', $('#side')).forEach((b) => b.addEventListener('click', () => go(b.dataset.p)));
  $('#dOut').addEventListener('click', logout); $('#mOut').addEventListener('click', logout);
  sideBadges();
}
function sideBadges() {
  const vb = $('.nv[data-p="viajes"]');
  if (vb) {
    const n = (S.lists.active && S.lists.active.trips.length) || 0;
    let c = vb.querySelector('.ct');
    if (n && !c) { c = document.createElement('span'); c.className = 'ct'; vb.appendChild(c); }
    if (c) { if (n) c.textContent = n; else c.remove(); }
  }
  const mb = $('.nv[data-p="mensajes"]');
  if (mb) {
    const d = mb.querySelector('.ud');
    if (S.supUnread && !d) { const i = document.createElement('span'); i.className = 'ud'; mb.appendChild(i); }
    if (!S.supUnread && d) d.remove();
  }
  const f = $('#fab'); if (f) f.classList.toggle('unread', S.supUnread);
  $$('.bell').forEach((b) => b.classList.toggle('unread', S.supUnread));
}
function head(title, sub) {
  return `<div class="top"><div><h2>${title}</h2><div class="sub">${sub}</div></div>
    <div class="live" id="liveInd"><span class="dot"></span><span id="ago">En vivo</span></div>
    <button class="bell" title="Soporte Cruise" aria-label="Soporte Cruise">${svg('chat')}<i></i></button></div>`;
}
function tickLive() {
  const li = $('#liveInd'), a = $('#ago');
  if (!li || !a) return;
  li.classList.toggle('off', S.netDown);
  if (S.netDown) { a.textContent = 'Sin conexión · reintentando'; return; }
  const s = S.lastOk ? Math.round((Date.now() - S.lastOk) / 1000) : null;
  a.textContent = s == null ? 'En vivo' : s < 3 ? 'En vivo · ahora' : s < 60 ? `En vivo · hace ${s} s` : `En vivo · hace ${Math.round(s / 60)} min`;
}
setInterval(tickLive, 1000);
document.addEventListener('click', (e) => { if (e.target.closest && e.target.closest('.bell') && S.me) openSupport(); });
function fabSync() {
  let f = $('#fab');
  if (!f) {
    f = document.createElement('button'); f.id = 'fab'; f.className = 'fab hide';
    f.innerHTML = `${svg('bubble')}<span>Soporte Cruise</span><i></i>`;
    f.setAttribute('aria-label', 'Soporte Cruise');
    f.addEventListener('click', () => openSupport());
    document.body.appendChild(f);
  }
  const show = !!S.me && !$('#app').classList.contains('hide') && !(S.cur && S.cur.name === 'mensajes');
  f.classList.toggle('hide', !show);
  f.classList.toggle('unread', S.supUnread);
}

/* ───────────────────────── router ───────────────────────── */
const PAGES = {};
function go(page, arg) { const h = '#/' + page + (arg != null ? '/' + arg : ''); if (location.hash === h) route(); else location.hash = h; }
function parseHash() { const h = location.hash.replace(/^#\/?/, ''); const [p, a] = h.split('/'); return { page: p || 'inicio', arg: a }; }
function teardownPage() {
  const P = S.cur; if (!P) return;
  P.dead = true;
  P.offs.forEach((f) => { try { f(); } catch (_) {} });
  P.offs = [];
}
function route() {
  if (!S.me) return;
  const { page, arg } = parseHash();
  const fn = PAGES[page];
  if (!fn || (page === 'actividad' && !isAdmin())) { location.replace('#/inicio'); return; }
  teardownPage(); closeAllOv();
  const P = { name: page, arg, offs: [], dead: false, onData: null };
  P.poll = (f, ms, imm) => { const p = poll(f, ms, imm); P.offs.push(p.stop); return p; };
  P.on = (f) => { P.offs.push(f); };
  S.cur = P;
  renderSide(); fabSync();
  window.scrollTo(0, 0);
  fn(P, arg);
  tickLive(); sideBadges();
}
window.addEventListener('hashchange', () => {
  if (/^#setup=/.test(location.hash)) { stopAll(); showSetup(decodeURIComponent(location.hash.slice(7))); return; }
  if (S.me) route();
});

/* ───────────── data: lists, what changed between polls ───────────── */
function cacheTrip(t) { if (t && t.id != null) S.byId.set(t.id, Object.assign(S.byId.get(t.id) || {}, t)); }
const tripWhen = (t) => t.scheduled_at || t.created_at;
async function loadList(scope) {
  const j = await api('GET', `/agency/trips?scope=${scope}`);
  const trips = (j && j.trips) || [];
  const prev = S.lists[scope];
  S.lists[scope] = { trips, at: Date.now() };
  observe(trips, scope);
  if (scope === 'active' && prev) {
    // A ride that left "en curso" ended or was cancelled: learn how, once.
    const now = new Set(trips.map((t) => t.id));
    const gone = prev.trips.filter((t) => !now.has(t.id)).slice(0, 5);
    for (const t of gone) {
      const k = S.known.get(t.id);
      if (k && (k.phase === 'done' || k.phase === 'cancel')) continue;
      api('GET', `/agency/trips/${t.id}`).then((d) => { S.details.set(d.id, d); observe([d], 'detail'); dataChanged(); }).catch(() => {});
    }
  }
  return trips;
}
async function refreshGlobalLists() {
  await Promise.all([loadList('active'), loadList('upcoming')]);
  dataChanged();
}
function dataChanged() {
  sideBadges();
  const P = S.cur; if (P && !P.dead && P.onData) P.onData();
}
function pushFeed(html) {
  S.feed.unshift({ at: Date.now(), html });
  S.feed = S.feed.slice(0, 30);
  store.set(feedKey(), S.feed);
  const f = $('#feed');
  if (f) { if (f.querySelector('.empty')) f.innerHTML = ''; f.insertAdjacentHTML('afterbegin', feedRow(S.feed[0])); while (f.children.length > 9) f.lastChild.remove(); }
}
const feedRow = (e) => `<div class="ev"><time>${esc(clock(new Date(e.at)))}</time><div>${e.html}</div></div>`;
function observe(trips, scope) {
  const base = !S.seenScopes.has(scope);
  S.seenScopes.add(scope);
  for (const t of trips) {
    cacheTrip(t);
    const prev = S.known.get(t.id);
    const drv = t.driver && t.driver.name ? t.driver.name : null;
    S.known.set(t.id, { phase: t.phase, drv });
    if (!prev) {
      if (base || (scope !== 'active' && scope !== 'upcoming')) continue;
      pushFeed(`<b>${esc(t.booked_by || agencyName())}</b> reservó #${esc(t.id)} para ${esc(t.passenger && t.passenger.name)} · ${esc(whenText(tripWhen(t)))}`);
      continue;
    }
    const pax = esc((t.passenger && t.passenger.name) || 'tu pasajero'), id = esc(t.id), d = esc(drv || 'El conductor');
    if (prev.phase !== t.phase) {
      const ev = {
        assigned: [`<b>${d}</b> aceptó el viaje #${id}`, 'Conductor asignado'],
        enroute: [`<b>${d}</b> va en camino por ${pax} (#${id})`, 'En camino'],
        arrived: [`<b>${d}</b> llegó por ${pax} (#${id})`, 'Llegó el conductor'],
        intrip: [`${pax} (#${id}) ya va en camino al destino`, 'En viaje'],
        done: [`Viaje #${id} terminado · ${esc(fmt(t.price_cents))} a la cuenta de la agencia`, 'Viaje terminado'],
        cancel: [`#${id} cancelado`, 'Viaje cancelado'],
        search: [`Buscando conductor para #${id}`, 'Buscando conductor'],
        sched: [`#${id} quedó reservado`, 'Reserva'],
      }[t.phase];
      if (ev) {
        pushFeed(ev[0]);
        toast(ev[1], `#${t.id} · ${(t.passenger && t.passenger.name) || ''}${drv && t.phase !== 'done' && t.phase !== 'cancel' ? ' · ' + drv : ''}`, t.phase === 'cancel');
      }
    } else if (drv && drv !== prev.drv) {
      pushFeed(`<b>${d}</b> tomó la reserva #${id}`);
      toast('Conductor asignado', `#${t.id} · ${drv} · ${whenText(tripWhen(t))}`);
    }
  }
}

/* ───────────── support (one chat with Cruise) ───────────── */
async function loadSupport() {
  const j = await api('GET', '/agency/support');
  S.sup = { chat_id: j.chat_id, closed: !!j.closed, messages: (j.messages || []).map(normMsg) };
  const cruiseAt = S.sup.messages.filter((m) => m.from === 'cruise').reduce((a, m) => Math.max(a, m.ms), 0);
  if (!S.supSeenInit) {
    S.supSeenInit = true;
    if (!S.supSeen) { S.supSeen = cruiseAt; store.lset(seenKey(), S.supSeen); }
  }
  if (supportVisible()) markSupportSeen();
  else if (cruiseAt > S.supSeen) {
    if (!S.supUnread) toast('Mensaje de Cruise', 'Soporte te escribió');
    S.supUnread = true;
  }
  sideBadges();
  refreshSupportViews();
}
function normMsg(m) {
  const o = { id: m.id, from: m.from === 'agency' ? 'agency' : 'cruise', name: m.name || '', text: m.text || '', at: m.at, ms: (toDate(m.at) || new Date(0)).getTime() };
  if (o.from === 'agency') { if (o.person) { o.name = o.person; } else { const x = /^\[([^\]]{1,80})\]\s?([\s\S]*)$/.exec(o.text); if (x) { o.name = x[1]; o.text = x[2]; } } }
  return o;
}
const supportVisible = () => document.visibilityState === 'visible' && !!(document.querySelector('[data-sup]'));
function markSupportSeen() {
  const last = S.sup ? S.sup.messages.filter((m) => m.from === 'cruise').reduce((a, m) => Math.max(a, m.ms), 0) : 0;
  if (last > S.supSeen) { S.supSeen = last; store.lset(seenKey(), last); }
  if (S.supUnread) { S.supUnread = false; sideBadges(); }
}
const supInterval = () => (document.querySelector('[data-sup]') ? 5000 : 20000);
function startGlobal() {
  S.globals.push(poll(refreshGlobalLists, 6000));
  S.supPoll = poll(loadSupport, supInterval);
  S.globals.push(S.supPoll);
}
const bubble = (m) => {
  const t = m.pending ? 'Enviando…' : (isToday(m.at) ? clock(m.at) : stamp(m.at));
  return `<div class="bub ${m.from}${m.pending ? ' pending' : ''}"><div class="bw">${m.from === 'agency' ? '' : `<b>${esc(m.name || 'Cruise')}</b>`}${esc(m.text)}<time>${m.from === 'agency' ? esc(m.name) + ' · ' : ''}${esc(t)}</time></div></div>`;
};
const QUICK = [['Un viaje', 'Tengo una pregunta sobre el viaje #'], ['Una factura', 'Tengo una pregunta sobre la factura de '],
  ['Cambiar una reserva', 'Quiero cambiar la reserva #'], ['Otra cosa', '']];
function mountSupport(root, prefill) {
  root._prefill = prefill || '';
  root._sig = ''; root._closed = null;
  refreshSupportView(root);
  if (S.supPoll) S.supPoll.run();
}
function refreshSupportViews() { $$('[data-sup]').forEach(refreshSupportView); }
function refreshSupportView(root) {
  const s = S.sup;
  const msgsEl = root.querySelector('[data-msgs]'), bar = root.querySelector('[data-bar]'), chips = root.querySelector('[data-chips]'), cc = root.querySelector('[data-closechat]');
  if (!s) { msgsEl.innerHTML = '<div class="skel"></div><div class="skel"></div>'; bar.innerHTML = ''; return; }
  const sig = `${s.chat_id}|${s.closed}|` + s.messages.map((m) => m.id + (m.pending ? 'p' : '')).join(',');
  if (sig !== root._sig) {
    const near = msgsEl.scrollHeight - msgsEl.scrollTop - msgsEl.clientHeight < 80 || !root._sig;
    root._sig = sig;
    let h = s.messages.map(bubble).join('');
    if (!s.messages.length) h = '<div class="sysm">Escríbele a Cruise cuando quieras: responde una persona del equipo.</div>';
    if (s.closed) h += '<div class="sysm">Este chat se cerró.</div>';
    msgsEl.innerHTML = h;
    if (near) msgsEl.scrollTop = msgsEl.scrollHeight;
  }
  if (cc) cc.classList.toggle('hide', !!s.closed || !s.chat_id);
  if (root._closed !== s.closed) {
    root._closed = s.closed;
    if (chips) chips.classList.toggle('hide', !!s.closed);
    if (s.closed) {
      bar.innerHTML = '<div class="cin closed"><span class="muted">Este chat está cerrado.</span><button class="btn sm" data-new>Nuevo chat con Cruise</button></div>';
      bar.querySelector('[data-new]').addEventListener('click', async (e) => {
        e.target.disabled = true;
        try { await api('POST', '/agency/support/new'); await loadSupport(); }
        catch (ex) { e.target.disabled = false; supErr(root, ex.detail); }
      });
    } else {
      const keep = root._draft != null ? root._draft : root._prefill;
      bar.innerHTML = '<div class="cin"><input data-in placeholder="Escribe tu mensaje…" autocomplete="off" maxlength="2000"><button class="btn sm" data-send>Enviar</button></div>';
      const inp = bar.querySelector('[data-in]');
      inp.value = keep || '';
      inp.addEventListener('input', () => { root._draft = inp.value; });
      const send = () => sendSupport(root, inp);
      bar.querySelector('[data-send]').addEventListener('click', send);
      inp.addEventListener('keydown', (e) => { if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); send(); } });
      if (root._prefill) setTimeout(() => { if (inp.isConnected) { inp.focus(); inp.setSelectionRange(inp.value.length, inp.value.length); } }, 320);
    }
  }
}
function supErr(root, t) { const e = root.querySelector('[data-err]'); if (e) e.innerHTML = t ? `<div class="err">${esc(t)}</div>` : ''; }
async function sendSupport(root, inp) {
  const text = inp.value.trim();
  if (!text || !S.sup) return;
  supErr(root, '');
  const tmp = { id: 'tmp' + Date.now(), from: 'agency', name: (S.user && S.user.name) || '', text, at: null, ms: Date.now(), pending: true };
  S.sup.messages.push(tmp); inp.value = ''; root._draft = ''; root._prefill = '';
  refreshSupportViews();
  try {
    await api('POST', '/agency/support', { text });
    await loadSupport();
  } catch (e) {
    S.sup.messages = S.sup.messages.filter((m) => m !== tmp);
    refreshSupportViews();
    if (!inp.value) { inp.value = text; root._draft = text; }
    supErr(root, e.detail);
  }
}
async function closeSupportChat(root) {
  try { await api('POST', '/agency/support/close'); await loadSupport(); toast('Chat cerrado', 'Cruise sigue viéndolo en su panel'); }
  catch (e) { supErr(root, e.detail); }
}
function supportParts(kind) {
  const chips = `<div class="sdq" data-chips>${QUICK.map(([l]) => `<button data-q="${esc(l)}">${esc(l)}</button>`).join('')}</div>`;
  const tail = '<div class="msgs" data-msgs></div><div class="cerr" data-err></div><div data-bar></div>';
  return kind === 'drawer' ? `${chips}<div class="sdtop"><button data-closechat class="hide">Cerrar chat</button></div>${tail}` : `${chips}${tail}`;
}
function bindSupportRoot(root) {
  $$('[data-q]', root).forEach((b) => b.addEventListener('click', () => {
    const q = QUICK.find(([l]) => l === b.dataset.q); const inp = root.querySelector('[data-in]');
    if (inp && q) { inp.value = q[1]; root._draft = q[1]; inp.focus(); }
  }));
  const cc = root.querySelector('[data-closechat]');
  if (cc) cc.addEventListener('click', () => closeSupportChat(root));
}
function openSupport(prefill) {
  if (!S.me) return;
  const open = $('.ov [data-sup]');
  if (open) {
    if (prefill) { const inp = open.querySelector('[data-in]'); if (inp) { inp.value = prefill; open._draft = prefill; inp.focus(); } }
    return;
  }
  if (S.cur && S.cur.name === 'mensajes') {
    const inp = $('[data-sup] [data-in]'); if (inp && prefill) { inp.value = prefill; inp.focus(); }
    return;
  }
  const o = overlay(`<div class="sd" data-sup><div class="sdh"><div class="lgm"><img src="${MARK}" alt="Cruise"></div><div><b>Soporte Cruise</b><span><em>●</em> En línea · responde una persona del equipo de Cruise</span></div><button class="x" data-close aria-label="Cerrar">✕</button></div>
    ${supportParts('drawer')}
    <div class="foot">Esta conversación también está en Mensajes, y el equipo de Cruise la ve en su panel.</div></div>`, 'right', () => fabSync());
  const root = $('[data-sup]', o);
  bindSupportRoot(root);
  mountSupport(root, prefill);
  markSupportSeen();
  $('#fab').classList.add('hide');
}

/* ───────────────────────── Mapbox ───────────────────────── */
const EMPTY = { type: 'FeatureCollection', features: [] };
const CITIES = { miami: [-80.1918, 25.7617], 'miami beach': [-80.13, 25.7907], 'fort lauderdale': [-80.1373, 26.1224],
  'hallandale beach': [-80.1484, 25.9812], hallandale: [-80.1484, 25.9812], aventura: [-80.1392, 25.9565], 'coral gables': [-80.2684, 25.7215],
  doral: [-80.3553, 25.8195], hollywood: [-80.1495, 26.0112], 'boca raton': [-80.0831, 26.3683], 'west palm beach': [-80.0534, 26.7153],
  orlando: [-81.3792, 28.5383], tampa: [-82.4572, 27.9506], jacksonville: [-81.6557, 30.3322], naples: [-81.7948, 26.142],
  birmingham: [-86.8025, 33.5186], hoover: [-86.8114, 33.4054], huntsville: [-86.5861, 34.7304], montgomery: [-86.2999, 32.3668], mobile: [-88.0399, 30.6954] };
const cityCenter = () => CITIES[String((S.agency && S.agency.city) || '').toLowerCase().split(',')[0].trim()] || CITIES.miami;
let mbPromise = null;
function loadMapbox() {
  if (!S.token) return Promise.reject(new Error('no map token'));
  if (window.mapboxgl) return Promise.resolve(window.mapboxgl);
  if (mbPromise) return mbPromise;
  mbPromise = new Promise((res, rej) => {
    const l = document.createElement('link'); l.rel = 'stylesheet'; l.href = 'https://api.mapbox.com/mapbox-gl-js/v3.3.0/mapbox-gl.css';
    document.head.appendChild(l);
    const s = document.createElement('script'); s.src = 'https://api.mapbox.com/mapbox-gl-js/v3.3.0/mapbox-gl.js';
    s.onload = () => (window.mapboxgl ? res(window.mapboxgl) : rej(new Error('mapbox')));
    s.onerror = () => { mbPromise = null; rej(new Error('mapbox')); };
    document.head.appendChild(s);
  });
  return mbPromise;
}
/* geometry (same as the share page) */
const R = 6371000, RAD = Math.PI / 180;
function dist(a, b) { const dLat = (b[1] - a[1]) * RAD, dLng = (b[0] - a[0]) * RAD; const h = Math.sin(dLat / 2) ** 2 + Math.cos(a[1] * RAD) * Math.cos(b[1] * RAD) * Math.sin(dLng / 2) ** 2; return 2 * R * Math.asin(Math.min(1, Math.sqrt(h))); }
function bearing(a, b) { const y = Math.sin((b[0] - a[0]) * RAD) * Math.cos(b[1] * RAD); const x = Math.cos(a[1] * RAD) * Math.sin(b[1] * RAD) - Math.sin(a[1] * RAD) * Math.cos(b[1] * RAD) * Math.cos((b[0] - a[0]) * RAD); return (Math.atan2(y, x) / RAD + 360) % 360; }
const toXY = (p, ref) => [(p[0] - ref[0]) * RAD * R * Math.cos(ref[1] * RAD), (p[1] - ref[1]) * RAD * R];
function makeRoute(coords) { const cum = [0]; for (let i = 1; i < coords.length; i++) cum.push(cum[i - 1] + dist(coords[i - 1], coords[i])); return { coords, cum, total: cum[cum.length - 1] || 0 }; }
function pointAt(r, s) { s = Math.max(0, Math.min(r.total, s)); let i = 1; while (i < r.cum.length - 1 && r.cum[i] < s) i++; const seg = r.cum[i] - r.cum[i - 1] || 1, t = (s - r.cum[i - 1]) / seg, a = r.coords[i - 1], b = r.coords[i]; return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]; }
function project(r, p) { let best = { s: 0, off: Infinity }; const c = r.coords; for (let i = 1; i < c.length; i++) { const a = toXY(c[i - 1], p), b = toXY(c[i], p), dx = b[0] - a[0], dy = b[1] - a[1], L2 = dx * dx + dy * dy; const t = L2 ? Math.max(0, Math.min(1, -(a[0] * dx + a[1] * dy) / L2)) : 0; const off = Math.hypot(a[0] + dx * t, a[1] + dy * t); if (off < best.off) best = { s: r.cum[i - 1] + (r.cum[i] - r.cum[i - 1]) * t, off }; } return best; }
function sliceFrom(r, s) { const out = [pointAt(r, s)]; for (let i = 0; i < r.coords.length; i++) if (r.cum[i] > s) out.push(r.coords[i]); return out.length > 1 ? out : [out[0], out[0]]; }
const turn = (from, to, k) => { if (from == null) return to; const d = ((to - from + 540) % 360) - 180; return (from + d * k + 360) % 360; };
const validLL = (p) => Array.isArray(p) && isFinite(p[0]) && isFinite(p[1]) && !(p[0] === 0 && p[1] === 0);
const llOf = (o) => (o && o.lat != null && o.lng != null ? [+o.lng, +o.lat] : null);
function sample(coords, n) { if (!coords || !coords.length) return []; const st = Math.max(1, Math.floor(coords.length / (n || 30))); return coords.filter((_, i) => i % st === 0).concat([coords[coords.length - 1]]); }
function arrowImage() {
  const k = 2, n = 34 * k, c = document.createElement('canvas'); c.width = c.height = n;
  const g = c.getContext('2d'); g.scale(k, k);
  g.fillStyle = 'rgba(232,197,71,.18)'; g.beginPath(); g.arc(17, 17, 16, 0, Math.PI * 2); g.fill();
  g.beginPath(); g.moveTo(17, 5); g.lineTo(26, 27); g.lineTo(17, 22); g.lineTo(8, 27); g.closePath();
  g.lineJoin = 'round'; g.lineWidth = 2; g.strokeStyle = '#0A1430'; g.fillStyle = '#E8C547'; g.fill(); g.stroke();
  return { image: g.getImageData(0, 0, n, n), pixelRatio: k };
}
const dirCache = new Map();
function planRoute(points) {
  if (!S.token || points.length < 2 || !points.every(validLL)) return Promise.resolve(null);
  const key = points.map((p) => `${(+p[0]).toFixed(5)},${(+p[1]).toFixed(5)}`).join(';');
  if (dirCache.has(key)) return dirCache.get(key);
  const pr = fetch(`https://api.mapbox.com/directions/v5/mapbox/driving/${key}?geometries=geojson&overview=full&access_token=${encodeURIComponent(S.token)}`)
    .then((r) => (r.ok ? r.json() : null)).then((j) => (j && j.routes && j.routes[0] ? j.routes[0].geometry.coordinates : null)).catch(() => null);
  dirCache.set(key, pr);
  return pr;
}

/* One map on screen. o: {interactive, coop, padding(): {top,bottom,left,right}, compact, onCarClick} */
function MapView(host, o) {
  o = o || {};
  const V = { map: null, ready: false, dead: false, follow: true, cars: new Map(), pins: new Map(), labels: new Map(), plan: [], lastPts: null, raf: 0, lastLine: 0, fitted: false };
  const box = document.createElement('div'); box.className = 'mbx'; host.prepend(box);
  const ph = () => { box.innerHTML = '<div class="mapph"></div>'; };
  ph();
  let rc = null;
  if (o.interactive !== false) {
    rc = document.createElement('button'); rc.className = 'recenter hide'; rc.setAttribute('aria-label', 'Recentrar'); rc.title = 'Recentrar';
    rc.innerHTML = NIC.target; host.appendChild(rc);
    rc.addEventListener('click', () => { V.follow = true; rc.classList.add('hide'); V.fit(V.lastPts, true); });
  }
  const userMoved = (e) => { if (e && e.originalEvent && rc) { V.follow = false; rc.classList.remove('hide'); } };
  V.destroy = () => {
    V.dead = true; cancelAnimationFrame(V.raf);
    V.pins.forEach((m) => m.remove()); V.labels.forEach((m) => m.mk.remove());
    if (V.ro) V.ro.disconnect();
    if (V.map) { try { V.map.remove(); } catch (_) {} }
  };
  if (!S.token) return Object.assign(V, api_(V));
  loadMapbox().then((gl) => {
    if (V.dead) return;
    if (gl.supported && !gl.supported()) return;
    gl.accessToken = S.token;
    box.innerHTML = '';
    let map;
    try {
      map = new gl.Map({ container: box, style: 'mapbox://styles/mapbox/dark-v11', center: cityCenter(), zoom: 10.5,
        attributionControl: false, pitchWithRotate: false, dragRotate: false, touchPitch: false,
        interactive: o.interactive !== false, cooperativeGestures: !!o.coop, logoPosition: o.logoPos || 'bottom-left',
        locale: { 'ScrollZoomBlocker.CtrlMessage': 'Usa ctrl + rueda para acercar el mapa', 'ScrollZoomBlocker.CmdMessage': 'Usa ⌘ + rueda para acercar el mapa', 'TouchPanBlocker.Message': 'Usa dos dedos para mover el mapa' } });
    } catch (_) { ph(); return; }
    V.map = map;
    map.addControl(new gl.AttributionControl({ compact: true }), o.attribPos || 'bottom-right');
    if (map.touchZoomRotate) map.touchZoomRotate.disableRotation();
    map.on('error', () => {});
    map.on('load', () => {
      if (V.dead) return;
      try {   // the app's navy, not mapbox grey (same lines as the share page)
        map.setPaintProperty('land', 'background-color', '#0A1430');
        map.setPaintProperty('water', 'fill-color', '#06102A');
      } catch (_) {}
      const before = map.getLayer('road-label-simple') ? 'road-label-simple' : undefined;
      map.addSource('routes', { type: 'geojson', lineMetrics: true, data: EMPTY });
      map.addLayer({ id: 'route-casing', type: 'line', source: 'routes', layout: { 'line-cap': 'round', 'line-join': 'round' },
        paint: { 'line-color': '#05070F', 'line-width': 9, 'line-opacity': 0.7 } }, before);
      map.addLayer({ id: 'route', type: 'line', source: 'routes', layout: { 'line-cap': 'round', 'line-join': 'round' },
        paint: { 'line-width': 5.5, 'line-gradient': ['interpolate', ['linear'], ['line-progress'], 0, '#E8C547', 1, '#FFFFFF'] } }, before);
      /* the cars are drawn only once their three pictures are in the map (no "image missing") */
      V.imgs = 0;
      ['economy', 'sedan', 'suv'].forEach((k) => map.loadImage(`/static/cars/${k}.png`, (err, img) => {
        if (V.dead) return;
        if (!map.hasImage('car-' + k)) {
          if (!err && img) map.addImage('car-' + k, img, { pixelRatio: 2 });
          else { const a = arrowImage(); map.addImage('car-' + k, a.image, { pixelRatio: a.pixelRatio }); }
        }
        if (++V.imgs === 3) V.draw(performance.now(), true);
      }));
      map.addSource('cars', { type: 'geojson', data: EMPTY });
      map.addLayer({ id: 'cars', type: 'symbol', source: 'cars', layout: {
        'icon-image': ['concat', 'car-', ['get', 'k']], 'icon-rotate': ['get', 'b'],
        'icon-rotation-alignment': 'map', 'icon-pitch-alignment': 'map', 'icon-allow-overlap': true, 'icon-ignore-placement': true } });
      if (o.onCarClick) {
        map.on('click', 'cars', (e) => { const f = e.features && e.features[0]; if (f) o.onCarClick(f.properties.id); });
        map.on('mouseenter', 'cars', () => { map.getCanvas().style.cursor = 'pointer'; });
        map.on('mouseleave', 'cars', () => { map.getCanvas().style.cursor = ''; });
      }
      V.ready = true;
      /* whatever the page asked for before Mapbox was there, now for real */
      if (V._pinsArg) V.setPins(V._pinsArg);
      if (V._carsArg) V.setCars(V._carsArg);
      V.pins.forEach((m) => m.addTo(map)); V.labels.forEach((l) => l.mk.addTo(map));
      V.draw(performance.now(), true);
      V.fit(V.lastPts, true);
    });
    map.on('dragstart', userMoved); map.on('zoomstart', userMoved);
    V.ro = new ResizeObserver(() => { try { map.resize(); } catch (_) {} });
    V.ro.observe(host);
  }).catch(() => { if (!V.dead) ph(); });
  return Object.assign(V, api_(V));

  function api_(V) {
    const gl = () => window.mapboxgl;
    return {
      setPins(list) {
        V._pinsArg = list;
        const seen = new Set();
        for (const p of list) {
          if (!validLL(p.ll)) continue;
          seen.add(p.key);
          let m = V.pins.get(p.key);
          if (m && m._cls !== p.cls) { m.remove(); V.pins.delete(p.key); m = null; }
          if (!m) {
            if (!gl()) continue;
            const el = document.createElement('div'); el.className = 'pin ' + (p.cls || '');
            m = new (gl().Marker)({ element: el }).setLngLat(p.ll); m._cls = p.cls;
            V.pins.set(p.key, m); if (V.map && V.ready) m.addTo(V.map);
          } else m.setLngLat(p.ll);
        }
        for (const [k, m] of V.pins) if (!seen.has(k)) { m.remove(); V.pins.delete(k); }
      },
      /* {key, lng, lat, heading, k, route, label, onClick} — the car glides to each new fix */
      setCars(list) {
        V._carsArg = list;
        const seen = new Set(), now = performance.now();
        for (const c of list) {
          const to = [+c.lng, +c.lat]; if (!validLL(to)) continue;
          seen.add(String(c.key));
          let s = V.cars.get(String(c.key));
          if (!s) { s = { cur: to.slice(), from: to.slice(), to, t0: now, dur: 0, b: typeof c.heading === 'number' ? c.heading : null }; V.cars.set(String(c.key), s); }
          else { const d = dist(s.cur, to); s.from = s.cur.slice(); s.to = to; s.t0 = now; s.dur = d > 1500 || d < 0.5 ? 0 : 3600; }
          s.k = c.k || 'sedan'; s.heading = typeof c.heading === 'number' ? c.heading : null;
          s.route = c.route && c.route.length > 1 && c.route.every(validLL) ? makeRoute(c.route) : null;
          if (c.label != null && gl()) {
            let l = V.labels.get(String(c.key));
            if (!l) {
              const el = document.createElement('div'); el.className = 'clabel';
              if (c.onClick) el.addEventListener('click', c.onClick);
              l = { el, mk: new (gl().Marker)({ element: el, anchor: 'left', offset: [20, -18] }).setLngLat(s.cur) };
              V.labels.set(String(c.key), l); if (V.map && V.ready) l.mk.addTo(V.map);
            }
            if (l.el.textContent !== c.label) l.el.textContent = c.label;
          }
          else if (c.label == null && V.labels.has(String(c.key))) { V.labels.get(String(c.key)).mk.remove(); V.labels.delete(String(c.key)); }
        }
        for (const [k] of V.cars) if (!seen.has(k)) V.cars.delete(k);
        for (const [k, l] of V.labels) if (!seen.has(k)) { l.mk.remove(); V.labels.delete(k); }
        V.kick();
      },
      width() { return box.clientWidth || 0; },
      setPlan(lines) { V.plan = (lines || []).filter((l) => l && l.length > 1); V.draw(performance.now(), true); },
      kick() { if (!V.raf && !V.dead) V.raf = requestAnimationFrame(V.frame); },
      frame(now) {
        V.raf = 0;
        if (V.dead) return;
        const moving = V.draw(now, false);
        if (moving) V.raf = requestAnimationFrame(V.frame);
      },
      draw(now, forceLine) {
        let moving = false;
        for (const [key, s] of V.cars) {
          const t = s.dur ? Math.min(1, (now - s.t0) / s.dur) : 1;
          s.cur = [s.from[0] + (s.to[0] - s.from[0]) * t, s.from[1] + (s.to[1] - s.from[1]) * t];
          if (t < 1) moving = true;
          let want = null;
          if (s.route) { const pr = project(s.route, s.cur); if (pr.off < 40) { const a = pointAt(s.route, Math.max(0, pr.s - 4)), b = pointAt(s.route, Math.min(s.route.total, pr.s + 12)); if (dist(a, b) > 1) want = bearing(a, b); s.ps = pr.s; } else s.ps = null; }
          if (want == null && s.heading != null) want = s.heading;
          if (want == null && dist(s.from, s.to) > 3) want = bearing(s.from, s.to);
          if (want != null) { const nb = turn(s.b, want, 0.12); if (s.b == null || Math.abs(((nb - s.b + 540) % 360) - 180) > 0.2) moving = true; s.b = nb; }
          const l = V.labels.get(key);
          if (l) l.mk.setLngLat(s.cur);
        }
        if (!V.map || !V.ready) return moving;
        const src = V.imgs === 3 && V.map.getSource('cars');
        if (src) src.setData({ type: 'FeatureCollection', features: [...V.cars.entries()].map(([k, s]) => ({ type: 'Feature', properties: { id: k, b: s.b || 0, k: s.k }, geometry: { type: 'Point', coordinates: s.cur } })) });
        if (forceLine || now - V.lastLine > 250) {
          V.lastLine = now;
          const lines = V.plan.slice();
          for (const s of V.cars.values()) if (s.route) lines.push(s.ps != null ? sliceFrom(s.route, s.ps) : s.route.coords);
          const rs = V.map.getSource('routes');
          if (rs) rs.setData({ type: 'FeatureCollection', features: lines.map((c) => ({ type: 'Feature', properties: {}, geometry: { type: 'LineString', coordinates: c } })) });
        }
        return moving;
      },
      /* frame these points; without force, only when the picture would really change (no twitching) */
      fit(pts, force) {
        V.lastPts = pts;
        if (!V.map || !V.ready || (!V.follow && !force)) return;
        pts = (pts || []).filter(validLL);
        const map = V.map, w = box.clientWidth, h = box.clientHeight;
        if (!w || !h) return;
        if (!pts.length) { if (force || !V.fitted) map.jumpTo({ center: cityCenter(), zoom: 10.6 }); V.fitted = true; return; }
        let pad = Object.assign({ top: 70, bottom: 56, left: 56, right: 56 }, o.padding ? o.padding() : {});
        const sx = Math.min(1, (w - 60) / Math.max(1, pad.left + pad.right)), sy = Math.min(1, (h - 60) / Math.max(1, pad.top + pad.bottom));
        pad = { top: pad.top * sy, bottom: pad.bottom * sy, left: pad.left * sx, right: pad.right * sx };
        const b = new (gl().LngLatBounds)(pts[0], pts[0]); pts.forEach((p) => b.extend(p));
        const opts = { padding: pad, maxZoom: 16.2 };
        if (!force && V.fitted) {
          const cam = map.cameraForBounds(b, opts);
          if (cam) {
            const c = map.project(cam.center), m = map.project(map.getCenter());
            const inView = pts.every((q) => { const s = map.project(q); return s.x > pad.left * 0.5 && s.x < w - pad.right * 0.5 && s.y > pad.top * 0.6 && s.y < h - pad.bottom * 0.5; });
            if (inView && Math.hypot(c.x - m.x, c.y - m.y) < w * 0.15 && Math.abs(cam.zoom - map.getZoom()) < 0.6) return;
          }
        }
        map.fitBounds(b, Object.assign({}, opts, { duration: V.fitted && !force ? 1200 : 0 }));
        V.fitted = true;
      },
    };
  }
}

/* a still picture of a route (receipts print well with an image) */
function encodePolyline(pts) {
  let out = '', pl = 0, pn = 0;
  const enc = (v) => { v = v < 0 ? ~(v << 1) : (v << 1); let s = ''; while (v >= 0x20) { s += String.fromCharCode((0x20 | (v & 0x1f)) + 63); v >>= 5; } return s + String.fromCharCode(v + 63); };
  for (const [lng, lat] of pts) { const la = Math.round(lat * 1e5), ln = Math.round(lng * 1e5); out += enc(la - pl) + enc(ln - pn); pl = la; pn = ln; }
  return out;
}
function staticMapUrl(coords, a, b, w, h) {
  const pts = sample(coords && coords.length > 1 ? coords : [a, b], 110);
  const ov = [`path-5+E8C547-0.95(${encodeURIComponent(encodePolyline(pts))})`,
    `pin-s+E8C547(${a[0].toFixed(5)},${a[1].toFixed(5)})`, `pin-s+ffffff(${b[0].toFixed(5)},${b[1].toFixed(5)})`].join(',');
  return `https://api.mapbox.com/styles/v1/mapbox/dark-v11/static/${ov}/auto/${w}x${h}@2x?padding=46&access_token=${encodeURIComponent(S.token)}`;
}

/* ───────────────────────── pages ───────────────────────── */
const main = () => $('#main');
const alive = (P) => P && !P.dead && S.cur === P;
const rowWhen = (t) => whenText(tripWhen(t));
function tripRow(t) {
  return `<div class="row" data-id="${esc(t.id)}"><div>${chip(t.phase)}</div><div><b>${esc((t.passenger && t.passenger.name) || 'Pasajero')} · #${esc(t.id)}</b><div class="rt">${esc(short(t.pickup && t.pickup.address))} → ${esc(short(t.dropoff && t.dropoff.address))}</div></div><div class="tm"><b>${esc(rowWhen(t))}</b><div>${esc(t.driver ? t.driver.name : '—')}</div></div></div>`;
}
function bindRows(root) { $$('[data-id]', root).forEach((r) => r.addEventListener('click', () => go('viaje', r.dataset.id))); }
const skelRows = (n) => Array.from({ length: n }, () => '<div class="skel"></div>').join('');
function bump(el, v) { if (!el) return; v = String(v); if (el.textContent === v) return; const had = el.textContent !== '—'; el.textContent = v; if (had) { el.classList.add('bump'); setTimeout(() => el.classList.remove('bump'), 900); } }
function fleetLabel(d) {
  const e = d.eta_min;
  const t = { assigned: 'Asignado', enroute: e ? `Llega en ${minTxt(e)}` : 'En camino', arrived: 'Esperando', intrip: e ? `Destino en ${minTxt(e)}` : 'En viaje' }[d.phase] || '';
  return `#${d.trip_id}${t ? ' · ' + t : ''}`;
}
function fleetUpdate(V, drivers) {
  const pins = [], cars = [], pts = [];
  const wide = V.width() >= 600;   // a narrow map has no room for the "#1049 · 7 min" tags (the list says it)
  for (const d of drivers) {
    const car = [+d.lng, +d.lat], tg = llOf(d.target);
    const toPickup = d.phase !== 'intrip';
    if (tg) { pins.push({ key: 't' + d.trip_id, ll: tg, cls: toPickup ? 'dot' : 'white' }); pts.push(tg); }
    cars.push({ key: d.trip_id, lng: d.lng, lat: d.lat, heading: d.heading, k: carKind(d.tier || (S.byId.get(d.trip_id) || {}).tier),
      route: d.route, label: wide ? fleetLabel(d) : null, onClick: () => go('viaje', d.trip_id) });
    if (validLL(car)) pts.push(car);
    if (d.route) pts.push(...sample(d.route, 12));
  }
  V.setPins(pins); V.setCars(cars); V.fit(pts, false);
}

/* Inicio */
PAGES.inicio = (P) => {
  const first = String((S.user && S.user.name) || '').split(' ')[0];
  main().innerHTML = head(`Hola${first ? ', ' + esc(first) : ''}`, `${esc(agencyName())} · solo ves los viajes de tu agencia`) +
    `<div class="kpis"><div class="kpi"><span>Viajes hoy</span><b id="k1">—</b></div><div class="kpi"><span>En curso</span><b id="k2">—</b></div><div class="kpi"><span>Reservas próximas 24 h</span><b id="k3">—</b></div><div class="kpi"><span>Este mes (cuenta de la agencia)</span><b id="k4">—</b></div></div>
    <div class="grid2"><div class="card"><h3>Viajes en curso y próximos <small><button class="btn sm" id="hNew">+ Nuevo viaje</button></small></h3><div id="hlist">${skelRows(4)}</div></div>
    <div class="col"><div class="map sm h260" id="hmap"><div class="mchip"><b id="hmc">En vivo</b><span>Solo los de tu agencia</span></div></div>
    <div class="card"><h3>Actividad en vivo</h3><div class="feed" id="feed"></div></div></div></div>`;
  $('#hNew').addEventListener('click', () => go('nuevo'));
  const f = $('#feed');
  f.innerHTML = S.feed.length ? S.feed.slice(0, 9).map(feedRow).join('') : '<div class="empty">Aquí aparece lo que pasa con tus viajes, en vivo.</div>';
  const hm = $('#hmap');
  const V = MapView(hm, { interactive: false, padding: () => ({ top: 52, bottom: 30, left: 36, right: 130 }) });
  P.on(V.destroy);
  hm.addEventListener('click', () => go('mapa'));
  const draw = () => {
    if (!alive(P)) return;
    const act = (S.lists.active && S.lists.active.trips) || null, up = (S.lists.upcoming && S.lists.upcoming.trips) || null;
    if (act && up) {
      const list = act.concat(up.slice(0, 12));
      const sig = JSON.stringify(list.map((t) => [t.id, t.phase, t.driver && t.driver.name, t.scheduled_at])) + up.length + dayLabel(new Date());
      if (sig !== P._hsig) {
        P._hsig = sig;
        $('#hlist').innerHTML = list.length ? list.map(tripRow).join('') + (up.length > 12 ? `<div class="note l"><a href="#/viajes">Ver las ${up.length} reservas</a></div>` : '')
          : '<div class="empty">Sin viajes en curso ni reservas. <a href="#/nuevo">Reserva el primero</a>.</div>';
        bindRows($('#hlist'));
      }
      const ids = new Set();
      act.forEach((t) => ids.add(t.id));
      up.forEach((t) => { if (isToday(t.scheduled_at)) ids.add(t.id); });
      ((S.lists.done && S.lists.done.trips) || []).forEach((t) => { if (isToday(tripWhen(t))) ids.add(t.id); });
      bump($('#k1'), ids.size); bump($('#k2'), act.length);
      const lim = Date.now() + 864e5;
      bump($('#k3'), up.filter((t) => { const d = toDate(t.scheduled_at); return d && d.getTime() <= lim; }).length);
      $('#hmc').textContent = `${act.length} viaje${act.length === 1 ? '' : 's'} en curso`;
    }
  };
  P.onData = draw; draw();
  P.poll(() => loadList('done').then(draw), 30000);
  P.poll(async () => { const j = await api('GET', '/agency/map'); if (alive(P)) fleetUpdate(V, (j && j.drivers) || []); }, 4000);
  // once per visit: the server notes every time someone opens the billing
  api('GET', '/agency/billing').then((b) => { S.billing = b; if (alive(P)) bump($('#k4'), fmt(b.spent_cents)); }).catch(() => {});
};

/* Viajes */
const TTABS = [['active', 'En curso'], ['upcoming', 'Próximas'], ['done', 'Terminados'], ['cancelled', 'Cancelados'], ['all', 'Todos']];
PAGES.viajes = (P) => {
  S.ttab = S.ttab || 'active';
  main().innerHTML = head('Viajes', `Solo los viajes de ${esc(agencyName())}`) +
    `<div class="tabs" id="ttabs"></div><div class="card"><div id="tbody">${skelRows(5)}</div></div>`;
  const tabs = () => {
    const h = TTABS.map(([k, l]) => { const L = S.lists[k]; return `<button class="${S.ttab === k ? 'on' : ''}" data-t="${k}">${l}${L ? ' · ' + L.trips.length : ''}</button>`; }).join('');
    if (h === P._tabs) return;   // never swap the buttons under a click
    P._tabs = h;
    $('#ttabs').innerHTML = h;
    $$('#ttabs [data-t]').forEach((b) => b.addEventListener('click', () => { if (S.ttab === b.dataset.t) return; S.ttab = b.dataset.t; P._tsig = ''; $('#tbody').innerHTML = skelRows(5); draw(); startPoll(); }));
  };
  const draw = () => {
    if (!alive(P)) return;
    tabs();
    const L = S.lists[S.ttab]; if (!L) return;
    const list = L.trips;
    const sig = S.ttab + JSON.stringify(list.map((t) => [t.id, t.phase, t.driver && t.driver.name, t.scheduled_at, t.price_cents])) + dayLabel(new Date());
    if (sig === P._tsig) return;
    P._tsig = sig;
    $('#tbody').innerHTML = list.length ? `<table class="ttab"><tr><th>#</th><th>Estado</th><th>Pasajero</th><th>Ruta</th><th>Cuándo</th><th>Conductor</th><th class="r">Precio</th></tr>
      ${list.map((t) => `<tr class="click" data-id="${esc(t.id)}"><td class="id">${esc(t.id)}</td><td class="st">${chip(t.phase)}</td><td class="px">${esc((t.passenger && t.passenger.name) || '—')}</td><td class="rt">${esc(short(t.pickup && t.pickup.address))} → ${esc(short(t.dropoff && t.dropoff.address))}</td><td class="wh">${esc(rowWhen(t))}</td><td class="dv">${esc(t.driver ? t.driver.name : '—')}</td><td class="pr r">${esc(fmt(t.price_cents))}</td></tr>`).join('')}</table>`
      : `<div class="empty">${S.ttab === 'active' ? 'Ningún viaje en curso ahora.' : S.ttab === 'upcoming' ? 'No hay reservas próximas.' : 'Nada aquí todavía.'}</div>`;
    bindRows($('#tbody'));
  };
  let tp = null;
  const startPoll = () => {
    if (tp) tp.stop();
    if (S.ttab === 'active' || S.ttab === 'upcoming') { tp = null; if (S.lists[S.ttab]) draw(); return; }
    tp = P.poll(() => loadList(S.ttab).then(draw), 6000);
  };
  P.onData = draw; draw(); startPoll();
};

/* Viaje (detail) */
const STEPS = [['requested', 'Pedido'], ['assigned', 'Asignado'], ['enroute', 'En camino'], ['arrived', 'Llegó'], ['intrip', 'En viaje'], ['done', 'Terminado']];
function stepIndex(d) {
  const t = d.times || {};
  switch (d.phase) {
    case 'search': return 0; case 'sched': return d.driver ? 1 : 0; case 'assigned': return 1; case 'enroute': return 2;
    case 'arrived': return 3; case 'intrip': return 4; case 'done': return 5;
    default: { let i = -1; STEPS.forEach(([k], j) => { if (t[k]) i = j; }); return i; }
  }
}
function mapChipText(d, live) {
  const e = live && live.eta_min;
  const car = d.driver ? [d.driver.car, d.driver.plate].filter(Boolean).join(' · ') : '';
  const seen = live && live.driver && toDate(live.driver.seen_at);
  const stale = seen && Date.now() - seen.getTime() > 120000 ? `Última señal hace ${minTxt((Date.now() - seen.getTime()) / 60000)}` : '';
  switch (d.phase) {
    case 'search': return ['Buscando conductor', 'Cruise está asignando un conductor'];
    case 'sched': return ['Reserva confirmada', d.driver ? `Lo lleva ${d.driver.name}` : 'Un conductor la toma antes de la hora'];
    case 'assigned': return ['Conductor asignado', live && live.driver ? (stale || car) : 'Tu conductor va a salir pronto'];
    case 'enroute': return [e ? `Llega en ${minTxt(e)}` : 'En camino a la recogida', stale || car];
    case 'arrived': return ['Tu pasajero ya puede salir', stale || car];
    case 'intrip': return [e ? `Llega al destino en ${minTxt(e)}` : 'En viaje al destino', stale || car];
    case 'done': return ['Viaje terminado', d.times && d.times.done ? `A las ${clock(d.times.done)}` : ''];
    case 'cancel': return ['Viaje cancelado', ''];
    default: return ['', ''];
  }
}
function endInfo(addr) {
  /* "MIA · Terminal D (North) — American Airlines" / "PortMiami · Terminal E — Carnival Cruise Line" */
  const s = String(addr || ''), i = s.lastIndexOf(' — ');
  if (i < 0) return null;
  const left = s.slice(0, i), who = s.slice(i + 3), dot = left.indexOf(' · ');
  return { place: dot >= 0 ? left.slice(0, dot) : left, term: dot >= 0 ? left.slice(dot + 3) : '', who };
}
const CL_LOGO = { carnival: 'carnival', celebrity: 'celebrity', disney: 'disney', msc: 'msc', norwegian: 'norwegian', princess: 'princess', royal: 'royal_caribbean', virgin: 'virgin' };
function flightCard(d) {
  const code = (String(d.flight || '').match(/^([A-Z0-9]{2})/) || [])[1];
  const pk = endInfo(d.pickup && d.pickup.address), dp = endInfo(d.dropoff && d.dropoff.address);
  const atPickup = !!(pk && !/port/i.test(pk.place) && /^[A-Z]{3}$/.test(pk.place));
  const e = atPickup ? pk : (dp && /^[A-Z]{3}$/.test(dp.place) ? dp : pk || dp);
  return `<div class="flt"><div class="flh">${code ? `<img src="/static/airlines/${esc(code)}.png" alt="" data-fbicon="plane">` : `<i class="nol">${NIC.plane}</i>`}<div><b>${esc(d.flight)}${e && e.who ? ' · ' + esc(e.who) : ''}</b><span>${e ? `${atPickup ? 'Llega a' : 'Sale de'} ${esc(e.place)}${e.term ? ' · ' + esc(e.term) : ''}` : 'Vuelo del pasajero'}</span></div></div>
    <p class="muted xs">${atPickup ? 'El conductor ve el número de vuelo en su app para la recogida.' : 'El conductor ve el número de vuelo en su app.'}</p></div>`;
}
function shipCard(d) {
  const pk = endInfo(d.pickup && d.pickup.address), dp = endInfo(d.dropoff && d.dropoff.address);
  const isPort = (x) => x && !/^[A-Z]{3}$/.test(x.place);
  const atPickup = isPort(pk), e = atPickup ? pk : isPort(dp) ? dp : null;
  const key = e ? Object.keys(CL_LOGO).find((k) => e.who.toLowerCase().includes(k)) : null;
  return `<div class="flt"><div class="flh">${key ? `<img src="/static/cruise_lines/${CL_LOGO[key]}.png" alt="" data-fbicon="ship">` : `<i class="nol">${NIC.ship}</i>`}<div><b>${esc(e ? e.who : 'Crucero')}</b><span>${esc([e && e.place, e && e.term, d.ship].filter(Boolean).join(' · '))}</span></div></div>
    ${e && e.term ? `<p class="muted xs">El conductor ${atPickup ? 'recoge al pasajero' : 'deja al pasajero'} en la acera de la ${esc(e.term)}.</p>` : ''}</div>`;
}
PAGES.viaje = (P, arg) => {
  const id = parseInt(arg, 10);
  if (!id) { go('viajes'); return; }
  const cached = S.details.get(id) || S.byId.get(id);
  main().innerHTML = head(`Viaje #${esc(id)}`, '<span id="dSub">Cargando…</span>') +
    `<div class="det"><div class="col" id="dLeft"><div class="card">${skelRows(3)}</div><div class="card">${skelRows(4)}</div></div>
     <div class="map" id="dMap"><div class="mchip" id="dChip"><b>…</b><span></span></div></div></div>`;
  let d = null, live = null, lastSig = '', liveP = null, planKey = '', fallback = null, fbAt = 0;
  const narrow = () => innerWidth < 760;
  const V = MapView($('#dMap'), { coop: narrow(), padding: () => ({ top: 90, bottom: 70, left: 56, right: 56 }) });
  P.on(V.destroy);
  const setChip = () => { const [a, b] = mapChipText(d, live); $('#dChip').innerHTML = `<b>${esc(a)}</b>${b ? `<span>${esc(b)}</span>` : ''}`; };
  const drawMap = () => {
    if (!d || !alive(P)) return;
    setChip();
    const pk = llOf(d.pickup), dp = llOf(d.dropoff), st = d.stop && llOf(d.stop);
    const pins = [];
    if (pk && d.phase !== 'intrip') pins.push({ key: 'pk', ll: pk, cls: 'dot' });
    if (st) pins.push({ key: 'st', ll: st, cls: '' });
    if (dp) pins.push({ key: 'dp', ll: dp, cls: 'white' });
    V.setPins(pins);
    const isLive = LIVE.includes(d.phase) && live && live.driver && validLL([+live.driver.lng, +live.driver.lat]);
    if (isLive) {
      const car = [+live.driver.lng, +live.driver.lat], target = d.phase === 'intrip' ? (dp || pk) : (pk || dp);
      let route = live.route && live.route.length > 1 ? live.route : null;
      if (!route && target && S.token) {
        /* the driver's app did not send its route: ask Mapbox, rarely (each call is billed) */
        const off = fallback ? project(makeRoute(fallback), car).off : Infinity;
        if (off > 60 && Date.now() - fbAt > 30000) {
          fbAt = Date.now();
          planRoute([car, target]).then((c) => { if (c && alive(P) && !(live && live.route)) { fallback = c; drawMap(); } });
        }
        route = fallback;
      }
      V.setPlan([]);
      V.setCars([{ key: 'c', lng: car[0], lat: car[1], heading: live.driver.heading, k: carKind(d.tier), route }]);
      V.fit([car, target].concat(sample(route, 30)), false);
    } else {
      V.setCars([]);
      const pts = [pk, st, dp].filter(Boolean);
      V.fit(pts, false);
      const key = pts.map((p) => p.join(',')).join(';');
      if (key !== planKey) {
        planKey = key;
        planRoute(pts).then((c) => { if (!alive(P) || planKey !== key) return; V.setPlan(c ? [c] : [pts]); V.fit(pts.concat(sample(c, 30)), false); });
      }
    }
  };
  const drawLeft = () => {
    if (!d || !alive(P)) return;
    const sig = JSON.stringify(d);
    if (sig === lastSig) return;
    lastSig = sig;
    const pax = (d.passenger && d.passenger.name) || 'Pasajero';
    $('#dSub').textContent = `${pax} · ${whenText(tripWhen(d))} · ${tierLabel(d.tier)}`;
    const idx = stepIndex(d), t = d.times || {}, cx = d.phase === 'cancel';
    const drv = d.driver;
    const code = d.pickup_code ? String(d.pickup_code) : '';
    const html = [];
    html.push(`<div class="card"><div class="flexr">${chip(d.phase)}${d.vip_pending ? '<span class="badge">VIP por confirmar</span>' : ''}<span class="muted small ml">Se actualiza solo</span></div>
      <div class="steps ${cx ? 'cx' : ''}">${STEPS.map((_, i) => `<div class="${i <= idx ? 'on' : ''}"></div>`).join('')}</div>
      <div class="sl">${STEPS.map(([k, l], i) => `<span class="${i <= idx ? 'on' : ''}">${l}<br>${esc(t[k] ? stamp(t[k]) : '')}</span>`).join('')}</div>
      ${cx ? `<div class="err">Cancelado${t.cancel ? ' · ' + esc(stamp(t.cancel)) : ''}</div>` : ''}
      ${d.vip_pending ? '<p class="muted xs">Un VIP lo confirma Cruise antes de ofrecerlo a los conductores. Te avisamos aquí mismo.</p>' : ''}</div>`);
    if (drv) {
      html.push(`<div class="card"><h3>Conductor</h3><div class="drv">${avatar(drv.name, drv.photo_url)}<div><b>${esc(drv.name)}</b><div class="muted small">${drv.rating ? '★ ' + esc(Number(drv.rating).toFixed(2)) + ' · ' : ''}${esc(drv.car || '')}</div></div>${plateHtml(drv.plate, drv.plate_state)}</div>
        <p class="muted xs">Nombre e inicial, carro y placa. Nunca su teléfono.</p></div>`);
    } else if (d.phase !== 'cancel' && d.phase !== 'done') {
      html.push(`<div class="card"><h3>Conductor</h3><div class="flexr"><span class="dot gold"></span><b>${d.phase === 'sched' ? 'Un conductor la toma antes de la hora' : 'Buscando el conductor más cercano…'}</b></div></div>`);
    }
    const rail = [`<div class="ring"></div><div><b>${esc(d.pickup && d.pickup.address)}</b><div class="muted small">Recogida</div></div>`];
    if (d.stop && d.stop.address) rail.push(`<div><div class="conn"></div></div><div></div><div class="ring s"></div><div><b>${esc(d.stop.address)}</b><div class="muted small">Parada</div></div>`);
    rail.push(`<div><div class="conn"></div></div><div></div><div class="ring w"></div><div><b>${esc(d.dropoff && d.dropoff.address)}</b><div class="muted small">Destino</div></div>`);
    const phone = d.passenger && d.passenger.phone;
    html.push(`<div class="card"><h3>Ruta</h3><div class="rail">${rail.join('')}</div>
      <div class="kv mt14"><span>Pasajero</span><b>${esc(pax)}${phone ? ' · ' + esc(fmtPhone(phone)) : ''}</b>
      <span>Cuándo</span><b>${esc(whenText(tripWhen(d)))}</b>
      <span>Carro</span><b>${esc(tierLabel(d.tier))}</b>
      <span>Precio</span><b>${esc(fmt(d.price_cents))} · cuenta de la agencia</b>
      ${code ? `<span>Código</span><b><span class="code">${code.split('').map((c) => `<i>${esc(c)}</i>`).join('')}</span><span class="muted small db mt6">Se lo das al pasajero</span></b>` : ''}
      ${d.booked_by ? `<span>Reservado por</span><b>${esc(d.booked_by)}</b>` : ''}
      ${d.note ? `<span>Nota</span><b>${esc(d.note)}</b>` : ''}</div></div>`);
    if (d.flight) html.push(`<div class="card"><h3>Vuelo</h3>${flightCard(d)}</div>`);
    if (d.ship || /^Port|· Terminal [A-Z0-9]+ — .*(Cruise|Line|Voyages|Caribbean|MSC)/i.test(((d.pickup && d.pickup.address) || '') + ' ' + ((d.dropoff && d.dropoff.address) || ''))) {
      const pi = endInfo(d.pickup && d.pickup.address), di = endInfo(d.dropoff && d.dropoff.address);
      if (d.ship || (pi && !/^[A-Z]{3}$/.test(pi.place)) || (di && !/^[A-Z]{3}$/.test(di.place))) html.push(`<div class="card"><h3>Crucero</h3>${shipCard(d)}</div>`);
    }
    const acts = [];
    const open = d.phase !== 'done' && d.phase !== 'cancel';
    if (open) acts.push('<button class="ghost" id="dShare">Enviar enlace al pasajero</button>');
    acts.push('<button class="ghost" id="dCruise">Escribir a Cruise</button>');
    if (d.phase === 'sched' || d.phase === 'search') acts.push('<button class="ghost" id="dChange">Cambiar hora o dirección</button>');
    if (d.phase === 'done') acts.push('<button class="ghost gold" id="dRcpt">Ver recibo</button>');
    if (d.can_cancel) acts.push('<button class="ghost red" id="dCancel">Cancelar viaje</button>');
    html.push(`<div class="acts">${acts.join('')}</div>`);
    $('#dLeft').innerHTML = html.join('');
    const on = (sel, f) => { const b = $(sel); if (b) b.addEventListener('click', f); };
    on('#dShare', () => openShare(d));
    on('#dCruise', () => openSupport(`Sobre el viaje #${d.id}: `));
    on('#dChange', () => openSupport(`Quiero cambiar la reserva #${d.id}: `));
    on('#dRcpt', () => openReceipt(d.id));
    on('#dCancel', () => confirmCancel(d, load));
  };
  const setLivePoll = () => {
    const want = d && LIVE.includes(d.phase);
    if (want && !liveP) liveP = P.poll(async () => {
      const j = await api('GET', `/agency/trips/${id}/live`);
      if (!alive(P)) return;
      live = j; drawMap();
      if (j && j.phase && d && j.phase !== d.phase) load();
    }, 4000);
    if (!want && liveP) { liveP.stop(); liveP = null; live = null; }
  };
  const show = (x, force) => {
    const was = d && d.phase;
    d = x; S.details.set(id, x); cacheTrip(x);
    if (!alive(P)) return;
    drawLeft();
    if (was !== d.phase) { planKey = ''; fallback = null; fbAt = 0; V.follow = true; }
    drawMap();
    if (force || was !== d.phase) V.fit(V.lastPts, true);
    setLivePoll();
  };
  async function load() {
    try { const x = await api('GET', `/agency/trips/${id}`); observe([x], 'detail'); show(x); }
    catch (e) {
      if (!alive(P)) return;
      if (!d) $('#dLeft').innerHTML = `<div class="card"><h3>${e.status === 404 ? 'No encontramos este viaje' : 'No se pudo abrir el viaje'}</h3><p class="muted">${esc(e.detail)}</p><div class="acts mt14"><button class="ghost" id="dBack">Volver a Viajes</button>${e.status !== 404 ? '<button class="ghost gold" id="dRetry">Intentar otra vez</button>' : ''}</div></div>`;
      const b = $('#dBack'); if (b) b.addEventListener('click', () => go('viajes'));
      const r = $('#dRetry'); if (r) r.addEventListener('click', load);
      if (e.status === 404) $('#dSub').textContent = '';
    }
  }
  if (cached && cached.times) show(cached);
  load();
  /* The server notes "abrió el viaje" on every read of the detail, so instead of
     re-reading it every 6 s the page re-reads it when the lists (polled every 6 s)
     say this ride changed. */
  P.onData = () => {
    const all = ((S.lists.active && S.lists.active.trips) || []).concat((S.lists.upcoming && S.lists.upcoming.trips) || []);
    const s = all.find((t) => t.id === id);
    const k = S.known.get(id);
    const sig = s ? [s.phase, s.status, s.driver && s.driver.name, s.scheduled_at, s.price_cents].join('|') : (k ? k.phase : '');
    if (P._sig === undefined) { P._sig = sig; return; }
    if (sig !== P._sig) { P._sig = sig; if (s || (k && d && k.phase !== d.phase)) load(); }
  };
  const tk = setInterval(() => { if (d && alive(P)) setChip(); }, 15000);
  P.on(() => clearInterval(tk));
};

/* cancel */
function confirmCancel(d, after) {
  const fee = +d.cancel_fee_cents || 0;
  const o = overlay(`<div class="dlg"><button class="x" data-close aria-label="Cerrar">✕</button><h3>¿Cancelar el viaje #${esc(d.id)}?</h3>
    <p>${esc((d.passenger && d.passenger.name) || '')} · ${esc(whenText(tripWhen(d)))}</p>
    <div class="feebox">${fee ? `Cancelar ahora cuesta <b>${esc(fmt(fee))}</b>: va a la cuenta de la agencia.` : 'Cancelar ahora es <b>gratis</b>.'}</div>
    <div data-err></div><div class="acts"><button class="ghost" data-close>Volver</button><button class="ghost red" data-yes>Sí, cancelar viaje</button></div></div>`, 'center narrow');
  const yes = $('[data-yes]', o);
  yes.addEventListener('click', async () => {
    yes.disabled = true; yes.textContent = 'Cancelando…';
    try {
      const r = await api('POST', `/agency/trips/${d.id}/cancel`);
      closeOv(o);
      const f = (r && +r.fee_cents) || 0;
      S.known.set(d.id, { phase: 'cancel', drv: d.driver ? d.driver.name : null });
      pushFeed(`#${esc(d.id)} cancelado por <b>${esc((S.user && S.user.name) || '')}</b>${f ? ' · cargo ' + esc(fmt(f)) : ''}`);
      toast('Viaje cancelado', `#${d.id} · ${f ? 'cargo ' + fmt(f) : 'sin costo'}`);
      if (after) after();
      refreshGlobalLists().catch(() => {});
    } catch (e) {
      yes.disabled = false; yes.textContent = 'Sí, cancelar viaje';
      $('[data-err]', o).innerHTML = `<div class="err">${esc(e.detail)}</div>`;
    }
  });
}

/* share: the real page the passenger opens, inside a phone */
function phoneClock() { return clock(new Date()).replace(/\s?(AM|PM)$/, ''); }
setInterval(() => { const c = phoneClock(); $$('.iph .clk').forEach((e) => { if (e.textContent !== c) e.textContent = c; }); }, 20000);
function phoneEl(path, url, k) {
  const w = document.createElement('div');
  w.className = 'iphw'; w.style.setProperty('--k', String(k));
  let host = 'cruiseinride.com'; try { host = new URL(url, location.origin).host; } catch (_) {}
  w.innerHTML = `<div class="iph"><span class="sb a"></span><span class="sb b"></span><span class="sb c"></span><span class="sb d"></span><div class="scr"><div class="di"></div><div class="stb"><span class="clk">${esc(phoneClock())}</span><span class="ic">${STB_ICONS}</span></div><div class="ifld">Cargando…</div><iframe title="Página del pasajero" referrerpolicy="same-origin"></iframe><div class="tbar"></div><div class="saf">${NIC.lock}<span>${esc(host)}</span></div><div class="hi"></div></div></div>`;
  const f = w.querySelector('iframe');
  if (/^\/track\/[A-Za-z0-9_-]+$/.test(path)) f.src = path;
  f.addEventListener('load', () => { const l = w.querySelector('.ifld'); if (l) l.remove(); });
  return w;
}
async function copyText(t) {
  try { await navigator.clipboard.writeText(t); return true; } catch (_) {
    const ta = document.createElement('textarea'); ta.value = t; ta.setAttribute('readonly', ''); ta.style.position = 'fixed'; ta.style.opacity = '0';
    document.body.appendChild(ta); ta.select(); let ok = false; try { ok = document.execCommand('copy'); } catch (_) {} ta.remove(); return ok;
  }
}
async function openShare(d) {
  const pax = (d.passenger && d.passenger.name) || 'El pasajero';
  const o = overlay(`<div class="sh"><button class="x" data-close aria-label="Cerrar">✕</button><h3>Enviar enlace al pasajero</h3><p class="muted">${esc(pax)} sigue el viaje en vivo desde su teléfono, sin instalar nada.</p>
    <div class="shg2"><div data-left><div class="loadbox">Preparando el enlace…</div></div><div class="phwrap" data-ph></div></div></div>`, 'center wide');
  let link;
  try { link = await api('POST', `/agency/trips/${d.id}/share`, { send_sms: false }); }
  catch (e) { $('[data-left]', o).innerHTML = `<div class="err">${esc(e.detail)}</div>`; return; }
  const abs = link.url || (location.origin + link.path);
  const phone = d.passenger && d.passenger.phone;
  const left = $('[data-left]', o);
  left.innerHTML = `<label class="fld"><span>Teléfono del pasajero</span><input readonly value="${esc(phone ? fmtPhone(phone) : 'Sin teléfono')}"></label>
    <div class="lnk"><a data-open>${esc(abs.replace(/^https?:\/\//, ''))}</a><button class="ghost" data-o>Abrir</button><button class="ghost" data-c>Copiar</button></div>
    <div class="muted xs">El enlace se apaga solo al terminar el viaje. No muestra precio, código ni teléfonos.${link.expires_at ? ' Vence ' + esc(whenText(link.expires_at)) + '.' : ''}</div>
    <button class="btn mt14" data-sms ${phone ? '' : 'disabled'}>Enviar por SMS</button><div data-msg></div>`;
  const ph = $('[data-ph]', o);
  ph.appendChild(phoneEl(link.path, abs, innerWidth < 760 ? 0.62 : 0.6));
  ph.insertAdjacentHTML('beforeend', '<div class="phcap">Lo que ve el pasajero · <b>en vivo</b></div>');
  const openBig = () => openPhone(d, link, abs);
  $('[data-open]', left).addEventListener('click', openBig);
  $('[data-o]', left).addEventListener('click', openBig);
  $('[data-c]', left).addEventListener('click', async () => { toast((await copyText(abs)) ? 'Enlace copiado' : 'No se pudo copiar', abs); });
  const sms = $('[data-sms]', left);
  sms.addEventListener('click', async () => {
    sms.disabled = true; sms.textContent = 'Enviando…'; $('[data-msg]', left).innerHTML = '';
    try {
      const r = await api('POST', `/agency/trips/${d.id}/share`, { send_sms: true });
      if (r && r.sms_sent) { closeOv(o); toast('Enlace enviado', `${pax} lo recibe por SMS`); return; }
      $('[data-msg]', left).innerHTML = '<div class="err">El SMS no salió. Copia el enlace y mándaselo tú, o escribe a Cruise.</div>';
    } catch (e) {
      if (e.status === 429) toast('Espera un momento', e.detail, true);
      else $('[data-msg]', left).innerHTML = `<div class="err">${esc(e.detail)}</div>`;
    }
    sms.disabled = false; sms.textContent = 'Enviar por SMS';
  });
}
function openPhone(d, link, abs) {
  const k = Math.max(0.4, Math.min(1, (innerHeight - 60) / 868, (innerWidth - 30) / 414));
  const pax = (d.passenger && d.passenger.name) || 'el pasajero';
  const o = overlay(`<button class="x" data-close aria-label="Cerrar">✕</button><div data-ph></div><div class="phside"><h3>Así lo ve ${esc(pax)}</h3><p>Es la página que abre el enlace en su teléfono: el carro se mueve en vivo, con quién viene, la placa y cuánto falta. No muestra precio, código ni teléfonos, y se apaga sola al terminar el viaje.</p><div class="lk">${esc(abs)}</div><button class="ghost" data-c>Copiar enlace</button><button class="ghost" data-close>Cerrar</button></div>`, 'center phonev');
  $('[data-ph]', o).appendChild(phoneEl(link.path, abs, k));
  $('[data-c]', o).addEventListener('click', async () => { toast((await copyText(abs)) ? 'Enlace copiado' : 'No se pudo copiar', abs); });
}

/* receipts + invoices; "Descargar PDF" prints only that document */
function printDoc(o) {
  o.classList.add('print'); document.body.classList.add('printing');
  const done = () => { document.body.classList.remove('printing'); o.classList.remove('print'); removeEventListener('afterprint', done); };
  addEventListener('afterprint', done);
  window.print();
  setTimeout(done, 1500);
}
async function openReceipt(id) {
  const o = overlay(`<div class="rcpt"><button class="x" data-close aria-label="Cerrar">✕</button><div class="loadbox">Cargando el recibo…</div></div>`, 'center');
  let r;
  try { r = await api('GET', `/agency/trips/${id}/receipt`); }
  catch (e) { $('.rcpt', o).innerHTML = `<button class="x" data-close aria-label="Cerrar">✕</button><div class="loadbox"><div class="err">${esc(e.detail)}</div></div>`; $('.x', o).addEventListener('click', () => closeOv(o)); return; }
  const items = (r.items || []).slice();
  const sum = items.reduce((a, i) => a + (+i.amount_cents || 0), 0);
  if (sum !== +r.total_cents) items.push({ label: 'Ajuste', amount_cents: (+r.total_cents || 0) - sum });
  const det = S.details.get(+id);
  const pk = det && llOf(det.pickup), dp = det && llOf(det.dropoff);
  const drv = r.driver;
  const dt = toDate(r.date);
  const mon = dt ? `${MONL[ny(dt).m - 1]} ${ny(dt).y}` : '';
  $('.rcpt', o).innerHTML = `<button class="x" data-close aria-label="Cerrar">✕</button>
    <div class="rch"><img src="${LOGO}" alt="Cruise in Ride"><span class="rk">RECIBO</span></div>
    <div class="rtop"><div><h3>Viaje #${esc(r.id)}</h3><div class="sub">${esc(longDate(r.date))} · ${esc(tierLabel(r.tier))}${r.number ? ' · ' + esc(r.number) : ''}</div></div><div><div class="big">${esc(fmt(r.total_cents))}</div><div class="sub r"><span class="pill paid">Cuenta de la agencia</span></div></div></div>
    ${pk && dp && S.token ? '<div class="rmap" data-map></div>' : ''}
    <div class="rsec"><h4>Ruta</h4><div class="rrail"><div class="ring"></div><b>${esc(r.pickup)}</b><time>${esc(clock(r.pickup_time))}</time><div class="cn"></div><div></div><div></div><div class="ring w"></div><b>${esc(r.dropoff)}</b><time>${esc(clock(r.dropoff_time))}</time></div></div>
    <div class="rsec"><h4>Detalles</h4><div class="rkv"><span>Pasajero</span><b>${esc(r.passenger || '—')}</b>
      <span>Conductor</span><b>${drv ? esc([drv.name, drv.car, drv.plate].filter(Boolean).join(' · ')) : '—'}</b>
      <span>Distancia y tiempo</span><b>${esc([r.distance_miles ? `${r.distance_miles} mi` : '', r.duration_min ? minTxt(r.duration_min) : ''].filter(Boolean).join(' · ') || '—')}</b>
      <span>Reservado por</span><b>${esc([r.booked_by, agencyName()].filter(Boolean).join(' · '))}</b></div></div>
    <div class="rsec"><h4>Cobro</h4>${items.map((i) => `<div class="rln"><span>${esc(i.label)}</span><b>${esc(fmt(i.amount_cents))}</b></div>`).join('')}
      <div class="rln tot"><span>Total</span><b>${esc(fmt(r.total_cents))}</b></div>
      <div class="muted xs">Cobrado a la cuenta de ${esc(agencyName())}${mon ? ` · va en la factura de ${esc(mon)}` : ''}.</div></div>
    <div class="racts"><button class="ghost" data-pdf>Descargar PDF</button><button class="link" data-sup>¿Algo no cuadra? Escribir a soporte</button></div>`;
  $('.x', o).addEventListener('click', () => closeOv(o));
  $('[data-pdf]', o).addEventListener('click', () => printDoc(o));
  $('[data-sup]', o).addEventListener('click', () => openSupport(`Sobre el recibo del viaje #${r.id}: `));
  const m = $('[data-map]', o);
  if (m) {
    const c = await planRoute([pk, dp]);
    if (m.isConnected) m.innerHTML = `<img src="${esc(staticMapUrl(c, pk, dp, 712, 230))}" alt="Ruta del viaje" data-hide>`;
  }
}
const nextMonthFirst = (month) => { const [y, m] = month.split('-').map(Number); return m === 12 ? `1 ene ${y + 1}` : `1 ${MON[m]} ${y}`; };
const monthPeriod = (month) => { const [y, m] = month.split('-').map(Number); const last = new Date(Date.UTC(y, m, 0)).getUTCDate(); return `1 – ${last} ${MON[m - 1]} ${y}`; };
const INV_ST = { open: ['En curso', 'open'], issued: ['Emitida', 'issued'], paid: ['Pagada', 'paid'] };
function rowAmount(r) { return (+r.price_cents || 0) + (+r.fee_cents || 0); }
function csvDownload(b) {
  const q = (v) => `"${String(v == null ? '' : v).replace(/"/g, '""')}"`;
  const lines = [['Fecha', 'Viaje', 'Pasajero', 'Recogida', 'Destino', 'Carro', 'Monto', 'Cargo de cancelación', 'Total'].map(q).join(',')];
  for (const r of b.rows || []) lines.push([stampFull(r.date), r.id, r.passenger, r.pickup, r.dropoff, tierLabel(r.tier), ((+r.price_cents || 0) / 100).toFixed(2), ((+r.fee_cents || 0) / 100).toFixed(2), (rowAmount(r) / 100).toFixed(2)].map(q).join(','));
  const blob = new Blob(['\ufeff' + lines.join('\r\n')], { type: 'text/csv;charset=utf-8' });
  const a = document.createElement('a'); a.href = URL.createObjectURL(blob); a.download = `cruise-${(agencyName()).toLowerCase().replace(/[^a-z0-9]+/g, '-')}-${b.month}.csv`;
  document.body.appendChild(a); a.click(); setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 1000);
}
async function openInvoice(month) {
  const o = overlay(`<div class="invdoc"><button class="x" data-close aria-label="Cerrar">✕</button><div class="loadbox">Cargando la factura…</div></div>`, 'center wide');
  let b;
  try { b = await api('GET', `/agency/billing?month=${encodeURIComponent(month)}`); }
  catch (e) { $('.invdoc', o).innerHTML = `<button class="x" data-close aria-label="Cerrar">✕</button><div class="loadbox"><div class="err">${esc(e.detail)}</div></div>`; $('.x', o).addEventListener('click', () => closeOv(o)); return; }
  const inv = (b.invoices || []).find((i) => i.month === b.month) || { status: 'open', total_cents: b.spent_cents, trips_count: b.trips_count };
  const [stl, stc] = INV_ST[inv.status] || INV_ST.open;
  const rows = b.rows || [];
  const byTier = {};
  let fees = 0, nFees = 0;
  for (const r of rows) {
    if (!r.cancelled) { const k = tierLabel(r.tier) || 'Viaje'; byTier[k] = byTier[k] || { n: 0, v: 0 }; byTier[k].n++; byTier[k].v += +r.price_cents || 0; }
    if (+r.fee_cents) { fees += +r.fee_cents; nFees++; }
  }
  const sum = rows.reduce((a, r) => a + rowAmount(r), 0), total = +inv.total_cents || 0;
  const lines = Object.entries(byTier).map(([k, x]) => `<div class="rln"><span>${esc(k)} · ${x.n} viaje${x.n > 1 ? 's' : ''}</span><b>${esc(fmt(x.v))}</b></div>`);
  if (fees) lines.push(`<div class="rln"><span>Cancelación tardía · ${nFees}</span><b>${esc(fmt(fees))}</b></div>`);
  if (total !== sum) lines.push(`<div class="rln"><span>Otros cargos y ajustes</span><b>${esc(fmt(total - sum))}</b></div>`);
  if (!lines.length) lines.push('<div class="rln"><span>Sin viajes este mes</span><b>$0.00</b></div>');
  const issuedTxt = nextMonthFirst(b.month);
  $('.invdoc', o).innerHTML = `<button class="x" data-close aria-label="Cerrar">✕</button>
    <div class="invh"><img src="${LOGO}" alt="Cruise in Ride"><div class="t"><h3>Factura${inv.status === 'open' ? ' (en curso)' : ''}</h3><div>${esc(b.label)} · ${esc(monthPeriod(b.month))}</div><div class="mt8"><span class="pill ${stc}">${stl}</span></div></div></div>
    <div class="inv3"><div><small>Facturado a</small><b>${esc(agencyName())}</b><span>${esc(S.agency.city || '')}</span></div>
      <div><small>${inv.status === 'open' ? 'Se emite' : 'Emitida'}</small><b>${esc(issuedTxt)}</b><span>${inv.status === 'open' ? 'Se cierra el último día del mes' : 'Cuenta de la agencia'}</span></div>
      <div><small>Pago</small><b>${inv.status === 'paid' ? 'Pagada' : inv.status === 'issued' ? 'Pendiente' : 'Al emitirse'}</b><span>${inv.status === 'paid' ? 'Gracias' : 'Transferencia o tarjeta'}</span></div></div>
    <div class="rsec"><h4>Viajes · ${esc(inv.trips_count != null ? inv.trips_count : rows.length)}</h4>${rows.length ? `<table class="btab"><tr class="hd"><th>Fecha</th><th>#</th><th>Pasajero</th><th>Carro</th><th class="r">Monto</th></tr>${rows.map((r) => `<tr class="ln"><td class="c-dt">${esc(stampFull(r.date))}</td><td class="c-id">${esc(r.id)}</td><td class="c-px">${esc(r.passenger || '—')}${r.cancelled ? ' <span class="muted small">· Cancelación tardía</span>' : ''}</td><td class="c-tr">${esc(tierLabel(r.tier))}</td><td class="r c-am">${esc(fmt(rowAmount(r)))}</td></tr>`).join('')}</table>` : '<div class="muted small">Todavía no hay viajes este mes.</div>'}</div>
    <div class="invtot"><div class="rsec"><h4>Resumen</h4>${lines.join('')}</div>
      <div class="rsec"><h4>Total</h4><div class="invbig">${esc(fmt(total))}</div><div class="muted xs">${inv.status === 'paid' ? 'Pagada · gracias' : `Hasta hoy · crédito disponible ${esc(fmt(b.credit_available_cents))}`}</div></div></div>
    <div class="racts mt14"><button class="ghost" data-pdf>Descargar PDF</button><button class="ghost" data-csv>Descargar CSV</button><button class="link" data-sup>Escribir a soporte sobre esta factura</button></div>`;
  $('.x', o).addEventListener('click', () => closeOv(o));
  $('[data-pdf]', o).addEventListener('click', () => printDoc(o));
  $('[data-csv]', o).addEventListener('click', () => csvDownload(b));
  $('[data-sup]', o).addEventListener('click', () => openSupport(`Sobre la factura de ${b.label}: `));
}

/* Facturación */
PAGES.facturacion = (P) => {
  S.btab = S.btab || 'trips';
  main().innerHTML = head('Facturación', '<span id="bSub">Se factura el día 1 de cada mes</span>') + `<div id="bBody"><div class="kpis">${'<div class="kpi"><span>&nbsp;</span><b>—</b></div>'.repeat(4)}</div><div class="card">${skelRows(5)}</div></div>`;
  let b = null;
  const load = async (month) => {
    try {
      const x = await api('GET', '/agency/billing' + (month ? `?month=${encodeURIComponent(month)}` : ''));
      if (!alive(P)) return;
      b = x; if (!month) S.billing = x; S.bmonth = x.month; draw();
    } catch (e) {
      if (!alive(P)) return;
      $('#bBody').innerHTML = `<div class="card"><p class="err">${esc(e.detail)}</p><div class="acts mt14"><button class="ghost gold" id="bRetry">Intentar otra vez</button></div></div>`;
      $('#bRetry').addEventListener('click', () => load(month));
    }
  };
  const draw = () => {
    const months = (b.invoices || []).map((i) => i.month);
    const pos = months.indexOf(b.month);
    $('#bSub').textContent = `${b.label} · se factura el día 1 de cada mes`;
    $('#bBody').innerHTML = `<div class="kpis"><div class="kpi"><span>Gastado en ${esc(b.label.split(' ')[0].toLowerCase())}</span><b>${esc(fmt(b.spent_cents))}</b></div><div class="kpi"><span>Crédito disponible</span><b>${esc(fmt(b.credit_available_cents))}</b></div><div class="kpi"><span>Viajes facturables</span><b>${esc(b.trips_count)}</b></div><div class="kpi"><span>Próxima factura</span><b>${esc(nextMonthFirst(b.month).replace(/ \d{4}$/, ''))}</b></div></div>
      <div class="btabs"><button class="${S.btab === 'trips' ? 'on' : ''}" data-bt="trips">Viajes y recibos</button><button class="${S.btab === 'inv' ? 'on' : ''}" data-bt="inv">Facturas</button>
        ${S.btab === 'trips' && months.length > 1 ? `<div class="msel"><button data-m="${pos + 1}" ${pos >= months.length - 1 || pos < 0 ? 'disabled' : ''} aria-label="Mes anterior">${svg('left')}</button><b>${esc(b.label)}</b><button data-m="${pos - 1}" ${pos <= 0 ? 'disabled' : ''} aria-label="Mes siguiente">${svg('right')}</button></div>` : ''}</div>
      ${S.btab === 'trips' ? `<div class="card"><h3>Viajes del mes <small><button class="ghost" id="bCsv">Descargar CSV</button></small></h3>${(b.rows || []).length ? `<table class="btab"><tr class="hd"><th>Fecha</th><th>#</th><th>Pasajero</th><th>Ruta</th><th>Carro</th><th class="r">Monto</th><th></th></tr>${b.rows.map((r) => `<tr class="rc" data-rc="${esc(r.id)}" data-cx="${r.cancelled ? 1 : 0}"><td class="c-dt">${esc(stampFull(r.date))}</td><td class="c-id">${esc(r.id)}</td><td class="c-px">${esc(r.passenger || '—')}${r.cancelled ? ' <span class="muted small">· Cancelación tardía</span>' : ''}</td><td class="c-rt muted">${esc(short(r.pickup))} → ${esc(short(r.dropoff))}</td><td class="c-tr">${esc(tierLabel(r.tier))}</td><td class="r c-am">${esc(fmt(rowAmount(r)))}</td><td class="r c-vr"><span class="vr">${r.cancelled ? 'Ver viaje ›' : 'Ver recibo ›'}</span></td></tr>`).join('')}</table>` : '<div class="empty">Todavía no hay viajes facturables este mes.</div>'}</div>`
      : `<div class="card"><h3>Facturas</h3>${(b.invoices || []).length ? b.invoices.map((v) => { const [l, c] = INV_ST[v.status] || INV_ST.open; return `<button class="inv" data-inv="${esc(v.month)}"><div class="ii">${svg('doc')}</div><div><b>${esc(v.label)}</b><span>${esc(v.trips_count)} viaje${v.trips_count === 1 ? '' : 's'} · ${v.status === 'open' ? 'se emite el ' + esc(nextMonthFirst(v.month)) : 'emitida el ' + esc(nextMonthFirst(v.month))}</span></div><span class="pill ${c}">${l}</span><div class="amt">${esc(fmt(v.total_cents))}</div><span class="vr dl">Ver ›</span></button>`; }).join('') : '<div class="empty">Aquí salen las facturas de cada mes.</div>'}
        <div class="note l">Cada factura tiene el detalle de cada viaje y su recibo.</div></div>`}`;
    $$('[data-bt]').forEach((x) => x.addEventListener('click', () => { S.btab = x.dataset.bt; draw(); }));
    $$('[data-m]').forEach((x) => x.addEventListener('click', () => { const m = months[+x.dataset.m]; if (m) { $('#bBody').style.opacity = '.6'; load(m).then(() => { const bb = $('#bBody'); if (bb) bb.style.opacity = ''; }); } }));
    $$('[data-rc]').forEach((x) => x.addEventListener('click', () => { if (x.dataset.cx === '1') go('viaje', x.dataset.rc); else openReceipt(x.dataset.rc); }));
    $$('[data-inv]').forEach((x) => x.addEventListener('click', () => openInvoice(x.dataset.inv)));
    const cs = $('#bCsv'); if (cs) cs.addEventListener('click', () => csvDownload(b));
  };
  load(S.bmonth && S.bmonth !== (S.billing && S.billing.month) ? S.bmonth : null);
};

/* Mapa en vivo */
PAGES.mapa = (P) => {
  main().innerHTML = head('Mapa en vivo', 'Los conductores que llevan viajes de tu agencia, en tiempo real') +
    `<div class="map mapfull" id="lmap"><div class="mlist" id="mlist"><div class="mh"><span class="dot"></span><b>Conductores con viaje</b></div>${skelRows(3)}</div></div>`;
  const host = $('#lmap');
  const size = () => { const top = host.getBoundingClientRect().top + scrollY; host.style.height = Math.max(innerWidth < 760 ? 420 : 520, innerHeight - top - (innerWidth < 760 ? 14 : 24)) + 'px'; };
  size(); addEventListener('resize', size); P.on(() => removeEventListener('resize', size));
  const V = MapView(host, { coop: innerWidth < 760, onCarClick: (tid) => go('viaje', tid),
    logoPos: innerWidth < 760 ? 'top-left' : 'bottom-left', attribPos: innerWidth < 760 ? 'top-right' : 'bottom-right',
    padding: () => (innerWidth > 760 ? { top: 70, bottom: 56, left: 370, right: 180 } : { top: 60, bottom: Math.round(host.clientHeight * 0.45), left: 40, right: 40 }) });
  P.on(V.destroy);
  P.poll(async () => {
    const j = await api('GET', '/agency/map');
    if (!alive(P)) return;
    const ds = (j && j.drivers) || [];
    fleetUpdate(V, ds);
    $('#mlist').innerHTML = `<div class="mh"><span class="dot"></span><b>Conductores con viaje · ${ds.length}</b></div>` +
      (ds.length ? ds.map((d) => `<div class="mrow" data-id="${esc(d.trip_id)}">${chip(d.phase)}<div><b>${esc(d.driver_name || '—')} · #${esc(d.trip_id)}</b><span>${esc(d.passenger || '')}${d.plate ? ' · ' + esc(d.plate) : ''}</span></div><em>${esc(d.phase === 'arrived' ? 'Esperando' : d.eta_min ? minTxt(d.eta_min) : '—')}</em></div>`).join('')
        : '<div class="muted small pad8">Ningún conductor lleva un viaje tuyo ahora.</div>');
    bindRows($('#mlist'));
  }, 4000);
};

/* Mensajes */
PAGES.mensajes = (P) => {
  main().innerHTML = head('Mensajes', 'Tu conversación con Cruise · responde una persona del equipo') +
    `<div class="chatw"><div class="card clist"><button class="conv on"><div class="av"><img src="${MARK}" alt=""></div><div><b>Cruise · Soporte</b><span id="cPrev">El equipo de Cruise</span></div></button>
      <div class="note l">Escríbenos por cualquier viaje, reserva o factura. Esta misma conversación se abre con el botón Soporte Cruise desde cualquier página.</div></div>
    <div class="card cthread" data-sup><div class="cth"><div class="grow"><b>Cruise · Soporte</b><span class="muted small db">Responde una persona del equipo de Cruise</span></div><button class="ghost hide" data-closechat>Cerrar chat</button></div>${supportParts('page')}</div></div>`;
  const root = $('[data-sup]');
  bindSupportRoot(root); mountSupport(root, '');
  markSupportSeen();
  const prev = () => { const m = S.sup && S.sup.messages[S.sup.messages.length - 1]; const el = $('#cPrev'); if (el && m) el.textContent = `${m.from === 'agency' ? 'Tú: ' : ''}${m.text}`; };
  prev();
  const id = setInterval(prev, 2000); P.on(() => clearInterval(id));
};

/* Actividad (admin) */
PAGES.actividad = (P) => {
  main().innerHTML = head('Actividad', `Lo que hace cada persona de ${esc(agencyName())} en este acceso`) + `<div class="card"><h3>Actividad <small id="aCount"></small></h3><div id="aList" class="feed full">${skelRows(6)}</div></div>`;
  P.poll(async () => {
    const j = await api('GET', '/agency/activity');
    if (!alive(P)) return;
    const items = (j && j.items) || [];
    $('#aCount').textContent = `${items.length} acciones`;
    $('#aList').innerHTML = items.length ? items.map((a) => `<div class="ev"><time>${esc(stamp(a.at))}</time><div><b>${esc(a.user || 'Sistema')}</b> ${esc(a.action)}</div></div>`).join('')
      : '<div class="empty">Todavía no hay actividad.</div>';
  }, 10000);
};

/* ───────────────────────── Nuevo viaje ───────────────────────── */
let NF = null;
const nfNew = () => ({ pax: '', phone: '', lang: 'es', note: '', from: null, to: null, ftext: '', ttext: '', airline: null, flight: '', line: null, term: null, ship: '',
  day: null, min: null, tier: 'standard', quote: null, qerr: '', qbusy: false, qseq: 0, earliestAt: null, busy: false });
const QTIERS = [['standard', 'Standard', 4], ['electric_pro', 'Electric Pro', 4], ['premium', 'Premium', 6], ['vip', 'VIP', 7]];
const airSide = () => (NF.from && NF.from.kind === 'air' ? 'pickup' : NF.to && NF.to.kind === 'air' ? 'dropoff' : null);
const portSide = () => (NF.from && NF.from.kind === 'port' ? 'pickup' : NF.to && NF.to.kind === 'port' ? 'dropoff' : null);
const airPlace = () => (airSide() === 'pickup' ? NF.from : airSide() === 'dropoff' ? NF.to : null);
const portPlace = () => (portSide() === 'pickup' ? NF.from : portSide() === 'dropoff' ? NF.to : null);
function slotOk() { const e = earliestSlot(NF.earliestAt); return NF.day != null && (NF.day > e.i || (NF.day === e.i && NF.min >= e.m)); }
function ensureSlot() { const e = earliestSlot(NF.earliestAt); if (!slotOk()) { const moved = NF.day != null; NF.day = e.i; NF.min = e.m; return moved; } return false; }
function airPanel() {
  const side = airSide(), p = airPlace(); if (!side || !p || !p.airport) return '';
  const a = p.airport, pk = side === 'pickup', al = a.airlines || [];
  return `<div class="xp"><div class="xh">${NIC.plane}<b>${pk ? 'Recogida en el aeropuerto' : 'Va al aeropuerto'}</b><span>${esc(a.code)} · ${esc(a.name)}</span></div>
    <label class="fld alq"><span>¿Con qué aerolínea ${pk ? 'llega' : 'viaja'}? <em class="muted fsn">· la terminal sale sola</em></span><input id="alQ" placeholder="Buscar aerolínea" autocomplete="off"></label>
    <div class="alg">${al.map((x, i) => `<button class="al ${NF.airline && NF.airline.name === x.name ? 'on' : ''}" data-al="${i}">${x.logo ? `<img src="${esc(x.logo)}" alt="" data-fbicon="plane">` : `<i class="nol">${NIC.plane}</i>`}<span><b>${esc(x.name)}</b><em>${esc(x.terminal || 'Terminal según la aerolínea')}</em></span></button>`).join('')}</div>
    ${NF.airline ? `<div class="xsel">✓ ${esc(NF.airline.name)}${NF.airline.terminal ? ' · ' + esc(NF.airline.terminal) : ''}</div>` : ''}
    <label class="fld mt14"><span>Número de vuelo (opcional)</span><input id="nFl" placeholder="${esc((NF.airline && NF.airline.iata) || 'AA')} 1234" maxlength="10" autocomplete="off"></label>
    <p class="muted xs">${pk ? 'Con el número de vuelo, el conductor sabe qué vuelo espera.' : 'Con el número de vuelo, el conductor sabe a qué vuelo va el pasajero.'}</p></div>`;
}
function portPanel() {
  const side = portSide(), p = portPlace(); if (!side || !p || !p.port) return '';
  const port = p.port, pk = side === 'pickup', lines = port.lines || [];
  const other = { key: '__other', name: 'Otra naviera', logo: null, terminals: port.other_terminals || [] };
  const l = NF.line;
  const terms = l ? (l.terminals || []) : [];
  return `<div class="xp"><div class="xh">${NIC.ship}<b>${pk ? 'Recogida en el puerto' : 'Va al puerto de cruceros'}</b><span>${esc(port.name)}</span></div>
    <div class="fld mb8"><span>¿Con qué naviera ${pk ? 'llega' : 'viaja'}?</span></div>
    <div class="alg">${lines.concat([other]).map((x) => `<button class="al ${l && l.key === x.key ? 'on' : ''}" data-ce="${esc(x.key)}">${x.logo ? `<img src="${esc(x.logo)}" alt="" data-fbicon="ship">` : `<i class="nol">${NIC.ship}</i>`}<span><b>${esc(x.name)}</b><em>${esc((x.terminals || []).length ? ((x.terminals.length > 1 ? 'Terminales ' : 'Terminal ') + x.terminals.map((t) => String(t.name || t.id).replace(/^Terminal\s+/, '')).join(', ')) : 'Entrada principal')}</em></span></button>`).join('')}</div>
    ${l && terms.length > 1 ? `<div class="fld mt14"><span>¿Qué terminal dice su pase de abordar?</span><div class="tchips">${terms.map((t) => `<button class="tc ${NF.term && NF.term.id === t.id ? 'on' : ''}" data-ct="${esc(t.id)}">${esc(t.name || 'Terminal ' + t.id)}</button>`).join('')}</div></div>` : ''}
    ${l ? `<div class="xsel">✓ ${esc(port.name)}${NF.term ? ' · ' + esc(NF.term.name || 'Terminal ' + NF.term.id) : ''}${l.key !== '__other' ? ' — ' + esc(l.name) : ''}</div>` : ''}
    <label class="fld mt14"><span>Barco (opcional)</span><input id="nShip" placeholder="Nombre del barco" maxlength="60" autocomplete="off"></label>
    <p class="muted xs">El conductor lo ${pk ? 'recoge' : 'deja'} en la acera de esa terminal. Si no se sabe la terminal, va a la entrada principal del puerto.</p></div>`;
}
const placeField = (side, label) => `<div class="fld"><span>${label}</span><div class="plf" id="pf-${side}"><input data-pl="${side}" autocomplete="off" spellcheck="false" placeholder="Dirección, hotel, aeropuerto o puerto"><div class="pdd" role="listbox"></div></div><div class="padr" id="pa-${side}"></div></div>`;
PAGES.nuevo = (P) => {
  if (!NF) NF = nfNew();
  ensureSlot();
  main().innerHTML = head('Nuevo viaje', `Reserva · se cobra a la cuenta de ${esc(agencyName())}`) +
    `<div class="form"><div class="card"><h3>Pasajero</h3>
      <label class="fld"><span>Nombre</span><input id="nPax" maxlength="80" autocomplete="off" placeholder="Nombre y apellido"></label>
      <div class="phl"><label class="fld"><span>Teléfono (recibe los avisos por SMS)</span><input id="nPh" inputmode="tel" autocomplete="off" maxlength="20" placeholder="(305) 555-0187"></label>
        <label class="fld"><span>Idioma de los SMS</span><select id="nLang"><option value="es">Español</option><option value="en">English</option></select></label></div>
      <h3 class="mt14">Ruta</h3>${placeField('from', 'Recogida')}<div class="swr"><button class="swap" id="nSwap" title="Invertir recogida y destino" aria-label="Invertir recogida y destino">${NIC.swap}</button></div>${placeField('to', 'Destino')}
      <div id="nX"></div>
      <h3 class="mt6">Cuándo</h3><div class="two"><label class="fld"><span>Día</span><select id="nDay"></select></label><label class="fld"><span>Hora de recogida</span><select id="nTime"></select></label></div>
      <div class="note1" id="nEarly"></div>
      <label class="fld"><span>Nota para el conductor</span><textarea id="nNote" maxlength="200" placeholder="Ej.: ayudar con el equipaje"></textarea></label></div>
    <div class="card"><h3>Carro <small id="nQi"></small></h3><div class="tiers" id="nTiers"></div><div id="nQerr"></div>
      <h3 class="mt18">Cómo se paga</h3><div class="pay"><label class="on"><b>Cuenta de la agencia</b><span id="nCredit">Va a la factura mensual</span></label></div>
      <div class="bookbar"><div><small>Total</small><strong id="nTotal">—</strong></div><button class="btn" id="nGo">Reservar</button></div><div id="nErr"></div>
      <div class="note l">Precio cerrado de Cruise. Tu agencia no ve lo que gana el conductor. Cancelar es gratis hasta 1 hora antes.</div></div></div>`;
  $('#nPax').value = NF.pax; $('#nPh').value = NF.phone; $('#nNote').value = NF.note; $('#nLang').value = NF.lang || 'es';
  $('#nLang').addEventListener('change', (e) => { NF.lang = e.target.value; });
  $('#nPax').addEventListener('input', (e) => { NF.pax = e.target.value; });
  $('#nPh').addEventListener('input', (e) => { NF.phone = e.target.value; });
  $('#nPh').addEventListener('blur', (e) => { const f = fmtPhone(e.target.value); if (f !== e.target.value && /^\(\d{3}\)/.test(f)) { e.target.value = f; NF.phone = f; } });
  $('#nNote').addEventListener('input', (e) => { NF.note = e.target.value; });
  ['from', 'to'].forEach((side) => bindPlace(P, side));
  $('#nSwap').addEventListener('click', () => {
    const f = NF.from, t = NF.ftext; NF.from = NF.to; NF.ftext = NF.ttext; NF.to = f; NF.ttext = t;
    $('[data-pl="from"]').value = NF.ftext; $('[data-pl="to"]').value = NF.ttext;
    showAddr('from'); showAddr('to'); drawX(); requote(true);
  });
  $('#nDay').addEventListener('change', (e) => { NF.day = +e.target.value; const e0 = earliestSlot(NF.earliestAt); if (NF.day === e0.i && NF.min < e0.m) NF.min = e0.m; drawWhen(); requote(false); });
  $('#nTime').addEventListener('change', (e) => { NF.min = +e.target.value; drawWhen(); requote(false); });
  $('#nGo').addEventListener('click', () => book(P));
  showAddr('from'); showAddr('to');
  $('[data-pl="from"]').value = NF.ftext; $('[data-pl="to"]').value = NF.ttext;
  drawX(); drawWhen(true); drawTiers(); drawCredit();
  if (NF.from && NF.to && !NF.quote) requote(true);
  /* the earliest time moves with the clock: keep the lists honest */
  const tk = setInterval(() => { if (!alive(P) || document.visibilityState !== 'visible') return; if (ensureSlot()) { drawWhen(); requote(false); $('#nEarly').insertAdjacentHTML('beforeend', ' <b class="gold">Se movió a la hora más pronta.</b>'); } else drawWhen(); }, 30000);
  P.on(() => clearInterval(tk));
  /* a quote lasts a few minutes: refresh it before it expires */
  const qt = setInterval(() => { if (!alive(P) || document.visibilityState !== 'visible' || !NF.quote || NF.qbusy) return; const ex = toDate(NF.quote.expires_at); if (ex && ex.getTime() - Date.now() < 45000) requote(false); }, 15000);
  P.on(() => clearInterval(qt));
};
function drawCredit() {
  const el = $('#nCredit'); if (!el) return;
  const avail = S.billing ? S.billing.credit_available_cents : (S.agency && S.agency.credit_limit_cents != null ? (S.agency.credit_limit_cents - (S.agency.credit_used_cents || 0)) : null);
  el.textContent = 'Va a la factura mensual' + (avail != null ? ` · crédito disponible ${fmt(avail)}` : '');
}
function showAddr(side) {
  const p = NF[side], el = $('#pa-' + side); if (!el) return;
  el.textContent = p && p.address && p.address !== p.title ? p.address : '';
}
function drawX() {
  const x = $('#nX'); if (!x) return;
  x.innerHTML = airPanel() + portPanel();
  const q = $('#alQ');
  if (q) q.addEventListener('input', () => {
    const v = q.value.toLowerCase().trim(), al = (airPlace().airport.airlines || []);
    $$('[data-al]').forEach((b) => { const a = al[+b.dataset.al]; b.style.display = !v || a.name.toLowerCase().includes(v) || String(a.iata || '').toLowerCase() === v || String(a.terminal || '').toLowerCase().includes(v) ? '' : 'none'; });
  });
  $$('[data-al]').forEach((b) => b.addEventListener('click', () => { const a = airPlace().airport.airlines[+b.dataset.al]; NF.airline = a; drawX(); clearErr(); }));
  const fl = $('#nFl'); if (fl) { fl.value = NF.flight; fl.addEventListener('input', () => { NF.flight = fl.value.toUpperCase(); }); fl.addEventListener('blur', () => { fl.value = NF.flight = fl.value.toUpperCase().replace(/\s+/g, ' ').trim(); }); }
  $$('[data-ce]').forEach((b) => b.addEventListener('click', () => {
    const port = portPlace().port, k = b.dataset.ce;
    NF.line = k === '__other' ? { key: '__other', name: 'Otra naviera', terminals: port.other_terminals || [] } : (port.lines || []).find((x) => x.key === k);
    const t = NF.line ? NF.line.terminals || [] : [];
    NF.term = t.length === 1 ? t[0] : null;
    drawX(); clearErr();
  }));
  $$('[data-ct]').forEach((b) => b.addEventListener('click', () => { NF.term = (NF.line.terminals || []).find((t) => t.id === b.dataset.ct) || null; drawX(); clearErr(); }));
  const sh = $('#nShip'); if (sh) { sh.value = NF.ship; sh.addEventListener('input', () => { NF.ship = sh.value; }); }
}
function drawWhen(force) {
  const e = earliestSlot(NF.earliestAt);
  const ds = $('#nDay'), ts = $('#nTime'); if (!ds) return;
  const key = `${e.i}:${e.m}:${NF.day}:${NF.min}:${idxLabel(e.i)}`;
  if (!force && key === ds._key) { drawBook(); return; }
  ds._key = key;
  ds.innerHTML = Array.from({ length: 30 }, (_, k) => e.i + k).map((i) => `<option value="${i}" ${i === NF.day ? 'selected' : ''}>${esc(idxLabel(i))}</option>`).join('');
  const opts = []; for (let m = NF.day === e.i ? e.m : 0; m < 1440; m += 15) opts.push(m);
  if (!opts.includes(NF.min)) NF.min = opts[0];
  ts.innerHTML = opts.map((m) => `<option value="${m}" ${m === NF.min ? 'selected' : ''}>${clk(m)}</option>`).join('');
  $('#nEarly').innerHTML = `Todo es con reserva, mínimo <b>1 hora antes</b>. Lo más pronto ahora: <b>${esc(idxLabel(e.i))} · ${esc(clk(e.m))}</b>.`;
  drawBook();
}
function drawBook() {
  const b = $('#nGo'); if (!b) return;
  const q = NF.quote, t = q && (q.tiers || []).find((x) => x.tier === NF.tier && x.available);
  $('#nTotal').textContent = t ? fmt(t.price_cents) : '—';
  b.textContent = NF.busy ? 'Reservando…' : `Reservar · ${idxLabel(NF.day)} ${clk(NF.min)}`;
  b.disabled = !!NF.busy;
}
function drawTiers() {
  const el = $('#nTiers'); if (!el) return;
  const q = NF.quote;
  $('#nQi').textContent = q && q.distance_miles != null ? `${Number(q.distance_miles).toFixed(1)} mi · ${minTxt(q.duration_minutes)}` : '';
  if (!q) {
    el.innerHTML = NF.qbusy ? '<div class="tier sk"></div>'.repeat(4)
      : QTIERS.map(([k, l, seats]) => `<div class="tier off"><img src="/static/tiers/${k}.png" alt=""><b>${l}</b><em>—</em><span>${seats} puestos</span></div>`).join('');
    $('#nQerr').innerHTML = NF.qerr ? `<div class="err">${esc(NF.qerr)}</div>` : (NF.qbusy ? '' : '<p class="muted xs">Elige recogida y destino para ver el precio de cada carro.</p>');
    drawBook(); return;
  }
  const tiers = q.tiers || [];
  if (!tiers.some((t) => t.tier === NF.tier && t.available)) { const f = tiers.find((t) => t.available); NF.tier = f ? f.tier : null; }
  el.innerHTML = tiers.map((t) => `<button class="tier ${t.tier === NF.tier ? 'on' : ''} ${t.available ? '' : 'off'}" ${t.available ? `data-tier="${esc(t.tier)}"` : `disabled title="${esc(t.note || 'No disponible por ahora')}"`}><img src="${esc(tierImg(t.tier))}" alt=""><b>${esc(t.label || tierLabel(t.tier))}</b><em>${t.available ? esc(fmt(t.price_cents)) : 'No disponible'}</em><span>${esc(t.seats)} puestos</span></button>`).join('');
  $$('[data-tier]', el).forEach((b) => b.addEventListener('click', () => { NF.tier = b.dataset.tier; drawTiers(); }));
  $('#nQerr').innerHTML = NF.qerr ? `<div class="err">${esc(NF.qerr)}</div>` : '';
  el.classList.toggle('dim', !!NF.qbusy);
  drawBook();
}
let qTimer = 0;
function requote(routeChanged) {
  clearTimeout(qTimer);
  if (routeChanged) NF.quote = null;
  NF.qerr = '';
  if (!NF.from || !NF.to) { NF.quote = null; NF.qbusy = false; drawTiers(); return; }
  NF.qbusy = true; drawTiers();
  qTimer = setTimeout(() => fetchQuote(), 250);
}
async function fetchQuote() {
  const seq = ++NF.qseq;
  const body = { pickup: placeOut(NF.from), dropoff: placeOut(NF.to), scheduled_local: wallClock(NF.day, NF.min) };
  try {
    const q = await api('POST', '/agency/quote', body);
    if (!NF || seq !== NF.qseq) return null;
    NF.quote = q; NF.qbusy = false; NF.qerr = '';
    if (q.earliest_at) { NF.earliestAt = q.earliest_at; if (ensureSlot()) { drawWhen(); return fetchQuote(); } drawWhen(); }
    drawTiers();
    return q;
  } catch (e) {
    if (!NF || seq !== NF.qseq) return null;
    NF.qbusy = false; NF.qerr = e.detail; NF.quote = null; drawTiers();
    return null;
  }
}
const placeOut = (p) => ({ address: p.address || p.title, lat: +p.lat, lng: +p.lng });
function clearErr() { const e = $('#nErr'); if (e) e.innerHTML = ''; }
function bindPlace(P, side) {
  const inp = $(`[data-pl="${side}"]`), pf = $('#pf-' + side), dd = pf.querySelector('.pdd');
  let seq = 0, timer = 0, results = [], hl = -1;
  const close = () => { pf.classList.remove('open'); hl = -1; };
  const icon = (r) => (/airport|aeropuerto|\bMIA\b|\bFLL\b|\bBHM\b/i.test(r.title + ' ' + r.subtitle) ? NIC.plane : /port ?miami|port everglades|cruise|puerto/i.test(r.title + ' ' + r.subtitle) ? NIC.ship : NIC.pin);
  const drawDD = (msg) => {
    dd.innerHTML = msg ? `<div class="pmsg">${esc(msg)}</div>` : results.map((r, i) => `<button type="button" role="option" class="${i === hl ? 'hl' : ''}" data-i="${i}">${icon(r)}<div><b>${esc(r.title)}</b><span>${esc(r.subtitle)}</span></div></button>`).join('');
    $$('[data-i]', dd).forEach((b) => b.addEventListener('mousedown', (e) => { e.preventDefault(); pick(results[+b.dataset.i]); }));
    pf.classList.add('open');
  };
  const search = () => {
    const q = inp.value.trim();
    if (q.length < 2) { close(); return; }
    const my = ++seq;
    const other = NF[side === 'from' ? 'to' : 'from'], c = other ? [other.lng, other.lat] : cityCenter();
    api('GET', `/agency/places/search?q=${encodeURIComponent(q)}&lat=${c[1]}&lng=${c[0]}`).then((j) => {
      if (my !== seq || !alive(P) || document.activeElement !== inp) return;
      results = (j && j.results) || []; hl = results.length ? 0 : -1;
      drawDD(results.length ? '' : 'No encontramos esa dirección. Prueba con otro nombre.');
    }).catch((e) => { if (my === seq && alive(P) && document.activeElement === inp) drawDD(e.detail); });
  };
  const pick = async (r) => {
    if (!r) return;
    close(); inp.value = r.title;
    NF[side === 'from' ? 'ftext' : 'ttext'] = r.title;
    const my = ++seq;
    inp.disabled = true;
    try {
      const d = await api('GET', `/agency/places/details?place_id=${encodeURIComponent(r.place_id)}`);
      if (my !== seq || !alive(P)) return;
      const was = NF[side];
      NF[side] = Object.assign({ title: r.title }, d, { title: d.title || r.title });
      if ((was && was.kind) !== NF[side].kind || (was && was.kind === 'air' && was.airport && d.airport && was.airport.code !== d.airport.code)) {
        if ((was && was.kind === 'air') || d.kind === 'air') { NF.airline = null; NF.flight = ''; }
        if ((was && was.kind === 'port') || d.kind === 'port') { NF.line = null; NF.term = null; NF.ship = ''; }
      }
      showAddr(side); drawX(); clearErr(); requote(true);
    } catch (e) {
      if (my !== seq || !alive(P)) return;
      NF[side] = null; showAddr(side);
      $('#nErr').innerHTML = `<div class="err">${esc(e.detail)}</div>`;
    } finally { if (inp.isConnected) inp.disabled = false; }
  };
  inp.addEventListener('input', () => {
    NF[side === 'from' ? 'ftext' : 'ttext'] = inp.value;
    if (NF[side]) { NF[side] = null; showAddr(side); drawX(); requote(true); }
    clearTimeout(timer); timer = setTimeout(search, 250);
  });
  inp.addEventListener('focus', () => { if (!NF[side] && inp.value.trim().length >= 2) search(); else inp.select(); });
  inp.addEventListener('blur', () => { setTimeout(close, 120); });
  inp.addEventListener('keydown', (e) => {
    if (!pf.classList.contains('open') || !results.length) return;
    if (e.key === 'ArrowDown') { e.preventDefault(); hl = (hl + 1) % results.length; drawDD(''); }
    else if (e.key === 'ArrowUp') { e.preventDefault(); hl = (hl - 1 + results.length) % results.length; drawDD(''); }
    else if (e.key === 'Enter') { e.preventDefault(); pick(results[Math.max(0, hl)]); }
    else if (e.key === 'Escape') { close(); }
  });
}
async function book(P) {
  const err = (t) => { $('#nErr').innerHTML = `<div class="err">${esc(t)}</div>`; };
  clearErr();
  if ((NF.pax || '').trim().length < 2) return err('Escribe el nombre del pasajero.');
  const digits = String(NF.phone || '').replace(/\D/g, '');
  if (!(digits.length === 10 || (digits.length === 11 && digits[0] === '1'))) return err('Escribe el teléfono del pasajero con 10 dígitos.');
  if (!NF.from) return err('Elige la recogida de la lista.');
  if (!NF.to) return err('Elige el destino de la lista.');
  if (airSide() && !NF.airline) return err('Elige la aerolínea del pasajero: así sale la terminal.');
  if (portSide() && !NF.line) return err('Elige la naviera del pasajero.');
  if (portSide() && NF.line && NF.line.key !== '__other' && (NF.line.terminals || []).length > 1 && !NF.term) return err('Elige la terminal de su pase de abordar.');
  if (ensureSlot()) { drawWhen(); requote(false); return err('La hora más pronta cambió. Revisa la hora y toca Reservar otra vez.'); }
  if (!NF.tier) return err('Elige el carro.');
  NF.busy = true; drawBook();
  try {
    let q = NF.quote;
    const ex = q && toDate(q.expires_at);
    if (!q || NF.qbusy || (ex && ex.getTime() - Date.now() < 15000)) {
      const was = q && (q.tiers || []).find((t) => t.tier === NF.tier);
      clearTimeout(qTimer);
      q = await fetchQuote();
      if (!q) { NF.busy = false; drawBook(); return; }
      const now = (q.tiers || []).find((t) => t.tier === NF.tier);
      if (!now || !now.available) { NF.busy = false; drawBook(); return err('Ese carro ya no está disponible. Elige otro.'); }
      if (was && now.price_cents !== was.price_cents) { NF.busy = false; drawBook(); return err(`El precio se actualizó a ${fmt(now.price_cents)}. Toca Reservar otra vez para confirmar.`); }
    }
    const body = { quote_id: q.quote_id, tier: NF.tier, pickup: placeOut(NF.from), dropoff: placeOut(NF.to),
      scheduled_local: wallClock(NF.day, NF.min), passenger: { name: NF.pax.trim(), phone: NF.phone.trim(), lang: NF.lang === 'en' ? 'en' : 'es' } };
    const notes = [];
    const as = airSide(), ps = portSide();
    if (as) { body.airport_end = as; body.airline = NF.airline.name; const f = NF.flight.trim(); if (f) body.flight = f; }
    if (ps && NF.line) {
      if (NF.line.key !== '__other') { body.cruise_end = ps; body.cruise_line = NF.line.key; if (NF.term) body.cruise_terminal = NF.term.id; }
      else if (NF.term) notes.push(NF.term.name || 'Terminal ' + NF.term.id);
      if (NF.ship.trim()) body.ship = NF.ship.trim();
    }
    if (NF.note.trim()) notes.push(NF.note.trim());
    if (notes.length) body.note = notes.join(' · ').slice(0, 200);
    const j = await api('POST', '/agency/trips', body);
    const t = j && j.trip;
    NF = null;
    if (t) {
      S.details.set(t.id, t); cacheTrip(t); S.known.set(t.id, { phase: t.phase, drv: t.driver ? t.driver.name : null });
      pushFeed(`<b>${esc((S.user && S.user.name) || agencyName())}</b> reservó #${esc(t.id)} para ${esc(t.passenger && t.passenger.name)} · ${esc(whenText(tripWhen(t)))}`);
      toast('Reserva confirmada', `#${t.id} · ${whenText(tripWhen(t))}`);
      refreshGlobalLists().catch(() => {});
      if (alive(P)) go('viaje', t.id);
    } else if (alive(P)) go('viajes');
  } catch (e) {
    if (!NF) return;
    NF.busy = false; drawBook();
    if (alive(P)) err(e.detail);
  }
}

/* go */
boot();
})();
