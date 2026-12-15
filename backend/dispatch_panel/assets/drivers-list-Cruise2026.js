/*! guard-pin panel_drivers_list: Conductores moderno (dueño 2026-12-14, dibujo aprobado panel_redesign/conductores; antes 2026-11-18 https://claude.ai/artifact/3PRGKiMqbLtYVhYC8DdG5H) - chunk escrito a mano, sin fuente React (CLAUDE.md #30). Franja "Ahora" con las fotos de quién está en línea, las 4 etapas para empezar a manejar (son el filtro; las pestañas Todos / En línea se quedan dentro de la etapa), filtros y una tabla: foto + nivel (#109), estado con su tiempo, carro con la foto de su categoría (/static/tiers) + placa del estado + color + zona, categorías, semana, aceptación en anillo, app ("vieja") y acciones Ficha · Llamar · Escribir (chat de soporte, #86) · Mapa / Ofrecer / En línea; "⋯" con lo demás. Bajo ~880 px de ancho de la página cada conductor es una tarjeta (antes se esconden categorías, app y los íconos; siguen en "⋯"). Datos: GET /admin/people/drivers cada 15 s con la página a la vista ("Cargar más" agranda la primera página: size). Si este chunk falla se ve la página de antes. */
import{r as React,j as J,y as useNavigate}from"./vendor-react-DprhJQz-.js";
import{W as apiGet,L as apiPost}from"./index-CuQT_62K.js";
import{Modal,CallModal,OfferModal,PayModal,ensureCss as ensureProfileCss}from"./user-profile-Cruise2026.js";
import{a as createPerson}from"./users-DWu98l86.js";

function el(type,props,...kids){
 const p=Object.assign({},props||{});const key=p.key;delete p.key;
 const c=kids.filter(k=>k!==undefined);
 if(c.length===1)p.children=c[0];else if(c.length>1)p.children=c;
 return c.length>1?J.jsxs(type,p,key):J.jsx(type,p,key);
}
const warn=(...a)=>{try{console.warn("[Drivers]",...a)}catch{}};

const CSS=`
.dl-page{container-type:inline-size;container-name:dl;display:flex;flex-direction:column;color:#e9e9ee;min-width:0;font-size:14px;line-height:1.45;--dl-cols:190px 150px minmax(190px,1fr) 140px 100px 46px 110px 222px}
.dl-page *{box-sizing:border-box}
.dl-top{display:flex;align-items:flex-end;justify-content:space-between;gap:12px 16px;flex-wrap:wrap;margin-bottom:14px}
.dl-top h1{margin:0;font-size:26px;font-weight:800;letter-spacing:-.01em;line-height:1.45;color:#fff}
.dl-top p{margin:1px 0 0;color:#8b8b96;font-size:13.5px}
.dl-tools{display:flex;gap:10px;align-items:center;flex-wrap:wrap}
.dl-seg{display:inline-flex;background:#121218;border:1px solid #22222a;border-radius:12px;padding:3px;gap:2px;flex-wrap:wrap}
.dl-seg button{border:0;background:transparent;padding:6px 12px;border-radius:9px;font-family:inherit;font-weight:600;font-size:13px;line-height:1.45;color:#a3a3b0;cursor:pointer;white-space:nowrap}
.dl-seg button:hover{color:#fff}
.dl-seg button.on{background:#26262f;color:#fff;box-shadow:0 1px 0 #ffffff10 inset}
.dl-seg button em{font-style:normal;color:#6f6f7a;font-weight:600;margin-left:4px}
.dl-seg button.on em{color:#E8C547}
.dl-seg.gold button.on{background:#E8C547;color:#16130a;box-shadow:none}
.dl-search{display:flex;align-items:center;gap:8px;width:280px;max-width:100%;height:38px;background:#121218;border:1px solid #22222a;border-radius:11px;padding:0 12px;color:#6f6f7a;cursor:text}
.dl-search:focus-within{border-color:#E8C54788}
.dl-search svg{width:15px;height:15px;flex:none}
.dl-search input{flex:1;min-width:0;background:transparent;border:0;outline:0;color:#e9e9ee;font-family:inherit;font-size:13px;padding:0}
.dl-search input::placeholder{color:#6f6f7a;opacity:1}
.dl-search input::-webkit-search-cancel-button{filter:invert(.6)}
.dl-kbd{font-family:inherit;font-weight:600;font-size:10.5px;line-height:1.3;color:#a3a3b0;background:#1d1d25;border:1px solid #2c2c36;border-bottom-width:2px;border-radius:5px;padding:1px 5px;flex:none}
.dl-btn{border-radius:11px;padding:9px 14px;font-family:inherit;font-weight:700;font-size:13px;line-height:1.45;border:1px solid #2a2a33;background:#16161c;color:#e9e9ee;display:inline-flex;gap:7px;align-items:center;white-space:nowrap;cursor:pointer}
.dl-btn svg{width:15px;height:15px;flex:none}
.dl-btn:hover{border-color:#3a3a45}
.dl-btn[disabled]{opacity:.5;cursor:default}
.dl-btn.gold{background:#E8C547;color:#16130a;border-color:#E8C547}
.dl-btn.gold:hover{background:#F0D060}
.dl-card{background:#14141a;border:1px solid #1f1f27;border-radius:16px}
.dl-now{padding:10px 16px;display:flex;align-items:center;gap:12px 18px;flex-wrap:wrap;margin-bottom:12px}
.dl-now .lab{font-size:10.5px;letter-spacing:.09em;color:#7d7d88;font-weight:800}
.dl-now .big{font-size:22px;font-weight:800;line-height:1.3;color:#fff;white-space:nowrap}
.dl-now .big small{font-size:13px;color:#a3a3b0;font-weight:600;margin-left:4px}
.dl-stack{display:flex;align-items:center}
.dl-stack>*{margin-left:-9px;border-radius:50%;box-shadow:0 0 0 2px #14141a}
.dl-stack>*:first-child{margin-left:0}
.dl-stack button{border:0;padding:0;background:none;cursor:pointer;display:inline-flex}
.dl-more{width:30px;height:30px;border-radius:50%;background:#26262f;display:grid;place-items:center;font-size:11px;font-weight:800;color:#cfcfd8}
.dl-cnt{display:flex;gap:8px 16px;font-size:13px;color:#cfcfd8;flex-wrap:wrap}
.dl-cnt span{display:flex;gap:7px;align-items:center;white-space:nowrap}
.dl-cnt b{color:#fff}
.dl-dot{width:8px;height:8px;border-radius:50%;display:inline-block;flex:none}
.dl-maplink{margin-left:auto;color:#E8C547;font-weight:700;display:inline-flex;gap:6px;align-items:center;background:none;border:0;cursor:pointer;font-family:inherit;font-size:14px;padding:4px 0}
.dl-maplink svg{width:15px;height:15px}
.dl-maplink:hover{color:#F0D060}
.dl-cap{font-size:10.5px;letter-spacing:.09em;color:#7d7d88;font-weight:800;margin:0 2px 7px}
.dl-cap span{letter-spacing:0;font-weight:500;color:#6f6f7a}
.dl-pipe{display:grid;grid-template-columns:minmax(0,1fr) 22px minmax(0,1fr) 22px minmax(0,1fr) 22px minmax(0,1fr);align-items:stretch;margin-bottom:12px}
.dl-ar{color:#3a3a45;display:grid;place-items:center}
.dl-ar svg{width:18px;height:18px}
.dl-stg{display:block;width:100%;min-width:0;text-align:left;background:#14141a;border:1px solid #1f1f27;border-radius:16px;padding:10px 14px;color:#e9e9ee;font-family:inherit;font-size:14px;line-height:1.45;cursor:pointer}
.dl-stg:hover{border-color:#2f2f3a}
.dl-stg .t{font-size:12px;font-weight:700;color:#a3a3b0;display:flex;gap:8px;align-items:center}
.dl-stg .t i{font-style:normal;width:19px;height:19px;border-radius:50%;background:#22222b;display:grid;place-items:center;font-size:10.5px;color:#cfcfd8;flex:none}
.dl-stg .v{font-size:24px;font-weight:800;margin-top:2px;display:flex;align-items:center;justify-content:space-between;gap:8px;line-height:1.3;color:#fff;min-width:0}
.dl-stg .v .x{font-size:12px;font-weight:600;color:#8b8b96;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.dl-stg .bar{display:block;height:4px;border-radius:3px;background:#22222b;margin:6px 0 5px;overflow:hidden}
.dl-stg .bar b{display:block;height:100%;border-radius:3px;transition:width .4s ease}
.dl-stg .s{display:block;font-size:11.5px;color:#7d7d88;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.dl-stg.hot{border-color:#FF453A44}
.dl-stg.hot .v{color:#FF7B72}
.dl-stg.on{border-color:#E8C54788;background:linear-gradient(180deg,#221d0e,#14141a)}
.dl-stg.on .t i{background:#E8C547;color:#16130a}
.dl-filters{display:flex;gap:8px;align-items:center;flex-wrap:wrap;margin-bottom:10px}
.dl-dd{position:relative;display:inline-flex;gap:6px;align-items:center;font-size:12.5px;font-weight:600;color:#c9c9d2;background:#121218;border:1px solid #22222a;border-radius:10px;padding:6px 10px;white-space:nowrap;cursor:pointer;line-height:1.45}
.dl-dd:hover{border-color:#2f2f3a}
.dl-dd:focus-within{border-color:#E8C547}
.dl-dd.on{border-color:#E8C54766;color:#fff}
.dl-dd svg{width:13px;height:13px;color:#7d7d88;flex:none}
.dl-dd b{color:#fff;font-weight:700}
.dl-dd select{position:absolute;inset:0;width:100%;height:100%;opacity:0;cursor:pointer;font-family:inherit;font-size:13px}
.dl-dd select option{background:#1C1C24;color:#fff}
.dl-push{margin-left:auto}
.dl-tbl{background:#14141a;border:1px solid #1f1f27;border-radius:18px;overflow:hidden}
.dl-scroll{overflow-x:auto}
.dl-th,.dl-tr{display:grid;grid-template-columns:var(--dl-cols);gap:10px;align-items:center;padding:0 16px}
.dl-th{height:34px;font-size:10.5px;letter-spacing:.08em;color:#6f6f7a;font-weight:700;border-bottom:1px solid #1f1f27;background:#121218;white-space:nowrap}
.dl-th .c-act{text-align:right}
.dl-tr{min-height:60px;padding-top:6px;padding-bottom:6px;border-bottom:1px solid #1b1b22;cursor:pointer;outline:0;transition:background .15s}
.dl-tr:last-child{border-bottom:0}
.dl-tr:hover,.dl-tr:focus-visible,.dl-tr.open{background:linear-gradient(90deg,#1b1810,#16161c 60%);box-shadow:inset 3px 0 0 #E8C547}
.dl-who{display:flex;gap:10px;align-items:center;min-width:0}
.dl-who .n{font-weight:700;font-size:13.5px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#fff}
.dl-who .s{font-size:12px;color:#8b8b96;white-space:nowrap;display:flex;gap:4px;align-items:center}
.dl-lvl{font-size:9.5px;font-weight:800;border-radius:6px;padding:1px 6px;letter-spacing:.03em;line-height:1.45}
.dl-ring{border-radius:50%;flex:none;display:inline-block}
.dl-av{border-radius:50%;overflow:hidden;flex:none;display:grid;place-items:center;background:#2a2a33;color:#cfcfd8;font-weight:800;box-shadow:0 0 0 2px #0b0b0f;line-height:1}
.dl-av img{width:100%;height:100%;object-fit:cover;display:block}
.dl-state{min-width:0}
.dl-pill{font-size:12px;font-weight:700;border-radius:20px;padding:2px 9px;display:inline-flex;gap:6px;align-items:center;white-space:nowrap;line-height:1.45;max-width:100%}
.dl-pill .dl-dot{width:7px;height:7px}
.dl-state small{display:block;font-size:11.5px;color:#7d7d88;margin-top:2px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.dl-link{border:0;background:none;padding:0;color:inherit;font-family:inherit;font-size:inherit;font-weight:inherit;line-height:inherit;cursor:pointer;text-decoration:none}
.dl-link:hover,.dl-link:focus-visible{color:#E8C547;text-decoration:underline;text-underline-offset:2px}
.dl-p-green{color:#5BD879;background:#34C7591f}
.dl-p-blue{color:#6CA2FF;background:#3B82F622}
.dl-p-red{color:#FF7B72;background:#FF453A22}
.dl-p-gold{color:#E8C547;background:#E8C54722}
.dl-p-grey{color:#a3a3b0;background:#ffffff0d}
.dl-veh{display:flex;gap:10px;align-items:center;min-width:0}
.dl-carimg{position:relative;display:grid;place-items:center;flex:none;width:70px;height:34px}
.dl-carimg:before{content:"";position:absolute;inset:18% 4% 8%;background:radial-gradient(closest-side,#3a3a48aa,transparent);border-radius:50%}
.dl-carimg img{position:relative;width:100%;display:block;filter:drop-shadow(0 6px 6px #0008) brightness(1.18)}
.dl-carimg svg{position:relative;width:28px;height:28px;color:#3a3a45}
.dl-veh .m{font-size:12.5px;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#fff}
.dl-veh .p{display:flex;gap:6px;align-items:center;margin-top:3px;min-width:0}
.dl-veh .p .z{font-size:11.5px;color:#8b8b96;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;min-width:0}
.dl-plate{display:inline-flex;align-items:center;gap:5px;font-family:"Segoe UI Mono",Consolas,ui-monospace,monospace;font-weight:700;font-size:11px;line-height:1;letter-spacing:.06em;color:#e9e9ee;background:#1c1c24;border:1px solid #2e2e38;border-radius:6px;padding:3px 6px;white-space:nowrap;flex:none;text-transform:uppercase}
.dl-plate i{font-style:normal;font-family:Inter,system-ui,sans-serif;font-weight:800;font-size:9px;color:#16130a;background:#cfcfd6;border-radius:3px;padding:1px 3px;letter-spacing:0}
.dl-tiers{display:flex;gap:4px;flex-wrap:nowrap;min-width:0;overflow:hidden}
.dl-tch{font-size:10px;font-weight:800;border-radius:6px;padding:2px 5px;background:#22222b;color:#cfcfd8;white-space:nowrap;line-height:1.45}
.dl-tch.vip{background:#E8C54722;color:#E8C547}
.dl-tch.more{background:transparent;color:#7d7d88}
.dl-wk{min-width:0}
.dl-wk b{font-size:14px;display:block;color:#fff;font-weight:700;white-space:nowrap}
.dl-wk small{font-size:11.5px;color:#7d7d88;white-space:nowrap}
.dl-mute{color:#8b8b96}
.dl-ringpct{display:block}
.dl-appv{font-size:12px;color:#cfcfd8;white-space:nowrap;display:inline-flex;gap:5px;align-items:center}
.dl-old{font-size:10px;font-weight:800;color:#FF7B72;background:#FF453A1f;border-radius:5px;padding:1px 5px}
.dl-act{display:flex;gap:6px;justify-content:flex-end;align-items:center;white-space:nowrap}
.dl-ico{width:30px;height:30px;border-radius:9px;border:1px solid #2a2a33;background:#16161c;display:grid;place-items:center;color:#9a9aa6;cursor:pointer;padding:0;flex:none}
.dl-ico:hover{color:#fff;border-color:#3a3a45}
.dl-ico svg{width:15px;height:15px}
.dl-act .dl-btn{padding:5px 9px;font-size:12px;min-width:86px;justify-content:center}
.dl-offer{color:#E8C547;border-color:#E8C54755;background:#E8C5471a}
.dl-tr:hover .dl-offer,.dl-tr:focus-visible .dl-offer,.dl-offer:focus-visible{background:#E8C547;color:#16130a;border-color:#E8C547}
.dl-dots{width:22px;height:30px;border:0;background:transparent;color:#7d7d88;border-radius:8px;display:grid;place-items:center;cursor:pointer;padding:0;flex:none}
.dl-dots svg{width:16px;height:16px}
.dl-dots:hover,.dl-dots.on{background:#22222b;color:#fff}
.dl-menu{position:fixed;z-index:70;width:240px;padding:6px;background:#1E1E26;border:1px solid rgba(255,255,255,.1);border-radius:16px;box-shadow:0 18px 40px rgba(0,0,0,.45);box-sizing:border-box}
.dl-mi{display:flex;align-items:center;gap:10px;min-height:36px;padding:6px 12px;border-radius:10px;font-size:13.5px;color:#F4F4F5;background:transparent;border:0;font-family:inherit;width:100%;text-align:left;cursor:pointer;box-sizing:border-box}
.dl-mi:hover{background:#262630}
.dl-mi[disabled]{opacity:.45;cursor:default;background:transparent}
.dl-mi.red{color:#FF9496}
.dl-mi small{margin-left:auto;color:rgba(244,244,245,.55);font-size:11.5px}
.dl-hr{height:1px;background:rgba(255,255,255,.08);margin:4px 6px}
.dl-foot{display:flex;justify-content:space-between;align-items:center;gap:12px;flex-wrap:wrap;color:#7d7d88;font-size:12.5px;margin-top:10px}
.dl-moreb{color:#cfcfd8;font-weight:600;background:none;border:0;cursor:pointer;font-family:inherit;font-size:12.5px;display:inline-flex;gap:4px;align-items:center;padding:4px 0}
.dl-moreb svg{width:13px;height:13px}
.dl-moreb:hover{color:#fff}
.dl-moreb[disabled]{opacity:.6;cursor:default}
.dl-empty{padding:30px 18px;color:#8b8b96;font-size:14px}
.dl-skel{height:46px;margin:7px 16px;border-radius:10px;background:linear-gradient(90deg,#1a1a21,#202029,#1a1a21);background-size:200% 100%;animation:dl-sk 1.2s infinite linear}
@keyframes dl-sk{to{background-position:-200% 0}}
@media (prefers-reduced-motion:reduce){.dl-skel{animation:none}.dl-stg .bar b{transition:none}}
.dl-toast{position:fixed;left:50%;bottom:calc(28px + env(safe-area-inset-bottom,0px));transform:translateX(-50%);z-index:80;background:#F4F4F5;color:#14141A;font-size:13.5px;font-weight:600;padding:12px 18px;border-radius:14px;box-shadow:0 12px 30px rgba(0,0,0,.4);max-width:calc(100vw - 32px)}
.dl-form{display:flex;flex-direction:column;gap:12px}
.dl-form label{display:flex;flex-direction:column;gap:6px;font-size:12.5px;font-weight:600;color:rgba(255,255,255,.7)}
.dl-in{height:40px;box-sizing:border-box;background:#14141A;border:1px solid rgba(255,255,255,.12);border-radius:12px;color:#fff;padding:0 12px;font-family:inherit;font-size:13.5px;outline:0}
.dl-in:focus{border-color:#E8C547}
.dl-in.bad{border-color:#E5484D}
.dl-two{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:12px}
@container dl (max-width:1239px){
 .dl-tbl{--dl-cols:190px 150px minmax(170px,1fr) 100px 46px 110px 222px}
 .c-tiers{display:none}
}
@container dl (max-width:1099px){
 .dl-tbl{--dl-cols:180px 146px minmax(170px,1fr) 96px 46px 222px}
 .c-app{display:none}
}
@container dl (max-width:959px){
 .dl-tbl{--dl-cols:180px 146px minmax(170px,1fr) 96px 46px 118px}
 .dl-act .dl-ico{display:none}
 .dl-pipe{grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}
 .dl-ar{display:none}
}
@container dl (max-width:879px){
 .dl-top h1{font-size:23px}
 .dl-tools,.dl-search{width:100%}
 .dl-search{flex:1 1 200px}
 .dl-maplink{margin-left:0}
 .dl-push{margin-left:0}
 .dl-scroll{overflow-x:visible}
 .dl-th{display:none}
 .dl-tr{grid-template-columns:auto minmax(0,1fr) auto;grid-template-areas:"who who acc" "now now now" "car car car" "wk act act";row-gap:10px;padding:14px}
 .c-who{grid-area:who}.c-now{grid-area:now}.c-car{grid-area:car}.c-wk{grid-area:wk}.c-acc{grid-area:acc;justify-self:end}.c-act{grid-area:act;flex-wrap:wrap;row-gap:6px}
 .c-tiers,.c-app{display:none}
 .dl-act .dl-ico{display:grid}
 .dl-two{grid-template-columns:minmax(0,1fr)}
}
/* tablet: the cards go two per row */
@container dl (min-width:600px) and (max-width:879px){
 .dl-scroll>[role=table]{display:grid;grid-template-columns:repeat(2,minmax(0,1fr))}
 .dl-th,.dl-empty{grid-column:1/-1}
 .dl-tr:nth-child(even){border-right:1px solid #1b1b22}
 .dl-tr:nth-last-child(2):nth-child(even){border-bottom:0}
}
/* cards: the buttons get their own line under the week */
@container dl (max-width:879px){
 .dl-tr{grid-template-areas:"who who acc" "now now now" "car car car" "wk wk wk" "act act act"}
 .c-act{justify-content:flex-start}
}
@container dl (max-width:599px){
 .dl-stg .v{flex-wrap:wrap;row-gap:2px}
 .dl-stg .v .dl-pill{white-space:normal}
}
/* phone and tablet: finger-sized targets (40 px), same look */
@container dl (max-width:879px){
 .dl-ico,.dl-dots{width:40px;height:40px;border-radius:11px}
 .dl-btn{padding:10px 14px}
 .dl-act .dl-btn{padding:10.5px 12px}
 .dl-seg button{padding:11px 14px}
 .dl-dd{padding:11px 12px}
 .dl-search{height:44px}
 .dl-search input{align-self:stretch}
 .dl-maplink{padding:10px 0}
 .dl-link,.dl-stack>button{position:relative}
 .dl-link::after{content:"";position:absolute;inset:-12px -4px}
 .dl-stack>button::after{content:"";position:absolute;inset:-3px}
}
`;
function ensureCss(){if(typeof document==="undefined"||document.getElementById("dl-css"))return;const s=document.createElement("style");s.id="dl-css";s.textContent=CSS;document.head.appendChild(s)}

// Line icons from the approved drawing (fixed strings, never data).
const ICONS={
 search:'<circle cx="11" cy="11" r="6.5"/><path d="M20 20l-4.2-4.2"/>',
 plus:'<path d="M12 5v14M5 12h14"/>',
 map:'<path d="M9 4L3 6v14l6-2 6 2 6-2V4l-6 2-6-2z"/><path d="M9 4v14M15 6v14"/>',
 chev:'<path d="M9 6l6 6-6 6"/>',
 chevd:'<path d="M6 9l6 6 6-6"/>',
 user:'<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0116 0"/>',
 phone:'<path d="M5 4h4l2 5-2.5 1.5a11 11 0 005 5L15 13l5 2v4a1 1 0 01-1 1A16 16 0 014 5a1 1 0 011-1z"/>',
 msg:'<path d="M4 5h16v11H9l-5 4z"/><path d="M8 9.5h8M8 12.5h5"/>',
 send:'<path d="M21 3L10 14M21 3l-7 18-4-7-7-4z"/>',
 online:'<circle cx="12" cy="12" r="3"/><path d="M6.3 6.3a8 8 0 000 11.4M17.7 6.3a8 8 0 010 11.4"/>',
 car:'<path d="M5 16V12l2-5h10l2 5v4"/><path d="M3 16h18v3H3z"/><circle cx="7.5" cy="16" r="1"/><circle cx="16.5" cy="16" r="1"/>',
 shield:'<path d="M12 3l8 3v6c0 4.5-3.4 7.8-8 9-4.6-1.2-8-4.5-8-9V6z"/><path d="M8.5 12l2.5 2.5 4.5-5"/>',
 dots:'<circle cx="12" cy="5.5" r="1.3"/><circle cx="12" cy="12" r="1.3"/><circle cx="12" cy="18.5" r="1.3"/>'};
const Ico=({n,size})=>el("svg",{viewBox:"0 0 24 24",fill:"none",stroke:"currentColor",strokeWidth:1.8,strokeLinecap:"round",strokeLinejoin:"round",width:size,height:size,"aria-hidden":"true",focusable:"false",dangerouslySetInnerHTML:{__html:ICONS[n]||""}});

const STAGES=[
 ["faltan_docs","Faltan documentos","se registraron y no terminaron","#8b8b96"],
 ["en_revision","Esperan revisión","documentos completos · revisar en Verificación","#FF453A"],
 ["lista_espera","Lista de espera","esperan un cupo para empezar","#3B82F6"],
 ["aprobados","Aprobados","pueden conectarse y manejar","#E8C547"]];
const STAGE_NAME={faltan_docs:"con documentos por subir",en_revision:"esperando revisión",lista_espera:"en lista de espera",aprobados:"aprobados"};
const LISTS=[["todos","Todos"],["en_linea","En línea"],["bloqueados","Bloqueados"],["desactivados","Desactivados"],["eliminados","Eliminados"]];
const IN_STAGE={todos:"n",en_linea:"online"};// the tabs that stay inside a stage
const LIST_NAME={todos:"conductores",en_linea:"en línea",bloqueados:"bloqueados",desactivados:"desactivados",eliminados:"eliminados"};
const MARKETS=[["all","Todos los estados"],["AL","Alabama"],["FL","Florida"]];
// Every other state with drivers (2026-11-30, dueño: "quiero ver todos los de new york"): GET /admin/people/drivers manda `states` con cuántos hay en cada uno.
const US_STATES={AL:"Alabama",AK:"Alaska",AZ:"Arizona",AR:"Arkansas",CA:"California",CO:"Colorado",CT:"Connecticut",DE:"Delaware",DC:"Washington D. C.",FL:"Florida",GA:"Georgia",HI:"Hawái",ID:"Idaho",IL:"Illinois",IN:"Indiana",IA:"Iowa",KS:"Kansas",KY:"Kentucky",LA:"Luisiana",ME:"Maine",MD:"Maryland",MA:"Massachusetts",MI:"Míchigan",MN:"Minnesota",MS:"Misisipi",MO:"Misuri",MT:"Montana",NE:"Nebraska",NV:"Nevada",NH:"Nuevo Hampshire",NJ:"Nueva Jersey",NM:"Nuevo México",NY:"Nueva York",NC:"Carolina del Norte",ND:"Dakota del Norte",OH:"Ohio",OK:"Oklahoma",OR:"Oregón",PA:"Pensilvania",PR:"Puerto Rico",RI:"Rhode Island",SC:"Carolina del Sur",SD:"Dakota del Sur",TN:"Tennessee",TX:"Texas",UT:"Utah",VT:"Vermont",VA:"Virginia",WA:"Washington",WV:"Virginia Occidental",WI:"Wisconsin",WY:"Wyoming"};
const TIERS=[["","todas"],["standard","Standard"],["compact","Compact"],["electric_pro","Electric Pro"],["premium","Premium"],["vip","VIP"],["none","Sin vehículo"]];
const SORTS=[["en_linea","en línea primero"],["nombre","nombre"],["recientes","más recientes"],["ganancias","más ganancias"]];
// The category pictures are the app's own (backend/static/tiers).
const TIER_IMG={standard:"standard",compact:"compact",electric_pro:"electric_pro",premium:"premium",vip:"vip"};
// Levels (CLAUDE.md #109), the drawing's colours.
const LEVEL={plata:["PLATA","#c9ccd6","#c9ccd61f"],oro:["ORO","#E8C547","#E8C54722"],platino:["PLATINO","#9fd8e8","#9fd8e81f"],elite:["ÉLITE","#e0a8ff","#c77dff26"]};
const COL={gold:"#E8C547",blue:"#3B82F6",green:"#34C759",grey:"#8E8E98",red:"#FF453A",off:"#3a3a45"};
const LIVE={en_viaje:["En viaje",COL.green,"dl-p-green"],yendo:["Yendo a recoger",COL.blue,"dl-p-blue"],en_recogida:["En la recogida",COL.blue,"dl-p-blue"],libre:["Libre",COL.gold,"dl-p-gold"],sin_senal:["Sin señal",COL.grey,"dl-p-grey"]};
const PAGE=25,MAX_SHOWN=400;
const VIEW_KEY="cruise-drivers-view";

const memo={view:null,data:new Map()};
function readView(){
 if(memo.view)return memo.view;
 const d={stage:"aprobados",list:"todos",state:"all",tier:"",sort:"en_linea",q:"",shown:PAGE,mode:"lista"};
 try{const v=JSON.parse(sessionStorage.getItem(VIEW_KEY)||"null");if(v&&typeof v==="object"){
  if(v.stage===null||STAGES.some(s=>s[0]===v.stage))d.stage=v.stage;
  if(LISTS.some(s=>s[0]===v.list))d.list=v.list;
  if(d.stage&&!IN_STAGE[d.list])d.list="todos";
  if(MARKETS.some(s=>s[0]===v.state)||(typeof v.state==="string"&&/^[A-Z]{2}$/.test(v.state)))d.state=v.state;
  if(TIERS.some(s=>s[0]===v.tier))d.tier=v.tier;
  if(SORTS.some(s=>s[0]===v.sort))d.sort=v.sort;
  if(typeof v.q==="string")d.q=v.q.slice(0,80);
  if(v.mode==="mapa")d.mode="mapa";
 }}catch(e){warn("saved view unreadable",e)}
 return d;
}
function saveView(v){memo.view=v;try{sessionStorage.setItem(VIEW_KEY,JSON.stringify({stage:v.stage,list:v.list,state:v.state,tier:v.tier,sort:v.sort,q:v.q}))}catch(e){warn("view not saved",e)}}
const keyOf=v=>[v.stage||"",v.list,v.state,v.tier,v.sort,v.q.trim(),v.shown].join("|");

const money=v=>"$"+Number(v||0).toLocaleString("en-US",{minimumFractionDigits:2,maximumFractionDigits:2});
function span(iso){const t=Date.parse(iso||"");if(!isFinite(t))return"";const m=Math.max(0,Math.round((Date.now()-t)/6e4));if(m<1)return"menos de 1 min";if(m<60)return`${m} min`;const h=Math.floor(m/60);if(h<24){const r=m%60;return r&&h<5?`${h} h ${r} min`:`${h} h`}const d=Math.round(h/24);return d===1?"1 día":`${d} días`}
const initials=n=>String(n||"").split(/\s+/).filter(Boolean).slice(0,2).map(w=>w[0].toUpperCase()).join("")||"·";
const plat=p=>p==="ios"?"iOS":p==="android"?"Android":p==="web"?"Web":p?String(p):"";

// What the driver is doing now: pill, its colour, the line under it and
// the trip it is about (the "#872" opens it).
function nowOf(r){
 const acct=r.account,lv=r.live||{},t=lv.trip;
 if(acct==="blocked")return{label:"Bloqueado",cls:"dl-p-red",color:COL.red,sub:"cuenta bloqueada"};
 if(acct==="deactivated")return{label:"Desactivado",cls:"dl-p-grey",color:COL.off,sub:"cuenta desactivada"};
 if(acct==="deleted"||acct==="pending_deletion")return{label:"Eliminado",cls:"dl-p-grey",color:COL.off,sub:"cuenta eliminada"};
 const L=LIVE[lv.state];
 if(L){
  const o={label:L[0],color:L[1],cls:L[2],trip:t||null,sub:""};
  if(lv.state==="en_viaje"||lv.state==="yendo")o.sub=t&&t.eta_min!=null?`llega en ${t.eta_min} min`:t?(lv.state==="yendo"?`va por ${t.rider||"su pasajero"}`:`lleva a ${t.rider||"su pasajero"}`):"";
  else if(lv.state==="en_recogida")o.sub=t&&t.since?`esperando · ${span(t.since)}`:"esperando al pasajero";
  else if(lv.state==="libre")o.sub=lv.online_since?`en línea desde hace ${span(lv.online_since)}`:"en línea";
  else o.sub=lv.last_seen?`último dato hace ${span(lv.last_seen)}`:"sin datos de su app";
  return o;
 }
 if(r.stage==="faltan_docs")return{label:"Faltan documentos",cls:"dl-p-grey",color:COL.off,sub:r.verification==="rejected"?"rechazado: debe reenviarlos":"no terminó de registrarse"};
 if(r.stage==="en_revision")return{label:"Espera revisión",cls:"dl-p-red",color:COL.off,sub:"subió todos sus documentos"};
 if(r.stage==="lista_espera")return{label:"Lista de espera",cls:"dl-p-blue",color:COL.off,sub:"espera un cupo"};
 return{label:"Desconectado",cls:"dl-p-grey",color:COL.off,sub:lv.last_seen?`hace ${span(lv.last_seen)}`:"nunca se conectó"};
}

function Face({url,name,size,ring,id}){
 const[bad,setBad]=React.useState(false);
 React.useEffect(()=>setBad(false),[url]);
 const pic=url&&!bad?el("img",{src:url,alt:"",loading:"lazy",decoding:"async",onError:()=>{warn(`photo of #${id} did not load`);setBad(true)}}):initials(name);
 const inner=el("span",{className:"dl-av",style:{width:size,height:size,fontSize:Math.round(size*.36)}},pic);
 return el("span",{className:"dl-ring",style:{background:ring||"#2a2a33",width:size+6,height:size+6,padding:3}},inner);
}

function CarPic({tier}){
 const[bad,setBad]=React.useState(false);
 const f=TIER_IMG[tier];
 return el("span",{className:"dl-carimg","aria-hidden":"true"},f&&!bad?el("img",{src:`/static/tiers/${f}.png`,alt:"",loading:"lazy",decoding:"async",onError:()=>{warn(`car picture ${f} did not load`);setBad(true)}}):el(Ico,{n:"car"}));
}

function Ring({pct}){
 if(pct==null)return el("span",{className:"dl-mute"},"—");
 const r=15,c=2*Math.PI*r,col=pct>=90?"#34C759":pct>=80?"#E8C547":"#FF7B72";
 return el("svg",{className:"dl-ringpct",width:40,height:40,viewBox:"0 0 40 40",role:"img","aria-label":`Acepta el ${pct} %`},
  el("circle",{cx:20,cy:20,r,fill:"none",stroke:"#26262f",strokeWidth:4}),
  el("circle",{cx:20,cy:20,r,fill:"none",stroke:col,strokeWidth:4,strokeLinecap:"round",strokeDasharray:`${c*pct/100} ${c}`,transform:"rotate(-90 20 20)"}),
  el("text",{x:20,y:24,textAnchor:"middle",fill:"#fff",fontSize:10.5,fontWeight:800,fontFamily:"inherit"},String(pct)));
}

// "Escribir": the open support chat if there is one, else a first message
// (the same steps as the Mapa en vivo and the ficha).
function WriteModal({d,onClose,navigate}){
 const[chat,setChat]=React.useState(undefined),[text,setText]=React.useState(""),[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 React.useEffect(()=>{let off=false;apiGet(`/admin/users/${d.id}/support-chat`,{retry:{maxAttempts:1}}).then(r=>{if(off)return;if(r&&r.chat_id){navigate(`/soporte/chat/${r.chat_id}`);onClose()}else setChat(null)}).catch(e=>{warn("support chat lookup failed",e);if(!off)setChat(null)});return()=>{off=true}},[d.id]);// eslint-disable-line
 const send=async()=>{const message=text.trim();if(!message||busy)return;setBusy(true);setErr(null);
  let persona=null;try{const v=JSON.parse(localStorage.getItem("si-persona-last")||"null");if(v&&typeof v.kind==="string")persona={kind:v.kind,name:v.kind==="name"?v.name:null}}catch(e){warn("persona unreadable",e)}
  try{const r=await apiPost(`/admin/users/${d.id}/support-chat`,persona?{message,persona}:{message},{retry:{maxAttempts:1}});navigate(`/soporte/chat/${r.chat_id}`);onClose()}catch(e){warn("first message failed",e);setBusy(false);setErr(e instanceof Error?e.message:String(e))}};
 const first=String(d.name||"").split(/\s+/)[0];
 return el(Modal,{title:`Escribirle a ${d.short}`,sub:"Le llega como un mensaje de Soporte en su app, con aviso.",onClose,width:480},
  chat===undefined?el("div",{className:"up-muted"},"Buscando su chat…"):
  el("textarea",{className:"up-text",autoFocus:true,value:text,maxLength:2000,placeholder:`Hola ${first}, `,onChange:e=>setText(e.target.value)}),
  err?el("div",{className:"up-err"},err):null,
  el("footer",null,el("button",{type:"button",className:"up-btn",onClick:onClose},"Cancelar"),el("button",{type:"button",className:"up-btn gold",disabled:chat===undefined||!text.trim()||busy,onClick:send},busy?"Enviando…":"Enviar")));
}

// "+ Agregar conductor": the old page's create flow (users-DWu98l86.js),
// same fields, same call.
function AddModal({onClose,onDone,toast}){
 const[f,setF]=React.useState({first:"",last:"",phone:"",tier:"",plate:""}),[bad,setBad]=React.useState({}),[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 const set=k=>e=>setF(x=>Object.assign({},x,{[k]:e.target.value}));
 const save=async()=>{if(busy)return;const b={};if(!f.first.trim())b.first=1;if(!f.last.trim())b.last=1;if(!f.phone.trim())b.phone=1;setBad(b);if(Object.keys(b).length)return;
  setBusy(true);setErr(null);const name=`${f.first.trim()} ${f.last.trim()}`.trim();
  try{const r=await createPerson("driver",{firstName:f.first.trim(),lastName:f.last.trim(),phone:f.phone.trim(),email:null,vehicleType:f.tier||null,vehiclePlate:f.plate.trim()||null});
   const w=r&&Array.isArray(r.warnings)?r.warnings:[];toast(w.length?`${name} registrado — ${w.join(" · ")}`:`${name} registrado`);onDone();onClose()}
  catch(e){warn("add failed",e);setBusy(false);setErr(e instanceof Error?e.message:String(e))}};
 const inp=(k,label,extra)=>el("label",null,label,el("input",Object.assign({className:"dl-in"+(bad[k]?" bad":""),value:f[k],onChange:set(k)},extra||{})));
 return el(Modal,{title:"Agregar conductor",sub:"Queda registrado y sigue con sus documentos en la app.",onClose,width:520},
  el("form",{className:"dl-form",onSubmit:e=>{e.preventDefault();save()}},
   el("div",{className:"dl-two"},inp("first","Nombre",{autoFocus:true,autoComplete:"off"}),inp("last","Apellido",{autoComplete:"off"})),
   inp("phone","Teléfono",{inputMode:"tel",autoComplete:"off"}),
   el("div",{className:"dl-two"},
    el("label",null,"Categoría del vehículo (opcional)",el("select",{className:"dl-in",value:f.tier,onChange:set("tier")},[el("option",{key:"",value:""},"Sin definir")].concat(TIERS.filter(t=>t[0]&&t[0]!=="none").map(([v,l])=>el("option",{key:v,value:v},l))))),
    inp("plate","Placa (opcional)",{autoComplete:"off"})),
   el("button",{type:"submit",style:{display:"none"},"aria-hidden":"true",tabIndex:-1})),
  err?el("div",{className:"up-err"},err):null,
  el("footer",null,el("button",{type:"button",className:"up-btn",onClick:onClose,disabled:busy},"Cancelar"),el("button",{type:"button",className:"up-btn gold",onClick:save,disabled:busy},busy?"Guardando…":"Guardar conductor")));
}

// "⋯": everything else the old menu had (pay now, out of line, the account).
function RowMenu({r,at,onClose,act}){
 const ref=React.useRef(null);
 React.useEffect(()=>{
  const down=e=>{if(ref.current&&!ref.current.contains(e.target))onClose()};
  const key=e=>{if(e.key==="Escape")onClose()};
  const away=()=>onClose();
  document.addEventListener("mousedown",down);document.addEventListener("keydown",key);window.addEventListener("resize",away);window.addEventListener("scroll",away,true);
  return()=>{document.removeEventListener("mousedown",down);document.removeEventListener("keydown",key);window.removeEventListener("resize",away);window.removeEventListener("scroll",away,true)}},[onClose]);
 const lv=r.live||{},online=lv.state&&lv.state!=="desconectado";
 const items=[el("button",{key:"f",type:"button",className:"dl-mi",onClick:()=>act("ficha",r)},"Ver ficha"),
  el("button",{key:"c",type:"button",className:"dl-mi",onClick:()=>act("call",r)},"Llamar"),
  el("button",{key:"w",type:"button",className:"dl-mi",onClick:()=>act("write",r)},"Escribir por soporte")];
 if(r.presence_switch&&!(lv.trip))items.push(el("button",{key:"o",type:"button",className:"dl-mi",onClick:()=>act("offer",r)},"Ofrecerle un viaje"));
 if(online)items.push(el("button",{key:"m",type:"button",className:"dl-mi",onClick:()=>act("map",r)},"Ver en el mapa"));
 if(lv.trip)items.push(el("button",{key:"t",type:"button",className:"dl-mi",onClick:()=>act("trip",r)},`Abrir su viaje #${lv.trip.id}`));
 if(r.pending_balance>0)items.push(el("button",{key:"p",type:"button",className:"dl-mi",onClick:()=>act("pay",r)},"Pagar ahora",el("small",null,money(r.pending_balance))));
 const tail=[];
 if(r.presence_switch){
  if(lv.online)tail.push(el("button",{key:"off",type:"button",className:"dl-mi",onClick:()=>act("presence_off",r)},"Sacarlo de línea"));
  else tail.push(el("button",{key:"on",type:"button",className:"dl-mi",disabled:r.go_online_disabled,onClick:()=>act("presence_on",r)},"Ponerlo en línea",r.go_online_disabled?el("small",null,"GO desactivado"):undefined));
 }
 tail.push(el("button",{key:"b",type:"button",className:"dl-mi red",onClick:()=>act("account",r)},"Desactivar o bloquear…"));
 const h=items.length*38+tail.length*38+30;
 const top=at.bottom+6+h>window.innerHeight-8?Math.max(8,at.top-6-h):at.bottom+6;
 const left=Math.max(8,Math.min(at.right-240,window.innerWidth-248));
 return el("div",{ref,className:"dl-menu",role:"menu",style:{top,left},onClick:e=>e.stopPropagation()},...items,el("div",{className:"dl-hr"}),...tail);
}

// The labelled button of a row: Ofrecer (free), Mapa (on the road or no
// signal), En línea (approved and offline), Revisar (documents complete,
// nobody decided yet), nothing for the rest.
function mainAction(r,connecting){
 const st=(r.live||{}).state;
 if(r.stage==="en_revision"&&r.account==="active")return{kind:"verify",label:"Revisar",icon:"shield",title:"Revisar sus documentos en Verificación"};
 if(st==="libre"&&r.presence_switch)return{kind:"offer",label:"Ofrecer",icon:"send",cls:"dl-offer",title:`Ofrecerle un viaje a ${r.short}`};
 if(st&&st!=="desconectado"&&LIVE[st])return{kind:"map",label:"Mapa",icon:"map",title:`Ver a ${r.short} en el mapa`};
 if(r.presence_switch)return connecting?{kind:"wait",label:"Conectando…",icon:"online",disabled:true,title:"Esperando a su app"}:
  {kind:"presence_on",label:"En línea",icon:"online",disabled:!!r.go_online_disabled,title:r.go_online_disabled?"GO desactivado para esta cuenta":`Ponerlo en línea (le pide a la app de ${r.short} que se conecte)`};
 return null;
}

function Row({r,open,onMenu,onOpen,act,connecting}){
 const now=nowOf(r);
 const v=r.vehicle;
 const week=r.week||{trips:0,earnings:0};
 const acc=r.acceptance==null?null:Math.round(r.acceptance*100);
 const app=r.app||{};
 const lvl=LEVEL[r.level];
 const tiers=r.tiers||[];
 const stop=e=>e.stopPropagation();
 const main=mainAction(r,connecting);
 const carName=v?[v.make,v.model,v.year].filter(Boolean).join(" ")||"Vehículo sin datos":"Sin vehículo";
 const carSub=[v&&v.color,r.zone].filter(Boolean).join(" · ")||(v?"":"Sin zona");
 return el("div",{role:"row",tabIndex:0,className:"dl-tr"+(open?" open":""),onClick:onOpen,onKeyDown:e=>{if(e.key==="Enter"&&e.target===e.currentTarget)onOpen()}},
  el("div",{className:"dl-who c-who",role:"cell"},el(Face,{url:r.photo_url,name:r.name,size:36,ring:now.color,id:r.id}),
   el("div",{style:{minWidth:0}},el("div",{className:"n",title:r.rating!=null?`${r.name} · ★ ${Number(r.rating).toFixed(2)}`:r.name},r.name),
    el("div",{className:"s"},`#${r.id}`,lvl?" · ":null,lvl?el("span",{className:"dl-lvl",style:{color:lvl[1],background:lvl[2]}},lvl[0]):null))),
  el("div",{className:"dl-state c-now",role:"cell"},
   el("span",{className:`dl-pill ${now.cls}`},el("span",{className:"dl-dot",style:{background:now.color}}),now.label),
   el("small",null,now.trip?el(React.Fragment,null,el("button",{type:"button",className:"dl-link",title:`Abrir el viaje #${now.trip.id}`,onClick:e=>{stop(e);act("trip",r)}},`#${now.trip.id}`),now.sub?` · ${now.sub}`:""):now.sub)),
  el("div",{className:"dl-veh c-car",role:"cell"},el(CarPic,{tier:r.car_tier}),
   el("div",{style:{minWidth:0}},el("div",{className:"m",title:carName},carName),
    el("div",{className:"p"},v&&v.plate?el("span",{className:"dl-plate"},v.plate_state?el("i",null,v.plate_state):null,v.plate):null,el("span",{className:"z",title:carSub},carSub)))),
  el("div",{className:"dl-tiers c-tiers",role:"cell",title:tiers.join(" · ")||undefined},tiers.length?[...tiers.slice(0,2).map(t=>el("span",{key:t,className:"dl-tch"+(t==="VIP"?" vip":"")},t)),tiers.length>2?el("span",{key:"+",className:"dl-tch more"},`+${tiers.length-2}`):null]:el("span",{className:"dl-mute"},"—")),
  el("div",{className:"dl-wk c-wk",role:"cell"},el("b",null,money(week.earnings)),el("small",null,`${week.trips===1?"1 viaje":`${week.trips} viajes`} · semana`)),
  el("div",{className:"c-acc",role:"cell"},el(Ring,{pct:acc})),
  el("div",{className:"c-app",role:"cell"},el("span",{className:"dl-appv",title:app.version||undefined},[plat(app.platform),app.build!=null?String(app.build):""].filter(Boolean).join(" · ")||"—",app.old?el("span",{className:"dl-old",title:"Varias versiones detrás de la flota"},"vieja"):null)),
  el("div",{className:"dl-act c-act",role:"cell",onClick:stop},
   el("button",{type:"button",className:"dl-ico",title:"Ver ficha","aria-label":`Ver la ficha de ${r.name}`,onClick:()=>act("ficha",r)},el(Ico,{n:"user"})),
   el("button",{type:"button",className:"dl-ico",title:"Llamar","aria-label":`Llamar a ${r.name}`,onClick:()=>act("call",r)},el(Ico,{n:"phone"})),
   el("button",{type:"button",className:"dl-ico",title:"Escribir por soporte","aria-label":`Escribirle a ${r.name} por soporte`,onClick:()=>act("write",r)},el(Ico,{n:"msg"})),
   main?el("button",{type:"button",className:"dl-btn"+(main.cls?" "+main.cls:""),disabled:!!main.disabled,title:main.title,onClick:()=>act(main.kind,r)},el(Ico,{n:main.icon}),main.label):null,
   el("button",{type:"button",className:"dl-dots"+(open?" on":""),title:"Más acciones","aria-label":`Más acciones para ${r.name}`,"aria-haspopup":"menu","aria-expanded":open,onClick:e=>onMenu(e.currentTarget.getBoundingClientRect())},el(Ico,{n:"dots"}))));
}

// A dropdown that looks like the drawing's ("Categoría: todas ▾") over a
// native select (keyboard and screen readers keep working).
function Drop({label,value,on,aria,current,onChange,children,push}){
 return el("label",{className:"dl-dd"+(on?" on":"")+(push?" dl-push":"")},label,value!=null?el("b",null,value):null,el(Ico,{n:"chevd"}),
  el("select",{"aria-label":aria,value:current,onChange},children));
}

/*! guard-pin drivers_map_tab: pestaña «Mapa» = drivers-map-Cruise2026.js (dueño 2026-11-30, dibujo RerccJxhSrUgWU8Bmdvwws) */
const DriversMapLazy=React.lazy(()=>import("./drivers-map-Cruise2026.js").then(x=>({default:x.DriversMap})));
function DriversList(){
 ensureCss();ensureProfileCss();
 const navigate=useNavigate();
 const[view,setViewState]=React.useState(readView);
 const[qText,setQText]=React.useState(view.q);
 const[data,setData]=React.useState(()=>memo.data.get(keyOf(view))||null),[err,setErr]=React.useState(null),[loadedKey,setLoadedKey]=React.useState(null);
 const[menu,setMenu]=React.useState(null),[modal,setModal]=React.useState(null),[toastMsg,setToastMsg]=React.useState(null);
 const[nonce,setNonce]=React.useState(0),[connecting,setConnecting]=React.useState(()=>new Set());
 const toastTimer=React.useRef(0),pending=React.useRef(new Map()),searchRef=React.useRef(null);
 const toast=React.useCallback(m=>{setToastMsg(m);clearTimeout(toastTimer.current);toastTimer.current=setTimeout(()=>setToastMsg(null),4e3)},[]);
 React.useEffect(()=>()=>clearTimeout(toastTimer.current),[]);
 const setView=patch=>setViewState(v=>{const n=Object.assign({},v,patch);if(!("shown"in patch))n.shown=PAGE;saveView(n);return n});
 const reload=React.useCallback(()=>setNonce(n=>n+1),[]);
 const syncConnecting=()=>setConnecting(new Set(pending.current.keys()));

 // The search waits for the typing to stop.
 React.useEffect(()=>{if(qText===view.q)return;const t=setTimeout(()=>setView({q:qText}),300);return()=>clearTimeout(t)},[qText]);// eslint-disable-line
 // "/" jumps to the search, like the drawing's hint.
 React.useEffect(()=>{const k=e=>{if(e.key!=="/"||e.ctrlKey||e.metaKey||e.altKey)return;const t=e.target;if(t&&(t.isContentEditable||/^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName)))return;if(document.querySelector(".up-modal-bg"))return;if(searchRef.current){e.preventDefault();searchRef.current.focus()}};document.addEventListener("keydown",k);return()=>document.removeEventListener("keydown",k)},[]);

 React.useEffect(()=>{if(view.mode==="mapa")return;let off=false,timer=null;const k=keyOf(view);
  const cached=memo.data.get(k);if(cached){setData(cached);setLoadedKey(k)}
  const every=()=>pending.current.size?5e3:view.shown>100?3e4:15e3;
  const load=async()=>{clearTimeout(timer);if(document.visibilityState!=="visible"){timer=setTimeout(load,every());return}
   try{const query={list:view.list,state:view.state,sort:view.sort,page:"1",size:String(view.shown)};
    if(view.stage)query.stage=view.stage;if(view.tier)query.tier=view.tier;if(view.q.trim())query.q=view.q.trim();
    const d=await apiGet("/admin/people/drivers",{query,retry:{maxAttempts:1},timeoutMs:12e3});if(off)return;
    if(d&&Array.isArray(d.rows)){memo.data.set(k,d);if(memo.data.size>30)memo.data.delete(memo.data.keys().next().value);setData(d);setLoadedKey(k);setErr(null);
     // A "Ponerlo en línea" waits for the app: say so when it never came.
     let changed=false;
     for(const[id,p]of pending.current){const row=d.rows.find(x=>x.id===id);if(row&&row.live&&row.live.online===p.want){pending.current.delete(id);changed=true}else if(Date.now()-p.at>2e4){pending.current.delete(id);changed=true;if(p.want)toast(`${p.name} no se conectó en 20 s: su app puede estar cerrada o sin señal.`)}}
     if(changed)syncConnecting();
    }else warn("unexpected answer",d);
   }catch(e){const msg=e instanceof Error?e.message:String(e);warn("list did not load:",msg);if(!off)setErr(msg)}
   if(!off)timer=setTimeout(load,every())};
  load();
  const vis=()=>{if(document.visibilityState==="visible")load()};document.addEventListener("visibilitychange",vis);
  return()=>{off=true;clearTimeout(timer);document.removeEventListener("visibilitychange",vis)}},[keyOf(view),nonce,view.mode]);// eslint-disable-line

 const presence=async(r,want)=>{
  try{await apiPost(`/admin/drivers/${r.id}/presence`,{online:want},{retry:{maxAttempts:1}});
   if(want){pending.current.set(r.id,{want,at:Date.now(),name:r.short});syncConnecting();toast(`Le pedimos a la app de ${r.short} que se conecte.`)}
   else toast(`${r.short} quedó fuera de línea.`);
   reload()}
  catch(e){const msg=e instanceof Error?e.message:String(e);warn(`presence ${want?"on":"off"} for #${r.id} failed:`,msg);toast(`No se pudo ${want?"conectar":"desconectar"} a ${r.short}: ${msg}`)}};
 const act=(what,r)=>{setMenu(null);
  switch(what){
   case"ficha":navigate(`/personas/driver/sql_${r.id}`);break;
   case"account":navigate(`/personas/driver/sql_${r.id}`,{state:{profileTab:"cuenta"}});break;
   case"map":navigate("/mapa",{state:{driverId:r.id}});break;
   case"trip":if(r.live&&r.live.trip)navigate(`/viajes/viaje/sql_${r.live.trip.id}`);break;
   case"presence_on":presence(r,true);break;
   case"presence_off":presence(r,false);break;
   case"verify":navigate("/verificacion");break;
   case"wait":break;
   default:setModal({kind:what,r});
  }};

 const d=data;
 const strip=d&&d.strip||{online:0,libres:0,yendo:0,en_viaje:0,sin_senal:0};
 const faces=d&&Array.isArray(d.faces)?d.faces:[];
 const stages=d&&d.stages||{};
 const lists=d&&d.lists||{};
 const stageTotal=STAGES.reduce((s,[id])=>s+((stages[id]||{}).n||0),0)||1;
 const rows=d&&d.rows||[];
 const total=d?d.total:0;
 const what=view.stage?STAGE_NAME[view.stage]:LIST_NAME[view.list];
 const sortLabel=(SORTS.find(s=>s[0]===view.sort)||SORTS[0])[1];
 const searching=view.q.trim()!=="";
 const empty=searching?"Nadie coincide con la búsqueda.":view.stage==="en_revision"?"Nadie espera revisión.":view.list==="en_linea"?"Ningún conductor está en línea ahora.":`No hay conductores ${what}.`;
 const loadingMore=d&&loadedKey!==keyOf(view);
 const listCount=id=>{if(!d)return"·";if(view.stage&&IN_STAGE[id])return String((stages[view.stage]||{})[IN_STAGE[id]]||0);return String(lists[id]||0)};
 const otherState=view.state!=="all"&&view.state!=="AL"&&view.state!=="FL";
 const moreStates=(d&&d.states||[]).filter(x=>x.code!=="AL"&&x.code!=="FL");
 if(otherState&&!moreStates.some(x=>x.code===view.state))moreStates.unshift({code:view.state,n:0});
 const tierLabel=(TIERS.find(t=>t[0]===view.tier)||TIERS[0])[1];
 const m=modal&&modal.r;
 const head=el("div",{className:"dl-th",role:"row"},...[["CONDUCTOR","c-who"],["AHORA","c-now"],["VEHÍCULO · ZONA","c-car"],["CATEGORÍAS","c-tiers"],["ESTA SEMANA","c-wk"],["ACEPTA","c-acc"],["APP","c-app"],["ACCIONES","c-act"]].map(([h,c])=>el("span",{key:c,className:c,role:"columnheader"},h)));
 const inMap=view.mode==="mapa";

 return el("div",{className:"dl-page"},
  el("div",{className:"dl-top"},
   el("div",{style:{minWidth:0}},el("h1",null,"Conductores"),
    el("p",null,d?`${lists.todos||0} ${lists.todos===1?"cuenta":"cuentas"} · ${(stages.aprobados||{}).n||0} aprobados para manejar · se actualiza solo`:"Cargando…")),
   el("div",{className:"dl-tools"},
    el("div",{className:"dl-seg gold",role:"tablist","aria-label":"Vista"},
     el("button",{type:"button",role:"tab","aria-selected":!inMap,className:inMap?"":"on",onClick:()=>setView({mode:"lista",shown:view.shown})},"Lista"),
     el("button",{type:"button",role:"tab","aria-selected":inMap,className:inMap?"on":"",onClick:()=>setView({mode:"mapa",shown:view.shown})},"Mapa")),
    inMap?null:el("label",{className:"dl-search"},el(Ico,{n:"search"}),
     el("input",{ref:searchRef,type:"search",value:qText,placeholder:"Nombre, teléfono, placa o #id","aria-label":"Buscar conductores",onChange:e=>setQText(e.target.value),onKeyDown:e=>{if(e.key==="Escape"&&qText){e.preventDefault();setQText("")}}}),
     qText?null:el("kbd",{className:"dl-kbd","aria-hidden":"true"},"/")),
    el("button",{type:"button",className:"dl-btn gold",onClick:()=>setModal({kind:"add"})},el(Ico,{n:"plus"}),"Agregar conductor"))),

  inMap?el(React.Suspense,{fallback:el("div",{className:"dl-card",style:{padding:24}},"Cargando el mapa…")},el(DriversMapLazy,{navigate})):el(React.Fragment,null,
  el("section",{className:"dl-card dl-now","aria-label":"Ahora"},
   el("div",null,el("div",{className:"lab"},"AHORA"),el("div",{className:"big"},d?String(strip.online):"·",el("small",null,"en línea"))),
   faces.length?el("span",{className:"dl-stack"},...faces.map(f=>{const L=LIVE[f.state];return el("button",{key:f.id,type:"button",title:`${f.short} · ${L?L[0]:"En línea"}`,"aria-label":`Ver la ficha de ${f.short}`,onClick:()=>navigate(`/personas/driver/sql_${f.id}`)},el(Face,{url:f.photo_url,name:f.short,size:30,ring:L?L[1]:COL.grey,id:f.id}))}),
    strip.online>faces.length?el("span",{key:"more",className:"dl-more",title:`${strip.online-faces.length} más en línea`},`+${strip.online-faces.length}`):null):null,
   el("div",{className:"dl-cnt"},
    el("span",null,el("i",{className:"dl-dot",style:{background:COL.gold}}),el("b",null,String(strip.libres)),strip.libres===1?" libre":" libres"),
    el("span",null,el("i",{className:"dl-dot",style:{background:COL.blue}}),el("b",null,String(strip.yendo))," yendo a recoger"),
    el("span",null,el("i",{className:"dl-dot",style:{background:COL.green}}),el("b",null,String(strip.en_viaje))," en viaje"),
    el("span",null,el("i",{className:"dl-dot",style:{background:COL.grey}}),el("b",null,String(strip.sin_senal))," sin señal")),
   el("button",{type:"button",className:"dl-maplink",onClick:()=>navigate("/mapa")},el(Ico,{n:"map"}),"Ver en el mapa",el(Ico,{n:"chev",size:14}))),

  el("div",{className:"dl-cap"},"CAMINO PARA MANEJAR ",el("span",null,"· toca una etapa para ver quiénes están ahí")),
  el("div",{className:"dl-pipe"},...STAGES.flatMap(([id,title,sub,color],i)=>{
   const s=stages[id]||{},n=s.n||0,on=view.stage===id,hot=id==="en_revision"&&n>0;
   const extra=id==="en_revision"?(n>0&&s.oldest_at?el("span",{className:"dl-pill dl-p-red",style:{fontSize:11}},`la más vieja ${span(s.oldest_at)}`):null):
    id==="aprobados"&&d?el("span",{className:"x"},`${s.online||0} en línea ahora`):null;
   const card=el("button",{type:"button",key:id,className:"dl-stg"+(on?" on":"")+(hot?" hot":""),"aria-pressed":on,
    onClick:()=>setView(on?{stage:null}:{stage:id,list:IN_STAGE[view.list]?view.list:"todos"})},
    el("span",{className:"t"},el("i",null,String(i+1)),title),
    el("span",{className:"v"},d?String(n):"·",extra),
    el("span",{className:"bar"},el("b",{style:{width:`${n?Math.max(2,Math.round(n/stageTotal*100)):0}%`,background:color}})),
    el("span",{className:"s",title:sub},sub));
   return i<STAGES.length-1?[card,el("span",{key:id+"-ar",className:"dl-ar","aria-hidden":"true"},el(Ico,{n:"chev"}))]:[card];})),

  el("div",{className:"dl-filters"},
   el("div",{className:"dl-seg",role:"group","aria-label":"Cuentas"},LISTS.map(([id,label])=>{const on=view.list===id&&(!view.stage||!!IN_STAGE[id]);
    return el("button",{type:"button",key:id,className:on?"on":"","aria-pressed":on,onClick:()=>setView(IN_STAGE[id]?{list:id}:{list:id,stage:null})},label,el("em",null,listCount(id)))})),
   el("div",{className:"dl-seg",role:"group","aria-label":"Estado"},MARKETS.map(([id,label])=>el("button",{type:"button",key:id,className:view.state===id?"on":"","aria-pressed":view.state===id,onClick:()=>setView({state:id})},label))),
   /*! guard-pin drivers_more_states: "Más estados" = cualquier estado con conductores (states del servidor), dueño 2026-11-30 */
   moreStates.length?el(Drop,{label:otherState?(US_STATES[view.state]||view.state):"Más estados",on:otherState,aria:"Más estados",current:otherState?view.state:"",onChange:e=>setView({state:e.target.value||"all"})},
    el("option",{value:""},"Más estados"),moreStates.map(x=>el("option",{key:x.code,value:x.code},`${US_STATES[x.code]||x.code} · ${x.n}`))):null,
   el(Drop,{label:"Categoría: ",value:tierLabel,on:!!view.tier,aria:"Categoría",current:view.tier,onChange:e=>setView({tier:e.target.value})},
    TIERS.map(([v,l])=>el("option",{key:v,value:v},v&&d&&d.tiers?`${l} · ${d.tiers[v]||0}`:v?l:"Todas"))),
   el(Drop,{push:true,label:"Orden: ",value:sortLabel,aria:"Orden",current:view.sort,onChange:e=>setView({sort:e.target.value})},
    SORTS.map(([v,l])=>el("option",{key:v,value:v},l[0].toUpperCase()+l.slice(1))))),

  el("section",{className:"dl-tbl","aria-label":"Lista de conductores"},
   el("div",{className:"dl-scroll"},
    el("div",{role:"table"},head,
     d===null?(err?el("div",{className:"dl-empty"},`No se pudo cargar la lista: ${err}`):[0,1,2,3,4,5].map(i=>el("div",{key:i,className:"dl-skel"}))):
     rows.length===0?el("div",{className:"dl-empty"},empty):
     rows.map(r=>el(Row,{key:r.id,r,act,connecting:connecting.has(r.id),open:menu!==null&&menu.r.id===r.id,onOpen:()=>navigate(`/personas/driver/sql_${r.id}`),onMenu:at=>setMenu(menu&&menu.r.id===r.id?null:{r,at})}))))),
  d&&total>0?el("div",{className:"dl-foot"},
   el("span",null,`Mostrando ${rows.length} de ${total} ${what} · ${sortLabel}`,err?" · sin conexión, reintentando":""),
   rows.length<total?(view.shown>=MAX_SHOWN?el("span",null,`Se ven los primeros ${MAX_SHOWN}: usa la búsqueda o un filtro`):
    el("button",{type:"button",className:"dl-moreb",disabled:!!loadingMore,onClick:()=>setView({shown:Math.min(MAX_SHOWN,view.shown+PAGE)})},loadingMore?"Cargando…":"Cargar más",loadingMore?null:el(Ico,{n:"chevd"}))):null):null),

  menu?el(RowMenu,{r:menu.r,at:menu.at,onClose:()=>setMenu(null),act}):null,
  modal&&modal.kind==="call"?el(CallModal,{name:m.short,phone:m.phone,onClose:()=>setModal(null),toast}):null,
  modal&&modal.kind==="write"?el(WriteModal,{d:m,onClose:()=>setModal(null),navigate}):null,
  modal&&modal.kind==="offer"?el(OfferModal,{driverId:m.id,name:m.short,onClose:()=>setModal(null),toast}):null,
  modal&&modal.kind==="pay"?el(PayModal,{driverId:m.id,name:m.short,amount:m.pending_balance,onClose:()=>setModal(null),onDone:reload,toast}):null,
  modal&&modal.kind==="add"?el(AddModal,{onClose:()=>setModal(null),onDone:()=>setTimeout(reload,1500),toast}):null,
  toastMsg?el("div",{className:"dl-toast",role:"status"},toastMsg):null);
}

export{DriversList};
