/* trip-page waybill: Waybill: tarjeta, ventana, PDF y Enviar al conductor. Parte de trip-page-Cruise2026.js (chunk escrito a mano, CLAUDE.md #30; ver docs/panel_map.md). */
import{r as React,j as J}from"./vendor-react-DprhJQz-.js";
import{W as apiGet,L as apiPost}from"./index-CuQT_62K.js";
/*! guard-pin trip_waybill_upload: "Enviar al conductor" sube el PDF de la Waybill a su chat de soporte (mismo camino que el clip de Soporte) */
import{al as apiBase,aY as authHeaders}from"./index-CuQT_62K.js";
import{el,Ico}from"./trip-page-util-Cruise2026.js";
import{ensureShareCss}from"./trip-page-money-Cruise2026.js";
// guard-pin trip_page_waybill_card: la Waybill del viaje en la página (la misma de GET /admin/trips/{id}/waybill, reloj en vivo); en pantalla la licencia sale tapada (solo los últimos 4), el PDF la lleva completa como siempre.
function WaybillCard({tripId,driverId,refresh}){
 const[w,setW]=React.useState(null),[err,setErr]=React.useState(null),[now,setNow]=React.useState(()=>new Date()),[busy,setBusy]=React.useState(false),[msg,setMsg]=React.useState(null);
 React.useEffect(()=>{let live=true;apiGet(`/admin/trips/${tripId}/waybill`,{retry:{maxAttempts:2}}).then(r=>{if(live){setW(r);setErr(null)}}).catch(e=>{console.warn("[TripPage] waybill failed",e);if(live)setErr((e&&e.message)||"No se pudo cargar la Waybill.")});return()=>{live=false}},[tripId,refresh]);
 React.useEffect(()=>{const t=setInterval(()=>setNow(new Date()),1000);return()=>clearInterval(t)},[]);
 const rows=w?wbFields(w).map(([k,v])=>k==="Drivers License"&&w.license&&w.license.number?[k,`On file · ends ${String(w.license.number).slice(-4)}`]:[k,v]):[];
 const st=w&&w.trip?w.trip.status:"";
 const stamp=st==="completed"?["COMPLETED",""]:st==="cancelled"?["CANCELLED","no"]:st==="in_progress"?["IN PROGRESS","up"]:["UPCOMING","up"];
 const download=()=>{if(!w)return;const url=URL.createObjectURL(waybillPdf(w,tripId,wbIssued(new Date())));const a=document.createElement("a");a.href=url;a.download=`waybill-${tripId}.pdf`;document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),4000)};
 const send=async()=>{if(!w||!driverId||busy)return;setBusy(true);setMsg(null);try{await sendToSupportChat(driverId,tripId,waybillPdf(w,tripId,wbIssued(new Date())));setMsg({ok:true,text:"Enviada: está en su chat de soporte."})}catch(e){console.warn("[TripPage] waybill send failed",e);setMsg({ok:false,text:(e&&e.message)||"No se pudo enviar."})}finally{setBusy(false)}};
 const issued=(()=>{try{return new Intl.DateTimeFormat("en-US",{month:"short",day:"numeric",year:"numeric"}).format(now)+" · "+new Intl.DateTimeFormat("en-US",{hour:"numeric",minute:"2-digit",second:"2-digit"}).format(now)}catch{return""}})();
 return el("div",{className:"tq-card",style:{flex:1}},
  el("h3",{className:"tq-h3"},"Waybill",el("span",{className:"r"},"en inglés, para el oficial")),
  err?el("div",{className:"tq-msg bad"},err):!w?el("div",{className:"tp-skel",style:{height:150,marginTop:10}}):
  el("div",{className:"tq-wb"},el("div",{className:"wh"},el("b",null,"WAYBILL"),el("span",null,issued)),
   el("div",{className:"wg"},rows.map(([k,v])=>J.jsxs(React.Fragment,{children:[el("i",null,k),el("b",{title:v},v)]},k))),
   el("span",{className:`stamp ${stamp[1]}`},stamp[0])),
  el("div",{className:"tq-wbtns"},
   el("button",{type:"button",className:"tq-btn",disabled:!w,onClick:download},el(Ico,{n:"download"}),"PDF"),
   el("button",{type:"button",className:"tq-btn",disabled:!w||!driverId||busy,title:driverId?"":"Este viaje no tiene conductor",onClick:send},el(Ico,{n:"send"}),busy?"Enviando…":"Enviar al conductor")),
  msg?el("div",{className:"tq-msg"+(msg.ok?" ok":" bad")},msg.text):null);
}

// guard-pin trip_waybill (owner 2026-12-14, drawing
// https://claude.ai/artifact/37WViDaQheBzUET5cmvJie): every trip's Waybill,
// Lyft style, the same fields and English labels as the driver's own
// (CLAUDE.md #126). GET /admin/trips/{id}/waybill (routers/driver_waybill.py,
// services/driver_waybill.waybill_for_trip — the panel's copy carries the
// licence). "Descargar PDF" builds the PDF here (no library: one Letter page,
// Helvetica); "Enviar al conductor" sends that same PDF to his support chat
// (rule #86: the panel writes to a person only there).
const WB_STATUS={completed:"Completed",cancelled:"Cancelled",in_progress:"In progress",upcoming:"Upcoming"};
function wbFields(w){
 const t=w.trip||{},lic=w.license;
 const clockOf=s=>{const i=String(s||"").lastIndexOf(" · ");return i<0?String(s||""):String(s).slice(i+3)};
 const status=(WB_STATUS[t.status]||String(t.status||"—"))+(t.status==="completed"&&t.completed_at?` · ${clockOf(t.completed_at)}`:"");
 return[
  ["Driver’s Name",w.driver_name||"No driver yet"],
  ["Plate #",w.plate||"—"],
  ["Drivers License",lic&&lic.number?`${lic.state?lic.state+" ":""}${lic.number}`:"Not on file"],
  ["Vehicle",w.vehicle||"—"],
  ["Requested Via",w.requested_via||"Cruiseinride, Inc."],
  ["Passenger Name",t.passenger_name||"—"],
  ["From",t.from||"—"],
  ["To",t.to||"—"],
  ["Requested At",t.requested_at||"—"],
  ["Status",status],
 ];
}
function wbIssued(d){try{return new Intl.DateTimeFormat("en-US",{weekday:"short",month:"short",day:"numeric",year:"numeric",hour:"numeric",minute:"2-digit",second:"2-digit",timeZoneName:"short"}).format(d).replace(/, (\d{4}), /,", $1 · ")}catch{return d.toString()}}
// PDF text: WinAnsi bytes, the few typographic marks mapped, the rest "?".
const WIN={0x2019:0x92,0x2018:0x91,0x201C:0x93,0x201D:0x94,0x2013:0x96,0x2014:0x97,0x2022:0x95,0x2026:0x85,0x20AC:0x80};
function pdfStr(s){let o="";for(const ch of String(s)){const c=ch.codePointAt(0);const b=c<0x80||(c>=0xA0&&c<=0xFF)?c:(WIN[c]??0x3F);const x=String.fromCharCode(b);o+=x==="("||x===")"||x==="\\"?"\\"+x:x}return o}
function pdfWrap(s,max){const out=[];let line="";for(const w of String(s).split(/\s+/)){if(!w)continue;if((line+" "+w).trim().length>max&&line){out.push(line);line=w}else line=(line+" "+w).trim()}if(line)out.push(line);return out.length?out:[""]}
function waybillPdf(w,tripId,issued){
 const ops=[];let y=742;
 const text=(s,size,bold,rgb,x)=>{ops.push(`BT /${bold?"F2":"F1"} ${size} Tf ${rgb.join(" ")} rg ${x||56} ${y.toFixed(1)} Td (${pdfStr(s)}) Tj ET`)};
 ops.push("1 1 1 rg 0 0 612 792 re f");
 text("Cruise in Ride",14,true,[0.722,0.565,0.11]);text(`Trip #${tripId}`,10,false,[0.37,0.4,0.44],470);y-=14;
 ops.push(`0.902 0.91 0.922 RG 1.5 w 56 ${y.toFixed(1)} m 556 ${y.toFixed(1)} l S`);y-=34;
 text("Waybill",24,true,[0.12,0.14,0.16]);y-=18;
 text(`Issued ${issued}`,9.5,false,[0.37,0.4,0.44]);y-=30;
 for(const[k,v]of wbFields(w)){text(k,12,true,[0.2,0.227,0.267]);y-=16;for(const l of pdfWrap(v,82)){text(l,12,false,[0.37,0.4,0.44]);y-=15}y-=9}
 const stream=ops.join("\n");
 const objs=["<< /Type /Catalog /Pages 2 0 R >>","<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
  "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Resources << /Font << /F1 4 0 R /F2 5 0 R >> >> /Contents 6 0 R >>",
  "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
  "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>",
  `<< /Length ${stream.length} >>\nstream\n${stream}\nendstream`];
 let pdf="%PDF-1.4\n%\u00E2\u00E3\u00CF\u00D3\n";const offs=[];
 objs.forEach((o,i)=>{offs.push(pdf.length);pdf+=`${i+1} 0 obj\n${o}\nendobj\n`});
 const xref=pdf.length;
 pdf+=`xref\n0 ${objs.length+1}\n0000000000 65535 f \n`+offs.map(o=>`${String(o).padStart(10,"0")} 00000 n \n`).join("")+`trailer\n<< /Size ${objs.length+1} /Root 1 0 R >>\nstartxref\n${xref}\n%%EOF\n`;
 const bytes=new Uint8Array(pdf.length);for(let i=0;i<pdf.length;i++)bytes[i]=pdf.charCodeAt(i)&0xFF;
 return new Blob([bytes],{type:"application/pdf"});
}
async function sendToSupportChat(driverId,tripId,blob){
 const got=await apiGet(`/admin/users/${driverId}/support-chat`,{retry:{maxAttempts:1}});
 let chatId=got&&got.chat_id;
 if(!chatId){const r=await apiPost(`/admin/users/${driverId}/support-chat`,{message:`Tu Waybill del viaje #${tripId}.`},{retry:{maxAttempts:1}});chatId=r&&r.chat_id}
 if(!chatId)throw new Error("No se pudo abrir su chat de soporte.");
 const h=await authHeaders();delete h["Content-Type"];
 const fd=new FormData();fd.append("file",new File([blob],`waybill-${tripId}.pdf`,{type:"application/pdf"}));
 const res=await fetch(`${apiBase}/support/chats/${chatId}/attachments/dispatch`,{credentials:"same-origin",method:"POST",headers:h,body:fd});
 if(res.status<200||res.status>=300){let d=null;try{d=await res.json()}catch{}throw new Error(d&&typeof d.detail==="string"?d.detail:`No se pudo enviar (${res.status})`)}
 return chatId;
}
function WaybillDialog({tripId,driverId,onClose}){
 ensureShareCss();
 const[w,setW]=React.useState(null),[err,setErr]=React.useState(null),[now,setNow]=React.useState(()=>new Date()),[sending,setSending]=React.useState(false),[msg,setMsg]=React.useState(null);
 React.useEffect(()=>{let live=true;apiGet(`/admin/trips/${tripId}/waybill`,{retry:{maxAttempts:2}}).then(r=>{if(live)setW(r)}).catch(e=>{if(live)setErr((e&&e.message)||"No se pudo cargar la Waybill.")});return()=>{live=false}},[tripId]);
 React.useEffect(()=>{const t=setInterval(()=>setNow(new Date()),1000);return()=>clearInterval(t)},[]);
 React.useEffect(()=>{const k=e=>{if(e.key==="Escape"&&!sending)onClose()};window.addEventListener("keydown",k);return()=>window.removeEventListener("keydown",k)},[onClose,sending]);
 const download=()=>{if(!w)return;const url=URL.createObjectURL(waybillPdf(w,tripId,wbIssued(new Date())));const a=document.createElement("a");a.href=url;a.download=`waybill-${tripId}.pdf`;document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),4000)};
 const send=async()=>{if(!w||!driverId||sending)return;setSending(true);setMsg(null);
  try{await sendToSupportChat(driverId,tripId,waybillPdf(w,tripId,wbIssued(new Date())));setMsg({ok:true,text:"Enviada: está en su chat de soporte."})}catch(e){setMsg({ok:false,text:(e&&e.message)||"No se pudo enviar."})}finally{setSending(false)}};
 return el("div",{className:"tp-ov",onMouseDown:e=>{if(e.target===e.currentTarget&&!sending)onClose()}},
  el("div",{className:"tp-wb",role:"dialog","aria-modal":"true","aria-label":"Waybill"},
   el("div",{className:"tp-wb-bar"},el("b",null,"Cruise in Ride"),el("span",null,`Viaje #${tripId}`),el("button",{type:"button","aria-label":"Cerrar",onClick:onClose},"×")),
   el("div",{className:"tp-wb-body"},
    el("h5",null,"Waybill"),
    el("div",{className:"tp-wb-live"},`Issued ${wbIssued(now)}`),
    err?el("div",{className:"tp-wb-msg bad",style:{padding:0}},err):!w?el("div",{className:"tp-wb-live"},"Cargando…"):
    J.jsx(React.Fragment,{children:wbFields(w).map(([k,v])=>el("div",{key:k,className:"tp-wb-f"},el("div",{className:"k"},k),el("div",{className:"v"},v)))})),
   el("div",{className:"tp-wb-btns"},
    el("button",{type:"button",className:"p",disabled:!w,onClick:download},"Descargar PDF"),
    el("button",{type:"button",disabled:!w||!driverId||sending,title:driverId?"":"Este viaje no tiene conductor",onClick:send},sending?"Enviando…":"Enviar al conductor")),
   msg?el("div",{className:"tp-wb-msg"+(msg.ok?"":" bad")},msg.text):null));
}
function WaybillButton({tripId,driverId}){
 const[open,setOpen]=React.useState(false);
 ensureShareCss();
 if(!(tripId>0))return null;
 return J.jsxs(React.Fragment,{children:[
  el("button",{type:"button",className:"tp-wbbtn",onClick:()=>setOpen(true)},"📄 Waybill"),
  open?el(WaybillDialog,{tripId,driverId,onClose:()=>setOpen(false)}):null]});
}

export{WaybillCard,WaybillButton};
