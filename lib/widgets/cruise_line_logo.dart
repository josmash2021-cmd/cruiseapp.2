import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../data/airport_airlines.dart' show airlineFromAddress;
import '../data/cruise_ports.dart';
import '../services/api_service.dart';
import 'airline_logo.dart';

/// A cruise line's real mark (owner 2026-12-14, logos approved in
/// https://claude.ai/artifact/Qe7fUpYhWSFffaWy7ttQtQ): its square logo,
/// served from the backend at /static/cruise_lines/{key}.png like the
/// airline logos — no app asset, so it ships as an OTA patch. A name we
/// have no logo for, or a logo still loading / that can't load, shows the
/// anchor on a grey square instead ("Otra naviera").
class CruiseLineLogo extends StatelessWidget {
  const CruiseLineLogo(this.line, {super.key, this.size = 38});

  /// The line's name ("Carnival Cruise Line"); empty = the anchor.
  final String line;
  final double size;

  @visibleForTesting
  static ImageProvider Function(String url) providerFor =
      (url) => CachedNetworkImageProvider(url);

  static String? urlFor(String line) {
    final l = cruiseLineNamed(line);
    if (l == null) return null;
    return '${ApiService.publicBaseUrl}${cruiseLineLogoPath(l)}';
  }

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(size * 0.24);
    final anchor = CruiseAnchorTile(size: size);
    final url = urlFor(line);
    if (url == null) return anchor;
    return ClipRRect(
      borderRadius: radius,
      child: Image(
        image: providerFor(url),
        width: size,
        height: size,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        semanticLabel: line,
        frameBuilder: (_, child, frame, sync) =>
            frame == null && !sync ? anchor : child,
        errorBuilder: (_, __, ___) => anchor,
      ),
    );
  }
}

/// The anchor on a grey square — "Otra naviera", and a logo that failed.
class CruiseAnchorTile extends StatelessWidget {
  const CruiseAnchorTile({super.key, this.size = 38});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFF2A2D36),
        borderRadius: BorderRadius.circular(size * 0.24),
      ),
      child: Icon(Icons.anchor_rounded, color: Colors.white, size: size * 0.5),
    );
  }
}

/// The mark at a terminal drop-off for the driver's screens: the airline's
/// logo at an airport (CLAUDE.md #85), the cruise line's at a port, or
/// null for an ordinary address so its row stays as it was.
Widget? terminalMarkFor(String? address, {double size = 28}) {
  final airline = airlineFromAddress(address);
  if (airline != null) return AirlineLogo(airline, size: size);
  final line = cruiseLineFromAddress(address);
  if (line != null) return CruiseLineLogo(line, size: size);
  return null;
}
