/* trip-page util: piezas compartidas: el(), fechas y horas, iconos, Card/Row/Avatar, CarPic, usePage (GET /page), stage, isReservation. Parte de trip-page-Cruise2026.js (chunk escrito a mano, CLAUDE.md #30; ver docs/panel_map.md). */
import{r as React,j as J}from"./vendor-react-DprhJQz-.js";
import{W as apiGet}from"./index-CuQT_62K.js";
function el(type,props,...kids){
 const p=Object.assign({},props||{});const key=p.key;delete p.key;
 const c=kids.filter(k=>k!==undefined);
 if(c.length===1)p.children=c[0];else if(c.length>1)p.children=c;
 return c.length>1?J.jsxs(type,p,key):J.jsx(type,p,key);
}

const GOLD="#E8C547";
const EMPTY={type:"FeatureCollection",features:[]};
// ── Small helpers ─────────────────────────────────────────────────────
const TZ="America/New_York";
const MES=["ene","feb","mar","abr","may","jun","jul","ago","sep","oct","nov","dic"];
function when(d){if(!d)return null;const x=d instanceof Date?d:new Date(d);if(isNaN(x.getTime()))return null;const p=Object.fromEntries(new Intl.DateTimeFormat("en-US",{timeZone:TZ,year:"numeric",month:"numeric",day:"numeric",hour:"numeric",minute:"2-digit",hour12:true}).formatToParts(x).map(q=>[q.type,q.value]));return`${+p.day} ${MES[+p.month-1]} · ${p.hour}:${p.minute} ${p.dayPeriod}`}
const firstName=n=>{const s=String(n||"").trim();return s?s.split(/\s+/)[0]:""};
const TIER={standard:"Standard",sedan:"Standard",economy:"Standard",compact:"Compact",comfort:"Comfort",premium:"Premium",vip:"VIP",electric_pro:"Electric Pro",suv:"SUV",xl:"XL"};
function isReservation(t){const s=t.scheduledAtDate,c=t.createdAt;return!!(s&&c&&s.getTime()-c.getTime()>=3*60e3)}
// Where the trip stands. The panel model folds driver_en_route and a
// reservation with its driver into "accepted"; the server's raw status
// (from /live) tells them apart.
function stage(raw,panel){
 const s=String(raw||"").toLowerCase();
 if(s)return({requested:0,scheduled:0,scheduled_accepted:1,scheduled_active:1,accepted:1,driver_assigned:1,driver_en_route:2,arrived:3,driver_arrived:3,in_trip:4,in_progress:4,completed:5,cancelled:-1,canceled:-1})[s]??null;
 return({requested:0,scheduled:0,accepted:1,driverArrived:3,inProgress:4,completed:5,cancelled:-1})[panel]??0;
}

// ── The page ──────────────────────────────────────────────────────────
const RAW_LABEL={requested:["Buscando conductor","gold"],scheduled:["Reserva sin conductor","gold"],scheduled_accepted:["Conductor asignado","gold"],scheduled_active:["Por empezar","gold"],accepted:["Aceptado","gold"],driver_en_route:["En camino a la recogida","gold"],arrived:["Llegó a la recogida","gold"],in_trip:["En viaje","gold"],completed:["Terminado",""],cancelled:["Cancelado","dim"]};
const COURTESY=["platform_courtesy","dispatch_courtesy","review_test"];
const LANG={es:"Español",en:"Inglés"};
const money=v=>v==null||!isFinite(Number(v))?"—":"$"+Number(v).toLocaleString("en-US",{minimumFractionDigits:2,maximumFractionDigits:2});
const initials=n=>String(n||"").trim().split(/\s+/).slice(0,2).map(w=>w[0]||"").join("").toUpperCase()||"?";
// guard-pin trip_page_refetch: the page data is read again with every change
// the trip's Firestore mirror brings (status, driver) and every status the
// /live poll sees, so the timeline never waits for a reload.
function usePage(id,raw,mirror){
 const[page,setPage]=React.useState(null),[err,setErr]=React.useState(null),[tick,setTick]=React.useState(0),fails=React.useRef(0);
 // A phone on a weak signal (owner 2026-11-18): keep the skeleton and ask
 // again; the old cards come back only after three misses in a row.
 React.useEffect(()=>{if(!(id>0))return;let off=false,t=0;
  apiGet(`/admin/trips/${id}/page`,{retry:{maxAttempts:2}}).then(d=>{if(!off){fails.current=0;setPage(d);setErr(null)}}).catch(e=>{if(off)return;fails.current++;if(fails.current>=3)setErr(e instanceof Error?e.message:String(e));t=setTimeout(()=>setTick(x=>x+1),Math.min(15e3,2e3*fails.current))});
  return()=>{off=true;clearTimeout(t)}},[id,raw,mirror,tick]);
 return{page,err,reload:()=>setTick(x=>x+1)};
}

const Card=({title,right,children})=>el("section",{className:"tp-card"},title?el("h3",{className:"tp-h3"},title,right||null):null,children);
const Row=(k,v,cls)=>el("div",{className:"tp-kv"+(cls?" "+cls:""),key:k},el("span",null,k),el("b",null,v));

function Avatar({p}){return p&&p.photo_url?el("img",{className:"tp-av",src:p.photo_url,alt:""}):el("span",{className:"tp-av"},initials(p&&p.name))}

// ── Modern page helpers (owner 2026-12-14) ───────────────────────────
const BLUE="#3B82F6",GREEN="#34C759";
const WD={Sun:"dom",Mon:"lun",Tue:"mar",Wed:"mié",Thu:"jue",Fri:"vie",Sat:"sáb"};
function zparts(v,zone){if(!v)return null;const d=v instanceof Date?v:new Date(v);if(isNaN(d.getTime()))return null;try{return Object.fromEntries(new Intl.DateTimeFormat("en-US",{timeZone:zone||TZ,year:"numeric",month:"numeric",day:"numeric",weekday:"short",hour:"numeric",minute:"2-digit",hour12:true,timeZoneName:"short"}).formatToParts(d).map(q=>[q.type,q.value]))}catch(e){console.warn("[TripPage] hour in zone failed",zone,e);return null}}
function clock(v,zone){const p=zparts(v,zone);return p?`${p.hour}:${p.minute} ${p.dayPeriod}`:null}
function dayClock(v,zone){const p=zparts(v,zone);if(!p)return null;const k=x=>x?`${x.year}-${x.month}-${x.day}`:"";const n=zparts(new Date(),zone),y=zparts(new Date(Date.now()-864e5),zone),m=zparts(new Date(Date.now()+864e5),zone);
 const day=k(p)===k(n)?"hoy":k(p)===k(y)?"ayer":k(p)===k(m)?"mañana":`${WD[p.weekday]||p.weekday} ${+p.day} ${MES[+p.month-1]}`;return`${day} · ${p.hour}:${p.minute} ${p.dayPeriod} ${p.timeZoneName}`}
function dur(s){if(s==null||!isFinite(s)||s<0)return null;if(s<60)return`${Math.round(s)} s`;const m=Math.round(s/60);if(m<60)return`${m} min`;const h=Math.floor(m/60),r=m%60;return r?`${h} h ${r} min`:`${h} h`}
function ago(ms){const s=Math.max(0,Math.round(ms/1000));if(s<60)return`hace ${s} s`;const m=Math.round(s/60);if(m<60)return`hace ${m} min`;const h=Math.round(m/60);return h<48?`hace ${h} h`:`hace ${Math.round(h/24)} d`}
const shortName=n=>{const b=String(n||"").trim().split(/\s+/).filter(Boolean);return b.length>1?`${b[0]} ${b[b.length-1][0].toUpperCase()}.`:(b[0]||"")};
const ICONS={
 chev:'<path d="M9 6l6 6-6 6"/>',check:'<path d="M5 12.5l4.5 4.5L19 7.5"/>',x:'<path d="M6 6l12 12M18 6L6 18"/>',
 phone:'<path d="M5 4h4l2 5-2.5 1.5a11 11 0 005 5L15 13l5 2v4a1 1 0 01-1 1A16 16 0 014 5a1 1 0 011-1z"/>',
 msg:'<path d="M4 5h16v11H9l-5 4z"/><path d="M8 9.5h8M8 12.5h5"/>',chat:'<path d="M4 5h16v11H9l-5 4z"/>',
 user:'<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0116 0"/>',plus:'<path d="M12 5v14M5 12h14"/>',minus:'<path d="M5 12h14"/>',
 expand:'<path d="M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5"/>',follow:'<path d="M12 3l7 18-7-4-7 4z"/>',
 doc:'<path d="M6 3h8l4 4v14H6z"/><path d="M14 3v4h4M9 12h6M9 16h6"/>',dots:'<circle cx="5" cy="12" r="1.2"/><circle cx="12" cy="12" r="1.2"/><circle cx="19" cy="12" r="1.2"/>',
 swap:'<path d="M7 4L3 8l4 4M3 8h14M17 20l4-4-4-4M21 16H7"/>',xc:'<circle cx="12" cy="12" r="8.5"/><path d="M9 9l6 6M15 9l-6 6"/>',
 refund:'<path d="M4 9h11a5 5 0 010 10H8"/><path d="M8 5L4 9l4 4"/>',pencil:'<path d="M4 20h4L19 9l-4-4L4 16z"/><path d="M13.5 6.5l4 4"/>',
 download:'<path d="M12 4v11M7 10l5 5 5-5M5 20h14"/>',send:'<path d="M21 3L10 14M21 3l-7 18-4-7-7-4z"/>',
 receipt:'<path d="M6 3h12v18l-3-2-3 2-3-2-3 2z"/><path d="M9 8h6M9 12h6"/>',up:'<path d="M12 19V5M6 11l6-6 6 6"/>',
 lock:'<rect x="5" y="10.5" width="14" height="9.5" rx="2"/><path d="M8 10.5V7.5a4 4 0 018 0v3"/>',arrowr:'<path d="M5 12h14M13 6l6 6-6 6"/>',
 wallet:'<path d="M4 7h14a2 2 0 012 2v9H4z"/><path d="M4 7V5h12v2M15 12.5h2"/>',card:'<rect x="3" y="5.5" width="18" height="13" rx="2.5"/><path d="M3 10h18M7 15h4"/>',
 gift:'<rect x="4" y="9" width="16" height="11" rx="1.5"/><path d="M12 9v11M4 13h16M12 9c-2-4-6-4-6-1.5S10 9 12 9zm0 0c2-4 6-4 6-1.5S14 9 12 9z"/>',
 anchor:'<circle cx="12" cy="5" r="2"/><path d="M12 7v14M5 12H3a9 9 0 0018 0h-2M8.5 10.5h7"/>',crown:'<path d="M3 8l4.5 4L12 5l4.5 7L21 8l-2 11H5z"/>',
 plane:'<path d="M2.5 13.5l7.5-2.2V5.5a2 2 0 014 0v5.8l7.5 2.2v2l-7.5-1.5v4l2.2 1.6V21L12 20l-4.2 1v-1.4l2.2-1.6v-4l-7.5 1.5z"/>',
 info:'<circle cx="12" cy="12" r="9"/><path d="M12 11v6M12 7.5h.01"/>',wheel:'<circle cx="12" cy="12" r="8.5"/><circle cx="12" cy="12" r="2.2"/><path d="M3.8 10.5L9.8 12M14.2 12l6-1.5M12 14.2V20.5"/>'};
const Ico=({n,s})=>el("svg",{viewBox:"0 0 24 24",fill:"none",stroke:"currentColor",strokeWidth:1.8,strokeLinecap:"round",strokeLinejoin:"round",width:s,height:s,"aria-hidden":"true",focusable:"false",dangerouslySetInnerHTML:{__html:ICONS[n]||""}});
const TIER_KEYS=["standard","compact","electric_pro","premium","vip"];
function CarPic({tier,w}){
 const[bad,setBad]=React.useState(false);const f=TIER_KEYS.includes(tier)?tier:"standard";
 React.useEffect(()=>setBad(false),[f]);
 return el("span",{className:"tq-carimg",style:{width:w},"aria-hidden":"true"},!bad?el("img",{src:`/static/tiers/${f}.png`,alt:"",decoding:"async",onError:()=>{console.warn(`[TripPage] car picture ${f} did not load`);setBad(true)}}):
  el("svg",{viewBox:"0 0 76 30",width:w},el("path",{d:"M5 22 L5 18 Q5 15 9 14.5 L20 13.5 L28 7 Q30 5.5 33 5.5 L47 5.5 Q50 5.5 52.5 8 L58 13.5 L66 14.8 Q70 15.5 70 19 L70 22 Z",fill:"#3a3a46"}),el("circle",{cx:19,cy:22.5,r:5,fill:"#111"}),el("circle",{cx:58,cy:22.5,r:5,fill:"#111"})));
}
const PageCtx=React.createContext(null);
export{el,GOLD,EMPTY,when,firstName,TIER,isReservation,stage,COURTESY,money,initials,usePage,Card,Row,BLUE,GREEN,clock,dayClock,dur,ago,shortName,Ico,CarPic,PageCtx};
