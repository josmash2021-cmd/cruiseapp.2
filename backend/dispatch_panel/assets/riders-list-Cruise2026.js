/*! guard-pin panel_riders_list: Pasajeros = UNA tabla (dueño 2026-11-18, dibujo https://claude.ai/artifact/3PRGKiMqbLtYVhYC8DdG5H, mesa Pasajeros) - chunk escrito a mano, sin fuente React (CLAUDE.md #30). Reemplaza las tarjetas grandes de PeopleGridScreen (index-azyIyM-i.js) para el rol pasajero. Datos: GET /admin/people/riders (filtra, ordena y pagina el servidor; pestañas con el mismo sentido de antes, «Todos» sin cuentas eliminadas #82; la zona sale de la dirección de un viaje, nunca de un punto GPS #67). Se vuelve a pedir cada 30 s con la pestaña a la vista. Tocar una fila abre la ficha. Agregar = POST /admin/riders. Bajo ~760 px de ancho cada pasajero es una tarjeta. Si este chunk falla se ve la página de antes. */
/*! guard-pin panel_riders_modern: Pasajeros moderno (dueño 2026-12-14, dibujo aprobado panel_redesign/pasajeros) - cinco tarjetas arriba (En un viaje ahora con sus caras, Pidieron viaje 30 días, Con tarjeta guardada, Por verificar con los sin ID, Nuevos 7 días), pestaña «Sin identificación» (tab=sin_id, la misma regla de /admin/riders/without-id #101), fila con foto real centrada en la cara (#87; iniciales solo sin foto), VIP, contacto y zona, viajes y el último (o «en viaje ahora» / «buscando conductor»), la marca de la tarjeta dibujada aquí (VISA, MC, AMEX, Apple Pay, Google Pay; nunca un logo de otro sitio), verificación (Sin identificación = Aprobar sin ID, PATCH /admin/verifications/{id} without_id:true), app y versión, actividad o «Reserva 9:30 PM» (hora del lugar de recogida #68) y Ficha · Llamar · Escribir (chat de soporte #86) · + Viaje (Nuevo viaje con bookingPrefill). ⋯ al final de cada fila (igual que en Conductores) o clic derecho en la fila = todas las acciones (su viaje, su reserva, Aprobar sin ID, Desactivar o bloquear…). Lo escrito en el buscador nunca se guarda en el navegador (puede ser un teléfono o un correo). */
import{r as React,j as J,y as useNavigate}from"./vendor-react-DprhJQz-.js";
import{W as apiGet,L as apiPost}from"./index-CuQT_62K.js";
import{a8 as apiPatch}from"./index-CuQT_62K.js";
import{Modal,CallModal,ensureCss as ensureProfileCss}from"./user-profile-Cruise2026.js";
import{ReportsStrip}from"./panel-pulse-Cruise2026.js";

function el(type,props,...kids){
 const p=Object.assign({},props||{});const key=p.key;delete p.key;
 const c=kids.filter(k=>k!==undefined);
 if(c.length===1)p.children=c[0];else if(c.length>1)p.children=c;
 return c.length>1?J.jsxs(type,p,key):J.jsx(type,p,key);
}

const CSS=`
.rl-page{display:flex;flex-direction:column;color:#E9E9EE;min-width:0;container:rl/inline-size;font-size:14px;line-height:1.45;-webkit-font-smoothing:antialiased}
.rl-page button{font-family:inherit}
.rl-top{display:flex;align-items:flex-end;justify-content:space-between;gap:12px;flex-wrap:wrap;margin-bottom:14px}
.rl-top h1{margin:0;font-size:26px;font-weight:800;letter-spacing:-.01em;line-height:1.25;color:#fff}
.rl-sub{color:#8B8B96;margin-top:1px;font-size:13.5px}
.rl-sub .warn{color:#FF7B72}
.rl-tools{display:flex;gap:10px;align-items:center;flex-wrap:wrap}
.rl-search{display:flex;gap:8px;align-items:center;width:300px;max-width:100%;box-sizing:border-box;height:40px;padding:0 12px;background:#121218;border:1px solid #22222A;border-radius:11px;color:#6F6F7A;cursor:text}
.rl-search:focus-within{border-color:rgba(232,197,71,.55)}
.rl-search input{flex:1;min-width:0;background:transparent;border:0;outline:0;color:#E9E9EE;font-family:inherit;font-size:13px;padding:0;height:100%}
.rl-search input::placeholder{color:#6F6F7A}
.rl-search input::-webkit-search-cancel-button{filter:invert(.6)}
.rl-kbd{font-size:10.5px;font-weight:600;color:#A3A3B0;background:#1D1D25;border:1px solid #2C2C36;border-bottom-width:2px;border-radius:5px;padding:0 5px;line-height:16px}
.rl-new{display:inline-flex;gap:7px;align-items:center;height:40px;padding:0 14px;border-radius:11px;border:1px solid #E8C547;background:#E8C547;color:#16130A;font-size:13px;font-weight:700;cursor:pointer;white-space:nowrap}
.rl-new:hover{background:#F0CF55}
.rl-kpis{display:grid;grid-template-columns:repeat(5,minmax(0,1fr));gap:12px;margin-bottom:14px}
.rl-kpi{background:#14141A;border:1px solid #1F1F27;border-radius:16px;padding:10px 15px;position:relative;overflow:hidden;text-align:left;color:inherit;min-width:0;width:100%;box-sizing:border-box;display:block;font-size:14px;line-height:1.45}
button.rl-kpi{cursor:pointer}
button.rl-kpi:hover,div.rl-kpi.tap:hover{border-color:#30303B}
div.rl-kpi.tap{cursor:pointer}
.rl-kpi.on{border-color:rgba(232,197,71,.4);background:linear-gradient(180deg,#211C0E,#14141A)}
.rl-kpi .l{color:#8B8B96;font-size:12px;font-weight:600;display:flex;gap:6px;align-items:center;white-space:nowrap;overflow:hidden}
.rl-kpi .l svg{flex:none}
.rl-kpi .row{display:flex;align-items:center;justify-content:space-between;gap:8px}
.rl-kpi .v{font-size:25px;font-weight:800;margin-top:2px;letter-spacing:-.01em;color:#fff}
.rl-kpi .v.gold{color:#E8C547}
.rl-kpi .s{color:#6F6F7A;font-size:12px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.rl-dot{width:8px;height:8px;border-radius:50%;display:inline-block;flex:none}
.rl-stack{display:flex;flex:none}
.rl-stack>button{margin-left:-8px;padding:0;border:0;background:none;cursor:pointer;border-radius:50%;box-shadow:0 0 0 2px #1C1910;display:block}
.rl-stack>button:first-child{margin-left:0}
.rl-lnk{background:none;border:0;padding:0;font:inherit;color:inherit;cursor:pointer}
.rl-lnk:hover,.rl-lnk:focus-visible{color:#E9E9EE;text-decoration:underline;outline:0}
.rl-lnk.gold{color:#E8C547}
.rl-lnk.gold:hover{color:#F3D667}
.rl-filters{display:flex;gap:8px;align-items:center;margin-bottom:10px;flex-wrap:wrap;min-width:0}
.rl-seg{display:inline-flex;background:#121218;border:1px solid #22222A;border-radius:12px;padding:3px;gap:2px;max-width:100%;overflow-x:auto;scrollbar-width:none;box-sizing:border-box}
.rl-seg::-webkit-scrollbar{display:none}
.rl-seg button{padding:6px 12px;border-radius:9px;font-weight:600;color:#A3A3B0;font-size:13px;line-height:1.45;white-space:nowrap;background:transparent;border:0;cursor:pointer}
.rl-seg button:hover{color:#E9E9EE}
.rl-seg button:focus-visible{outline:2px solid rgba(232,197,71,.6);outline-offset:-2px}
.rl-seg button.on{background:#26262F;color:#fff;box-shadow:0 1px 0 rgba(255,255,255,.06) inset}
.rl-seg em{font-style:normal;color:#6F6F7A;font-weight:600;margin-left:4px}
.rl-seg button.on em{color:#E8C547}
.rl-dd{position:relative;display:inline-flex;gap:6px;align-items:center;font-size:12.5px;font-weight:600;color:#C9C9D2;background:#121218;border:1px solid #22222A;border-radius:10px;padding:6px 10px;white-space:nowrap;line-height:1.45}
.rl-dd b{color:#fff;font-weight:700}
.rl-dd svg{color:#7D7D88}
.rl-dd.set{border-color:rgba(232,197,71,.4)}
.rl-dd:hover{border-color:#30303B}
.rl-dd:focus-within{border-color:rgba(232,197,71,.6)}
.rl-dd select{position:absolute;inset:0;width:100%;height:100%;opacity:0;cursor:pointer;font-family:inherit;font-size:13px;border:0;appearance:none;-webkit-appearance:none}
.rl-dd select option{background:#1E1E26;color:#F4F4F5}
.rl-grow{flex:1 1 auto}
.rl-tbl{background:#14141A;border:1px solid #1F1F27;border-radius:18px;overflow:hidden}
.rl-scroll{overflow-x:auto}
.rl-grid{min-width:0}
.rl-th,.rl-tr{display:grid;grid-template-columns:minmax(180px,2.14fr) minmax(120px,1.48fr) minmax(150px,1.88fr) minmax(104px,1.24fr) minmax(132px,1.34fr) minmax(76px,.98fr) minmax(96px,1.2fr) 200px;gap:12px;align-items:center;padding:0 16px}
.rl-th{height:36px;font-size:10.5px;letter-spacing:.08em;color:#6F6F7A;font-weight:700;border-bottom:1px solid #1F1F27;background:#121218;white-space:nowrap}
.rl-th>span{overflow:hidden;text-overflow:ellipsis}
.rl-tr{min-height:58px;border-bottom:1px solid #1B1B22;position:relative;cursor:pointer;outline:0;box-sizing:border-box}
.rl-tr:last-child{border-bottom:0}
.rl-tr:hover,.rl-tr:focus-visible,.rl-tr.menu{background:linear-gradient(90deg,#1B1810,#16161C 60%);box-shadow:inset 3px 0 0 #E8C547}
.rl-tr>div{min-width:0}
.rl-pp{display:flex;gap:10px;align-items:center;min-width:0}
.rl-pp .n{font-weight:700;font-size:13.5px;white-space:nowrap;display:flex;gap:6px;align-items:center;min-width:0;color:#fff}
.rl-pp .n>span:first-child{overflow:hidden;text-overflow:ellipsis;min-width:0}
.rl-pp .s{font-size:12px;color:#8B8B96;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.rl-avw{position:relative;flex:none;display:block}
.rl-av{border-radius:50%;overflow:hidden;flex:none;display:flex;align-items:center;justify-content:center;position:relative;font-weight:700;color:#E9E9EE;background:#24242C;box-sizing:border-box}
.rl-av img{width:100%;height:100%;object-fit:cover;display:block;max-width:none}
.rl-av img.face{position:absolute;height:auto;object-fit:fill}
.rl-avw .st{position:absolute;right:-1px;bottom:-1px;width:12px;height:12px;border-radius:50%;border:2.5px solid #14141A;box-sizing:border-box}
.rl-tr:hover .rl-avw .st{border-color:#17161A}
.rl-vip{font-size:9.5px;font-weight:700;border-radius:20px;padding:0 6px;color:#E8C547;background:rgba(232,197,71,.1);border:1px solid rgba(232,197,71,.33);line-height:16px;flex:none}
.rl-x{display:none}
.rl-c2{font-size:12.5px;color:#CFCFD8;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.rl-c2 small{display:block;color:#7D7D88;font-size:11.5px;overflow:hidden;text-overflow:ellipsis}
.rl-mute{color:#6F6F7A}
.rl-last .l1{font-size:12.5px;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#E9E9EE}
.rl-last .cnt{color:#8B8B96;font-weight:500}
.rl-last .tl{cursor:pointer;border-radius:4px;outline:0}
.rl-last .tl:hover,.rl-last .tl:focus-visible{text-decoration:underline}
.rl-last .tl.live{color:#5BD879}
.rl-last .tl.wait{color:#E8C547}
.rl-last .none{color:#7D7D88;font-weight:500}
.rl-last .l2{font-size:11.5px;color:#8B8B96;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.rl-pay{display:inline-flex;gap:6px;align-items:center;font-size:12px;font-weight:600;white-space:nowrap;color:#E9E9EE;max-width:100%;overflow:hidden}
.rl-pay.none{color:#7D7D88}
.rl-pay>span:last-child{overflow:hidden;text-overflow:ellipsis}
.rl-cbr{font-size:9px;font-weight:800;line-height:12px;border-radius:4px;padding:2px 4px;letter-spacing:.02em;display:inline-flex;align-items:center;gap:1px;flex:none}
.rl-vchip{font-size:11.5px;font-weight:700;border-radius:20px;padding:3px 9px;display:inline-flex;gap:5px;align-items:center;white-space:nowrap;border:0;line-height:1.45;max-width:100%}
.rl-vchip svg{flex:none}
button.rl-vchip{cursor:pointer}
button.rl-vchip:hover,button.rl-vchip:focus-visible{box-shadow:0 0 0 1px rgba(232,197,71,.5);color:#fff;outline:0}
.v-green{color:#5BD879;background:rgba(52,199,89,.12)}
.v-gold{color:#E8C547;background:rgba(232,197,71,.13)}
.v-grey{color:#C9C9D2;background:rgba(255,255,255,.05)}
.v-red{color:#FF7B72;background:rgba(255,69,58,.13)}
.v-blue{color:#6CA2FF;background:rgba(59,130,246,.13)}
.rl-appv{display:inline-flex;gap:5px;align-items:center;font-size:12px;color:#CFCFD8;white-space:nowrap}
.rl-old{font-size:10px;font-weight:800;color:#FF7B72;background:rgba(255,69,58,.12);border-radius:5px;padding:1px 5px}
.rl-act{font-size:12.5px;color:#A3A3B0;white-space:nowrap;min-width:0}
.rl-act small{display:block;font-size:11px;color:#7D7D88;margin:2px 0 0 2px;overflow:hidden;text-overflow:ellipsis}
.rl-lc{font-size:11.5px;font-weight:700;border-radius:8px;padding:3px 8px;display:inline-flex;gap:6px;align-items:center;white-space:nowrap;max-width:100%;overflow:hidden;text-overflow:ellipsis;box-sizing:border-box}
.rl-lc .rl-dot{width:7px;height:7px}
.lc-g{color:#5BD879;background:rgba(52,199,89,.12)}
.lc-b{color:#6CA2FF;background:rgba(59,130,246,.13)}
.lc-y{color:#E8C547;background:rgba(232,197,71,.11)}
.rl-acts{display:flex;gap:6px;justify-content:flex-end;align-items:center}
.rl-ico{width:30px;height:30px;border-radius:9px;border:1px solid #2A2A33;background:#16161C;display:grid;place-items:center;color:#9A9AA6;cursor:pointer;padding:0;flex:none;box-sizing:border-box}
.rl-tr:hover .rl-ico,.rl-tr:focus-within .rl-ico,.rl-tr.menu .rl-ico{color:#E9E9EE;border-color:#3A3A45}
.rl-ico:hover,.rl-ico:focus-visible{background:#22222B;color:#fff;outline:0;border-color:#4A4A57}
.rl-ico:disabled,.rl-trip:disabled{opacity:.35;cursor:default}
.rl-trip{display:inline-flex;gap:5px;align-items:center;height:30px;box-sizing:border-box;padding:0 10px 0 8px;border-radius:9px;font-size:12px;font-weight:700;color:#E8C547;border:1px solid rgba(232,197,71,.33);background:rgba(232,197,71,.1);cursor:pointer;white-space:nowrap;flex:none}
.rl-trip:hover:not(:disabled),.rl-trip:focus-visible{background:rgba(232,197,71,.2);outline:0}
.rl-more{width:22px;height:30px;border-radius:8px;border:0;background:transparent;color:#8B8B96;display:grid;place-items:center;cursor:pointer;padding:0;flex:none}
.rl-more:hover,.rl-more:focus-visible,.rl-more[aria-expanded=true]{background:#22222B;color:#fff;outline:0}
.rl-foot{display:flex;justify-content:space-between;align-items:center;margin-top:10px;color:#7D7D88;font-size:12.5px;gap:10px;flex-wrap:wrap}
.rl-foot .pg{display:flex;gap:6px;align-items:center}
.rl-pg{width:30px;height:30px;border-radius:9px;border:1px solid #2A2A33;background:#16161C;color:#CFCFD8;cursor:pointer;display:grid;place-items:center;padding:0}
.rl-pg:disabled{opacity:.35;cursor:default}
.rl-empty{padding:30px 18px;color:#8B8B96;font-size:13.5px}
.rl-skel{height:40px;margin:9px 16px;border-radius:10px;background:linear-gradient(90deg,#1A1A21,#22222B,#1A1A21);background-size:200% 100%;animation:rl-sk 1.2s infinite linear}
@keyframes rl-sk{to{background-position:-200% 0}}
.rl-menu{position:fixed;z-index:60;width:244px;padding:6px;background:#1E1E26;border:1px solid rgba(255,255,255,.1);border-radius:14px;box-shadow:0 18px 40px rgba(0,0,0,.45);box-sizing:border-box}
.rl-menu .hd{padding:6px 10px 6px;font-size:11.5px;color:#8B8B96;font-weight:600;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.rl-mi{display:flex;align-items:center;gap:10px;height:34px;padding:0 10px;border-radius:9px;font-size:13px;color:#F4F4F5;background:transparent;border:0;width:100%;text-align:left;cursor:pointer}
.rl-mi:hover,.rl-mi:focus-visible{background:#2A2A34;outline:0}
.rl-mi.red{color:#FF9496}
.rl-mi.gold{color:#E8C547}
.rl-mi:disabled{opacity:.4;cursor:default}
.rl-mhr{height:1px;background:rgba(255,255,255,.08);margin:4px 6px}
.rl-toast{position:fixed;left:50%;bottom:calc(28px + env(safe-area-inset-bottom,0px));transform:translateX(-50%);z-index:70;background:#1E1E26;border:1px solid rgba(255,255,255,.12);color:#F4F4F5;padding:12px 18px;border-radius:14px;font-size:13.5px;box-shadow:0 12px 30px rgba(0,0,0,.4);max-width:min(560px,calc(100vw - 32px))}
.rl-form{display:flex;flex-direction:column;gap:12px}
.rl-form label{display:flex;flex-direction:column;gap:6px;font-size:12.5px;font-weight:600;color:#A1A1AA}
.rl-in{height:40px;padding:0 12px;border-radius:10px;border:1px solid rgba(255,255,255,.12);background:#1C1C24;color:#F4F4F5;font-family:inherit;font-size:14px;outline:0}
.rl-in:focus{border-color:#E8C547}
.rl-in.bad{border-color:#E5484D}
@media (prefers-reduced-motion:reduce){.rl-skel{animation:none}}
.rl-vchip .vs,.rl-lc .ci,.rl-th .vs{display:none}
.rl-lc .t{overflow:hidden;text-overflow:ellipsis;min-width:0}
/* 1366 / 1440 laptops: every column stays, a little tighter */
@container rl (max-width:1180px){
 .rl-th,.rl-tr{gap:10px;grid-template-columns:minmax(160px,2.14fr) minmax(108px,1.48fr) minmax(130px,1.88fr) minmax(96px,1.24fr) minmax(100px,1.34fr) minmax(70px,.98fr) minmax(88px,1.2fr) 166px}
 .rl-trip{width:30px;padding:0;justify-content:center}.rl-trip .lbl{display:none}
 .rl-vchip .vl,.rl-lc .vl,.rl-th .vl{display:none}.rl-vchip .vs,.rl-lc .ci,.rl-th .vs{display:inline-block}
 .rl-appv{flex-wrap:wrap;row-gap:2px}
}
/* 1280: the app moves under the name */
@container rl (max-width:1020px){
 .rl-th,.rl-tr{grid-template-columns:minmax(160px,2.14fr) minmax(108px,1.48fr) minmax(130px,1.88fr) minmax(96px,1.24fr) minmax(100px,1.34fr) minmax(88px,1.2fr) 166px}
 .c-app{display:none}.rl-x.app{display:inline}.rl-pp .since{display:none}
 .rl-kpis{grid-template-columns:repeat(6,minmax(0,1fr))}
 .rl-kpis>*{grid-column:span 2}.rl-kpis>:nth-child(n+4){grid-column:span 3}
}
/* the activity moves under the name too */
@container rl (max-width:940px){
 .rl-th,.rl-tr{grid-template-columns:minmax(150px,2.14fr) minmax(104px,1.48fr) minmax(120px,1.88fr) minmax(92px,1.24fr) minmax(96px,1.34fr) 166px}
 .c-act{display:none}.rl-x.act{display:inline}
}
/* phone and tablet: one card per rider (the 6-column table no longer fits under ~880 px) */
@container rl (max-width:880px){
 .rl-search{width:100%}.rl-tools{width:100%}.rl-search{flex:1 1 200px}
 .rl-kpis{grid-template-columns:repeat(2,minmax(0,1fr))}
 .rl-kpis>*,.rl-kpis>:nth-child(n+4){grid-column:span 1}.rl-kpis>:first-child{grid-column:span 2}
 .rl-kpi .s,.rl-kpi .l{white-space:normal}
 .rl-th{display:none}
 .rl-tr{grid-template-columns:minmax(0,1fr) auto;grid-template-areas:"who who" "con ver" "last last" "pay act" "acts acts";padding:14px 16px;row-gap:10px;column-gap:10px}
 .c-who{grid-area:who}.c-ver{grid-area:ver;text-align:right}.c-con{grid-area:con}.c-act{grid-area:act;display:block;text-align:right}.c-last{grid-area:last}.c-pay{grid-area:pay}.c-acts{grid-area:acts}
 .rl-x.act{display:none}.rl-pp .since{display:inline}
 .rl-trip{width:auto;padding:0 10px 0 8px}.rl-trip .lbl{display:inline}
 .rl-vchip .vl,.rl-lc .vl{display:inline}.rl-vchip .vs,.rl-lc .ci{display:none}
 .rl-dd select{font-size:16px}
}
/* tablet: the cards go two per row */
@container rl (min-width:600px) and (max-width:880px){
 .rl-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr))}
 .rl-th,.rl-empty{grid-column:1/-1}
 .rl-tr:nth-child(even){border-right:1px solid #1B1B22}
 .rl-tr:nth-last-child(2):nth-child(even){border-bottom:0}
}
/* phone and tablet: finger-sized targets (40 px), same look */
@container rl (max-width:880px){
 .rl-ico{width:40px;height:40px;border-radius:11px}
 .rl-more{width:40px;height:40px}
 .rl-trip{height:40px;padding:0 12px 0 10px}
 .rl-seg button{padding:11px 14px}
 .rl-dd{padding:11px 12px}
 .rl-search{height:44px}
 .rl-lnk,button.rl-vchip,.rl-stack>button{position:relative}
 .rl-lnk::after{content:"";position:absolute;inset:-12px -4px}
 button.rl-vchip::after{content:"";position:absolute;inset:-9px -4px}
 .rl-stack>button::after{content:"";position:absolute;inset:-7px}
}
`;
function ensureCss(){if(typeof document==="undefined"||document.getElementById("rl-css-2"))return;const s=document.createElement("style");s.id="rl-css-2";s.textContent=CSS;document.head.appendChild(s)}

// ── Icons (the drawing's line set) ───────────────────────────────────────
const IC={
 search:[["circle",{cx:11,cy:11,r:6.5}],["path",{d:"M20 20l-4.2-4.2"}]],
 plus:[["path",{d:"M12 5v14M5 12h14"}]],
 chev:[["path",{d:"M6 9l6 6 6-6"}]],
 user:[["circle",{cx:12,cy:8,r:4}],["path",{d:"M4 21a8 8 0 0116 0"}]],
 phone:[["path",{d:"M5 4h4l2 5-2.5 1.5a11 11 0 005 5L15 13l5 2v4a1 1 0 01-1 1A16 16 0 014 5a1 1 0 011-1z"}]],
 msg:[["path",{d:"M4 5h16v11H9l-5 4z"}],["path",{d:"M8 9.5h8M8 12.5h5"}]],
 check:[["path",{d:"M5 12.5l4.5 4.5L19 7.5"}]],
 clock:[["circle",{cx:12,cy:12,r:8.5}],["path",{d:"M12 7.5V12l3 2"}]],
 idc:[["rect",{x:3,y:5,width:18,height:14,rx:2.5}],["circle",{cx:9,cy:11,r:2.2}],["path",{d:"M5.8 16a3.3 3.3 0 016.4 0M14 10h4M14 13.5h4"}]],
 doc:[["path",{d:"M6 3h8l4 4v14H6z"}],["path",{d:"M14 3v4h4M9 12h6M9 16h6"}]],
 card:[["rect",{x:3,y:5.5,width:18,height:13,rx:2.5}],["path",{d:"M3 10h18M7 15h4"}]],
 trips:[["circle",{cx:6,cy:18,r:2.5}],["circle",{cx:18,cy:6,r:2.5}],["path",{d:"M8.5 18H15a3 3 0 000-6H9a3 3 0 010-6h6.5"}]],
 ext:[["path",{d:"M14 4h6v6M20 4l-9 9M18 14v6H4V6h6"}]],
 ban:[["circle",{cx:12,cy:12,r:8.5}],["path",{d:"M6 6l12 12"}]],
 x:[["path",{d:"M6 6l12 12M18 6L6 18"}]],
 left:[["path",{d:"M15 6l-6 6 6 6"}]],
 dots:[["circle",{cx:12,cy:5.5,r:1.4,fill:"currentColor",stroke:"none"}],["circle",{cx:12,cy:12,r:1.4,fill:"currentColor",stroke:"none"}],["circle",{cx:12,cy:18.5,r:1.4,fill:"currentColor",stroke:"none"}]],
 cal:[["rect",{x:3.5,y:5,width:17,height:15,rx:3}],["path",{d:"M3.5 10h17M8 3v4M16 3v4"}]],
 right:[["path",{d:"M9 6l6 6-6 6"}]],
};
function Ico({n,size=15,sw=1.8}){return el("svg",{width:size,height:size,viewBox:'0 0 24 24',fill:"none",stroke:"currentColor",strokeWidth:sw,strokeLinecap:"round",strokeLinejoin:"round","aria-hidden":"true",focusable:"false",style:{display:"block",flex:"none"}},...IC[n].map(([t,a],i)=>el(t,Object.assign({key:i},a))))}

// ── Lists the page shows ─────────────────────────────────────────────────
const TABS=[["todos","Todos"],["verificados","Verificados"],["por_verificar","Por verificar"],["sin_id","Sin identificación"],["bloqueados","Bloqueados"],["desactivados","Desactivados"],["eliminados","Eliminados"]];
const MARKETS=[["all","Todos los estados"],["AL","Alabama"],["FL","Florida"]];
const APPS=[['',"todas"],["ios","iOS"],["android","Android"],["web","Web"]];
const PAYS=[['',"todos"],["con","con tarjeta"],["sin","sin método"]];
const ACTS=[['',"cualquiera"],["7d","activos 7 días"],["30d","activos 30 días"]];
const SORTS=[["activos","activos primero"],["recientes","más recientes"],["actividad","última actividad"],["viajes","más viajes"],["nombre","nombre A–Z"]];
const SIZES=[25,50,100];
const MON=["ene","feb","mar","abr","may","jun","jul","ago","sep","oct","nov","dic"];
const AV_BG=["#2C3A56","#3B2F4A","#2E4339","#4A3B29",'#313643',"#47313A","#283F4A","#3F3A2A"];
const LIVE_TEXT={in_trip:"en viaje ahora",driver_en_route:"conductor en camino",accepted:"conductor asignado",arrived:"conductor en la recogida"};
const LIVE_CHIP={in_trip:["En viaje","lc-g","#34C759"],driver_en_route:["En camino","lc-b","#3B82F6"],accepted:["Asignado","lc-b","#3B82F6"],arrived:["En recogida","lc-b","#3B82F6"]};
const BRANDS={visa:["VISA","#1A1F71","#fff"],mastercard:["MC","#EB5B1B","#fff"],amex:["AMEX","#2E77BB","#fff"],discover:["DISC","#F47216","#fff"],diners:["DINERS","#0079BE","#fff"],jcb:["JCB","#0B4EA2","#fff"],unionpay:["UPAY","#D0021B","#fff"],apple_pay:["Pay",'#000',"#fff"],google_pay:["G","#fff","#4285F4"]};
const WALLET_NAME={apple_pay:"Apple Pay",google_pay:"Google Pay"};
const VIEW_KEY="cruise-riders-view";
const DEF={tab:"todos",state:"all",app:'',pay:'',active:'',sort:"activos",size:25,page:1,q:''};
// Every failure is logged, never swallowed: console.warn('[Riders]', ...).
const warn=(...a)=>console.warn('[Riders]',...a);
const memo={key:null,data:null};
let memoQ='';   // the search lives only in memory: it can be a phone number or an email

function readView(){
 let v=null;
 try{v=JSON.parse(sessionStorage.getItem(VIEW_KEY)||"null")}catch(e){warn("vista guardada ilegible",e)}
 if(!v||typeof v!=="object")return{...DEF,q:memoQ};
 const pick=(k,list)=>list.some(x=>x[0]===v[k])?v[k]:DEF[k];
 return{tab:pick("tab",TABS),state:pick("state",MARKETS),app:pick("app",APPS),pay:pick("pay",PAYS),active:pick("active",ACTS),sort:pick("sort",SORTS),size:SIZES.includes(v.size)?v.size:25,page:Number.isSafeInteger(v.page)&&v.page>0?v.page:1,q:memoQ};
}
function saveView(v){memoQ=v.q||'';const keep={tab:v.tab,state:v.state,app:v.app,pay:v.pay,active:v.active,sort:v.sort,size:v.size,page:v.page};try{sessionStorage.setItem(VIEW_KEY,JSON.stringify(keep))}catch(e){warn("no se pudo guardar la vista",e)}}

// ── Small helpers ────────────────────────────────────────────────────────
const money=v=>'$'+Number(v||0).toLocaleString("en-US",{minimumFractionDigits:2,maximumFractionDigits:2});
function phoneFmt(p){const d=String(p||'').replace(/\D/g,'');const t=d.length===11&&d[0]==='1'?d.slice(1):d;return t.length===10?`(${t.slice(0,3)}) ${t.slice(3,6)}-${t.slice(6)}`:String(p||'')}
function initials(r){const w=String(r.name||'').trim().split(/\s+/);const a=(r.first_name||w[0]||'').trim()[0]||'',b=(r.last_name||(w.length>1?w[w.length-1]:'')).trim()[0]||'';return(a+b).toUpperCase()||'·'}
// Dates outside a trip's own zone are in Miami time (CLAUDE.md #68).
function dayOf(iso){const t=Date.parse(iso||'');if(!isFinite(t))return'';try{const parts=new Intl.DateTimeFormat("en-US",{timeZone:"America/New_York",year:"numeric",month:"numeric",day:"numeric"}).formatToParts(new Date(t));const g=k=>Number((parts.find(p=>p.type===k)||{}).value);const y=g("year");return`${g("day")} ${MON[g("month")-1]}${y!==new Date().getFullYear()?` ${y}`:''}`}catch(e){warn("fecha ilegible",e);return''}}
function agoText(iso){const t=Date.parse(iso||'');if(!isFinite(t))return"sin dato";const m=Math.floor((Date.now()-t)/6e4);if(m<2)return"ahora";if(m<60)return`hace ${m} min`;const h=Math.floor(m/60);if(h<24)return`hace ${h} h`;const d=Math.floor(h/24);return d===1?"hace 1 día":d<45?`hace ${d} días`:`el ${dayOf(iso)}`}
const plural=(n,one,many)=>`${n} ${n===1?one:many}`;
const appShort=a=>!a||!a.platform?'':a.platform==="web"?"Web":`${a.platform==="ios"?"iOS":"Android"}${a.build?` ${a.build}`:''}`;
const route=t=>t?[t.from,t.to].filter(Boolean).join(' → '):'';
// Where to put the photo so its face fills the circle (support-inbox, CLAUDE.md #87).
function faceBox(f){if(!f||!(f.s>0)||!(f.ar>0))return null;let k=1/(f.s*2.2);k=Math.min(8,Math.max(k,1,1/f.ar));const H=k*f.ar;const left=Math.min(0,Math.max(1-k,0.5-f.cx*k)),top=Math.min(0,Math.max(1-H,0.46-f.cy*H));return{width:`${k*100}%`,left:`${left*100}%`,top:`${top*100}%`}}

function Avatar({r,size,dot}){
 const[bad,setBad]=React.useState(false);
 React.useEffect(()=>setBad(false),[r.photo]);
 const box=faceBox(r.photo_face);const show=r.photo&&!bad;
 const av=el("span",{className:"rl-av",style:{width:size,height:size,fontSize:Math.round(size*.34),background:show?"#24242C":AV_BG[Math.abs(r.id)%AV_BG.length]},"aria-hidden":"true"},
  show?el("img",{src:r.photo,alt:'',loading:"lazy",decoding:"async",referrerPolicy:"no-referrer",className:box?"face":undefined,style:box||undefined,onError:()=>{warn(`la foto de #${r.id} no cargó`);setBad(true)}}):initials(r));
 return dot?el("span",{className:"rl-avw"},av,el("span",{className:"st",style:{background:dot}})):av;
}

function Brand({card}){
 const b=BRANDS[card.brand];
 if(!b)return el("span",{style:{color:"#8B8B96",display:"inline-flex"}},el(Ico,{n:"card",size:14}));
 const apple=card.brand==="apple_pay";
 return el("span",{className:"rl-cbr",style:{background:b[1],color:b[2],boxShadow:card.brand==="google_pay"?"inset 0 0 0 1px #DADCE0":apple?"inset 0 0 0 1px #3A3A44":undefined},"aria-hidden":"true"},
  apple?el("svg",{viewBox:'0 0 14 17',width:8,height:9,style:{display:"block",marginRight:1}},el("path",{fill:"#fff",d:"M11.6 8.5c0-2 1.6-2.9 1.7-3-1-1.4-2.4-1.6-2.9-1.6-1.2-.1-2.4.7-3 .7-.6 0-1.6-.7-2.6-.7C3.4 4 2 4.9 1.3 6.2c-1.4 2.5-.4 6.2 1 8.2.7 1 1.5 2.1 2.5 2 1-.1 1.4-.6 2.6-.6s1.6.6 2.6.6c1.1 0 1.8-1 2.4-2 .8-1.1 1.1-2.2 1.1-2.3-.1 0-2-.8-1.9-3.6zM9.7 2.6c.5-.7.9-1.6.8-2.6-.8 0-1.8.6-2.3 1.3-.5.6-1 1.6-.8 2.5.9.1 1.8-.5 2.3-1.2z"})):null,
  b[0]);
}
function PayCell({r}){
 const c=r.card;
 if(!c&&!r.pay)return el("span",{className:"rl-pay none"},el(Ico,{n:"card",size:14}),el("span",null,"Sin método"));
 const text=c&&WALLET_NAME[c.brand]?WALLET_NAME[c.brand]:c&&c.last4?`•••• ${c.last4}`:(r.pay||"Tarjeta");
 const more=r.pay_n>1?`${r.pay_n} métodos guardados · ${r.pay||''}`:(r.pay||undefined);
 return el("span",{className:"rl-pay",title:more},c?el(Brand,{card:c}):el(Ico,{n:"card",size:14}),el("span",null,text));
}

const ACCOUNT={blocked:["Bloqueada","v-red","ban"],deactivated:["Desactivada","v-grey","ban"],deleted:["Eliminada","v-grey","x"]};
const VERIF={approved:["Verificada","v-green","check"],pending:["Por verificar","v-gold","clock"],no_docs:["Sin documentos","v-grey","doc"],rejected:["Rechazada","v-red","x"],waitlist:["Lista de espera","v-blue","clock"]};
function VerifChip({r,onNoId}){
 if(r.no_id&&r.account==="active")return el("button",{type:"button",className:"rl-vchip v-grey",title:"Aprobar sin ID","aria-label":`Sin identificación · aprobar a ${r.short} sin ID`,onClick:e=>{e.stopPropagation();onNoId(r)}},el(Ico,{n:"idc",size:12,sw:2.2}),el("span",{className:"vl"},"Sin identificación"),el("span",{className:"vs"},"Sin ID"));
 const[label,cls,icon]=ACCOUNT[r.account]||VERIF[r.verif]||VERIF.pending;
 return el("span",{className:`rl-vchip ${cls}`},el(Ico,{n:icon,size:12,sw:2.6}),label);
}
function AppCell({a}){
 if(!a||!a.platform)return el("span",{className:"rl-appv rl-mute"},'—');
 if(a.platform==="web")return el("span",{className:"rl-appv"},el(Ico,{n:"ext",size:13}),"Web");
 return el("span",{className:"rl-appv",title:a.old?"Versión vieja de la app":undefined},`${a.platform==="ios"?"iOS":"Android"}${a.build?` · ${a.build}`:''}`,a.old?el("span",{className:"rl-old"},"vieja"):null);
}

function WriteModal({r,onClose,navigate}){
 const[chat,setChat]=React.useState(undefined),[text,setText]=React.useState(''),[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 React.useEffect(()=>{let off=false;apiGet(`/admin/users/${r.id}/support-chat`,{retry:{maxAttempts:1}}).then(x=>{if(off)return;if(x&&x.chat_id){navigate(`/soporte/chat/${x.chat_id}`);onClose()}else setChat(null)}).catch(e=>{warn(`no se pudo buscar el chat de #${r.id}`,e);if(!off)setChat(null)});return()=>{off=true}},[r.id]);// eslint-disable-line
 const send=async()=>{const message=text.trim();if(!message||busy)return;setBusy(true);setErr(null);
  let persona=null;try{const v=JSON.parse(localStorage.getItem("si-persona-last")||"null");if(v&&typeof v.kind==="string")persona={kind:v.kind,name:v.kind==="name"?v.name:null}}catch(e){warn("nombre de soporte guardado ilegible",e)}
  try{const x=await apiPost(`/admin/users/${r.id}/support-chat`,persona?{message,persona}:{message},{retry:{maxAttempts:1}});navigate(`/soporte/chat/${x.chat_id}`);onClose()}catch(e){warn(`no se pudo escribir a #${r.id}`,e);setBusy(false);setErr(e instanceof Error?e.message:String(e))}};
 const first=String(r.first_name||r.name||'').split(/\s+/)[0];
 return el(Modal,{title:`Escribirle a ${r.short}`,sub:"Le llega como un mensaje de Soporte en su app, con aviso.",onClose,width:480},
  chat===undefined?el("div",{className:"up-muted"},"Buscando su chat…"):
  el("textarea",{className:"up-text",autoFocus:true,value:text,maxLength:2000,placeholder:`Hola ${first}, `,onChange:e=>setText(e.target.value)}),
  err?el("div",{className:"up-err"},err):null,
  el("footer",null,el("button",{type:"button",className:"up-btn",onClick:onClose},"Cancelar"),el("button",{type:"button",className:"up-btn gold",disabled:chat===undefined||!text.trim()||busy,onClick:send},busy?"Enviando…":"Enviar")));
}

// + Agregar pasajero = POST /admin/riders (2026-12-14; the old page's sign-up went to /auth/register, which needs the app's signed headers and answered 422 to the panel).
function AddModal({onClose,onDone}){
 const[f,setF]=React.useState({firstName:'',lastName:'',phone:'',email:''}),[bad,setBad]=React.useState({}),[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 const set=k=>e=>setF(o=>({...o,[k]:e.target.value}));
 const save=async e=>{if(e)e.preventDefault();if(busy)return;const b={};if(!f.firstName.trim())b.firstName=1;if(!f.lastName.trim())b.lastName=1;if(!f.phone.trim())b.phone=1;setBad(b);if(Object.keys(b).length)return;
  setBusy(true);setErr(null);
  try{const res=await apiPost("/admin/riders",{first_name:f.firstName.trim(),last_name:f.lastName.trim(),phone:f.phone.trim(),email:f.email.trim()!==''?f.email.trim():null},{retry:{maxAttempts:1}});
   const name=`${f.firstName.trim()} ${f.lastName.trim()}`.trim();const w=res&&Array.isArray(res.warnings)?res.warnings:[];onDone(w.length?`${name} registrado — ${w.join(' · ')}`:`${name} registrado`)}
  catch(x){warn("no se pudo crear la cuenta",x);setBusy(false);setErr(x instanceof Error?x.message:String(x))}};
 const field=(k,label,extra)=>el("label",{key:k},label,el("input",Object.assign({className:bad[k]?"rl-in bad":"rl-in",value:f[k],onChange:set(k),"aria-invalid":bad[k]?"true":undefined},extra||{})));
 return el(Modal,{title:"Agregar pasajero",sub:"Se crea su cuenta. Entra con su teléfono.",onClose,width:440},
  el("form",{className:"rl-form",onSubmit:save},
   field("firstName","Nombre",{autoFocus:true,autoComplete:"off"}),field("lastName","Apellido",{autoComplete:"off"}),
   field("phone","Teléfono",{inputMode:"tel",autoComplete:"off"}),field("email","Correo (opcional)",{inputMode:"email",autoComplete:"off"}),
   el("button",{type:"submit",hidden:true,tabIndex:-1,"aria-hidden":"true"})),
  err?el("div",{className:"up-err"},err):null,
  el("footer",null,el("button",{type:"button",className:"up-btn",onClick:onClose,disabled:busy},"Cancelar"),el("button",{type:"button",className:"up-btn gold",onClick:()=>save(),disabled:busy},busy?"Guardando…":"Guardar pasajero")));
}

// Aprobar sin ID: the same call as the ficha and Verificación (CLAUDE.md #101).
function ApproveNoIdModal({r,onClose,onDone}){
 const[busy,setBusy]=React.useState(false),[err,setErr]=React.useState(null);
 const go=async()=>{if(busy)return;setBusy(true);setErr(null);
  try{await apiPatch(`/admin/verifications/${r.id}`,{action:"approve",reason:'',without_id:true},{retry:{maxAttempts:1}});onDone(`${r.short} aprobado · ya puede pedir viajes`)}
  catch(e){warn(`no se pudo aprobar a #${r.id} sin ID`,e);setBusy(false);setErr(e instanceof Error?e.message:String(e))}};
 return el(Modal,{title:`Aprobar a ${r.short} sin identificación`,onClose,width:460},
  el("div",{className:"up-muted"},"No ha mandado su identificación. La app se la pide la primera vez que intenta pedir un viaje y lo aprueba sola si el nombre coincide."),
  el("div",{className:"up-muted"},"Si lo apruebas aquí, podrá pedir viajes sin escanear su ID y le llega el aviso «Cuenta verificada»."),
  err?el("div",{className:"up-err"},err):null,
  el("footer",null,el("button",{type:"button",className:"up-btn",onClick:onClose},"Cancelar"),el("button",{type:"button",className:"up-btn gold",disabled:busy,onClick:go},busy?"Aprobando…":"Aprobar sin ID")));
}

function RowMenu({menu,onClose,act}){
 const ref=React.useRef(null);
 React.useEffect(()=>{const away=e=>{if(ref.current&&!ref.current.contains(e.target)&&!(menu.anchor&&menu.anchor.contains(e.target)))onClose()};const key=e=>{if(e.key==="Escape")onClose()};const gone=()=>onClose();
  document.addEventListener("mousedown",away);document.addEventListener("keydown",key);window.addEventListener("resize",gone);window.addEventListener("scroll",gone,true);
  const first=ref.current&&ref.current.querySelector("button");if(first)first.focus();
  return()=>{document.removeEventListener("mousedown",away);document.removeEventListener("keydown",key);window.removeEventListener("resize",gone);window.removeEventListener("scroll",gone,true)}},[menu,onClose]);
 const r=menu.row,trip=r.live||r.searching||r.last;
 const item=(label,fn,opts)=>el("button",{type:"button",role:"menuitem",className:`rl-mi${opts&&opts.cls?` ${opts.cls}`:''}`,disabled:opts&&opts.disabled,onClick:()=>{onClose();fn()}},label);
 return el("div",{ref,className:"rl-menu",role:"menu","aria-label":`Acciones de ${r.short}`,style:{top:menu.top,left:menu.left},onContextMenu:e=>e.preventDefault()},
  el("div",{className:"hd"},`${r.name} · #${r.id}`),
  item("Ver ficha",()=>act("open",r)),
  item("Llamar",()=>act("call",r),{disabled:!r.phone}),
  item("Escribir por soporte",()=>act("write",r)),
  item("Crear viaje",()=>act("book",r),{disabled:r.account!=="active"}),
  item(r.live||r.searching?"Ver su viaje de ahora":"Ver su último viaje",()=>act("trip",r),{disabled:!trip}),
  r.resv?item(`Ver su reserva · ${r.resv.when}`,()=>act("resv",r)):null,
  r.no_id&&r.account==="active"?item("Aprobar sin ID",()=>act("noid",r),{cls:"gold"}):null,
  el("div",{className:"rl-mhr",role:"separator"}),
  item("Desactivar o bloquear…",()=>act("account",r),{cls:"red"}));
}

function Dropdown({label,list,value,onChange,deflt}){
 const cur=(list.find(x=>x[0]===value)||list[0])[1];
 return el("label",{className:value!==deflt?"rl-dd set":"rl-dd"},`${label}: `,el("b",null,cur),el(Ico,{n:"chev",size:13}),
  el("select",{value,"aria-label":label,onChange:e=>onChange(e.target.value)},list.map(([v,l])=>el("option",{key:v,value:v},`${label}: ${l}`))));
}

// ── One row ──────────────────────────────────────────────────────────────
function Row({r,act,menuOpen,openMenu}){
 const live=r.live,wait=r.searching,chip=live?LIVE_CHIP[live.status]||LIVE_CHIP.accepted:null;
 const dot=chip?chip[2]:wait?"#E8C547":null;
 const go=(e,path)=>{e.stopPropagation();act("path",r,path)};
 const tl=(cls,text,id)=>el("span",{className:`tl${cls?` ${cls}`:''}`,role:"link",tabIndex:0,title:`Abrir el viaje #${id}`,onClick:e=>go(e,`/viajes/viaje/sql_${id}`),onKeyDown:e=>{if(e.key==="Enter"){e.stopPropagation();act("path",r,`/viajes/viaje/sql_${id}`)}}},text);
 const cnt=el("span",{className:"cnt"},plural(r.trips,"viaje","viajes"));
 let last;
 if(live)last=el("div",{className:"rl-last"},el("div",{className:"l1"},cnt,' ',tl("live",`· #${live.id} ${LIVE_TEXT[live.status]||"en viaje ahora"}`,live.id)),el("div",{className:"l2"},route(live)||'—'));
 else if(wait)last=el("div",{className:"rl-last"},el("div",{className:"l1"},cnt,' ',tl("wait",`· #${wait.id} buscando conductor`,wait.id)),el("div",{className:"l2"},route(wait)||'—'));
 else if(r.last)last=el("div",{className:"rl-last"},el("div",{className:"l1"},cnt,' ',tl('',`· ${r.last.day||dayOf(r.last.at)} · ${money(r.last.fare)}`,r.last.id)),el("div",{className:"l2"},route(r.last)||'—'));
 else last=el("div",{className:"rl-last"},el("div",{className:"l1 none"},"Sin viajes todavía"),el("div",{className:"l2"},r.resv?"tiene una reserva":r.ever_asked?"ninguno terminado":"nunca pidió un viaje"));
 const resvChip=r.resv?el("span",{className:"rl-lc lc-y",title:`Reserva #${r.resv.id} · ${r.resv.when} (hora del lugar de recogida)`},el("span",{className:"ci"},el(Ico,{n:"cal",size:12,sw:2.2})),el("span",{className:"t"},el("span",{className:"vl"},"Reserva "),r.resv.clock||r.resv.when)):null;
 const actCell=chip?el("span",{className:`rl-lc ${chip[1]}`},el("span",{className:"rl-dot",style:{background:chip[2]}}),el("span",{className:"t"},chip[0])):
  wait?el("span",{className:"rl-lc lc-y"},el("span",{className:"rl-dot",style:{background:"#E8C547"}}),el("span",{className:"t"},"Buscando")):
  r.resv?el("span",{role:"link",tabIndex:0,style:{display:"block",cursor:"pointer"},onClick:e=>go(e,`/viajes/viaje/sql_${r.resv.id}`),onKeyDown:e=>{if(e.key==="Enter"){e.stopPropagation();act("path",r,`/viajes/viaje/sql_${r.resv.id}`)}}},resvChip,r.resv.day?el("small",null,r.resv.day):null):
  agoText(r.active_at);
 const contact2=r.zone?r.zone:!r.phone&&r.provider?`entró con ${r.provider==="apple"?"Apple":"Google"}`:!r.phone&&r.email?r.email:"sin zona todavía";
 const stop=e=>e.stopPropagation();
 return el("div",{role:"row",tabIndex:0,className:menuOpen?"rl-tr menu":"rl-tr","aria-label":`Abrir la ficha de ${r.name}`,onClick:()=>act("open",r),onKeyDown:e=>{if(e.key==="Enter"&&e.target===e.currentTarget)act("open",r)},onContextMenu:e=>openMenu(e,r)},
  el("div",{className:"rl-pp c-who",role:"cell"},el(Avatar,{r,size:38,dot}),
   el("div",{style:{minWidth:0}},el("div",{className:"n"},el("span",null,r.name),r.vip?el("span",{className:"rl-vip",title:"Viaja en VIP"},"VIP"):null),
    el("div",{className:"s"},`#${r.id}`,el("span",{className:"since"},` · desde ${dayOf(r.since)||'—'}`),el("span",{className:"rl-x app"},appShort(r.app)?` · ${appShort(r.app)}`:'',r.app&&r.app.old?el("span",{className:"rl-old",style:{marginLeft:5}},"vieja"):null),el("span",{className:"rl-x act"},r.resv?` · Reserva ${r.resv.when}`:'')))),
  el("div",{className:"rl-c2 c-con",role:"cell"},r.phone?phoneFmt(r.phone):el("span",{className:"rl-mute"},"sin teléfono"),el("small",{title:r.zone||undefined},contact2)),
  el("div",{className:"c-last",role:"cell"},last),
  el("div",{className:"c-pay",role:"cell"},el(PayCell,{r})),
  el("div",{className:"c-ver",role:"cell"},el(VerifChip,{r,onNoId:x=>act("noid",x)})),
  el("div",{className:"c-app",role:"cell"},el(AppCell,{a:r.app})),
  el("div",{className:"rl-act c-act",role:"cell"},actCell),
  el("div",{className:"rl-acts c-acts",role:"cell",onClick:stop},
   el("button",{type:"button",className:"rl-ico",title:"Ver ficha","aria-label":`Ver ficha de ${r.name}`,onClick:()=>act("open",r)},el(Ico,{n:"user"})),
   el("button",{type:"button",className:"rl-ico",title:r.phone?"Llamar":"Sin teléfono","aria-label":`Llamar a ${r.name}`,disabled:!r.phone,onClick:()=>act("call",r)},el(Ico,{n:"phone"})),
   el("button",{type:"button",className:"rl-ico",title:"Escribir por soporte","aria-label":`Escribir por soporte a ${r.name}`,onClick:()=>act("write",r)},el(Ico,{n:"msg"})),
   el("button",{type:"button",className:"rl-trip",title:r.account==="active"?"Crear viaje":"Cuenta no activa","aria-label":`Crear viaje para ${r.name}`,disabled:r.account!=="active",onClick:()=>act("book",r)},el(Ico,{n:"plus",size:15}),el("span",{className:"lbl"},"Viaje")),
   el("button",{type:"button",className:"rl-more",title:"Más acciones","aria-label":`Más acciones para ${r.name}`,"aria-haspopup":"menu","aria-expanded":menuOpen?"true":"false",onClick:e=>openMenu(e,r,true)},el(Ico,{n:"dots",size:16}))));
}

// ── The page ─────────────────────────────────────────────────────────────
function RidersList(){
 ensureCss();ensureProfileCss();
 const navigate=useNavigate();
 const[view,setViewState]=React.useState(readView);
 const[qText,setQText]=React.useState(view.q);
 const key=JSON.stringify(view);
 const[data,setData]=React.useState(memo.key===key?memo.data:null);
 const[err,setErr]=React.useState(null),[loading,setLoading]=React.useState(memo.key!==key);
 const[menu,setMenu]=React.useState(null),[modal,setModal]=React.useState(null),[toastMsg,setToastMsg]=React.useState(null);
 const[reloadN,setReloadN]=React.useState(0);
 const toastT=React.useRef(0),searchRef=React.useRef(null);
 const toast=React.useCallback(m=>{setToastMsg(m);clearTimeout(toastT.current);toastT.current=setTimeout(()=>setToastMsg(null),4e3)},[]);
 React.useEffect(()=>()=>clearTimeout(toastT.current),[]);
 const setView=patch=>setViewState(v=>{const n={...v,...patch};if(!("page"in patch))n.page=1;saveView(n);return n});
 // Search: typed text settles 300 ms before it asks the server.
 React.useEffect(()=>{if(qText===view.q)return;const t=setTimeout(()=>setView({q:qText.trim().slice(0,120)}),300);return()=>clearTimeout(t)},[qText]);// eslint-disable-line
 // «/» jumps to the search, like the drawing says.
 React.useEffect(()=>{const k=e=>{if(e.key!=='/'||e.metaKey||e.ctrlKey||e.altKey)return;const t=e.target,tag=t&&t.tagName;if(tag==="INPUT"||tag==="TEXTAREA"||tag==="SELECT"||(t&&t.isContentEditable)||document.querySelector(".up-modal-bg"))return;if(searchRef.current){e.preventDefault();searchRef.current.focus()}};document.addEventListener("keydown",k);return()=>document.removeEventListener("keydown",k)},[]);
 React.useEffect(()=>{let off=false,timer=null;
  const load=async(first)=>{clearTimeout(timer);if(!first&&document.visibilityState!=="visible"){timer=setTimeout(()=>load(false),3e4);return}
   try{const query={tab:view.tab,state:view.state,sort:view.sort,page:view.page,size:view.size};for(const k of["app","pay","active","q"])if(view[k])query[k]=view[k];
    const d=await apiGet("/admin/people/riders",{query,retry:{maxAttempts:1},timeoutMs:12e3});if(off)return;
    if(d&&Array.isArray(d.rows)){memo.key=key;memo.data=d;setData(d);setErr(null);if(d.page!==view.page)setViewState(v=>{const n={...v,page:d.page};saveView(n);return n})}
    else{warn("respuesta sin filas",d);setErr("Respuesta inesperada del servidor")}}
   catch(e){warn("no se pudo cargar la lista",e);if(!off)setErr(e instanceof Error?e.message:String(e))}
   if(!off){setLoading(false);timer=setTimeout(()=>load(false),3e4)}};
  setLoading(true);load(true);
  const vis=()=>{if(document.visibilityState==="visible")load(false)};document.addEventListener("visibilitychange",vis);
  return()=>{off=true;clearTimeout(timer);document.removeEventListener("visibilitychange",vis)}},[key,reloadN]);// eslint-disable-line

 const act=(what,r,path)=>{
  if(what==="open")navigate(`/personas/rider/sql_${r.id}`);
  else if(what==="call")setModal({kind:"call",r});
  else if(what==="write")setModal({kind:"write",r});
  else if(what==="noid")setModal({kind:"noid",r});
  else if(what==="book")navigate("/viajes/nuevo",{state:{bookingPrefill:{rider:{id:r.id,first_name:r.first_name,last_name:r.last_name,phone:r.phone,photo_url:r.photo},pickup:null,dropoff:null}}});
  else if(what==="trip"){const t=r.live||r.searching||r.last;if(t)navigate(`/viajes/viaje/sql_${t.id}`)}
  else if(what==="resv"){if(r.resv)navigate(`/viajes/viaje/sql_${r.resv.id}`)}
  else if(what==="path"&&path)navigate(path);
  // Account changes live in the ficha's Cuenta tab (re-auth, reasons, audit).
  else if(what==="account")navigate(`/personas/rider/sql_${r.id}`,{state:{cruiseProfileTab:"cuenta"}});
 };
 // ⋯ opens the menu under the button (a second tap closes it); right-click opens it at the pointer.
 const openMenu=(e,r,fromButton)=>{e.preventDefault();e.stopPropagation();
  if(fromButton&&menu&&menu.row.id===r.id){setMenu(null);return}
  const w=244,h=r.resv||r.no_id?380:330,vw=window.innerWidth,vh=window.innerHeight;
  let x=e.clientX,y=e.clientY;const rc=e.currentTarget.getBoundingClientRect();
  if(fromButton){x=rc.right-w;y=rc.bottom+(rc.bottom+6+h>vh?-(rc.height+h+12):6)}else if(!x&&!y){x=rc.right-w-16;y=rc.bottom}
  setMenu({row:r,anchor:fromButton?e.currentTarget:null,left:Math.max(8,Math.min(x,vw-w-8)),top:Math.max(8,Math.min(y,vh-h-8))})};
 const closeMenu=React.useCallback(()=>setMenu(null),[]);

 const counts=data&&data.counts||{},more=data&&data.more_counts||{},tiles=data&&data.tiles||null,rows=data&&data.rows||[];
 const countOf=id=>data?String(counts[id]!==undefined?counts[id]:more[id]!==undefined?more[id]:0):'·';
 const sub=data?`${plural(data.total_accounts,"cuenta","cuentas")} · ${plural(data.new_7d,"nueva","nuevas")} esta semana · se actualiza solo`:err?"Sin respuesta del servidor":"Cargando…";
 const from=data&&data.total?(data.page-1)*data.size+1:0,to=data?Math.min(data.total,data.page*data.size):0;

 // Tiles
 const live=tiles&&tiles.live,stack=live&&Array.isArray(live.riders)?live.riders:[];
 const openTrip=id=>navigate(`/viajes/viaje/sql_${id}`);
 const kLive=el("div",{className:live&&live.n>0?"rl-kpi on tap":"rl-kpi",role:"group","aria-label":"En un viaje ahora",onClick:live&&live.n>0?()=>{if(live.n===1&&stack[0])openTrip(stack[0].trip_id);else setView({sort:"activos",tab:"todos"})}:undefined},
  el("div",{className:"l"},el("span",{className:"rl-dot",style:{background:"#34C759"}}),"En un viaje ahora"),
  el("div",{className:"row"},el("div",{className:"v"},tiles?String(live.n):'·'),
   stack.length?el("span",{className:"rl-stack"},stack.slice(0,3).map(s=>el("button",{key:s.id,type:"button",title:`${s.name} · #${s.trip_id}`,"aria-label":`Abrir el viaje #${s.trip_id} de ${s.name}`,onClick:e=>{e.stopPropagation();openTrip(s.trip_id)}},el(Avatar,{r:s,size:26})))):null),
  el("div",{className:"s"},!tiles?'…':stack.length?stack.slice(0,2).map((s,i)=>el(React.Fragment,{key:s.id},i?' · ':'',el("button",{type:"button",className:"rl-lnk",onClick:e=>{e.stopPropagation();openTrip(s.trip_id)}},`${s.name} · #${s.trip_id}`))).concat(live.n>2?[` y ${live.n-2} más`]:[]):"Nadie en este momento"));
 const kAsked=el("div",{className:"rl-kpi"},el("div",{className:"l"},el(Ico,{n:"trips",size:13}),"Pidieron viaje · 30 días"),el("div",{className:"v"},tiles?String(tiles.asked_30d.n):'·'),el("div",{className:"s"},tiles?`Alabama ${tiles.asked_30d.AL} · Florida ${tiles.asked_30d.FL}`:'…'));
 const kCard=el("button",{type:"button",className:"rl-kpi",onClick:()=>setView({pay:"con",tab:"todos"}),title:"Ver los que tienen tarjeta guardada"},el("div",{className:"l"},el(Ico,{n:"card",size:13}),"Con tarjeta guardada"),el("div",{className:"v"},tiles?String(tiles.with_card.n):'·'),el("div",{className:"s"},tiles?`${tiles.with_card.without} todavía sin método de pago`:'…'));
 const noId=tiles&&typeof tiles.without_id==="number"?tiles.without_id:null;
 const kVerif=el("div",{className:"rl-kpi"},el("div",{className:"l"},el("span",{className:"rl-dot",style:{background:"#E8C547"}}),"Por verificar"),el("div",{className:"v gold"},tiles?String(tiles.to_verify):'·'),
  el("div",{className:"s"},noId!==null?el(React.Fragment,null,el("button",{type:"button",className:"rl-lnk",onClick:()=>setView({tab:"sin_id"})},`${noId} sin ID`),' · '):null,el("button",{type:"button",className:"rl-lnk gold",onClick:()=>navigate("/verificacion")},"ir a Verificación →")));
 const nw=tiles&&tiles.new_week;
 const kNew=el("button",{type:"button",className:"rl-kpi",onClick:()=>setView({sort:"recientes",tab:"todos"}),title:"Ver los más recientes primero"},el("div",{className:"l"},el(Ico,{n:"plus",size:13}),"Nuevos · 7 días"),el("div",{className:"v"},data?String(data.new_7d):'·'),
  el("div",{className:"s"},nw?[`${nw.app} por la app`,`${nw.web} por la web`].concat(nw.panel?[`${nw.panel} por el panel`]:[]).join(' · '):data?'':'…'));

 const head=el("div",{className:"rl-th",role:"row"},...[["PASAJERO","c-who"],["CONTACTO · ZONA","c-con"],["VIAJES · EL ÚLTIMO","c-last"],["PAGO","c-pay"],["VERIFICACIÓN","c-ver"],["APP","c-app"],["ACTIVIDAD","c-act"],["FICHA · LLAMAR · ESCRIBIR","c-acts"]].map(([h,c],i)=>el("span",{key:i,role:"columnheader",className:c,style:i===7?{textAlign:"right"}:undefined},i===7?[el("span",{key:"l",className:"vl"},h),el("span",{key:"s",className:"vs"},"ACCIONES")]:h)));
 const tabName=(TABS.find(t=>t[0]===view.tab)||TABS[0])[1];
 const body=data===null?(err?el("div",{className:"rl-empty"},`No se pudo cargar la lista: ${err} `,el("button",{type:"button",className:"rl-lnk gold",onClick:()=>setReloadN(n=>n+1)},"Reintentar")):[0,1,2,3,4,5].map(i=>el("div",{key:i,className:"rl-skel"}))):
  rows.length===0?el("div",{className:"rl-empty"},view.q?`Nadie coincide con «${view.q}».`:`No hay pasajeros en «${tabName}» con estos filtros.`):
  rows.map(r=>el(Row,{key:r.id,r,act,menuOpen:!!(menu&&menu.row.id===r.id),openMenu}));

 return el("div",{className:"rl-page"},
  el("div",{className:"rl-top"},
   el("div",{style:{minWidth:0}},el("h1",null,"Pasajeros"),el("div",{className:"rl-sub"},sub,data&&err?el("span",{className:"warn"},` · sin conexión, reintentando`):null)),
   el("div",{className:"rl-tools"},
    el("label",{className:"rl-search"},el(Ico,{n:"search"}),
     el("input",{ref:searchRef,type:"search",value:qText,placeholder:"Nombre, teléfono, correo o #id","aria-label":"Buscar pasajeros",autoComplete:"off",spellCheck:false,onChange:e=>setQText(e.target.value),onKeyDown:e=>{if(e.key==="Escape"&&qText){e.preventDefault();setQText('')}}}),
     qText?null:el("span",{className:"rl-kbd","aria-hidden":"true"},'/')),
    el("button",{type:"button",className:"rl-new",onClick:()=>setModal({kind:"add"})},el(Ico,{n:"plus"}),"Agregar pasajero"))),
  /*! guard-pin riders_driver_reports: los reportes de un conductor sin revisar, arriba de la lista (dueño 2026-12-26) - a donde lleva el número rojo de "Pasajeros" */
  el(ReportsStrip),
  el("div",{className:"rl-kpis"},kLive,kAsked,kCard,kVerif,kNew),
  el("div",{className:"rl-filters"},el("div",{className:"rl-seg",role:"tablist","aria-label":"Pestañas"},
   TABS.map(([id,label])=>el("button",{type:"button",key:id,role:"tab","aria-selected":id===view.tab,className:id===view.tab?"on":undefined,onClick:()=>setView({tab:id})},label,el("em",null,countOf(id)))))),
  el("div",{className:"rl-filters"},
   el("div",{className:"rl-seg",role:"group","aria-label":"Estado"},MARKETS.map(([m,label])=>el("button",{type:"button",key:m,"aria-pressed":m===view.state,className:m===view.state?"on":undefined,onClick:()=>setView({state:m})},label))),
   el(Dropdown,{label:"App",list:APPS,value:view.app,deflt:'',onChange:v=>setView({app:v})}),
   el(Dropdown,{label:"Pago",list:PAYS,value:view.pay,deflt:'',onChange:v=>setView({pay:v})}),
   el(Dropdown,{label:"Actividad",list:ACTS,value:view.active,deflt:'',onChange:v=>setView({active:v})}),
   el("span",{className:"rl-grow"}),
   el(Dropdown,{label:"Orden",list:SORTS,value:view.sort,deflt:view.sort,onChange:v=>setView({sort:v})})),
  el("section",{className:"rl-tbl","aria-label":"Lista de pasajeros","aria-busy":loading?"true":"false"},
   el("div",{className:"rl-scroll"},el("div",{className:"rl-grid",role:"table"},head,body))),
  data&&data.total>0?el("div",{className:"rl-foot"},
   el("span",null,`${from}–${to} de ${data.total}`),
   el("div",{className:"pg"},
    el(Dropdown,{label:"Mostrar",list:SIZES.map(n=>[n,String(n)]),value:view.size,deflt:view.size,onChange:v=>setView({size:Number(v)})}),
    el("button",{type:"button",className:"rl-pg","aria-label":"Página anterior",disabled:data.page<=1,onClick:()=>setView({page:data.page-1})},el(Ico,{n:"left"})),
    el("span",null,`${data.page} / ${data.pages}`),
    el("button",{type:"button",className:"rl-pg","aria-label":"Página siguiente",disabled:data.page>=data.pages,onClick:()=>setView({page:data.page+1})},el(Ico,{n:"right"})))):null,
  menu?el(RowMenu,{menu,onClose:closeMenu,act}):null,
  modal&&modal.kind==="call"?el(CallModal,{name:modal.r.name,phone:modal.r.phone,onClose:()=>setModal(null),toast}):null,
  modal&&modal.kind==="write"?el(WriteModal,{r:modal.r,onClose:()=>setModal(null),navigate}):null,
  modal&&modal.kind==="noid"?el(ApproveNoIdModal,{r:modal.r,onClose:()=>setModal(null),onDone:m=>{setModal(null);toast(m);setReloadN(n=>n+1)}}):null,
  modal&&modal.kind==="add"?el(AddModal,{onClose:()=>setModal(null),onDone:m=>{setModal(null);toast(m);setReloadN(n=>n+1)}}):null,
  toastMsg?el("div",{className:"rl-toast",role:"status"},toastMsg):null);
}

export{RidersList};
