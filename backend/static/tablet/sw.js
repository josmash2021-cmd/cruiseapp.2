// Pantalla de la tablet sin internet (dueño 2026-12-16): la página y sus
// imágenes quedan guardadas en la tablet. La página se pide primero a la red
// (así llega una versión nueva) y, si no contesta en 4 s, sale la guardada.
// Las imágenes salen de lo guardado. Cambiar VERSION obliga a bajar todo.
var VERSION = 'cruise-tablet-v14';
var FILES = [
  './', 'index.html', 'manifest.webmanifest',
  'img/logo.png', 'img/store_icon.png', 'img/brand_logo.png',
  'img/home_bg.webm', 'img/home_bg.jpg', 'img/app_youtube.png', 'img/app_spotify.png', 'img/app_netflix.png', 'img/app_disney.png', 'img/app_videolite.png', 'img/qr_app.svg', 'img/qr_driver.svg',
  'img/reserve_finding_en.jpg', 'img/reserve_driver_en.jpg', 'img/car_top.png', 'img/map_mia.jpg',
  'img/vip.jpg', 'img/driver.jpg',
  'fonts/cinzel.ttf', 'fonts/inter.woff2', 'fonts/playfair-600.ttf', 'fonts/playfair-700.ttf',
  'phone3d.js', 'vendor/three.module.min.js', 'vendor/RoomEnvironment.js',
  'img/badge_appstore_es.svg', 'img/badge_appstore_en.svg', 'img/badge_googleplay_es.png', 'img/badge_googleplay_en.png',
  'img/airlines/AA.png', 'img/airlines/DL.png', 'img/airlines/UA.png',
  'img/airlines/WN.png', 'img/airlines/B6.png', 'img/airlines/NK.png',
  'img/cruise/carnival.jpg', 'img/cruise/royal_caribbean.jpg', 'img/cruise/norwegian.jpg',
  'img/cruise/msc.jpg', 'img/cruise/celebrity.jpg', 'img/cruise/princess.jpg',
  'img/cruise/disney.jpg', 'img/cruise/virgin.jpg'
];

self.addEventListener('install', function (e) {
  e.waitUntil(caches.open(VERSION).then(function (c) {
    // Uno por uno: un archivo que falle no deja la tablet sin nada.
    return Promise.all(FILES.map(function (f) { return c.add(f).catch(function () {}); }));
  }).then(function () { return self.skipWaiting(); }));
});

self.addEventListener('activate', function (e) {
  e.waitUntil(caches.keys().then(function (keys) {
    return Promise.all(keys.filter(function (k) {
      return k.indexOf('cruise-tablet-') === 0 && k !== VERSION;
    }).map(function (k) { return caches.delete(k); }));
  }).then(function () { return self.clients.claim(); }));
});

function fromNetwork(req) {
  return new Promise(function (resolve, reject) {
    var t = setTimeout(reject, 4000);
    fetch(req, { cache: 'no-store' }).then(function (res) {
      clearTimeout(t);
      if (!res.ok) { reject(); return; }
      var copy = res.clone();
      caches.open(VERSION).then(function (c) { c.put(req, copy); });
      resolve(res);
    }, function () { clearTimeout(t); reject(); });
  });
}

self.addEventListener('fetch', function (e) {
  var req = e.request;
  if (req.method !== 'GET' || new URL(req.url).origin !== self.location.origin) return;
  if (req.mode === 'navigate') {
    e.respondWith(fromNetwork(req).catch(function () {
      return caches.match(req, { ignoreSearch: true }).then(function (r) {
        return r || caches.match('index.html');
      });
    }));
    return;
  }
  // The background video asks for byte ranges: answer them from the cached copy
  // (a full 200 to a range request made the player fail with a network error).
  if (req.headers.has('range')) {
    e.respondWith(caches.match(req.url).then(function (hit) { return hit ? ranged(req, hit) : fetch(req); }));
    return;
  }
  e.respondWith(caches.match(req).then(function (hit) {
    return hit || fetch(req).then(function (res) {
      if (res.ok) { var copy = res.clone(); caches.open(VERSION).then(function (c) { c.put(req, copy); }); }
      return res;
    });
  }));
});

function ranged(req, hit) {
  return hit.arrayBuffer().then(function (buf) {
    var size = buf.byteLength, m = /bytes=(\d*)-(\d*)/.exec(req.headers.get('range') || '');
    var start = 0, end = size - 1;
    if (m && m[1]) { start = +m[1]; if (m[2]) end = Math.min(+m[2], size - 1); }
    else if (m && m[2]) { start = Math.max(0, size - +m[2]); }
    if (start >= size || start > end) {
      return new Response(null, { status: 416, headers: { 'Content-Range': 'bytes */' + size } });
    }
    return new Response(buf.slice(start, end + 1), { status: 206, headers: {
      'Content-Type': hit.headers.get('Content-Type') || 'application/octet-stream',
      'Content-Range': 'bytes ' + start + '-' + end + '/' + size,
      'Content-Length': String(end - start + 1), 'Accept-Ranges': 'bytes' } });
  });
}
