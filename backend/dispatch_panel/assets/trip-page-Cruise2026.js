/*! guard-pin panel_trip_page: página del viaje estilo Lyft (dueño 2026-11-16, dibujo https://claude.ai/artifact/1AXDLBTjRMz3PLXZHcXeZW) - chunk escrito a mano, sin fuente React (CLAUDE.md #30). Lo monta TripDetailScreen (index-B68rRA9U.js) ALREDEDOR de lo de siempre: el encabezado, las tarjetas y los botones viejos son los mismos elementos (mismos handlers y ventanas), solo cambian de lugar. Las tarjetas son las del dibujo (Ruta, Línea de tiempo, Pasajera, Conductor, Dinero) con GET /admin/trips/{id}/page; si eso falla se ven las tarjetas viejas. Mapa con la ruta y el conductor en vivo (GET /admin/trips/{id}/live) y barra de progreso con la hora de cada paso. */
import{y as useNavigate}from"./vendor-react-DprhJQz-.js";
import{r as React,j as J}from"./vendor-react-DprhJQz-.js";
import{m as mapboxgl}from"./vendor-mapbox-ComAnvan.js";
import{N as navyStyle,a as applyNavyGold,r as refineRoads,h as hideTraffic}from"./mapNavyGold-CiIxy5Vj.js";
import{m as getMapboxToken}from"./mapboxToken-DDoCRQix.js";
import{W as apiGet,L as apiPost}from"./index-CuQT_62K.js";
import{fetchStreetRoute,okPoint}from"./trip-route-map-Cruise2026.js";
import{ZoneTime}from"./local-zone-Cruise2026.js";
/*! guard-pin trip_waybill_upload: "Enviar al conductor" sube el PDF de la Waybill a su chat de soporte (mismo camino que el clip de Soporte) */
import{al as apiBase,aY as authHeaders}from"./index-CuQT_62K.js";
/*! guard-pin panel_cruise_port_edit: la tarjeta Ruta elige la naviera y la terminal cuando un extremo está en un puerto de cruceros (CruisePortEdit de airline-picker-Cruise2026.js, dueño 2026-12-14) - re-aplicar si se reescribe la página */
import{CruisePortEdit}from"./airline-picker-Cruise2026.js";

function el(type,props,...kids){
 const p=Object.assign({},props||{});const key=p.key;delete p.key;
 const c=kids.filter(k=>k!==undefined);
 if(c.length===1)p.children=c[0];else if(c.length>1)p.children=c;
 return c.length>1?J.jsxs(type,p,key):J.jsx(type,p,key);
}

const GOLD="#E8C547";
const EMPTY={type:"FeatureCollection",features:[]};
const LIVE_MS=6000,IDLE_MS=15000,LEAD_REFRESH_MS=30000,LEAD_MOVE_M=150,STALE_MS=90000;
// The driver's own navigation line (2026-12-14): dropped for the panel's suggestion once he is this far off it; minutes from its length when the app sent none.
const NAV_OFF_M=250,NAV_EST_MPS=11;

const CSS=`
.tp-page{display:flex;flex-direction:column;gap:14px;min-width:0}
.tp-head{display:flex;flex-direction:column;gap:12px;background:#1C1C24;border:1px solid rgba(255,255,255,.06);border-radius:20px;padding:16px 18px;min-width:0}
.tp-head .mb-4{margin-bottom:0!important}
.tp-chips{display:flex;flex-wrap:wrap;gap:8px}
.tp-chip{display:inline-flex;align-items:center;gap:6px;height:26px;padding:0 10px;border-radius:999px;background:#23232D;color:rgba(255,255,255,.75);font:600 12px Inter,system-ui,sans-serif;white-space:nowrap}
.tp-chip.gold{background:rgba(232,197,71,.12);color:${GOLD}}
.tp-actions{display:flex;flex-wrap:wrap;gap:8px;align-items:center}
.tp-moreBox{position:relative}
.tp-more{height:40px;padding:0 14px;border-radius:12px;border:1px solid rgba(255,255,255,.14);background:transparent;color:#fff;font:600 13.5px Inter,system-ui,sans-serif;cursor:pointer}
.tp-more:hover,.tp-more.on{background:#23232D}
.tp-menu{position:absolute;top:calc(100% + 6px);left:0;min-width:230px;background:#23232D;border:1px solid rgba(255,255,255,.1);border-radius:14px;padding:8px;display:flex;flex-direction:column;gap:6px;z-index:40;box-shadow:0 14px 34px rgba(0,0,0,.5)}
.tp-menu>*{width:100%;justify-content:flex-start}
.tp-steps{display:flex;gap:10px;flex-wrap:wrap;background:#1C1C24;border:1px solid rgba(255,255,255,.06);border-radius:18px;padding:14px 18px}
.tp-step{flex:1 1 0;min-width:96px;display:flex;flex-direction:column;gap:6px}
.tp-bar{height:4px;border-radius:4px;background:#2A2A35}
.tp-bar.done{background:${GOLD}}
.tp-bar.now{background:linear-gradient(90deg,${GOLD} 55%,#2A2A35 55%)}
.tp-bar.off{background:#5A5A66}
.tp-sl{font:700 12.5px Inter,system-ui,sans-serif;color:rgba(255,255,255,.45)}
.tp-sl.on{color:#fff}
.tp-st{font:500 11.5px Inter,system-ui,sans-serif;color:rgba(255,255,255,.45)}
.tp-grid{display:grid;grid-template-columns:minmax(0,1.7fr) minmax(0,1fr);gap:14px;align-items:start}
@media(max-width:980px){.tp-grid{grid-template-columns:minmax(0,1fr)}}
.tp-col{display:flex;flex-direction:column;gap:12px;min-width:0}
.tp-map{position:relative;height:430px;border-radius:18px;overflow:hidden;border:1px solid rgba(255,255,255,.08);background:#0f1626}
@media(max-width:620px){.tp-map{height:320px}}
.tp-map>.tp-canvas{position:absolute;inset:0}
.tp-pill{position:absolute;left:14px;top:14px;z-index:2;max-width:calc(100% - 90px);box-sizing:border-box;background:rgba(20,20,26,.92);border:1px solid rgba(255,255,255,.08);border-radius:14px;padding:9px 13px;display:flex;flex-direction:column;gap:2px;pointer-events:none}
.tp-pill b{font:700 14.5px Inter,system-ui,sans-serif;color:#fff}
.tp-pill span{font:500 12px Inter,system-ui,sans-serif;color:rgba(255,255,255,.62)}
.tp-pill .tp-src{display:inline-flex;align-items:center;gap:5px;margin-top:3px;font:700 10.5px Inter,system-ui,sans-serif;letter-spacing:.05em;text-transform:uppercase;color:rgba(255,255,255,.5)}
.tp-pill .tp-src::before{content:"";width:6px;height:6px;border-radius:50%;background:currentColor}
.tp-pill .tp-src.mine{color:${GOLD}}
.tp-mapbtns{position:absolute;right:12px;bottom:34px;z-index:2;display:flex;gap:8px}
.tp-mapbtn{height:32px;padding:0 12px;border-radius:999px;border:1px solid rgba(255,255,255,.16);background:rgba(20,20,26,.92);color:#fff;font:600 12.5px Inter,system-ui,sans-serif;cursor:pointer}
.tp-mapbtn.on{border-color:${GOLD};color:${GOLD}}
.tp-hint{position:absolute;inset:0;display:grid;place-items:center;pointer-events:none;z-index:2}
.tp-hint span{background:rgba(20,20,26,.88);border-radius:999px;padding:7px 14px;font:500 12px Inter,system-ui,sans-serif;color:#9a9aa4}
.tp-ring{width:18px;height:18px;border-radius:50%;box-sizing:border-box;background:#0f1626;display:grid;place-items:center;box-shadow:0 2px 8px rgba(0,0,0,.5)}
.tp-ring.pick{border:3.5px solid ${GOLD}}
.tp-ring.pick::after{content:"";width:5px;height:5px;border-radius:50%;background:${GOLD}}
.tp-ring.drop{border:3.5px solid #fff}
.tp-car{width:40px;height:40px;display:grid;place-items:center;border-radius:50%;background:rgba(232,197,71,.18)}
.tp-car svg{width:22px;height:22px;transition:transform .6s ease;filter:drop-shadow(0 2px 4px rgba(0,0,0,.6))}
.tp-car.stale{background:rgba(255,255,255,.08)}
.tp-car.stale svg path{fill:#9a9aa4}
.tp-top{display:flex;flex-wrap:wrap;align-items:center;gap:14px;min-width:0}
.tp-back{width:40px;height:40px;border-radius:50%;border:1px solid rgba(255,255,255,.16);background:transparent;color:#fff;font-size:18px;cursor:pointer;flex:none}
.tp-back:hover{background:#23232D}
.tp-titlebox{display:flex;flex-direction:column;gap:8px;flex:1 1 320px;min-width:0}
.tp-tline{display:flex;flex-wrap:wrap;align-items:center;gap:10px}
.tp-h1{margin:0;font:700 24px Inter,system-ui,sans-serif;color:#fff}
.tp-chip.plain{background:#23232D;color:#fff}
.tp-chip.dim{background:#23232D;color:rgba(255,255,255,.55)}
.tp-card{background:#1C1C24;border:1px solid rgba(255,255,255,.06);border-radius:18px;padding:16px 18px;display:flex;flex-direction:column;gap:12px;min-width:0}
.tp-h3{margin:0;font:700 15px Inter,system-ui,sans-serif;color:#fff;display:flex;justify-content:space-between;align-items:center;gap:8px}
.tp-link{border:0;background:transparent;color:${GOLD};font:600 13px Inter,system-ui,sans-serif;cursor:pointer;padding:0}
.tp-link:hover{text-decoration:underline}
.tp-muted{color:rgba(255,255,255,.55);font:500 12.5px Inter,system-ui,sans-serif}
.tp-small{font:500 12px Inter,system-ui,sans-serif;color:rgba(255,255,255,.5)}
.tp-kv{display:flex;justify-content:space-between;gap:12px;font:13.5px Inter,system-ui,sans-serif;padding:8px 0;border-top:1px solid rgba(255,255,255,.06)}
.tp-kv:first-child{border-top:0}
.tp-kv span{color:rgba(255,255,255,.55)}
.tp-kv b{font-weight:600;color:#fff;text-align:right}
.tp-kv.tot{border-top:1px solid rgba(255,255,255,.2)}
.tp-kv.tot span,.tp-kv.tot b{color:#fff;font-weight:700}
.tp-kv.gold b{color:${GOLD}}
.tp-note{background:#14141A;border-radius:12px;padding:10px 12px;font:12.5px/1.45 Inter,system-ui,sans-serif;color:rgba(255,255,255,.72);white-space:pre-wrap;overflow-wrap:anywhere}
.tp-person{display:flex;gap:12px;align-items:center;min-width:0}
.tp-av{width:44px;height:44px;border-radius:50%;flex:none;display:grid;place-items:center;font:800 14px Inter,system-ui,sans-serif;background:rgba(232,197,71,.16);color:${GOLD};object-fit:cover}
.tp-pinfo{display:flex;flex-direction:column;gap:2px;min-width:0}
.tp-pinfo b{font:700 15px Inter,system-ui,sans-serif;color:#fff}
.tp-pinfo span{font:500 12.5px Inter,system-ui,sans-serif;color:rgba(255,255,255,.55)}
.tp-pinfo .tp-live{color:${GOLD};font-weight:600}
.tp-row{display:flex;flex-wrap:wrap;gap:8px}
.tp-row-end{display:flex;flex-wrap:wrap;gap:8px;justify-content:flex-end}
.tp-btn{height:40px;padding:0 14px;border-radius:999px;border:1px solid rgba(255,255,255,.16);background:transparent;color:#fff;font:600 13.5px Inter,system-ui,sans-serif;cursor:pointer;display:inline-flex;align-items:center;justify-content:center;text-decoration:none}
.tp-btn:hover{background:#23232D}
.tp-btn.sm{height:32px;padding:0 12px;font-size:12.5px}
.tp-btn.gold{background:${GOLD};border-color:${GOLD};color:#14141A}
.tp-rail{display:flex;flex-direction:column;gap:16px;position:relative;padding-left:24px}
.tp-stop{position:relative;display:flex;flex-direction:column;gap:2px;min-width:0}
.tp-stop::before{content:"";position:absolute;left:-24px;top:16px;width:12px;height:12px;border-radius:50%;border:3px solid ${GOLD};background:#1C1C24;box-sizing:border-box}
.tp-stop.end::before{border-color:#fff}
.tp-stop:not(.end)::after{content:"";position:absolute;left:-19px;top:28px;bottom:-32px;width:2px;background:linear-gradient(${GOLD},#fff)}
.tp-stop b{font:600 14px Inter,system-ui,sans-serif;color:#fff;overflow-wrap:anywhere}
.tp-tl{display:flex;gap:12px;align-items:flex-start;font:13.5px Inter,system-ui,sans-serif}
.tp-dot{width:10px;height:10px;border-radius:50%;margin-top:4px;flex:none;border:2px solid #4B4B57;box-sizing:border-box}
.tp-dot.on{border-color:${GOLD};background:${GOLD}}
.tp-tlw{flex:1;color:#fff;min-width:0}
.tp-tlt{color:rgba(255,255,255,.5);white-space:nowrap}
.tp-ov{position:fixed;inset:0;background:rgba(5,5,8,.72);display:flex;justify-content:center;align-items:flex-start;padding:80px 16px 16px;box-sizing:border-box;z-index:60}
.tp-dlg{width:100%;max-width:420px;background:#1C1C24;border:1px solid rgba(255,255,255,.08);border-radius:20px;padding:20px;display:flex;flex-direction:column;gap:14px;box-sizing:border-box}
.tp-dh{display:flex;justify-content:space-between;align-items:flex-start;gap:12px}
.tp-dh h2{margin:0;font:700 18px Inter,system-ui,sans-serif;color:#fff}
.tp-x{width:34px;height:34px;border-radius:50%;border:1px solid rgba(255,255,255,.16);background:transparent;color:#fff;font-size:16px;cursor:pointer;flex:none}
.tp-phone{font:700 26px Inter,system-ui,sans-serif;color:#fff;user-select:all}
.tp-skel{height:120px;border-radius:18px;background:linear-gradient(90deg,#1C1C24,#23232D,#1C1C24);background-size:200% 100%;animation:tpsk 1.2s infinite}
@keyframes tpsk{to{background-position:-200% 0}}
.tp-dlg-wide{max-width:600px}
.tp-air{display:flex;flex-wrap:wrap;gap:6px;align-items:center;margin-top:4px}
.tp-airlogo{width:18px;height:18px;border-radius:5px;background:#fff;object-fit:cover;flex:none}
.tp-airlogo.big{width:36px;height:36px;border-radius:9px}
.tp-airlogo.none{display:grid;place-items:center;background:#23232D;color:#fff;font-size:16px}
.tp-airgrid{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:8px;max-height:380px;overflow-y:auto}
.tp-airtile{display:flex;flex-direction:column;align-items:flex-start;gap:6px;padding:10px;border-radius:14px;border:1px solid rgba(255,255,255,.1);background:#14141A;color:#F4F4F5;font:600 13px Inter,system-ui,sans-serif;cursor:pointer;text-align:left}
.tp-airtile:hover{border-color:rgba(255,255,255,.25)}
.tp-airtile.on{border-color:#E8C547;background:rgba(232,197,71,.08)}
.tp-stop .tp-link{align-self:flex-start;margin-top:4px}
`;
// guard-pin trip_page_modern: la página del viaje moderna (dueño 2026-12-14, dibujo aprobado trip_finished / trip_live / trip_vip_pending): encabezado con el carro de la categoría, barra de 6 pasos, mapa + línea de tiempo + ruta a la izquierda, pasajero | conductor, dinero, chats del viaje y Waybill a la derecha.
const TQ_CSS=`
.tq{display:flex;flex-direction:column;gap:12px;min-width:0;font-family:Inter,system-ui,sans-serif;color:#e9e9ee;--tq-card:#14141a;--tq-line:#1f1f27;--tq-line2:#2a2a33}
.tq *{box-sizing:border-box}
.tq button{font-family:inherit}
.tq-card{background:var(--tq-card);border:1px solid var(--tq-line);border-radius:18px;padding:13px 16px;position:relative;min-width:0}
.tq-h3{margin:0;font-size:14px;font-weight:800;display:flex;align-items:center;gap:8px;color:#fff}
.tq-h3 .r{margin-left:auto;font-size:12px;font-weight:600;color:#8b8b96;display:flex;gap:6px;align-items:center}
.tq-lnk{color:#E8C547;font-weight:700;font-size:12px;display:inline-flex;gap:4px;align-items:center;white-space:nowrap;background:none;border:0;padding:0;cursor:pointer}
.tq-lnk svg{width:13px;height:13px}
.tq-btn{border-radius:11px;padding:9px 14px;font-weight:700;border:1px solid var(--tq-line2);background:#16161c;color:#e9e9ee;display:inline-flex;gap:7px;align-items:center;justify-content:center;font-size:13px;white-space:nowrap;cursor:pointer;line-height:1.2}
.tq-btn svg{width:15px;height:15px;flex:none}
.tq-btn:hover{background:#1d1d25}
.tq-btn:disabled{opacity:.42;cursor:default}
.tq-btn.gold{background:#E8C547;color:#16130a;border-color:#E8C547}
.tq-btn.goldo{background:#E8C5471a;color:#E8C547;border-color:#E8C54766}
.tq-btn.blue{background:#3B82F61f;color:#8DB5FF;border-color:#3B82F655}
.tq-btn.red{background:#FF453A1f;color:#FF6B61;border-color:#FF453A55}
.tq-btn.sm{padding:6px 10px;font-size:12px;border-radius:9px}
.tq-pill{font-size:11.5px;font-weight:700;border-radius:20px;padding:3px 9px;display:inline-flex;gap:6px;align-items:center;white-space:nowrap}
.tq-dot{width:8px;height:8px;border-radius:50%;display:inline-block;flex:none}
.p-green{color:#5BD879;background:#34C7591f}.p-blue{color:#6CA2FF;background:#3B82F622}.p-red{color:#FF7B72;background:#FF453A22}.p-gold{color:#E8C547;background:#E8C54722}.p-grey{color:#a3a3b0;background:#ffffff0d}
.tq-hero{background:var(--tq-card);border:1px solid var(--tq-line);border-radius:20px;overflow:visible;position:relative}
.tq-hero.vip{background:linear-gradient(100deg,#1f1a0d 0%,#16150f 22%,#14141a 46%);border-color:#2c2717}
.tq-hero.live{background:linear-gradient(100deg,#0f1a2e 0%,#131826 24%,#14141a 50%);border-color:#1d2a42}
.tq-hrow{display:grid;grid-template-columns:36px 122px minmax(0,1fr) auto;gap:16px;align-items:center;padding:12px 18px 9px}
.tq-back{width:36px;height:36px;border-radius:50%;border:1px solid var(--tq-line2);background:#17171e;display:grid;place-items:center;color:#cfcfd8;align-self:start;margin-top:2px;cursor:pointer;padding:0}
.tq-back svg{width:16px;height:16px;transform:rotate(180deg)}
.tq-hcar{display:flex;flex-direction:column;align-items:center;gap:1px}
.tq-hcar .tag{letter-spacing:.12em;font-size:10px;font-weight:800;color:#a3a3b0}
.tq-hcar.vipc .tag{color:#E8C547}
.tq-carimg{position:relative;display:grid;place-items:center}
.tq-carimg::before{content:"";position:absolute;inset:18% 4% 8%;background:radial-gradient(closest-side,#3a3a48aa,transparent);border-radius:50%}
.tq-carimg img{position:relative;width:100%;display:block;filter:drop-shadow(0 6px 6px #0008) brightness(1.18)}
.tq-ht{min-width:0}
.tq-l1{display:flex;align-items:center;gap:10px;white-space:nowrap;min-width:0}
.tq-l1 h1{font-size:25px;margin:0;font-weight:800;letter-spacing:-.01em;color:#fff}
.tq-when{color:#8b8b96;font-size:12.5px;font-weight:500;margin-left:2px;overflow:hidden;text-overflow:ellipsis}
.tq-l2{display:flex;gap:6px;margin-top:7px;flex-wrap:wrap;overflow:hidden;max-height:58px}
.tq-hc{font-size:11.5px;font-weight:700;border-radius:8px;padding:3px 8px;display:inline-flex;gap:5px;align-items:center;white-space:nowrap;background:#ffffff0d;color:#c9c9d2;border:1px solid #ffffff0a}
.tq-hc svg{width:12px;height:12px}
.tq-hc.vip{color:#E8C547;background:#E8C5471a;border-color:#E8C54755;letter-spacing:.04em}
.tq-hc.cruise{color:#E8C547;background:#E8C5470f;border-color:#E8C54733}
.tq-hc.port{color:#9fd3ff;background:#3B82F614;border-color:#3B82F633}
.tq-l3{display:flex;align-items:center;gap:8px;margin-top:9px;font-size:13.5px;white-space:nowrap;min-width:0}
.tq-l3 .a,.tq-l3 .b{width:11px;height:11px;border-radius:50%;flex:none}
.tq-l3 .a{border:3px solid #E8C547}.tq-l3 .b{border:3px solid #fff}
.tq-l3 b{font-weight:700;overflow:hidden;text-overflow:ellipsis;min-width:0;color:#fff}
.tq-l3 i{font-style:normal;color:#8b8b96;font-weight:600;font-size:12.5px;flex:none}
.tq-l3 i u{text-decoration:none;color:#6f6f7a}
.tq-l3 .ar{color:#4f4f5a;flex:none;display:flex}.tq-l3 .ar svg{width:14px;height:14px}
.tq-hr{display:flex;flex-direction:column;align-items:flex-end;gap:10px;align-self:stretch;justify-content:space-between}
.tq-acts{display:flex;gap:8px;flex-wrap:wrap;justify-content:flex-end}
.tq-status{text-align:right;line-height:1.15}
.tq-status .big{font-size:21px;font-weight:800;letter-spacing:-.01em}
.tq-status .s{font-size:12px;color:#8b8b96;margin-top:3px;font-weight:500}
.c-green{color:#5BD879}.c-blue{color:#7FAEFF}.c-gold{color:#E8C547}.c-red{color:#FF7B72}
.tq-stp{position:relative;display:grid;padding:9px 18px 9px;border-top:1px solid #ffffff0b}
.tq-seg{position:absolute;top:19px;height:3px;border-radius:2px}
.tq-seg.done{background:#E8C547}
.tq-seg.cur{background:linear-gradient(90deg,#E8C547 0%,#3B82F6 38%,#3B82F6 52%,#2a2a33 52%)}
.tq-seg.pend{background:repeating-linear-gradient(90deg,#34343e 0 5px,transparent 5px 9px)}
.tq-seg.wait{background:repeating-linear-gradient(90deg,#E8C547 0 6px,transparent 6px 10px)}
.tq-seg.red{background:#FF453A88}
.tq-dur{position:absolute;top:11px;transform:translateX(-50%);font-size:10.5px;font-weight:700;color:#b9b9c4;background:#14141a;border:1px solid #2a2a33;border-radius:10px;padding:1px 7px;white-space:nowrap;z-index:2}
.tq-hero.vip .tq-dur{background:#151510}.tq-hero.live .tq-dur{background:#14161f}
.tq-dur.cur{color:#8DB5FF;border-color:#3B82F655}.tq-dur.gd{color:#E8C547;border-color:#E8C54766}
.tq-st{display:flex;flex-direction:column;align-items:center;text-align:center;position:relative;min-width:0}
.tq-nd{width:22px;height:22px;border-radius:50%;display:grid;place-items:center;position:relative;z-index:1}
.tq-nd.done{background:#E8C547;color:#16130a}.tq-nd.done svg{width:13px;height:13px;stroke-width:3}
.tq-nd.cur{background:#0f1830;border:3px solid #3B82F6;box-shadow:0 0 0 5px #3B82F62b}
.tq-nd.cur::after{content:"";width:7px;height:7px;border-radius:50%;background:#7FAEFF}
.tq-nd.wait{background:#1d1709;border:3px solid #E8C547;box-shadow:0 0 0 5px #E8C5472b}
.tq-nd.wait::after{content:"";width:7px;height:7px;border-radius:50%;background:#E8C547}
.tq-nd.pend{background:#14141a;border:2px solid #3a3a45}
.tq-nd.red{background:#FF453A;color:#fff}.tq-nd.red svg{width:12px;height:12px;stroke-width:3}
.tq-st .lb{font-size:12.5px;font-weight:700;margin-top:6px;white-space:nowrap;color:#fff}
.tq-st .tm{font-size:11.5px;color:#8b8b96;font-weight:600;white-space:nowrap}
.tq-st.pend .lb{color:#8b8b96}.tq-st .tm.est{color:#6f6f7a;font-style:italic}
.tq-st.cur .lb{color:#9EC0FF}.tq-st.cur .tm{color:#7FAEFF}
.tq-st.wait .lb{color:#E8C547}.tq-st.wait .tm{color:#c9a83a}
.tq-st.red .lb{color:#FF7B72}
.tq-vipban{display:grid;grid-template-columns:40px minmax(0,1fr) minmax(160px,250px) 84px auto;gap:14px;align-items:center;margin:0 18px 10px;padding:9px 12px 9px 10px;border-radius:14px;background:linear-gradient(90deg,#3a2f0e,#2a2410 45%,#211d10);border:1px solid #E8C54788;box-shadow:0 0 0 3px #E8C54714}
.tq-vipban .crown{width:40px;height:40px;border-radius:11px;background:#E8C547;color:#16130a;display:grid;place-items:center}
.tq-vipban .crown svg{width:21px;height:21px}
.tq-vipban .vt b{display:block;font-size:14.5px;font-weight:800;color:#fff}
.tq-vipban .vt small{display:block;font-size:12px;color:#d9cfa8;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tq-vsl{display:flex;align-items:center;gap:9px;font-size:11.5px;font-weight:700;color:#cdbf8e}
.tq-vsl input{flex:1;accent-color:#E8C547;cursor:pointer;min-width:60px}
.tq-vpc{text-align:center;line-height:1.1}.tq-vpc b{display:block;font-size:20px;font-weight:800;color:#E8C547}.tq-vpc small{font-size:11px;color:#d9cfa8;font-weight:600;white-space:nowrap}
.tq-vipban .err{grid-column:2/-1;color:#FF9A7A;font-size:12px}
.tq-grid{display:grid;grid-template-columns:minmax(0,624px) minmax(0,1fr);gap:14px;align-items:start}
.tq-colA,.tq-colR{display:flex;flex-direction:column;gap:12px;min-width:0}
.tq-duo{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1fr);gap:12px;align-items:stretch;min-width:0}
.tq-stack{display:flex;flex-direction:column;gap:12px;min-width:0}
@media(max-width:1500px){.tq-grid{grid-template-columns:minmax(0,1fr) minmax(0,1fr)}}
@media(max-width:1180px){.tq-grid{grid-template-columns:minmax(0,1fr)}.tq-hrow{grid-template-columns:36px 96px minmax(0,1fr)}.tq-hr{grid-column:1/-1;align-items:stretch}.tq-acts{justify-content:flex-start}.tq-status{text-align:left}}
@media(max-width:760px){.tq-duo{grid-template-columns:minmax(0,1fr)}.tq-hrow{grid-template-columns:36px minmax(0,1fr)}.tq-hcar{display:none}.tq-stp{overflow-x:auto}.tq-vipban{grid-template-columns:40px minmax(0,1fr)}.tq-people{grid-template-columns:minmax(0,1fr)!important}.tq-people .vr{display:none}}
.tq-map{position:relative;height:380px;border-radius:18px;overflow:hidden;box-shadow:0 0 0 1px var(--tq-line);background:#0f1626}
.tq-map>.tp-canvas{position:absolute;inset:0}
.tq-glass{background:#0b0b10e0;border:1px solid #ffffff14;border-radius:13px;backdrop-filter:blur(6px);box-shadow:0 6px 20px #0007}
.tq-mtl{position:absolute;left:12px;top:12px;padding:9px 12px;z-index:3;max-width:calc(100% - 80px);pointer-events:none}
.tq-mtl .t{font-weight:800;font-size:13.5px;display:flex;gap:7px;align-items:center;color:#fff}
.tq-mtl .s{font-size:12px;color:#a3a3b0;margin-top:1px}.tq-mtl .s b{color:#fff}
.tq-zoom{position:absolute;right:12px;top:12px;display:flex;flex-direction:column;overflow:hidden;padding:0;z-index:3}
.tq-zoom button{width:32px;height:30px;display:grid;place-items:center;color:#e9e9ee;background:none;border:0;cursor:pointer;padding:0}
.tq-zoom button+button{border-top:1px solid #ffffff14}.tq-zoom svg{width:15px;height:15px}
.tq-mbr{position:absolute;right:12px;bottom:34px;display:flex;gap:8px;z-index:3}
.tq-mbr .tq-btn{background:#0b0b10e0;border-color:#ffffff1c;padding:7px 11px;font-size:12px}
.tq-mbr .tq-btn.on{color:#8DB5FF;border-color:#3B82F666}
.tq-legend{position:absolute;left:12px;bottom:34px;padding:7px 11px;font-size:11.5px;color:#c9c9d2;display:flex;gap:12px;align-items:center;z-index:3;pointer-events:none}
.tq-legend span{display:flex;gap:6px;align-items:center;white-space:nowrap}
.tq-legend i{display:inline-block;width:18px;height:4px;border-radius:2px}
.tq-mlab{position:absolute;top:50%;font:700 11.5px Inter,system-ui,sans-serif;white-space:nowrap;padding:4px 8px;border-radius:9px;background:#0b0b10eb;border:1px solid #ffffff1a;display:flex;gap:6px;align-items:center;box-shadow:0 4px 12px #0008;color:#fff;pointer-events:none}
.tq-mlab.r{left:calc(100% + 9px);transform:translateY(-50%)}.tq-mlab.l{right:calc(100% + 9px);transform:translateY(-50%)}
.tq-mlab.u{left:50%;top:auto;bottom:calc(100% + 6px);transform:translateX(-50%)}
.tq-mlab em{font-style:normal;color:#9a9aa5;font-weight:600}.tq-mlab .k{color:#E8C547}
.tq-mlab.g{border-color:#E8C54755}.tq-mlab.bl{border-color:#3B82F666;color:#cfe0ff}.tq-mlab.gr{border-color:#34C75966;color:#d4f5dc}
.tq-mlab img{width:15px;height:15px;border-radius:3px;background:#fff;object-fit:cover}
.tq-mlab .av{width:18px;height:18px;border-radius:50%;overflow:hidden;background:#333;display:grid;place-items:center;font-size:8px}
.tq-mlab .av img{width:100%;height:100%;border-radius:0;object-fit:cover}
.tp-car.on-pickup svg path{fill:#3B82F6;stroke:#fff}.tp-car.on-trip svg path{fill:#34C759;stroke:#fff}
.tp-car .tq-mlab{position:absolute}
.tp-car.on-pickup{background:rgba(59,130,246,.22)}.tp-car.on-trip{background:rgba(52,199,89,.22)}
.tq-people{display:grid;grid-template-columns:minmax(0,1fr) 1px minmax(0,1fr);padding:0}
.tq-people .vr{background:var(--tq-line)}
.tq-ps{padding:13px 16px 14px;min-width:0;display:flex;flex-direction:column}
.tq-ps .hd{display:flex;align-items:center;gap:8px;font-size:10.5px;letter-spacing:.09em;color:#8b8b96;font-weight:800}
.tq-ps .hd .id{margin-left:auto;letter-spacing:0;font-size:11.5px;color:#6f6f7a;font-weight:600}
.tq-lvl{font-size:10.5px;font-weight:800;letter-spacing:.02em;border-radius:7px;padding:1px 7px;display:inline-flex;gap:4px;align-items:center}
.tq-lvl.oro{color:#16130a;background:linear-gradient(135deg,#f6dc77,#c9a22e)}
.tq-lvl.platino{color:#11161d;background:linear-gradient(135deg,#eef2f7,#9fb0c4)}
.tq-lvl.elite{color:#fff;background:linear-gradient(135deg,#7c5cff,#3b2aa8)}
.tq-pid{display:flex;gap:12px;align-items:center;margin-top:10px;min-width:0}
.tq-pid .nm{font-size:17px;font-weight:800;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#fff}
.tq-pid .ln{font-size:12.5px;color:#a3a3b0;display:flex;gap:6px;align-items:center;white-space:nowrap;margin-top:1px;overflow:hidden}
.tq-pid .ln .sep{color:#4a4a55}
.tq-stars{color:#E8C547;display:inline-flex;align-items:center;gap:2px;font-weight:700}.tq-stars svg{width:11px;height:11px}
.tq-av{border-radius:50%;overflow:hidden;flex:none;display:grid;place-items:center;background:#2a2a33;color:#cfcfd8;font-weight:800;position:relative}
.tq-av img{width:100%;height:100%;object-fit:cover;display:block}
.tq-av img.face{position:absolute;height:auto;max-width:none;object-fit:initial}
.tq-ring{border-radius:50%;padding:3px;flex:none;display:inline-block}
.tq-ring .tq-av{box-shadow:0 0 0 2px #0b0b0f}
.tq-facts{display:grid;grid-template-columns:1fr 1fr;gap:6px;margin-top:9px}
.tq-fact{background:#ffffff06;border:1px solid #ffffff0b;border-radius:11px;padding:6px 10px;min-width:0}
.tq-fact small{display:block;font-size:10.5px;color:#7d7d88;font-weight:600}
.tq-fact b{font-size:12.5px;font-weight:700;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;display:block;color:#fff}
.tq-veh{display:grid;grid-template-columns:92px minmax(0,1fr);gap:10px;align-items:center;margin-top:9px;background:#ffffff06;border:1px solid #ffffff0b;border-radius:12px;padding:5px 10px 5px 6px}
.tq-veh .vn{font-size:13px;font-weight:700;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#fff}
.tq-veh .vs{font-size:11.5px;color:#8b8b96;display:flex;gap:5px;align-items:center;margin-top:3px;white-space:nowrap;overflow:hidden}
.tq-plate{display:inline-flex;align-items:center;gap:5px;font:700 11px/1 Consolas,"Segoe UI Mono",monospace;letter-spacing:.06em;color:#e9e9ee;background:#1c1c24;border:1px solid #2e2e38;border-radius:6px;padding:3px 6px;white-space:nowrap}
.tq-plate i{font-style:normal;font:800 9px Inter,sans-serif;color:#16130a;background:#cfcfd6;border-radius:3px;padding:1px 3px;letter-spacing:0}
.tq-pact{display:grid;grid-template-columns:repeat(3,1fr);gap:7px;margin-top:auto;padding-top:11px}
.tq-pact .tq-btn{padding:7px 8px;font-size:12.5px}
.tq-nodrv{width:62px;height:62px;border-radius:50%;border:2px dashed #E8C54788;display:grid;place-items:center;color:#E8C547;font-weight:800;font-size:22px;flex:none}
.tq-mtop{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-top:11px}
.tq-mbox{border-radius:13px;padding:8px 11px;background:#ffffff07;border:1px solid #ffffff0c;min-width:0}
.tq-mbox small{font-size:11px;color:#8b8b96;font-weight:600;display:block;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tq-mbox b{font-size:20px;font-weight:800;letter-spacing:-.01em;display:block;margin-top:1px;color:#fff}
.tq-mbox em{font-style:normal;font-size:11px;color:#8b8b96;font-weight:600}
.tq-mbox.g{background:linear-gradient(160deg,#2a2412,#17160f);border-color:#E8C54744}.tq-mbox.g b{color:#E8C547}
.tq-rows{margin-top:8px}
.tq-rw{display:flex;align-items:center;gap:8px;padding:4.5px 0;font-size:13px;border-bottom:1px solid #ffffff09}
.tq-rw:last-child{border-bottom:0}
.tq-rw .k{color:#a3a3b0;white-space:nowrap;display:flex;gap:6px;align-items:center;min-width:0;overflow:hidden}
.tq-rw .v{margin-left:auto;font-weight:700;white-space:nowrap;color:#fff}
.tq-rw.strong .k{color:#e9e9ee;font-weight:700}
.tq-rw .v.gd{color:#E8C547}.tq-rw .v.gr{color:#5BD879}.tq-rw .v.mu{color:#8b8b96;font-weight:600}
.tq-sep{height:4px}
.tq-pct{font-size:11px;font-weight:800;color:#E8C547;border:1px solid #E8C54766;border-radius:7px;padding:1px 6px;display:inline-flex;gap:3px;align-items:center;background:none;cursor:pointer}
.tq-pct svg{width:11px;height:11px}
.tq-note{margin-top:9px;border-radius:12px;padding:8px 11px;font-size:12.5px;color:#cfcfd8;background:#ffffff07;border:1px solid #ffffff0c;display:flex;gap:8px;align-items:flex-start;line-height:1.4}
.tq-note svg{width:14px;height:14px;flex:none;margin-top:2px;color:#E8C547}
.tq-note.ok{color:#7BE0A6}.tq-note.bad{color:#FF9A7A}
.tq-mbtns{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1fr);gap:7px;margin-top:10px}
.tq-mbtns .tq-btn{padding:8px;font-size:12.5px;overflow:hidden}
.tq-lock{font-size:11px;color:#7d7d88;text-align:center;margin-top:4px}
.tq-mfoot{margin-top:12px;padding-top:10px;border-top:1px solid #ffffff0b;display:flex;align-items:center;gap:8px;font-size:12.5px}
.tq-mfoot .rc{display:flex;gap:9px;align-items:center;min-width:0}
.tq-ico{width:28px;height:28px;border-radius:9px;border:1px solid var(--tq-line2);background:#17171e;display:grid;place-items:center;color:#cfcfd8;flex:none}.tq-ico svg{width:14px;height:14px}
.tq-mfoot .rc b{display:block;font-size:12.5px;color:#fff}.tq-mfoot .rc small{color:#8b8b96;font-size:11px;display:block;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tq-mfoot .x{margin-left:auto;display:flex;gap:6px}
.tq-tl{margin-top:10px}
.tq-ti{display:grid;grid-template-columns:20px minmax(0,1fr) auto;gap:0 9px;position:relative}
.tq-ti .rl{display:flex;flex-direction:column;align-items:center}
.tq-ti .dt{width:12px;height:12px;border-radius:50%;margin-top:3px;flex:none}
.tq-ti .dt.done{background:#E8C547;box-shadow:0 0 0 3px #E8C54722}
.tq-ti .dt.cur{background:#3B82F6;box-shadow:0 0 0 4px #3B82F633}
.tq-ti .dt.wait{background:#1d1709;border:3px solid #E8C547;box-shadow:0 0 0 4px #E8C54726}
.tq-ti .dt.pend{border:2px solid #3a3a45}
.tq-ti .dt.red{background:#FF453A;box-shadow:0 0 0 3px #FF453A33}
.tq-ti .ln{width:2px;flex:1;background:#E8C54788;margin:3px 0 0;min-height:10px}
.tq-ti .ln.pend{background:repeating-linear-gradient(#3a3a45 0 3px,transparent 3px 6px)}
.tq-ti .ln.cur{background:linear-gradient(#3B82F6,#3B82F633)}
.tq-ti .tx{padding-bottom:7px;min-width:0}
.tq-ti .tx b{font-size:13px;font-weight:700;display:block;white-space:nowrap;color:#fff}
.tq-ti .tx small{display:block;font-size:11.5px;color:#8b8b96;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tq-ti .tm{font-size:12px;font-weight:700;color:#d4d4dc;white-space:nowrap;padding-top:1px}
.tq-ti .tm.mu{color:#6f6f7a;font-weight:600}.tq-ti .tm.est{color:#7FAEFF;font-style:italic;font-weight:600}
.tq-ti.pend .tx b{color:#8b8b96}.tq-ti.cur .tx b{color:#9EC0FF}.tq-ti.wait .tx b{color:#E8C547}.tq-ti.red .tx b{color:#FF7B72}
.tq-gap{display:grid;grid-template-columns:20px minmax(0,1fr);gap:0 9px;margin:-4px 0 4px}
.tq-gap span{font-size:11px;font-weight:700;color:#b9b9c4;background:#ffffff0a;border-radius:7px;padding:1px 7px;justify-self:start;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:100%}
.tq-gap span.cur{color:#8DB5FF;background:#3B82F61a}.tq-gap span.gd{color:#E8C547;background:#E8C54714}.tq-gap span.rd{color:#FF7B72;background:#FF453A1a}
.tq-rails{display:grid;grid-template-columns:14px minmax(0,1fr) auto;gap:0 10px;margin-top:11px}
.tq-rails .a,.tq-rails .b{width:12px;height:12px;border-radius:50%;margin-top:3px;display:block}
.tq-rails .a{border:3px solid #E8C547}.tq-rails .b{border:3px solid #fff}
.tq-rails .vl{width:2px;background:linear-gradient(#E8C547,#fff);margin:3px auto;height:30px;display:block}
.tq-rails .nm{font-size:13px;font-weight:700;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#fff}
.tq-rails .ad{font-size:11.5px;color:#8b8b96;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;padding-bottom:9px}
.tq-rails .t{font-size:12px;font-weight:700;color:#d4d4dc;white-space:nowrap;text-align:right}
.tq-rails .t.est{color:#7FAEFF;font-style:italic;font-weight:600}
.tq-rails .t small{display:block;font-size:10.5px;color:#7d7d88;font-weight:600;font-style:normal}
.tq-dest{margin-top:4px;border-radius:13px;padding:9px 10px;display:grid;grid-template-columns:38px minmax(0,1fr);gap:10px;align-items:center;background:#3B82F60f;border:1px solid #3B82F62e}
.tq-dest.miss{background:#E8C5470b;border-color:#E8C54733}
.tq-dest .lg{width:38px;height:38px;border-radius:10px;background:#fff;display:grid;place-items:center;overflow:hidden}
.tq-dest .lg img{width:34px;height:34px;object-fit:contain}
.tq-dest .lg.pl{background:#1b2333;color:#8DB5FF}.tq-dest .lg.pl svg{width:19px;height:19px}
.tq-dest small{display:block;font-size:10.5px;color:#8b8b96;font-weight:700;letter-spacing:.04em;text-transform:uppercase}
.tq-dest b{display:block;font-size:12.5px;font-weight:700;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#fff}
.tq-dest .ft{display:flex;justify-content:space-between;align-items:center;margin-top:2px;font-size:11.5px;color:#8b8b96;gap:8px}
.tq-dest .ft>span:first-child{white-space:nowrap;overflow:hidden;text-overflow:ellipsis;min-width:0}
.tq-route .cp-row{margin-top:6px;border-radius:13px;padding:9px 10px;background:#3B82F60f;border:1px solid #3B82F62e}
.tq-dnote{margin-top:10px;border-top:1px solid #ffffff0b;padding-top:9px}
.tq-dnote .h{display:flex;align-items:center;gap:6px;font-size:10.5px;letter-spacing:.08em;color:#8b8b96;font-weight:800}
.tq-dnote .h .tq-lnk{margin-left:auto;letter-spacing:0}
.tq-dnote p{margin:6px 0 0;background:#ffffff07;border:1px solid #ffffff0c;border-radius:11px;padding:7px 10px;font-size:12.5px;color:#d9d9e0;line-height:1.35;white-space:pre-wrap;overflow-wrap:anywhere}
.tq-dnote .sys{font-size:11px;color:#8b8b96;margin-top:4px;white-space:pre-wrap}
.tq-chat{display:grid;grid-template-columns:32px minmax(0,1fr) auto;gap:10px;align-items:center;padding:8px 0;border-bottom:1px solid #ffffff09;cursor:pointer;background:none;border-left:0;border-right:0;border-top:0;width:100%;text-align:left;color:inherit}
.tq-chat:last-of-type{border-bottom:0}
.tq-chat b{font-size:13px;font-weight:700;display:block;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#fff}
.tq-chat small{font-size:11.5px;color:#8b8b96;display:block;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tq-chat .tm{font-size:11px;color:#8b8b96;text-align:right;white-space:nowrap;display:flex;flex-direction:column;align-items:flex-end;gap:3px}
.tq-empty{font-size:12px;color:#7d7d88;padding:8px 0 2px;display:flex;gap:8px;align-items:center}.tq-empty svg{width:14px;height:14px}
.tq-cbtns{display:grid;grid-template-columns:1fr 1fr;gap:7px;margin-top:9px}
.tq-cbtns.one{grid-template-columns:1fr}
.tq-cbtns .tq-btn{font-size:12px;padding:7px 8px;overflow:hidden}
.tq-wb{margin-top:10px;background:#f4f2ec;color:#1b1b20;border-radius:12px;padding:10px 12px 9px;position:relative;box-shadow:inset 0 0 0 1px #ffffff40}
.tq-wb .wh{display:flex;justify-content:space-between;align-items:baseline;border-bottom:1.5px solid #1b1b20;padding-bottom:5px;gap:8px}
.tq-wb .wh b{font-size:13px;font-weight:800;letter-spacing:.14em}
.tq-wb .wh span{font-size:10.5px;font-weight:700;color:#4a4a55;font-variant-numeric:tabular-nums;white-space:nowrap}
.tq-wb .wg{display:grid;grid-template-columns:92px minmax(0,1fr);gap:2px 8px;margin-top:6px;font-size:10.6px}
.tq-wb .wg i{font-style:normal;color:#6a6a72;font-weight:600;white-space:nowrap}
.tq-wb .wg b{font-weight:700;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tq-wb .stamp{position:absolute;right:10px;bottom:9px;font-size:9.5px;font-weight:800;letter-spacing:.08em;border:1.5px solid #1f7a3a;color:#1f7a3a;border-radius:5px;padding:1px 5px;transform:rotate(-6deg);background:#f4f2ec}
.tq-wb .stamp.up{border-color:#2558b8;color:#2558b8}.tq-wb .stamp.no{border-color:#b3261e;color:#b3261e}
.tq-wbtns{display:grid;grid-template-columns:1fr 1.5fr;gap:7px;margin-top:9px}
.tq-wbtns .tq-btn{font-size:12px;padding:7px 8px}
.tq-msg{font-size:12px;margin-top:6px;color:#8b8b96}.tq-msg.bad{color:#FF9A7A}.tq-msg.ok{color:#7BE0A6}
.tq-more{position:relative}
.tq-menu{position:absolute;top:calc(100% + 6px);right:0;min-width:240px;background:#1b1b22;border:1px solid #2a2a33;border-radius:14px;padding:6px;display:flex;flex-direction:column;gap:2px;z-index:40;box-shadow:0 14px 34px rgba(0,0,0,.5)}
.tq-menu button{justify-content:flex-start;background:none;border:0;border-radius:9px;padding:9px 10px;width:100%}
.tq-menu button:hover{background:#26262f}
.tq-menu hr{border:0;border-top:1px solid #2a2a33;margin:4px 0}
.tq-items{display:flex;flex-direction:column;gap:2px;max-height:50vh;overflow:auto}
`;

function ensureCss(){
 if(typeof document==="undefined")return;
 if(!document.getElementById("trm-mapbox-css")){const l=document.createElement("link");l.id="trm-mapbox-css";l.rel="stylesheet";l.href=new URL("./vendor-mapbox-EidcXNcp.css",import.meta.url).href;document.head.appendChild(l)}
 if(!document.getElementById("tp-css")){const s=document.createElement("style");s.id="tp-css";s.textContent=CSS;document.head.appendChild(s)}
 if(!document.getElementById("tq-css")){const s=document.createElement("style");s.id="tq-css";s.textContent=TQ_CSS;document.head.appendChild(s)}
}

// ── Small helpers ─────────────────────────────────────────────────────
const TZ="America/New_York";
const MES=["ene","feb","mar","abr","may","jun","jul","ago","sep","oct","nov","dic"];
function when(d){if(!d)return null;const x=d instanceof Date?d:new Date(d);if(isNaN(x.getTime()))return null;const p=Object.fromEntries(new Intl.DateTimeFormat("en-US",{timeZone:TZ,year:"numeric",month:"numeric",day:"numeric",hour:"numeric",minute:"2-digit",hour12:true}).formatToParts(x).map(q=>[q.type,q.value]));return`${+p.day} ${MES[+p.month-1]} · ${p.hour}:${p.minute} ${p.dayPeriod}`}
const firstName=n=>{const s=String(n||"").trim();return s?s.split(/\s+/)[0]:""};
const TIER={standard:"Standard",sedan:"Standard",economy:"Standard",compact:"Compact",comfort:"Comfort",premium:"Premium",vip:"VIP",electric_pro:"Electric Pro",suv:"SUV",xl:"XL"};
const tierName=v=>{const k=String(v||"").toLowerCase();return TIER[k]||(v?String(v):"")};
function metersBetween(a,b){const R=6371e3,r=x=>x*Math.PI/180;const dl=r(b.lat-a.lat),dn=r(b.lng-a.lng);const h=Math.sin(dl/2)**2+Math.cos(r(a.lat))*Math.cos(r(b.lat))*Math.sin(dn/2)**2;return 2*R*Math.asin(Math.sqrt(h))}
function bearing(a,b){const r=x=>x*Math.PI/180;const y=Math.sin(r(b.lng-a.lng))*Math.cos(r(b.lat));const x=Math.cos(r(a.lat))*Math.sin(r(b.lat))-Math.sin(r(a.lat))*Math.cos(r(b.lat))*Math.cos(r(b.lng-a.lng));return(Math.atan2(y,x)*180/Math.PI+360)%360}
function isReservation(t){const s=t.scheduledAtDate,c=t.createdAt;return!!(s&&c&&s.getTime()-c.getTime()>=3*60e3)}
function textOf(node){if(node==null||node===false)return"";if(typeof node==="string"||typeof node==="number")return String(node);if(Array.isArray(node))return node.map(textOf).join("");return node.props?textOf(node.props.children):""}
const kidsOf=node=>node&&node.props?(Array.isArray(node.props.children)?node.props.children:[node.props.children]).filter(c=>c!=null&&c!==false&&c!==true):[];

// Where the trip stands. The panel model folds driver_en_route and a
// reservation with its driver into "accepted"; the server's raw status
// (from /live) tells them apart.
function stage(raw,panel){
 const s=String(raw||"").toLowerCase();
 if(s)return({requested:0,scheduled:0,scheduled_accepted:1,scheduled_active:1,accepted:1,driver_assigned:1,driver_en_route:2,arrived:3,driver_arrived:3,in_trip:4,in_progress:4,completed:5,cancelled:-1,canceled:-1})[s]??null;
 return({requested:0,scheduled:0,accepted:1,driverArrived:3,inProgress:4,completed:5,cancelled:-1})[panel]??0;
}

function Steps({t,raw}){
 const at=stage(raw,t.status);
 const labels=["Pedido","Conductor asignado","En camino","Llegó","En viaje","Terminado"];
 const times=[t.createdAt,t.acceptedAt,null,t.driverArrivedAt,t.startedAt,t.completedAt];
 if(at===-1){
  const reached=[0,1,3,4].filter(i=>times[i]);
  const rows=reached.map(i=>({label:labels[i],time:when(times[i]),bar:"tp-bar done",on:true}));
  rows.push({label:"Cancelado",time:when(t.cancelledAt)||"—",bar:"tp-bar off",on:true});
  return el("section",{className:"tp-steps","aria-label":"Progreso del viaje"},rows.map((r,i)=>el("div",{className:"tp-step",key:i},el("div",{className:r.bar}),el("span",{className:"tp-sl on"},r.label),el("span",{className:"tp-st"},r.time))));
 }
 const cur=at==null?0:at;
 return el("section",{className:"tp-steps","aria-label":"Progreso del viaje"},labels.map((label,i)=>{
  const done=i<cur||cur===5,now=i===cur&&cur!==5;
  const time=times[i]?when(times[i]):now?"ahora":done?"":"—";
  return el("div",{className:"tp-step",key:i},el("div",{className:done?"tp-bar done":now?"tp-bar now":"tp-bar"}),el("span",{className:done||now?"tp-sl on":"tp-sl"},label),el("span",{className:"tp-st"},time));
 }));
}

// ── Live data ─────────────────────────────────────────────────────────
function useLive(id,terminal){
 const[live,setLive]=React.useState(null);
 React.useEffect(()=>{if(!(id>0))return;let off=false,timer=0;
  const tick=async()=>{let next=IDLE_MS;try{const d=await apiGet(`/admin/trips/${id}/live`,{retry:{maxAttempts:1}});if(off)return;setLive(d);if(d&&d.live)next=LIVE_MS;if(d&&(d.status==="completed"||d.status==="cancelled"))return}catch{if(off)return}timer=setTimeout(tick,next)};
  tick();return()=>{off=true;clearTimeout(timer)}},[id,terminal]);
 return live;
}

function carEl(){const d=document.createElement("div");d.className="tp-car";d.innerHTML='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 2.5 L19 20.5 L12 16.6 L5 20.5 Z" fill="#E8C547" stroke="#14141A" stroke-width="1.6" stroke-linejoin="round"/></svg>';return d}
function ringEl(kind){const d=document.createElement("div");d.className=`tp-ring ${kind}`;return d}

function LiveTripMap({t,live,page,onLead,onRoute}){
 const token=getMapboxToken();
 const box=React.useRef(null),mapRef=React.useRef(null),mk=React.useRef({}),leadAt=React.useRef({t:0,p:null,target:""}),carPos=React.useRef(null),carHeading=React.useRef(0),anim=React.useRef(0),fitted=React.useRef(false);
 const[ready,setReady]=React.useState(false),[route,setRoute]=React.useState(null),[lead,setLead]=React.useState(null),[follow,setFollow]=React.useState(false);
 const pickup=okPoint({lat:t.pickupLat,lng:t.pickupLng})?{lat:t.pickupLat,lng:t.pickupLng}:null;
 const dropoff=okPoint({lat:t.dropoffLat,lng:t.dropoffLng})?{lat:t.dropoffLat,lng:t.dropoffLng}:null;
 const raw=live?String(live.status||""):"";
 const at=stage(raw,t.status);
 const polled=live&&live.driver&&okPoint(live.driver)?live.driver:null;
 // guard-pin trip_page_live_stream: the driver's own fixes from /admin/drivers/live (every ~5 s, as the Inicio) move the arrow; the 6 s poll is the fallback (dueño 2026-11-17: "dónde está, por dónde va y cuánto le falta, en tiempo real y fluido")
 const[fix,setFix]=React.useState(null);
 const driverId=polled&&polled.id!=null?Number(polled.id):Number(String(t.driverId||"").replace(/^sql_/,""))||null;
 const tracking=at>=1&&at<=4&&!!driverId;
 React.useEffect(()=>{if(!tracking||typeof EventSource==="undefined")return;let es=null,retry=null,off=false;
  const connect=()=>{if(off||document.visibilityState!=="visible")return;es?.close();es=new EventSource("/admin/drivers/live");
   es.addEventListener("driver_location",ev=>{let d;try{d=JSON.parse(ev.data)}catch{return}
    if(!d||Number(d.id)!==driverId)return;const lat=Number(d.lat),lng=Number(d.lng);if(!okPoint({lat,lng}))return;
    const sp=d.speed!=null&&isFinite(Number(d.speed))?Number(d.speed):null;
    setFix({lat,lng,at:Date.now(),mph:sp!=null&&sp>0.4?Math.round(sp*2.23694):null,heading:sp!=null&&sp>1.5&&d.heading!=null&&isFinite(Number(d.heading))?Number(d.heading):null})});
   es.onerror=()=>{es?.close();es=null;if(!off){clearTimeout(retry);retry=setTimeout(connect,3000)}}};
  const vis=()=>{if(document.visibilityState==="visible"){if(!es)connect()}else{es?.close();es=null}};
  connect();document.addEventListener("visibilitychange",vis);
  return()=>{off=true;clearTimeout(retry);es?.close();document.removeEventListener("visibilitychange",vis)}},[tracking,driverId]);
 const fresh=fix&&Date.now()-fix.at<20000;
 const drv=fresh&&polled?{...polled,lat:fix.lat,lng:fix.lng,seen_at:new Date(fix.at).toISOString()}:fresh&&tracking?{id:driverId,first_name:"",lat:fix.lat,lng:fix.lng,seen_at:new Date(fix.at).toISOString()}:polled;
 const lastFix=React.useRef(0),gap=React.useRef(5000),leadRoute=React.useRef(null),leadTrimAt=React.useRef(0);
 const stale=drv&&drv.seen_at?Date.now()-new Date(drv.seen_at).getTime()>STALE_MS:false;
 const target=at===4?dropoff:(at===1||at===2)?pickup:null;
 const cancelled=at===-1;
 // The line the driver's navigation shows (GET /live nav_route: his, fresh, this leg) - drawn instead of the panel's own route.
 const rawNav=live&&live.nav_route&&typeof live.nav_route==="object"?live.nav_route:null;
 const navKey=rawNav&&Array.isArray(rawNav.coords)?`${rawNav.leg}|${rawNav.at}|${rawNav.coords.length}`:"";
 const navLine=React.useMemo(()=>{if(!navKey)return null;const c=rawNav.coords.filter(q=>Array.isArray(q)&&q.length>=2&&isFinite(Number(q[0]))&&isFinite(Number(q[1]))).map(q=>[Number(q[0]),Number(q[1])]);return c.length>=2?{coords:c,eta_s:rawNav.eta_s,meters:rawNav.meters}:null},[navKey]);
 const navOff=React.useRef("");const[leadSrc,setLeadSrc]=React.useState(null);

 React.useEffect(()=>{const node=box.current;if(!node||!token)return;mapboxgl.accessToken=token;
  // Scrolling the page over the map must not zoom it out (owner 2026-11-16: the route "disappeared" while scrolling): Ctrl/⌘ + wheel zooms.
  const map=new mapboxgl.Map({container:node,style:navyStyle,center:pickup?[pickup.lng,pickup.lat]:[-86.8,33.45],zoom:11,maxPitch:0,dragRotate:false,pitchWithRotate:false,touchPitch:false,attributionControl:true,cooperativeGestures:true});
  mapRef.current=map;
  map.on("dragstart",()=>setFollow(false));
  map.on("load",()=>{if(mapRef.current!==map)return;map.resize();applyNavyGold(map);refineRoads(map);hideTraffic(map);
   const all=(map.getStyle()||{}).layers||[];let lastRoad=-1;all.forEach((l,i)=>{if(l.type==="line"&&/^(road|bridge|tunnel)/.test(l.id))lastRoad=i});const labels=all.find((l,i)=>i>lastRoad&&l.type==="symbol");const before=labels?labels.id:undefined;
   map.addSource("tp-route",{type:"geojson",lineMetrics:true,data:EMPTY});
   map.addLayer({id:"tp-route-line",type:"line",source:"tp-route",layout:{"line-cap":"round","line-join":"round"},paint:{"line-width":5.5,"line-opacity":1,"line-gradient":["interpolate",["linear"],["line-progress"],0,GOLD,1,"#FFFFFF"]}},before);
   // The trip still ahead while he drives to the pickup: a white dotted line (the drawing's "Viaje").
   map.addLayer({id:"tp-route-dash",type:"line",source:"tp-route",layout:{"line-cap":"round","line-join":"round"},paint:{"line-width":2.6,"line-color":"#FFFFFF","line-dasharray":[0.1,2.4],"line-opacity":0}},before);
   map.addSource("tp-lead",{type:"geojson",data:EMPTY});
   map.addLayer({id:"tp-lead-line",type:"line",source:"tp-lead",layout:{"line-cap":"round","line-join":"round"},paint:{"line-width":5.5,"line-color":GOLD}},before);
   setReady(true)});
  const ro=typeof ResizeObserver==="undefined"?null:new ResizeObserver(()=>map.resize());ro?.observe(node);
  return()=>{ro?.disconnect();cancelAnimationFrame(anim.current);/* guard-pin trip_page_marker_cleanup: mk.current also keeps _framedCar (a flag): only markers get remove() — true.remove() threw and the whole page fell back to the old one (#833, 2026-11-17) */Object.values(mk.current).forEach(m=>{if(m&&typeof m.remove==="function")m.remove()});mk.current={};mapRef.current=null;setReady(false);map.remove()}},[token]);

 // Pickup → destination, by the streets.
 const pKey=pickup?`${pickup.lat},${pickup.lng}`:"",dKey=dropoff?`${dropoff.lat},${dropoff.lng}`:"";
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;
  const put=(name,kind,p)=>{if(!p){mk.current[name]?.remove();mk.current[name]=null;return}if(!mk.current[name])mk.current[name]=new mapboxgl.Marker({element:ringEl(kind),anchor:"center"}).setLngLat([p.lng,p.lat]).addTo(map);else mk.current[name].setLngLat([p.lng,p.lat])};
  put("pick","pick",pickup);put("drop","drop",dropoff);
  if(!pickup||!dropoff){setRoute(null);return}
  const ctrl=new AbortController();
  fetchStreetRoute(pickup,dropoff,token,ctrl.signal).then(r=>{setRoute(r);onRoute&&onRoute(r.meters>0?{miles:r.meters/1609.34,minutes:Math.max(1,Math.round(r.seconds/60))}:null)}).catch(()=>{});
  return()=>ctrl.abort()},[ready,pKey,dKey]);
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;const src=map.getSource("tp-route");if(!src)return;
  src.setData(route?{type:"Feature",properties:{},geometry:{type:"LineString",coordinates:route.coords}}:EMPTY);
  const toPick=!cancelled&&!!(target&&drv)&&(at===1||at===2);
  map.setPaintProperty("tp-route-line","line-opacity",cancelled?0.3:toPick?0:target&&drv?0.35:1);
  if(map.getLayer("tp-route-dash"))map.setPaintProperty("tp-route-dash","line-opacity",toPick?0.85:0);
  // The driver's line in his state's colour: blue to the pickup, green with the rider on board (the Mapa's colours).
  if(map.getLayer("tp-lead-line"))map.setPaintProperty("tp-lead-line","line-color",at===4?GREEN:BLUE)},[ready,route,cancelled,!!(target&&drv),at]);

 // The driver's arrow glides to each new reading and turns to where it went.
 const dKey2=drv?`${drv.lat},${drv.lng}`:"";
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;
  if(!drv){mk.current.car?.remove();mk.current.car=null;carPos.current=null;return}
  const to={lat:drv.lat,lng:drv.lng};
  if(!mk.current.car){mk.current.car=new mapboxgl.Marker({element:carEl(),anchor:"center"}).setLngLat([to.lng,to.lat]).addTo(map);carPos.current=to;return}
  const from=carPos.current||to;
  const hd=fix&&fix.heading!=null&&Date.now()-fix.at<3000?fix.heading:null;
  if(hd!=null)carHeading.current=hd;else if(metersBetween(from,to)>8)carHeading.current=bearing(from,to);
  const svg=mk.current.car.getElement().querySelector("svg");if(svg)svg.style.transform=`rotate(${carHeading.current}deg)`;
  // Glide over the time fixes take to arrive (~5 s): it reaches this one as the next lands - always moving, never jump-and-stop. A jump over 3 km is a teleport.
  const nowMs=performance.now();if(lastFix.current){const g=nowMs-lastFix.current;if(g>300&&g<20000)gap.current=gap.current*0.6+g*0.4}lastFix.current=nowMs;
  cancelAnimationFrame(anim.current);const t0=nowMs,dur=metersBetween(from,to)>3000?0:Math.min(8000,Math.max(900,gap.current*1.05));
  const step=now=>{const k=dur?Math.min(1,(now-t0)/dur):1;const p={lat:from.lat+(to.lat-from.lat)*k,lng:from.lng+(to.lng-from.lng)*k};carPos.current=p;mk.current.car?.setLngLat([p.lng,p.lat]);
   if(now-leadTrimAt.current>120){leadTrimAt.current=now;trimLead(p,false)}
   if(k<1)anim.current=requestAnimationFrame(step)};
  anim.current=requestAnimationFrame(step);
  if(follow)map.easeTo({center:[to.lng,to.lat],duration:1000})},[ready,dKey2]);
 React.useEffect(()=>{const c=mk.current.car;if(c){const e=c.getElement();e.classList.toggle("stale",!!stale);e.classList.toggle("on-pickup",at>=1&&at<=3);e.classList.toggle("on-trip",at===4)}},[stale,dKey2,ready,at]);

 // Driver -> where they are going now (pickup, or the destination once on board),
 // drawn from where the car is right now: it shortens as he drives, and the
 // minutes / miles left count down with it (the route's own pace).
 const trimLead=React.useCallback((p,report)=>{const r=leadRoute.current,map=mapRef.current;if(!r||!map||!p)return null;const c=r.coords;let best=-1,bd=Infinity,bt=0;
  for(let i=0;i<c.length-1;i++){const a={lng:c[i][0],lat:c[i][1]},b={lng:c[i+1][0],lat:c[i+1][1]};const kx=Math.cos(a.lat*Math.PI/180);const ax=(b.lng-a.lng)*kx,ay=b.lat-a.lat,px=(p.lng-a.lng)*kx,py=p.lat-a.lat;const L=ax*ax+ay*ay;let u=L?(px*ax+py*ay)/L:0;u=Math.max(0,Math.min(1,u));const q={lng:a.lng+(b.lng-a.lng)*u,lat:a.lat+(b.lat-a.lat)*u};const dd=metersBetween(p,q);if(dd<bd){bd=dd;best=i;bt=u}}
  if(best<0)return null;
  const done=r.cum[best]+(r.cum[best+1]-r.cum[best])*bt,left=Math.max(0,r.total-done);
  map.getSource("tp-lead")?.setData({type:"Feature",properties:{},geometry:{type:"LineString",coordinates:[[p.lng,p.lat],...c.slice(best+1)]}});
  if(report){const l={miles:left/1609.34,minutes:Math.max(1,Math.round(r.seconds*(r.total?left/r.total:1)/60))};setLead(l);onLead&&onLead(l)}
  return bd},[onLead]);
 const tKey=target?`${target.lat},${target.lng}`:"";
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;const src=map.getSource("tp-lead");
  if(!drv||!target){src?.setData(EMPTY);leadRoute.current=null;setLead(null);setLeadSrc(null);onLead&&onLead(null);return}
  const here={lat:drv.lat,lng:drv.lng};
  /*! guard-pin trip_page_driver_nav_route: la ruta exacta que ve el conductor en su navegación (dueño 2026-12-14, "quiero ver la ruta exacta que está haciendo, cómo le aparece a él en el mapa de navegación"): la app la manda (POST /trips/{id}/nav-route) y /live la devuelve en nav_route; se dibuja en tp-lead, recortada desde el carro como siempre, y los minutos = eta_s × lo que falta. Sin ella, o a más de NAV_OFF_M de ella, la ruta sugerida del panel (fetchStreetRoute) como antes. */
  if(navLine&&navOff.current!==navKey){
   const cur=leadAt.current;
   if(cur.target!==tKey||cur.nav!==navKey||!leadRoute.current){const c=navLine.coords,cum=[0];for(let i=1;i<c.length;i++)cum.push(cum[i-1]+metersBetween({lng:c[i-1][0],lat:c[i-1][1]},{lng:c[i][0],lat:c[i][1]}));
    const total=cum[cum.length-1]||0,eta=Number(navLine.eta_s);
    leadRoute.current={coords:c,cum,total,seconds:navLine.eta_s!=null&&isFinite(eta)&&eta>0?eta:total/NAV_EST_MPS};leadAt.current={t:Date.now(),p:here,target:tKey,nav:navKey};setLeadSrc("driver")}
   const off=trimLead(carPos.current||here,true);
   if(off==null||off<=NAV_OFF_M)return;
   // He left the line his navigation drew (navigation closed, a reroute not in yet): the panel's suggestion until a new one comes.
   navOff.current=navKey;leadRoute.current=null;setLeadSrc(null);leadAt.current={t:0,p:null,target:"",nav:""}}
  const last=leadAt.current,own=last.target===tKey&&!last.nav&&!!leadRoute.current;
  // Between asks the route stays and only shortens; 60 m off it, ask again.
  const off=own?trimLead(here,true):null;
  const due=!own||!last.p||(off!=null&&off>60)||(Date.now()-last.t>LEAD_REFRESH_MS&&metersBetween(last.p,here)>LEAD_MOVE_M);
  if(!due)return;
  leadAt.current={t:Date.now(),p:here,target:tKey,nav:""};
  // Never a straight line (owner 2026-11-17): no route = no line until one comes.
  fetchStreetRoute(here,target,token).then(r=>{if(leadAt.current.target!==tKey||leadAt.current.nav)return;const cum=[0];for(let i=1;i<r.coords.length;i++)cum.push(cum[i-1]+metersBetween({lng:r.coords[i-1][0],lat:r.coords[i-1][1]},{lng:r.coords[i][0],lat:r.coords[i][1]}));
   leadRoute.current={coords:r.coords,cum,total:cum[cum.length-1]||r.meters||0,seconds:r.seconds};setLeadSrc("panel");trimLead(carPos.current||here,true)}).catch(()=>{if(!leadAt.current.nav)leadAt.current={t:0,p:null,target:"",nav:""}});
 },[ready,dKey2,tKey,navKey]);

 const frameAll=React.useCallback((animate)=>{const map=mapRef.current;if(!map)return;const pts=[];if(route)route.coords.forEach(c=>pts.push(c));else{if(pickup)pts.push([pickup.lng,pickup.lat]);if(dropoff)pts.push([dropoff.lng,dropoff.lat])}if(drv)pts.push([drv.lng,drv.lat]);if(!pts.length)return;
  const b=new mapboxgl.LngLatBounds(pts[0],pts[0]);pts.forEach(p=>b.extend(p));map.fitBounds(b,{padding:{top:90,bottom:60,left:50,right:60},maxZoom:15.5,duration:animate?900:0})},[route,dKey2,pKey,dKey]);
 React.useEffect(()=>{if(!ready||fitted.current)return;if(route||(!pickup||!dropoff)){fitted.current=true;frameAll(false)}},[ready,route]);
 React.useEffect(()=>{if(ready&&drv&&fitted.current&&!follow&&!mk.current._framedCar){mk.current._framedCar=true;frameAll(true)}},[ready,dKey2]);

 const who=firstName(drv&&drv.first_name)||firstName(t.driverName)||"El conductor";
 const zone=page&&page.zone;
 const vipWait=!!(page&&page.money&&page.money.vip_pending)&&!cancelled;
 const spd=fix&&fix.mph!=null&&Date.now()-fix.at<15000?fix.mph:(polled&&polled.speed_mph!=null?polled.speed_mph:null);
 const sigMs=fresh?Date.now()-fix.at:(polled&&polled.fix_age_s!=null?polled.fix_age_s*1000:(drv&&drv.seen_at?Date.now()-new Date(drv.seen_at).getTime():null));
 const sig=sigMs!=null&&sigMs>=0?`señal ${ago(sigMs)}`:null;
 const mi=x=>`${x.toFixed(1)} mi`;
 const trip=route&&route.meters>0?`${mi(route.meters/1609.34)} · ${Math.max(1,Math.round(route.seconds/60))} min`:null;
 let title,sub=[],dot="#8b8b96";
 if(cancelled){title="Viaje cancelado";dot="#FF453A";sub=[t.cancelReason?`Motivo: ${t.cancelReason}`:null]}
 else if(at===5){title="Viaje terminado";dot=GREEN;const tm=page&&page.events?(page.events.find(e=>e.key==="completed")||{}).at:null;sub=[trip||(t.distance>0?`${(t.distance*0.621371).toFixed(1)} mi`:null),tm?`llegó a las ${clock(tm,zone)}`:null]}
 else if(at===4){title="En viaje al destino";dot=GREEN;sub=[lead?`Llega en ${lead.minutes} min`:null,lead?mi(lead.miles):null,spd?`${spd} mph`:null,sig]}
 else if(at===3){title=`${who} llegó a la recogida`;dot=BLUE;sub=["Esperando al pasajero",sig]}
 else if(at===2||(at===1&&(!isReservation(t)||lead))){title=drv?"En camino a la recogida":"Esperando la ubicación del conductor";dot=BLUE;sub=[lead?`Llega en ${lead.minutes} min`:null,lead?mi(lead.miles):null,spd?`${spd} mph`:null,sig]}
 else if(vipWait){title="Buscando conductor · en pausa";dot="#E8C547";sub=[trip,"se ofrece al aprobar"]}
 else if(isReservation(t)){title="Reserva";dot="#E8C547";sub=[t.scheduledAtDate?`recogida ${dayClock(t.scheduledAtDate,zone)}`:null,t.driverName?`Conductor: ${t.driverName}`:"Sin conductor todavía"]}
 else{title="Buscando conductor";dot="#E8C547";sub=[trip]}
 if(drv&&stale&&at>=1&&at<=4)sub=[`Última ubicación ${when(drv.seen_at)||""}`];
 sub=sub.filter(Boolean);
 const legend=cancelled?[]:at>=1&&at<=4&&drv&&leadSrc?[[at===4?GREEN:BLUE,leadSrc==="driver"?"Ruta del conductor":"Ruta sugerida",leadSrc==="driver"?" · su navegación":""],at<=2?["dash","Viaje",""]:null].filter(Boolean):
  [["grad",at===5?"Recorrido del viaje":vipWait?"Ruta sugerida · aún no se ofrece":"Ruta del viaje",""]];
 const swatch=c=>c==="grad"?"linear-gradient(90deg,#E8C547,#fff)":c==="dash"?"repeating-linear-gradient(90deg,#fff 0 2px,transparent 2px 6px)":c;

 // Labels on the map: pickup / destination (place, airline or port, time) and the driver.
 const pLab=page?endLabel(page,"pickup"):null,dLab=page?endLabel(page,"dropoff"):null;
 const evAt=k=>page&&page.events?((page.events.find(e=>e.key===k)||{}).at||null):null;
 const labKey=[pLab&&pLab.short,dLab&&dLab.short,evAt("started"),evAt("completed"),zone,who,lead&&lead.minutes,at,!!drv].join("|");
 // Each label goes toward the middle of the map (never cut by its edge): asked again after every move.
 const[mv,setMv]=React.useState(0);
 React.useEffect(()=>{const m=mapRef.current;if(!m||!ready)return;const f=()=>setMv(x=>x+1);m.on("moveend",f);return()=>{try{m.off("moveend",f)}catch{}}},[ready]);
 React.useEffect(()=>{if(!ready||!page)return;
  const sideOf=pt=>{const m=mapRef.current;if(!m||!pt)return"r";try{return m.project([pt.lng,pt.lat]).x>m.getContainer().clientWidth/2?"l":"r"}catch{return"r"}};
  const put=(mk_,cls,parts)=>{if(!mk_)return;const root=mk_.getElement();let lab=root.querySelector(".tq-mlab");if(!parts){if(lab)lab.remove();return}
   if(!lab){lab=document.createElement("span");root.appendChild(lab)}lab.className=`tq-mlab ${cls}`;
   lab.replaceChildren(...parts.filter(Boolean).map(([txt,k])=>{if(k==="img"){const i=document.createElement("img");i.src=txt;i.alt="";i.referrerPolicy="no-referrer";return i}if(k==="av"){const s=document.createElement("span");s.className="av";const i=document.createElement("img");i.src=txt;i.alt="";i.referrerPolicy="no-referrer";i.onerror=()=>s.remove();s.appendChild(i);return s}const s=document.createElement(k==="em"?"em":"span");if(k==="k")s.className="k";s.textContent=txt;return s}))};
  const st_=evAt("started"),cp=evAt("completed");
  put(mk.current.pick,`g ${sideOf(pickup)}`,pLab?[["Recogida","k"],[pLab.short,""],st_?[clock(st_,zone)||"","em"]:null]:null);
  put(mk.current.drop,sideOf(dropoff),dLab?[dLab.logo?[dLab.logo,"img"]:null,[dLab.short,""],cp?[clock(cp,zone)||"","em"]:null]:null);
  const d=page.driver;
  put(mk.current.car,at===4?"u gr":"u bl",drv&&at>=1&&at<=4?[d&&d.photo_url?[d.photo_url,"av"]:null,[shortName(d&&d.name)||who,""],lead&&(at===2||at===4)?[`· ${lead.minutes} min`,"em"]:null]:null);
 },[ready,labKey,dKey2,pKey,dKey,mv]);

 return el("section",{className:"tq-map","aria-label":"Mapa del viaje"},
  el("div",{ref:box,className:"tp-canvas"}),
  el("div",{className:"tq-mtl tq-glass"},el("div",{className:"t"},el("span",{className:"tq-dot",style:{background:dot,boxShadow:`0 0 0 3px ${dot}33`}}),title),
   sub.length?el("div",{className:"s"},...sub.map((x,i)=>i===0?el("b",{key:i},x):el("span",{key:i},` · ${x}`))):null),
  token?el("div",{className:"tq-zoom tq-glass"},el("button",{type:"button","aria-label":"Acercar",onClick:()=>mapRef.current&&mapRef.current.zoomIn()},el(Ico,{n:"plus"})),el("button",{type:"button","aria-label":"Alejar",onClick:()=>mapRef.current&&mapRef.current.zoomOut()},el(Ico,{n:"minus"}))):null,
  legend.length?el("div",{className:"tq-legend tq-glass"},legend.map(([c,a,b],i)=>el("span",{key:i},el("i",{style:{background:swatch(c)}}),a+b))):null,
  token?el("div",{className:"tq-mbr"},
   drv&&at>=1&&at<=4?el("button",{type:"button",className:follow?"tq-btn on":"tq-btn",onClick:()=>{setFollow(true);const m=mapRef.current;if(m&&drv)m.easeTo({center:[drv.lng,drv.lat],zoom:Math.max(m.getZoom(),15),duration:800})}},el(Ico,{n:"follow"}),"Seguir"):null,
   el("button",{type:"button",className:"tq-btn",onClick:()=>{setFollow(false);frameAll(true)}},el(Ico,{n:"expand"}),"Ruta completa")):null,
  !token?el("div",{className:"tp-hint"},el("span",null,"Mapa no disponible")):null);
}

// ── The page ──────────────────────────────────────────────────────────
const RAW_LABEL={requested:["Buscando conductor","gold"],scheduled:["Reserva sin conductor","gold"],scheduled_accepted:["Conductor asignado","gold"],scheduled_active:["Por empezar","gold"],accepted:["Aceptado","gold"],driver_en_route:["En camino a la recogida","gold"],arrived:["Llegó a la recogida","gold"],in_trip:["En viaje","gold"],completed:["Terminado",""],cancelled:["Cancelado","dim"]};
const PAY_LABEL={paid:"Cobrado",captured:"Cobrado",held:"Retenido",authorized:"Retenido",requires_capture:"Retenido",unpaid:"Pendiente",partial:"Cobrado en parte",failed:"Falló el cobro",not_required:"No se cobra",refunded:"Reembolsado",cancelled:"Sin cobro"};
const COURTESY=["platform_courtesy","dispatch_courtesy","review_test"];
const LANG={es:"Español",en:"Inglés"};
const money=v=>v==null||!isFinite(Number(v))?"—":"$"+Number(v).toLocaleString("en-US",{minimumFractionDigits:2,maximumFractionDigits:2});
const initials=n=>String(n||"").trim().split(/\s+/).slice(0,2).map(w=>w[0]||"").join("").toUpperCase()||"?";
const phoneFmt=p=>{const d=String(p||"").replace(/\D/g,"");return d.length===11&&d[0]==="1"?`+1 (${d.slice(1,4)}) ${d.slice(4,7)}-${d.slice(7)}`:d.length===10?`(${d.slice(0,3)}) ${d.slice(3,6)}-${d.slice(6)}`:String(p||"")};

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

function CallDialog({name,phone,onClose}){
 const[copied,setCopied]=React.useState(false);
 React.useEffect(()=>{const k=e=>{if(e.key==="Escape")onClose()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[onClose]);
 const copy=()=>{try{navigator.clipboard.writeText(phone).then(()=>setCopied(true),()=>{})}catch{}};
 return el("div",{className:"tp-ov",onMouseDown:e=>{if(e.target===e.currentTarget)onClose()}},
  el("div",{className:"tp-dlg",role:"dialog","aria-modal":"true","aria-label":`Llamar a ${name}`},
   el("div",{className:"tp-dh"},el("h2",null,`Llamar a ${name}`),el("button",{type:"button",className:"tp-x","aria-label":"Cerrar",onClick:onClose},"×")),
   el("div",{className:"tp-phone"},phoneFmt(phone)),
   el("div",{className:"tp-muted"},"Márcalo desde tu teléfono. «Llamar» abre tu app de llamadas si la computadora tiene una."),
   el("div",{className:"tp-row-end"},el("button",{type:"button",className:"tp-btn",onClick:copy},copied?"Copiado":"Copiar"),el("a",{className:"tp-btn gold",href:`tel:${phone}`},"Llamar"))));
}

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
const placeOf=a=>{const s=String(a||"").trim();return s?(s.split(",")[0].trim()||s):"—"};
const restOf=a=>String(a||"").split(",").slice(1).map(x=>x.trim()).filter(x=>x&&!/^(USA|United States)$/i.test(x)).join(", ");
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
const Star=()=>el("svg",{viewBox:"0 0 24 24",fill:"currentColor","aria-hidden":"true",dangerouslySetInnerHTML:{__html:'<path d="M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1-4.4-4.3 6.1-.9z"/>'}});
const Stars=r=>r?el("span",{className:"tq-stars"},el(Star,null),Number(r).toFixed(Number(r)>=4.95||String(r).length>3?2:1).replace(/0$/,"")):null;
function faceBox(f){if(!f||!(f.s>0)||!(f.ar>0))return null;let k=1/(f.s*2.2);k=Math.min(8,Math.max(k,1,1/f.ar));const H=k*f.ar;const left=Math.min(0,Math.max(1-k,0.5-f.cx*k)),top=Math.min(0,Math.max(1-H,0.46-f.cy*H));return{width:`${k*100}%`,left:`${left*100}%`,top:`${top*100}%`}}
// A person's real photo (round crop on the face), initials only without one.
function Face({p,size,ring}){
 const[bad,setBad]=React.useState(false);const url=p&&p.photo_url;
 React.useEffect(()=>setBad(false),[url]);
 const box=faceBox(p&&p.face);
 const inner=el("span",{className:"tq-av",style:{width:size,height:size,fontSize:Math.round(size*.36)}},url&&!bad?el("img",{src:url,alt:"",referrerPolicy:"no-referrer",className:box?"face":undefined,style:box||undefined,onError:()=>{console.warn("[TripPage] photo did not load",p&&p.id);setBad(true)}}):initials(p&&p.name));
 return ring?el("span",{className:"tq-ring",style:{background:ring}},inner):inner;
}
const TIER_KEYS=["standard","compact","electric_pro","premium","vip"];
function CarPic({tier,w}){
 const[bad,setBad]=React.useState(false);const f=TIER_KEYS.includes(tier)?tier:"standard";
 React.useEffect(()=>setBad(false),[f]);
 return el("span",{className:"tq-carimg",style:{width:w},"aria-hidden":"true"},!bad?el("img",{src:`/static/tiers/${f}.png`,alt:"",decoding:"async",onError:()=>{console.warn(`[TripPage] car picture ${f} did not load`);setBad(true)}}):
  el("svg",{viewBox:"0 0 76 30",width:w},el("path",{d:"M5 22 L5 18 Q5 15 9 14.5 L20 13.5 L28 7 Q30 5.5 33 5.5 L47 5.5 Q50 5.5 52.5 8 L58 13.5 L66 14.8 Q70 15.5 70 19 L70 22 Z",fill:"#3a3a46"}),el("circle",{cx:19,cy:22.5,r:5,fill:"#111"}),el("circle",{cx:58,cy:22.5,r:5,fill:"#111"})));
}
const Plate=({st,plate})=>plate?el("span",{className:"tq-plate"},st?el("i",null,st):null,String(plate).toUpperCase()):null;
const LEVEL={oro:["★ Oro","linear-gradient(135deg,#f6dc77,#b8901f)"],platino:["◆ Platino","linear-gradient(135deg,#eef2f7,#8899ad)"],elite:["♛ Élite","linear-gradient(135deg,#9d86ff,#3b2aa8)"]};
const APP={ios:"iPhone",android:"Android",web:"Web"};
const appText=a=>a?[APP[a.platform]||null,a.version||null].filter(Boolean).join(" · ")||"—":"—";
const langOf=l=>({es:"Español",en:"English"})[String(l||"").slice(0,2)]||null;
const COLOR_ES={black:"Negro",white:"Blanco",gray:"Gris",grey:"Gris",silver:"Plata",blue:"Azul",red:"Rojo",green:"Verde",gold:"Dorado",brown:"Café",beige:"Beige",yellow:"Amarillo",orange:"Naranja",purple:"Morado"};
const colorEs=c=>c?(COLOR_ES[String(c).toLowerCase()]||String(c)):null;

// "Escribirle a…": the open support chat, or the first message that opens one (rule #86).
async function openSupportFor(userId,navigate,ask){
 try{const r=await apiGet(`/admin/users/${userId}/support-chat`,{retry:{maxAttempts:1}});if(r&&r.chat_id){navigate(`/soporte/chat/${r.chat_id}`);return}}
 catch(e){console.warn("[TripPage] support chat lookup failed",e)}
 ask();
}
function WriteDialog({who,onClose,onSent}){
 const[text,setText]=React.useState(""),[busy,setBusy]=React.useState(false),[error,setError]=React.useState(null);
 React.useEffect(()=>{const k=e=>{if(e.key==="Escape"&&!busy)onClose()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[onClose,busy]);
 const go=async()=>{const m=text.trim();if(!m||busy)return;setBusy(true);setError(null);
  try{const r=await apiPost(`/admin/users/${who.id}/support-chat`,{message:m},{retry:{maxAttempts:1}});onSent(r&&r.chat_id)}catch(e){setError((e&&e.message)||"No se pudo enviar.");setBusy(false)}};
 return el("div",{className:"tp-ov",onMouseDown:e=>{if(e.target===e.currentTarget&&!busy)onClose()}},
  el("div",{className:"tp-dlg",role:"dialog","aria-modal":"true","aria-label":`Escribirle a ${who.name}`},
   el("div",{className:"tp-dh"},el("h2",null,`Escribirle a ${who.name}`),el("button",{type:"button",className:"tp-x","aria-label":"Cerrar",disabled:busy,onClick:onClose},"×")),
   el("textarea",{value:text,autoFocus:true,rows:4,disabled:busy,placeholder:"Le llega por el chat de soporte de su app.",onChange:e=>setText(e.target.value),style:{width:"100%",borderRadius:12,border:"1px solid rgba(255,255,255,.16)",background:"#14141A",color:"#fff",padding:"10px 12px",font:"500 13.5px Inter,system-ui,sans-serif",boxSizing:"border-box",resize:"vertical"}}),
   error?el("div",{className:"tp-note",style:{color:"#FF9A7A"}},error):null,
   el("div",{className:"tp-row-end"},el("button",{type:"button",className:"tp-btn",disabled:busy,onClick:onClose},"Cancelar"),el("button",{type:"button",className:"tp-btn gold",disabled:busy||!text.trim(),onClick:go},busy?"Enviando…":"Enviar"))));
}

function PersonCard({role,p,page,near,onCall,onChat,onProfile,noDriver}){
 if(role==="driver"&&!p){
  const vip=!!(page.money&&page.money.vip_pending);
  const sub=vip?"Se ofrece en cuanto apruebes":page.reservation?"Nadie la ha tomado todavía":"Buscando conductor";
  const tl=page.tier_label||"";
  return el("div",{className:"tq-ps"},
   el("div",{className:"hd"},"CONDUCTOR",el("span",{className:"id"},"sin asignar")),
   el("div",{className:"tq-pid"},el("span",{className:"tq-nodrv"},"?"),el("div",{style:{minWidth:0}},el("div",{className:"nm",style:{color:"#d4d4dc"}},"Sin conductor todavía"),el("div",{className:"ln"},sub))),
   near?el("div",{className:"tq-fact",style:{marginTop:9,display:"flex",gap:10,alignItems:"center"}},el("span",{style:{color:"#E8C547",display:"flex"}},el(Ico,{n:"wheel",s:16})),
    el("div",{style:{minWidth:0}},el("small",null,`${tl} en línea cerca`),el("b",null,near.count?`${near.count} ${near.count===1?"conductor":"conductores"}${near.eta_min!=null?` · el más cerca a ${near.eta_min} min`:""}`:"Ninguno ahora"))):null,
   noDriver&&noDriver.length?el("div",{className:"tq-pact",style:{gridTemplateColumns:noDriver.length>1?"1fr 1fr":"1fr"}},noDriver):null);
 }
 if(!p)return el("div",{className:"tq-ps"},el("div",{className:"hd"},"PASAJERO"),el("div",{className:"tq-empty"},"Sin datos del pasajero"));
 const isD=role==="driver";
 const lvl=isD&&p.level?LEVEL[p.level]:null;
 const trips=p.trips!=null?(p.trips===0?(isD?"sin viajes":"primer viaje"):`${Number(p.trips).toLocaleString("en-US")} ${p.trips===1?"viaje":"viajes"}`):(!p.id?"Reserva web":null);
 const bits=[Stars(p.rating),trips,langOf(p.locale)].filter(Boolean);
 const line=[];bits.forEach((b,i)=>{if(i)line.push(el("span",{className:"sep",key:"s"+i},"·"));line.push(typeof b==="string"?el("span",{key:"b"+i},b):J.jsx(React.Fragment,{children:b},"b"+i))});
 const v=isD?p.vehicle:null;
 const carName=v?[v.make,v.model,v.year].filter(Boolean).join(" "):"Sin carro registrado";
 return el("div",{className:"tq-ps"},
  el("div",{className:"hd"},isD?"CONDUCTOR":"PASAJERO",lvl?el("span",{className:`tq-lvl ${p.level}`},lvl[0]):null,el("span",{className:"id"},p.id?`ID ${p.id}`:"")),
  el("div",{className:"tq-pid"},el(Face,{p,size:isD?58:64,ring:lvl?lvl[1]:null}),el("div",{style:{minWidth:0}},el("div",{className:"nm"},p.name||"—"),el("div",{className:"ln"},...line))),
  isD?el("div",{className:"tq-veh"},el(CarPic,{tier:(v&&v.tier)||page.tier_key,w:92}),el("div",{style:{minWidth:0}},el("div",{className:"vn"},carName),
    el("div",{className:"vs"},[colorEs(v&&v.color),v&&v.tier?TIER[v.tier]||null:null].filter(Boolean).join(" · ")+(v&&v.plate?" · ":""),v?el(Plate,{st:p.plate_state,plate:v.plate}):null))):
   el("div",{className:"tq-facts"},el("div",{className:"tq-fact"},el("small",null,"Teléfono"),el("b",null,p.phone?phoneFmt(p.phone):"—")),el("div",{className:"tq-fact"},el("small",null,"App"),el("b",null,appText(p.app)))),
  el("div",{className:"tq-pact"},
   el("button",{type:"button",className:"tq-btn",disabled:!p.phone,onClick:onCall},el(Ico,{n:"phone"}),"Llamar"),
   el("button",{type:"button",className:"tq-btn",disabled:!p.id,onClick:onChat},el(Ico,{n:"msg"}),"Chat"),
   el("button",{type:"button",className:"tq-btn",disabled:!p.id,onClick:onProfile},el(Ico,{n:"user"}),"Ver ficha")));
}

// guard-pin trip_page_chats: "Chats de este viaje" = los chats de soporte del pasajero y del conductor con mensajes entre que se pidió el viaje y 24 h después de terminar (GET /page chats); el texto se queda en Soporte.
const CHAT_PILL={waiting:["p-red",null],person:["p-blue","Con una persona"],robot:["p-grey","Con el robot"],resolved:["p-green","Resuelto"],closed:["p-grey","Cerrado"]};
function ChatsCard({page,zone,navigate,onWrite}){
 const chats=page.chats;const rider=page.rider,driver=page.driver;
 const who=c=>c.role==="driver"?driver:rider;
 const row=c=>{const p=who(c)||{name:c.role==="driver"?"Conductor":"Pasajero"};const[cls,txt]=CHAT_PILL[c.state]||CHAT_PILL.closed;
  const t=c.state==="waiting"&&c.last_at?`Espera ${dur((Date.now()-new Date(c.last_at).getTime())/1000)||"1 min"}`:txt;
  return el("button",{type:"button",className:"tq-chat",key:c.id,onClick:()=>navigate(`/soporte/chat/${c.id}`)},el(Face,{p,size:32}),
   el("div",{style:{minWidth:0}},el("b",null,`${shortName(p.name)||"—"} · ${c.role==="driver"?"Conductor":"Pasajero"}`),el("small",null,`con ${c.with} · ${c.messages} ${c.messages===1?"mensaje":"mensajes"}`)),
   el("div",{className:"tm"},el("span",{className:`tq-pill ${cls}`},t),clock(c.last_at,zone)||""))};
 const list=Array.isArray(chats)?chats:[];
 const has=r=>list.some(c=>c.role===r&&c.status!=="closed");
 const btn=(p,r)=>{if(!p||!p.id)return null;const open=list.find(c=>c.role===r&&c.status!=="closed");
  return el("button",{type:"button",className:"tq-btn",key:r,onClick:()=>open?navigate(`/soporte/chat/${open.id}`):onWrite(p)},el(Ico,{n:"msg"}),`${open?"Responder":"Escribir"} a ${firstName(p.name)||(r==="driver"?"conductor":"pasajero")}`)};
 const btns=[btn(rider,"rider"),btn(driver,"driver")].filter(Boolean);
 const missing=[driver&&driver.id&&!list.some(c=>c.role==="driver")?`${firstName(driver.name)} no tiene chats sobre este viaje`:null,rider&&rider.id&&!list.some(c=>c.role==="rider")&&list.length?`${firstName(rider.name)} no tiene chats sobre este viaje`:null].filter(Boolean);
 return el("div",{className:"tq-card"},
  el("h3",{className:"tq-h3"},"Chats de este viaje",el("span",{className:"r"},el("button",{type:"button",className:"tq-lnk",onClick:()=>navigate("/soporte")},"Abrir en Soporte",el(Ico,{n:"chev"})))),
  el("div",{style:{marginTop:4}},
   chats==null?el("div",{className:"tq-empty"},el(Ico,{n:"chat"}),"No se pudieron cargar los chats"):
   !list.length?el("div",{className:"tq-empty",style:{padding:"10px 0 4px"}},el(Ico,{n:"chat"}),"Sin chats sobre este viaje"):list.map(row),
   list.length?missing.map((m,i)=>el("div",{className:"tq-empty",key:"m"+i},el(Ico,{n:"chat"}),m)):null),
  btns.length?el("div",{className:btns.length>1?"tq-cbtns":"tq-cbtns one"},btns):null);
}

// guard-pin trip_page_waybill_card: la Waybill del viaje en la página (la misma de GET /admin/trips/{id}/waybill, reloj en vivo); en pantalla la licencia sale tapada (solo los últimos 4), el PDF la lleva completa como siempre.
function WaybillCard({tripId,driverId,refresh}){
 const[w,setW]=React.useState(null),[err,setErr]=React.useState(null),[now,setNow]=React.useState(()=>new Date()),[busy,setBusy]=React.useState(false),[msg,setMsg]=React.useState(null);
 React.useEffect(()=>{let live=true;apiGet(`/admin/trips/${tripId}/waybill`,{retry:{maxAttempts:2}}).then(r=>{if(live){setW(r);setErr(null)}}).catch(e=>{console.warn("[TripPage] waybill failed",e);if(live)setErr((e&&e.message)||"No se pudo cargar la Waybill.")});return()=>{live=false}},[tripId,refresh]);
 React.useEffect(()=>{const t=setInterval(()=>setNow(new Date()),1000);return()=>clearInterval(t)},[]);
 const rows=w?wbFields(w).map(([k,v])=>k==="Drivers License"&&w.license&&w.license.number?[k,`On file · ends ${String(w.license.number).slice(-4)}`]:[k,v]):[];
 const st=w&&w.trip?w.trip.status:"";
 const stamp=st==="completed"?["COMPLETED",""]:st==="cancelled"?["CANCELLED","no"]:st==="in_progress"?["IN PROGRESS","up"]:["UPCOMING","up"];
 const download=()=>{if(!w)return;const url=URL.createObjectURL(waybillPdf(w,tripId,wbIssued(new Date())));const a=document.createElement("a");a.href=url;a.download=`waybill-${tripId}.pdf`;document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),4000)};
 const send=async()=>{if(!w||!driverId||busy)return;setBusy(true);setMsg(null);try{await sendToSupportChat(driverId,tripId,waybillPdf(w,tripId,wbIssued(new Date())));setMsg({ok:true,text:"Enviada: está en su chat de soporte."})}catch(e){console.warn("[TripPage] waybill send failed",e);setMsg({ok:false,text:(e&&e.message)||"No se pudo enviar."})}finally{setBusy(false)}};
 const issued=(()=>{try{return new Intl.DateTimeFormat("en-US",{month:"short",day:"numeric",year:"numeric"}).format(now)+" · "+new Intl.DateTimeFormat("en-US",{hour:"numeric",minute:"2-digit",second:"2-digit"}).format(now)}catch{return""}})();
 return el("div",{className:"tq-card",style:{flex:1}},
  el("h3",{className:"tq-h3"},"Waybill",el("span",{className:"r"},"en inglés, para el oficial")),
  err?el("div",{className:"tq-msg bad"},err):!w?el("div",{className:"tp-skel",style:{height:150,marginTop:10}}):
  el("div",{className:"tq-wb"},el("div",{className:"wh"},el("b",null,"WAYBILL"),el("span",null,issued)),
   el("div",{className:"wg"},rows.map(([k,v])=>J.jsxs(React.Fragment,{children:[el("i",null,k),el("b",{title:v},v)]},k))),
   el("span",{className:`stamp ${stamp[1]}`},stamp[0])),
  el("div",{className:"tq-wbtns"},
   el("button",{type:"button",className:"tq-btn",disabled:!w,onClick:download},el(Ico,{n:"download"}),"PDF"),
   el("button",{type:"button",className:"tq-btn",disabled:!w||!driverId||busy,title:driverId?"":"Este viaje no tiene conductor",onClick:send},el(Ico,{n:"send"}),busy?"Enviando…":"Enviar al conductor")),
  msg?el("div",{className:"tq-msg"+(msg.ok?" ok":" bad")},msg.text):null);
}

// guard-pin trip_page_receipt: el recibo del pasajero en el panel = el mismo de su app (GET /admin/trips/{id}/receipt: las líneas suman el total, fare_receipt.py) y el mismo PDF (/receipt.pdf, solo con el viaje terminado).
async function downloadFile(path,name){
 const h=await authHeaders();delete h["Content-Type"];
 const res=await fetch(`${apiBase}${path}`,{credentials:"same-origin",headers:h});
 if(res.status<200||res.status>=300){let d=null;try{d=await res.json()}catch{}throw new Error(d&&typeof d.detail==="string"?d.detail:`No se pudo bajar (${res.status})`)}
 const url=URL.createObjectURL(await res.blob());const a=document.createElement("a");a.href=url;a.download=name;document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),4000);
}
function ReceiptDialog({tripId,who,onClose}){
 const[r,setR]=React.useState(null),[err,setErr]=React.useState(null);
 React.useEffect(()=>{let live=true;apiGet(`/admin/trips/${tripId}/receipt`,{retry:{maxAttempts:2}}).then(x=>{if(live)setR(x)}).catch(e=>{console.warn("[TripPage] receipt failed",e);if(live)setErr((e&&e.message)||"No se pudo cargar el recibo.")});return()=>{live=false}},[tripId]);
 React.useEffect(()=>{const k=e=>{if(e.key==="Escape")onClose()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[onClose]);
 const cents=c=>money((Number(c)||0)/100);
 return el("div",{className:"tp-ov",onMouseDown:e=>{if(e.target===e.currentTarget)onClose()}},
  el("div",{className:"tp-dlg",role:"dialog","aria-modal":"true","aria-label":`Recibo de ${who}`},
   el("div",{className:"tp-dh"},el("div",null,el("h2",null,`Recibo de ${who}`),r?el("div",{className:"tp-muted"},`${r.receipt_number||""}${r.is_final?"":" · aún no es final"}`):null),el("button",{type:"button",className:"tp-x","aria-label":"Cerrar",onClick:onClose},"×")),
   err?el("div",{className:"tp-note",style:{color:"#FF9A7A"}},err):!r?el("div",{className:"tp-skel"}):
   el("div",null,...(r.items||[]).map((it,i)=>Row(`${it.label_es||it.key||""}${it.detail?` · ${it.detail}`:""}${"​".repeat(i)}`,cents(it.amount_cents))),Row("Total",cents(r.total_cents),"tot"),
    r.payment_method?Row("Método",String(r.payment_method).replace("****","••••")):null)));
}

// guard-pin trip_cruise_pays (owner 2026-12-10): «Paga Cruise» on a trip the
// rider was going to pay, before it is charged — the card hold is released
// and Cruise pays the driver his share (POST /admin/trips/{id}/cruise-pays,
// services/trip_cruise_pays.py). Already charged = Reembolso, not this.
function CruisePaysDialog({page,rFirst,dFirst,onClose,onDone}){
 const[busy,setBusy]=React.useState(false),[error,setError]=React.useState(null);
 React.useEffect(()=>{const k=e=>{if(e.key==="Escape"&&!busy)onClose()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[onClose,busy]);
 const m=page.money,done=page.status==="completed";
 const go=async()=>{setBusy(true);setError(null);try{const r=await apiPost(`/admin/trips/${page.id}/cruise-pays`,{},{retry:{maxAttempts:1}});onDone(r&&r.message||"Listo: Cruise paga este viaje.")}catch(e){setError((e&&e.message)||"No se pudo cambiar. Reintenta.");setBusy(false)}};
 return el("div",{className:"tp-ov",onMouseDown:e=>{if(e.target===e.currentTarget&&!busy)onClose()}},
  el("div",{className:"tp-dlg",role:"dialog","aria-modal":"true","aria-label":"Que pague Cruise"},
   el("div",{className:"tp-dh"},el("h2",null,"¿Que pague Cruise este viaje?"),el("button",{type:"button",className:"tp-x","aria-label":"Cerrar",disabled:busy,onClick:onClose},"×")),
   el("div",null,
    Row(`Paga ${rFirst}`,money(0),"tot"),
    m.cruise_pay_driver!=null?Row(`Cruise le paga a ${dFirst}`,money(m.cruise_pay_driver),"gold"):null),
   el("div",{className:"tp-note"},[
    `A ${rFirst} no se le cobra nada${page.card?` y se suelta la retención de su ${page.card}`:""}.`,
    m.cruise_cash>0?` Su Cruise Cash (${money(m.cruise_cash)}) vuelve a su saldo.`:"",
    m.discount>0?" Si usó una promoción, le queda para otro viaje.":"",
    done?` A ${dFirst} se le acredita ahora.`:` A ${dFirst} se le acredita al terminar el viaje.`,
    " No se puede deshacer."].join("")),
   error?el("div",{className:"tp-note",style:{color:"#FF9A7A"}},error):null,
   el("div",{className:"tp-row-end"},
    el("button",{type:"button",className:"tp-btn",disabled:busy,onClick:onClose},"Cancelar"),
    el("button",{type:"button",className:"tp-btn gold",disabled:busy,onClick:go},busy?"Guardando…":"Sí, que pague Cruise"))));
}

// guard-pin trip_boost (owner 2026-12-12): «Subir precio» on a trip nobody
// has taken — Cruise adds the money to the driver's pay, the rider pays the
// same, and drivers hear about it again (POST /admin/trips/{id}/boost,
// services/trip_boost.py). Up to $100 a time, $200 in all.
const BOOST_STEPS=[2,5,10];
function BoostDialog({page,onClose,onDone}){
 const[pick,setPick]=React.useState(5),[other,setOther]=React.useState(""),[busy,setBusy]=React.useState(false),[error,setError]=React.useState(null);
 React.useEffect(()=>{const k=e=>{if(e.key==="Escape"&&!busy)onClose()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[onClose,busy]);
 const m=page.money,already=m.boost||0,room=Math.max(0,200-already);
 const amount=pick==="other"?Number(String(other).replace(",",".")):pick;
 const ok=Number.isFinite(amount)&&amount>=1&&amount<=100&&amount<=room+1e-9;
 const now=m.driver_gets||0;
 const go=async()=>{if(!ok)return;setBusy(true);setError(null);try{const r=await apiPost(`/admin/trips/${page.id}/boost`,{amount:Math.round(amount*100)/100},{retry:{maxAttempts:1}});onDone(`Listo: el conductor que lo tome gana ${money(r&&r.driver_gets!=null?r.driver_gets:now+amount)}. Les avisamos otra vez a los conductores.`)}catch(e){setError((e&&e.message)||"No se pudo subir. Reintenta.");setBusy(false)}};
 const chip=v=>el("button",{type:"button",key:String(v),className:"tp-btn sm"+(pick===v?" gold":""),disabled:busy||(v!=="other"&&v>room),onClick:()=>setPick(v)},v==="other"?"Otro":`+${money(v)}`);
 return el("div",{className:"tp-ov",onMouseDown:e=>{if(e.target===e.currentTarget&&!busy)onClose()}},
  el("div",{className:"tp-dlg",role:"dialog","aria-modal":"true","aria-label":"Subir precio"},
   el("div",{className:"tp-dh"},el("h2",null,"Subir precio"),el("button",{type:"button",className:"tp-x","aria-label":"Cerrar",disabled:busy,onClick:onClose},"×")),
   el("div",{className:"tp-row"},...BOOST_STEPS.map(chip),chip("other")),
   pick==="other"?el("input",{type:"text",inputMode:"decimal",placeholder:"Cuánto ($)",value:other,autoFocus:true,disabled:busy,onChange:e=>setOther(e.target.value),style:{marginTop:10,width:"100%",height:40,borderRadius:12,border:"1px solid rgba(255,255,255,.16)",background:"#1C1C24",color:"#fff",padding:"0 12px",font:"600 14px Inter,system-ui,sans-serif",boxSizing:"border-box"}}):null,
   el("div",{style:{marginTop:12}},
    Row("El conductor gana ahora",money(now)),
    Row("Con la subida",ok?money(now+amount):"—","gold"),
    Row("Paga el pasajero",money(m.rider_pays)+" (no cambia)")),
   el("div",{className:"tp-note"},[
    "La subida la paga Cruise. Todas las ofertas muestran el precio nuevo y se les avisa otra vez a los conductores cercanos.",
    already>0?` Ya subió ${money(already)}; puede subir ${money(room)} más.`:" Hasta $100 cada vez y $200 en total.",
    " No se puede bajar después."].join("")),
   error?el("div",{className:"tp-note",style:{color:"#FF9A7A"}},error):null,
   el("div",{className:"tp-row-end"},
    el("button",{type:"button",className:"tp-btn",disabled:busy,onClick:onClose},"Cancelar"),
    el("button",{type:"button",className:"tp-btn gold",disabled:busy||!ok,onClick:go},busy?"Guardando…":ok?`Subir ${money(amount)}`:"Subir"))));
}

// guard-pin trip_driver_share (owner 2026-12-14, drawing
// https://claude.ai/artifact/37WViDaQheBzUET5cmvJie): «Cambiar %» on the
// Dinero card — the driver's % of this trip, 50-100. The dialog asks the
// server for the before → after (dry_run:true) and saves with POST
// /admin/trips/{id}/driver-share (services/trip_driver_share.py). The rider
// pays the same; a completed trip moves the driver's balance by the
// difference and his next payout settles it, even if this trip was already
// paid (m.share_lock says why not: cancelled, refunded, excluded, or a
// payout of his in flight).
const SHARE_CSS=`
.tp-edit{margin-left:8px;border:1px solid rgba(232,197,71,.35);border-radius:999px;padding:1px 9px;background:transparent;color:${GOLD};font:600 12px Inter,system-ui,sans-serif;cursor:pointer;vertical-align:1px}
.tp-edit:hover{background:rgba(232,197,71,.12)}
.tp-pct{display:flex;align-items:baseline;gap:10px;margin-top:4px}
.tp-pct b{font:800 30px Inter,system-ui,sans-serif;color:#fff}
.tp-pct span{color:rgba(255,255,255,.55);font-size:13px}
.tp-range{width:100%;margin:12px 0 6px;accent-color:${GOLD};cursor:pointer}
.tp-pchips{display:flex;gap:6px;flex-wrap:wrap;margin:6px 0 4px}
.tp-pchip{background:#23232D;border:0;border-radius:999px;padding:5px 11px;font:700 12.5px Inter,system-ui,sans-serif;color:#ccc;cursor:pointer}
.tp-pchip.on{background:${GOLD};color:#111}
.tp-cmp{background:#121218;border:1px solid rgba(255,255,255,.07);border-radius:14px;padding:8px 14px;margin-top:12px;min-height:40px}
.tp-cmp .tp-kv{border-top:0;padding:5px 0}
.tp-warn{margin-top:10px;background:rgba(232,197,71,.08);border:1px solid rgba(232,197,71,.25);border-radius:12px;padding:10px 12px;color:#e9d99a;font-size:12.5px;line-height:1.45}
.tp-warn b{color:#fff}
.tp-vip{margin:0 0 12px;background:rgba(232,197,71,.10);border:1px solid rgba(232,197,71,.55);border-radius:16px;padding:12px 14px}
.tp-vip-h{font:600 13.5px/1.4 Inter,system-ui,sans-serif;color:#e9d99a}
.tp-vip-h b{color:${GOLD};font-weight:800}
.tp-vip .tp-cmp{margin-top:8px}
.tp-vip .tp-row-end{margin-top:10px}
.tp-wbbtn{height:40px;padding:0 14px;border-radius:12px;border:1px solid rgba(232,197,71,.4);background:rgba(232,197,71,.14);color:${GOLD};font:600 13.5px Inter,system-ui,sans-serif;cursor:pointer;white-space:nowrap}
.tp-wbbtn:hover{background:rgba(232,197,71,.22)}
.tp-wb{width:min(420px,100%);background:#F7F8F9;color:#333A44;border-radius:18px;overflow:hidden;box-shadow:0 20px 60px rgba(0,0,0,.6);max-height:92vh;display:flex;flex-direction:column;font-family:Inter,system-ui,sans-serif}
.tp-wb-bar{background:#fff;display:flex;align-items:center;justify-content:space-between;padding:12px 16px;border-bottom:2px solid #E6E8EB;gap:8px}
.tp-wb-bar b{color:#B8901C;font-weight:800}
.tp-wb-bar span{font-size:12px;color:#5E6670}
.tp-wb-bar button{border:0;background:none;font-size:20px;line-height:1;color:#5E6670;cursor:pointer;padding:0 2px}
.tp-wb-body{padding:16px 20px;overflow:auto}
.tp-wb h5{margin:0;font:800 22px Inter,system-ui,sans-serif;color:#1F2328}
.tp-wb-live{font-size:11.5px;color:#5E6670;margin:2px 0 12px;font-variant-numeric:tabular-nums}
.tp-wb-f{margin-bottom:11px}
.tp-wb-f .k{font-weight:700;font-size:13.5px;color:#333A44}
.tp-wb-f .v{color:#5E6670;font-size:13.5px;overflow-wrap:anywhere}
.tp-wb-btns{display:flex;gap:8px;padding:12px 20px 18px;background:#F7F8F9}
.tp-wb-btns button{flex:1;border-radius:10px;padding:10px;font:700 13px Inter,system-ui,sans-serif;background:#fff;border:1px solid #E1E4E8;color:#333A44;cursor:pointer}
.tp-wb-btns button.p{background:#1F2328;color:#fff;border-color:#1F2328}
.tp-wb-btns button:disabled{opacity:.5;cursor:not-allowed}
.tp-wb-msg{padding:0 20px 14px;font-size:12.5px;color:#5E6670}
.tp-wb-msg.bad{color:#B3261E}
`;
function ensureShareCss(){if(typeof document==="undefined"||document.getElementById("tp-share-css"))return;const s=document.createElement("style");s.id="tp-share-css";s.textContent=SHARE_CSS;document.head.appendChild(s)}

const SHARE_STEPS=[60,70,80,90,100];
const VIP_STEPS=[60,63,65,68,70];
function ShareDialog({page,dFirst,rFirst,onClose,onDone}){
 ensureShareCss();
 const m=page.money,was=m.driver_rate?Math.round(m.driver_rate*100):70;
 // VIP 60-70, the rest 50-100 (owner 2026-12-14); the server says which.
 const rng=Array.isArray(m.share_range)&&m.share_range.length===2?m.share_range:[50,100];
 const steps=(m.vip?VIP_STEPS:SHARE_STEPS).filter(v=>v>=rng[0]&&v<=rng[1]);
 const[pct,setPct]=React.useState(was),[prev,setPrev]=React.useState(null),[busy,setBusy]=React.useState(false),[error,setError]=React.useState(null);
 React.useEffect(()=>{const k=e=>{if(e.key==="Escape"&&!busy)onClose()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[onClose,busy]);
 React.useEffect(()=>{if(pct===was){setPrev(null);setError(null);return}let live=true;setPrev(null);
  const t=setTimeout(()=>{apiPost(`/admin/trips/${page.id}/driver-share`,{percent:pct,dry_run:true},{retry:{maxAttempts:1}}).then(r=>{if(live){setPrev(r);setError(null)}}).catch(e=>{if(live)setError((e&&e.message)||"No se pudo calcular.")})},250);
  return()=>{live=false;clearTimeout(t)}},[pct]);
 const go=async()=>{if(pct===was||busy)return;setBusy(true);setError(null);
  try{const r=await apiPost(`/admin/trips/${page.id}/driver-share`,{percent:pct},{retry:{maxAttempts:1}});const d=r&&typeof r.earnings_delta==="number"?r.earnings_delta:0;
   onDone(`Listo: ${dFirst} gana el ${pct} % de este viaje.`+(d>0?` La diferencia (${money(d)}) se suma en su próximo pago.`:d<0?` La diferencia (${money(-d)}) se descuenta en su próximo pago.`:""))}
  catch(e){setError((e&&e.message)||"No se pudo guardar. Reintenta.");setBusy(false)}};
 const done=page.status==="completed";
 const stateWord=done?"terminado":page.status==="cancelled"?"cancelado":page.reservation?"reserva":"sin terminar";
 const b=prev&&prev.before,a=prev&&prev.after,delta=prev?prev.balance_delta:0;
 const gap=(x)=>x?(x.cruise_puts>0?["Pone Cruise",x.cruise_puts]:x.cruise_keeps>0?["Queda a Cruise",x.cruise_keeps]:["Pone Cruise",0]):null;
 const gb=gap(b),ga=gap(a);
 return el("div",{className:"tp-ov",onMouseDown:e=>{if(e.target===e.currentTarget&&!busy)onClose()}},
  el("div",{className:"tp-dlg",role:"dialog","aria-modal":"true","aria-label":`% para ${dFirst}`},
   el("div",{className:"tp-dh"},el("div",null,el("h2",null,`% para ${dFirst}`),el("div",{className:"tp-muted",style:{marginTop:2}},`Viaje #${page.id} · ${stateWord} · tarifa ${money(m.original)}`)),el("button",{type:"button",className:"tp-x","aria-label":"Cerrar",disabled:busy,onClick:onClose},"×")),
   el("div",{className:"tp-pct"},el("b",null,`${pct} %`),el("span",null,`antes ${was} %`)),
   el("input",{type:"range",className:"tp-range",min:rng[0],max:rng[1],step:1,value:pct,disabled:busy,"aria-label":"% para el conductor",onChange:e=>setPct(Number(e.target.value))}),
   el("div",{className:"tp-pchips"},steps.map(v=>el("button",{key:v,type:"button",className:"tp-pchip"+(pct===v?" on":""),disabled:busy,onClick:()=>setPct(v)},`${v} %`))),
   el("div",{className:"tp-cmp"},
    pct===was?el("div",{className:"tp-muted"},"Mueve la barra o elige un %."):
    !prev?el("div",{className:"tp-muted"},error?"":"Calculando…"):
    J.jsxs(React.Fragment,{children:[
     Row(`Gana ${dFirst}`,el("span",null,`${money(b.driver_gets)} → `,el("span",{style:{color:GOLD}},money(a.driver_gets)))),
     Row(ga[0],`${money(gb[1])} → ${money(ga[1])}`),
     Row(`Paga ${rFirst}`,`${money(b.rider_pays)} (no cambia)`)]})),
   prev&&pct!==was?el("div",{className:"tp-warn"},
    prev.completed?(delta>0?J.jsxs(React.Fragment,{children:["El viaje ya terminó: se le ",el("b",null,`suman ${money(delta)}`),` a su saldo. ${prev.paid_out?"Ya se le había pagado este viaje: l":"L"}a diferencia se suma en su próximo pago. Queda en el historial.`]}):
     delta<0?J.jsxs(React.Fragment,{children:["El viaje ya terminó: se le ",el("b",null,`restan ${money(-delta)}`),` de su saldo. ${prev.paid_out?"Ya se le había pagado este viaje: l":"L"}a diferencia se descuenta en su próximo pago. Queda en el historial.`]}):"El viaje ya terminó; su saldo no cambia. Queda en el historial."):
    `${page.reservation?"En una reserva":"En un viaje sin terminar"} solo cambia lo que va a ganar: la oferta y el cierre usan el % nuevo.${prev.boost>0?` La subida de ${money(prev.boost)} sigue igual.`:""} Al pasajero no se le cobra distinto ni se le avisa.`):null,
   error?el("div",{className:"tp-note",style:{color:"#FF9A7A"}},error):null,
   el("div",{className:"tp-row-end"},
    el("button",{type:"button",className:"tp-btn",disabled:busy,onClick:onClose},"Cancelar"),
    el("button",{type:"button",className:"tp-btn gold",disabled:busy||pct===was||!prev,onClick:go},busy?"Guardando…":`Guardar ${pct} %`))));
}

// guard-pin trip_waybill (owner 2026-12-14, drawing
// https://claude.ai/artifact/37WViDaQheBzUET5cmvJie): every trip's Waybill,
// Lyft style, the same fields and English labels as the driver's own
// (CLAUDE.md #126). GET /admin/trips/{id}/waybill (routers/driver_waybill.py,
// services/driver_waybill.waybill_for_trip — the panel's copy carries the
// licence). "Descargar PDF" builds the PDF here (no library: one Letter page,
// Helvetica); "Enviar al conductor" sends that same PDF to his support chat
// (rule #86: the panel writes to a person only there).
const WB_STATUS={completed:"Completed",cancelled:"Cancelled",in_progress:"In progress",upcoming:"Upcoming"};
function wbFields(w){
 const t=w.trip||{},lic=w.license;
 const clockOf=s=>{const i=String(s||"").lastIndexOf(" · ");return i<0?String(s||""):String(s).slice(i+3)};
 const status=(WB_STATUS[t.status]||String(t.status||"—"))+(t.status==="completed"&&t.completed_at?` · ${clockOf(t.completed_at)}`:"");
 return[
  ["Driver’s Name",w.driver_name||"No driver yet"],
  ["Plate #",w.plate||"—"],
  ["Drivers License",lic&&lic.number?`${lic.state?lic.state+" ":""}${lic.number}`:"Not on file"],
  ["Vehicle",w.vehicle||"—"],
  ["Requested Via",w.requested_via||"Cruiseinride, Inc."],
  ["Passenger Name",t.passenger_name||"—"],
  ["From",t.from||"—"],
  ["To",t.to||"—"],
  ["Requested At",t.requested_at||"—"],
  ["Status",status],
 ];
}
function wbIssued(d){try{return new Intl.DateTimeFormat("en-US",{weekday:"short",month:"short",day:"numeric",year:"numeric",hour:"numeric",minute:"2-digit",second:"2-digit",timeZoneName:"short"}).format(d).replace(/, (\d{4}), /,", $1 · ")}catch{return d.toString()}}
// PDF text: WinAnsi bytes, the few typographic marks mapped, the rest "?".
const WIN={0x2019:0x92,0x2018:0x91,0x201C:0x93,0x201D:0x94,0x2013:0x96,0x2014:0x97,0x2022:0x95,0x2026:0x85,0x20AC:0x80};
function pdfStr(s){let o="";for(const ch of String(s)){const c=ch.codePointAt(0);const b=c<0x80||(c>=0xA0&&c<=0xFF)?c:(WIN[c]??0x3F);const x=String.fromCharCode(b);o+=x==="("||x===")"||x==="\\"?"\\"+x:x}return o}
function pdfWrap(s,max){const out=[];let line="";for(const w of String(s).split(/\s+/)){if(!w)continue;if((line+" "+w).trim().length>max&&line){out.push(line);line=w}else line=(line+" "+w).trim()}if(line)out.push(line);return out.length?out:[""]}
function waybillPdf(w,tripId,issued){
 const ops=[];let y=742;
 const text=(s,size,bold,rgb,x)=>{ops.push(`BT /${bold?"F2":"F1"} ${size} Tf ${rgb.join(" ")} rg ${x||56} ${y.toFixed(1)} Td (${pdfStr(s)}) Tj ET`)};
 ops.push("1 1 1 rg 0 0 612 792 re f");
 text("Cruise in Ride",14,true,[0.722,0.565,0.11]);text(`Trip #${tripId}`,10,false,[0.37,0.4,0.44],470);y-=14;
 ops.push(`0.902 0.91 0.922 RG 1.5 w 56 ${y.toFixed(1)} m 556 ${y.toFixed(1)} l S`);y-=34;
 text("Waybill",24,true,[0.12,0.14,0.16]);y-=18;
 text(`Issued ${issued}`,9.5,false,[0.37,0.4,0.44]);y-=30;
 for(const[k,v]of wbFields(w)){text(k,12,true,[0.2,0.227,0.267]);y-=16;for(const l of pdfWrap(v,82)){text(l,12,false,[0.37,0.4,0.44]);y-=15}y-=9}
 const stream=ops.join("\n");
 const objs=["<< /Type /Catalog /Pages 2 0 R >>","<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
  "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R /F2 5 0 R >> >> /Contents 6 0 R >>",
  "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
  "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>",
  `<< /Length ${stream.length} >>\nstream\n${stream}\nendstream`];
 let pdf="%PDF-1.4\n%\u00E2\u00E3\u00CF\u00D3\n";const offs=[];
 objs.forEach((o,i)=>{offs.push(pdf.length);pdf+=`${i+1} 0 obj\n${o}\nendobj\n`});
 const xref=pdf.length;
 pdf+=`xref\n0 ${objs.length+1}\n0000000000 65535 f \n`+offs.map(o=>`${String(o).padStart(10,"0")} 00000 n \n`).join("")+`trailer\n<< /Size ${objs.length+1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
 const bytes=new Uint8Array(pdf.length);for(let i=0;i<pdf.length;i++)bytes[i]=pdf.charCodeAt(i)&0xFF;
 return new Blob([bytes],{type:"application/pdf"});
}
async function sendToSupportChat(driverId,tripId,blob){
 const got=await apiGet(`/admin/users/${driverId}/support-chat`,{retry:{maxAttempts:1}});
 let chatId=got&&got.chat_id;
 if(!chatId){const r=await apiPost(`/admin/users/${driverId}/support-chat`,{message:`Tu Waybill del viaje #${tripId}.`},{retry:{maxAttempts:1}});chatId=r&&r.chat_id}
 if(!chatId)throw new Error("No se pudo abrir su chat de soporte.");
 const h=await authHeaders();delete h["Content-Type"];
 const fd=new FormData();fd.append("file",new File([blob],`waybill-${tripId}.pdf`,{type:"application/pdf"}));
 const res=await fetch(`${apiBase}/support/chats/${chatId}/attachments/dispatch`,{credentials:"same-origin",method:"POST",headers:h,body:fd});
 if(res.status<200||res.status>=300){let d=null;try{d=await res.json()}catch{}throw new Error(d&&typeof d.detail==="string"?d.detail:`No se pudo enviar (${res.status})`)}
 return chatId;
}
function WaybillDialog({tripId,driverId,onClose}){
 ensureShareCss();
 const[w,setW]=React.useState(null),[err,setErr]=React.useState(null),[now,setNow]=React.useState(()=>new Date()),[sending,setSending]=React.useState(false),[msg,setMsg]=React.useState(null);
 React.useEffect(()=>{let live=true;apiGet(`/admin/trips/${tripId}/waybill`,{retry:{maxAttempts:2}}).then(r=>{if(live)setW(r)}).catch(e=>{if(live)setErr((e&&e.message)||"No se pudo cargar la Waybill.")});return()=>{live=false}},[tripId]);
 React.useEffect(()=>{const t=setInterval(()=>setNow(new Date()),1000);return()=>clearInterval(t)},[]);
 React.useEffect(()=>{const k=e=>{if(e.key==="Escape"&&!sending)onClose()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[onClose,sending]);
 const download=()=>{if(!w)return;const url=URL.createObjectURL(waybillPdf(w,tripId,wbIssued(new Date())));const a=document.createElement("a");a.href=url;a.download=`waybill-${tripId}.pdf`;document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),4000)};
 const send=async()=>{if(!w||!driverId||sending)return;setSending(true);setMsg(null);
  try{await sendToSupportChat(driverId,tripId,waybillPdf(w,tripId,wbIssued(new Date())));setMsg({ok:true,text:"Enviada: está en su chat de soporte."})}catch(e){setMsg({ok:false,text:(e&&e.message)||"No se pudo enviar."})}finally{setSending(false)}};
 return el("div",{className:"tp-ov",onMouseDown:e=>{if(e.target===e.currentTarget&&!sending)onClose()}},
  el("div",{className:"tp-wb",role:"dialog","aria-modal":"true","aria-label":"Waybill"},
   el("div",{className:"tp-wb-bar"},el("b",null,"Cruise in Ride"),el("span",null,`Viaje #${tripId}`),el("button",{type:"button","aria-label":"Cerrar",onClick:onClose},"×")),
   el("div",{className:"tp-wb-body"},
    el("h5",null,"Waybill"),
    el("div",{className:"tp-wb-live"},`Issued ${wbIssued(now)}`),
    err?el("div",{className:"tp-wb-msg bad",style:{padding:0}},err):!w?el("div",{className:"tp-wb-live"},"Cargando…"):
    J.jsx(React.Fragment,{children:wbFields(w).map(([k,v])=>el("div",{key:k,className:"tp-wb-f"},el("div",{className:"k"},k),el("div",{className:"v"},v)))})),
   el("div",{className:"tp-wb-btns"},
    el("button",{type:"button",className:"p",disabled:!w,onClick:download},"Descargar PDF"),
    el("button",{type:"button",disabled:!w||!driverId||sending,title:driverId?"":"Este viaje no tiene conductor",onClick:send},sending?"Enviando…":"Enviar al conductor")),
   msg?el("div",{className:"tp-wb-msg"+(msg.ok?"":" bad")},msg.text):null));
}
function WaybillButton({tripId,driverId}){
 const[open,setOpen]=React.useState(false);
 ensureShareCss();
 if(!(tripId>0))return null;
 return J.jsxs(React.Fragment,{children:[
  el("button",{type:"button",className:"tp-wbbtn",onClick:()=>setOpen(true)},"📄 Waybill"),
  open?el(WaybillDialog,{tripId,driverId,onClose:()=>setOpen(false)}):null]});
}

// guard-pin vip_share_approval (owner 2026-12-14): a VIP a rider booked
// waits for the owner's % (60-70) before ANY driver sees it — «Aprobar y
// enviar» = POST /admin/trips/{id}/vip-approve; the dry_run gives "El
// conductor recibe $X" from the server. Approving sends it out exactly as a
// new trip (a reservation: the push and the board; a ride for now: the
// dispatch). Other categories: 70 %, 60 % over $60, set when booked.
function VipApprove({page,onDone}){
 ensureShareCss();
 const m=page.money,rng=Array.isArray(m.share_range)&&m.share_range.length===2?m.share_range:[60,70];
 const start=Math.min(rng[1],Math.max(rng[0],m.vip_suggested||65));
 const[pct,setPct]=React.useState(start),[prev,setPrev]=React.useState(null),[busy,setBusy]=React.useState(false),[error,setError]=React.useState(null);
 React.useEffect(()=>{let live=true;setPrev(null);
  const t=setTimeout(()=>{apiPost(`/admin/trips/${page.id}/vip-approve`,{percent:pct,dry_run:true},{retry:{maxAttempts:1}}).then(r=>{if(live){setPrev(r);setError(null)}}).catch(e=>{if(live)setError((e&&e.message)||"No se pudo calcular.")})},200);
  return()=>{live=false;clearTimeout(t)}},[pct]);
 const go=async()=>{if(busy||!prev)return;setBusy(true);setError(null);
  try{const r=await apiPost(`/admin/trips/${page.id}/vip-approve`,{percent:pct},{retry:{maxAttempts:1}});
   onDone(`Listo: aprobado al ${pct} %${r&&r.driver_gets!=null?` (el conductor recibe ${money(r.driver_gets)})`:""}. ${page.reservation?"Ya está en el tablero de reservas y les avisamos a los conductores VIP cercanos.":"Ya se le está ofreciendo a los conductores VIP cercanos."}`)}
  catch(e){setError((e&&e.message)||"No se pudo aprobar. Reintenta.");setBusy(false)}};
 return el("div",{className:"tq-vipban",role:"group","aria-label":"VIP por aprobar"},
  el("span",{className:"crown"},el(Ico,{n:"crown"})),
  el("div",{className:"vt"},el("b",null,"Este VIP espera tu aprobación"),el("small",{title:"el conductor no lo ve todavía"},"No le llega a ningún conductor hasta que elijas su % y lo apruebes.")),
  el("div",{className:"tq-vsl"},el("span",null,`${rng[0]} %`),el("input",{type:"range",min:rng[0],max:rng[1],step:1,value:pct,disabled:busy,"aria-label":"% para el conductor",onChange:e=>setPct(Number(e.target.value))}),el("span",null,`${rng[1]} %`)),
  el("div",{className:"tq-vpc",title:"El conductor recibe"},el("b",null,`${pct} %`),el("small",null,prev?`gana ${money(prev.driver_gets)}`:(error?"—":"calculando…"))),
  el("button",{type:"button",className:"tq-btn gold",disabled:busy||!prev,onClick:go},el(Ico,{n:"check"}),busy?"Aprobando…":"Aprobar y enviar"),
  error?el("div",{className:"err"},error):null);
}

function MoneyCard({page,onChanged}){
 const[ask,setAsk]=React.useState(false),[boostOpen,setBoostOpen]=React.useState(false),[shareOpen,setShareOpen]=React.useState(false),[msg,setMsg]=React.useState(null),[rcpt,setRcpt]=React.useState(false),[pdfErr,setPdfErr]=React.useState(null);
 const m=page.money,tier=tierName(page.vehicle_type),rider=page.rider,driver=page.driver;
 const rFirst=firstName(rider&&rider.name)||"el pasajero",dFirst=firstName(driver&&driver.name)||"el conductor";
 const cancelled=page.status==="cancelled",done=page.status==="completed";
 const courtesy=COURTESY.includes(m.funding);
 const freeRide=courtesy&&m.rider_pays===0;
 const pct=m.driver_rate?Math.round(m.driver_rate*100):null;
 const canShare=!cancelled&&!m.share_lock&&!m.vip_pending;
 const held=["held","authorized","requires_capture"].includes(m.payment_status);
 const paidWord=PAY_LABEL[m.payment_status]||m.payment_status;
 const pill=freeRide?el("span",{className:"tq-pill p-gold"},el(Ico,{n:"wallet",s:12}),"Lo paga Cruise"):
  el("span",{className:"tq-pill "+(m.payment_status==="failed"?"p-red":["paid","captured"].includes(m.payment_status)?"p-green":held?"p-blue":"p-grey")},paidWord);
 const payBox=[`Paga ${rFirst}`,money(m.rider_pays),freeRide?"no se le cobra":cancelled?(m.cancellation_fee>0?"cargo de cancelación":"sin cobro"):done?"cobrado":held?"retenido en la tarjeta":"se cobra al terminar",""];
 const getBox=[driver?`Gana ${dFirst}`:"Gana el conductor",m.vip_pending?"por aprobar":money(m.driver_gets),m.vip_pending?"elige su % arriba":pct!=null?`${pct} % de ${money(m.original)}`:"—","g"];
 const R=(k,v,vc,cls)=>el("div",{className:"tq-rw"+(cls?" "+cls:"")},el("span",{className:"k"},k),el("span",{className:"v"+(vc?" "+vc:"")},v));
 const rows=[R(`Tarifa${tier?" "+tier:""}`,money(m.original))];
 if(m.discount>0)rows.push(R("Promoción",`−${money(m.discount)}`,"gr"));
 if(m.cruise_cash>0)rows.push(R("Cruise Cash",`−${money(m.cruise_cash)}`,"gr"));
 if(freeRide&&m.original>0&&!(m.discount>0))rows.push(R("Lo paga Cruise",`−${money(m.original)}`,"gr"));
 rows.push(R("Propina",money(m.tip||0),m.tip>0?"":"mu"));
 rows.push(el("div",{className:"tq-sep"}));
 if(driver||m.driver_gets!=null||m.vip_pending)rows.push(R(J.jsxs(React.Fragment,{children:[`Gana ${driver?dFirst:"el conductor"}${pct!=null&&!m.vip_pending?` · ${pct} %`:" · "}`,m.vip_pending?el("span",{key:"p",className:"tq-pct"},`${(m.share_range||[60,70]).join("–")} %`):canShare?el("button",{key:"e",type:"button",className:"tq-pct",onClick:()=>setShareOpen(true)},el(Ico,{n:"pencil"}),"Cambiar %"):null]}),m.vip_pending?"por aprobar":money(m.driver_gets),"gd","strong"));
 if(m.boost>0)rows.push(R("Subida (la paga Cruise)",`+${money(m.boost)}`,"gd"));
 if(m.cruise_puts>0)rows.push(R("Pone Cruise",money(m.cruise_puts)));
 if(m.cruise_keeps>0)rows.push(R("Queda a Cruise",money(m.cruise_keeps),m.vip_pending?"mu":""));
 if(m.cancellation_fee>0)rows.push(R("Cargo de cancelación",money(m.cancellation_fee)));
 if(m.refund_amount>0)rows.push(R("Reembolsado",money(m.refund_amount)));
 rows.push(el("div",{className:"tq-sep"}));
 rows.push(R("Cobro",freeRide?"No se cobra":cancelled?(m.cancellation_fee>0?paidWord:"Sin cobro"):done?paidWord:"Se cobra al terminar","mu"));
 rows.push(R("Método",freeRide?"Cortesía de Cruise":page.card||(page.rider&&!page.rider.id?"Tarjeta (web)":"—"),"mu"));
 const note=freeRide?`A ${rFirst} no se le cobra: Cruise paga el viaje${m.driver_gets?` y le paga ${money(m.driver_gets)} a ${dFirst}${done?" el lunes":" al terminar"}`:""}.`:
  cancelled&&!(m.cancellation_fee>0)?"No se cobró el viaje.":null;
 const money_=m.can_cruise_pay||m.can_boost;
 const total=m.rider_pays+(m.tip||0);
 const getPdf=async()=>{setPdfErr(null);try{await downloadFile(`/admin/trips/${page.id}/receipt.pdf`,`recibo-${page.id}.pdf`)}catch(e){console.warn("[TripPage] receipt pdf failed",e);setPdfErr((e&&e.message)||"No se pudo bajar el PDF.")}};
 return el("div",{className:"tq-card"},
  el("h3",{className:"tq-h3"},"Dinero",el("span",{className:"r"},pill)),
  el("div",{className:"tq-mtop"},[payBox,getBox].map(([k,v,e,c],i)=>el("div",{key:i,className:"tq-mbox"+(c?" "+c:"")},el("small",null,k),el("b",null,v),el("em",null,e)))),
  el("div",{className:"tq-rows"},...rows),
  note?el("div",{className:"tq-note"},el(Ico,{n:"info"}),el("span",null,note)):null,
  msg?el("div",{className:"tq-note ok"},msg):null,
  money_?el("div",{className:"tq-mbtns"},
   m.can_cruise_pay?el("button",{type:"button",className:"tq-btn goldo",onClick:()=>setAsk(true)},el(Ico,{n:"wallet"}),"Que pague Cruise"):el("span",null),
   m.can_boost?el("button",{type:"button",className:"tq-btn",onClick:()=>setBoostOpen(true)},el(Ico,{n:"up"}),"Subir precio"):el("button",{type:"button",className:"tq-btn",disabled:true},el(Ico,{n:"lock"}),"Subir precio")):null,
  money_?el("div",{className:"tq-lock"},m.can_boost?"Subir precio lo paga Cruise · el pasajero paga lo mismo":"Subir precio: solo mientras busca conductor"):null,
  done&&m.share_lock?el("div",{className:"tq-lock",style:{textAlign:"left",marginTop:8}},`El % ya no se puede cambiar: ${m.share_lock}`):null,
  el("div",{className:"tq-mfoot"},
   el("div",{className:"rc"},el("span",{className:"tq-ico"},el(Ico,{n:"receipt"})),el("div",{style:{minWidth:0}},el("b",null,`Recibo de ${rFirst}`),el("small",null,page.receipt_ready?`${money(total)}${freeRide?" · cubierto por Cruise":""}`:"sale cuando termine el viaje"))),
   el("div",{className:"x"},el("button",{type:"button",className:"tq-btn sm",disabled:!page.receipt_ready,onClick:()=>setRcpt(true)},"Ver"),page.receipt_ready?el("button",{type:"button",className:"tq-btn sm",onClick:getPdf},el(Ico,{n:"download"}),"PDF"):null)),
  pdfErr?el("div",{className:"tq-msg bad"},pdfErr):null,
  rcpt?el(ReceiptDialog,{tripId:page.id,who:rFirst,onClose:()=>setRcpt(false)}):null,
  ask?el(CruisePaysDialog,{page,rFirst,dFirst,onClose:()=>setAsk(false),onDone:t=>{setAsk(false);setMsg(t);onChanged&&onChanged()}}):null,
  boostOpen?el(BoostDialog,{page,onClose:()=>setBoostOpen(false),onDone:t=>{setBoostOpen(false);setMsg(t);onChanged&&onChanged()}}):null,
  shareOpen?el(ShareDialog,{page,dFirst,rFirst,onClose:()=>setShareOpen(false),onDone:t=>{setShareOpen(false);setMsg(t);onChanged&&onChanged()}}):null);
}

// The airport end (2026-11-16): the airport's name, the airline with its
// logo, the terminal (only when confirmed) and Salidas/Llegadas; dispatch
// picks or changes the airline here. Only words change — never the point,
// the price or the airport fee (POST /admin/trips/{id}/airport).
function AirlineDialog({tripId,end,point,current,onClose,onSaved}){
 const[air,setAir]=React.useState(null),[pick,setPick]=React.useState(current||null),[busy,setBusy]=React.useState(false),[error,setError]=React.useState(null);
 React.useEffect(()=>{let alive=true;apiGet("/admin/airports/near",{query:{lat:point.lat,lng:point.lng},retry:{maxAttempts:1}}).then(r=>{if(alive)setAir(r&&r.airport?r.airport:false)}).catch(()=>{if(alive)setAir(false)});return()=>{alive=false}},[point.lat,point.lng]);
 React.useEffect(()=>{const k=e=>{if(e.key==="Escape")onClose()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[onClose]);
 const chosen=air&&pick?air.airlines.find(a=>a.name===pick):null;
 const save=async()=>{setBusy(true);setError(null);try{const r=await apiPost(`/admin/trips/${tripId}/airport`,{end,airline:pick},{retry:{maxAttempts:1}});onSaved(r)}catch(e){setError((e&&e.message)||"No se pudo guardar.");setBusy(false)}};
 return el("div",{className:"tp-ov",onMouseDown:e=>{if(e.target===e.currentTarget)onClose()}},
  el("div",{className:"tp-dlg tp-dlg-wide",role:"dialog","aria-modal":"true","aria-label":"Elegir aerolínea"},
   el("div",{className:"tp-dh"},el("div",null,el("h2",null,"¿Con qué aerolínea vuela?"),air?el("span",{className:"tp-muted"},air.name):null),el("button",{type:"button",className:"tp-x","aria-label":"Cerrar",onClick:onClose},"✕")),
   air===null?el("div",{className:"tp-skel",style:{height:160}}):air===false?el("div",{className:"tp-note"},"Este punto no está en un aeropuerto."):
    el("div",{className:"tp-airgrid"},air.airlines.map(a=>el("button",{key:a.name,type:"button","aria-pressed":pick===a.name,className:pick===a.name?"tp-airtile on":"tp-airtile",onClick:()=>setPick(a.name)},
     a.logo?el("img",{src:a.logo,alt:"",className:"tp-airlogo big"}):el("span",{className:"tp-airlogo big none"},"✈"),
     el("b",null,a.name),el("span",{className:"tp-small"},a.terminal||"Terminal sin confirmar")))),
   air?el("div",{className:"tp-note"},"El conductor verá: ",el("b",null,`${air.code} · ${(chosen&&chosen.terminal)||air.short_name}${pick?` — ${pick}`:""}`),chosen&&!chosen.terminal?". La terminal no está confirmada, así que no se la decimos.":"."):null,
   error?el("div",{className:"tp-note",style:{color:"#FF9A7A"}},error):null,
   el("div",{className:"tp-row-end"},
    current?el("button",{type:"button",className:"tp-btn",disabled:busy,onClick:()=>setPick(null)},"Quitar aerolínea"):null,
    el("button",{type:"button",className:"tp-btn",onClick:onClose},"Cancelar"),
    el("button",{type:"button",className:"tp-btn gold",disabled:busy||!air||(pick||null)===(current||null),onClick:save},busy?"Guardando…":"Guardar"))));
}

function AirportStop({info,address}){
 return [el("b",{key:"n"},info.name),
  el("div",{className:"tp-air",key:"c"},
   info.airline?el("span",{className:"tp-chip plain"},info.logo?el("img",{src:info.logo,alt:"",className:"tp-airlogo"}):null,info.airline):el("span",{className:"tp-chip dim"},"Sin aerolínea"),
   info.terminal?el("span",{className:"tp-chip gold"},info.terminal):null,
   el("span",{className:"tp-chip plain"},info.way)),
  el("span",{className:"tp-small",key:"a"},"El conductor ve: ",address)];
}

// "Quién la puede tomar" (dueño 2026-11-30, reserva #840, dibujo
// https://claude.ai/artifact/ThNVVtaq567C1NF3ZCPQX9): a reservation that has
// not started can be opened to EVERY car category — any approved driver of
// the state within 50 km sees it, gets the push and can take it; never the
// whole app. POST /admin/trips/{id}/all-tiers. The fare does not change.
const SERVES={standard:"Standard o Compact",compact:"Compact",premium:"Premium o VIP",vip:"VIP",electric_pro:"Electric Pro"};
function AllTiersCard({page}){
 const[on,setOn]=React.useState(null),[busy,setBusy]=React.useState(false),[msg,setMsg]=React.useState(null),[error,setError]=React.useState(null);
 const val=on===null?!!page.all_tiers:on;
 const key=String(page.vehicle_type||"standard").toLowerCase();
 const tier=TIER[key]||"su categoría";
 const set=async next=>{setBusy(true);setError(null);setMsg(null);try{const r=await apiPost(`/admin/trips/${page.id}/all-tiers`,{on:next},{retry:{maxAttempts:1}});setOn(!!(r&&r.all_tiers));setMsg(r&&r.message||null)}catch(e){setError((e&&e.message)||"No se pudo cambiar. Reintenta.")}finally{setBusy(false)}};
 return el(Card,{title:"Quién la puede tomar"},
  el("div",null,val?el("span",{className:"tp-chip gold"},"✓ Todas las categorías"):el("span",{className:"tp-chip plain"},`Solo carros ${tier}`)),
  el("div",{className:"tp-muted"},val?"Cualquier conductor aprobado del estado, a 50 km o menos, la ve en Reservas y la puede tomar. Nunca toda la app.":`Les sale a los conductores con carro ${SERVES[key]||tier} del estado, a 50 km o menos de la recogida.`),
  val?el("div",{className:"tp-note"},`El pasajero pidió ${tier}: el precio sigue igual.`):null,
  msg?el("div",{className:"tp-note",style:{color:"#7BE0A6"}},msg):null,
  error?el("div",{className:"tp-note",style:{color:"#FF9A7A"}},error):null,
  el("div",null,el("button",{type:"button",className:val?"tp-btn":"tp-btn gold",disabled:busy,onClick:()=>set(!val)},busy?"Guardando…":val?`Volver a solo ${tier}`:"Abrir a todas las categorías")));
}

const PageCtx=React.createContext(null);
const NOTE_SYS=/^(Stop:|Flight:|Wait started:|Web booking)/i;
function endLabel(page,end){
 const a=page.airport&&page.airport.end===end?page.airport:null;
 const c=page.cruise&&page.cruise[end];
 if(a)return{name:`${a.code} · ${a.terminal||"Aeropuerto"}${a.airline?` — ${a.airline}`:""}`,short:`${a.code}${a.airline?` · ${a.airline}`:" · sin aerolínea"}`,kind:"air",logo:a.logo};
 if(c&&c.port)return{name:`${c.port.name}${c.terminal?` · Terminal ${c.terminal}`:""}${c.line?` — ${c.line}`:""}`,short:`${c.port.name}${c.terminal?` · T${c.terminal}`:""}${c.line?` · ${c.line}`:""}`,kind:"port",logo:c.logo};
 const near=page.airport_near&&page.airport_near[end];
 const addr=end==="pickup"?page.pickup.address:page.dropoff.address;
 if(near)return{name:`${near} · Aeropuerto`,short:`${near} · sin aerolínea`,kind:"air",logo:null};
 return{name:placeOf(addr),short:placeOf(addr),kind:null,logo:null};
}

function RouteCard({page,summary,tripId}){
 const ctx=React.useContext(PageCtx)||{};
 const[over,setOver]=React.useState(null),[dlg,setDlg]=React.useState(null);
 const p=over?{...page,pickup:{...page.pickup,address:over.pickup_address},dropoff:{...page.dropoff,address:over.dropoff_address},airport:over.airport}:page;
 const facts=summary?`${summary.miles.toFixed(1)} mi · ${summary.minutes} min`:[p.miles?`${Number(p.miles).toFixed(1)} mi`:null,p.minutes?`${Math.round(p.minutes)} min`:null].filter(Boolean).join(" · ");
 const over_=p.status==="completed"||p.status==="cancelled";
 const near=p.airport_near||{};
 const S=ctx.story||{};const zone=p.zone;
 const pick=endLabel(p,"pickup"),drop=endLabel(p,"dropoff");
 const tA=S.pickupTime||{},tB=S.dropTime||{};
 const rail=(cls,lab,addr,tm)=>[el("span",{key:"r"},el("span",{className:cls}),cls==="a"?el("span",{className:"vl"}):null),
  el("div",{style:{minWidth:0},key:"n"},el("div",{className:"nm",title:lab},lab),el("div",{className:"ad",title:addr},restOf(addr)||addr||"—")),
  el("div",{className:"t"+(tm.est?" est":""),key:"t"},tm.t||"",tm.w?el("small",null,tm.w):null)];
 // The airport end: its airline (logo) and "Elegir/Cambiar aerolínea" (AirlineDialog, POST /admin/trips/{id}/airport).
 const airEnd=p.airport?p.airport.end:near.dropoff?"dropoff":near.pickup?"pickup":null;
 const info=p.airport&&p.airport.end===airEnd?p.airport:null;
 const code=info?info.code:airEnd?near[airEnd]:null;
 const dest=airEnd&&code?el("div",{className:"tq-dest"+(info&&info.airline?"":" miss")},
  info&&info.logo?el("span",{className:"lg"},el("img",{src:info.logo,alt:""})):el("span",{className:"lg pl"},el(Ico,{n:"plane"})),
  el("div",{style:{minWidth:0}},el("small",null,`${airEnd==="dropoff"?"Destino":"Recogida"} · Aeropuerto ${code}`),
   el("b",null,info&&info.airline?`${info.terminal?info.terminal+" — ":""}${info.airline}`:"Sin aerolínea elegida"),
   el("div",{className:"ft"},el("span",null,info&&info.airline?`${info.way}${info.terminal?"":" · terminal sin confirmar"}`:(info?info.way:"En la entrada")),
    over_?null:el("button",{type:"button",className:info&&info.airline?"tq-lnk":"tq-btn sm gold",style:info&&info.airline?null:{padding:"3px 9px",fontSize:11.5},onClick:()=>setDlg(airEnd)},info&&info.airline?"Cambiar aerolínea":"Elegir aerolínea")))):null;
 const lines=String(p.notes||"").split("\n").map(s=>s.trim()).filter(Boolean);
 const said=lines.filter(l=>!NOTE_SYS.test(l)),sys=lines.filter(l=>NOTE_SYS.test(l)&&!/^Wait started:/i.test(l));
 return el("div",{className:"tq-card tq-route"},
  el("h3",{className:"tq-h3"},"Ruta",facts?el("span",{className:"r"},facts):null),
  el("div",{className:"tq-rails"},...rail("a",pick.name,p.pickup.address,tA),...rail("b",drop.name,p.dropoff.address,tB)),
  dest,
  el(CruisePortEdit,{tripId,refreshKey:`${p.pickup.address||""}|${p.dropoff.address||""}`,locked:over_,onSaved:r=>setOver({pickup_address:r.pickup_address,dropoff_address:r.dropoff_address,airport:r.airport})}),
  el("div",{className:"tq-dnote"},el("div",{className:"h"},"NOTA PARA EL CONDUCTOR",ctx.onEditNote?el("button",{type:"button",className:"tq-lnk",onClick:ctx.onEditNote},el(Ico,{n:"pencil"}),"Editar"):null),
   said.length?el("p",null,said.join("\n")):el("p",{style:{color:"#7d7d88"}},"Sin nota del pasajero"),
   sys.length?el("div",{className:"sys"},sys.join("\n")):null),
  dlg?el(AirlineDialog,{tripId,end:dlg,point:dlg==="pickup"?p.pickup:p.dropoff,current:p.airport&&p.airport.end===dlg?p.airport.airline:null,onClose:()=>setDlg(null),onSaved:r=>{setOver({pickup_address:r.pickup_address,dropoff_address:r.dropoff_address,airport:r.airport});setDlg(null)}}):null);
}

/*! guard-pin trip_page_one_timeline: el stepper de arriba y la Línea de tiempo leen los MISMOS eventos (GET /page events, services/trip_page_story.py); un paso que ya pasó sin hora en el servidor toma la del espejo de Firestore del viaje (lo que mostraba el stepper viejo), nunca "pendiente" (#867/#868) */
const EV_MIRROR={requested:"createdAt",assigned:"acceptedAt",en_route:"acceptedAt",arrived:"driverArrivedAt",started:"startedAt",completed:"completedAt",cancelled:"cancelledAt"};
function mergeEvents(events,t){
 return(Array.isArray(events)?events:[]).map(e=>{
  if(e&&e.done&&!e.at){const m=t&&t[EV_MIRROR[e.key]];if(m instanceof Date&&!isNaN(m.getTime()))return{...e,at:m.toISOString(),src:"mirror"}}
  return e});
}
const KEYS=["requested","assigned","en_route","arrived","started","completed"];
const STEP_LABEL={requested:"Pedido",assigned:"Asignado",en_route:"En camino",arrived:"Llegó",started:"En viaje",completed:"Terminado",cancelled:"Cancelado"};
// Everything the hero, the stepper and the timeline say, from ONE set of events.
function buildStory({page,t,st,lead,summary,offers}){
 const zone=page.zone,now=Date.now();
 const evs=mergeEvents(page.events,t);const by={};evs.forEach(e=>{if(e)by[e.key]=e});
 const at=stage(st,t.status);const cancelled=at===-1;
 const vip=!!(page.money&&page.money.vip_pending)&&!cancelled;
 const T=k=>by[k]&&by[k].at?new Date(by[k].at).getTime():null;
 const est={};
 if(!cancelled&&lead&&(at===1||at===2)){est.arrived=now+lead.minutes*60e3;if(summary)est.completed=est.arrived+summary.minutes*60e3}
 if(!cancelled&&lead&&at===4)est.completed=now+lead.minutes*60e3;
 if(!cancelled&&at===3&&summary)est.completed=now+summary.minutes*60e3;
 const gap=(a,b)=>a&&b&&b>=a?(b-a)/1000:null;
 const sd=page.durations||{};
 const D={to_accept:page.reservation?null:gap(T("requested"),T("assigned")),assign_go:gap(T("assigned"),T("en_route")),to_pickup:gap(T("en_route"),T("arrived")),
  waited:sd.waited_s!=null?sd.waited_s:gap(T("arrived"),T("started")),ride:gap(T("started"),T("completed")),
  total:gap(T("requested"),cancelled?T("cancelled"):T("completed"))};
 const since=k=>T(k)?(now-T(k))/1000:null;
 const free=page.wait_policy?page.wait_policy.free_min:5;
 const cancelAt=vip?(page.reservation&&page.scheduled_at?new Date(page.scheduled_at).getTime()-30*60e3:(T("requested")||now)+10*60e3):null;
 // Steps (6, or the reached ones + "Cancelado").
 let steps;
 if(cancelled){steps=KEYS.filter(k=>by[k]&&by[k].done&&k!=="completed").map(k=>({key:k,k:"done",lb:STEP_LABEL[k],tm:clock(by[k].at,zone)||"—"}));steps.push({key:"cancelled",k:"red",lb:"Cancelado",tm:clock(by.cancelled&&by.cancelled.at,zone)||"—"})}
 else steps=KEYS.map((k,i)=>{const e=by[k]||{};const cur=i===at&&at>=2&&at<=4;
  if(e.done&&!cur)return{key:k,k:"done",lb:STEP_LABEL[k],tm:clock(e.at,zone)||"—"};
  if(cur)return{key:k,k:"cur",lb:STEP_LABEL[k],tm:[clock(e.at,zone),since(k)!=null?ago(since(k)*1000):null].filter(Boolean).join(" · ")||"ahora"};
  if(vip&&k==="assigned")return{key:k,k:"wait",lb:STEP_LABEL[k],tm:"tras aprobar"};
  if(at===0&&k==="assigned")return{key:k,k:"wait",lb:STEP_LABEL[k],tm:"buscando"};
  const e2=est[k];return{key:k,k:"pend",lb:STEP_LABEL[k],tm:e2?`≈ ${clock(e2,zone)}`:(vip||at===0?"—":"pendiente"),est:true}});
 const durs=cancelled?[]:[
  vip?[`por aprobar · ${dur(since("requested"))||"0 s"}`,"gd"]:at===0?[`buscando · ${dur(since("requested"))||"0 s"}`,"gd"]:D.to_accept!=null?[dur(D.to_accept),""]:null,
  D.assign_go!=null&&D.assign_go>90?[dur(D.assign_go),""]:null,
  at===2?[`${dur(since("en_route"))||"0 s"}${lead?` · faltan ${lead.minutes}`:""}`,"cur"]:D.to_pickup!=null?[dur(D.to_pickup),""]:null,
  at===3?[`espera ${dur(since("arrived"))||"0 s"}`,"cur"]:D.waited!=null&&T("started")?[`esperó ${dur(D.waited)}`,""]:null,
  at===4?[`${dur(since("started"))||"0 s"}${lead?` · faltan ${lead.minutes}`:""}`,"cur"]:D.ride!=null?[`viaje ${dur(D.ride)}`,""]:null];
 // Timeline rows (same events) with the gaps between them.
 const rows=[];const miles=summary?summary.miles:(page.miles||null);
 const add=(k,kind,sub,tm,tmc)=>rows.push({k:kind,b:by[k]?by[k].label:STEP_LABEL[k],s:sub,tm,tmc});
 if(cancelled){
  KEYS.filter(k=>by[k]&&by[k].done&&k!=="completed").forEach(k=>add(k,"done",by[k].sub,clock(by[k].at,zone)||"—"));
  rows.push({k:"red",b:"Cancelado",s:by.cancelled&&by.cancelled.sub,tm:clock(by.cancelled&&by.cancelled.at,zone)||"—"});
 }else KEYS.forEach((k,i)=>{const e=by[k]||{};const cur=i===at&&at>=2&&at<=4;
  let sub=e.sub||null;
  if(k==="en_route"&&cur&&lead)sub=`${leadWho(page)} · ${lead.miles.toFixed(1)} mi`;
  if(k==="arrived"&&e.src==="sms")sub="hora del SMS al pasajero";
  if(k==="arrived"&&e.src==="note")sub="hora de su espera";
  if(k==="assigned"&&vip)sub="Se ofrece al aprobar";
  const kind=e.done&&!cur?"done":cur?"cur":vip&&k==="assigned"?"wait":"pend";
  const tm=e.done||cur?(clock(e.at,zone)||"—"):est[k]?`≈ ${clock(est[k],zone)}`:vip&&k==="assigned"?"tras aprobar":(vip||at===0)?"—":"pendiente";
  add(k,kind,sub,tm,e.done||cur?"":est[k]?"est":"mu");
  // the gap after this step
  if(k==="requested"){if(vip)rows.push({gap:`VIP por aprobar · esperando ${dur(since("requested"))||"0 s"}`,cls:"gd"});else if(at===0)rows.push({gap:`Buscando · ${dur(since("requested"))||"0 s"}${offers&&offers.drivers?` · ofrecido a ${offers.drivers}`:""}`,cls:"gd"});else if(D.to_accept!=null)rows.push({gap:`${dur(D.to_accept)} para aceptar${offers&&offers.drivers>1?` · ofrecido a ${offers.drivers}`:""}`})}
  if(k==="assigned"&&vip&&cancelAt)rows.push({gap:`se cancela solo a las ${clock(cancelAt,zone)}`,cls:"rd"});
  if(k==="assigned"&&page.reservation&&page.scheduled_at&&e.done){rows.push({k:page.confirm_offer_at?"done":"pend",b:"Oferta para salir a recogerlo",s:`Recogida ${dayClock(page.scheduled_at,zone)||""}`,tm:page.confirm_offer_at?clock(page.confirm_offer_at,zone):"pendiente",tmc:page.confirm_offer_at?"":"mu"})}
  if(k==="en_route"){if(at===2)rows.push({gap:`${dur(since("en_route"))||"0 s"} en camino${lead?` · faltan ${lead.minutes}`:""}`,cls:"cur"});else if(D.to_pickup!=null)rows.push({gap:`${dur(D.to_pickup)} en camino`})}
  if(k==="arrived"){if(at===3)rows.push({gap:`esperando ${dur(since("arrived"))||"0 s"} · gratis ${free} min`,cls:"cur"});else if(D.waited!=null&&T("started"))rows.push({gap:`esperó ${dur(D.waited)}${D.waited<=free*60?` · gratis (${page.tier_key==="vip"?"VIP ":""}${free} min)`:""}`,cls:"gd"})}
  if(k==="started"){if(at===4)rows.push({gap:`${dur(since("started"))||"0 s"} de viaje${lead?` · faltan ${lead.minutes}`:""}`,cls:"cur"});else if(D.ride!=null)rows.push({gap:`viaje ${dur(D.ride)}${miles?` · ${Number(miles).toFixed(1)} mi`:""}`})}
 });
 const head=cancelled?"Cancelado":at===5?(D.total!=null?`${dur(D.total)} en total`:"Terminado"):vip?`${dur(since("requested"))||"0 s"} · sin ofrecer`:at===0?`${dur(since("requested"))||"0 s"} · buscando`:page.reservation&&at===1?"Reserva":`${dur(since("requested"))||"—"} · en curso`;
 const pickupTime=T("started")?{t:clock(T("started"),zone),w:"subió"}:est.arrived?{t:`≈ ${clock(est.arrived,zone)}`,w:"llega",est:true}:page.reservation&&page.scheduled_at&&at<2?{t:clock(page.scheduled_at,zone),w:"recogida"}:at===0||vip?{t:"ahora",w:""}:T("arrived")?{t:clock(T("arrived"),zone),w:"llegó"}:{t:"",w:""};
 const dropTime=T("completed")?{t:clock(T("completed"),zone),w:"llegó"}:est.completed?{t:`≈ ${clock(est.completed,zone)}`,w:"llega",est:true}:summary&&!cancelled?{t:`≈ ${summary.minutes} min`,w:"de viaje",est:true}:{t:"",w:""};
 return{evs,by,at,cancelled,vip,steps,durs,rows,head,est,D,T,since,cancelAt,pickupTime,dropTime,free};
}
const leadWho=()=>"Usa su navegación";

function TimelineCard({story}){
 const S=story;
 const items=S.rows.map((r,i)=>{
  if(r.gap)return el("div",{className:"tq-gap",key:i},el("span",null),el("span",{className:r.cls||""},r.gap));
  const last=i===S.rows.length-1||S.rows.slice(i+1).every(x=>x.gap);
  const lnCls=r.k==="done"?"":r.k==="cur"?"cur":"pend";
  return el("div",{className:`tq-ti ${r.k}`,key:i},el("div",{className:"rl"},el("span",{className:`dt ${r.k}`}),last?null:el("span",{className:`ln ${lnCls}`})),
   el("div",{className:"tx"},el("b",null,r.b),r.s?el("small",{title:r.s},r.s):null),el("div",{className:"tm "+(r.tmc||"")},r.tm));
 });
 return el("div",{className:"tq-card"},el("h3",{className:"tq-h3"},"Línea de tiempo",el("span",{className:"r"},S.head)),el("div",{className:"tq-tl"},items));
}

function Stepper({story}){
 const S=story,n=S.steps.length;
 const segs=S.steps.slice(0,-1).map((s,i)=>{const nxt=S.steps[i+1];
  const k=nxt.k==="done"||nxt.k==="cur"?"done":nxt.k==="red"?"red":nxt.k==="wait"?"wait":s.k==="cur"?"cur":"pend";
  const dv=S.durs[i];
  return J.jsxs(React.Fragment,{children:[el("span",{className:`tq-seg ${k}`,style:{left:`calc(18px + (100% - 36px) * ${(i+0.5)/n})`,width:`calc((100% - 36px) / ${n})`}}),
   dv&&dv[0]?el("span",{className:`tq-dur ${dv[1]||""}`,style:{left:`calc(18px + (100% - 36px) * ${(i+1)/n})`}},dv[0]):null]},i)});
 return el("div",{className:"tq-stp",style:{gridTemplateColumns:`repeat(${n},minmax(0,1fr))`},"aria-label":"Progreso del viaje"},...segs,
  ...S.steps.map((s,i)=>el("div",{className:`tq-st ${s.k}`,key:"s"+i},el("span",{className:`tq-nd ${s.k}`},s.k==="done"?el(Ico,{n:"check"}):s.k==="red"?el(Ico,{n:"x"}):null),el("div",{className:"lb"},s.lb),el("div",{className:"tm"+(s.est?" est":"")},s.tm))));
}

// The old buttons, the SAME elements (same handlers and dialogs), drawn in the new style.
const btnLabel=b=>textOf(b).replace(/\s+/g," ").trim();
function OldBtn({b,cls,icon,label}){
 const pr=(b&&b.props)||{};
 return el("button",{type:"button",className:"tq-btn "+(cls||""),disabled:!!(pr.disabled||pr.loading),onClick:pr.onClick},icon?el(Ico,{n:icon}):null,label||btnLabel(b));
}
function MoreMenu({items}){
 const[open,setOpen]=React.useState(false),ref=React.useRef(null);
 React.useEffect(()=>{if(!open)return;const off=e=>{if(ref.current&&!ref.current.contains(e.target))setOpen(false)};document.addEventListener("mousedown",off);return()=>document.removeEventListener("mousedown",off)},[open]);
 if(!items.length)return null;
 return el("div",{className:"tq-more",ref},
  el("button",{type:"button",className:"tq-btn","aria-haspopup":"true","aria-expanded":open?"true":"false",onClick:()=>setOpen(o=>!o)},"Más",el(Ico,{n:"dots",s:16})),
  open?el("div",{className:"tq-menu",onClick:()=>setOpen(false)},el("div",{className:"tq-items"},items.map((c,i)=>J.jsx(React.Fragment,{children:c},i)))):null);
}
const PILL={completed:["p-green",GREEN,"Terminado"],cancelled:["p-red","#FF453A","Cancelado"],driver_en_route:["p-blue",BLUE,"En camino"],accepted:["p-blue",BLUE,"Asignado"],arrived:["p-blue",BLUE,"Esperando al pasajero"],in_trip:["p-green",GREEN,"En viaje"],requested:["p-gold","#E8C547","Buscando conductor"],scheduled:["p-gold","#E8C547","Reserva sin conductor"],scheduled_accepted:["p-gold","#E8C547","Reserva asignada"],scheduled_active:["p-gold","#E8C547","Reserva por empezar"]};

function TripPageShell(props){
 ensureCss();
 const{cruiseTrip:t,cruiseBackendId:id}=props;
 const navigate=useNavigate();
 const kids=Array.isArray(props.children)?props.children:[props.children];
 const[header,stepper,grid,mainBar,moreBar,...rest]=kids;
 const terminal=t.status==="completed"||t.status==="cancelled";
 const live=useLive(id,terminal);
 const raw=live?live.status:null;
 const{page,err,reload}=usePage(id,raw,`${t.status}|${t.driverId||""}`);
 const[lead,setLead]=React.useState(null),[summary,setSummary]=React.useState(null),[call,setCall]=React.useState(null),[write,setWrite]=React.useState(null),[toast,setToast]=React.useState(null),[,setTick]=React.useState(0);
 // The durations and "hace N min" move without a reload.
 React.useEffect(()=>{if(terminal)return;const k=setInterval(()=>setTick(x=>x+1),15000);return()=>clearInterval(k)},[terminal]);

 // Old buttons, same elements: the contextual ones stay in sight, the rest
 // go behind "Más". A refund is in sight once the trip is over.
 const main=kidsOf(mainBar),more=[],inline=[];
 kidsOf(moreBar).forEach(b=>{(textOf(b).includes("Reembolso")?inline:more).push(b)});
 const actions=[...main,...inline];
 const backBtn=kidsOf(header)[0];
 const goBack=backBtn&&backBtn.props&&typeof backBtn.props.onClick==="function"?backBtn.props.onClick:()=>navigate(-1);

 const map=el(LiveTripMap,{t,live,page,onLead:setLead,onRoute:setSummary});
 const wbDriver=page&&page.driver&&page.driver.id?page.driver.id:(Number(String(t.driverId||"").replace(/\D/g,""))||null);

 // Loading (owner 2026-12-15, "no puede medio cargar el diseño viejo"):
 // only the new layout's skeleton, never the old header/buttons/cards.
 if(!page&&!err){
  const sk=h=>el("div",{className:"tp-skel",style:{height:h}});
  return el("div",{className:"tp-page","aria-busy":"true"},sk(150),el("div",{style:{height:16}}),sk(90),el("div",{style:{height:16}}),
   el("div",{className:"tp-grid"},el("div",{className:"tp-col"},sk(420),sk(260)),el("div",{className:"tp-col"},sk(220),sk(300))),...rest);
 }
 // Without the page data after three misses (an older server) the old cards stay.
 if(!page){
  const buttons=el("div",{className:"tp-actions"},el(WaybillButton,{tripId:id,driverId:wbDriver}),actions.map((c,i)=>J.jsx(React.Fragment,{children:c},i)),el(MoreMenu,{items:more}));
  const cols=kidsOf(grid);
  const left=cols.length===2?kidsOf(cols[0]):null,right=cols.length===2?kidsOf(cols[1]):null;
  const body=!err?el("div",{className:"tp-grid"},el("div",{className:"tp-col"},map,el("div",{className:"tp-skel"})),el("div",{className:"tp-col"},el("div",{className:"tp-skel"}),el("div",{className:"tp-skel"}))):
   left&&right?el("div",{className:"tp-grid"},el("div",{className:"tp-col"},map,left.map((c,i)=>J.jsx(React.Fragment,{children:c},i))),el("div",{className:"tp-col"},right.map((c,i)=>J.jsx(React.Fragment,{children:c},i)))):
   J.jsxs(React.Fragment,{children:[map,grid]});
  return el("div",{className:"tp-page"},el("div",{className:"tp-head"},header,buttons),el(Steps,{t,raw}),t.status==="cancelled"?stepper:null,body,...rest);
 }

 const st=raw||page.status;
 const m=page.money,rider=page.rider,driver=page.driver,zone=page.zone;
 const story=buildStory({page,t,st,lead,summary,offers:page.offers});
 const S=story,cancelled=S.cancelled;
 const isVip=page.tier_key==="vip";
 // Old buttons by what they do.
 const hdr=[],noDriver=[],menu=[];let editBtn=null;
 main.forEach(b=>{const l=btnLabel(b);
  if(/Cambiar conductor/i.test(l))hdr.push(el(OldBtn,{b,cls:"blue",icon:"swap",key:"cc"}));
  else if(/Cancelar viaje/i.test(l))hdr.push(el(OldBtn,{b,cls:"red",icon:"xc",key:"cx"}));
  else if(/Despachar|Avisar|Ofrecer a un conductor|Asignar driver/i.test(l))noDriver.push(el(OldBtn,{b,icon:/Ofrecer|Asignar/i.test(l)?"user":"send",key:"nd"+noDriver.length}));
  else menu.push(el(OldBtn,{b,icon:"check",key:"m"+menu.length}));});
 inline.forEach((b,i)=>hdr.push(el(OldBtn,{b,icon:"refund",label:"Procesar reembolso",key:"rf"+i})));
 more.forEach((b,i)=>{const l=btnLabel(b);if(/^Editar/i.test(l))editBtn=b;menu.push(el(OldBtn,{b,icon:/Eliminar/i.test(l)?"xc":/Chat/i.test(l)?"chat":/Editar/i.test(l)?"pencil":null,cls:/Eliminar/i.test(l)?"red":"",key:"mo"+i}))});
 const ctx={story,onEditNote:editBtn&&editBtn.props&&typeof editBtn.props.onClick==="function"?editBtn.props.onClick:null};

 // Hero: title, status pill, chips, the route line and the big status.
 const pill=S.vip?["p-gold","#E8C547","VIP por aprobar"]:PILL[st]||PILL[page.status]||["p-grey","#8b8b96",st];
 const chips=[];
 if(isVip)chips.push(el("span",{className:"tq-hc vip",key:"t"},"VIP"));
 if(COURTESY.includes(m.funding)&&m.rider_pays===0)chips.push(el("span",{className:"tq-hc cruise",key:"pay"},el(Ico,{n:"wallet"}),"Lo paga Cruise"));
 else if(page.card)chips.push(el("span",{className:"tq-hc",key:"pay"},el(Ico,{n:"card"}),page.card));
 if(m.discount>0)chips.push(el("span",{className:"tq-hc cruise",key:"promo"},el(Ico,{n:"gift"}),`Promo −${money(m.discount)}`));
 ["pickup","dropoff"].forEach(end=>{const L=endLabel(page,end);if(L.kind)chips.push(el("span",{className:"tq-hc port",key:"e"+end},el(Ico,{n:L.kind==="air"?"plane":"anchor"}),L.short))});
 if(page.state_name)chips.push(el("span",{className:"tq-hc",key:"st"},page.state_name));
 if(page.reservation&&page.scheduled_at)chips.push(el("span",{className:"tq-hc cruise",key:"res"},`Reserva · ${dayClock(page.scheduled_at,zone)||""}`));
 const req=S.by.requested;if(req&&req.sub==="Creado en el panel")chips.push(el("span",{className:"tq-hc",key:"panel"},"Creado en el panel"));
 const pick=endLabel(page,"pickup"),drop=endLabel(page,"dropoff");
 const tA=S.pickupTime,tB=S.dropTime;
 let big,bigCls,sub;
 const dmin=lead?`${lead.miles.toFixed(1)} mi`:null;
 if(cancelled){big=`Cancelado${S.T("cancelled")?" a las "+clock(S.T("cancelled"),zone):""}`;bigCls="c-red";sub=page.cancel_reason||null}
 else if(S.at===5){big=`Terminó a las ${clock(S.T("completed"),zone)||"—"}`;bigCls="c-green";sub=[S.D.total!=null?`${dur(S.D.total)} desde el pedido`:null,S.T("completed")?ago(Date.now()-S.T("completed")):null].filter(Boolean).join(" · ")}
 else if(S.vip){big="Espera tu aprobación";bigCls="c-gold";sub=S.cancelAt?`se cancela solo a las ${clock(S.cancelAt,zone)} · ${S.cancelAt>Date.now()?"en "+(dur((S.cancelAt-Date.now())/1000)||"0 s"):"ya"}`:null}
 else if(S.at===0&&page.status==="scheduled"&&page.scheduled_at){big="Reserva sin conductor";bigCls="c-gold";sub=dayClock(page.scheduled_at,zone)}
 else if(S.at===0){big="Buscando conductor";bigCls="c-gold";sub=[ago(Date.now()-(S.T("requested")||Date.now())),page.offers&&page.offers.drivers?`ofrecido a ${page.offers.drivers}`:"sin ofertas todavía"].join(" · ")}
 else if(S.at===1){big=page.reservation?"Reservada":"Asignado";bigCls="c-gold";sub=page.reservation&&page.scheduled_at?`recogida ${dayClock(page.scheduled_at,zone)}`:null}
 else if(S.at===2){big=lead?`Llega en ${lead.minutes} min`:"En camino";bigCls="c-blue";sub=["a la recogida",dmin,S.est.arrived?clock(S.est.arrived,zone):null].filter(Boolean).join(" · ")}
 else if(S.at===3){big=`Esperando · ${dur(S.since("arrived"))||"0 s"}`;bigCls="c-blue";sub=`llegó a las ${clock(S.T("arrived"),zone)||"—"} · gratis ${S.free} min`}
 else{big=lead?`Llega en ${lead.minutes} min`:"En viaje";bigCls="c-green";sub=["al destino",dmin,S.est.completed?clock(S.est.completed,zone):null].filter(Boolean).join(" · ")}
 const heroCls=isVip?"vip":S.at>=1&&S.at<=4&&!cancelled?"live":"";
 const wbBtn=el(WaybillButton,{tripId:id,driverId:wbDriver});
 const hero=el("div",{className:`tq-hero ${heroCls}`},
  el("div",{className:"tq-hrow"},
   el("button",{type:"button",className:"tq-back","aria-label":"Volver",onClick:goBack},el(Ico,{n:"chev"})),
   el("div",{className:"tq-hcar"+(isVip?" vipc":"")},el(CarPic,{tier:page.tier_key,w:122}),el("span",{className:"tag"},String(page.tier_label||"").toUpperCase())),
   el("div",{className:"tq-ht"},
    el("div",{className:"tq-l1"},el("h1",null,`${page.reservation?"Reserva":"Viaje"} #${page.id}`),el("span",{className:`tq-pill ${pill[0]}`},el("span",{className:"tq-dot",style:{background:pill[1]}}),pill[2]),el("span",{className:"tq-when"},`Pedido ${dayClock(page.created_at,zone)||"—"}`)),
    el("div",{className:"tq-l2"},chips),
    el("div",{className:"tq-l3"},el("span",{className:"a"}),el("b",{style:{flex:"none",maxWidth:"40%"},title:page.pickup.address},pick.name),el("i",null,tA.w?el("u",null,tA.w+" "):null,tA.t||""),el("span",{className:"ar"},el(Ico,{n:"arrowr"})),el("span",{className:"b"}),el("b",{title:page.dropoff.address},drop.name),el("i",null,tB.w?el("u",null,tB.w+" "):null,tB.t||""))),
   el("div",{className:"tq-hr"},el("div",{className:"tq-acts"},...hdr,wbBtn,el(MoreMenu,{items:menu})),el("div",{className:"tq-status"},el("div",{className:`big ${bigCls}`},big),sub?el("div",{className:"s"},sub):null))),
  m.vip_pending&&!cancelled?el(VipApprove,{page,onDone:x=>{setToast(x);reload()}}):null,
  el(Stepper,{story}));

 const callP=p=>p&&p.phone?()=>setCall({name:p.name,phone:p.phone}):null;
 const chatP=p=>p&&p.id?()=>openSupportFor(p.id,navigate,()=>setWrite(p)):null;
 const people=el("div",{className:"tq-card tq-people"},
  el(PersonCard,{role:"rider",p:rider,page,onCall:callP(rider),onChat:chatP(rider),onProfile:rider&&rider.id?()=>navigate(`/personas/rider/sql_${rider.id}`):null}),
  el("span",{className:"vr"}),
  el(PersonCard,{role:"driver",p:driver,page,near:live&&live.near,noDriver:S.vip?noDriver.map(b=>el("button",{type:"button",className:"tq-btn",disabled:true,key:b.key},btnLabel(b.props.b))):noDriver,onCall:callP(driver),onChat:chatP(driver),onProfile:driver?()=>navigate(`/personas/driver/sql_${driver.id}`):null}));

 return el(PageCtx.Provider,{value:ctx},el("div",{className:"tq"},
  hero,
  toast?el("div",{className:"tq-note ok",style:{marginTop:0}},toast):null,
  el("div",{className:"tq-grid"},
   el("div",{className:"tq-colA"},map,el("div",{className:"tq-duo"},el(TimelineCard,{story}),el(RouteCard,{page,summary,tripId:id}))),
   el("div",{className:"tq-colR"},people,
    page.reservation&&["scheduled","scheduled_accepted","scheduled_active"].includes(page.status)?el(AllTiersCard,{page}):null,
    el("div",{className:"tq-duo"},el(MoneyCard,{page,onChanged:reload}),el("div",{className:"tq-stack"},el(ChatsCard,{page,zone,navigate,onWrite:p=>openSupportFor(p.id,navigate,()=>setWrite(p))}),el(WaybillCard,{tripId:id,driverId:wbDriver,refresh:`${page.status}|${driver?driver.id:""}`}))))),
  call?el(CallDialog,{name:call.name,phone:call.phone,onClose:()=>setCall(null)}):null,
  write?el(WriteDialog,{who:write,onClose:()=>setWrite(null),onSent:cid=>{setWrite(null);if(cid)navigate(`/soporte/chat/${cid}`)}}):null,
  ...rest));
}

export{TripPageShell,stage,isReservation};
