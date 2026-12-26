import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/favorite_strings.dart';
import '../../services/favorite_drivers_service.dart';
import '../neu_style.dart';
import 'favorite_bits.dart';

/// The driver's side of a favorite request (owner 2026-12-26): a rider
/// asked for THIS driver. The reservations board marks that card with
/// `favorite_request: true` (only for the requested driver), and while the
/// driver has it alone, `favorite_until` / `favorite_seconds_left`.

/// How much taller the floating reservation card is with the favorite's
/// pill, its note and "No puedo ese día" — the map frames the route above.
const double kFavoriteCardExtra = 124;

bool isFavoriteRequest(Map<String, dynamic> trip) =>
    trip['favorite_request'] == true;

/// The end of the driver's time alone, on THIS phone's clock.
///
/// The server sends the seconds left with every poll — a number that
/// changes each time, which would make the board look "new" every 15 s and
/// redraw the whole map. So the first answer for a trip fixes its deadline
/// (now + seconds left: a phone with the wrong time still counts right),
/// later answers only move it when the server's clock really disagrees,
/// and the changing number is taken out of the card.
class FavoriteDeadlines {
  FavoriteDeadlines._();

  static final Map<int, int> _deadlineMs = {};

  /// Rewrites each favorite card in [trips] in place: `favorite_deadline_ms`
  /// (stable) instead of `favorite_seconds_left` (changing).
  static void settle(List<Map<String, dynamic>> trips, {DateTime? now}) {
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final seen = <int>{};
    for (final t in trips) {
      if (!isFavoriteRequest(t)) continue;
      final id = (t['id'] as num?)?.toInt();
      final secs = (t.remove('favorite_seconds_left') as num?)?.toInt();
      if (id == null) continue;
      seen.add(id);
      if (secs == null) {
        _deadlineMs.remove(id);
        t.remove('favorite_deadline_ms');
        continue;
      }
      final fresh = nowMs + secs * 1000;
      final known = _deadlineMs[id];
      // Within a poll's jitter the first answer stands.
      final ms = known != null && (known - fresh).abs() <= 90 * 1000
          ? known
          : fresh;
      _deadlineMs[id] = ms;
      t['favorite_deadline_ms'] = ms;
    }
    _deadlineMs.removeWhere((id, _) => !seen.contains(id));
  }

  /// Whole minutes left for [trip] (rounded up); null = no clock: other
  /// drivers see it too.
  static int? minutesLeft(Map<String, dynamic> trip, DateTime now) {
    final ms = (trip['favorite_deadline_ms'] as num?)?.toInt();
    if (ms == null) return null;
    final secs = (ms - now.millisecondsSinceEpoch) ~/ 1000;
    if (secs <= 0) return 0;
    return (secs / 60).ceil();
  }

  @visibleForTesting
  static void resetForTest() => _deadlineMs.clear();
}

/// The gold filled pill: "♥ TE ELIGIÓ COMO FAVORITO".
class FavoritePickedYouPill extends StatelessWidget {
  const FavoritePickedYouPill({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('favorite-picked-you'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
      decoration: BoxDecoration(
        color: kFavGold,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.favorite_rounded, size: 12, color: kFavInk),
          const SizedBox(width: 6),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                S.of(context).favPickedYou,
                maxLines: 1,
                style: const TextStyle(
                  color: kFavInk,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.55,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Under the rider on the card: "14 viajes contigo" and "Tienes 24 min
/// para tomarla. Después pasa a otros conductores." The minutes count
/// down on their own tick — nothing outside has to rebuild the card.
class FavoriteDriverNote extends StatefulWidget {
  const FavoriteDriverNote({super.key, required this.trip, this.clock});

  /// One card of `/scheduled-trips/available`, after
  /// [FavoriteDeadlines.settle].
  final Map<String, dynamic> trip;

  /// Test seam for the clock.
  final DateTime Function()? clock;

  @override
  State<FavoriteDriverNote> createState() => _FavoriteDriverNoteState();
}

class _FavoriteDriverNoteState extends State<FavoriteDriverNote> {
  Timer? _tick;
  int? _minutes;

  DateTime get _now => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    _minutes = FavoriteDeadlines.minutesLeft(widget.trip, _now);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  @override
  void didUpdateWidget(covariant FavoriteDriverNote old) {
    super.didUpdateWidget(old);
    _minutes = FavoriteDeadlines.minutesLeft(widget.trip, _now);
  }

  void _onTick() {
    final m = FavoriteDeadlines.minutesLeft(widget.trip, _now);
    if (m != _minutes && mounted) setState(() => _minutes = m);
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final rides = (widget.trip['rides_together'] as num?)?.toInt() ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (rides > 0)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              s.favRidesWithYou(rides),
              key: const ValueKey('favorite-rides-together'),
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.85),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        Text(
          s.favDriverDeadline(_minutes),
          key: const ValueKey('favorite-driver-deadline'),
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.6),
            fontSize: 12.5,
            height: 1.35,
          ),
        ),
      ],
    );
  }
}

/// The text action under Reservar: "No puedo ese día". Asks first; then
/// the reservation goes to the other drivers and leaves this driver's
/// board ([onDeclined]).
class FavoriteDeclineAction extends StatefulWidget {
  const FavoriteDeclineAction({
    super.key,
    required this.tripId,
    required this.onDeclined,
    this.decline,
  });

  final int tripId;
  final VoidCallback onDeclined;

  /// Test seam. Defaults to the server.
  final Future<bool> Function(int tripId)? decline;

  @override
  State<FavoriteDeclineAction> createState() => _FavoriteDeclineActionState();
}

class _FavoriteDeclineActionState extends State<FavoriteDeclineAction> {
  bool _busy = false;

  Future<void> _tap() async {
    if (_busy) return;
    final s = S.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: neuSurface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          s.favDeclineAskTitle,
          style: const TextStyle(
              color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
        ),
        content: Text(
          s.favDeclineAskBody,
          style: TextStyle(
              color: Colors.white.withValues(alpha: 0.7),
              fontSize: 14,
              height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.maybeOf(ctx)?.pop(false),
            child: Text(s.favDeclineBack,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.7))),
          ),
          TextButton(
            key: const ValueKey('favorite-decline-confirm'),
            onPressed: () => Navigator.maybeOf(ctx)?.pop(true),
            child: Text(s.favDeclineConfirm,
                style: const TextStyle(
                    color: kFavGold, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    bool done = false;
    try {
      done = await (widget.decline ?? FavoriteDriversService.decline)(
          widget.tripId);
    } catch (e) {
      debugPrint('[FavoriteDecline] failed for trip ${widget.tripId}: $e');
    }
    if (!mounted) return;
    setState(() => _busy = false);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
      content: Text(done ? s.favDeclinedToast : s.favDeclineError),
      behavior: SnackBarBehavior.floating,
      duration: const Duration(seconds: 3),
    ));
    if (done) widget.onDeclined();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: GestureDetector(
        key: const ValueKey('favorite-decline'),
        behavior: HitTestBehavior.opaque,
        onTap: _tap,
        child: Container(
          height: 40,
          margin: const EdgeInsets.only(top: 6),
          padding: const EdgeInsets.symmetric(horizontal: 18),
          // Over the map: its own dark ground, or the words are lost — a
          // capsule as wide as its words, never a second bar.
          decoration: BoxDecoration(
            color: const Color(0xD90B0B0F),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Center(
            widthFactor: 1,
            child: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Colors.white70),
                )
              : Text(
                  S.of(context).favCannotThatDay,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.8),
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    decoration: TextDecoration.underline,
                    decorationColor: Colors.white.withValues(alpha: 0.35),
                  ),
                ),
          ),
        ),
      ),
    );
  }
}
