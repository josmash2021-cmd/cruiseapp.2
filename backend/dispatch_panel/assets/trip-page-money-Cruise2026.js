/* trip-page money: tarjeta Dinero: recibo, Que pague Cruise, Subir precio, Cambiar %, aprobar VIP. Parte de trip-page-Cruise2026.js (chunk escrito a mano, CLAUDE.md #30; ver docs/panel_map.md). */
import{r as React,j as J}from"./vendor-react-DprhJQz-.js";
import{W as apiGet,L as apiPost}from"./index-CuQT_62K.js";
import{al as apiBase,aY as authHeaders}from"./index-CuQT_62K.js";
import{el,GOLD,firstName,TIER,COURTESY,money,Row,Ico}from"./trip-page-util-Cruise2026.js";
const tierName=v=>{const k=String(v||"").toLowerCase();return TIER[k]||(v?String(v):"")};
const PAY_LABEL={paid:"Cobrado",captured:"Cobrado",held:"Retenido",authorized:"Retenido",requires_capture:"Retenido",unpaid:"Pendiente",partial:"Cobrado en parte",failed:"Falló el cobro",not_required:"No se cobra",refunded:"Reembolsado",cancelled:"Sin cobro"};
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
 /* What Stripe says the ride was paid with (Google Pay / Apple Pay / the card, owner 2026-12-22); page.card is only the saved default. */
 rows.push(R("Método",freeRide?"Cortesía de Cruise":(page.paid_with&&page.paid_with.label)||page.card||(page.rider&&!page.rider.id?"Tarjeta (web)":"—"),"mu"));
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

export{ensureShareCss,VipApprove,MoneyCard};
