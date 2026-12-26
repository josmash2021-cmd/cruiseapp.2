import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

/// The rider's card that hangs under the navigation's turn box while the
/// driver drives up to the pickup and waits there: who it is and what she
/// is doing right now — "María viene caminando · 100 ft · menos de 1 min"
/// (owner 2026-12-25, drawing
/// https://claude.ai/artifact/NzycarZmjaC8cBfVjxwZUK).
///
/// Solid, no blur: it sits over the live map (regla #43).
class RiderWalkCard extends StatelessWidget {
  const RiderWalkCard({
    super.key,
    required this.name,
    required this.photoUrl,
    required this.title,
    required this.subtitle,
  });

  final String name;
  final String photoUrl;
  final String title;
  final String subtitle;

  static const Color _gold = Color(0xFFE8C547);
  static const Color _navy = Color(0xFF0B1530);

  /// "María García" → "MG"; one name → its first letter.
  static String initials(String name) {
    final parts =
        name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '';
    final a = parts.first.characters.first;
    final b = parts.length > 1 ? parts.last.characters.first : '';
    return (a + b).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final url = photoUrl.trim();
    final letters = initials(name);
    final fallback = Center(
      child: Text(
        letters,
        style: const TextStyle(
          color: _gold,
          fontSize: 14,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
    return Semantics(
      container: true,
      label: '$title. $subtitle',
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.fromLTRB(8, 8, 14, 8),
          decoration: BoxDecoration(
            color: const Color(0xF20B0E1A),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
            boxShadow: const [
              BoxShadow(
                  color: Color(0x80000000),
                  blurRadius: 24,
                  offset: Offset(0, 10)),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: _navy,
                  shape: BoxShape.circle,
                  border: Border.all(color: _gold, width: 2.5),
                ),
                clipBehavior: Clip.antiAlias,
                child: url.isEmpty
                    ? fallback
                    : CachedNetworkImage(
                        imageUrl: url,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => fallback,
                        errorWidget: (_, __, ___) => fallback,
                      ),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // The words change as she walks: they crossfade.
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      layoutBuilder: (current, previous) => Stack(
                        alignment: Alignment.centerLeft,
                        children: [...previous, if (current != null) current],
                      ),
                      child: Text(
                        title,
                        key: ValueKey(title),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: _gold,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
