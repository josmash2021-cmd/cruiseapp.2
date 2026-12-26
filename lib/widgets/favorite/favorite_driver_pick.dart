import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/favorite_strings.dart';
import '../../services/favorite_drivers_service.dart';
import '../neu_style.dart';
import 'favorite_bits.dart';

/// How long the favorite has the reservation alone — the server's rule
/// (backend/services/favorite_drivers.py), mirrored only to WORD the note:
/// 30 minutes, never past the 2-hour mark; under 2 hours (or a window
/// under 5 minutes) nobody waits. Null = asked together with everyone.
int? favoriteExclusiveMinutes(DateTime scheduledAt, DateTime now) {
  final toMark = scheduledAt.difference(now).inMinutes - 120;
  if (toMark < 5) return null;
  return toMark < 30 ? toMark : 30;
}

/// The favorite the rider picked for the reservation being built, and the
/// calls that go with reserving. One per ride-request page.
///
/// Nothing here can stop a reservation: every call is capped and a failure
/// leaves an ordinary reservation.
class FavoritePickController extends ChangeNotifier {
  FavoritePickController({
    this.listLoader,
    this.intent,
    this.clear,
    this.ask,
  });

  /// Test seams; the server by default.
  final Future<List<FavoriteDriver>?> Function(String tier)? listLoader;
  final Future<FavoriteIntent?> Function(
      int driverId, DateTime scheduledAt, String tier)? intent;
  final Future<void> Function()? clear;
  final Future<FavoriteRequestView?> Function(int tripId, int driverId)? ask;

  List<FavoriteDriver> _favorites = const [];
  FavoriteDriver? _picked;
  String _tier = '';
  bool _loaded = false;
  bool _intentLive = false;
  int _loadSeq = 0;
  bool _disposed = false;

  /// The rider's favorites, each with `canTake` for the picked category.
  List<FavoriteDriver> get favorites => _favorites;
  FavoriteDriver? get picked => _picked;

  /// The row shows only with at least one favorite (a server without the
  /// feature, or no answer, leaves the list empty).
  bool get hasFavorites => _loaded && _favorites.isNotEmpty;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Read the list for [tier]. Called by the row when it appears and when
  /// the rider picks another category; a favorite whose car cannot take
  /// the new category stops being the pick.
  Future<void> load(String tier) async {
    final t = tier.trim().toLowerCase();
    if (_loaded && t == _tier) return;
    _tier = t;
    final seq = ++_loadSeq;
    List<FavoriteDriver>? list;
    try {
      list = await (listLoader ??
          (String v) => FavoriteDriversService.list(vehicleType: v))(t);
    } catch (e) {
      debugPrint('[FavoritePick] list failed: $e');
    }
    if (_disposed || seq != _loadSeq) return;
    if (list == null) {
      // No answer: keep what was shown; the first time, show nothing.
      _loaded = true;
      _notify();
      return;
    }
    _favorites = list;
    _loaded = true;
    final p = _picked;
    if (p != null) {
      final fresh = list.where((d) => d.driverId == p.driverId).toList();
      _picked =
          fresh.isNotEmpty && fresh.first.canTake != false ? fresh.first : null;
    }
    _notify();
  }

  void pick(FavoriteDriver? driver) {
    if (driver?.driverId == _picked?.driverId) return;
    _picked = driver;
    _notify();
  }

  /// Right BEFORE the reservation is created: tell the server who it is
  /// for, so it is that driver's alone from its first instant. With "any
  /// driver" after an earlier pick, take the earlier word back.
  Future<void> beforeReserve({
    required DateTime scheduledAt,
    required String tier,
  }) async {
    final p = _picked;
    try {
      if (p == null) {
        if (_intentLive) {
          _intentLive = false;
          await (clear ?? FavoriteDriversService.clearIntent)()
              .timeout(const Duration(seconds: 4));
        }
        return;
      }
      final r = await (intent ??
              (int id, DateTime at, String t) =>
                  FavoriteDriversService.registerIntent(
                      driverId: id, scheduledAt: at, vehicleType: t))(
          p.driverId, scheduledAt, tier)
          .timeout(const Duration(seconds: 6));
      _intentLive = r != null;
    } catch (e) {
      debugPrint('[FavoritePick] intent failed (reserving as usual): $e');
    }
  }

  /// The reservation exists: ask the favorite for it. The server already
  /// did when it honoured the intent; this is the same request again and
  /// what the "Viaje reservado" page reads.
  Future<FavoriteRequestView?> afterReserve(int? tripId) async {
    final p = _picked;
    _intentLive = false;
    if (p == null || tripId == null) return null;
    try {
      return await (ask ?? FavoriteDriversService.askForTrip)(
              tripId, p.driverId)
          .timeout(const Duration(seconds: 6));
    } catch (e) {
      debugPrint('[FavoritePick] ask failed: $e');
      return null;
    }
  }

  /// The reservation was not created: the server must not keep waiting for
  /// one.
  void reserveFailed() {
    if (!_intentLive) return;
    _intentLive = false;
    unawaited(() async {
      try {
        await (clear ?? FavoriteDriversService.clearIntent)();
      } catch (_) {}
    }());
  }
}

/// The row in the reserve sheet (owner 2026-12-26): a heart well,
/// "Conductor" and "Cualquier conductor" (or "Carlos M. · favorito"), a
/// chevron. It draws nothing for a ride for now, and nothing until the
/// rider has at least one favorite; tapping opens "¿Quién te lleva?".
class FavoriteDriverRow extends StatefulWidget {
  const FavoriteDriverRow({
    super.key,
    required this.controller,
    required this.tier,
    required this.scheduledAt,
    this.divider = true,
  });

  final FavoritePickController controller;

  /// The picked category, canonical ("vip").
  final String tier;

  /// The reservation's time; null = a ride for now: nothing is drawn.
  final DateTime? scheduledAt;

  /// A hairline under the row, separating it from what follows.
  final bool divider;

  @override
  State<FavoriteDriverRow> createState() => _FavoriteDriverRowState();
}

class _FavoriteDriverRowState extends State<FavoriteDriverRow> {
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    if (widget.scheduledAt != null) {
      unawaited(widget.controller.load(widget.tier));
    }
  }

  @override
  void didUpdateWidget(covariant FavoriteDriverRow old) {
    super.didUpdateWidget(old);
    if (widget.scheduledAt != null &&
        (old.tier != widget.tier ||
            old.scheduledAt == null ||
            old.controller != widget.controller)) {
      unawaited(widget.controller.load(widget.tier));
    }
  }

  Future<void> _open() async {
    final at = widget.scheduledAt;
    if (at == null) return;
    final result = await showFavoriteDriverSheet(
      context,
      favorites: widget.controller.favorites,
      picked: widget.controller.picked,
      tier: widget.tier,
      scheduledAt: at,
    );
    if (!mounted || result == null) return;
    widget.controller.pick(result.driver);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final show =
            widget.scheduledAt != null && widget.controller.hasFavorites;
        return AnimatedSize(
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: show ? _row(context) : const SizedBox(width: double.infinity),
        );
      },
    );
  }

  Widget _row(BuildContext context) {
    final s = S.of(context);
    final p = widget.controller.picked;
    final value = p == null ? s.favAnyDriver : s.favRowPicked(p.name);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          label: '${s.favRowLabel}: $value',
          child: GestureDetector(
            key: const ValueKey('favorite-driver-row'),
            behavior: HitTestBehavior.opaque,
            onTap: _open,
            onTapDown: (_) => setState(() => _pressed = true),
            onTapCancel: () => setState(() => _pressed = false),
            onTapUp: (_) => setState(() => _pressed = false),
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 120),
              opacity: _pressed ? 0.6 : 1,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: neuBox(radius: 12, pressed: true),
                      alignment: Alignment.center,
                      child: Icon(
                        p == null
                            ? Icons.favorite_border_rounded
                            : Icons.favorite_rounded,
                        color: kFavGold,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            s.favRowLabel,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.6),
                              fontSize: 12,
                              height: 1.2,
                            ),
                          ),
                          const SizedBox(height: 1),
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 220),
                            layoutBuilder: (current, previous) => Stack(
                              alignment: Alignment.centerLeft,
                              children: [
                                ...previous,
                                if (current != null) current,
                              ],
                            ),
                            child: Align(
                              key: ValueKey('fav-row-${p?.driverId ?? 0}'),
                              alignment: Alignment.centerLeft,
                              child: Text(
                                value,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: p == null ? Colors.white : kFavGold,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  height: 1.25,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: Colors.white.withValues(alpha: 0.4),
                      size: 20,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (widget.divider)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Container(
                height: 1, color: Colors.white.withValues(alpha: 0.05)),
          ),
      ],
    );
  }
}

/// What "¿Quién te lleva?" answered: [driver] null = any driver.
class FavoriteSheetResult {
  const FavoriteSheetResult(this.driver);
  final FavoriteDriver? driver;
}

/// Opens "¿Quién te lleva?". Null = closed without choosing.
Future<FavoriteSheetResult?> showFavoriteDriverSheet(
  BuildContext context, {
  required List<FavoriteDriver> favorites,
  required FavoriteDriver? picked,
  required String tier,
  required DateTime scheduledAt,
}) {
  return showModalBottomSheet<FavoriteSheetResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0x9E05070E),
    builder: (_) => FavoriteDriverSheet(
      favorites: favorites,
      picked: picked,
      tier: tier,
      scheduledAt: scheduledAt,
    ),
  );
}

/// "¿Quién te lleva?" (owner 2026-12-26): "Cualquier conductor", then the
/// rider's favorites — photo with the heart, "Nombre I. · ★ 4.9", the car
/// and its category, "14 viajes contigo". A favorite whose car cannot take
/// the picked category is dimmed and cannot be chosen. The sheet is as
/// tall as what it holds; the list only scrolls when it is longer than
/// the screen.
class FavoriteDriverSheet extends StatefulWidget {
  const FavoriteDriverSheet({
    super.key,
    required this.favorites,
    required this.picked,
    required this.tier,
    required this.scheduledAt,
    this.now,
    this.onDone,
  });

  final List<FavoriteDriver> favorites;
  final FavoriteDriver? picked;
  final String tier;
  final DateTime scheduledAt;

  /// Test seam for the clock.
  final DateTime? now;

  /// Test seam; by default the sheet pops with the result.
  final ValueChanged<FavoriteSheetResult>? onDone;

  @override
  State<FavoriteDriverSheet> createState() => _FavoriteDriverSheetState();
}

class _FavoriteDriverSheetState extends State<FavoriteDriverSheet> {
  int? _pickedId;

  @override
  void initState() {
    super.initState();
    final p = widget.picked;
    _pickedId = p != null && p.canTake != false ? p.driverId : null;
  }

  FavoriteDriver? get _picked {
    for (final d in widget.favorites) {
      if (d.driverId == _pickedId) return d;
    }
    return null;
  }

  void _done() {
    final result = FavoriteSheetResult(_picked);
    final cb = widget.onDone;
    if (cb != null) {
      cb(result);
    } else {
      Navigator.maybeOf(context)?.pop(result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final media = MediaQuery.of(context);
    final now = widget.now ?? DateTime.now();
    final picked = _picked;
    // Whoever can take the category first; the rest, dimmed, after.
    final able = [
      for (final d in widget.favorites)
        if (d.canTake != false) d,
    ];
    final unable = [
      for (final d in widget.favorites)
        if (d.canTake == false) d,
    ];
    final minutes = favoriteExclusiveMinutes(widget.scheduledAt, now);
    // Android's navigation bar is real and takes touches: the button
    // clears the whole inset on both platforms.
    final bottom = media.padding.bottom + 16;

    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: media.size.height - media.padding.top - 24,
      ),
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.fromLTRB(18, 10, 18, bottom),
        decoration: BoxDecoration(
          color: const Color(0xFF12141D),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          border: Border(
            top: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.55),
              blurRadius: 40,
              offset: const Offset(0, -16),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    s.favSheetTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  s.schedShortWhen(widget.scheduledAt, now),
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.6),
                    fontSize: 13,
                  ),
                ),
              ],
            ),
            // The list: as tall as it is; scrolls only past the screen.
            Flexible(
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _option(
                      key: const ValueKey('fav-option-any'),
                      on: picked == null,
                      onTap: () => setState(() => _pickedId = null),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            s.favAnyDriver,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(
                            s.favAnySub,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.6),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
                      child: Text(
                        s.favYourFavorites,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.4),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ),
                    for (final d in able) _driverOption(s, d, true),
                    for (final d in unable) _driverOption(s, d, false),
                  ],
                ),
              ),
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: picked == null
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(2, 12, 2, 0),
                      child: Text(
                        minutes == null
                            ? s.favAskOpenNote(picked.shortFirst)
                            : s.favAskFirstNote(picked.shortFirst, minutes),
                        key: const ValueKey('fav-sheet-note'),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.6),
                          fontSize: 13,
                          height: 1.35,
                        ),
                      ),
                    ),
            ),
            const SizedBox(height: 14),
            GestureDetector(
              key: const ValueKey('fav-sheet-button'),
              onTap: _done,
              child: Container(
                height: 54,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  color: kFavGold,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    picked == null
                        ? s.favUseAnyBtn
                        : s.favRequestBtn(picked.shortFirst),
                    maxLines: 1,
                    style: const TextStyle(
                      color: kFavInk,
                      fontSize: 16.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _driverOption(S s, FavoriteDriver d, bool able) {
    final car = d.shortCarLine(es: s.isSpanish);
    final tierName = s.favTierName(d.vehicleType);
    // Able: "Suburban negra · VIP". Unable: the car, and on its own line
    // WHY it cannot be picked — a long car name must never cut that off.
    final line = able
        ? [car, tierName].where((p) => p.isNotEmpty).join(' · ')
        : car;
    final muted =
        TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13);
    final option = _option(
      key: ValueKey('fav-option-${d.driverId}'),
      on: able && _pickedId == d.driverId,
      onTap: able ? () => setState(() => _pickedId = d.driverId) : null,
      leading: FavoriteAvatar(
        name: d.name,
        photoUrl: d.photoUrl,
        ground: const Color(0xFF12141D),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          FavNameLine(name: d.name, rating: d.rating, fontSize: 15),
          if (line.isNotEmpty)
            Text(line,
                maxLines: 1, overflow: TextOverflow.ellipsis, style: muted),
          if (able && d.ridesTogether > 0)
            Text(s.favRidesWithYou(d.ridesTogether), style: muted),
          if (!able)
            Text(
              s.favNoCar(s.favTierName(widget.tier)),
              key: ValueKey('fav-option-why-${d.driverId}'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: muted,
            ),
        ],
      ),
    );
    return able
        ? option
        : Opacity(
            key: ValueKey('fav-option-dim-${d.driverId}'),
            opacity: 0.45,
            child: option,
          );
  }

  Widget _option({
    required Key key,
    required bool on,
    required VoidCallback? onTap,
    required Widget child,
    Widget? leading,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 9),
      child: Semantics(
        selected: on,
        button: onTap != null,
        child: GestureDetector(
          key: key,
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: on ? kFavGold.withValues(alpha: 0.08) : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: on ? kFavGold : Colors.white.withValues(alpha: 0.09),
              ),
            ),
            child: Row(
              children: [
                FavRadio(on: on),
                const SizedBox(width: 12),
                if (leading != null) ...[leading, const SizedBox(width: 12)],
                Expanded(child: child),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
