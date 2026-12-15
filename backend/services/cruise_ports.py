"""Cruise ports like the airports (owner 2026-12-14, drawings
https://claude.ai/artifact/BT1ZYQ9U9JZ5Bx5qE686jx and
https://claude.ai/artifact/Qe7fUpYhWSFffaWy7ttQtQ).

A trip to (or from) PortMiami or Port Everglades carries the cruise line and
terminal the way an airport trip carries its airline (CLAUDE.md #85): one
address string the apps already show, "PortMiami · Terminal E — Carnival
Cruise Line", plus `terminal` and the line in `pickup_zone` when the trip
has no airport data of its own.

It never touches `is_airport`, `airport_code`, the coordinates or the price:
`airport_code` marks a trip as an airport one for pricing (web surcharge),
the Terms' airport flow and the driver app's airport pill. A port is not an
airport. From the panel only words change; the rider app picks the terminal
before the quote, so its drop-off point is simply the destination.
"""
from __future__ import annotations

import os
import re
from typing import Optional

from services.cruise_ports_data import CRUISE_PORTS

_STATIC_LINES = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                             "static", "cruise_lines")

_LABEL = re.compile(r"^(PortMiami|Port Everglades)(?: · Terminal ([A-Z0-9]{1,3}))?(?: — (.+))?$")

# The new-trip form sends the pick in its `airline` field (the form's one
# airport/port slot): "cruise:<line key>:<terminal>", either part empty.
CHOICE_PREFIX = "cruise:"


def port_at(lat, lng) -> Optional[str]:
    """The port whose land holds this point, or None."""
    try:
        la, ln = float(lat), float(lng)
    except (TypeError, ValueError):
        return None
    for pid, p in CRUISE_PORTS.items():
        b = p["box"]
        if b["south"] <= la <= b["north"] and b["west"] <= ln <= b["east"]:
            return pid
    return None


def _port_by_name(name: str) -> Optional[str]:
    for pid, p in CRUISE_PORTS.items():
        if p["name"] == name:
            return pid
    return None


def _line(pid: str, name: Optional[str]) -> Optional[dict]:
    for line in CRUISE_PORTS[pid]["lines"]:
        if line["name"] == name:
            return line
    return None


def _line_by_key(pid: str, key: Optional[str]) -> Optional[dict]:
    for line in CRUISE_PORTS[pid]["lines"]:
        if line["key"] == key:
            return line
    return None


def line_logo(name: Optional[str]) -> Optional[str]:
    """/static/cruise_lines/{key}.png for a known line with its file."""
    for p in CRUISE_PORTS.values():
        for line in p["lines"]:
            if line["name"] == name and os.path.exists(os.path.join(_STATIC_LINES, f"{line['key']}.png")):
                return f"/static/cruise_lines/{line['key']}.png"
    return None


def drop_point(pid: str, terminal: Optional[str]) -> tuple[float, float]:
    """The terminal's curb, or the main entrance when it has no point."""
    p = CRUISE_PORTS[pid]
    point = p["terminals"].get(terminal) if terminal else None
    return point if point else p["entrance"]


def _terminal(pid: str, tid: str) -> dict:
    return {"id": tid, "name": f"Terminal {tid}",
            "curb": CRUISE_PORTS[pid]["terminals"].get(tid) is not None}


def describe(pid: Optional[str]) -> Optional[dict]:
    p = CRUISE_PORTS.get(pid or "")
    if p is None:
        return None
    return {
        "id": pid,
        "name": p["name"],
        "city": p["city"],
        "lines": [{
            "key": line["key"],
            "name": line["name"],
            "logo": line_logo(line["name"]),
            "terminals": [_terminal(pid, t) for t in line["terminals"]],
        } for line in p["lines"]],
        "other_terminals": [_terminal(pid, t) for t in p["other_terminals"]],
    }


def label(pid: str, line: Optional[str] = None, terminal: Optional[str] = None) -> str:
    """'PortMiami · Terminal E — Carnival Cruise Line' (the app's format)."""
    p = CRUISE_PORTS[pid]
    out = p["name"]
    if terminal and terminal in p["terminals"]:
        out += f" · Terminal {terminal}"
    if line:
        out += f" — {line}"
    return out


def parse_label(address: Optional[str]) -> Optional[dict]:
    """{'port','terminal','line'} for an address written as label() writes it."""
    m = _LABEL.match((address or "").strip())
    if not m:
        return None
    pid = _port_by_name(m.group(1))
    if pid is None:
        return None
    tid = m.group(2)
    if tid is not None and tid not in CRUISE_PORTS[pid]["terminals"]:
        return None
    line = (m.group(3) or "").strip() or None
    return {"port": pid, "terminal": tid, "line": line}


def waybill_text(address: Optional[str]) -> str:
    """The Waybill's From/To: 'PortMiami Terminal E (Carnival Cruise Line),
    Miami, FL' for a port end; any other address as it is."""
    text = (address or "").strip()
    parsed = parse_label(text)
    if parsed is None:
        return text
    p = CRUISE_PORTS[parsed["port"]]
    head = p["name"] + (f" Terminal {parsed['terminal']}" if parsed["terminal"] else "")
    if parsed["line"]:
        head += f" ({parsed['line']})"
    return f"{head}, {p['city']}"


def parse_choice(token: Optional[str]) -> Optional[tuple[Optional[str], Optional[str]]]:
    """'cruise:carnival:E' → ('carnival', 'E'); None when it is not a port pick."""
    t = (token or "").strip()
    if not t.startswith(CHOICE_PREFIX):
        return None
    parts = t[len(CHOICE_PREFIX):].split(":")
    key = (parts[0] if parts else "").strip() or None
    tid = (parts[1] if len(parts) > 1 else "").strip() or None
    return key, tid


def resolve(pid: str, *, line: Optional[str], terminal: Optional[str]) -> tuple[Optional[str], Optional[str]]:
    """Validate a pick at port `pid`; returns (line name, terminal id).
    Raises ValueError for a line or terminal the port does not have."""
    p = CRUISE_PORTS[pid]
    line = (line or "").strip() or None
    terminal = (terminal or "").strip().upper() or None
    picked = None
    if line is not None:
        picked = _line(pid, line) or _line_by_key(pid, line)
        if picked is None:
            raise ValueError(f"{line} does not sail from {p['name']}")
    if terminal is not None and terminal not in p["terminals"]:
        raise ValueError(f"{p['name']} has no Terminal {terminal}")
    if picked is not None:
        if terminal is not None and terminal not in picked["terminals"]:
            raise ValueError(f"{picked['name']} does not sail from Terminal {terminal}")
        if terminal is None and len(picked["terminals"]) == 1:
            terminal = picked["terminals"][0]
        return picked["name"], terminal
    if terminal is not None and terminal not in p["other_terminals"]:
        # A named line's terminal is picked through its line.
        raise ValueError(f"Terminal {terminal} belongs to a named line: pick the line")
    return None, terminal


def apply_choice(fields: dict, *, end: str, line: Optional[str], terminal: Optional[str],
                 lat, lng, airport_trip: bool) -> dict:
    """The trip columns for a cruise line / terminal picked at one end.
    Only words: never `is_airport`, `airport_code`, the point or the price.
    `terminal`/`pickup_zone` are written only when the trip has no airport
    data of its own (an airport → port ride keeps its airline/door)."""
    if end not in ("pickup", "dropoff"):
        raise ValueError("end must be pickup or dropoff")
    pid = port_at(lat, lng)
    if pid is None:
        raise ValueError("That end of the trip is not at a cruise port")
    line_name, tid = resolve(pid, line=line, terminal=terminal)
    out = dict(fields)
    out[f"{end}_address"] = label(pid, line_name, tid)
    if not airport_trip:
        out["terminal"] = f"Terminal {tid}" if tid else None
        out["pickup_zone"] = line_name
    return out


def end_block(trip, end: str) -> Optional[dict]:
    """What the panel shows for one end of a trip that is at a port."""
    pid = port_at(getattr(trip, f"{end}_lat", None), getattr(trip, f"{end}_lng", None))
    parsed = parse_label(getattr(trip, f"{end}_address", None))
    if parsed is not None:
        pid = parsed["port"]
    if pid is None:
        return None
    line = parsed["line"] if parsed else None
    tid = parsed["terminal"] if parsed else None
    return {
        "end": end,
        "port": describe(pid),
        "line": line,
        "line_key": (_line(pid, line) or {}).get("key") if line else None,
        "logo": line_logo(line) if line else None,
        "terminal": tid,
        "curb": bool(tid and CRUISE_PORTS[pid]["terminals"].get(tid)),
        "label": parsed is not None,
    }
