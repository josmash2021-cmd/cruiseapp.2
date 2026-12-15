/*! guard-pin panel_airline_picker: "Nuevo viaje" elige la aerolínea cuando la recogida o el destino es un aeropuerto (dueño 2026-11-16, dibujo https://claude.ai/artifact/12bW7EawfQaPz7JW247WPy) - chunk escrito a mano (CLAUDE.md #30); lo monta CreateTripScreen (index-B68rRA9U.js) debajo del mapa de la ruta. Logos de /static/airlines (los mismos del app); la terminal solo cuando está confirmada. El viaje se guarda con airport_end + airline (POST /admin/trips): solo cambian las palabras, nunca el precio. */
/*! guard-pin panel_cruise_port_picker: los puertos de cruceros como los aeropuertos (dueño 2026-12-14, dibujos https://claude.ai/artifact/BT1ZYQ9U9JZ5Bx5qE686jx y https://claude.ai/artifact/Qe7fUpYhWSFffaWy7ttQtQ) - si un extremo está en PortMiami o Port Everglades se elige la naviera (logos de /static/cruise_lines) y la terminal. En Nuevo viaje va en el mismo hueco que la aerolínea: airline="cruise:<naviera>:<terminal>"; en la página del viaje CruisePortEdit (POST /admin/trips/{id}/cruise-port). Solo palabras: nunca airport_code, el punto ni el precio. */
import{r as React,j as J}from"./vendor-react-DprhJQz-.js";
import{W as apiGet,L as apiPost}from"./index-CuQT_62K.js";

function el(type,props,...kids){
 const p=Object.assign({},props||{});const key=p.key;delete p.key;
 const c=kids.filter(k=>k!==undefined);
 if(c.length===1)p.children=c[0];else if(c.length>1)p.children=c;
 return c.length>1?J.jsxs(type,p,key):J.jsx(type,p,key);
}

const CSS=`
.ap-box{display:flex;flex-direction:column;gap:12px;border:1px solid rgba(232,197,71,.25);background:rgba(232,197,71,.04);border-radius:14px;padding:14px}
.ap-head{display:flex;flex-wrap:wrap;align-items:center;gap:8px;justify-content:space-between}
.ap-head b{font:700 14px Inter,system-ui,sans-serif;color:#fff}
.ap-head span{font:500 12.5px Inter,system-ui,sans-serif;color:rgba(255,255,255,.6)}
.ap-tag{height:24px;padding:0 9px;border-radius:999px;background:rgba(232,197,71,.14);color:#E8C547;font:700 11.5px Inter,system-ui,sans-serif;display:inline-flex;align-items:center}
.ap-grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(140px,1fr));gap:8px}
.ap-tile{display:flex;align-items:center;gap:9px;padding:9px;border-radius:12px;border:1px solid rgba(255,255,255,.1);background:#14141A;color:#F4F4F5;font:600 12.5px Inter,system-ui,sans-serif;cursor:pointer;text-align:left;min-width:0}
.ap-tile:hover{border-color:rgba(255,255,255,.25)}
.ap-tile.on{border-color:#E8C547;background:rgba(232,197,71,.08)}
.ap-tile img,.ap-tile i{width:30px;height:30px;border-radius:8px;background:#fff;object-fit:cover;flex:none}
.ap-tile i{display:grid;place-items:center;background:#23232D;color:#fff;font-style:normal}
.ap-tile span{display:flex;flex-direction:column;min-width:0}
.ap-tile small{font:500 11px Inter,system-ui,sans-serif;color:rgba(255,255,255,.55)}
.ap-note{font:500 12.5px Inter,system-ui,sans-serif;color:rgba(255,255,255,.72);background:#14141A;border-radius:10px;padding:9px 11px}
.ap-note b{color:#fff}
.ap-tile i.cp-anchor{background:#2A2D36;font-size:16px}
.cp-terms{display:flex;flex-wrap:wrap;gap:8px}
.cp-term{min-width:74px;padding:7px 12px;border-radius:12px;border:1px solid rgba(255,255,255,.1);background:#101014;color:#F4F4F5;font:600 12.5px Inter,system-ui,sans-serif;cursor:pointer;display:flex;flex-direction:column;align-items:center;line-height:1.15}
.cp-term b{font:800 17px Inter,system-ui,sans-serif}
.cp-term.on{background:#E8C547;border-color:#E8C547;color:#111}
.cp-term.dk{flex-direction:row;gap:6px;min-width:0;align-items:center}
.cp-row{display:flex;align-items:center;gap:10px;margin-top:8px;padding:10px 12px;border-radius:12px;border:1px solid rgba(232,197,71,.25);background:rgba(232,197,71,.04)}
.cp-row img,.cp-row i{width:30px;height:30px;border-radius:8px;object-fit:cover;flex:none;background:#2A2D36;display:grid;place-items:center;font-style:normal;color:#fff}
.cp-row span{flex:1;min-width:0;display:flex;flex-direction:column;font:600 13px Inter,system-ui,sans-serif;color:#fff}
.cp-row small{font:500 11.5px Inter,system-ui,sans-serif;color:rgba(255,255,255,.6)}
.cp-row button,.cp-btn{border:0;background:transparent;color:#E8C547;font:700 12.5px Inter,system-ui,sans-serif;cursor:pointer;padding:4px 2px}
.cp-ov{position:fixed;inset:0;background:rgba(5,5,8,.72);display:flex;justify-content:center;align-items:flex-start;padding:70px 16px 16px;box-sizing:border-box;z-index:61;overflow:auto}
.cp-dlg{width:100%;max-width:560px;background:#1C1C24;border:1px solid rgba(255,255,255,.08);border-radius:20px;padding:20px;display:flex;flex-direction:column;gap:14px;box-sizing:border-box}
.cp-dlg h3{margin:0;font:700 16px Inter,system-ui,sans-serif;color:#fff}
.cp-actions{display:flex;justify-content:flex-end;gap:10px}
.cp-save{border:0;border-radius:12px;padding:10px 16px;background:#E8C547;color:#111;font:800 13px Inter,system-ui,sans-serif;cursor:pointer}
.cp-save[disabled]{opacity:.45;cursor:default}
.cp-err{color:#ff8a80;font:600 12.5px Inter,system-ui,sans-serif}
`;
function ensureCss(){if(typeof document==="undefined"||document.getElementById("ap-css"))return;const s=document.createElement("style");s.id="ap-css";s.textContent=CSS;document.head.appendChild(s)}

const cache=new Map();
function nearAirport(p){
 if(!p)return Promise.resolve(false);
 const key=`${p.lat.toFixed(4)},${p.lng.toFixed(4)}`;
 if(!cache.has(key))cache.set(key,apiGet("/admin/airports/near",{query:{lat:p.lat,lng:p.lng},retry:{maxAttempts:1}}).then(r=>r&&r.airport?r.airport:false).catch(()=>{cache.delete(key);return false}));
 return cache.get(key);
}
// The cruise port at a point (2026-12-14), the same way.
function nearPort(p){
 if(!p)return Promise.resolve(false);
 const key=`port:${p.lat.toFixed(4)},${p.lng.toFixed(4)}`;
 if(!cache.has(key))cache.set(key,apiGet("/admin/cruise-ports/near",{query:{lat:p.lat,lng:p.lng},retry:{maxAttempts:1}}).then(r=>r&&r.port?r.port:false).catch(()=>{cache.delete(key);return false}));
 return cache.get(key);
}

// ── Cruise ports ──────────────────────────────────────────────────────
// A pick = {key, tid}: key "" = "Otra naviera", tid "" = "No sé la terminal"
// (the port's main entrance). The new-trip form sends it as
// airline="cruise:<key>:<tid>"; the trip page posts {line, terminal}.
const tokenOf=(key,tid)=>`cruise:${key}:${tid||""}`;
function parseToken(t){if(typeof t!=="string"||!t.startsWith("cruise:"))return null;const[k,tid]=t.slice(7).split(":");return{key:k||"",tid:tid||""}}
function portLines(port){return[...port.lines.map(l=>({key:l.key,name:l.name,logo:l.logo,terminals:l.terminals})),...(port.other_terminals.length?[{key:"",name:"Otra naviera",logo:null,terminals:port.other_terminals}]:[])]}
function termsText(ts){const ids=ts.map(t=>t.id);if(ids.length===1)return`Terminal ${ids[0]}`;return`Terminales ${ids.slice(0,-1).join(", ")} y ${ids[ids.length-1]}`}
function otherText(ts){const ids=ts.map(t=>t.id);return`Terminales ${ids.length===1?ids[0]:ids.slice(0,-1).join(", ")+" o "+ids[ids.length-1]} — mira el pase`}
function portLabel(port,pick){if(!pick)return port.name;const line=port.lines.find(l=>l.key===pick.key);return port.name+(pick.tid?` · Terminal ${pick.tid}`:"")+(line?` — ${line.name}`:"")}
function validPick(port,pick){if(!pick)return false;const l=portLines(port).find(x=>x.key===pick.key);return!!l&&(!pick.tid||l.terminals.some(t=>t.id===pick.tid))}

function CruiseChoices({port,pick,onPick}){
 const lines=portLines(port);
 const cur=pick?lines.find(l=>l.key===pick.key):null;
 const choose=l=>onPick(pick&&pick.key===l.key?null:{key:l.key,tid:l.key&&l.terminals.length===1?l.terminals[0].id:""});
 return el(React.Fragment,null,
  el("div",{className:"ap-grid"},lines.map(l=>el("button",{key:l.key||"other",type:"button","aria-pressed":!!(pick&&pick.key===l.key),className:pick&&pick.key===l.key?"ap-tile on":"ap-tile",onClick:()=>choose(l)},
   l.logo?el("img",{src:l.logo,alt:""}):el("i",{className:"cp-anchor"},"⚓"),
   el("span",null,l.name,el("small",null,l.key?termsText(l.terminals):otherText(l.terminals)))))),
  cur&&(cur.terminals.length>1||!cur.key)?el("div",{className:"cp-terms"},
   cur.terminals.map(t=>el("button",{key:t.id,type:"button",className:pick.tid===t.id?"cp-term on":"cp-term",onClick:()=>onPick({key:cur.key,tid:t.id})},"Terminal",el("b",null,t.id))),
   el("button",{key:"dk",type:"button",className:!pick.tid?"cp-term dk on":"cp-term dk",onClick:()=>onPick({key:cur.key,tid:""})},"No sé la terminal")):null);
}

function cruiseNote(port,pick){
 const shows=portLabel(port,pick);
 const t=pick&&pick.tid?(port.lines.flatMap(l=>l.terminals).concat(port.other_terminals).find(x=>x.id===pick.tid)):null;
 return el("div",{className:"ap-note"},"El conductor verá: ",el("b",null,shows),". ",
  pick&&!pick.tid?"Sin terminal: el pasajero sabe en cuál bajarse. ":t&&!t.curb?"Esta terminal no tiene punto confirmado en el mapa. ":"",
  "Solo cambian las palabras: el punto del viaje y el precio no cambian.");
}

function CruisePicker({end,port,value,onChange}){
 const pick=value&&value.end===end?parseToken(value.airline):null;
 return el("div",{className:"ap-box"},
  el("div",{className:"ap-head"},el("div",null,el("b",null,"¿Con qué naviera viaja?"),el("br",null),el("span",null,`Puerto de cruceros · ${port.name}`)),el("span",{className:"ap-tag"},end==="dropoff"?"Embarque":"Desembarque")),
  el(CruiseChoices,{port,pick,onPick:p=>onChange(p?{end,airline:tokenOf(p.key,p.tid)}:null)}),
  cruiseNote(port,pick));
}

// The trip page's Ruta card (2026-12-14): each end that is at a port, its
// line and terminal, and "Elegir/Cambiar naviera".
function CruisePortEdit({tripId,refreshKey,locked,onSaved}){
 ensureCss();
 const[ends,setEnds]=React.useState(null),[dlg,setDlg]=React.useState(null),[pick,setPick]=React.useState(null),[busy,setBusy]=React.useState(false),[error,setError]=React.useState(null);
 React.useEffect(()=>{let alive=true;apiGet(`/admin/trips/${tripId}/cruise-port`,{retry:{maxAttempts:1}}).then(r=>{if(alive)setEnds(r||null)}).catch(()=>{if(alive)setEnds(null)});return()=>{alive=false}},[tripId,refreshKey]);
 React.useEffect(()=>{if(!dlg)return;const k=e=>{if(e.key==="Escape")setDlg(null)};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[dlg]);
 if(!ends)return null;
 const rows=["pickup","dropoff"].filter(e=>ends[e]);
 if(!rows.length)return null;
 const open=e=>{const b=ends[e];setPick(b.label?{key:b.line_key||"",tid:b.terminal||""}:null);setError(null);setDlg(e)};
 const save=async()=>{if(!dlg||!pick)return;setBusy(true);setError(null);try{const r=await apiPost(`/admin/trips/${tripId}/cruise-port`,{end:dlg,line:pick.key||null,terminal:pick.tid||null},{retry:{maxAttempts:1}});setEnds({...ends,...(r&&r.cruise?r.cruise:{})});setDlg(null);setBusy(false);onSaved&&onSaved(r)}catch(e){setError((e&&e.message)||"No se pudo guardar.");setBusy(false)}};
 const block=dlg?ends[dlg]:null;
 return el(React.Fragment,null,
  rows.map(e=>{const b=ends[e];const line=b.line;return el("div",{key:e,className:"cp-row"},
   b.logo?el("img",{src:b.logo,alt:""}):el("i",null,"⚓"),
   el("span",null,`${e==="dropoff"?"Destino":"Recogida"} · ${b.port.name}`,el("small",null,b.label?[line||"Otra naviera",b.terminal?` · Terminal ${b.terminal}`:" · sin terminal"].join(""):"Sin naviera elegida")),
   locked?null:el("button",{type:"button",onClick:()=>open(e)},b.label?"Cambiar naviera":"Elegir naviera"))}),
  block?el("div",{className:"cp-ov",onMouseDown:ev=>{if(ev.target===ev.currentTarget)setDlg(null)}},
   el("div",{className:"cp-dlg",role:"dialog","aria-modal":"true"},
    el("h3",null,`¿Con qué naviera viaja? · ${block.port.name}`),
    el(CruiseChoices,{port:block.port,pick,onPick:setPick}),
    cruiseNote(block.port,pick),
    error?el("div",{className:"cp-err"},error):null,
    el("div",{className:"cp-actions"},
     el("button",{type:"button",className:"cp-btn",onClick:()=>setDlg(null)},"Cancelar"),
     el("button",{type:"button",className:"cp-save",disabled:busy||!pick||!validPick(block.port,pick),onClick:save},busy?"Guardando…":"Guardar")))):null);
}

function AirlinePicker({pickup,dropoff,value,onChange}){
 ensureCss();
 const[air,setAir]=React.useState({pickup:false,dropoff:false});
 const[ports,setPorts]=React.useState({pickup:false,dropoff:false});
 const pk=pickup?`${pickup.lat},${pickup.lng}`:"",dk=dropoff?`${dropoff.lat},${dropoff.lng}`:"";
 React.useEffect(()=>{let alive=true;Promise.all([nearAirport(pickup),nearAirport(dropoff),nearPort(pickup),nearPort(dropoff)]).then(([p,d,pp,pd])=>{if(alive){setAir({pickup:p,dropoff:d});setPorts({pickup:pp,dropoff:pd})}});return()=>{alive=false}},[pk,dk]);
 // The destination wins when both ends are airports — or an airport and a
 // cruise port (FLL → Port Everglades: the port is where the ride ends).
 const portEnd=ports.dropoff&&!air.dropoff?"dropoff":(!air.dropoff&&!air.pickup&&ports.pickup)?"pickup":null;
 const end=portEnd?null:air.dropoff?"dropoff":air.pickup?"pickup":null;
 const a=end?air[end]:null;
 const port=portEnd?ports[portEnd]:null;
 React.useEffect(()=>{if(!value)return;if(port){const t=parseToken(value.airline);if(value.end!==portEnd||!t||!validPick(port,t))onChange(null);return}if(!a||value.end!==end||!a.airlines.some(x=>x.name===value.airline))onChange(null)},[end,a&&a.code,portEnd,port&&port.id]);
 if(port)return el(CruisePicker,{end:portEnd,port,value,onChange});
 if(!a)return null;
 const pick=value&&value.end===end?value.airline:null;
 const chosen=pick?a.airlines.find(x=>x.name===pick):null;
 const shows=`${a.code} · ${(chosen&&chosen.terminal)||a.short_name}${pick?` — ${pick}`:""}`;
 return el("div",{className:"ap-box"},
  el("div",{className:"ap-head"},el("div",null,el("b",null,"¿Con qué aerolínea vuela?"),el("br",null),el("span",null,a.name)),el("span",{className:"ap-tag"},end==="dropoff"?"Salidas":"Llegadas")),
  el("div",{className:"ap-grid"},a.airlines.map(x=>el("button",{key:x.name,type:"button","aria-pressed":pick===x.name,className:pick===x.name?"ap-tile on":"ap-tile",onClick:()=>onChange(pick===x.name?null:{end,airline:x.name})},
   x.logo?el("img",{src:x.logo,alt:""}):el("i",null,"✈"),
   el("span",null,x.name,el("small",null,x.terminal||"Terminal sin confirmar"))))),
  el("div",{className:"ap-note"},"El conductor verá: ",el("b",null,shows),chosen&&!chosen.terminal?" (la terminal no está confirmada, así que no se la decimos).":pick?".":" — elige la aerolínea para que la vea."));
}

export{AirlinePicker};
export{CruisePortEdit};
