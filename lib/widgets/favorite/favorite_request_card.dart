import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/favorite_strings.dart';
import '../../services/favorite_drivers_service.dart';
import '../neu_style.dart';
import 'favorite_bits.dart';

/// A reservation's request for a favorite, kept fresh by itself (rule #93:
/// nothing needs reopening): it reads the server when it starts, whenever
/// [refreshOn] fires (the app's "a reservation changed" signal: push,
/// socket, coming back to the app), every 30 s while the favorite is being
/// asked, and it counts the minutes down on its own clock. Listeners hear
/// only real changes — a new state or a new minute.
class FavoriteRequestController extends ChangeNotifier {
  FavoriteRequestController({
    required this.tripId,
    this.refreshOn,
    this.loader,
    this.switcher,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final int tripId;
  final Listenable? refreshOn;

  /// Test seams; the server by default.
  final Future<FavoriteRequestView?> Function(int tripId)? loader;
  final Future<FavoriteRequestView?> Function(int tripId)? switcher;
  final DateTime Function() _clock;

  FavoriteRequestView? _view;
  Timer? _tick;
  Timer? _poll;
  int? _shownMinutes;
  bool _switching = false;
  bool _refreshing = false;
  bool _disposed = false;
  bool _started = false;

  FavoriteRequestView? get view => _view;
  bool get switching => _switching;

  /// The favorite is being asked and nobody has the reservation yet.
  bool get asking => _view?.asking ?? false;

  /// Whole minutes left of the favorite's time alone; null = no clock
  /// (asked together with everyone, or the clock has not started).
  int? get minutesLeft => _view?.state == FavoriteRequestState.waiting
      ? _view?.minutesLeft(_clock())
      : null;

  void start() {
    if (_started || _disposed) return;
    _started = true;
    refreshOn?.addListener(_onSignal);
    unawaited(refresh());
  }

  void _onSignal() => unawaited(refresh());

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> refresh() async {
    if (_disposed || _refreshing) return;
    _refreshing = true;
    FavoriteRequestView? fresh;
    try {
      fresh = await (loader ?? FavoriteDriversService.requestOf)(tripId);
    } catch (e) {
      debugPrint('[FavoriteRequest] read failed for trip $tripId: $e');
    } finally {
      _refreshing = false;
    }
    if (_disposed || fresh == null) return; // no answer: keep what is shown
    _apply(fresh);
  }

  void _apply(FavoriteRequestView fresh) {
    _view = fresh;
    _shownMinutes = minutesLeft;
    _tick?.cancel();
    _poll?.cancel();
    _tick = null;
    _poll = null;
    if (fresh.asking) {
      if (fresh.state == FavoriteRequestState.waiting &&
          fresh.deadline != null) {
        _tick = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
      }
      _poll = Timer.periodic(
          const Duration(seconds: 30), (_) => unawaited(refresh()));
    }
    _notify();
  }

  void _onTick() {
    final m = minutesLeft;
    if (m != _shownMinutes) {
      _shownMinutes = m;
      _notify();
    }
    // Time is up: the server opens it within its next minute — ask sooner
    // than the 30 s poll so the page follows.
    final d = _view?.deadline;
    if (d != null && !_clock().isBefore(d)) {
      _tick?.cancel();
      _tick = Timer.periodic(
          const Duration(seconds: 10), (_) => unawaited(refresh()));
    }
  }

  /// "Cambiar a cualquier conductor". False = it could not be changed.
  Future<bool> switchToAny() async {
    if (_switching || _disposed) return false;
    _switching = true;
    _notify();
    FavoriteRequestView? fresh;
    try {
      fresh = await (switcher ?? FavoriteDriversService.switchToAny)(tripId);
    } catch (e) {
      debugPrint('[FavoriteRequest] switch failed for trip $tripId: $e');
    }
    _switching = false;
    if (_disposed) return false;
    if (fresh == null) {
      _notify();
      return false;
    }
    _apply(fresh);
    return true;
  }

  @override
  void dispose() {
    _disposed = true;
    _tick?.cancel();
    _poll?.cancel();
    refreshOn?.removeListener(_onSignal);
    super.dispose();
  }
}

/// On the rider's reservation page, in the "who is coming" place, while
/// the favorite is being asked (owner 2026-12-26): "Pediste a Carlos M." /
/// "● Esperando que confirme · le quedan 24 min" / "Si Carlos no puede,
/// buscamos otro conductor y te avisamos." and "Cambiar a cualquier
/// conductor".
class FavoriteRequestCard extends StatelessWidget {
  const FavoriteRequestCard({
    super.key,
    required this.view,
    required this.minutes,
    this.busy = false,
    this.onSwitch,
    this.breath,
  });

  final FavoriteRequestView view;

  /// Minutes left; null = no clock to show.
  final int? minutes;
  final bool busy;
  final VoidCallback? onSwitch;

  /// The page's breathing animation for the gold dot; still without it.
  final Animation<double>? breath;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final d = view.driver;
    final name = d?.name ?? '';
    final first = d?.shortFirst ?? '';
    final waiting = view.state == FavoriteRequestState.waiting;
    final line = waiting ? s.favWaiting(minutes) : s.favOpenLine;
    final muted = Colors.white.withValues(alpha: 0.6);
    final ground =
        Color.alphaBlend(kFavGold.withValues(alpha: 0.06), neuBase);

    Widget dot = Container(
      width: 8,
      height: 8,
      decoration: const BoxDecoration(color: kFavGold, shape: BoxShape.circle),
    );
    final b = breath;
    if (b != null) {
      final still = dot;
      dot = AnimatedBuilder(
        animation: b,
        builder: (_, child) {
          final moving = b.status == AnimationStatus.forward ||
              b.status == AnimationStatus.reverse;
          return Opacity(
              opacity: 0.4 + 0.6 * (moving ? b.value : 1.0), child: child);
        },
        child: still,
      );
    }

    return Container(
      key: const ValueKey('favorite-request-card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ground,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: kFavGold.withValues(alpha: 0.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              FavoriteAvatar(
                  name: name, photoUrl: d?.photoUrl, ground: ground),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      s.favRequested(name),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(top: 5, right: 6),
                          child: dot,
                        ),
                        Expanded(
                          child: Text(
                            line,
                            key: const ValueKey('favorite-request-line'),
                            style: TextStyle(
                                color: muted, fontSize: 13, height: 1.3),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FavoriteAskedFooter(name: first, busy: busy, onSwitch: onSwitch),
        ],
      ),
    );
  }
}

/// "Si Carlos no puede, buscamos otro conductor y te avisamos." and the
/// "Cambiar a cualquier conductor" control. Inside [FavoriteRequestCard],
/// and on its own under the VIP page's gold card.
class FavoriteAskedFooter extends StatelessWidget {
  const FavoriteAskedFooter({
    super.key,
    required this.name,
    this.busy = false,
    this.onSwitch,
    this.compact = false,
  });

  /// The favorite's first name.
  final String name;
  final bool busy;
  final VoidCallback? onSwitch;

  /// Only the control, as a gold text link (the VIP page says the note
  /// inside its gold card and has no room for a second box).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    if (compact) {
      return Semantics(
        button: true,
        child: GestureDetector(
          key: const ValueKey('favorite-switch-any'),
          behavior: HitTestBehavior.opaque,
          onTap: busy ? null : onSwitch,
          child: SizedBox(
            height: 36,
            child: Center(
              child: busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: kFavGold),
                    )
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        s.favSwitchAny,
                        maxLines: 1,
                        style: const TextStyle(
                          color: kFavGold,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
            ),
          ),
        ),
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          s.favIfCannot(name),
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.6),
            fontSize: 12.5,
            height: 1.35,
          ),
        ),
        if (onSwitch != null) ...[
          const SizedBox(height: 10),
          Semantics(
            button: true,
            child: GestureDetector(
              key: const ValueKey('favorite-switch-any'),
              behavior: HitTestBehavior.opaque,
              onTap: busy ? null : onSwitch,
              child: Container(
                height: 40,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(13),
                  border:
                      Border.all(color: Colors.white.withValues(alpha: 0.16)),
                ),
                child: busy
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: kFavGold),
                      )
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          s.favSwitchAny,
                          maxLines: 1,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// [FavoriteRequestCard] fed by its controller: it redraws by itself when
/// a minute passes or the state changes — the page around it does not have
/// to rebuild. Draws [orElse] when no favorite is being asked.
class FavoriteRequestPanel extends StatelessWidget {
  const FavoriteRequestPanel({
    super.key,
    required this.controller,
    required this.orElse,
    this.showCard = true,
    this.onSwitch,
    this.breath,
  });

  final FavoriteRequestController? controller;

  /// What the page shows when there is no card ("Buscando conductor", the
  /// driver who took it).
  final WidgetBuilder orElse;

  /// The page's own condition (no driver on the reservation yet).
  final bool showCard;
  final VoidCallback? onSwitch;
  final Animation<double>? breath;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c == null) return orElse(context);
    return ListenableBuilder(
      listenable: c,
      builder: (context, _) {
        final v = c.view;
        final card = showCard && v != null && v.asking && v.driver != null;
        return AnimatedSize(
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: card
              ? FavoriteRequestCard(
                  view: v,
                  minutes: c.minutesLeft,
                  busy: c.switching,
                  onSwitch: onSwitch,
                  breath: breath,
                )
              : orElse(context),
        );
      },
    );
  }
}

/// Asks before "Cambiar a cualquier conductor". True = change it.
Future<bool> confirmSwitchToAnyDriver(BuildContext context, String name) async {
  final s = S.of(context);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: neuSurface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: Text(
        s.favSwitchAskTitle,
        style: const TextStyle(
            color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
      ),
      content: Text(
        s.favSwitchAskBody(name),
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
          key: const ValueKey('favorite-switch-confirm'),
          onPressed: () => Navigator.maybeOf(ctx)?.pop(true),
          child: Text(s.favSwitchConfirm,
              style: const TextStyle(
                  color: kFavGold, fontWeight: FontWeight.w800)),
        ),
      ],
    ),
  );
  return ok == true;
}
