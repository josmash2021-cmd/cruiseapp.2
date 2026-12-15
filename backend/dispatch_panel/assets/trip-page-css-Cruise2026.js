/* trip-page css: CSS base de la página (clases tp-) y ensureCss() que inyecta las dos hojas. Parte de trip-page-Cruise2026.js (chunk escrito a mano, CLAUDE.md #30; ver docs/panel_map.md). */
import{GOLD}from"./trip-page-util-Cruise2026.js";
import{TQ_CSS}from"./trip-page-css-modern-Cruise2026.js";
const CSS=`
.tp-page{display:flex;flex-direction:column;gap:14px;min-width:0}
.tp-head{display:flex;flex-direction:column;gap:12px;background:#1C1C24;border:1px solid rgba(255,255,255,.06);border-radius:20px;padding:16px 18px;min-width:0}
.tp-head .mb-4{margin-bottom:0!important}
.tp-chips{display:flex;flex-wrap:wrap;gap:8px}
.tp-chip{display:inline-flex;align-items:center;gap:6px;height:26px;padding:0 10px;border-radius:999px;background:#23232D;color:rgba(255,255,255,.75);font:600 12px Inter,system-ui,sans-serif;white-space:nowrap}
.tp-chip.gold{background:rgba(232,197,71,.12);color:${GOLD}}
.tp-actions{display:flex;flex-wrap:wrap;gap:8px;align-items:center}
.tp-moreBox{position:relative}
.tp-more{height:40px;padding:0 14px;border-radius:12px;border:1px solid rgba(255,255,255,.14);background:transparent;color:#fff;font:600 13.5px Inter,system-ui,sans-serif;cursor:pointer}
.tp-more:hover,.tp-more.on{background:#23232D}
.tp-menu{position:absolute;top:calc(100% + 6px);left:0;min-width:230px;background:#23232D;border:1px solid rgba(255,255,255,.1);border-radius:14px;padding:8px;display:flex;flex-direction:column;gap:6px;z-index:40;box-shadow:0 14px 34px rgba(0,0,0,.5)}
.tp-menu>*{width:100%;justify-content:flex-start}
.tp-steps{display:flex;gap:10px;flex-wrap:wrap;background:#1C1C24;border:1px solid rgba(255,255,255,.06);border-radius:18px;padding:14px 18px}
.tp-step{flex:1 1 0;min-width:96px;display:flex;flex-direction:column;gap:6px}
.tp-bar{height:4px;border-radius:4px;background:#2A2A35}
.tp-bar.done{background:${GOLD}}
.tp-bar.now{background:linear-gradient(90deg,${GOLD} 55%,#2A2A35 55%)}
.tp-bar.off{background:#5A5A66}
.tp-sl{font:700 12.5px Inter,system-ui,sans-serif;color:rgba(255,255,255,.45)}
.tp-sl.on{color:#fff}
.tp-st{font:500 11.5px Inter,system-ui,sans-serif;color:rgba(255,255,255,.45)}
.tp-grid{display:grid;grid-template-columns:minmax(0,1.7fr) minmax(0,1fr);gap:14px;align-items:start}
@media(max-width:980px){.tp-grid{grid-template-columns:minmax(0,1fr)}}
.tp-col{display:flex;flex-direction:column;gap:12px;min-width:0}
.tp-map{position:relative;height:430px;border-radius:18px;overflow:hidden;border:1px solid rgba(255,255,255,.08);background:#0f1626}
@media(max-width:620px){.tp-map{height:320px}}
@media(max-width:1023px){.tp-ov{overflow-y:auto;padding:24px 12px calc(16px + env(safe-area-inset-bottom))}}
.tp-map>.tp-canvas{position:absolute;inset:0}
.tp-pill{position:absolute;left:14px;top:14px;z-index:2;max-width:calc(100% - 90px);box-sizing:border-box;background:rgba(20,20,26,.92);border:1px solid rgba(255,255,255,.08);border-radius:14px;padding:9px 13px;display:flex;flex-direction:column;gap:2px;pointer-events:none}
.tp-pill b{font:700 14.5px Inter,system-ui,sans-serif;color:#fff}
.tp-pill span{font:500 12px Inter,system-ui,sans-serif;color:rgba(255,255,255,.62)}
.tp-pill .tp-src{display:inline-flex;align-items:center;gap:5px;margin-top:3px;font:700 10.5px Inter,system-ui,sans-serif;letter-spacing:.05em;text-transform:uppercase;color:rgba(255,255,255,.5)}
.tp-pill .tp-src::before{content:"";width:6px;height:6px;border-radius:50%;background:currentColor}
.tp-pill .tp-src.mine{color:${GOLD}}
.tp-mapbtns{position:absolute;right:12px;bottom:34px;z-index:2;display:flex;gap:8px}
.tp-mapbtn{height:32px;padding:0 12px;border-radius:999px;border:1px solid rgba(255,255,255,.16);background:rgba(20,20,26,.92);color:#fff;font:600 12.5px Inter,system-ui,sans-serif;cursor:pointer}
.tp-mapbtn.on{border-color:${GOLD};color:${GOLD}}
.tp-hint{position:absolute;inset:0;display:grid;place-items:center;pointer-events:none;z-index:2}
.tp-hint span{background:rgba(20,20,26,.88);border-radius:999px;padding:7px 14px;font:500 12px Inter,system-ui,sans-serif;color:#9a9aa4}
.tp-ring{width:18px;height:18px;border-radius:50%;box-sizing:border-box;background:#0f1626;display:grid;place-items:center;box-shadow:0 2px 8px rgba(0,0,0,.5)}
.tp-ring.pick{border:3.5px solid ${GOLD}}
.tp-ring.pick::after{content:"";width:5px;height:5px;border-radius:50%;background:${GOLD}}
.tp-ring.drop{border:3.5px solid #fff}
.tp-car{width:40px;height:40px;display:grid;place-items:center;border-radius:50%;background:rgba(232,197,71,.18)}
.tp-car svg{width:22px;height:22px;transition:transform .6s ease;filter:drop-shadow(0 2px 4px rgba(0,0,0,.6))}
.tp-car.stale{background:rgba(255,255,255,.08)}
.tp-car.stale svg path{fill:#9a9aa4}
.tp-top{display:flex;flex-wrap:wrap;align-items:center;gap:14px;min-width:0}
.tp-back{width:40px;height:40px;border-radius:50%;border:1px solid rgba(255,255,255,.16);background:transparent;color:#fff;font-size:18px;cursor:pointer;flex:none}
.tp-back:hover{background:#23232D}
.tp-titlebox{display:flex;flex-direction:column;gap:8px;flex:1 1 320px;min-width:0}
.tp-tline{display:flex;flex-wrap:wrap;align-items:center;gap:10px}
.tp-h1{margin:0;font:700 24px Inter,system-ui,sans-serif;color:#fff}
.tp-chip.plain{background:#23232D;color:#fff}
.tp-chip.dim{background:#23232D;color:rgba(255,255,255,.55)}
.tp-card{background:#1C1C24;border:1px solid rgba(255,255,255,.06);border-radius:18px;padding:16px 18px;display:flex;flex-direction:column;gap:12px;min-width:0}
.tp-h3{margin:0;font:700 15px Inter,system-ui,sans-serif;color:#fff;display:flex;justify-content:space-between;align-items:center;gap:8px}
.tp-link{border:0;background:transparent;color:${GOLD};font:600 13px Inter,system-ui,sans-serif;cursor:pointer;padding:0}
.tp-link:hover{text-decoration:underline}
.tp-muted{color:rgba(255,255,255,.55);font:500 12.5px Inter,system-ui,sans-serif}
.tp-small{font:500 12px Inter,system-ui,sans-serif;color:rgba(255,255,255,.5)}
.tp-kv{display:flex;justify-content:space-between;gap:12px;font:13.5px Inter,system-ui,sans-serif;padding:8px 0;border-top:1px solid rgba(255,255,255,.06)}
.tp-kv:first-child{border-top:0}
.tp-kv span{color:rgba(255,255,255,.55)}
.tp-kv b{font-weight:600;color:#fff;text-align:right}
.tp-kv.tot{border-top:1px solid rgba(255,255,255,.2)}
.tp-kv.tot span,.tp-kv.tot b{color:#fff;font-weight:700}
.tp-kv.gold b{color:${GOLD}}
.tp-note{background:#14141A;border-radius:12px;padding:10px 12px;font:12.5px/1.45 Inter,system-ui,sans-serif;color:rgba(255,255,255,.72);white-space:pre-wrap;overflow-wrap:anywhere}
.tp-person{display:flex;gap:12px;align-items:center;min-width:0}
.tp-av{width:44px;height:44px;border-radius:50%;flex:none;display:grid;place-items:center;font:800 14px Inter,system-ui,sans-serif;background:rgba(232,197,71,.16);color:${GOLD};object-fit:cover}
.tp-pinfo{display:flex;flex-direction:column;gap:2px;min-width:0}
.tp-pinfo b{font:700 15px Inter,system-ui,sans-serif;color:#fff}
.tp-pinfo span{font:500 12.5px Inter,system-ui,sans-serif;color:rgba(255,255,255,.55)}
.tp-pinfo .tp-live{color:${GOLD};font-weight:600}
.tp-row{display:flex;flex-wrap:wrap;gap:8px}
.tp-row-end{display:flex;flex-wrap:wrap;gap:8px;justify-content:flex-end}
.tp-btn{height:40px;padding:0 14px;border-radius:999px;border:1px solid rgba(255,255,255,.16);background:transparent;color:#fff;font:600 13.5px Inter,system-ui,sans-serif;cursor:pointer;display:inline-flex;align-items:center;justify-content:center;text-decoration:none}
.tp-btn:hover{background:#23232D}
.tp-btn.sm{height:32px;padding:0 12px;font-size:12.5px}
.tp-btn.gold{background:${GOLD};border-color:${GOLD};color:#14141A}
.tp-rail{display:flex;flex-direction:column;gap:16px;position:relative;padding-left:24px}
.tp-stop{position:relative;display:flex;flex-direction:column;gap:2px;min-width:0}
.tp-stop::before{content:"";position:absolute;left:-24px;top:16px;width:12px;height:12px;border-radius:50%;border:3px solid ${GOLD};background:#1C1C24;box-sizing:border-box}
.tp-stop.end::before{border-color:#fff}
.tp-stop:not(.end)::after{content:"";position:absolute;left:-19px;top:28px;bottom:-32px;width:2px;background:linear-gradient(${GOLD},#fff)}
.tp-stop b{font:600 14px Inter,system-ui,sans-serif;color:#fff;overflow-wrap:anywhere}
.tp-tl{display:flex;gap:12px;align-items:flex-start;font:13.5px Inter,system-ui,sans-serif}
.tp-dot{width:10px;height:10px;border-radius:50%;margin-top:4px;flex:none;border:2px solid #4B4B57;box-sizing:border-box}
.tp-dot.on{border-color:${GOLD};background:${GOLD}}
.tp-tlw{flex:1;color:#fff;min-width:0}
.tp-tlt{color:rgba(255,255,255,.5);white-space:nowrap}
.tp-ov{position:fixed;inset:0;background:rgba(5,5,8,.72);display:flex;justify-content:center;align-items:flex-start;padding:80px 16px 16px;box-sizing:border-box;z-index:60}
.tp-dlg{width:100%;max-width:420px;background:#1C1C24;border:1px solid rgba(255,255,255,.08);border-radius:20px;padding:20px;display:flex;flex-direction:column;gap:14px;box-sizing:border-box}
.tp-dh{display:flex;justify-content:space-between;align-items:flex-start;gap:12px}
.tp-dh h2{margin:0;font:700 18px Inter,system-ui,sans-serif;color:#fff}
.tp-x{width:34px;height:34px;border-radius:50%;border:1px solid rgba(255,255,255,.16);background:transparent;color:#fff;font-size:16px;cursor:pointer;flex:none}
.tp-phone{font:700 26px Inter,system-ui,sans-serif;color:#fff;user-select:all}
.tp-skel{height:120px;border-radius:18px;background:linear-gradient(90deg,#1C1C24,#23232D,#1C1C24);background-size:200% 100%;animation:tpsk 1.2s infinite}
@keyframes tpsk{to{background-position:-200% 0}}
.tp-dlg-wide{max-width:600px}
.tp-air{display:flex;flex-wrap:wrap;gap:6px;align-items:center;margin-top:4px}
.tp-airlogo{width:18px;height:18px;border-radius:5px;background:#fff;object-fit:cover;flex:none}
.tp-airlogo.big{width:36px;height:36px;border-radius:9px}
.tp-airlogo.none{display:grid;place-items:center;background:#23232D;color:#fff;font-size:16px}
.tp-airgrid{display:grid;grid-template-columns:repeat(auto-fill,minmax(150px,1fr));gap:8px;max-height:380px;overflow-y:auto}
.tp-airtile{display:flex;flex-direction:column;align-items:flex-start;gap:6px;padding:10px;border-radius:14px;border:1px solid rgba(255,255,255,.1);background:#14141A;color:#F4F4F5;font:600 13px Inter,system-ui,sans-serif;cursor:pointer;text-align:left}
.tp-airtile:hover{border-color:rgba(255,255,255,.25)}
.tp-airtile.on{border-color:#E8C547;background:rgba(232,197,71,.08)}
.tp-stop .tp-link{align-self:flex-start;margin-top:4px}
`;
function ensureCss(){
 if(typeof document==="undefined")return;
 if(!document.getElementById("trm-mapbox-css")){const l=document.createElement("link");l.id="trm-mapbox-css";l.rel="stylesheet";l.href=new URL("./vendor-mapbox-EidcXNcp.css",import.meta.url).href;document.head.appendChild(l)}
 if(!document.getElementById("tp-css")){const s=document.createElement("style");s.id="tp-css";s.textContent=CSS;document.head.appendChild(s)}
 if(!document.getElementById("tq-css")){const s=document.createElement("style");s.id="tq-css";s.textContent=TQ_CSS;document.head.appendChild(s)}
}

export{ensureCss};
