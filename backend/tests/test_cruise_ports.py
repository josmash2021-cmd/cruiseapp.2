"""Cruise ports like the airports (owner 2026-12-14, drawings
https://claude.ai/artifact/BT1ZYQ9U9JZ5Bx5qE686jx and
https://claude.ai/artifact/Qe7fUpYhWSFffaWy7ttQtQ)."""
import re
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

from models.database import Trip
from services import airports, cruise_ports
from services.cruise_ports_data import CRUISE_PORTS
from tests.conftest import _make_auth_headers
from tests.test_dispatch_trip_booking import _dispatch_headers

BACKEND = Path(__file__).resolve().parents[1]
ROOT = BACKEND.parent
ASSETS = BACKEND / "dispatch_panel" / "assets"

MIAMI_BEACH = (25.7907, -80.1300)
PORTMIAMI_D = (25.776378, -80.169884)
PORT_EVERGLADES_25 = (26.087074, -80.114893)
FLL_DEPARTURES = (26.072941, -80.143389)


# ── The data: only the ports' official terminals, app and server equal ──

def _dart_ports():
    """The ports as lib/data/cruise_ports.dart writes them."""
    src = (ROOT / "lib" / "data" / "cruise_ports.dart").read_text(encoding="utf-8")
    out = {}
    for block in src.split("  CruisePort(\n")[1:]:
        pid = re.search(r"id: '([a-z_]+)'", block).group(1)
        name = re.search(r"name: '([^']+)',\n    city:", block).group(1)
        city = re.search(r"city: '([^']+)'", block).group(1)
        ent = (float(re.search(r"entranceLat: ([\d.\-]+)", block).group(1)),
               float(re.search(r"entranceLng: ([\d.\-]+)", block).group(1)))
        box = {k: float(re.search(rf"{k}: ([\d.\-]+)", block).group(1))
               for k in ("south", "north", "west", "east")}
        aliases = re.findall(r"'([^']+)'", re.search(r"aliases: \[([^\]]*)\]", block).group(1))
        terms = {}
        for m in re.finditer(r"CruiseTerminal\('([A-Z0-9]+)'(.*?)\)", block, re.S):
            lat = re.search(r"lat: ([\d.\-]+)", m.group(2))
            lng = re.search(r"lng: ([\d.\-]+)", m.group(2))
            terms[m.group(1)] = (float(lat.group(1)), float(lng.group(1))) if lat else None
        lines = [{"key": k, "name": n, "terminals": re.findall(r"'([^']+)'", t)}
                 for k, n, t in re.findall(
                     r"CruiseLine\(\s*key: '([a-z_]+)',\s*name: '([^']+)',\s*terminals: \[([^\]]*)\]\)",
                     block)]
        other = re.findall(r"'([^']+)'", re.search(r"otherTerminals: \[([^\]]*)\]", block).group(1))
        out[pid] = {"name": name, "city": city, "entrance": ent, "box": box, "aliases": aliases,
                    "terminals": terms, "lines": lines, "other_terminals": other}
    return out


def test_app_and_server_have_the_same_ports():
    dart = _dart_ports()
    assert set(dart) == set(CRUISE_PORTS) == {"portmiami", "port_everglades"}
    for pid, p in CRUISE_PORTS.items():
        d = dart[pid]
        for key in ("name", "city", "entrance", "box", "aliases", "terminals", "lines", "other_terminals"):
            assert d[key] == p[key], f"{pid}.{key}: app {d[key]!r} != server {p[key]!r}"


def test_only_the_official_terminals():
    pm, pe = CRUISE_PORTS["portmiami"], CRUISE_PORTS["port_everglades"]
    assert set(pm["terminals"]) == {"AA", "A", "B", "C", "D", "E", "F", "J", "V"}
    assert "G" not in pm["terminals"], "Terminal G opens in 2027"
    assert set(pe["terminals"]) == {"2", "4", "18", "19", "21", "25", "26", "29"}
    by_name = {l["name"]: l["terminals"] for p in CRUISE_PORTS.values() for l in p["lines"]}
    assert by_name == {
        "Royal Caribbean": ["A"], "Carnival Cruise Line": ["D", "E", "F"],
        "Norwegian Cruise Line": ["B"], "MSC Cruises": ["AA"], "Virgin Voyages": ["V"],
        "Celebrity Cruises": ["25"], "Disney Cruise Line": ["4"], "Princess Cruises": ["2"],
    }
    assert pm["other_terminals"] == ["C", "J"]
    assert pe["other_terminals"] == ["18", "19", "21", "26", "29"]


def test_every_terminal_is_reachable_and_inside_its_port():
    for pid, p in CRUISE_PORTS.items():
        named = {t for l in p["lines"] for t in l["terminals"]}
        assert named | set(p["other_terminals"]) == set(p["terminals"]), pid
        assert cruise_ports.port_at(*p["entrance"]) == pid
        for tid, point in p["terminals"].items():
            # A point, or the ride goes to the main entrance — never a guess.
            assert cruise_ports.drop_point(pid, tid) == (point or p["entrance"])
            if point:
                assert cruise_ports.port_at(*point) == pid, f"{pid} {tid}"


def test_every_line_has_its_logo_file():
    for p in CRUISE_PORTS.values():
        for line in p["lines"]:
            png = BACKEND / "static" / "cruise_lines" / f"{line['key']}.png"
            assert png.exists(), png
            assert png.read_bytes()[:8] == b"\x89PNG\r\n\x1a\n"
            assert cruise_ports.line_logo(line["name"]) == f"/static/cruise_lines/{line['key']}.png"


def test_port_at_is_the_port_land_only():
    assert cruise_ports.port_at(*PORTMIAMI_D) == "portmiami"
    assert cruise_ports.port_at(*PORT_EVERGLADES_25) == "port_everglades"
    assert cruise_ports.port_at(*MIAMI_BEACH) is None
    assert cruise_ports.port_at(*FLL_DEPARTURES) is None
    assert cruise_ports.port_at(25.7785, -80.1865) is None   # Bayside, across the water
    assert cruise_ports.port_at("x", None) is None


# ── Labels: the airport format ───────────────────────────────────────────

def test_labels_round_trip_and_waybill():
    assert cruise_ports.label("portmiami", "Carnival Cruise Line", "E") == \
        "PortMiami · Terminal E — Carnival Cruise Line"
    assert cruise_ports.label("portmiami", "Carnival Cruise Line") == "PortMiami — Carnival Cruise Line"
    assert cruise_ports.label("port_everglades", None, "18") == "Port Everglades · Terminal 18"
    assert cruise_ports.parse_label("PortMiami · Terminal E — Carnival Cruise Line") == {
        "port": "portmiami", "terminal": "E", "line": "Carnival Cruise Line"}
    assert cruise_ports.parse_label("Port Everglades") == {
        "port": "port_everglades", "terminal": None, "line": None}
    assert cruise_ports.parse_label("PortMiami · Terminal G — Royal Caribbean") is None
    assert cruise_ports.parse_label("FLL · Terminal 1 — United Airlines") is None
    assert cruise_ports.parse_label("1435 N Cruise Blvd, Miami, FL") is None
    assert cruise_ports.waybill_text("PortMiami · Terminal E — Carnival Cruise Line") == \
        "PortMiami Terminal E (Carnival Cruise Line), Miami, FL"
    assert cruise_ports.waybill_text("Port Everglades · Terminal 18") == \
        "Port Everglades Terminal 18, Fort Lauderdale, FL"
    assert cruise_ports.waybill_text("1601 Collins Ave, Miami Beach") == "1601 Collins Ave, Miami Beach"


def test_waybill_reads_the_port_like_an_officer():
    src = (BACKEND / "services" / "driver_waybill.py").read_text(encoding="utf-8")
    assert src.count('"to": cruise_ports.waybill_text(trip.dropoff_address),') >= 1
    assert src.count('"from": cruise_ports.waybill_text(trip.pickup_address),') >= 1
    assert '"to": (trip.dropoff_address or "").strip(),' not in src


# ── Applying a pick: words only ──────────────────────────────────────────

def _apply(**kw):
    base = {"end": "dropoff", "lat": PORTMIAMI_D[0], "lng": PORTMIAMI_D[1], "airport_trip": False}
    base.update(kw)
    return cruise_ports.apply_choice({"fare": 41.0, "is_airport": False}, **base)


def test_apply_changes_only_words():
    out = _apply(line="Carnival Cruise Line", terminal="E")
    assert out == {"fare": 41.0, "is_airport": False,
                   "dropoff_address": "PortMiami · Terminal E — Carnival Cruise Line",
                   "terminal": "Terminal E", "pickup_zone": "Carnival Cruise Line"}
    assert "airport_code" not in out and "dropoff_lat" not in out
    # A one-terminal line fills its terminal; "No lo sé" leaves it out.
    assert _apply(line="royal_caribbean", terminal=None)["dropoff_address"] == \
        "PortMiami · Terminal A — Royal Caribbean"
    assert _apply(line="Carnival Cruise Line", terminal=None)["dropoff_address"] == \
        "PortMiami — Carnival Cruise Line"
    assert _apply(line=None, terminal="J")["dropoff_address"] == "PortMiami · Terminal J"
    # An airport → port ride keeps its airline / door columns.
    kept = _apply(line="MSC Cruises", terminal="AA", airport_trip=True)
    assert "terminal" not in kept and "pickup_zone" not in kept


@pytest.mark.parametrize("kw", [
    {"line": "Celebrity Cruises", "terminal": None},       # sails from Port Everglades
    {"line": "Carnival Cruise Line", "terminal": "A"},     # not a Carnival terminal
    {"line": None, "terminal": "G"},                       # not listed
    {"line": None, "terminal": "D"},                       # a named line's terminal
    {"line": None, "terminal": None, "lat": MIAMI_BEACH[0], "lng": MIAMI_BEACH[1]},
])
def test_apply_refuses_what_the_port_does_not_have(kw):
    with pytest.raises(ValueError):
        _apply(**kw)


def test_new_trip_form_token_rides_the_airline_slot():
    out = airports.apply_airline(
        {"fare": 30.0}, end="dropoff", airline="cruise:carnival:F",
        pickup_lat=MIAMI_BEACH[0], pickup_lng=MIAMI_BEACH[1],
        dropoff_lat=PORTMIAMI_D[0], dropoff_lng=PORTMIAMI_D[1])
    assert out["dropoff_address"] == "PortMiami · Terminal F — Carnival Cruise Line"
    assert "airport_code" not in out and out["fare"] == 30.0
    assert cruise_ports.parse_choice("cruise::") == (None, None)
    assert cruise_ports.parse_choice("United Airlines") is None


# ── The panel ────────────────────────────────────────────────────────────

def _trip(rider_id, status="scheduled"):
    now = datetime.now(timezone.utc)
    return Trip(rider_id=rider_id, status=status,
                pickup_address="1601 Collins Ave, Miami Beach, FL 33139",
                dropoff_address="PortMiami, Miami, FL 33132, USA",
                pickup_lat=MIAMI_BEACH[0], pickup_lng=MIAMI_BEACH[1],
                dropoff_lat=25.774167, dropoff_lng=-80.171111,
                fare=38.0, vehicle_type="premium", created_at=now - timedelta(days=1),
                scheduled_at=now + timedelta(days=1))


@pytest.mark.asyncio
async def test_near_lists_lines_with_logos(client):
    r = await client.get(f"/admin/cruise-ports/near?lat={PORTMIAMI_D[0]}&lng={PORTMIAMI_D[1]}",
                         headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    p = r.json()["port"]
    assert p["name"] == "PortMiami"
    carnival = next(x for x in p["lines"] if x["name"] == "Carnival Cruise Line")
    assert carnival["logo"] == "/static/cruise_lines/carnival.png"
    assert [t["id"] for t in carnival["terminals"]] == ["D", "E", "F"]
    assert [t["id"] for t in p["other_terminals"]] == ["C", "J"]
    msc = next(x for x in p["lines"] if x["name"] == "MSC Cruises")
    assert msc["terminals"] == [{"id": "AA", "name": "Terminal AA", "curb": False}]
    r = await client.get(f"/admin/cruise-ports/near?lat={MIAMI_BEACH[0]}&lng={MIAMI_BEACH[1]}",
                         headers=_dispatch_headers())
    assert r.json() == {"port": None}


@pytest.mark.asyncio
async def test_set_the_cruise_line_on_a_trip(client, db, test_rider):
    rider, _ = test_rider
    t = _trip(rider.id)
    db.add(t)
    await db.commit()
    url = f"/admin/trips/{t.id}/cruise-port"
    body = {"end": "dropoff", "line": "Carnival Cruise Line", "terminal": "E"}
    assert (await client.post(url, json=body, headers=_make_auth_headers())).status_code in (401, 403)
    r = await client.post(url, json=body, headers=_dispatch_headers())
    assert r.status_code == 200, r.text
    out = r.json()
    assert out["dropoff_address"] == "PortMiami · Terminal E — Carnival Cruise Line"
    assert out["cruise"]["dropoff"]["logo"] == "/static/cruise_lines/carnival.png"
    assert out["cruise"]["pickup"] is None and out["airport"] is None
    await db.refresh(t)
    # Nothing that costs money, flags an airport or moves the car changed.
    assert t.fare == 38.0 and not t.is_airport and not t.airport_code
    assert (t.dropoff_lat, t.dropoff_lng) == (25.774167, -80.171111)
    assert (t.terminal, t.pickup_zone) == ("Terminal E", "Carnival Cruise Line")
    got = (await client.get(url, headers=_dispatch_headers())).json()
    assert got["dropoff"]["line"] == "Carnival Cruise Line" and got["dropoff"]["terminal"] == "E"
    assert got["locked"] is False
    # The pickup is not at a port; a terminal the line does not use is refused.
    assert (await client.post(url, json={"end": "pickup", "line": None},
                              headers=_dispatch_headers())).status_code == 400
    assert (await client.post(url, json={"end": "dropoff", "line": "Carnival Cruise Line", "terminal": "A"},
                              headers=_dispatch_headers())).status_code == 400


@pytest.mark.asyncio
async def test_finished_trips_keep_their_words(client, db, test_rider):
    rider, _ = test_rider
    t = _trip(rider.id, status="completed")
    db.add(t)
    await db.commit()
    r = await client.post(f"/admin/trips/{t.id}/cruise-port", json={"end": "dropoff", "line": "MSC Cruises"},
                          headers=_dispatch_headers())
    assert r.status_code == 409


def test_panel_chunks_pick_the_cruise_line(tmp_path):
    picker = (ASSETS / "airline-picker-Cruise2026.js").read_text(encoding="utf-8")
    assert "/admin/cruise-ports/near" in picker
    assert "export{AirlinePicker};" in picker and "export{CruisePortEdit};" in picker
    assert "/admin/trips/${tripId}/cruise-port" in picker
    assert '`cruise:${' in picker, "the new-trip form sends the pick in its airline slot"
    from tests.panel_chunks import trip_page_files, trip_page_text
    page = trip_page_text()
    assert page.count("guard-pin panel_cruise_port_edit") == 1
    assert 'import{CruisePortEdit}from"./airline-picker-Cruise2026.js";' in page
    assert "el(CruisePortEdit,{tripId," in page
    import shutil
    import subprocess
    if shutil.which("node") is None:
        pytest.skip("node not installed")
    from tests.panel_chunks import trip_page_files, trip_page_text
    for name in (*[p.name for p in trip_page_files()], "airline-picker-Cruise2026.js"):
        copy = tmp_path / (name + ".mjs")
        copy.write_text((ASSETS / name).read_text(encoding="utf-8"), encoding="utf-8")
        r = subprocess.run(["node", "--check", str(copy)], capture_output=True, text=True)
        assert r.returncode == 0, r.stderr
