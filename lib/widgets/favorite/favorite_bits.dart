import 'package:flutter/material.dart';

import '../driver_public_card.dart' show DriverPhoto;
import '../neu_style.dart';

/// The small pieces the favorite-driver screens share (owner 2026-12-26).

const Color kFavGold = Color(0xFFE8C547);
const Color kFavInk = Color(0xFF0A0D1A);

/// The driver's photo in a gold ring with a small gold heart badge: the
/// mark of a favorite everywhere one is shown.
class FavoriteAvatar extends StatelessWidget {
  const FavoriteAvatar({
    super.key,
    required this.name,
    this.photoUrl,
    this.size = 44,
    this.heart = true,
    this.ground = neuSurface,
  });

  final String name;
  final String? photoUrl;
  final double size;

  /// The heart badge; off for a plain ringed photo.
  final bool heart;

  /// The colour behind the avatar: the badge's rim, so it reads as cut out.
  final Color ground;

  @override
  Widget build(BuildContext context) {
    final badge = (size * 0.44).clamp(16.0, 24.0);
    return SizedBox(
      width: size + 4,
      height: size + 3,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          DriverPhoto(url: photoUrl, name: name, size: size, ring: kFavGold),
          if (heart)
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                key: const ValueKey('fav-heart-badge'),
                width: badge,
                height: badge,
                decoration: BoxDecoration(
                  color: kFavGold,
                  shape: BoxShape.circle,
                  border: Border.all(color: ground, width: 2),
                ),
                child: Icon(Icons.favorite_rounded,
                    size: badge * 0.52, color: kFavInk),
              ),
            ),
        ],
      ),
    );
  }
}

/// The drawing's switch: a 44 × 26 track, gold when on, with a dark knob.
class FavSwitch extends StatelessWidget {
  const FavSwitch({super.key, required this.value});

  final bool value;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      width: 44,
      height: 26,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: value ? kFavGold : Colors.white.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(13),
      ),
      child: AnimatedAlign(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        alignment: value ? Alignment.centerRight : Alignment.centerLeft,
        child: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: value ? kFavInk : Colors.white,
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}

/// The radio of the "¿Quién te lleva?" options.
class FavRadio extends StatelessWidget {
  const FavRadio({super.key, required this.on});

  final bool on;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      width: 20,
      height: 20,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: on ? kFavGold : Colors.white.withValues(alpha: 0.35),
          width: 2,
        ),
      ),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        width: on ? 10 : 0,
        height: on ? 10 : 0,
        decoration:
            const BoxDecoration(color: kFavGold, shape: BoxShape.circle),
      ),
    );
  }
}

/// "Carlos M. · ★ 4.9" on one line; the name gives way, never the rating.
class FavNameLine extends StatelessWidget {
  const FavNameLine({
    super.key,
    required this.name,
    this.rating,
    this.fontSize = 15.5,
  });

  final String name;
  final double? rating;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final muted = Colors.white.withValues(alpha: 0.6);
    return Row(
      children: [
        Flexible(
          child: Text(
            name.isEmpty ? '—' : name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white,
              fontSize: fontSize,
              fontWeight: FontWeight.w700,
              height: 1.2,
            ),
          ),
        ),
        if (rating != null && rating! > 0) ...[
          Text(' · ', style: TextStyle(color: muted, fontSize: fontSize - 1.5)),
          Icon(Icons.star_rounded, size: fontSize, color: muted),
          const SizedBox(width: 2),
          Text(
            rating!.toStringAsFixed(1),
            style: TextStyle(
              color: muted,
              fontSize: fontSize - 1.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ],
    );
  }
}
