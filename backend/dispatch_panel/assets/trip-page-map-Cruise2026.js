/* trip-page map: mapa en vivo: LiveTripMap, useLive (GET /live), ruta del conductor y sugerida, marcadores. Parte de trip-page-Cruise2026.js (chunk escrito a mano, CLAUDE.md #30; ver docs/panel_map.md). */
import{r as React}from"./vendor-react-DprhJQz-.js";
import{m as mapboxgl}from"./vendor-mapbox-ComAnvan.js";
import{N as navyStyle,a as applyNavyGold,r as refineRoads,h as hideTraffic}from"./mapNavyGold-CiIxy5Vj.js";
import{m as getMapboxToken}from"./mapboxToken-DDoCRQix.js";
import{W as apiGet}from"./index-CuQT_62K.js";
import{fetchStreetRoute,okPoint}from"./trip-route-map-Cruise2026.js";
import{el,GOLD,EMPTY,when,firstName,isReservation,stage,BLUE,GREEN,clock,dayClock,dur,ago,shortName,Ico}from"./trip-page-util-Cruise2026.js";
import{endLabel}from"./trip-page-route-Cruise2026.js";
const LIVE_MS=6000,IDLE_MS=15000,LEAD_REFRESH_MS=30000,LEAD_MOVE_M=150,STALE_MS=90000;
// The driver's own navigation line (2026-12-14): dropped for the panel's suggestion once he is this far off it; minutes from its length when the app sent none.
const NAV_OFF_M=250,NAV_EST_MPS=11;

function metersBetween(a,b){const R=6371e3,r=x=>x*Math.PI/180;const dl=r(b.lat-a.lat),dn=r(b.lng-a.lng);const h=Math.sin(dl/2)**2+Math.cos(r(a.lat))*Math.cos(r(b.lat))*Math.sin(dn/2)**2;return 2*R*Math.asin(Math.sqrt(h))}
function bearing(a,b){const r=x=>x*Math.PI/180;const y=Math.sin(r(b.lng-a.lng))*Math.cos(r(b.lat));const x=Math.cos(r(a.lat))*Math.sin(r(b.lat))-Math.sin(r(a.lat))*Math.cos(r(b.lat))*Math.cos(r(b.lng-a.lng));return(Math.atan2(y,x)*180/Math.PI+360)%360}
// ── Live data ─────────────────────────────────────────────────────────
function useLive(id,terminal){
 const[live,setLive]=React.useState(null);
 React.useEffect(()=>{if(!(id>0))return;let off=false,timer=0;
  const tick=async()=>{let next=IDLE_MS;try{const d=await apiGet(`/admin/trips/${id}/live`,{retry:{maxAttempts:1}});if(off)return;setLive(d);if(d&&d.live)next=LIVE_MS;if(d&&(d.status==="completed"||d.status==="cancelled"))return}catch{if(off)return}timer=setTimeout(tick,next)};
  tick();return()=>{off=true;clearTimeout(timer)}},[id,terminal]);
 return live;
}

function carEl(){const d=document.createElement("div");d.className="tp-car";d.innerHTML='<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 2.5 L19 20.5 L12 16.6 L5 20.5 Z" fill="#E8C547" stroke="#14141A" stroke-width="1.6" stroke-linejoin="round"/></svg>';return d}
function ringEl(kind){const d=document.createElement("div");d.className=`tp-ring ${kind}`;return d}

function LiveTripMap({t,live,page,onLead,onRoute}){
 const token=getMapboxToken();
 const box=React.useRef(null),mapRef=React.useRef(null),mk=React.useRef({}),leadAt=React.useRef({t:0,p:null,target:""}),carPos=React.useRef(null),carHeading=React.useRef(0),anim=React.useRef(0),fitted=React.useRef(false);
 const[ready,setReady]=React.useState(false),[route,setRoute]=React.useState(null),[lead,setLead]=React.useState(null),[follow,setFollow]=React.useState(false);
 const pickup=okPoint({lat:t.pickupLat,lng:t.pickupLng})?{lat:t.pickupLat,lng:t.pickupLng}:null;
 const dropoff=okPoint({lat:t.dropoffLat,lng:t.dropoffLng})?{lat:t.dropoffLat,lng:t.dropoffLng}:null;
 const raw=live?String(live.status||""):"";
 const at=stage(raw,t.status);
 const polled=live&&live.driver&&okPoint(live.driver)?live.driver:null;
 // guard-pin trip_page_live_stream: the driver's own fixes from /admin/drivers/live (every ~5 s, as the Inicio) move the arrow; the 6 s poll is the fallback (dueño 2026-11-17: "dónde está, por dónde va y cuánto le falta, en tiempo real y fluido")
 const[fix,setFix]=React.useState(null);
 const driverId=polled&&polled.id!=null?Number(polled.id):Number(String(t.driverId||"").replace(/^sql_/,""))||null;
 const tracking=at>=1&&at<=4&&!!driverId;
 React.useEffect(()=>{if(!tracking||typeof EventSource==="undefined")return;let es=null,retry=null,off=false;
  const connect=()=>{if(off||document.visibilityState!=="visible")return;es?.close();es=new EventSource("/admin/drivers/live");
   es.addEventListener("driver_location",ev=>{let d;try{d=JSON.parse(ev.data)}catch{return}
    if(!d||Number(d.id)!==driverId)return;const lat=Number(d.lat),lng=Number(d.lng);if(!okPoint({lat,lng}))return;
    const sp=d.speed!=null&&isFinite(Number(d.speed))?Number(d.speed):null;
    setFix({lat,lng,at:Date.now(),mph:sp!=null&&sp>0.4?Math.round(sp*2.23694):null,heading:sp!=null&&sp>1.5&&d.heading!=null&&isFinite(Number(d.heading))?Number(d.heading):null})});
   es.onerror=()=>{es?.close();es=null;if(!off){clearTimeout(retry);retry=setTimeout(connect,3000)}}};
  const vis=()=>{if(document.visibilityState==="visible"){if(!es)connect()}else{es?.close();es=null}};
  connect();document.addEventListener("visibilitychange",vis);
  return()=>{off=true;clearTimeout(retry);es?.close();document.removeEventListener("visibilitychange",vis)}},[tracking,driverId]);
 const fresh=fix&&Date.now()-fix.at<20000;
 const drv=fresh&&polled?{...polled,lat:fix.lat,lng:fix.lng,seen_at:new Date(fix.at).toISOString()}:fresh&&tracking?{id:driverId,first_name:"",lat:fix.lat,lng:fix.lng,seen_at:new Date(fix.at).toISOString()}:polled;
 const lastFix=React.useRef(0),gap=React.useRef(5000),leadRoute=React.useRef(null),leadTrimAt=React.useRef(0);
 const stale=drv&&drv.seen_at?Date.now()-new Date(drv.seen_at).getTime()>STALE_MS:false;
 const target=at===4?dropoff:(at===1||at===2)?pickup:null;
 const cancelled=at===-1;
 // The line the driver's navigation shows (GET /live nav_route: his, fresh, this leg) - drawn instead of the panel's own route.
 const rawNav=live&&live.nav_route&&typeof live.nav_route==="object"?live.nav_route:null;
 const navKey=rawNav&&Array.isArray(rawNav.coords)?`${rawNav.leg}|${rawNav.at}|${rawNav.coords.length}`:"";
 const navLine=React.useMemo(()=>{if(!navKey)return null;const c=rawNav.coords.filter(q=>Array.isArray(q)&&q.length>=2&&isFinite(Number(q[0]))&&isFinite(Number(q[1]))).map(q=>[Number(q[0]),Number(q[1])]);return c.length>=2?{coords:c,eta_s:rawNav.eta_s,meters:rawNav.meters}:null},[navKey]);
 const navOff=React.useRef("");const[leadSrc,setLeadSrc]=React.useState(null);

 React.useEffect(()=>{const node=box.current;if(!node||!token)return;mapboxgl.accessToken=token;
  // Scrolling the page over the map must not zoom it out (owner 2026-11-16: the route "disappeared" while scrolling): Ctrl/⌘ + wheel zooms.
  const map=new mapboxgl.Map({container:node,style:navyStyle,center:pickup?[pickup.lng,pickup.lat]:[-86.8,33.45],zoom:11,maxPitch:0,dragRotate:false,pitchWithRotate:false,touchPitch:false,attributionControl:true,cooperativeGestures:true});
  mapRef.current=map;
  map.on("dragstart",()=>setFollow(false));
  map.on("load",()=>{if(mapRef.current!==map)return;map.resize();applyNavyGold(map);refineRoads(map);hideTraffic(map);
   const all=(map.getStyle()||{}).layers||[];let lastRoad=-1;all.forEach((l,i)=>{if(l.type==="line"&&/^(road|bridge|tunnel)/.test(l.id))lastRoad=i});const labels=all.find((l,i)=>i>lastRoad&&l.type==="symbol");const before=labels?labels.id:undefined;
   map.addSource("tp-route",{type:"geojson",lineMetrics:true,data:EMPTY});
   map.addLayer({id:"tp-route-line",type:"line",source:"tp-route",layout:{"line-cap":"round","line-join":"round"},paint:{"line-width":5.5,"line-opacity":1,"line-gradient":["interpolate",["linear"],["line-progress"],0,GOLD,1,"#FFFFFF"]}},before);
   // The trip still ahead while he drives to the pickup: a white dotted line (the drawing's "Viaje").
   map.addLayer({id:"tp-route-dash",type:"line",source:"tp-route",layout:{"line-cap":"round","line-join":"round"},paint:{"line-width":2.6,"line-color":"#FFFFFF","line-dasharray":[0.1,2.4],"line-opacity":0}},before);
   map.addSource("tp-lead",{type:"geojson",data:EMPTY});
   map.addLayer({id:"tp-lead-line",type:"line",source:"tp-lead",layout:{"line-cap":"round","line-join":"round"},paint:{"line-width":5.5,"line-color":GOLD}},before);
   setReady(true)});
  const ro=typeof ResizeObserver==="undefined"?null:new ResizeObserver(()=>map.resize());ro?.observe(node);
  return()=>{ro?.disconnect();cancelAnimationFrame(anim.current);/* guard-pin trip_page_marker_cleanup: mk.current also keeps _framedCar (a flag): only markers get remove() — true.remove() threw and the whole page fell back to the old one (#833, 2026-11-17) */Object.values(mk.current).forEach(m=>{if(m&&typeof m.remove==="function")m.remove()});mk.current={};mapRef.current=null;setReady(false);map.remove()}},[token]);

 // Pickup → destination, by the streets.
 const pKey=pickup?`${pickup.lat},${pickup.lng}`:"",dKey=dropoff?`${dropoff.lat},${dropoff.lng}`:"";
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;
  const put=(name,kind,p)=>{if(!p){mk.current[name]?.remove();mk.current[name]=null;return}if(!mk.current[name])mk.current[name]=new mapboxgl.Marker({element:ringEl(kind),anchor:"center"}).setLngLat([p.lng,p.lat]).addTo(map);else mk.current[name].setLngLat([p.lng,p.lat])};
  put("pick","pick",pickup);put("drop","drop",dropoff);
  if(!pickup||!dropoff){setRoute(null);return}
  const ctrl=new AbortController();
  fetchStreetRoute(pickup,dropoff,token,ctrl.signal).then(r=>{setRoute(r);onRoute&&onRoute(r.meters>0?{miles:r.meters/1609.34,minutes:Math.max(1,Math.round(r.seconds/60))}:null)}).catch(()=>{});
  return()=>ctrl.abort()},[ready,pKey,dKey]);
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;const src=map.getSource("tp-route");if(!src)return;
  src.setData(route?{type:"Feature",properties:{},geometry:{type:"LineString",coordinates:route.coords}}:EMPTY);
  const toPick=!cancelled&&!!(target&&drv)&&(at===1||at===2);
  map.setPaintProperty("tp-route-line","line-opacity",cancelled?0.3:toPick?0:target&&drv?0.35:1);
  if(map.getLayer("tp-route-dash"))map.setPaintProperty("tp-route-dash","line-opacity",toPick?0.85:0);
  // The driver's line in his state's colour: blue to the pickup, green with the rider on board (the Mapa's colours).
  if(map.getLayer("tp-lead-line"))map.setPaintProperty("tp-lead-line","line-color",at===4?GREEN:BLUE)},[ready,route,cancelled,!!(target&&drv),at]);

 // The driver's arrow glides to each new reading and turns to where it went.
 const dKey2=drv?`${drv.lat},${drv.lng}`:"";
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;
  if(!drv){mk.current.car?.remove();mk.current.car=null;carPos.current=null;return}
  const to={lat:drv.lat,lng:drv.lng};
  if(!mk.current.car){mk.current.car=new mapboxgl.Marker({element:carEl(),anchor:"center"}).setLngLat([to.lng,to.lat]).addTo(map);carPos.current=to;return}
  const from=carPos.current||to;
  const hd=fix&&fix.heading!=null&&Date.now()-fix.at<3000?fix.heading:null;
  if(hd!=null)carHeading.current=hd;else if(metersBetween(from,to)>8)carHeading.current=bearing(from,to);
  const svg=mk.current.car.getElement().querySelector("svg");if(svg)svg.style.transform=`rotate(${carHeading.current}deg)`;
  // Glide over the time fixes take to arrive (~5 s): it reaches this one as the next lands - always moving, never jump-and-stop. A jump over 3 km is a teleport.
  const nowMs=performance.now();if(lastFix.current){const g=nowMs-lastFix.current;if(g>300&&g<20000)gap.current=gap.current*0.6+g*0.4}lastFix.current=nowMs;
  cancelAnimationFrame(anim.current);const t0=nowMs,dur=metersBetween(from,to)>3000?0:Math.min(8000,Math.max(900,gap.current*1.05));
  const step=now=>{const k=dur?Math.min(1,(now-t0)/dur):1;const p={lat:from.lat+(to.lat-from.lat)*k,lng:from.lng+(to.lng-from.lng)*k};carPos.current=p;mk.current.car?.setLngLat([p.lng,p.lat]);
   if(now-leadTrimAt.current>120){leadTrimAt.current=now;trimLead(p,false)}
   if(k<1)anim.current=requestAnimationFrame(step)};
  anim.current=requestAnimationFrame(step);
  if(follow)map.easeTo({center:[to.lng,to.lat],duration:1000})},[ready,dKey2]);
 React.useEffect(()=>{const c=mk.current.car;if(c){const e=c.getElement();e.classList.toggle("stale",!!stale);e.classList.toggle("on-pickup",at>=1&&at<=3);e.classList.toggle("on-trip",at===4)}},[stale,dKey2,ready,at]);

 // Driver -> where they are going now (pickup, or the destination once on board),
 // drawn from where the car is right now: it shortens as he drives, and the
 // minutes / miles left count down with it (the route's own pace).
 const trimLead=React.useCallback((p,report)=>{const r=leadRoute.current,map=mapRef.current;if(!r||!map||!p)return null;const c=r.coords;let best=-1,bd=Infinity,bt=0;
  for(let i=0;i<c.length-1;i++){const a={lng:c[i][0],lat:c[i][1]},b={lng:c[i+1][0],lat:c[i+1][1]};const kx=Math.cos(a.lat*Math.PI/180);const ax=(b.lng-a.lng)*kx,ay=b.lat-a.lat,px=(p.lng-a.lng)*kx,py=p.lat-a.lat;const L=ax*ax+ay*ay;let u=L?(px*ax+py*ay)/L:0;u=Math.max(0,Math.min(1,u));const q={lng:a.lng+(b.lng-a.lng)*u,lat:a.lat+(b.lat-a.lat)*u};const dd=metersBetween(p,q);if(dd<bd){bd=dd;best=i;bt=u}}
  if(best<0)return null;
  const done=r.cum[best]+(r.cum[best+1]-r.cum[best])*bt,left=Math.max(0,r.total-done);
  map.getSource("tp-lead")?.setData({type:"Feature",properties:{},geometry:{type:"LineString",coordinates:[[p.lng,p.lat],...c.slice(best+1)]}});
  if(report){const l={miles:left/1609.34,minutes:Math.max(1,Math.round(r.seconds*(r.total?left/r.total:1)/60))};setLead(l);onLead&&onLead(l)}
  return bd},[onLead]);
 const tKey=target?`${target.lat},${target.lng}`:"";
 React.useEffect(()=>{const map=mapRef.current;if(!map||!ready)return;const src=map.getSource("tp-lead");
  if(!drv||!target){src?.setData(EMPTY);leadRoute.current=null;setLead(null);setLeadSrc(null);onLead&&onLead(null);return}
  const here={lat:drv.lat,lng:drv.lng};
  /*! guard-pin trip_page_driver_nav_route: la ruta exacta que ve el conductor en su navegación (dueño 2026-12-14, "quiero ver la ruta exacta que está haciendo, cómo le aparece a él en el mapa de navegación"): la app la manda (POST /trips/{id}/nav-route) y /live la devuelve en nav_route; se dibuja en tp-lead, recortada desde el carro como siempre, y los minutos = eta_s × lo que falta. Sin ella, o a más de NAV_OFF_M de ella, la ruta sugerida del panel (fetchStreetRoute) como antes. */
  if(navLine&&navOff.current!==navKey){
   const cur=leadAt.current;
   if(cur.target!==tKey||cur.nav!==navKey||!leadRoute.current){const c=navLine.coords,cum=[0];for(let i=1;i<c.length;i++)cum.push(cum[i-1]+metersBetween({lng:c[i-1][0],lat:c[i-1][1]},{lng:c[i][0],lat:c[i][1]}));
    const total=cum[cum.length-1]||0,eta=Number(navLine.eta_s);
    leadRoute.current={coords:c,cum,total,seconds:navLine.eta_s!=null&&isFinite(eta)&&eta>0?eta:total/NAV_EST_MPS};leadAt.current={t:Date.now(),p:here,target:tKey,nav:navKey};setLeadSrc("driver")}
   const off=trimLead(carPos.current||here,true);
   if(off==null||off<=NAV_OFF_M)return;
   // He left the line his navigation drew (navigation closed, a reroute not in yet): the panel's suggestion until a new one comes.
   navOff.current=navKey;leadRoute.current=null;setLeadSrc(null);leadAt.current={t:0,p:null,target:"",nav:""}}
  const last=leadAt.current,own=last.target===tKey&&!last.nav&&!!leadRoute.current;
  // Between asks the route stays and only shortens; 60 m off it, ask again.
  const off=own?trimLead(here,true):null;
  const due=!own||!last.p||(off!=null&&off>60)||(Date.now()-last.t>LEAD_REFRESH_MS&&metersBetween(last.p,here)>LEAD_MOVE_M);
  if(!due)return;
  leadAt.current={t:Date.now(),p:here,target:tKey,nav:""};
  // Never a straight line (owner 2026-11-17): no route = no line until one comes.
  fetchStreetRoute(here,target,token).then(r=>{if(leadAt.current.target!==tKey||leadAt.current.nav)return;const cum=[0];for(let i=1;i<r.coords.length;i++)cum.push(cum[i-1]+metersBetween({lng:r.coords[i-1][0],lat:r.coords[i-1][1]},{lng:r.coords[i][0],lat:r.coords[i][1]}));
   leadRoute.current={coords:r.coords,cum,total:cum[cum.length-1]||r.meters||0,seconds:r.seconds};setLeadSrc("panel");trimLead(carPos.current||here,true)}).catch(()=>{if(!leadAt.current.nav)leadAt.current={t:0,p:null,target:"",nav:""}});
 },[ready,dKey2,tKey,navKey]);

 const frameAll=React.useCallback((animate)=>{const map=mapRef.current;if(!map)return;const pts=[];if(route)route.coords.forEach(c=>pts.push(c));else{if(pickup)pts.push([pickup.lng,pickup.lat]);if(dropoff)pts.push([dropoff.lng,dropoff.lat])}if(drv)pts.push([drv.lng,drv.lat]);if(!pts.length)return;
  const b=new mapboxgl.LngLatBounds(pts[0],pts[0]);pts.forEach(p=>b.extend(p));map.fitBounds(b,{padding:{top:90,bottom:60,left:50,right:60},maxZoom:15.5,duration:animate?900:0})},[route,dKey2,pKey,dKey]);
 React.useEffect(()=>{if(!ready||fitted.current)return;if(route||(!pickup||!dropoff)){fitted.current=true;frameAll(false)}},[ready,route]);
 React.useEffect(()=>{if(ready&&drv&&fitted.current&&!follow&&!mk.current._framedCar){mk.current._framedCar=true;frameAll(true)}},[ready,dKey2]);

 const who=firstName(drv&&drv.first_name)||firstName(t.driverName)||"El conductor";
 const zone=page&&page.zone;
 const vipWait=!!(page&&page.money&&page.money.vip_pending)&&!cancelled;
 const spd=fix&&fix.mph!=null&&Date.now()-fix.at<15000?fix.mph:(polled&&polled.speed_mph!=null?polled.speed_mph:null);
 const sigMs=fresh?Date.now()-fix.at:(polled&&polled.fix_age_s!=null?polled.fix_age_s*1000:(drv&&drv.seen_at?Date.now()-new Date(drv.seen_at).getTime():null));
 const sig=sigMs!=null&&sigMs>=0?`señal ${ago(sigMs)}`:null;
 const mi=x=>`${x.toFixed(1)} mi`;
 const trip=route&&route.meters>0?`${mi(route.meters/1609.34)} · ${Math.max(1,Math.round(route.seconds/60))} min`:null;
 let title,sub=[],dot="#8b8b96";
 if(cancelled){title="Viaje cancelado";dot="#FF453A";sub=[t.cancelReason?`Motivo: ${t.cancelReason}`:null]}
 else if(at===5){title="Viaje terminado";dot=GREEN;const tm=page&&page.events?(page.events.find(e=>e.key==="completed")||{}).at:null;sub=[trip||(t.distance>0?`${(t.distance*0.621371).toFixed(1)} mi`:null),tm?`llegó a las ${clock(tm,zone)}`:null]}
 else if(at===4){title="En viaje al destino";dot=GREEN;sub=[lead?`Llega en ${lead.minutes} min`:null,lead?mi(lead.miles):null,spd?`${spd} mph`:null,sig]}
 else if(at===3){title=`${who} llegó a la recogida`;dot=BLUE;sub=["Esperando al pasajero",sig]}
 else if(at===2||(at===1&&(!isReservation(t)||lead))){title=drv?"En camino a la recogida":"Esperando la ubicación del conductor";dot=BLUE;sub=[lead?`Llega en ${lead.minutes} min`:null,lead?mi(lead.miles):null,spd?`${spd} mph`:null,sig]}
 else if(vipWait){title="Buscando conductor · en pausa";dot="#E8C547";sub=[trip,"se ofrece al aprobar"]}
 else if(isReservation(t)){title="Reserva";dot="#E8C547";sub=[t.scheduledAtDate?`recogida ${dayClock(t.scheduledAtDate,zone)}`:null,t.driverName?`Conductor: ${t.driverName}`:"Sin conductor todavía"]}
 else{title="Buscando conductor";dot="#E8C547";sub=[trip]}
 if(drv&&stale&&at>=1&&at<=4)sub=[`Última ubicación ${when(drv.seen_at)||""}`];
 sub=sub.filter(Boolean);
 const legend=cancelled?[]:at>=1&&at<=4&&drv&&leadSrc?[[at===4?GREEN:BLUE,leadSrc==="driver"?"Ruta del conductor":"Ruta sugerida",leadSrc==="driver"?" · su navegación":""],at<=2?["dash","Viaje",""]:null].filter(Boolean):
  [["grad",at===5?"Recorrido del viaje":vipWait?"Ruta sugerida · aún no se ofrece":"Ruta del viaje",""]];
 const swatch=c=>c==="grad"?"linear-gradient(90deg,#E8C547,#fff)":c==="dash"?"repeating-linear-gradient(90deg,#fff 0 2px,transparent 2px 6px)":c;

 // Labels on the map: pickup / destination (place, airline or port, time) and the driver.
 const pLab=page?endLabel(page,"pickup"):null,dLab=page?endLabel(page,"dropoff"):null;
 const evAt=k=>page&&page.events?((page.events.find(e=>e.key===k)||{}).at||null):null;
 const labKey=[pLab&&pLab.short,dLab&&dLab.short,evAt("started"),evAt("completed"),zone,who,lead&&lead.minutes,at,!!drv].join("|");
 // Each label goes toward the middle of the map (never cut by its edge): asked again after every move.
 const[mv,setMv]=React.useState(0);
 React.useEffect(()=>{const m=mapRef.current;if(!m||!ready)return;const f=()=>setMv(x=>x+1);m.on("moveend",f);return()=>{try{m.off("moveend",f)}catch{}}},[ready]);
 React.useEffect(()=>{if(!ready||!page)return;
  const sideOf=pt=>{const m=mapRef.current;if(!m||!pt)return"r";try{return m.project([pt.lng,pt.lat]).x>m.getContainer().clientWidth/2?"l":"r"}catch{return"r"}};
  const put=(mk_,cls,parts)=>{if(!mk_)return;const root=mk_.getElement();let lab=root.querySelector(".tq-mlab");if(!parts){if(lab)lab.remove();return}
   if(!lab){lab=document.createElement("span");root.appendChild(lab)}lab.className=`tq-mlab ${cls}`;
   lab.replaceChildren(...parts.filter(Boolean).map(([txt,k])=>{if(k==="img"){const i=document.createElement("img");i.src=txt;i.alt="";i.referrerPolicy="no-referrer";return i}if(k==="av"){const s=document.createElement("span");s.className="av";const i=document.createElement("img");i.src=txt;i.alt="";i.referrerPolicy="no-referrer";i.onerror=()=>s.remove();s.appendChild(i);return s}const s=document.createElement(k==="em"?"em":"span");if(k==="k")s.className="k";s.textContent=txt;return s}))};
  const st_=evAt("started"),cp=evAt("completed");
  put(mk.current.pick,`g ${sideOf(pickup)}`,pLab?[["Recogida","k"],[pLab.short,""],st_?[clock(st_,zone)||"","em"]:null]:null);
  put(mk.current.drop,sideOf(dropoff),dLab?[dLab.logo?[dLab.logo,"img"]:null,[dLab.short,""],cp?[clock(cp,zone)||"","em"]:null]:null);
  const d=page.driver;
  put(mk.current.car,at===4?"u gr":"u bl",drv&&at>=1&&at<=4?[d&&d.photo_url?[d.photo_url,"av"]:null,[shortName(d&&d.name)||who,""],lead&&(at===2||at===4)?[`· ${lead.minutes} min`,"em"]:null]:null);
 },[ready,labKey,dKey2,pKey,dKey,mv]);

 return el("section",{className:"tq-map","aria-label":"Mapa del viaje"},
  el("div",{ref:box,className:"tp-canvas"}),
  el("div",{className:"tq-mtl tq-glass"},el("div",{className:"t"},el("span",{className:"tq-dot",style:{background:dot,boxShadow:`0 0 0 3px ${dot}33`}}),title),
   sub.length?el("div",{className:"s"},...sub.map((x,i)=>i===0?el("b",{key:i},x):el("span",{key:i},` · ${x}`))):null),
  token?el("div",{className:"tq-zoom tq-glass"},el("button",{type:"button","aria-label":"Acercar",onClick:()=>mapRef.current&&mapRef.current.zoomIn()},el(Ico,{n:"plus"})),el("button",{type:"button","aria-label":"Alejar",onClick:()=>mapRef.current&&mapRef.current.zoomOut()},el(Ico,{n:"minus"}))):null,
  legend.length?el("div",{className:"tq-legend tq-glass"},legend.map(([c,a,b],i)=>el("span",{key:i},el("i",{style:{background:swatch(c)}}),a+b))):null,
  token?el("div",{className:"tq-mbr"},
   drv&&at>=1&&at<=4?el("button",{type:"button",className:follow?"tq-btn on":"tq-btn",onClick:()=>{setFollow(true);const m=mapRef.current;if(m&&drv)m.easeTo({center:[drv.lng,drv.lat],zoom:Math.max(m.getZoom(),15),duration:800})}},el(Ico,{n:"follow"}),"Seguir"):null,
   el("button",{type:"button",className:"tq-btn",onClick:()=>{setFollow(false);frameAll(true)}},el(Ico,{n:"expand"}),"Ruta completa")):null,
  !token?el("div",{className:"tp-hint"},el("span",null,"Mapa no disponible")):null);
}

export{useLive,LiveTripMap};
