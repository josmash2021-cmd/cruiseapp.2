/* trip-page css-modern: CSS del diseño moderno (TQ_CSS, clases tq-). Parte de trip-page-Cruise2026.js (chunk escrito a mano, CLAUDE.md #30; ver docs/panel_map.md). */
// guard-pin trip_page_modern: la página del viaje moderna (dueño 2026-12-14, dibujo aprobado trip_finished / trip_live / trip_vip_pending): encabezado con el carro de la categoría, barra de 6 pasos, mapa + línea de tiempo + ruta a la izquierda, pasajero | conductor, dinero, chats del viaje y Waybill a la derecha.
const TQ_CSS=`
.tq{display:flex;flex-direction:column;gap:12px;min-width:0;font-family:Inter,system-ui,sans-serif;color:#e9e9ee;--tq-card:#14141a;--tq-line:#1f1f27;--tq-line2:#2a2a33}
.tq *{box-sizing:border-box}
.tq button{font-family:inherit}
.tq-card{background:var(--tq-card);border:1px solid var(--tq-line);border-radius:18px;padding:13px 16px;position:relative;min-width:0}
.tq-h3{margin:0;font-size:14px;font-weight:800;display:flex;align-items:center;gap:8px;color:#fff}
.tq-h3 .r{margin-left:auto;font-size:12px;font-weight:600;color:#8b8b96;display:flex;gap:6px;align-items:center}
.tq-lnk{color:#E8C547;font-weight:700;font-size:12px;display:inline-flex;gap:4px;align-items:center;white-space:nowrap;background:none;border:0;padding:0;cursor:pointer}
.tq-lnk svg{width:13px;height:13px}
.tq-btn{border-radius:11px;padding:9px 14px;font-weight:700;border:1px solid var(--tq-line2);background:#16161c;color:#e9e9ee;display:inline-flex;gap:7px;align-items:center;justify-content:center;font-size:13px;white-space:nowrap;cursor:pointer;line-height:1.2}
.tq-btn svg{width:15px;height:15px;flex:none}
.tq-btn:hover{background:#1d1d25}
.tq-btn:disabled{opacity:.42;cursor:default}
.tq-btn.gold{background:#E8C547;color:#16130a;border-color:#E8C547}
.tq-btn.goldo{background:#E8C5471a;color:#E8C547;border-color:#E8C54766}
.tq-btn.blue{background:#3B82F61f;color:#8DB5FF;border-color:#3B82F655}
.tq-btn.red{background:#FF453A1f;color:#FF6B61;border-color:#FF453A55}
.tq-btn.sm{padding:6px 10px;font-size:12px;border-radius:9px}
.tq-pill{font-size:11.5px;font-weight:700;border-radius:20px;padding:3px 9px;display:inline-flex;gap:6px;align-items:center;white-space:nowrap}
.tq-dot{width:8px;height:8px;border-radius:50%;display:inline-block;flex:none}
.p-green{color:#5BD879;background:#34C7591f}.p-blue{color:#6CA2FF;background:#3B82F622}.p-red{color:#FF7B72;background:#FF453A22}.p-gold{color:#E8C547;background:#E8C54722}.p-grey{color:#a3a3b0;background:#ffffff0d}
.tq-hero{background:var(--tq-card);border:1px solid var(--tq-line);border-radius:20px;overflow:visible;position:relative}
.tq-hero.vip{background:linear-gradient(100deg,#1f1a0d 0%,#16150f 22%,#14141a 46%);border-color:#2c2717}
.tq-hero.live{background:linear-gradient(100deg,#0f1a2e 0%,#131826 24%,#14141a 50%);border-color:#1d2a42}
.tq-hrow{display:grid;grid-template-columns:36px 122px minmax(0,1fr) auto;gap:16px;align-items:center;padding:12px 18px 9px}
.tq-back{width:36px;height:36px;border-radius:50%;border:1px solid var(--tq-line2);background:#17171e;display:grid;place-items:center;color:#cfcfd8;align-self:start;margin-top:2px;cursor:pointer;padding:0}
.tq-back svg{width:16px;height:16px;transform:rotate(180deg)}
.tq-hcar{display:flex;flex-direction:column;align-items:center;gap:1px}
.tq-hcar .tag{letter-spacing:.12em;font-size:10px;font-weight:800;color:#a3a3b0}
.tq-hcar.vipc .tag{color:#E8C547}
.tq-carimg{position:relative;display:grid;place-items:center}
.tq-carimg::before{content:"";position:absolute;inset:18% 4% 8%;background:radial-gradient(closest-side,#3a3a48aa,transparent);border-radius:50%}
.tq-carimg img{position:relative;width:100%;display:block;filter:drop-shadow(0 6px 6px #0008) brightness(1.18)}
.tq-ht{min-width:0}
.tq-l1{display:flex;align-items:center;gap:10px;white-space:nowrap;min-width:0}
.tq-l1 h1{font-size:25px;margin:0;font-weight:800;letter-spacing:-.01em;color:#fff}
.tq-when{color:#8b8b96;font-size:12.5px;font-weight:500;margin-left:2px;overflow:hidden;text-overflow:ellipsis}
.tq-l2{display:flex;gap:6px;margin-top:7px;flex-wrap:wrap;overflow:hidden;max-height:58px}
.tq-hc{font-size:11.5px;font-weight:700;border-radius:8px;padding:3px 8px;display:inline-flex;gap:5px;align-items:center;white-space:nowrap;background:#ffffff0d;color:#c9c9d2;border:1px solid #ffffff0a}
.tq-hc svg{width:12px;height:12px}
.tq-hc.vip{color:#E8C547;background:#E8C5471a;border-color:#E8C54755;letter-spacing:.04em}
.tq-hc.cruise{color:#E8C547;background:#E8C5470f;border-color:#E8C54733}
.tq-hc.port{color:#9fd3ff;background:#3B82F614;border-color:#3B82F633}
.tq-l3{display:flex;align-items:center;gap:8px;margin-top:9px;font-size:13.5px;white-space:nowrap;min-width:0}
.tq-l3 .a,.tq-l3 .b{width:11px;height:11px;border-radius:50%;flex:none}
.tq-l3 .a{border:3px solid #E8C547}.tq-l3 .b{border:3px solid #fff}
.tq-l3 b{font-weight:700;overflow:hidden;text-overflow:ellipsis;min-width:0;color:#fff}
.tq-l3 i{font-style:normal;color:#8b8b96;font-weight:600;font-size:12.5px;flex:none}
.tq-l3 i u{text-decoration:none;color:#6f6f7a}
.tq-l3 .ar{color:#4f4f5a;flex:none;display:flex}.tq-l3 .ar svg{width:14px;height:14px}
.tq-hr{display:flex;flex-direction:column;align-items:flex-end;gap:10px;align-self:stretch;justify-content:space-between}
.tq-acts{display:flex;gap:8px;flex-wrap:wrap;justify-content:flex-end}
.tq-status{text-align:right;line-height:1.15}
.tq-status .big{font-size:21px;font-weight:800;letter-spacing:-.01em}
.tq-status .s{font-size:12px;color:#8b8b96;margin-top:3px;font-weight:500}
.c-green{color:#5BD879}.c-blue{color:#7FAEFF}.c-gold{color:#E8C547}.c-red{color:#FF7B72}
.tq-stp{position:relative;display:grid;padding:9px 18px 9px;border-top:1px solid #ffffff0b}
.tq-seg{position:absolute;top:19px;height:3px;border-radius:2px}
.tq-seg.done{background:#E8C547}
.tq-seg.cur{background:linear-gradient(90deg,#E8C547 0%,#3B82F6 38%,#3B82F6 52%,#2a2a33 52%)}
.tq-seg.pend{background:repeating-linear-gradient(90deg,#34343e 0 5px,transparent 5px 9px)}
.tq-seg.wait{background:repeating-linear-gradient(90deg,#E8C547 0 6px,transparent 6px 10px)}
.tq-seg.red{background:#FF453A88}
.tq-dur{position:absolute;top:11px;transform:translateX(-50%);font-size:10.5px;font-weight:700;color:#b9b9c4;background:#14141a;border:1px solid #2a2a33;border-radius:10px;padding:1px 7px;white-space:nowrap;z-index:2}
.tq-hero.vip .tq-dur{background:#151510}.tq-hero.live .tq-dur{background:#14161f}
.tq-dur.cur{color:#8DB5FF;border-color:#3B82F655}.tq-dur.gd{color:#E8C547;border-color:#E8C54766}
.tq-st{display:flex;flex-direction:column;align-items:center;text-align:center;position:relative;min-width:0}
.tq-nd{width:22px;height:22px;border-radius:50%;display:grid;place-items:center;position:relative;z-index:1}
.tq-nd.done{background:#E8C547;color:#16130a}.tq-nd.done svg{width:13px;height:13px;stroke-width:3}
.tq-nd.cur{background:#0f1830;border:3px solid #3B82F6;box-shadow:0 0 0 5px #3B82F62b}
.tq-nd.cur::after{content:"";width:7px;height:7px;border-radius:50%;background:#7FAEFF}
.tq-nd.wait{background:#1d1709;border:3px solid #E8C547;box-shadow:0 0 0 5px #E8C5472b}
.tq-nd.wait::after{content:"";width:7px;height:7px;border-radius:50%;background:#E8C547}
.tq-nd.pend{background:#14141a;border:2px solid #3a3a45}
.tq-nd.red{background:#FF453A;color:#fff}.tq-nd.red svg{width:12px;height:12px;stroke-width:3}
.tq-st .lb{font-size:12.5px;font-weight:700;margin-top:6px;white-space:nowrap;color:#fff}
.tq-st .tm{font-size:11.5px;color:#8b8b96;font-weight:600;white-space:nowrap}
.tq-st.pend .lb{color:#8b8b96}.tq-st .tm.est{color:#6f6f7a;font-style:italic}
.tq-st.cur .lb{color:#9EC0FF}.tq-st.cur .tm{color:#7FAEFF}
.tq-st.wait .lb{color:#E8C547}.tq-st.wait .tm{color:#c9a83a}
.tq-st.red .lb{color:#FF7B72}
.tq-vipban{display:grid;grid-template-columns:40px minmax(0,1fr) minmax(160px,250px) 84px auto;gap:14px;align-items:center;margin:0 18px 10px;padding:9px 12px 9px 10px;border-radius:14px;background:linear-gradient(90deg,#3a2f0e,#2a2410 45%,#211d10);border:1px solid #E8C54788;box-shadow:0 0 0 3px #E8C54714}
.tq-vipban .crown{width:40px;height:40px;border-radius:11px;background:#E8C547;color:#16130a;display:grid;place-items:center}
.tq-vipban .crown svg{width:21px;height:21px}
.tq-vipban .vt b{display:block;font-size:14.5px;font-weight:800;color:#fff}
.tq-vipban .vt small{display:block;font-size:12px;color:#d9cfa8;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tq-vsl{display:flex;align-items:center;gap:9px;font-size:11.5px;font-weight:700;color:#cdbf8e}
.tq-vsl input{flex:1;accent-color:#E8C547;cursor:pointer;min-width:60px}
.tq-vpc{text-align:center;line-height:1.1}.tq-vpc b{display:block;font-size:20px;font-weight:800;color:#E8C547}.tq-vpc small{font-size:11px;color:#d9cfa8;font-weight:600;white-space:nowrap}
.tq-vipban .err{grid-column:2/-1;color:#FF9A7A;font-size:12px}
.tq-grid{display:grid;grid-template-columns:minmax(0,624px) minmax(0,1fr);gap:14px;align-items:start}
.tq-colA,.tq-colR{display:flex;flex-direction:column;gap:12px;min-width:0}
.tq-duo{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1fr);gap:12px;align-items:stretch;min-width:0}
.tq-stack{display:flex;flex-direction:column;gap:12px;min-width:0}
@media(max-width:1500px){.tq-grid{grid-template-columns:minmax(0,1fr) minmax(0,1fr)}}
@media(max-width:1180px){.tq-grid{grid-template-columns:minmax(0,1fr)}.tq-hrow{grid-template-columns:36px 96px minmax(0,1fr)}.tq-hr{grid-column:1/-1;align-items:stretch}.tq-acts{justify-content:flex-start}.tq-status{text-align:left}}
@media(max-width:760px){.tq-duo{grid-template-columns:minmax(0,1fr)}.tq-hrow{grid-template-columns:36px minmax(0,1fr)}.tq-hcar{display:none}.tq-stp{overflow-x:auto}.tq-vipban{grid-template-columns:40px minmax(0,1fr)}.tq-people{grid-template-columns:minmax(0,1fr)!important}.tq-people .vr{display:none}}
.tq-map{position:relative;height:380px;border-radius:18px;overflow:hidden;box-shadow:0 0 0 1px var(--tq-line);background:#0f1626}
.tq-map>.tp-canvas{position:absolute;inset:0}
.tq-glass{background:#0b0b10e0;border:1px solid #ffffff14;border-radius:13px;backdrop-filter:blur(6px);box-shadow:0 6px 20px #0007}
.tq-mtl{position:absolute;left:12px;top:12px;padding:9px 12px;z-index:3;max-width:calc(100% - 80px);pointer-events:none}
.tq-mtl .t{font-weight:800;font-size:13.5px;display:flex;gap:7px;align-items:center;color:#fff}
.tq-mtl .s{font-size:12px;color:#a3a3b0;margin-top:1px}.tq-mtl .s b{color:#fff}
.tq-zoom{position:absolute;right:12px;top:12px;display:flex;flex-direction:column;overflow:hidden;padding:0;z-index:3}
.tq-zoom button{width:32px;height:30px;display:grid;place-items:center;color:#e9e9ee;background:none;border:0;cursor:pointer;padding:0}
.tq-zoom button+button{border-top:1px solid #ffffff14}.tq-zoom svg{width:15px;height:15px}
.tq-mbr{position:absolute;right:12px;bottom:34px;display:flex;gap:8px;z-index:3}
.tq-mbr .tq-btn{background:#0b0b10e0;border-color:#ffffff1c;padding:7px 11px;font-size:12px}
.tq-mbr .tq-btn.on{color:#8DB5FF;border-color:#3B82F666}
.tq-legend{position:absolute;left:12px;bottom:34px;padding:7px 11px;font-size:11.5px;color:#c9c9d2;display:flex;gap:12px;align-items:center;z-index:3;pointer-events:none}
.tq-legend span{display:flex;gap:6px;align-items:center;white-space:nowrap}
.tq-legend i{display:inline-block;width:18px;height:4px;border-radius:2px}
.tq-mlab{position:absolute;top:50%;font:700 11.5px Inter,system-ui,sans-serif;white-space:nowrap;padding:4px 8px;border-radius:9px;background:#0b0b10eb;border:1px solid #ffffff1a;display:flex;gap:6px;align-items:center;box-shadow:0 4px 12px #0008;color:#fff;pointer-events:none}
.tq-mlab.r{left:calc(100% + 9px);transform:translateY(-50%)}.tq-mlab.l{right:calc(100% + 9px);transform:translateY(-50%)}
.tq-mlab.u{left:50%;top:auto;bottom:calc(100% + 6px);transform:translateX(-50%)}
.tq-mlab em{font-style:normal;color:#9a9aa5;font-weight:600}.tq-mlab .k{color:#E8C547}
.tq-mlab.g{border-color:#E8C54755}.tq-mlab.bl{border-color:#3B82F666;color:#cfe0ff}.tq-mlab.gr{border-color:#34C75966;color:#d4f5dc}
.tq-mlab img{width:15px;height:15px;border-radius:3px;background:#fff;object-fit:cover}
.tq-mlab .av{width:18px;height:18px;border-radius:50%;overflow:hidden;background:#333;display:grid;place-items:center;font-size:8px}
.tq-mlab .av img{width:100%;height:100%;border-radius:0;object-fit:cover}
.tp-car.on-pickup svg path{fill:#3B82F6;stroke:#fff}.tp-car.on-trip svg path{fill:#34C759;stroke:#fff}
.tp-car .tq-mlab{position:absolute}
.tp-car.on-pickup{background:rgba(59,130,246,.22)}.tp-car.on-trip{background:rgba(52,199,89,.22)}
.tq-people{display:grid;grid-template-columns:minmax(0,1fr) 1px minmax(0,1fr);padding:0}
.tq-people .vr{background:var(--tq-line)}
.tq-ps{padding:13px 16px 14px;min-width:0;display:flex;flex-direction:column}
.tq-ps .hd{display:flex;align-items:center;gap:8px;font-size:10.5px;letter-spacing:.09em;color:#8b8b96;font-weight:800}
.tq-ps .hd .id{margin-left:auto;letter-spacing:0;font-size:11.5px;color:#6f6f7a;font-weight:600}
.tq-lvl{font-size:10.5px;font-weight:800;letter-spacing:.02em;border-radius:7px;padding:1px 7px;display:inline-flex;gap:4px;align-items:center}
.tq-lvl.oro{color:#16130a;background:linear-gradient(135deg,#f6dc77,#c9a22e)}
.tq-lvl.platino{color:#11161d;background:linear-gradient(135deg,#eef2f7,#9fb0c4)}
.tq-lvl.elite{color:#fff;background:linear-gradient(135deg,#7c5cff,#3b2aa8)}
.tq-pid{display:flex;gap:12px;align-items:center;margin-top:10px;min-width:0}
.tq-pid .nm{font-size:17px;font-weight:800;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#fff}
.tq-pid .ln{font-size:12.5px;color:#a3a3b0;display:flex;gap:6px;align-items:center;white-space:nowrap;margin-top:1px;overflow:hidden}
.tq-pid .ln .sep{color:#4a4a55}
.tq-stars{color:#E8C547;display:inline-flex;align-items:center;gap:2px;font-weight:700}.tq-stars svg{width:11px;height:11px}
.tq-av{border-radius:50%;overflow:hidden;flex:none;display:grid;place-items:center;background:#2a2a33;color:#cfcfd8;font-weight:800;position:relative}
.tq-av img{width:100%;height:100%;object-fit:cover;display:block}
.tq-av img.face{position:absolute;height:auto;max-width:none;object-fit:initial}
.tq-ring{border-radius:50%;padding:3px;flex:none;display:inline-block}
.tq-ring .tq-av{box-shadow:0 0 0 2px #0b0b0f}
.tq-facts{display:grid;grid-template-columns:1fr 1fr;gap:6px;margin-top:9px}
.tq-fact{background:#ffffff06;border:1px solid #ffffff0b;border-radius:11px;padding:6px 10px;min-width:0}
.tq-fact small{display:block;font-size:10.5px;color:#7d7d88;font-weight:600}
.tq-fact b{font-size:12.5px;font-weight:700;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;display:block;color:#fff}
.tq-veh{display:grid;grid-template-columns:92px minmax(0,1fr);gap:10px;align-items:center;margin-top:9px;background:#ffffff06;border:1px solid #ffffff0b;border-radius:12px;padding:5px 10px 5px 6px}
.tq-veh .vn{font-size:13px;font-weight:700;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#fff}
.tq-veh .vs{font-size:11.5px;color:#8b8b96;display:flex;gap:5px;align-items:center;margin-top:3px;white-space:nowrap;overflow:hidden}
.tq-plate{display:inline-flex;align-items:center;gap:5px;font:700 11px/1 Consolas,"Segoe UI Mono",monospace;letter-spacing:.06em;color:#e9e9ee;background:#1c1c24;border:1px solid #2e2e38;border-radius:6px;padding:3px 6px;white-space:nowrap}
.tq-plate i{font-style:normal;font:800 9px Inter,sans-serif;color:#16130a;background:#cfcfd6;border-radius:3px;padding:1px 3px;letter-spacing:0}
.tq-pact{display:grid;grid-template-columns:repeat(3,1fr);gap:7px;margin-top:auto;padding-top:11px}
.tq-pact .tq-btn{padding:7px 8px;font-size:12.5px}
.tq-nodrv{width:62px;height:62px;border-radius:50%;border:2px dashed #E8C54788;display:grid;place-items:center;color:#E8C547;font-weight:800;font-size:22px;flex:none}
.tq-mtop{display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-top:11px}
.tq-mbox{border-radius:13px;padding:8px 11px;background:#ffffff07;border:1px solid #ffffff0c;min-width:0}
.tq-mbox small{font-size:11px;color:#8b8b96;font-weight:600;display:block;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tq-mbox b{font-size:20px;font-weight:800;letter-spacing:-.01em;display:block;margin-top:1px;color:#fff}
.tq-mbox em{font-style:normal;font-size:11px;color:#8b8b96;font-weight:600}
.tq-mbox.g{background:linear-gradient(160deg,#2a2412,#17160f);border-color:#E8C54744}.tq-mbox.g b{color:#E8C547}
.tq-rows{margin-top:8px}
.tq-rw{display:flex;align-items:center;gap:8px;padding:4.5px 0;font-size:13px;border-bottom:1px solid #ffffff09}
.tq-rw:last-child{border-bottom:0}
.tq-rw .k{color:#a3a3b0;white-space:nowrap;display:flex;gap:6px;align-items:center;min-width:0;overflow:hidden}
.tq-rw .v{margin-left:auto;font-weight:700;white-space:nowrap;color:#fff}
.tq-rw.strong .k{color:#e9e9ee;font-weight:700}
.tq-rw .v.gd{color:#E8C547}.tq-rw .v.gr{color:#5BD879}.tq-rw .v.mu{color:#8b8b96;font-weight:600}
.tq-sep{height:4px}
.tq-pct{font-size:11px;font-weight:800;color:#E8C547;border:1px solid #E8C54766;border-radius:7px;padding:1px 6px;display:inline-flex;gap:3px;align-items:center;background:none;cursor:pointer}
.tq-pct svg{width:11px;height:11px}
.tq-note{margin-top:9px;border-radius:12px;padding:8px 11px;font-size:12.5px;color:#cfcfd8;background:#ffffff07;border:1px solid #ffffff0c;display:flex;gap:8px;align-items:flex-start;line-height:1.4}
.tq-note svg{width:14px;height:14px;flex:none;margin-top:2px;color:#E8C547}
.tq-note.ok{color:#7BE0A6}.tq-note.bad{color:#FF9A7A}
.tq-mbtns{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1fr);gap:7px;margin-top:10px}
.tq-mbtns .tq-btn{padding:8px;font-size:12.5px;overflow:hidden}
.tq-lock{font-size:11px;color:#7d7d88;text-align:center;margin-top:4px}
.tq-mfoot{margin-top:12px;padding-top:10px;border-top:1px solid #ffffff0b;display:flex;align-items:center;gap:8px;font-size:12.5px}
.tq-mfoot .rc{display:flex;gap:9px;align-items:center;min-width:0}
.tq-ico{width:28px;height:28px;border-radius:9px;border:1px solid var(--tq-line2);background:#17171e;display:grid;place-items:center;color:#cfcfd8;flex:none}.tq-ico svg{width:14px;height:14px}
.tq-mfoot .rc b{display:block;font-size:12.5px;color:#fff}.tq-mfoot .rc small{color:#8b8b96;font-size:11px;display:block;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tq-mfoot .x{margin-left:auto;display:flex;gap:6px}
.tq-tl{margin-top:10px}
.tq-ti{display:grid;grid-template-columns:20px minmax(0,1fr) auto;gap:0 9px;position:relative}
.tq-ti .rl{display:flex;flex-direction:column;align-items:center}
.tq-ti .dt{width:12px;height:12px;border-radius:50%;margin-top:3px;flex:none}
.tq-ti .dt.done{background:#E8C547;box-shadow:0 0 0 3px #E8C54722}
.tq-ti .dt.cur{background:#3B82F6;box-shadow:0 0 0 4px #3B82F633}
.tq-ti .dt.wait{background:#1d1709;border:3px solid #E8C547;box-shadow:0 0 0 4px #E8C54726}
.tq-ti .dt.pend{border:2px solid #3a3a45}
.tq-ti .dt.red{background:#FF453A;box-shadow:0 0 0 3px #FF453A33}
.tq-ti .ln{width:2px;flex:1;background:#E8C54788;margin:3px 0 0;min-height:10px}
.tq-ti .ln.pend{background:repeating-linear-gradient(#3a3a45 0 3px,transparent 3px 6px)}
.tq-ti .ln.cur{background:linear-gradient(#3B82F6,#3B82F633)}
.tq-ti .tx{padding-bottom:7px;min-width:0}
.tq-ti .tx b{font-size:13px;font-weight:700;display:block;white-space:nowrap;color:#fff}
.tq-ti .tx small{display:block;font-size:11.5px;color:#8b8b96;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tq-ti .tm{font-size:12px;font-weight:700;color:#d4d4dc;white-space:nowrap;padding-top:1px}
.tq-ti .tm.mu{color:#6f6f7a;font-weight:600}.tq-ti .tm.est{color:#7FAEFF;font-style:italic;font-weight:600}
.tq-ti.pend .tx b{color:#8b8b96}.tq-ti.cur .tx b{color:#9EC0FF}.tq-ti.wait .tx b{color:#E8C547}.tq-ti.red .tx b{color:#FF7B72}
.tq-gap{display:grid;grid-template-columns:20px minmax(0,1fr);gap:0 9px;margin:-4px 0 4px}
.tq-gap span{font-size:11px;font-weight:700;color:#b9b9c4;background:#ffffff0a;border-radius:7px;padding:1px 7px;justify-self:start;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:100%}
.tq-gap span.cur{color:#8DB5FF;background:#3B82F61a}.tq-gap span.gd{color:#E8C547;background:#E8C54714}.tq-gap span.rd{color:#FF7B72;background:#FF453A1a}
.tq-rails{display:grid;grid-template-columns:14px minmax(0,1fr) auto;gap:0 10px;margin-top:11px}
.tq-rails .a,.tq-rails .b{width:12px;height:12px;border-radius:50%;margin-top:3px;display:block}
.tq-rails .a{border:3px solid #E8C547}.tq-rails .b{border:3px solid #fff}
.tq-rails .vl{width:2px;background:linear-gradient(#E8C547,#fff);margin:3px auto;height:30px;display:block}
.tq-rails .nm{font-size:13px;font-weight:700;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#fff}
.tq-rails .ad{font-size:11.5px;color:#8b8b96;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;padding-bottom:9px}
.tq-rails .t{font-size:12px;font-weight:700;color:#d4d4dc;white-space:nowrap;text-align:right}
.tq-rails .t.est{color:#7FAEFF;font-style:italic;font-weight:600}
.tq-rails .t small{display:block;font-size:10.5px;color:#7d7d88;font-weight:600;font-style:normal}
.tq-dest{margin-top:4px;border-radius:13px;padding:9px 10px;display:grid;grid-template-columns:38px minmax(0,1fr);gap:10px;align-items:center;background:#3B82F60f;border:1px solid #3B82F62e}
.tq-dest.miss{background:#E8C5470b;border-color:#E8C54733}
.tq-dest .lg{width:38px;height:38px;border-radius:10px;background:#fff;display:grid;place-items:center;overflow:hidden}
.tq-dest .lg img{width:34px;height:34px;object-fit:contain}
.tq-dest .lg.pl{background:#1b2333;color:#8DB5FF}.tq-dest .lg.pl svg{width:19px;height:19px}
.tq-dest small{display:block;font-size:10.5px;color:#8b8b96;font-weight:700;letter-spacing:.04em;text-transform:uppercase}
.tq-dest b{display:block;font-size:12.5px;font-weight:700;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#fff}
.tq-dest .ft{display:flex;justify-content:space-between;align-items:center;margin-top:2px;font-size:11.5px;color:#8b8b96;gap:8px}
.tq-dest .ft>span:first-child{white-space:nowrap;overflow:hidden;text-overflow:ellipsis;min-width:0}
.tq-route .cp-row{margin-top:6px;border-radius:13px;padding:9px 10px;background:#3B82F60f;border:1px solid #3B82F62e}
.tq-dnote{margin-top:10px;border-top:1px solid #ffffff0b;padding-top:9px}
.tq-dnote .h{display:flex;align-items:center;gap:6px;font-size:10.5px;letter-spacing:.08em;color:#8b8b96;font-weight:800}
.tq-dnote .h .tq-lnk{margin-left:auto;letter-spacing:0}
.tq-dnote p{margin:6px 0 0;background:#ffffff07;border:1px solid #ffffff0c;border-radius:11px;padding:7px 10px;font-size:12.5px;color:#d9d9e0;line-height:1.35;white-space:pre-wrap;overflow-wrap:anywhere}
.tq-dnote .sys{font-size:11px;color:#8b8b96;margin-top:4px;white-space:pre-wrap}
.tq-chat{display:grid;grid-template-columns:32px minmax(0,1fr) auto;gap:10px;align-items:center;padding:8px 0;border-bottom:1px solid #ffffff09;cursor:pointer;background:none;border-left:0;border-right:0;border-top:0;width:100%;text-align:left;color:inherit}
.tq-chat:last-of-type{border-bottom:0}
.tq-chat b{font-size:13px;font-weight:700;display:block;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;color:#fff}
.tq-chat small{font-size:11.5px;color:#8b8b96;display:block;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tq-chat .tm{font-size:11px;color:#8b8b96;text-align:right;white-space:nowrap;display:flex;flex-direction:column;align-items:flex-end;gap:3px}
.tq-empty{font-size:12px;color:#7d7d88;padding:8px 0 2px;display:flex;gap:8px;align-items:center}.tq-empty svg{width:14px;height:14px}
.tq-cbtns{display:grid;grid-template-columns:1fr 1fr;gap:7px;margin-top:9px}
.tq-cbtns.one{grid-template-columns:1fr}
.tq-cbtns .tq-btn{font-size:12px;padding:7px 8px;overflow:hidden}
.tq-wb{margin-top:10px;background:#f4f2ec;color:#1b1b20;border-radius:12px;padding:10px 12px 9px;position:relative;box-shadow:inset 0 0 0 1px #ffffff40}
.tq-wb .wh{display:flex;justify-content:space-between;align-items:baseline;border-bottom:1.5px solid #1b1b20;padding-bottom:5px;gap:8px}
.tq-wb .wh b{font-size:13px;font-weight:800;letter-spacing:.14em}
.tq-wb .wh span{font-size:10.5px;font-weight:700;color:#4a4a55;font-variant-numeric:tabular-nums;white-space:nowrap}
.tq-wb .wg{display:grid;grid-template-columns:92px minmax(0,1fr);gap:2px 8px;margin-top:6px;font-size:10.6px}
.tq-wb .wg i{font-style:normal;color:#6a6a72;font-weight:600;white-space:nowrap}
.tq-wb .wg b{font-weight:700;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}
.tq-wb .stamp{position:absolute;right:10px;bottom:9px;font-size:9.5px;font-weight:800;letter-spacing:.08em;border:1.5px solid #1f7a3a;color:#1f7a3a;border-radius:5px;padding:1px 5px;transform:rotate(-6deg);background:#f4f2ec}
.tq-wb .stamp.up{border-color:#2558b8;color:#2558b8}.tq-wb .stamp.no{border-color:#b3261e;color:#b3261e}
.tq-wbtns{display:grid;grid-template-columns:1fr 1.5fr;gap:7px;margin-top:9px}
.tq-wbtns .tq-btn{font-size:12px;padding:7px 8px}
.tq-msg{font-size:12px;margin-top:6px;color:#8b8b96}.tq-msg.bad{color:#FF9A7A}.tq-msg.ok{color:#7BE0A6}
.tq-more{position:relative}
.tq-menu{position:absolute;top:calc(100% + 6px);right:0;min-width:240px;background:#1b1b22;border:1px solid #2a2a33;border-radius:14px;padding:6px;display:flex;flex-direction:column;gap:2px;z-index:40;box-shadow:0 14px 34px rgba(0,0,0,.5)}
.tq-menu button{justify-content:flex-start;background:none;border:0;border-radius:9px;padding:9px 10px;width:100%}
.tq-menu button:hover{background:#26262f}
.tq-menu hr{border:0;border-top:1px solid #2a2a33;margin:4px 0}
.tq-items{display:flex;flex-direction:column;gap:2px;max-height:50vh;overflow:auto}
/* Phones and tablets (the shell drops the sidebar below 1024 px): touch-size controls, dialogs that scroll. Desktop untouched. */
@media(max-width:1023px){.tq-btn{min-height:40px}.tq-back{width:40px;height:40px}.tq-zoom button{width:40px;height:40px}.tq-lnk,.tq-pct{position:relative}.tq-lnk::after,.tq-pct::after{content:"";position:absolute;inset:-11px -6px}}
@media(max-width:760px){.tq-vipban{grid-template-columns:40px minmax(0,1fr) auto;gap:10px 12px}.tq-vipban .vt{grid-column:2/-1}.tq-vipban .vt small{white-space:normal}.tq-vipban .tq-vsl{grid-column:1/3}.tq-vsl span{white-space:nowrap}.tq-vsl input{height:32px}.tq-vipban>.tq-btn{grid-column:1/-1}}
@media(max-width:640px){.tq-hrow{gap:10px;padding:12px 14px 9px}.tq-l1{flex-wrap:wrap;white-space:normal;row-gap:4px}.tq-l1 h1{font-size:22px}.tq-when{flex-basis:100%;margin-left:0}
.tq-l3{display:grid;grid-template-columns:11px minmax(0,1fr) auto;gap:7px 8px}.tq-l3 b{max-width:none!important;white-space:nowrap}.tq-l3 .ar{display:none}
.tq-st .lb{font-size:10.5px;white-space:normal;line-height:1.15}.tq-st .tm,.tq-dur{display:none}
.tq-mtl{max-width:calc(100% - 76px)}.tq-legend{bottom:82px}
.tq-more{position:static}.tq-menu{position:fixed;left:10px;right:10px;top:auto;bottom:calc(10px + env(safe-area-inset-bottom));min-width:0;z-index:70}.tq-items{max-height:60vh}.tq-menu button{min-height:44px}}
`;

export{TQ_CSS};
