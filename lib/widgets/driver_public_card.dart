import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../l10n/levels_strings.dart';
import '../l10n/profile_strings.dart';
import 'level_badge.dart';

/// Compliments riders can give with 5 stars — same keys, same order as
/// backend/services/driver_profile.py COMPLIMENTS.
const kComplimentKeys = ['friendly', 'clean_car', 'smooth_driving', 'great_route', 'conversation', 'music'];
const kComplimentIcons = <String, IconData>{
  'friendly': Icons.handshake_outlined,
  'clean_car': Icons.auto_awesome_outlined,
  'smooth_driving': Icons.airline_seat_recline_extra_rounded,
  'great_route': Icons.alt_route_rounded,
  'conversation': Icons.forum_outlined,
  'music': Icons.music_note_outlined,
};

const _gold = Color(0xFFE8C547);
const _ink = Color(0xFF14141A);

/// Car art for a vehicle category (the driver's garage set).
String driverCarAsset(String? vehicleType) => switch ((vehicleType ?? '').toLowerCase()) {
      'vip' || 'black' => 'assets/images/driver_tier_black.png',
      'premium' => 'assets/images/driver_tier_premium.png',
      'compact' => 'assets/images/driver_tier_compact.png',
      'electric' || 'electric_pro' => 'assets/images/driver_tier_electric.png',
      _ => 'assets/images/driver_tier_standard.png',
    };

/// The driver's photo, or their initial on dark gold when there is none.
class DriverPhoto extends StatelessWidget {
  const DriverPhoto({super.key, required this.url, required this.name, this.size = 96, this.ring});
  final String? url;
  final String name;
  final double size;
  final Color? ring;

  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    final fallback = Container(
      alignment: Alignment.center,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
            begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF3A3326), Color(0xFF5B4A2A)]),
      ),
      child: Text(initial,
          style: TextStyle(color: const Color(0xFFF5D990), fontSize: size * .36, fontWeight: FontWeight.w800)),
    );
    final u = url ?? '';
    final photo = ClipOval(
      child: u.startsWith('http')
          ? CachedNetworkImage(imageUrl: u, fit: BoxFit.cover, errorWidget: (_, __, ___) => fallback,
              placeholder: (_, __) => fallback)
          : fallback,
    );
    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(ring == null ? 0 : size * .035),
      decoration: BoxDecoration(shape: BoxShape.circle, color: ring),
      child: Container(
        padding: EdgeInsets.all(ring == null ? 0 : size * .025),
        decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF14141A)),
        child: photo,
      ),
    );
  }
}

/// What a rider sees about their driver (GET /trips/{id}/driver-profile):
/// photo, "Jhon M.", rating · trips · since, level, the car, what riders
/// say most and the driver's "About you". The driver previews the same card.
class DriverPublicCard extends StatelessWidget {
  const DriverPublicCard({super.key, required this.data});
  final Map<String, dynamic> data;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final mute = Colors.white.withValues(alpha: .62);
    final dim = Colors.white.withValues(alpha: .42);
    final first = (data['first_name'] ?? '').toString();
    final initial = (data['last_initial'] ?? '').toString();
    final name = '$first $initial'.trim();
    final rating = data['rating'] is num ? (data['rating'] as num).toStringAsFixed(2) : '—';
    final trips = data['trips'] is num ? (data['trips'] as num).toInt() : 0;
    final since = DateTime.tryParse('${data['since'] ?? ''}');
    final level = levelIndexOf(data['level'] as String?);
    final vehicle = data['vehicle'] is Map ? Map<String, dynamic>.from(data['vehicle'] as Map) : null;
    final about = data['about'] is Map ? Map<String, dynamic>.from(data['about'] as Map) : null;
    final compliments = (data['compliments'] as List? ?? const []).whereType<Map>().toList();
    final langs = (about?['languages'] as List? ?? const []).map((e) => s.languageName('$e')).toList();
    final hometown = (about?['hometown'] ?? '').toString();
    final bio = (about?['bio'] ?? '').toString();

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E26),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: .07)),
      ),
      child: Column(children: [
        DriverPhoto(url: data['photo_url'] as String?, name: first, size: 96, ring: level >= 0 ? kLevelColors[level] : _gold),
        const SizedBox(height: 12),
        Text(name, style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(s.publicStats(rating, trips, (since ?? DateTime.now()).year), style: TextStyle(color: mute, fontSize: 13.5)),
        if (level >= 0) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.fromLTRB(3, 3, 11, 3),
            decoration: BoxDecoration(
              color: const Color(0xFF1C1C24),
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: kLevelColors[level].withValues(alpha: .45)),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              LevelBadge(level: level, size: 20),
              const SizedBox(width: 6),
              Text(s.levelName(level),
                  style: TextStyle(color: kLevelColors[level], fontSize: 12.5, fontWeight: FontWeight.w800)),
            ]),
          ),
        ],
        if (vehicle != null) ...[
          const SizedBox(height: 16),
          Row(children: [
            Image.asset(driverCarAsset(vehicle['vehicle_type'] as String?), width: 120,
                errorBuilder: (_, __, ___) => const Icon(Icons.directions_car_rounded, color: Colors.white54, size: 48)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${vehicle['make'] ?? ''} ${vehicle['model'] ?? ''} ${vehicle['color'] ?? ''}'.trim(),
                    style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                if ((vehicle['plate'] ?? '').toString().isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
                    child: Text('${vehicle['plate']}',
                        style: const TextStyle(color: _ink, fontSize: 12.5, fontWeight: FontWeight.w800, letterSpacing: .5)),
                  ),
              ]),
            ),
          ]),
        ],
        if (compliments.isNotEmpty || langs.isNotEmpty || hometown.isNotEmpty || bio.isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(height: 1, color: Colors.white.withValues(alpha: .06)),
        ],
        if (compliments.isNotEmpty) ...[
          const SizedBox(height: 14),
          Align(alignment: Alignment.centerLeft, child: Text(s.publicTopCompliments, style: TextStyle(color: dim, fontSize: 12.5))),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Wrap(spacing: 6, runSpacing: 6, children: [
              for (final c in compliments)
                Container(
                  padding: const EdgeInsets.fromLTRB(8, 5, 11, 5),
                  decoration: BoxDecoration(color: Colors.white.withValues(alpha: .07), borderRadius: BorderRadius.circular(99)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(kComplimentIcons[c['key']] ?? Icons.favorite_border_rounded, size: 14, color: _gold),
                    const SizedBox(width: 5),
                    Text('${s.complimentLabel('${c['key']}')} · ${c['count']}',
                        style: const TextStyle(color: Colors.white, fontSize: 12.5)),
                  ]),
                ),
            ]),
          ),
        ],
        if (langs.isNotEmpty || hometown.isNotEmpty) ...[
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              [if (langs.isNotEmpty) s.aboutSpeaks(langs.join(' · ')), if (hometown.isNotEmpty) s.aboutFrom(hometown)]
                  .join('  ·  '),
              style: TextStyle(color: mute, fontSize: 13),
            ),
          ),
        ],
        if (bio.isNotEmpty) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Text('“$bio”', style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.35)),
          ),
        ],
      ]),
    );
  }
}
