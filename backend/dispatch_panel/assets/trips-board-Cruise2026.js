/*! guard-pin panel_trips_board: Viajes moderno (dueño 2026-12-14, diseño aprobado panel_redesign/viajes; antes 2026-11-16, dibujo https://claude.ai/artifact/MSML67sC6y5MHc4kNF2rxQ) - chunk escrito a mano, sin fuente React (CLAUDE.md #30). Cinco números arriba (En vivo, Buscando conductor, Reservas, Terminados hoy, Cancelados hoy = kpis), pestañas (En vivo también lista los que buscan conductor: search_in_live), estado y buscador. Cada viaje es UNA tarjeta a todo lo ancho: foto de su categoría (/static/tiers/{tier}.png, las de la app), estado, #id y hora, VIP, aeropuerto/puerto, pasajero y conductor con sus FOTOS reales (iniciales solo sin foto) y calificación, carro + placa con su estado, recogida → destino (aeropuerto/puerto con su terminal), barra del paso, un mapita de la ruta (Mapbox Static Images desde el navegador con la llave pública del panel, perezoso y guardado por viaje; nunca la posición de un pasajero, #67) y a la derecha "Llega en N min" / "Esperando 2:10 · gratis hasta 5:00" / "Buscando 1:40", precio + pago y botones (Llamar, Escribir = chat de soporte #86; Ofrecer y + Precio = reassign y boost de siempre; "Aprobar VIP" abre el viaje). UN clic en la tarjeta abre la página del viaje, sin panel a la derecha. Datos: GET /admin/trips/board cada 8 s con la página a la vista. Si este chunk falla se ven las pantallas de antes. */
import{r as React,j as J,y as useNavigate}from"./vendor-react-DprhJQz-.js";
import{W as apiGet,L as apiPost}from"./index-CuQT_62K.js";
import{m as getMapboxToken}from"./mapboxToken-DDoCRQix.js";

function el(type,props,...kids){
 const p=Object.assign({},props||{});const key=p.key;delete p.key;
 const c=kids.filter(k=>k!==undefined);
 if(c.length===1)p.children=c[0];else if(c.length>1)p.children=c;
 return c.length>1?J.jsxs(type,p,key):J.jsx(type,p,key);
}
const warn=(...a)=>{try{console.warn("[Trips]",...a)}catch{}};

const CSS=`
.tb-page{container-type:inline-size;container-name:tb;display:flex;flex-direction:column;color:#e9e9ee;min-width:0;font-size:14px;line-height:1.45}
.tb-page *{box-sizing:border-box}
.tb-top{display:flex;align-items:flex-end;justify-content:space-between;gap:12px 16px;flex-wrap:wrap;margin-bottom:14px}
.tb-top h1{margin:0;font-size:26px;font-weight:800;letter-spacing:-.01em;line-height:1.45;color:#fff}
.tb-top p{margin:1px 0 0;color:#8b8b96;font-size:13.5px}
.tb-tools{display:flex;gap:10px;align-items:center;flex-wrap:wrap}
.tb-seg{display:inline-flex;background:#121218;border:1px solid #22222a;border-radius:12px;padding:3px;gap:2px;max-width:100%;overflow-x:auto;scrollbar-width:none}
.tb-seg::-webkit-scrollbar{display:none}
.tb-seg button{border:0;background:transparent;padding:6px 12px;border-radius:9px;font-family:inherit;font-weight:600;font-size:13px;line-height:1.45;color:#a3a3b0;cursor:pointer;white-space:nowrap;flex:none}
.tb-seg button:hover{color:#fff}
.tb-seg button.on{background:#26262f;color:#fff;box-shadow:0 1px 0 #ffffff10 inset}
.tb-seg button em{font-style:normal;color:#6f6f7a;font-weight:600;margin-left:4px}
.tb-seg button.on em{color:#E8C547}
.tb-seg button.hot:not(.on) em{color:#FF7B72}
.tb-btn{border-radius:11px;padding:9px 14px;font-family:inherit;font-weight:700;font-size:13px;line-height:1.45;border:1px solid #2a2a33;background:#16161c;color:#e9e9ee;display:inline-flex;gap:7px;align-items:center;white-space:nowrap;cursor:pointer}
.tb-btn svg{width:15px;height:15px;flex:none}
.tb-btn:hover{border-color:#3a3a45}
.tb-btn[disabled]{opacity:.5;cursor:default}
.tb-btn.gold{background:#E8C547;color:#16130a;border-color:#E8C547}
.tb-btn.gold:hover{background:#f0cf55}
.tb-btn.ghost{background:transparent}
.tb-btn.sm{padding:5px 9px;font-size:12px;border-radius:9px;font-weight:600;gap:6px}
.tb-btn.sm svg{width:14px;height:14px}
.tb-kpis{display:grid;grid-template-columns:repeat(5,minmax(0,1fr));gap:12px;margin-bottom:14px}
.tb-kpi{background:#14141a;border:1px solid #1f1f27;border-radius:16px;padding:10px 15px;position:relative;overflow:hidden;text-align:left;font-family:inherit;color:inherit;cursor:pointer;min-width:0;line-height:1.45}
.tb-kpi:hover{border-color:#2f2f3a}
.tb-kpi.on{border-color:#E8C54766;background:linear-gradient(180deg,#211c0e,#14141a)}
.tb-kpi .l{color:#8b8b96;font-size:12px;font-weight:600;display:flex;gap:6px;align-items:center;white-space:nowrap}
.tb-kpi .v{font-size:25px;font-weight:800;margin-top:2px;letter-spacing:-.01em;color:#fff;display:block}
.tb-kpi .v.red{color:#FF7B72}
.tb-kpi .s{color:#6f6f7a;font-size:12px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;display:block}
.tb-dot{width:8px;height:8px;border-radius:50%;display:inline-block;flex:none}
.tb-bar{display:flex;gap:10px;align-items:center;margin-bottom:12px;min-width:0}
.tb-bar>.tb-seg{flex:0 1 auto}
.tb-search{flex:1 1 220px;min-width:0;display:flex;align-items:center;gap:8px;height:40px;background:#121218;border:1px solid #22222a;border-radius:11px;padding:0 12px;color:#6f6f7a;cursor:text}
.tb-search:focus-within{border-color:#E8C54788}
.tb-search svg{width:15px;height:15px;flex:none}
.tb-search input{flex:1;min-width:0;background:transparent;border:0;outline:0;color:#e9e9ee;font-family:inherit;font-size:13px;padding:0}
.tb-search input::placeholder{color:#6f6f7a;opacity:1}
.tb-search input::-webkit-search-cancel-button{filter:invert(.6)}
.tb-kbd{font-family:inherit;font-weight:600;font-size:10.5px;line-height:1.3;color:#a3a3b0;background:#1d1d25;border:1px solid #2c2c36;border-bottom-width:2px;border-radius:5px;padding:1px 5px;flex:none}
.tb-list{display:flex;flex-direction:column;padding-top:6px}
.tb-card{background:#14141a;border:1px solid #1f1f27;border-radius:18px;padding:10px 14px 10px 12px;margin-bottom:8px;display:grid;grid-template-columns:112px minmax(0,1fr) 214px 220px 14px;gap:16px;align-items:center;position:relative;cursor:pointer;outline:0;transition:border-color .15s,box-shadow .15s,background .15s}
.tb-card:hover,.tb-card:focus-visible{border-color:#E8C54788;background:linear-gradient(90deg,#1a1710,#15151b 40%);box-shadow:0 0 0 1px #E8C54722,0 10px 30px #0006}
.tb-card.flash{animation:tb-flash 1.6s ease-out}
@keyframes tb-flash{0%{box-shadow:0 0 0 2px #E8C54799}100%{box-shadow:0 0 0 0 #E8C54700}}
.tb-hint{position:absolute;right:46px;top:-13px;z-index:2;background:#E8C547;color:#16130a;font-weight:800;font-size:11.5px;line-height:1.45;border-radius:8px;padding:3px 9px;box-shadow:0 6px 18px #0008;display:flex;gap:5px;align-items:center;opacity:0;transform:translateY(3px);transition:opacity .15s,transform .15s;pointer-events:none}
.tb-hint svg{width:13px;height:13px}
.tb-card:hover .tb-hint,.tb-card:focus-visible .tb-hint{opacity:1;transform:none}
.tb-cv{display:flex;flex-direction:column;align-items:center;gap:2px;min-width:0}
.tb-carimg{position:relative;display:grid;place-items:center;width:108px;height:56px;color:#5a5a66}
.tb-carimg::before{content:"";position:absolute;inset:18% 4% 8%;background:radial-gradient(closest-side,#3a3a48aa,transparent);border-radius:50%}
.tb-carimg img{position:relative;width:100%;height:100%;object-fit:contain;display:block;filter:drop-shadow(0 6px 6px #0008) brightness(1.18)}
.tb-carimg svg{position:relative;width:76px;height:30px}
.tb-tag{font-size:10px;font-weight:800;letter-spacing:.06em;color:#a3a3b0;text-transform:uppercase;white-space:nowrap}
.tb-mid{min-width:0}
.tb-row1{display:flex;align-items:center;gap:8px;min-width:0;flex-wrap:wrap;row-gap:4px}
.tb-id{color:#8b8b96;font-weight:600;font-size:13px;white-space:nowrap}
.tb-pill{font-size:11.5px;font-weight:700;border-radius:20px;padding:3px 9px;display:inline-flex;gap:6px;align-items:center;white-space:nowrap;line-height:1.45}
.tb-p-green{color:#5BD879;background:#34C7591f}.tb-p-blue{color:#6CA2FF;background:#3B82F622}.tb-p-red{color:#FF7B72;background:#FF453A22}
.tb-p-gold{color:#E8C547;background:#E8C54722}.tb-p-grey{color:#a3a3b0;background:#ffffff0d}.tb-p-orange{color:#FFB59E;background:#FF9A7A22}
.tb-p-done{color:#9FD8AE;background:#9FD8AE1a}
.tb-p-vip{color:#E8C547;background:#E8C5471a;border:1px solid #E8C54755}
.tb-chip{font-size:11px;font-weight:700;border-radius:7px;padding:2px 7px;background:#1f1f27;color:#c9c9d2;white-space:nowrap;display:inline-flex;align-items:center;gap:4px;line-height:1.45}
.tb-chip svg{width:12px;height:12px}
.tb-mk{font-size:10.5px;font-weight:800;color:#a3a3b0;background:#ffffff0d;border-radius:6px;padding:2px 6px;white-space:nowrap}
.tb-people{display:flex;gap:22px;margin-top:7px;min-width:0}
.tb-who{display:flex;gap:9px;align-items:center;min-width:0}
.tb-who>div{min-width:0}
.tb-who .n{font-weight:700;font-size:13.5px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#fff;display:flex;align-items:center;gap:6px}
.tb-who .n.red{color:#FF7B72}
.tb-who .m{color:#8b8b96;font-size:12px;display:flex;gap:6px;align-items:center;white-space:nowrap;min-width:0}
.tb-who .m .tb-cut{min-width:0}
.tb-av{border-radius:50%;overflow:hidden;flex:none;display:flex;align-items:center;justify-content:center;position:relative;font-weight:800;color:#cfcfd8;background:#2a2a33}
.tb-av img{width:100%;height:100%;object-fit:cover;display:block;max-width:none}
.tb-av img.face{position:absolute;height:auto;object-fit:fill}
.tb-nodrv{width:38px;height:38px;border-radius:50%;border:2px dashed #FF453A88;display:grid;place-items:center;color:#FF7B72;font-weight:800;flex:none}
.tb-nodrv.gold{border-color:#E8C54788;color:#E8C547}
.tb-nodrv.grey{border-color:#3a3a45;color:#6f6f7a}
.tb-star{color:#E8C547;display:inline-flex;align-items:center;gap:2px;font-weight:700}
.tb-star svg{width:11px;height:11px}
.tb-plate{display:inline-flex;align-items:center;gap:5px;font:700 11px/1 "Segoe UI Mono",Consolas,ui-monospace,monospace;letter-spacing:.06em;color:#e9e9ee;background:#1c1c24;border:1px solid #2e2e38;border-radius:6px;padding:3px 6px;white-space:nowrap;flex:none}
.tb-plate i{font-style:normal;font-family:inherit;font-weight:800;font-size:9px;line-height:1;color:#16130a;background:#cfcfd6;border-radius:3px;padding:1px 3px;letter-spacing:0}
.tb-line{display:flex;align-items:center;gap:8px;margin-top:7px;font-size:13px;color:#d4d4dc;min-width:0}
.tb-line i{width:10px;height:10px;border-radius:50%;flex:none;display:block}
.tb-line i.a{border:2.5px solid #E8C547}.tb-line i.b{border:2.5px solid #fff}
.tb-line span{white-space:nowrap;overflow:hidden;text-overflow:ellipsis;min-width:0}
.tb-line span.from{flex:0 1 auto;max-width:45%}
.tb-line .to{color:#6f6f7a;flex:none}
.tb-steps{display:flex;gap:4px;margin-top:9px}
.tb-steps b{flex:1;height:4px;border-radius:3px;background:#262630;position:relative;overflow:hidden}
.tb-steps b.d{background:#E8C547}
.tb-steps b.h::after{content:"";position:absolute;inset:0;width:55%;background:#E8C547;border-radius:3px}
.tb-steps.off b{background:#1f1f27}
.tb-right{text-align:right;min-width:0}
.tb-eta{font-size:19px;font-weight:800;letter-spacing:-.01em;color:#fff;line-height:1.35;white-space:nowrap}
.tb-eta.red{color:#FF7B72}.tb-eta.gold{color:#E8C547}.tb-eta.done{color:#9FD8AE}.tb-eta.grey{color:#a3a3b0}
.tb-eta small{display:block;font-size:12px;color:#8b8b96;font-weight:600;letter-spacing:0;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tb-eta small.warn{color:#FFB59E}
.tb-price{font-weight:800;font-size:15px;margin-top:5px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#fff}
.tb-price small{color:#8b8b96;font-weight:500;font-size:12px}
.tb-acts{display:flex;gap:6px;justify-content:flex-end;margin-top:8px;flex-wrap:wrap}
.tb-thumb{width:220px;height:112px;border-radius:13px;overflow:hidden;position:relative;border:1px solid #262630;background:#0e1119}
.tb-thumb img{position:absolute;inset:0;width:100%;height:100%;object-fit:cover;display:block;filter:brightness(1.12) contrast(1.08)}
.tb-thumb svg.ov{position:absolute;inset:0;width:100%;height:100%}
.tb-thumb.load::after{content:"";position:absolute;inset:0;background:linear-gradient(90deg,#11141c,#181c26,#11141c);background-size:200% 100%;animation:tb-sk 1.2s infinite linear}
.tb-thumb .none{position:absolute;inset:0;display:grid;place-items:center;color:#4a4a55;font-size:11.5px;font-weight:600}
.tb-pulse{transform-box:fill-box;transform-origin:center;animation:tb-pulse 1.8s ease-out infinite}
@keyframes tb-pulse{0%{transform:scale(.55);opacity:.9}100%{transform:scale(1.25);opacity:0}}
.tb-chev{color:#4a4a55;display:flex}
.tb-chev svg{width:14px;height:14px}
.tb-card:hover .tb-chev{color:#E8C547}
.tb-empty{padding:34px 18px;color:#8b8b96;font-size:14px;text-align:center;background:#14141a;border:1px solid #1f1f27;border-radius:18px}
.tb-skel{height:132px;margin-bottom:8px;border-radius:18px;background:linear-gradient(90deg,#14141a,#1b1b23,#14141a);background-size:200% 100%;animation:tb-sk 1.2s infinite linear;border:1px solid #1f1f27}
@keyframes tb-sk{to{background-position:-200% 0}}
.tb-err{color:#FF7B72;font-size:12.5px;margin:-4px 0 10px}
.tb-cut{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.tb-modal-bg{position:fixed;inset:0;z-index:80;background:rgba(5,5,8,.62);display:grid;place-items:center;padding:20px}
.tb-modal{width:100%;max-width:480px;max-height:calc(100vh - 40px);overflow:auto;background:#16161c;border:1px solid #2a2a33;border-radius:18px;padding:18px 18px 16px;box-shadow:0 24px 60px #000a;color:#e9e9ee;font-size:14px;line-height:1.45}
.tb-modal header{display:flex;align-items:flex-start;gap:12px;margin-bottom:12px}
.tb-modal h2{margin:0;font-size:17px;font-weight:800;color:#fff}
.tb-modal .sub{color:#8b8b96;font-size:12.5px;margin-top:3px}
.tb-x{margin-left:auto;border:0;background:#22222a;color:#cfcfd8;width:30px;height:30px;border-radius:9px;font-size:18px;line-height:1;cursor:pointer;flex:none}
.tb-modal footer{display:flex;gap:8px;justify-content:flex-end;margin-top:14px;flex-wrap:wrap}
.tb-pick{display:flex;flex-direction:column;gap:6px;max-height:320px;overflow:auto}
.tb-pick button{display:flex;align-items:center;gap:10px;text-align:left;border:1px solid #26262f;background:#1b1b22;border-radius:12px;padding:9px 11px;color:#e9e9ee;font-family:inherit;font-size:13px;cursor:pointer;min-width:0}
.tb-pick button.on{border-color:#E8C547;background:#E8C5470f}
.tb-pick button[disabled]{opacity:.45;cursor:default}
.tb-pick button b{display:block;font-weight:700}
.tb-pick button small{display:block;color:#8b8b96;font-size:12px}
.tb-pick .grow{flex:1;min-width:0}
.tb-onl{width:8px;height:8px;border-radius:50%;background:#3a3a45;flex:none}
.tb-onl.on{background:#34C759;box-shadow:0 0 0 3px #34C75926}
.tb-input{width:100%;height:40px;border-radius:11px;border:1px solid #2a2a33;background:#121218;color:#fff;padding:0 12px;font-family:inherit;font-size:13.5px;outline:0;margin-bottom:10px}
.tb-input:focus{border-color:#E8C54788}
.tb-text{width:100%;min-height:110px;border-radius:12px;border:1px solid #2a2a33;background:#121218;color:#fff;padding:10px 12px;font-family:inherit;font-size:13.5px;outline:0;resize:vertical}
.tb-text:focus{border-color:#E8C54788}
.tb-phone{font-size:20px;font-weight:800;color:#fff;letter-spacing:.01em}
.tb-mrow{display:flex;align-items:center;justify-content:space-between;gap:10px;padding:8px 0;border-top:1px solid #22222a;font-size:13.5px}
.tb-mrow:first-child{border-top:0}
.tb-mrow b{color:#fff}.tb-mrow b.gold{color:#E8C547}
.tb-merr{color:#FF7B72;font-size:12.5px;margin-top:8px}
.tb-muted{color:#8b8b96;font-size:12.5px}
.tb-chips{display:flex;gap:6px;flex-wrap:wrap}
.tb-toast{position:fixed;left:50%;bottom:26px;transform:translateX(-50%);z-index:90;background:#1f1f27;border:1px solid #33333d;color:#fff;border-radius:12px;padding:10px 16px;font-size:13.5px;font-weight:600;box-shadow:0 12px 30px #0009;max-width:min(560px,calc(100vw - 40px))}
@container tb (max-width:1240px){.tb-card{grid-template-columns:100px minmax(0,1fr) 196px 176px 14px;gap:14px}.tb-thumb{width:176px;height:100px}.tb-carimg{width:96px;height:50px}}
@container tb (max-width:1100px){.tb-bar{flex-wrap:wrap}.tb-search{flex-basis:100%}}
@container tb (max-width:1060px){.tb-card{grid-template-columns:90px minmax(0,1fr) 184px 150px 14px;gap:12px}.tb-thumb{width:150px;height:88px}.tb-carimg{width:88px;height:46px}.tb-kpis{gap:8px}.tb-kpi{padding:9px 12px}.tb-kpi .v{font-size:21px}}
@container tb (max-width:940px){.tb-card{grid-template-columns:90px minmax(0,1fr) 184px 14px}.tb-thumb{display:none}}
@container tb (max-width:860px){.tb-people{flex-wrap:wrap;row-gap:8px}}
@container tb (max-width:720px){
 .tb-kpis{grid-template-columns:none;grid-auto-flow:column;grid-auto-columns:minmax(148px,1fr);overflow-x:auto;scrollbar-width:none;margin-right:-2px}
 .tb-kpis::-webkit-scrollbar{display:none}
 .tb-card{grid-template-columns:72px minmax(0,1fr);grid-template-areas:"cv mid" "right right";gap:10px 12px;padding:12px}
 .tb-cv{grid-area:cv;align-self:start}.tb-mid{grid-area:mid}.tb-carimg{width:72px;height:40px}
 .tb-right{grid-area:right;text-align:left;display:flex;flex-wrap:wrap;align-items:flex-end;justify-content:space-between;gap:6px 12px}
 .tb-right .tb-price{margin-top:0}.tb-acts{margin-top:0;justify-content:flex-start}
 .tb-chev,.tb-hint{display:none}
 .tb-line{display:grid;grid-template-columns:10px minmax(0,1fr);gap:4px 8px}
 .tb-line span.from{max-width:none}.tb-line .to{display:none}
}
@media (prefers-reduced-motion:reduce){.tb-card.flash,.tb-skel,.tb-thumb.load::after,.tb-pulse{animation:none}.tb-hint{transition:none}}
/* Teléfono y tableta (dedo, sin menú lateral): toques de 40 px. */
@media (max-width:1023px){
.tb-seg button{min-height:40px}
.tb-btn,.tb-btn.sm{min-height:40px}
.tb-btn.sm{padding-left:12px;padding-right:12px}
.tb-search{height:44px}
.tb-search input{align-self:stretch}
.tb-toast{bottom:calc(26px + env(safe-area-inset-bottom,0px))}
.tb-modal-bg{padding:max(12px,env(safe-area-inset-top,0px)) 12px max(12px,env(safe-area-inset-bottom,0px))}
}
/* Tablet: cinco números en una fila cortaban "Buscando conductor"; van 3 + 2. */
@container tb (min-width:721px) and (max-width:840px){
.tb-kpis{grid-template-columns:repeat(6,minmax(0,1fr))}
.tb-kpis>.tb-kpi{grid-column:span 2}
.tb-kpis>.tb-kpi:nth-child(n+4):nth-last-child(-n+2){grid-column:span 3}
}
/* Teléfono: los números de arriba de dos en dos (sin deslizar de lado) y la categoría cabe bajo el carro. */
@container tb (max-width:720px){
.tb-kpis{grid-template-columns:repeat(2,minmax(0,1fr));grid-auto-flow:row;grid-auto-columns:auto;overflow:visible;margin-right:0}
.tb-kpis>:last-child:nth-child(odd){grid-column:1/-1}
.tb-cv{max-width:72px}
.tb-tag{white-space:normal;text-align:center;line-height:1.2}
.tb-modal{padding:16px 14px 14px}
}
`;
function ensureCss(){if(typeof document==="undefined"||document.getElementById("tb-css"))return;const s=document.createElement("style");s.id="tb-css";s.textContent=CSS;document.head.appendChild(s)}

// Line icons from the approved drawing (fixed strings, never data).
const ICONS={
 search:'<circle cx="11" cy="11" r="6.5"/><path d="M20 20l-4.2-4.2"/>',
 plus:'<path d="M12 5v14M5 12h14"/>',
 phone:'<path d="M5 4h4l2 5-2.5 1.5a11 11 0 005 5L15 13l5 2v4a1 1 0 01-1 1A16 16 0 014 5a1 1 0 011-1z"/>',
 msg:'<path d="M4 5h16v11H9l-5 4z"/><path d="M8 9.5h8M8 12.5h5"/>',
 chev:'<path d="M9 6l6 6-6 6"/>',
 ext:'<path d="M14 4h6v6M20 4l-9 9M18 14v6H4V6h6"/>',
 plane:'<path d="M2.5 13.5l7.5-2.2V5.5a2 2 0 014 0v5.8l7.5 2.2v2l-7.5-1.5v4l2.2 1.6V21L12 20l-4.2 1v-1.4l2.2-1.6v-4l-7.5 1.5z"/>',
 anchor:'<circle cx="12" cy="5" r="2"/><path d="M12 7v14M7.5 10.5h9M4.5 13.5a7.5 7.5 0 0015 0"/>',
 send:'<path d="M21 3L10 14M21 3l-7 18-4-7-7-4z"/>',
 check:'<path d="M5 12.5l4.5 4.5L19 7.5"/>'};
const Ico=({n,size})=>el("svg",{viewBox:"0 0 24 24",fill:"none",stroke:"currentColor",strokeWidth:1.8,strokeLinecap:"round",strokeLinejoin:"round",width:size,height:size,"aria-hidden":"true",focusable:"false",dangerouslySetInnerHTML:{__html:ICONS[n]||""}});
const Star=()=>el("svg",{viewBox:"0 0 24 24",fill:"currentColor","aria-hidden":"true"},el("path",{d:"M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1-4.4-4.3 6.1-.9z"}));

const TABS=[["vivo","En vivo"],["busca","Buscando"],["reservas","Reservas"],["aero","Aeropuerto y puertos"],["hechos","Terminados hoy"],["cancel","Cancelados hoy"]];
const MARKETS=[["all","Todos"],["AL","Alabama"],["FL","Florida"]];
const MARKET_NAME={AL:"Alabama",FL:"Florida"};
const TIER_KEYS=["standard","compact","electric_pro","premium","vip"];
// [label, pill class, dot colour] by what the trip is doing.
const KIND={search:["Buscando conductor","tb-p-red","#FF453A"],pickup:["En camino","tb-p-blue","#3B82F6"],wait:["Llegó","tb-p-gold","#E8C547"],ontrip:["En viaje","tb-p-green","#34C759"],reserved:["Reserva confirmada","tb-p-gold","#E8C547"],reserved_open:["Reserva sin conductor","tb-p-orange","#FF9A7A"],done:["Terminado","tb-p-done","#9FD8AE"],cancelled:["Cancelado","tb-p-grey","#8b8b96"]};
// The four steps of a trip: driver assigned · at the pickup · on the trip · done.
const STEPS={search:[0,0,0,0],pickup:[1,.5,0,0],wait:[1,1,0,0],ontrip:[1,1,.5,0],reserved:[1,0,0,0],reserved_open:[0,0,0,0],done:[1,1,1,1],cancelled:[0,0,0,0]};
const EMPTY={vivo:"Nadie está en un viaje ni buscando conductor ahora.",busca:"Ningún viaje está buscando conductor.",reservas:"No hay reservas por delante.",aero:"Ningún viaje al aeropuerto ni al puerto ahora.",hechos:"Todavía no termina ningún viaje hoy.",cancel:"Ningún viaje cancelado hoy."};
// The old category pages (/viajes/categoria/:category) land on their tab.
function tabForCategory(c){const s=String(c||"").toLowerCase();if(s.includes("airport"))return"aero";if(s.includes("schedul")||s.includes("reserv"))return"reservas";if(s.includes("progress"))return"vivo";if(s.includes("complet"))return"hechos";if(s.includes("cancel"))return"cancel";if(s.includes("active")||s.includes("request"))return"busca";return null}
const memo={tab:null,market:null,data:{}};
try{memo.market=localStorage.getItem("cruise-trips-market")}catch{}

const money=v=>"$"+Number(v||0).toLocaleString("en-US",{minimumFractionDigits:2,maximumFractionDigits:2});
const ago=iso=>{const t=Date.parse(iso||"");return isFinite(t)?Math.max(0,Date.now()-t):0};
const clock=ms=>{const s=Math.floor(ms/1e3);if(s>=3600)return`${Math.floor(s/3600)} h ${Math.floor(s%3600/60)} min`;return`${Math.floor(s/60)}:${String(s%60).padStart(2,"0")}`};
function ahead(iso){const t=Date.parse(iso||"");if(!isFinite(t))return"";const m=Math.round((t-Date.now())/6e4);if(m<=0)return"Ya es la hora";if(m<60)return`En ${m} min`;const h=Math.round(m/60);if(h<24)return`En ${h} h`;const d=Math.round(h/24);return d===1?"En 1 día":`En ${d} días`}
const noZone=s=>String(s||"").replace(/\s+[A-Z]{2,5}$/,"");
const initials=n=>String(n||"").split(/\s+/).filter(Boolean).slice(0,2).map(w=>w[0].toUpperCase()).join("")||"·";
const phoneFmt=p=>{const d=String(p||"").replace(/\D/g,"");return d.length===11&&d[0]==="1"?`+1 (${d.slice(1,4)}) ${d.slice(4,7)}-${d.slice(7)}`:d.length===10?`(${d.slice(0,3)}) ${d.slice(3,6)}-${d.slice(6)}`:String(p||"")};
const errText=e=>e&&typeof e.message==="string"&&e.message!==""?e.message:"No se pudo completar. Reintenta.";
const tabCount=(counts,id,m)=>id==="vivo"?((counts.vivo||{})[m]||0)+((counts.busca||{})[m]||0):((counts[id]||{})[m]||0);
const tripHref=id=>`${location.pathname}${location.search}#/viajes/viaje/sql_${id}`;
const sig=r=>[r.kind,r.driver||"",r.eta_min==null?"":r.eta_min,r.vip_pending?1:0].join("|");

// guard-pin vip_share_approval (owner 2026-12-14): a VIP a rider booked
// waits for the owner's % before any driver sees it — its card says «Por
// aprobar» (r.vip_pending from GET /admin/trips/board) and its main button
// is «Aprobar VIP», which opens the trip page («Aprobar y enviar»).
function pillOf(r){
 if(r.vip_pending)return["Por aprobar","tb-p-vip","#E8C547"];
 return KIND[r.kind]||[r.status,"tb-p-grey","#8b8b96"];
}
const LIVE_KINDS=new Set(["search","pickup","wait","ontrip"]);
function whenText(r){
 if(LIVE_KINDS.has(r.kind)&&!r.reservation)return`Ahora · ${noZone(r.when_time)}`;
 if(r.kind==="done"||r.kind==="cancelled")return`${r.when_day} · ${noZone(r.when_time)}`;
 return`${r.when_day} · ${r.when_time}`;
}
// The right column: what is happening now, in one big line and a small one.
function nowOf(r,miles){
 const mi=miles!=null?` · ${miles<10?miles.toFixed(1):Math.round(miles)} mi`:"";
 if(r.vip_pending)return{big:"Por aprobar",small:"El conductor no lo ve",cls:"gold"};
 switch(r.kind){
  case"search":{const n=r.near;const small=!n?"":n.count===0?"nadie cerca ahora":`${n.count} ${n.count===1?"conductor":"conductores"} cerca${n.eta_min!=null?` · ${n.eta_min} min`:""}`;return{big:`Buscando ${clock(ago(r.since))}`,small,cls:"red"}}
  case"pickup":return{big:r.eta_min!=null?`Llega en ${r.eta_min} min`:"Yendo a recoger",small:`a la recogida${mi}`,cls:""};
  case"wait":{
   const w=r.wait||{},from=Date.parse(w.from||r.since||""),free=Number(w.free_min)||5;
   if(isFinite(from)&&from>Date.now())return{big:"Llegó temprano",small:`recogida a las ${noZone(r.when_time)}`,cls:""};
   const ms=isFinite(from)?Math.max(0,Date.now()-from):0;
   if(ms<free*6e4)return{big:`Esperando ${clock(ms)}`,small:`gratis hasta ${free}:00`,cls:""};
   return{big:`Esperando ${clock(ms)}`,small:`cobra ${money(w.rate||0)}/min desde ${free}:00`,cls:"",warn:true};
  }
  case"ontrip":return{big:r.eta_min!=null?`Llega en ${r.eta_min} min`:"En viaje",small:`al destino${mi}`,cls:""};
  case"reserved":return{big:ahead(r.when)||"Reserva",small:`${r.when_day} · ${r.when_time}`,cls:""};
  case"reserved_open":return{big:ahead(r.when)||"Reserva",small:"sin conductor",cls:"gold"};
  case"done":return{big:"Terminado",small:r.note||"",cls:"done"};
  default:return{big:"Cancelado",small:r.note||"",cls:"grey"};
 }
}
// Who has nobody yet: the cascade's offers.
function noDriverText(r){
 if(r.vip_pending)return"nadie lo ve hasta que lo apruebes";
 if(r.kind==="cancelled")return"se canceló sin conductor";
 if(r.kind==="done")return"—";
 const o=r.offers;
 if(r.kind==="reserved_open")return o&&o.pending_since?`ofrecida · ${clock(ago(o.pending_since))}`:"nadie la ha tomado";
 if(!o||!o.sent)return"todavía no se ofrece";
 if(o.pending_since)return`ofreciendo al ${o.sent}.º conductor · ${clock(ago(o.pending_since))}`;
 return`${o.sent} ${o.sent===1?"no lo tomó":"no lo tomaron"} · buscando al siguiente`;
}
function carText(c){if(!c)return"";const a=[c.model||c.make,c.year].filter(Boolean).join(" ");return c.color?`${a} · ${c.color}`:a}

// Where to put the photo so its face fills the circle (support-inbox, CLAUDE.md #87).
function faceBox(f){if(!f||!(f.s>0)||!(f.ar>0))return null;let k=1/(f.s*2.2);k=Math.min(8,Math.max(k,1,1/f.ar));const H=k*f.ar;const left=Math.min(0,Math.max(1-k,0.5-f.cx*k)),top=Math.min(0,Math.max(1-H,0.46-f.cy*H));return{width:`${k*100}%`,left:`${left*100}%`,top:`${top*100}%`}}
function Face({url,face,name,size,id}){
 const[bad,setBad]=React.useState(false);
 React.useEffect(()=>setBad(false),[url]);
 const box=faceBox(face),show=url&&!bad;
 return el("span",{className:"tb-av",style:{width:size,height:size,fontSize:Math.round(size*.36)},"aria-hidden":"true"},
  show?el("img",{src:url,alt:"",loading:"lazy",decoding:"async",referrerPolicy:"no-referrer",className:box?"face":undefined,style:box||undefined,onError:()=>{warn(`photo of #${id} did not load`);setBad(true)}}):initials(name));
}

// The category's picture, the app's own; the drawn car only if it fails.
function CarPic({tier}){
 const[bad,setBad]=React.useState(false);
 const f=TIER_KEYS.includes(tier)?tier:"standard";
 React.useEffect(()=>setBad(false),[f]);
 return el("span",{className:"tb-carimg","aria-hidden":"true"},!bad?el("img",{src:`/static/tiers/${f}.png`,alt:"",loading:"lazy",decoding:"async",onError:()=>{warn(`car picture ${f} did not load`);setBad(true)}}):
  el("svg",{viewBox:"0 0 76 30"},el("path",{d:"M5 22 L5 18 Q5 15 9 14.5 L20 13.5 L28 7 Q30 5.5 33 5.5 L47 5.5 Q50 5.5 52.5 8 L58 13.5 L66 14.8 Q70 15.5 70 19 L70 22 Z",fill:"#3a3a46",stroke:"rgba(255,255,255,.18)"}),el("circle",{cx:19,cy:22.5,r:5,fill:"#111",stroke:"#55555f"}),el("circle",{cx:58,cy:22.5,r:5,fill:"#111",stroke:"#55555f"})));
}

// ── The little route map ─────────────────────────────────────────────────
// Mapbox Static Images with the panel's own public token, from the browser
// (never a server token), only once the card scrolls into view, one picture
// per trip kept for the session; the lines on top are drawn here from the
// street route (Directions, cached per trip) so they follow the streets.
// The picture is 220 × 112; smaller cards show it cropped at the sides
// (object-fit/slice), so the ends keep a wider margin there.
const MAP_W=220,MAP_H=112,PAD_X=26,PAD_Y=16,MAX_Z=15.5;
const routeCache=new Map(),viewCache=new Map(),milesById=new Map();
// A long shift sees hundreds of trips: keep only the newest few hundred.
const cap=(m,n)=>{while(m.size>n)m.delete(m.keys().next().value)};
let tokenWarned=false;
const queue=[];let running=0;
function queued(fn){return new Promise((res,rej)=>{queue.push({fn,res,rej});pump()})}
function pump(){while(running<3&&queue.length){const j=queue.shift();running++;Promise.resolve().then(j.fn).then(j.res,j.rej).finally(()=>{running--;pump()})}}
const okPt=p=>p!=null&&Number.isFinite(p.lat)&&Number.isFinite(p.lng)&&Math.abs(p.lat)<=90&&Math.abs(p.lng)<=180&&!(p.lat===0&&p.lng===0);
function meters(a,b){const R=6371e3,r=Math.PI/180,dla=(b[1]-a[1])*r,dln=(b[0]-a[0])*r;const x=Math.sin(dla/2)**2+Math.cos(a[1]*r)*Math.cos(b[1]*r)*Math.sin(dln/2)**2;return 2*R*Math.asin(Math.min(1,Math.sqrt(x)))}
function lineMeters(c){let m=0;for(let i=1;i<c.length;i++)m+=meters(c[i-1],c[i]);return m}
function bearing(a,b){const r=Math.PI/180,y=Math.sin((b[0]-a[0])*r)*Math.cos(b[1]*r),x=Math.cos(a[1]*r)*Math.sin(b[1]*r)-Math.sin(a[1]*r)*Math.cos(b[1]*r)*Math.cos((b[0]-a[0])*r);return(Math.atan2(y,x)/r+360)%360}
// Where a point falls on a line: the segment, the point on it, the distance.
function nearestOn(c,p){
 const k=Math.cos(p[1]*Math.PI/180);let best={i:0,pt:c[0],d:Infinity};
 for(let i=1;i<c.length;i++){const a=c[i-1],b=c[i];const ax=(a[0]-p[0])*k,ay=a[1]-p[1],bx=(b[0]-p[0])*k,by=b[1]-p[1];const dx=bx-ax,dy=by-ay,L=dx*dx+dy*dy;let t=L>0?-(ax*dx+ay*dy)/L:0;t=Math.max(0,Math.min(1,t));const pt=[a[0]+(b[0]-a[0])*t,a[1]+(b[1]-a[1])*t];const d=meters(pt,p);if(d<best.d)best={i,pt,d}}
 return best;
}
function splitAt(c,m){let acc=0;for(let i=1;i<c.length;i++){const s=meters(c[i-1],c[i]);if(acc+s>=m){const t=s>0?(m-acc)/s:0;const pt=[c[i-1][0]+(c[i][0]-c[i-1][0])*t,c[i-1][1]+(c[i][1]-c[i-1][1])*t];return[c.slice(0,i).concat([pt]),[pt].concat(c.slice(i))]}acc+=s}return[c,[c[c.length-1]]]}
function headingFrom(c){const a=c[0];for(let i=1;i<c.length;i++)if(meters(a,c[i])>8)return bearing(a,c[i]);return c.length>1?bearing(c[0],c[c.length-1]):0}
async function directions(points,token){
 /*! guard-pin panel_route_traffic: minutes with live traffic, like the server's dispatch (#868) */
 const path=points.map(p=>`${p.lng.toFixed(6)},${p.lat.toFixed(6)}`).join(";");
 const res=await fetch(`https://api.mapbox.com/directions/v5/mapbox/driving-traffic/${path}?geometries=geojson&overview=full&access_token=${encodeURIComponent(token)}`);
 if(!res.ok)throw new Error(`directions ${res.status}`);
 const body=await res.json();const r=body&&Array.isArray(body.routes)?body.routes[0]:null;
 const coords=r&&r.geometry&&Array.isArray(r.geometry.coordinates)?r.geometry.coordinates:null;
 if(!coords||coords.length<2)throw new Error("no route");
 return{coords,legs:Array.isArray(r.legs)?r.legs.map(l=>Number(l.distance)||0):[]};
}
// The street route a card draws: pickup → drop-off (once per trip), or,
// going to the pickup, car → pickup → drop-off (again only once the car has
// moved 400 m and a minute went by). A failure falls back to straight lines
// and is not asked again for 2 minutes.
function routeFor(r,token){
 const pick=okPt(r.pickup)?r.pickup:null,drop=okPt(r.dropoff)?r.dropoff:null,car=okPt(r.position)?r.position:null;
 const withCar=r.kind==="pickup"&&car&&pick;
 const key=`${r.id}|${withCar?"cpd":"pd"}`,hit=routeCache.get(key),now=Date.now();
 const pts=withCar?[car,pick].concat(drop?[drop]:[]):[pick,drop].filter(Boolean);
 if(pts.length<2)return Promise.resolve(null);
 if(hit){
  const fresh=hit.failed?now-hit.at<12e4:!withCar||now-hit.at<6e4||meters([hit.start.lng,hit.start.lat],[car.lng,car.lat])<400;
  if(fresh)return hit.promise;
 }
 const straight={coords:pts.map(p=>[p.lng,p.lat]),legs:[]};
 const promise=!token?Promise.resolve(Object.assign({straight:true},straight)):queued(()=>directions(pts,token)).catch(e=>{warn(`route of #${r.id} not drawn (${e&&e.message||e}); straight lines instead`);routeCache.set(key,{at:Date.now(),start:pts[0],failed:true,promise:Promise.resolve(Object.assign({straight:true},straight))});return Object.assign({straight:true},straight)});
 routeCache.delete(key);routeCache.set(key,{at:now,start:pts[0],promise});cap(routeCache,400);
 return promise;
}
// What the picture shows for each step (the approved drawing's colours).
function shapes(r,route){
 const pick=okPt(r.pickup)?[r.pickup.lng,r.pickup.lat]:null,drop=okPt(r.dropoff)?[r.dropoff.lng,r.dropoff.lat]:null,car=okPt(r.position)?[r.position.lng,r.position.lat]:null;
 const out={lines:[],marks:[],car:null,miles:null};
 const c=route?route.coords:null;
 if(r.kind==="pickup"&&c&&car&&pick){
  const legM=route.legs&&route.legs[0]?route.legs[0]:null;
  const[leg1,leg2]=legM!=null?splitAt(c,legM):[c,[]];
  if(leg2.length>1)out.lines.push({c:leg2,color:"#ffffff",w:2.4,dash:"1 6",op:.85,casing:false});
  out.lines.push({c:leg1,color:"#3B82F6",w:3.6,glow:true});
  out.car={p:car,brg:headingFrom(leg1),color:"#3B82F6"};
  out.miles=(legM!=null?legM:lineMeters(leg1))/1609.344;
 }else if(r.kind==="ontrip"&&c){
  if(car){const n=nearestOn(c,car);const done=c.slice(0,n.i).concat([n.pt]),rest=[n.pt].concat(c.slice(n.i));
   if(done.length>1)out.lines.push({c:done,color:"#9a9aa8",w:3,op:.45,casing:false});
   out.lines.push({c:rest,color:"#34C759",w:3.6,glow:true});
   out.car={p:n.d<250?n.pt:car,brg:bearing(c[Math.max(0,n.i-1)],c[Math.min(c.length-1,n.i)]),color:"#34C759"};
   out.miles=lineMeters(rest)/1609.344;
  }else out.lines.push({c,color:"#34C759",w:3.6,glow:true});
 }else if(r.kind==="wait"&&pick){
  if(c)out.lines.push({c,color:"#ffffff",w:2.4,dash:"1 6",op:.85,casing:false});
  out.marks.push({p:pick,kind:"pulse",color:"#E8C547",r:13});
  out.car={p:car&&meters(car,pick)<300?car:pick,brg:c?headingFrom(c):200,color:"#E8C547"};
 }else if(c){
  out.lines.push({c,grad:r.kind!=="cancelled",color:"#8b8b96",w:3.2,op:r.kind==="cancelled"?.6:1});
  if((r.kind==="search"||r.vip_pending)&&pick)out.marks.push({p:pick,kind:"pulse",color:r.vip_pending?"#E8C547":"#FF453A",r:14});
 }
 if(drop)out.marks.push({p:drop,kind:"ring",color:"#ffffff"});
 if(pick&&r.kind!=="wait")out.marks.push({p:pick,kind:"ring",color:"#E8C547"});
 return out;
}
// Web Mercator with Mapbox's 512-px tiles (the static image's own maths).
function merc(lng,lat,z){const ws=512*2**z,s=Math.sin(lat*Math.PI/180);return[(lng+180)/360*ws,(.5-Math.log((1+s)/(1-s))/(4*Math.PI))*ws]}
function unmerc(x,y,z){const ws=512*2**z;const lng=x/ws*360-180,n=Math.PI-2*Math.PI*y/ws;return[lng,Math.atan(Math.sinh(n))*180/Math.PI]}
function fitView(points){
 const xy=points.map(p=>merc(p[0],p[1],0));const xs=xy.map(p=>p[0]),ys=xy.map(p=>p[1]);
 const dx=Math.max(...xs)-Math.min(...xs),dy=Math.max(...ys)-Math.min(...ys);
 let z=Math.min(Math.log2((MAP_W-2*PAD_X)/Math.max(dx,1e-9)),Math.log2((MAP_H-2*PAD_Y)/Math.max(dy,1e-9)),MAX_Z);z=Math.max(2,z);
 const[lng,lat]=unmerc((Math.max(...xs)+Math.min(...xs))/2,(Math.max(...ys)+Math.min(...ys))/2,0);
 return{lng,lat,z:Math.round(z*100)/100};
}
function px(v,p){const[cx,cy]=merc(v.lng,v.lat,v.z),[x,y]=merc(p[0],p[1],v.z);return[x-cx+MAP_W/2,y-cy+MAP_H/2]}
const inFrame=(v,p,m)=>{const[x,y]=px(v,p);return x>=m&&x<=MAP_W-m&&y>=m&&y<=MAP_H-m};
function staticUrl(v,token){return`https://api.mapbox.com/styles/v1/mapbox/dark-v11/static/${v.lng.toFixed(6)},${v.lat.toFixed(6)},${v.z.toFixed(2)},0/${MAP_W}x${MAP_H}@2x?logo=false&attribution=false&access_token=${encodeURIComponent(token)}`}
// One picture per trip: kept while every key point still fits in it.
function viewFor(r,sh){
 const keyPts=[sh.car&&sh.car.p].concat(sh.marks.map(m=>m.p)).filter(Boolean);
 const all=keyPts.concat(...sh.lines.map(l=>l.c));
 if(!all.length)return null;
 const hit=viewCache.get(r.id);
 if(hit&&keyPts.every(p=>inFrame(hit,p,6)))return hit;
 const v=fitView(all);viewCache.delete(r.id);viewCache.set(r.id,v);cap(viewCache,400);return v;
}
let gradSeq=0;
function Overlay({sh,v,uid}){
 const pts=c=>{let out=[],last=null;for(const p of c){const q=px(v,p);if(!last||Math.abs(q[0]-last[0])+Math.abs(q[1]-last[1])>.6){out.push(q[0].toFixed(1)+","+q[1].toFixed(1));last=q}}return out.join(" ")};
 const kids=[el("defs",{key:"d"},el("filter",{id:`tbb${uid}`,x:"-50%",y:"-50%",width:"200%",height:"200%"},el("feGaussianBlur",{stdDeviation:3})))];
 sh.lines.forEach((l,i)=>{const P=pts(l.c);if(!P)return;
  if(l.grad){const a=px(v,l.c[0]),b=px(v,l.c[l.c.length-1]),gid=`tbg${uid}_${i}`;
   kids.push(el("defs",{key:`g${i}`},el("linearGradient",{id:gid,gradientUnits:"userSpaceOnUse",x1:a[0],y1:a[1],x2:b[0],y2:b[1]},el("stop",{offset:0,stopColor:"#E8C547"}),el("stop",{offset:1,stopColor:"#ffffff"}))));
   kids.push(el("polyline",{key:`c${i}`,points:P,fill:"none",stroke:"#06070a",strokeOpacity:.75,strokeWidth:l.w+3,strokeLinecap:"round",strokeLinejoin:"round"}));
   kids.push(el("polyline",{key:`l${i}`,points:P,fill:"none",stroke:`url(#${gid})`,strokeWidth:l.w,strokeOpacity:l.op||1,strokeLinecap:"round",strokeLinejoin:"round"}));return}
  if(l.glow)kids.push(el("polyline",{key:`w${i}`,points:P,fill:"none",stroke:l.color,strokeOpacity:.28,strokeWidth:l.w+9,strokeLinecap:"round",strokeLinejoin:"round",filter:`url(#tbb${uid})`}));
  if(l.casing!==false)kids.push(el("polyline",{key:`c${i}`,points:P,fill:"none",stroke:"#06070a",strokeOpacity:.75,strokeWidth:l.w+3,strokeLinecap:"round",strokeLinejoin:"round"}));
  kids.push(el("polyline",{key:`l${i}`,points:P,fill:"none",stroke:l.color,strokeWidth:l.w,strokeOpacity:l.op||1,strokeLinecap:"round",strokeLinejoin:"round",strokeDasharray:l.dash||undefined}))});
 sh.marks.forEach((m,i)=>{const[x,y]=px(v,m.p);
  if(m.kind==="pulse"){kids.push(el("circle",{key:`p${i}`,cx:x,cy:y,r:m.r,fill:m.color,opacity:.18}),el("circle",{key:`q${i}`,cx:x,cy:y,r:m.r*.62,fill:m.color,opacity:.28}),el("circle",{key:`a${i}`,className:"tb-pulse",cx:x,cy:y,r:m.r,fill:"none",stroke:m.color,strokeWidth:1.6}));return}
  const r=4.5;kids.push(el("circle",{key:`k${i}`,cx:x,cy:y,r:r+1.6,fill:"#05060a",opacity:.6}),el("circle",{key:`r${i}`,cx:x,cy:y,r,fill:"#0b1530",stroke:m.color,strokeWidth:2.1}));
  if(m.color==="#E8C547")kids.push(el("circle",{key:`i${i}`,cx:x,cy:y,r:r*.32,fill:m.color}))});
 if(sh.car){const[x,y]=px(v,sh.car.p),s=8;
  kids.push(el("g",{key:"car",transform:`translate(${x.toFixed(1)},${y.toFixed(1)})`},
   el("circle",{r:s+2,fill:"#05060a",opacity:.55}),el("circle",{r:s,fill:sh.car.color,stroke:"#0b0b0f",strokeWidth:1.5}),
   el("g",{transform:`rotate(${Math.round(sh.car.brg||0)})`},el("path",{d:`M0 ${-s*.62} L${s*.46} ${s*.48} L0 ${s*.24} L${-s*.46} ${s*.48}Z`,fill:"#fff",stroke:"#fff",strokeWidth:.8,strokeLinejoin:"round"}))))}
 return el("svg",{className:"ov",viewBox:`0 0 ${MAP_W} ${MAP_H}`,preserveAspectRatio:"xMidYMid slice","aria-hidden":"true"},kids);
}
const Thumb=React.memo(function Thumb({r}){
 const box=React.useRef(null);
 const[seen,setSeen]=React.useState(false),[route,setRoute]=React.useState(undefined),[bad,setBad]=React.useState(false);
 const uid=React.useMemo(()=>++gradSeq,[]);
 const token=getMapboxToken();
 React.useEffect(()=>{const node=box.current;if(!node||seen)return;
  if(typeof IntersectionObserver==="undefined"){setSeen(true);return}
  const io=new IntersectionObserver(es=>{if(es.some(e=>e.isIntersecting)){setSeen(true);io.disconnect()}},{rootMargin:"240px 0px"});
  io.observe(node);return()=>io.disconnect()},[seen]);
 const posKey=okPt(r.position)?`${r.position.lat.toFixed(5)},${r.position.lng.toFixed(5)}`:"";
 React.useEffect(()=>{if(!seen)return;let off=false;
  if(!token&&!tokenWarned){tokenWarned=true;warn("no Mapbox token: the cards' maps are drawn without streets")}
  routeFor(r,token).then(x=>{if(!off)setRoute(x||null)},e=>{warn(`route of #${r.id} failed`,e);if(!off)setRoute(null)});
  return()=>{off=true}},[seen,r.id,r.kind,posKey,token]);// eslint-disable-line
 const has=okPt(r.pickup)||okPt(r.dropoff);
 const sh=seen&&route!==undefined?shapes(r,route):null;
 if(sh&&sh.miles!=null){milesById.set(r.id,sh.miles);cap(milesById,400)}else if(sh)milesById.delete(r.id);
 const v=sh?viewFor(r,sh):null;
 React.useEffect(()=>setBad(false),[v&&v.lng,v&&v.lat,v&&v.z]);
 return el("div",{ref:box,className:"tb-thumb"+(has&&seen&&!v?" load":has&&!seen?" load":""),"aria-hidden":"true"},
  !has?el("span",{className:"none"},"Sin mapa"):null,
  v&&token&&!bad?el("img",{src:staticUrl(v,token),alt:"",decoding:"async",onError:()=>{warn(`map picture of #${r.id} did not load`);setBad(true)}}):null,
  v?el(Overlay,{sh,v,uid}):null);
},(a,b)=>{const k=r=>[r.id,r.kind,r.vip_pending?1:0,okPt(r.position)?`${r.position.lat.toFixed(5)},${r.position.lng.toFixed(5)}`:"",okPt(r.pickup)?`${r.pickup.lat},${r.pickup.lng}`:"",okPt(r.dropoff)?`${r.dropoff.lat},${r.dropoff.lng}`:""].join("|");return k(a.r)===k(b.r)});

// ── One trip ─────────────────────────────────────────────────────────────
function TripCard({r,flash,onOpen,onAct}){
 const[label,pillCls,dot]=pillOf(r);const now=nowOf(r,milesById.get(r.id));
 const steps=STEPS[r.kind]||[0,0,0,0];
 const act=(k,e)=>{e.stopPropagation();onAct(k,r)};
 const contact=!!r.driver_id||!!r.rider_id;
 const noDriver=!r.driver_id;
 const acts=r.vip_pending?[el("button",{type:"button",key:"vip",className:"tb-btn sm gold",onClick:e=>{e.stopPropagation();onOpen(r,e)}},el(Ico,{n:"check"}),"Aprobar VIP")]:
  noDriver&&(r.kind==="search"||r.kind==="reserved_open")?[el("button",{type:"button",key:"of",className:"tb-btn sm gold",onClick:e=>act("offer",e)},"Ofrecer"),r.can_boost?el("button",{type:"button",key:"bo",className:"tb-btn sm ghost",onClick:e=>act("boost",e)},el(Ico,{n:"plus"}),"Precio"):null]:
  contact?[el("button",{type:"button",key:"ca",className:"tb-btn sm ghost",onClick:e=>act("call",e)},el(Ico,{n:"phone"}),"Llamar"),el("button",{type:"button",key:"wr",className:"tb-btn sm ghost",onClick:e=>act("write",e)},el(Ico,{n:"msg"}),"Escribir")]:[];
 const riderSub=r.guest?"Pasajero · reserva web":r.rider_rating!=null?el("span",{className:"tb-cut"},"Pasajero · ",el("span",{className:"tb-star"},el(Star),r.rider_rating.toFixed(1))):"Pasajero";
 const driver=r.driver_id?el("div",{className:"tb-who"},el(Face,{url:r.driver_photo,face:r.driver_face,name:r.driver,size:38,id:r.driver_id}),
   el("div",null,el("div",{className:"n"},el("span",{className:"tb-cut"},r.driver||"Conductor"),r.driver_rating!=null?el("span",{className:"tb-star",style:{fontSize:12}},el(Star),r.driver_rating.toFixed(1)):null),
    el("div",{className:"m"},r.car?el("span",{className:"tb-cut",title:[r.car.make,r.car.model,r.car.year].filter(Boolean).join(" ")},carText(r.car)):el("span",null,"Sin carro registrado"),r.plate?el("span",{className:"tb-plate"},r.plate_state?el("i",null,r.plate_state):null,r.plate):null))):
  el("div",{className:"tb-who"},el("span",{className:r.vip_pending?"tb-nodrv gold":r.kind==="cancelled"?"tb-nodrv grey":"tb-nodrv"},"?"),el("div",null,el("div",{className:r.vip_pending||r.kind==="cancelled"?"n":"n red"},r.vip_pending?"Sin conductor todavía":"Sin conductor"),el("div",{className:"m"},el("span",{className:"tb-cut"},noDriverText(r)))));
 const open=e=>onOpen(r,e);
 return el("div",{className:"tb-card"+(flash?" flash":""),role:"link",tabIndex:0,"aria-label":`Abrir el viaje #${r.id}`,onClick:open,onAuxClick:e=>{if(e.button===1){e.preventDefault();window.open(tripHref(r.id),"_blank","noopener")}},onKeyDown:e=>{if(e.key==="Enter"&&e.target===e.currentTarget)open(e)}},
  el("span",{className:"tb-hint","aria-hidden":"true"},el(Ico,{n:"ext"}),"Un clic abre el viaje"),
  el("div",{className:"tb-cv"},el(CarPic,{tier:r.tier_key}),el("span",{className:"tb-tag"},r.tier_label||r.tier||"")),
  el("div",{className:"tb-mid"},
   el("div",{className:"tb-row1"},
    el("span",{className:`tb-pill ${pillCls}`},el("span",{className:"tb-dot",style:{background:dot}}),label),
    el("span",{className:"tb-id"},`#${r.id} · ${whenText(r)}`),
    r.tier_key==="vip"&&!r.vip_pending?el("span",{className:"tb-pill tb-p-vip"},"VIP"):null,
    r.airport?el("span",{className:"tb-chip"},el(Ico,{n:"plane"}),r.airport):null,
    r.port?el("span",{className:"tb-chip"},el(Ico,{n:"anchor"}),r.port):null,
    MARKET_NAME[r.market]?el("span",{className:"tb-mk"},MARKET_NAME[r.market]):null),
   el("div",{className:"tb-people"},
    el("div",{className:"tb-who"},el(Face,{url:r.rider_photo,face:r.rider_face,name:r.rider,size:38,id:r.rider_id||`trip ${r.id}`}),el("div",null,el("div",{className:"n"},el("span",{className:"tb-cut"},r.rider||"—")),el("div",{className:"m"},riderSub))),
    driver),
   el("div",{className:"tb-line"},el("i",{className:"a"}),el("span",{className:"from",title:r.from||""},r.from||"—"),el("span",{className:"to"},"→"),el("i",{className:"b"}),el("span",{title:r.to||""},r.to||"—")),
   el("div",{className:"tb-steps"+(r.kind==="cancelled"?" off":""),title:"Conductor asignado · Llegó a la recogida · En viaje · Terminado"},steps.map((x,i)=>el("b",{key:i,className:x>=1?"d":x>0?"h":""})))),
  el("div",{className:"tb-right"},
   el("div",{className:`tb-eta ${now.cls}`},now.big,now.small?el("small",{className:now.warn?"warn":undefined},now.small):null),
   el("div",{className:"tb-price"},money(r.price_shown!=null?r.price_shown:r.price)," ",r.payment?el("small",null,`· ${r.payment}`):null),
   acts.length?el("div",{className:"tb-acts"},acts):null),
  el(Thumb,{r}),
  el("span",{className:"tb-chev","aria-hidden":"true"},el(Ico,{n:"chev"})));
}

// ── Dialogs ──────────────────────────────────────────────────────────────
function Dialog({title,sub,onClose,children,width}){
 React.useEffect(()=>{const k=e=>{if(e.key==="Escape")onClose()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[onClose]);
 return el("div",{className:"tb-modal-bg",onMouseDown:e=>{if(e.target===e.currentTarget)onClose()},onClick:e=>e.stopPropagation()},
  el("div",{className:"tb-modal",role:"dialog","aria-modal":"true","aria-label":title,style:width?{maxWidth:width}:undefined},
   el("header",null,el("div",null,el("h2",null,title),sub?el("div",{className:"sub"},sub):null),el("button",{type:"button",className:"tb-x","aria-label":"Cerrar",onClick:onClose},"×")),
   children));
}
// "Llamar": both people of the trip with their phones (read when asked, from
// the trip page's own data — the list never carries phones).
function CallDialog({r,onClose,toast}){
 const[people,setPeople]=React.useState(null),[err,setErr]=React.useState(null);
 React.useEffect(()=>{let off=false;apiGet(`/admin/trips/${r.id}/page`,{retry:{maxAttempts:1}}).then(p=>{if(off)return;const out=[];
   if(p&&p.driver)out.push({role:"Conductor",name:p.driver.name||r.driver,phone:p.driver.phone||""});
   if(p&&p.rider)out.push({role:r.guest?"Pasajero · reserva web":"Pasajero",name:p.rider.name||r.rider,phone:p.rider.phone||""});
   setPeople(out)}).catch(e=>{warn(`phones of trip #${r.id} not read`,e);if(!off){setErr(errText(e));setPeople([])}});return()=>{off=true}},[r.id]);
 const copy=ph=>{try{navigator.clipboard.writeText(ph).then(()=>toast("Número copiado"),()=>toast("Selecciona el número para copiarlo"))}catch{toast("Selecciona el número para copiarlo")}};
 return el(Dialog,{title:`Llamar · viaje #${r.id}`,sub:"Márcalo desde tu teléfono. «Llamar» abre tu app de llamadas si la computadora tiene una.",onClose,width:460},
  people===null?el("div",{className:"tb-muted"},"Buscando los teléfonos…"):people.length===0?el("div",{className:"tb-muted"},"Este viaje no tiene a quién llamar."):
  people.map(p=>el("div",{key:p.role,className:"tb-mrow"},el("div",{style:{minWidth:0}},el("div",{className:"tb-muted"},`${p.role} · ${p.name||"—"}`),el("div",{className:"tb-phone"},p.phone?phoneFmt(p.phone):"Sin teléfono")),
   el("div",{style:{display:"flex",gap:6,flex:"none"}},el("button",{type:"button",className:"tb-btn sm",disabled:!p.phone,onClick:()=>copy(p.phone)},"Copiar"),p.phone?el("a",{className:"tb-btn sm gold",href:`tel:${p.phone}`,style:{textDecoration:"none"}},el(Ico,{n:"phone"}),"Llamar"):null))),
  err?el("div",{className:"tb-merr"},err):null);
}
// "Escribir": the support chat (CLAUDE.md #86) — the open one, or a first
// message that opens it. A web booking's rider has no account to write to.
function WriteDialog({r,onClose,navigate}){
 const choices=[r.driver_id?{id:r.driver_id,name:r.driver||"el conductor",role:"Conductor"}:null,r.rider_id?{id:r.rider_id,name:r.rider||"el pasajero",role:"Pasajero"}:null].filter(Boolean);
 const[who,setWho]=React.useState(choices.length===1?choices[0]:null);
 const[chat,setChat]=React.useState(undefined),[text,setText]=React.useState(""),[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 React.useEffect(()=>{if(!who)return;let off=false;setChat(undefined);
  apiGet(`/admin/users/${who.id}/support-chat`,{retry:{maxAttempts:1}}).then(x=>{if(off)return;if(x&&x.chat_id){navigate(`/soporte/chat/${x.chat_id}`);onClose()}else setChat(null)}).catch(e=>{warn("support chat not read",e);if(!off)setChat(null)});
  return()=>{off=true}},[who&&who.id]);// eslint-disable-line
 const send=async()=>{const message=text.trim();if(!message||busy||!who)return;setBusy(true);setErr(null);
  let persona=null;try{const v=JSON.parse(localStorage.getItem("si-persona-last")||"null");if(v&&typeof v.kind==="string")persona={kind:v.kind,name:v.kind==="name"?v.name:null}}catch(e){warn("persona not read",e)}
  try{const x=await apiPost(`/admin/users/${who.id}/support-chat`,persona?{message,persona}:{message},{retry:{maxAttempts:1}});navigate(`/soporte/chat/${x.chat_id}`);onClose()}catch(e){warn("first message failed",e);setBusy(false);setErr(errText(e))}};
 if(!who)return el(Dialog,{title:`Escribir · viaje #${r.id}`,sub:"Le llega como un mensaje de Soporte en su app, con aviso.",onClose,width:440},
  choices.length?el("div",{className:"tb-pick"},choices.map(c=>el("button",{type:"button",key:c.id,onClick:()=>setWho(c)},el("div",{className:"grow"},el("b",null,c.name),el("small",null,c.role))))):el("div",{className:"tb-muted"},"Este viaje no tiene a quién escribirle por la app."));
 const first=String(who.name||"").split(/\s+/)[0];
 return el(Dialog,{title:`Escribirle a ${who.name}`,sub:"Le llega como un mensaje de Soporte en su app, con aviso.",onClose,width:480},
  chat===undefined?el("div",{className:"tb-muted"},"Buscando su chat…"):
  el("textarea",{className:"tb-text",autoFocus:true,value:text,maxLength:2000,placeholder:`Hola ${first}, `,onChange:e=>setText(e.target.value)}),
  err?el("div",{className:"tb-merr"},err):null,
  el("footer",null,el("button",{type:"button",className:"tb-btn",onClick:onClose},"Cancelar"),el("button",{type:"button",className:"tb-btn gold",disabled:chat===undefined||!text.trim()||busy,onClick:send},busy?"Enviando…":"Enviar")));
}
// "Ofrecer": to the nearest by road (the dispatch decides) or to a driver
// the operator picks — the same POST /admin/trips/{id}/reassign as the trip
// page and the reservations page.
function OfferDialog({r,onClose,toast,done}){
 const resv=r.kind==="reserved_open";
 const[q,setQ]=React.useState(""),[list,setList]=React.useState(null),[pick,setPick]=React.useState("nearest"),[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 React.useEffect(()=>{let off=false;const t=setTimeout(()=>{apiGet(`/admin/reservations/${r.id}/drivers`,{query:q.trim()?{q:q.trim()}:undefined,retry:{maxAttempts:1}}).then(x=>{if(!off)setList(x&&Array.isArray(x.drivers)?x.drivers:[])}).catch(e=>{warn(`drivers for trip #${r.id} not read`,e);if(!off){setList([]);setErr(errText(e))}})},q?300:0);return()=>{off=true;clearTimeout(t)}},[q,r.id]);
 const chosen=pick==="nearest"?null:(list||[]).find(x=>x.id===pick)||null;
 const send=async()=>{if(busy)return;setBusy(true);setErr(null);
  try{const x=await apiPost(`/admin/trips/${r.id}/reassign`,chosen?{mode:"driver",driver_id:chosen.id}:{mode:"nearest"},{retry:{maxAttempts:1}});toast(x&&x.message||(chosen?`Viaje #${r.id} ofrecido a ${chosen.name}`:resv?"Listo: les avisamos a los conductores de la zona.":`Viaje #${r.id} ofrecido al más cercano`));done();onClose()}
  catch(e){warn(`offer of trip #${r.id} failed`,e);setBusy(false);setErr(errText(e))}};
 return el(Dialog,{title:`Ofrecer ${resv?"la reserva":"el viaje"} #${r.id}`,sub:resv?"Solo el conductor que elijas la ve y es suya cuando la acepte. «A los cercanos» les avisa a todos los de su categoría.":"Le llega como una oferta normal y queda asignado cuando la acepta. Si no la toma, sigue la cascada.",onClose,width:520},
  el("input",{className:"tb-input",type:"search",value:q,placeholder:"Buscar conductor por nombre o teléfono","aria-label":"Buscar conductor",onChange:e=>setQ(e.target.value)}),
  el("div",{className:"tb-pick"},
   el("button",{type:"button",className:pick==="nearest"?"on":"",onClick:()=>setPick("nearest")},el("div",{className:"grow"},el("b",null,resv?"Avisar a los cercanos":"Al más cercano"),el("small",null,resv?"Les llega un aviso a los de su categoría y la toma el primero.":"El que llega antes por la calle, con tráfico."))),
   list===null?el("div",{className:"tb-muted",style:{padding:"6px 2px"}},"Buscando conductores…"):
   list.filter(x=>x.id!==r.driver_id).map(x=>el("button",{type:"button",key:x.id,className:pick===x.id?"on":"",disabled:x.can_take===false||(!resv&&!x.online),onClick:()=>setPick(x.id)},
    el("span",{className:x.online?"tb-onl on":"tb-onl"}),
    el("div",{className:"grow"},el("b",{className:"tb-cut"},x.name),el("small",{className:"tb-cut"},[x.online?(x.busy?"En un viaje":"Conectado"):"Desconectado",[x.car,x.tier].filter(Boolean).join(" · ")||null,x.miles!=null?`${x.miles} mi`:null,x.same_state?null:"otro estado",x.can_take===false?"su carro no hace esta categoría":null].filter(Boolean).join(" · ")))))),
  err?el("div",{className:"tb-merr"},err):null,
  el("footer",null,el("button",{type:"button",className:"tb-btn",onClick:onClose},"Cancelar"),el("button",{type:"button",className:"tb-btn gold",disabled:busy,onClick:send},busy?"Enviando…":chosen?`Ofrecer a ${chosen.name}`:resv?"Avisar":"Ofrecer al más cercano")));
}
// guard-pin trip_boost (owner 2026-12-12): «+ Precio» on a trip nobody has
// taken — Cruise adds it to the driver's pay, the rider pays the same,
// drivers hear about it again (POST /admin/trips/{id}/boost). Up to $100 a
// time, $200 in all.
const BOOST_STEPS=[2,5,10];
function BoostDialog({r,onClose,toast,done}){
 const[pick,setPick]=React.useState(5),[other,setOther]=React.useState(""),[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 const already=Number(r.boost)||0,room=Math.max(0,200-already),now=r.driver_gets;
 const amount=pick==="other"?Number(String(other).replace(",",".")):pick;
 const ok=Number.isFinite(amount)&&amount>=1&&amount<=100&&amount<=room+1e-9;
 const go=async()=>{if(!ok||busy)return;setBusy(true);setErr(null);
  try{const x=await apiPost(`/admin/trips/${r.id}/boost`,{amount:Math.round(amount*100)/100},{retry:{maxAttempts:1}});toast(`Listo: el conductor que lo tome gana ${money(x&&x.driver_gets!=null?x.driver_gets:(now||0)+amount)}. Les avisamos otra vez a los conductores.`);done();onClose()}
  catch(e){warn(`boost of trip #${r.id} failed`,e);setBusy(false);setErr(errText(e))}};
 const chip=val=>el("button",{type:"button",key:String(val),className:"tb-btn sm"+(pick===val?" gold":""),disabled:busy||(val!=="other"&&val>room),onClick:()=>setPick(val)},val==="other"?"Otro":`+${money(val)}`);
 return el(Dialog,{title:`Subir el precio · #${r.id}`,sub:"Lo pone Cruise: el pasajero paga lo mismo y los conductores reciben el aviso otra vez.",onClose,width:440},
  el("div",{className:"tb-chips"},...BOOST_STEPS.map(chip),chip("other")),
  pick==="other"?el("input",{className:"tb-input",style:{marginTop:10},type:"text",inputMode:"decimal",placeholder:"Cuánto ($)",value:other,autoFocus:true,disabled:busy,onChange:e=>setOther(e.target.value)}):null,
  el("div",{style:{marginTop:12}},
   el("div",{className:"tb-mrow"},el("span",null,"El conductor gana ahora"),el("b",null,now!=null?money(now):"—")),
   el("div",{className:"tb-mrow"},el("span",null,"Con la subida"),el("b",{className:"gold"},ok&&now!=null?money(now+amount):"—")),
   el("div",{className:"tb-mrow"},el("span",null,"Paga el pasajero"),el("b",null,`${money(r.price_shown!=null?r.price_shown:r.price)} (no cambia)`)),
   already>0?el("div",{className:"tb-mrow"},el("span",null,"Ya subió"),el("b",null,`${money(already)} de $200.00`)):null),
  err?el("div",{className:"tb-merr"},err):null,
  el("footer",null,el("button",{type:"button",className:"tb-btn",onClick:onClose},"Cancelar"),el("button",{type:"button",className:"tb-btn gold",disabled:!ok||busy,onClick:go},busy?"Subiendo…":ok?`Subir ${money(amount)}`:"Subir")));
}

// ── The page ─────────────────────────────────────────────────────────────
function Kpi({on,dot,label,value,red,sub,onClick}){
 return el("button",{type:"button",className:"tb-kpi"+(on?" on":""),"aria-pressed":on,onClick},
  el("span",{className:"l"},el("span",{className:"tb-dot",style:{background:dot}}),label),
  el("span",{className:"v"+(red&&value>0?" red":"")},value==null?"·":String(value)),
  el("span",{className:"s"},sub||" "));
}
function liveSub(l){if(!l||!l.n)return"nadie en un viaje";const a=[];if(l.arrived)a.push(`${l.arrived} ${l.arrived===1?"llegó":"llegaron"}`);if(l.pickup)a.push(`${l.pickup} en camino`);if(l.ontrip)a.push(`${l.ontrip} en viaje`);return a.join(" · ")}
function resvSub(x){if(!x||!x.n)return"ninguna por delante";const a=[];if(x.next)a.push(`${String(x.next.day||"").toLowerCase()} ${noZone(x.next.clock)}`.trim());if(x.open)a.push(`${x.open} sin conductor`);return a.join(" · ")}

function TripsBoard({category}){
 ensureCss();
 const navigate=useNavigate();
 const st0=(()=>{try{return window.history.state&&window.history.state.usr||{}}catch{return{}}})();
 const[tab,setTabState]=React.useState(()=>st0.cruiseTab||tabForCategory(category)||memo.tab||"vivo");
 const[market,setMarketState]=React.useState(MARKETS.some(m=>m[0]===memo.market)?memo.market:"all");
 const[q,setQ]=React.useState("");
 const[data,setData]=React.useState(memo.data[tab]||null),[err,setErr]=React.useState(null);
 const[,tick]=React.useState(0);
 const[modal,setModal]=React.useState(null),[toastMsg,setToastMsg]=React.useState(null);
 const prevSig=React.useRef(new Map()),[flash,setFlash]=React.useState(new Set());
 const searchRef=React.useRef(null),loadRef=React.useRef(()=>{}),toastTimer=React.useRef(0);
 const toast=React.useCallback(m=>{setToastMsg(m);clearTimeout(toastTimer.current);toastTimer.current=setTimeout(()=>setToastMsg(null),4e3)},[]);
 React.useEffect(()=>()=>clearTimeout(toastTimer.current),[]);
 const setTab=t=>{if(t===tab)return;memo.tab=t;setTabState(t);setData(memo.data[t]||null);setErr(null)};
 const setMarket=m=>{memo.market=m;try{localStorage.setItem("cruise-trips-market",m)}catch(e){warn("market not saved",e)}setMarketState(m)};
 React.useEffect(()=>{const t=st0.cruiseTab||tabForCategory(category);if(t&&t!==tab)setTab(t)},[category]);// eslint-disable-line
 React.useEffect(()=>{let off=false,timer=null;
  const load=async()=>{clearTimeout(timer);if(document.visibilityState!=="visible"){timer=setTimeout(load,8e3);return}
   try{const query=tab==="vivo"?{tab,search_in_live:"true"}:{tab};
    const d=await apiGet("/admin/trips/board",{query,retry:{maxAttempts:1},timeoutMs:9e3});if(off)return;
    if(d&&Array.isArray(d.rows)){
     const changed=new Set();const ps=prevSig.current;
     for(const r of d.rows){const s=sig(r);if(ps.has(r.id)&&ps.get(r.id)!==s)changed.add(r.id);ps.set(r.id,s)}
     if(changed.size){setFlash(changed);setTimeout(()=>{if(!off)setFlash(new Set())},1700)}
     memo.data[tab]=d;setData(d);setErr(null)}
    else warn("unexpected board answer",d);
   }catch(e){warn("board not loaded",e);if(!off)setErr(errText(e))}
   if(!off)timer=setTimeout(load,8e3)};
  loadRef.current=load;prevSig.current=new Map();load();
  const vis=()=>{if(document.visibilityState==="visible")load()};document.addEventListener("visibilitychange",vis);
  return()=>{off=true;clearTimeout(timer);document.removeEventListener("visibilitychange",vis);loadRef.current=()=>{}}},[tab]);
 React.useEffect(()=>{const i=setInterval(()=>tick(x=>x+1),1e3);return()=>clearInterval(i)},[]);
 // "/" jumps to the search, like the drawing's key hint.
 React.useEffect(()=>{const k=e=>{if(e.key!=="/"||e.ctrlKey||e.metaKey||e.altKey)return;const t=e.target;if(t&&(t.isContentEditable||/^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName)))return;e.preventDefault();searchRef.current&&searchRef.current.focus()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[]);

 const counts=data&&data.counts||{};
 const K=data&&data.kpis?(data.kpis[market]||data.kpis.all||null):null;
 const qq=q.trim().toLowerCase().replace(/^#/,"");
 const rows=(data&&data.rows||[]).filter(r=>(market==="all"||r.market===market)&&(!qq||String(r.id)===qq||[r.rider,r.driver,r.from,r.to,r.airline,r.plate,r.port,r.airport,r.tier_label,r.car&&r.car.make,r.car&&r.car.model].some(v=>String(v||"").toLowerCase().includes(qq))));
 const open=(r,e)=>{if(e&&(e.metaKey||e.ctrlKey)){window.open(tripHref(r.id),"_blank","noopener");return}navigate(`/viajes/viaje/sql_${r.id}`)};
 const onAct=(k,r)=>setModal({k,r});
 const close=()=>setModal(null);
 const done=()=>loadRef.current();
 const kpi=(id,dot,label,value,sub,red)=>el(Kpi,{key:id,on:tab===id,dot,label,value,sub,red,onClick:()=>setTab(id)});
 return el("div",{className:"tb-page"},
  el("div",{className:"tb-top"},
   el("div",{style:{minWidth:0}},el("h1",null,"Viajes"),el("p",null,"Todo en un solo lugar · se actualiza solo · un clic en un viaje abre su página")),
   el("div",{className:"tb-tools"},
    el("div",{className:"tb-seg",role:"group","aria-label":"Estado"},MARKETS.map(([m,label])=>el("button",{type:"button",key:m,className:m===market?"on":"","aria-pressed":m===market,onClick:()=>setMarket(m)},label,el("em",null,data?String(tabCount(counts,tab,m)):"·")))),
    el("button",{type:"button",className:"tb-btn gold",onClick:()=>navigate("/viajes/nuevo")},el(Ico,{n:"plus"}),"Nuevo viaje"))),
  el("div",{className:"tb-kpis"},
   kpi("vivo","#34C759","En vivo",K?K.live.n:null,K?liveSub(K.live):""),
   kpi("busca","#FF453A","Buscando conductor",K?K.search.n:null,K?(K.search.n?`el más largo ${clock(ago(K.search.oldest))}`:"nadie esperando"):"",true),
   kpi("reservas","#E8C547","Reservas",K?K.reservas.n:null,K?resvSub(K.reservas):""),
   kpi("hechos","#9FD8AE","Terminados hoy",K?K.hechos.n:null,K?`${money(K.hechos.collected)} cobrado`:""),
   kpi("cancel","#8b8b96","Cancelados hoy",K?K.cancel.n:null,K?(K.cancel.by_rider?`${K.cancel.by_rider} por el pasajero`:K.cancel.n?"ninguno por el pasajero":"ninguno hoy"):"")),
  el("div",{className:"tb-bar"},
   el("div",{className:"tb-seg",role:"tablist","aria-label":"Viajes"},TABS.map(([id,label])=>{const n=tabCount(counts,id,market);return el("button",{type:"button",role:"tab",key:id,className:(id===tab?"on":"")+(id==="busca"&&n>0?" hot":""),"aria-selected":id===tab,onClick:()=>setTab(id)},label,el("em",null,data?String(n):"·"))})),
   el("label",{className:"tb-search"},el(Ico,{n:"search"}),el("input",{ref:searchRef,type:"search",value:q,placeholder:"Buscar viaje, persona, placa o lugar","aria-label":"Buscar viajes",onChange:e=>setQ(e.target.value),onKeyDown:e=>{if(e.key==="Escape"){setQ("");e.currentTarget.blur()}}}),el("span",{className:"tb-kbd","aria-hidden":"true"},"/"))),
  err&&data?el("div",{className:"tb-err"},`No se pudo actualizar: ${err}. Se muestra lo último.`):null,
  el("section",{className:"tb-list","aria-label":"Lista de viajes"},
   data===null?(err?el("div",{className:"tb-empty"},`No se pudo cargar la lista: ${err}`):[0,1,2].map(i=>el("div",{key:i,className:"tb-skel"}))):
   rows.length===0?el("div",{className:"tb-empty"},q.trim()?"Nada coincide con la búsqueda.":EMPTY[tab]):
   rows.map(r=>el(TripCard,{key:r.id,r,flash:flash.has(r.id),onOpen:open,onAct}))),
  modal&&modal.k==="call"?el(CallDialog,{r:modal.r,onClose:close,toast}):null,
  modal&&modal.k==="write"?el(WriteDialog,{r:modal.r,onClose:close,navigate}):null,
  modal&&modal.k==="offer"?el(OfferDialog,{r:modal.r,onClose:close,toast,done}):null,
  modal&&modal.k==="boost"?el(BoostDialog,{r:modal.r,onClose:close,toast,done}):null,
  toastMsg?el("div",{className:"tb-toast",role:"status"},toastMsg):null);
}

export{TripsBoard};
