"""Cruise ports, lines and terminals — the SAME data as the app's
lib/data/cruise_ports.dart (backend/tests/test_cruise_ports.py keeps the two
equal). Edit both together; never invent a terminal or a point.

Terminals and lines: the ports' official pages (read 2026-12-14). A point is
kept only when two Mapbox records agree within 150 m; a terminal without one
sends the ride to the port's main entrance.
"""

CRUISE_PORTS = {
    "portmiami": {
        "name": "PortMiami",
        "city": "Miami, FL",
        # The port's own address; Mapbox rooftop.
        "entrance": (25.778765, -80.177895),
        "entrance_source": "1015 N America Way, Miami, FL 33132",
        "box": {"south": 25.766, "north": 25.782, "west": -80.1835, "east": -80.148},
        "aliases": ["portmiami", "port miami", "port of miami", "dodge island"],
        "terminals": {
            "AA": None,                       # not on the map yet
            "A": (25.772318, -80.159037),     # "Cruise Terminal A", 2000 N Cruise Blvd
            "B": None,                        # one map entry only
            "C": (25.774349, -80.165577),     # "PortMiami Terminal C", 1751 N Cruise Blvd
            "D": (25.776378, -80.169884),     # "PortMiami Terminal D", 1435 N Cruise Blvd
            "E": (25.777832, -80.173694),     # "PortMiami Terminal E", 1265 N Cruise Blvd
            "F": (25.779073, -80.176325),     # "PortMiami Terminal F" + "Cruise Terminal F"
            "J": (25.774536, -80.177519),     # "Cruise Terminal J", 1120 Caribbean Way
            "V": (25.780144, -80.180214),     # "PortMiami Terminal V", 718 W Cruise Blvd
            # Terminal G (Royal Caribbean) opens in 2027: not listed yet.
        },
        "lines": [
            {"key": "royal_caribbean", "name": "Royal Caribbean", "terminals": ["A"]},
            {"key": "carnival", "name": "Carnival Cruise Line", "terminals": ["D", "E", "F"]},
            {"key": "norwegian", "name": "Norwegian Cruise Line", "terminals": ["B"]},
            {"key": "msc", "name": "MSC Cruises", "terminals": ["AA"]},
            {"key": "virgin", "name": "Virgin Voyages", "terminals": ["V"]},
        ],
        "other_terminals": ["C", "J"],
    },
    "port_everglades": {
        "name": "Port Everglades",
        "city": "Fort Lauderdale, FL",
        # 1850 Eller Dr, inside the Eller Drive entrance (two map entries agree).
        "entrance": (26.081643, -80.120611),
        "entrance_source": "1850 Eller Dr, Fort Lauderdale, FL 33316",
        "box": {"south": 26.076, "north": 26.099, "west": -80.126, "east": -80.108},
        "aliases": ["port everglades"],
        "terminals": {
            "2": (26.097334, -80.120836),     # 1801 SE 20th St
            "4": (26.096173, -80.122028),     # 1800 SE 20th St
            "18": (26.087149, -80.120922),    # 1901 SE 32nd St
            "19": (26.085410, -80.117920),    # 2019 Eller Dr
            "21": None,                       # one map entry only
            "25": (26.087074, -80.114893),    # 2025 Eller Dr
            "26": (26.084050, -80.115041),    # 2026 Eller Dr
            "29": (26.080062, -80.115832),    # 2200 SE 35th St
        },
        "lines": [
            {"key": "celebrity", "name": "Celebrity Cruises", "terminals": ["25"]},
            {"key": "disney", "name": "Disney Cruise Line", "terminals": ["4"]},
            {"key": "princess", "name": "Princess Cruises", "terminals": ["2"]},
        ],
        "other_terminals": ["18", "19", "21", "26", "29"],
    },
}
