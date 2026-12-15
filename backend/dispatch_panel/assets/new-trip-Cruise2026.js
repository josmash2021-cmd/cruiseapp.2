/*! guard-pin panel_new_trip_page: "Nuevo viaje" moderno (dueño 2026-12-14, dibujo https://claude.ai/artifact/MVByLnLnTB4xhuuj689Bdt) - chunk escrito a mano, sin fuente React (CLAUDE.md #30). Lo monta CreateTripScreen (index-B68rRA9U.js); si no carga o falla se ve el formulario de antes (CreateTripClassic). Dos columnas: los pasos numerados (pasajero, ruta, cuándo, categoría, conductor, pago, notas) y a la derecha el mapa y el dinero siempre a la vista. Mismo contrato que el formulario viejo: POST /admin/trips/quote (cotiza solo mientras llenas) y POST /admin/trips con los mismos campos, más la parada. Datos nuevos: GET /admin/new-trip/rider/{id} y GET /admin/new-trip/drivers (routers/admin_new_trip.py). Crear pasajero = POST /admin/riders; aprobarlo sin ID = PATCH /admin/verifications/{id} (#101). Aeropuerto (#85) y puerto como chip, una terminal por viaje. La hora de una reserva es la del lugar de recogida (#68). Nunca la ubicación de un pasajero (#67). */
import{r as React,j as J,y as useNavigate,w as useLocation}from"./vendor-react-DprhJQz-.js";
import{W as apiGet,L as apiPost,a8 as apiPatch,F as toast}from"./index-CuQT_62K.js";
import{m as mapboxgl}from"./vendor-mapbox-ComAnvan.js";
import{N as navyStyle,a as applyNavyGold,r as refineRoads,h as hideTraffic}from"./mapNavyGold-CiIxy5Vj.js";
import{m as getMapboxToken}from"./mapboxToken-DDoCRQix.js";
import{useLocalZone,wallToIso,zoneAbbr,formatInZone}from"./local-zone-Cruise2026.js";

const RiderCardPickerLazy=React.lazy(()=>import("./rider-cards-Cruise2026.js").then(m=>({default:m.RiderCardPicker})));

function el(type,props,...kids){
 const p=Object.assign({},props||{});const key=p.key;delete p.key;
 const c=kids.filter(k=>k!==undefined);
 if(c.length===1)p.children=c[0];else if(c.length>1)p.children=c;
 return c.length>1?J.jsxs(type,p,key):J.jsx(type,p,key);
}
const frag=(items)=>items.map((c,i)=>J.jsx(React.Fragment,{children:c},i));

const GOLD="#E8C547";
const TIERS=[{key:"standard",label:"Standard"},{key:"compact",label:"Compact"},{key:"electric_pro",label:"Electric Pro"},{key:"premium",label:"Premium"},{key:"vip",label:"VIP"}];
const TIER_LABEL=Object.fromEntries(TIERS.map(t=>[t.key,t.label]));
// services/vehicle_tiers._REQUEST_RULE: which cars a request is offered to.
const REQ_RULE={standard:["standard","compact"],compact:["compact"],electric_pro:["electric_pro"],premium:["premium","vip"],vip:["vip"]};
const LEGACY={sedan:"standard",comfort:"standard",economy:"standard",suv:"compact",suv_xl:"premium",black:"vip",luxury:"vip"};
const TIP_MAX=100;
// guard-pin vip_share_policy (owner 2026-12-14): the driver's % of a new
// trip — 70 %, 60 % when the price before promotions is over $60; a VIP
// 60-70 % (65 suggested) and created here it counts as approved. The quote
// sends the server's numbers (share_policy); these are the fallback. The %
// is ALWAYS sent (the server's default is no longer 90).
const SHARE_POLICY_DEFAULT={standard_percent:70,high_fare_percent:60,high_fare_above_cents:6000,vip_min_percent:60,vip_max_percent:70,vip_suggested_percent:65};
const DRAFT_KEY="cruise-new-trip-draft-v1",RECENT_KEY="cruise-new-trip-recent-v1",DRAFT_TTL_MS=12*3600e3;
const EMPTY={type:"FeatureCollection",features:[]};

const CSS=`
.nt-page{display:flex;flex-direction:column;gap:18px;min-width:0;color:#EDEDF2;font:400 14px/1.45 Inter,system-ui,sans-serif}
.nt-top{display:flex;align-items:center;gap:12px;flex-wrap:wrap}
.nt-back{width:36px;height:36px;border-radius:10px;background:#1C1C24;border:1px solid rgba(255,255,255,.06);color:#ddd;display:grid;place-items:center;cursor:pointer;font:600 16px Inter,system-ui,sans-serif}
.nt-back:hover{background:#23232D}
.nt-top h1{margin:0;font:700 22px Inter,system-ui,sans-serif;color:#fff}
.nt-sub{color:rgba(255,255,255,.55);font-size:12.5px}
.nt-saved{margin-left:auto;color:rgba(255,255,255,.35);font-size:12px;display:flex;gap:10px;align-items:center}
.nt-saved button{background:none;border:0;padding:0;color:rgba(255,255,255,.55);font:600 12px Inter,system-ui,sans-serif;cursor:pointer;text-decoration:underline}
.nt-grid{display:grid;grid-template-columns:minmax(0,1fr) 470px;gap:22px;align-items:start}
@media(max-width:1240px){.nt-grid{grid-template-columns:minmax(0,1fr) 390px}}
@media(max-width:960px){.nt-grid{grid-template-columns:minmax(0,1fr)}}
.nt-col{display:flex;flex-direction:column;gap:14px;min-width:0}
.nt-card{background:#1C1C24;border:1px solid rgba(255,255,255,.06);border-radius:18px;padding:16px 18px;min-width:0}
.nt-card.err{border-color:rgba(255,120,100,.45)}
.nt-hd{display:flex;align-items:center;gap:10px;margin-bottom:12px;min-width:0}
.nt-num{width:24px;height:24px;border-radius:50%;background:rgba(232,197,71,.14);color:${GOLD};font:800 12px Inter,system-ui,sans-serif;display:grid;place-items:center;flex:none}
.nt-num.ok{background:${GOLD};color:#111}
.nt-hd h3{margin:0;font:700 15px Inter,system-ui,sans-serif;color:#fff}
.nt-opt{color:rgba(255,255,255,.38);font-size:12px}
.nt-right{margin-left:auto;font:600 12.5px Inter,system-ui,sans-serif;color:${GOLD};background:none;border:0;cursor:pointer;padding:0;white-space:nowrap}
.nt-right:disabled{cursor:default;opacity:.9}
.nt-rider,.nt-drv{display:flex;align-items:center;gap:12px;background:#23232D;border-radius:14px;padding:10px 12px;min-width:0}
.nt-av{width:40px;height:40px;border-radius:50%;background:#3a3a46;display:grid;place-items:center;font:800 14px Inter,system-ui,sans-serif;color:${GOLD};flex:none;object-fit:cover;overflow:hidden}
.nt-av.sm{width:36px;height:36px;font-size:13px}
.nt-grow{flex:1;min-width:0}
.nt-n{font-weight:700;color:#fff;display:flex;align-items:center;gap:8px;flex-wrap:wrap}
.nt-s{color:rgba(255,255,255,.55);font-size:12.5px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.nt-pill{font:700 11px Inter,system-ui,sans-serif;border-radius:999px;padding:2px 8px;white-space:nowrap}
.nt-pill.ok{background:rgba(52,199,89,.14);color:#58d27a}
.nt-pill.gold{background:rgba(232,197,71,.14);color:${GOLD}}
.nt-pill.grey{background:#2a2a34;color:#bbb}
.nt-pill.warn{background:rgba(255,154,122,.14);color:#FF9A7A}
.nt-chips{display:flex;gap:8px;flex-wrap:wrap;margin-top:10px;align-items:center}
.nt-chip{background:#2a2a34;border:0;border-radius:999px;padding:5px 11px;font:500 12px Inter,system-ui,sans-serif;color:#ddd;display:inline-flex;gap:6px;align-items:center;cursor:default;max-width:100%}
.nt-chip.btn{cursor:pointer}
.nt-chip.btn:hover{background:#33333f}
.nt-chip.g{background:rgba(232,197,71,.12);color:${GOLD};cursor:pointer}
.nt-chip.g:hover{background:rgba(232,197,71,.2)}
.nt-chip img{width:16px;height:16px;border-radius:4px;background:#fff;object-fit:cover}
.nt-link{color:${GOLD};font:600 12.5px Inter,system-ui,sans-serif;background:none;border:0;padding:0;cursor:pointer}
.nt-link.dim{color:rgba(255,255,255,.55)}
.nt-search{width:100%;box-sizing:border-box;height:42px;border-radius:12px;border:1px solid rgba(255,255,255,.1);background:#23232D;color:#fff;padding:0 14px;font:500 14px Inter,system-ui,sans-serif;outline:none}
.nt-search:focus{border-color:rgba(232,197,71,.5)}
.nt-list{margin-top:6px;border:1px solid rgba(255,255,255,.08);background:#17171E;border-radius:12px;overflow:hidden}
.nt-li{display:flex;width:100%;align-items:center;gap:10px;padding:9px 12px;background:none;border:0;color:#fff;text-align:left;cursor:pointer;font:500 13px Inter,system-ui,sans-serif}
.nt-li:hover{background:#23232D}
.nt-li+.nt-li{border-top:1px solid rgba(255,255,255,.05)}
.nt-hint{color:rgba(255,255,255,.45);font-size:12px;margin-top:6px}
.nt-error{color:#FF9A7A;font-size:12px;margin-top:6px}
.nt-ann{color:rgba(255,255,255,.5);font-size:12px;margin-top:8px}
.nt-rail{position:relative;padding-left:30px}
.nt-rail:before{content:"";position:absolute;left:9px;top:24px;bottom:24px;width:2px;background:linear-gradient(${GOLD},#fff);opacity:.75}
.nt-stop{position:relative;margin-bottom:10px}
.nt-stop:last-child{margin-bottom:0}
.nt-ring{position:absolute;left:-30px;top:13px;width:20px;height:20px;border-radius:50%;border:3px solid ${GOLD};background:#1C1C24;display:grid;place-items:center;box-sizing:border-box}
.nt-ring.w{border-color:#fff}
.nt-ring.s{border-color:${GOLD};width:16px;height:16px;left:-28px;top:15px;border-width:2.5px}
.nt-ring i{width:6px;height:6px;border-radius:50%;background:${GOLD}}
.nt-field{position:relative;background:#23232D;border:1px solid transparent;border-radius:12px;padding:8px 12px;min-width:0}
.nt-field.on{border-color:rgba(232,197,71,.5)}
.nt-field.bad{border-color:rgba(255,120,100,.5)}
.nt-field .l{color:rgba(255,255,255,.38);font:600 11px Inter,system-ui,sans-serif;letter-spacing:.04em;display:flex;justify-content:space-between}
.nt-field .l button{background:none;border:0;color:rgba(255,255,255,.45);cursor:pointer;font:600 11px Inter,system-ui,sans-serif;padding:0}
.nt-field .v{font-weight:600;color:#fff;cursor:text;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;min-height:21px}
.nt-field .v small{color:rgba(255,255,255,.55);font-weight:400;font-size:13px}
.nt-field input,.nt-field textarea{width:100%;box-sizing:border-box;background:transparent;border:0;outline:none;color:#fff;font:600 14px Inter,system-ui,sans-serif;padding:0;min-height:21px}
.nt-field input::placeholder,.nt-field textarea::placeholder{color:rgba(255,255,255,.3);font-weight:500}
.nt-sugs{position:absolute;left:0;right:0;top:calc(100% + 4px);z-index:30;border:1px solid rgba(255,255,255,.1);background:#17171E;border-radius:12px;overflow:hidden;box-shadow:0 14px 34px rgba(0,0,0,.5)}
.nt-actions{display:flex;gap:16px;margin-top:10px;padding-left:30px}
.nt-seg{display:inline-flex;background:#23232D;border-radius:12px;padding:3px;gap:2px}
.nt-seg button{padding:7px 16px;border-radius:9px;border:0;background:none;font:600 13.5px Inter,system-ui,sans-serif;color:rgba(255,255,255,.55);cursor:pointer}
.nt-seg button.on{background:${GOLD};color:#111}
.nt-row{display:flex;gap:12px;align-items:center;flex-wrap:wrap}
.nt-when{display:flex;flex-wrap:wrap;gap:12px;align-items:flex-start;margin-top:12px}
.nt-dt{height:42px;border-radius:12px;border:1px solid rgba(255,255,255,.1);background:#23232D;color:#fff;padding:0 12px;font:600 14px Inter,system-ui,sans-serif;color-scheme:dark}
.nt-tiers{display:grid;grid-template-columns:repeat(5,minmax(0,1fr));gap:10px}
@media(max-width:1380px){.nt-tiers{grid-template-columns:repeat(3,minmax(0,1fr))}}
@media(max-width:560px){.nt-tiers{grid-template-columns:repeat(2,minmax(0,1fr))}}
.nt-tier{background:#23232D;border:1.5px solid transparent;border-radius:14px;padding:10px 8px 9px;text-align:center;cursor:pointer;color:#fff;font-family:Inter,system-ui,sans-serif;min-width:0}
.nt-tier:hover{border-color:rgba(255,255,255,.14)}
.nt-tier svg{height:34px;width:76px;max-width:100%;margin:2px auto 4px;display:block}
.nt-tier img{height:34px;max-width:100%;object-fit:contain;margin:2px auto 4px;display:block}
.nt-tier .t{font-weight:700;font-size:13px}
.nt-tier .p{font-weight:800;font-size:15px;min-height:22px}
.nt-tier .p s{color:rgba(255,255,255,.4);font-weight:500;font-size:11.5px;margin-right:4px}
.nt-tier .e{color:rgba(255,255,255,.55);font-size:11.5px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.nt-tier.on{border-color:${GOLD};background:rgba(232,197,71,.07)}
.nt-tier.off{opacity:.45}
.nt-tier.off.on{opacity:.8}
.nt-tier.stale .p{opacity:.45}
.nt-drvs{display:flex;flex-direction:column;gap:8px}
.nt-drv{cursor:pointer;border:0;text-align:left;width:100%;color:#fff;font-family:Inter,system-ui,sans-serif}
.nt-drv:hover{background:#2a2a35}
.nt-drv.on{outline:1.5px solid ${GOLD}}
.nt-drv:disabled{cursor:not-allowed;opacity:.62}
.nt-dot{width:8px;height:8px;border-radius:50%;background:#34C759;display:inline-block;margin-right:5px;vertical-align:1px}
.nt-dot.off{background:#6b6b76}
.nt-money{display:grid;grid-template-columns:1fr 1fr;gap:10px;margin-top:12px}
@media(max-width:560px){.nt-money{grid-template-columns:1fr}}
.nt-pct{margin-top:14px;display:flex;justify-content:space-between;align-items:baseline}
.nt-pct span{color:rgba(255,255,255,.55)}
.nt-pct b{font:800 16px Inter,system-ui,sans-serif;color:#fff}
.nt-range{width:100%;margin:8px 0 2px;accent-color:${GOLD};height:6px;cursor:pointer}
.nt-scale{display:flex;justify-content:space-between;color:rgba(255,255,255,.35);font-size:11px}
.nt-box{background:#14141A;border:1px solid rgba(255,255,255,.06);border-radius:12px;padding:10px 12px;font-size:12.5px;color:#cfcfd8;margin-top:12px}
.nt-box.gold{border-color:rgba(232,197,71,.3);background:rgba(232,197,71,.06);color:#e9d99a}
.nt-box.warn{border-color:rgba(255,154,122,.4);background:rgba(255,154,122,.08);color:#FFC3B0}
.nt-box b{color:#fff}
.nt-notes{width:100%;box-sizing:border-box;min-height:64px;resize:vertical;background:#23232D;border:1px solid transparent;border-radius:12px;padding:10px 12px;color:#fff;font:500 14px Inter,system-ui,sans-serif;outline:none}
.nt-notes:focus{border-color:rgba(232,197,71,.5)}
.nt-side{position:sticky;top:16px;display:flex;flex-direction:column;gap:12px;min-width:0}
@media(max-width:960px){.nt-side{position:static}}
.nt-map{position:relative;height:300px;border-radius:18px;overflow:hidden;border:1px solid rgba(255,255,255,.06);background:#0f1626}
.nt-map>.nt-canvas{position:absolute;inset:0}
.nt-tag{position:absolute;left:12px;top:12px;z-index:2;background:rgba(14,14,19,.88);border:1px solid rgba(255,255,255,.08);border-radius:999px;padding:5px 11px;font:700 12.5px Inter,system-ui,sans-serif;color:#fff;pointer-events:none}
.nt-maphint{position:absolute;inset:0;display:grid;place-items:center;pointer-events:none;z-index:2}
.nt-maphint span{background:rgba(20,20,26,.88);border-radius:999px;padding:7px 14px;font:500 12px Inter,system-ui,sans-serif;color:#9a9aa4}
.nt-mring{width:18px;height:18px;border-radius:50%;box-sizing:border-box;background:#0f1626;display:grid;place-items:center;box-shadow:0 2px 8px rgba(0,0,0,.5)}
.nt-mring.pick{border:3.5px solid ${GOLD}}
.nt-mring.pick::after{content:"";width:5px;height:5px;border-radius:50%;background:${GOLD}}
.nt-mring.stop{border:3px solid ${GOLD};width:15px;height:15px}
.nt-mring.drop{border:3.5px solid #fff}
.nt-sum{background:#1C1C24;border:1px solid rgba(255,255,255,.06);border-radius:18px;padding:16px 18px}
.nt-r{display:flex;justify-content:space-between;gap:12px;padding:6px 0;color:#d9d9e0}
.nt-r b{color:#fff;text-align:right;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.nt-r.tot{border-top:1px solid rgba(255,255,255,.06);margin-top:6px;padding-top:10px;font-size:15px}
.nt-r.gold b{color:${GOLD}}
.nt-r.sm{font-size:12.5px;color:rgba(255,255,255,.55);padding-top:0}
.nt-cta{margin-top:14px;width:100%;border:0;background:linear-gradient(#FBE47A,${GOLD});color:#111;font:800 15px Inter,system-ui,sans-serif;text-align:center;border-radius:14px;padding:14px;box-shadow:0 6px 20px rgba(232,197,71,.25);cursor:pointer}
.nt-cta:disabled{opacity:.5;cursor:not-allowed;box-shadow:none}
.nt-fine{color:rgba(255,255,255,.4);font-size:11.5px;text-align:center;margin-top:8px}
.nt-todo{margin-top:12px;display:flex;flex-direction:column;gap:4px;font-size:12px;color:#FF9A7A}
.nt-spin{width:14px;height:14px;border-radius:50%;border:2px solid rgba(232,197,71,.3);border-top-color:${GOLD};display:inline-block;animation:ntspin .8s linear infinite;vertical-align:-2px;margin-right:6px}
@keyframes ntspin{to{transform:rotate(360deg)}}
.nt-pop{position:absolute;z-index:40;margin-top:6px;min-width:280px;max-width:min(420px,92vw);max-height:340px;overflow:auto;background:#17171E;border:1px solid rgba(255,255,255,.1);border-radius:14px;padding:8px;box-shadow:0 14px 34px rgba(0,0,0,.55)}
.nt-pop h5{margin:4px 6px 8px;font:700 12px Inter,system-ui,sans-serif;color:rgba(255,255,255,.55);letter-spacing:.04em}
.nt-opt-row{display:flex;align-items:center;gap:10px;width:100%;padding:8px;border-radius:10px;background:none;border:0;color:#fff;text-align:left;cursor:pointer;font:600 13px Inter,system-ui,sans-serif}
.nt-opt-row:hover{background:#23232D}
.nt-opt-row.on{background:rgba(232,197,71,.12);color:${GOLD}}
.nt-opt-row img,.nt-opt-row i{width:26px;height:26px;border-radius:7px;background:#fff;object-fit:cover;flex:none;display:grid;place-items:center;font-style:normal;color:#111}
.nt-opt-row small{display:block;color:rgba(255,255,255,.5);font-weight:500;font-size:11.5px}
.nt-terms{display:flex;flex-wrap:wrap;gap:6px;padding:2px 8px 8px 44px}
.nt-terms button{border:1px solid rgba(255,255,255,.14);background:none;color:#ddd;border-radius:999px;padding:3px 10px;font:600 12px Inter,system-ui,sans-serif;cursor:pointer}
.nt-terms button.on{border-color:${GOLD};color:${GOLD}}
.nt-form{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-top:10px}
.nt-form input{height:40px;border-radius:10px;border:1px solid rgba(255,255,255,.1);background:#23232D;color:#fff;padding:0 12px;font:500 13.5px Inter,system-ui,sans-serif;outline:none;min-width:0}
.nt-form input:focus{border-color:rgba(232,197,71,.5)}
.nt-btn{height:38px;padding:0 14px;border-radius:11px;border:1px solid rgba(255,255,255,.14);background:transparent;color:#fff;font:600 13px Inter,system-ui,sans-serif;cursor:pointer}
.nt-btn:hover{background:#23232D}
.nt-btn.gold{background:${GOLD};border-color:${GOLD};color:#111}
.nt-btn:disabled{opacity:.5;cursor:not-allowed}
.nt-ov{position:fixed;inset:0;z-index:1000;background:rgba(0,0,0,.6);display:grid;place-items:center;padding:16px}
.nt-dlg{width:min(480px,100%);background:#17171E;border:1px solid #2a2a33;border-radius:18px;padding:18px;box-shadow:0 20px 60px rgba(0,0,0,.6);max-height:90vh;overflow:auto}
.nt-dlg h2{margin:0 0 12px;font:700 17px Inter,system-ui,sans-serif;color:#fff}
.nt-foot{display:flex;justify-content:flex-end;gap:8px;margin-top:16px}
/* Teléfono y tableta (dedo, sin menú lateral): toques de 40 px; el campo entero abre la dirección. */
@media (max-width:1023px){
.nt-back{width:40px;height:40px}
.nt-seg button{min-height:40px;padding-top:0;padding-bottom:0}
.nt-btn{min-height:40px}
.nt-search{min-height:44px}
.nt-chip.btn{min-height:40px;padding:0 14px}
.nt-saved button,.nt-right,.nt-link{padding-top:13px;padding-bottom:13px;margin-top:-13px;margin-bottom:-13px}
.nt-field .v::before{content:"";position:absolute;inset:0}
.nt-field .l button{position:relative;z-index:1;padding:10px 0 10px 12px;margin:-10px 0}
.nt-range{height:28px}
.nt-ov{padding:max(12px,env(safe-area-inset-top,0px)) 12px max(12px,env(safe-area-inset-bottom,0px))}
}
@media (max-width:640px){
.nt-hd{flex-wrap:wrap;row-gap:4px}
.nt-dlg{padding:16px 14px}
.nt-foot{flex-wrap:wrap}
}
`;
function ensureCss(){
 if(typeof document==="undefined")return;
 if(!document.getElementById("nt-mapbox-css")){const l=document.createElement("link");l.id="nt-mapbox-css";l.rel="stylesheet";l.href=new URL("./vendor-mapbox-EidcXNcp.css",import.meta.url).href;document.head.appendChild(l)}
 if(!document.getElementById("nt-css")){const s=document.createElement("style");s.id="nt-css";s.textContent=CSS;document.head.appendChild(s)}
}

// ── Small helpers ─────────────────────────────────────────────────────────
const money=c=>c==null||!isFinite(Number(c))?"—":"$"+(Number(c)/100).toLocaleString("en-US",{minimumFractionDigits:2,maximumFractionDigits:2});
const numOf=v=>{const n=Number(String(v==null?"":v).replace(",",".").trim());return String(v==null?"":v).trim()===""?null:Number.isFinite(n)?n:NaN};
const okPoint=p=>p!=null&&Number.isFinite(p.lat)&&Number.isFinite(p.lng)&&Math.abs(p.lat)<=90&&Math.abs(p.lng)<=180&&!(p.lat===0&&p.lng===0);
const personName=r=>!r?"":(`${r.first_name||""} ${r.last_name||""}`.trim()||String(r.phone||""));
const shortName=r=>{const f=String(r&&r.first_name||"").trim(),l=String(r&&r.last_name||"").trim();return f?(l?`${f} ${l[0].toUpperCase()}.`:f):personName(r)};
const firstWord=s=>String(s||"").trim().split(/\s+/)[0]||"";
const initials=n=>String(n||"").trim().split(/\s+/).slice(0,2).map(w=>w[0]||"").join("").toUpperCase()||"?";
const phoneFmt=p=>{const d=String(p||"").replace(/\D/g,"");return d.length===11&&d[0]==="1"?`+1 (${d.slice(1,4)}) ${d.slice(4,7)}-${d.slice(7)}`:d.length===10?`(${d.slice(0,3)}) ${d.slice(3,6)}-${d.slice(6)}`:String(p||"")};
const normTier=v=>{const k=String(v||"").trim().toLowerCase().replace(/[\s-]+/g,"_");return TIER_LABEL[k]?k:(LEGACY[k]||"standard")};
const carTakes=(car,req)=>(REQ_RULE[req]||[req]).includes(normTier(car));
const errText=e=>e&&typeof e.message==="string"&&e.message!==""?e.message:"No se pudo completar. Reintenta.";
const splitPlace=a=>{const s=String(a||"");const i=s.indexOf(",");return i<0?[s,""]:[s.slice(0,i),s.slice(i+1).trim().replace(/,\s*(United States|USA)$/i,"")]};
function readJson(k){try{const v=localStorage.getItem(k);return v?JSON.parse(v):null}catch{return null}}
function writeJson(k,v){try{if(v==null)localStorage.removeItem(k);else localStorage.setItem(k,JSON.stringify(v))}catch{}}
// "Recientes" keeps only {id, name:"Nombre I."} — never a phone, an email
// or the full surname; the rest comes from the server when one is picked.
const recentOf=r=>r&&typeof r.id==="number"?{id:r.id,name:String(r.name||shortName(r)).slice(0,40)}:null;
function readRecent(){const r=readJson(RECENT_KEY);return Array.isArray(r)?r.map(recentOf).filter(Boolean).slice(0,5):[]}
const clock=d=>{const h=d.getHours()%12||12;return`${h}:${String(d.getMinutes()).padStart(2,"0")} ${d.getHours()<12?"AM":"PM"}`};

function useEscape(on,fn){React.useEffect(()=>{if(!on)return;const k=e=>{if(e.key==="Escape")fn()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[on,fn])}
function useOutside(ref,on,fn){React.useEffect(()=>{if(!on)return;const off=e=>{if(ref.current&&!ref.current.contains(e.target))fn()};document.addEventListener("mousedown",off);return()=>document.removeEventListener("mousedown",off)},[on])}

async function geocode(q){
 const token=getMapboxToken()||"";
 if(q.trim().length<3||token==="")return[];
 const url=`https://api.mapbox.com/geocoding/v5/mapbox.places/${encodeURIComponent(q)}.json?access_token=${encodeURIComponent(token)}&limit=5&types=address,poi,place`;
 const res=await fetch(url,{signal:AbortSignal.timeout(5e3)});
 if(!res.ok)return[];
 const body=await res.json();
 return(Array.isArray(body.features)?body.features:[]).map(f=>{const c=Array.isArray(f.center)?f.center:[];return{address:typeof f.place_name==="string"?f.place_name:"",lat:Number(c[1]),lng:Number(c[0])}}).filter(x=>okPoint(x)&&x.address!=="");
}

// ── Cars: the category's own picture, like the app ────────────────────────
// guard-pin new_trip_tier_pictures (owner 2026-12-14, "debe de tener las
// imágenes de cada categoría"): /static/tiers/{tier}.png, the same files the
// app and the rest of the panel show; the drawn car below stays only as the
// fallback when a picture does not load.
function TierPic({tier}){
 const t=normTier(tier);
 const[bad,setBad]=React.useState(false);
 React.useEffect(()=>setBad(false),[t]);
 if(bad)return el(CarIcon,{tier:t});
 return el("img",{src:`/static/tiers/${t}.png`,alt:"","aria-hidden":"true",loading:"lazy",decoding:"async",onError:()=>{try{console.warn("[NewTrip]",`car picture ${t} did not load; drawing it instead`)}catch{}setBad(true)}});
}
// ── Cars (drawn, the pictures' fallback) ──────────────────────────────────
const CAR_BODY={
 sedan:"M5 22 L5 18 Q5 15 9 14.5 L20 13.5 L28 7 Q30 5.5 33 5.5 L47 5.5 Q50 5.5 52.5 8 L58 13.5 L66 14.8 Q70 15.5 70 19 L70 22 Z",
 suv:"M5 22 L5 15 Q5 12 8 12 L15 12 L20 5 Q21 3.5 24 3.5 L56 3.5 Q59.5 3.5 61 6.5 L64.5 12 L67 12.8 Q70 13.6 70 17 L70 22 Z",
 long:"M3 22 L3 15 Q3 12 6 12 L12 12 L16 4.5 Q17 3 20 3 L60 3 Q63.5 3 65 6.5 L68 12 L69.5 12.8 Q72 13.6 72 17 L72 22 Z",
};
function CarIcon({tier}){
 const t=normTier(tier);
 const body=t==="standard"||t==="electric_pro"?CAR_BODY.sedan:t==="compact"?CAR_BODY.suv:CAR_BODY.long;
 const fill=t==="vip"?"#0B0B0F":t==="premium"?"#5A5A68":t==="electric_pro"?"#E7E9EE":t==="compact"?"#7A7F8C":"#B9BDC7";
 const stroke=t==="vip"?GOLD:"rgba(255,255,255,.18)";
 const glass=t==="vip"?"#2C2C35":"#1F2430";
 const win=t==="standard"||t==="electric_pro"?"M22.5 13 L29.5 7.4 Q31 6.6 33 6.6 L46.5 6.6 Q49 6.6 51 8.6 L55.5 13 Z":t==="compact"?"M17.5 11.6 L21.5 5.6 Q22.4 4.6 24.5 4.6 L55 4.6 Q58 4.6 59.3 7 L62 11.6 Z":"M14 11.6 L17.6 5.4 Q18.5 4.1 20.6 4.1 L59 4.1 Q62 4.1 63.3 7 L66 11.6 Z";
 return el("svg",{viewBox:"0 0 76 30","aria-hidden":"true"},
  el("path",{d:body,fill,stroke,strokeWidth:1}),
  el("path",{d:win,fill:glass}),
  t==="electric_pro"?el("path",{d:"M41 14 L37 19.5 L40 19.5 L38.5 24 L43.5 17.8 L40.5 17.8 L42.5 14 Z",fill:GOLD}):null,
  t==="vip"?el("path",{d:"M8 17 L68 17",stroke:GOLD,strokeWidth:.8,opacity:.8}):null,
  el("circle",{cx:t==="standard"||t==="electric_pro"?19:18,cy:22.5,r:5,fill:"#111",stroke:"#55555f",strokeWidth:1.4}),
  el("circle",{cx:t==="standard"||t==="electric_pro"?58:59,cy:22.5,r:5,fill:"#111",stroke:"#55555f",strokeWidth:1.4}));
}

// ── The route map (pickup → stop → destination, by the streets) ──────────
function ringEl(kind){const d=document.createElement("div");d.className=`nt-mring ${kind}`;return d}
function RouteMap({pickup,stop,dropoff,tag,onRoute}){
 const box=React.useRef(null),mapRef=React.useRef(null),marks=React.useRef({});
 const[ready,setReady]=React.useState(false);
 const token=getMapboxToken();
 const pts=[["pick",pickup],["stop",stop],["drop",dropoff]].filter(([,p])=>okPoint(p));
 const key=pts.map(([k,p])=>`${k}:${p.lat.toFixed(6)},${p.lng.toFixed(6)}`).join("|");
 React.useEffect(()=>{const node=box.current;if(!node||!token)return;mapboxgl.accessToken=token;
  const map=new mapboxgl.Map({container:node,style:navyStyle,center:[-83.5,29.5],zoom:4.6,bearing:0,pitch:0,maxPitch:0,dragRotate:false,pitchWithRotate:false,touchPitch:false,attributionControl:true,cooperativeGestures:true});
  mapRef.current=map;map.addControl(new mapboxgl.NavigationControl({showCompass:false}),"top-right");
  map.on("load",()=>{if(mapRef.current!==map)return;map.resize();applyNavyGold(map);refineRoads(map);hideTraffic(map);
   map.addSource("nt-route",{type:"geojson",lineMetrics:true,data:EMPTY});
   const all=(map.getStyle()||{}).layers||[];let lastRoad=-1;all.forEach((l,i)=>{if(l.type==="line"&&/^(road|bridge|tunnel)/.test(l.id))lastRoad=i});const labels=all.find((l,i)=>i>lastRoad&&l.type==="symbol");
   map.addLayer({id:"nt-route-line",type:"line",source:"nt-route",layout:{"line-cap":"round","line-join":"round"},paint:{"line-width":5,"line-gradient":["interpolate",["linear"],["line-progress"],0,GOLD,1,"#FFFFFF"]}},labels?labels.id:undefined);
   setReady(true)});
  const ro=typeof ResizeObserver==="undefined"?null:new ResizeObserver(()=>map.resize());ro&&ro.observe(node);
  return()=>{ro&&ro.disconnect();Object.values(marks.current).forEach(m=>m.remove());marks.current={};mapRef.current=null;setReady(false);map.remove()}},[token]);
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;
  const want=new Set(pts.map(([k])=>k));
  for(const k of Object.keys(marks.current))if(!want.has(k)){marks.current[k].remove();delete marks.current[k]}
  for(const[k,p]of pts){if(marks.current[k])marks.current[k].setLngLat([p.lng,p.lat]);else marks.current[k]=new mapboxgl.Marker({element:ringEl(k),anchor:"center"}).setLngLat([p.lng,p.lat]).addTo(map)}
  const src=map.getSource("nt-route");
  const ends=pts.filter(([k])=>k!=="stop");
  if(ends.length<2){src&&src.setData(EMPTY);onRoute&&onRoute(null);if(pts.length)map.easeTo({center:[pts[0][1].lng,pts[0][1].lat],zoom:Math.max(map.getZoom(),13.5),duration:700});return}
  const ctrl=new AbortController();
  const draw=(coords,meters,seconds)=>{if(ctrl.signal.aborted||mapRef.current!==map)return;
   src&&src.setData({type:"Feature",properties:{},geometry:{type:"LineString",coordinates:coords}});
   const b=new mapboxgl.LngLatBounds(coords[0],coords[0]);for(const c of coords)b.extend(c);
   map.fitBounds(b,{padding:{top:52,bottom:36,left:40,right:40},maxZoom:15,duration:800});
   onRoute&&onRoute(meters>0?{miles:meters/1609.34,minutes:Math.max(1,Math.round(seconds/60))}:null)};
  const path=pts.map(([,p])=>`${p.lng},${p.lat}`).join(";");
  fetch(`https://api.mapbox.com/directions/v5/mapbox/driving-traffic/${path}?geometries=geojson&overview=full&access_token=${encodeURIComponent(token)}`,{signal:ctrl.signal})
   .then(r=>{if(!r.ok)throw new Error(`directions ${r.status}`);return r.json()})
   .then(b=>{const r=b&&Array.isArray(b.routes)?b.routes[0]:null;const c=r&&r.geometry&&r.geometry.coordinates;if(!c||c.length<2)throw new Error("no route");draw(c,Number(r.distance)||0,Number(r.duration)||0)})
   .catch(()=>draw(pts.map(([,p])=>[p.lng,p.lat]),0,0));
  return()=>ctrl.abort()},[key,ready]);
 return el("div",{className:"nt-map"},
  el("div",{ref:box,className:"nt-canvas"}),
  tag?el("span",{className:"nt-tag"},tag):null,
  !token?el("div",{className:"nt-maphint"},el("span",null,"Mapa no disponible")):pts.length===0?el("div",{className:"nt-maphint"},el("span",null,"Elige la recogida y el destino para ver la ruta")):null);
}

// ── One address on the rail ───────────────────────────────────────────────
function AddressField({label,ring,place,onText,onPick,error,placeholder,onRemove,inputRef}){
 const[focus,setFocus]=React.useState(false),[sugs,setSugs]=React.useState([]),timer=React.useRef(null),seq=React.useRef(0),own=React.useRef(null);
 const ref=inputRef||own;
 React.useEffect(()=>()=>clearTimeout(timer.current),[]);
 const text=place&&place.address||"";
 const chosen=okPoint(place);
 const type=v=>{onText(v);clearTimeout(timer.current);if(v.trim().length<3){setSugs([]);return}const s=++seq.current;timer.current=setTimeout(()=>{geocode(v).then(list=>{if(s===seq.current)setSugs(list)}).catch(()=>{if(s===seq.current)setSugs([])})},450)};
 const pick=p=>{seq.current++;setSugs([]);onPick(p);setFocus(false);ref.current&&ref.current.blur()};
 const[head,tail]=splitPlace(text);
 const showValue=!focus&&chosen&&text!=="";
 return el("div",{className:"nt-stop"},
  el("span",{className:"nt-ring"+(ring==="w"?" w":ring==="s"?" s":"")},ring==="p"?el("i",null):null),
  el("div",{className:"nt-field"+(focus?" on":"")+(error?" bad":"")},
   el("div",{className:"l"},el("span",null,label),onRemove?el("button",{type:"button",onClick:onRemove},"Quitar"):null),
   showValue?el("div",{className:"v",role:"button",tabIndex:0,title:text,onClick:()=>{setFocus(true);setTimeout(()=>ref.current&&ref.current.focus(),0)},onKeyDown:e=>{if(e.key==="Enter"){setFocus(true);setTimeout(()=>ref.current&&ref.current.focus(),0)}}},head,tail?el("small",null," · ",tail):null):
   el("input",{ref,value:text,placeholder,autoComplete:"off",onChange:e=>type(e.target.value),onFocus:()=>setFocus(true),onBlur:()=>setTimeout(()=>{setFocus(false);setSugs([])},180)}),
   sugs.length>0&&focus?el("div",{className:"nt-sugs"},sugs.map(s=>el("button",{key:`${s.lat},${s.lng}:${s.address}`,type:"button",className:"nt-li",onMouseDown:e=>e.preventDefault(),onClick:()=>pick(s)},el("span",null,"⌖"),el("span",{className:"nt-grow"},s.address)))):null),
  error?el("div",{className:"nt-error"},error):null);
}

// ── Airport / cruise port of one end, as a chip (one per trip) ────────────
const nearCache=new Map();
function nearPlace(p){
 const k=`${p.lat.toFixed(4)},${p.lng.toFixed(4)}`;
 if(!nearCache.has(k))nearCache.set(k,Promise.all([
  apiGet("/admin/airports/near",{query:{lat:p.lat,lng:p.lng},retry:{maxAttempts:1}}).then(r=>r&&r.airport||null).catch(()=>null),
  apiGet("/admin/cruise-ports/near",{query:{lat:p.lat,lng:p.lng},retry:{maxAttempts:1}}).then(r=>r&&r.port||null).catch(()=>null),
 ]).then(([airport,port])=>({airport,port})).catch(()=>{nearCache.delete(k);return{airport:null,port:null}}));
 return nearCache.get(k);
}
// null while the answer for THIS point is not in (never the last point's).
function useNear(p){
 const[v,setV]=React.useState(null);const k=okPoint(p)?`${p.lat.toFixed(4)},${p.lng.toFixed(4)}`:"";
 React.useEffect(()=>{if(!k){setV(null);return}let live=true;nearPlace(p).then(x=>{if(live)setV({k,x})});return()=>{live=false}},[k]);
 return v&&v.k===k?v.x:null;
}
function portLabel(port,token){
 const m=/^cruise:([^:]*):(.*)$/.exec(token||"");if(!m||!port)return null;
 const line=port.lines.find(l=>l.key===m[1]);
 const term=m[2]?`Terminal ${m[2]}`:null;
 return[term,line?line.name:m[1]===""&&term?"Otra naviera":null].filter(Boolean).join(" — ")||null;
}
function PlaceChip({end,near,value,onChange}){
 const[open,setOpen]=React.useState(false),ref=React.useRef(null);
 useOutside(ref,open,()=>setOpen(false));useEscape(open,()=>setOpen(false));
 if(!near||(!near.airport&&!near.port))return null;
 const mine=value&&value.end===end?value.airline:null;
 const set=v=>{onChange(v?{end,airline:v}:null);setOpen(false)};
 let text;
 if(near.port){const lbl=mine?portLabel(near.port,mine):null;text=`⚓ Puerto detectado · ${lbl||near.port.name+" · elige la naviera"}`}
 else{const a=near.airport,pick=mine?a.airlines.find(x=>x.name===mine):null;text=`✈ ${a.code} · ${pick?`${pick.terminal||a.short_name} — ${pick.name}`:"elige la aerolínea"}`}
 const logo=near.port?(mine&&(near.port.lines.find(l=>`cruise:${l.key}:`===mine.slice(0,mine.lastIndexOf(":")+1))||{}).logo):mine&&near.airport?(near.airport.airlines.find(x=>x.name===mine)||{}).logo:null;
 return el("span",{ref,style:{position:"relative",display:"inline-block",maxWidth:"100%"}},
  el("button",{type:"button",className:"nt-chip g","aria-expanded":open?"true":"false",onClick:()=>setOpen(o=>!o)},logo?el("img",{src:logo,alt:""}):null,el("span",{style:{overflow:"hidden",textOverflow:"ellipsis",whiteSpace:"nowrap"}},text)," ▾"),
  open?el("div",{className:"nt-pop",role:"listbox"},
   near.port?frag([
    el("h5",null,`${near.port.name.toUpperCase()} · ${end==="dropoff"?"EMBARQUE":"DESEMBARQUE"}`),
    ...near.port.lines.map(l=>{const token=t=>`cruise:${l.key}:${t||""}`;const on=mine&&mine.startsWith(`cruise:${l.key}:`);const terms=l.terminals||[];
     return frag([el("button",{type:"button",className:"nt-opt-row"+(on?" on":""),onClick:()=>set(token(terms.length===1?terms[0].id:""))},l.logo?el("img",{src:l.logo,alt:""}):el("i",null,"⚓"),el("span",null,l.name,el("small",null,terms.length?terms.map(t=>t.name).join(" · "):"Terminal sin confirmar"))),
      on&&terms.length>1?el("div",{className:"nt-terms"},terms.map(t=>el("button",{key:t.id,type:"button",className:mine===token(t.id)?"on":"",onClick:()=>set(token(t.id))},t.name))):null])}),
    (near.port.other_terminals||[]).length?frag([el("h5",null,"OTRA NAVIERA"),el("div",{className:"nt-terms",style:{paddingLeft:8}},near.port.other_terminals.map(t=>el("button",{key:t.id,type:"button",className:mine===`cruise::${t.id}`?"on":"",onClick:()=>set(`cruise::${t.id}`)},t.name)))]):null]):
   frag([el("h5",null,`${near.airport.name} · ${end==="dropoff"?"SALIDAS":"LLEGADAS"}`),
    ...near.airport.airlines.map(x=>el("button",{key:x.name,type:"button",className:"nt-opt-row"+(mine===x.name?" on":""),onClick:()=>set(x.name)},x.logo?el("img",{src:x.logo,alt:""}):el("i",null,"✈"),el("span",null,x.name,el("small",null,x.terminal||"Terminal sin confirmar"))))]),
   mine?el("button",{type:"button",className:"nt-opt-row",onClick:()=>set(null)},el("i",{style:{background:"#2a2a34",color:"#fff"}},"×"),el("span",null,"Quitar")):null):null);
}

// ── Step 1: the rider ─────────────────────────────────────────────────────
function NewRiderForm({onCreated,onCancel}){
 const[f,setF]=React.useState({first_name:"",last_name:"",phone:"",email:""}),[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 const ok=f.first_name.trim()&&f.last_name.trim()&&f.phone.replace(/\D/g,"").length>=10;
 const go=async()=>{if(!ok||busy)return;setBusy(true);setErr(null);
  try{const body={first_name:f.first_name.trim(),last_name:f.last_name.trim(),phone:f.phone.trim()};if(f.email.trim())body.email=f.email.trim();
   const r=await apiPost("/admin/riders",body,{retry:{maxAttempts:1}});const u=r&&r.user;if(!u||typeof u.id!=="number")throw new Error("El servidor no devolvió el pasajero.");
   toast.success(`Pasajero creado: ${u.first_name} ${u.last_name}`);onCreated(u)}catch(e){setErr(errText(e));setBusy(false)}};
 const inp=(k,ph,extra)=>el("input",Object.assign({value:f[k],placeholder:ph,disabled:busy,onChange:e=>setF(x=>Object.assign({},x,{[k]:e.target.value}))},extra||{}));
 return el("div",{className:"nt-box"},
  el("b",null,"Crear pasajero"),
  el("div",{className:"nt-form"},inp("first_name","Nombre",{autoFocus:true}),inp("last_name","Apellido"),inp("phone","Teléfono (10 dígitos)",{inputMode:"tel"}),inp("email","Correo (opcional)",{inputMode:"email"})),
  el("div",{className:"nt-hint"},"Entra a la app con ese teléfono. Queda sin aprobar: apruébalo sin ID aquí mismo para pedirle el viaje."),
  err?el("div",{className:"nt-error"},err):null,
  el("div",{className:"nt-foot",style:{marginTop:10}},el("button",{type:"button",className:"nt-btn",disabled:busy,onClick:onCancel},"Cancelar"),el("button",{type:"button",className:"nt-btn gold",disabled:!ok||busy,onClick:go},busy?"Guardando…":"Crear pasajero")));
}

function RiderStep({rider,info,onPick,onClear,onApproved,error,recent}){
 const[q,setQ]=React.useState(""),[rows,setRows]=React.useState([]),[busy,setBusy]=React.useState(false),[creating,setCreating]=React.useState(false),[ask,setAsk]=React.useState(false),[approving,setApproving]=React.useState(false),[aerr,setAerr]=React.useState(null);
 const seq=React.useRef(0);
 React.useEffect(()=>{const t=q.trim();if(rider||t.length<3){setRows([]);setBusy(false);return}const s=++seq.current;setBusy(true);
  const timer=setTimeout(()=>{apiGet("/admin/users",{query:{role:"rider",search:t,limit:8}}).then(r=>{if(s===seq.current){setRows(Array.isArray(r)?r:[]);setBusy(false)}}).catch(()=>{if(s===seq.current){setRows([]);setBusy(false)}})},380);
  return()=>clearTimeout(timer)},[q,rider]);
 const approve=async()=>{if(!rider||approving)return;setApproving(true);setAerr(null);
  try{await apiPatch(`/admin/verifications/${rider.id}`,{action:"approve",reason:"",without_id:true},{retry:{maxAttempts:1}});toast.success(`${firstWord(personName(rider))} aprobado · ya puede pedir viajes`);setAsk(false);onApproved()}catch(e){setAerr(errText(e))}finally{setApproving(false)}};
 let body;
 if(rider){
  const approved=info?info.approved:null,blocked=info&&!info.active;
  const pill=info==null?null:blocked?el("span",{className:"nt-pill warn"},"Cuenta inactiva"):approved?el("span",{className:"nt-pill ok"},"Aprobado"):el("span",{className:"nt-pill gold"},"Sin aprobar");
  const sub=[phoneFmt(rider.phone),info?`${info.trips} ${info.trips===1?"viaje":"viajes"}`:null,info?(info.cards>0?`${info.cards} ${info.cards===1?"tarjeta":"tarjetas"}`:"sin tarjeta"):null].filter(Boolean).join(" · ");
  body=frag([
   el("div",{className:"nt-rider"},rider.photo_url?el("img",{className:"nt-av",src:rider.photo_url,alt:""}):el("div",{className:"nt-av"},initials(personName(rider))),
    el("div",{className:"nt-grow"},el("div",{className:"nt-n"},personName(rider),pill),el("div",{className:"nt-s"},sub||" "))),
   info&&!approved&&!blocked?(info.can_approve_without_id?el("div",{className:"nt-box gold"},
     ask?frag([el("div",null,`¿Aprobar a ${firstWord(personName(rider))} sin identificación? Podrá pedir viajes sin escanear su ID. Queda en el historial.`),aerr?el("div",{className:"nt-error"},aerr):null,el("div",{className:"nt-foot",style:{marginTop:10}},el("button",{type:"button",className:"nt-btn",disabled:approving,onClick:()=>setAsk(false)},"Cancelar"),el("button",{type:"button",className:"nt-btn gold",disabled:approving,onClick:approve},approving?"Aprobando…":"Aprobar sin ID"))]):
     frag([el("div",null,"Este pasajero todavía no está aprobado: sin eso no se le puede pedir un viaje."),el("div",{style:{marginTop:8}},el("button",{type:"button",className:"nt-btn gold",onClick:()=>setAsk(true)},"Aprobar sin ID"))])):
    el("div",{className:"nt-box warn"},"Su identificación está en revisión: apruébala en Verificación para pedirle el viaje.")):null,
   blocked?el("div",{className:"nt-box warn"},"La cuenta de este pasajero no está activa: no se le puede pedir un viaje."):null]);
 }else{
  body=frag([
   el("input",{className:"nt-search",value:q,placeholder:"Buscar pasajero por nombre, teléfono o correo…","aria-label":"Buscar pasajero",onChange:e=>setQ(e.target.value)}),
   busy?el("div",{className:"nt-hint"},el("span",{className:"nt-spin"}),"Buscando…"):null,
   rows.length?el("div",{className:"nt-list"},rows.map(r=>el("button",{key:r.id,type:"button",className:"nt-li",onClick:()=>{onPick(r);setQ("");setRows([])}},r.photo_url?el("img",{className:"nt-av sm",src:r.photo_url,alt:""}):el("span",{className:"nt-av sm"},initials(personName(r))),el("span",{className:"nt-grow"},el("span",{className:"nt-n",style:{fontSize:13}},personName(r)),el("span",{className:"nt-s",style:{display:"block"}},[phoneFmt(r.phone),r.email].filter(Boolean).join(" · ")))))):null,
   !busy&&q.trim().length>=3&&rows.length===0?el("div",{className:"nt-hint"},"Nadie con ese nombre o teléfono."):null,
   creating?el(NewRiderForm,{onCreated:u=>{setCreating(false);onPick(u)},onCancel:()=>setCreating(false)}):null,
   error?el("div",{className:"nt-error"},error):null]);
 }
 return el("section",{className:"nt-card"+(error&&!rider?" err":"")},
  el("div",{className:"nt-hd"},el("span",{className:"nt-num"+(rider&&info&&info.approved?" ok":"")},"1"),el("h3",null,"Pasajero"),rider?el("button",{type:"button",className:"nt-right",onClick:onClear},"Cambiar"):null),
  body,
  !rider&&!creating?el("div",{className:"nt-chips"},
   el("span",{className:"nt-chip"},"¿No existe? ",el("button",{type:"button",className:"nt-link",onClick:()=>setCreating(true)},"+ Crear pasajero aquí")),
   recent.length?el("span",{className:"nt-chip"},"Recientes: ",...recent.map((r,i)=>frag([i?" · ":"",el("button",{key:r.id,type:"button",className:"nt-link",style:{color:"#ddd"},onClick:()=>onPick({id:r.id,first_name:r.name,last_name:""})},r.name)]))):null):null);
}

// ── Step 5: the driver ────────────────────────────────────────────────────
function DriverRow({d,tier,on,scheduled,onPick}){
 const can=Array.isArray(d.can_take)?d.can_take.includes(tier):carTakes(d.tier,tier);
 const offline=d.online===false;
 const blocked=!can||(offline&&!scheduled);
 const pill=on?el("span",{className:"nt-pill ok"},scheduled?"Se la ofrecemos a él":"Se lo ofrecemos a él"):!can?el("span",{className:"nt-pill grey"},`Su carro no hace ${TIER_LABEL[tier]}`):offline&&!scheduled?el("span",{className:"nt-pill grey"},"Desconectado"):d.busy?el("span",{className:"nt-pill grey"},"En un viaje"):null;
 const sub=[offline?"Desconectado":"En línea",[d.car,d.color].filter(Boolean).join(" "),d.miles!=null?`${d.miles} mi`:null,d.minutes!=null?`${d.minutes} min`:null].filter(Boolean).join(" · ");
 return el("button",{type:"button",className:"nt-drv"+(on?" on":""),disabled:blocked&&!on,onClick:()=>onPick(on?null:d)},
  d.photo_url?el("img",{className:"nt-av sm",src:d.photo_url,alt:""}):el("span",{className:"nt-av sm"},initials(d.name)),
  el("span",{className:"nt-grow"},el("span",{className:"nt-n"},d.name,d.tier?el("span",{className:"nt-pill "+(normTier(d.tier)===tier?"gold":"grey")},TIER_LABEL[normTier(d.tier)]):null),
   el("span",{className:"nt-s",style:{display:"block"}},el("span",{className:"nt-dot"+(offline?" off":"")}),sub)),
  pill);
}

function DriverStep({tier,scheduled,near,nearLoading,pickupSet,target,onTarget,error}){
 const[q,setQ]=React.useState(""),[rows,setRows]=React.useState([]),[busy,setBusy]=React.useState(false),seq=React.useRef(0);
 React.useEffect(()=>{const t=q.trim();if(t.length<2){setRows([]);setBusy(false);return}const s=++seq.current;setBusy(true);
  const timer=setTimeout(()=>{apiGet("/admin/notification-recipients",{query:{role:"driver",search:t,limit:12}}).then(p=>{if(s!==seq.current)return;const items=p&&Array.isArray(p.items)?p.items:[];
   setRows(items.filter(r=>String(r.verification_status||"").toLowerCase()==="approved").map(r=>({id:r.id,name:shortName(r),photo_url:r.photo_url||null,tier:r.vehicle&&r.vehicle.vehicle_type?normTier(r.vehicle.vehicle_type):null,car:r.vehicle?[r.vehicle.make,r.vehicle.model].filter(Boolean).join(" "):"",color:r.vehicle&&r.vehicle.color?String(r.vehicle.color).toLowerCase():null,online:r.is_online===true,miles:null,minutes:null})));setBusy(false)}).catch(()=>{if(s===seq.current){setRows([]);setBusy(false)}})},380);
  return()=>clearTimeout(timer)},[q]);
 const list=near&&Array.isArray(near.drivers)?near.drivers.map(d=>Object.assign({online:true},d)):[];
 const shown=target&&!list.some(d=>d.id===target.id)?[target,...list]:list;
 const pick=d=>{onTarget(d);setQ("");setRows([])};
 return el("section",{className:"nt-card"+(error?" err":"")},
  el("div",{className:"nt-hd"},el("span",{className:"nt-num"+(target?" ok":"")},"5"),el("h3",null,"Conductor"),el("span",{className:"nt-opt"},"opcional"),
   el("button",{type:"button",className:"nt-right",disabled:!target,onClick:()=>onTarget(null)},target?"Volver a automático":"Automático (el más cercano)")),
  !pickupSet?el("div",{className:"nt-hint",style:{marginTop:0}},"Elige la recogida para ver los conductores cerca."):
  nearLoading&&!near?el("div",{className:"nt-hint",style:{marginTop:0}},el("span",{className:"nt-spin"}),"Buscando conductores cerca…"):
  shown.length?el("div",{className:"nt-drvs"},shown.map(d=>el(DriverRow,{key:d.id,d,tier,scheduled,on:!!target&&target.id===d.id,onPick:pick}))):
  el("div",{className:"nt-hint",style:{marginTop:0}},scheduled?"Nadie en línea cerca ahora. Para una reserva puedes buscar a cualquier conductor aprobado:":"Nadie en línea cerca de la recogida ahora."),
  el("input",{className:"nt-search",style:{marginTop:10,height:38,fontSize:13},value:q,placeholder:scheduled?"Buscar otro conductor (aunque no esté en línea)…":"Buscar otro conductor en línea…","aria-label":"Buscar conductor",onChange:e=>setQ(e.target.value)}),
  busy?el("div",{className:"nt-hint"},el("span",{className:"nt-spin"}),"Buscando…"):null,
  rows.length?el("div",{className:"nt-drvs",style:{marginTop:8}},rows.map(d=>el(DriverRow,{key:`q${d.id}`,d,tier,scheduled,on:!!target&&target.id===d.id,onPick:pick}))):null,
  !busy&&q.trim().length>=2&&rows.length===0?el("div",{className:"nt-hint"},"Ningún conductor aprobado coincide."):null,
  error?el("div",{className:"nt-error"},error):null,
  el("div",{className:"nt-ann"},scheduled?(target?"Solo él la ve y la puede tomar; si no la toma, a la hora de despacho se abre a todos.":"Les avisamos a los conductores de la zona con carro de esta categoría; la toma el primero."):(target?"Le llega la oferta al crear el viaje; si no la acepta, sigue con los demás.":"Se le ofrece al que llegue antes, manejando con el tráfico del momento.")));
}

// ── The quote ─────────────────────────────────────────────────────────────
function parseQuote(raw,tier){
 if(!raw||typeof raw!=="object"||typeof raw.quote_id!=="string"||raw.quote_id==="")return null;
 const n=v=>typeof v==="number"&&Number.isFinite(v)?v:null;
 const list=Array.isArray(raw.quotes)?raw.quotes.filter(x=>x&&typeof x==="object"):[];
 const prices={};
 for(const x of list){const o=n(x.original_total_cents),p=n(x.promo_total_cents);if(o!==null&&p!==null)prices[normTier(x.tier)]={orig:o,promo:p,free:x.is_free===true||(p===0&&o>0)}}
 const snap=list.find(x=>normTier(x.tier)===tier)||list[0];
 if(!snap)return null;
 const originalCents=n(snap.original_total_cents),promoCents=n(snap.promo_total_cents);
 if(originalCents===null||promoCents===null)return null;
 const methods=(Array.isArray(raw.payment_methods)?raw.payment_methods:[]).filter(m=>m&&typeof m==="object"&&typeof m.method_type==="string");
 return{quoteId:raw.quote_id,tier:normTier(snap.tier),prices,originalCents,promoCents,discountCents:n(snap.discount_amount_cents)??Math.max(0,originalCents-promoCents),
  isFree:snap.is_free===true||(promoCents===0&&originalCents>0),distanceMiles:n(raw.distance_miles),durationMinutes:n(raw.duration_minutes),pricingVersion:n(raw.pricing_version),
  methods,defaultMethod:methods.find(m=>m.is_default===true)||methods[0]||null,cruiseCashCents:n(raw.cruise_cash_balance_cents)||0,
  driverFareCents:n(raw.driver_fare_cents),platformCreditCents:n(raw.platform_credit_cents),
  sharePolicy:raw.share_policy&&typeof raw.share_policy==="object"?Object.assign({},SHARE_POLICY_DEFAULT,raw.share_policy):SHARE_POLICY_DEFAULT};
}
function riderPayment(q){
 if(!q)return{canCharge:false,method:null,cashCents:0,chargeCents:0};
 if(q.isFree)return{canCharge:true,method:q.defaultMethod,cashCents:0,chargeCents:0};
 const cash=Math.min(q.cruiseCashCents,q.promoCents),charge=Math.max(0,q.promoCents-cash);
 return{canCharge:q.defaultMethod!==null||charge===0,method:q.defaultMethod,cashCents:cash,chargeCents:charge};
}
function buildQuoteBody(i){
 const body={};
 body.rider_id=i.riderId;body.pickup_address=i.pickup.address;body.pickup_lat=i.pickup.lat;body.pickup_lng=i.pickup.lng;
 body.dropoff_address=i.dropoff.address;body.dropoff_lat=i.dropoff.lat;body.dropoff_lng=i.dropoff.lng;body.vehicle_type=i.tier;
 if(i.stop){body.stop_address=i.stop.address;body.stop_lat=i.stop.lat;body.stop_lng=i.stop.lng}
 if(i.scheduledAt)body.scheduled_at=i.scheduledAt;
 return body;
}
// Same body the old form sent (POST /admin/trips, AdminCreateTripIn), plus the stop.
function buildTripBody(i){
 const body=buildQuoteBody(i);
 body.quote_id=i.quoteId;body.funding_mode=i.fundingMode;body.allow_courtesy_when_unpaid=i.fundingMode==="platform";
 if(i.targetDriverId)body.target_driver_id=i.targetDriverId;
 if(i.fundingMode==="rider"&&typeof i.paymentMethodId==="number")body.payment_method_id=i.paymentMethodId;
 if(i.tipAmount>0){body.tip_amount=i.tipAmount;body.tip_funding=i.fundingMode==="platform"?"platform":i.tipFunding}
 if(i.notes.trim()!=="")body.notes=i.notes.trim();
 if(i.airportEnd){body.airport_end=i.airportEnd;if(i.airline)body.airline=i.airline}
 if(typeof i.customFare==="number")body.custom_fare=i.customFare;
 if(typeof i.driverPct==="number")body.driver_share_percent=i.driverPct;
 return body;
}

function ConfirmDialog({lines,busy,label,onCancel,onConfirm}){
 useEscape(!busy,onCancel);
 return el("div",{className:"nt-ov",onMouseDown:e=>{if(e.target===e.currentTarget&&!busy)onCancel()}},
  el("div",{className:"nt-dlg",role:"dialog","aria-modal":"true","aria-label":"Confirmar el viaje"},
   el("h2",null,"¿Crear este viaje?"),
   el("div",null,lines.map(([k,v],i)=>el("div",{key:i,className:"nt-r"+(k==="Pasajero paga"?" tot":"")},el("span",null,k),el("b",{title:typeof v==="string"?v:undefined},v)))),
   el("div",{className:"nt-foot"},el("button",{type:"button",className:"nt-btn",disabled:busy,onClick:onCancel},"Atrás"),el("button",{type:"button",className:"nt-btn gold",disabled:busy,onClick:onConfirm},busy?"Creando…":label))));
}

// ── The page ──────────────────────────────────────────────────────────────
function loadDraft(prefill){
 if(prefill)return null;
 const d=readJson(DRAFT_KEY);
 if(!d)return null;
 // An old draft is deleted, not only ignored (12 h).
 if(d.v!==1||!(Date.now()-d.at<DRAFT_TTL_MS)){writeJson(DRAFT_KEY,null);return null}
 return d;
}
const pf=(p)=>p&&okPoint({lat:Number(p.lat),lng:Number(p.lng)})?{address:String(p.address||""),lat:Number(p.lat),lng:Number(p.lng)}:null;

function NewTripScreen(){
 ensureCss();
 const navigate=useNavigate(),loc=useLocation();
 const prefill=(loc.state&&loc.state.bookingPrefill)||null;
 const[draft]=React.useState(()=>loadDraft(prefill));
 const init=(k,fallback)=>draft&&draft[k]!==undefined?draft[k]:fallback;
 const[rider,setRider]=React.useState(()=>prefill&&prefill.rider&&typeof prefill.rider.id==="number"?prefill.rider:init("rider",null));
 const[info,setInfo]=React.useState(null),[infoTick,setInfoTick]=React.useState(0);
 const[pickup,setPickup]=React.useState(()=>prefill?(pf(prefill.pickup)||(prefill.pickup&&prefill.pickup.address?{address:prefill.pickup.address}:null)):init("pickup",null));
 const[dropoff,setDropoff]=React.useState(()=>prefill?(pf(prefill.dropoff)||(prefill.dropoff&&prefill.dropoff.address?{address:prefill.dropoff.address}:null)):init("dropoff",null));
 const[stop,setStop]=React.useState(()=>init("stop",null)),[hasStop,setHasStop]=React.useState(()=>init("hasStop",false));
 const[isScheduled,setIsScheduled]=React.useState(()=>init("isScheduled",false)),[scheduledAt,setScheduledAt]=React.useState(()=>init("scheduledAt",""));
 const[tier,setTier]=React.useState(()=>init("tier","standard"));
 const[target,setTarget]=React.useState(()=>init("target",null));
 const[fundingMode,setFundingMode]=React.useState(()=>init("fundingMode","rider"));
 const[customFare,setCustomFare]=React.useState(()=>init("customFare","")),[tipAmount,setTipAmount]=React.useState(()=>init("tipAmount","")),[tipFunding,setTipFunding]=React.useState(()=>init("tipFunding","rider"));
 // null = the policy's % for this tier and price (an old draft's "driverPct" 90 is ignored).
 const[driverPct,setDriverPct]=React.useState(()=>{const v=init("sharePct",null);return typeof v==="number"?v:null});
 const[notes,setNotes]=React.useState(()=>init("notes",""));
 const[placePick,setPlacePick]=React.useState(()=>init("placePick",null));
 const[pmChoice,setPmChoice]=React.useState(null);
 const[quote,setQuote]=React.useState(null),[quoteSig,setQuoteSig]=React.useState(""),[quoting,setQuoting]=React.useState(false),[quoteError,setQuoteError]=React.useState(null),[quoteRetry,setQuoteRetry]=React.useState(0);
 const[prices,setPrices]=React.useState({sig:"",map:{}});
 const[near,setNear]=React.useState(null),[nearLoading,setNearLoading]=React.useState(false);
 const[route,setRoute]=React.useState(null);
 const[saving,setSaving]=React.useState(false),[showErrors,setShowErrors]=React.useState(false),[confirmOpen,setConfirmOpen]=React.useState(false),[createError,setCreateError]=React.useState(null);
 const[savedAt,setSavedAt]=React.useState(draft?new Date(draft.at):null);
 const[recent]=React.useState(readRecent);
 const quoteSeq=React.useRef(0),notesRef=React.useRef(null);

 // The rider's card: approved, trips, cards.
 React.useEffect(()=>{if(!rider){setInfo(null);return}let live=true;setInfo(null);
  apiGet(`/admin/new-trip/rider/${rider.id}`,{retry:{maxAttempts:2}}).then(r=>{if(!live)return;setInfo(r);
   // A rider picked from "Recientes" carries only id + short name.
   if(r&&r.id===rider.id)setRider(x=>x&&x.id===r.id?Object.assign({},x,{first_name:r.first_name,last_name:r.last_name,phone:r.phone,photo_url:r.photo_url}):x)}).catch(()=>{if(live)setInfo({approved:true,active:true,trips:null,cards:null,unknown:true})});
  return()=>{live=false}},[rider&&rider.id,infoTick]);

 const pickupPt=okPoint(pickup)?pickup:null,dropoffPt=okPoint(dropoff)?dropoff:null,stopPt=hasStop&&okPoint(stop)?stop:null;
 const nearPickup=useNear(pickupPt),nearDropoff=useNear(dropoffPt);
 // One airport/port slot per trip; it goes away when its end no longer is one.
 React.useEffect(()=>{if(!placePick)return;const n=placePick.end==="pickup"?nearPickup:nearDropoff;const pt=placePick.end==="pickup"?pickupPt:dropoffPt;
  if(!pt){setPlacePick(null);return}if(n===null)return;
  const isPort=String(placePick.airline||"").startsWith("cruise:");
  const still=isPort?!!n.port:!!(n.airport&&n.airport.airlines.some(x=>x.name===placePick.airline));
  if(!still)setPlacePick(null)},[nearPickup,nearDropoff,pickupPt&&pickupPt.lat,dropoffPt&&dropoffPt.lat]);

 // Drivers near the pickup, again every 30 s while the page is in sight.
 const pKey=pickupPt?`${pickupPt.lat.toFixed(5)},${pickupPt.lng.toFixed(5)}`:"";
 React.useEffect(()=>{if(!pKey){setNear(null);return}let live=true,t=0;
  const load=()=>{if(document.visibilityState!=="visible"){t=setTimeout(load,3e4);return}setNearLoading(true);
   apiGet("/admin/new-trip/drivers",{query:{lat:pickupPt.lat,lng:pickupPt.lng},retry:{maxAttempts:1}}).then(r=>{if(live){setNear(r);setNearLoading(false)}}).catch(()=>{if(live)setNearLoading(false)}).finally(()=>{if(live)t=setTimeout(load,3e4)})};
  setNear(null);load();return()=>{live=false;clearTimeout(t)}},[pKey]);

 const pickupZone=useLocalZone(pickupPt?pickupPt.lat:NaN,pickupPt?pickupPt.lng:NaN);
 const scheduledIso=React.useMemo(()=>!isScheduled||!scheduledAt||!pickupZone?null:wallToIso(scheduledAt,pickupZone.zone),[isScheduled,scheduledAt,pickupZone]);
 const approved=!!(info&&info.approved&&info.active!==false);
 const quoteInputs=React.useMemo(()=>{
  if(!rider||!approved||!pickupPt||!dropoffPt)return null;
  if(hasStop&&!stopPt)return null;
  if(isScheduled&&!scheduledIso)return null;
  return{riderId:rider.id,pickup:{address:pickupPt.address.trim(),lat:pickupPt.lat,lng:pickupPt.lng},dropoff:{address:dropoffPt.address.trim(),lat:dropoffPt.lat,lng:dropoffPt.lng},stop:stopPt?{address:stopPt.address.trim(),lat:stopPt.lat,lng:stopPt.lng}:null,tier,scheduledAt:isScheduled?scheduledIso:null};
 },[rider&&rider.id,approved,pickupPt&&pickupPt.lat,pickupPt&&pickupPt.lng,pickupPt&&pickupPt.address,dropoffPt&&dropoffPt.lat,dropoffPt&&dropoffPt.lng,dropoffPt&&dropoffPt.address,stopPt&&stopPt.lat,stopPt&&stopPt.lng,stopPt&&stopPt.address,hasStop,tier,isScheduled,scheduledIso]);
 const currentSig=quoteInputs?JSON.stringify(quoteInputs):"";
 const routeSig=quoteInputs?JSON.stringify(Object.assign({},quoteInputs,{tier:""})):"";

 // Quoted while the form fills (debounced, the newest answer wins).
 React.useEffect(()=>{
  if(!quoteInputs){quoteSeq.current++;setQuote(null);setQuoteSig("");setQuoteError(null);setQuoting(false);return}
  const sig=currentSig,rsig=routeSig,s=++quoteSeq.current,ctrl=new AbortController();
  const timer=setTimeout(()=>{setQuoting(true);setQuoteError(null);
   apiPost("/admin/trips/quote",buildQuoteBody(quoteInputs),{signal:ctrl.signal}).then(raw=>{if(s!==quoteSeq.current)return;const q=parseQuote(raw,quoteInputs.tier);
    if(!q){setQuote(null);setQuoteSig("");setQuoteError("El servidor no devolvió una cotización válida.")}else{setQuote(q);setQuoteSig(sig);setPrices({sig:rsig,map:q.prices})}
    setQuoting(false)}).catch(e=>{if(s!==quoteSeq.current||ctrl.signal.aborted)return;setQuote(null);setQuoteSig("");setQuoting(false);setQuoteError(errText(e))})},450);
  return()=>{clearTimeout(timer);ctrl.abort()}},[currentSig,quoteRetry]);

 React.useEffect(()=>{if(!quote)return;const ids=(quote.methods||[]).filter(m=>typeof m.id==="number").map(m=>m.id);if(pmChoice===null||!ids.includes(pmChoice)){const d=quote.defaultMethod;setPmChoice(d&&typeof d.id==="number"?d.id:(ids[0]??null))}},[quote]);

 // The draft (only what the form holds; cleared when the trip is created).
 const draftData={v:1,rider:rider?{id:rider.id,first_name:rider.first_name||"",last_name:rider.last_name||"",phone:rider.phone||"",photo_url:rider.photo_url||null}:null,pickup,dropoff,stop,hasStop,isScheduled,scheduledAt,tier,target,fundingMode,customFare,tipAmount,tipFunding,sharePct:driverPct,notes,placePick};
 const draftSig=JSON.stringify(draftData);
 const meaningful=!!(rider||(pickup&&pickup.address)||(dropoff&&dropoff.address)||notes.trim());
 React.useEffect(()=>{if(!meaningful)return;const t=setTimeout(()=>{writeJson(DRAFT_KEY,Object.assign({},draftData,{at:Date.now()}));setSavedAt(new Date())},700);return()=>clearTimeout(t)},[draftSig]);
 const startOver=()=>{writeJson(DRAFT_KEY,null);setRider(null);setPickup(null);setDropoff(null);setStop(null);setHasStop(false);setIsScheduled(false);setScheduledAt("");setTier("standard");setTarget(null);setFundingMode("rider");setCustomFare("");setTipAmount("");setTipFunding("rider");setDriverPct(null);setNotes("");setPlacePick(null);setSavedAt(null);setShowErrors(false);setCreateError(null)};

 // ── Money ──
 const tipValue=numOf(tipAmount)??0,customValue=numOf(customFare);
 const customOk=customValue===null||(Number.isFinite(customValue)&&customValue>=3&&customValue<=2000);
 const tipOk=Number.isFinite(tipValue)&&tipValue>=0&&tipValue<=TIP_MAX&&!(tipValue>0&&tipValue<0.5);
 const quoteFresh=!!quote&&quoteSig===currentSig&&currentSig!==""&&!quoting;
 const customCents=customValue!==null&&customOk?Math.round(customValue*100):null;
 const eff=quote&&customCents!==null?Object.assign({},quote,{originalCents:customCents,promoCents:customCents,discountCents:0,isFree:false,platformCreditCents:0,driverFareCents:customCents}):quote;
 const basisCents=!eff?null:fundingMode==="platform"?eff.originalCents:(eff.driverFareCents??eff.originalCents);
 const pol=quote&&quote.sharePolicy||SHARE_POLICY_DEFAULT,isVip=tier==="vip";
 const pctMin=isVip?pol.vip_min_percent:50,pctMax=isVip?pol.vip_max_percent:100;
 const policyPct=isVip?pol.vip_suggested_percent:basisCents!==null&&basisCents>pol.high_fare_above_cents?pol.high_fare_percent:pol.standard_percent;
 // A % picked for another tier is kept inside this tier's range (VIP 60-70).
 const pct=driverPct===null?policyPct:Math.min(pctMax,Math.max(pctMin,Number(driverPct)));
 const pctOk=Number.isInteger(pct)&&pct>=pctMin&&pct<=pctMax;
 const driverSeesCents=basisCents!==null&&pctOk?Math.round(basisCents*pct/100):null;
 const payment=eff?riderPayment(eff):null;
 const tipCents=tipOk?Math.round(tipValue*100):0;
 const riderPaysCents=!eff?null:fundingMode==="platform"?0:payment.chargeCents+(tipFunding==="rider"?tipCents:0);
 const driverGetsCents=driverSeesCents===null?null:driverSeesCents+tipCents;
 const gapCents=riderPaysCents===null||driverGetsCents===null?null:driverGetsCents-riderPaysCents;
 const paymentOk=fundingMode==="platform"||(quoteFresh&&payment&&payment.canCharge);

 // ── What is missing ──
 const targetCan=!target||(Array.isArray(target.can_take)?target.can_take.includes(tier):carTakes(target.tier,tier));
 const errors={
  rider:!rider?"Elige el pasajero (o créalo aquí).":info&&!info.unknown&&!approved?"El pasajero todavía no está aprobado.":undefined,
  pickup:!pickup||!(pickup.address||"").trim()?"Escribe la recogida.":!pickupPt?"Elige la recogida de la lista.":undefined,
  dropoff:!dropoff||!(dropoff.address||"").trim()?"Escribe el destino.":!dropoffPt?"Elige el destino de la lista.":undefined,
  stop:hasStop&&!stopPt?"Elige la parada de la lista o quítala.":undefined,
  scheduled:isScheduled&&!scheduledIso?(scheduledAt&&!pickupPt?"Elige primero la recogida: la hora es la de ese lugar.":"Elige el día y la hora de la reserva."):isScheduled&&scheduledIso&&new Date(scheduledIso).getTime()<=Date.now()?"Esa hora ya pasó.":undefined,
  target:!targetCan?`El carro de ${target.name} no hace ${TIER_LABEL[tier]}.`:target&&!isScheduled&&target.online===false?`${target.name} no está en línea: para un viaje de ahora elige uno en línea.`:undefined,
  tip:tipOk?undefined:`La propina va de $0.50 a $${TIP_MAX}.`,
  customFare:customOk?undefined:"El precio va de $3 a $2,000.",
  driverPct:pctOk?undefined:`El % va de ${pctMin} a ${pctMax}.`,
 };
 const valid=Object.values(errors).every(v=>v===undefined);
 const canSubmit=valid&&quoteFresh&&paymentOk&&!saving;

 const submit=async()=>{
  if(!canSubmit||!quote||!quoteInputs)return;
  setSaving(true);setCreateError(null);
  try{
   const body=buildTripBody(Object.assign({},quoteInputs,{quoteId:quote.quoteId,fundingMode,
    paymentMethodId:fundingMode==="rider"&&typeof pmChoice==="number"?pmChoice:null,
    targetDriverId:target?target.id:null,tipAmount:tipCents/100,tipFunding:fundingMode==="platform"?"platform":tipFunding,notes,
    airportEnd:placePick?placePick.end:null,airline:placePick?placePick.airline:null,
    customFare:customCents!==null?customCents/100:null,driverPct:pctOk?pct:null}));
   const r=await apiPost("/admin/trips",body,{retry:{maxAttempts:1}});
   const id=r&&typeof r==="object"?(r.id??r.trip_id??r.tripId):null;
   if(typeof id!=="number"||!Number.isFinite(id))throw new Error("El servidor no devolvió el número del viaje.");
   const keep=recentOf(rider);
   writeJson(RECENT_KEY,[keep,...recent.filter(x=>x.id!==keep.id)].slice(0,5));
   writeJson(DRAFT_KEY,null);
   toast.success(target?`Viaje #${id} creado · se lo ofrecimos a ${target.name}`:`Viaje #${id} creado`);
   navigate(`/viajes/viaje/sql_${Math.trunc(id)}`);
  }catch(e){
   const msg=errText(e);setCreateError(msg);setConfirmOpen(false);toast.error(msg);
   if(e&&e.status===409){setQuote(null);setQuoteSig("");setQuoteRetry(v=>v+1)}
  }finally{setSaving(false)}
 };
 const onCreate=()=>{setShowErrors(true);if(!valid)return;if(!quoteFresh){toast.error("Espera a que la cotización esté lista.");return}if(!paymentOk){toast.error("El pasajero no tiene cómo pagar: cámbialo a «Lo paga Cruise».");return}setCreateError(null);setConfirmOpen(true)};
 const goBack=()=>{if(loc.key!=="default")navigate(-1);else navigate("/viajes")};

 // ── Words for the summary ──
 const riderFirst=rider?firstWord(personName(rider)):"";
 const whenText=!isScheduled?"Ahora":scheduledIso&&pickupZone?formatInZone(scheduledIso,pickupZone.zone):"Programado";
 const routeTag=quote&&quoteFresh&&quote.distanceMiles!=null?`${quote.distanceMiles.toFixed(1)} mi · ${Math.max(1,Math.round(quote.durationMinutes||0))} min`:route?`${route.miles.toFixed(1)} mi · ${route.minutes} min`:null;
 const targetFirst=target?firstWord(target.name):"";
 const cta=saving?"Creando…":isScheduled?(target?`Crear reserva para ${targetFirst}`:"Crear reserva"):(target?`Crear viaje y ofrecer a ${targetFirst}`:"Crear viaje");
 const fine=isScheduled?(target?"Solo él la ve · su Waybill se arma sola":"Les avisamos a los conductores de la zona"):(target?"Le llega la oferta al instante · su Waybill se arma sola":"Se le ofrece al conductor más cercano al instante");
 const todo=showErrors?Object.values(errors).filter(Boolean):[];
 const tierInfo=near&&near.tiers?near.tiers:null;
 // The last quote's prices stay in sight while a new route is quoted.
 const priceMap=prices.map,pricesStale=prices.sig!==routeSig;

 const tierCard=t=>{const pr=priceMap[t.key],n=tierInfo?tierInfo[t.key]:null,nobody=!isScheduled&&n&&n.near===0;
  const e=!pickupPt?"—":!tierInfo?"…":n.near===0?(isScheduled?"nadie cerca ahora":"nadie cerca"):`${n.near} cerca${n.minutes!=null?` · ${n.minutes} min`:""}`;
  return el("button",{key:t.key,type:"button",className:"nt-tier"+(tier===t.key?" on":"")+(nobody?" off":"")+(pricesStale?" stale":""),"aria-pressed":tier===t.key?"true":"false",onClick:()=>setTier(t.key)},
   el(TierPic,{tier:t.key}),el("div",{className:"t"},t.label),
   el("div",{className:"p"},pr?frag([pr.orig>pr.promo?el("s",null,money(pr.orig)):null,pr.free?"Gratis":money(pr.promo)]):quoteInputs&&quoting?el("span",{className:"nt-spin"}):"—"),
   el("div",{className:"e"},e))};

 const pickNear=placePick?(placePick.end==="pickup"?nearPickup:nearDropoff):null;
 const pickIsPort=!!placePick&&String(placePick.airline||"").startsWith("cruise:");
 const pickText=!placePick?"":pickIsPort?((pickNear&&pickNear.port&&portLabel(pickNear.port,placePick.airline))||"Puerto elegido"):String(placePick.airline||"");
 const notesFocus=()=>{const n=notesRef.current;if(n){n.scrollIntoView({behavior:"smooth",block:"center"});setTimeout(()=>n.focus(),250)}};
 const swap=()=>{const p=pickup,d=dropoff;setPickup(d);setDropoff(p);if(placePick)setPlacePick(Object.assign({},placePick,{end:placePick.end==="pickup"?"dropoff":"pickup"}))};
 const priceHint=quote?`cotización ${money(quote.originalCents)}`:"el de la cotización";

 return el("div",{className:"nt-page"},
  el("div",{className:"nt-top"},
   el("button",{type:"button",className:"nt-back","aria-label":"Volver",onClick:goBack},"←"),
   el("div",null,el("h1",null,"Nuevo viaje"),el("div",{className:"nt-sub"},"Se cotiza solo mientras llenas · nada se crea hasta confirmar")),
   el("div",{className:"nt-saved"},savedAt?el("span",null,`Borrador guardado · ${clock(savedAt)}`):null,meaningful?el("button",{type:"button",onClick:startOver},"Empezar de nuevo"):null)),
  el("div",{className:"nt-grid"},
   el("div",{className:"nt-col"},
    el(RiderStep,{rider,info,recent:recent.filter(r=>!rider||r.id!==rider.id),onPick:r=>{setRider(r);setPmChoice(null)},onClear:()=>{setRider(null);setInfo(null)},onApproved:()=>setInfoTick(x=>x+1),error:showErrors?errors.rider:undefined}),

    el("section",{className:"nt-card"+(showErrors&&(errors.pickup||errors.dropoff||errors.stop)?" err":"")},
     el("div",{className:"nt-hd"},el("span",{className:"nt-num"+(pickupPt&&dropoffPt?" ok":"")},"2"),el("h3",null,"Ruta"),el("button",{type:"button",className:"nt-right",disabled:!pickup&&!dropoff,onClick:swap},"⇅ Invertir")),
     el("div",{className:"nt-rail"},
      el(AddressField,{label:"RECOGIDA",ring:"p",place:pickup,placeholder:"Dirección o lugar de recogida",onText:v=>setPickup({address:v}),onPick:p=>setPickup(p),error:showErrors?errors.pickup:undefined}),
      nearPickup&&(nearPickup.airport||nearPickup.port)?el("div",{className:"nt-chips",style:{marginTop:-2,marginBottom:10}},el(PlaceChip,{end:"pickup",near:nearPickup,value:placePick,onChange:setPlacePick})):null,
      hasStop?el(AddressField,{label:"PARADA",ring:"s",place:stop,placeholder:"Dirección de la parada",onText:v=>setStop({address:v}),onPick:p=>setStop(p),onRemove:()=>{setHasStop(false);setStop(null)},error:showErrors?errors.stop:undefined}):null,
      el(AddressField,{label:"DESTINO",ring:"w",place:dropoff,placeholder:"Dirección o lugar de destino",onText:v=>setDropoff({address:v}),onPick:p=>setDropoff(p),error:showErrors?errors.dropoff:undefined}),
      el("div",{className:"nt-chips"},
       el(PlaceChip,{end:"dropoff",near:nearDropoff,value:placePick,onChange:setPlacePick}),
       el("button",{type:"button",className:"nt-chip btn",onClick:notesFocus},notes.trim()?"✎ Nota para el conductor":"Nota para el conductor"))),
     !hasStop?el("div",{className:"nt-actions"},el("button",{type:"button",className:"nt-link",onClick:()=>setHasStop(true)},"+ Agregar parada")):null,
     placePick?el("div",{className:"nt-ann"},"El conductor lo verá en la dirección. Solo cambia lo que se lee: nunca el punto ni el precio."):null),

    el("section",{className:"nt-card"+(showErrors&&errors.scheduled?" err":"")},
     el("div",{className:"nt-hd"},el("span",{className:"nt-num ok"},"3"),el("h3",null,"Cuándo")),
     el("div",{className:"nt-row"},
      el("div",{className:"nt-seg",role:"tablist"},el("button",{type:"button",className:isScheduled?"":"on",onClick:()=>setIsScheduled(false)},"Ahora"),el("button",{type:"button",className:isScheduled?"on":"",onClick:()=>setIsScheduled(true)},"Programar")),
      el("span",{className:"nt-opt",style:{fontSize:12.5}},!pickupPt?"Al programar: día y hora del lugar de recogida":pickupZone?`Al programar: día y hora del lugar de recogida (${pickupZone.label||zoneAbbr(new Date(),pickupZone.zone)})`:"Buscando la hora del lugar de recogida…")),
     isScheduled?el("div",{className:"nt-when"},
      el("input",{type:"datetime-local",className:"nt-dt",value:scheduledAt,onChange:e=>setScheduledAt(e.target.value),"aria-label":"Día y hora de la recogida"}),
      el("div",{className:"nt-hint",style:{marginTop:10}},!pickupPt?"Es la hora del lugar de recogida: elige la recogida primero.":pickupZone?`Es la hora del lugar de recogida: ${pickupZone.label} (${zoneAbbr(scheduledIso||new Date(),pickupZone.zone)}).`:"Buscando la hora del lugar de recogida…")):null,
     showErrors&&errors.scheduled?el("div",{className:"nt-error"},errors.scheduled):null),

    el("section",{className:"nt-card"},
     el("div",{className:"nt-hd"},el("span",{className:"nt-num ok"},"4"),el("h3",null,"Categoría"),el("span",{className:"nt-opt"},"precio de la cotización · conductores cerca")),
     el("div",{className:"nt-tiers"},TIERS.map(tierCard)),
     quoteError?el("div",{className:"nt-error"},quoteError," ",el("button",{type:"button",className:"nt-link",onClick:()=>setQuoteRetry(v=>v+1)},"Reintentar")):
     !quoteInputs?el("div",{className:"nt-hint"},!rider?"Elige el pasajero y la ruta para cotizar.":!approved&&info?"Aprueba al pasajero para cotizar.":"Completa la ruta para cotizar."):null),

    el(DriverStep,{tier,scheduled:isScheduled,near,nearLoading,pickupSet:!!pickupPt,target,onTarget:setTarget,error:showErrors?errors.target:undefined}),

    el("section",{className:"nt-card"+(showErrors&&(errors.tip||errors.customFare||errors.driverPct)?" err":"")},
     el("div",{className:"nt-hd"},el("span",{className:"nt-num ok"},"6"),el("h3",null,"Pago")),
     el("div",{className:"nt-seg"},el("button",{type:"button",className:fundingMode==="rider"?"on":"",onClick:()=>setFundingMode("rider")},"Cobra al pasajero"),el("button",{type:"button",className:fundingMode==="platform"?"on":"",onClick:()=>setFundingMode("platform")},"Lo paga Cruise")),
     el("div",{className:"nt-money"},
      el("label",{className:"nt-field"+(showErrors&&errors.customFare?" bad":"")},el("div",{className:"l"},el("span",null,fundingMode==="platform"?"LO QUE VALE EL VIAJE":"PRECIO DEL VIAJE")),
       el("input",{value:customFare,inputMode:"decimal",placeholder:quote?(quote.originalCents/100).toFixed(2):"El de la cotización",onChange:e=>setCustomFare(e.target.value)}),
       el("div",{className:"nt-s"},customCents!==null?`puesto a mano · ${priceHint} · sin promociones`:priceHint)),
      el("label",{className:"nt-field"+(showErrors&&errors.tip?" bad":"")},el("div",{className:"l"},el("span",null,"PROPINA")),
       el("input",{value:tipAmount,inputMode:"decimal",placeholder:"0.00",onChange:e=>setTipAmount(e.target.value)}),
       el("div",{className:"nt-s"},fundingMode==="platform"?"la pone Cruise":tipFunding==="platform"?"la pone Cruise":"la paga el pasajero"))),
     fundingMode==="rider"&&tipCents>0?el("div",{className:"nt-chips"},el("span",{className:"nt-opt"},"La propina la paga:"),
      el("button",{type:"button",className:"nt-chip btn"+(tipFunding==="rider"?" g":""),onClick:()=>setTipFunding("rider")},"El pasajero"),
      el("button",{type:"button",className:"nt-chip btn"+(tipFunding==="platform"?" g":""),onClick:()=>setTipFunding("platform")},"Cruise")):null,
     el("div",{className:"nt-pct"},el("span",null,"% para el conductor"),el("b",null,pctOk?`${pct} %`:"—")),
     el("input",{type:"range",className:"nt-range",min:pctMin,max:pctMax,step:1,value:pctOk?pct:policyPct,"aria-label":"% para el conductor",onChange:e=>setDriverPct(Number(e.target.value))}),
     el("div",{className:"nt-scale"},el("span",null,`${pctMin} %`),el("span",null,isVip?`${pol.vip_suggested_percent} % sugerido`:`${policyPct} % normal`),el("span",null,`${pctMax} %`)),
     el("div",{className:"nt-hint"},isVip?"VIP: de 60 a 70 %. Creado aquí ya cuenta como aprobado.":`70 % normal; 60 % si el viaje pasa de $${(pol.high_fare_above_cents/100).toFixed(0)}.`,
      driverPct!==null&&pct!==policyPct?frag([" ",el("button",{type:"button",className:"nt-link",onClick:()=>setDriverPct(null)},`Volver al ${policyPct} %`)]):null),
     driverSeesCents!==null?el("div",{className:"nt-box"},"El conductor ve ",el("b",{style:{color:GOLD}},money(driverSeesCents))," (",String(pct)," % de ",money(basisCents),")",tipCents>0?frag([" + ",money(tipCents)," de propina"]):null,"."):null,
     fundingMode==="rider"&&quote&&rider?el(React.Suspense,{fallback:null},el(RiderCardPickerLazy,{methods:quote.methods,value:pmChoice,onChange:setPmChoice,riderId:rider.id,person:rider,scheduled:isScheduled,chargeCents:payment?payment.chargeCents:null,onAdded:()=>{setQuote(null);setQuoteSig("");setQuoteRetry(v=>v+1);setInfoTick(x=>x+1)}})):null,
     fundingMode==="rider"&&payment&&payment.cashCents>0?el("div",{className:"nt-hint"},`Usa ${money(payment.cashCents)} de su Cruise Cash.`):null,
     fundingMode==="rider"&&quoteFresh&&payment&&!payment.canCharge?el("div",{className:"nt-box warn"},el("b",null,"Este pasajero no tiene con qué pagar.")," Agrégale una tarjeta o cámbialo a «Lo paga Cruise».",el("div",{style:{marginTop:8}},el("button",{type:"button",className:"nt-btn",onClick:()=>setFundingMode("platform")},"Que lo pague Cruise"))):null,
     fundingMode==="platform"?el("div",{className:"nt-box gold"},el("b",null,"Lo paga Cruise:")," al pasajero no se le cobra nada; Cruise le paga al conductor su parte al terminar."):null,
     showErrors?[errors.customFare,errors.tip,errors.driverPct].filter(Boolean).map((t,i)=>el("div",{key:i,className:"nt-error"},t)):null),

    el("section",{className:"nt-card"},
     el("div",{className:"nt-hd"},el("span",{className:"nt-num"+(notes.trim()?" ok":"")},"7"),el("h3",null,"Notas"),el("span",{className:"nt-opt"},"las ve el conductor")),
     el("textarea",{ref:notesRef,className:"nt-notes",value:notes,maxLength:1000,placeholder:"Ej.: Reserva #58720 — dejar en la Terminal 25",onChange:e=>setNotes(e.target.value)}))),

   el("aside",{className:"nt-side"},
    el(RouteMap,{pickup:pickupPt,stop:stopPt,dropoff:dropoffPt,tag:routeTag,onRoute:setRoute}),
    el("div",{className:"nt-sum"},
     el("div",{className:"nt-r"},el("span",null,"Pasajero"),el("b",null,rider?personName(rider):"—")),
     el("div",{className:"nt-r"},el("span",null,"Cuándo"),el("b",null,`${whenText} · ${TIER_LABEL[tier]}`)),
     el("div",{className:"nt-r"},el("span",null,isScheduled?"Se la ofrecemos a":"Se lo ofrecemos a"),el("b",null,target?`${target.name}${target.minutes!=null?` · ${target.minutes} min`:""}`:"El más cercano")),
     stopPt?el("div",{className:"nt-r"},el("span",null,"Parada"),el("b",{title:stopPt.address},splitPlace(stopPt.address)[0])):null,
     el("div",{className:"nt-r tot"},el("span",null,"Pasajero paga"),el("b",null,riderPaysCents===null?"—":money(riderPaysCents))),
     payment&&fundingMode==="rider"&&payment.cashCents>0?el("div",{className:"nt-r sm"},el("span",null,"Cruise Cash del pasajero"),el("span",null,money(payment.cashCents))):null,
     el("div",{className:"nt-r gold"},el("span",null,"Conductor recibe"),el("b",null,driverGetsCents===null?"—":money(driverGetsCents))),
     gapCents!==null&&gapCents<0?el("div",{className:"nt-r"},el("span",null,"Cruise se queda"),el("b",null,money(-gapCents))):el("div",{className:"nt-r"},el("span",null,"Cruise pone"),el("b",null,gapCents===null?"—":money(Math.max(0,gapCents)))),
     quoteInputs&&!quoteFresh&&!quoteError?el("div",{className:"nt-hint"},el("span",{className:"nt-spin"}),"Cotizando…"):null,
     createError?el("div",{className:"nt-box warn"},el("b",null,"No se pudo crear el viaje. "),createError):null,
     todo.length?el("div",{className:"nt-todo"},todo.map((t,i)=>el("span",{key:i},"• ",t))):null,
     el("button",{type:"button",className:"nt-cta",disabled:saving||(showErrors&&!valid)||(!!quoteInputs&&!quoteFresh),onClick:onCreate},cta),
     el("div",{className:"nt-fine"},fine)))),
  confirmOpen?el(ConfirmDialog,{busy:saving,label:cta,onCancel:()=>setConfirmOpen(false),onConfirm:()=>void submit(),lines:[
   ["Pasajero",rider?personName(rider):"—"],
   ["Recogida",pickupPt?pickupPt.address:"—"],
   ...(stopPt?[["Parada",stopPt.address]]:[]),
   ["Destino",dropoffPt?dropoffPt.address:"—"],
   ["Cuándo",`${whenText} · ${TIER_LABEL[tier]}`],
   [isScheduled?"Se la ofrecemos a":"Se lo ofrecemos a",target?target.name:"El más cercano"],
   ...(placePick?[[pickIsPort?"Puerto":"Aerolínea",pickText]]:[]),
   ["Pasajero paga",riderPaysCents===null?"—":money(riderPaysCents)],
   ["Conductor recibe",driverGetsCents===null?"—":`${money(driverGetsCents)} (${pct} %)`],
   [gapCents!==null&&gapCents<0?"Cruise se queda":"Cruise pone",gapCents===null?"—":money(Math.abs(gapCents))],
  ]}):null);
}

export{NewTripScreen,buildTripBody,buildQuoteBody,parseQuote};
