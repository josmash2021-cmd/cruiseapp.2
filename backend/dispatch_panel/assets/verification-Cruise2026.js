/*! guard-pin panel_verification_queue: Verificación (dueño 2026-11-18, dibujo https://claude.ai/artifact/3PRGKiMqbLtYVhYC8DdG5H; rediseño 2026-12-14 = dibujo panel_redesign/verificacion) - chunk escrito a mano, sin fuente React (CLAUDE.md #30). Tres columnas: cola con foto y días esperando (más viejos primero, rojo > 24 h, dorado > 12 h) · visor del documento (identificación y selfie lado a lado, zoom, mover, girar, brillo, lupa, pantalla completa, original) con los datos de la persona · "Revisa" (1-4), Aprobar / Rechazar… / Saltar, motivos rápidos y "Aprobar sin ID" (solo pasajeros, #101); al decidir pasa sola a la siguiente. Teclas: A aprobar, R rechazar, S saltar, J/K siguiente/anterior, + − zoom, L lupa, / buscar (nunca escribiendo en un campo ni con un diálogo abierto). Datos: la MISMA cola en vivo de la página de antes (aA = Firestore verifications/clients/drivers + GET /admin/verifications), GET /admin/users/{id} por persona, GET /admin/verifications?user_id=&include_ocr=true (lo que la app leyó del ID, solo esa persona) y GET /admin/face-checks/pending. Las decisiones son las MISMAS llamadas de index-jhlVlbS1.js (copiadas abajo tal cual: /auth/dispatch-approve|reject|waitlist|unwaitlist para conductores, PATCH /admin/verifications/{id} para pasajeros, el espejo Firestore). Si este chunk falla se ve la página de antes (VerificacionScreen). */
import{r as React,j as J,y as useNavigate}from"./vendor-react-DprhJQz-.js";
import{aw as ee,Y as Ge,L as B,G as V,X as fe,a8 as ge,e as U,ak as A,ax as je,ay as Ye,az as Xe,al as Q,ao as O,ap as F,aq as Qe,F as y,W as Ze,aA as qe}from"./index-CuQT_62K.js";
import{h as K,j as E,x as ra,e as G,f as la,d as oa,r as ca}from"./vendor-firebase-BR3GpBd7.js";
import{j as da,e as ua,h as pa,f as fa,approveFaceCheck,rejectFaceCheck}from"./users-DWu98l86.js";
import{u as ma}from"./ReAuthDialog-Dt3690jy.js";
import{Modal,CallModal,ensureCss as ensureProfileCss}from"./user-profile-Cruise2026.js";

// ── Copied VERBATIM from index-jhlVlbS1.js (the old Verificación page):
// lookup of the request, the verdict calls + Firestore mirror, the photo
// URL resolver and the document helpers. Keep in step with that chunk.
async function ha(e){const t=await K(E(U,"verifications",e));if(t.exists())return{data:t.data()??{},sourceCollection:"verifications"};const s=await K(E(U,"drivers",e));if(s.exists()){const n=s.data()??{};return{data:{role:"driver",userId:A(n.sqliteId)??0,firstName:n.firstName??n.first_name,lastName:n.lastName??n.last_name,email:n.email,phone:n.phone,profilePhotoUrl:n.profilePhotoUrl??n.photoUrl??n.photo_url},sourceCollection:"drivers"}}const i=await K(E(U,"clients",e));if(i.exists()){const n=i.data()??{};return{data:{role:"rider",userId:A(n.sqliteId)??0,firstName:n.firstName??n.first_name,lastName:n.lastName??n.last_name,email:n.email,phone:n.phone,profilePhotoUrl:n.profilePhotoUrl??n.photoUrl??n.photo_url},sourceCollection:"clients"}}return null}function xa(e,t){const s=A(t.userId)??0;if(s>0)return s;const i=/^sql_(\d+)$/.exec(e);return i!==null?A(i[1])??0:0}async function se(e){const{docId:t,userId:s,role:i,action:n}=e,r=e.reason??"",c=n==="approve",f=n==="approve"?"approved":n==="reject"?"rejected":n==="unwaitlist"?"pending":"waitlist",m={status:f,driver_status:f,approvalStatus:f,verificationStatus:f,isVerified:c,isApproved:c,reason:n==="reject"?r:null,verificationReason:n==="reject"?r:null,reviewedAt:G(),updated_at:G(),lastUpdated:G()},x=e.identity??{},u=p=>{const h=x[p];return typeof h=="string"&&h!==""?h:null},v=ra(U);if(s>0&&v.set(E(U,"verifications",`sql_${s}`),{...m,userId:s,...i!==""?{role:i}:{},...u("firstName")!==null?{firstName:u("firstName")}:{},...u("lastName")!==null?{lastName:u("lastName")}:{},...u("email")!==null?{email:u("email")}:{},...u("phone")!==null?{phone:u("phone")}:{}},{merge:!0}),t!==`sql_${s}`&&e.identitySourceCollection!==void 0)if(e.identitySourceCollection==="verifications")v.set(E(U,"verifications",t),{...m,...s>0?{userId:s}:{},...i!==""?{role:i}:{}},{merge:!0});else{const{status:p,...h}=m;v.set(E(U,e.identitySourceCollection,t),h,{merge:!0})}try{return await v.commit(),[]}catch(p){return[`El veredicto SÍ quedó aplicado en el servidor, pero no se pudo actualizar la ficha en Firestore: ${p}`]}}async function va(e,t,s=""){const i=/^sql_(\d+)$/.exec(e),n=i!==null?A(i[1])??0:0;return n<=0?null:(t==="waitlist"?await B(`/auth/dispatch-waitlist/${n}`):t==="unwaitlist"?await B(`/auth/dispatch-unwaitlist/${n}`):await ge(`/admin/verifications/${n}`,{action:t,reason:s}),ee.invalidate(),se({docId:e,userId:n,role:"",action:t,reason:s}))}async function ga(e,t,s,i=""){const n=typeof t.data.role=="string"?t.data.role:"rider",r=await se({docId:e,userId:0,role:n,action:s,reason:i,identity:t.data,identitySourceCollection:t.sourceCollection});if(r.length>0)throw new Error(r[0]);return["Registro sin id de backend: el veredicto solo se escribió en Firestore; el servidor no pudo enterarse."]}async function ne(e,t,s){const i=await ha(e);if(i===null){const f=await va(e,t,s);if(f!==null)return f;throw new fe(0,`No se encontró la solicitud ${e} ni una cuenta de backend para ella.`)}const n=i.data,r=typeof n.role=="string"?n.role:"rider",c=xa(e,n);if(c<=0)return ga(e,i,t,s);if(r==="driver")t==="approve"?await B(`/auth/dispatch-approve/${c}`):t==="waitlist"?await B(`/auth/dispatch-waitlist/${c}`):t==="unwaitlist"?await B(`/auth/dispatch-unwaitlist/${c}`):await B(`/auth/dispatch-reject/${c}`,{reason:s});else{if(t==="waitlist"||t==="unwaitlist")throw new fe(0,"La lista de espera solo aplica a drivers.");await ge(`/admin/verifications/${c}`,{action:t,reason:s})}return ee.invalidate(),se({docId:e,userId:c,role:r,action:t,reason:s,identity:n,identitySourceCollection:i.sourceCollection})}async function Se(e){try{return await ne(e,"approve","")}catch(t){throw V("No se pudo aprobar la verificación. Reintenta.",()=>void Se(e)),t}}async function ke(e,t){try{return await ne(e,"reject",t)}catch(s){throw V("No se pudo rechazar la verificación. Reintenta.",()=>void ke(e,t)),s}}async function Ce(e){try{return await ne(e,"waitlist","")}catch(t){throw V("No se pudo pasar a lista de espera. Reintenta.",()=>void Ce(e)),t}}async function unwaitlistMut(e){try{return await ne(e,"unwaitlist","")}catch(t){throw V("No se pudo quitar de la lista de espera. Reintenta.",()=>void unwaitlistMut(e)),t}}async function ja(){await Promise.all([ee.invalidate(),Ge.invalidate()])}async function ba(){await B("/admin/backfill-approved")}const ya={all:"Todos",pending:"Pendientes",approved:"Aprobados",rejected:"Rechazados",waitlist:"Lista de espera"},Na={"":"Todos",rider:"Riders",driver:"Drivers"};function wa(e,t){return t===""?[...e]:e.filter(s=>s.role===t)}function Sa(e){let t=0,s=0,i=0,n=0;for(const r of e)r.status==="pending"?t++:r.status==="approved"?s++:r.status==="rejected"?i++:r.status==="waitlist"&&n++;return{all:e.length,pending:t,approved:s,rejected:i,waitlist:n}}function ka(e,t,s){let i=e;t!=="all"&&(i=i.filter(r=>r.status===t));const n=s.trim().toLowerCase();return n!==""&&(i=i.filter(r=>{var c;return je(r).toLowerCase().includes(n)||r.phone.includes(n)||(((c=r.email)==null?void 0:c.toLowerCase().includes(n))??!1)})),[...i]}function Re(e){return e==="driver"?"Driver":"Rider"}function L(e){switch(e){case"license":case"driver_license":case"drivers_license":return"Licencia de conducir";case"passport":return"Pasaporte";case"id_card":return"Identificación oficial";case"insurance":return"Seguro del auto";case"registration":case"vehicle_registration":return"Registro del vehículo";case"vehicle_inspection":return"Inspección del vehículo";case"background_check":return"Chequeo de antecedentes";case"profile_photo":return"Foto de perfil";default:{const t=e.replaceAll("_"," ").trim();return t===""?"Documento":t}}}function D(e){const t=je(e);return t!==""?t:e.phone!==""?e.phone:e.email!==null&&e.email!==""?e.email:`Sin nombre · ${e.docId}`}function Ca(e){const t=e.userId>0?`sql_${e.userId}`:e.docId;return`/personas/${e.role}/${t}`}function Ra(e){if(!Ye(e))return null;if(Xe(e))return`Solo en el backend · #${e.userId}`;const t=e.userId>0?` · backend #${e.userId}`:" · sin id de backend";return`Sin solicitud · ${e.sourceCollection}/${e.docId}${t}`}function Ia(e){const t=e.substring(5),s=t.indexOf("/");if(s<=0)return e;const i=t.substring(0,s),n=encodeURIComponent(t.substring(s+1));return`https://firebasestorage.googleapis.com/v0/b/${i}/o/${n}?alt=media`}function Pa(e){if(e==="")return e;if(e.startsWith("gs://"))return Ia(e);if(e.startsWith("https://"))return e;if(e.startsWith("http://")){try{const t=new URL(e),s=t.hostname;if(s==="localhost"||s==="127.0.0.1"||s==="10.0.2.2"||s.startsWith("192.168.")||s.startsWith("172.")||/^10\.\d+\./.test(s))return`${Q}${t.pathname}${t.search}`}catch{}return e}return`${Q}${e}`}function S(e){return e.startsWith("gs://")||e.startsWith("http://")||e.startsWith("https://")?Pa(e):`${Q}${e}`}function $e(e){return S(e)}function ie(e){const t=[];return e.profilePhotoUrl!==null&&t.push(S(e.profilePhotoUrl)),e.selfieUrl!==null&&t.push(S(e.selfieUrl)),t}function Ua(e){return/\.(mp4|webm|mov)(\?|#|$)/i.test(e)}function _a(e){const t=[];return e.licenseFrontUrl!==null&&t.push({label:"Licencia (frente)",url:S(e.licenseFrontUrl)}),e.licenseBackUrl!==null&&t.push({label:"Licencia (atrás)",url:S(e.licenseBackUrl)}),e.insuranceUrl!==null&&t.push({label:"Seguro del auto",url:S(e.insuranceUrl)}),e.registrationUrl!==null&&t.push({label:"Tarjeta de circulación",url:S(e.registrationUrl)}),e.idPhotoUrl!==null&&e.licenseFrontUrl===null&&t.push({label:`Documento ${L(e.idDocumentType)}`,url:S(e.idPhotoUrl)}),e.selfieUrl!==null&&t.push({label:"Selfie biométrica",url:S(e.selfieUrl)}),t}function za(e){return e.verificationVideoUrl!==null?S(e.verificationVideoUrl):null}function Ea(e){const t=i=>{const n=e[i];if(n==null)return null;const r=String(n).trim();return r===""?null:r};return{car:[t("year"),t("make"),t("model")].filter(i=>i!==null).join(" "),type:t("type"),color:t("color"),plate:t("plate")}}function La(e){return e.ssnMasked!==null&&e.ssnMasked!==""?e.ssnMasked:e.ssnLast4!==null&&e.ssnLast4!==""?`***-**-${e.ssnLast4}`:"***-**-****"}function Va(e){return O(e.ssn)??O(e.ssn_full)}function Da(e){return e.trim()===""?"Ingrese un motivo de rechazo":null}function Ta(e,t){return e.filter(s=>s.userId>0&&!t.has(s.userId)).map(s=>s.id)}function Fa(e,t){return t===e?`${t} ficha${t===1?"":"s"} huérfana${t===1?"":"s"} eliminada${t===1?"":"s"}`:`Se eliminaron ${t} de ${e}; el resto falló`}function Ba(e){return{id:A(e.id)??0,docType:F(e.doc_type),status:O(e.status)??"pending",filePath:O(e.file_path),vehicleId:A(e.vehicle_id)}}function Oa(e){const t=F(e.year),s=F(e.make),i=F(e.model);return{id:A(e.id)??0,label:[t,s,i].filter(n=>n.trim()!=="").join(" ").trim(),plate:F(e.plate),approvalStatus:O(e.approval_status)??"pending",isActive:e.is_active===!0}}function Wa(e){return e.filter(t=>t.vehicleId===null)}function Ha(e,t){return e.filter(s=>s.vehicleId===t)}const Ma=new Set(["drivers_license","driver_license","license"]),Ka=new Set(["insurance"]),Ga=new Set(["registration","vehicle_registration"]);function re(e,t){const s=t.docType.toLowerCase().replace(/[\s-]/g,"_"),i=[];Ma.has(s)?(e.licenseFrontUrl!==null&&i.push({label:"Licencia (frente)",url:S(e.licenseFrontUrl)}),e.licenseBackUrl!==null&&i.push({label:"Licencia (atrás)",url:S(e.licenseBackUrl)})):Ka.has(s)?e.insuranceUrl!==null&&i.push({label:"Seguro del auto",url:S(e.insuranceUrl)}):Ga.has(s)&&e.registrationUrl!==null&&i.push({label:"Tarjeta de circulación",url:S(e.registrationUrl)});const n=t.filePath!==null&&t.filePath!==""?$e(t.filePath):null;return n!==null&&!i.some(r=>r.url===n)&&i.push({label:L(t.docType),url:n}),i}function Ya(e,t){const s=new Set;for(const i of t)for(const n of re(e,i))s.add(n.url);return s}async function it(){const e=await Ze("/admin/users",{query:{limit:500}}),t=new Set;if(Array.isArray(e))for(const i of e){const n=A(i.id);n!==null&&t.add(n)}if(t.size===0)throw new Error("El backend devolvió 0 usuarios; no se limpia nada.");const s=await la(oa(U,"verifications"));return Ta(s.docs.map(i=>({id:i.id,userId:A(i.data().userId)??0})),t)}async function rt(e){return(await Promise.allSettled(e.map(s=>ca(E(U,"verifications",s))))).filter(s=>s.status==="fulfilled").length}

function el(type,props,...kids){
 const p=Object.assign({},props||{});const key=p.key;delete p.key;
 const c=kids.filter(k=>k!==undefined);
 if(c.length===1)p.children=c[0];else if(c.length>1)p.children=c;
 return c.length>1?J.jsxs(type,p,key):J.jsx(type,p,key);
}

const CSS=`
.vq-page{display:flex;flex-direction:column;gap:12px;color:#e9e9ee;min-width:0;font-family:Inter,system-ui,-apple-system,"Segoe UI",sans-serif;font-size:14px;line-height:1.45}
.vq-page *{box-sizing:border-box}
.vq-top{display:flex;align-items:flex-end;justify-content:space-between;gap:12px 16px;flex-wrap:wrap}
.vq-top h1{margin:0;font-size:26px;font-weight:800;line-height:1.15;letter-spacing:-.01em;color:#fff}
.vq-sub{margin-top:3px;font-size:13.5px;color:#8b8b96}
.vq-sub b{font-weight:700;color:#fff}
.vq-sub b.hot{color:#FF7B72}
.vq-tr{display:flex;gap:10px;align-items:center;flex-wrap:wrap}
.vq-prog{display:flex;align-items:center;gap:14px;background:#14141a;border:1px solid #1f1f27;border-radius:14px;padding:7px 14px;font-size:13px;line-height:1.35}
.vq-prog b{font-weight:700;color:#fff}
.vq-prog small{display:block;color:#8b8b96;font-size:12px}
.vq-meter{width:160px;height:6px;border-radius:4px;background:#26262f;overflow:hidden;flex:none}
.vq-meter i{display:block;height:100%;background:#34C759;border-radius:4px;min-width:6px}
.vq-search{display:flex;align-items:center;gap:8px;height:38px;padding:0 10px 0 12px;border-radius:11px;background:#121218;border:1px solid #22222a;width:240px;max-width:100%;color:#6f6f7a;cursor:text}
.vq-search:focus-within{border-color:rgba(232,197,71,.45)}
.vq-search input{flex:1;min-width:0;background:transparent;border:0;outline:0;color:#e9e9ee;font-family:inherit;font-size:13px}
.vq-search input::placeholder{color:#6f6f7a}
.vq-kbd{display:inline-flex;align-items:center;justify-content:center;min-width:18px;height:18px;padding:0 5px;font:600 10.5px/1 Inter,system-ui,sans-serif;color:#a3a3b0;background:#1d1d25;border:1px solid #2c2c36;border-bottom-width:2px;border-radius:5px;flex:none}
.vq-btn{height:38px;padding:0 14px;border-radius:11px;border:1px solid #2a2a33;background:#16161c;color:#e9e9ee;font-family:inherit;font-size:13px;font-weight:700;display:inline-flex;align-items:center;justify-content:center;gap:7px;cursor:pointer;white-space:nowrap;text-decoration:none}
.vq-btn:hover{background:#1d1d25}
.vq-btn[disabled]{opacity:.45;cursor:default}
.vq-btn.sm{height:32px;padding:0 10px;font-size:12px;border-radius:9px}
.vq-btn.lg{height:44px;font-size:14px}
.vq-btn.wide{width:100%}
.vq-btn.gold{background:#E8C547;border-color:#E8C547;color:#16130a}
.vq-btn.gold:hover{background:#F2D46A}
.vq-btn.red{background:rgba(255,69,58,.12);color:#FF6B61;border-color:rgba(255,69,58,.33)}
.vq-btn.red:hover{background:rgba(255,69,58,.2)}
.vq-btn .vq-kbd{margin-left:4px}
.vq-btn.gold .vq-kbd,.vq-btn.red .vq-kbd{background:rgba(0,0,0,.12);border-color:rgba(0,0,0,.2);color:inherit}
.vq-ico{width:32px;height:32px;border-radius:9px;border:1px solid #2a2a33;background:#17171e;display:inline-flex;align-items:center;justify-content:center;color:#cfcfd8;cursor:pointer;padding:0;flex:none}
.vq-ico:hover{background:#1f1f27}
.vq-ico[disabled]{opacity:.4;cursor:default}
.vq-filters{display:flex;gap:8px;align-items:center;flex-wrap:wrap}
.vq-seg{display:inline-flex;background:#121218;border:1px solid #22222a;border-radius:12px;padding:3px;gap:2px;flex-wrap:wrap;max-width:100%}
.vq-seg button{height:32px;padding:0 11px;border-radius:9px;border:0;background:transparent;font-family:inherit;font-weight:600;color:#a3a3b0;font-size:13px;white-space:nowrap;cursor:pointer}
.vq-seg button:hover{color:#fff}
.vq-seg button.on{background:#26262f;color:#fff;box-shadow:inset 0 1px 0 rgba(255,255,255,.06)}
.vq-seg em{font-style:normal;color:#6f6f7a;font-weight:600;margin-left:5px}
.vq-seg button.on em{color:#E8C547}
.vq-dd{position:relative;display:inline-flex;align-items:center;gap:8px;height:40px;padding:0 12px;border-radius:12px;background:#121218;border:1px solid #22222a;font-size:13px;font-weight:600;color:#e9e9ee;white-space:nowrap}
.vq-dd.on{border-color:rgba(232,197,71,.45);color:#E8C547}
.vq-dd select{position:absolute;inset:0;width:100%;height:100%;opacity:0;cursor:pointer;font:inherit}
.vq-dd option{background:#1C1C24;color:#F4F4F5}
.vq-dd svg{color:#7d7d88}
.vq-grid{display:grid;gap:14px;min-height:0}
.vq-contents{display:contents}
.vq-hide{display:none!important}
.vq-panel{background:#14141a;border:1px solid #1f1f27;border-radius:18px;overflow:hidden;display:flex;flex-direction:column;min-height:0;min-width:0}
.vq-span{grid-column:2/-1}
.vq-narrow .vq-span{grid-column:1/-1}
.vq-mid .vq-qp{grid-row:1/span 2;align-self:start;position:sticky;top:12px;max-height:calc(100vh - 120px)}
.vq-qh{display:flex;justify-content:space-between;align-items:center;gap:8px;padding:12px 14px 8px;font-size:10.5px;letter-spacing:.08em;color:#7d7d88;font-weight:800;flex:none}
.vq-qh span:last-child{letter-spacing:.02em;white-space:nowrap}
.vq-ql{flex:1 1 auto;min-height:0;overflow:auto;padding-bottom:8px}
.vq-qi{display:flex;gap:10px;align-items:center;padding:8px 10px;margin:0 6px 2px;width:calc(100% - 12px);border-radius:12px;border:0;background:transparent;text-align:left;color:#e9e9ee;font-family:inherit;cursor:pointer}
.vq-qi:hover{background:#1a1a21}
.vq-qi.on{background:linear-gradient(90deg,#2a2412,#1a1813);box-shadow:inset 0 0 0 1px rgba(232,197,71,.4)}
.vq-qi .n{font-weight:700;font-size:13px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;min-width:0}
.vq-qi .s{font-size:11.5px;color:#8b8b96;white-space:nowrap;display:flex;gap:5px;align-items:center;min-width:0;overflow:hidden;margin-top:2px}
.vq-qi .s span:last-child{overflow:hidden;text-overflow:ellipsis}
.vq-w{margin-left:auto;font-size:11px;font-weight:800;border-radius:8px;padding:2px 7px;white-space:nowrap;flex:none}
.vq-w.red{color:#FF7B72;background:rgba(255,69,58,.13)}
.vq-w.gold{color:#FFB25B;background:rgba(255,159,10,.12)}
.vq-w.gray{color:#a3a3b0;background:rgba(255,255,255,.05)}
.vq-w.green{color:#5BD879;background:rgba(52,199,89,.12)}
.vq-w.blue{color:#9fc0ff;background:rgba(59,130,246,.13)}
.vq-rl{font-size:9.5px;font-weight:800;border-radius:5px;padding:1px 5px;letter-spacing:.02em;flex:none}
.vq-rl.r{color:#9fc0ff;background:rgba(59,130,246,.13)}
.vq-rl.d{color:#E8C547;background:rgba(232,197,71,.13)}
.vq-av{width:36px;height:36px;border-radius:50%;flex:none;overflow:hidden;background:#3a2f45;color:#e0d0ff;display:inline-flex;align-items:center;justify-content:center;font-size:12.5px;font-weight:800}
.vq-av img{width:100%;height:100%;object-fit:cover;display:block}
.vq-av.lg{width:46px;height:46px;font-size:15px;box-shadow:0 0 0 2px #14141a,0 0 0 4px #E8C547}
.vq-cut{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;min-width:0}
.vq-mut{color:#8b8b96}
.vq-view{overflow:auto;padding-bottom:16px;container-type:inline-size}
.vq-view>*,.vq-rp>*{flex:none}
.vq-vh{display:flex;gap:12px;align-items:center;padding:14px 16px 10px;flex-wrap:wrap}
.vq-vh .n{font-size:18px;font-weight:800;display:flex;gap:8px;align-items:center;min-width:0;color:#fff}
.vq-vh .s{font-size:12.5px;color:#8b8b96;margin-top:2px}
.vq-back{padding:12px 16px 0}
.vq-docs{display:flex;gap:8px;padding:0 16px 10px;align-items:center;flex-wrap:wrap}
.vq-doc{display:flex;gap:9px;align-items:center;border:1px solid #2a2a33;border-radius:12px;padding:6px 10px 6px 6px;background:#16161c;font-size:12.5px;font-weight:700;color:#e9e9ee;font-family:inherit;cursor:pointer;text-align:left;flex:none;line-height:1.3}
.vq-doc:hover{background:#1c1c23}
.vq-doc.on{border-color:rgba(232,197,71,.6);background:#1f1b10}
.vq-doc .th{width:40px;height:30px;border-radius:7px;overflow:hidden;background:#222;display:flex;align-items:center;justify-content:center;color:#cfd8e2;flex:none}
.vq-doc .th img{width:100%;height:100%;object-fit:cover;display:block}
.vq-doc small{display:block;font-size:11px;font-weight:600}
.vq-page .ok{color:#5BD879}.vq-page .bad{color:#FF7B72}.vq-page .warn{color:#E8C547}
.vq-pair{margin-left:auto;flex:none;display:inline-flex;gap:6px;align-items:center;font-size:12px;color:#8b8b96;background:transparent;border:0;font-family:inherit;cursor:pointer;padding:6px 4px;white-space:nowrap}
.vq-pair.on svg{color:#E8C547}
.vq-stage{margin:0 16px;border-radius:16px;position:relative;overflow:hidden;background:radial-gradient(ellipse at 40% 35%,#2a2a33,#121217 70%);border:1px solid #23232b;display:grid;grid-template-columns:minmax(0,1fr);gap:12px;padding:14px;height:clamp(300px,calc(100vh - 520px),620px)}
.vq-stage.two{grid-template-columns:minmax(0,1.55fr) minmax(0,1fr)}
.vq-stage.short{height:180px}
.vq-mid .vq-stage,.vq-narrow .vq-stage{height:clamp(280px,58vh,560px)}
.vq-stage:fullscreen{margin:0;border-radius:0;height:100vh}
.vq-pane{position:relative;border-radius:12px;overflow:hidden;background:#0d0d11;border:1px solid #2a2a33;min-height:0}
.vq-stage.two .vq-pane.act{border-color:rgba(232,197,71,.5)}
.vq-pane.pan{cursor:grab;touch-action:none}
.vq-pane .cap{position:absolute;left:10px;top:10px;font-size:10.5px;letter-spacing:.07em;font-weight:800;color:#e9e9ee;background:rgba(11,11,15,.8);border:1px solid rgba(255,255,255,.1);border-radius:7px;padding:3px 7px;z-index:3;max-width:calc(100% - 20px);white-space:nowrap;overflow:hidden;text-overflow:ellipsis;pointer-events:none}
.vq-pane .cap small{color:#a3a3b0;letter-spacing:0;font-weight:600;font-size:10.5px}
.vq-pane img.doc,.vq-pane video{position:absolute;inset:0;width:100%;height:100%;object-fit:contain;transform-origin:center center;user-select:none;-webkit-user-drag:none}
.vq-pane img.fill{position:absolute;inset:-24px;width:calc(100% + 48px);height:calc(100% + 48px);object-fit:cover;filter:blur(22px) brightness(.42) saturate(.9);pointer-events:none;user-select:none}
.vq-pane .msg{position:absolute;inset:0;display:flex;flex-direction:column;gap:8px;align-items:center;justify-content:center;text-align:center;padding:16px;color:#8b8b96;font-size:13px}
.vq-loupe{position:absolute;width:150px;height:150px;border-radius:50%;overflow:hidden;border:3px solid #E8C547;box-shadow:0 10px 30px rgba(0,0,0,.8),0 0 0 6px rgba(232,197,71,.15);z-index:4;pointer-events:none;background:#0d0d11}
.vq-loupe>div{position:absolute}
.vq-tools{position:absolute;left:50%;bottom:24px;transform:translateX(-50%);display:flex;gap:4px;align-items:center;background:rgba(15,15,21,.82);backdrop-filter:blur(14px);-webkit-backdrop-filter:blur(14px);border:1px solid rgba(255,255,255,.09);border-radius:12px;padding:4px;z-index:5;box-shadow:0 10px 30px rgba(0,0,0,.6)}
.vq-tools button,.vq-tools a{height:30px;min-width:30px;border-radius:8px;display:inline-flex;align-items:center;justify-content:center;color:#d4d4dc;font:700 12px/1 Inter,system-ui,sans-serif;padding:0 6px;border:0;background:transparent;cursor:pointer;text-decoration:none}
.vq-tools button:hover,.vq-tools a:hover{background:rgba(255,255,255,.08)}
.vq-tools button.on{background:rgba(255,255,255,.08)}
.vq-tools button.pct{min-width:52px}
.vq-tools button[disabled]{opacity:.35;cursor:default}
.vq-tools .sep{width:1px;height:18px;background:rgba(255,255,255,.12);margin:0 2px;flex:none}
.vq-caprow{display:flex;align-items:center;gap:8px;flex-wrap:wrap;margin:8px 16px 0;font-size:12.5px;color:#8b8b96}
.vq-caprow>span{flex:1 1 200px;min-width:0}
.vq-ocr{margin:8px 16px 0;display:flex;gap:10px;align-items:flex-start;font-size:12.5px;color:#cfcfd8;background:rgba(52,199,89,.07);border:1px solid rgba(52,199,89,.2);border-radius:11px;padding:7px 10px}
.vq-ocr.no{background:rgba(232,197,71,.07);border-color:rgba(232,197,71,.25)}
.vq-ocr svg{flex:none;margin-top:2px}
.vq-ocr pre{margin:6px 0 0;max-height:150px;overflow:auto;white-space:pre-wrap;word-break:break-word;font:500 11.5px/1.45 ui-monospace,Menlo,Consolas,monospace;color:#c9c9d2}
.vq-link{background:none;border:0;padding:0;color:#E8C547;font-family:inherit;font-size:12.5px;font-weight:700;cursor:pointer}
.vq-data{margin:12px 16px 0;display:grid;grid-template-columns:repeat(4,minmax(0,1fr));gap:8px}
.vq-data>div{background:rgba(255,255,255,.024);border:1px solid rgba(255,255,255,.05);border-radius:11px;padding:7px 10px;font-size:11px;color:#7d7d88;min-width:0}
.vq-data b{display:block;color:#e9e9ee;font-size:12.5px;font-weight:700;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.vq-data b.ok{color:#5BD879}.vq-data b.bad{color:#FF7B72}.vq-data b.warn{color:#E8C547}
.vq-data b.wrap{white-space:normal;display:flex;gap:8px;align-items:center;flex-wrap:wrap}
.vq-data .x2{grid-column:span 2}
@container (max-width:640px){.vq-data{grid-template-columns:repeat(2,minmax(0,1fr))}}
@container (max-width:600px){.vq-stage.two{grid-template-columns:minmax(0,1.25fr) minmax(0,1fr);gap:8px;padding:10px}.vq-vh{flex-wrap:nowrap}.vq-vh .t{display:none}.vq-vh .n{flex-wrap:wrap;row-gap:4px}.vq-vh .vq-btn.sm{width:32px;padding:0}.vq-vh .s{white-space:nowrap}}
@container (max-width:420px){.vq-stage.two{grid-template-columns:minmax(0,1fr)}}
.vq-ssn{font-family:ui-monospace,Menlo,Consolas,monospace;letter-spacing:.08em}
.vq-sec{margin:14px 16px 0}
.vq-cap{font-size:10.5px;letter-spacing:.08em;color:#7d7d88;font-weight:800;margin-bottom:8px;display:flex;justify-content:space-between;align-items:center;gap:8px}
.vq-cap .cnt{letter-spacing:0;font-weight:600}
.vq-veh{display:flex;align-items:center;gap:10px;flex-wrap:wrap;padding:9px 12px;border-radius:12px;background:#16161c;border:1px solid #23232b;margin-bottom:6px}
.vq-veh.on{border-color:rgba(232,197,71,.45)}
.vq-plate{display:inline-flex;align-items:center;height:20px;padding:0 6px;border-radius:4px;background:#F4F4F5;color:#14141A;font-size:11px;font-weight:800;letter-spacing:.05em}
.vq-note{margin:0 16px 10px;padding:9px 12px;border-radius:11px;font-size:12.5px;line-height:1.4}
.vq-note.warn{background:rgba(232,197,71,.08);color:#E8C547;border:1px solid rgba(232,197,71,.25)}
.vq-note.err{background:rgba(255,69,58,.08);color:#FFB4B6;border:1px solid rgba(255,69,58,.25)}
.vq-rp{padding:14px;overflow:auto}
.vq-ck{display:flex;gap:10px;align-items:center;padding:8px 10px;border-radius:11px;border:1px solid #23232b;margin-bottom:6px;font-size:13px;width:100%;background:transparent;color:#e9e9ee;font-family:inherit;text-align:left;cursor:pointer;line-height:1.3}
.vq-ck:hover{background:#18181f}
.vq-ck .b{width:18px;height:18px;border-radius:6px;border:2px solid #4a4a55;display:flex;align-items:center;justify-content:center;flex:none;color:#052}
.vq-ck.on{border-color:rgba(52,199,89,.2);background:rgba(52,199,89,.05)}
.vq-ck.on .b{background:#34C759;border-color:#34C759}
.vq-ck .vq-kbd{margin-left:auto}
.vq-mid .vq-cks{display:grid;grid-template-columns:repeat(2,minmax(0,1fr));column-gap:6px}
.vq-dec{margin-top:12px;display:flex;flex-direction:column;gap:8px}
.vq-dec .row{display:flex;gap:8px}
.vq-dec .row .vq-btn{flex:1 1 0;min-width:0}
.vq-reasons{display:flex;flex-wrap:wrap;gap:6px;margin-top:2px}
.vq-reasons button{font-size:11.5px;font-weight:600;color:#d4d4dc;border:1px solid #2f2f39;border-radius:8px;padding:3px 8px;background:transparent;font-family:inherit;cursor:pointer}
.vq-reasons button:hover{border-color:rgba(255,69,58,.45);color:#FF9A93}
.vq-reasons button[disabled]{opacity:.45;cursor:default}
.vq-noid{border:1px dashed rgba(232,197,71,.4);border-radius:12px;padding:10px;margin-top:10px;background:rgba(232,197,71,.04)}
.vq-noid b{font-size:13px}
.vq-noid p{margin:3px 0 8px;font-size:11.5px;color:#a3a3b0;line-height:1.35}
.vq-done{border-radius:12px;padding:10px 12px;margin-top:12px;font-size:12.5px;line-height:1.4;border:1px solid #23232b;background:#16161c;color:#c9c9d2}
.vq-done b{font-size:13px}
.vq-done.ok b{color:#5BD879}.vq-done.bad b{color:#FF7B72}
.vq-hint{font-size:11.5px;color:#8b8b96;margin-top:10px;display:flex;gap:6px;align-items:center}
.vq-keys{margin-top:12px;border-top:1px solid #1f1f27;padding-top:10px;display:grid;grid-template-columns:1fr 1fr;gap:6px 10px;font-size:11.5px;color:#8b8b96}
.vq-keys span{display:flex;gap:5px;align-items:center;white-space:nowrap}
.vq-narrow .vq-keys,.vq-narrow .vq-btn .vq-kbd,.vq-narrow .vq-ck .vq-kbd,.vq-narrow .vq-search .vq-kbd{display:none}
@media (hover:none){.vq-keys,.vq-btn .vq-kbd,.vq-ck .vq-kbd,.vq-search .vq-kbd{display:none}}
.vq-compact .vq-meter{display:none}
.vq-compact .vq-ck{font-size:12.5px;padding:7px 9px}
.vq-narrow .vq-prog{display:none}
.vq-narrow .vq-tr{width:100%}
.vq-narrow .vq-search{flex:1 1 160px;width:auto}
.vq-narrow .vq-seg{flex-wrap:nowrap;overflow-x:auto;scrollbar-width:none}
.vq-narrow .vq-seg::-webkit-scrollbar{display:none}
.vq-menu{position:absolute;right:0;top:44px;width:270px;padding:6px;background:#1E1E26;border:1px solid rgba(255,255,255,.1);border-radius:14px;box-shadow:0 18px 40px rgba(0,0,0,.45);z-index:20}
.vq-mi{display:flex;flex-direction:column;align-items:flex-start;gap:2px;width:100%;padding:9px 12px;border-radius:10px;border:0;background:transparent;color:#F4F4F5;font-family:inherit;font-size:13.5px;font-weight:600;cursor:pointer;text-align:left}
.vq-mi small{font-size:11.5px;font-weight:500;color:#A1A1AA}
.vq-mi:hover{background:#262630}
.vq-mi[disabled]{opacity:.5;cursor:default}
.vq-skel{height:52px;margin:4px 10px;border-radius:12px;background:#1a1a21}
.vq-empty{padding:30px 18px;color:#8b8b96;font-size:14px;text-align:center;line-height:1.45}
.vq-empty b{display:block;color:#e9e9ee;font-size:15px;margin-bottom:4px}
.vq-chip{height:32px;padding:0 12px;border-radius:999px;border:1px solid rgba(255,255,255,.12);background:transparent;color:#C9C9D0;font-family:inherit;font-size:12.5px;font-weight:600;cursor:pointer;display:inline-flex;align-items:center;gap:6px;white-space:nowrap}
.vq-chip:hover{background:#1d1d25}
.vq-dlg-reasons{display:flex;gap:6px;flex-wrap:wrap}
.vq-light{width:100%;max-height:70vh;object-fit:contain;border-radius:10px;background:#000;display:block}
.up-btn.vq-red{color:#FF9496;border-color:rgba(229,72,77,.45)}
/* phones and tablets (touch): finger-sized targets (40 px), same look */
@media (hover:none),(max-width:759px){
 .vq-seg button,.vq-btn,.vq-btn.sm,.vq-chip{height:40px}
 .vq-search{height:44px}
 .vq-search input{align-self:stretch}
 .vq-ico{width:40px;height:40px;border-radius:11px}
 .vq-vh .vq-btn.sm{width:40px;flex:none}
 .vq-tools button,.vq-tools a{height:40px;min-width:32px}
 .vq-page .vq-ck{padding:11px 10px}
 .vq-reasons button{min-height:36px;padding:3px 10px}
 .vq-pair,.vq-link{position:relative}
 .vq-pair::after,.vq-link::after{content:"";position:absolute;inset:-10px -4px}
}
/* phone: the name keeps its line, the ficha / call / message buttons go under it */
@container (max-width:420px){.vq-vh{flex-wrap:wrap;row-gap:10px}.vq-vh>div:nth-child(2){flex-basis:calc(100% - 80px)}}
`;
function vqCss(){if(typeof document==="undefined"||document.getElementById("vq-css2"))return;const s=document.createElement("style");s.id="vq-css2";s.textContent=CSS;document.head.appendChild(s)}

// ── Small helpers ─────────────────────────────────────────────────────
const VQ_DOW={Sun:"dom",Mon:"lun",Tue:"mar",Wed:"mié",Thu:"jue",Fri:"vie",Sat:"sáb"};
const VQ_MES=["ene","feb","mar","abr","may","jun","jul","ago","sep","oct","nov","dic"];
const VQ_TZ="America/New_York";
function vqDate(v){if(v==null||v==="")return null;const d=v instanceof Date?v:typeof v.toDate=="function"?v.toDate():new Date(v);return d instanceof Date&&!Number.isNaN(d.getTime())?d:null}
function vqParts(d){return Object.fromEntries(new Intl.DateTimeFormat("en-US",{timeZone:VQ_TZ,weekday:"short",year:"numeric",month:"numeric",day:"numeric",hour:"numeric",minute:"2-digit",hour12:!0}).formatToParts(d).map(x=>[x.type,x.value]))}
// "lun 17 nov · 2:41 AM", Miami time, 12 h (owner: "la hora no sea 24h si no 12").
function vqWhen(v){const d=vqDate(v);if(d===null)return"sin fecha";try{const p=vqParts(d);return`${VQ_DOW[p.weekday]||""} ${p.day} ${VQ_MES[(+p.month)-1]||""} · ${p.hour}:${p.minute} ${p.dayPeriod}`.trim()}catch{return d.toLocaleString()}}
// "4 sep" / "4 sep · 10:35 PM" (the year only when it is not this one).
function vqShort(v,time){const d=vqDate(v);if(d===null)return"sin fecha";try{const p=vqParts(d),y0=vqParts(new Date()).year;const day=`${p.day} ${VQ_MES[(+p.month)-1]||""}${p.year!==y0?` ${p.year}`:""}`;return time?`${day} · ${p.hour}:${p.minute} ${p.dayPeriod}`:day}catch{return d.toLocaleDateString()}}
function vqDayKey(ms){try{return new Intl.DateTimeFormat("en-CA",{timeZone:VQ_TZ}).format(new Date(ms))}catch{return new Date(ms).toDateString()}}
function vqAge(v){const d=vqDate(v);return d===null?null:Math.max(0,Date.now()-d.getTime())}
function vqAgeTxt(ms){if(ms===null)return"—";const m=Math.floor(ms/6e4);if(m<60)return`${Math.max(1,m)} min`;const h=Math.floor(m/60);if(h<24)return`${h} h`;const d=Math.floor(h/24);return`${d} día${d===1?"":"s"}`}
// Wait pills: red past 24 h, gold past 12 h (owner rule of the 2026-11-18 page).
function vqTone(ms){if(ms===null)return"gray";const h=ms/36e5;return h>24?"red":h>12?"gold":"gray"}
function vqTs(v,dflt){const d=vqDate(v);return d===null?dflt:d.getTime()}
function vqPhone(p){const d=String(p||"").replace(/\D/g,"");return d.length===11&&d[0]==="1"?`+1 (${d.slice(1,4)}) ${d.slice(4,7)}-${d.slice(7)}`:d.length===10?`(${d.slice(0,3)}) ${d.slice(3,6)}-${d.slice(6)}`:String(p||"")}
function vqInitials(n){const w=String(n||"").trim().split(/\s+/).filter(x=>/^\p{L}/u.test(x));if(w.length===0)return"?";return(w[0][0]+(w.length>1?w[w.length-1][0]:"")).toUpperCase()}
function vqMsg(x){return x instanceof Error?x.message:String(x)}
function vqDob(s){if(!s)return"—";const t=String(s).trim();let y=null,mo=null,da2=null,m;if(m=/^(\d{4})-(\d{1,2})-(\d{1,2})/.exec(t))[y,mo,da2]=[+m[1],+m[2],+m[3]];else if(m=/^(\d{1,2})\/(\d{1,2})\/(\d{4})$/.exec(t))[y,mo,da2]=[+m[3],+m[1],+m[2]];if(y===null)return t;const now=new Date();let age=now.getFullYear()-y;if(now.getMonth()+1<mo||(now.getMonth()+1===mo&&now.getDate()<da2))age--;return`${da2} ${VQ_MES[mo-1]||""} ${y}${age>0&&age<120?` · ${age} años`:""}`}
const VQ_STATUS={pending:["gold","Por revisar"],waitlist:["blue","Lista de espera"],approved:["green","Aprobado"],rejected:["red","Rechazado"]};
const VQ_ACCT={active:["ok","Activa"],approved:["ok","Activa"],blocked:["bad","Bloqueada"],suspended:["bad","Suspendida"],banned:["bad","Bloqueada"],deactivated:["warn","Desactivada"],deleted:["bad","Eliminada"],waitlist:["warn","En lista de espera"],pending:["warn","En revisión"]};
function vqIsVideo(u){return typeof u==="string"&&Ua(u)}
function vqFem(g){return/^(f|female|femenino|femenina|mujer|woman)$/i.test(String(g||"").trim())}
function vqRoleTag(role,g){return role==="driver"?(vqFem(g)?"CONDUCTORA":"CONDUCTOR"):(vqFem(g)?"PASAJERA":"PASAJERO")}
// Queue line: drivers = the six uploads the app asks for; riders = ID and selfie.
function vqSummary(r){if(r.role==="driver"){const n=[r.licenseFrontUrl,r.licenseBackUrl,r.insuranceUrl,r.registrationUrl,r.selfieUrl,r.verificationVideoUrl].filter(x=>x!==null&&x!==void 0&&x!=="").length;return`${n} de 6 docs`}const id=!!(r.idPhotoUrl||r.licenseFrontUrl),s=!!r.selfieUrl;return id&&s?"ID + selfie":id?"solo identificación":s?"solo selfie":"sin documentos"}
function vqHow(r){const rs=String(r.registration_source||"").toLowerCase(),src=rs==="web"?"La web":rs==="dispatch"?"El panel":rs==="app"?"La app":"";const p=VQ_HOW[String(r.auth_provider||"").toLowerCase()];return src&&p?`${src} · con ${p}`:src||(p?`Con ${p}`:"—")}
function vqDevice(r){const pl=String(r&&r.platform||"").toLowerCase(),d=pl==="ios"?"iOS":pl==="android"?"Android":"";const v=String(r&&r.app_version||"").trim();return[d,v].filter(Boolean).join(" · ")||"—"}

const VQ_LABEL={selfie:"Selfie biométrica",biometric_video:"Video de verificación",id_document:"Identificación oficial",profile_photo:"Foto de perfil",registration:"Registro del vehículo",vehicle_registration:"Registro del vehículo"};
function vqDocLabel(t){const s=String(t||"").toLowerCase().replace(/[\s-]/g,"_");return VQ_LABEL[s]||L(t)}
function vqTidy(l){const s=String(l||"");return s==="Tarjeta de circulación"?"Registro del vehículo":s.startsWith("Documento ")&&s.length>10?s.slice(10):s}
function vqGroup(t,label){const s=String(t||"").toLowerCase().replace(/[\s-]/g,"_"),l=String(label||"");
 if(s.includes("licen")||l.startsWith("Licencia"))return"license";
 if(s==="insurance"||l.startsWith("Seguro"))return"insurance";
 if(s==="registration"||s==="vehicle_registration"||l.includes("circulaci")||l.startsWith("Registro del veh"))return"registration";
 if(s==="selfie"||l.startsWith("Selfie"))return"selfie";
 if(s==="biometric_video"||s.includes("video")||l.startsWith("Video"))return"video";
 if(s==="profile_photo"||l.startsWith("Foto de perfil"))return"profile";
 if(s==="id_document"||s==="id_card"||s==="passport"||l.startsWith("Documento")||l.startsWith("Identificaci")||l.startsWith("Pasaporte"))return"id";
 return"other"}
const VQ_RANK={license:0,id:1,insurance:2,registration:3,selfie:4,video:5,profile:6,other:7};

// The strip of documents: the server rows (with their real state) when the
// account has a backend id, plus every photo of the request they don't
// cover; a document the app asks for and nobody uploaded shows as "Falta".
// Daily selfies (selfie_check) live in their own tab, never here.
function vqTiles(req,det){
 const out=[],seen=new Set();
 const push=t=>{let k=`${t.group}:${t.label}`;if(seen.has(k))k+=`:${out.length}`;seen.add(k);out.push({...t,key:k})};
 if(det){
  const multi=det.vehicles.length>1;
  for(const d of det.documents){
   if(String(d.docType).toLowerCase()==="selfie_check")continue;
   const v=d.vehicleId!==null?det.vehicles.find(x=>x.id===d.vehicleId):null;
   const sfx=v&&multi?` · ${v.label||"Vehículo"}`:"";
   const urls=re(req,d);
   if(urls.length===0)push({group:vqGroup(d.docType,""),label:vqDocLabel(d.docType)+sfx,url:null,doc:d});
   else for(const u of urls)push({group:vqGroup(d.docType,u.label),label:vqTidy(u.label===L(d.docType)?vqDocLabel(d.docType):u.label)+sfx,url:u.url,doc:d});
  }
  const covered=Ya(req,det.documents);
  for(const p of _a(req))if(!covered.has(p.url)&&!out.some(t=>t.url===p.url))push({group:vqGroup("",p.label),label:vqTidy(p.label),url:p.url,doc:null});
 }else for(const p of _a(req))push({group:vqGroup("",p.label),label:vqTidy(p.label),url:p.url,doc:null});
 const vid=za(req);if(vid!==null&&!out.some(t=>t.url===vid))push({group:"video",label:"Video de verificación",url:vid,doc:null});
 if(req.profilePhotoUrl!==null&&!out.some(t=>t.group==="profile"))push({group:"profile",label:"Foto de perfil",url:ie(req)[0],doc:null});
 const need=req.role==="driver"?[["license","Licencia de conducir"],["insurance","Seguro del auto"],["registration","Registro del vehículo"],["selfie","Selfie biométrica"],["video","Video de verificación"]]:[["id","Identificación oficial"],["selfie","Selfie biométrica"]];
 for(const[g,l]of need){const has=out.some(t=>(t.group===g||(g==="id"&&t.group==="license"))&&(t.url!==null||t.doc!==null));if(!has)push({group:g,label:l,url:null,doc:null,missing:!0})}
 out.sort((a,b)=>VQ_RANK[a.group]-VQ_RANK[b.group]);
 return out;
}
// What the chip under each document says: its real server state, or that
// the photo is there, or that it is missing.
function vqTileState(t,loading,driver){
 if(t.missing)return["bad","Falta"];
 if(t.doc===null)return loading?["vq-mut","…"]:["ok","✓ subida"];
 const s=t.doc.status;
 if(s==="approved")return["ok","✓ aprobado"];
 if(s==="rejected")return["bad","Rechazado"];
 // A rider's ID and selfie are decided as a whole (Aprobar), so "uploaded"
 // is what matters; a driver's documents are approved one by one.
 return t.url===null?["bad","Sin archivo"]:driver?["warn","Sin revisar"]:["ok","✓ subida"];
}

// ── Icons (static markup, same strokes as the drawing) ────────────────
const IC={
 search:'<circle cx="11" cy="11" r="6.5"/><path d="M20 20l-4.2-4.2"/>',
 chevd:'<path d="M6 9l6 6 6-6"/>',
 chev:'<path d="M9 6l6 6-6 6"/>',
 back:'<path d="M15 6l-6 6 6 6"/>',
 sliders:'<path d="M4 7h10M18 7h2M4 17h4M12 17h8"/><circle cx="16" cy="7" r="2"/><circle cx="10" cy="17" r="2"/>',
 user:'<circle cx="12" cy="8" r="4"/><path d="M4 21a8 8 0 0116 0"/>',
 phone:'<path d="M5 4h4l2 5-2.5 1.5a11 11 0 005 5L15 13l5 2v4a1 1 0 01-1 1A16 16 0 014 5a1 1 0 011-1z"/>',
 msg:'<path d="M4 5h16v11H9l-5 4z"/><path d="M8 9.5h8M8 12.5h5"/>',
 idc:'<rect x="3" y="5" width="18" height="14" rx="2.5"/><circle cx="9" cy="11" r="2.2"/><path d="M5.8 16a3.3 3.3 0 016.4 0M14 10h4M14 13.5h4"/>',
 cam:'<path d="M4 8h3l2-3h6l2 3h3v11H4z"/><circle cx="12" cy="13" r="3.5"/>',
 doc:'<path d="M6 3h8l4 4v14H6z"/><path d="M14 3v4h4M9 12h6M9 16h6"/>',
 video:'<path d="M4 6h12v12H4zM16 10l5-3v10l-5-3"/>',
 car:'<path d="M5 16V12l2-5h10l2 5v4"/><path d="M3 16h18v3H3z"/><circle cx="7.5" cy="16" r="1"/><circle cx="16.5" cy="16" r="1"/>',
 panel:'<rect x="3.5" y="4.5" width="17" height="15" rx="2.5"/><path d="M12 4.5v15"/>',
 minus:'<path d="M5 12h14"/>',
 plus:'<path d="M12 5v14M5 12h14"/>',
 zin:'<circle cx="11" cy="11" r="6.5"/><path d="M20 20l-4.2-4.2M11 8v6M8 11h6"/>',
 rot:'<path d="M20 11a8 8 0 10-2.3 5.7"/><path d="M20 4v7h-7"/>',
 sun:'<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M2 12h2M20 12h2M5 5l1.5 1.5M17.5 17.5L19 19M5 19l1.5-1.5M17.5 6.5L19 5"/>',
 expand:'<path d="M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5"/>',
 ext:'<path d="M14 4h6v6M20 4l-9 9M18 14v6H4V6h6"/>',
 check:'<path d="M5 12.5l4.5 4.5L19 7.5"/>',
 x:'<path d="M6 6l12 12M18 6L6 18"/>',
 shield:'<path d="M12 3l8 3v6c0 4.5-3.4 7.8-8 9-4.6-1.2-8-4.5-8-9V6z"/><path d="M8.5 12l2.5 2.5 4.5-5"/>',
 caution:'<path d="M12 4l9 16H3z"/><path d="M12 10v4M12 17h.01"/>',
 pause:'<path d="M9 5v14M15 5v14"/>',
};
function Ico({n,s,sw,style}){return el("svg",{"aria-hidden":"true",width:s||16,height:s||16,viewBox:"0 0 24 24",fill:"none",stroke:"currentColor",strokeWidth:sw||1.8,strokeLinecap:"round",strokeLinejoin:"round",style,dangerouslySetInnerHTML:{__html:IC[n]||""}})}
function Kbd({k}){return el("kbd",{className:"vq-kbd"},k)}
function vqTileIcon(g){return g==="license"||g==="id"?"idc":g==="selfie"||g==="profile"?"cam":g==="video"?"video":"doc"}

function VqAvatar({urls,name,big}){
 const list=urls||[];const k=list.join("|");const[i,setI]=React.useState(0);
 React.useEffect(()=>setI(0),[k]);
 const u=list[i];
 return el("span",{className:"vq-av"+(big?" lg":"")},u?el("img",{src:u,alt:"",loading:"lazy",onError:()=>setI(n=>n+1)}):vqInitials(name));
}

// ── Dialogs (the profile chunk's Modal, so they look like the rest) ──
// The confirm button takes the focus: A (or a click) and then Enter.
function ConfirmBox({title,message,confirmLabel,danger,busy,onCancel,onConfirm}){
 return el(Modal,{title,onClose:onCancel,width:460},
  el("div",{style:{fontSize:14,lineHeight:1.45,color:"rgba(255,255,255,.78)"}},message),
  el("footer",null,
   el("button",{type:"button",className:"up-btn",onClick:onCancel,disabled:busy},"Cancelar"),
   el("button",{type:"button",autoFocus:!0,className:danger?"up-btn vq-red":"up-btn gold",onClick:onConfirm,disabled:busy},busy?"Un momento…":confirmLabel)));
}
const VQ_REASONS=["La foto está borrosa o cortada","El documento está vencido","El nombre no coincide con la cuenta","La cara no coincide con la selfie","Falta un documento"];
// The drawing's quick reasons: each opens the reject dialog already filled in.
const VQ_QUICK=[["Foto borrosa","La foto está borrosa o cortada"],["Documento vencido","El documento está vencido"],["El nombre no coincide","El nombre no coincide con la cuenta"],["La cara no coincide","La cara no coincide con la selfie"]];
function ReasonBox({title,message,required,confirmLabel,busy,chips,initial,onClose,onConfirm}){
 const[text,setText]=React.useState(initial||""),[err,setErr]=React.useState(null);
 const go=()=>{if(required){const e=Da(text);if(e!==null){setErr("Escribe el motivo del rechazo");return}}onConfirm(text)};
 return el(Modal,{title,sub:message,onClose,width:520},
  chips?el("div",{className:"vq-dlg-reasons"},VQ_REASONS.map(r=>el("button",{key:r,type:"button",className:"vq-chip",onClick:()=>{setText(r);setErr(null)}},r))):null,
  el("textarea",{className:"up-text",autoFocus:!0,rows:3,maxLength:500,value:text,placeholder:required?"Motivo del rechazo (lo ve la persona en su app)":"Razón (opcional)",onChange:e=>{setText(e.target.value);err!==null&&setErr(null)},onKeyDown:e=>{if(e.key==="Enter"&&(e.ctrlKey||e.metaKey)){e.preventDefault();go()}}}),
  err?el("div",{className:"up-err"},err):null,
  el("footer",null,
   el("button",{type:"button",className:"up-btn",onClick:onClose,disabled:busy},"Cancelar"),
   el("button",{type:"button",className:"up-btn vq-red",onClick:go,disabled:busy},busy?"Un momento…":confirmLabel)));
}
function Lightbox({media,onClose}){
 return el(Modal,{title:media.label,onClose,width:980},
  vqIsVideo(media.url)?el("video",{className:"vq-light",src:media.url,controls:!0,autoPlay:!0}):el("img",{className:"vq-light",src:media.url,alt:media.label}),
  el("footer",null,el("a",{className:"up-btn",href:media.url,target:"_blank",rel:"noreferrer",style:{textDecoration:"none"}},"Abrir original")));
}
// "Escribir": the open support chat if there is one, else a first message
// (same as the fleet map and the ficha — rule #86).
function WriteBox({id,name,onClose,navigate}){
 const[chat,setChat]=React.useState(void 0),[text,setText]=React.useState(""),[busy,setBusy]=React.useState(!1),[err,setErr]=React.useState(null);
 React.useEffect(()=>{let off=!1;Ze(`/admin/users/${id}/support-chat`,{retry:{maxAttempts:1}}).then(r=>{if(off)return;if(r&&r.chat_id){navigate(`/soporte/chat/${r.chat_id}`);onClose()}else setChat(null)}).catch(x=>{console.warn("[Verification] support chat lookup failed",vqMsg(x));if(!off)setChat(null)});return()=>{off=!0}},[id]);// eslint-disable-line
 const send=async()=>{const message=text.trim();if(!message||busy)return;setBusy(!0);setErr(null);
  let persona=null;try{const v=JSON.parse(localStorage.getItem("si-persona-last")||"null");if(v&&typeof v.kind==="string")persona={kind:v.kind,name:v.kind==="name"?v.name:null}}catch(x){console.warn("[Verification] saved persona unreadable",vqMsg(x))}
  try{const r=await B(`/admin/users/${id}/support-chat`,persona?{message,persona}:{message},{retry:{maxAttempts:1}});navigate(`/soporte/chat/${r.chat_id}`);onClose()}catch(e){setBusy(!1);setErr(vqMsg(e))}};
 const first=String(name||"").split(/\s+/)[0];
 return el(Modal,{title:`Escribirle a ${name}`,sub:"Le llega como un mensaje de Soporte en su app, con aviso.",onClose,width:480},
  chat===void 0?el("div",{className:"up-muted"},"Buscando su chat…"):
  el("textarea",{className:"up-text",autoFocus:!0,value:text,maxLength:2e3,placeholder:`Hola ${first}, `,onChange:e=>setText(e.target.value)}),
  err?el("div",{className:"up-err"},err):null,
  el("footer",null,el("button",{type:"button",className:"up-btn",onClick:onClose},"Cancelar"),el("button",{type:"button",className:"up-btn gold",disabled:chat===void 0||!text.trim()||busy,onClick:send},busy?"Enviando…":"Enviar")));
}

// ── Approve a queued rider without an ID (the drawing's "Aprobar sin ID",
// rule #101): the same PATCH the "Sin identificación" tab sends, marked
// without_id, then the same Firestore mirror the copied helpers write.
async function vqApproveQueuedWithoutId(req){
 try{
  if(!(req.userId>0))throw new Error("Esta cuenta no tiene id de backend.");
  const found=await ha(req.docId).catch(x=>{console.warn("[Verification] request lookup failed",vqMsg(x));return null});
  await ge(`/admin/verifications/${req.userId}`,{action:"approve",reason:"",without_id:!0});
  try{ee.invalidate()}catch(x){console.warn("[Verification] cache invalidate failed",vqMsg(x))}
  return await se(found!==null?{docId:req.docId,userId:req.userId,role:"rider",action:"approve",reason:"",identity:found.data,identitySourceCollection:found.sourceCollection}:{docId:req.docId,userId:req.userId,role:"",action:"approve",reason:""});
 }catch(x){V(`No se pudo aprobar sin ID: ${vqMsg(x)}`,()=>void vqApproveQueuedWithoutId(req).catch(e=>console.warn("[Verification] retry failed",vqMsg(e))));throw x}
}

// ── The document viewer: one or two panes (ID and selfie side by side),
// zoom, drag to move, rotate, brighten, a loupe, full screen, original ─
const VQ_Z=[.5,.75,1,1.25,1.5,2,2.5,3,4];
const VQ_V0={z:1,r:0,b:0,x:0,y:0};
const VQ_LOUPE=150,VQ_LOUPE_X=2.5;
function vqImgStyle(v){return{transform:`translate(${v.x}px,${v.y}px) scale(${v.z}) rotate(${v.r}deg)`,filter:v.b===1?"brightness(1.3) contrast(1.08)":v.b===2?"brightness(1.65) contrast(1.15)":"none"}}
function Stage({panes,focus,ctlRef,onOpen,short}){
 const[views,setViews]=React.useState({}),[act,setAct]=React.useState(focus||0),[loupe,setLoupe]=React.useState(!1),[hov,setHov]=React.useState(null),[broken,setBroken]=React.useState({});
 const stageRef=React.useRef(null),drag=React.useRef(null);
 const sig=panes.map(p=>`${p.key}|${p.url}`).join("~");
 React.useEffect(()=>{setViews({});setBroken({});setHov(null);setAct(Math.min(focus||0,Math.max(0,panes.length-1)))},[sig]);// eslint-disable-line
 const cur=panes[Math.min(act,panes.length-1)]||null;
 const isImg=p=>!!p&&p.url!==null&&!vqIsVideo(p.url)&&!broken[p.key];
 const vOf=p=>views[p.key]||VQ_V0;
 const upd=(k,f)=>setViews(s=>({...s,[k]:f(s[k]||VQ_V0)}));
 const zoom=d=>{if(!isImg(cur))return;upd(cur.key,v=>{const i=VQ_Z.indexOf(v.z),n=VQ_Z[Math.max(0,Math.min(VQ_Z.length-1,(i<0?2:i)+d))];return n<=1?{...v,z:n,x:0,y:0}:{...v,z:n}})};
 const rotate=()=>{if(isImg(cur))upd(cur.key,v=>({...v,r:(v.r+90)%360}))};
 const bright=()=>{if(isImg(cur))upd(cur.key,v=>({...v,b:(v.b+1)%3}))};
 const reset=()=>{if(cur)upd(cur.key,()=>VQ_V0)};
 const full=()=>{const n=stageRef.current;try{if(document.fullscreenElement){document.exitFullscreen().catch(x=>console.warn("[Verification] exit fullscreen failed",vqMsg(x)));return}if(n&&typeof n.requestFullscreen=="function"){n.requestFullscreen().catch(x=>{console.warn("[Verification] fullscreen refused",vqMsg(x));if(cur&&cur.url)onOpen({label:cur.label,url:cur.url})});return}}catch(x){console.warn("[Verification] fullscreen failed",vqMsg(x))}if(cur&&cur.url)onOpen({label:cur.label,url:cur.url})};
 React.useEffect(()=>{if(ctlRef)ctlRef.current={zoomIn:()=>zoom(1),zoomOut:()=>zoom(-1),loupe:()=>setLoupe(v=>!v),rotate,reset}});
 const down=(p,i)=>e=>{setAct(i);if(!isImg(p))return;const v=vOf(p);if(v.z<=1||e.button!==0)return;drag.current={k:p.key,sx:e.clientX,sy:e.clientY,x0:v.x,y0:v.y};try{e.currentTarget.setPointerCapture(e.pointerId)}catch(x){console.warn("[Verification] pointer capture failed",vqMsg(x))}};
 const move=(p,i)=>e=>{const d=drag.current;if(d&&d.k===p.key){upd(p.key,v=>({...v,x:d.x0+e.clientX-d.sx,y:d.y0+e.clientY-d.sy}));return}if(!loupe||!isImg(p))return;const n=e.currentTarget,r=n.getBoundingClientRect();setHov({i,x:e.clientX-r.left-n.clientLeft,y:e.clientY-r.top-n.clientTop,w:n.clientWidth,h:n.clientHeight})};
 const up=()=>{drag.current=null};
 const curImg=isImg(cur),cv=cur?vOf(cur):VQ_V0;
 return el("div",{ref:stageRef,className:"vq-stage"+(panes.length>1?" two":"")+(short?" short":"")},
  panes.length===0?el("div",{className:"vq-pane"},el("div",{className:"msg"},"No hay documentos")):
  panes.map((p,i)=>{const v=vOf(p),img=isImg(p),vid=p.url!==null&&vqIsVideo(p.url);
   return el("div",{key:p.key,className:"vq-pane"+(i===act?" act":"")+(img&&v.z>1?" pan":""),onPointerDown:down(p,i),onPointerMove:move(p,i),onPointerUp:up,onPointerCancel:up,onPointerLeave:()=>setHov(h=>h&&h.i===i?null:h),onDoubleClick:()=>{if(img)upd(p.key,()=>VQ_V0)}},
    el("span",{className:"cap"},String(p.label||"").toLocaleUpperCase("es"),p.sub?el("small",null,` · ${p.sub}`):null),
    p.url===null?el("div",{className:"msg"},p.missing?"Todavía no subió este documento.":"Este documento no tiene archivo."):
    vid?el("video",{key:p.url,src:p.url,controls:!0,preload:"metadata"}):
    broken[p.key]?el("div",{className:"msg"},"Foto no disponible",el("a",{className:"vq-link",href:p.url,target:"_blank",rel:"noreferrer"},"Abrir el enlace")):
    el(React.Fragment,{key:p.url},el("img",{className:"fill",src:p.url,alt:"","aria-hidden":"true",draggable:!1}),el("img",{className:"doc",src:p.url,alt:p.label,draggable:!1,onError:()=>{console.warn("[Verification] document photo did not load",p.label);setBroken(s=>({...s,[p.key]:!0}))},style:vqImgStyle(v)})),
    loupe&&img&&hov&&hov.i===i&&!drag.current?el("div",{className:"vq-loupe",style:{left:hov.x-VQ_LOUPE/2,top:hov.y-VQ_LOUPE/2}},
     el("div",{style:{left:-(hov.x-VQ_LOUPE/2),top:-(hov.y-VQ_LOUPE/2),width:hov.w,height:hov.h,transformOrigin:`${hov.x}px ${hov.y}px`,transform:`scale(${VQ_LOUPE_X})`}},
      el("img",{className:"doc",src:p.url,alt:"",draggable:!1,style:vqImgStyle(v)}))):null)}),
  panes.length>0&&!short?el("div",{className:"vq-tools",role:"toolbar","aria-label":"Herramientas del documento"},
   el("button",{type:"button",title:"Alejar (−)","aria-label":"Alejar",disabled:!curImg||cv.z<=VQ_Z[0],onClick:()=>zoom(-1)},el(Ico,{n:"minus"})),
   el("button",{type:"button",className:"pct on",title:"Tamaño real (0)",disabled:!curImg,onClick:reset},`${Math.round(cv.z*100)} %`),
   el("button",{type:"button",title:"Acercar (+)","aria-label":"Acercar",disabled:!curImg||cv.z>=VQ_Z[VQ_Z.length-1],onClick:()=>zoom(1)},el(Ico,{n:"plus"})),
   el("span",{className:"sep"}),
   el("button",{type:"button",className:loupe?"on":"",title:"Lupa (L)","aria-label":"Lupa","aria-pressed":loupe,onClick:()=>setLoupe(v=>!v)},el(Ico,{n:"zin"})),
   el("button",{type:"button",title:"Girar","aria-label":"Girar",disabled:!curImg,onClick:rotate},el(Ico,{n:"rot"})),
   el("button",{type:"button",className:cv.b>0?"on":"",title:"Más brillo","aria-label":"Más brillo",disabled:!curImg,onClick:bright},el(Ico,{n:"sun"})),
   el("span",{className:"sep"}),
   el("button",{type:"button",title:"Pantalla completa","aria-label":"Pantalla completa",onClick:full},el(Ico,{n:"expand"})),
   cur&&cur.url?el("a",{href:cur.url,target:"_blank",rel:"noreferrer",title:"Abrir el original","aria-label":"Abrir el original"},el(Ico,{n:"ext"})):null):null);
}

// The right column's shortcut legend.
function KeyLegend({items}){return el("div",{className:"vq-keys"},items.map(([ks,t])=>el("span",{key:t},ks.map(k=>el(Kbd,{key:k,k})),t)))}
const VQ_KEYS_FULL=[[["A"],"aprobar"],[["R"],"rechazar"],[["S"],"saltar"],[["J","K"],"siguiente / anterior"],[["+","−"],"zoom"],[["L"],"lupa"],[["1","4"],"revisa"],[["/"],"buscar"]];
function Checklist({items,checks,onToggle}){
 return el("div",{className:"vq-cks"},items.map((t,i)=>el("button",{key:t,type:"button",className:"vq-ck"+(checks[i]?" on":""),"aria-pressed":checks[i],onClick:()=>onToggle(i)},
  el("span",{className:"b"},checks[i]?el(Ico,{n:"check",s:12,sw:3.4}):null),
  el("span",{style:{flex:"1 1 auto",minWidth:0}},t),
  el(Kbd,{k:String(i+1)}))));
}
function vqToggle(set,i){set(c=>c.map((v,k)=>k===i?!v:v))}
// Keys every review handles the same way (checklist, zoom, loupe).
function vqViewKeys(k,n,toggle,ctl){
 if(/^[1-9]$/.test(k)&&+k<=n){toggle(+k-1);return!0}
 const c=ctl.current;if(!c)return!1;
 if(k==="+"||k==="="){c.zoomIn();return!0}
 if(k==="-"||k==="_"){c.zoomOut();return!0}
 if(k==="l"){c.loupe();return!0}
 if(k==="0"){c.reset();return!0}
 return!1;
}
function useKeys(keysRef,fn){React.useEffect(()=>{if(!keysRef)return;keysRef.current=fn;return()=>{if(keysRef.current===fn)keysRef.current=null}})}

function PersonHead({urls,name,tag,driver,pill,sub,onFicha,phone,onCall,onWrite}){
 return el("div",{className:"vq-vh"},
  el(VqAvatar,{urls,name,big:!0}),
  el("div",{style:{flex:"1 1 240px",minWidth:0}},
   el("div",{className:"n"},el("span",{className:"vq-cut"},name),el("span",{className:`vq-rl ${driver?"d":"r"}`,style:{fontSize:10.5,padding:"2px 7px"}},tag),pill),
   el("div",{className:"s vq-cut"},sub)),
  el("button",{type:"button",className:"vq-btn sm",title:"Ver ficha",onClick:onFicha},el(Ico,{n:"user",s:15}),el("span",{className:"t"},"Ver ficha")),
  el("button",{type:"button",className:"vq-ico",title:phone?"Llamar":"Sin teléfono","aria-label":"Llamar",disabled:!phone,onClick:onCall},el(Ico,{n:"phone",s:15})),
  el("button",{type:"button",className:"vq-ico",title:"Escribir","aria-label":"Escribir",onClick:onWrite},el(Ico,{n:"msg",s:15})));
}
function BackRow({onBack,label}){return el("div",{className:"vq-back"},el("button",{type:"button",className:"vq-btn sm",onClick:onBack},el(Ico,{n:"back",s:14}),label||"Volver a la cola"))}

// ── One person's review (KYC) ─────────────────────────────────────────
const VQ_CHECKS=["Se lee bien y no está cortada","El nombre es el de la cuenta","No está vencida","La cara es la de la selfie"];
function Review({req,narrow,onBack,onDecided,onSkip,onModal,keysRef}){
 const nav=useNavigate();
 const isSuper=Qe(R=>R.role==="superadmin");
 const{requestReAuth:askReAuth,reAuthDialog:reAuthEl}=ma();
 const[det,setDet]=React.useState(null),[detErr,setDetErr]=React.useState(null);
 const[tileKey,setTileKey]=React.useState(null);
 const[checks,setChecks]=React.useState([!1,!1,!1,!1]);
 const[busy,setBusy]=React.useState(null);
 const[confirm,setConfirm]=React.useState(null);
 const[rejectInit,setRejectInit]=React.useState(null);
 const[docReject,setDocReject]=React.useState(null);
 const[light,setLight]=React.useState(null);
 const[ssn,setSsn]=React.useState({shown:!1,full:req.ssnFull,busy:!1});
 const[ocr,setOcr]=React.useState(null),[ocrOpen,setOcrOpen]=React.useState(!1);
 const[pair,setPair]=React.useState(()=>{try{return localStorage.getItem("vq-pair")!=="0"}catch{return!0}});
 const ctl=React.useRef(null);
 const load=React.useCallback(async()=>{if(!(req.userId>0))return;setDetErr(null);try{
   const d=await ua(req.userId);
   const docs=Array.isArray(d.documents)?d.documents.map(x=>({...Ba(x),createdAt:x.created_at||null,rejectionReason:x.rejection_reason||null})):[];
   setDet({documents:docs,vehicles:Array.isArray(d.vehicles)?d.vehicles.map(Oa):[],ssnMasked:d.ssn_masked||null,ssnProvided:!!d.ssn_provided,licenseFront:d.license_front_url||null,status:typeof d.status=="string"?d.status:null,gender:typeof d.gender=="string"?d.gender:null,platform:d.platform||null,app_version:d.app_version||null});
  }catch(x){console.warn("[Verification] user detail not loaded",vqMsg(x));setDetErr(vqMsg(x))}},[req.userId]);
 React.useEffect(()=>{load()},[load]);
 // What the app read from the rider's ID (rule #101 flow): only this person,
 // only through the dispatch-authenticated /admin/verifications.
 React.useEffect(()=>{if(req.role==="driver"||!(req.userId>0))return;let off=!1;
  Ze("/admin/verifications",{query:{user_id:req.userId,include_ocr:"true"},retry:{maxAttempts:1}}).then(d=>{if(off)return;const row=Array.isArray(d)?d.find(x=>x!==null&&typeof x=="object"&&A(x.user_id)===req.userId&&"verification_ocr_text"in x):null;const t=row&&typeof row.verification_ocr_text=="string"?row.verification_ocr_text.trim():"";setOcr(t?{text:t,match:row.ocr_name_matches===!0?!0:row.ocr_name_matches===!1?!1:null}:null)}).catch(x=>{console.warn("[Verification] ID text not loaded",vqMsg(x))});
  return()=>{off=!0}},[req.userId,req.role]);
 const tiles=React.useMemo(()=>vqTiles(req,det),[req,det]);
 React.useEffect(()=>{if(tileKey!==null&&tiles.some(t=>t.key===tileKey))return;const t=tiles.find(t=>t.url!==null&&t.doc!==null&&t.doc.status==="pending"&&t.group!=="selfie")||tiles.find(t=>t.url!==null&&(t.group==="license"||t.group==="id"))||tiles.find(t=>t.url!==null)||tiles[0];setTileKey(t?t.key:null)},[tiles,tileKey]);
 const tile=tiles.find(t=>t.key===tileKey)||null;
 const j=D(req),pending=req.status==="pending",canDecide=pending||req.status==="waitlist",isDriver=req.role==="driver";
 const ms=vqAge(req.submittedAt),st=VQ_STATUS[req.status]||VQ_STATUS.pending;
 const city=[req.driveCity,req.driveState].filter(x=>x!==null&&x!==void 0&&x!=="").join(", ");
 const warn=Ra(req);
 // Side by side: the chosen document on the left, the selfie on the right.
 const isImgT=t=>!!t&&t.url!==null&&!vqIsVideo(t.url);
 const selfieT=tiles.find(t=>t.group==="selfie"&&isImgT(t))||null;
 const idT=tiles.find(t=>(t.group==="license"||t.group==="id")&&isImgT(t)&&!t.label.includes("atrás"))||(det&&det.licenseFront?{key:"lic-det",label:"Licencia (frente)",url:S(det.licenseFront),doc:null,group:"license"}:null);
 const canPair=selfieT!==null&&(idT!==null||tiles.some(t=>isImgT(t)&&t.key!==selfieT.key));
 const paneOf=t=>({key:t.key,label:t.group==="selfie"?"Selfie":t.label,sub:vqShort(t.doc&&t.doc.createdAt?t.doc.createdAt:req.submittedAt,t.group==="selfie"),url:t.url,missing:!!t.missing});
 let panes=[],focus=0;
 if(tile){if(pair&&canPair&&isImgT(tile)){if(tile.key===selfieT.key){const o=idT||tiles.find(t=>isImgT(t)&&t.key!==selfieT.key);panes=[paneOf(o),paneOf(selfieT)];focus=1}else panes=[paneOf(tile),paneOf(selfieT)]}else panes=[paneOf(tile)]}
 const setPairSaved=v=>{setPair(v);try{localStorage.setItem("vq-pair",v?"1":"0")}catch(x){console.warn("[Verification] could not save the side-by-side choice",vqMsg(x))}};

 const decide=async(kind,fn,ok)=>{setBusy(kind);let done=!1;try{const w=await fn();w&&w.length>0?y.error(`${ok} · ${w.join(" · ")}`):y.success(ok);done=!0}catch(x){console.warn("[Verification] decision failed",kind,vqMsg(x))}finally{setBusy(null);setConfirm(null);setRejectInit(null)}if(done)onDecided(req.docId)};
 const docAct=async(id,action,reason="")=>{setBusy(`d-${id}`);try{await pa(id,action,reason);await load();y.success(action==="approve"?"Documento aprobado":"Documento rechazado");setDocReject(null)}catch(x){console.warn("[Verification] document decision failed",vqMsg(x));V("No se pudo actualizar el documento. Reintenta.",()=>void docAct(id,action,reason))}finally{setBusy(null)}};
 const vehAct=async(id,action,reason="")=>{setBusy(`v-${id}`);try{await fa(id,action,reason);await load();y.success(action==="approve"?"Vehículo aprobado":"Vehículo rechazado");setDocReject(null)}catch(x){console.warn("[Verification] vehicle decision failed",vqMsg(x));V("No se pudo actualizar el vehículo. Reintenta.",()=>void vehAct(id,action,reason))}finally{setBusy(null)}};
 const ssnProvided=req.ssnProvided||req.ssnFull!==null||req.ssnLast4!==null||(det!==null&&det.ssnProvided);
 const toggleSsn=async()=>{if(ssn.shown){setSsn(s=>({...s,shown:!1}));return}if(ssn.full){setSsn(s=>({...s,shown:!0}));return}
  if(!await askReAuth(`Vas a ver el número de seguro social completo de ${j}.`))return;
  setSsn(s=>({...s,busy:!0}));try{const R=await da(req.userId),v=Va(R);v!==null&&v!==""?setSsn({shown:!0,full:v,busy:!1}):(y.info("El servidor no devolvió un SSN completo."),setSsn(s=>({...s,busy:!1})))}catch(x){console.warn("[Verification] SSN not loaded",vqMsg(x));V("No se pudo cargar el SSN. Reintenta.",()=>void toggleSsn());setSsn(s=>({...s,busy:!1}))}};
 const ssnText=ssn.shown&&ssn.full?ssn.full:(det&&det.ssnMasked)||La(req);
 const veh=req.vehicle!==null?Ea(req.vehicle):null;
 const acct=det===null?["vq-mut",detErr!==null?"—":"…"]:det.status?VQ_ACCT[det.status.toLowerCase()]||["",det.status]:["","—"];
 const device=det?vqDevice(det):"—";
 const toggle=i=>vqToggle(setChecks,i);
 const noIdOk=!isDriver&&pending&&req.userId>0;

 useKeys(keysRef,k=>{
  if(k==="a"){if(canDecide&&busy===null){setConfirm("approve");return!0}return!1}
  if(k==="r"){if(canDecide&&busy===null){setRejectInit("");return!0}return!1}
  return vqViewKeys(k,4,toggle,ctl);
 });

 const cell=(k,v,cls,x2)=>el("div",{key:k,className:x2?"x2":void 0},k,el("b",{className:cls||void 0,title:typeof v=="string"?v:void 0},v));
 const cells=[
  cell("Nombre en la app",j),
  cell("Nacimiento",vqDob(req.dateOfBirth)),
  cell("Teléfono",req.phone!==""?vqPhone(req.phone):"No registrado"),
  cell("Correo",req.email||"No registrado"),
  isDriver?cell("Ciudad de trabajo",city||"—"):cell("Documento",L(req.idDocumentType)),
  cell("Enviado",vqShort(req.submittedAt,!0)),
  cell("ID de usuario",req.userId>0?`#${req.userId}`:"Sin id de backend"),
  cell("Cuenta",acct[1],acct[0]),
  isDriver?el("div",{key:"ssn",className:"x2"},"Seguro social",ssnProvided?el("b",{className:"wrap"},el("span",{className:"vq-ssn"},ssnText),isSuper&&req.userId>0?el("button",{type:"button",className:"vq-link",disabled:ssn.busy,onClick:()=>void toggleSsn()},ssn.busy?"Cargando…":ssn.shown?"Ocultar":"Mostrar"):null,ssn.shown&&ssn.full?el("button",{type:"button",className:"vq-link",onClick:()=>{try{navigator.clipboard.writeText(ssn.full).then(()=>y.success("SSN copiado"),x=>console.warn("[Verification] SSN copy failed",vqMsg(x)))}catch(x){console.warn("[Verification] SSN copy failed",vqMsg(x))}}},"Copiar"):null):el("b",null,"No proporcionado")):null,
  veh!==null&&veh.car!==""?cell("Vehículo",[veh.car,veh.color].filter(Boolean).join(" · ")):null,
  veh!==null&&(veh.plate||veh.type)?cell("Placa",[veh.plate,veh.type].filter(Boolean).join(" · ")):null,
 ].filter(Boolean);

 const docBusy=tile&&tile.doc&&busy===`d-${tile.doc.id}`;
 const loadingDocs=det===null&&req.userId>0&&detErr===null;
 const viewer=el("section",{className:"vq-panel vq-view","aria-label":`Documentos de ${j}`},
  narrow?el(BackRow,{onBack}):null,
  el(PersonHead,{urls:ie(req),name:j,tag:vqRoleTag(req.role,det&&det.gender),driver:isDriver,
   pill:pending?el("span",{className:`vq-w ${vqTone(ms)}`,style:{marginLeft:0,fontSize:11.5}},`Espera ${vqAgeTxt(ms)}`):el("span",{className:`vq-w ${st[0]}`,style:{marginLeft:0,fontSize:11.5}},st[1]),
   sub:[req.userId>0?`#${req.userId}`:null,city||null,`envió sus documentos el ${vqShort(req.submittedAt,!0)}`,device!=="—"?device:null].filter(Boolean).join(" · "),
   onFicha:()=>nav(Ca(req)),phone:req.phone,onCall:()=>onModal({kind:"call",name:j,phone:req.phone}),
   onWrite:()=>req.userId>0?onModal({kind:"write",id:req.userId,name:j}):y.error("Este usuario no tiene id de backend.")}),
  warn!==null?el("div",{className:"vq-note warn"},warn):null,
  detErr!==null?el("div",{className:"vq-note err",style:{display:"flex",alignItems:"center",gap:10,flexWrap:"wrap"}},el("span",{style:{flex:"1 1 200px"}},"No se pudieron cargar los documentos del servidor."),el("button",{type:"button",className:"vq-btn sm",onClick:()=>void load()},"Reintentar")):null,
  el("div",{className:"vq-docs"},
   tiles.map(t=>{const[c,txt]=vqTileState(t,loadingDocs,isDriver);return el("button",{key:t.key,type:"button",className:"vq-doc"+(t.key===tileKey?" on":""),onClick:()=>setTileKey(t.key)},
    el("span",{className:"th"},t.url!==null&&!vqIsVideo(t.url)?el("img",{src:t.url,alt:"",loading:"lazy",onError:e=>{e.currentTarget.style.display="none"}}):el(Ico,{n:vqTileIcon(t.group),s:20})),
    el("span",null,t.label,el("small",{className:c},txt)))}),
   canPair?el("button",{type:"button",className:"vq-pair"+(pair?" on":""),"aria-pressed":pair,title:"La identificación y la selfie una al lado de la otra",onClick:()=>setPairSaved(!pair)},"Lado a lado",el(Ico,{n:"panel",s:15})):null),
  el(Stage,{panes,focus,ctlRef:ctl,onOpen:setLight}),
  tile?el("div",{className:"vq-caprow"},
   el("span",null,tile.label+(tile.doc&&tile.doc.createdAt?` · subida el ${vqWhen(tile.doc.createdAt)}`:"")),
   tile.doc&&tile.doc.id>0&&tile.doc.status!=="approved"?el("button",{type:"button",className:"vq-btn sm",disabled:busy!==null,onClick:()=>void docAct(tile.doc.id,"approve")},docBusy?"Un momento…":"Aprobar documento"):null,
   tile.doc&&tile.doc.id>0&&tile.doc.status!=="rejected"?el("button",{type:"button",className:"vq-btn sm red",disabled:busy!==null,onClick:()=>setDocReject({kind:"doc",id:tile.doc.id,label:tile.label})},"Rechazar documento…"):null):null,
  tile&&tile.doc&&tile.doc.status==="rejected"&&tile.doc.rejectionReason?el("div",{className:"vq-note err",style:{margin:"8px 16px 0"}},`Motivo: ${tile.doc.rejectionReason}`):null,
  ocr!==null?el("div",{className:"vq-ocr"+(ocr.match===!1?" no":"")},
   el(Ico,{n:ocr.match===!1?"caution":"check",s:15,style:{color:ocr.match===!1?"#E8C547":"#5BD879"}}),
   el("div",{style:{flex:"1 1 auto",minWidth:0}},
    ocr.match===!0?"Lo que la app leyó del documento coincide con el nombre de la cuenta":ocr.match===!1?"Lo que la app leyó del documento no coincide con el nombre de la cuenta":"La app leyó texto en el documento"," · ",
    el("button",{type:"button",className:"vq-link",onClick:()=>setOcrOpen(v=>!v)},ocrOpen?"Ocultar texto":"Ver texto"),
    ocrOpen?el("pre",null,ocr.text):null)):null,
  el("div",{className:"vq-data"},cells),
  det!==null&&det.vehicles.length>0?el("div",{className:"vq-sec"},
   el("div",{className:"vq-cap"},det.vehicles.length===1?"VEHÍCULO":"VEHÍCULOS"),
   det.vehicles.map(v=>{const vs=VQ_STATUS[v.approvalStatus]||VQ_STATUS.pending,vb=busy===`v-${v.id}`;return el("div",{key:v.id,className:"vq-veh"+(v.isActive?" on":"")},
    el(Ico,{n:"car",s:18,style:{color:"#8b8b96"}}),
    el("span",{style:{fontSize:13.5,fontWeight:700,flex:"1 1 160px",minWidth:0}},v.label||"Vehículo"),
    v.isActive?el("span",{className:"vq-w gold",style:{marginLeft:0}},"EN USO"):null,
    v.plate!==""?el("span",{className:"vq-plate"},v.plate.toUpperCase()):null,
    el("span",{className:`vq-w ${vs[0]}`,style:{marginLeft:0}},vs[1]),
    v.id>0&&v.approvalStatus!=="approved"?el("button",{type:"button",className:"vq-btn sm",disabled:busy!==null,onClick:()=>void vehAct(v.id,"approve")},vb?"Un momento…":"Aprobar vehículo"):null,
    v.id>0&&v.approvalStatus!=="approved"?el("button",{type:"button",className:"vq-btn sm red",disabled:busy!==null,onClick:()=>setDocReject({kind:"vehicle",id:v.id,label:v.label||"Vehículo"})},"Rechazar…"):null)})):null);

 const reasons=isDriver?[...VQ_QUICK,["Falta un documento","Falta un documento"]]:VQ_QUICK;
 const side=el("aside",{className:"vq-panel vq-rp","aria-label":"Decisión"},
  el("div",{className:"vq-cap"},el("span",null,"REVISA"),el("span",{className:"cnt"},`${checks.filter(Boolean).length} de 4`)),
  el(Checklist,{items:VQ_CHECKS,checks,onToggle:toggle}),
  canDecide?el("div",{className:"vq-dec"},
   req.status==="waitlist"?el("div",{className:"vq-done",style:{marginTop:0}},el("b",{style:{color:"#9fc0ff"}},"En lista de espera"),req.reviewedAt?` · desde el ${vqShort(req.reviewedAt,!0)}`:null):null,
   el("button",{type:"button",className:"vq-btn lg gold",disabled:busy!==null,onClick:()=>setConfirm("approve")},el(Ico,{n:"check"}),busy==="approve"?"Aprobando…":"Aprobar",el(Kbd,{k:"A"})),
   el("div",{className:"row"},
    el("button",{type:"button",className:"vq-btn lg red",disabled:busy!==null,onClick:()=>setRejectInit("")},el(Ico,{n:"x"}),busy==="reject"?"Rechazando…":"Rechazar…",el(Kbd,{k:"R"})),
    el("button",{type:"button",className:"vq-btn lg",onClick:onSkip},"Saltar",el(Kbd,{k:"S"}))),
   isDriver&&pending?el("button",{type:"button",className:"vq-btn wide",disabled:busy!==null,title:"Ni aprobar ni rechazar: la verificación queda en pausa",onClick:()=>setConfirm("waitlist")},el(Ico,{n:"pause",s:15}),busy==="waitlist"?"Un momento…":"Lista de espera"):null,
   isDriver&&req.status==="waitlist"?el("button",{type:"button",className:"vq-btn wide",disabled:busy!==null,title:"La cuenta vuelve a pendiente y puede resubir documentos",onClick:()=>setConfirm("unwaitlist")},busy==="unwaitlist"?"Un momento…":"Quitar de lista de espera"):null,
   el("div",{className:"vq-reasons"},reasons.map(([s,full])=>el("button",{key:s,type:"button",disabled:busy!==null,title:`Rechazar: «${full}»`,onClick:()=>setRejectInit(full)},s)))):
  el("div",null,
   el("div",{className:"vq-done "+(req.status==="rejected"?"bad":"ok")},el("b",null,st[1]),req.reviewedAt?` · revisada el ${vqShort(req.reviewedAt,!0)}`:null,req.reason?el("div",{style:{marginTop:4}},`Motivo del rechazo: ${req.reason}`):null),
   el("button",{type:"button",className:"vq-btn lg wide",style:{marginTop:8},onClick:onSkip},"Siguiente",el(Kbd,{k:"S"}))),
  noIdOk?el("div",{className:"vq-noid"},
   el("b",null,"Aprobar sin ID"),el("span",{className:"vq-rl r",style:{marginLeft:6,verticalAlign:"2px"}},"SOLO PASAJEROS"),
   el("p",null,"Para quien no puede subir su identificación. Recibe el aviso “Cuenta verificada” y puede pedir viajes sin escanear."),
   el("button",{type:"button",className:"vq-btn sm wide",disabled:busy!==null,onClick:()=>setConfirm("noid")},el(Ico,{n:"shield",s:15}),busy==="noid"?"Aprobando…":"Aprobar sin ID")):null,
  canDecide?el("div",{className:"vq-hint"},el(Ico,{n:"chev",s:13}),el("span",null,"Al decidir, pasa sola a la siguiente persona.")):null,
  el(KeyLegend,{items:VQ_KEYS_FULL}));

 return el(React.Fragment,null,viewer,side,
  confirm==="approve"?el(ConfirmBox,{title:"Aprobar verificación",message:`¿Aprobar la verificación de identidad de ${j}?`,confirmLabel:"Aprobar",busy:busy==="approve",onCancel:()=>setConfirm(null),onConfirm:()=>void decide("approve",()=>Se(req.docId),`${j} aprobado`)}):null,
  confirm==="waitlist"?el(ConfirmBox,{title:"Lista de espera",message:`¿Pasar a ${j} a la lista de espera? Su verificación queda en pausa — ni aprobada ni rechazada.`,confirmLabel:"Lista de espera",busy:busy==="waitlist",onCancel:()=>setConfirm(null),onConfirm:()=>void decide("waitlist",()=>Ce(req.docId),`${j} en lista de espera`)}):null,
  confirm==="unwaitlist"?el(ConfirmBox,{title:"Quitar de lista de espera",message:`¿Sacar a ${j} de la lista de espera? Su cuenta vuelve a pendiente y podrá resubir documentos.`,confirmLabel:"Quitar de lista de espera",busy:busy==="unwaitlist",onCancel:()=>setConfirm(null),onConfirm:()=>void decide("unwaitlist",()=>unwaitlistMut(req.docId),`${j} fuera de lista de espera`)}):null,
  confirm==="noid"?el(ConfirmBox,{title:"Aprobar sin identificación",message:`¿Aprobar a ${j} sin su identificación? Podrá pedir viajes sin escanear su ID y le llega el aviso «Cuenta verificada».`,confirmLabel:"Aprobar sin ID",busy:busy==="noid",onCancel:()=>setConfirm(null),onConfirm:()=>void decide("noid",()=>vqApproveQueuedWithoutId(req),`${j} aprobado sin ID`)}):null,
  rejectInit!==null?el(ReasonBox,{title:"Rechazar verificación",message:`¿Rechazar la verificación de ${j}?`,required:!0,chips:!0,initial:rejectInit,confirmLabel:"Rechazar",busy:busy==="reject",onClose:()=>setRejectInit(null),onConfirm:r=>void decide("reject",()=>ke(req.docId,r.trim()),`${j} rechazado`)}):null,
  docReject!==null?el(ReasonBox,{title:docReject.kind==="vehicle"?"Rechazar vehículo":"Rechazar documento",message:`¿Rechazar «${docReject.label}»?`,required:!1,confirmLabel:"Rechazar",busy:busy!==null,onClose:()=>setDocReject(null),onConfirm:r=>{docReject.kind==="vehicle"?vehAct(docReject.id,"reject",r.trim()):docAct(docReject.id,"reject",r.trim())}}):null,
  light!==null?el(Lightbox,{media:light,onClose:()=>setLight(null)}):null,
  reAuthEl||null);
}

// ── Daily selfie (face check) review — same endpoints as the ficha ────
const VQ_FC_CHECKS=["Se ve la cara completa","Es la misma persona del perfil","Cumple la norma de vestimenta"];
function FaceReview({fc,narrow,onBack,onDecided,onSkip,onModal,keysRef}){
 const nav=useNavigate();
 const[det,setDet]=React.useState(null),[busy,setBusy]=React.useState(null),[confirm,setConfirm]=React.useState(!1),[light,setLight]=React.useState(null);
 const[checks,setChecks]=React.useState([!1,!1,!1]),[cmp,setCmp]=React.useState(null);
 const ctl=React.useRef(null);
 React.useEffect(()=>{let off=!1;ua(fc.user_id).then(d=>{if(!off)setDet(d)}).catch(x=>console.warn("[Verification] driver detail not loaded",vqMsg(x)));return()=>{off=!0}},[fc.user_id]);
 const name=fc.driver_name||`Conductor #${fc.user_id}`;
 const selfie=fc.file_path?S(fc.file_path):null,avatar=fc.photo_url?S(fc.photo_url):null;
 const lic=det&&det.license_front_url?S(det.license_front_url):null;
 const phone=det&&typeof det.phone=="string"?det.phone:"";
 const ms=vqAge(fc.created_at);
 const act=async verb=>{setBusy(verb);let done=!1;try{verb==="approve"?await approveFaceCheck(fc.id):await rejectFaceCheck(fc.id);y.success(verb==="approve"?`Selfie de ${name} aprobada`:`Selfie de ${name} rechazada · se le avisa y queda desconectado`);done=!0}catch(x){console.warn("[Verification] face check decision failed",vqMsg(x));V(`No se pudo revisar la selfie: ${vqMsg(x)}`,()=>void act(verb))}finally{setBusy(null);setConfirm(!1)}if(done)onDecided(fc.id)};
 const toggle=i=>vqToggle(setChecks,i);
 useKeys(keysRef,k=>{
  if(k==="a"){if(busy===null){void act("approve");return!0}return!1}
  if(k==="r"){if(busy===null){setConfirm(!0);return!0}return!1}
  return vqViewKeys(k,3,toggle,ctl);
 });
 const options=[avatar?["profile","Foto de perfil",avatar]:null,lic?["license","Licencia (frente)",lic]:null].filter(Boolean);
 const pick=options.find(o=>o[0]===cmp)||options[0]||null;
 const day=vqShort(fc.created_at,!0);
 const panes=[{key:"fc",label:"Selfie del día",sub:day,url:selfie,missing:selfie===null},...(pick?[{key:pick[0],label:pick[1],sub:"",url:pick[2],missing:!1}]:[])];
 const viewer=el("section",{className:"vq-panel vq-view","aria-label":`Selfie del día de ${name}`},
  narrow?el(BackRow,{onBack}):null,
  el(PersonHead,{urls:avatar?[avatar]:[],name,tag:vqRoleTag("driver",det&&det.gender),driver:!0,
   pill:el("span",{className:`vq-w ${vqTone(ms)}`,style:{marginLeft:0,fontSize:11.5}},`Espera ${vqAgeTxt(ms)}`),
   sub:[`#${fc.user_id}`,`selfie del día enviada el ${day}`,det?(d=>d!=="—"?d:null)(vqDevice(det)):null].filter(Boolean).join(" · "),
   onFicha:()=>nav(`/personas/driver/sql_${fc.user_id}`),phone,onCall:()=>onModal({kind:"call",name,phone}),onWrite:()=>onModal({kind:"write",id:fc.user_id,name})}),
  el("div",{className:"vq-docs"},
   el("button",{type:"button",className:"vq-doc on"},el("span",{className:"th"},selfie?el("img",{src:selfie,alt:""}):el(Ico,{n:"cam",s:18})),el("span",null,"Selfie del día",el("small",{className:selfie?"ok":"bad"},selfie?"✓ subida":"Falta"))),
   options.length>0?el("span",{className:"vq-mut",style:{fontSize:12,flex:"none"}},"Comparar con"):null,
   options.map(o=>el("button",{key:o[0],type:"button",className:"vq-doc"+(pick&&pick[0]===o[0]?" on":""),onClick:()=>setCmp(o[0])},el("span",{className:"th"},el("img",{src:o[2],alt:""})),el("span",null,o[1],el("small",{className:"vq-mut"},o[0]==="profile"?"la de su perfil":"su licencia"))))),
  el(Stage,{panes,focus:0,ctlRef:ctl,onOpen:setLight}),
  el("div",{className:"vq-data"},
   el("div",{key:"n"},"Conductor",el("b",{title:name},name)),
   el("div",{key:"p"},"Teléfono",el("b",null,phone?vqPhone(phone):"—")),
   el("div",{key:"e"},"Enviada",el("b",null,day)),
   el("div",{key:"i"},"ID de usuario",el("b",null,`#${fc.user_id}`))));
 const side=el("aside",{className:"vq-panel vq-rp","aria-label":"Decisión"},
  el("div",{className:"vq-cap"},el("span",null,"REVISA"),el("span",{className:"cnt"},`${checks.filter(Boolean).length} de 3`)),
  el(Checklist,{items:VQ_FC_CHECKS,checks,onToggle:toggle}),
  el("div",{className:"vq-dec"},
   el("button",{type:"button",className:"vq-btn lg gold",disabled:busy!==null,onClick:()=>void act("approve")},el(Ico,{n:"check"}),busy==="approve"?"Aprobando…":"Aprobar",el(Kbd,{k:"A"})),
   el("div",{className:"row"},
    el("button",{type:"button",className:"vq-btn lg red",disabled:busy!==null,onClick:()=>setConfirm(!0)},el(Ico,{n:"x"}),busy==="reject"?"Rechazando…":"Rechazar",el(Kbd,{k:"R"})),
    el("button",{type:"button",className:"vq-btn lg",onClick:onSkip},"Saltar",el(Kbd,{k:"S"})))),
  el("div",{className:"vq-done"},"Rechazar la desconecta y le avisa que no cumple las normas de vestimenta."),
  el("div",{className:"vq-hint"},el(Ico,{n:"chev",s:13}),el("span",null,"Al decidir, pasa sola a la siguiente selfie.")),
  el(KeyLegend,{items:[[["A"],"aprobar"],[["R"],"rechazar"],[["S"],"saltar"],[["J","K"],"siguiente / anterior"],[["+","−"],"zoom"],[["L"],"lupa"],[["1","3"],"revisa"],[["/"],"buscar"]]}));
 return el(React.Fragment,null,viewer,side,
  confirm?el(ConfirmBox,{title:"Rechazar selfie",message:`¿Rechazar y desconectar a ${name}? Se le notificará que no cumple las normas de vestimenta.`,confirmLabel:"Rechazar y desconectar",danger:!0,busy:busy==="reject",onCancel:()=>setConfirm(!1),onConfirm:()=>void act("reject")}):null,
  light!==null?el(Lightbox,{media:light,onClose:()=>setLight(null)}):null);
}

// ── Riders who never sent an ID (dueño 2026-12-10, "los pasajeros que se registran no puedo aprobarlos y no me aparece para aprobarlos").
/*! guard-pin verification_no_id_tab: pestaña "Sin identificación" = GET /admin/riders/without-id; "Aprobar sin ID" = PATCH /admin/verifications/{id} {action:"approve",without_id:true} (dueño eligió aprobar sin ID) */
const VQ_HOW={phone:"teléfono",password:"correo",google:"Google",apple:"Apple"};
function vqNidName(r){return`${r.first_name||""} ${r.last_name||""}`.trim()||`Pasajero #${r.id}`}
function NoIdReview({r,narrow,onBack,onDecided,onSkip,onModal,keysRef}){
 const nav=useNavigate();
 const[busy,setBusy]=React.useState(!1),[confirm,setConfirm]=React.useState(!1);
 const name=vqNidName(r),ms=vqAge(r.created_at),avatar=r.photo_url?S(r.photo_url):null,phone=r.phone||"";
 const approve=async()=>{setBusy(!0);let done=!1;try{await ge(`/admin/verifications/${r.id}`,{action:"approve",reason:"",without_id:!0});try{ee.invalidate()}catch(x){console.warn("[Verification] cache invalidate failed",vqMsg(x))}y.success(`${name} aprobado · ya puede pedir viajes`);done=!0}catch(x){console.warn("[Verification] approve without ID failed",vqMsg(x));V(`No se pudo aprobar a ${name}: ${vqMsg(x)}`,()=>void approve())}finally{setBusy(!1);setConfirm(!1)}if(done)onDecided(r.id)};
 useKeys(keysRef,k=>{if(k==="a"&&!busy){setConfirm(!0);return!0}return!1});
 const cell=(k,v)=>el("div",{key:k},k,el("b",{title:v},v));
 const viewer=el("section",{className:"vq-panel vq-view","aria-label":`Pasajero ${name}`},
  narrow?el(BackRow,{onBack,label:"Volver a la lista"}):null,
  el(PersonHead,{urls:avatar?[avatar]:[],name,tag:"PASAJERO",driver:!1,
   pill:el("span",{className:"vq-w gold",style:{marginLeft:0,fontSize:11.5}},"Sin identificación"),
   sub:[`#${r.id}`,`se registró el ${vqShort(r.created_at,!0)}`,(d=>d!=="—"?d:null)(vqDevice(r))].filter(Boolean).join(" · "),
   onFicha:()=>nav(`/personas/rider/sql_${r.id}`),phone,onCall:()=>onModal({kind:"call",name,phone}),onWrite:()=>onModal({kind:"write",id:r.id,name})}),
  el("div",{className:"vq-stage short"},el("div",{className:"vq-pane"},el("div",{className:"msg"},el(Ico,{n:"shield",s:30,style:{color:"#E8C547"}}),el("b",{style:{color:"#e9e9ee",fontSize:14}},"No ha mandado su identificación"),"La app se la pide la primera vez que intenta pedir un viaje y lo aprueba sola si el nombre coincide con el documento."))),
  el("div",{className:"vq-data"},
   cell("Teléfono",phone?vqPhone(phone):"—"),
   cell("Correo",r.email||"—"),
   cell("Se registró",`${vqShort(r.created_at)} · hace ${vqAgeTxt(ms)}`),
   cell("Por",vqHow(r)),
   cell("Teléfono que usa",vqDevice(r)),
   cell("Viajes",String(r.trips||0)),
   cell("ID de usuario",`#${r.id}`),
   cell("Cuenta","Sin verificar")));
 const side=el("aside",{className:"vq-panel vq-rp","aria-label":"Decisión"},
  el("div",{className:"vq-noid",style:{marginTop:0}},
   el("b",null,"Aprobar sin ID"),el("span",{className:"vq-rl r",style:{marginLeft:6,verticalAlign:"2px"}},"SOLO PASAJEROS"),
   el("p",null,"Si lo apruebas aquí, recibe el aviso “Cuenta verificada” y puede pedir viajes sin escanear su ID."),
   el("button",{type:"button",className:"vq-btn lg gold wide",disabled:busy,onClick:()=>setConfirm(!0)},el(Ico,{n:"shield",s:15}),busy?"Aprobando…":"Aprobar sin ID",el(Kbd,{k:"A"}))),
  el("div",{className:"vq-dec"},el("button",{type:"button",className:"vq-btn lg wide",onClick:onSkip},"Saltar",el(Kbd,{k:"S"}))),
  el("div",{className:"vq-hint"},el(Ico,{n:"chev",s:13}),el("span",null,"Al aprobar le llega «Cuenta verificada» y pasa solo al siguiente.")),
  el(KeyLegend,{items:[[["A"],"aprobar sin ID"],[["S"],"saltar"],[["J","K"],"siguiente / anterior"],[["/"],"buscar"]]}));
 return el(React.Fragment,null,viewer,side,
  confirm?el(ConfirmBox,{title:"Aprobar sin identificación",message:`¿Aprobar a ${name} sin identificación? Podrá pedir viajes sin escanear su ID y le llega el aviso «Cuenta verificada».`,confirmLabel:"Aprobar sin ID",busy,onCancel:()=>setConfirm(!1),onConfirm:()=>void approve()}):null);
}

// ── The page ──────────────────────────────────────────────────────────
const VQ_TABS=[["pending","Por revisar"],["selfies","Selfies diarias"],["noid","Sin identificación"],["waitlist","Lista de espera"],["approved","Aprobados"],["rejected","Rechazados"],["all","Todos"]];
const VQ_ROLES=[["","Todos"],["rider","Pasajeros"],["driver","Conductores"]];
const VQ_PAGE=50;
// Filtro por estado (dueño 2026-11-30, "quiero ver todos los de new york"): el estado donde se registró para manejar (driveState).
const VQ_STATES={AL:"Alabama",AK:"Alaska",AZ:"Arizona",AR:"Arkansas",CA:"California",CO:"Colorado",CT:"Connecticut",DE:"Delaware",DC:"Washington D. C.",FL:"Florida",GA:"Georgia",HI:"Hawái",ID:"Idaho",IL:"Illinois",IN:"Indiana",IA:"Iowa",KS:"Kansas",KY:"Kentucky",LA:"Luisiana",ME:"Maine",MD:"Maryland",MA:"Massachusetts",MI:"Míchigan",MN:"Minnesota",MS:"Misisipi",MO:"Misuri",MT:"Montana",NE:"Nebraska",NV:"Nevada",NH:"Nuevo Hampshire",NJ:"Nueva Jersey",NM:"Nuevo México",NY:"Nueva York",NC:"Carolina del Norte",ND:"Dakota del Norte",OH:"Ohio",OK:"Oklahoma",OR:"Oregón",PA:"Pensilvania",PR:"Puerto Rico",RI:"Rhode Island",SC:"Carolina del Sur",SD:"Dakota del Sur",TN:"Tennessee",TX:"Texas",UT:"Utah",VT:"Vermont",VA:"Virginia",WA:"Washington",WV:"Virginia Occidental",WI:"Wisconsin",WY:"Wyoming"};
const VQ_STATE_EN={"alabama":"AL","alaska":"AK","arizona":"AZ","arkansas":"AR","california":"CA","colorado":"CO","connecticut":"CT","delaware":"DE","district of columbia":"DC","florida":"FL","georgia":"GA","hawaii":"HI","idaho":"ID","illinois":"IL","indiana":"IN","iowa":"IA","kansas":"KS","kentucky":"KY","louisiana":"LA","maine":"ME","maryland":"MD","massachusetts":"MA","michigan":"MI","minnesota":"MN","mississippi":"MS","missouri":"MO","montana":"MT","nebraska":"NE","nevada":"NV","new hampshire":"NH","new jersey":"NJ","new mexico":"NM","new york":"NY","north carolina":"NC","north dakota":"ND","ohio":"OH","oklahoma":"OK","oregon":"OR","pennsylvania":"PA","puerto rico":"PR","rhode island":"RI","south carolina":"SC","south dakota":"SD","tennessee":"TN","texas":"TX","utah":"UT","vermont":"VT","virginia":"VA","washington":"WA","west virginia":"WV","wisconsin":"WI","wyoming":"WY"};
function vqState(r){const v=String(r&&r.driveState||"").trim();if(!v)return"";const u=v.toUpperCase();if(u.length===2&&VQ_STATES[u])return u;return VQ_STATE_EN[v.toLowerCase()]||""}
// Where a person's scroll lives: the grid is sized from its top to the
// bottom of the window, whatever scrolls the panel's main area.
function vqScrollTop(n){let t=0;for(let p=n&&n.parentElement;p;p=p.parentElement){if(p.scrollTop)t+=p.scrollTop}return t+(window.scrollY||0)}
function vqPreload(urls){if(typeof Image=="undefined")return;for(const u of urls){if(!u||vqIsVideo(u))continue;const i=new Image();i.decoding="async";i.src=u}}

function Page({onRetry}){
 vqCss();ensureProfileCss();
 const nav=useNavigate();
 const{rows,loading,error,rosterWarning}=qe();
 const[role,setRole]=React.useState(""),[tab,setTab]=React.useState("pending"),[search,setSearch]=React.useState(""),[limit,setLimit]=React.useState(VQ_PAGE),[st,setSt]=React.useState("");
 const[sel,setSel]=React.useState(null),[fcSel,setFcSel]=React.useState(null),[open,setOpen]=React.useState(!1);
 const[layout,setLayout]=React.useState("wide"),[compact,setCompact]=React.useState(!1),[tight,setTight]=React.useState(!1);
 const wrapRef=React.useRef(null),gridRef=React.useRef(null),searchRef=React.useRef(null),selRef=React.useRef(null),keysRef=React.useRef(null),moveRef=React.useRef(null);
 const[gh,setGh]=React.useState(null);
 const[modal,setModal]=React.useState(null);
 const[tools,setTools]=React.useState(!1),[syncing,setSyncing]=React.useState(!1),[backf,setBackf]=React.useState(!1),[cleaning,setCleaning]=React.useState(!1),[orphans,setOrphans]=React.useState(null);
 const toolsRef=React.useRef(null);
 React.useEffect(()=>{const n=wrapRef.current;if(!n||typeof ResizeObserver=="undefined")return;const ro=new ResizeObserver(es=>{const w=es[0]&&es[0].contentRect?es[0].contentRect.width:n.clientWidth;if(w<40)return;setLayout(w<760?"narrow":w<960?"mid":"wide");setCompact(w<1300);setTight(w<1100)});ro.observe(n);return()=>ro.disconnect()},[]);
 React.useEffect(()=>{if(!tools)return;const f=e=>{if(toolsRef.current&&!toolsRef.current.contains(e.target))setTools(!1)};document.addEventListener("mousedown",f);return()=>document.removeEventListener("mousedown",f)},[tools]);
 // Daily selfies: GET /admin/face-checks/pending, again after every verdict and once a minute.
 const[fcs,setFcs]=React.useState(null),[fcErr,setFcErr]=React.useState(null);
 const loadFc=React.useCallback(async()=>{try{const d=await Ze("/admin/face-checks/pending",{retry:{maxAttempts:1}});setFcs(d!==null&&typeof d=="object"&&Array.isArray(d.face_checks)?d.face_checks:[]);setFcErr(null)}catch(x){console.warn("[Verification] daily selfies not loaded",vqMsg(x));setFcErr(vqMsg(x))}},[]);
 React.useEffect(()=>{loadFc();const t=setInterval(()=>{if(document.visibilityState==="visible")loadFc()},6e4);return()=>clearInterval(t)},[loadFc]);
 // Riders without an ID: GET /admin/riders/without-id, again after every approval and once a minute.
 const[noid,setNoid]=React.useState(null),[noidErr,setNoidErr]=React.useState(null),[nidSel,setNidSel]=React.useState(null);
 const loadNoid=React.useCallback(async()=>{try{const d=await Ze("/admin/riders/without-id",{retry:{maxAttempts:1}});setNoid(d!==null&&typeof d=="object"&&Array.isArray(d.riders)?d.riders:[]);setNoidErr(null)}catch(x){console.warn("[Verification] riders without ID not loaded",vqMsg(x));setNoidErr(vqMsg(x))}},[]);
 React.useEffect(()=>{loadNoid();const t=setInterval(()=>{if(document.visibilityState==="visible")loadNoid()},6e4);return()=>clearInterval(t)},[loadNoid]);

 const bAll=React.useMemo(()=>wa(rows,role),[rows,role]);
 const stList=React.useMemo(()=>{const c={};for(const r of bAll){const k=vqState(r);if(k)c[k]=(c[k]||0)+1}return Object.entries(c).sort((x,z)=>z[1]-x[1]||(VQ_STATES[x[0]]||x[0]).localeCompare(VQ_STATES[z[0]]||z[0]))},[bAll]);
 const b=React.useMemo(()=>st?bAll.filter(r=>vqState(r)===st):bAll,[bAll,st]);
 const cnt=React.useMemo(()=>Sa(b),[b]);
 const rc=React.useMemo(()=>({"":rows.length,rider:rows.filter(d=>d.role==="rider").length,driver:rows.filter(d=>d.role==="driver").length}),[rows]);
 const oldestFirst=tab==="pending"||tab==="waitlist";
 const list=React.useMemo(()=>{if(tab==="selfies"||tab==="noid")return[];const l=ka(b,tab,search);if(oldestFirst)l.sort((x,z)=>vqTs(x.submittedAt,Infinity)-vqTs(z.submittedAt,Infinity));return l},[b,tab,search,oldestFirst]);
 const noidList=React.useMemo(()=>{const q=search.trim().toLowerCase(),qd=q.replace(/\D/g,"");return(noid||[]).filter(r=>q===""||vqNidName(r).toLowerCase().includes(q)||String(r.email||"").toLowerCase().includes(q)||String(r.id)===q.replace(/^#/,"")||(qd.length>=3&&String(r.phone||"").replace(/\D/g,"").includes(qd)))},[noid,search]);
 const fcList=React.useMemo(()=>{const q=search.trim().toLowerCase();const l=(fcs||[]).filter(f=>q===""||String(f.driver_name||"").toLowerCase().includes(q)||String(f.user_id).includes(q));return[...l].sort((x,z)=>vqTs(x.created_at,Infinity)-vqTs(z.created_at,Infinity))},[fcs,search]);
 const oldest=React.useMemo(()=>{let m=null;for(const r of b)if(r.status==="pending"){const t=vqTs(r.submittedAt,null);t!==null&&(m===null||t<m)&&(m=t)}return m},[b]);
 // "Hoy": requests decided today (Miami day) — the reviewedAt every verdict
 // writes, panel or app. No "sin ID" count: nothing stored tells them apart.
 const today=React.useMemo(()=>{const k=vqDayKey(Date.now());let a=0,r=0,w=0;for(const x of b){if(x.status==="pending")continue;const t=vqTs(x.reviewedAt,null);if(t===null||vqDayKey(t)!==k)continue;x.status==="approved"?a++:x.status==="rejected"?r++:x.status==="waitlist"&&w++}return{a,r,w,n:a+r+w}},[b]);
 React.useEffect(()=>{setLimit(VQ_PAGE)},[tab,role,search,st]);
 React.useEffect(()=>{setOpen(!1)},[tab]);
 const narrow=layout==="narrow";
 // Keep a selection: on a wide page the first of the queue opens by itself.
 React.useEffect(()=>{if(tab==="selfies"||tab==="noid")return;if(sel!==null&&list.some(r=>r.docId===sel))return;if(narrow){if(sel!==null){setSel(null);setOpen(!1)}return}setSel(list.length>0?list[0].docId:null)},[list,sel,narrow,tab]);
 React.useEffect(()=>{if(tab!=="selfies")return;if(fcSel!==null&&fcList.some(f=>f.id===fcSel))return;if(narrow){if(fcSel!==null){setFcSel(null);setOpen(!1)}return}setFcSel(fcList.length>0?fcList[0].id:null)},[fcList,fcSel,narrow,tab]);
 React.useEffect(()=>{if(tab!=="noid")return;if(nidSel!==null&&noidList.some(r=>r.id===nidSel))return;if(narrow){if(nidSel!==null){setNidSel(null);setOpen(!1)}return}setNidSel(noidList.length>0?noidList[0].id:null)},[noidList,nidSel,narrow,tab]);

 const current=tab==="selfies"||tab==="noid"?null:list.find(r=>r.docId===sel)||null;
 const fcCur=tab==="selfies"?fcList.find(f=>f.id===fcSel)||null:null;
 const decided=React.useCallback(id=>{const i=list.findIndex(r=>r.docId===id),nx=i>=0?list[i+1]||list[i-1]||null:null;setSel(nx?nx.docId:null);if(!nx)setOpen(!1)},[list]);
 const nidCur=tab==="noid"?noidList.find(r=>r.id===nidSel)||null:null;
 const nidDecided=React.useCallback(id=>{const i=noidList.findIndex(r=>r.id===id),nx=i>=0?noidList[i+1]||noidList[i-1]||null:null;setNidSel(nx?nx.id:null);if(!nx)setOpen(!1);setNoid(l=>(l||[]).filter(r=>r.id!==id));loadNoid()},[noidList,loadNoid]);
 const fcDecided=React.useCallback(id=>{const i=fcList.findIndex(f=>f.id===id),nx=i>=0?fcList[i+1]||fcList[i-1]||null:null;setFcSel(nx?nx.id:null);if(!nx)setOpen(!1);loadFc()},[fcList,loadFc]);

 const selfiesTab=tab==="selfies",noidTab=tab==="noid";
 const ids=noidTab?noidList.map(r=>r.id):selfiesTab?fcList.map(f=>f.id):list.map(r=>r.docId);
 const curId=noidTab?nidSel:selfiesTab?fcSel:sel;
 const setCur=noidTab?setNidSel:selfiesTab?setFcSel:setSel;
 // J / K / S (and "Saltar"): the next or previous person of the same list.
 const move=(d,say)=>{if(ids.length===0)return!1;const i=ids.indexOf(curId),n=i<0?0:i+d;if(n<0||n>=ids.length){if(say)y.info(d>0?"Es la última de la lista":"Es la primera de la lista");return!1}setCur(ids[n]);if(n>=limit)setLimit(l=>Math.max(l,n+1));setOpen(!0);return!0};
 moveRef.current=move;
 const skip=()=>void move(1,!0);
 React.useEffect(()=>{const n=selRef.current;if(n&&typeof n.scrollIntoView=="function")n.scrollIntoView({block:"nearest"})},[curId,tab]);
 // The next person's photos load while this one is reviewed.
 React.useEffect(()=>{const i=ids.indexOf(curId);if(i<0)return;const nx=i+1<ids.length?ids[i+1]:null;if(nx===null)return;if(noidTab)return;if(selfiesTab){const f=fcList.find(x=>x.id===nx);f&&vqPreload([f.file_path?S(f.file_path):null]);return}const r=list.find(x=>x.docId===nx);r&&vqPreload(_a(r).slice(0,3).map(p=>p.url))},[curId,tab]);// eslint-disable-line
 // Keyboard: A aprobar, R rechazar, S saltar, J/K siguiente/anterior,
 // 1-4 the checklist, + − zoom, L lupa, / buscar. Never while typing in a
 // field, never with a dialog open, never with Ctrl/⌘/Alt.
 React.useEffect(()=>{const f=e=>{if(e.defaultPrevented||e.ctrlKey||e.metaKey||e.altKey||e.isComposing)return;const t=e.target;if(t&&(t.isContentEditable||/^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName||"")))return;if(document.querySelector('.up-modal-bg,[role="dialog"],[aria-modal="true"]'))return;const k=e.key.length===1?e.key.toLowerCase():e.key;
  if(k==="/"){const s=searchRef.current;if(s){s.focus();s.select();e.preventDefault()}return}
  if(k==="j"){if(moveRef.current&&moveRef.current(1,!1))e.preventDefault();return}
  if(k==="k"){if(moveRef.current&&moveRef.current(-1,!1))e.preventDefault();return}
  if(k==="s"){if(moveRef.current){moveRef.current(1,!0);e.preventDefault()}return}
  const h=keysRef.current;if(h&&h(k))e.preventDefault()};
  window.addEventListener("keydown",f);return()=>window.removeEventListener("keydown",f)},[]);
 // The three columns fill the window down to its bottom edge.
 React.useLayoutEffect(()=>{const measure=()=>{const n=gridRef.current;if(!n||layout!=="wide"){setGh(h=>h===null?h:null);return}const docTop=n.getBoundingClientRect().top+vqScrollTop(n);const h=Math.max(560,Math.round(window.innerHeight-docTop-18));setGh(o=>o!==null&&Math.abs(o-h)<2?o:h)};measure();window.addEventListener("resize",measure);return()=>window.removeEventListener("resize",measure)},[layout,rosterWarning,error,tab]);

 const sync=async()=>{setTools(!1);setSyncing(!0);try{await ja();y.success("Cachés sincronizados · la cola se refresca sola");onRetry()}catch(d){console.warn("[Verification] sync failed",vqMsg(d));y.error(`No se pudo sincronizar: ${vqMsg(d)}`,{label:"Reintentar",onPress:()=>void sync()})}finally{setSyncing(!1)}};
 const backfill=async()=>{setTools(!1);setBackf(!0);try{await ba();y.success("Backfill lanzado · los conductores aprobados se re-sincronizan")}catch(d){console.warn("[Verification] backfill failed",vqMsg(d));y.error(`No se pudo lanzar el backfill: ${vqMsg(d)}`,{label:"Reintentar",onPress:()=>void backfill()})}finally{setBackf(!1)}};
 const clean=async()=>{setTools(!1);setCleaning(!0);try{const d=await it();d.length===0?y.info("No hay fichas huérfanas: todas apuntan a cuentas existentes."):setOrphans(d)}catch(d){console.warn("[Verification] orphan check failed",vqMsg(d));y.error(`No se pudo comprobar el backend: ${vqMsg(d)}`,{label:"Reintentar",onPress:()=>void clean()})}finally{setCleaning(!1)}};
 const cleanGo=async()=>{const d=orphans||[];setCleaning(!0);try{const ok=await rt(d),m=Fa(d.length,ok);ok===d.length?y.success(m):y.error(m);setOrphans(null)}catch(x){console.warn("[Verification] orphan cleanup failed",vqMsg(x));y.error(`No se pudo limpiar: ${vqMsg(x)}`)}finally{setCleaning(!1)}};

 if(error!==null)return el("div",{className:"vq-page"},
  el("div",{className:"vq-top"},el("div",null,el("h1",null,"Verificación"))),
  el("div",{className:"vq-note err",style:{margin:0}},`No se pudieron cargar las solicitudes: ${error}`),
  el("div",null,el("button",{type:"button",className:"vq-btn",onClick:onRetry},"Reintentar")));

 const hideQueue=narrow&&open,hideReview=narrow&&!open;
 const qRows=noidTab?noidList:selfiesTab?fcList:list;
 const pos=ids.indexOf(curId);
 const searching=search.trim()!=="";
 const empty=noidTab?(noid===null?null:noidErr!==null&&noid.length===0?["No se pudo cargar la lista",noidErr]:searching?["Sin resultados",`Nada coincide con «${search.trim()}»`]:["Nadie sin identificación","Todos los pasajeros ya mandaron su ID o están aprobados"]):selfiesTab?(fcs===null?null:fcErr!==null&&fcs.length===0?["No se pudieron cargar las selfies",fcErr]:searching?["Sin resultados",`Nada coincide con «${search.trim()}»`]:["Sin selfies por revisar","Cuando un conductor mande su selfie del día aparece aquí"]):
  searching?["Sin resultados",`Nada coincide con «${search.trim()}»`]:tab==="pending"?["Sin verificaciones pendientes","Toda solicitud revisada aparece en Aprobados o Rechazados"]:["Sin solicitudes de verificación","Cuando alguien envíe sus documentos aparecerá aquí"];
 const tabCount=k=>k==="noid"?(noid===null?"…":noid.length):k==="selfies"?(fcs===null?"…":fcs.length):k==="all"?cnt.all:cnt[k];
 const cols=layout==="wide"?(tight?"224px minmax(0,1fr) 256px":compact?"252px minmax(0,1fr) 276px":"286px minmax(0,1fr) 300px"):layout==="mid"?"256px minmax(0,1fr)":"minmax(0,1fr)";
 const gridStyle=layout==="wide"&&gh!==null?{gridTemplateColumns:cols,gridTemplateRows:"minmax(0,1fr)",height:gh}:{gridTemplateColumns:cols};
 const sub=noidTab?[el("b",{key:"n"},`${noid?noid.length:0} pasajero${noid&&noid.length===1?"":"s"} sin identificación`)," · nunca la han mandado"]:
  selfiesTab?[el("b",{key:"n"},`${fcs?fcs.length:0} selfie${fcs&&fcs.length===1?"":"s"} del día por revisar`)]:
  [el("b",{key:"n"},`${cnt.pending} por revisar`),oldest!==null?" · la más vieja espera ":null,oldest!==null?el("b",{key:"o",className:"hot"},vqAgeTxt(Date.now()-oldest)):null];
 const reviewProps={narrow,onBack:()=>setOpen(!1),onSkip:skip,onModal:setModal,keysRef};
 const stLabel=st?(VQ_STATES[st]||st):"Estado";

 return el("div",{ref:wrapRef,className:"vq-page vq-"+layout+(compact?" vq-compact":"")},
  el("div",{className:"vq-top"},
   el("div",{style:{flex:"1 1 260px",minWidth:0}},
    el("h1",null,"Verificación"),
    el("div",{className:"vq-sub"},sub)),
   el("div",{className:"vq-tr"},
    !loading&&!selfiesTab&&!noidTab&&(today.n>0||cnt.pending>0)?el("div",{className:"vq-prog",title:"Solicitudes decididas hoy (hora de Miami), también las que la app aprobó sola"},
     el("div",null,el("b",null,`Hoy: ${today.n} revisada${today.n===1?"":"s"}`),el("small",null,today.n===0?"ninguna todavía":[today.a?`${today.a} aprobada${today.a===1?"":"s"}`:null,today.r?`${today.r} rechazada${today.r===1?"":"s"}`:null,today.w?`${today.w} en lista de espera`:null].filter(Boolean).join(" · "))),
     el("div",{className:"vq-meter",role:"progressbar","aria-valuemin":0,"aria-valuemax":today.n+cnt.pending,"aria-valuenow":today.n},el("i",{style:{width:`${today.n+cnt.pending>0?Math.round(today.n/(today.n+cnt.pending)*1000)/10:0}%`}}))):null,
    el("label",{className:"vq-search"},el(Ico,{n:"search",s:15}),el("input",{ref:searchRef,"aria-label":"Buscar en verificación",placeholder:"Nombre, teléfono o correo",value:search,onChange:e=>setSearch(e.target.value),onKeyDown:e=>{if(e.key==="Escape"){e.currentTarget.blur()}}}),el(Kbd,{k:"/"})),
    el("div",{ref:toolsRef,style:{position:"relative"}},
     el("button",{type:"button",className:"vq-btn","aria-expanded":tools,onClick:()=>setTools(v=>!v)},el(Ico,{n:"sliders",s:15}),syncing||backf||cleaning?"Trabajando…":"Herramientas",el(Ico,{n:"chevd",s:14})),
     tools?el("div",{className:"vq-menu"},
      el("button",{type:"button",className:"vq-mi",disabled:syncing,onClick:()=>void sync()},"Sincronizar",el("small",null,"Recarga los cachés del roster y de veredictos")),
      el("button",{type:"button",className:"vq-mi",disabled:backf,onClick:()=>void backfill()},"Backfill",el("small",null,"Re-sincroniza a los conductores aprobados")),
      el("button",{type:"button",className:"vq-mi",disabled:cleaning,onClick:()=>void clean()},"Limpiar huérfanas",el("small",null,"Borra fichas de cuentas que ya no existen"))):null))),
  rosterWarning!==null&&rosterWarning!==void 0?el("div",{className:"vq-note warn",style:{margin:0}},rosterWarning):null,
  el("div",{className:"vq-filters"},
   el("div",{className:"vq-seg",role:"tablist","aria-label":"Qué revisar"},VQ_TABS.map(([k,l])=>el("button",{key:k,type:"button",role:"tab","aria-selected":tab===k,className:tab===k?"on":"",onClick:()=>setTab(k)},l,el("em",null,String(tabCount(k)))))),
   selfiesTab||noidTab?null:el("div",{className:"vq-seg","aria-label":"Quién"},VQ_ROLES.map(([k,l])=>el("button",{key:"r"+k,type:"button",className:role===k?"on":"",onClick:()=>setRole(k)},l,k===""?null:el("em",null,String(rc[k]))))),
   /*! guard-pin verification_state_filter: "Estado" = driveState de cada solicitud (dueño 2026-11-30) */
   selfiesTab||noidTab?null:el("label",{className:"vq-dd"+(st?" on":"")},el("span",null,stLabel),el(Ico,{n:"chevd",s:14}),el("select",{"aria-label":"Estado",value:st,onChange:e=>setSt(e.target.value)},el("option",{value:""},"Todos los estados"),(st&&!stList.some(x=>x[0]===st)?[[st,0],...stList]:stList).map(([k,n])=>el("option",{key:k,value:k},`${VQ_STATES[k]||k} · ${n}`))))),
  el("div",{ref:gridRef,className:"vq-grid",style:gridStyle},
   el("div",{className:"vq-panel vq-qp"+(hideQueue?" vq-hide":"")},
    el("div",{className:"vq-qh"},el("span",null,oldestFirst||selfiesTab?"MÁS VIEJOS PRIMERO":"MÁS RECIENTES PRIMERO"),el("span",null,qRows.length===0?"":pos>=0?`${pos+1} de ${qRows.length}`:`${qRows.length}`)),
    el("div",{className:"vq-ql"},
     (noidTab?noid===null:selfiesTab?fcs===null:loading)?[0,1,2,3,4,5].map(i=>el("div",{key:i,className:"vq-skel"})):
     qRows.length===0?el("div",{className:"vq-empty"},empty?el("b",null,empty[0]):null,empty?empty[1]:null):
     noidTab?noidList.slice(0,limit).map(r=>{const nm=vqNidName(r),rms=vqAge(r.created_at),on=r.id===nidSel;return el("button",{key:"nid"+r.id,ref:on?selRef:void 0,type:"button",className:"vq-qi"+(on?" on":""),onClick:()=>{setNidSel(r.id);setOpen(!0)}},
       el(VqAvatar,{urls:r.photo_url?[S(r.photo_url)]:[],name:nm}),
       el("span",{style:{flex:"1 1 auto",minWidth:0}},el("span",{style:{display:"flex",alignItems:"center",gap:6}},el("span",{className:"n"},nm),el("span",{className:"vq-w gray"},vqAgeTxt(rms))),el("span",{className:"s"},el("span",{className:"vq-rl r"},"PASAJERO"),el("span",null,vqHow(r)))))}):
     selfiesTab?fcList.slice(0,limit).map(f=>{const fms=vqAge(f.created_at),nm=f.driver_name||`Conductor #${f.user_id}`,on=f.id===fcSel;return el("button",{key:f.id,ref:on?selRef:void 0,type:"button",className:"vq-qi"+(on?" on":""),onClick:()=>{setFcSel(f.id);setOpen(!0)}},
       el(VqAvatar,{urls:[f.file_path?S(f.file_path):null,f.photo_url?S(f.photo_url):null].filter(Boolean),name:nm}),
       el("span",{style:{flex:"1 1 auto",minWidth:0}},el("span",{style:{display:"flex",alignItems:"center",gap:6}},el("span",{className:"n"},nm),el("span",{className:`vq-w ${vqTone(fms)}`},vqAgeTxt(fms))),el("span",{className:"s"},el("span",{className:"vq-rl d"},"CONDUCTOR"),el("span",null,"selfie del día"))))}):
     list.slice(0,limit).map(r=>{const rms=vqAge(r.submittedAt),rs=VQ_STATUS[r.status]||VQ_STATUS.pending,on=r.docId===sel;return el("button",{key:r.docId,ref:on?selRef:void 0,type:"button",className:"vq-qi"+(on?" on":""),onClick:()=>{setSel(r.docId);setOpen(!0)}},
       el(VqAvatar,{urls:ie(r),name:D(r)}),
       el("span",{style:{flex:"1 1 auto",minWidth:0}},
        el("span",{style:{display:"flex",alignItems:"center",gap:6}},el("span",{className:"n"},D(r)),r.status==="pending"?el("span",{className:`vq-w ${vqTone(rms)}`},vqAgeTxt(rms)):el("span",{className:`vq-w ${rs[0]}`},r.status==="waitlist"?"En espera":rs[1])),
        el("span",{className:"s"},el("span",{className:`vq-rl ${r.role==="driver"?"d":"r"}`},r.role==="driver"?"CONDUCTOR":"PASAJERO"),el("span",null,vqSummary(r)))))}),
     qRows.length>limit?el("div",{style:{padding:"10px 12px"}},el("button",{type:"button",className:"vq-btn wide",onClick:()=>setLimit(n=>n+VQ_PAGE)},`Mostrar ${Math.min(VQ_PAGE,qRows.length-limit)} más de ${qRows.length-limit}`)):null)),
   el("div",{className:"vq-contents"+(hideReview?" vq-hide":"")},
    noidTab?(nidCur?el(NoIdReview,{key:"nid"+nidCur.id,r:nidCur,...reviewProps,onDecided:nidDecided}):el("div",{className:"vq-panel vq-span"},el("div",{className:"vq-empty"},noid===null?"Cargando…":"No hay pasajeros sin identificación"))):
    selfiesTab?(fcCur?el(FaceReview,{key:"fc"+fcCur.id,fc:fcCur,...reviewProps,onDecided:fcDecided}):el("div",{className:"vq-panel vq-span"},el("div",{className:"vq-empty"},fcs===null?"Cargando…":"No hay selfies por revisar"))):
    current?el(Review,{key:current.docId,req:current,...reviewProps,onDecided:decided}):el("div",{className:"vq-panel vq-span"},el("div",{className:"vq-empty"},loading?"Cargando…":"Elige a alguien de la cola")))),
  modal!==null&&modal.kind==="call"?el(CallModal,{name:modal.name,phone:modal.phone,onClose:()=>setModal(null),toast:m=>y.success(m)}):null,
  modal!==null&&modal.kind==="write"?el(WriteBox,{id:modal.id,name:modal.name,onClose:()=>setModal(null),navigate:nav}):null,
  orphans!==null?el(ConfirmBox,{title:`Limpiar ${orphans.length} ficha${orphans.length===1?"":"s"}`,message:"Sus cuentas ya no existen en el backend, así que estas fichas no corresponden a ningún usuario. No se toca ninguna cuenta activa ni ningún perfil.",confirmLabel:"Limpiar",danger:!0,busy:cleaning,onCancel:()=>setOrphans(null),onConfirm:()=>void cleanGo()}):null);
}

function VerificationQueue(){const[k,setK]=React.useState(0);return el(Page,{key:k,onRetry:()=>setK(n=>n+1)})}
export{VerificationQueue};
