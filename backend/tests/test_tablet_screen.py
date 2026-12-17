"""The ad screen on the tablet behind the front seat (owner 2026-12-16: "una
tablet de publicidad marca Lenovo… que muestre la página de reserva de Cruise
y cómo se ve en el teléfono, publicidad de descarga y de no pierdas la
promoción de $10 en tu primer viaje").

/tablet/ is the kiosk's start URL: it has to answer the page (inside the
service worker's scope, so the screen boots with no internet), run its own
inline script under a CSP of its own, and every file the worker keeps for
offline has to exist — one missing file used to be enough for cache.addAll
to keep nothing."""
import re
from pathlib import Path

import pytest

from main import _security_headers_for

_DIR = Path(__file__).resolve().parents[1] / "static" / "tablet"
_PAGE = (_DIR / "index.html").read_text(encoding="utf-8")
_SW = (_DIR / "sw.js").read_text(encoding="utf-8")


def _csp(path):
    return dict(_security_headers_for(path, "GET"))[b"content-security-policy"].decode()


@pytest.mark.asyncio
async def test_the_kiosk_url_answers_the_page(client):
    r = await client.get("/tablet/")
    assert r.status_code == 200
    assert "s-promo" in r.text
    bare = await client.get("/tablet", follow_redirects=False)
    assert bare.status_code in (301, 302, 307, 308)
    assert bare.headers["location"].endswith("/tablet/")
    sw = await client.get("/tablet/sw.js")
    assert sw.status_code == 200
    assert "javascript" in sw.headers["content-type"]


def test_its_csp_runs_the_page_and_its_worker():
    csp = _csp("/tablet/")
    assert "script-src 'self' 'unsafe-inline'" in csp
    assert "style-src 'self' 'unsafe-inline'" in csp
    assert "worker-src 'self'" in csp
    assert "frame-ancestors 'none'" in csp
    # The rest of the API keeps its strict default.
    assert _csp("/something-else") == "default-src 'none'; frame-ancestors 'none'"


def test_every_file_kept_for_offline_exists():
    files = re.search(r"var FILES = \[(.*?)\];", _SW, re.S).group(1)
    static = Path(__file__).resolve().parents[1] / "static"
    for f in re.findall(r"'([^']+)'", files):
        if f == "./":
            continue
        p = static / f[len("/static/"):] if f.startswith("/static/") else _DIR / f
        assert p.exists(), f


def test_every_image_the_page_shows_exists():
    static = Path(__file__).resolve().parents[1] / "static"
    for src in re.findall(r'src(?:-es|-en)?="([^"]+)"', _PAGE):
        p = static / src[len("/static/"):] if src.startswith("/static/") else _DIR / src
        assert p.exists(), src


def test_both_languages_for_every_line():
    # A line with only one language would go blank in the other loop.
    from html.parser import HTMLParser

    tags = []

    class _P(HTMLParser):
        def handle_starttag(self, tag, attrs):
            a = dict(attrs)
            if "data-es" in a or "data-en" in a:
                tags.append(a)

    _P().feed(_PAGE)
    assert len(tags) > 20
    for a in tags:
        assert a.get("data-en"), a
        assert a.get("data-es"), a


def test_the_promo_says_only_what_the_server_does():
    # Rule #69: $10 off the first ride, new riders, one use, applied by
    # itself. Instant rides are paused for riders (rule #99): nothing on the
    # screen may promise a ride "now".
    assert "$10 off" in _PAGE and "YOUR FIRST RIDE" in _PAGE
    assert "Applied automatically · new accounts · one use" in _PAGE
    assert "Ahora o con reserva" not in _PAGE


def test_everything_is_in_english():
    # Owner 2026-12-16: "todo debe ser en inglés" — the loop, the store
    # badges and the phone itself (the app's real reservation page rendered
    # in English, not the Spanish capture).
    assert "(q.get('lang') || 'en')" in _PAGE
    assert '<html lang="en">' in _PAGE
    assert 'src="img/reserve_finding_en.jpg"' in _PAGE and 'src="img/reserve_driver_en.jpg"' in _PAGE
    assert "reserva_buscando" not in _PAGE and "reserva_conductor" not in _PAGE
    assert 'src="img/badge_appstore_en.svg"' in _PAGE


def test_logos_are_hd():
    # Owner 2026-12-16: some cruise logos were not HD (192 px stretched).
    from PIL import Image
    # 320 px: sharp at the size they show on the tablet, light for the GPU
    # (512 px tiles cost frames on the Lenovo, owner 2026-12-16 "fluido").
    for f in (_DIR / "img" / "cruise").iterdir():
        assert min(Image.open(f).size) >= 320, f.name
    for f in (_DIR / "img" / "airlines").iterdir():
        assert min(Image.open(f).size) >= 320, f.name


def test_store_badges_are_the_official_ones_in_each_language():
    # Owner 2026-12-16: "logos de google play y app store original".
    for f in ("badge_appstore_es.svg", "badge_appstore_en.svg"):
        svg = (_DIR / "img" / f).read_text(encoding="utf-8")
        assert "Download_on_the_App_Store_Badge" in svg
        assert "<script" not in svg.lower()
    assert 'data-src-es="img/badge_appstore_es.svg"' in _PAGE
    assert 'data-src-en="img/badge_googleplay_en.png"' in _PAGE


def test_the_driver_qr_is_its_own_link():
    # Scans from the "Maneja con Cruise" ad are told apart in the log.
    assert 'src="img/qr_driver.svg"' in _PAGE
    assert (_DIR / "img" / "qr_driver.svg").read_text() != (_DIR / "img" / "qr_app.svg").read_text()


def test_the_driver_ad_names_the_button_the_app_shows():
    # The welcome screen's buttons are S.rider / S.driver: "Conductor" / "Driver".
    l10n = (Path(__file__).resolve().parents[2] / "lib" / "l10n" / "app_localizations.dart").read_text(encoding="utf-8")
    assert "String get driver => _es ? 'Conductor' : 'Driver';" in l10n
    assert "«Conductor»" in _PAGE and "“Driver”" in _PAGE


def test_the_brand_fonts_ship_with_the_page():
    # Owner 2026-12-16: "las letras de cruise no es la tipografía que
    # utilizamos". The app: Poppins titles + Inter body (app_theme.dart);
    # the wordmark: Cinzel Black like the splash. Kept here, never a font
    # CDN: the tablet runs offline.
    assert "fonts.googleapis" not in _PAGE and "fonts.gstatic" not in _PAGE
    for url in re.findall(r"url\((fonts/[^)]+)\)", _PAGE):
        assert (_DIR / url).exists(), url
    # Owner 2026-12-16: titles "más profesional, no genérica" → Playfair
    # Display (the app's welcome-screen serif), Inter for the rest.
    for fam in ('font-family:Cinzel', 'font-family:"Playfair Display"', "font-family:Inter"):
        assert fam in _PAGE, fam
    assert "Poppins" not in _PAGE
    assert 'h1{margin:0;font:600 5.6rem/1.1 "Playfair Display"' in _PAGE


def test_the_airport_ad_is_the_real_map():
    # Owner 2026-12-16: "que sea el mapa real" — a Mapbox render in the app's
    # navy/gold theme with the real Directions route to MIA, its attribution
    # baked in; the brand logo sits next to the wordmark; titles leave room
    # for descenders ("Going" over "cruise").
    assert 'src="img/map_mia.jpg"' in _PAGE and (_DIR / "img" / "map_mia.jpg").exists()
    assert 'class="carfx"' in _PAGE and "Miami Beach → I-195 → MIA" in _PAGE
    # The driver shown is not "Jhon" (owner 2026-12-16).
    assert "Jhon" not in _PAGE and "Michael R." in _PAGE
    # Owner: "cruise in ride y el logo de la app" — the app icon + the full name.
    # The header is the website's own logo lockup (cruiseinride.com).
    assert '<div class="brand"><img src="img/brand_logo.png" alt="Cruise in Ride"></div>' in _PAGE


def test_the_booking_ad_is_the_modern_one():
    # Owner 2026-12-16: "necesito que se vea más moderna esta página" — the
    # facts float as glass cards off the phone; the driver card shows up
    # with the "Driver assigned" banner; no giant watermark behind.
    for card in ('class="fcard f1"', 'class="fcard f2"', 'class="fcard f3"'):
        assert card in _PAGE
    assert ".device.assigned ~ .f2" in _PAGE
    assert 'id="mark"' not in _PAGE


def test_the_download_ad_is_the_store_listing():
    # Owner 2026-12-16: the app's name ("Cruise in Ride", as both stores list
    # it, seller "Cruise in Ride, inc") and its store icon must show.
    assert "<b>Cruise in Ride</b>" in _PAGE and "Cruise in Ride, inc" in _PAGE
    assert 'class="sicon" src="img/store_icon.png"' in _PAGE


def test_it_moves_on_the_gpu():
    # Owner 2026-12-16: "necesito que se vea fluido" on a mid-range tablet.
    # Nothing animates layout or full-screen repaints: the progress bar
    # scales, the background crossfades pre-painted layers, no blur/backdrop
    # filters, and the map photo is outside the animated SVG.
    assert "@keyframes fill{to{transform:none}}" in _PAGE
    assert "@property" not in _PAGE and "backdrop-filter" not in _PAGE
    assert "blur(6px)" not in _PAGE and 'class="grain"' not in _PAGE
    assert '<img class="mapimg" src="img/map_mia.jpg"' in _PAGE and '<image href="img/map_mia.jpg"' not in _PAGE
    # The car and the plane move as their own layers (offset-path), never SMIL
    # inside the map SVG; hidden ads pause their endless animations.
    assert 'class="carfx"' in _PAGE and 'class="jetfx"' in _PAGE and "animateMotion" not in _PAGE
    assert ".slide:not(.on):not(.out) *{animation-play-state:paused!important}" in _PAGE


def test_the_phone_is_real_3d_and_titles_are_upright():
    # Owner 2026-12-17: "un teléfono real 3D, no así flat, y animado" and
    # "no quiero palabras inclinadas". three.js ships with the page (offline),
    # the module only replaces the CSS phone when WebGL works.
    assert '<script type="module" src="phone3d.js"></script>' in _PAGE
    for f in ("phone3d.js", "vendor/three.module.min.js", "vendor/RoomEnvironment.js"):
        assert (_DIR / f).exists(), f
    js = (_DIR / "phone3d.js").read_text(encoding="utf-8")
    assert "from './vendor/three.module.min.js'" in js and "box.classList.add('is3d')" in js
    assert "from './three.module.min.js'" in (_DIR / "vendor" / "RoomEnvironment.js").read_text(encoding="utf-8")
    assert "italic" not in _PAGE


def test_each_ad_lasts_seven_seconds():
    # Owner 2026-12-17: "que cada página dure 7 segundos" — the airport one too.
    assert "|| 7)" in _PAGE and 'data-secs="' not in _PAGE


def test_the_kiosk_home_opens_youtube_and_spotify():
    # Owner 2026-12-17: a modern home with a background that fits the brand,
    # and YouTube or Spotify open from it. The video plays only on the home.
    assert '<video id="hvid" src="img/home_bg.mp4" poster="img/home_bg.jpg"' in _PAGE
    assert 'id="tYoutube"' in _PAGE and 'id="tSpotify"' in _PAGE
    assert "openApp('youtube')" in _PAGE and "openApp('spotify')" in _PAGE
    # Owner 2026-12-17: "agrega Disney, Netflix".
    for app in ("netflix", "disney", "videolite"):
        assert f"openApp('{app}')" in _PAGE
    # H.264 (the tablet decodes it in hardware; VP9 went in software and lagged).
    assert not (_DIR / "img" / "home_bg.webm").exists()
    for f in ("home_bg.mp4", "home_bg.jpg", "app_youtube.png", "app_spotify.png", "app_netflix.png", "app_disney.png", "app_videolite.png"):
        assert (_DIR / "img" / f).exists(), f
        assert f"'img/{f}'" in _SW, f
    kiosk = Path(__file__).resolve().parents[2] / "tool" / "tablet_kiosk"
    java = (kiosk / "src" / "com" / "cruiseinride" / "kiosk" / "MainActivity.java").read_text(encoding="utf-8")
    manifest = (kiosk / "AndroidManifest.xml").read_text(encoding="utf-8")
    assert "public boolean openApp(String which)" in java and "SPOTIFY" in java
    for pkg in ("com.spotify.music", "com.netflix.mediaclient", "com.disney.disneyplus", "com.videolite"):
        assert f'android:name="{pkg}"' in manifest, pkg
    assert "NETFLIX, DISNEY, VIDEOLITE}" in java


def test_one_tap_next_ad_two_taps_home():
    # Owner 2026-12-17: "si le dan dos toques llevará al homescreen, pero si le
    # dan uno podrán pasar las páginas de la publicidad".
    assert "if (now - lastTap < 320) { clearTimeout(tapT);" in _PAGE and "goHome(); return; }" in _PAGE
    assert "show(idx + 1);" in _PAGE and 'id="tapHint">Tap twice for home<' in _PAGE


def test_the_promo_card_on_the_home_is_black_and_gold():
    # Owner 2026-12-17: "moderniza el botón de $10 off your first ride".
    assert '<span class="tp-tag">Welcome offer</span>' in _PAGE and 'class="tp-off">OFF<' in _PAGE
    assert "<b>Your first ride</b><span>Applied automatically</span>" in _PAGE


def test_the_home_video_plays_from_the_offline_copy_and_home_leaves_an_app():
    # Owner 2026-12-17: "el video del homescreen no se ve" — the player asks for
    # byte ranges and a full 200 from the cache failed with MEDIA_ERR_NETWORK.
    assert "if (req.headers.has('range'))" in _SW and "status: 206" in _SW and "'Content-Range': 'bytes ' + start" in _SW
    # No system bar ("quita la barra de abajo"): gesture navigation + no lock-task
    # features; the back swipe walks out of an app back to Cruise.
    java = (Path(__file__).resolve().parents[2] / "tool" / "tablet_kiosk" / "src" / "com" / "cruiseinride"
            / "kiosk" / "MainActivity.java").read_text(encoding="utf-8")
    assert "setLockTaskFeatures(admin, DevicePolicyManager.LOCK_TASK_FEATURE_NONE)" in java


def test_the_home_video_fades_in_from_the_left():
    # Owner 2026-12-17: "la parte izquierda del video debe estar difuminada, no así"
    # — the clip starts at 14 % of the screen, so the shade is solid past that
    # edge and then fades into the video.
    assert ".hbg video{position:absolute;top:0;left:14%;" in _PAGE
    assert "linear-gradient(90deg,#050508 0%,#050508 15%,rgba(5,5,8,.86) 26%" in _PAGE
