import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_localizations.dart';
import '../../services/api_service.dart';
import '../../services/haptic_service.dart';
import '../../services/notification_service.dart';
import '../../services/reservation_guide.dart';
import '../../services/scheduled_board_watcher.dart';
import '../../utils/friendly_load_error.dart';
import '../../utils/server_time.dart';
import '../../widgets/neu_style.dart';
import 'reservation_detail_page.dart';
import 'reservation_live_cards.dart';
import 'scheduled_ride_details_screen.dart';

const _kGold = Color(0xFFE8C547);
const _kFade = Duration(milliseconds: 420);
const _kNoteHiddenKey = 'my_res_note_hidden';

/// The rows "Mis Reservas" lists, in pickup order — also what the
/// reservations map counts in "Tus viajes (N)", so the two never disagree.
/// Held by this driver (claimed, or confirmed and on the way), not more
/// than 2 h past, and a real reservation: a web booking "for now" also
/// carries scheduled_at, so only one booked at least 3 minutes ahead counts
/// (same rule as the trip screen).
List<Map<String, dynamic>> myReservationRows(
    List<Map<String, dynamic>> all, DateTime now) {
  const held = {'scheduled_accepted', 'scheduled_active', 'driver_en_route'};
  return all.where((t) {
    final st = (t['status'] ?? '').toString();
    final at = parseServerTime(t['scheduled_at']);
    if (!held.contains(st) || at == null) return false;
    final created = parseServerTime(t['created_at']);
    if (created != null && at.isBefore(created.add(const Duration(minutes: 3)))) {
      return false;
    }
    return at.isAfter(now.subtract(const Duration(hours: 2)));
  }).toList()
    ..sort((a, b) => parseServerTime(a['scheduled_at'])!
        .compareTo(parseServerTime(b['scheduled_at'])!));
}

/// The driver's own reserved rides: one card per reservation, by time
/// (owner-approved drawing 2026-11-03; the card itself redrawn 2026-12-26,
/// drawing res.html — MyReservationCard): when it is and how long is left,
/// pickup and drop-off, stops, the rider, the category and the pay, and
/// its four steps on one rail (taken, be online by, the offer to leave,
/// the pickup) with the server's times. "Ver detalles" opens the
/// reservation's glass page (cancel lives there); a ride already confirmed
/// (EN CAMINO) goes to the pickup instead. Taking new reservations is the
/// map's job.
class MyReservationsPage extends StatefulWidget {
  const MyReservationsPage({super.key});

  @override
  State<MyReservationsPage> createState() => _MyReservationsPageState();
}

class _MyReservationsPageState extends State<MyReservationsPage>
    with WidgetsBindingObserver {
  List<Map<String, dynamic>> _trips = [];
  bool _loading = true;
  bool _fetching = false;
  bool _reloadQueued = false;
  String? _error;
  bool _noteHidden = false;

  /// Reservations that just left (released, cancelled, reassigned): they
  /// fade out, quietly, before the list closes over them.
  final Set<Object?> _leaving = {};
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NotificationService.scheduledRideRefreshNotifier.addListener(_onBoard);
    // "Conéctate antes de…" follows his distance, read again every minute.
    ReservationGuide.watch();
    ReservationGuide.changed.addListener(_onGuide);
    // Live board: a change anywhere refreshes this page at once.
    ScheduledBoardWatcher.acquire();
    // "en 3 h 25 min" keeps counting.
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
    unawaited(_restoreNote());
    unawaited(_load());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    NotificationService.scheduledRideRefreshNotifier.removeListener(_onBoard);
    ReservationGuide.changed.removeListener(_onGuide);
    ReservationGuide.unwatch();
    ScheduledBoardWatcher.release();
    _clock?.cancel();
    super.dispose();
  }

  void _onBoard() => unawaited(_load());

  void _onGuide() {
    if (mounted) setState(() {});
  }

  /// Back from the background: the live board signal may have been asleep
  /// (or its listener dropped) — read the list again.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      debugPrint('[MyReservations] resumed — reloading');
      unawaited(_load());
    }
  }

  Future<void> _restoreNote() async {
    try {
      final p = await SharedPreferences.getInstance();
      if (mounted && p.getBool(_kNoteHiddenKey) == true) {
        setState(() => _noteHidden = true);
      }
    } catch (_) {}
  }

  Future<void> _hideNote() async {
    setState(() => _noteHidden = true);
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_kNoteHiddenKey, true);
    } catch (_) {}
  }

  Future<void> _load() async {
    if (_fetching) {
      // A refresh asked for mid-load (a cancel, the live board) must not
      // be dropped: it runs once this one ends.
      _reloadQueued = true;
      return;
    }
    _fetching = true;
    try {
      final uid = await ApiService.getCurrentUserId();
      if (uid == null) {
        if (mounted) setState(() => _loading = false);
        return;
      }
      final all = await ApiService.getDriverScheduledTrips(uid);
      if (!mounted) return;
      final fresh = myReservationRows(all, DateTime.now());
      final ids = fresh.map((t) => t['id']).toSet();
      final gone = _trips.where((t) => !ids.contains(t['id'])).toList();
      setState(() {
        _error = null; // data arrived
        _loading = false;
        // One that came back is no longer on its way out.
        _leaving.removeAll(ids);
        if (gone.isEmpty) {
          _trips = fresh;
        } else {
          // Keep the vanished ones a moment, fading, then close the gap.
          _leaving.addAll(gone.map((t) => t['id']));
          _trips = [...fresh, ...gone]..sort((a, b) =>
              parseServerTime(a['scheduled_at'])!
                  .compareTo(parseServerTime(b['scheduled_at'])!));
        }
      });
      if (gone.isNotEmpty) {
        Future.delayed(_kFade, () {
          if (!mounted) return;
          // Only the ones still leaving: a later load may have brought one
          // back, or added new ones this load never saw.
          final drop = gone.map((t) => t['id']).where(_leaving.contains).toSet();
          setState(() {
            _trips = _trips.where((t) => !drop.contains(t['id'])).toList();
            _leaving.removeAll(drop);
          });
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (_trips.isEmpty) _error = friendlyLoadError(context, e);
      });
    } finally {
      _fetching = false;
      if (_reloadQueued && mounted) {
        _reloadQueued = false;
        unawaited(_load());
      }
    }
  }

  static int _stopCount(Object? raw) {
    try {
      final list = raw is String ? jsonDecode(raw) : raw;
      return list is List ? list.length : 0;
    } catch (_) {
      return 0;
    }
  }

  // ── Actions ──

  void _openDetails(Map<String, dynamic> trip) {
    HapticService.selectionClick();
    unawaited(showReservationDetail(context, trip, onCancelled: _load));
  }

  Future<void> _navigate(Map<String, dynamic> trip) async {
    HapticService.selectionClick();
    final at = parseServerTime(trip['scheduled_at']);
    final minutes =
        at == null ? 0.0 : at.difference(DateTime.now()).inSeconds / 60.0;
    await Navigator.maybeOf(context)?.push(PageRouteBuilder<String>(
      pageBuilder: (_, __, ___) =>
          ScheduledRideDetailsScreen(trip: trip, minutesUntil: minutes),
      transitionsBuilder: (_, anim, __, child) =>
          FadeTransition(opacity: anim, child: child),
      transitionDuration: _kFade,
    ));
    if (mounted) unawaited(_load());
  }

  // ── Build ──

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final isEs = Localizations.localeOf(context).languageCode == 'es';
    final bottom = MediaQuery.of(context).padding.bottom;
    return Scaffold(
      backgroundColor: neuBase,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(
                children: [
                  _squareButton(
                    key: const ValueKey('my-res-back'),
                    icon: Icons.chevron_left_rounded,
                    onTap: () => Navigator.maybeOf(context)?.maybePop(),
                  ),
                  Expanded(
                    child: Text(
                      s.scheduledRidesTitle,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  _squareButton(
                    key: const ValueKey('my-res-refresh'),
                    icon: Icons.refresh_rounded,
                    onTap: () {
                      HapticService.selectionClick();
                      unawaited(_load());
                    },
                  ),
                ],
              ),
            ),
            Expanded(child: _body(s, isEs, bottom)),
          ],
        ),
      ),
    );
  }

  Widget _squareButton({
    required Key key,
    required IconData icon,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      key: key,
      onTap: onTap,
      child: Container(
        width: 44,
        height: 44,
        decoration: neuBox(radius: 12),
        child: Icon(icon, color: Colors.white.withValues(alpha: 0.85)),
      ),
    );
  }

  Widget _body(S s, bool isEs, double bottom) {
    if (_loading && _trips.isEmpty) {
      return const Center(
        child: CircularProgressIndicator(color: _kGold, strokeWidth: 2.5),
      );
    }
    if (_error != null && _trips.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Text(_error!,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.6), fontSize: 14)),
        ),
      );
    }
    if (_trips.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.event_available_rounded,
                  color: _kGold, size: 40),
              const SizedBox(height: 16),
              Text(s.noUpcomingRides,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(s.scheduledRidesAssigned,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.45),
                      fontSize: 13,
                      height: 1.5)),
            ],
          ),
        ),
      );
    }
    return RefreshIndicator(
      color: _kGold,
      backgroundColor: neuSurface,
      onRefresh: _load,
      child: ListView(
        key: const ValueKey('my-res-list'),
        padding: EdgeInsets.fromLTRB(16, 10, 16, bottom + 28),
        children: [
          if (!_noteHidden) _note(s),
          for (final t in _trips)
            AnimatedOpacity(
              key: ValueKey('my-res-card-${t['id']}'),
              opacity: _leaving.contains(t['id']) ? 0 : 1,
              duration: const Duration(milliseconds: 420),
              curve: Curves.easeOut,
              child: _card(t),
            ),
          _endNote(s),
        ],
      ),
    );
  }

  Widget _note(S s) {
    return Container(
      key: const ValueKey('my-res-note'),
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        color: Colors.white.withValues(alpha: 0.07),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded,
              color: Colors.white.withValues(alpha: 0.85), size: 22),
          const SizedBox(width: 10),
          Expanded(
            child: Text(s.myResNote,
                style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.88),
                    fontSize: 14,
                    height: 1.4)),
          ),
          GestureDetector(
            key: const ValueKey('my-res-note-close'),
            onTap: _hideNote,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Icon(Icons.close_rounded,
                  color: Colors.white.withValues(alpha: 0.75), size: 20),
            ),
          ),
        ],
      ),
    );
  }

  Widget _endNote(S s) {
    return GestureDetector(
      key: const ValueKey('my-res-faq'),
      onTap: () {
        HapticService.selectionClick();
        unawaited(showReservationFaq(context));
      },
      child: Container(
        margin: const EdgeInsets.only(top: 14),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: Colors.white.withValues(alpha: 0.07),
        ),
        child: Row(
          children: [
            Icon(Icons.fact_check_outlined,
                color: Colors.white.withValues(alpha: 0.8), size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Text(s.myResEnd,
                  style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.88),
                      fontSize: 14.5)),
            ),
            Icon(Icons.chevron_right_rounded,
                color: Colors.white.withValues(alpha: 0.8)),
          ],
        ),
      ),
    );
  }

  /// One reservation: the card of the drawing (owner 2026-12-26) — when it
  /// is and how long is left, the ride, who rides and the pay, and its four
  /// steps on one rail. Its times are the server's and redraw themselves
  /// (MyReservationCard, reservation_live_cards.dart).
  Widget _card(Map<String, dynamic> t) {
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: MyReservationCard(
        trip: t,
        stops: _stopCount(t['stops']),
        onDetails: () => _openDetails(t),
        onNavigate: () => unawaited(_navigate(t)),
      ),
    );
  }
}
