"""The live trip page a rider shares opens in any browser (owner 2026-12-13:
"cuando comparten el viaje… ya no se ve cuando abren el link. Antes abría el
link en Google y podían ver el viaje en tiempo real").

GET /track/{token} was served under the API's `default-src 'none'`: the
browser ran none of its inline script, loaded no Mapbox and fetched nothing —
the friend saw a white page with "CRUISE IN RIDE". And the page that was live
carried a placeholder Mapbox token, so even unblocked the map stayed empty."""
from pathlib import Path

from main import _security_headers_for

_PAGE = (Path(__file__).resolve().parents[1] / "static" / "shared_trip.html").read_text(
    encoding="utf-8")


def _csp(path):
    return dict(_security_headers_for(path, "GET"))[b"content-security-policy"].decode()


def test_the_share_page_can_run_its_script_and_its_map():
    csp = _csp("/track/abc123")
    assert "default-src 'none'" not in csp
    assert "script-src 'self' 'unsafe-inline' https://api.mapbox.com" in csp
    assert "connect-src 'self' https://*.mapbox.com" in csp
    assert "worker-src 'self' blob:" in csp
    assert "img-src 'self' data: blob: https:" in csp
    # Only our own pages may frame it: the agencies' portal shows it inside
    # its phone (2026-12-22). Any other site still cannot.
    assert "frame-ancestors 'self'" in csp
    assert dict(_security_headers_for("/track/abc123", "GET"))[b"x-frame-options"] == b"SAMEORIGIN"


def test_the_partners_portal_can_load_its_map_and_frame_the_share_page():
    csp = _csp("/partners/")
    assert "script-src 'self' 'unsafe-inline' https://api.mapbox.com" in csp
    assert "frame-src 'self'" in csp
    assert "frame-ancestors 'none'" in csp
    assert dict(_security_headers_for("/partners/", "GET"))[b"x-frame-options"] == b"DENY"


def test_the_api_keeps_its_strict_headers():
    # /trips/shared/... is JSON for the page: no CSP block on API paths.
    assert b"content-security-policy" not in dict(_security_headers_for("/trips/shared/abc", "GET"))
    assert _csp("/something-else") == "default-src 'none'; frame-ancestors 'none'"


def test_the_page_uses_the_servers_map_token():
    assert "placeholder" not in _PAGE
    assert "mapboxgl.accessToken = trip.map_token" in _PAGE


def test_long_addresses_shrink_instead_of_widening_the_sheet():
    assert "grid-template-columns:minmax(0, 1fr)" in _PAGE
    assert "grid-template-columns:16px minmax(0, 1fr)" in _PAGE
