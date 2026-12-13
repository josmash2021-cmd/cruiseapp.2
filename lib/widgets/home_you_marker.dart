import 'package:flutter/material.dart';

import 'gold_location_dot.dart';

/// The rider's spot on Inicio's mini map: the gold dot with the "Tú" tag
/// above it.
///
/// The dot's CENTRE is the centre of the box — where the mini map's camera
/// holds the rider's fix (owner 2026-12-13: "no está marcando el dot dorado
/// en la ubicación exacta que realmente está"). It used to be the bottom of
/// a `Center(Column[tag, dot])`: Center centred the whole column, so the dot
/// sat (tag height + 1) / 2 ≈ 16 px below the fix — about 35 m south at the
/// card's zoom 15. The tag now hangs off the dot and never moves it.
class HomeYouMarker extends StatelessWidget {
  const HomeYouMarker({
    super.key,
    required this.label,
    required this.bearing,
    this.dotSize = 64,
  });

  final String label;
  final double bearing;
  final double dotSize;

  /// The tag's bottom edge sits this far above the dot's centre: the same
  /// spot it had before, where its tail lands on the dot's white ring.
  static const double tagLift = 13;

  static const Color _gold = Color(0xFFE8C547);

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      clipBehavior: Clip.none,
      children: [
        Transform.translate(
          offset: const Offset(0, -tagLift),
          child: FractionalTranslation(
            // Bottom of the tag on the centre line, then [tagLift] above it.
            translation: const Offset(0, -0.5),
            child: _tag(),
          ),
        ),
        // Painted after the tag, as before: the dot sits over the tail tip.
        GoldLocationDotOverlay(
          bearing: bearing,
          heading: false,
          size: dotSize,
        ),
      ],
    );
  }

  /// Gold bubble with a small diamond tail — the tooltip style the owner
  /// picked for the "you" tag.
  Widget _tag() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: _gold,
            borderRadius: BorderRadius.circular(9),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.45),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Text(
            label,
            style: const TextStyle(
              color: Colors.black,
              fontSize: 11,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.3,
            ),
          ),
        ),
        // The tail — a gold square rotated 45°, tucked under the bubble so
        // it reads as one tooltip.
        Transform.translate(
          offset: const Offset(0, -4),
          child: Transform.rotate(
            angle: 0.785398,
            child: Container(width: 8, height: 8, color: _gold),
          ),
        ),
      ],
    );
  }
}
