"""The trip page chunk is split by section into sibling files
(trip-page-<section>-Cruise2026.js, see docs/panel_map.md). Tests that read
its text read the entry plus every piece, in a fixed order."""
from pathlib import Path

ASSETS = Path(__file__).resolve().parents[1] / "dispatch_panel" / "assets"


def trip_page_files():
    return [ASSETS / "trip-page-Cruise2026.js", *sorted(ASSETS.glob("trip-page-*-Cruise2026.js"))]


def trip_page_text():
    return "".join(p.read_text(encoding="utf-8") for p in trip_page_files())
