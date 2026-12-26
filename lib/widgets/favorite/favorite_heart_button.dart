import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/favorite_strings.dart';
import '../../services/favorite_drivers_service.dart';
import 'favorite_bits.dart';

/// The heart on the driver's profile a rider opens during a trip (owner
/// 2026-12-26): one tap saves the driver as a favorite, another removes
/// them. It draws nothing until the server says this driver can be saved —
/// a rider's first trip with a driver is not finished yet, and only a
/// driver the rider completed a trip with can be a favorite — and nothing
/// on a server without the feature.
class FavoriteHeartButton extends StatefulWidget {
  const FavoriteHeartButton({
    super.key,
    required this.tripId,
    this.loader,
    this.saver,
    this.remover,
  });

  final int tripId;

  /// Test seams. Default to the server.
  final Future<FavoriteTripStatus?> Function(int tripId)? loader;
  final Future<FavoriteSaveResult> Function(int driverId)? saver;
  final Future<bool> Function(int driverId)? remover;

  @override
  State<FavoriteHeartButton> createState() => _FavoriteHeartButtonState();
}

class _FavoriteHeartButtonState extends State<FavoriteHeartButton> {
  FavoriteTripStatus? _status;
  bool _saved = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    FavoriteTripStatus? st;
    try {
      st = await (widget.loader ?? FavoriteDriversService.tripStatus)(
          widget.tripId);
    } catch (e) {
      debugPrint('[FavoriteHeartButton] status failed: $e');
    }
    if (!mounted || st == null) return;
    setState(() {
      _status = st;
      _saved = st!.isFavorite;
    });
  }

  Future<void> _toggle() async {
    final st = _status;
    final id = st?.driverId;
    if (_busy || st == null || id == null) return;
    final s = S.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final name = st.firstName;
    setState(() => _busy = true);
    String message;
    var saved = _saved;
    try {
      if (_saved) {
        final ok = await (widget.remover ?? FavoriteDriversService.remove)(id);
        saved = !ok;
        message = ok ? s.favRemovedToast(name) : s.favSaveError;
      } else {
        final r = await (widget.saver ??
            (int d) => FavoriteDriversService.save(driverId: d))(id);
        saved = r == FavoriteSaveResult.saved;
        message = switch (r) {
          FavoriteSaveResult.saved => s.favSavedToast(name),
          FavoriteSaveResult.full => s.favFullToast(st.max),
          _ => s.favSaveError,
        };
      }
    } catch (e) {
      debugPrint('[FavoriteHeartButton] toggle failed: $e');
      message = s.favSaveError;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _saved = saved;
    });
    messenger?.showSnackBar(SnackBar(
      content: Text(message),
      duration: const Duration(seconds: 3),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final st = _status;
    final show = st != null && (_saved || !st.hidden);
    final s = S.of(context);
    return AnimatedSize(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: !show
          ? const SizedBox(width: double.infinity)
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
              child: Semantics(
                button: true,
                toggled: _saved,
                child: GestureDetector(
                  key: const ValueKey('favorite-heart-button'),
                  behavior: HitTestBehavior.opaque,
                  onTap: _toggle,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: _saved
                          ? kFavGold.withValues(alpha: 0.10)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: _saved
                            ? kFavGold
                            : Colors.white.withValues(alpha: 0.16),
                      ),
                    ),
                    child: _busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: kFavGold),
                          )
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                _saved
                                    ? Icons.favorite_rounded
                                    : Icons.favorite_border_rounded,
                                color: kFavGold,
                                size: 20,
                              ),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  _saved ? s.favSavedShort : s.favSaveShort,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: _saved ? kFavGold : Colors.white,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                  ),
                ),
              ),
            ),
    );
  }
}
