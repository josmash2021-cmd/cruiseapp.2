/*! guard-pin panel_reservations_board: Reservas estilo Lyft (dueño 2026-11-18, dibujo https://claude.ai/artifact/3PRGKiMqbLtYVhYC8DdG5H) - chunk escrito a mano, sin fuente React (CLAUDE.md #30). Números arriba, pestañas Próximas / Sin conductor / Con conductor / Por aprobar VIP / En curso / Completadas / Canceladas, la lista por el día del lugar de recogida (#68) y el detalle a la derecha (en teléfono, hoja abajo). Datos: GET /admin/reservations/board cada 10 s con la pestaña a la vista. Acciones = endpoints de siempre: avisar / ofrecer = POST /admin/trips/{id}/reassign (#88), cambiar hora = POST /admin/trips/{id}/reschedule, cancelar = POST /admin/trips/{id}/cancel (al conductor de una reserva no le llega nada, #44). Si este chunk falla se ve la página de antes. */
/*! guard-pin panel_reservations_modern: Reservas moderna (dueño 2026-12-14, diseño aprobado panel_redesign/reservas): 5 números (Sin conductor, Con conductor, Por aprobar VIP, Hoy, Aeropuerto o puerto), la línea de las próximas 36 horas (eje en hora de Miami, un carril por estado, un punto por reserva con la foto del pasajero y el color de su estado), tarjetas con la hora grande + "Sale en …", la foto de la categoría (/static/tiers, la de la app), las fotos reales (cara centrada, #87; iniciales solo sin foto), recogida → destino con aeropuerto / puerto como los escribe la app (#85, #134), precio + pago y el estado. Las horas de "Se ofrece sola" / "Debe conectarse antes de" / "Sale cuando le toque" son las del servidor (#103). */
import{r as React,j as J,y as useNavigate}from"./vendor-react-DprhJQz-.js";
import{W as apiGet,L as apiPost}from"./index-CuQT_62K.js";
import{Modal,CallModal,ensureCss as ensureProfileCss}from"./user-profile-Cruise2026.js";

function el(type,props,...kids){
 const p=Object.assign({},props||{});const key=p.key;delete p.key;
 const c=kids.filter(k=>k!==undefined);
 if(c.length===1)p.children=c[0];else if(c.length>1)p.children=c;
 return c.length>1?J.jsxs(type,p,key):J.jsx(type,p,key);
}

const RouteMap=React.lazy(()=>import("./trip-route-map-Cruise2026.js").then(m=>({default:m.TripRouteMap})));
const warn=(...a)=>{try{console.warn("[Reservations]",...a)}catch{}};

const CSS=`
.rv-page{display:flex;flex-direction:column;gap:14px;color:#E9E9EE;min-width:0;container-type:inline-size;container-name:rv}
.rv-top{display:flex;align-items:flex-end;justify-content:space-between;gap:12px;flex-wrap:wrap}
.rv-top h1{margin:0;font-size:26px;font-weight:800;line-height:1.2;letter-spacing:-.01em}
.rv-top p{margin:2px 0 0;font-size:13.5px;color:#8B8B96}
.rv-tools{display:flex;gap:10px;align-items:center;flex-wrap:wrap;min-width:0}
.rv-seg{display:inline-flex;background:#121218;border:1px solid #22222A;border-radius:12px;padding:3px;gap:2px;max-width:100%;overflow-x:auto;scrollbar-width:none;box-sizing:border-box}
.rv-seg::-webkit-scrollbar{display:none}
.rv-seg button{border:0;background:transparent;color:#A3A3B0;cursor:pointer;white-space:nowrap;font-family:inherit;font-size:13px;font-weight:600;line-height:1.45;padding:6px 12px;border-radius:9px}
.rv-seg button:hover{color:#fff}
.rv-seg button.on{background:#26262F;color:#fff;box-shadow:inset 0 1px 0 rgba(255,255,255,.06)}
.rv-seg button em{font-style:normal;color:#6F6F7A;font-weight:600;margin-left:5px}
.rv-seg button.on em{color:#E8C547}
.rv-seg button.hot:not(.on) em{color:#FF7B72}
.rv-search{display:flex;align-items:center;gap:8px;height:38px;padding:0 12px;border-radius:11px;background:#121218;border:1px solid #22222A;width:250px;max-width:100%;box-sizing:border-box;color:#6F6F7A}
.rv-search input{flex:1;min-width:0;background:transparent;border:0;outline:0;color:#E9E9EE;font-family:inherit;font-size:13px}
.rv-search input::placeholder{color:#6F6F7A}
.rv-btn{height:38px;padding:0 14px;border-radius:11px;border:1px solid #2A2A33;background:#16161C;color:#E9E9EE;font-family:inherit;font-size:13px;font-weight:700;display:inline-flex;align-items:center;justify-content:center;gap:7px;cursor:pointer;white-space:nowrap;box-sizing:border-box;min-width:0}
.rv-btn:hover{border-color:#3A3A45}
.rv-btn:disabled{opacity:.5;cursor:default}
.rv-btn.gold{background:#E8C547;color:#16130A;border-color:#E8C547}
.rv-btn.red{background:rgba(255,69,58,.12);color:#FF6B61;border-color:rgba(255,69,58,.33)}
.rv-btn.wide{width:100%}
.rv-btn svg{flex:none}
.rv-kpis{display:grid;grid-template-columns:repeat(auto-fit,minmax(158px,1fr));gap:12px}
.rv-kpi{background:#14141A;border:1px solid #1F1F27;border-radius:16px;padding:10px 15px;text-align:left;font-family:inherit;color:#E9E9EE;cursor:pointer;min-width:0;display:block;box-sizing:border-box}
.rv-kpi:hover{border-color:#2A2A33}
.rv-kpi.hot{border-color:rgba(255,69,58,.33);background:linear-gradient(180deg,#22100F,#14141A)}
.rv-kpi .l{color:#8B8B96;font-size:12px;font-weight:600;display:flex;gap:6px;align-items:center;white-space:nowrap}
.rv-kpi .v{font-size:25px;font-weight:800;margin-top:2px;letter-spacing:-.01em;line-height:1.3}
.rv-kpi .s{color:#6F6F7A;font-size:12px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.rv-kpi.skel{height:84px;cursor:default}
.rv-dot{width:8px;height:8px;border-radius:50%;display:inline-block;flex:none}
.rv-cols{display:grid;grid-template-columns:minmax(0,1fr) 392px;gap:16px;align-items:start}
.rv-cols.one{grid-template-columns:minmax(0,1fr)}
.rv-listcol{min-width:0;container-type:inline-size;container-name:rvl}
.rv-tabs{margin-bottom:12px;display:flex}
.rv-tl{background:#14141A;border:1px solid #1F1F27;border-radius:18px;padding:12px 16px 10px;margin-bottom:12px;position:relative}
.rv-tlh{display:flex;align-items:center;justify-content:space-between;gap:6px 14px;margin-bottom:6px;flex-wrap:wrap}
.rv-tlh>b{font-size:14px;font-weight:700}
.rv-tlh>b span{color:#8B8B96;font-weight:500;font-size:12px}
.rv-lg{display:flex;gap:14px;font-size:11.5px;color:#A3A3B0;flex-wrap:wrap}
.rv-lg span{display:flex;gap:6px;align-items:center;white-space:nowrap}
.rv-lg i{width:16px;height:7px;border-radius:4px;display:inline-block}
.rv-tlb{position:relative}
.rv-tlb>svg{position:absolute;left:0;top:0;overflow:visible}
.rv-tlempty{position:absolute;left:72px;right:16px;top:44%;text-align:center;font-size:12.5px;color:#6F6F7A}
.rv-tdot{position:absolute;width:30px;height:30px;border-radius:50%;padding:0;border:0;background:transparent;cursor:pointer;display:grid;place-items:center;z-index:2}
.rv-tdot .rv-av{box-shadow:0 0 0 2px #0B0B0F,0 0 0 4.5px var(--ring);transition:transform .15s}
.rv-tdot:hover .rv-av,.rv-tdot:focus-visible .rv-av{transform:scale(1.12)}
.rv-tdot:focus-visible{outline:none}
.rv-tdot em{position:absolute;right:-7px;top:-7px;min-width:16px;height:16px;border-radius:8px;background:#26262F;border:1.5px solid #0B0B0F;color:#fff;font-style:normal;font-size:9.5px;font-weight:800;display:grid;place-items:center;padding:0 3px;box-sizing:border-box}
.rv-tlab{position:absolute;transform:translateX(-50%);font-size:11px;font-weight:800;white-space:nowrap;color:#D4D4DC;pointer-events:none;z-index:1}
.rv-tlab.sel{color:#E8C547}
.rv-day{font-size:11px;letter-spacing:.08em;color:#8B8B96;font-weight:700;margin:6px 2px 8px;display:flex;align-items:center;gap:6px;text-transform:uppercase}
.rv-day::after{content:"";flex:1;height:1px;background:#1F1F27;margin-left:4px}
.rv-day b{color:#E8C547;font-weight:700}
.rv-card{background:#14141A;border:1px solid #1F1F27;border-radius:16px;padding:10px 14px 10px 12px;margin:0 0 8px;display:grid;grid-template-columns:136px 84px minmax(0,1fr) 226px;gap:14px;align-items:center;width:100%;box-sizing:border-box;text-align:left;font-family:inherit;color:#E9E9EE;cursor:pointer}
.rv-card:hover{border-color:#2A2A33}
.rv-card:focus-visible{outline:2px solid #E8C547;outline-offset:2px}
.rv-card.sel{border-color:rgba(232,197,71,.6);background:linear-gradient(90deg,#1C1810,#14141A 45%);box-shadow:0 0 0 1px rgba(232,197,71,.15)}
.rv-card.flash{animation:rv-fl 1.6s ease-out}
@keyframes rv-fl{0%{box-shadow:0 0 0 2px rgba(232,197,71,.55)}100%{box-shadow:0 0 0 0 rgba(232,197,71,0)}}
.rv-when{min-width:0}
.rv-t{font-size:19px;font-weight:800;letter-spacing:-.01em;white-space:nowrap;line-height:1.3}
.rv-t small{font-size:11px;color:#8B8B96;font-weight:700;margin-left:3px}
.rv-cd{margin-top:4px;display:inline-flex;gap:5px;align-items:center;font-size:11.5px;font-weight:700;color:#D4D4DC;background:rgba(255,255,255,.04);border-radius:8px;padding:2px 7px;white-space:nowrap;max-width:100%;overflow:hidden;text-overflow:ellipsis;box-sizing:border-box}
.rv-cd.hot{color:#FF9A92;background:rgba(255,69,58,.11)}
.rv-tiermini{display:none}
.rv-cv{display:flex;flex-direction:column;align-items:center;min-width:0}
.rv-car{position:relative;display:grid;place-items:center;flex:none}
.rv-car::before{content:"";position:absolute;inset:18% 4% 8%;background:radial-gradient(closest-side,rgba(58,58,72,.67),transparent);border-radius:50%}
.rv-car img{position:relative;width:100%;display:block;filter:drop-shadow(0 6px 6px rgba(0,0,0,.5)) brightness(1.18)}
.rv-tag{font-size:10px;font-weight:800;letter-spacing:.06em;color:#A3A3B0;white-space:nowrap;text-transform:uppercase}
.rv-mid{min-width:0}
.rv-rt{display:grid;grid-template-columns:12px minmax(0,1fr);gap:1px 9px;align-items:center;font-size:13px}
.rv-rt i{width:10px;height:10px;border-radius:50%;border:2.5px solid #fff;box-sizing:border-box}
.rv-rt i.a{border-color:#E8C547}
.rv-rt span{white-space:nowrap;overflow:hidden;text-overflow:ellipsis;min-width:0}
.rv-rt b{font-weight:700}
.rv-rt em{font-style:normal;color:#7D7D88;margin-left:6px;font-size:12px}
.rv-ppl{display:flex;gap:12px;margin-top:7px;align-items:center;min-width:0}
.rv-w{display:flex;gap:7px;align-items:center;font-size:12.5px;white-space:nowrap;min-width:0}
.rv-w b{font-weight:700}
.rv-w.red b{color:#FF7B72}
.rv-w.gold{color:#E8C547;font-weight:700}
.rv-arrow{color:#4A4A55;display:flex;flex:none}
.rv-nodrv{width:26px;height:26px;border-radius:50%;border:1.6px dashed rgba(255,69,58,.6);display:grid;place-items:center;color:#FF7B72;font-weight:800;font-size:11px;flex:none;box-sizing:border-box}
.rv-nodrv.vip{border-color:rgba(232,197,71,.6);color:#E8C547}
.rv-star{color:#E8C547;display:inline-flex;align-items:center;gap:2px;font-weight:700;flex:none}
.rv-end{text-align:right;min-width:0}
.rv-pr{font-size:16px;font-weight:800;margin-top:6px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.rv-pr small{font-size:11.5px;color:#8B8B96;font-weight:600;margin-right:7px}
.rv-nt{font-size:11.5px;color:#8B8B96;margin-top:4px;line-height:1.3}
.rv-cut{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;min-width:0}
.rv-pill{font-size:11.5px;font-weight:700;border-radius:20px;padding:3px 9px;display:inline-flex;gap:6px;align-items:center;white-space:nowrap;max-width:100%;box-sizing:border-box;overflow:hidden;text-overflow:ellipsis}
.rv-pill.red{color:#FF7B72;background:rgba(255,69,58,.13)}.rv-pill.red .rv-dot{background:#FF453A}
.rv-pill.green{color:#5BD879;background:rgba(52,199,89,.12)}.rv-pill.green .rv-dot{background:#34C759}
.rv-pill.gold{color:#E8C547;background:rgba(232,197,71,.13)}.rv-pill.gold .rv-dot{background:#E8C547}
.rv-pill.vip{color:#E8C547;background:rgba(232,197,71,.1);box-shadow:inset 0 0 0 1px rgba(232,197,71,.33)}.rv-pill.vip .rv-dot{background:#E8C547}
.rv-pill.blue{color:#6CA2FF;background:rgba(59,130,246,.13)}.rv-pill.blue .rv-dot{background:#3B82F6}
.rv-pill.gray{color:#A3A3B0;background:rgba(255,255,255,.05)}.rv-pill.gray .rv-dot{background:#8B8B96}
.rv-av{border-radius:50%;overflow:hidden;flex:none;display:flex;align-items:center;justify-content:center;position:relative;font-weight:800;color:#14141A;box-sizing:border-box}
.rv-av img{width:100%;height:100%;object-fit:cover;display:block;max-width:none}
.rv-av img.face{position:absolute;height:auto;object-fit:fill}
.rv-empty{padding:28px 18px;color:#8B8B96;font-size:14px;background:#14141A;border:1px solid #1F1F27;border-radius:16px}
.rv-skel{height:84px;margin:0 0 8px;border-radius:16px;background:linear-gradient(90deg,#16161C,#1D1D25,#16161C);background-size:200% 100%;animation:rv-sk 1.2s infinite linear}
@keyframes rv-sk{to{background-position:-200% 0}}
.rv-det{background:#14141A;border:1px solid #1F1F27;border-radius:18px;padding:14px;box-sizing:border-box;position:sticky;top:12px;max-height:calc(100vh - 24px);overflow-y:auto;display:flex;flex-direction:column;gap:10px;min-width:0;scrollbar-width:thin}
.rv-dhd{display:flex;justify-content:space-between;align-items:flex-start;gap:10px}
.rv-dk{color:#8B8B96;font-size:12px;font-weight:700;letter-spacing:.02em;text-transform:uppercase}
.rv-det h2{margin:0;font-size:22px;font-weight:800;letter-spacing:-.01em;line-height:1.3}
.rv-dsub{display:flex;gap:8px;align-items:center;margin-top:3px;flex-wrap:wrap}
.rv-dsub b{font-size:13px;font-weight:700}
.rv-dsub b.hot{color:#FF9A92}
.rv-dico{display:flex;gap:6px;flex:none}
.rv-ico{width:30px;height:30px;border-radius:9px;border:1px solid #2A2A33;background:#17171E;display:grid;place-items:center;color:#CFCFD8;cursor:pointer;padding:0;flex:none}
.rv-ico:hover{border-color:#3A3A45;color:#fff}
.rv-mapb{height:124px;border-radius:14px;overflow:hidden;border:1px solid #262630;background:#0F1626;pointer-events:none;flex:none}
.rv-mapb .trm{height:124px;border-radius:0;border:0}
.rv-mapb .mapboxgl-ctrl-top-right{display:none}
.rv-rails{display:grid;grid-template-columns:14px minmax(0,1fr);gap:0 10px;font-size:13px}
.rv-rails i{display:block}
.rv-rails i.a,.rv-rails i.b{width:11px;height:11px;border-radius:50%;border:3px solid #E8C547;margin-top:3px;box-sizing:border-box}
.rv-rails i.b{border-color:#fff}
.rv-rails i.vl{width:2px;background:linear-gradient(#E8C547,#fff);margin:3px 0 3px 4.5px;height:16px}
.rv-rails b{font-weight:700;display:block;overflow-wrap:anywhere}
.rv-rails small{display:block;color:#7D7D88;font-size:11.5px;overflow-wrap:anywhere}
.rv-chips{display:flex;gap:6px;align-items:center;flex-wrap:wrap}
.rv-chip{font-size:11px;font-weight:700;border-radius:7px;padding:3px 7px;background:#1F1F27;color:#C9C9D2;white-space:nowrap}
.rv-chip.gold{background:rgba(232,197,71,.14);color:#E8C547}
.rv-who{display:flex;gap:10px;align-items:center;padding:8px 10px;border-radius:14px;background:rgba(255,255,255,.024);border:1px solid rgba(255,255,255,.05)}
.rv-who>div{flex:1;min-width:0}
.rv-who b{display:block;font-size:14px;font-weight:700;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.rv-who small{display:flex;gap:5px;align-items:center;font-size:12px;color:#8B8B96;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.rv-who small.on{color:#5BD879}
.rv-who .nm{display:flex;align-items:center;gap:8px;min-width:0}
.rv-who .nm b{min-width:0}
.rv-plate{display:inline-flex;align-items:center;gap:5px;font-family:ui-monospace,Consolas,monospace;font-size:11px;font-weight:700;line-height:1;letter-spacing:.06em;color:#E9E9EE;background:#1C1C24;border:1px solid #2E2E38;border-radius:6px;padding:3px 6px;white-space:nowrap;flex:none}
.rv-plate i{font-style:normal;font-family:inherit;font-size:9px;font-weight:800;color:#16130A;background:#CFCFD8;border-radius:3px;padding:1px 3px;letter-spacing:0}
.rv-vip{background:rgba(232,197,71,.08);border:1px solid rgba(232,197,71,.45);border-radius:14px;padding:11px 12px;display:flex;flex-direction:column;gap:8px}
.rv-vip b{color:#E8C547;font-size:13.5px}
.rv-vip small{color:#E9D99A;font-size:12px;line-height:1.45}
.rv-steps .h{font-size:10.5px;letter-spacing:.08em;color:#7D7D88;font-weight:700;margin-bottom:6px}
.rv-st{display:grid;grid-template-columns:20px minmax(0,1fr) auto;gap:0 10px;align-items:start;padding:4px 0;font-size:13px;position:relative}
.rv-st .c{width:16px;height:16px;border-radius:50%;display:grid;place-items:center;margin-top:1px;position:relative;z-index:1;box-sizing:border-box}
.rv-st.done .c{background:#34C759;color:#062}
.rv-st.next .c{background:#0B0B0F;border:2.5px solid #E8C547;box-shadow:0 0 0 4px rgba(232,197,71,.13)}
.rv-st.later .c{background:#0B0B0F;border:2px solid #3A3A45}
.rv-st small{display:block;color:#7D7D88;font-size:11.5px}
.rv-st .w{color:#A3A3B0;font-size:12px;white-space:nowrap}
.rv-st.next .w{color:#E8C547;font-weight:700}
.rv-st.later{color:#A3A3B0}
.rv-st::before{content:"";position:absolute;left:7px;top:20px;bottom:-6px;width:2px;background:#26262F}
.rv-st:last-child::before{display:none}
.rv-acts{display:flex;flex-direction:column;gap:7px}
.rv-acts>div{display:flex;gap:7px}
.rv-acts .rv-btn{font-size:12px;padding:0 10px;height:40px;gap:6px}
.rv-pick{display:flex;flex-direction:column;gap:6px;max-height:360px;overflow-y:auto}
.rv-pick button{display:flex;align-items:center;gap:10px;padding:9px 12px;border-radius:12px;border:1px solid rgba(255,255,255,.08);background:#14141A;color:#F4F4F5;font-family:inherit;text-align:left;cursor:pointer}
.rv-pick button.on{border-color:#E8C547;background:#221F14}
.rv-pick button:disabled{opacity:.5;cursor:not-allowed}
.rv-pick button>div{flex:1;min-width:0}
.rv-pick b{display:block;font-size:13.5px;font-weight:600}
.rv-pick small{display:block;font-size:12px;color:#A1A1AA}
.rv-odot{width:9px;height:9px;border-radius:50%;flex:none;background:#6B6B75}
.rv-odot.on{background:#3DD68C}
.rv-input{width:100%;box-sizing:border-box;height:38px;border-radius:12px;border:1px solid rgba(255,255,255,.12);background:#14141A;color:#fff;padding:0 12px;font-family:inherit;font-size:13px;outline:0;color-scheme:dark}
.rv-two{display:grid;grid-template-columns:1fr 1fr;gap:10px}
.rv-two label{display:flex;flex-direction:column;gap:6px;font-size:12px;color:#A1A1AA;font-weight:600}
.rv-toast{position:fixed;left:50%;bottom:24px;transform:translateX(-50%);z-index:80;background:#24242C;border:1px solid rgba(255,255,255,.1);border-radius:999px;padding:10px 18px;font-size:13.5px;color:#fff;box-shadow:0 12px 30px rgba(0,0,0,.45);max-width:calc(100vw - 32px);box-sizing:border-box}
.rv-det.sheet{position:fixed;left:0;right:0;bottom:0;top:auto;max-width:none;max-height:86vh;z-index:58;border-radius:20px 20px 0 0;padding:16px max(16px,env(safe-area-inset-right)) calc(18px + env(safe-area-inset-bottom)) max(16px,env(safe-area-inset-left));box-shadow:0 -18px 40px rgba(0,0,0,.5)}
.rv-shade{position:fixed;inset:0;z-index:57;background:rgba(0,0,0,.55)}
@container rv (max-width:640px){.rv-kpis{grid-template-columns:repeat(2,minmax(0,1fr))}.rv-search{width:100%}.rv-tools{width:100%}.rv-tools>.rv-seg{flex:1 1 auto}}
@media (max-width:1023px){.rv-seg button{min-height:40px}.rv-search{height:42px}.rv-search input{align-self:stretch}.rv-btn{height:40px}.rv-ico{width:40px;height:40px}.rv-tdot::before{content:"";position:absolute;inset:-5px;border-radius:50%}}
@container rvl (max-width:800px){
 .rv-card{grid-template-columns:136px minmax(0,1fr) 176px;gap:12px}
 .rv-cv{display:none}
 .rv-cd svg{display:none}
 .rv-pr small{display:none}
 .rv-tiermini{display:block;margin-top:5px;font-size:10px;font-weight:800;letter-spacing:.06em;color:#A3A3B0;text-transform:uppercase}
 .rv-t{font-size:17px}
}
@container rvl (max-width:560px){
 .rv-card{grid-template-columns:minmax(0,1fr) auto;grid-template-areas:"when end" "mid mid";row-gap:10px}
 .rv-when{grid-area:when}.rv-mid{grid-area:mid}.rv-end{grid-area:end}
 .rv-nt{display:none}
 .rv-tl{display:none}
}
@media (prefers-reduced-motion:reduce){.rv-card.flash,.rv-skel{animation:none}.rv-tdot .rv-av{transition:none}}
`;
function ensureCss(){if(typeof document==="undefined"||document.getElementById("rv-css"))return;const s=document.createElement("style");s.id="rv-css";s.textContent=CSS;document.head.appendChild(s)}

// Line icons of the approved drawing.
const PATHS={
 clock:'<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
 ext:'<path d="M14 4h6v6M20 4l-9 9M18 14v6H4V6h6"/>',
 x:'<path d="M6 6l12 12M18 6L6 18"/>',
 phone:'<path d="M5 4h4l2 5-2.5 1.5a11 11 0 005 5L15 13l5 2v4a1 1 0 01-1 1A16 16 0 014 5a1 1 0 011-1z"/>',
 msg:'<path d="M4 5h16v11H9l-5 4z"/><path d="M8 9.5h8M8 12.5h5"/>',
 send:'<path d="M21 3L10 14M21 3l-7 18-4-7-7-4z"/>',
 user:'<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0116 0"/>',
 layers:'<path d="M12 3l9 5-9 5-9-5z"/><path d="M3 13l9 5 9-5"/>',
 plus:'<path d="M12 5v14M5 12h14"/>',
 search:'<circle cx="11" cy="11" r="6.5"/><path d="M20 20l-4.2-4.2"/>',
 check:'<path d="M5 12.5l4.5 4.5L19 7.5"/>',
 chev:'<path d="M9 6l6 6-6 6"/>',
 plane:'<path d="M10 13L3 11l1-2 7 1 4-6h2l-2 7 4 1 1-2h2l-1 4-1 4h-2l-1-2-4 1 2 7h-2l-4-6-7 1-1-2 7-2"/>',
};
function Ico({n,size=15,sw=1.8}){return el("svg",{width:size,height:size,viewBox:"0 0 24 24",fill:"none",stroke:"currentColor",strokeWidth:n==="check"?3.2:sw,strokeLinecap:"round",strokeLinejoin:"round","aria-hidden":"true",focusable:"false",dangerouslySetInnerHTML:{__html:PATHS[n]||""}})}
const STAR='<path d="M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1-4.4-4.3 6.1-.9z"/>';
const Stars=({v})=>el("span",{className:"rv-star"},el("svg",{width:11,height:11,viewBox:"0 0 24 24",fill:"currentColor","aria-hidden":"true",dangerouslySetInnerHTML:{__html:STAR}}),Number(v).toFixed(1));

const TABS=[["proximas","Próximas"],["sin_conductor","Sin conductor"],["con_conductor","Con conductor"],["por_aprobar","Por aprobar VIP"],["en_curso","En curso"],["completadas","Completadas"],["canceladas","Canceladas"]];
const UPCOMING=["sin_conductor","con_conductor","por_aprobar"];
const MARKETS=[["all","Todos"],["AL","Alabama"],["FL","Florida"]];
const EMPTY={proximas:"No hay reservas por delante.",sin_conductor:"Todas las reservas tienen conductor.",con_conductor:"Ninguna reserva tiene conductor todavía.",por_aprobar:"Ningún VIP espera tu aprobación.",en_curso:"Ninguna reserva está en curso ahora.",completadas:"Ninguna reserva se completó en los últimos 30 días.",canceladas:"Ninguna reserva se canceló en los últimos 30 días."};
const RING={red:"#FF453A",green:"#34C759",gold:"#E8C547",vip:"#E8C547",blue:"#3B82F6",gray:"#8B8B96"};
const AV=["#FCD34D","#93C5FD","#86EFAC","#F9A8D4","#FDBA74","#C4B5FD","#A5F3FC","#FCA5A5","#BEF264","#FDE68A"];
const avBg=k=>AV[Math.abs(Number(k)||String(k||"").length)%AV.length];
const initials=n=>String(n||"").replace(/\./g,"").split(/\s+/).filter(Boolean).slice(0,2).map(s=>s[0].toUpperCase()).join("")||"?";
const money=v=>"$"+Number(v||0).toLocaleString("en-US",{minimumFractionDigits:2,maximumFractionDigits:2});
const plural=(n,one,many)=>`${n} ${n===1?one:many}`;
const clockOf=w=>String(w&&w.time||"").replace(/\s+[A-Z]{2,5}$/,"");
const TIER_KEYS=["standard","compact","electric_pro","premium","vip"];
// "Hyatt Regency Pier 66, 2301 SE 17th St, Fort Lauderdale, FL 33316, USA" -> "2301 SE 17th St, Fort Lauderdale, FL"
function shortAddr(a,label){let s=String(a||"").trim().replace(/,\s*(USA|US|United States|Estados Unidos)$/i,"").replace(/\s+\d{5}(-\d{4})?$/,"");const l=String(label||"").trim();if(l&&s.toLowerCase().startsWith(l.toLowerCase()+","))s=s.slice(l.length+1).trim();return s.toLowerCase()===l.toLowerCase()?"":s}
const cityOnly=c=>String(c||"").replace(/,\s*[A-Z]{2}$/,"");
const memo={tab:"proximas",market:"all",data:{}};
try{memo.market=localStorage.getItem("cruise-resv-market")||"all";memo.tab=localStorage.getItem("cruise-resv-tab")||"proximas"}catch{}
if(!TABS.some(([t])=>t===memo.tab))memo.tab="proximas";
if(!MARKETS.some(([m])=>m===memo.market))memo.market="all";

function dur(m){m=Math.max(0,Math.round(m));if(m<60)return`${m} min`;if(m<1440){const h=Math.floor(m/60),mm=m%60;return mm?`${h} h ${mm} min`:`${h} h`}const d=Math.floor(m/1440),h=Math.floor(m%1440/60);return h?`${d} d ${h} h`:`${d} d`}
// [text, hot] — "Sale en 1 h 53 min" until the pickup; red while nobody has it and it is < 3 h away.
function countdown(r,now){
 if(r.kind==="en_curso")return["En curso",false];
 if(r.kind==="completadas"||r.kind==="canceladas")return[r.pickup_day||"",false];
 const t=Date.parse(r.pickup_at||"");if(!isFinite(t))return["",false];
 const m=(t-now)/6e4,open=!r.driver;
 if(m>=1)return[`Sale en ${dur(m)}`,open&&m<180];
 if(m>-1)return["Sale ahora",open];
 return[`Pasó hace ${dur(-m)}`,open];
}
const chipOf=r=>r.chip||{text:r.pill.text==="Por aprobar"?"Por aprobar VIP":r.pill.text,tone:r.vip_pending?"vip":r.pill.tone};
const sig=r=>[r.kind,r.status,r.pickup_at,r.driver?r.driver.id+":"+r.driver.online:"",r.target?r.target.id:"",r.pill&&r.pill.text,r.vip_pending?1:0].join("|");
const errText=e=>{const m=e instanceof Error?e.message:String(e||"");return m||"No se pudo completar"};

// Where the face is in the photo (services/photo_face.py, rule #87): zoom so
// the face fills ~45 % of the circle; no face known = centred as always.
function faceBox(f){if(!f||!(f.s>0)||!(f.ar>0))return null;let k=1/(f.s*2.2);k=Math.min(8,Math.max(k,1,1/f.ar));const H=k*f.ar;const left=Math.min(0,Math.max(1-k,0.5-f.cx*k)),top=Math.min(0,Math.max(1-H,0.46-f.cy*H));return{width:`${k*100}%`,left:`${left*100}%`,top:`${top*100}%`}}
function Avatar({p,size}){
 const photo=p&&p.photo||null;
 const[bad,setBad]=React.useState(false);
 React.useEffect(()=>setBad(false),[photo]);
 const show=!!photo&&!bad,box=show?faceBox(p.photo_face):null;
 return el("span",{className:"rv-av",style:{width:size,height:size,fontSize:Math.round(size*.36),background:show?"#24242C":avBg(p&&(p.id||p.name))},"aria-hidden":"true"},
  show?el("img",{src:photo,alt:"",loading:"lazy",decoding:"async",referrerPolicy:"no-referrer",className:box?"face":undefined,style:box||undefined,onError:()=>{warn(`la foto de ${p&&p.id?"#"+p.id:p&&p.name||"alguien"} no cargó`);setBad(true)}}):initials(p&&p.name));
}
function CarImg({k,w}){
 const key=TIER_KEYS.includes(k)?k:"standard";
 const[bad,setBad]=React.useState(false);
 React.useEffect(()=>setBad(false),[key]);
 return el("span",{className:"rv-car",style:{width:w,height:Math.round(w*.5)},"aria-hidden":"true"},bad?null:el("img",{src:`/static/tiers/${key}.png`,alt:"",loading:"lazy",decoding:"async",onError:()=>{warn(`no cargó la foto de la categoría ${key}`);setBad(true)}}));
}
const driverP=r=>r.driver?{id:r.driver.id,name:r.driver.name,photo:r.driver_more&&r.driver_more.photo,photo_face:r.driver_more&&r.driver_more.photo_face}:null;

function Kpis({k,setTab,now}){
 if(!k)return el("div",{className:"rv-kpis"},[0,1,2,3,4].map(i=>el("div",{key:i,className:"rv-kpi skel"})));
 const s=k.sin_conductor,c=k.con_conductor,v=k.por_aprobar,h=k.hoy,a=k.terminal;
 let sTxt="todas tienen conductor";
 if(s.n){const t=Date.parse(s.next_at||"");sTxt=!isFinite(t)?"":t<now?"una ya pasó su hora de recogida":`la próxima sale en ${dur((t-now)/6e4)}`}
 const cTxt=!c.n?"nadie tiene una todavía":c.late?`${plural(c.late,"no se conectó","no se conectaron")} a tiempo`:`todos a tiempo · ${c.online} en línea`;
 const vTxt=!v.n?"ninguna espera tu aprobación":v.next?[`${v.next.day.toLowerCase()} ${clockOf(v.next)}`,v.next.place].filter(Boolean).join(" · "):"";
 const hTxt=h.next?(h.next.day==="Hoy"?`próxima ${h.next.time}`:`próxima: ${h.next.day.toLowerCase()} · ${h.next.time}`):"no hay más por delante";
 const aTxt=a.codes&&a.codes.length?a.codes.map(x=>`${x.n} ${x.code}`).join(" · "):"ninguna al aeropuerto ni al puerto";
 const tile=(cls,label,dot,val,valColor,sub,tab)=>el("button",{type:"button",className:"rv-kpi"+(cls?" "+cls:""),onClick:()=>setTab(tab),title:sub},
  el("div",{className:"l"},dot,label),el("div",{className:"v",style:valColor?{color:valColor}:undefined},String(val)),el("div",{className:"s"},sub));
 const dot=c=>el("span",{className:"rv-dot",style:{background:c}});
 return el("div",{className:"rv-kpis"},
  tile(s.n?"hot":"","Sin conductor",dot("#FF453A"),s.n,s.n?"#FF7B72":null,sTxt,"sin_conductor"),
  tile(c.late?"hot":"","Con conductor",dot("#34C759"),c.n,c.late?"#FF7B72":null,cTxt,"con_conductor"),
  tile("","Por aprobar VIP",dot("#E8C547"),v.n,v.n?"#E8C547":null,vTxt,"por_aprobar"),
  tile("","Hoy",dot("#9FC0FF"),h.n,null,hTxt,"proximas"),
  tile("","Aeropuerto o puerto",el(Ico,{n:"plane",size:13}),a.n,null,aTxt,"proximas"));
}

// ── The next 36 hours: axis in Miami time, one lane per state ─────────────
const MIA=new Intl.DateTimeFormat("en-US",{timeZone:"America/New_York",hour:"numeric",hourCycle:"h23",weekday:"short",day:"numeric"});
function miami(ms){const o={};for(const p of MIA.formatToParts(new Date(ms)))o[p.type]=p.value;return{h:Number(o.hour)%24,wd:o.weekday,day:o.day}}
const WD={Sun:"DOM",Mon:"LUN",Tue:"MAR",Wed:"MIÉ",Thu:"JUE",Fri:"VIE",Sat:"SÁB"};
const hourTxt=h=>`${h%12||12} ${h<12?"AM":"PM"}`;
const LANE={FL:"Florida",AL:"Alabama",other:"Otros"};
const HOURS=36,X0=72,PAD_R=16,TOP=24,LANE_H=46;

function Timeline({rows,now,market,selId,onPick}){
 const box=React.useRef(null),[w,setW]=React.useState(0);
 React.useLayoutEffect(()=>{const n=box.current;if(!n)return;const fit=()=>setW(n.clientWidth);fit();if(typeof ResizeObserver==="undefined")return;const ro=new ResizeObserver(fit);ro.observe(n);return()=>ro.disconnect()},[]);
 const T1=now+HOURS*36e5;
 const items=rows.filter(r=>UPCOMING.includes(r.kind)).map(r=>({r,t:Date.parse(r.pickup_at||"")})).filter(x=>isFinite(x.t)&&x.t<=T1);
 const lanes=market==="all"?["FL","AL"].concat(items.some(x=>x.r.market!=="FL"&&x.r.market!=="AL")?["other"]:[]):[market];
 const laneOf=r=>r.market==="FL"||r.market==="AL"?r.market:"other";
 const H=TOP+lanes.length*LANE_H+4,ph=w>0?(w-X0-PAD_R)/HOURS:0;
 const X=t=>X0+Math.max(0,Math.min(HOURS,(t-now)/36e5))*ph;
 const laneY=k=>TOP+lanes.indexOf(k)*LANE_H+LANE_H/2;
 const svg=[],html=[];
 if(w>0){
  // Night (10 PM - 6 AM in Miami), the 3-hour grid, the days.
  const first=Math.ceil(now/36e5)*36e5,step=ph*3<40?6:3;
  let night=(()=>{const h=miami(now).h;return h>=22||h<6?now:null})(),lastLab=-99,firstMid=null;
  for(let t=first;t<=T1+1;t+=36e5){
   const m=miami(t),x=X(t);
   if(m.h===22&&night===null)night=t;
   if(m.h===6&&night!==null){svg.push(el("rect",{key:"n"+t,x:X(night),y:TOP-6,width:x-X(night),height:H-TOP+6,rx:6,fill:"#fff",opacity:.025}));night=null}
   if(m.h===0){if(firstMid===null)firstMid=x;svg.push(el("text",{key:"d"+t,x:x+6,y:10,fill:"#A3A3B0",fontSize:10.5,fontWeight:800,letterSpacing:".08em"},`${WD[m.wd]||m.wd} ${m.day}`))}
   if(m.h%step===0){
    const mid=m.h===0;
    svg.push(el("line",{key:"g"+t,x1:x,x2:x,y1:TOP-4,y2:H,stroke:mid?"#3A3A46":"#22222B",strokeWidth:mid?1.5:1,strokeDasharray:mid?undefined:"2 4"}));
    if(x-lastLab>=34&&x<=w-PAD_R+4){svg.push(el("text",{key:"l"+t,x,y:H+14,fill:"#6F6F7A",fontSize:10.5,fontWeight:600,textAnchor:"middle"},hourTxt(m.h)));lastLab=x}
   }
  }
  if(night!==null)svg.push(el("rect",{key:"nend",x:X(night),y:TOP-6,width:X(T1)-X(night),height:H-TOP+6,rx:6,fill:"#fff",opacity:.025}));
  if(firstMid===null||firstMid-X0>52)svg.push(el("text",{key:"hoy",x:X0+6,y:10,fill:"#E8C547",fontSize:10.5,fontWeight:800,letterSpacing:".08em"},"HOY"));
  lanes.forEach(k=>{const y=laneY(k);svg.push(el("line",{key:"ln"+k,x1:X0,x2:w-8,y1:y,y2:y,stroke:"#262630",strokeWidth:1}),el("text",{key:"lt"+k,x:0,y:y+4,fill:"#8B8B96",fontSize:11.5,fontWeight:700},LANE[k]))});
  // What the server does before each pickup: offered by itself / its driver must be online / waits for the owner.
  for(const{r,t}of items){
   if(!lanes.includes(laneOf(r)))continue;
   const y=laneY(laneOf(r));let from=null,color=null,op=.35;
   if(r.kind==="sin_conductor"){from=r.offer_at?Date.parse(r.offer_at):now;color="#FF453A"}
   else if(r.kind==="con_conductor"){from=Date.parse(r.online_by||"");color="#34C759";op=.45}
   else if(r.kind==="por_aprobar"){from=r.offer_at?Date.parse(r.offer_at):now;color="#E8C547";op=.3}
   if(color&&isFinite(from)&&t>from){const a=X(from),b=X(t);if(b-a>1)svg.push(el("rect",{key:"b"+r.id,x:a,y:y-4,width:b-a,height:8,rx:4,fill:color,opacity:op}))}
  }
  svg.push(el("line",{key:"now1",x1:X0,x2:X0,y1:TOP-8,y2:H,stroke:"#E8C547",strokeWidth:2}),el("circle",{key:"now2",cx:X0,cy:TOP-8,r:4,fill:"#E8C547"}));
  // One dot per reservation (a cluster when they would sit on each other).
  for(const k of lanes){
   const list=items.filter(x=>laneOf(x.r)===k).sort((a,b)=>a.t-b.t);
   const groups=[];for(const x of list){const px=X(x.t),g=groups[groups.length-1];if(g&&px-g.x<26)g.items.push(x);else groups.push({x:px,items:[x]})}
   const shown=groups.filter(g=>g.items.some(x=>x.r.id===selId)).map(g=>g.x);
   for(const g of groups)if(!shown.includes(g.x)&&shown.every(x=>Math.abs(g.x-x)>=60))shown.push(g.x);
   for(const g of groups){
    const lead=g.items.find(x=>x.r.id===selId)||g.items[0],r=lead.r,y=laneY(k),selected=g.items.some(x=>x.r.id===selId);
    const ring=selected?"#E8C547":RING[chipOf(r).tone]||"#8B8B96";
    const title=g.items.map(x=>`#${x.r.id} · ${x.r.time} ${x.r.tz} · ${x.r.rider.name} · ${chipOf(x.r).text}`).join("\n");
    html.push(el("button",{key:"p"+r.id,type:"button",className:"rv-tdot",style:{left:g.x-15,top:y-15,"--ring":ring},title,"aria-label":`Reserva #${r.id}, ${r.time} ${r.tz}, ${r.rider.name}`,onClick:()=>onPick(r.id)},
     el(Avatar,{p:r.rider,size:24}),g.items.length>1?el("em",null,`+${g.items.length-1}`):null));
    if(shown.includes(g.x))html.push(el("div",{key:"t"+r.id,className:"rv-tlab"+(selected?" sel":""),style:{left:g.x,top:y-31}},r.time));
   }
  }
 }
 return el("section",{className:"rv-tl","aria-label":"Próximas 36 horas"},
  el("div",{className:"rv-tlh"},el("b",null,"Próximas 36 horas ",el("span",null,"· eje en hora de Miami, cada reserva con la hora de su recogida")),
   el("div",{className:"rv-lg"},el("span",null,el("i",{style:{background:"rgba(255,69,58,.4)"}}),"Se ofrece sola"),el("span",null,el("i",{style:{background:"rgba(52,199,89,.53)"}}),"Debe estar en línea"),el("span",null,el("i",{style:{background:"rgba(232,197,71,.48)"}}),"VIP por aprobar"))),
  el("div",{className:"rv-tlb",ref:box,style:{height:H+20}},
   w>0?el("svg",{width:w,height:H+18,"aria-hidden":"true"},svg):null,html,
   w>0&&!items.length?el("div",{className:"rv-tlempty"},"Ninguna reserva en las próximas 36 horas."):null));
}

function Card({r,sel,flash,now,onPick}){
 const[cd,hot]=countdown(r,now);
 const chip=chipOf(r),d=r.driver,up=UPCOMING.includes(r.kind);
 let who=null;
 if(d)who=el("span",{className:"rv-w"},el(Avatar,{p:driverP(r),size:26}),el("b",{className:"rv-cut"},d.name));
 else if(r.vip_pending)who=el("span",{className:"rv-w gold"},el("span",{className:"rv-nodrv vip"},"?"),el("span",{className:"rv-cut"},"Sin conductor · por aprobar"));
 else if(r.target)who=el("span",{className:"rv-w gold"},el(Avatar,{p:r.target,size:26}),el("span",{className:"rv-cut"},`Ofrecida a ${r.target.name}`));
 else if(up)who=el("span",{className:"rv-w red"},el("span",{className:"rv-nodrv"},"?"),el("b",null,"Sin conductor"));
 return el("button",{type:"button",id:`rv-card-${r.id}`,className:"rv-card"+(sel?" sel":"")+(flash?" flash":""),"aria-pressed":sel,onClick:()=>onPick(r.id)},
  el("div",{className:"rv-when"},el("div",{className:"rv-t"},r.time,el("small",null,r.tz)),cd?el("span",{className:"rv-cd"+(hot?" hot":"")},el(Ico,{n:"clock",size:12}),cd):null,el("span",{className:"rv-tiermini"},r.tier_label||r.tier)),
  el("div",{className:"rv-cv"},el(CarImg,{k:r.tier_key,w:84}),el("span",{className:"rv-tag"},r.tier_label||r.tier||"")),
  el("div",{className:"rv-mid"},
   el("div",{className:"rv-rt"},
    el("i",{className:"a"}),el("span",null,el("b",null,r.from_label||r.from||"—"),r.from_sub||r.from_city?el("em",null,cityOnly(r.from_sub||r.from_city)):null),
    el("i",{className:"b"}),el("span",null,el("b",null,r.to_label||r.to||"—"),r.to_sub||r.to_city?el("em",null,cityOnly(r.to_sub||r.to_city)):null)),
   el("div",{className:"rv-ppl"},
    el("span",{className:"rv-w"},el(Avatar,{p:r.rider,size:26}),el("b",{className:"rv-cut"},r.rider.name),r.rider.rating?el(Stars,{v:r.rider.rating}):null),
    who?el("span",{className:"rv-arrow"},el(Ico,{n:"chev",size:14})):null,who)),
  el("div",{className:"rv-end"},
   el("span",{className:`rv-pill ${chip.tone}`},el("span",{className:"rv-dot"}),chip.text),
   el("div",{className:"rv-pr"},r.payment?el("small",null,r.payment):null,money(r.price)),
   r.card_note?el("div",{className:"rv-nt"},r.card_note):null));
}

function stepWhen(s,now){
 if(!s.w)return"";
 const c=clockOf(s.w),t=Date.parse(s.w.at||"");
 if(s.state==="next"&&isFinite(t)&&t>now)return`${c} · en ${dur((t-now)/6e4)}`;
 if(s.state==="later")return s.w.day==="Hoy"?c:`${s.w.day} ${c}`;
 return`${s.w.day} ${c}`;
}

function Detail({r,now,onClose,onAction,sheet}){
 const[cd]=countdown(r,now);
 const chip=chipOf(r),d=r.driver,dm=r.driver_more||{},rd=r.rider;
 const fromSub=r.from_kind?r.from_sub:(shortAddr(r.pickup_address,r.from_label||r.from)||r.from_sub||r.from_city||"");
 const toSub=r.to_kind?r.to_sub:(shortAddr(r.dropoff_address,r.to_label||r.to)||r.to_sub||r.to_city||"");
 const facts=[r.miles?`${r.miles} mi`:null,r.minutes_trip?`~${r.minutes_trip} min`:null].filter(Boolean).join(" · ");
 const can=r.can_offer,resch=r.can_reschedule,canc=r.can_cancel;
 const riderBits=[rd.trips!=null?plural(rd.trips,"viaje","viajes"):null,rd.id?null:"Reserva web"].filter(Boolean).join(" · ");
 const btn=(k,label,icon,cls,flex)=>el("button",{type:"button",className:"rv-btn"+(cls?" "+cls:""),style:flex?{flex}:undefined,onClick:()=>onAction(k,r)},icon?el(Ico,{n:icon}):null,el("span",{className:"rv-cut"},label));
 return el("aside",{className:"rv-det"+(sheet?" sheet":""),"aria-label":`Reserva #${r.id}`,role:sheet?"dialog":undefined,"aria-modal":sheet?"true":undefined},
  el("div",{className:"rv-dhd"},
   el("div",{style:{minWidth:0}},el("div",{className:"rv-dk"},`Reserva #${r.id}${r.tier_label||r.tier?" · "+(r.tier_label||r.tier):""}`),
    el("h2",null,`${r.pickup_day} · ${r.time} ${r.tz}`.trim()),
    el("div",{className:"rv-dsub"},el("span",{className:`rv-pill ${chip.tone}`},el("span",{className:"rv-dot"}),chip.text),cd&&UPCOMING.includes(r.kind)?el("b",null,cd):null)),
   el("div",{className:"rv-dico"},
    el("button",{type:"button",className:"rv-ico",title:"Abrir viaje","aria-label":"Abrir viaje",onClick:()=>onAction("open",r)},el(Ico,{n:"ext"})),
    el("button",{type:"button",className:"rv-ico",title:"Cerrar","aria-label":"Cerrar",onClick:onClose},el(Ico,{n:"x"})))),
  r.pickup&&r.dropoff?el("div",{className:"rv-mapb","aria-hidden":"true"},el(React.Suspense,{fallback:null},el(RouteMap,{key:r.id,pickup:r.pickup,dropoff:r.dropoff}))):null,
  el("div",{className:"rv-rails"},
   el("i",{className:"a"}),el("div",{style:{minWidth:0}},el("b",null,r.from_label||r.from||"—"),fromSub?el("small",null,fromSub):null),
   el("i",{className:"vl"}),el("span"),
   el("i",{className:"b"}),el("div",{style:{minWidth:0}},el("b",null,r.to_label||r.to||"—"),toSub||facts?el("small",null,[toSub,r.pickup&&r.dropoff?null:facts].filter(Boolean).join(" · ")):null)),
  el("div",{className:"rv-chips"},el(CarImg,{k:r.tier_key,w:64}),r.tier_label||r.tier?el("span",{className:"rv-chip"},r.tier_label||r.tier):null,el("span",{className:"rv-chip"},money(r.price)),r.payment?el("span",{className:"rv-chip"},r.payment):null,r.all_tiers?el("span",{className:"rv-chip gold"},"✓ Todas las categorías"):null),
  el("div",{className:"rv-who"},el(Avatar,{p:rd,size:40}),
   el("div",null,el("b",null,rd.name),el("small",null,rd.rating?el(Stars,{v:rd.rating}):null,rd.rating&&riderBits?"· ":null,riderBits||(rd.rating?null:"Sin calificación"))),
   rd.phone?el("button",{type:"button",className:"rv-ico",title:`Llamar a ${rd.name}`,"aria-label":`Llamar a ${rd.name}`,onClick:()=>onAction("call",{name:rd.name,phone:rd.phone})},el(Ico,{n:"phone"})):null,
   rd.id?el("button",{type:"button",className:"rv-ico",title:`Escribirle a ${rd.name}`,"aria-label":`Escribirle a ${rd.name}`,onClick:()=>onAction("write",{id:rd.id,name:rd.name})},el(Ico,{n:"msg"})):null),
  d?el("div",{className:"rv-who"},el(Avatar,{p:driverP(r),size:40}),
   el("div",null,el("div",{className:"nm"},el("b",null,d.name),dm.plate?el("span",{className:"rv-plate"},dm.plate_state?el("i",null,dm.plate_state):null,dm.plate):null),
    el("small",{className:d.online?"on":""},[d.online?"● En línea":"○ Desconectado",[dm.car,dm.color].filter(Boolean).join(" · ")||null].filter(Boolean).join(" · "))),
   d.phone?el("button",{type:"button",className:"rv-ico",title:`Llamar a ${d.name}`,"aria-label":`Llamar a ${d.name}`,onClick:()=>onAction("call",{name:d.name,phone:d.phone})},el(Ico,{n:"phone"})):null,
   el("button",{type:"button",className:"rv-ico",title:`Escribirle a ${d.name}`,"aria-label":`Escribirle a ${d.name}`,onClick:()=>onAction("write",{id:d.id,name:d.name})},el(Ico,{n:"msg"}))):null,
  /*! guard-pin vip_share_approval: un VIP que reservó un pasajero espera que el dueño apruebe el % del conductor (60-70) antes de que lo vea cualquier conductor (dueño 2026-12-14); se aprueba en la página del viaje (Dinero → «Aprobar y enviar») */
  r.vip_pending?el("div",{className:"rv-vip"},el("b",null,"VIP por aprobar"),el("small",null,"Ningún conductor la ve todavía: aprueba el % del conductor (60 a 70 %) y sale al tablero con el aviso de siempre."),
   el("button",{type:"button",className:"rv-btn gold",onClick:()=>onAction("open",r)},"Aprobar en la página del viaje")):null,
  el("div",{className:"rv-steps"},el("div",{className:"h"},"QUÉ PASA CON ESTA RESERVA"),
   (r.steps||[]).map((s,i)=>el("div",{key:i,className:`rv-st ${s.state}`},el("span",{className:"c"},s.state==="done"?el(Ico,{n:"check",size:10}):null),
    el("div",{style:{minWidth:0}},s.state==="next"?el("b",null,s.t):s.t,s.sub?el("small",null,s.sub):null),el("span",{className:"w"},stepWhen(s,now))))),
  el("div",{className:"rv-acts"},
   can?btn("notify",d?"Avisar a los demás conductores":"Avisar a los conductores","send","gold wide"):null,
   can||resch?el("div",null,can?btn("offer",d?"Ofrecer a otro conductor":"Ofrecer a un conductor","user","",resch?1.3:1):null,resch?btn("resched","Cambiar hora","clock","",can?.7:1):null):null,
   /*! guard-pin reservation_all_tiers: "Abrir a todas las categorías" = POST /admin/trips/{id}/all-tiers (dueño 2026-11-30, reserva #840, dibujo ThNVVtaq567C1NF3ZCPQX9); cualquier carro del estado a 50 km la ve y la toma, nunca toda la app; el precio no cambia */
   can||canc?el("div",null,can?btn("alltiers",r.all_tiers?`Volver a solo ${r.tier_label||r.tier||"su categoría"}`:"Abrir a todas las categorías","layers","",canc?1.3:1):null,canc?btn("cancel","Cancelar",null,"red",can?.7:1):null):null,
   !can&&!resch&&!canc?btn("open","Abrir viaje","ext","wide"):null));
}

// "Escribir": the open support chat if there is one, else a first message (rule #86).
function WriteModal({d,onClose,navigate}){
 const[chat,setChat]=React.useState(undefined),[text,setText]=React.useState(""),[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 React.useEffect(()=>{let off=false;apiGet(`/admin/users/${d.id}/support-chat`,{retry:{maxAttempts:1}}).then(r=>{if(off)return;if(r&&r.chat_id){navigate(`/soporte/chat/${r.chat_id}`);onClose()}else setChat(null)}).catch(e=>{warn("no se pudo buscar el chat de soporte",e);if(!off)setChat(null)});return()=>{off=true}},[d.id]);// eslint-disable-line
 const send=async()=>{const message=text.trim();if(!message||busy)return;setBusy(true);setErr(null);
  let persona=null;try{const v=JSON.parse(localStorage.getItem("si-persona-last")||"null");if(v&&typeof v.kind==="string")persona={kind:v.kind,name:v.kind==="name"?v.name:null}}catch{}
  try{const r=await apiPost(`/admin/users/${d.id}/support-chat`,persona?{message,persona}:{message},{retry:{maxAttempts:1}});navigate(`/soporte/chat/${r.chat_id}`);onClose()}catch(e){warn("no se pudo escribir",e);setBusy(false);setErr(errText(e))}};
 const first=String(d.name||"").split(/\s+/)[0];
 return el(Modal,{title:`Escribirle a ${d.name}`,sub:"Le llega como un mensaje de Soporte en su app, con aviso.",onClose,width:480},
  chat===undefined?el("div",{className:"up-muted"},"Buscando su chat…"):
  el("textarea",{className:"up-text",autoFocus:true,value:text,maxLength:2000,placeholder:`Hola ${first}, `,onChange:e=>setText(e.target.value)}),
  err?el("div",{className:"up-err"},err):null,
  el("footer",null,el("button",{type:"button",className:"up-btn",onClick:onClose},"Cancelar"),el("button",{type:"button",className:"up-btn gold",disabled:chat===undefined||!text.trim()||busy,onClick:send},busy?"Enviando…":"Enviar")));
}

// "Ofrecer a un conductor": any approved driver; the ones whose car can take
// it first (rule #97: the server refuses the others unless it is open to
// every category), then online and nearest.
function OfferModal({r,onClose,toast,done}){
 const[q,setQ]=React.useState(""),[list,setList]=React.useState(null),[pick,setPick]=React.useState(null),[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 React.useEffect(()=>{let off=false;const t=setTimeout(()=>{apiGet(`/admin/reservations/${r.id}/drivers`,{query:q.trim()?{q:q.trim()}:undefined,retry:{maxAttempts:1}}).then(x=>{if(!off)setList(x&&Array.isArray(x.drivers)?x.drivers:[])}).catch(e=>{warn("no se pudo cargar la lista de conductores",e);if(!off){setList([]);setErr(errText(e))}})},q?300:0);return()=>{off=true;clearTimeout(t)}},[q,r.id]);
 const send=async()=>{if(!pick||busy)return;setBusy(true);setErr(null);try{const x=await apiPost(`/admin/trips/${r.id}/reassign`,{mode:"driver",driver_id:pick.id},{retry:{maxAttempts:1}});toast(x&&x.message||`Reserva ofrecida a ${pick.name}`);done();onClose()}catch(e){warn("no se pudo ofrecer",e);setBusy(false);setErr(errText(e))}};
 const cur=r.driver?r.driver.id:null;
 return el(Modal,{title:`Ofrecer la reserva #${r.id}`,sub:r.driver?`Se la quitamos a ${r.driver.name} sin avisarle. Solo el conductor que elijas la ve y es suya cuando la acepte.`:"Solo el conductor que elijas la ve y es suya cuando la acepte. Si no la toma, se ofrece a todos a su hora.",onClose,width:520},
  el("input",{className:"rv-input",type:"search",value:q,placeholder:"Buscar por nombre o teléfono","aria-label":"Buscar conductor",onChange:e=>setQ(e.target.value)}),
  list===null?el("div",{className:"up-skel"}):list.length===0?el("div",{className:"up-empty"},q?"Nadie coincide con la búsqueda.":"No hay conductores aprobados."):
  el("div",{className:"rv-pick"},list.filter(x=>x.id!==cur).map(x=>{const no=x.can_take===false;return el("button",{type:"button",key:x.id,className:pick&&pick.id===x.id?"on":"",disabled:no,title:no?"Su carro no puede hacer esta categoría: abre la reserva a todas las categorías para ofrecérsela":undefined,onClick:()=>setPick(x)},
   el(Avatar,{p:x,size:32}),
   el("div",null,el("b",{className:"rv-cut"},x.name),el("small",{className:"rv-cut"},[no?"Su carro no puede hacerla":null,x.online?(x.busy?"En un viaje":"En línea"):"Desconectado",[x.car,x.tier].filter(Boolean).join(" · ")||null,x.miles!=null?`${x.miles} mi`:null,x.same_state?null:"otro estado"].filter(Boolean).join(" · "))),
   el("span",{className:x.online?"rv-odot on":"rv-odot"}))})),
  err?el("div",{className:"up-err"},err):null,
  el("footer",null,el("button",{type:"button",className:"up-btn",onClick:onClose},"Cancelar"),el("button",{type:"button",className:"up-btn gold",disabled:!pick||busy,onClick:send},busy?"Enviando…":pick?`Ofrecer a ${pick.name}`:"Elige un conductor")));
}

function NotifyModal({r,onClose,toast,done}){
 const[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 const go=async()=>{if(busy)return;setBusy(true);setErr(null);try{const x=await apiPost(`/admin/trips/${r.id}/reassign`,{mode:"nearest"},{retry:{maxAttempts:1}});toast(x&&x.message||"Listo: les avisamos a los conductores de la zona.");done();onClose()}catch(e){warn("no se pudo avisar",e);setBusy(false);setErr(errText(e))}};
 return el(Modal,{title:r.driver?"Avisar a los demás conductores":"Avisar a los conductores cercanos",sub:r.driver?`Se la quitamos a ${r.driver.name} sin avisarle y vuelve a la lista de reservas. Les llega un aviso a los conductores cercanos y la toma el primero que la acepte.`:"Les llega un aviso a los conductores cercanos y la toma el primero que la acepte.",onClose,width:460},
  err?el("div",{className:"up-err"},err):null,
  el("footer",null,el("button",{type:"button",className:"up-btn",onClick:onClose},"Volver"),el("button",{type:"button",className:"up-btn gold",disabled:busy,onClick:go},busy?"Avisando…":"Avisar")));
}

// "Cambiar hora": the pickup's own wall clock (rule #68); both apps hear it.
function RescheduleModal({r,onClose,toast,done}){
 const[d0,t0]=String(r.pickup_local||"").split("T");
 const[day,setDay]=React.useState(d0||""),[time,setTime]=React.useState(t0||""),[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 const local=`${day}T${time}`,changed=!!day&&!!time&&local!==r.pickup_local;
 const go=async()=>{if(!changed||busy)return;setBusy(true);setErr(null);try{const x=await apiPost(`/admin/trips/${r.id}/reschedule`,{local:local},{retry:{maxAttempts:1}});toast(`Reserva #${r.id}: la recogida ahora es ${x&&x.when||"a la hora nueva"}. Les avisamos en su app.`);done(false);onClose()}catch(e){warn("no se pudo cambiar la hora",e);setBusy(false);setErr(errText(e))}};
 return el(Modal,{title:`Cambiar la hora · reserva #${r.id}`,sub:`Ahora: ${r.pickup_day} · ${r.time} ${r.tz}. Es la hora del lugar de recogida${r.tz?` (${r.tz})`:""}; el precio no cambia y ${r.driver?`${r.driver.name} la conserva`:"sigue sin conductor"}. Al pasajero${r.driver?" y al conductor":""} les llega el cambio en su app.`,onClose,width:480},
  el("div",{className:"rv-two"},
   el("label",null,"Día",el("input",{className:"rv-input",type:"date",value:day,onChange:e=>setDay(e.target.value)})),
   el("label",null,`Hora (${r.tz||"local"})`,el("input",{className:"rv-input",type:"time",step:300,value:time,onChange:e=>setTime(e.target.value)}))),
  el("div",{className:"up-muted",style:{marginTop:8}},"Al menos 15 minutos desde ahora."),
  err?el("div",{className:"up-err"},err):null,
  el("footer",null,el("button",{type:"button",className:"up-btn",onClick:onClose},"Volver"),el("button",{type:"button",className:"up-btn gold",disabled:!changed||busy,onClick:go},busy?"Guardando…":"Guardar hora")));
}

function CancelModal({r,onClose,toast,done}){
 const[reason,setReason]=React.useState(""),[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 const go=async()=>{if(busy)return;setBusy(true);setErr(null);try{await apiPost(`/admin/trips/${r.id}/cancel`,{reason:reason.trim()||"Reserva cancelada"},{retry:{maxAttempts:1}});toast(`Reserva #${r.id} cancelada`);done(true);onClose()}catch(e){warn("no se pudo cancelar",e);setBusy(false);setErr(errText(e))}};
 return el(Modal,{title:`Cancelar la reserva #${r.id}`,sub:`${r.rider.name} recibe "Tu viaje fue cancelado".${r.driver?` A ${r.driver.name} no le llega nada: la reserva solo desaparece de su app.`:""}`,onClose,width:480},
  el("textarea",{className:"up-text",value:reason,maxLength:300,placeholder:"Motivo (solo para el equipo, opcional)",onChange:e=>setReason(e.target.value)}),
  err?el("div",{className:"up-err"},err):null,
  el("footer",null,el("button",{type:"button",className:"up-btn",onClick:onClose},"Volver"),el("button",{type:"button",className:"up-btn",style:{color:"#FF9496",borderColor:"rgba(229,72,77,.45)"},disabled:busy,onClick:go},busy?"Cancelando…":"Cancelar reserva")));
}

function DayHead({label}){
 const parts=String(label||"").split(" · ");
 if(parts.length>1&&/^(hoy|mañana)$/i.test(parts[0]))return el("div",{className:"rv-day"},el("b",null,parts[0]),` · ${parts.slice(1).join(" · ")}`);
 return el("div",{className:"rv-day"},label);
}

function ReservationsBoard(){
 ensureCss();ensureProfileCss();
 const navigate=useNavigate();
 const pageRef=React.useRef(null);
 const[tab,setTabState]=React.useState(memo.tab);
 const[market,setMarketState]=React.useState(memo.market);
 const[q,setQ]=React.useState(""),[qLive,setQLive]=React.useState("");
 const key=`${tab}|${market}|${qLive}`;
 const[data,setData]=React.useState(memo.data[key]||null),[err,setErr]=React.useState(null);
 const[sel,setSel]=React.useState(null),[modal,setModal]=React.useState(null),[toastMsg,setToastMsg]=React.useState(null);
 const[wide,setWide]=React.useState(true),[now,setNow]=React.useState(Date.now()),[reload,setReload]=React.useState(0);
 const prevSig=React.useRef(new Map()),[flash,setFlash]=React.useState(new Set());
 const toastT=React.useRef(null);
 const toast=React.useCallback(m=>{setToastMsg(m);clearTimeout(toastT.current);toastT.current=setTimeout(()=>setToastMsg(null),4500)},[]);
 const setTab=t=>{memo.tab=t;try{localStorage.setItem("cruise-resv-tab",t)}catch{}setTabState(t);setSel(null)};
 const setMarket=m=>{memo.market=m;try{localStorage.setItem("cruise-resv-market",m)}catch{}setMarketState(m);setSel(null)};
 React.useEffect(()=>{const t=setTimeout(()=>setQLive(q.trim()),350);return()=>clearTimeout(t)},[q]);
 React.useLayoutEffect(()=>{const n=pageRef.current;if(!n||typeof ResizeObserver==="undefined")return;const fit=()=>setWide(n.getBoundingClientRect().width>1000);fit();const ro=new ResizeObserver(fit);ro.observe(n);return()=>ro.disconnect()},[]);
 React.useEffect(()=>{let off=false,timer=null;setData(memo.data[key]||null);prevSig.current=new Map();
  const load=async()=>{clearTimeout(timer);if(document.visibilityState!=="visible"){timer=setTimeout(load,1e4);return}
   try{const query={tab,state:market};if(qLive)query.q=qLive;
    const d=await apiGet("/admin/reservations/board",{query,retry:{maxAttempts:1},timeoutMs:9e3});if(off)return;
    if(d&&Array.isArray(d.groups)){
     const changed=new Set(),ps=prevSig.current,first=ps.size===0;
     for(const g of d.groups)for(const r of g.rows){const s=sig(r);if(!first&&ps.has(r.id)&&ps.get(r.id)!==s)changed.add(r.id);ps.set(r.id,s)}
     if(changed.size){setFlash(changed);setTimeout(()=>{if(!off)setFlash(new Set())},1700)}
     memo.data[key]=d;setData(d);setErr(null);setNow(Date.now())}
    else warn("respuesta sin lista de reservas",d);
   }catch(e){warn("no se pudo cargar la lista",e);if(!off)setErr(errText(e))}
   if(!off)timer=setTimeout(load,1e4)};
  load();
  const vis=()=>{if(document.visibilityState==="visible")load()};document.addEventListener("visibilitychange",vis);
  return()=>{off=true;clearTimeout(timer);document.removeEventListener("visibilitychange",vis)}},[key,reload]);// eslint-disable-line
 React.useEffect(()=>{const i=setInterval(()=>setNow(Date.now()),3e4);return()=>clearInterval(i)},[]);

 const rows=data?data.groups.flatMap(g=>g.rows):[];
 let picked=sel!=null?rows.find(r=>r.id===sel)||null:null;
 if(!picked&&wide&&rows.length&&sel!=="none")picked=rows[0];
 const counts=data&&(data.tab_counts||data.counts)||{};
 const states=data&&data.states||{};
 const upcoming=tab!=="completadas"&&tab!=="canceladas"&&tab!=="en_curso";
 const done=closeSel=>{if(closeSel)setSel(null);setReload(x=>x+1)};
 const pick=id=>{setSel(id);requestAnimationFrame(()=>{const n=document.getElementById(`rv-card-${id}`);if(n&&n.scrollIntoView)n.scrollIntoView({block:"nearest",behavior:"smooth"})})};
 const onAction=(k,x)=>{if(k==="open"){navigate(`/viajes/viaje/sql_${x.id}`);return}
  if(k==="alltiers"){apiPost(`/admin/trips/${x.id}/all-tiers`,{on:!x.all_tiers},{retry:{maxAttempts:1}}).then(y=>{toast(y&&y.message||"Listo");done(false)}).catch(e=>{warn("no se pudo cambiar las categorías",e);toast(errText(e))});return}
  setModal({k,x})};
 const showDetail=picked&&wide;
 // Sheet, dialogs and the toast sit OUTSIDE the container: container-type
 // makes .rv-page the containing block of position:fixed children.
 return el("div",{style:{minWidth:0}},el("div",{className:"rv-page",ref:pageRef},
  el("div",{className:"rv-top"},
   el("div",{style:{flex:"1 1 280px",minWidth:0}},el("h1",null,"Reservas"),el("p",null,`${data?`${plural(states.all||0,"próxima","próximas")} · `:""}se actualiza en vivo · cada hora es la del lugar de recogida`)),
   el("div",{className:"rv-tools"},
    el("div",{className:"rv-seg",role:"group","aria-label":"Estado"},MARKETS.map(([m,label])=>el("button",{type:"button",key:m,className:m===market?"on":"","aria-pressed":m===market,onClick:()=>setMarket(m)},label,data?el("em",null,String(states[m]||0)):null))),
    el("label",{className:"rv-search"},el(Ico,{n:"search"}),el("input",{type:"search",value:q,placeholder:"Pasajero, conductor o #viaje","aria-label":"Buscar reservas",onChange:e=>setQ(e.target.value)})),
    el("button",{type:"button",className:"rv-btn gold",onClick:()=>navigate("/viajes/nuevo")},el(Ico,{n:"plus"}),"Nueva reserva"))),
  el(Kpis,{k:data&&data.kpis,setTab,now}),
  el("div",{className:"rv-cols"+(showDetail?"":" one")},
   el("section",{className:"rv-listcol","aria-label":"Lista de reservas"},
    el("div",{className:"rv-tabs"},el("div",{className:"rv-seg",role:"tablist","aria-label":"Reservas"},TABS.map(([id,label])=>{const c=counts[id]||0;return el("button",{type:"button",role:"tab",key:id,className:(id===tab?"on":"")+(id==="sin_conductor"&&c>0?" hot":""),"aria-selected":id===tab,onClick:()=>setTab(id)},label,el("em",null,data?String(c):"·"))}))),
    upcoming&&data?el(Timeline,{rows,now,market,selId:picked?picked.id:null,onPick:pick}):null,
    data===null?(err?el("div",{className:"rv-empty"},`No se pudo cargar la lista: ${err}. Reintentando…`):[0,1,2,3].map(i=>el("div",{key:i,className:"rv-skel"}))):
    rows.length===0?el("div",{className:"rv-empty"},qLive?"Nada coincide con la búsqueda.":EMPTY[tab]):
    data.groups.map(g=>el(React.Fragment,{key:g.key},el(DayHead,{label:g.day}),
     g.rows.map(r=>el(Card,{key:r.id,r,now,sel:!!picked&&picked.id===r.id,flash:flash.has(r.id),onPick:pick}))))),
   showDetail?el(Detail,{r:picked,now,sheet:false,onClose:()=>setSel("none"),onAction}):null)),
  picked&&!wide?el("div",{className:"rv-shade",onClick:()=>setSel("none")}):null,
  picked&&!wide?el(Detail,{r:picked,now,sheet:true,onClose:()=>setSel("none"),onAction}):null,
  modal&&modal.k==="call"?el(CallModal,{name:modal.x.name,phone:modal.x.phone,onClose:()=>setModal(null),toast}):null,
  modal&&modal.k==="write"?el(WriteModal,{d:modal.x,navigate,onClose:()=>setModal(null)}):null,
  modal&&modal.k==="offer"?el(OfferModal,{r:modal.x,toast,done,onClose:()=>setModal(null)}):null,
  modal&&modal.k==="notify"?el(NotifyModal,{r:modal.x,toast,done,onClose:()=>setModal(null)}):null,
  modal&&modal.k==="resched"?el(RescheduleModal,{r:modal.x,toast,done,onClose:()=>setModal(null)}):null,
  modal&&modal.k==="cancel"?el(CancelModal,{r:modal.x,toast,done,onClose:()=>setModal(null)}):null,
  toastMsg?el("div",{className:"rv-toast",role:"status"},toastMsg):null);
}

export{ReservationsBoard};
