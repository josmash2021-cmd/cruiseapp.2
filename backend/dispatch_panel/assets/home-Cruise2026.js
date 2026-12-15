/*! guard-pin panel_home_lyft: Inicio sereno (dueño 2026-12-15, diseño aprobado inicio_calm del rediseño del panel; antes estilo Lyft 2026-11-16, dibujo https://claude.ai/artifact/V1dhsXy7aw4BLVAPLTme67): grises y blanco; dorado solo en Nuevo viaje, Ofrecer y la hora actual; rojo solo lo urgente; colores de estado solo en las flechas - chunk escrito a mano, sin fuente React (CLAUDE.md #30). Lo monta la ruta /inicio de index-CuQT_62K.js; si este chunk no carga, falla, o GET /admin/home no contesta la primera vez, se ve el Inicio de antes. Todo sale de UNA llamada (GET /admin/home cada 10 s con la pestaña a la vista); las verificaciones, de la misma cola que la página Verificación. Nunca la posición de un pasajero (#67): "Pidiendo ahora" es un número y el calor son celdas de ~400 m. */
import{r as React,j as J,y as useNavigate}from"./vendor-react-DprhJQz-.js";
import{m as mapboxgl}from"./vendor-mapbox-ComAnvan.js";
import{N as navyStyle,a as applyNavyGold,r as refineRoads,h as hideTraffic}from"./mapNavyGold-CiIxy5Vj.js";
import{m as getMapboxToken}from"./mapboxToken-DDoCRQix.js";
import{W as apiGet,L as apiPost,aA as useVerificationQueue}from"./index-CuQT_62K.js";
import{fetchStreetRoute}from"./trip-route-map-Cruise2026.js";
/*! guard-pin home_live_motion: las flechas del Inicio sobre la calle y al día (dueño 2026-12-14, dibujo https://claude.ai/artifact/3yHLcHAqHwHpN2JNQfxamn): el motor compartido live-motion-Cruise2026.js las mueve POR la línea del conductor (la de su navegación, #127, pedida a /admin/trips/{id}/live solo cuando cambia nav_at; si no, la sugerida del panel; libre, la calle que el mapa dibuja) y dibuja lo que le falta de su ruta, borrado detrás del carro. Si el motor no carga, cada flecha se pone en cada lectura. */
let liveMotion=null;
const liveMotionReady=(function load(n){return import(n?`./live-motion-Cruise2026.js?retry=${n}`:"./live-motion-Cruise2026.js").then(m=>(liveMotion=m)).catch(e=>{console.warn("[LiveMotion] engine not loaded (try "+(n+1)+"):",e&&e.message||e);return n<2?new Promise(r=>setTimeout(r,(n+1)*5000)).then(()=>load(n+1)):null})})(0);
const NAV_OFF_M=250;

function el(type,props,...kids){
 const p=Object.assign({},props||{});const key=p.key;delete p.key;
 const c=kids.filter(k=>k!==undefined);
 if(c.length===1)p.children=c[0];else if(c.length>1)p.children=c;
 return c.length>1?J.jsxs(type,p,key):J.jsx(type,p,key);
}

const GOLD="#E8C547",BLUE="#3B82F6",GREEN="#34C759",GREY="#8E8E98",RED="#FF453A";
const POLL_MS=10000;
const EMPTY={type:"FeatureCollection",features:[]};
const AREAS={AL:{name:"Alabama",center:[-86.80,33.50],zoom:9.6},FL:{name:"Florida",center:[-80.20,26.10],zoom:9.4}};
const PREF_KEY="cruise-home-market";

const I={
 car:"M5 11l1.6-4.2A2 2 0 0 1 8.5 5.5h7a2 2 0 0 1 1.9 1.3L19 11M4 11h16v6H4zM7 17v2M17 17v2",
 radar:"M12 13a1 1 0 1 0 0-2 1 1 0 0 0 0 2zM8.5 8.5a5 5 0 0 0 0 7M15.5 8.5a5 5 0 0 1 0 7M5.6 5.6a9 9 0 0 0 0 12.8M18.4 5.6a9 9 0 0 1 0 12.8",
 cal:"M4 6h16v14H4zM4 10h16M8 3v4M16 3v4",
 chat:"M4 5h16v11H9l-5 4z",
 user:"M12 12a4 4 0 1 0 0-8 4 4 0 0 0 0 8zM4 21a8 8 0 0 1 16 0",
 wheel:"M12 3a9 9 0 1 0 0 18 9 9 0 0 0 0-18zM3.5 11h5l2 3h3l2-3h5M12 14v7",
 shield:"M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6zM8.5 12l2.5 2.5 4.5-5",
 wallet:"M3 7h18v12H3zM3 11h18M7 15h3",
 card:"M3 6h18v12H3zM3 10h18M7 15h4",
 check:"M5 12.5l4.5 4.5L19 7.5",
 search:"M11 18a7 7 0 1 0 0-14 7 7 0 0 0 0 14zM20 20l-4-4",
 plus:"M12 5v14M5 12h14",
 pulse:"M3 12h4l2.5-6 4 12 2.5-6H21",
 expand:"M14 4h6v6M10 20H4v-6M20 4l-6.5 6.5M4 20l6.5-6.5",
};

const CSS=`
.ch-page{display:flex;flex-direction:column;gap:14px;min-width:0;color:#F4F4F5;font-family:Inter,system-ui,sans-serif}
.ch-page *{box-sizing:border-box}
.ch-head{display:flex;flex-wrap:wrap;align-items:center;gap:12px;margin-bottom:2px}
.ch-titlebox{display:flex;flex-direction:column;gap:3px;flex:1 1 220px;min-width:0}
.ch-h1{margin:0;font-size:26px;font-weight:800;color:#fff;letter-spacing:-.02em}
.ch-when{display:flex;align-items:center;gap:8px;color:#9a9aa6;font-size:13px;flex-wrap:wrap}
.ch-live{display:inline-flex;align-items:center;gap:7px;color:#c9c9d2;font-weight:600}
.ch-live .ch-pulse{color:${GREEN}}
.ch-live.off,.ch-live.off .ch-pulse{color:#FF9F0A}
.ch-pulse{width:8px;height:8px;border-radius:50%;background:currentColor;position:relative;flex:none}
.ch-pulse::after{content:"";position:absolute;inset:-4px;border-radius:50%;border:2px solid currentColor;animation:chping 1.8s ease-out infinite}
@keyframes chping{0%{opacity:.8;transform:scale(.6)}100%{opacity:0;transform:scale(1.8)}}
@media (prefers-reduced-motion:reduce){.ch-pulse::after{animation:none}}
.ch-hr{display:flex;align-items:center;gap:10px;flex-wrap:wrap;margin-left:auto;min-width:0}
.ch-segs{display:inline-flex;background:#121218;border:1px solid #22222a;border-radius:12px;padding:3px;gap:2px;flex:none}
.ch-seg{border:0;background:transparent;padding:6px 12px;border-radius:9px;font:600 13px Inter,system-ui,sans-serif;color:#a3a3b0;cursor:pointer;white-space:nowrap}
.ch-seg em{font-style:normal;color:#6f6f7a;font-weight:600;margin-left:5px}
.ch-seg.on{background:#26262f;color:#fff;box-shadow:0 1px 0 #ffffff10 inset}
.ch-seg.on em{color:${GOLD}}
.ch-segs.sm{padding:2px;border-radius:10px}.ch-segs.sm .ch-seg{padding:3px 9px;font-size:12px;border-radius:8px}
.ch-searchbox{position:relative;flex:1 1 260px;width:300px;max-width:340px;min-width:0}
.ch-search{display:flex;align-items:center;gap:8px;height:38px;padding:0 10px 0 12px;border-radius:11px;background:#121218;border:1px solid #22222a;color:#6f6f7a}
.ch-search:focus-within{border-color:#ffffff40}
.ch-search input{flex:1;min-width:0;background:transparent;border:0;outline:0;color:#F4F4F5;font:500 13px Inter,system-ui,sans-serif}
.ch-search input::placeholder{color:#6f6f7a}
.ch-search kbd{font:600 11px Inter,system-ui,sans-serif;color:#8b8b96;border:1px solid #2a2a33;border-radius:6px;padding:1px 6px}
.ch-results{position:absolute;top:44px;left:0;right:0;background:#1d1d25;border:1px solid #ffffff1a;border-radius:14px;padding:6px;display:flex;flex-direction:column;z-index:30;box-shadow:0 14px 34px rgba(0,0,0,.5);max-height:360px;overflow-y:auto}
.ch-res{display:flex;flex-direction:column;gap:2px;text-align:left;border:0;background:transparent;color:#fff;padding:9px 12px;border-radius:10px;cursor:pointer;font:600 13.5px Inter,system-ui,sans-serif}
.ch-res:hover,.ch-res.on{background:rgba(255,255,255,.07)}
.ch-res span{font-size:12px;font-weight:500;color:rgba(255,255,255,.6)}
.ch-noresult{padding:10px 12px;font-size:13px;color:rgba(255,255,255,.6)}
.ch-btn{border-radius:11px;padding:9px 14px;font:700 13px Inter,system-ui,sans-serif;line-height:1.3;border:1px solid #2a2a33;background:#16161c;color:#e9e9ee;display:inline-flex;gap:7px;align-items:center;white-space:nowrap;cursor:pointer}
.ch-btn:hover{border-color:#3a3a45;background:#1c1c24}
.ch-btn[disabled]{opacity:.5;cursor:default}
.ch-btn.gold{background:${GOLD};color:#16130a;border-color:${GOLD}}
.ch-btn.gold:hover{background:#F0CF55}
.ch-btn.sm{padding:6px 10px;font-size:12px;border-radius:9px}
.ch-btn:focus-visible,.ch-seg:focus-visible,.ch-kpi:focus-visible,.ch-link:focus-visible,.ch-chip:focus-visible,.ch-trip:focus-visible,.ch-rv:focus-visible{outline:2px solid #ffffff66;outline-offset:2px}
.ch-kpis{display:grid;grid-template-columns:repeat(6,minmax(0,1fr));gap:12px}
@media (max-width:1280px){.ch-kpis{grid-template-columns:repeat(3,minmax(0,1fr))}}
@media (max-width:620px){.ch-kpis{grid-template-columns:repeat(2,minmax(0,1fr))}}
.ch-kpi{background:#15151c;border:1px solid #ffffff10;border-radius:16px;padding:13px 14px;display:flex;flex-direction:column;text-align:left;cursor:pointer;color:#F4F4F5;font-family:inherit;min-width:0;position:relative;overflow:hidden}
.ch-kpi:hover{border-color:#ffffff24}
.ch-kpi.red{border-color:#FF453A55;background:linear-gradient(180deg,#FF453A14,#15151c)}
.ch-kl{display:flex;gap:7px;align-items:center;font-size:12px;color:#a3a3b0;font-weight:600;line-height:1.25;min-width:0}
.ch-ic{width:22px;height:22px;border-radius:7px;display:grid;place-items:center;background:#ffffff0d;color:#a3a3b0;flex:none}
.ch-kv{font-size:28px;font-weight:800;margin-top:6px;line-height:1;color:#fff;font-variant-numeric:tabular-nums}
.ch-kv.money{font-size:24px}
.ch-ks{font-size:11.5px;line-height:1.35;color:#8b8b96;margin-top:5px;overflow:hidden;display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical}
.ch-bar{display:flex;height:5px;border-radius:3px;overflow:hidden;margin-top:8px;background:#ffffff0d}
.ch-bar i{display:block;height:100%}
.ch-g{display:grid;grid-template-columns:minmax(0,1fr) 380px;gap:14px}
.ch-g3{display:grid;grid-template-columns:minmax(0,1.25fr) minmax(0,1.05fr) minmax(0,.95fr);gap:14px}
@media (max-width:1180px){.ch-g{grid-template-columns:minmax(0,1fr)}.ch-g3{grid-template-columns:repeat(2,minmax(0,1fr))}.ch-g3>:last-child{grid-column:1/-1}}
@media (max-width:760px){.ch-g3{grid-template-columns:minmax(0,1fr)}}
.ch-card{background:#15151c;border:1px solid #ffffff10;border-radius:18px;overflow:hidden;display:flex;flex-direction:column;min-width:0}
.ch-ch{display:flex;align-items:center;gap:10px;padding:13px 16px 10px;min-width:0}
.ch-ch h2{margin:0;font-size:15px;font-weight:700;color:#fff;white-space:nowrap}
.ch-cnt{background:#ffffff14;color:#e8e8ee;font-weight:800;font-size:11.5px;border-radius:9px;padding:1px 7px}
.ch-csub{color:#8b8b96;font-size:12px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;min-width:0}
.ch-link{margin-left:auto;border:0;background:transparent;color:#c9c9d2;font:700 12.5px Inter,system-ui,sans-serif;cursor:pointer;white-space:nowrap;padding:0;flex:none}
.ch-link:hover{color:#fff}
.ch-mapwrap{position:relative;flex:1;min-height:430px;margin:0 10px 10px;border-radius:14px;overflow:hidden;background:#0E1424}
@media (max-width:700px){.ch-mapwrap{min-height:340px}}
.ch-map{position:absolute;inset:0}
.ch-map .ch-canvas{position:absolute;inset:0}
.ch-map .mapboxgl-ctrl-group{background:rgba(15,15,21,.85);box-shadow:none;border:1px solid #ffffff14}
.ch-map .mapboxgl-ctrl-group button+button{border-top:1px solid #ffffff14}
.ch-map .mapboxgl-ctrl-icon{filter:invert(1) brightness(.8)}
.ch-nomap{position:absolute;inset:0;display:grid;place-items:center;color:rgba(255,255,255,.6);font-size:13px;padding:16px;text-align:center}
.ch-ov{position:absolute;display:flex;gap:6px;z-index:2;flex-wrap:wrap;pointer-events:none}
.ch-ov>*{pointer-events:auto}
.ch-ov.tl{left:12px;top:12px;right:56px}
.ch-ov.bl{left:12px;bottom:34px;right:170px}
.ch-chip{display:inline-flex;align-items:center;gap:6px;font:600 11.5px Inter,system-ui,sans-serif;padding:5px 9px;border-radius:9px;background:rgba(15,15,21,.78);border:1px solid #ffffff14;color:#8b8b96;backdrop-filter:blur(10px);-webkit-backdrop-filter:blur(10px);white-space:nowrap}
button.ch-chip{cursor:pointer}
.ch-chip.on{color:#fff;border-color:#ffffff40}
.ch-chip.leg{color:#d4d4dc}
.ch-chip i{width:8px;height:8px;border-radius:50%;display:inline-block;flex:none}
.ch-mfull{position:absolute;right:12px;bottom:34px;z-index:2;display:inline-flex;align-items:center;gap:6px;font:700 12px Inter,system-ui,sans-serif;padding:7px 11px;border-radius:10px;background:rgba(15,15,21,.82);border:1px solid #ffffff14;color:#fff;cursor:pointer;backdrop-filter:blur(10px);-webkit-backdrop-filter:blur(10px)}
/* guard-pin home_marker_absolute: la raiz de un Marker de Mapbox va ABSOLUTA (como .mapboxgl-marker); con position:relative cada marcador quedaba en el flujo, corrido 30 px por cada uno anterior, y al hacer zoom los conductores se movian (dueño 2026-11-16) */
.ch-drv{width:30px;height:30px;display:grid;place-items:center;cursor:pointer;position:absolute;top:0;left:0}
.ch-drv svg{width:24px;height:24px;position:relative;transition:transform .6s ease;filter:drop-shadow(0 1px 3px rgba(0,0,0,.65))}
/* guard-pin home_stale_driver: colores de estado SOLO en las flechas (Inicio sereno, dueño 2026-12-15): dorado libre, azul a recoger, verde en viaje, gris sin señal (el gris ya no se confunde: En viaje es verde) */
.ch-drv circle{fill:${GOLD};stroke:#0b0b0f;stroke-width:1.5}
.ch-drv path{fill:#fff;stroke:#fff;stroke-width:.6;stroke-linejoin:round}
.ch-drv.pk circle{fill:${BLUE}}
.ch-drv.ot circle{fill:${GREEN}}
.ch-drv.stale circle{fill:${GREY}}
.ch-pill{position:absolute;bottom:32px;left:50%;transform:translateX(-50%);white-space:nowrap;background:rgba(20,20,26,.92);border:1px solid rgba(255,255,255,.14);border-radius:999px;padding:3px 9px;font:700 11.5px Inter,system-ui,sans-serif;color:#fff;pointer-events:none;display:none}
.ch-drv.busy:hover .ch-pill{display:block}
.ch-pin{position:absolute;top:0;left:0;display:flex;flex-direction:column;align-items:center;cursor:pointer}
.ch-pin b{background:${RED};color:#fff;font:800 11.5px Inter,system-ui,sans-serif;padding:4px 9px;border-radius:10px;white-space:nowrap;box-shadow:0 6px 18px rgba(255,69,58,.35)}
.ch-pin.out b{background:#1b0f10;color:#FF9A92;border:1.5px solid ${RED}}
.ch-pin i{width:2px;height:10px;background:${RED}}
.ch-pin s{width:7px;height:7px;border-radius:50%;background:${RED};box-shadow:0 0 0 3px rgba(255,69,58,.25)}
.ch-map.hide-drivers .ch-drv{display:none}
.ch-map.hide-trips .ch-pin{display:none}
.ch-att{padding:0 10px 10px;display:flex;flex-direction:column;gap:8px}
.ch-a{display:flex;gap:11px;padding:11px 12px;border-radius:14px;background:#1b1b23;border:1px solid #ffffff0d;min-width:0}
.ch-a.red{background:#FF453A12;border-color:#FF453A40}
.ch-a .ch-ic{width:34px;height:34px;border-radius:11px}
.ch-a.red .ch-ic{background:#FF453A26;color:#FF7B72}
.ch-ab{flex:1;min-width:0}
.ch-at{font-weight:700;font-size:13.5px;color:#fff;line-height:1.35}
.ch-as{font-size:12px;color:#a3a3b0;margin-top:2px;line-height:1.35}
.ch-acts{display:flex;gap:6px;margin-top:8px;flex-wrap:wrap}
.ch-tag{display:inline-block;font-size:10.5px;font-weight:800;padding:2px 7px;border-radius:7px;margin-right:6px;background:#ffffff0d;color:#c9c9d2;letter-spacing:.02em;vertical-align:1px;white-space:nowrap}
.ch-tag.red{background:${RED};color:#fff}
.ch-tag.soft{background:#FF453A22;color:#FF7B72}
.ch-empty{padding:26px 18px;display:flex;flex-direction:column;align-items:center;gap:8px;text-align:center;color:#8b8b96;font-size:12.5px}
.ch-empty b{color:#fff;font-size:14px}
.ch-av{border-radius:50%;overflow:hidden;flex:none;display:grid;place-items:center;background:#2a2a33;color:#d4d4dc;font-weight:700;box-shadow:0 0 0 2px #15151c}
.ch-av img{width:100%;height:100%;object-fit:cover;display:block}
.ch-trip,.ch-rv{display:flex;gap:10px;align-items:center;padding:10px 14px;border:0;border-top:1px solid #ffffff0a;background:transparent;color:inherit;font-family:inherit;text-align:left;cursor:pointer;width:100%;min-width:0}
.ch-rv{gap:11px;padding:9px 14px}
.ch-trip:hover,.ch-rv:hover{background:#ffffff05}
.ch-pair{position:relative;width:56px;height:34px;flex:none}
.ch-pair>:nth-child(2){position:absolute;left:22px;top:0}
.ch-tb{flex:1;min-width:0}
.ch-tn{font-weight:700;font-size:13px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#fff}
.ch-tc{font-size:11.5px;color:#9a9aa6;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;margin-top:1px}
.ch-prog{height:4px;border-radius:2px;background:#ffffff10;margin-top:6px;overflow:hidden}
.ch-prog i{display:block;height:100%;border-radius:2px;background:#c9c9d2;transition:width .8s ease}
.ch-tr{margin-left:auto;text-align:right;flex:none}
.ch-tr b{font-size:12.5px;color:#e8e8ee;display:block;white-space:nowrap}
.ch-tr small{display:block;font-size:11px;color:#8b8b96;white-space:nowrap}
.ch-tm{width:62px;flex:none}
.ch-tm b{font-size:14px;display:block;color:#fff;white-space:nowrap}
.ch-tm small{font-size:11px;color:#8b8b96;white-space:nowrap}
.ch-quiet{padding:18px 16px;color:#8b8b96;font-size:13px;border-top:1px solid #ffffff0a}
.ch-money{padding:4px 16px 14px}
.ch-hours{display:flex;align-items:flex-end;gap:4px;height:58px;margin:10px 0 4px}
.ch-hours i{flex:1;border-radius:3px 3px 0 0;background:#ffffff1f;min-height:3px}
.ch-hours i.now{background:${GOLD}}
.ch-hours i.later{background:#ffffff0a}
.ch-hx{display:flex;justify-content:space-between;font-size:10.5px;color:#7d7d88;margin-bottom:8px}
.ch-mrow{display:flex;justify-content:space-between;gap:10px;font-size:13px;padding:6px 0;border-bottom:1px solid #ffffff0a;color:#c9c9d2}
.ch-mrow b{color:#fff;font-variant-numeric:tabular-nums}
.ch-mrow:last-child{border:0}
.ch-skel{border-radius:18px;background:linear-gradient(90deg,#15151c,#1d1d25,#15151c);background-size:200% 100%;animation:chsk 1.2s infinite}
@keyframes chsk{to{background-position:-200% 0}}
.ch-modal-bg{position:fixed;inset:0;z-index:80;background:rgba(5,5,8,.62);display:grid;place-items:center;padding:20px}
.ch-modal{width:100%;max-width:500px;max-height:calc(100vh - 40px);overflow:auto;background:#16161c;border:1px solid #2a2a33;border-radius:18px;padding:18px 18px 16px;box-shadow:0 24px 60px #000a;color:#e9e9ee;font:14px/1.45 Inter,system-ui,sans-serif}
.ch-modal header{display:flex;align-items:flex-start;gap:12px;margin-bottom:12px}
.ch-modal h2{margin:0;font-size:17px;font-weight:800;color:#fff}
.ch-modal .sub{color:#8b8b96;font-size:12.5px;margin-top:3px}
.ch-modal footer{display:flex;gap:8px;justify-content:flex-end;margin-top:14px;flex-wrap:wrap}
.ch-x{margin-left:auto;border:0;background:#22222a;color:#cfcfd8;width:30px;height:30px;border-radius:9px;font-size:18px;line-height:1;cursor:pointer;flex:none}
.ch-input{width:100%;height:40px;border-radius:11px;border:1px solid #2a2a33;background:#121218;color:#fff;padding:0 12px;font:13.5px Inter,system-ui,sans-serif;outline:0;margin-bottom:10px}
.ch-input:focus{border-color:#ffffff40}
.ch-pick{display:flex;flex-direction:column;gap:6px;max-height:320px;overflow:auto}
.ch-pick button{display:flex;align-items:center;gap:10px;text-align:left;border:1px solid #26262f;background:#1b1b22;border-radius:12px;padding:9px 11px;color:#e9e9ee;font:13px Inter,system-ui,sans-serif;cursor:pointer;min-width:0}
.ch-pick button.on{border-color:${GOLD};background:#E8C5470f}
.ch-pick button[disabled]{opacity:.45;cursor:default}
.ch-pick b{display:block;font-weight:700;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.ch-pick small{display:block;color:#8b8b96;font-size:12px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.ch-onl{width:8px;height:8px;border-radius:50%;background:#3a3a45;flex:none}
.ch-onl.on{background:${GREEN};box-shadow:0 0 0 3px #34C75926}
.ch-merr{color:#FF7B72;font-size:12.5px;margin-top:8px}
.ch-muted{color:#8b8b96;font-size:12.5px}
.ch-toast{position:fixed;left:50%;bottom:26px;transform:translateX(-50%);z-index:90;background:#1f1f27;border:1px solid #33333d;color:#fff;border-radius:12px;padding:10px 16px;font:600 13.5px Inter,system-ui,sans-serif;box-shadow:0 12px 30px #0009;max-width:min(560px,calc(100vw - 40px))}
/* Teléfono y tableta (sin menú lateral, dedo en vez de mouse): toques de 40 px, nada se sale. */
@media (max-width:1023px){
.ch-seg{min-height:40px;padding-top:0;padding-bottom:0}
.ch-segs.sm .ch-seg{min-height:36px}
.ch-search{height:42px}
.ch-search input{align-self:stretch}
.ch-btn,.ch-btn.sm{min-height:40px}
.ch-link{padding:12px 0;margin-top:-12px;margin-bottom:-12px}
button.ch-chip{min-height:34px;position:relative}
button.ch-chip::after,.ch-mfull::after{content:"";position:absolute;inset:-4px -2px}
.ch-mfull{min-height:36px}
.ch-toast{bottom:calc(26px + env(safe-area-inset-bottom,0px))}
.ch-modal-bg{padding:max(12px,env(safe-area-inset-top,0px)) 12px max(12px,env(safe-area-inset-bottom,0px))}
}
@media (max-width:640px){
.ch-ch{flex-wrap:wrap;row-gap:8px}
.ch-ch .ch-csub{display:none}
.ch-mapwrap{min-height:380px}
.ch-ov.bl{right:12px;bottom:30px;gap:4px}
.ch-chip.leg{padding:3px 7px;font-size:10.5px;gap:5px}
.ch-mfull{bottom:86px;right:10px}
.ch-modal{padding:16px 14px 14px;max-height:calc(100vh - 24px)}
}
`;
function injectCss(){if(typeof document==="undefined"||document.getElementById("ch-home-css"))return;const s=document.createElement("style");s.id="ch-home-css";s.textContent=CSS;document.head.appendChild(s)}

// ── Small helpers ──────────────────────────────────────────────────────────
function Icon({d,size=18,sw=1.9}){return el("svg",{width:size,height:size,viewBox:"0 0 24 24",fill:"none",stroke:"currentColor",strokeWidth:sw,strokeLinecap:"round",strokeLinejoin:"round","aria-hidden":"true"},el("path",{d}))}
function clock(sec){sec=Math.max(0,Math.floor(sec));if(sec<3600)return`${Math.floor(sec/60)}:${String(sec%60).padStart(2,"0")}`;const h=Math.floor(sec/3600),m=Math.floor(sec%3600/60);return`${h} h ${String(m).padStart(2,"0")} min`}
function ago(ms){const m=Math.max(0,Math.round(ms/60000));if(m<1)return"Ahora";if(m<60)return`Hace ${m} min`;const h=Math.round(m/60);return h<48?`Hace ${h} h`:`Hace ${Math.round(h/24)} días`}
function money(n){const v=Number(n)||0;return`${v<0?"−":""}$${Math.abs(v).toLocaleString("en-US",{minimumFractionDigits:2,maximumFractionDigits:2})}`}
function plural(n,one,many){return n===1?one:many}
const WD=["Domingo","Lunes","Martes","Miércoles","Jueves","Viernes","Sábado"],MO=["ene","feb","mar","abr","may","jun","jul","ago","sep","oct","nov","dic"];
function readPref(){try{const v=localStorage.getItem(PREF_KEY);return v==="AL"||v==="FL"||v==="todos"?v:null}catch{return null}}
function writePref(v){try{localStorage.setItem(PREF_KEY,v)}catch{}}
function metersBetween(a,b){const R=6371e3,r=x=>x*Math.PI/180;const dl=r(b.lat-a.lat),dn=r(b.lng-a.lng);const h=Math.sin(dl/2)**2+Math.cos(r(a.lat))*Math.cos(r(b.lat))*Math.sin(dn/2)**2;return 2*R*Math.asin(Math.sqrt(h))}
function bearing(a,b){const r=x=>x*Math.PI/180;const y=Math.sin(r(b.lng-a.lng))*Math.cos(r(b.lat));const x=Math.cos(r(a.lat))*Math.sin(r(b.lat))-Math.sin(r(a.lat))*Math.cos(r(b.lat))*Math.cos(r(b.lng-a.lng));return(Math.atan2(y,x)*180/Math.PI+360)%360}
function okPt(p){return p&&Number.isFinite(p.lat)&&Number.isFinite(p.lng)&&!(p.lat===0&&p.lng===0)}
function tripPath(id){return`/viajes/viaje/sql_${id}`}

// The map's pill over a busy driver (on hover).
function pillText(t){if(!t)return"";if(t.kind==="wait")return`#${t.id} · esperando`;return t.eta_min!=null?`#${t.id} · ${t.eta_min} min`:`#${t.id}`}
const KIND_ORDER={search:0,wait:1,pickup:2,ontrip:3};

// ── Street routes, fetched once per trip while the panel is open ───────────
const routeCache=new Map();
const leadCache=new Map();
function routeFor(t,token){
 if(routeCache.has(t.id))return routeCache.get(t.id);
 // Never a straight line (owner 2026-11-17): no route = no line; a failed ask is tried again later.
 const p=fetchStreetRoute(t.pickup,t.dropoff,token).then(r=>r.coords).catch(()=>{routeCache.delete(t.id);return null});
 routeCache.set(t.id,p);
 if(routeCache.size>200){const first=routeCache.keys().next().value;routeCache.delete(first)}
 return p;
}

// ── The live map ───────────────────────────────────────────────────────────
// A coloured disc by state with a white arrow (the calm design's marker).
function arrowEl(){const d=document.createElement("div");d.className="ch-drv";d.innerHTML='<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="12" cy="12" r="10.5"/><path d="M12 5.4 L16.8 16.4 L12 13.9 L7.2 16.4 Z"/></svg><span class="ch-pill"></span>';return d}
/*! guard-pin home_live_drivers: el Inicio escucha /admin/drivers/live y las flechas las mueve el motor compartido (home_live_motion: por la calle, al ritmo del conductor, nunca en línea recta entre lecturas); la consulta de 10 s no mueve a quien el flujo en vivo ya movió (dueño 2026-11-16) */
// Without the engine (its file did not load): the arrow is put on each
// reading — never a straight slide that lags a reading and cuts the blocks
// (owner 2026-12-14).
function glideTo(m,to,heading){
 const from=m.pos,far=metersBetween(from,to);
 if(heading!=null&&isFinite(heading))m.heading=heading;else if(far>8)m.heading=bearing(from,to);
 const svg=m.marker.getElement().querySelector("svg");if(svg)svg.style.transform=`rotate(${m.heading||0}deg)`;
 m.pos=to;m.marker.setLngLat([to.lng,to.lat]);
}
// "sin señal hace 12 min": how long since his app last reported.
function quietFor(iso){const t=iso?Date.parse(iso):NaN;if(!isFinite(t))return"sin señal";const m=Math.max(1,Math.round((Date.now()-t)/6e4));return m<60?`sin señal hace ${m} min`:m<1440?`sin señal hace ${Math.round(m/60)} h`:`sin señal hace ${Math.round(m/1440)} d`}
// Red pin with its label: a ride searching (solid) or a reservation without a driver (outlined).
function pinEl(out){const d=document.createElement("div");d.className=out?"ch-pin out":"ch-pin";d.innerHTML="<b></b><i></i><s></s>";return d}

const HomeMap=React.memo(function HomeMap({area,drivers,live,heat,resv,layers,skewRef,onTrip,onDriver}){
 const token=getMapboxToken();
 const box=React.useRef(null),mapRef=React.useRef(null),mk=React.useRef({drv:new Map(),ring:new Map()}),framed=React.useRef(""),zonesAsked=React.useRef(false);
 const handlers=React.useRef({onTrip,onDriver});handlers.current={onTrip,onDriver};
 const[ready,setReady]=React.useState(false);
 // The shared engine (home_live_motion) and the lines it rides.
 const motionRef=React.useRef(null),navRef=React.useRef(null),paintRef=React.useRef(()=>{}),syncRef=React.useRef(()=>{});
 const lines=React.useRef({routes:new Map(),leads:new Map(),leadKey:new Map(),onLine:new Map(),trim:new Map(),leadSet:[]});
 const[motion,setMotion]=React.useState(null);
 const posOf=m=>{const e=motionRef.current;return(e&&e.pos(m.id))||m.pos};
 const here=React.useMemo(()=>({
  drivers:drivers.filter(d=>d.market===area),
  live:live.filter(t=>t.market===area),
  heat:heat.filter(c=>c.market===area),
  resv:resv.filter(r=>r.market===area),
 }),[area,drivers,live,heat,resv]);

 React.useEffect(()=>{const node=box.current;if(!node||!token)return;mapboxgl.accessToken=token;
  const a=AREAS[area]||AREAS.AL;
  // Scrolling the page over the map must not zoom it (owner 2026-11-16): Ctrl/⌘ + wheel zooms.
  const map=new mapboxgl.Map({container:node,style:navyStyle,center:a.center,zoom:a.zoom,maxPitch:0,dragRotate:false,pitchWithRotate:false,touchPitch:false,attributionControl:true,cooperativeGestures:true});
  mapRef.current=map;map.addControl(new mapboxgl.NavigationControl({showCompass:false}),"top-right");
  map.on("load",()=>{if(mapRef.current!==map)return;map.resize();applyNavyGold(map);refineRoads(map);hideTraffic(map);
   const all=(map.getStyle()||{}).layers||[];let lastRoad=-1;all.forEach((l,i)=>{if(l.type==="line"&&/^(road|bridge|tunnel)/.test(l.id))lastRoad=i});const labels=all.find((l,i)=>i>lastRoad&&l.type==="symbol");const before=labels?labels.id:undefined;
   map.addSource("ch-zones",{type:"geojson",data:EMPTY});
   map.addLayer({id:"ch-zones-fill",type:"fill",source:"ch-zones",layout:{visibility:"none"},paint:{"fill-color":"#FFFFFF","fill-opacity":0.03}},before);
   map.addLayer({id:"ch-zones-line",type:"line",source:"ch-zones",layout:{visibility:"none"},paint:{"line-color":"#FFFFFF","line-opacity":0.35,"line-width":1.3,"line-dasharray":[3,3]}},before);
   map.addSource("ch-heat",{type:"geojson",data:EMPTY});
   map.addLayer({id:"ch-heat-layer",type:"heatmap",source:"ch-heat",paint:{"heatmap-weight":["interpolate",["linear"],["get","w"],0,0,3,1],"heatmap-intensity":1,"heatmap-radius":["interpolate",["linear"],["zoom"],8,18,11,36,14,70],"heatmap-color":["interpolate",["linear"],["heatmap-density"],0,"rgba(232,197,71,0)",0.3,"rgba(232,197,71,0.22)",0.7,"rgba(232,197,71,0.42)",1,"rgba(245,220,122,0.6)"],"heatmap-opacity":0.9}},before);
   map.addSource("ch-routes",{type:"geojson",lineMetrics:true,data:EMPTY});
   // Picking up = blue, on the trip = green, the leg after the pickup = white dots.
   map.addLayer({id:"ch-next-line",type:"line",source:"ch-routes",filter:["==",["get","k"],"next"],layout:{"line-cap":"round","line-join":"round"},paint:{"line-width":3,"line-color":"#FFFFFF","line-opacity":0.7,"line-dasharray":[0.1,2.6]}},before);
   map.addLayer({id:"ch-routes-line",type:"line",source:"ch-routes",filter:["!=",["get","k"],"next"],layout:{"line-cap":"round","line-join":"round"},paint:{"line-width":4.5,"line-color":["match",["get","k"],"pk",BLUE,"ot",GREEN,"#FFFFFF"]}},before);
   map.addSource("ch-leads",{type:"geojson",data:EMPTY});
   map.addLayer({id:"ch-leads-line",type:"line",source:"ch-leads",layout:{"line-cap":"round"},paint:{"line-width":4,"line-color":BLUE,"line-opacity":0.85}},before);
   setReady(true)});
  const ro=typeof ResizeObserver==="undefined"?null:new ResizeObserver(()=>map.resize());ro?.observe(node);
  return()=>{ro?.disconnect();for(const m of mk.current.drv.values()){cancelAnimationFrame(m.raf);m.marker.remove()}for(const m of mk.current.ring.values())m.marker.remove();mk.current={drv:new Map(),ring:new Map()};framed.current="";zonesAsked.current=false;mapRef.current=null;setReady(false);map.remove()}},[token]);

 // The engine: one requestAnimationFrame for every arrow (live-motion-Cruise2026.js).
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;let eng=null,off=false,unlisten=null;
  liveMotionReady.then(lm=>{if(off||!lm||mapRef.current!==map)return;
   try{eng=lm.createLiveMotion(map,{onProgress:()=>paintRef.current(false)});
    for(const m of mk.current.drv.values()){eng.track(m.id,m.marker,m.marker.getElement().querySelector("svg"),m.pos.lat,m.pos.lng);if(m.heading!=null)eng.hintHeading(m.id,m.heading)}
    navRef.current=lm.navRoutes(apiGet);unlisten=navRef.current.listen(()=>{syncRef.current();paintRef.current(true)});
    motionRef.current=eng;setMotion(eng)}
   catch(e){console.warn("[LiveMotion] the Inicio map puts its arrows on each reading:",e&&e.message||e);try{eng?.destroy()}catch{}eng=null;motionRef.current=null}});
  return()=>{off=true;unlisten?.();try{eng?.destroy()}catch{}motionRef.current=null;navRef.current=null;setMotion(null)}},[ready]);

 // Layers on/off.
 React.useEffect(()=>{const map=mapRef.current,node=box.current;if(!node)return;
  node.parentElement?.classList.toggle("hide-drivers",!layers.drivers);node.parentElement?.classList.toggle("hide-trips",!layers.trips);
  if(!map||!ready)return;
  const vis=(id,on)=>{if(map.getLayer(id))map.setLayoutProperty(id,"visibility",on?"visible":"none")};
  vis("ch-heat-layer",layers.heat);vis("ch-routes-line",layers.trips);vis("ch-next-line",layers.trips);vis("ch-leads-line",layers.trips);vis("ch-zones-fill",layers.zones);vis("ch-zones-line",layers.zones);
  // The zones are asked the first time they are turned on (the fleet map's same call).
  if(layers.zones&&!zonesAsked.current){zonesAsked.current=true;
   apiGet("/admin/zones/sectors",{retry:{maxAttempts:1}}).then(z=>{if(mapRef.current===map&&z&&z.geojson)map.getSource("ch-zones")?.setData(z.geojson)}).catch(e=>{zonesAsked.current=false;console.warn("[Inicio] zones not read",e)})}},[ready,layers.drivers,layers.trips,layers.heat,layers.zones]);

 // Heat cells.
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;
  map.getSource("ch-heat")?.setData({type:"FeatureCollection",features:here.heat.map(c=>({type:"Feature",properties:{w:c.w},geometry:{type:"Point",coordinates:[c.lng,c.lat]}}))})},[ready,here.heat]);

 // Live: each fix the moment the driver's app sends it (same SSE as the
 // fleet map). Unknown ids wait for the next poll to create their arrow.
 React.useEffect(()=>{if(!ready||typeof EventSource==="undefined")return;let es=null,retry=null,off=false;
  const connect=()=>{if(off||document.visibilityState!=="visible")return;es?.close();es=new EventSource("/admin/drivers/live");
   es.addEventListener("driver_location",ev=>{let d;try{d=JSON.parse(ev.data)}catch{return}
    if(!d||d.is_online===false)return;const m=mk.current.drv.get(Number(d.id));const lat=Number(d.lat),lng=Number(d.lng);
    if(!m||!isFinite(lat)||!isFinite(lng)||(lat===0&&lng===0))return;
    m.liveAt=Date.now();m.target={lat,lng};
    const moving=d.speed!=null&&Number(d.speed)>1.5;const eng=motionRef.current;
    if(eng)eng.fix(m.id,{lat,lng,speed:d.speed!=null&&isFinite(Number(d.speed))?Number(d.speed):null,heading:d.heading!=null&&isFinite(Number(d.heading))?Number(d.heading):null,tsMs:d.captured_at?Date.parse(d.captured_at):null});
    else glideTo(m,m.target,moving&&d.heading!=null?Number(d.heading):null);
    m.marker.getElement().classList.remove("stale")});
   es.onerror=()=>{es?.close();es=null;if(!off){clearTimeout(retry);retry=setTimeout(connect,3000)}}};
  const vis=()=>{if(document.visibilityState==="visible"){if(!es)connect()}else{es?.close();es=null}};
  connect();document.addEventListener("visibilitychange",vis);
  return()=>{off=true;clearTimeout(retry);es?.close();document.removeEventListener("visibilitychange",vis)}},[ready]);

 // Drivers: one arrow each, gliding to each new reading.
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;const eng=motionRef.current;
  const byTrip=new Map(here.live.map(t=>[t.id,t]));const keep=new Set();
  for(const d of here.drivers){keep.add(d.id);const to={lat:d.lat,lng:d.lng};let m=mk.current.drv.get(d.id);
   if(!m){const node=arrowEl();node.addEventListener("click",()=>{const cur=mk.current.drv.get(d.id);const h=handlers.current;if(cur&&cur.tripId)h.onTrip(cur.tripId);else h.onDriver(d.id)});
    m={id:d.id,marker:new mapboxgl.Marker({element:node,anchor:"center"}).setLngLat([to.lng,to.lat]).addTo(map),pos:to,heading:null,raf:0,tripId:null};mk.current.drv.set(d.id,m);eng?.track(d.id,m.marker,node.querySelector("svg"),to.lat,to.lng)}
   else if(!(m.liveAt&&Date.now()-m.liveAt<20000)&&(!m.target||metersBetween(m.target,to)>0.5)){m.target=to;if(eng)eng.fix(d.id,{lat:to.lat,lng:to.lng,poll:true});else glideTo(m,to,null)}
   const trip=d.trip_id?byTrip.get(d.trip_id):null;m.tripId=d.busy?d.trip_id:null;
   if(m.heading==null&&trip){const target=trip.kind==="ontrip"?trip.dropoff:trip.pickup;if(okPt(target)&&metersBetween(to,target)>30){m.heading=bearing(to,target);eng?.hintHeading(d.id,m.heading)}}
   const node=m.marker.getElement();const kind=d.busy?(trip?trip.kind:"pickup"):null;node.classList.toggle("busy",!!d.busy);node.classList.toggle("pk",kind==="pickup"||kind==="wait");node.classList.toggle("ot",kind==="ontrip");node.classList.toggle("stale",!!d.stale&&!(m.liveAt&&Date.now()-m.liveAt<180000));
   node.title=(d.busy?`${d.name||"Conductor"} · viaje #${d.trip_id}`:`${d.name||"Conductor"} · libre`)+(d.stale?` · ${quietFor(d.last_seen)}`:"");
   const svg=node.querySelector("svg");if(svg&&!eng)svg.style.transform=`rotate(${m.heading||0}deg)`;
   const pill=node.querySelector(".ch-pill");if(pill)pill.textContent=pillText(trip)}
  for(const[id,m]of mk.current.drv){if(!keep.has(id)){cancelAnimationFrame(m.raf);m.marker.remove();mk.current.drv.delete(id);eng?.untrack(id)}}
  syncRef.current()},[ready,here.drivers,here.live,motion]);

 // Without a driver: a red pin at the pickup — a ride searching with its
 // clock, a reservation (outlined) with its time.
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;const keep=new Set();
  const want=[...here.live.filter(t=>t.kind==="search").map(t=>({key:`s${t.id}`,id:t.id,p:t.pickup,since:t.since,out:false,label:null})),
   ...here.resv.map(r=>({key:`r${r.id}`,id:r.id,p:r.pickup,since:null,out:true,label:`#${r.id} · Reserva ${shortTime(r.time)}`}))];
  for(const w of want){if(!okPt(w.p))continue;keep.add(w.key);let m=mk.current.ring.get(w.key);
   if(!m){const node=pinEl(w.out);node.title=w.out?`Reserva #${w.id} sin conductor`:`Viaje #${w.id} buscando conductor`;node.addEventListener("click",()=>handlers.current.onTrip(w.id));m={marker:new mapboxgl.Marker({element:node,anchor:"bottom"}).setLngLat([w.p.lng,w.p.lat]).addTo(map)};mk.current.ring.set(w.key,m)}
   Object.assign(m,{id:w.id,since:w.since,label:w.label});if(w.label)m.marker.getElement().querySelector("b").textContent=w.label}
  for(const[key,m]of mk.current.ring){if(!keep.has(key)){m.marker.remove();mk.current.ring.delete(key)}}},[ready,here.live,here.resv]);
 React.useEffect(()=>{const tick=()=>{const now=Date.now()+(skewRef.current||0);for(const m of mk.current.ring.values()){const b=m.marker.getElement().querySelector("b");if(b&&m.since)b.textContent=`#${m.id} · Buscando ${clock((now-Date.parse(m.since))/1000)}`}};tick();const h=setInterval(tick,1000);return()=>clearInterval(h)},[ready,here.live,here.resv]);

 // guard-pin home_nav_lines: each live trip draws the line the driver's own
 // navigation shows (#127) — gold to white over what is LEFT, erased behind
 // the car (rebuilt at most every 250 ms and only once he moved a pixel and
 // a half) — in place of the panel's line for that leg; no nav line yet, or
 // the car 250 m off it = the panel's own line as before.
 const legOf=t=>t.kind==="ontrip"?"dropoff":t.kind==="pickup"||t.kind==="wait"?"pickup":null;
 const navKey=(t,n)=>`nav:${t.id}:${n.at}`;
 const motionNav=t=>{const nav=navRef.current;if(!nav||t.driver_id==null)return null;const n=nav.get(t.id);return n&&n.leg===legOf(t)?n:null};
 const drawnNav=t=>{if(t.kind!=="pickup"&&t.kind!=="ontrip")return null;const n=motionNav(t);if(!n)return null;const eng=motionRef.current;
  if(eng&&lines.current.onLine.get(t.driver_id)===navKey(t,n)&&eng.lineOff(t.driver_id)>NAV_OFF_M)return null;return n};
 syncRef.current=()=>{const eng=motionRef.current;if(!eng)return;const L=lines.current;const byTrip=new Map(here.live.map(t=>[t.id,t]));
  for(const d of here.drivers){if(!eng.has(d.id))continue;const t=d.busy&&d.trip_id?byTrip.get(d.trip_id):null;let key=null,line=null;
   if(t){const n=motionNav(t);
    if(n){key=navKey(t,n);line=n.P}
    else if(t.kind==="pickup"&&L.leads.has(t.id)){key=`lead:${t.id}:${L.leadKey.get(t.id)}`;line=L.leads.get(t.id)}
    else if(t.kind==="ontrip"&&L.routes.has(t.id)){key=`route:${t.id}`;line=L.routes.get(t.id)}}
   L.onLine.set(d.id,key);eng.setLine(d.id,key,line)}};
 paintRef.current=force=>{const map=mapRef.current;if(!map||!ready)return;const L=lines.current,eng=motionRef.current;
  const mpp=78271.517*Math.cos(map.getCenter().lat*Math.PI/180)/2**map.getZoom();
  const routeF=[],leadF=[];let dirty=!!force;const seen=new Set();
  for(const t of here.live){if(t.kind==="search")continue;
   const n=drawnNav(t);let rest=null;
   if(n){const key=navKey(t,n),tr=L.trim.get(t.id),p=eng&&eng.pos(t.driver_id);seen.add(t.id);
    if(!force&&tr&&tr.key===key&&p&&tr.p&&metersBetween(tr.p,p)<mpp*1.5)rest=tr.coords;
    else{rest=(eng&&eng.remaining(t.driver_id,key))||(tr&&tr.key===key?tr.coords:n.coords);if(!tr||tr.coords!==rest)dirty=true;L.trim.set(t.id,{key,coords:rest,p})}}
   const route=L.routes.get(t.id);
   if(t.kind==="ontrip"&&rest)routeF.push({c:rest,k:"ot"});else if(route)routeF.push({c:route,k:t.kind==="ontrip"?"ot":"next"});
   if(t.kind==="pickup"){if(rest)routeF.push({c:rest,k:"pk"});else{const ld=L.leads.get(t.id);if(ld)leadF.push(ld)}}}
  for(const id of[...L.trim.keys()])if(!seen.has(id)){L.trim.delete(id);dirty=true}
  const fc=a=>({type:"FeatureCollection",features:a.map(x=>({type:"Feature",properties:{k:x.k||""},geometry:{type:"LineString",coordinates:x.c||x}}))});
  if(dirty)map.getSource("ch-routes")?.setData(fc(routeF));
  if(leadF.length!==L.leadSet.length||leadF.some((c,i)=>c!==L.leadSet[i])){L.leadSet=leadF;map.getSource("ch-leads")?.setData(fc(leadF))}};

 // Routes by the streets (pickup → destination) and the dashed lead driver → pickup.
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;let alive=true;const L=lines.current;
  // The driver's own line: asked only when the poll's nav_at changes.
  navRef.current?.sync(here.live.filter(t=>t.kind!=="search"&&t.driver_id!=null).map(t=>[t.id,t.nav_at||null]));
  const trips=here.live.filter(t=>t.kind!=="search"&&okPt(t.pickup)&&okPt(t.dropoff));
  Promise.all(trips.map(t=>routeFor(t,token).then(c=>[t.id,c]))).then(rows=>{if(!alive)return;
   L.routes=new Map(rows.filter(r=>r[1]));syncRef.current();paintRef.current(true)});
  // guard-pin home_lead_streets: driver -> pickup by the streets from where his arrow is (owner 2026-11-17: "no puede verse así línea recta"); asked again after 30 s once he moved 150 m; not asked while his own nav line is drawn
  const pos=new Map(here.drivers.map(d=>[d.id,d]));
  const leads=here.live.filter(t=>t.kind==="pickup"&&pos.has(t.driver_id)&&okPt(t.pickup));
  Promise.all(leads.map(async t=>{const d=pos.get(t.driver_id),m=mk.current.drv.get(d.id),from=m?posOf(m):{lat:d.lat,lng:d.lng};const c=leadCache.get(t.id);
   if(c&&(drawnNav(t)||Date.now()-c.at<30000||metersBetween(c.from,from)<150))return[t.id,c];
   if(drawnNav(t))return null;
   try{const x=await fetchStreetRoute(from,t.pickup,token);const e={from,at:Date.now(),coords:x.coords};leadCache.set(t.id,e);if(leadCache.size>100)leadCache.delete(leadCache.keys().next().value);return[t.id,e]}catch{return c?[t.id,c]:null}}))
   .then(rows=>{if(!alive)return;L.leads=new Map();L.leadKey=new Map();for(const r of rows){if(!r)continue;L.leads.set(r[0],r[1].coords);L.leadKey.set(r[0],r[1].at)}
    syncRef.current();paintRef.current(true)});
  return()=>{alive=false}},[ready,here.live,here.drivers,motion]);

 // Frame the state once per state; later polls never move a map the operator moved.
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready||framed.current===area)return;framed.current=area;
  const pts=[];here.drivers.forEach(d=>pts.push([d.lng,d.lat]));here.live.forEach(t=>{if(okPt(t.pickup))pts.push([t.pickup.lng,t.pickup.lat]);if(okPt(t.dropoff))pts.push([t.dropoff.lng,t.dropoff.lat])});here.resv.forEach(r=>{if(okPt(r.pickup))pts.push([r.pickup.lng,r.pickup.lat])});
  const a=AREAS[area]||AREAS.AL;
  if(!pts.length){map.jumpTo({center:a.center,zoom:a.zoom});return}
  const b=new mapboxgl.LngLatBounds(pts[0],pts[0]);pts.forEach(p=>b.extend(p));
  map.fitBounds(b,{padding:{top:70,bottom:80,left:50,right:60},maxZoom:12.5,duration:0})},[ready,area,here]);

 return el("div",{className:"ch-map"},
  el("div",{ref:box,className:"ch-canvas"}),
  token?null:el("div",{className:"ch-nomap"},"El mapa no está disponible ahora."));
});

// ── Search box ─────────────────────────────────────────────────────────────
function SearchBox({navigate}){
 const[q,setQ]=React.useState(""),[items,setItems]=React.useState(null),[open,setOpen]=React.useState(false),[sel,setSel]=React.useState(0);
 const box=React.useRef(null),input=React.useRef(null);
 React.useEffect(()=>{const k=e=>{if(e.key!=="/"||e.ctrlKey||e.metaKey||e.altKey)return;const a=document.activeElement;if(a&&(a.isContentEditable||/^(INPUT|TEXTAREA|SELECT)$/.test(a.tagName)))return;e.preventDefault();input.current?.focus()};document.addEventListener("keydown",k);return()=>document.removeEventListener("keydown",k)},[]);
 React.useEffect(()=>{const t=q.trim();if(!t){setItems(null);return}let alive=true;
  const h=setTimeout(async()=>{try{const r=await apiGet("/admin/home/search",{query:{q:t},retry:{maxAttempts:1}});if(alive){setItems(Array.isArray(r&&r.results)?r.results:[]);setSel(0);setOpen(true)}}catch{if(alive){setItems([]);setOpen(true)}}},250);
  return()=>{alive=false;clearTimeout(h)}},[q]);
 React.useEffect(()=>{const onDoc=e=>{if(box.current&&!box.current.contains(e.target))setOpen(false)};document.addEventListener("mousedown",onDoc);return()=>document.removeEventListener("mousedown",onDoc)},[]);
 const go=it=>{if(!it)return;setOpen(false);setQ("");navigate(it.kind==="trip"?tripPath(it.id):`/personas/${it.role}/sql_${it.id}`)};
 const onKey=e=>{if(e.key==="Escape"){setOpen(false);return}if(!items||!items.length)return;if(e.key==="ArrowDown"){e.preventDefault();setSel(s=>Math.min(items.length-1,s+1))}else if(e.key==="ArrowUp"){e.preventDefault();setSel(s=>Math.max(0,s-1))}else if(e.key==="Enter"){e.preventDefault();go(items[sel])}};
 return el("div",{className:"ch-searchbox",ref:box},
  el("label",{className:"ch-search"},el(Icon,{d:I.search,size:16,sw:2}),
   el("input",{ref:input,type:"search",value:q,"aria-label":"Buscar viaje, pasajero o conductor",placeholder:"Buscar viaje #, pasajero o conductor",onChange:e=>setQ(e.target.value),onFocus:()=>{if(items)setOpen(true)},onKeyDown:onKey}),el("kbd",{"aria-hidden":"true"},"/")),
  open&&items?el("div",{className:"ch-results",role:"listbox"},
   items.length?items.map((it,i)=>el("button",{key:`${it.kind}-${it.role||""}-${it.id}`,type:"button",role:"option","aria-selected":i===sel,className:i===sel?"ch-res on":"ch-res",onMouseEnter:()=>setSel(i),onClick:()=>go(it)},it.label,el("span",null,it.sub||""))):el("div",{className:"ch-noresult"},"Sin resultados.")):null);
}

// ── Page ───────────────────────────────────────────────────────────────────
// While the first answer comes: the NEW layout's skeleton, never the old
// Inicio (CLAUDE.md #95).
function Skeleton(){
 const sk=(h,extra)=>el("div",{className:"ch-skel",style:Object.assign({height:h},extra||{})});
 return el("div",{className:"ch-page","aria-busy":"true","aria-label":"Cargando Inicio"},
  el("div",{className:"ch-head"},sk(52,{width:260,borderRadius:12}),sk(40,{flex:"1 1 360px",maxWidth:680,marginLeft:"auto",borderRadius:12})),
  el("div",{className:"ch-kpis"},[0,1,2,3,4,5].map(i=>el("div",{key:i,className:"ch-skel",style:{height:104,borderRadius:16}}))),
  el("div",{className:"ch-g"},sk(500),sk(500)),
  el("div",{className:"ch-g3"},sk(250),sk(250),sk(250)));
}

// A real profile photo; initials only without one (or if it fails to load).
function initials(name){const b=String(name||"").replace(/[^\p{L}\s]/gu," ").trim().split(/\s+/).filter(Boolean);return b.length?((b[0][0]||"")+(b.length>1?b[1][0]:"")).toUpperCase():"?"}
function Av({src,name,size=34}){
 const[bad,setBad]=React.useState(false);
 React.useEffect(()=>setBad(false),[src]);
 return el("span",{className:"ch-av",style:{width:size,height:size,fontSize:Math.round(size*.36)},title:name||undefined,"aria-hidden":"true"},
  src&&!bad?el("img",{src,alt:"",loading:"lazy",referrerPolicy:"no-referrer",onError:()=>{setBad(true);console.warn("[Inicio] photo did not load",src)}}):initials(name));
}

// ── Actions right in "Necesita atención" (same calls as Viajes / Reservas,
// CLAUDE.md #88/#96): POST /admin/trips/{id}/reassign ────────────────────
const errText=e=>e&&typeof e.message==="string"&&e.message!==""?e.message:"No se pudo completar. Reintenta.";
function Dialog({title,sub,onClose,children,width}){
 React.useEffect(()=>{const k=e=>{if(e.key==="Escape")onClose()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[onClose]);
 return el("div",{className:"ch-modal-bg",onMouseDown:e=>{if(e.target===e.currentTarget)onClose()}},
  el("div",{className:"ch-modal",role:"dialog","aria-modal":"true","aria-label":title,style:width?{maxWidth:width}:undefined},
   el("header",null,el("div",null,el("h2",null,title),sub?el("div",{className:"sub"},sub):null),el("button",{type:"button",className:"ch-x","aria-label":"Cerrar",onClick:onClose},"×")),
   children));
}
// "Ofrecer" / "Ofrecer a…": to the nearest by road (the dispatch decides) or
// to a driver the operator picks.
function OfferDialog({t,resv,pickFirst,onClose,toast,done}){
 const[q,setQ]=React.useState(""),[list,setList]=React.useState(null),[pick,setPick]=React.useState(pickFirst?null:"nearest"),[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 React.useEffect(()=>{let off=false;const h=setTimeout(()=>{apiGet(`/admin/reservations/${t.id}/drivers`,{query:q.trim()?{q:q.trim()}:undefined,retry:{maxAttempts:1}})
  .then(x=>{if(!off)setList(x&&Array.isArray(x.drivers)?x.drivers:[])})
  .catch(e=>{console.warn(`[Inicio] drivers for trip #${t.id} not read`,e);if(!off){setList([]);setErr(errText(e))}})},q?300:0);return()=>{off=true;clearTimeout(h)}},[q,t.id]);
 const chosen=pick==="nearest"||pick==null?null:(list||[]).find(x=>x.id===pick)||null;
 const send=async()=>{if(busy||pick==null)return;setBusy(true);setErr(null);
  try{const x=await apiPost(`/admin/trips/${t.id}/reassign`,chosen?{mode:"driver",driver_id:chosen.id}:{mode:"nearest"},{retry:{maxAttempts:1}});
   toast(x&&x.message||(chosen?`${resv?"Reserva":"Viaje"} #${t.id} ofrecido a ${chosen.name}`:resv?"Listo: les avisamos a los conductores de la zona.":`Viaje #${t.id} ofrecido al más cercano`));done();onClose()}
  catch(e){console.warn(`[Inicio] offer of trip #${t.id} failed`,e);setBusy(false);setErr(errText(e))}};
 return el(Dialog,{title:`Ofrecer ${resv?"la reserva":"el viaje"} #${t.id}`,sub:resv?"Solo el conductor que elijas la ve y es suya cuando la acepte.":"Le llega como una oferta normal y queda asignado cuando la acepta. Si no la toma, sigue la cascada.",onClose,width:520},
  el("input",{className:"ch-input",type:"search",value:q,placeholder:"Buscar conductor por nombre o teléfono","aria-label":"Buscar conductor",onChange:e=>setQ(e.target.value)}),
  el("div",{className:"ch-pick"},
   resv?null:el("button",{type:"button",className:pick==="nearest"?"on":"",onClick:()=>setPick("nearest")},el("div",{className:"ch-tb"},el("b",null,"Al más cercano"),el("small",null,"El que llega antes por la calle, con tráfico."))),
   list===null?el("div",{className:"ch-muted",style:{padding:"6px 2px"}},"Buscando conductores…"):
   list.length===0?el("div",{className:"ch-muted",style:{padding:"6px 2px"}},"No hay conductores para ofrecerle."):
   list.filter(x=>x.id!==t.driver_id).map(x=>el("button",{type:"button",key:x.id,className:pick===x.id?"on":"",disabled:x.can_take===false||(!resv&&!x.online),onClick:()=>setPick(x.id)},
    el("span",{className:x.online?"ch-onl on":"ch-onl"}),
    el("div",{className:"ch-tb"},el("b",null,x.name),el("small",null,[x.online?(x.busy?"En un viaje":"Conectado"):"Desconectado",[x.car,x.tier].filter(Boolean).join(" · ")||null,x.miles!=null?`${x.miles} mi`:null,x.same_state===false?"otro estado":null,x.can_take===false?"su carro no hace esta categoría":null].filter(Boolean).join(" · ")))))),
  err?el("div",{className:"ch-merr"},err):null,
  el("footer",null,el("button",{type:"button",className:"ch-btn",onClick:onClose},"Cancelar"),
   el("button",{type:"button",className:"ch-btn gold",disabled:busy||pick==null,onClick:send},busy?"Enviando…":chosen?`Ofrecer a ${chosen.name}`:pick==null?"Elige un conductor":"Ofrecer al más cercano")));
}
// "Avisar" / "Avisar a todos": a reservation goes to every eligible driver
// near its pickup (#88); a ride searching goes to the nearest by road and
// then down the cascade through the others in the area.
function NotifyDialog({t,resv,onClose,toast,done}){
 const[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 const go=async()=>{if(busy)return;setBusy(true);setErr(null);
  try{const x=await apiPost(`/admin/trips/${t.id}/reassign`,{mode:"nearest"},{retry:{maxAttempts:1}});toast(x&&x.message||"Listo: les avisamos a los conductores de la zona.");done();onClose()}
  catch(e){console.warn(`[Inicio] notify for trip #${t.id} failed`,e);setBusy(false);setErr(errText(e))}};
 return el(Dialog,{title:resv?`Avisar de la reserva #${t.id}`:`Avisar del viaje #${t.id}`,sub:resv?"Les llega un aviso a los conductores cercanos de su categoría y la toma el primero que la acepte.":"Se le ofrece al más cercano por la calle y, si no lo toma, sigue con los demás conductores de la zona.",onClose,width:460},
  err?el("div",{className:"ch-merr"},err):null,
  el("footer",null,el("button",{type:"button",className:"ch-btn",onClick:onClose},"Volver"),el("button",{type:"button",className:"ch-btn gold",disabled:busy,onClick:go},busy?"Avisando…":"Avisar")));
}

// ── Clocks ─────────────────────────────────────────────────────────────────
const ZONE={AL:"America/Chicago",FL:"America/New_York"};
const URGENT_MS=3*3600e3;  // reservation without driver: "sale en menos de 3 h" (Reservas' _SOON)
const RED_MS=2*3600e3;     // ...and red from 2 h (the panel's alert, #89)
function parts(ms,zone){const p={};try{new Intl.DateTimeFormat("en-US",{timeZone:zone,month:"numeric",day:"numeric",weekday:"short",hour:"numeric",minute:"2-digit",hour12:true}).formatToParts(new Date(ms)).forEach(x=>{p[x.type]=x.value})}catch(e){console.warn("[Inicio] clock",e)}return p}
function zoneNow(ms,zone){const p=parts(ms,zone);const wd=["Sun","Mon","Tue","Wed","Thu","Fri","Sat"].indexOf(p.weekday);return`${WD[wd]??""} ${p.day||""} ${MO[Number(p.month)-1]??""} · ${p.hour||""}:${p.minute||""} ${p.dayPeriod||""}`.trim()}
function clockAt(ms,zone){const p=parts(ms,zone);return p.hour?`${p.hour}:${p.minute} ${p.dayPeriod||""}`.trim():""}
function greeting(ms,zone){const p=parts(ms,zone);let h=Number(p.hour)%12;if(p.dayPeriod==="PM")h+=12;if(!Number.isFinite(h))h=new Date(ms).getHours();return h<12?"Buenos días":h<19?"Buenas tardes":"Buenas noches"}
function durText(sec){sec=Math.max(0,Math.floor(sec));if(sec<60)return`${sec} s`;const m=Math.floor(sec/60),s=sec%60;if(m<60)return s?`${m} min ${s} s`:`${m} min`;const h=Math.floor(m/60);return`${h} h ${m%60} min`}
function shortTime(t){return String(t||"").replace(/\s+[A-Z]{2,5}$/,"")}
function zoneAbbr(t){const m=String(t||"").match(/\s([A-Z]{2,5})$/);return m?m[1]:""}
function untilTag(ms){if(ms<0)return"ATRASADA";const m=Math.round(ms/60000);if(m<60)return`EN ${Math.max(1,m)} MIN`;return`EN ${Math.round(m/60)} H`}
function usd0(n){const v=Math.round(Number(n)||0);return`${v<0?"−":""}$${Math.abs(v).toLocaleString("en-US")}`}

// The last answer of this session: coming back to Inicio paints it at once
// and refreshes (owner 2026-11-18, "no carga rápido o instantáneo").
let homeMemo=null;
function HomeShell({fallback}){
 injectCss();
 const navigate=useNavigate();
 const[data,setData]=React.useState(()=>homeMemo&&homeMemo.d),[failed,setFailed]=React.useState(0),[offline,setOffline]=React.useState(false);
 const[market,setMarketState]=React.useState(()=>readPref()||"todos");
 const[mapPick,setMapPick]=React.useState(null);
 const[layers,setLayers]=React.useState({drivers:true,trips:true,heat:true,zones:false});
 const[dialog,setDialog]=React.useState(null),[toastMsg,setToastMsg]=React.useState(null);
 const[,setTick]=React.useState(0);
 const skewRef=React.useRef(homeMemo?homeMemo.skew:0),loadRef=React.useRef(()=>{});
 const verif=useVerificationQueue();

 React.useEffect(()=>{let alive=true,inFlight=false;
  const load=async()=>{if(inFlight||document.visibilityState!=="visible")return;inFlight=true;
   try{const d=await apiGet("/admin/home",{retry:{maxAttempts:1}});if(!alive)return;const at=Date.parse(d&&d.now);skewRef.current=Number.isFinite(at)?at-Date.now():0;setData(d);homeMemo={d,skew:skewRef.current};setOffline(false);setFailed(0)}
   catch(err){if(!alive)return;console.warn("[Inicio] /admin/home failed",err);setFailed(n=>n+1);setOffline(true);if(!homeMemo)setTimeout(()=>{if(alive)load()},2500)}
   finally{inFlight=false}};
  loadRef.current=load;
  load();const h=setInterval(load,POLL_MS);
  const onVis=()=>{if(document.visibilityState==="visible")load()};document.addEventListener("visibilitychange",onVis);
  return()=>{alive=false;clearInterval(h);document.removeEventListener("visibilitychange",onVis)}},[]);
 React.useEffect(()=>{const h=setInterval(()=>setTick(x=>x+1),1000);return()=>clearInterval(h)},[]);
 React.useEffect(()=>{if(!toastMsg)return;const h=setTimeout(()=>setToastMsg(null),4500);return()=>clearTimeout(h)},[toastMsg]);
 const openTrip=React.useCallback(id=>navigate(tripPath(id)),[navigate]);
 const openDriver=React.useCallback(id=>navigate(`/personas/driver/sql_${id}`),[navigate]);
 const openMap=React.useCallback(()=>navigate("/mapa"),[navigate]);

 // The old Inicio only if the server failed three times in a row (a slow
 // phone signal used to show it after ONE miss, owner 2026-11-18).
 if(!data&&failed>=3)return fallback;
 if(!data)return el(Skeleton,null);

 const nowMs=Date.now()+skewRef.current;
 const setMarket=m=>{setMarketState(m);writePref(m)};
 const inM=m=>market==="todos"||m===market;
 const zone=ZONE[market]||ZONE.FL;
 const allLive=data.live||[];
 const live=allLive.filter(t=>inM(t.market)).sort((a,b)=>(KIND_ORDER[a.kind]-KIND_ORDER[b.kind])||String(a.since||"").localeCompare(String(b.since||"")));
 const drivers=(data.drivers||[]).filter(d=>inM(d.market));
 const res=(data.reservations||[]).filter(r=>inM(r.market));
 const search=live.filter(t=>t.kind==="search"),moving=live.filter(t=>t.kind!=="search");
 const toPick=moving.filter(t=>t.kind==="pickup"||t.kind==="wait").length,onBoard=moving.filter(t=>t.kind==="ontrip").length;
 const oldest=search.length?search.reduce((a,b)=>Date.parse(a.since)<=Date.parse(b.since)?a:b):null;
 const quietN=drivers.filter(d=>d.stale).length,free=drivers.filter(d=>!d.busy&&!d.stale).length,busyN=drivers.filter(d=>d.busy&&!d.stale).length;
 const pid=data.pidiendo?(market==="todos"?data.pidiendo.total:(data.pidiendo.by_market||{})[market]||0):null;
 const B=data.busiest||{};const hot=market==="todos"?Object.values(B).sort((a,b)=>b.w-a.w)[0]:B[market];
 const left=r=>Date.parse(r.at)-nowMs;
 const urgent=r=>!r.driver&&left(r)<=URGENT_MS;
 const resNo=res.filter(urgent);
 const next=res.find(r=>left(r)>=0);
 const segCount=m=>allLive.filter(t=>m==="todos"||t.market===m).length;

 // Hoy, since local midnight.
 const T=data.today||{};const keys=market==="todos"?["AL","FL","other"]:[market];
 const day={done:0,canc:0,cobrado:0,cond:0,hours:Array(24).fill(0)};
 for(const k of keys){const d=T[k];if(!d)continue;day.done+=d.done;day.canc+=d.canc;day.cobrado+=d.cobrado;day.cond+=d.cond;for(let h=0;h<24;h++)day.hours[h]+=(d.hours&&d.hours[h])||0}
 const nowHour=((T[market==="todos"?"FL":market]||T.FL||{}).now_hour)??new Date().getHours();
 const cruise=Math.round((day.cobrado-day.cond)*100)/100;
 const hours=day.hours.slice(0,nowHour+1),hMax=Math.max(1,...hours);
 const hrName=h=>`${h%12||12} ${h<12?"AM":"PM"}`;

 const dTotal=Math.max(1,drivers.length);
 const kpis=[
  {k:"viaje",label:"En viaje",icon:I.car,value:String(toPick+onBoard),sub:`${toPick} a recoger · ${onBoard} con pasajero`,go:()=>navigate("/viajes")},
  {k:"busca",label:"Buscando conductor",icon:I.search,value:String(search.length),sub:oldest?`#${oldest.id} · hace ${durText((nowMs-Date.parse(oldest.since))/1000)}`:"Nadie esperando",red:search.length>0,go:()=>navigate("/viajes/categoria/active")},
  {k:"cond",label:"Conductores en línea",icon:I.user,value:String(drivers.length),sub:`${free} ${plural(free,"libre","libres")} · ${busyN} ${plural(busyN,"ocupado","ocupados")} · ${quietN} sin señal`,
   extra:el("div",{className:"ch-bar","aria-hidden":"true"},el("i",{style:{width:`${free/dTotal*100}%`,background:GOLD}}),el("i",{style:{width:`${busyN/dTotal*100}%`,background:"#6b6b76"}}),el("i",{style:{width:`${quietN/dTotal*100}%`,background:"#3a3a44"}})),go:openMap},
  {k:"pide",label:"Pidiendo ahora",icon:I.pulse,value:pid==null?"—":String(pid),sub:pid==null?"No disponible ahora":hot&&hot.name?`más en ${hot.name}`:pid?plural(pid,"1 pasajero armando un viaje",`${pid} pasajeros armando un viaje`):"Nadie ahora",go:()=>navigate("/pidiendo-ahora")},
  {k:"res",label:"Reservas · 24 h",icon:I.cal,value:String(res.length),sub:res.length?[resNo.length?`${resNo.length} sin conductor`:null,next?`próxima ${shortTime(next.time)}`:null].filter(Boolean).join(" · ")||"Todas con conductor":"Ninguna por ahora",go:()=>navigate("/reservas")},
  {k:"hoy",label:"Hoy",icon:I.wallet,value:usd0(day.cobrado),money:true,sub:`Para Cruise ${usd0(cruise)} · ${day.done} ${plural(day.done,"viaje","viajes")}`,go:()=>navigate("/reportes")},
 ];

 // Needs a person, each with its action right there.
 const done=()=>loadRef.current();
 const att=[];
 for(const t of search){
  const n=t.near,nearTxt=!n?"":n.free===0?"Nadie libre cerca":n.eta_min!=null?`${n.free} ${plural(n.free,"conductor","conductores")} a ${n.eta_min} min`:`${n.free} ${plural(n.free,"conductor libre","conductores libres")} cerca`;
  att.push({key:`s${t.id}`,red:true,icon:I.search,tag:{text:"AHORA",cls:"red"},title:`#${t.id} busca conductor`,sub:[t.rider,t.tier,nearTxt,market==="todos"?t.market:null].filter(Boolean).join(" · "),
   acts:[{label:"Ofrecer",gold:true,go:()=>setDialog({kind:"offer",t,resv:false})},{label:"Avisar a todos",go:()=>setDialog({kind:"notify",t,resv:false})}],order:0});
 }
 for(const r of resNo){const l=left(r);
  att.push({key:`r${r.id}`,red:l<=RED_MS,icon:I.cal,tag:{text:untilTag(l),cls:l<=RED_MS?"soft":""},title:`Reserva #${r.id} sin conductor`,
   sub:[`${r.day} ${shortTime(r.time)}`,r.from&&r.to?`${r.from} → ${r.to}`:r.from||r.to,r.offer_time?`se ofrece sola a las ${shortTime(r.offer_time)}`:null].filter(Boolean).join(" · "),
   acts:[{label:"Avisar",go:()=>setDialog({kind:"notify",t:r,resv:true})},{label:"Ofrecer a…",go:()=>setDialog({kind:"offer",t:r,resv:true,pickFirst:true})}],order:1+Math.max(0,l)/1e10});
 }
 const chats=(data.attention&&data.attention.chats)||[];
 if(chats.length){const c=chats[0];
  att.push({key:"chats",icon:I.chat,title:chats.length===1?`${c.name} espera en soporte`:`${chats.length} personas esperan en soporte`,
   sub:`${chats.length===1?"Esperando":"La más antigua"} hace ${durText((nowMs-Date.parse(c.since))/1000).replace(/ \d+ s$/,"")} · ${chats.length===1?(c.role==="driver"?"conductor":"pasajero"):`${c.name} (${c.role==="driver"?"conductor":"pasajero"})`}`,
   acts:[{label:"Abrir soporte",go:()=>navigate(chats.length===1?`/soporte/chat/${c.chat_id}`:"/soporte")}],order:2});
 }
 const charges=((data.attention&&data.attention.charges)||[]).filter(c=>inM(c.market));
 if(charges.length){const c=charges[0];
  att.push({key:"charges",icon:I.card,title:charges.length===1?`Cobro rechazado · viaje #${c.trip_id}`:`${charges.length} cobros rechazados`,
   sub:[charges.length===1?c.rider:null,`${money(charges.reduce((s,x)=>s+x.amount,0))} sin cobrar`,c.at?ago(nowMs-Date.parse(c.at)).toLowerCase():null].filter(Boolean).join(" · "),
   acts:[{label:charges.length===1?"Ver viaje":`Ver viaje #${c.trip_id}`,go:()=>openTrip(c.trip_id)}],order:4});
 }
 const po=data.attention&&data.attention.payouts;
 if(po)att.push({key:"payout",icon:I.wallet,title:`Pago falló a ${po.drivers} ${plural(po.drivers,"conductor","conductores")}`,sub:[`${money(po.amount)} sin enviar`,po.at?ago(nowMs-Date.parse(po.at)).toLowerCase():null].filter(Boolean).join(" · "),acts:[{label:"Ver pagos",go:()=>navigate("/pagos")}],order:5});
 const vRows=(verif&&!verif.loading&&!verif.error&&verif.rows)||[];
 const vDrivers=vRows.filter(r=>r.role==="driver"&&r.status==="pending").length,vRiders=vRows.filter(r=>r.role==="rider"&&r.status==="pending").length;
 if(vDrivers+vRiders>0)att.push({key:"verif",icon:I.shield,title:`${vDrivers+vRiders} ${plural(vDrivers+vRiders,"verificación pendiente","verificaciones pendientes")}`,sub:[vDrivers?`${vDrivers} ${plural(vDrivers,"conductor","conductores")}`:"",vRiders?`${vRiders} ${plural(vRiders,"pasajero","pasajeros")}`:""].filter(Boolean).join(" · "),acts:[{label:"Revisar",go:()=>navigate("/verificacion")}],order:6});
 att.sort((a,b)=>a.order-b.order);

 // Map: the chosen state, or (Todos) the busier one unless the operator picked.
 const count=m=>(data.drivers||[]).filter(d=>d.market===m).length+allLive.filter(t=>t.market===m).length;
 const area=market==="AL"||market==="FL"?market:(mapPick||(count("FL")>=count("AL")?"FL":"AL"));
 const mapResv=(data.reservations||[]).filter(r=>urgent(r)&&r.pickup);
 const legend=[[GOLD,"Libre"],[BLUE,"A recoger"],[GREEN,"En viaje"],[GREY,"Sin señal"],[RED,"Sin conductor"]];

 const liveRow=t=>{
  const since=t.since?(nowMs-Date.parse(t.since))/1000:0;const eta=t.eta_min;
  const p=t.kind==="wait"?1:eta!=null?Math.min(.97,Math.max(.03,since/(since+eta*60))):0;
  const tz=ZONE[t.market]||ZONE.FL;
  const st=t.kind==="wait"?{b:`Esperando · ${clock(since)}`,s:"en la recogida"}:t.kind==="pickup"?{b:"Yendo a recoger",s:eta!=null?`llega en ${eta} min`:"calculando…"}:{b:"En viaje",s:eta!=null?`llega ${clockAt(nowMs+eta*60e3,tz)}`:"en camino al destino"};
  const who=t.driver||"Conductor",rider=t.rider||"Pasajero";
  return el("button",{key:t.id,type:"button",className:"ch-trip",onClick:()=>openTrip(t.id),title:`Viaje #${t.id}`},
   el("span",{className:"ch-pair"},el(Av,{src:t.rider_photo,name:rider,size:34}),el(Av,{src:t.driver_photo,name:who,size:34})),
   el("span",{className:"ch-tb"},
    el("span",{className:"ch-tn",style:{display:"block"}},t.kind==="ontrip"?`${who} con ${rider}`:`${who} → ${rider}`),
    el("span",{className:"ch-tc",style:{display:"block"}},[market==="todos"?t.market:null,t.from&&t.to?`${t.from} → ${t.to}`:t.from||t.to,t.tier].filter(Boolean).join(" · ")),
    el("span",{className:"ch-prog",style:{display:"block"}},el("i",{style:{width:`${Math.round(p*100)}%`}}))),
   el("span",{className:"ch-tr"},el("b",null,st.b),el("small",null,st.s)));
 };
 const resRow=r=>{
  const chip=r.driver?{t:"ASIGNADA",c:""}:urgent(r)?{t:"SIN CONDUCTOR",c:"soft"}:{t:"EN TABLERO",c:""};
  return el("button",{key:r.id,type:"button",className:"ch-rv",onClick:()=>openTrip(r.id),title:`Reserva #${r.id} · ${r.day} ${r.time}`},
   el("span",{className:"ch-tm"},el("b",null,shortTime(r.time)),el("small",null,[r.day,zoneAbbr(r.time)].filter(Boolean).join(" · "))),
   el(Av,{src:r.rider_photo,name:r.rider||"Pasajero",size:32}),
   el("span",{className:"ch-tb"},el("span",{className:"ch-tn",style:{display:"block"}},[r.rider||`Reserva #${r.id}`,r.tier].filter(Boolean).join(" · ")),
    el("span",{className:"ch-tc",style:{display:"block"}},[market==="todos"?r.market:null,r.from&&r.to?`${r.from} → ${r.to}`:r.from||r.to].filter(Boolean).join(" · "))),
   r.driver?el(Av,{src:r.driver_photo,name:r.driver,size:26}):null,
   el("span",{className:`ch-tag ${chip.c}`,style:{marginRight:0}},chip.t));
 };
 const hoyTitle=market==="todos"?"Hoy":`Hoy en ${AREAS[market].name}`;

 return el("div",{className:"ch-page"},
  el("header",{className:"ch-head"},
   el("div",{className:"ch-titlebox"},
    el("h1",{className:"ch-h1"},greeting(nowMs,zone)),
    el("div",{className:"ch-when"},el("span",null,zoneNow(nowMs,zone)),
     offline?el("span",{className:"ch-live off"},el("span",{className:"ch-pulse"}),"Sin conexión · reintentando"):el("span",{className:"ch-live"},el("span",{className:"ch-pulse"}),"En vivo"))),
   el("div",{className:"ch-hr"},
    el("div",{className:"ch-segs",role:"group","aria-label":"Estado"},[["todos","Todos"],["AL","Alabama"],["FL","Florida"]].map(([id,label])=>el("button",{key:id,type:"button","aria-pressed":market===id,className:market===id?"ch-seg on":"ch-seg",onClick:()=>setMarket(id)},label,el("em",null,String(segCount(id)))))),
    el(SearchBox,{navigate}),
    el("button",{type:"button",className:"ch-btn gold",onClick:()=>navigate("/viajes/nuevo")},el(Icon,{d:I.plus,size:16,sw:2.4}),"Nuevo viaje"))),

  el("section",{className:"ch-kpis","aria-label":"Ahora mismo"},kpis.map(k=>el("button",{key:k.k,type:"button",className:k.red?"ch-kpi red":"ch-kpi",onClick:k.go},
   el("span",{className:"ch-kl"},el("span",{className:"ch-ic",style:k.red?{background:"#FF453A26",color:"#FF7B72"}:undefined},el(Icon,{d:k.icon,size:14,sw:2})),k.label),
   el("span",{className:k.money?"ch-kv money":"ch-kv"},k.value),el("span",{className:"ch-ks"},k.sub),k.extra||null))),

  el("div",{className:"ch-g"},
   el("section",{className:"ch-card","aria-label":"Mapa en vivo"},
    el("div",{className:"ch-ch"},el("h2",null,"Mapa en vivo"),el("span",{className:"ch-csub"},`${AREAS[area].name} · las flechas siguen la calle`),
     market==="todos"?el("div",{className:"ch-segs sm",role:"group","aria-label":"Estado del mapa"},[["AL","Alabama"],["FL","Florida"]].map(([id,label])=>el("button",{key:id,type:"button","aria-pressed":area===id,className:area===id?"ch-seg on":"ch-seg",onClick:()=>setMapPick(id)},label))):null,
     el("button",{type:"button",className:"ch-link",onClick:openMap},"Abrir el mapa completo →")),
    el("div",{className:"ch-mapwrap"},
     el(HomeMap,{area,drivers:data.drivers||[],live:allLive,heat:data.heat||[],resv:mapResv,layers,skewRef,onTrip:openTrip,onDriver:openDriver}),
     el("div",{className:"ch-ov tl"},[["drivers","Conductores"],["trips","Viajes"],["heat","Demanda"],["zones","Zonas"]].map(([k,label])=>el("button",{key:k,type:"button","aria-pressed":layers[k],className:layers[k]?"ch-chip on":"ch-chip",onClick:()=>setLayers(l=>Object.assign({},l,{[k]:!l[k]}))},label))),
     el("div",{className:"ch-ov bl","aria-label":"Leyenda"},legend.map(([c,label])=>el("span",{key:label,className:"ch-chip leg",title:label==="Sin señal"?"Su app no manda ubicación hace más de 3 min (teléfono bloqueado, app cerrada o sin conexión)":undefined},el("i",{style:{background:c}}),label))),
     el("button",{type:"button",className:"ch-mfull",onClick:openMap},el(Icon,{d:I.expand,size:13,sw:2.2}),"Pantalla completa"))),

   el("section",{className:"ch-card","aria-label":"Necesita atención"},
    el("div",{className:"ch-ch"},el("h2",null,"Necesita atención"),att.length?el("span",{className:"ch-cnt"},String(att.length)):null),
    att.length?el("div",{className:"ch-att"},att.map(a=>el("div",{key:a.key,className:a.red?"ch-a red":"ch-a"},
     el("span",{className:"ch-ic"},el(Icon,{d:a.icon,size:18})),
     el("div",{className:"ch-ab"},
      el("div",{className:"ch-at"},a.tag?el("span",{className:`ch-tag ${a.tag.cls}`},a.tag.text):null,a.title),
      a.sub?el("div",{className:"ch-as"},a.sub):null,
      el("div",{className:"ch-acts"},a.acts.map(x=>el("button",{key:x.label,type:"button",className:x.gold?"ch-btn sm gold":"ch-btn sm",onClick:x.go},x.label))))))):
    el("div",{className:"ch-empty"},el("span",{className:"ch-ic",style:{width:40,height:40,borderRadius:12}},el(Icon,{d:I.check,size:22,sw:2.4})),el("b",null,"Todo al día"),el("span",null,"Aquí sale solo lo que necesita una persona: viajes y reservas sin conductor, gente esperando en soporte, pagos y cobros fallidos, verificaciones.")))),

  el("div",{className:"ch-g3"},
   el("section",{className:"ch-card","aria-label":"Viajes en vivo"},
    el("div",{className:"ch-ch"},el("h2",null,"En vivo"),el("span",{className:"ch-cnt"},String(moving.length)),el("button",{type:"button",className:"ch-link",onClick:()=>navigate("/viajes")},"Ver todos los viajes →")),
    moving.length?el("div",null,moving.slice(0,8).map(liveRow)):el("div",{className:"ch-quiet"},"No hay viajes en curso ahora.")),
   el("section",{className:"ch-card","aria-label":"Próximas reservas"},
    el("div",{className:"ch-ch"},el("h2",null,"Próximas reservas"),el("span",{className:"ch-csub"},"24 h"),el("button",{type:"button",className:"ch-link",onClick:()=>navigate("/reservas")},"Ver todas →")),
    res.length?el("div",null,res.slice(0,6).map(resRow)):el("div",{className:"ch-quiet"},"Sin reservas en las próximas 24 horas.")),
   el("section",{className:"ch-card","aria-label":hoyTitle},
    el("div",{className:"ch-ch"},el("h2",null,hoyTitle),el("span",{className:"ch-csub"},"desde la medianoche")),
    el("div",{className:"ch-money"},
     el("div",{className:"ch-hours",role:"img","aria-label":`Viajes por hora desde la medianoche: ${hours.reduce((s,v)=>s+v,0)} en total`},day.hours.map((v,h)=>h>nowHour?el("i",{key:h,className:"later",style:{height:"3px"}}):el("i",{key:h,className:h===nowHour?"now":"",title:`${hrName(h)}: ${v} ${plural(v,"viaje","viajes")}${h===nowHour?" (ahora)":""}`,style:{height:`${Math.round(6+v/hMax*52)}px`}}))),
     el("div",{className:"ch-hx"},el("span",null,"12 AM"),el("span",null,"viajes por hora"),el("span",null,"11 PM")),
     el("div",{className:"ch-mrow"},el("span",null,"Cobrado"),el("b",null,money(day.cobrado))),
     el("div",{className:"ch-mrow"},el("span",null,"A conductores"),el("b",null,money(day.cond))),
     el("div",{className:"ch-mrow"},el("span",null,"Para Cruise"),el("b",null,money(cruise))),
     el("div",{className:"ch-mrow"},el("span",null,"Terminados · cancelados"),el("b",null,`${day.done} · ${day.canc}`))))),

  dialog&&dialog.kind==="offer"?el(OfferDialog,{t:dialog.t,resv:dialog.resv,pickFirst:dialog.pickFirst,onClose:()=>setDialog(null),toast:setToastMsg,done}):null,
  dialog&&dialog.kind==="notify"?el(NotifyDialog,{t:dialog.t,resv:dialog.resv,onClose:()=>setDialog(null),toast:setToastMsg,done}):null,
  toastMsg?el("div",{className:"ch-toast",role:"status"},toastMsg):null);
}

export{HomeShell};
