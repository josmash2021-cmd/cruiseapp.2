/* trip-page timeline: línea de tiempo: Steps, Stepper, buildStory, TimelineCard, duraciones. Parte de trip-page-Cruise2026.js (chunk escrito a mano, CLAUDE.md #30; ver docs/panel_map.md). */
import{r as React,j as J}from"./vendor-react-DprhJQz-.js";
import{el,when,stage,clock,dayClock,dur,ago,Ico}from"./trip-page-util-Cruise2026.js";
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

export{Steps,buildStory,TimelineCard,Stepper};
