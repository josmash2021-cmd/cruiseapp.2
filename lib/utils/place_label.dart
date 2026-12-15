/// The business name on a trip's address (owner 2026-12-10, drawing
/// https://claude.ai/artifact/JMvGjssTAPDZTEvQJ7G1Jc).
///
/// A rider who picked "Crunch Fitness" used to book "1761 E Hallandale Beach
/// Blvd, …": the pin-confirm steps re-geocode the pin and answer a street
/// address, so the driver never saw which place it was. The search screen
/// now [RecentPlaceNames.remember]s the business it picked, and every step
/// that re-geocodes a pin puts the name back in front with [placeLabel]
/// while the pin stays at that place ([kPlaceNameRadiusM]).
///
/// The address stays one string (`pickup_address` / `dropoff_address`), as
/// the airports already do, so every driver build shows the name with no
/// update: "Crunch Fitness, 1761 E Hallandale Beach Blvd, …".
library;

import 'dart:math' as math;

import '../data/cruise_ports.dart' show parseCruisePortLabel;

/// The pin may move this far from the place and still be that place.
const double kPlaceNameRadiusM = 80;

/// "Crunch Fitness" + "1761 E Hallandale…" → "Crunch Fitness, 1761 E
/// Hallandale…". No name, or an address that already carries it: the
/// address alone.
String placeLabel(String? name, String address) {
  final n = (name ?? '').trim();
  final a = address.trim();
  if (n.isEmpty) return a;
  if (a.isEmpty) return n;
  if (a.toLowerCase().contains(n.toLowerCase())) return a;
  return '$n, $a';
}

/// Straight-line meters between two points.
double metersBetween(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371000.0;
  final dLat = (lat2 - lat1) * math.pi / 180;
  final dLng = (lng2 - lng1) * math.pi / 180;
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) *
          math.cos(lat2 * math.pi / 180) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

/// A name worth printing: words, not a house number ("1761 E …" is an
/// address, not a business).
bool isBusinessName(String? name) {
  final n = (name ?? '').trim();
  if (n.length < 2) return false;
  return !RegExp(r'^\d').hasMatch(n);
}

/// A business the rider picked: its name, where its pin was put, the
/// business's own point (Google's, inside its building) and its address.
class RecentPlace {
  const RecentPlace({
    required this.name,
    required this.lat,
    required this.lng,
    required this.placeLat,
    required this.placeLng,
    required this.address,
  });
  final String name;
  final double lat;
  final double lng;
  final double placeLat;
  final double placeLng;
  final String address;
}

/// The businesses this rider picked in this session, newest first.
class RecentPlaceNames {
  RecentPlaceNames._();
  static final List<RecentPlace> _places = [];
  static const int _keep = 8;

  /// A business the rider just picked: [lat]/[lng] where its pin was put,
  /// [placeLat]/[placeLng] the business's own point (defaults to the pin)
  /// and [address], so a map page can find its door.
  static void remember(String? name, double lat, double lng,
      {double? placeLat, double? placeLng, String address = ''}) {
    if (!isBusinessName(name)) return;
    final n = name!.trim();
    _places.removeWhere((p) => p.name == n);
    _places.insert(
        0,
        RecentPlace(
          name: n,
          lat: lat,
          lng: lng,
          placeLat: placeLat ?? lat,
          placeLng: placeLng ?? lng,
          address: address,
        ));
    if (_places.length > _keep) _places.removeRange(_keep, _places.length);
  }

  /// The business picked for a pin at [lat]/[lng] (within
  /// [kPlaceNameRadiusM] of where it was put), or null.
  static RecentPlace? placeNear(double lat, double lng) {
    for (final p in _places) {
      if (metersBetween(lat, lng, p.lat, p.lng) <= kPlaceNameRadiusM) return p;
    }
    return null;
  }

  /// The business at this pin, or null when it is not at one.
  static String? nameNear(double lat, double lng) {
    for (final p in _places) {
      if (metersBetween(lat, lng, p.lat, p.lng) <= kPlaceNameRadiusM) {
        return p.name;
      }
    }
    return null;
  }

  /// [address] with the name of the business at the pin, if any.
  static String label(String address, double lat, double lng) =>
      placeLabel(nameNear(lat, lng), address);

  static void clearForTest() => _places.clear();
}

/// The business name without its branch for the small map labels: Google's
/// "Crunch Fitness - Hallandale" reads "Crunch Fitness" when "Hallandale"
/// is part of its own address (owner 2026-12-10). Any other suffix stays:
/// "Pizza - Bar" is the name.
String shortPlaceName(String name, String address) {
  final i = name.lastIndexOf(' - ');
  if (i <= 0) return name.trim();
  final branch = name.substring(i + 3).trim().toLowerCase();
  final rest = address.toLowerCase();
  if (branch.isEmpty) return name.trim();
  return rest.contains(branch) ? name.substring(0, i).trim() : name.trim();
}

/// The two lines of a map label from a trip address (owner 2026-12-10,
/// option 2, drawing https://claude.ai/artifact/HhThMw3eW6Bzbi4f8mwARw):
/// a business keeps its name (without its branch) over its street; a house
/// or a bare address puts its street over its city.
///
/// "Crunch Fitness - Hallandale, 1761 E Hallandale Beach Blvd, Hallandale
/// Beach, FL 33009, USA" → ("Crunch Fitness", "1761 E Hallandale Beach Blvd")
/// "468 Golden Isles Dr, Hallandale Beach, FL 33009, USA"
///   → ("468 Golden Isles Dr", "Hallandale Beach, FL")
({String title, String subtitle, bool named}) mapLabelLines(String address) {
  // A cruise port (2026-12-14): "PortMiami · Terminal E" over the line
  // ("Carnival Cruise Line"), or over the port's city without one.
  final port = parseCruisePortLabel(address);
  if (port != null) {
    return (
      title: port.title,
      subtitle: port.lineName ?? port.port.city,
      named: true,
    );
  }
  final parts = [
    for (final p in address.split(','))
      if (p.trim().isNotEmpty) p.trim(),
  ];
  if (parts.isEmpty) return (title: address.trim(), subtitle: '', named: false);
  final first = parts.first;
  // City, then the state without its ZIP: "Hallandale Beach, FL".
  String place(List<String> rest) {
    final keep = <String>[];
    for (final p in rest) {
      if (RegExp(r'^(USA|United States)$', caseSensitive: false).hasMatch(p)) {
        break;
      }
      keep.add(p.replaceAll(RegExp(r'\s+\d{5}(-\d{4})?$'), ''));
      if (keep.length == 2) break;
    }
    return keep.join(', ');
  }

  if (!isBusinessName(first)) {
    return (title: first, subtitle: place(parts.skip(1).toList()), named: false);
  }
  final street = parts.skip(1).firstWhere(
        (p) => RegExp(r'^\d').hasMatch(p),
        orElse: () => parts.length > 1 ? parts[1] : '',
      );
  return (
    title: shortPlaceName(first, address),
    subtitle: street,
    named: true,
  );
}
