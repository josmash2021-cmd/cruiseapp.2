import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/nav_strings.dart';
import '../../map/speed_limits.dart';
import '../../widgets/smooth_reveal.dart' show kNavGold;

/// Red of the speed over the limit.
const Color kSpeedingRed = Color(0xFFFF5A5F);

const Color _navy = Color(0xFF0A1128);

/// The navigation's speed card (owner 2026-12-11, option 1 "Una sola
/// pieza" of https://claude.ai/artifact/DAQTGFCArLRANJXrvfptfu): the posted
/// limit in white on top and the driver's speed below, ONE card.
///
/// No limit known = just the speed box, as always. When a limit becomes
/// known the white part grows up out of the box (and its number fades in);
/// when it is gone again it folds back down into the box along the very
/// same path — everything that appears leaves the way it came. A new limit
/// while it is open (35 → 30) swaps the number in place. More than 2 mph
/// over turns the speed half red.
class NavSpeedCard extends StatefulWidget {
  const NavSpeedCard({
    super.key,
    required this.mph,
    required this.limit,
    this.stale = false,
  });

  /// The driver's speed, rounded.
  final int mph;

  /// The posted limit where the car is; null = unknown (no white part).
  final int? limit;

  /// The speed is not measured any more ("–").
  final bool stale;

  /// How long the white part takes to open (and to fold away).
  static const Duration revealDuration = Duration(milliseconds: 340);

  /// How long a new number takes to replace the old one.
  static const Duration swapDuration = Duration(milliseconds: 260);

  @override
  State<NavSpeedCard> createState() => _NavSpeedCardState();
}

class _NavSpeedCardState extends State<NavSpeedCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _open = AnimationController(
    vsync: this,
    duration: NavSpeedCard.revealDuration,
    value: widget.limit == null ? 0 : 1,
  );

  /// One curve both ways: closing plays the opening backwards.
  late final Animation<double> _t =
      CurvedAnimation(parent: _open, curve: Curves.easeOutCubic);

  /// The number on the white part — kept while it folds away, so it never
  /// goes blank before it is gone.
  late int? _shown = widget.limit;

  @override
  void didUpdateWidget(NavSpeedCard old) {
    super.didUpdateWidget(old);
    final limit = widget.limit;
    if (limit != null) {
      _shown = limit;
      _open.forward();
    } else {
      _open.reverse();
    }
  }

  @override
  void dispose() {
    _open.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final over = !widget.stale && SpeedLimits.speeding(widget.mph, widget.limit);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      width: 64,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: over
              ? kSpeedingRed.withValues(alpha: 0.85)
              : Colors.white.withValues(alpha: 0.12),
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.4),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // The limit, rising out of the speed box.
            AnimatedBuilder(
              animation: _t,
              builder: (context, child) => ClipRect(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  heightFactor: _t.value,
                  child: Opacity(
                    opacity: (_t.value * 1.4).clamp(0.0, 1.0),
                    child: child,
                  ),
                ),
              ),
              child: _shown == null ? const SizedBox(width: 64) : _limitPart(s, _shown!),
            ),
            // The speed.
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              width: 64,
              padding: const EdgeInsets.symmetric(vertical: 8),
              color: over
                  ? const Color(0xFF3A0D12).withValues(alpha: 0.96)
                  : _navy.withValues(alpha: 0.94),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    widget.stale ? '–' : '${widget.mph}',
                    // Gold (owner 2026-11-04); red over the limit.
                    style: TextStyle(
                      color: over ? kSpeedingRed : kNavGold,
                      fontSize: 22,
                      fontWeight: FontWeight.w800,
                      height: 1,
                    ),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'mph',
                    style: TextStyle(
                      color: Colors.white54,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _limitPart(S s, int limit) {
    return Semantics(
      label: s.speedLimitSemantics(limit),
      excludeSemantics: true,
      child: Container(
        key: const ValueKey('speed-limit-part'),
        width: 64,
        color: Colors.white,
        padding: const EdgeInsets.fromLTRB(2, 5, 2, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final l in s.speedLimitSignLines)
              Text(
                l,
                maxLines: 1,
                style: const TextStyle(
                  color: Color(0xFF5A5F6B),
                  fontSize: 7.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6,
                  height: 1.1,
                ),
              ),
            // 35 → 30: the new number comes up, the old one goes up and out.
            AnimatedSwitcher(
              duration: NavSpeedCard.swapDuration,
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.35),
                    end: Offset.zero,
                  ).animate(anim),
                  child: child,
                ),
              ),
              child: Text(
                '$limit',
                key: ValueKey(limit),
                style: const TextStyle(
                  color: _navy,
                  fontSize: 22,
                  fontWeight: FontWeight.w800,
                  height: 1.05,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
