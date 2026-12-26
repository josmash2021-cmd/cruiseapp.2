import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../l10n/favorite_strings.dart';
import '../services/favorite_drivers_service.dart';
import '../widgets/favorite/favorite_bits.dart';
import '../widgets/neu_style.dart';

/// Cuenta → "Conductores favoritos" (owner 2026-12-26): one card per saved
/// driver — photo with the heart, "Nombre I. · ★", the car and its
/// category, "14 viajes contigo · último el 13 dic" — with "Quitar" (asks
/// first), and how to add someone. The list re-reads when a favorite is
/// saved or removed anywhere, and when the app comes back.
class FavoriteDriversScreen extends StatefulWidget {
  const FavoriteDriversScreen({super.key, this.loader, this.remover});

  /// Test seams. Default to the server.
  final Future<List<FavoriteDriver>?> Function()? loader;
  final Future<bool> Function(int driverId)? remover;

  @override
  State<FavoriteDriversScreen> createState() => _FavoriteDriversScreenState();
}

class _FavoriteDriversScreenState extends State<FavoriteDriversScreen>
    with WidgetsBindingObserver {
  List<FavoriteDriver>? _list;
  bool _failed = false;
  bool _loading = false;
  final Set<int> _removing = {};

  @override
  void initState() {
    super.initState();
    // The last list this session read paints first; the server follows.
    if (widget.loader == null) _list = FavoriteDriversService.cached;
    WidgetsBinding.instance.addObserver(this);
    FavoriteDriversService.changed.addListener(_onChanged);
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FavoriteDriversService.changed.removeListener(_onChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load());
  }

  void _onChanged() => unawaited(_load());

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    List<FavoriteDriver>? fresh;
    try {
      fresh = await (widget.loader ?? FavoriteDriversService.list)();
    } catch (e) {
      debugPrint('[FavoriteDriversScreen] load failed: $e');
    } finally {
      _loading = false;
    }
    if (!mounted) return;
    setState(() {
      if (fresh != null) _list = fresh;
      _failed = fresh == null && _list == null;
    });
  }

  Future<void> _remove(FavoriteDriver d) async {
    final s = S.of(context);
    final name = d.shortFirst;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: neuSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          s.favRemoveAsk(name),
          style: const TextStyle(
              color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
        ),
        content: Text(
          s.favRemoveBody(name),
          style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: 14,
              height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.maybeOf(ctx)?.pop(false),
            child: Text(s.cancel,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.7))),
          ),
          TextButton(
            key: const ValueKey('favorite-remove-confirm'),
            onPressed: () => Navigator.maybeOf(ctx)?.pop(true),
            child: Text(s.favRemove,
                style: const TextStyle(
                    color: Color(0xFFFF6B6B), fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _removing.add(d.driverId));
    bool done = false;
    try {
      done = await (widget.remover ?? FavoriteDriversService.remove)(d.driverId);
    } catch (e) {
      debugPrint('[FavoriteDriversScreen] remove failed: $e');
    }
    if (!mounted) return;
    setState(() {
      _removing.remove(d.driverId);
      if (done) {
        _list = _list?.where((x) => x.driverId != d.driverId).toList();
      }
    });
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.showSnackBar(SnackBar(
      content: Text(done ? s.favRemovedToast(name) : s.somethingWentWrong),
      duration: const Duration(seconds: 3),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final media = MediaQuery.of(context);
    final list = _list;
    final muted = Colors.white.withValues(alpha: 0.6);

    final children = <Widget>[
      Text(
        s.favDriversTitle,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 28,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
          height: 1.15,
        ),
      ),
      const SizedBox(height: 4),
      Text(s.favListSub, style: TextStyle(color: muted, fontSize: 14)),
      if (list == null && !_failed)
        const Padding(
          padding: EdgeInsets.only(top: 70),
          child: Center(
            child: SizedBox(
              width: 26,
              height: 26,
              child:
                  CircularProgressIndicator(color: kFavGold, strokeWidth: 2.4),
            ),
          ),
        )
      else if (list == null)
        Padding(
          padding: const EdgeInsets.only(top: 60),
          child: Column(
            children: [
              Text(s.favLoadError,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: muted, fontSize: 14.5)),
              const SizedBox(height: 14),
              _outlined(
                key: const ValueKey('favorites-retry'),
                label: s.retry,
                onTap: () {
                  setState(() => _failed = false);
                  unawaited(_load());
                },
              ),
            ],
          ),
        )
      else if (list.isEmpty) ...[
        Padding(
          key: const ValueKey('favorites-empty'),
          padding: const EdgeInsets.fromLTRB(8, 44, 8, 8),
          child: Column(
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: neuBox(radius: 22, pressed: true),
                child: const Icon(Icons.favorite_border_rounded,
                    color: kFavGold, size: 30),
              ),
              const SizedBox(height: 16),
              Text(
                s.favEmptyTitle,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 6),
              Text(
                s.favEmptyBody,
                textAlign: TextAlign.center,
                style: TextStyle(color: muted, fontSize: 14, height: 1.4),
              ),
            ],
          ),
        ),
      ] else ...[
        for (final d in list)
          Padding(
            key: ValueKey('favorite-card-${d.driverId}'),
            padding: const EdgeInsets.only(top: 12),
            child: _card(s, d),
          ),
        const SizedBox(height: 12),
        _HintCard(text: s.favHint),
      ],
    ];

    return Scaffold(
      backgroundColor: neuBase,
      body: Stack(
        children: [
          Positioned.fill(
            child: RefreshIndicator(
              color: kFavGold,
              backgroundColor: neuSurface,
              edgeOffset: media.padding.top + 56,
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics()),
                padding: EdgeInsets.fromLTRB(
                    22, media.padding.top + 70, 22, media.padding.bottom + 28),
                children: children,
              ),
            ),
          ),
          Positioned(
            left: 18,
            top: media.padding.top + 10,
            child: Semantics(
              button: true,
              label: MaterialLocalizations.of(context).backButtonTooltip,
              child: GestureDetector(
                key: const ValueKey('favorites-back'),
                onTap: () => Navigator.maybeOf(context)?.maybePop(),
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: neuPressed,
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.5),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: const Icon(Icons.arrow_back_rounded,
                      color: Colors.white, size: 20),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _card(S s, FavoriteDriver d) {
    final muted =
        TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 13);
    final car = [d.shortCarLine(es: s.isSpanish), s.favTierName(d.vehicleType)]
        .where((p) => p.isNotEmpty)
        .join(' · ');
    final busy = _removing.contains(d.driverId);
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 200),
      opacity: busy ? 0.5 : 1,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: neuBox(radius: 20),
        child: Row(
          children: [
            FavoriteAvatar(name: d.name, photoUrl: d.photoUrl),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  FavNameLine(name: d.name, rating: d.rating),
                  if (car.isNotEmpty)
                    // Two lines on a narrow phone: the category at the end
                    // ("· Premium") must never be cut off.
                    Text(car,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: muted),
                  if (d.ridesTogether > 0)
                    Text(
                      s.favRidesAndLast(d.ridesTogether, d.lastRideAt),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: muted,
                    ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            _outlined(
              key: ValueKey('favorite-remove-${d.driverId}'),
              label: s.favRemove,
              onTap: busy ? null : () => _remove(d),
            ),
          ],
        ),
      ),
    );
  }

  Widget _outlined({
    required Key key,
    required String label,
    required VoidCallback? onTap,
  }) {
    return Semantics(
      button: true,
      child: GestureDetector(
        key: key,
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
          ),
          child: Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ),
    );
  }
}

/// The dashed card that says how a favorite is added.
class _HintCard extends StatelessWidget {
  const _HintCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _DashedBorder(
        color: Colors.white.withValues(alpha: 0.18),
        radius: 20,
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Text(
          text,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.6),
            fontSize: 13.5,
            height: 1.4,
          ),
        ),
      ),
    );
  }
}

class _DashedBorder extends CustomPainter {
  const _DashedBorder({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final path = Path()
      ..addRRect(RRect.fromRectAndRadius(
          Offset.zero & size, Radius.circular(radius)));
    const dash = 5.0;
    const gap = 4.0;
    for (final metric in path.computeMetrics()) {
      var at = 0.0;
      while (at < metric.length) {
        final end = (at + dash).clamp(0.0, metric.length).toDouble();
        canvas.drawPath(metric.extractPath(at, end), paint);
        at += dash + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBorder old) =>
      old.color != color || old.radius != radius;
}
