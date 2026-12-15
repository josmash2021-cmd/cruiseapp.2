/*! guard-pin panel_drivers_map: Mapa de conductores por estado (dueño 2026-11-30, dibujo https://claude.ai/artifact/RerccJxhSrUgWU8Bmdvwws, "quiero ver un mapa para ver dónde están los conductores de cada estado… me deja ver dónde está cada uno") - chunk escrito a mano, sin fuente React (CLAUDE.md #30). Lo abre la pestaña «Mapa» de Conductores (drivers-list-Cruise2026.js). Datos: GET /admin/people/drivers/map cada 60 s con la pestaña a la vista. Lejos = un círculo por estado, más cerca = por ciudad, de cerca = un punto por conductor (lleno = su última ubicación GPS, con borde = la ciudad donde se registró). */
import{r as React,j as J}from"./vendor-react-DprhJQz-.js";
import{m as mapboxgl}from"./vendor-mapbox-ComAnvan.js";
import{N as navyStyle,a as applyNavyGold,r as refineRoads,h as hideTraffic}from"./mapNavyGold-CiIxy5Vj.js";
import{m as getMapboxToken}from"./mapboxToken-DDoCRQix.js";
import{W as apiGet}from"./index-CuQT_62K.js";

function el(type,props,...kids){
 const p=Object.assign({},props||{});const key=p.key;delete p.key;
 const c=kids.filter(k=>k!==undefined);
 if(c.length===1)p.children=c[0];else if(c.length>1)p.children=c;
 return c.length>1?J.jsxs(type,p,key):J.jsx(type,p,key);
}

const GOLD="#E8C547";
const STAGES=[["aprobados","Aprobados","#E8C547"],["lista_espera","Lista de espera","#5B8DEF"],["en_revision","Esperan revisión","#F0645A"],["faltan_docs","Faltan documentos","#8A8A96"]];
const STAGE_COLOR=Object.fromEntries(STAGES.map(([k,,c])=>[k,c]));
const STAGE_NAME=Object.fromEntries(STAGES.map(([k,n])=>[k,n]));
const US_STATES={AL:"Alabama",AK:"Alaska",AZ:"Arizona",AR:"Arkansas",CA:"California",CO:"Colorado",CT:"Connecticut",DE:"Delaware",DC:"Washington D. C.",FL:"Florida",GA:"Georgia",HI:"Hawái",ID:"Idaho",IL:"Illinois",IN:"Indiana",IA:"Iowa",KS:"Kansas",KY:"Kentucky",LA:"Luisiana",ME:"Maine",MD:"Maryland",MA:"Massachusetts",MI:"Míchigan",MN:"Minnesota",MS:"Misisipi",MO:"Misuri",MT:"Montana",NE:"Nebraska",NV:"Nevada",NH:"Nuevo Hampshire",NJ:"Nueva Jersey",NM:"Nuevo México",NY:"Nueva York",NC:"Carolina del Norte",ND:"Dakota del Norte",OH:"Ohio",OK:"Oklahoma",OR:"Oregón",PA:"Pensilvania",PR:"Puerto Rico",RI:"Rhode Island",SC:"Carolina del Sur",SD:"Dakota del Sur",TN:"Tennessee",TX:"Texas",UT:"Utah",VT:"Vermont",VA:"Virginia",WA:"Washington",WV:"Virginia Occidental",WI:"Wisconsin",WY:"Wyoming"};
const stName=c=>US_STATES[c]||c||"Sin estado";
const US_VIEW={center:[-96.5,38.2],zoom:3.25};
// Zoom at which the circles split: states → cities → one dot per driver.
const Z_CITY=5.6,Z_DOTS=9.6;
const EMPTY={type:"FeatureCollection",features:[]};

let cssDone=false;
function ensureCss(){if(cssDone||typeof document==="undefined")return;cssDone=true;const s=document.createElement("style");s.id="dm-css";s.textContent=`
.dm{display:flex;flex-direction:column;gap:16px;min-width:0}
.dm-chips{display:flex;flex-wrap:wrap;gap:8px;align-items:center}
.dm-chip{height:36px;padding:0 14px;border-radius:999px;border:1px solid rgba(255,255,255,.12);background:transparent;color:rgba(244,244,245,.8);font-family:inherit;font-size:13px;font-weight:600;cursor:pointer;display:inline-flex;align-items:center;gap:8px;white-space:nowrap}
.dm-chip.on{background:#262630;border-color:#262630;color:#fff}
.dm-chip b{font-weight:800}
.dm-dot{width:9px;height:9px;border-radius:50%;flex:none;display:inline-block}
.dm-row{display:flex;flex-wrap:wrap;gap:20px;align-items:flex-start}
.dm-mapbox{flex:999 1 600px;min-width:0;background:#1C1C24;border:1px solid rgba(255,255,255,.06);border-radius:18px;padding:14px;display:flex;flex-direction:column;gap:10px}
.dm-map{position:relative;height:clamp(380px,62vh,680px);border-radius:12px;overflow:hidden;background:#14141A}
.dm-map .mapboxgl-map{position:absolute;inset:0}
.dm-legend{position:absolute;left:12px;bottom:12px;z-index:2;display:flex;flex-wrap:wrap;gap:6px 12px;align-items:center;max-width:calc(100% - 24px);padding:8px 12px;border-radius:10px;background:rgba(16,16,21,.86);font-size:12px;color:rgba(244,244,245,.78);pointer-events:none}
.dm-legend span{display:inline-flex;align-items:center;gap:6px}
.dm-ring{width:9px;height:9px;border-radius:50%;border:2px solid #E8C547;box-sizing:border-box;display:inline-block}
.dm-zoomhint{position:absolute;right:12px;top:12px;z-index:2;padding:6px 10px;border-radius:9px;background:rgba(16,16,21,.86);font-size:12px;color:rgba(244,244,245,.75);pointer-events:none}
.dm-bub{width:var(--d);height:var(--d);border-radius:50%;background:${GOLD};color:#14141A;display:flex;align-items:center;justify-content:center;font:800 var(--f) Inter,system-ui,sans-serif;cursor:pointer;box-shadow:0 4px 14px rgba(0,0,0,.45);border:0;padding:0}
.dm-bub.big{box-shadow:0 0 0 6px rgba(232,197,71,.22),0 6px 18px rgba(0,0,0,.45)}
.dm-bub:focus-visible{outline:3px solid #fff;outline-offset:2px}
.dm-bubw{display:flex;flex-direction:column;align-items:center;gap:3px}
.dm-bubl{font:600 12px Inter,system-ui,sans-serif;color:#F4F4F5;text-shadow:0 1px 3px #000,0 0 8px rgba(0,0,0,.8);white-space:nowrap;pointer-events:none}
.dm-hint{margin:0;font-size:13px;color:rgba(244,244,245,.6)}
.dm-side{flex:1 1 360px;min-width:0;background:#1C1C24;border:1px solid rgba(255,255,255,.06);border-radius:18px;padding:18px 20px;display:flex;flex-direction:column;gap:14px}
.dm-side h2{margin:0;font-size:17px;font-weight:700}
.dm-side h3{margin:4px 0 0;font-size:12px;font-weight:700;letter-spacing:.08em;text-transform:uppercase;color:rgba(244,244,245,.6)}
.dm-mut{color:rgba(244,244,245,.6)}
.dm-head{display:flex;justify-content:space-between;align-items:baseline;gap:12px}
.dm-keys{display:flex;flex-wrap:wrap;gap:6px 14px;font-size:12px;color:rgba(244,244,245,.72)}
.dm-keys span{display:inline-flex;align-items:center;gap:6px}
.dm-sq{width:9px;height:9px;border-radius:2px;display:inline-block}
.dm-item{display:flex;flex-direction:column;gap:7px;padding:9px 12px;margin:0 -12px;border-radius:12px;border:0;background:transparent;color:#F4F4F5;text-align:left;font-family:inherit;cursor:pointer;width:calc(100% + 24px)}
.dm-item:hover,.dm-item:focus-visible{background:rgba(232,197,71,.07);outline:0}
.dm-item .t{display:flex;justify-content:space-between;gap:10px;font-size:14px}
.dm-item .t b{font-weight:700}
.dm-bar{display:flex;height:8px;border-radius:4px;overflow:hidden;background:transparent}
.dm-back{align-self:flex-start;height:34px;padding:0 12px;border-radius:999px;border:1px solid rgba(255,255,255,.12);background:transparent;color:#F4F4F5;font-family:inherit;font-size:13px;font-weight:600;cursor:pointer}
.dm-grid{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:10px}
.dm-box{background:#14141A;border-radius:12px;padding:12px;display:flex;flex-direction:column;gap:4px}
.dm-box span{font-size:12px;color:rgba(244,244,245,.65);display:flex;align-items:center;gap:6px}
.dm-box b{font-size:22px;font-weight:800}
.dm-card{background:#14141A;border-radius:14px;padding:14px;display:flex;flex-direction:column;gap:10px}
.dm-who{display:flex;gap:12px;align-items:center;min-width:0}
.dm-av{width:46px;height:46px;border-radius:50%;flex:none;background:#262630 center/cover no-repeat;display:flex;align-items:center;justify-content:center;font-weight:800;color:#F4F4F5}
.dm-pill{display:inline-flex;align-items:center;gap:6px;height:24px;padding:0 9px;border-radius:999px;font-size:12px;font-weight:700;background:#262630}
.dm-btns{display:flex;flex-wrap:wrap;gap:8px}
.dm-btn{height:38px;padding:0 15px;border-radius:999px;border:1px solid rgba(255,255,255,.14);background:#1E1E26;color:#F4F4F5;font-family:inherit;font-size:13px;font-weight:600;cursor:pointer}
.dm-btn.gold{background:${GOLD};border-color:${GOLD};color:#14141A}
.dm-list{display:flex;flex-direction:column;gap:2px;max-height:300px;overflow:auto;margin:0 -12px;padding:0 12px}
.dm-person{display:flex;align-items:center;gap:10px;padding:7px 8px;margin:0 -8px;border-radius:10px;border:0;background:transparent;color:#F4F4F5;font-family:inherit;font-size:13px;text-align:left;cursor:pointer}
.dm-person:hover,.dm-person:focus-visible{background:rgba(255,255,255,.05);outline:0}
.dm-err{padding:12px 14px;border-radius:12px;background:rgba(240,100,90,.1);color:#FFB4AC;font-size:13px}
@media (max-width:640px){.dm-map{height:56vh}.dm-side{padding:16px}.dm-chip{height:40px}}
`;document.head.appendChild(s)}

const ago=iso=>{if(!iso)return null;const t=Date.parse(iso);if(!isFinite(t))return null;const m=Math.max(0,Math.round((Date.now()-t)/6e4));if(m<2)return"ahora mismo";if(m<60)return`hace ${m} min`;const h=Math.round(m/60);if(h<48)return`hace ${h} h`;const d=Math.round(h/24);return d<60?`hace ${d} días`:`hace ${Math.round(d/30)} meses`};
const initials=n=>String(n||"?").split(/\s+/).filter(Boolean).slice(0,2).map(x=>x[0].toUpperCase()).join("")||"?";
const count=(list,stage)=>stage?list.filter(d=>d.stage===stage).length:list.length;

// Same spot (a whole city registered at its center): a golden-angle spiral
// of ~300 m steps, so every driver is still his own dot.
function spread(drivers){
 const byKey=new Map();
 return drivers.map(d=>{const p=d.point;if(p.kind==="gps")return{d,lng:p.lng,lat:p.lat};
  const k=`${p.lat.toFixed(4)},${p.lng.toFixed(4)}`;const i=byKey.get(k)||0;byKey.set(k,i+1);
  if(i===0)return{d,lng:p.lng,lat:p.lat};
  const r=0.0027*Math.sqrt(i),a=i*2.39996;
  return{d,lat:p.lat+r*Math.sin(a),lng:p.lng+r*Math.cos(a)/Math.cos(p.lat*Math.PI/180)}});
}
function groups(list,keyOf){const m=new Map();for(const x of list){const k=keyOf(x.d);if(!k)continue;let g=m.get(k);if(!g){g={key:k,items:[]};m.set(k,g)}g.items.push(x)}
 for(const g of m.values()){let la=0,ln=0;for(const x of g.items){la+=x.lat;ln+=x.lng}g.lat=la/g.items.length;g.lng=ln/g.items.length}
 return[...m.values()].sort((a,b)=>b.items.length-a.items.length)}
function boundsOf(items){const b=new mapboxgl.LngLatBounds();for(const x of items)b.extend([x.lng,x.lat]);return b}

function StageBar({items,width}){
 const n=items.length||1;const by=STAGES.map(([k,,c])=>[c,items.filter(x=>(x.d||x).stage===k).length]);
 return el("span",{className:"dm-bar","aria-hidden":"true",style:{width:`${Math.max(4,width)}%`}},by.filter(([,v])=>v>0).map(([c,v],i)=>el("span",{key:i,style:{width:`${v/n*100}%`,background:c}})));
}

// ── Map ────────────────────────────────────────────────────────────────────
const DotsMap=React.memo(function DotsMap({points,focus,picked,onState,onPick,onZoom}){
 const token=getMapboxToken();
 const box=React.useRef(null),mapRef=React.useRef(null),markers=React.useRef([]),framed=React.useRef(false);
 const h=React.useRef({onState,onPick,onZoom});h.current={onState,onPick,onZoom};
 const[ready,setReady]=React.useState(false),[zoom,setZoom]=React.useState(US_VIEW.zoom);

 React.useEffect(()=>{const node=box.current;if(!node||!token)return;mapboxgl.accessToken=token;
  const map=new mapboxgl.Map({container:node,style:navyStyle,center:US_VIEW.center,zoom:US_VIEW.zoom,maxPitch:0,dragRotate:false,pitchWithRotate:false,touchPitch:false,cooperativeGestures:true,attributionControl:true,logoPosition:"bottom-right"});
  mapRef.current=map;
  map.addControl(new mapboxgl.NavigationControl({showCompass:false}),"top-left");
  map.on("load",()=>{if(mapRef.current!==map)return;map.resize();applyNavyGold(map);refineRoads(map);hideTraffic(map);
   map.addSource("dm-dots",{type:"geojson",data:EMPTY});
   map.addLayer({id:"dm-dots",type:"circle",source:"dm-dots",minzoom:Z_DOTS,paint:{
    "circle-radius":["interpolate",["linear"],["zoom"],Z_DOTS,["case",["boolean",["get","sel"],false],9,5],14,["case",["boolean",["get","sel"],false],13,8]],
    "circle-color":["to-color",["get","c"]],"circle-opacity":["case",["boolean",["get","gps"],false],1,0.18],
    "circle-stroke-color":["case",["boolean",["get","sel"],false],"#FFFFFF",["boolean",["get","on"],false],"#FFFFFF",["to-color",["get","c"]]],"circle-stroke-width":["case",["boolean",["get","sel"],false],4,["boolean",["get","on"],false],2.5,2]}});
   map.on("click","dm-dots",e=>{const f=e.features&&e.features[0];if(f)h.current.onPick(Number(f.properties.id))});
   map.on("mouseenter","dm-dots",()=>{map.getCanvas().style.cursor="pointer"});
   map.on("mouseleave","dm-dots",()=>{map.getCanvas().style.cursor=""});
   setReady(true)});
  map.on("error",e=>{const m=e&&e.error&&e.error.message;if(m)console.warn("[DriversMap]",m)});
  map.on("zoomend",()=>{const z=map.getZoom();setZoom(z);h.current.onZoom(z)});
  const ro=typeof ResizeObserver==="undefined"?null:new ResizeObserver(()=>map.resize());ro?.observe(node);
  return()=>{ro?.disconnect();markers.current.forEach(m=>m.remove());markers.current=[];mapRef.current=null;map.remove()}},[token]);

 // The dots (one per driver) — the layer only shows from Z_DOTS in.
 React.useEffect(()=>{const map=mapRef.current;if(!ready||!map)return;const src=map.getSource("dm-dots");if(!src)return;
  src.setData({type:"FeatureCollection",features:points.map(x=>({type:"Feature",geometry:{type:"Point",coordinates:[x.lng,x.lat]},properties:{id:x.d.id,c:STAGE_COLOR[x.d.stage]||"#8A8A96",gps:x.d.point.kind==="gps",on:!!x.d.online,sel:x.d.id===picked}}))})},[ready,points,picked]);

 // Bubbles: one per state far away, one per city closer.
 React.useEffect(()=>{const map=mapRef.current;if(!ready||!map)return;markers.current.forEach(m=>m.remove());markers.current=[];
  if(zoom>=Z_DOTS)return;
  const byCity=zoom>=Z_CITY;
  const gs=groups(points,byCity?d=>d.state&&`${d.state}|${d.city||""}`:d=>d.state);
  const max=Math.max(1,...gs.map(g=>g.items.length));
  for(const g of gs){const n=g.items.length;const dia=Math.round(26+46*Math.sqrt(n/max));
   const wrap=document.createElement("div");wrap.className="dm-bubw";
   const b=document.createElement("button");b.type="button";b.className="dm-bub"+(dia>60?" big":"");b.style.setProperty("--d",dia+"px");b.style.setProperty("--f",(dia>60?18:dia>40?14:12)+"px");b.textContent=String(n);
   const [st,city]=String(g.key).split("|");const label=byCity?(city||stName(st)):stName(st);
   b.setAttribute("aria-label",`${label}: ${n} ${n===1?"conductor":"conductores"}`);
   b.addEventListener("click",ev=>{ev.stopPropagation();h.current.onState(st);map.fitBounds(boundsOf(g.items),{padding:70,maxZoom:byCity?12.5:7.2,duration:700})});
   wrap.appendChild(b);
   if(dia>=38||byCity){const l=document.createElement("span");l.className="dm-bubl";l.textContent=label;wrap.appendChild(l)}
   markers.current.push(new mapboxgl.Marker({element:wrap,anchor:"top",offset:[0,-dia/2]}).setLngLat([g.lng,g.lat]).addTo(map))}
 },[ready,points,zoom]);

 // Frame everyone once; a state or a driver picked in the side panel moves the map.
 React.useEffect(()=>{const map=mapRef.current;if(!ready||!map||framed.current||!points.length)return;framed.current=true;
  const lower48=points.filter(x=>x.lng>-130&&x.lng<-60&&x.lat>23&&x.lat<50);map.fitBounds(boundsOf(lower48.length?lower48:points),{padding:60,maxZoom:6,duration:0})},[ready,points]);
 React.useEffect(()=>{const map=mapRef.current;if(!ready||!map||!focus)return;
  if(focus.kind==="driver"){map.flyTo({center:[focus.lng,focus.lat],zoom:Math.max(map.getZoom(),13),duration:800});return}
  if(focus.items&&focus.items.length)map.fitBounds(boundsOf(focus.items),{padding:70,maxZoom:focus.kind==="city"?12.5:7.2,duration:700})},[ready,focus]);

 if(!token)return el("div",{className:"dm-err"},"Falta la llave de Mapbox del panel: el mapa no se puede dibujar.");
 return el("div",{className:"dm-map"},
  el("div",{ref:box,style:{position:"absolute",inset:0}}),
  el("div",{className:"dm-zoomhint"},zoom>=Z_DOTS?"Un punto = un conductor":zoom>=Z_CITY?"Por ciudad · acércate para ver a cada uno":"Por estado · toca uno o acércate"),
  el("div",{className:"dm-legend"},
   STAGES.map(([k,n,c])=>el("span",{key:k},el("span",{className:"dm-dot",style:{background:c}}),n)),
   zoom>=Z_DOTS?el("span",{key:"r"},el("span",{className:"dm-ring"}),"Con borde = la ciudad donde se registró (sin GPS)"):null));
});

// ── Side panel ─────────────────────────────────────────────────────────────
function Person({d,onClose,navigate}){
 const p=d.point;const where=p?(p.kind==="gps"?`Última ubicación ${ago(p.at)||"sin hora"}`:p.kind==="city"?"Nunca se conectó: está en la ciudad donde se registró":"Nunca se conectó: en el centro de su estado (no encontramos su ciudad)"):"Sin ubicación";
 return el("div",{className:"dm-card","aria-label":`Conductor ${d.name}`},
  el("div",{className:"dm-who"},
   el("span",{className:"dm-av",style:d.photo?{backgroundImage:`url("${String(d.photo).replace(/"/g,"%22")}")`}:undefined},d.photo?null:initials(d.name)),
   el("div",{style:{minWidth:0,display:"flex",flexDirection:"column",gap:4}},
    el("b",{style:{fontSize:15,overflow:"hidden",textOverflow:"ellipsis",whiteSpace:"nowrap"}},d.name),
    el("span",{style:{display:"flex",gap:6,flexWrap:"wrap"}},el("span",{className:"dm-pill"},el("span",{className:"dm-dot",style:{background:STAGE_COLOR[d.stage]}}),STAGE_NAME[d.stage]||d.stage),d.online?el("span",{className:"dm-pill",style:{color:"#7BE0A6"}},"En línea"):null))),
  el("div",{style:{display:"flex",flexDirection:"column",gap:3,fontSize:13}},
   el("span",null,[d.city,stName(d.state)].filter(Boolean).join(", ")),
   el("span",{className:"dm-mut"},where),
   d.car?el("span",{className:"dm-mut"},[d.car,d.tier].filter(Boolean).join(" · ")):el("span",{className:"dm-mut"},"Sin vehículo")),
  el("div",{className:"dm-btns"},
   el("button",{type:"button",className:"dm-btn gold",onClick:()=>navigate(`/personas/driver/sql_${d.id}`)},"Ver ficha"),
   el("button",{type:"button",className:"dm-btn",onClick:onClose},"Cerrar")));
}

function DriversMap({navigate}){
 ensureCss();
 const[data,setData]=React.useState(null),[err,setErr]=React.useState(null);
 const[stage,setStage]=React.useState(""),[st,setSt]=React.useState(null),[picked,setPicked]=React.useState(null),[focus,setFocus]=React.useState(null);
 const[nonce,setNonce]=React.useState(0);
 React.useEffect(()=>{let off=false,t=0;
  const load=async()=>{clearTimeout(t);if(document.visibilityState!=="visible"){t=setTimeout(load,15e3);return}
   try{const d=await apiGet("/admin/people/drivers/map",{retry:{maxAttempts:2},timeoutMs:15e3});if(off)return;setData(d);setErr(null)}catch(e){if(!off)setErr(e instanceof Error?e.message:String(e))}
   if(!off)t=setTimeout(load,6e4)};
  load();const vis=()=>{if(document.visibilityState==="visible")load()};document.addEventListener("visibilitychange",vis);
  return()=>{off=true;clearTimeout(t);document.removeEventListener("visibilitychange",vis)}},[nonce]);

 const all=React.useMemo(()=>(data&&data.drivers||[]),[data]);
 const placed=React.useMemo(()=>spread(all.filter(d=>d.point)),[all]);
 const points=React.useMemo(()=>stage?placed.filter(x=>x.d.stage===stage):placed,[placed,stage]);
 const states=React.useMemo(()=>groups(points,d=>d.state),[points]);
 const stItems=st?points.filter(x=>x.d.state===st):[];
 const cities=React.useMemo(()=>st?groups(stItems,d=>d.city||"Sin ciudad"):[],[st,points]);// eslint-disable-line
 const pick=React.useMemo(()=>picked==null?null:all.find(d=>d.id===picked)||null,[picked,all]);
 const maxState=Math.max(1,...states.map(g=>g.items.length));
 const maxCity=Math.max(1,...cities.map(g=>g.items.length));
 const onState=React.useCallback(c=>{setSt(c);setPicked(null)},[]);
 const onPick=React.useCallback(id=>setPicked(id),[]);
 const onZoom=React.useCallback(()=>{},[]);
 const openState=g=>{setSt(g.key);setPicked(null);setFocus({kind:"state",items:g.items,k:Date.now()})};
 const openCity=g=>{setPicked(null);setFocus({kind:"city",items:g.items,k:Date.now()})};
 const openDriver=x=>{setPicked(x.d.id);setFocus({kind:"driver",lat:x.lat,lng:x.lng,k:Date.now()})};

 if(err&&!data)return el("div",{className:"dm-err"},`No se pudo cargar el mapa: ${err}. `,el("button",{type:"button",className:"dm-back",onClick:()=>setNonce(n=>n+1)},"Reintentar"));
 const noPlace=data?data.no_place||0:0;

 let side;
 if(pick){
  side=[el(Person,{key:"p",d:pick,navigate,onClose:()=>setPicked(null)}),
   st?el("button",{key:"b",type:"button",className:"dm-back",onClick:()=>setPicked(null)},`← ${stName(st)}`):null];
 }else if(st){
  const people=[...stItems].sort((a,b)=>(STAGES.findIndex(s=>s[0]===a.d.stage)-STAGES.findIndex(s=>s[0]===b.d.stage))||String(a.d.name).localeCompare(String(b.d.name)));
  side=[
   el("button",{key:"bk",type:"button",className:"dm-back",onClick:()=>{setSt(null);setFocus({kind:"all",items:points,k:Date.now()})}},"← Todos los estados"),
   el("div",{key:"h",className:"dm-head"},el("h2",{style:{fontSize:20,fontWeight:800}},stName(st)),el("span",{className:"dm-mut",style:{fontSize:14}},el("b",{style:{color:"#F4F4F5"}},String(stItems.length))," ",stItems.length===1?"conductor":"conductores")),
   el("div",{key:"g",className:"dm-grid"},STAGES.map(([k,n,c])=>el("div",{key:k,className:"dm-box"},el("span",null,el("span",{className:"dm-sq",style:{background:c}}),n),el("b",null,String(stItems.filter(x=>x.d.stage===k).length))))),
   el("h3",{key:"c"},"Ciudades"),
   ...cities.map(g=>el("button",{key:"c"+g.key,type:"button",className:"dm-item",onClick:()=>openCity(g)},
    el("span",{className:"t"},el("b",null,g.key),el("span",null,el("b",{style:{fontWeight:800}},String(g.items.length))," ",el("span",{className:"dm-mut"},`· ${g.items.filter(x=>x.d.stage==="aprobados").length} aprobados`))),
    el(StageBar,{items:g.items,width:g.items.length/maxCity*100}))),
   el("h3",{key:"pp"},"Conductores"),
   el("div",{key:"pl",className:"dm-list"},people.map(x=>el("button",{key:x.d.id,type:"button",className:"dm-person",onClick:()=>openDriver(x)},
    el("span",{className:"dm-dot",style:{background:STAGE_COLOR[x.d.stage]}}),
    el("span",{style:{flex:"1 1 auto",minWidth:0,overflow:"hidden",textOverflow:"ellipsis",whiteSpace:"nowrap"}},x.d.name),
    el("span",{className:"dm-mut",style:{whiteSpace:"nowrap"}},x.d.city||""))))];
 }else{
  side=[
   el("div",{key:"h",className:"dm-head"},el("h2",null,"Por estado"),el("span",{className:"dm-mut",style:{fontSize:12}},`${states.length} ${states.length===1?"estado":"estados"}`)),
   el("div",{key:"k",className:"dm-keys"},STAGES.map(([k,n,c])=>el("span",{key:k},el("span",{className:"dm-sq",style:{background:c}}),n))),
   ...states.map(g=>el("button",{key:g.key,type:"button",className:"dm-item",onClick:()=>openState(g)},
    el("span",{className:"t"},el("b",null,stName(g.key)),el("span",null,el("b",{style:{fontWeight:800}},String(g.items.length))," ",el("span",{className:"dm-mut"},`· ${g.items.filter(x=>x.d.stage==="aprobados").length} aprobados`))),
    el(StageBar,{items:g.items,width:g.items.length/maxState*100}))),
   !data?el("p",{key:"l",className:"dm-mut",style:{margin:0}},"Cargando…"):null,
   noPlace?el("p",{key:"n",className:"dm-mut",style:{margin:0,fontSize:12}},`${noPlace} ${noPlace===1?"conductor no sale":"conductores no salen"} en el mapa: no tienen ubicación ni estado.`):null];
 }

 return el("div",{className:"dm"},
  el("div",{className:"dm-chips",role:"group","aria-label":"Etapa"},
   el("button",{type:"button",className:"dm-chip"+(stage===""?" on":""),"aria-pressed":stage==="",onClick:()=>setStage("")},"Todos ",el("b",null,String(count(placed,"")))),
   STAGES.map(([k,n,c])=>el("button",{key:k,type:"button",className:"dm-chip"+(stage===k?" on":""),"aria-pressed":stage===k,onClick:()=>setStage(stage===k?"":k)},el("span",{className:"dm-dot",style:{background:c}}),n," ",el("b",null,String(placed.filter(x=>x.d.stage===k).length))))),
  el("div",{className:"dm-row"},
   el("section",{className:"dm-mapbox","aria-label":"Mapa de conductores"},
    el(DotsMap,{points,focus,picked,onState,onPick,onZoom}),
    el("p",{className:"dm-hint"},"Toca un estado para ver sus ciudades, una ciudad para ver a cada conductor, y un punto para ver quién es. Para hacer zoom con la rueda, mantén Ctrl (⌘ en Mac).")),
   el("aside",{className:"dm-side","aria-label":"Detalle"},...side)));
}

export{DriversMap};
