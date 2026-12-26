import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/favorite_strings.dart';
import '../../services/favorite_drivers_service.dart';
import 'favorite_bits.dart';

/// The gold card on the rider's rating page (owner 2026-12-26): "Guardar a
/// Carlos como favorito / Podrás pedir a Carlos en tus próximas reservas"
/// with a switch. A driver saved already says so instead; with the list
/// full it says how to make room. Nothing is saved here: the page saves
/// when the rating is sent.
class SaveFavoriteCard extends StatelessWidget {
  const SaveFavoriteCard({
    super.key,
    required this.name,
    required this.status,
    required this.value,
    required this.onChanged,
  });

  /// The driver's first name.
  final String name;
  final FavoriteTripStatus status;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final saved = status.isFavorite;
    final full = status.full;
    final String title;
    final String sub;
    if (saved) {
      title = s.favAlreadyTitle(name);
      sub = s.favAlreadySub(name);
    } else if (full) {
      title = s.favFullTitle(status.max);
      sub = s.favFullSub(name);
    } else {
      title = s.favSaveTitle(name);
      sub = s.favSaveSub(name);
    }
    final on = saved || (value && !full);
    final card = AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      decoration: BoxDecoration(
        color: Color.alphaBlend(
            kFavGold.withValues(alpha: on ? 0.10 : 0.05),
            const Color(0xFF1A1A1F)),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: kFavGold.withValues(alpha: on ? 0.60 : 0.28),
        ),
      ),
      child: Row(
        children: [
          Icon(
            on ? Icons.favorite_rounded : Icons.favorite_border_rounded,
            color: kFavGold,
            size: 30,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  sub,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 13,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          if (saved)
            Container(
              key: const ValueKey('fav-saved-check'),
              width: 26,
              height: 26,
              decoration:
                  const BoxDecoration(color: kFavGold, shape: BoxShape.circle),
              child: const Icon(Icons.check_rounded, size: 17, color: kFavInk),
            )
          else if (!full)
            FavSwitch(key: const ValueKey('fav-save-switch'), value: value),
        ],
      ),
    );
    if (saved || full) return card;
    return Semantics(
      toggled: value,
      label: title,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onChanged(!value),
        child: card,
      ),
    );
  }
}

/// The card with its own loading and its own rule: it shows only with 4 or
/// 5 stars, only once the server said this driver can be saved (a server
/// without the feature, or no answer, shows nothing), and it grows in and
/// out instead of jumping.
class SaveFavoriteSection extends StatefulWidget {
  const SaveFavoriteSection({
    super.key,
    required this.tripId,
    required this.driverName,
    required this.stars,
    required this.value,
    required this.onChanged,
    this.loader,
    this.padding = const EdgeInsets.only(top: 14),
  });

  final int? tripId;

  /// The name the page already has ("Carlos Martinez"); the server's first
  /// name wins when it comes.
  final String driverName;
  final int stars;
  final bool value;
  final ValueChanged<bool> onChanged;

  /// Test seam. Defaults to the server.
  final Future<FavoriteTripStatus?> Function(int tripId)? loader;
  final EdgeInsets padding;

  @override
  State<SaveFavoriteSection> createState() => _SaveFavoriteSectionState();
}

class _SaveFavoriteSectionState extends State<SaveFavoriteSection> {
  FavoriteTripStatus? _status;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final id = widget.tripId;
    if (id == null) return;
    FavoriteTripStatus? st;
    try {
      st = await (widget.loader ?? FavoriteDriversService.tripStatus)(id);
    } catch (e) {
      debugPrint('[SaveFavoriteSection] status failed: $e');
    }
    if (!mounted || st == null) return;
    setState(() => _status = st);
  }

  @override
  Widget build(BuildContext context) {
    final st = _status;
    final show = st != null && !st.hidden && widget.stars >= 4;
    final first = (st?.firstName ?? '').isNotEmpty
        ? st!.firstName
        : widget.driverName.trim().split(' ').first;
    return AnimatedSize(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: show
          ? Padding(
              padding: widget.padding,
              child: SaveFavoriteCard(
                name: first,
                status: st,
                value: widget.value,
                onChanged: widget.onChanged,
              ),
            )
          : const SizedBox(width: double.infinity),
    );
  }
}
