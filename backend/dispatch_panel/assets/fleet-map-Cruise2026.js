/*! guard-pin panel_fleet_map: Mapa en vivo moderno (dueño 2026-12-14, diseño aprobado "Mapa" del rediseño del panel; antes 2026-11-17, dibujo https://claude.ai/artifact/77TcMSKxdi3vVEkis3puiw) - chunk escrito a mano, sin fuente React (CLAUDE.md #30). Paneles de vidrio sobre el mapa: lista a la izquierda (primero "Sin conductor · urgente" con Ofrecer/Avisar = POST /admin/trips/{id}/reassign, después los conductores con foto, carro y minutos), la tarjeta del conductor elegido a la derecha (nivel, "Llega en N min", carro con la foto de su categoría /static/tiers/{tier}.png y su placa, pasajero del viaje = nombre y foto, NUNCA su posición, #67), leyenda y zoom. Datos: GET /admin/fleet/map cada 8 s (focus = el conductor abierto); las flechas se mueven con /admin/drivers/live (como el Inicio). Flecha por estado: dorada libre, azul yendo a recoger, verde en viaje, gris sin señal (> 180 s). La demanda son las celdas de ~400 m. Si este chunk falla vuelve el mapa de antes (index-OW_RZUQk.js). */
import{r as React,j as J,y as useNavigate}from"./vendor-react-DprhJQz-.js";
import{m as mapboxgl}from"./vendor-mapbox-ComAnvan.js";
import{N as navyStyle,a as applyNavyGold,r as refineRoads,h as hideTraffic}from"./mapNavyGold-CiIxy5Vj.js";
import{m as getMapboxToken}from"./mapboxToken-DDoCRQix.js";
import{W as apiGet,L as apiPost}from"./index-CuQT_62K.js";
import{fetchStreetRoute}from"./trip-route-map-Cruise2026.js";
import{Modal,CallModal,OfferModal,ensureCss as ensureProfileCss}from"./user-profile-Cruise2026.js";
/*! guard-pin fleet_live_motion: las flechas del Mapa sobre la calle y al día (dueño 2026-12-14, dibujo https://claude.ai/artifact/3yHLcHAqHwHpN2JNQfxamn): el motor compartido live-motion-Cruise2026.js las mueve POR la línea del conductor (la de su navegación, #127, pedida a /admin/trips/{id}/live solo cuando cambia nav_at; la del conductor elegido; libre, la calle que el mapa dibuja). Si el motor no carga, cada flecha se pone en cada lectura. */
let liveMotion=null;
const liveMotionReady=(function load(n){return import(n?`./live-motion-Cruise2026.js?retry=${n}`:"./live-motion-Cruise2026.js").then(m=>(liveMotion=m)).catch(e=>{console.warn("[LiveMotion] engine not loaded (try "+(n+1)+"):",e&&e.message||e);return n<2?new Promise(r=>setTimeout(r,(n+1)*5000)).then(()=>load(n+1)):null})})(0);
const NAV_OFF_M=250;

function el(type,props,...kids){
 const p=Object.assign({},props||{});const key=p.key;delete p.key;
 const c=kids.filter(k=>k!==undefined);
 if(c.length===1)p.children=c[0];else if(c.length>1)p.children=c;
 return c.length>1?J.jsxs(type,p,key):J.jsx(type,p,key);
}
const warned=new Set();
function warn(what,e){const m=`${what}: ${e&&e.message||e||""}`;if(warned.has(m))return;warned.add(m);if(warned.size>200)warned.clear();console.warn("[FleetMap] "+m)}

// The approved design's colours (panel redesign 2026-12-14).
const GOLD="#E8C547",BLUE="#3B82F6",GREEN="#34C759",GRAY="#8E8E98",RED="#FF453A";
const POLL_MS=8000,STALE_MS=180000,LIVE_FRESH_MS=20000,ROUTE_REFRESH_MS=30000,ROUTE_MOVE_M=150;
const EMPTY={type:"FeatureCollection",features:[]};
const AREAS={AL:{name:"Alabama",short:"AL",center:[-86.80,33.50],zoom:9.6},FL:{name:"Florida",short:"FL",center:[-80.20,26.10],zoom:9.4}};
const ALL_VIEW={center:[-84.2,29.6],zoom:5.4};
const ORDER=["pickup","ontrip","free","quiet"];
const STATUS={
 free:{label:"Libre",tile:"Libres",color:GOLD,text:GOLD},
 pickup:{label:"Yendo a recoger",tile:"A recoger",color:BLUE,text:"#6CA2FF"},
 ontrip:{label:"En viaje",tile:"En viaje",color:GREEN,text:"#5BD879"},
 quiet:{label:"Sin señal",tile:"Sin señal",color:GRAY,text:"#b9b9c4"},
};
const SORTS={near:"más cerca primero",status:"por estado",name:"por nombre"};
const TIER_IMG=t=>`/static/tiers/${["standard","compact","electric_pro","premium","vip"].includes(t)?t:"standard"}.png`;
const CELL_HALF_M=200;   // the demand grid is ~400 m (services/rider_heat.py)

// Line icons (the design's set), constant strings only.
const ICONS={
 search:'<circle cx="11" cy="11" r="6.5"/><path d="M20 20l-4.2-4.2"/>',
 check:'<path d="M5 12.5l4.5 4.5L19 7.5"/>',
 filter:'<path d="M4 5h16l-6 8v6l-4-2v-4z"/>',
 x:'<path d="M6 6l12 12M18 6L6 18"/>',
 phone:'<path d="M5 4h4l2 5-2.5 1.5a11 11 0 005 5L15 13l5 2v4a1 1 0 01-1 1A16 16 0 014 5a1 1 0 011-1z"/>',
 msg:'<path d="M4 5h16v11H9l-5 4z"/><path d="M8 9.5h8M8 12.5h5"/>',
 user:'<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0116 0"/>',
 trips:'<circle cx="6" cy="18" r="2.5"/><circle cx="18" cy="6" r="2.5"/><path d="M8.5 18H15a3 3 0 000-6H9a3 3 0 010-6h6.5"/>',
 send:'<path d="M21 3L10 14M21 3l-7 18-4-7-7-4z"/>',
 plus:'<path d="M12 5v14M5 12h14"/>',
 minus:'<path d="M5 12h14"/>',
 target:'<circle cx="12" cy="12" r="7"/><path d="M12 2v4M12 18v4M2 12h4M18 12h4"/><circle cx="12" cy="12" r="1.5"/>',
 layers:'<path d="M12 3l9 5-9 5-9-5z"/><path d="M3 13l9 5 9-5"/>',
 car:'<path d="M5 16V12l2-5h10l2 5v4"/><path d="M3 16h18v3H3z"/><circle cx="7.5" cy="16" r="1"/><circle cx="16.5" cy="16" r="1"/>',
};
const Icon=({n,size})=>el("svg",{viewBox:"0 0 24 24",fill:"none",stroke:"currentColor",strokeWidth:1.8,strokeLinecap:"round",strokeLinejoin:"round","aria-hidden":"true",style:size?{width:size,height:size}:undefined,dangerouslySetInnerHTML:{__html:ICONS[n]||""}});
const STAR='<svg viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1-4.4-4.3 6.1-.9z"/></svg>';
const Stars=({r})=>r?el("span",{className:"fm-stars"},el("span",{className:"fm-star",dangerouslySetInnerHTML:{__html:STAR}}),Number(r).toFixed(r>=10?0:2).replace(/0$/,"").replace(/\.$/,"")):null;

const CSS=`
.fm-wrap{width:100%;container-type:inline-size;container-name:fm}
html.fm-full main>.max-w-\\[1400px\\]{max-width:none;padding:0}
.fm-page{position:relative;overflow:hidden;background:#0d1220;color:#e9e9ee;font-family:Inter,system-ui,-apple-system,Segoe UI,sans-serif;font-size:14px;line-height:1.45;height:calc(100dvh - 5.5rem);min-height:520px;-webkit-font-smoothing:antialiased}
.fm-page *{box-sizing:border-box}
.fm-canvas{position:absolute;inset:0;z-index:0}
.fm-vig{position:absolute;inset:0;pointer-events:none;z-index:1;background:radial-gradient(ellipse at 52% 48%,transparent 50%,rgba(5,6,10,.55) 100%)}
.fm-canvas .mapboxgl-ctrl-bottom-right{right:66px;bottom:8px}
.fm-canvas .mapboxgl-ctrl-bottom-right .mapboxgl-ctrl-attrib{background:rgba(15,15,21,.55);border-radius:8px}
.fm-canvas .mapboxgl-ctrl-attrib a{color:rgba(255,255,255,.55)}
.fm-g{position:absolute;background:rgba(15,15,21,.72);backdrop-filter:blur(22px) saturate(150%);-webkit-backdrop-filter:blur(22px) saturate(150%);border:1px solid rgba(255,255,255,.09);border-radius:18px;box-shadow:0 24px 60px rgba(0,0,0,.55),inset 0 1px 0 rgba(255,255,255,.05)}
.fm-btn{border-radius:11px;padding:9px 14px;font:700 13px/1.2 Inter,system-ui,sans-serif;border:1px solid #2a2a33;background:#16161c;color:#e9e9ee;display:inline-flex;gap:7px;align-items:center;justify-content:center;white-space:nowrap;cursor:pointer}
.fm-btn svg{width:15px;height:15px}
.fm-btn.gold{background:${GOLD};color:#16130a;border-color:${GOLD}}
.fm-btn.sm{padding:6px 10px;font-size:12px;border-radius:9px}
.fm-btn:disabled{opacity:.55;cursor:default}

.fm-top{left:16px;right:16px;top:16px;height:56px;display:flex;align-items:center;gap:12px;padding:0 10px 0 16px;z-index:5}
.fm-live{display:flex;align-items:center;gap:8px;font-weight:800;font-size:15px;white-space:nowrap}
.fm-live i{width:9px;height:9px;border-radius:50%;background:${GREEN};box-shadow:0 0 0 4px #34C75930}
.fm-live i.off{background:${GRAY};box-shadow:none}
.fm-seg{display:inline-flex;background:#ffffff08;border:1px solid #ffffff12;border-radius:12px;padding:3px;gap:2px}
.fm-seg button{border:0;background:transparent;padding:6px 12px;border-radius:9px;font:600 13px/1.2 Inter,system-ui,sans-serif;color:#a3a3b0;cursor:pointer;white-space:nowrap}
.fm-seg button em{font-style:normal;color:#6f6f7a;font-weight:600;margin-left:4px}
.fm-seg button.on{background:#26262f;color:#fff;box-shadow:0 1px 0 #ffffff10 inset}
.fm-seg button.on em{color:${GOLD}}
.fm-short{display:none}
.fm-search{width:300px;min-width:0;flex:0 1 300px;background:#ffffff08;border:1px solid #ffffff12;border-radius:11px;padding:0 12px;height:38px;color:#6f6f7a;display:flex;gap:8px;align-items:center}
.fm-search:focus-within{border-color:rgba(232,197,71,.55)}
.fm-search svg{width:15px;height:15px;flex:none}
.fm-search input{flex:1;min-width:0;border:0;outline:0;background:transparent;color:#e9e9ee;font:400 13px Inter,system-ui,sans-serif}
.fm-search input::placeholder{color:#6f6f7a}
.fm-kbd{font:600 10.5px Inter,system-ui,sans-serif;color:#a3a3b0;background:#1d1d25;border:1px solid #2c2c36;border-bottom-width:2px;border-radius:5px;padding:1px 5px}
.fm-lay{display:flex;gap:6px;margin-left:auto}
.fm-lay button,.fm-laypop button{display:flex;align-items:center;gap:7px;font:600 12.5px/1.2 Inter,system-ui,sans-serif;padding:7px 11px;border-radius:10px;background:#ffffff0a;border:1px solid #ffffff12;color:#d4d4dc;cursor:pointer;white-space:nowrap}
.fm-cb{width:15px;height:15px;border-radius:5px;background:${GOLD};display:grid;place-items:center;color:#16130a;flex:none}
.fm-cb svg{width:11px;height:11px;stroke-width:3}
.fm-lay button.off,.fm-laypop button.off{color:#7d7d88}
.fm-lay button.off .fm-cb,.fm-laypop button.off .fm-cb{background:transparent;border:1.5px solid #555560}

.fm-left{left:16px;top:84px;bottom:16px;width:344px;display:flex;flex-direction:column;overflow:hidden;z-index:3}
.fm-lh{padding:14px 16px 10px;display:flex;align-items:center;justify-content:space-between;gap:10px;position:relative}
.fm-lh b{font-size:15px;display:block;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.fm-lh small{color:#8b8b96;font-size:12px;display:flex;gap:6px;align-items:center}
.fm-lh small i{width:7px;height:7px;border-radius:50%;background:${GREEN};flex:none}
.fm-lh small i.off{background:${GRAY}}
.fm-ico{width:30px;height:30px;border-radius:9px;border:1px solid #2a2a33;background:#ffffff0a;display:grid;place-items:center;color:#cfcfd8;cursor:pointer;flex:none;padding:0}
.fm-ico svg{width:15px;height:15px}
.fm-ico.on{border-color:rgba(232,197,71,.55);color:${GOLD}}
.fm-menu{position:absolute;right:12px;top:50px;z-index:6;min-width:200px;padding:6px;display:flex;flex-direction:column;gap:2px;background:rgba(20,20,27,.97);border:1px solid rgba(255,255,255,.1);border-radius:12px;box-shadow:0 16px 40px rgba(0,0,0,.55)}
.fm-menu span{font-size:10.5px;letter-spacing:.08em;color:#7d7d88;font-weight:700;padding:6px 8px 4px}
.fm-menu button{border:0;background:transparent;color:#d4d4dc;text-align:left;font:500 13px Inter,system-ui,sans-serif;padding:7px 8px;border-radius:8px;cursor:pointer;display:flex;justify-content:space-between;gap:10px}
.fm-menu button:hover{background:#ffffff0a}
.fm-menu button.on{color:${GOLD};font-weight:700}
.fm-tiles{display:grid;grid-template-columns:repeat(4,1fr);gap:6px;padding:0 12px 10px}
.fm-tile{background:#ffffff08;border:1px solid #ffffff10;border-radius:12px;padding:7px 6px 7px 8px;text-align:left;cursor:pointer;color:#e9e9ee;font-family:inherit;min-width:0}
.fm-tile b{display:block;font-size:19px;font-weight:800;line-height:1.1}
.fm-tile small{font-size:10.5px;color:#a3a3b0;display:flex;gap:4px;letter-spacing:-.01em;align-items:center;white-space:nowrap;overflow:hidden}
.fm-tile small i{width:7px;height:7px;border-radius:50%;flex:none}
.fm-scroll{flex:1;min-height:0;overflow-y:auto;padding-bottom:6px;scrollbar-width:thin;scrollbar-color:#2a2a33 transparent}
.fm-sect{padding:8px 16px 4px;font-size:10.5px;letter-spacing:.08em;color:#7d7d88;font-weight:700;display:flex;justify-content:space-between;gap:8px}
.fm-sect em{font-style:normal;color:#FF7B72}
.fm-w{display:flex;gap:10px;align-items:center;margin:0 10px 6px;padding:8px 10px;border-radius:12px;background:#FF453A14;border:1px solid #FF453A33;cursor:pointer}
.fm-w.res{background:#FF453A0d}
.fm-w .fm-pin{width:30px;height:30px;border-radius:50%;background:${RED};display:grid;place-items:center;color:#fff;font-size:10.5px;font-weight:800;box-shadow:0 0 0 4px #FF453A30;flex:none;letter-spacing:-.02em;font-variant-numeric:tabular-nums}
.fm-w.res .fm-pin{background:#3a1414;color:#FF9a92;box-shadow:0 0 0 2px ${RED}}
.fm-w .fm-t{font-weight:700;font-size:13px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.fm-w .fm-s{font-size:11.5px;color:#c9a9a6;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.fm-d{display:flex;gap:10px;align-items:center;padding:7px 10px;margin:0 6px;border-radius:12px;cursor:pointer;width:calc(100% - 12px);border:0;background:transparent;color:inherit;font-family:inherit;text-align:left}
.fm-d:hover{background:#ffffff06}
.fm-d.sel{background:#3B82F61f;box-shadow:inset 0 0 0 1px #3B82F666}
.fm-d.quiet .fm-mid{opacity:.72}
.fm-mid{min-width:0;flex:1}
.fm-mid b{font-weight:700;font-size:13px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;display:block}
.fm-mid small{display:block;font-size:11.5px;color:#9a9aa6;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.fm-rt{margin-left:auto;text-align:right;flex:none;max-width:42%}
.fm-rt b{font-size:12px;display:block;white-space:nowrap}
.fm-rt small{font-size:11px;color:#7d7d88;white-space:nowrap}
.fm-ring{border-radius:50%;padding:3px;flex:none;display:inline-grid;place-items:center}
.fm-ring>.fm-av{box-shadow:0 0 0 2px #0b0b0f}
.fm-av{border-radius:50%;overflow:hidden;flex:none;display:grid;place-items:center;background:#2a2a33;color:#cfcfd8;font-weight:800}
.fm-av img{width:100%;height:100%;object-fit:cover;display:block}
.fm-empty{padding:18px 16px;color:#9a9aa6;font-size:13px;display:flex;flex-direction:column;gap:4px}
.fm-empty b{color:#e9e9ee;font-size:14px}
.fm-foot{margin-top:auto;border-top:1px solid #ffffff10;padding:10px 16px;display:flex;justify-content:space-between;gap:10px;font-size:12.5px;color:#b9b9c4;white-space:nowrap}
.fm-foot b{color:#fff}
.fm-foot span{overflow:hidden;text-overflow:ellipsis}

.fm-card{right:16px;top:84px;width:372px;max-height:calc(100% - 100px);overflow-y:auto;padding:16px;z-index:4;scrollbar-width:none}
.fm-rh{display:flex;gap:12px;align-items:center}
.fm-rh .fm-n{font-size:18px;font-weight:800;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.fm-rh .fm-m{font-size:12.5px;color:#a3a3b0;display:flex;gap:7px;align-items:center;flex-wrap:wrap}
.fm-x{margin-left:auto;align-self:flex-start;width:28px;height:28px;border-radius:9px;background:#ffffff0d;display:grid;place-items:center;color:#a3a3b0;border:0;cursor:pointer;flex:none;padding:0}
.fm-x svg{width:14px;height:14px}
.fm-stars{color:${GOLD};display:inline-flex;align-items:center;gap:2px;font-weight:700}
.fm-star{width:11px;height:11px;display:inline-block}
.fm-star svg{width:11px;height:11px;display:block}
.fm-banner{margin-top:14px;border-radius:14px;padding:10px 12px;display:flex;align-items:center;gap:10px}
.fm-banner .fm-big{font-size:20px;font-weight:800;line-height:1.25}
.fm-banner small{display:block;font-size:12px;font-weight:600}
.fm-tag{font-size:11.5px;font-weight:700;border-radius:20px;padding:3px 9px;white-space:nowrap}
.fm-warn{margin-top:8px;font-size:12px;color:#F2B8B5}
.fm-box{margin-top:10px;border-radius:14px;background:#ffffff07;border:1px solid #ffffff0f;padding:10px 12px}
.fm-carrow{display:flex;gap:12px;align-items:center}
.fm-carimg{position:relative;display:grid;place-items:center;width:96px;flex:none;min-height:44px}
.fm-carimg::before{content:"";position:absolute;inset:18% 4% 8%;background:radial-gradient(closest-side,#3a3a48aa,transparent);border-radius:50%}
.fm-carimg img{position:relative;width:100%;display:block;filter:drop-shadow(0 6px 6px #0008) brightness(1.18)}
.fm-carimg svg{position:relative;width:34px;height:34px;color:#7d7d88}
.fm-plate{display:inline-flex;align-items:center;gap:5px;font:700 11px/1 "Segoe UI Mono",Consolas,monospace;letter-spacing:.06em;color:#e9e9ee;background:#1c1c24;border:1px solid #2e2e38;border-radius:6px;padding:3px 6px;white-space:nowrap}
.fm-plate i{font-style:normal;font:800 9px Inter,system-ui,sans-serif;color:#16130a;background:#cfcfd6;border-radius:3px;padding:1px 3px;letter-spacing:0}
.fm-muted{color:#8b8b96}
.fm-rails{display:grid;grid-template-columns:14px 1fr auto;gap:2px 9px;align-items:center;font-size:13px;margin-top:8px}
.fm-rails>span{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.fm-rails .fm-a{width:11px;height:11px;border-radius:50%;border:3px solid ${GOLD}}
.fm-rails .fm-b{width:11px;height:11px;border-radius:50%;border:3px solid #fff}
.fm-rails .fm-vl{width:2px;height:12px;background:linear-gradient(${GOLD},#fff);margin-left:4.5px}
.fm-rails small{color:#8b8b96;font-size:12px;text-align:right}
.fm-g4{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-top:10px}
.fm-g4 div{background:#ffffff07;border:1px solid #ffffff0f;border-radius:12px;padding:8px 10px;font-size:11.5px;color:#9a9aa6;min-width:0}
.fm-g4 b{display:block;color:#fff;font-size:13.5px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.fm-a4{display:grid;grid-template-columns:repeat(4,1fr);gap:8px;margin-top:12px}
.fm-a4 button{display:flex;flex-direction:column;align-items:center;gap:5px;padding:9px 0;border-radius:12px;background:#ffffff0b;border:1px solid #ffffff12;font:600 12px Inter,system-ui,sans-serif;color:#e9e9ee;cursor:pointer}
.fm-a4 button svg{width:17px;height:17px}
.fm-a4 button:hover{border-color:#ffffff30}
.fm-a4 button.g{background:${GOLD};color:#16130a;border-color:${GOLD}}

.fm-legend{left:376px;bottom:16px;height:44px;display:flex;align-items:center;gap:16px;padding:0 16px;font-size:12.5px;color:#cfcfd8;border-radius:14px;z-index:2;white-space:nowrap;overflow:hidden;max-width:calc(100% - 376px - 76px)}
.fm-legend span{display:flex;align-items:center;gap:7px}
.fm-legend i{width:10px;height:10px;border-radius:50%;display:inline-block;flex:none}
.fm-legend i.sq{border-radius:3px;background:#E8C54766;border:1px solid ${GOLD}}
.fm-zoom{right:16px;bottom:16px;width:44px;display:flex;flex-direction:column;border-radius:14px;z-index:3}
.fm-zoom>button{height:42px;display:grid;place-items:center;color:#e0e0e8;border:0;border-bottom:1px solid #ffffff10;background:transparent;cursor:pointer;padding:0}
.fm-zoom>button:last-of-type{border-bottom:0}
.fm-zoom>button svg{width:18px;height:18px}
.fm-zoom>button.on{color:${GOLD}}
.fm-laypop{position:absolute;right:54px;bottom:0;display:flex;flex-direction:column;gap:6px;padding:8px;background:rgba(20,20,27,.97);border:1px solid rgba(255,255,255,.1);border-radius:14px;box-shadow:0 16px 40px rgba(0,0,0,.55)}
.fm-nomap{position:absolute;inset:0;display:grid;place-items:center;color:#9A98A6;font-size:13px;z-index:1}
.fm-toast{position:absolute;left:50%;bottom:76px;transform:translateX(-50%);z-index:20;background:rgba(20,20,27,.97);border:1px solid rgba(255,255,255,.12);border-radius:12px;padding:10px 14px;font-size:13px;color:#e9e9ee;box-shadow:0 14px 34px rgba(0,0,0,.5);max-width:min(520px,90%)}

.fm-drv{width:30px;height:30px;display:grid;place-items:center;cursor:pointer;position:absolute;top:0;left:0}
.fm-drv{--c:${GOLD};--t:${GOLD}}
.fm-drv[data-s="pickup"]{--c:${BLUE};--t:#6CA2FF}
.fm-drv[data-s="ontrip"]{--c:${GREEN};--t:#5BD879}
.fm-drv[data-s="quiet"]{--c:${GRAY};--t:#b9b9c4}
.fm-drv svg{width:24px;height:24px;position:relative;overflow:visible;transition:transform .6s ease}
.fm-drv .fm-disc{fill:var(--c)}
.fm-drv[data-s="quiet"] svg{opacity:.75}
.fm-drv.sel{z-index:5}
.fm-drv:hover{z-index:6}
.fm-drv.sel svg{width:30px;height:30px}
.fm-drv .fm-halo{position:absolute;left:50%;top:50%;width:63px;height:63px;margin:-31.5px 0 0 -31.5px;border-radius:50%;background:var(--c);opacity:.16;display:none;pointer-events:none}
.fm-drv .fm-halo::after{content:"";position:absolute;left:9px;top:9px;width:45px;height:45px;border-radius:50%;background:var(--c);opacity:.85}
.fm-drv.sel .fm-halo{display:block}
.fm-pill{position:absolute;bottom:41px;left:50%;transform:translateX(-50%);white-space:nowrap;background:rgba(15,15,21,.92);border:1px solid color-mix(in srgb,var(--c) 55%,transparent);border-radius:12px;padding:5px 9px 5px 5px;display:none;gap:7px;align-items:center;font:700 12.5px/1.2 Inter,system-ui,sans-serif;color:#fff;box-shadow:0 8px 20px #0009;pointer-events:none}
.fm-pill small{color:var(--t);font-weight:600;font-size:12.5px}
.fm-pill .fm-av{width:24px;height:24px;font-size:9px}
.fm-drv.sel .fm-pill{display:flex}
.fm-hide-drivers .fm-drv{display:none}
.fm-peek{position:absolute;right:calc(100% + 11px);top:-29px;width:262px;padding:12px;border-radius:16px;display:none;cursor:default;text-align:left;color:#e9e9ee;font:400 13px/1.45 Inter,system-ui,sans-serif;background:rgba(17,17,24,.96);border:1px solid rgba(255,255,255,.1);box-shadow:0 24px 60px rgba(0,0,0,.55),inset 0 1px 0 rgba(255,255,255,.05)}
.fm-peek::after{content:"";position:absolute;right:-14px;top:0;bottom:0;width:14px}
.fm-drv.flip .fm-peek{right:auto;left:calc(100% + 11px)}
.fm-drv.flip .fm-peek::after{right:auto;left:-14px}
.fm-drv.peek:not(.sel) .fm-peek{display:block}
.fm-drv.peek{z-index:6}
.fm-peek .fm-pt{display:flex;gap:9px;align-items:center}
.fm-peek .fm-pt b{font-size:13.5px;display:block}
.fm-peek .fm-pt small{display:block;color:#a3a3b0;font-size:11.5px}
.fm-peek .fm-pt small.car{margin-top:3px;display:flex;gap:6px;align-items:center}
.fm-peek .fm-btn{width:100%;margin-top:10px}
.fm-wait{display:flex;flex-direction:column;align-items:center;cursor:pointer;position:absolute;top:0;left:0}
.fm-wait .fm-bub{background:${RED};color:#fff;border-radius:11px;padding:4px 9px;font:800 11.5px/1.3 Inter,system-ui,sans-serif;white-space:nowrap;box-shadow:0 6px 18px #FF453A55}
.fm-wait .fm-bub small{font-weight:600;opacity:.9;font-size:11.5px;font-variant-numeric:tabular-nums}
.fm-wait.res .fm-bub{background:#2a0f0f;border:1.5px solid ${RED};color:#FF9a92}
.fm-wait .fm-stem{width:2px;height:9px;background:${RED}}
.fm-wait .fm-pfoot{width:17px;height:17px;border-radius:50%;background:${RED};border:2.5px solid #fff;box-shadow:0 0 0 6px #FF453A33;position:relative}
.fm-wait:not(.res) .fm-pfoot::after{content:"";position:absolute;inset:-9px;border-radius:50%;border:2px solid ${RED};animation:fmping 1.6s ease-out infinite}
.fm-wait.hl .fm-bub{outline:2px solid #fff;outline-offset:2px}
.fm-hide-trips .fm-wait{display:none}
.fm-end{width:19px;height:19px;border-radius:50%;background:#0b1530;border:3.6px solid ${GOLD};box-shadow:0 0 0 1.6px rgba(5,6,10,.6);position:absolute;top:0;left:0}
.fm-end::after{content:"";position:absolute;left:50%;top:50%;width:5px;height:5px;margin:-2.5px 0 0 -2.5px;border-radius:50%;background:${GOLD}}
.fm-end.w{border-color:#fff}
.fm-end.w::after{display:none}
.fm-lbl{position:absolute;white-space:nowrap;background:rgba(15,15,21,.9);border:1px solid #ffffff14;border-radius:9px;padding:3px 8px;font:700 11.5px/1.3 Inter,system-ui,sans-serif;color:#fff;pointer-events:none}
.fm-lbl small{color:#a3a3b0;font-weight:600;font-size:11.5px}
.fm-end .fm-lbl{right:calc(100% + 12px);top:50%;transform:translateY(-50%)}
.fm-end.w .fm-lbl{right:auto;left:50%;top:calc(100% + 10px);transform:translateX(-50%)}
@keyframes fmping{0%{transform:scale(.5);opacity:.9}100%{transform:scale(1.6);opacity:0}}

.fm-sheet{display:none}
@container fm (max-width:1180px){
 .fm-lay{display:none}
 .fm-legend{display:none}
}
@container fm (max-width:760px){
 .fm-top{left:10px;right:10px;top:10px;height:auto;flex-wrap:wrap;gap:8px;padding:8px}
 .fm-live{display:none}
 .fm-seg{flex:1 1 100%}
 .fm-seg button{flex:1;padding:6px}
 .fm-long{display:none}
 .fm-short{display:inline}
 .fm-search{flex:1 1 100%;width:auto}
 .fm-search .fm-kbd{display:none}
 .fm-left,.fm-card{display:none}
 .fm-zoom{bottom:auto;top:118px;right:10px}
 .fm-sheet{display:flex;position:absolute;left:0;right:0;bottom:0;z-index:6;flex-direction:column;gap:8px;background:rgba(15,15,21,.9);backdrop-filter:blur(22px);-webkit-backdrop-filter:blur(22px);border-top:1px solid rgba(255,255,255,.1);border-radius:22px 22px 0 0;padding:8px 10px 14px;max-height:62%;overflow-y:auto}
 .fm-sheet .fm-tiles{padding:0 2px}
 .fm-sheet .fm-card{display:block;position:static;width:auto;max-height:none;border:0;box-shadow:none;background:transparent;backdrop-filter:none;-webkit-backdrop-filter:none;padding:2px;overflow:visible}
 .fm-grab{width:38px;height:5px;border-radius:3px;background:#4A4855;align-self:center;border:0;padding:0;cursor:pointer;flex:none}
 .fm-sheet .fm-foot{padding:8px 6px 0}
 .fm-sheet .fm-d{width:100%;margin:0}
 .fm-sheet .fm-w{margin:0 0 6px}
}
/* Touch screens below the desktop shell (no sidebar under 1024 px): 40 px controls. Desktop untouched. */
@media (max-width:1023px){
 .fm-seg button{min-height:40px}
 .fm-search{height:42px}
 .fm-search input{align-self:stretch}
 .fm-ico{width:40px;height:40px}
 .fm-btn{min-height:40px}
 .fm-x{width:40px;height:40px}
}
@container fm (max-width:760px){
 .fm-zoom{top:136px}
 .fm-grab{border:solid transparent;border-width:18px 26px;margin:-15px 0 -13px;background-clip:padding-box;box-sizing:content-box}
 .fm-sheet{padding-bottom:calc(14px + env(safe-area-inset-bottom))}
}
`;
function ensureCss(){
 if(typeof document==="undefined")return;
 if(!document.getElementById("fm-mapbox-css")){const l=document.createElement("link");l.id="fm-mapbox-css";l.rel="stylesheet";l.href=new URL("./vendor-mapbox-EidcXNcp.css",import.meta.url).href;document.head.appendChild(l)}
 const old=document.getElementById("fm-css");if(old&&old.dataset.v!=="2026-12-14")old.remove();
 if(!document.getElementById("fm-css")){const s=document.createElement("style");s.id="fm-css";s.dataset.v="2026-12-14";s.textContent=CSS;document.head.appendChild(s)}
}

// ── Small helpers ──────────────────────────────────────────────────────────
const okPt=p=>p!=null&&Number.isFinite(Number(p.lat))&&Number.isFinite(Number(p.lng))&&Math.abs(p.lat)<=90&&Math.abs(p.lng)<=180&&!(Number(p.lat)===0&&Number(p.lng)===0);
function metersBetween(a,b){const R=6371000,toR=Math.PI/180;const dLat=(b.lat-a.lat)*toR,dLng=(b.lng-a.lng)*toR;const x=Math.sin(dLat/2)**2+Math.cos(a.lat*toR)*Math.cos(b.lat*toR)*Math.sin(dLng/2)**2;return 2*R*Math.asin(Math.sqrt(x))}
function bearing(a,b){const toR=Math.PI/180;const y=Math.sin((b.lng-a.lng)*toR)*Math.cos(b.lat*toR);const x=Math.cos(a.lat*toR)*Math.sin(b.lat*toR)-Math.sin(a.lat*toR)*Math.cos(b.lat*toR)*Math.cos((b.lng-a.lng)*toR);return(Math.atan2(y,x)/toR+360)%360}
function lineMeters(coords){let m=0;for(let i=1;i<(coords?coords.length:0);i++)m+=metersBetween({lng:coords[i-1][0],lat:coords[i-1][1]},{lng:coords[i][0],lat:coords[i][1]});return m}
function initials(n){const p=String(n||"").trim().split(/\s+/).filter(Boolean);return((p[0]||"?")[0]+(p.length>1?p[p.length-1][0]:"")).toUpperCase()}
function mins(ms){return Math.max(0,Math.round(ms/6e4))}
function ago(iso,now){const t=iso?Date.parse(iso):NaN;if(!isFinite(t))return null;const s=Math.max(0,Math.round((now-t)/1e3));if(s<60)return`hace ${s} s`;const m=Math.round(s/60);if(m<60)return`hace ${m} min`;const h=Math.floor(m/60);if(h<24)return`hace ${h} h${m%60&&h<6?` ${m%60} min`:""}`;return`hace ${Math.round(h/24)} d`}
function span(iso,now){const t=iso?Date.parse(iso):NaN;if(!isFinite(t))return"—";const m=mins(now-t);if(m<60)return`${m} min`;const h=Math.floor(m/60);return m%60?`${h} h ${m%60} min`:`${h} h`}
function hm(ms){const m=Math.max(0,Math.round(ms/6e4));if(m<60)return`${m} min`;const h=Math.floor(m/60);return m%60?`${h} h ${m%60} min`:`${h} h`}
function money(v){const n=Number(v)||0;return`$${n.toFixed(2)}`}
function mi(m){return m==null?null:m<160?`${Math.round(m*3.28084/10)*10} ft`:`${(m/1609.344).toFixed(1)} mi`}
// The car as the app says it: color in Spanish, a plate never split in two.
const COLORS={black:"negro",white:"blanco",gray:"gris",grey:"gris",silver:"plateado",red:"rojo",blue:"azul",green:"verde",yellow:"amarillo",orange:"anaranjado",brown:"marrón",beige:"beige",gold:"dorado",purple:"morado",maroon:"vino",tan:"beige",navy:"azul marino",burgundy:"vino",champagne:"champán"};
function plateOf(v){return v&&v.plate?String(v.plate).replace(/ /g," "):""}
function colorEs(v){const raw=v&&v.color?String(v.color).trim().toLowerCase():"";return COLORS[raw]||raw}
const cap=s=>s?s[0].toUpperCase()+s.slice(1):s;
function carShort(d){const v=d.vehicle;if(!v)return"Sin carro registrado";return[d.tier_label,[v.model||v.make,colorEs(v)].filter(Boolean).join(" ")].filter(Boolean).join(" · ")}
function clockAt(ms){const t=new Date(ms);if(isNaN(t.getTime()))return"";let h=t.getHours(),m=t.getMinutes();const ap=h<12?"AM":"PM";h=h%12||12;return`${h}:${String(m).padStart(2,"0")} ${ap}`}
function readPrefs(){try{const v=JSON.parse(localStorage.getItem("fm-prefs")||"null");return v&&typeof v==="object"?v:{}}catch{return{}}}
function writePrefs(p){try{localStorage.setItem("fm-prefs",JSON.stringify(p))}catch(e){warn("prefs not saved",e)}}
const errText=e=>e instanceof Error?e.message:String(e);

// What each driver is doing right now. "Sin señal" wins while his app is
// quiet, unless the live stream just moved him.
function stateOf(d,live,now){
 const at=live&&live.get(d.id);
 const fresh=at&&now-at.at<STALE_MS;
 if(d.stale&&!fresh)return"quiet";
 return d.status||"free";
}
function rowRight(d,s,now){
 const t=d.trip;
 if(s==="quiet")return[STATUS.quiet.label,ago(d.last_seen,now)||""];
 if(t&&t.kind==="pickup")return[STATUS.pickup.label,t.eta_min!=null?`${t.eta_min} min`:`#${t.id}`];
 if(t&&t.kind==="wait")return["Esperando",t.since?ago(t.since,now):`#${t.id}`];
 if(t)return[STATUS.ontrip.label,t.eta_min!=null?`llega ${t.eta_min} min`:`#${t.id}`];
 return[STATUS.free.label,d.free_since?ago(d.free_since,now):""];
}
const tone=s=>(STATUS[s]||STATUS.free).color;
const textTone=s=>(STATUS[s]||STATUS.free).text;
// A ride waiting for a driver: the clock on its pin (searching m:ss, or
// h:mm until a reservation's pickup).
function waitClock(w,now){
 if(w.reservation){const left=Date.parse(w.at)-now;if(!isFinite(left))return"—";if(left<=0)return"ya";const m=Math.floor(left/6e4);return`${Math.floor(m/60)}:${String(m%60).padStart(2,"0")}`}
 const s=Math.max(0,Math.floor((now-Date.parse(w.since))/1e3));if(!isFinite(s))return"—";if(s>=3600)return`${Math.floor(s/3600)} h`;return`${Math.floor(s/60)}:${String(s%60).padStart(2,"0")}`;
}
function waitTitle(w){
 if(w.reservation){const day=w.at_day&&w.at_day!=="Hoy"?`${w.at_day.toLowerCase()} `:"";return`#${w.id} · Reserva ${day}${w.at_clock||""}`.trim()}
 return[`#${w.id}`,w.rider,w.tier_label].filter(Boolean).join(" · ");
}
function waitSub(w,now){
 if(w.reservation){const left=Date.parse(w.at)-now;return[w.tier_label,w.rider,isFinite(left)?(left>0?`sale en ${hm(left)}`:`debía salir ${ago(w.at,now)}`):null].filter(Boolean).join(" · ")}
 const n=w.near;if(!n)return"Buscando conductor";
 if(!n.count)return"Buscando · nadie libre cerca";
 return`Buscando · ${n.count} ${n.count===1?"conductor":"conductores"} cerca${n.eta_min!=null?` · ${n.eta_min} min`:""}`;
}

// The arrows move with the shared engine (fleet_live_motion). Without it
// (its file did not load) an arrow is put on each reading — never a
// straight slide that lags a reading and cuts the blocks (owner 2026-12-14).
function glideTo(m,to,heading){
 const from=m.pos,far=metersBetween(from,to);
 if(heading!=null&&isFinite(heading))m.heading=heading;else if(far>8)m.heading=bearing(from,to);
 const svg=m.marker.getElement().querySelector("svg");if(svg)svg.style.transform=`rotate(${m.heading||0}deg)`;
 m.pos=to;m.marker.setLngLat([to.lng,to.lat]);
}
// A disc in the driver's colour with a white arrow (the whole svg turns; the disc is round).
const ARROW_SVG='<svg viewBox="-14 -14 28 28" aria-hidden="true"><circle r="13" fill="#05060a" opacity=".55"/><circle class="fm-disc" r="11" stroke="#0b0b0f" stroke-width="1.5"/><path d="M0 -6.8 L5.1 5.3 L0 2.6 L-5.1 5.3Z" fill="#fff" stroke="#fff" stroke-width=".8" stroke-linejoin="round"/></svg>';
function arrowEl(){const d=document.createElement("div");d.className="fm-drv";d.innerHTML=`<span class="fm-halo"></span>${ARROW_SVG}<span class="fm-pill"></span><div class="fm-peek"></div>`;return d}
function waitEl(){const d=document.createElement("div");d.className="fm-wait";d.innerHTML='<span class="fm-bub"></span><span class="fm-stem"></span><span class="fm-pfoot"></span>';return d}
function endEl(white,bold,rest){const d=document.createElement("div");d.className=white?"fm-end w":"fm-end";const l=document.createElement("span");l.className="fm-lbl";l.append(bold);if(rest){const s=document.createElement("small");s.textContent=` · ${rest}`;l.append(s)}d.append(l);return d}
// DOM avatar for the markers (text nodes and src properties only, never HTML).
function avatarNode(src,name,size){const a=document.createElement("span");a.className="fm-av";a.style.width=a.style.height=`${size}px`;a.style.fontSize=`${Math.round(size*.36)}px`;
 if(src){const i=document.createElement("img");i.alt="";i.decoding="async";i.onerror=()=>{warn("photo not loaded",src);i.remove();a.textContent=initials(name)};i.src=src;a.append(i)}else a.textContent=initials(name);return a}

// ── Data ───────────────────────────────────────────────────────────────────
const memo={data:null};
function useFleet(focusRef){
 const[data,setData]=React.useState(memo.data),[err,setErr]=React.useState(null);
 const skew=React.useRef(0),kick=React.useRef(()=>{});
 React.useEffect(()=>{let off=false,timer=0,busy=false,again=false;
  // One chain of polls: a call while one is in flight only asks for another right after it.
  const tick=async()=>{if(off)return;clearTimeout(timer);timer=0;if(busy){again=true;return}
   if(document.visibilityState==="visible"){busy=true;
    try{const f=focusRef.current;const d=await apiGet("/admin/fleet/map",{query:f!=null?{focus:f}:undefined,retry:{maxAttempts:1}});if(off)return;if(d&&Array.isArray(d.drivers)){const srv=Date.parse(d.now);if(isFinite(srv))skew.current=srv-Date.now();memo.data=d;setData(d);setErr(null)}}
    catch(e){if(!off){setErr(errText(e));warn("poll failed",e)}}finally{busy=false}}
   if(off)return;if(again){again=false;timer=setTimeout(tick,0);return}
   timer=setTimeout(tick,POLL_MS)};
  kick.current=()=>{if(!off)tick()};
  tick();
  const vis=()=>{if(document.visibilityState==="visible")tick()};
  document.addEventListener("visibilitychange",vis);
  return()=>{off=true;clearTimeout(timer);kick.current=()=>{};document.removeEventListener("visibilitychange",vis)}},[]);// eslint-disable-line
 return{data,err,skew,refresh:()=>kick.current()};
}
function useTick(ms){const[,s]=React.useState(0);React.useEffect(()=>{const i=setInterval(()=>s(x=>x+1),ms);return()=>clearInterval(i)},[ms])}

// ── Map ────────────────────────────────────────────────────────────────────
const FleetMap=React.memo(function FleetMap({area,drivers,states,waiting,heat,layers,selected,flash,onSelect,onWaiting,onPeek,onView,onLeg,liveRef,apiRef,skewRef}){
 const token=getMapboxToken();
 const box=React.useRef(null),mapRef=React.useRef(null),mk=React.useRef({drv:new Map(),wait:new Map()}),framed=React.useRef(""),route=React.useRef({key:"",at:0,from:null,next:""});
 const handlers=React.useRef({onSelect,onWaiting,onPeek,onView,onLeg});handlers.current={onSelect,onWaiting,onPeek,onView,onLeg};
 const info=React.useRef(new Map());
 const[ready,setReady]=React.useState(false);
 // The shared engine (fleet_live_motion) and the lines it rides.
 const motionRef=React.useRef(null),navRef=React.useRef(null),paintRef=React.useRef(()=>{}),syncRef=React.useRef(()=>{}),legRef=React.useRef(()=>{});
 const onLine=React.useRef(new Map()),selLine=React.useRef(null),trim=React.useRef(null);
 const[motion,setMotion]=React.useState(null),[navTick,setNavTick]=React.useState(0);
 const posOf=m=>{const e=motionRef.current;return(e&&e.pos(m.id))||m.pos};

 // The list on the left and the card on the right cover the map: frames and
 // follows keep what matters in the part you can see.
 const paddingFor=card=>{const node=box.current;const w=node?node.clientWidth:1200;if(w<=760)return{top:130,bottom:Math.round((node?node.clientHeight:700)*0.45),left:30,right:30};return{top:140,bottom:80,left:470,right:card&&w>1180?440:80}};

 React.useEffect(()=>{const node=box.current;if(!node||!token)return;mapboxgl.accessToken=token;
  const a=AREAS[area]||null;let map;
  try{map=new mapboxgl.Map({container:node,style:navyStyle,center:a?a.center:ALL_VIEW.center,zoom:a?a.zoom:ALL_VIEW.zoom,maxPitch:0,dragRotate:false,pitchWithRotate:false,touchPitch:false,attributionControl:true,logoPosition:"bottom-right"})}
  catch(e){warn("map not created",e);return}
  mapRef.current=map;
  map.on("error",e=>warn("map error",e&&e.error||e));
  map.on("click",e=>{const t=e&&e.originalEvent&&e.originalEvent.target;if(t&&t.closest&&t.closest(".fm-drv,.fm-wait,.fm-end"))return;handlers.current.onSelect(null)});
  map.on("moveend",()=>{const c=map.getCenter();handlers.current.onView({lat:c.lat,lng:c.lng})});
  map.on("load",()=>{if(mapRef.current!==map)return;map.resize();
   try{applyNavyGold(map);refineRoads(map);hideTraffic(map)}catch(e){warn("map theme",e)}
   const all=(map.getStyle()||{}).layers||[];let lastRoad=-1;all.forEach((l,i)=>{if(l.type==="line"&&/^(road|bridge|tunnel)/.test(l.id))lastRoad=i});const labels=all.find((l,i)=>i>lastRoad&&l.type==="symbol");const before=labels?labels.id:undefined;
   try{
    map.addSource("fm-zones",{type:"geojson",data:EMPTY});
    map.addLayer({id:"fm-zones-fill",type:"fill",source:"fm-zones",paint:{"fill-color":GOLD,"fill-opacity":0.035}},before);
    map.addLayer({id:"fm-zones-line",type:"line",source:"fm-zones",paint:{"line-color":GOLD,"line-opacity":0.4,"line-width":1.4,"line-dasharray":[3,3]}},before);
    // Demand: the ~400 m cells as gold squares, brighter where more people ask.
    map.addSource("fm-heat",{type:"geojson",data:EMPTY});
    map.addLayer({id:"fm-heat-fill",type:"fill",source:"fm-heat",paint:{"fill-color":"#FFD54A","fill-opacity":["interpolate",["linear"],["to-number",["get","k"],0],0,0.14,1,0.46]}},before);
    map.addLayer({id:"fm-heat-line",type:"line",source:"fm-heat",paint:{"line-color":"#FFE08A","line-width":1,"line-opacity":["interpolate",["linear"],["to-number",["get","k"],0],0,0.22,1,0.6]}},before);
    map.addSource("fm-next",{type:"geojson",data:EMPTY});
    map.addLayer({id:"fm-next-line",type:"line",source:"fm-next",layout:{"line-cap":"round","line-join":"round"},paint:{"line-width":3.2,"line-color":"#FFFFFF","line-opacity":0.9,"line-dasharray":[0,2.6]}},before);
    map.addSource("fm-leg",{type:"geojson",data:EMPTY});
    map.addLayer({id:"fm-leg-glow",type:"line",source:"fm-leg",layout:{"line-cap":"round","line-join":"round"},paint:{"line-width":14.5,"line-color":["to-color",["get","c"],BLUE],"line-opacity":0.28,"line-blur":6}},before);
    map.addLayer({id:"fm-leg-case",type:"line",source:"fm-leg",layout:{"line-cap":"round","line-join":"round"},paint:{"line-width":8.5,"line-color":"#06070a","line-opacity":0.85}},before);
    map.addLayer({id:"fm-leg-line",type:"line",source:"fm-leg",layout:{"line-cap":"round","line-join":"round"},paint:{"line-width":5.5,"line-color":["to-color",["get","c"],BLUE]}},before);
   }catch(e){warn("map layers",e)}
   apiGet("/admin/zones/sectors",{retry:{maxAttempts:1}}).then(z=>{if(mapRef.current===map&&z&&z.geojson&&map.getSource("fm-zones"))map.getSource("fm-zones").setData(z.geojson)}).catch(e=>warn("zones not read",e));
   setReady(true);const c=map.getCenter();handlers.current.onView({lat:c.lat,lng:c.lng})});
  const ro=typeof ResizeObserver==="undefined"?null:new ResizeObserver(()=>map.resize());ro?.observe(node);
  apiRef.current={
   zoomIn:()=>map.zoomIn(),zoomOut:()=>map.zoomOut(),
   frame:()=>{framed.current="";apiRef.current.refit&&apiRef.current.refit()},
   flyTo:(p,z,card)=>{if(okPt(p))map.easeTo({center:[p.lng,p.lat],zoom:Math.max(map.getZoom(),z||13),duration:700,padding:paddingFor(card!==false)})},
   fitTo:(pts,maxZoom)=>{const ok=pts.filter(okPt);if(!ok.length)return;const b=new mapboxgl.LngLatBounds([ok[0].lng,ok[0].lat],[ok[0].lng,ok[0].lat]);ok.forEach(p=>b.extend([p.lng,p.lat]));
    try{map.fitBounds(b,{padding:paddingFor(true),maxZoom:maxZoom||14.5,duration:700})}catch(e){warn("fit",e);map.easeTo({center:[ok[0].lng,ok[0].lat],duration:700})}},
  };
  return()=>{ro?.disconnect();for(const m of mk.current.drv.values()){clearTimeout(m.marker.getElement()._pt);m.marker.remove()}for(const m of mk.current.wait.values())m.marker.remove();mk.current={drv:new Map(),wait:new Map()};framed.current="";mapRef.current=null;setReady(false);map.remove()}},[token]);// eslint-disable-line

 // The engine: one animation loop for every arrow (live-motion-Cruise2026.js).
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;let eng=null,off=false,unlisten=null;
  liveMotionReady.then(lm=>{if(off||!lm||mapRef.current!==map)return;
   try{eng=lm.createLiveMotion(map,{onProgress:()=>paintRef.current(false)});
    for(const m of mk.current.drv.values()){eng.track(m.id,m.marker,m.marker.getElement().querySelector("svg"),m.pos.lat,m.pos.lng);if(m.heading!=null)eng.hintHeading(m.id,m.heading)}
    navRef.current=lm.navRoutes(apiGet);unlisten=navRef.current.listen(()=>{syncRef.current();setNavTick(x=>x+1)});
    motionRef.current=eng;setMotion(eng)}
   catch(e){console.warn("[LiveMotion] the Mapa puts its arrows on each reading:",e&&e.message||e);try{eng?.destroy()}catch{}eng=null;motionRef.current=null}});
  return()=>{off=true;unlisten?.();try{eng?.destroy()}catch{}motionRef.current=null;navRef.current=null;setMotion(null)}},[ready]);// eslint-disable-line

 // Layers on/off.
 React.useEffect(()=>{const map=mapRef.current,node=box.current;if(!node)return;
  node.classList.toggle("fm-hide-drivers",!layers.drivers);node.classList.toggle("fm-hide-trips",!layers.trips);
  if(!map||!ready)return;const vis=(id,on)=>{if(map.getLayer(id))map.setLayoutProperty(id,"visibility",on?"visible":"none")};
  vis("fm-heat-fill",layers.heat);vis("fm-heat-line",layers.heat);vis("fm-zones-fill",layers.zones);vis("fm-zones-line",layers.zones);
  for(const id of["fm-leg-glow","fm-leg-case","fm-leg-line","fm-next-line"])vis(id,layers.trips)},[ready,layers]);

 // Demand cells (never a rider's point, #67): a ~400 m square each.
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;
  const top=heat.reduce((a,c)=>Math.max(a,Number(c.w)||0),0)||1;
  const features=heat.filter(okPt).map(c=>{const dLat=CELL_HALF_M/111320,dLng=CELL_HALF_M/(111320*Math.cos(c.lat*Math.PI/180));
   return{type:"Feature",properties:{k:Math.min(1,(Number(c.w)||0)/top)},geometry:{type:"Polygon",coordinates:[[[c.lng-dLng,c.lat-dLat],[c.lng+dLng,c.lat-dLat],[c.lng+dLng,c.lat+dLat],[c.lng-dLng,c.lat+dLat],[c.lng-dLng,c.lat-dLat]]]}}});
  map.getSource("fm-heat")?.setData({type:"FeatureCollection",features})},[ready,heat]);

 // Live: each fix the moment the driver's app sends it.
 React.useEffect(()=>{if(!ready||typeof EventSource==="undefined")return;let es=null,retry=null,off=false;
  const connect=()=>{if(off||document.visibilityState!=="visible")return;es?.close();es=new EventSource("/admin/drivers/live");
   es.addEventListener("driver_location",ev=>{let d;try{d=JSON.parse(ev.data)}catch(e){warn("live fix not read",e);return}
    if(!d||d.is_online===false)return;const id=Number(d.id);const lat=Number(d.lat),lng=Number(d.lng);
    if(!isFinite(lat)||!isFinite(lng)||(lat===0&&lng===0))return;
    const speed=d.speed!=null&&isFinite(Number(d.speed))?Number(d.speed):null;
    liveRef.current.set(id,{at:Date.now(),lat,lng,speed});
    const m=mk.current.drv.get(id);if(!m)return;
    m.liveAt=Date.now();m.target={lat,lng};const eng=motionRef.current;
    if(eng)eng.fix(id,{lat,lng,speed,heading:d.heading!=null&&isFinite(Number(d.heading))?Number(d.heading):null,tsMs:d.captured_at?Date.parse(d.captured_at):null});
    else glideTo(m,m.target,speed!=null&&speed>1.5&&d.heading!=null?Number(d.heading):null)});
   es.onerror=()=>{warn("live stream dropped","reconnecting in 3 s");es?.close();es=null;if(!off){clearTimeout(retry);retry=setTimeout(connect,3000)}}};
  const vis=()=>{if(document.visibilityState==="visible"){if(!es)connect()}else{es?.close();es=null}};
  connect();document.addEventListener("visibilitychange",vis);
  return()=>{off=true;clearTimeout(retry);es?.close();document.removeEventListener("visibilitychange",vis)}},[ready]);// eslint-disable-line

 // The peek card of an arrow under the mouse: built when the mouse arrives,
 // from the latest poll; opens to the side with room.
 const fillPeek=(node,id)=>{const x=info.current.get(id);const pk=node.querySelector(".fm-peek");if(!x||!pk)return;const{d,s}=x;const now=Date.now()+(skewRef.current||0);
  const r=node.getBoundingClientRect(),host=box.current&&box.current.getBoundingClientRect();node.classList.toggle("flip",!!host&&r.left-host.left<300+370);
  pk.textContent="";const top=document.createElement("div");top.className="fm-pt";
  const ring=document.createElement("span");ring.className="fm-ring";ring.style.background=tone(s);ring.append(avatarNode(d.photo_url,d.full_name||d.name,36));top.append(ring);
  const txt=document.createElement("div");const b=document.createElement("b");b.textContent=d.name;txt.append(b);
  const what=document.createElement("small");const[st,sub]=rowRight(d,s,now);what.textContent=[s==="free"?`${st}${d.free_since?" "+ago(d.free_since,now):""}`:`${st}${sub?" · "+sub:""}`,d.tier_label].filter(Boolean).join(" · ");txt.append(what);
  const car=document.createElement("small");car.className="car";const v=d.vehicle;
  if(v){car.append(document.createTextNode([v.model||v.make,d.car_year].filter(Boolean).join(" ")));if(v.plate){const p=document.createElement("span");p.className="fm-plate";if(d.plate_state){const i=document.createElement("i");i.textContent=d.plate_state;p.append(i)}p.append(document.createTextNode(plateOf(v)));car.append(p)}}else car.textContent="Sin carro registrado";
  txt.append(car);top.append(txt);pk.append(top);
  const btn=document.createElement("button");btn.type="button";btn.className="fm-btn gold sm";
  btn.innerHTML=s==="free"?`<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${ICONS.send}</svg>`:"";
  btn.append(document.createTextNode(s==="free"?"Ofrecer viaje":"Ver conductor"));
  btn.addEventListener("click",e=>{e.stopPropagation();handlers.current.onPeek(s==="free"?"offer":"open",id)});pk.append(btn);
  pk.onclick=e=>e.stopPropagation()};

 // One arrow per driver, colored by what he is doing.
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;const keep=new Set();const eng=motionRef.current;
  for(const d of drivers){keep.add(d.id);const to={lat:d.lat,lng:d.lng};let m=mk.current.drv.get(d.id);const s=states.get(d.id)||"free";
   info.current.set(d.id,{d,s});
   if(!m){const node=arrowEl();const id=d.id;node.addEventListener("click",e=>{e.stopPropagation();clearTimeout(node._pt);node.classList.remove("peek");handlers.current.onSelect(id)});
    node.addEventListener("mouseenter",()=>{clearTimeout(node._pt);if(!node.classList.contains("sel")){fillPeek(node,id);node.classList.add("peek")}});
    node.addEventListener("mouseleave",()=>{clearTimeout(node._pt);node._pt=setTimeout(()=>node.classList.remove("peek"),450)});
    m={id:d.id,marker:new mapboxgl.Marker({element:node,anchor:"center"}).setLngLat([to.lng,to.lat]).addTo(map),pos:to,heading:d.heading,pill:""};mk.current.drv.set(d.id,m);
    if(eng){eng.track(d.id,m.marker,node.querySelector("svg"),to.lat,to.lng);if(m.heading!=null)eng.hintHeading(d.id,m.heading)}}
   else if(!(m.liveAt&&Date.now()-m.liveAt<LIVE_FRESH_MS)&&(!m.target||metersBetween(m.target,to)>0.5)){m.target=to;if(eng)eng.fix(d.id,{lat:to.lat,lng:to.lng,poll:true});else glideTo(m,to,null)}
   if(m.heading==null&&d.trip){const target=d.trip.kind==="ontrip"?d.trip.dropoff:d.trip.pickup;if(okPt(target)&&metersBetween(to,target)>30){m.heading=bearing(to,target);eng?.hintHeading(d.id,m.heading)}}
   const node=m.marker.getElement();node.dataset.s=s;const isSel=selected===d.id;node.classList.toggle("sel",isSel);
   node.setAttribute("aria-label",`${d.name} · ${(STATUS[s]||STATUS.free).label}`);
   const svg=node.querySelector("svg");if(svg&&!eng)svg.style.transform=`rotate(${m.heading||0}deg)`;
   // The selected one carries its callout: photo, name and how far he is.
   if(isSel){const t=d.trip;const tail=t&&t.eta_min!=null?(t.kind==="ontrip"?`· destino en ${t.eta_min} min`:t.kind==="pickup"?`· llega en ${t.eta_min} min`:""):t&&t.kind==="wait"?"· esperando":s==="free"?"· libre":s==="quiet"?"· sin señal":"";
    const sig=`${d.photo_url||""}|${d.name}|${tail}`;if(m.pill!==sig){m.pill=sig;const pill=node.querySelector(".fm-pill");pill.textContent="";pill.append(avatarNode(d.photo_url,d.full_name||d.name,24),document.createTextNode(d.name));if(tail){const sm=document.createElement("small");sm.textContent=tail;pill.append(sm)}}}
   else if(m.pill){m.pill="";node.querySelector(".fm-pill").textContent=""}}
  for(const[id,m]of mk.current.drv){if(!keep.has(id)){clearTimeout(m.marker.getElement()._pt);m.marker.remove();mk.current.drv.delete(id);info.current.delete(id);eng?.untrack(id)}}
  // The driver's own line: asked only when the poll's nav_at changes.
  navRef.current?.sync(drivers.filter(d=>d.trip).map(d=>[d.trip.id,d.trip.nav_at||null]));
  syncRef.current()},[ready,drivers,states,selected,motion]);

 // Rides with no driver: a red pin at the pickup with how long it waits.
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;const keep=new Set();
  for(const w of waiting){if(!okPt(w.pickup))continue;keep.add(w.id);let m=mk.current.wait.get(w.id);
   if(!m){const node=waitEl();const id=w.id;node.addEventListener("click",e=>{e.stopPropagation();handlers.current.onWaiting(id)});m={marker:new mapboxgl.Marker({element:node,anchor:"bottom",offset:[0,8.5]}).setLngLat([w.pickup.lng,w.pickup.lat]).addTo(map),w};mk.current.wait.set(w.id,m)}
   m.w=w;const node=m.marker.getElement();node.classList.toggle("res",!!w.reservation);node.title=`Abrir el viaje #${w.id}`}
  for(const[id,m]of mk.current.wait){if(!keep.has(id)){m.marker.remove();mk.current.wait.delete(id)}}},[ready,waiting]);
 React.useEffect(()=>{if(!ready)return;const tick=()=>{const now=Date.now()+(skewRef.current||0);for(const m of mk.current.wait.values()){const bub=m.marker.getElement().querySelector(".fm-bub");if(!bub)continue;const w=m.w;
   const text=w.reservation?`#${w.id} · Reserva `:`#${w.id} · Buscando `;const small=w.reservation?(Date.parse(w.at)>now?`en ${hm(Date.parse(w.at)-now)}`:"ya"):waitClock(w,now);
   if(bub.dataset.t!==text+small){bub.dataset.t=text+small;bub.textContent=text;const s=document.createElement("small");s.textContent=small;bub.append(s)}}};
  tick();const h=setInterval(tick,1000);return()=>clearInterval(h)},[ready,waiting]);// eslint-disable-line
 React.useEffect(()=>{if(flash==null)return;const m=mk.current.wait.get(flash.id);if(!m)return;const node=m.marker.getElement();node.classList.add("hl");const t=setTimeout(()=>node.classList.remove("hl"),2400);return()=>{clearTimeout(t);node.classList.remove("hl")}},[flash]);

 // The selected driver's way: where he goes now (by the streets, in his
 // color) and, before the rider is in, the ride after it (dotted).
 const sel=selected!=null?drivers.find(d=>d.id===selected)||null:null;
 const selTrip=sel&&sel.trip;
 const fc=coords=>({type:"FeatureCollection",features:[{type:"Feature",properties:{},geometry:{type:"LineString",coordinates:coords}}]});
 // guard-pin fleet_nav_line: the selected driver's way is the line his own
 // navigation shows (#127) when there is one — in his colour, erased behind
 // the car (at most every 250 ms, once he moved a pixel and a half) — else
 // the panel's own by the streets (rule 92). Every busy driver's arrow rides
 // his nav line; the selected one without it rides the panel's.
 const legOf=t=>t.kind==="ontrip"?"dropoff":t.kind==="pickup"||t.kind==="wait"?"pickup":null;
 const navKey=(t,n)=>`nav:${t.id}:${n.at}`;
 const motionNav=t=>{const nav=navRef.current;if(!nav||!t)return null;const n=nav.get(t.id);return n&&n.leg===legOf(t)?n:null};
 const drawnNav=(id,t)=>{if(!t||(t.kind!=="pickup"&&t.kind!=="ontrip"))return null;const n=motionNav(t);if(!n)return null;const eng=motionRef.current;
  if(eng&&onLine.current.get(id)===navKey(t,n)&&eng.lineOff(id)>NAV_OFF_M)return null;return n};
 syncRef.current=()=>{const eng=motionRef.current;if(!eng)return;const sl=selLine.current;
  for(const d of drivers){if(!eng.has(d.id))continue;const t=d.trip;let key=null,line=null;
   if(t){const n=motionNav(t);
    if(n){key=navKey(t,n);line=n.P}
    else if(sl&&sl.id===d.id&&sl.trip===`${t.id}:${t.kind}`){key=sl.key;line=sl.coords}}
   onLine.current.set(d.id,key);eng.setLine(d.id,key,line)}};
 paintRef.current=force=>{const map=mapRef.current;if(!map||!ready||!sel||!selTrip)return;const t=selTrip;
  const n=drawnNav(sel.id,t);if(!n||route.current.key!==navKey(t,n))return;
  const key=navKey(t,n),eng=motionRef.current,tr=trim.current,p=eng&&eng.pos(sel.id);
  const mpp=78271.517*Math.cos(map.getCenter().lat*Math.PI/180)/2**map.getZoom();
  if(!force&&tr&&tr.key===key&&p&&tr.p&&metersBetween(tr.p,p)<mpp*1.5)return;
  const rest=(eng&&eng.remaining(sel.id,key))||(tr&&tr.key===key?tr.coords:n.coords);trim.current={key,coords:rest,p};
  const f=fc(rest);f.features[0].properties.c=t.kind==="ontrip"?GREEN:BLUE;map.getSource("fm-leg")?.setData(f)};
 // Which line the card says it is, and what is left of it (for "1.3 mi").
 legRef.current=()=>{const eng=motionRef.current;if(!sel||!selTrip||(selTrip.kind!=="pickup"&&selTrip.kind!=="ontrip")){handlers.current.onLeg(null);return}
  const n=drawnNav(sel.id,selTrip);const sl=selLine.current;
  const kind=n?"nav":sl&&sl.id===sel.id&&sl.trip===`${selTrip.id}:${selTrip.kind}`?"panel":null;
  const key=n?navKey(selTrip,n):kind==="panel"?sl.key:null;
  const rest=eng&&key?eng.remaining(sel.id,key):null;
  handlers.current.onLeg(kind?{id:sel.id,trip:selTrip.id,kind,meters:rest?lineMeters(rest):null}:null)};
 React.useEffect(()=>{if(!ready||!sel)return;legRef.current();const h=setInterval(()=>legRef.current(),1000);return()=>clearInterval(h)},[ready,sel&&sel.id,selTrip&&selTrip.id,selTrip&&selTrip.kind]);// eslint-disable-line
 // Pickup and destination rings of the selected trip, with their names.
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready||!sel||!selTrip)return;const t=selTrip,ends=[];
  if(okPt(t.pickup)&&t.kind!=="ontrip")ends.push(new mapboxgl.Marker({element:endEl(false,"Recogida",t.from||null),anchor:"center"}).setLngLat([t.pickup.lng,t.pickup.lat]).addTo(map));
  if(okPt(t.dropoff)){const air=/^Aeropuerto\s+/i.test(t.to||"");ends.push(new mapboxgl.Marker({element:endEl(true,air?`✈ ${String(t.to).replace(/^Aeropuerto\s+/i,"")}`:"Destino",air?null:t.to||null),anchor:"center"}).setLngLat([t.dropoff.lng,t.dropoff.lat]).addTo(map))}
  return()=>ends.forEach(e=>e.remove())},[ready,sel&&sel.id,selTrip&&selTrip.id,selTrip&&selTrip.kind]);// eslint-disable-line
 // The lines: asked again only for another trip/leg, or every 30 s once he
 // moved 150 m (a poll never aborts one in flight).
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;
  const leg=map.getSource("fm-leg"),next=map.getSource("fm-next");
  if(!sel||!selTrip){leg?.setData(EMPTY);next?.setData(EMPTY);route.current={key:"",at:0,from:null,next:""};selLine.current=null;trim.current=null;syncRef.current();return}
  const t=selTrip;
  const target=t.kind==="ontrip"?t.dropoff:t.kind==="pickup"?t.pickup:null;
  const color=t.kind==="ontrip"?GREEN:BLUE;
  const m=mk.current.drv.get(sel.id);const from=m?posOf(m):{lat:sel.lat,lng:sel.lng};
  const nav=drawnNav(sel.id,t);
  const key=nav?navKey(t,nav):`${sel.id}:${t.id}:${t.kind}`;const r=route.current;
  const draw=coords=>{if(route.current.key!==key)return;const f=fc(coords);f.features[0].properties.c=color;map.getSource("fm-leg")?.setData(f);
   selLine.current={id:sel.id,trip:`${t.id}:${t.kind}`,key:`leg:${key}:${Date.now()}`,coords};syncRef.current();legRef.current()};
  if(r.key!==key){leg?.setData(EMPTY);trim.current=null}
  if(nav){if(r.key!==key)route.current={...r,key,at:Date.now(),from:null};paintRef.current(true)}
  else if(r.key!==key||!r.from||(Date.now()-r.at>ROUTE_REFRESH_MS&&metersBetween(r.from,from)>ROUTE_MOVE_M)){
   route.current={...r,key,at:Date.now(),from};
   if(target&&okPt(target)&&token)fetchStreetRoute(from,target,token).then(x=>draw(x.coords)).catch(e=>{warn(`route of trip #${t.id} not read`,e);if(route.current.key===key)route.current={...route.current,from:null}});
   else leg?.setData(EMPTY)}
  const nextKey=t.kind!=="ontrip"&&okPt(t.pickup)&&okPt(t.dropoff)?`${t.id}`:"";
  if(nextKey!==route.current.next){route.current.next=nextKey;next?.setData(EMPTY);
   if(nextKey&&token)fetchStreetRoute(t.pickup,t.dropoff,token).then(x=>{if(route.current.next===nextKey)map.getSource("fm-next")?.setData(fc(x.coords))}).catch(e=>warn(`next leg of trip #${t.id} not read`,e))}
 },[ready,sel&&sel.id,selTrip&&selTrip.id,selTrip&&selTrip.kind,sel&&sel.lat,sel&&sel.lng,navTick]);// eslint-disable-line

 // Frame the state once per state (and on "encuadrar"); a poll never moves
 // a map the operator moved.
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;
  const refit=()=>{const pts=[];drivers.forEach(d=>pts.push([d.lng,d.lat]));waiting.forEach(w=>{if(okPt(w.pickup))pts.push([w.pickup.lng,w.pickup.lat])});
   const a=AREAS[area];
   if(!pts.length){map.jumpTo(a?{center:a.center,zoom:a.zoom}:ALL_VIEW);return}
   const b=new mapboxgl.LngLatBounds(pts[0],pts[0]);pts.forEach(p=>b.extend(p));
   try{map.fitBounds(b,{padding:paddingFor(false),maxZoom:13,duration:framed.current?600:0})}catch(e){warn("frame",e);map.jumpTo(a?{center:a.center,zoom:a.zoom}:ALL_VIEW)}};
  if(apiRef.current)apiRef.current.refit=refit;
  if(framed.current===area)return;framed.current=area;refit()},[ready,area,drivers,waiting]);// eslint-disable-line

 return el("div",{className:"fm-canvas"},
  el("div",{ref:box,className:"fm-canvas"}),
  token?null:el("div",{className:"fm-nomap"},"El mapa no está disponible ahora."));
});

// ── Pieces ─────────────────────────────────────────────────────────────────
function Avatar({src,name,size,ring}){const[bad,setBad]=React.useState(false);React.useEffect(()=>setBad(false),[src]);
 const inner=el("span",{className:"fm-av",style:{width:size,height:size,fontSize:Math.round(size*.36)}},src&&!bad?el("img",{src,alt:"",decoding:"async",loading:"lazy",onError:()=>{warn("photo not loaded",src);setBad(true)}}):initials(name));
 return ring?el("span",{className:"fm-ring",style:{background:ring,width:size+6,height:size+6}},inner):inner;
}
function Plate({d}){const v=d.vehicle;if(!v||!v.plate)return null;return el("span",{className:"fm-plate"},d.plate_state?el("i",null,d.plate_state):null,plateOf(v))}
function CarImg({tier}){const[bad,setBad]=React.useState(false);React.useEffect(()=>setBad(false),[tier]);
 return el("span",{className:"fm-carimg"},tier&&!bad?el("img",{src:TIER_IMG(tier),alt:"",decoding:"async",onError:()=>{warn("category picture not loaded",tier);setBad(true)}}):el(Icon,{n:"car"}))}

function Tiles({counts,filter,setFilter}){
 return el("div",{className:"fm-tiles"},["free","pickup","ontrip","quiet"].map(k=>{const on=filter===k,c=STATUS[k].color;
  return el("button",{type:"button",key:k,className:"fm-tile","aria-pressed":on,title:on?"Ver a todos":`Ver solo: ${STATUS[k].tile}`,style:on?{borderColor:c+"80",background:c+"1a"}:undefined,onClick:()=>setFilter(on?null:k)},
   el("b",{style:{color:k==="quiet"?"#b9b9c4":STATUS[k].text}},String(counts[k]||0)),el("small",null,el("i",{style:{background:c}}),STATUS[k].tile))}));
}

function WaitPin({w,skew}){const[,s]=React.useState(0);React.useEffect(()=>{const i=setInterval(()=>s(x=>x+1),1000);return()=>clearInterval(i)},[]);
 return el("span",{className:"fm-pin"},waitClock(w,Date.now()+(skew.current||0)))}
function WaitRow({w,now,skew,onFly,onAct}){
 return el("div",{className:w.reservation?"fm-w res":"fm-w",role:"button",tabIndex:0,title:"Ver en el mapa",onClick:()=>onFly(w),onKeyDown:e=>{if(e.key==="Enter")onFly(w)}},
  el(WaitPin,{w,skew}),
  el("div",{style:{minWidth:0,flex:1}},el("div",{className:"fm-t",title:w.reservation&&w.at_zone?`Hora del lugar de recogida (${w.at_zone})`:undefined},waitTitle(w)),el("div",{className:"fm-s"},waitSub(w,now))),
  w.reservation?el("button",{type:"button",className:"fm-btn sm",onClick:e=>{e.stopPropagation();onAct("notify",w)}},"Avisar")
   :el("button",{type:"button",className:"fm-btn gold sm",onClick:e=>{e.stopPropagation();onAct("offerTrip",w)}},"Ofrecer"));
}
function Row({d,s,now,sel,onPick}){
 const[a,b]=rowRight(d,s,now);
 return el("button",{type:"button",className:`fm-d${sel?" sel":""}${s==="quiet"?" quiet":""}`,onClick:()=>onPick(d.id)},
  el(Avatar,{src:d.photo_url,name:d.full_name||d.name,size:34,ring:tone(s)}),
  el("div",{className:"fm-mid"},el("b",null,d.name),el("small",null,carShort(d))),
  el("div",{className:"fm-rt"},el("b",{style:{color:textTone(s)}},a),b?el("small",null,b):null));
}

function Footer({cur,data}){
 const p=data&&data.pidiendo;const building=p?(cur==="all"?p.total:(p.by_market||{})[cur]||0):null;
 const top=data&&data.heat_top?data.heat_top[cur]||null:null;
 return el("div",{className:"fm-foot"},
  el("span",null,"Pidiendo ahora ",el("b",null,building!=null?String(building):"—")),
  top?el("span",null,"Más demanda: ",el("b",null,top)):el("span",{className:"fm-muted"},"Sin demanda ahora"));
}

function Banner({d,s,now,leg,live}){
 const t=d.trip;const lv=live.get(d.id);
 const mps=lv&&lv.speed!=null&&now-lv.at<LIVE_FRESH_MS?lv.speed:d.speed_mps;
 const mph=mps!=null&&isFinite(mps)?`${Math.max(0,Math.round(mps*2.23694))} mph`:null;
 const dist=leg&&leg.id===d.id&&t&&leg.trip===t.id?mi(leg.meters):null;
 let c=tone(s),big,small;
 if(s==="quiet"){c=GRAY;big=STATUS.quiet.label;small=`Su app no reporta ${ago(d.last_seen,now)||""}`.trim()}
 else if(t&&t.kind==="pickup"){big=t.eta_min!=null?`Llega en ${t.eta_min} min`:"Yendo a recoger";small=["Yendo a recoger",dist,mph].filter(Boolean).join(" · ")}
 else if(t&&t.kind==="wait"){big=`Esperando a ${t.rider||"su pasajero"}`;small=t.since?`Llegó ${ago(t.since,now)}`:"En la recogida"}
 else if(t){big=t.eta_min!=null?`Llega en ${t.eta_min} min`:"En viaje";small=[`Llevando a ${t.rider||"su pasajero"}`,dist,mph].filter(Boolean).join(" · ")}
 else{big=STATUS.free.label;small=[d.free_since?`Sin viaje · ${ago(d.free_since,now)}`:"Sin viaje",mph].filter(Boolean).join(" · ")}
 const light=c===BLUE?"#9fc0ff":c===GREEN?"#8BEBB4":c===GOLD?"#F3DC8A":"#b9b9c4";
 return el(React.Fragment,null,
  el("div",{className:"fm-banner",style:{background:`linear-gradient(90deg,${c}33,${c}11)`,border:`1px solid ${c}55`}},
   el("div",{style:{flex:1,minWidth:0}},el("div",{className:"fm-big"},big),el("small",{style:{color:light}},small)),
   t?el("span",{className:"fm-tag",style:{color:light,background:c+"33"}},`#${t.id}`):null),
  s==="quiet"?el("div",{className:"fm-warn"},"Puede tener el teléfono bloqueado o sin señal."):null);
}

function DriverCard({d,s,now,live,leg,onClose,onModal,navigate}){
 const t=d.trip;const lv=live.get(d.id);const v=d.vehicle;
 const seenAt=lv&&lv.at?new Date(lv.at).toISOString():d.last_seen;
 const lineKind=!t?"sin viaje":t.kind==="wait"?"en la recogida":leg&&leg.id===d.id&&leg.trip===t.id?(leg.kind==="nav"?"su navegación":"la sugerida"):"—";
 const pickAt=t?(t.kind==="pickup"&&t.eta_min!=null?clockAt(now+t.eta_min*6e4):t.kind!=="pickup"&&t.since?clockAt(Date.parse(t.since)):""):"";
 const dropAt=t&&t.kind==="ontrip"&&t.eta_min!=null?clockAt(now+t.eta_min*6e4):"";
 const acc=d.acceptance!=null?`${Math.round(d.acceptance*100)} %`:"—";
 return el("div",{className:"fm-g fm-card",role:"dialog","aria-label":`Conductor ${d.name}`},
  el("div",{className:"fm-rh"},el(Avatar,{src:d.photo_url,name:d.full_name||d.name,size:58,ring:tone(s)}),
   el("div",{style:{minWidth:0}},el("div",{className:"fm-n"},d.full_name||d.name),
    el("div",{className:"fm-m"},d.rating?el(Stars,{r:d.rating}):null,d.level?el("span",null,`${d.rating?"· ":""}Nivel ${d.level.label}`):null),
    el("div",{className:"fm-m",style:{marginTop:2}},d.online_since?`En línea desde ${ago(d.online_since,now)||"—"}`:"Desconectado")),
   el("button",{type:"button",className:"fm-x","aria-label":"Cerrar",onClick:onClose},el(Icon,{n:"x"}))),
  el(Banner,{d,s,now,leg,live}),
  el("div",{className:"fm-box fm-carrow"},el(CarImg,{tier:d.tier}),
   el("div",{style:{minWidth:0}},el("div",{style:{fontWeight:700,whiteSpace:"nowrap",overflow:"hidden",textOverflow:"ellipsis"}},v?[v.make,v.model,d.car_year].filter(Boolean).join(" "):"Sin carro registrado"),
    v?el("div",{className:"fm-muted",style:{fontSize:12.5,margin:"2px 0 5px"}},[cap(colorEs(v)),d.tier_label].filter(Boolean).join(" · ")||"—"):null,
    el(Plate,{d}))),
  t?el("div",{className:"fm-box"},
   el("div",{style:{display:"flex",gap:9,alignItems:"center"}},el(Avatar,{src:t.rider_photo,name:t.rider,size:30}),
    el("div",{style:{flex:1,minWidth:0,whiteSpace:"nowrap",overflow:"hidden",textOverflow:"ellipsis"}},el("b",{style:{fontSize:13.5}},t.rider||"Pasajero")," ",el("span",{className:"fm-muted",style:{fontSize:12}},"· pasajero",t.rider_rating?" · ":"",t.rider_rating?el(Stars,{r:t.rider_rating}):null)),
    t.fare!=null?el("span",{className:"fm-muted",style:{fontSize:12}},money(t.fare)):null),
   el("div",{className:"fm-rails"},el("i",{className:"fm-a"}),el("span",{title:t.pickup_address||undefined},t.from||t.pickup_address||"—"),el("small",null,pickAt),
    el("i",{className:"fm-vl"}),el("span",null),el("span",null),
    el("i",{className:"fm-b"}),el("span",{title:t.dropoff_address||undefined},t.to||t.dropoff_address||"—"),el("small",null,dropAt))):null,
  el("div",{className:"fm-g4"},
   el("div",null,"Última señal",el("b",null,ago(seenAt,now)||"—")),
   el("div",null,"La línea es",el("b",null,lineKind)),
   el("div",null,"Hoy",el("b",null,`${money(d.today?d.today.earned:0)} · ${d.today?d.today.trips:0} ${d.today&&d.today.trips===1?"viaje":"viajes"}`)),
   el("div",{title:"Ofertas aceptadas este mes"},"Aceptación",el("b",null,acc))),
  el("div",{className:"fm-a4"},
   el("button",{type:"button",onClick:()=>onModal("call",d)},el(Icon,{n:"phone"}),"Llamar"),
   el("button",{type:"button",onClick:()=>onModal("write",d)},el(Icon,{n:"msg"}),"Escribir"),
   el("button",{type:"button",onClick:()=>navigate(`/personas/driver/sql_${d.id}`)},el(Icon,{n:"user"}),"Ficha"),
   t?el("button",{type:"button",className:"g",onClick:()=>navigate(`/viajes/viaje/sql_${t.id}`)},el(Icon,{n:"trips"}),"Viaje"):el("button",{type:"button",className:"g",onClick:()=>onModal("offer",d)},el(Icon,{n:"send"}),"Ofrecer")));
}

// "Escribir": the open support chat if there is one, else a first message.
function WriteModal({d,onClose,navigate}){
 const[chat,setChat]=React.useState(undefined),[text,setText]=React.useState(""),[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 React.useEffect(()=>{let off=false;apiGet(`/admin/users/${d.id}/support-chat`,{retry:{maxAttempts:1}}).then(r=>{if(off)return;if(r&&r.chat_id){navigate(`/soporte/chat/${r.chat_id}`);onClose()}else setChat(null)}).catch(e=>{warn("support chat not read",e);if(!off)setChat(null)});return()=>{off=true}},[d.id]);// eslint-disable-line
 const send=async()=>{const message=text.trim();if(!message||busy)return;setBusy(true);setErr(null);
  let persona=null;try{const v=JSON.parse(localStorage.getItem("si-persona-last")||"null");if(v&&typeof v.kind==="string")persona={kind:v.kind,name:v.kind==="name"?v.name:null}}catch{}
  try{const r=await apiPost(`/admin/users/${d.id}/support-chat`,persona?{message,persona}:{message},{retry:{maxAttempts:1}});navigate(`/soporte/chat/${r.chat_id}`);onClose()}catch(e){setBusy(false);setErr(errText(e))}};
 const first=String(d.full_name||d.name||"").split(/\s+/)[0];
 return el(Modal,{title:`Escribirle a ${d.name}`,sub:"Le llega como un mensaje de Soporte en su app, con aviso.",onClose,width:480},
  chat===undefined?el("div",{className:"up-muted"},"Buscando su chat…"):
  el("textarea",{className:"up-text",autoFocus:true,value:text,maxLength:2000,placeholder:`Hola ${first}, `,onChange:e=>setText(e.target.value)}),
  err?el("div",{className:"up-err"},err):null,
  el("footer",null,el("button",{type:"button",className:"up-btn",onClick:onClose},"Cancelar"),el("button",{type:"button",className:"up-btn gold",disabled:chat===undefined||!text.trim()||busy,onClick:send},busy?"Enviando…":"Enviar")));
}

// "Ofrecer" on a ride searching for a driver: to the nearest one by road
// (the dispatch decides, mode nearest) or to a free driver the operator
// picks (mode driver) — the same POST /admin/trips/{id}/reassign as the
// trip page. Distances here are in a straight line and say so.
function TripOfferModal({w,drivers,states,onClose,toast,done,navigate}){
 const[pick,setPick]=React.useState("nearest"),[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 const ok=new Set(w.eligible||[]);
 const list=drivers.filter(d=>states.get(d.id)==="free"&&d.market===w.market).map(d=>({d,m:metersBetween(d,w.pickup),fits:!ok.size||ok.has(d.tier)}))
  .sort((a,b)=>(b.fits-a.fits)||a.m-b.m).slice(0,30);
 const chosen=pick==="nearest"?null:list.find(x=>x.d.id===pick)||null;
 const send=async()=>{if(busy)return;setBusy(true);setErr(null);
  try{const x=await apiPost(`/admin/trips/${w.id}/reassign`,chosen?{mode:"driver",driver_id:chosen.d.id}:{mode:"nearest"},{retry:{maxAttempts:1}});toast(x&&x.message||(chosen?`Viaje ofrecido a ${chosen.d.name}`:"Viaje ofrecido al más cercano"));done();onClose()}
  catch(e){setBusy(false);setErr(errText(e))}};
 return el(Modal,{title:`Ofrecer el viaje #${w.id}`,sub:"Le llega como una oferta normal y queda asignado cuando la acepta. Si no la toma, sigue la cascada.",onClose,width:520},
  el("div",{className:"up-pick"},
   el("button",{type:"button",className:pick==="nearest"?"on":"",onClick:()=>setPick("nearest")},el("b",null,"Al más cercano"),el("span",{className:"up-muted"},"El que llega antes por la calle, con tráfico.")),
   list.map(({d,m,fits})=>el("button",{type:"button",key:d.id,className:pick===d.id?"on":"",onClick:()=>setPick(d.id)},
    el("b",null,d.name),el("span",{className:"up-muted"},[d.tier_label||"Sin carro",`${(m/1609.344).toFixed(1)} mi en línea recta`,fits?null:"otra categoría"].filter(Boolean).join(" · "))))),
  list.length?null:el("div",{className:"up-muted",style:{marginTop:8}},"Nadie libre en este estado ahora."),
  err?el("div",{className:"up-err"},err):null,
  el("footer",null,el("button",{type:"button",className:"up-btn",onClick:()=>{onClose();navigate(`/viajes/viaje/sql_${w.id}`)}},"Abrir viaje"),el("button",{type:"button",className:"up-btn",onClick:onClose},"Cancelar"),el("button",{type:"button",className:"up-btn gold",disabled:busy,onClick:send},busy?"Ofreciendo…":chosen?`Ofrecer a ${chosen.d.name}`:"Ofrecer al más cercano")));
}
// "Avisar" on a reservation nobody holds: the push to the drivers near its
// pickup (#88, the reservations page's same call).
function NotifyModal({w,onClose,toast,done}){
 const[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 const go=async()=>{if(busy)return;setBusy(true);setErr(null);try{const x=await apiPost(`/admin/trips/${w.id}/reassign`,{mode:"nearest"},{retry:{maxAttempts:1}});toast(x&&x.message||"Listo: les avisamos a los conductores de la zona.");done();onClose()}catch(e){setBusy(false);setErr(errText(e))}};
 return el(Modal,{title:`Avisar de la reserva #${w.id}`,sub:"Les llega un aviso a los conductores cercanos de su categoría y la toma el primero que la acepte.",onClose,width:460},
  err?el("div",{className:"up-err"},err):null,
  el("footer",null,el("button",{type:"button",className:"up-btn",onClick:onClose},"Volver"),el("button",{type:"button",className:"up-btn gold",disabled:busy,onClick:go},busy?"Avisando…":"Avisar")));
}

// ── Screen ─────────────────────────────────────────────────────────────────
function FleetMapScreen(){
 ensureCss();ensureProfileCss();
 const navigate=useNavigate();
 const focusRef=React.useRef(null);
 const{data,err,skew,refresh}=useFleet(focusRef);
 useTick(5000);
 const prefs=React.useRef(readPrefs());
 const[area,setAreaState]=React.useState(null);
 const[layers,setLayersState]=React.useState(()=>Object.assign({drivers:true,trips:true,heat:true,zones:false},prefs.current.layers||{}));
 const[filter,setFilter]=React.useState(null),[selected,setSelected]=React.useState(null),[q,setQ]=React.useState("");
 const[sort,setSortState]=React.useState(()=>SORTS[prefs.current.sort]?prefs.current.sort:"near");
 const[menu,setMenu]=React.useState(null),[view,setView]=React.useState(null),[leg,setLeg]=React.useState(null),[flash,setFlash]=React.useState(null);
 const[modal,setModal]=React.useState(null),[toastMsg,setToastMsg]=React.useState(null),[sheetOpen,setSheetOpen]=React.useState(false);
 const liveRef=React.useRef(new Map()),apiRef=React.useRef(null),toastT=React.useRef(null),searchRef=React.useRef(null);
 // A menu closes with a click anywhere else.
 React.useEffect(()=>{if(!menu)return;const h=e=>{const t=e.target;if(t&&t.closest&&t.closest("[data-fm-menu]"))return;setMenu(null)};document.addEventListener("mousedown",h);return()=>document.removeEventListener("mousedown",h)},[menu]);
 const toast=React.useCallback(m=>{setToastMsg(m);clearTimeout(toastT.current);toastT.current=setTimeout(()=>setToastMsg(null),4500)},[]);
 React.useEffect(()=>()=>clearTimeout(toastT.current),[]);
 focusRef.current=selected;

 // The whole work area, edge to edge (as Soporte).
 const wrapRef=React.useRef(null);const[height,setHeight]=React.useState(null);
 React.useLayoutEffect(()=>{const root=document.documentElement;root.classList.add("fm-full");const fit=()=>{const w=wrapRef.current;if(!w)return;const top=w.getBoundingClientRect().top;setHeight(Math.max(520,Math.round(window.innerHeight-Math.max(0,top))))};fit();window.addEventListener("resize",fit);return()=>{window.removeEventListener("resize",fit);root.classList.remove("fm-full")}},[]);
 // "/" jumps to the search, Esc leaves it.
 React.useEffect(()=>{const k=e=>{if(e.key==="Escape"){setMenu(null);return}if(e.key!=="/"||e.ctrlKey||e.metaKey||e.altKey)return;const t=e.target;if(t&&(t.isContentEditable||/^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName)))return;e.preventDefault();searchRef.current&&searchRef.current.focus()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[]);

 const now=Date.now()+(skew.current||0);
 const all=data?data.drivers:[];
 const byMarket=React.useMemo(()=>{const c={all:all.length,AL:0,FL:0};all.forEach(d=>{if(d.market==="AL"||d.market==="FL")c[d.market]++});return c},[all]);

 // Opens where the drivers are: the state with the most online.
 React.useEffect(()=>{if(area||!data)return;const c={AL:0,FL:0};data.drivers.forEach(d=>{if(c[d.market]!=null)c[d.market]++});
  setAreaState(c.AL===0&&c.FL===0?(prefs.current.area||"FL"):c.FL>=c.AL?"FL":"AL")},[data,area]);
 const setArea=a=>{setAreaState(a);setSelected(null);prefs.current={...prefs.current,area:a};writePrefs(prefs.current)};
 const setLayer=k=>{const next={...layers,[k]:!layers[k]};setLayersState(next);prefs.current={...prefs.current,layers:next};writePrefs(prefs.current)};
 const setSort=k=>{setSortState(k);setMenu(null);prefs.current={...prefs.current,sort:k};writePrefs(prefs.current)};
 const cur=area||"FL";

 const inArea=x=>cur==="all"||x.market===cur;
 const drivers=React.useMemo(()=>all.filter(inArea),[all,cur]);// eslint-disable-line
 const waiting=React.useMemo(()=>(data?data.waiting:[]).filter(inArea).slice().sort((a,b)=>(a.reservation-b.reservation)||String(a.reservation?a.at:a.since).localeCompare(String(b.reservation?b.at:b.since))),[data,cur]);// eslint-disable-line
 const heat=React.useMemo(()=>(data?data.heat||[]:[]).filter(c=>cur==="all"||c.market===cur),[data,cur]);
 const states=new Map(drivers.map(d=>[d.id,stateOf(d,liveRef.current,Date.now())]));
 const statesKey=drivers.map(d=>`${d.id}:${states.get(d.id)}`).join(",");
 const stableStates=React.useMemo(()=>states,[statesKey]);// eslint-disable-line
 const counts={free:0,pickup:0,ontrip:0,quiet:0};drivers.forEach(d=>{counts[stableStates.get(d.id)]++});

 const needle=q.trim().toLowerCase().replace(/^#/,"");
 const where=d=>{const lv=liveRef.current.get(d.id);return lv&&Date.now()-lv.at<LIVE_FRESH_MS?lv:d};
 const listed=drivers.filter(d=>{if(filter&&stableStates.get(d.id)!==filter)return false;if(!needle)return true;
  const v=d.vehicle||{};return[d.name,d.full_name,v.plate,v.make,v.model,d.city,d.tier_label,d.trip&&String(d.trip.id)].filter(Boolean).some(x=>String(x).toLowerCase().includes(needle))})
  .map(d=>({d,s:stableStates.get(d.id),k:sort==="near"&&view?metersBetween(where(d),view):0}))
  .sort((a,b)=>sort==="name"?(a.d.name||"").localeCompare(b.d.name||""):
   (a.s==="quiet")-(b.s==="quiet")||(sort==="near"?a.k-b.k:ORDER.indexOf(a.s)-ORDER.indexOf(b.s))||(a.d.name||"").localeCompare(b.d.name||""))
  .map(x=>x.d);
 const waitListed=waiting.filter(w=>!needle||String(w.id).includes(needle)||String(w.rider||"").toLowerCase().includes(needle));

 const sel=selected!=null?all.find(d=>d.id===selected)||null:null;
 React.useEffect(()=>{if(selected!=null&&data&&!all.some(d=>d.id===selected))setSelected(null)},[data]);// eslint-disable-line
 // The card needs his level: ask once now if the poll does not know it yet.
 const asked=React.useRef(null);
 React.useEffect(()=>{if(sel&&!sel.level&&asked.current!==sel.id){asked.current=sel.id;refresh()}},[sel&&sel.id,sel&&!!sel.level]);// eslint-disable-line
 const pick=id=>{setSelected(id);setMenu(null);if(id==null)return;const d=all.find(x=>x.id===id);if(d){if(cur!=="all"&&d.market!==cur)setAreaState("all");setTimeout(()=>{const lv=liveRef.current.get(id);const at=lv&&Date.now()-lv.at<LIVE_FRESH_MS?lv:d;const api=apiRef.current;if(!api)return;
  // A busy driver: frame him and the rest of his trip (pickup, then destination), like the design.
  const t=d.trip,pts=t?(t.kind==="ontrip"?[at,t.dropoff]:[at,t.pickup,t.dropoff]).filter(okPt):[];if(pts.length>1&&api.fitTo)api.fitTo(pts,14);else api.flyTo(at,13.5)},0)}};
 // "Ver en el mapa" from Conductores opens here focused on that driver (navigate state driverId, 2026-11-18).
 const focusNav=React.useRef((()=>{try{const u=window.history.state&&window.history.state.usr;const v=u&&u.driverId;return v!=null&&v!==""?Number(v):null}catch{return null}})());
 React.useEffect(()=>{const want=focusNav.current;if(want==null||!data)return;focusNav.current=null;if(all.some(d=>d.id===want)){pick(want);setSheetOpen(true)}else toast("Ese conductor no está en línea ahora.")},[data]);// eslint-disable-line
 const onWaiting=id=>navigate(`/viajes/viaje/sql_${id}`);
 const flyWaiting=w=>{if(okPt(w.pickup)&&apiRef.current)apiRef.current.flyTo(w.pickup,13.5,selected!=null);setFlash({id:w.id,at:Date.now()})};
 const onPeek=(what,id)=>{const d=all.find(x=>x.id===id);if(!d)return;if(what==="offer")setModal({k:"offer",d});else pick(id)};
 const onSearch=e=>{if(e.key==="Escape"){setQ("");e.currentTarget.blur();return}if(e.key!=="Enter")return;const t=q.trim().replace(/^#/,"");if(!t)return;
  if(/^\d+$/.test(t)){const n=Number(t);const d=all.find(x=>x.trip&&x.trip.id===n);if(d){pick(d.id);return}const w=(data?data.waiting:[]).find(x=>x.id===n);if(w){flyWaiting(w);return}navigate(`/viajes/viaje/sql_${n}`);return}
  if(listed.length===1)pick(listed[0].id)};

 const last=data&&data.last_online||{};
 const emptyText=()=>{if(!data)return el("div",{className:"fm-empty"},el("b",null,"Cargando el mapa…"));if(drivers.length)return null;const names=cur==="all"?"ningún estado":AREAS[cur].name;const l=cur==="all"?null:last[cur];
  return el("div",{className:"fm-empty"},el("b",null,`Nadie en línea en ${names}`),l?`El último fue ${l.name} ${ago(l.at,now)}.`:"Cuando un conductor se conecte aparece aquí.")};
 const noMatch=drivers.length&&!listed.length?el("div",{className:"fm-empty"},el("b",null,"Nadie coincide"),filter?"Quita el filtro de arriba para ver a todos.":"Prueba con otro nombre, placa o número de viaje."):null;
 const onAct=(k,w)=>setModal({k,w});
 const waitBlock=waitListed.length?el(React.Fragment,null,
  el("div",{className:"fm-sect"},el("span",null,`SIN CONDUCTOR · ${waitListed.length}`),el("em",null,"urgente")),
  waitListed.map(w=>el(WaitRow,{key:w.id,w,now,skew,onFly:flyWaiting,onAct}))):null;
 const rowsOf=list=>list.map(d=>el(Row,{key:d.id,d,s:stableStates.get(d.id),now,sel:d.id===selected,onPick:pick}));
 const driverBlock=el(React.Fragment,null,
  el("div",{className:"fm-sect",style:{marginTop:4}},el("span",null,"CONDUCTORES"),el("span",null,SORTS[sort])),
  emptyText()||noMatch||rowsOf(listed));
 const title=cur==="all"?`Todos · ${drivers.length} en línea`:`${AREAS[cur].name} · ${drivers.length} en línea`;
 const card=sel?el(DriverCard,{d:sel,s:stateOf(sel,liveRef.current,Date.now()),now,live:liveRef.current,leg,onClose:()=>setSelected(null),onModal:(k,d)=>setModal({k,d}),navigate}):null;
 const layerBtns=cls=>[["drivers","Conductores"],["trips","Viajes"],["heat","Demanda"],["zones","Zonas"]].map(([k,label])=>el("button",{type:"button",key:k,className:layers[k]?undefined:"off","aria-pressed":!!layers[k],onClick:()=>setLayer(k)},el("span",{className:"fm-cb"},layers[k]?el(Icon,{n:"check"}):null),label));

 return el("div",{ref:wrapRef,className:"fm-wrap"},
  el("div",{className:"fm-page",style:height?{height}:undefined},
   el(FleetMap,{area:cur,drivers,states:stableStates,waiting,heat,layers,selected,flash,onSelect:pick,onWaiting,onPeek,onView:setView,onLeg:x=>setLeg(p=>p&&x&&p.id===x.id&&p.trip===x.trip&&p.kind===x.kind&&Math.round((p.meters||0)/50)===Math.round((x.meters||0)/50)?p:x),liveRef,apiRef,skewRef:skew}),
   el("div",{className:"fm-vig"}),
   el("div",{className:"fm-g fm-top"},
    el("span",{className:"fm-live"},el("i",{className:err?"off":undefined}),"Mapa en vivo"),
    el("div",{className:"fm-seg",role:"group","aria-label":"Estado"},
     [["all","Todos","Todos"],["AL","Alabama","AL"],["FL","Florida","FL"]].map(([k,long,short])=>el("button",{type:"button",key:k,className:cur===k?"on":undefined,"aria-pressed":cur===k,onClick:()=>setArea(k)},el("span",{className:"fm-long"},long),el("span",{className:"fm-short"},short),el("em",null,String(byMarket[k]||0))))),
    el("label",{className:"fm-search"},el(Icon,{n:"search"}),el("input",{ref:searchRef,value:q,placeholder:"Buscar conductor, placa o viaje","aria-label":"Buscar conductor, placa o viaje",onChange:e=>{setQ(e.target.value);setSheetOpen(true)},onKeyDown:onSearch}),el("span",{className:"fm-kbd"},"/")),
    el("div",{className:"fm-lay"},layerBtns())),
   el("div",{className:"fm-g fm-left"},
    el("div",{className:"fm-lh"},el("div",{style:{minWidth:0}},el("b",null,title),el("small",null,el("i",{className:err?"off":undefined}),err?"sin conexión · reintentando":"se mueve en vivo por la calle")),
     el("button",{type:"button","data-fm-menu":"",className:menu==="sort"?"fm-ico on":"fm-ico","aria-label":"Ordenar la lista","aria-expanded":menu==="sort",title:"Ordenar la lista",onClick:()=>setMenu(m=>m==="sort"?null:"sort")},el(Icon,{n:"filter"})),
     menu==="sort"?el("div",{className:"fm-menu",role:"menu","data-fm-menu":""},el("span",null,"ORDENAR"),
      [["near","Más cerca primero","del centro del mapa"],["status","Por estado",""],["name","Por nombre",""]].map(([k,label,hint])=>el("button",{type:"button",key:k,role:"menuitemradio","aria-checked":sort===k,className:sort===k?"on":undefined,onClick:()=>setSort(k)},label,hint?el("small",{className:"fm-muted"},hint):null))):null),
    el(Tiles,{counts,filter,setFilter}),
    el("div",{className:"fm-scroll"},waitBlock,driverBlock),
    el(Footer,{cur,data})),
   card,
   el("div",{className:"fm-g fm-legend"},
    el("span",null,el("i",{style:{background:GOLD}}),"Libre"),el("span",null,el("i",{style:{background:BLUE}}),"Yendo a recoger"),el("span",null,el("i",{style:{background:GREEN}}),"En viaje"),el("span",null,el("i",{style:{background:GRAY}}),"Sin señal"),el("span",null,el("i",{style:{background:RED}}),"Sin conductor"),el("span",null,el("i",{className:"sq"}),"Demanda")),
   el("div",{className:"fm-g fm-zoom"},
    el("button",{type:"button","aria-label":"Acercar",title:"Acercar",onClick:()=>apiRef.current&&apiRef.current.zoomIn()},el(Icon,{n:"plus"})),
    el("button",{type:"button","aria-label":"Alejar",title:"Alejar",onClick:()=>apiRef.current&&apiRef.current.zoomOut()},el(Icon,{n:"minus"})),
    el("button",{type:"button","aria-label":"Encuadrar a todos",title:"Encuadrar a todos",onClick:()=>apiRef.current&&apiRef.current.frame()},el(Icon,{n:"target"})),
    el("button",{type:"button","data-fm-menu":"",className:menu==="layers"?"on":undefined,"aria-label":"Capas del mapa","aria-expanded":menu==="layers",title:"Capas del mapa",onClick:()=>setMenu(m=>m==="layers"?null:"layers")},el(Icon,{n:"layers"})),
    menu==="layers"?el("div",{className:"fm-laypop","data-fm-menu":""},layerBtns()):null),
   // Phone: the list and the card live in a sheet.
   el("div",{className:"fm-sheet"},
    el("button",{type:"button",className:"fm-grab","aria-label":sheetOpen?"Bajar la lista":"Subir la lista",onClick:()=>setSheetOpen(v=>!v)}),
    sel?card:el(React.Fragment,null,
     el(Tiles,{counts,filter,setFilter:f=>{setFilter(f);setSheetOpen(true)}}),
     sheetOpen?el(React.Fragment,null,waitBlock,driverBlock):el(React.Fragment,null,waitListed.slice(0,1).map(w=>el(WaitRow,{key:w.id,w,now,skew,onFly:flyWaiting,onAct})),rowsOf(listed.slice(0,2))),
     el(Footer,{cur,data}))),
   modal&&modal.k==="call"?el(CallModal,{name:modal.d.full_name||modal.d.name,phone:modal.d.phone,onClose:()=>setModal(null),toast}):null,
   modal&&modal.k==="offer"?el(OfferModal,{driverId:modal.d.id,name:modal.d.name,onClose:()=>setModal(null),toast}):null,
   modal&&modal.k==="write"?el(WriteModal,{d:modal.d,onClose:()=>setModal(null),navigate}):null,
   modal&&modal.k==="offerTrip"?el(TripOfferModal,{w:modal.w,drivers,states:stableStates,onClose:()=>setModal(null),toast,done:refresh,navigate}):null,
   modal&&modal.k==="notify"?el(NotifyModal,{w:modal.w,onClose:()=>setModal(null),toast,done:refresh}):null,
   toastMsg?el("div",{className:"fm-toast",role:"status"},toastMsg):null));
}

export{FleetMapScreen};
