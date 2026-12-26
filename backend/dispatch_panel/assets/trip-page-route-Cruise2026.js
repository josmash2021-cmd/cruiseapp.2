/* trip-page route: tarjeta Ruta: paradas, aeropuerto/aerolínea, puerto/naviera, Quién la puede tomar. Parte de trip-page-Cruise2026.js (chunk escrito a mano, CLAUDE.md #30; ver docs/panel_map.md). */
import{r as React}from"./vendor-react-DprhJQz-.js";
import{W as apiGet,L as apiPost}from"./index-CuQT_62K.js";
/*! guard-pin panel_cruise_port_edit: la tarjeta Ruta elige la naviera y la terminal cuando un extremo está en un puerto de cruceros (CruisePortEdit de airline-picker-Cruise2026.js, dueño 2026-12-14) - re-aplicar si se reescribe la página */
import{CruisePortEdit}from"./airline-picker-Cruise2026.js";
import{el,TIER,Card,Ico,PageCtx}from"./trip-page-util-Cruise2026.js";
const placeOf=a=>{const s=String(a||"").trim();return s?(s.split(",")[0].trim()||s):"—"};
const restOf=a=>String(a||"").split(",").slice(1).map(x=>x.trim()).filter(x=>x&&!/^(USA|United States)$/i.test(x)).join(", ");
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
 // Owner 2026-12-25: choosing the airline or the cruise line updated only
 // this card; the header chips and the map label kept "sin aerolínea" until
 // the page was reloaded by hand. A save now reloads the whole page, and
 // the fresh page replaces the local copy.
 React.useEffect(()=>{setOver(null)},[page]);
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
  el(CruisePortEdit,{tripId,refreshKey:`${p.pickup.address||""}|${p.dropoff.address||""}`,locked:over_,onSaved:r=>{setOver({pickup_address:r.pickup_address,dropoff_address:r.dropoff_address,airport:r.airport});ctx.reload&&ctx.reload()}}),
  el("div",{className:"tq-dnote"},el("div",{className:"h"},"NOTA PARA EL CONDUCTOR",ctx.onEditNote?el("button",{type:"button",className:"tq-lnk",onClick:ctx.onEditNote},el(Ico,{n:"pencil"}),"Editar"):null),
   said.length?el("p",null,said.join("\n")):el("p",{style:{color:"#7d7d88"}},"Sin nota del pasajero"),
   sys.length?el("div",{className:"sys"},sys.join("\n")):null),
  dlg?el(AirlineDialog,{tripId,end:dlg,point:dlg==="pickup"?p.pickup:p.dropoff,current:p.airport&&p.airport.end===dlg?p.airport.airline:null,onClose:()=>setDlg(null),onSaved:r=>{setOver({pickup_address:r.pickup_address,dropoff_address:r.dropoff_address,airport:r.airport});setDlg(null);ctx.reload&&ctx.reload()}}):null);
}

export{AllTiersCard,endLabel,RouteCard};
