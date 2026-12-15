/* trip-page people: tarjetas de pasajero y conductor, Llamar, Escribir (chat de soporte), chats de este viaje. Parte de trip-page-Cruise2026.js (chunk escrito a mano, CLAUDE.md #30; ver docs/panel_map.md). */
import{r as React,j as J}from"./vendor-react-DprhJQz-.js";
import{W as apiGet,L as apiPost}from"./index-CuQT_62K.js";
import{el,firstName,TIER,initials,clock,dur,shortName,Ico,CarPic}from"./trip-page-util-Cruise2026.js";
const phoneFmt=p=>{const d=String(p||"").replace(/\D/g,"");return d.length===11&&d[0]==="1"?`+1 (${d.slice(1,4)}) ${d.slice(4,7)}-${d.slice(7)}`:d.length===10?`(${d.slice(0,3)}) ${d.slice(3,6)}-${d.slice(6)}`:String(p||"")};

function CallDialog({name,phone,onClose}){
 const[copied,setCopied]=React.useState(false);
 React.useEffect(()=>{const k=e=>{if(e.key==="Escape")onClose()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[onClose]);
 const copy=()=>{try{navigator.clipboard.writeText(phone).then(()=>setCopied(true),()=>{})}catch{}};
 return el("div",{className:"tp-ov",onMouseDown:e=>{if(e.target===e.currentTarget)onClose()}},
  el("div",{className:"tp-dlg",role:"dialog","aria-modal":"true","aria-label":`Llamar a ${name}`},
   el("div",{className:"tp-dh"},el("h2",null,`Llamar a ${name}`),el("button",{type:"button",className:"tp-x","aria-label":"Cerrar",onClick:onClose},"×")),
   el("div",{className:"tp-phone"},phoneFmt(phone)),
   el("div",{className:"tp-muted"},"Márcalo desde tu teléfono. «Llamar» abre tu app de llamadas si la computadora tiene una."),
   el("div",{className:"tp-row-end"},el("button",{type:"button",className:"tp-btn",onClick:copy},copied?"Copiado":"Copiar"),el("a",{className:"tp-btn gold",href:`tel:${phone}`},"Llamar"))));
}

const Star=()=>el("svg",{viewBox:"0 0 24 24",fill:"currentColor","aria-hidden":"true",dangerouslySetInnerHTML:{__html:'<path d="M12 3l2.7 5.6 6.1.9-4.4 4.3 1 6.1L12 17l-5.4 2.9 1-6.1-4.4-4.3 6.1-.9z"/>'}});
const Stars=r=>r?el("span",{className:"tq-stars"},el(Star,null),Number(r).toFixed(Number(r)>=4.95||String(r).length>3?2:1).replace(/0$/,"")):null;
function faceBox(f){if(!f||!(f.s>0)||!(f.ar>0))return null;let k=1/(f.s*2.2);k=Math.min(8,Math.max(k,1,1/f.ar));const H=k*f.ar;const left=Math.min(0,Math.max(1-k,0.5-f.cx*k)),top=Math.min(0,Math.max(1-H,0.46-f.cy*H));return{width:`${k*100}%`,left:`${left*100}%`,top:`${top*100}%`}}
// A person's real photo (round crop on the face), initials only without one.
function Face({p,size,ring}){
 const[bad,setBad]=React.useState(false);const url=p&&p.photo_url;
 React.useEffect(()=>setBad(false),[url]);
 const box=faceBox(p&&p.face);
 const inner=el("span",{className:"tq-av",style:{width:size,height:size,fontSize:Math.round(size*.36)}},url&&!bad?el("img",{src:url,alt:"",referrerPolicy:"no-referrer",className:box?"face":undefined,style:box||undefined,onError:()=>{console.warn("[TripPage] photo did not load",p&&p.id);setBad(true)}}):initials(p&&p.name));
 return ring?el("span",{className:"tq-ring",style:{background:ring}},inner):inner;
}
const Plate=({st,plate})=>plate?el("span",{className:"tq-plate"},st?el("i",null,st):null,String(plate).toUpperCase()):null;
const LEVEL={oro:["★ Oro","linear-gradient(135deg,#f6dc77,#b8901f)"],platino:["◆ Platino","linear-gradient(135deg,#eef2f7,#8899ad)"],elite:["♛ Élite","linear-gradient(135deg,#9d86ff,#3b2aa8)"]};
const APP={ios:"iPhone",android:"Android",web:"Web"};
const appText=a=>a?[APP[a.platform]||null,a.version||null].filter(Boolean).join(" · ")||"—":"—";
const langOf=l=>({es:"Español",en:"English"})[String(l||"").slice(0,2)]||null;
const COLOR_ES={black:"Negro",white:"Blanco",gray:"Gris",grey:"Gris",silver:"Plata",blue:"Azul",red:"Rojo",green:"Verde",gold:"Dorado",brown:"Café",beige:"Beige",yellow:"Amarillo",orange:"Naranja",purple:"Morado"};
const colorEs=c=>c?(COLOR_ES[String(c).toLowerCase()]||String(c)):null;

// "Escribirle a…": the open support chat, or the first message that opens one (rule #86).
async function openSupportFor(userId,navigate,ask){
 try{const r=await apiGet(`/admin/users/${userId}/support-chat`,{retry:{maxAttempts:1}});if(r&&r.chat_id){navigate(`/soporte/chat/${r.chat_id}`);return}}
 catch(e){console.warn("[TripPage] support chat lookup failed",e)}
 ask();
}
function WriteDialog({who,onClose,onSent}){
 const[text,setText]=React.useState(""),[busy,setBusy]=React.useState(false),[error,setError]=React.useState(null);
 React.useEffect(()=>{const k=e=>{if(e.key==="Escape"&&!busy)onClose()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[onClose,busy]);
 const go=async()=>{const m=text.trim();if(!m||busy)return;setBusy(true);setError(null);
  try{const r=await apiPost(`/admin/users/${who.id}/support-chat`,{message:m},{retry:{maxAttempts:1}});onSent(r&&r.chat_id)}catch(e){setError((e&&e.message)||"No se pudo enviar.");setBusy(false)}};
 return el("div",{className:"tp-ov",onMouseDown:e=>{if(e.target===e.currentTarget&&!busy)onClose()}},
  el("div",{className:"tp-dlg",role:"dialog","aria-modal":"true","aria-label":`Escribirle a ${who.name}`},
   el("div",{className:"tp-dh"},el("h2",null,`Escribirle a ${who.name}`),el("button",{type:"button",className:"tp-x","aria-label":"Cerrar",disabled:busy,onClick:onClose},"×")),
   el("textarea",{value:text,autoFocus:true,rows:4,disabled:busy,placeholder:"Le llega por el chat de soporte de su app.",onChange:e=>setText(e.target.value),style:{width:"100%",borderRadius:12,border:"1px solid rgba(255,255,255,.16)",background:"#14141A",color:"#fff",padding:"10px 12px",font:"500 13.5px Inter,system-ui,sans-serif",boxSizing:"border-box",resize:"vertical"}}),
   error?el("div",{className:"tp-note",style:{color:"#FF9A7A"}},error):null,
   el("div",{className:"tp-row-end"},el("button",{type:"button",className:"tp-btn",disabled:busy,onClick:onClose},"Cancelar"),el("button",{type:"button",className:"tp-btn gold",disabled:busy||!text.trim(),onClick:go},busy?"Enviando…":"Enviar"))));
}

function PersonCard({role,p,page,near,onCall,onChat,onProfile,noDriver}){
 if(role==="driver"&&!p){
  const vip=!!(page.money&&page.money.vip_pending);
  const sub=vip?"Se ofrece en cuanto apruebes":page.reservation?"Nadie la ha tomado todavía":"Buscando conductor";
  const tl=page.tier_label||"";
  return el("div",{className:"tq-ps"},
   el("div",{className:"hd"},"CONDUCTOR",el("span",{className:"id"},"sin asignar")),
   el("div",{className:"tq-pid"},el("span",{className:"tq-nodrv"},"?"),el("div",{style:{minWidth:0}},el("div",{className:"nm",style:{color:"#d4d4dc"}},"Sin conductor todavía"),el("div",{className:"ln"},sub))),
   near?el("div",{className:"tq-fact",style:{marginTop:9,display:"flex",gap:10,alignItems:"center"}},el("span",{style:{color:"#E8C547",display:"flex"}},el(Ico,{n:"wheel",s:16})),
    el("div",{style:{minWidth:0}},el("small",null,`${tl} en línea cerca`),el("b",null,near.count?`${near.count} ${near.count===1?"conductor":"conductores"}${near.eta_min!=null?` · el más cerca a ${near.eta_min} min`:""}`:"Ninguno ahora"))):null,
   noDriver&&noDriver.length?el("div",{className:"tq-pact",style:{gridTemplateColumns:noDriver.length>1?"1fr 1fr":"1fr"}},noDriver):null);
 }
 if(!p)return el("div",{className:"tq-ps"},el("div",{className:"hd"},"PASAJERO"),el("div",{className:"tq-empty"},"Sin datos del pasajero"));
 const isD=role==="driver";
 const lvl=isD&&p.level?LEVEL[p.level]:null;
 const trips=p.trips!=null?(p.trips===0?(isD?"sin viajes":"primer viaje"):`${Number(p.trips).toLocaleString("en-US")} ${p.trips===1?"viaje":"viajes"}`):(!p.id?"Reserva web":null);
 const bits=[Stars(p.rating),trips,langOf(p.locale)].filter(Boolean);
 const line=[];bits.forEach((b,i)=>{if(i)line.push(el("span",{className:"sep",key:"s"+i},"·"));line.push(typeof b==="string"?el("span",{key:"b"+i},b):J.jsx(React.Fragment,{children:b},"b"+i))});
 const v=isD?p.vehicle:null;
 const carName=v?[v.make,v.model,v.year].filter(Boolean).join(" "):"Sin carro registrado";
 return el("div",{className:"tq-ps"},
  el("div",{className:"hd"},isD?"CONDUCTOR":"PASAJERO",lvl?el("span",{className:`tq-lvl ${p.level}`},lvl[0]):null,el("span",{className:"id"},p.id?`ID ${p.id}`:"")),
  el("div",{className:"tq-pid"},el(Face,{p,size:isD?58:64,ring:lvl?lvl[1]:null}),el("div",{style:{minWidth:0}},el("div",{className:"nm"},p.name||"—"),el("div",{className:"ln"},...line))),
  isD?el("div",{className:"tq-veh"},el(CarPic,{tier:(v&&v.tier)||page.tier_key,w:92}),el("div",{style:{minWidth:0}},el("div",{className:"vn"},carName),
    el("div",{className:"vs"},[colorEs(v&&v.color),v&&v.tier?TIER[v.tier]||null:null].filter(Boolean).join(" · ")+(v&&v.plate?" · ":""),v?el(Plate,{st:p.plate_state,plate:v.plate}):null))):
   el("div",{className:"tq-facts"},el("div",{className:"tq-fact"},el("small",null,"Teléfono"),el("b",null,p.phone?phoneFmt(p.phone):"—")),el("div",{className:"tq-fact"},el("small",null,"App"),el("b",null,appText(p.app)))),
  el("div",{className:"tq-pact"},
   el("button",{type:"button",className:"tq-btn",disabled:!p.phone,onClick:onCall},el(Ico,{n:"phone"}),"Llamar"),
   el("button",{type:"button",className:"tq-btn",disabled:!p.id,onClick:onChat},el(Ico,{n:"msg"}),"Chat"),
   el("button",{type:"button",className:"tq-btn",disabled:!p.id,onClick:onProfile},el(Ico,{n:"user"}),"Ver ficha")));
}

// guard-pin trip_page_chats: "Chats de este viaje" = los chats de soporte del pasajero y del conductor con mensajes entre que se pidió el viaje y 24 h después de terminar (GET /page chats); el texto se queda en Soporte.
const CHAT_PILL={waiting:["p-red",null],person:["p-blue","Con una persona"],robot:["p-grey","Con el robot"],resolved:["p-green","Resuelto"],closed:["p-grey","Cerrado"]};
function ChatsCard({page,zone,navigate,onWrite}){
 const chats=page.chats;const rider=page.rider,driver=page.driver;
 const who=c=>c.role==="driver"?driver:rider;
 const row=c=>{const p=who(c)||{name:c.role==="driver"?"Conductor":"Pasajero"};const[cls,txt]=CHAT_PILL[c.state]||CHAT_PILL.closed;
  const t=c.state==="waiting"&&c.last_at?`Espera ${dur((Date.now()-new Date(c.last_at).getTime())/1000)||"1 min"}`:txt;
  return el("button",{type:"button",className:"tq-chat",key:c.id,onClick:()=>navigate(`/soporte/chat/${c.id}`)},el(Face,{p,size:32}),
   el("div",{style:{minWidth:0}},el("b",null,`${shortName(p.name)||"—"} · ${c.role==="driver"?"Conductor":"Pasajero"}`),el("small",null,`con ${c.with} · ${c.messages} ${c.messages===1?"mensaje":"mensajes"}`)),
   el("div",{className:"tm"},el("span",{className:`tq-pill ${cls}`},t),clock(c.last_at,zone)||""))};
 const list=Array.isArray(chats)?chats:[];
 const has=r=>list.some(c=>c.role===r&&c.status!=="closed");
 const btn=(p,r)=>{if(!p||!p.id)return null;const open=list.find(c=>c.role===r&&c.status!=="closed");
  return el("button",{type:"button",className:"tq-btn",key:r,onClick:()=>open?navigate(`/soporte/chat/${open.id}`):onWrite(p)},el(Ico,{n:"msg"}),`${open?"Responder":"Escribir"} a ${firstName(p.name)||(r==="driver"?"conductor":"pasajero")}`)};
 const btns=[btn(rider,"rider"),btn(driver,"driver")].filter(Boolean);
 const missing=[driver&&driver.id&&!list.some(c=>c.role==="driver")?`${firstName(driver.name)} no tiene chats sobre este viaje`:null,rider&&rider.id&&!list.some(c=>c.role==="rider")&&list.length?`${firstName(rider.name)} no tiene chats sobre este viaje`:null].filter(Boolean);
 return el("div",{className:"tq-card"},
  el("h3",{className:"tq-h3"},"Chats de este viaje",el("span",{className:"r"},el("button",{type:"button",className:"tq-lnk",onClick:()=>navigate("/soporte")},"Abrir en Soporte",el(Ico,{n:"chev"})))),
  el("div",{style:{marginTop:4}},
   chats==null?el("div",{className:"tq-empty"},el(Ico,{n:"chat"}),"No se pudieron cargar los chats"):
   !list.length?el("div",{className:"tq-empty",style:{padding:"10px 0 4px"}},el(Ico,{n:"chat"}),"Sin chats sobre este viaje"):list.map(row),
   list.length?missing.map((m,i)=>el("div",{className:"tq-empty",key:"m"+i},el(Ico,{n:"chat"}),m)):null),
  btns.length?el("div",{className:btns.length>1?"tq-cbtns":"tq-cbtns one"},btns):null);
}

export{CallDialog,openSupportFor,WriteDialog,PersonCard,ChatsCard};
