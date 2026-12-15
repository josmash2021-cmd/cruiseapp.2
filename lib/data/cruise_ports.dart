/// Cruise ports, like the airports (owner 2026-12-14, drawings
/// https://claude.ai/artifact/BT1ZYQ9U9JZ5Bx5qE686jx and the logos
/// https://claude.ai/artifact/Qe7fUpYhWSFffaWy7ttQtQ).
///
/// When a ride goes to PortMiami or Port Everglades the rider picks the
/// cruise line ("¿Con qué naviera viajas?") and, when the line sails from
/// more than one terminal, the terminal on the boarding pass. The trip then
/// reads the way an airport booking does — one address string,
/// "PortMiami · Terminal E — Carnival Cruise Line" — so every driver build
/// shows it, and the drop-off point is that terminal's curb.
///
/// Terminals and lines come ONLY from the ports' official pages (read
/// 2026-12-14). A terminal's point is kept only when two Mapbox records
/// agree (the official street address or the terminal's map entry, and a
/// second record within 150 m); otherwise the terminal has no point and the
/// ride goes to the port's main entrance. Never invent a terminal or a
/// point. backend/services/cruise_ports_data.py mirrors this file
/// (backend/tests/test_cruise_ports.py keeps them equal).
///
/// A port never changes the price, `is_airport` or `airport_code`: only the
/// words and the drop-off point the rider chose before the quote.
library;

/// One terminal of a port. [lat]/[lng] null = no verified point.
class CruiseTerminal {
  const CruiseTerminal(this.id, {this.lat, this.lng, this.source = ''});

  /// What the boarding pass says: 'E', 'AA', '25'.
  final String id;
  final double? lat;
  final double? lng;

  /// Where the point came from (for the next person who checks it).
  final String source;

  String get name => 'Terminal $id';
  bool get hasPoint => lat != null && lng != null;
}

/// A cruise line at one port and the terminals it sails from there.
class CruiseLine {
  const CruiseLine({
    required this.key,
    required this.name,
    required this.terminals,
  });

  /// Its logo: /static/cruise_lines/{key}.png on the backend.
  final String key;
  final String name;
  final List<String> terminals;
}

class CruisePort {
  const CruisePort({
    required this.id,
    required this.name,
    required this.city,
    required this.entranceLat,
    required this.entranceLng,
    required this.entranceSource,
    required this.south,
    required this.north,
    required this.west,
    required this.east,
    required this.aliases,
    required this.terminals,
    required this.lines,
    required this.otherTerminals,
  });

  final String id;

  /// How the port writes its own name: 'PortMiami', 'Port Everglades'.
  final String name;

  /// 'Miami, FL' — the Waybill's second line.
  final String city;

  /// The main entrance: where a ride goes when the terminal is unknown or
  /// has no verified point.
  final double entranceLat;
  final double entranceLng;
  final String entranceSource;

  /// The port's land (Dodge Island / the port's fence), a box: a drop-off
  /// inside it is the port.
  final double south;
  final double north;
  final double west;
  final double east;

  /// Words in an address that name the port (lower case).
  final List<String> aliases;
  final List<CruiseTerminal> terminals;

  /// The lines the port names, in the order the picker shows them.
  final List<CruiseLine> lines;

  /// Terminals the port does not tie to a line: "Otra naviera".
  final List<String> otherTerminals;

  CruiseTerminal? terminal(String? id) {
    if (id == null) return null;
    for (final t in terminals) {
      if (t.id == id) return t;
    }
    return null;
  }

  CruiseLine? line(String? name) {
    if (name == null) return null;
    for (final l in lines) {
      if (l.name == name) return l;
    }
    return null;
  }

  bool contains(double lat, double lng) =>
      lat >= south && lat <= north && lng >= west && lng <= east;

  /// Where the car stops: the terminal's curb, or the main entrance.
  ({double lat, double lng}) dropPoint(String? terminalId) {
    final t = terminal(terminalId);
    if (t != null && t.hasPoint) return (lat: t.lat!, lng: t.lng!);
    return (lat: entranceLat, lng: entranceLng);
  }

  /// True when [terminalId] has its own point (not the entrance).
  bool hasCurb(String? terminalId) => terminal(terminalId)?.hasPoint ?? false;
}

const List<CruisePort> kCruisePorts = [
  CruisePort(
    id: 'portmiami',
    name: 'PortMiami',
    city: 'Miami, FL',
    // The port's own address on its site; Mapbox rooftop.
    entranceLat: 25.778765,
    entranceLng: -80.177895,
    entranceSource: '1015 N America Way, Miami, FL 33132',
    south: 25.766,
    north: 25.782,
    west: -80.1835,
    east: -80.148,
    aliases: ['portmiami', 'port miami', 'port of miami', 'dodge island'],
    terminals: [
      // MSC's terminal: not on the map yet → main entrance.
      CruiseTerminal('AA'),
      CruiseTerminal('A',
          lat: 25.772318,
          lng: -80.159037,
          source: 'Mapbox "Cruise Terminal A", 2000 N Cruise Blvd; '
              'rooftop of that address 37 m away'),
      // One map entry only ("Norwegian Cruise Line - Cruise Terminal B")
      // → main entrance until a second source agrees.
      CruiseTerminal('B'),
      CruiseTerminal('C',
          lat: 25.774349,
          lng: -80.165577,
          source: 'Mapbox "PortMiami Terminal C", 1751 N Cruise Blvd; '
              'rooftop 57 m away'),
      CruiseTerminal('D',
          lat: 25.776378,
          lng: -80.169884,
          source: 'Mapbox "PortMiami Terminal D", 1435 N Cruise Blvd; '
              'rooftop 12 m away'),
      CruiseTerminal('E',
          lat: 25.777832,
          lng: -80.173694,
          source: 'Mapbox "PortMiami Terminal E"; rooftop of '
              '1265 N Cruise Blvd 16 m away'),
      CruiseTerminal('F',
          lat: 25.779073,
          lng: -80.176325,
          source: 'Mapbox "PortMiami Terminal F"; "Cruise Terminal F" '
              '65 m away'),
      CruiseTerminal('J',
          lat: 25.774536,
          lng: -80.177519,
          source: 'Mapbox "Cruise Terminal J", 1120 Caribbean Way; '
              'rooftop 12 m away'),
      CruiseTerminal('V',
          lat: 25.780144,
          lng: -80.180214,
          source: 'Mapbox "PortMiami Terminal V", 718 W Cruise Blvd; '
              'rooftop 32 m away'),
      // Terminal G (Royal Caribbean) opens in 2027: not listed yet.
    ],
    lines: [
      CruiseLine(key: 'royal_caribbean', name: 'Royal Caribbean', terminals: ['A']),
      CruiseLine(
          key: 'carnival',
          name: 'Carnival Cruise Line',
          terminals: ['D', 'E', 'F']),
      CruiseLine(
          key: 'norwegian', name: 'Norwegian Cruise Line', terminals: ['B']),
      CruiseLine(key: 'msc', name: 'MSC Cruises', terminals: ['AA']),
      CruiseLine(key: 'virgin', name: 'Virgin Voyages', terminals: ['V']),
    ],
    otherTerminals: ['C', 'J'],
  ),
  CruisePort(
    id: 'port_everglades',
    name: 'Port Everglades',
    city: 'Fort Lauderdale, FL',
    // The port's own address (1850 Eller Dr), inside the Eller Drive
    // entrance: two Mapbox entries agree (the rooftop guess did not).
    entranceLat: 26.081643,
    entranceLng: -80.120611,
    entranceSource: '1850 Eller Dr, Fort Lauderdale, FL 33316',
    south: 26.076,
    north: 26.099,
    west: -80.126,
    east: -80.108,
    aliases: ['port everglades'],
    terminals: [
      CruiseTerminal('2',
          lat: 26.097334,
          lng: -80.120836,
          source: '1801 SE 20th St (port page), rooftop; '
              'Mapbox "Port Everglades Cruise Terminal 2" 4 m away'),
      CruiseTerminal('4',
          lat: 26.096173,
          lng: -80.122028,
          source: '1800 SE 20th St (port page), rooftop'),
      CruiseTerminal('18',
          lat: 26.087149,
          lng: -80.120922,
          source: 'Mapbox "Port Everglades Cruise Terminal 18"; rooftop of '
              '1901 SE 32nd St'),
      CruiseTerminal('19',
          lat: 26.085410,
          lng: -80.117920,
          source: '2019 Eller Dr (port page), rooftop; '
              'Mapbox "Port Everglades Cruise Terminal 19" 37 m away'),
      // One map entry only → main entrance.
      CruiseTerminal('21'),
      CruiseTerminal('25',
          lat: 26.087074,
          lng: -80.114893,
          source: '2025 Eller Dr (port page), rooftop; '
              'Mapbox "Port Everglades Cruise Terminal 25" 27 m away'),
      CruiseTerminal('26',
          lat: 26.084050,
          lng: -80.115041,
          source: '2026 Eller Dr (port page); '
              'Mapbox "Port Everglades Cruise Terminal 26" 8 m away'),
      CruiseTerminal('29',
          lat: 26.080062,
          lng: -80.115832,
          source: 'Mapbox "Port Everglades Cruise Terminal 29"; rooftop of '
              '2200 SE 35th St 15 m away'),
    ],
    lines: [
      CruiseLine(key: 'celebrity', name: 'Celebrity Cruises', terminals: ['25']),
      CruiseLine(key: 'disney', name: 'Disney Cruise Line', terminals: ['4']),
      CruiseLine(key: 'princess', name: 'Princess Cruises', terminals: ['2']),
    ],
    otherTerminals: ['18', '19', '21', '26', '29'],
  ),
];

CruisePort? cruisePortById(String? id) {
  for (final p in kCruisePorts) {
    if (p.id == id) return p;
  }
  return null;
}

CruisePort? _portNamed(String name) {
  for (final p in kCruisePorts) {
    if (p.name == name) return p;
  }
  return null;
}

/// The port a drop-off is at: its point inside the port's land, or an
/// address that names it ("Port of Miami", "Port Everglades Terminal 18").
/// Null for anything else — the cruise page stays out of ordinary rides.
CruisePort? detectCruisePort(String text, {double? lat, double? lng}) {
  if (lat != null && lng != null) {
    for (final p in kCruisePorts) {
      if (p.contains(lat, lng)) return p;
    }
  }
  final t = text.toLowerCase();
  for (final p in kCruisePorts) {
    if (p.aliases.any(t.contains)) return p;
  }
  return null;
}

/// The address the trip carries — the airport format (CLAUDE.md #73/#85):
/// "PortMiami · Terminal E — Carnival Cruise Line"; "PortMiami — Carnival
/// Cruise Line" (terminal not known: main entrance); "Port Everglades ·
/// Terminal 18" (another line); "PortMiami" (neither).
String cruisePortLabel(CruisePort port, {String? line, String? terminalId}) {
  final t = port.terminal(terminalId);
  final b = StringBuffer(port.name);
  if (t != null) b.write(' · ${t.name}');
  final l = (line ?? '').trim();
  if (l.isNotEmpty) b.write(' — $l');
  return b.toString();
}

/// An address written by [cruisePortLabel], read back.
class CruisePortLabel {
  const CruisePortLabel(this.port, this.terminalId, this.lineName);
  final CruisePort port;
  final String? terminalId;
  final String? lineName;

  CruiseLine? get line => port.line(lineName);

  /// "PortMiami · Terminal E" — the first line of every label.
  String get title =>
      terminalId == null ? port.name : '${port.name} · Terminal $terminalId';

  /// "PortMiami Terminal E (Carnival Cruise Line)" — the Waybill's line.
  String get waybillLine {
    final head =
        terminalId == null ? port.name : '${port.name} Terminal $terminalId';
    return lineName == null ? head : '$head ($lineName)';
  }
}

final RegExp _labelRe = RegExp(
    r'^(PortMiami|Port Everglades)(?: · Terminal ([A-Z0-9]{1,3}))?(?: — (.+))?$');

CruisePortLabel? parseCruisePortLabel(String? address) {
  final m = _labelRe.firstMatch((address ?? '').trim());
  if (m == null) return null;
  final port = _portNamed(m.group(1)!);
  if (port == null) return null;
  final tid = m.group(2);
  if (tid != null && port.terminal(tid) == null) return null;
  final line = m.group(3)?.trim();
  return CruisePortLabel(port, tid, (line == null || line.isEmpty) ? null : line);
}

bool isCruisePortLabel(String? address) => parseCruisePortLabel(address) != null;

/// Every line of every port, once (a line may sail from both ports later).
List<CruiseLine> get allCruiseLines {
  final seen = <String>{};
  return [
    for (final p in kCruisePorts)
      for (final l in p.lines)
        if (seen.add(l.key)) l,
  ];
}

/// The line named [name] at any port, or null.
CruiseLine? cruiseLineNamed(String? name) {
  for (final l in allCruiseLines) {
    if (l.name == name) return l;
  }
  return null;
}

/// The known line in a port address ("… — Carnival Cruise Line"), or null:
/// only a real logo is ever drawn.
String? cruiseLineFromAddress(String? address) {
  final name = parseCruisePortLabel(address)?.lineName;
  return cruiseLineNamed(name)?.name;
}

/// What the rider picked on the cruise page: the line (null = "Otra
/// naviera") and the terminal (null = "No lo sé" → main entrance).
class CruisePortSelection {
  const CruisePortSelection({required this.port, this.line, this.terminalId});
  final CruisePort port;
  final String? line;
  final String? terminalId;

  /// The trip's drop-off address.
  String get label =>
      cruisePortLabel(port, line: line, terminalId: terminalId);

  /// "Terminal E" for the trip's `terminal` column, or null.
  String? get terminalName => port.terminal(terminalId)?.name;

  /// Where the car stops.
  ({double lat, double lng}) get point => port.dropPoint(terminalId);
}

/// Served by the backend like the airline logos (no app asset: it ships as
/// an OTA patch).
String cruiseLineLogoPath(CruiseLine line) =>
    '/static/cruise_lines/${line.key}.png';
