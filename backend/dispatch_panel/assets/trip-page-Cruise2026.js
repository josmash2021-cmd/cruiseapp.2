/*! guard-pin panel_trip_page: página del viaje estilo Lyft (dueño 2026-11-16, dibujo https://claude.ai/artifact/1AXDLBTjRMz3PLXZHcXeZW) - chunk escrito a mano, sin fuente React (CLAUDE.md #30). Lo monta TripDetailScreen (index-B68rRA9U.js) ALREDEDOR de lo de siempre: el encabezado, las tarjetas y los botones viejos son los mismos elementos (mismos handlers y ventanas), solo cambian de lugar. Las tarjetas son las del dibujo (Ruta, Línea de tiempo, Pasajera, Conductor, Dinero) con GET /admin/trips/{id}/page; si eso falla se ven las tarjetas viejas. Mapa con la ruta y el conductor en vivo (GET /admin/trips/{id}/live) y barra de progreso con la hora de cada paso. */
/* Esta página está repartida por secciones en archivos hermanos trip-page-<sección>-Cruise2026.js (ver docs/panel_map.md). Edita solo el archivo de la sección. */
import{y as useNavigate}from"./vendor-react-DprhJQz-.js";
import{r as React,j as J}from"./vendor-react-DprhJQz-.js";
import{el,isReservation,stage,COURTESY,money,usePage,BLUE,GREEN,clock,dayClock,dur,ago,Ico,CarPic,PageCtx}from"./trip-page-util-Cruise2026.js";
import{ensureCss}from"./trip-page-css-Cruise2026.js";
import{useLive,LiveTripMap}from"./trip-page-map-Cruise2026.js";
import{Steps,buildStory,TimelineCard,Stepper}from"./trip-page-timeline-Cruise2026.js";
import{CallDialog,openSupportFor,WriteDialog,PersonCard,ChatsCard}from"./trip-page-people-Cruise2026.js";
import{VipApprove,MoneyCard}from"./trip-page-money-Cruise2026.js";
import{WaybillCard,WaybillButton}from"./trip-page-waybill-Cruise2026.js";
import{AllTiersCard,endLabel,RouteCard}from"./trip-page-route-Cruise2026.js";
function textOf(node){if(node==null||node===false)return"";if(typeof node==="string"||typeof node==="number")return String(node);if(Array.isArray(node))return node.map(textOf).join("");return node.props?textOf(node.props.children):""}
const kidsOf=node=>node&&node.props?(Array.isArray(node.props.children)?node.props.children:[node.props.children]).filter(c=>c!=null&&c!==false&&c!==true):[];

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
 const ctx={story,reload,onEditNote:editBtn&&editBtn.props&&typeof editBtn.props.onClick==="function"?editBtn.props.onClick:null};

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
