/* Teléfono 3D de verdad para el anuncio de la reserva (dueño 2026-12-17:
   "quiero que sea un teléfono real 3D, no así flat, y animado").

   Un iPhone a sus medidas (70.6 × 146.6 × 8.25 mm, esquinas de 11 mm) hecho
   con three.js r170 (MIT, guardado en vendor/ para funcionar sin internet):
   marco de titanio que refleja un estudio de luz (RoomEnvironment) con un
   reflejo dorado de un lado, vidrio negro, la pantalla REAL de la app como
   textura (con su barra de estado y el aviso "Driver assigned" dibujados en
   el mismo lienzo), la isla y los botones. Gira suave en el espacio y solo
   dibuja mientras su anuncio está en pantalla. Si no hay WebGL, se queda el
   teléfono de CSS (#phone), que sigue llevando la clase .assigned que usan
   las tarjetas flotantes. */
import * as THREE from './vendor/three.module.min.js';
import { RoomEnvironment } from './vendor/RoomEnvironment.js';

const W = 70.6, H = 146.6, D = 8.25, R = 11;
const slide = document.querySelector('.s-reserve');
const box = slide && slide.querySelector('.stagebox');
const cssPhone = document.getElementById('phone');
if (box && cssPhone) start().catch((e) => console.warn('[phone3d] sin 3D:', e));

function rr(w, h, r) {
  const s = new THREE.Shape(), x = -w / 2, y = -h / 2;
  s.moveTo(x + r, y); s.lineTo(x + w - r, y); s.quadraticCurveTo(x + w, y, x + w, y + r);
  s.lineTo(x + w, y + h - r); s.quadraticCurveTo(x + w, y + h, x + w - r, y + h);
  s.lineTo(x + r, y + h); s.quadraticCurveTo(x, y + h, x, y + h - r);
  s.lineTo(x, y + r); s.quadraticCurveTo(x, y, x + r, y);
  return s;
}

/* Plano con esquinas redondeadas y UV de 0 a 1 en su caja (para la pantalla). */
function flat(w, h, r, seg = 24) {
  const g = new THREE.ShapeGeometry(rr(w, h, r), seg);
  const p = g.attributes.position, uv = g.attributes.uv;
  for (let i = 0; i < p.count; i++) uv.setXY(i, (p.getX(i) + w / 2) / w, (p.getY(i) + h / 2) / h);
  uv.needsUpdate = true;
  return g;
}

function loadImg(src) {
  return new Promise((res, rej) => { const i = new Image(); i.onload = () => res(i); i.onerror = rej; i.src = src; });
}

function rrect(g, x, y, w, h, r) {
  g.beginPath(); g.moveTo(x + r, y); g.arcTo(x + w, y, x + w, y + h, r); g.arcTo(x + w, y + h, x, y + h, r);
  g.arcTo(x, y + h, x, y, r); g.arcTo(x, y, x + w, y, r); g.closePath();
}

/* La pantalla = la captura real de la app + barra de estado (+ el aviso). */
async function screenTexture(renderer, src, logo, banner) {
  const img = await loadImg(src);
  const c = document.createElement('canvas'); c.width = 780; c.height = 1688;
  const g = c.getContext('2d');
  g.drawImage(img, 0, 0, 780, 1688);
  g.fillStyle = '#fff'; g.textBaseline = 'middle';
  g.font = '600 34px Inter, sans-serif'; g.fillText('9:41', 92, 62);
  for (let i = 0; i < 4; i++) { const hh = 9 + i * 5; rrect(g, 586 + i * 10, 72 - hh, 7, hh, 2); g.fill(); }
  g.strokeStyle = '#fff'; g.lineCap = 'round'; g.lineWidth = 4.5;
  for (let k = 0; k < 2; k++) { g.beginPath(); g.arc(648, 74, 9 + k * 9, -Math.PI * 0.77, -Math.PI * 0.23); g.stroke(); }
  g.beginPath(); g.arc(648, 72, 3.2, 0, Math.PI * 2); g.fill();
  g.strokeStyle = 'rgba(255,255,255,.55)'; g.lineWidth = 2.6; rrect(g, 678, 50, 50, 25, 8); g.stroke();
  rrect(g, 682.5, 54.5, 37, 16, 4.5); g.fill();
  g.fillStyle = 'rgba(255,255,255,.55)'; rrect(g, 731, 57, 4.5, 11, 2); g.fill();
  if (banner) {
    g.save(); g.shadowColor = 'rgba(0,0,0,.35)'; g.shadowBlur = 40; g.shadowOffsetY = 14;
    g.fillStyle = 'rgba(246,246,249,.96)'; rrect(g, 22, 128, 736, 180, 60); g.fill(); g.restore();
    g.fillStyle = '#000'; rrect(g, 56, 164, 108, 108, 26); g.fill();
    g.drawImage(logo, 64, 172, 92, 92);
    g.fillStyle = '#111'; g.font = '600 44px Inter, sans-serif'; g.fillText(banner[0], 196, 200);
    g.fillStyle = '#4A4A52'; g.font = '400 38px Inter, sans-serif'; g.fillText(banner[1], 196, 252);
  }
  const t = new THREE.CanvasTexture(c);
  t.colorSpace = THREE.SRGBColorSpace;
  t.anisotropy = renderer.capabilities.getMaxAnisotropy();
  return t;
}

async function start() {
  const host = document.createElement('div');
  host.className = 'phone3d';
  const renderer = new THREE.WebGLRenderer({ antialias: true, alpha: true, powerPreference: 'high-performance' });
  renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 1.75));
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  renderer.toneMapping = THREE.ACESFilmicToneMapping;
  renderer.toneMappingExposure = 1.05;
  host.appendChild(renderer.domElement);

  if (document.fonts && document.fonts.load) {
    await Promise.all(['600 40px Inter', '400 40px Inter'].map((f) => document.fonts.load(f).catch(() => null)));
  }
  const logo = await loadImg('img/logo.png');
  const bannerText = (cssPhone.querySelector('.notif b') || {}).textContent || 'Driver assigned';
  const texA = await screenTexture(renderer, 'img/reserve_finding_en.jpg', logo, null);
  const texB = await screenTexture(renderer, 'img/reserve_driver_en.jpg', logo,
    [bannerText.trim() || 'Driver assigned', 'Michael R. · Toyota Camry']);

  const scene = new THREE.Scene();
  const pmrem = new THREE.PMREMGenerator(renderer);
  scene.environment = pmrem.fromScene(new RoomEnvironment(), 0.04).texture;
  const key = new THREE.DirectionalLight(0xffffff, 1.6); key.position.set(-160, 240, 260); scene.add(key);
  const rim = new THREE.DirectionalLight(0xE8C547, 1.4); rim.position.set(260, -40, 60); scene.add(rim);

  const phone = new THREE.Group();
  const ti = new THREE.MeshPhysicalMaterial({ color: 0x5e5e65, metalness: 1, roughness: 0.26, envMapIntensity: 1.25 });
  const b = 1.5;
  const bodyGeo = new THREE.ExtrudeGeometry(rr(W - 2 * b, H - 2 * b, R - b),
    { depth: D - 2 * b, bevelEnabled: true, bevelThickness: b, bevelSize: b, bevelSegments: 8, curveSegments: 40 });
  bodyGeo.translate(0, 0, -(D - 2 * b) / 2);
  phone.add(new THREE.Mesh(bodyGeo, ti));
  const front = D / 2;
  const glass = new THREE.Mesh(flat(W - 1.7, H - 1.7, R - 0.85, 40),
    new THREE.MeshPhysicalMaterial({ color: 0x030304, roughness: 0.15, metalness: 0, clearcoat: 1, clearcoatRoughness: 0.05 }));
  glass.position.z = front + 0.05; phone.add(glass);
  const sw = W - 5.4, sh = H - 5.4, sr = R - 3;
  const matA = new THREE.MeshBasicMaterial({ map: texA, toneMapped: false });
  const matB = new THREE.MeshBasicMaterial({ map: texB, toneMapped: false, transparent: true, opacity: 0 });
  const scrA = new THREE.Mesh(flat(sw, sh, sr, 40), matA); scrA.position.z = front + 0.1; phone.add(scrA);
  const scrB = new THREE.Mesh(flat(sw, sh, sr, 40), matB); scrB.position.z = front + 0.11; phone.add(scrB);
  const island = new THREE.Mesh(flat(21, 6.2, 3.1), new THREE.MeshBasicMaterial({ color: 0x000000 }));
  island.position.set(0, sh / 2 - 1.9 - 3.1, front + 0.13); phone.add(island);
  const lens = new THREE.Mesh(new THREE.CircleGeometry(1.15, 24),
    new THREE.MeshPhysicalMaterial({ color: 0x121a2e, roughness: 0.1, metalness: 0.2, clearcoat: 1 }));
  lens.position.set(6.6, island.position.y, front + 0.15); phone.add(lens);
  const gloss = new THREE.Mesh(flat(W - 1.7, H - 1.7, R - 0.85, 40),
    new THREE.MeshPhysicalMaterial({ color: 0x000000, roughness: 0.04, metalness: 0, clearcoat: 1, clearcoatRoughness: 0.02,
      transparent: true, blending: THREE.AdditiveBlending, depthWrite: false }));
  gloss.position.z = front + 0.18; phone.add(gloss);
  const btn = (x, y, len) => {
    const m = new THREE.Mesh(new THREE.CapsuleGeometry(0.8, len, 6, 16), ti);
    m.position.set(x, y, 0); phone.add(m);
  };
  btn(-W / 2 - 0.15, 41, 6); btn(-W / 2 - 0.15, 26, 12); btn(-W / 2 - 0.15, 10, 12); btn(W / 2 + 0.15, 20, 19);
  scene.add(phone);

  const cam = new THREE.PerspectiveCamera(24, 1, 10, 3000);
  const tanHalf = Math.tan(THREE.MathUtils.degToRad(cam.fov / 2));
  /* El teléfono 3D ocupa el lugar y el alto del teléfono de CSS. */
  function layout() {
    /* El lienzo sobresale de su caja (el teléfono gira y no debe cortarse). */
    const bw = host.clientWidth, bh = host.clientHeight;
    if (!bw || !bh) return;
    const dx = -host.offsetLeft, dy = -host.offsetTop;
    renderer.setSize(bw, bh, false);
    cam.aspect = bw / bh;
    const devH = cssPhone.offsetHeight * 0.95;
    const dist = (H * bh) / (2 * tanHalf * devH);
    cam.position.set(0, 0, dist); cam.lookAt(0, 0, 0); cam.updateProjectionMatrix();
    const unit = (2 * dist * tanHalf) / bh;
    const cx = cssPhone.offsetLeft + dx + cssPhone.offsetWidth / 2 - bw / 2;
    const cy = cssPhone.offsetTop + dy + cssPhone.offsetHeight / 2 - bh / 2;
    phone.userData.base = new THREE.Vector3(cx * unit, -cy * unit, 0);
  }
  box.appendChild(host);
  box.classList.add('is3d');
  layout();
  window.addEventListener('resize', layout);

  let raf = 0, enterAt = performance.now();
  const visible = () => slide.classList.contains('on') || slide.classList.contains('out');
  function frame(now) {
    raf = 0;
    if (!visible()) return;
    const t = now / 1000;
    const e = Math.min(1, (now - enterAt) / 1500), ease = 1 - Math.pow(1 - e, 3);
    const base = phone.userData.base || new THREE.Vector3();
    phone.rotation.set(0.06 + 0.035 * Math.sin(t * 0.37), -0.42 - 0.95 * (1 - ease) + 0.13 * Math.sin(t * 0.45), 0.03);
    phone.position.set(base.x, base.y + 1.8 * Math.sin(t * 0.8), base.z);
    const target = cssPhone.classList.contains('assigned') ? 1 : 0;
    matB.opacity += (target - matB.opacity) * 0.1;
    renderer.render(scene, cam);
    raf = requestAnimationFrame(frame);
  }
  function wake() {
    if (slide.classList.contains('on') && !raf) {
      enterAt = performance.now();
      matB.opacity = cssPhone.classList.contains('assigned') ? 1 : 0;
      layout();
      raf = requestAnimationFrame(frame);
    }
  }
  new MutationObserver(wake).observe(slide, { attributes: true, attributeFilter: ['class'] });
  wake();
}
