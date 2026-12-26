import 'dart:async';
import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_database/firebase_database.dart';
import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/trip_end_strings.dart';
import '../../models/lat_lng.dart';
import '../../services/api_service.dart';
import '../../services/haptic_service.dart';
import '../../state/chained_ride_store.dart';
import '../../utils/offer_metrics.dart';
import '../../utils/trip_stops.dart';
import '../../widgets/receipt/receipt_parts.dart';
import 'driver_online_screen.dart';
import 'driver_trip_accept_screen.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  THE DRIVER'S END-OF-TRIP PAGE (owner 2026-12-25, option A of the drawing:
//  "modernicemos esa página pero sin que aparezca el monto").
//
//  The trip's route on top, "Viaje terminado", what the trip was (miles,
//  duration, arrival), pickup → drop-off with their hours, the rating with
//  its chips, and "Enviar y seguir" / "Omitir" pinned at the bottom.
//
//  NO MONEY on this page: no fare, no earnings, no tip.
//
//  Under 3 stars the chips give way to a note ("si colocan menos de 3
//  estrellas abre una nota para dejar un reporte"): it is required, and it
//  goes to the team as a report about that trip
//  (POST /trips/{id}/driver-report).
//
//  Where it goes next is what it always was: the chained ride booked
//  mid-trip, or back to the online map as a resume.
// ═══════════════════════════════════════════════════════════════════════════

const Color _kBg = Color(0xFF0A0D1A);
const Color _kGold = Color(0xFFE8C547);
const Color _kCard = Color(0xFF141826);
const Color _kError = Color(0xFFFF8A7A);

/// The streets under the route, as drawn: the dark map with its contrast
/// stretched, so the land stays deep navy and the streets and the place
/// names read (the receipt's tint, with more range and no veil over it).
/// Luminance → navy, as [kTierNavyStreets]; the last column is the offset.
const List<double> _kStreets = <double>[
  2.0 * 0.2126, 2.0 * 0.7152, 2.0 * 0.0722, 0, -36, //
  2.2 * 0.2126, 2.2 * 0.7152, 2.2 * 0.0722, 0, -36, //
  2.7 * 0.2126, 2.7 * 0.7152, 2.7 * 0.0722, 0, -26, //
  0, 0, 0, 1, 0,
];

/// Every line's height, as drawn (the font's own).
const double _kLine = 1.21;

/// The map's height, and where the header sits over its faded bottom.
const double _kMapH = 300;
const double _kHeaderTop = 232;

/// The most a report can say (the server's limit too).
const int kTripEndReportMaxChars = 500;

/// Fewer stars than this opens the report note.
const int kTripEndReportBelowStars = 3;

/// The chips, with the words the rating keeps for the team (Spanish, as
/// they always were) whatever language the page is in.
const List<(String, String)> _kTags = [
  ('on_time', 'Puntual'),
  ('friendly', 'Amable'),
  ('respect', 'Con respeto'),
  ('manners', 'Buen trato'),
];

/// What the driver left on the page.
@immutable
class TripEndFeedback {
  const TripEndFeedback({required this.stars, this.tags = const [], this.report});

  final int stars;

  /// The chips chosen (3 stars or more), in the team's words.
  final List<String> tags;

  /// What happened (1 or 2 stars), never empty when present.
  final String? report;
}

/// The space the pinned buttons keep under them.
///
/// Android's navigation bar is real and takes touches (rule 77d): the
/// buttons clear ALL of it plus a margin, never half. The drawing's 34 is
/// the floor everywhere. With the keyboard up there is no bar to clear.
double tripEndBottomInset({
  required double systemBottom,
  required bool android,
  bool keyboardOpen = false,
}) {
  if (keyboardOpen) return 12;
  return math.max(34, android ? systemBottom + 12 : systemBottom);
}

/// One line for a place: "NE 4th St, Hallandale Beach" — the country, the
/// state and the zip are the least useful words here. An airport or port
/// line ("MIA · Terminal E — Iberia") stays as it is.
String tripEndPlaceLine(String address) {
  final a = address.trim();
  if (a.isEmpty || a.contains(' — ')) return a;
  final parts = a.split(',').map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
  bool tail(String p) =>
      RegExp(r'^(USA|US|United States|Estados Unidos|EE\.? ?UU\.?)$', caseSensitive: false).hasMatch(p) ||
      RegExp(r'^[A-Z]{2}(\s+\d{5}(-\d{4})?)?$').hasMatch(p) ||
      RegExp(r'^\d{5}(-\d{4})?$').hasMatch(p);
  while (parts.length > 1 && tail(parts.last)) {
    parts.removeLast();
  }
  return parts.take(2).join(', ');
}

/// The whole minutes between two clock readings, as the page prints them
/// (8:12 → 8:42 is 30, whatever the seconds were). Null when it is not a
/// real stretch of time.
int? tripEndMinutes(DateTime? from, DateTime? to) {
  if (from == null || to == null) return null;
  DateTime floor(DateTime t) => DateTime(t.year, t.month, t.day, t.hour, t.minute);
  final m = floor(to).difference(floor(from)).inMinutes;
  // A trip that crosses a clock change, or bad data: no number is better
  // than a wrong one.
  if (m <= 0 || m > 4000) return null;
  return m;
}

/// Sends the driver's stars to the server and says whether they are kept.
///
/// [post] is the call itself (`POST /trips/{id}/driver-rating`). The page
/// opens the moment the trip ends, so the completion can still be on its
/// way: a `trip_not_finished` is asked once more after [retryAfter]. Any
/// other refusal, or no answer, is `false` — never thrown: the stars must
/// not hold the driver on this page.
Future<bool> sendTripEndStars(
  Future<({int status, String detail})> Function() post, {
  Duration retryAfter = const Duration(seconds: 2),
}) async {
  for (var attempt = 0; attempt < 2; attempt++) {
    try {
      final r = await post();
      if (r.status >= 200 && r.status < 300) return true;
      if (r.status == 409 && r.detail == 'trip_not_finished' && attempt == 0) {
        await Future<void>.delayed(retryAfter);
        continue;
      }
      debugPrint('[DriverRateRider] stars refused: ${r.status} ${r.detail}');
      return false;
    } catch (e) {
      debugPrint('[DriverRateRider] stars failed: $e');
      return false;
    }
  }
  return false;
}

class DriverRateRiderScreen extends StatefulWidget {
  const DriverRateRiderScreen({
    super.key,
    required this.tripId,
    required this.riderName,
    this.riderPhotoUrl = '',
    this.riderId,
    this.fare = 0,
    this.dropoffLat,
    this.dropoffLng,
    this.pickupLat,
    this.pickupLng,
    this.pickupAddress = '',
    this.dropoffAddress = '',
    this.stopLat,
    this.stopLng,
    this.endedAt,
    this.initialTrip,
    this.loadNetwork = true,
    this.sender,
    this.onLeave,
  });

  final int tripId;
  final String riderName;
  final String riderPhotoUrl;
  final int? riderId;

  /// Kept for the callers that pass it. Never shown: this page has no money.
  final double fare;

  final double? dropoffLat;
  final double? dropoffLng;

  /// The rest of the trip as the trip screen knows it, painted at once.
  final double? pickupLat;
  final double? pickupLng;
  final String pickupAddress;
  final String dropoffAddress;
  final double? stopLat;
  final double? stopLng;

  /// When the trip ended on this phone. Null = when this page opened.
  final DateTime? endedAt;

  /// The trip's facts already in hand (tests): GET /trips/{id}/fare-breakdown
  /// as the server sends it — painted at once and not asked again.
  final Map<String, dynamic>? initialTrip;

  /// Off in tests: no streets image, no route request, no photo, no trip read.
  final bool loadNetwork;

  /// Sends the feedback; true = it went (or there was nothing that had to
  /// arrive). Null = the real thing. Tests pass their own.
  final Future<bool> Function(TripEndFeedback feedback)? sender;

  /// What "leaving the page" does, instead of the real navigation (tests).
  final VoidCallback? onLeave;

  @override
  State<DriverRateRiderScreen> createState() => _DriverRateRiderScreenState();
}

class _DriverRateRiderScreenState extends State<DriverRateRiderScreen>
    with SingleTickerProviderStateMixin {
  int _stars = 0;
  final Set<String> _selectedTags = {};
  bool _submitting = false;

  /// True once a departure from this screen has been started.
  ///
  /// Three separate things call [_goOnline] — Enviar, Omitir, and the back
  /// gesture — and none of them knew about the others. Two firing together
  /// pushes two DriverOnlineScreens, and each one claims a map surface on
  /// its own timer.
  bool _leaving = false;

  late final AnimationController _fadeCtrl;
  late final Animation<double> _fadeAnim;

  // ── The report note (1 or 2 stars) ──
  final TextEditingController _noteCtrl = TextEditingController();
  final FocusNode _noteFocus = FocusNode();
  final ScrollController _scroll = ScrollController();

  /// What is wrong with the note, shown under it: nothing written, or it
  /// did not reach the server.
  String? _noteError;

  // ── The trip's facts ──
  Map<String, dynamic>? _raw;

  /// The trip read has said all it is going to say: what is still missing
  /// stays hidden instead of waiting.
  bool _settled = false;

  late final DateTime _endedAt;

  /// The map's ends, fixed the first time both are known — a second pair a
  /// hair away would buy a second streets image.
  LatLng? _mapPickup;
  LatLng? _mapDropoff;
  List<LatLng> _mapStops = const [];

  void _setState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  @override
  void initState() {
    super.initState();
    _endedAt = widget.endedAt ?? DateTime.now();
    _fadeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    )..forward();
    _fadeAnim = CurvedAnimation(parent: _fadeCtrl, curve: Curves.easeOut);
    // No map surface is claimed or released on this screen. The top is one
    // still image with the route painted over it, so there is nothing here
    // that another screen has to wait for.
    _raw = widget.initialTrip;
    _adoptMapEnds();
    if (_raw != null || !widget.loadNetwork) {
      _settled = true;
    } else {
      unawaited(_loadTrip());
    }
    _noteCtrl.addListener(_onNoteChanged);
    // The field's border turns gold while it is being written in.
    _noteFocus.addListener(_onNoteFocus);
  }

  void _onNoteFocus() => _setState(() {});

  @override
  void dispose() {
    _fadeCtrl.dispose();
    _noteCtrl.dispose();
    _noteFocus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // ── The trip's facts ──────────────────────────────────────────────────────

  /// GET /trips/{id}/fare-breakdown — the same call the driver's trip
  /// details make. This page reads the trip's miles, its pickup and drop-off
  /// hours (the pickup's own clock, rule 68), its stops; never its money.
  ///
  /// The page opens 1.5 s after the swipe and the completion travels at the
  /// same time, so the first answer can still be a trip in progress (no
  /// drop-off hour yet): asked again, twice at most.
  Future<void> _loadTrip() async {
    const waits = [Duration.zero, Duration(seconds: 3), Duration(seconds: 6)];
    for (var i = 0; i < waits.length; i++) {
      if (i > 0) await Future<void>.delayed(waits[i]);
      if (!mounted || _leaving) return;
      try {
        final data = await ApiService.getFareBreakdown(widget.tripId);
        if (!mounted) return;
        final ended = ReceiptData.fromBreakdown(data, es: true).dropoffAt != null;
        setState(() {
          _raw = data;
          _adoptMapEnds();
          if (ended) _settled = true;
        });
        if (ended) return;
      } catch (e) {
        debugPrint('[DriverRateRider] trip facts failed (try ${i + 1}): $e');
      }
    }
    _setState(() => _settled = true);
  }

  ReceiptData? get _data => _raw == null ? null : ReceiptData.fromBreakdown(_raw!, es: true);

  static LatLng? _ll(double? lat, double? lng) {
    if (lat == null || lng == null) return null;
    if (!lat.isFinite || !lng.isFinite || (lat == 0 && lng == 0)) return null;
    return LatLng(lat, lng);
  }

  void _adoptMapEnds() {
    if (_mapPickup != null && _mapDropoff != null) return;
    final d = _data;
    final pickup = _ll(widget.pickupLat, widget.pickupLng) ?? d?.pickup;
    final dropoff = _ll(widget.dropoffLat, widget.dropoffLng) ?? d?.dropoff;
    if (pickup == null || dropoff == null) return;
    _mapPickup = pickup;
    _mapDropoff = dropoff;
    final stop = _ll(widget.stopLat, widget.stopLng);
    _mapStops = stop != null ? [stop] : (d?.stops ?? const []);
  }

  static const _placeholderNames = {'rider', 'guest rider', 'guest', 'passenger', 'pasajero'};

  String get _firstName {
    final name = widget.riderName.trim();
    if (name.isEmpty || _placeholderNames.contains(name.toLowerCase())) return '';
    return name.split(RegExp(r'\s+')).first;
  }

  String get _initials {
    if (_firstName.isEmpty) return '';
    return widget.riderName
        .trim()
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .take(2)
        .map((p) => p.characters.first.toUpperCase())
        .join();
  }

  bool get _needsReport => _stars > 0 && _stars < kTripEndReportBelowStars;

  // ── Stars, chips, note ────────────────────────────────────────────────────

  void _pickStars(int n) {
    if (_submitting || _leaving) return;
    HapticService.lightImpact();
    final hadNote = _needsReport;
    setState(() {
      _stars = n;
      if (!_needsReport) _noteError = null;
    });
    if (hadNote && !_needsReport) _noteFocus.unfocus();
  }

  void _onNoteChanged() {
    // The complaint under the field goes as soon as there is something
    // written; the counter follows every letter.
    _setState(() {
      if (_noteError != null && _noteCtrl.text.trim().isNotEmpty) _noteError = null;
    });
  }

  /// The rating card has finished growing (the chips, or the note): bring
  /// its new part into view above the pinned buttons. On a small screen it
  /// opens below the fold, and nobody scrolls to look for something they do
  /// not know is there.
  void _revealCard() {
    if (!mounted || _stars == 0 || !_scroll.hasClients) return;
    // The card is the last thing on the page: its new part is in view when
    // the page is at its end.
    final end = _scroll.position.maxScrollExtent;
    if (end <= _scroll.position.pixels) return;
    _scroll.animateTo(
      end,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  }

  // ── Submit ────────────────────────────────────────────────────────────────

  Future<void> _submit() async {
    if (_submitting || _leaving || _stars == 0) return;
    final s = S.of(context);
    // The field counts what the driver sees as letters; the server counts
    // code points, and an emoji can be several. Cut to the server's count so
    // a full note is never refused for its length.
    var note = _noteCtrl.text.trim();
    if (note.runes.length > kTripEndReportMaxChars) {
      note = String.fromCharCodes(note.runes.take(kTripEndReportMaxChars)).trim();
    }
    if (_needsReport && note.isEmpty) {
      HapticService.lightImpact();
      setState(() => _noteError = s.tripEndReportRequired);
      _noteFocus.requestFocus();
      return;
    }
    setState(() {
      _submitting = true;
      _noteError = null;
    });
    HapticService.mediumImpact();

    final feedback = TripEndFeedback(
      stars: _stars,
      tags: _needsReport
          ? const []
          : [
              for (final (key, word) in _kTags)
                if (_selectedTags.contains(key)) word,
            ],
      report: _needsReport ? note : null,
    );
    var sent = false;
    try {
      sent = await (widget.sender ?? _send)(feedback);
    } catch (e) {
      debugPrint('[DriverRateRider] send failed: $e');
    }
    if (!mounted) return;
    if (!sent) {
      // Only a report can fail to go: the driver wrote it, so it is not
      // dropped in silence. They can try again, or skip.
      setState(() {
        _submitting = false;
        _noteError = s.tripEndReportFailed;
      });
      return;
    }
    _goOnline();
  }

  /// The report first — it is the part somebody has to read — and then the
  /// rating where it always went.
  Future<bool> _send(TripEndFeedback f) async {
    if (f.report != null && !await _sendReport(f)) return false;
    await _saveRating(f);
    return true;
  }

  Future<bool> _sendReport(TripEndFeedback f) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final r = await ApiService.reportTripRider(
          tripId: widget.tripId,
          stars: f.stars,
          text: f.report!,
        );
        if (r.status >= 200 && r.status < 300) return true;
        // It is there already (a second tap that got through).
        if (r.status == 409 && r.detail == 'already_reported') return true;
        // The completion is still on its way to the server: once more.
        if (r.status == 409 && r.detail == 'trip_not_finished' && attempt == 0) {
          await Future<void>.delayed(const Duration(seconds: 2));
          continue;
        }
        debugPrint('[DriverRateRider] report refused: ${r.status} ${r.detail}');
        return false;
      } catch (e) {
        debugPrint('[DriverRateRider] report failed: $e');
        return false;
      }
    }
    return false;
  }

  /// The places the rating is written, each on its own and none of them
  /// able to hold the driver here: a write that has not answered in 6 s is
  /// left behind. The first is where the stars are kept (every rating, 1 to
  /// 5): the rider's average on their page and in the app. The other three
  /// are the ones it has always made.
  Future<void> _saveRating(TripEndFeedback f) async {
    Future<void> guarded(String what, Future<void> Function() write) async {
      try {
        await write().timeout(const Duration(seconds: 6));
      } catch (e) {
        debugPrint('[DriverRateRider] $what failed: $e');
      }
    }

    final comment = f.report ?? (f.tags.isNotEmpty ? f.tags.join(', ') : null);
    await Future.wait([
      // The driver's own endpoint: the stars and the chips.
      guarded('driver rating', () async {
        await sendTripEndStars(
          () => ApiService.rateTripRider(tripId: widget.tripId, stars: f.stars, tags: f.tags),
        );
      }),
      // Backend SQL database (the rider's endpoint: refuses a driver since
      // 2026-10-24, kept for a server that still takes it).
      guarded('backend rating', () async {
        await ApiService.rateTrip(tripId: widget.tripId, stars: f.stars, comment: comment);
      }),
      // Firebase RTDB (realtime analytics).
      guarded('RTDB rating', () => FirebaseDatabase.instance.ref('ratings/riders').push().set({
            'stars': f.stars,
            'tags': f.tags,
            'tripId': widget.tripId,
            'timestamp': ServerValue.timestamp,
          })),
      // The Firestore trip document.
      guarded(
          'Firestore rating',
          () => FirebaseFirestore.instance.collection('trips').doc('sql_${widget.tripId}').update({
                'riderRating': f.stars,
                'riderRatedAt': FieldValue.serverTimestamp(),
              })),
    ]);
  }

  Future<void> _goOnline() async {
    if (_leaving) return;
    _leaving = true;
    FocusManager.instance.primaryFocus?.unfocus();

    // Nothing to hand over any more.
    //
    // This used to drop a live Mapbox surface here and wait for the teardown
    // to be confirmed, because DriverOnlineScreen mounts one of its own
    // about half a second after the push and two live surfaces close the app
    // on iOS. The top is an image now, so there is no surface, no handoff,
    // and no wait: the online screen's map is simply already there.
    await _fadeCtrl.reverse();
    if (!mounted) return;

    final leave = widget.onLeave;
    if (leave != null) {
      leave();
      return;
    }

    // A chained ride booked mid-trip starts NOW: straight into the next
    // pickup page, never through "Finding trips" (user spec 2026-08-09).
    if (ChainedRideStore.hasRide && await _startChainedTrip()) return;
    if (!mounted) return;

    // maybeOf (rule 26): after an await the page may already be on its way
    // out, and Navigator.of's `!` is a release-only crash.
    Navigator.maybeOf(context)?.pushAndRemoveUntil(
      PageRouteBuilder(
        pageBuilder: (_, anim, __) => DriverOnlineScreen(
          initialPos: (widget.dropoffLat != null && widget.dropoffLng != null)
              ? LatLng(widget.dropoffLat!, widget.dropoffLng!)
              : null,
          // Coming back from a trip is a RESUME, not a go-online: the
          // driver never went offline, so the "Go" chime must not fire
          // again (it did, every trip end — sounded like a fresh Go tap).
          resuming: true,
        ),
        transitionsBuilder: (_, anim, __, child) => FadeTransition(
          opacity: CurvedAnimation(parent: anim, curve: Curves.easeInOut),
          child: child,
        ),
        transitionDuration: const Duration(milliseconds: 400),
      ),
      (route) => false,
    );
  }

  /// The chained ride booked mid-trip, started straight into its pickup
  /// page. The offer payload already carries everything the page needs;
  /// getTrip is only a liveness check — the ride may have been reassigned
  /// or cancelled while this page was up, and starting a dead trip would
  /// strand the driver on a page that never advances.
  /// False → the caller falls back to the normal online screen.
  Future<bool> _startChainedTrip() async {
    final offer = ChainedRideStore.take();
    if (offer == null) return false;
    final tripId = (offer['trip_id'] as num?)?.toInt() ??
        (offer['id'] as num?)?.toInt();
    if (tripId == null) return false;
    try {
      final trip = await ApiService.getTrip(tripId);
      final status = trip['status']?.toString() ?? '';
      if (status.isEmpty || status == 'cancelled' || status == 'completed') {
        return false;
      }
    } catch (_) {
      return false;
    }
    if (!mounted) return true;

    double numOf(dynamic v) =>
        v is num ? v.toDouble() : double.tryParse('$v') ?? 0.0;
    final pickupLat = numOf(offer['pickup_lat']);
    final pickupLng = numOf(offer['pickup_lng']);
    if (pickupLat == 0 && pickupLng == 0) return false;
    final dropLat = numOf(offer['dropoff_lat']);
    final dropLng = numOf(offer['dropoff_lng']);
    final pickup = LatLng(pickupLat, pickupLng);
    // Where the last trip ended is where this one starts from.
    final driverPos = (widget.dropoffLat != null && widget.dropoffLng != null)
        ? LatLng(widget.dropoffLat!, widget.dropoffLng!)
        : pickup;
    final distKm = _havKm(driverPos, pickup);
    final eta = offerLegMinutes(km: distKm);

    final nav = Navigator.maybeOf(context);
    if (nav == null) return true;
    nav.pushAndRemoveUntil(
      PageRouteBuilder(
        pageBuilder: (_, anim, __) => DriverTripAcceptScreen(
          tripId: tripId,
          riderName: (offer['rider_name'] as String?) ?? 'Rider',
          riderPhotoUrl: (offer['rider_photo_url'] as String?) ?? '',
          riderRating: (offer['rider_rating'] as num?)?.toDouble() ?? 0.0,
          riderIsNew: offer['rider_is_new'] == true,
          riderId: (offer['rider_id'] as num?)?.toInt(),
          pickupLatLng: pickup,
          dropoffLatLng: LatLng(dropLat, dropLng),
          pickupAddress: (offer['pickup_address'] as String?) ?? '',
          dropoffAddress: (offer['dropoff_address'] as String?) ?? '',
          fare: (offer['driver_earnings'] as num?)?.toDouble() ??
              (offer['fare'] as num?)?.toDouble() ??
              0.0,
          vehicleType: (offer['vehicle_type'] as String?) ?? '',
          driverPos: driverPos,
          distToPickupKm: distKm,
          etaMinutes: eta,
          riderPhone: (offer['rider_phone'] as String?) ?? '',
          stopLatLng: parseTripStop(offer)?.point,
          stopLabel: parseTripStop(offer)?.label ?? '',
        ),
        transitionsBuilder: (_, anim, __, child) => FadeTransition(
          opacity: CurvedAnimation(parent: anim, curve: Curves.easeInOut),
          child: child,
        ),
        transitionDuration: const Duration(milliseconds: 400),
      ),
      (route) => false,
    );
    return true;
  }

  static double _havKm(LatLng a, LatLng b) {
    const r = 6371.0;
    final dLat = (b.latitude - a.latitude) * math.pi / 180;
    final dLng = (b.longitude - a.longitude) * math.pi / 180;
    final x = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(a.latitude * math.pi / 180) *
            math.cos(b.latitude * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return r * 2 * math.atan2(math.sqrt(x), math.sqrt(1 - x));
  }

  // ── BUILD ─────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final media = MediaQuery.of(context);
    final keyboardOpen = media.viewInsets.bottom > 0;
    final hasMap = _mapPickup != null && _mapDropoff != null;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _goOnline(); // Back button → go online instead of getting stuck
      },
      child: Scaffold(
        backgroundColor: _kBg,
        // The drawing's own line height: the theme's (1.43) made every row
        // taller than drawn and pushed the card under the buttons.
        body: DefaultTextStyle.merge(
          style: const TextStyle(height: _kLine),
          child: FadeTransition(
          opacity: _fadeAnim,
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  controller: _scroll,
                  physics: const ClampingScrollPhysics(),
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Stack(
                    children: [
                      // ── The trip's route: ONE still image with the line
                      // painted over it, never a live map (there is one
                      // native Mapbox surface in the whole app, and the
                      // screen under this one may still hold it). A fixed
                      // box — the keyboard does not resize it, so it is one
                      // image per trip.
                      if (hasMap)
                        Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          height: _kMapH,
                          child: IgnorePointer(
                            child: ReceiptRouteMap(
                              pickup: _mapPickup!,
                              dropoff: _mapDropoff!,
                              stops: _mapStops,
                              loadNetwork: widget.loadNetwork,
                              // The route ends above the header and the
                              // map is gone behind it: a street name under
                              // "Viaje terminado" made it hard to read.
                              fitPadding: const EdgeInsets.fromLTRB(50, 56, 50, 104),
                              background: _kBg,
                              fadeTo: _kBg,
                              fadeHeight: 150,
                              lineWidth: 5,
                              ringSize: 21,
                              pickupDot: false,
                              holdForRoute: true,
                              streetsFilter: _kStreets,
                              streetsDim: 0,
                              // No road route, no line: a straight one
                              // would be a route nobody drove.
                              straightLineFallback: false,
                            ),
                          ),
                        ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(
                            20, hasMap ? _kHeaderTop : media.padding.top + 28, 20, 0),
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 520),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _header(s),
                                const SizedBox(height: 18),
                                _stats(s),
                                ..._railCard(s),
                                const SizedBox(height: 12),
                                _ratingCard(s),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              _bottomBar(s, media, keyboardOpen),
            ],
          ),
          ),
        ),
      ),
    );
  }

  // ── Header ────────────────────────────────────────────────────────────────
  Widget _header(S s) {
    return Row(
      children: [
        Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _kGold,
            boxShadow: [
              BoxShadow(color: _kGold.withValues(alpha: 0.14), spreadRadius: 8),
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.5),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: const Center(
            child: CustomPaint(size: Size(28, 28), painter: _CheckPainter()),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  s.tripEndTitle,
                  maxLines: 1,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    height: _kLine,
                  ),
                ),
              ),
              Text(
                s.tripEndDroppedOff(_firstName),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.62),
                  fontSize: 14.5,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── The three tiles ───────────────────────────────────────────────────────
  //
  // Every number is the trip's own. Miles and minutes come from the server's
  // record of the trip; while it is still being read they show as a quiet
  // bar, and one that never comes is left out — never a guess.
  Widget _stats(S s) {
    final d = _data;
    final miles = d?.miles;
    final minutes = tripEndMinutes(d?.pickupAt, d?.dropoffAt);
    final arrival = d?.dropoffAt ?? _endedAt;

    final tiles = <Widget>[
      if (miles != null)
        _StatTile(key: const ValueKey('trip-end-distance'), value: receiptMiles(miles), label: s.tripEndDistance)
      else if (!_settled)
        _StatTile(value: null, label: s.tripEndDistance),
      if (minutes != null)
        _StatTile(key: const ValueKey('trip-end-duration'), value: receiptMinutes(minutes), label: s.tripEndDuration)
      else if (!_settled)
        _StatTile(value: null, label: s.tripEndDuration),
      _StatTile(key: const ValueKey('trip-end-arrival'), value: s.bookedClock(arrival), label: s.tripEndArrival),
    ];
    return Row(
      children: [
        for (var i = 0; i < tiles.length; i++) ...[
          if (i > 0) const SizedBox(width: 10),
          Expanded(child: tiles[i]),
        ],
      ],
    );
  }

  // ── Pickup → drop-off ─────────────────────────────────────────────────────
  List<Widget> _railCard(S s) {
    final d = _data;
    final pickup = tripEndPlaceLine(
        widget.pickupAddress.trim().isNotEmpty ? widget.pickupAddress : (d?.pickupAddress ?? ''));
    final dropoff = tripEndPlaceLine(
        widget.dropoffAddress.trim().isNotEmpty ? widget.dropoffAddress : (d?.dropoffAddress ?? ''));
    if (pickup.isEmpty && dropoff.isEmpty) return const [];
    final pickupAt = d?.pickupAt;
    final arrival = d?.dropoffAt ?? _endedAt;

    Widget row({required Color ring, required String place, String? time}) => Row(
          children: [
            SizedBox(
              width: 18,
              child: Center(
                child: Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: ring, width: 3),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                place.isEmpty ? '—' : place,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 14.5),
              ),
            ),
            if (time != null) ...[
              const SizedBox(width: 12),
              Text(
                time,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 13),
              ),
            ],
          ],
        );

    return [
      const SizedBox(height: 12),
      Container(
        key: const ValueKey('trip-end-rail'),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: _cardBox(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            row(ring: _kGold, place: pickup, time: pickupAt == null ? null : s.bookedClock(pickupAt)),
            Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: 18,
                height: 18,
                child: Center(
                  child: Container(
                    width: 2,
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [_kGold, Colors.white],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            row(ring: Colors.white, place: dropoff, time: s.bookedClock(arrival)),
          ],
        ),
      ),
    ];
  }

  static BoxDecoration _cardBox(double radius) => BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      );

  // ── The rating ────────────────────────────────────────────────────────────
  Widget _ratingCard(S s) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: _cardBox(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _avatar(),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.tripEndRateTitle(_firstName),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                        height: _kLine,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      s.tripEndRatePrivate,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.62), fontSize: 13),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          _starsRow(s),
          // Chips from 3 stars up; the report note under 3; nothing before
          // a star is chosen. The card grows or shrinks to the new part and
          // the part fades in — one at a time, never both: the note's field
          // has one controller and one focus, so there is never a second
          // copy of it on its way out.
          AnimatedSize(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            // After the frame that lays the card out at its final size:
            // measured a frame early, the scroll stops a hair short.
            onEnd: () => WidgetsBinding.instance.addPostFrameCallback((_) => _revealCard()),
            child: _stars == 0
                ? const SizedBox(width: double.infinity)
                : _FadeIn(
                    key: ValueKey(_needsReport ? 'trip-end-part-note' : 'trip-end-part-tags'),
                    child: _needsReport ? _reportNote(s) : _tags(s),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _avatar() {
    final initials = _initials;
    final fallback = Center(
      child: initials.isEmpty
          ? const Icon(Icons.person_rounded, color: _kGold, size: 24)
          : Text(
              initials,
              style: const TextStyle(color: _kGold, fontSize: 16, fontWeight: FontWeight.w800),
            ),
    );
    final photo = widget.riderPhotoUrl.trim();
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xFF0B1530),
        border: Border.all(color: _kGold, width: 2.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: photo.isEmpty || !widget.loadNetwork
          ? fallback
          : Image(
              image: CachedNetworkImageProvider(photo),
              fit: BoxFit.cover,
              width: 46,
              height: 46,
              errorBuilder: (_, __, ___) => fallback,
              frameBuilder: (_, child, frame, sync) =>
                  sync || frame != null ? child : fallback,
            ),
    );
  }

  Widget _starsRow(S s) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var n = 1; n <= 5; n++)
          Semantics(
            button: true,
            selected: n <= _stars,
            label: s.tripEndStarLabel(n),
            child: GestureDetector(
              key: ValueKey('trip-end-star-$n'),
              behavior: HitTestBehavior.opaque,
              onTap: () => _pickStars(n),
              child: Padding(
                // 40 + 9 of the drawing's gap: each star is its own target.
                padding: const EdgeInsets.symmetric(horizontal: 4.5),
                child: AnimatedScale(
                  scale: n <= _stars ? 1.0 : 0.94,
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutBack,
                  child: CustomPaint(
                    size: const Size(40, 40),
                    painter: _StarPainter(on: n <= _stars),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  String _tagLabel(S s, String key) => switch (key) {
        'on_time' => s.tripEndTagOnTime,
        'friendly' => s.tripEndTagFriendly,
        'respect' => s.tripEndTagRespect,
        _ => s.tripEndTagManners,
      };

  Widget _tags(S s) {
    return Padding(
      key: const ValueKey('trip-end-tags'),
      padding: const EdgeInsets.only(top: 14),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            for (final (key, _) in _kTags)
              _TagChip(
                key: ValueKey('trip-end-tag-$key'),
                label: _tagLabel(s, key),
                selected: _selectedTags.contains(key),
                onTap: () {
                  if (_submitting || _leaving) return;
                  HapticService.selectionClick();
                  setState(() {
                    if (!_selectedTags.remove(key)) _selectedTags.add(key);
                  });
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _reportNote(S s) {
    final error = _noteError;
    final length = _noteCtrl.text.characters.length;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            s.tripEndReportTitle,
            style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 3),
          Text(
            s.tripEndReportBody(_firstName),
            style: TextStyle(color: Colors.white.withValues(alpha: 0.62), fontSize: 13, height: 1.3),
          ),
          const SizedBox(height: 10),
          AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: const EdgeInsets.fromLTRB(13, 11, 13, 11),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.04),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: error != null
                    ? _kError
                    : _noteFocus.hasFocus
                        ? _kGold
                        : Colors.white.withValues(alpha: 0.14),
              ),
            ),
            child: TextField(
              key: const ValueKey('trip-end-note'),
              controller: _noteCtrl,
              focusNode: _noteFocus,
              enabled: !_submitting && !_leaving,
              minLines: 3,
              maxLines: 5,
              maxLength: kTripEndReportMaxChars,
              maxLengthEnforcement: MaxLengthEnforcement.enforced,
              textCapitalization: TextCapitalization.sentences,
              keyboardType: TextInputType.multiline,
              keyboardAppearance: Brightness.dark,
              cursorColor: _kGold,
              scrollPadding: const EdgeInsets.only(bottom: 48),
              onTapOutside: (_) => _noteFocus.unfocus(),
              style: const TextStyle(color: Colors.white, fontSize: 14.5, height: 1.3),
              decoration: InputDecoration(
                isCollapsed: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                errorBorder: InputBorder.none,
                focusedErrorBorder: InputBorder.none,
                counterText: '',
                hintText: s.tripEndReportHint,
                hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.38), fontSize: 14.5, height: 1.3),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: error == null
                    ? const SizedBox.shrink()
                    : Text(
                        error,
                        key: const ValueKey('trip-end-note-error'),
                        style: const TextStyle(color: _kError, fontSize: 12.5, height: 1.25),
                      ),
              ),
              const SizedBox(width: 10),
              Text(
                '$length/$kTripEndReportMaxChars',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 12),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── The pinned buttons ────────────────────────────────────────────────────
  Widget _bottomBar(S s, MediaQueryData media, bool keyboardOpen) {
    final canSend = _stars > 0 && !_submitting && !_leaving;
    final bottom = tripEndBottomInset(
      systemBottom: media.padding.bottom,
      android: defaultTargetPlatform == TargetPlatform.android,
      keyboardOpen: keyboardOpen,
    );
    final bar = Container(
      // The page's own colour: what scrolls goes under the buttons, never
      // through them.
      color: _kBg,
      padding: EdgeInsets.fromLTRB(20, 10, 20, bottom),
      child: Align(
        alignment: Alignment.topCenter,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Material(
                color: _stars > 0 ? _kGold : _kGold.withValues(alpha: 0.28),
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('trip-end-send'),
                  onTap: canSend ? _submit : null,
                  child: SizedBox(
                    height: 54,
                    child: Center(
                      child: _submitting
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(color: _kBg, strokeWidth: 2.5),
                            )
                          : Text(
                              s.tripEndSend,
                              maxLines: 1,
                              style: TextStyle(
                                color: _stars > 0 ? _kBg : Colors.white.withValues(alpha: 0.38),
                                fontSize: 16.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                    ),
                  ),
                ),
              ),
              GestureDetector(
                key: const ValueKey('trip-end-skip'),
                behavior: HitTestBehavior.opaque,
                onTap: _submitting || _leaving ? null : _goOnline,
                child: Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    s.tripEndSkip,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 14),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // What scrolls melts into the bar instead of being cut by its edge (a
    // long name, a small screen, the note open).
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 0,
          right: 0,
          top: -10,
          height: 10,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [_kBg.withValues(alpha: 0), _kBg],
                ),
              ),
            ),
          ),
        ),
        bar,
      ],
    );
  }
}

/// The part of the rating card that just opened, fading in.
class _FadeIn extends StatelessWidget {
  const _FadeIn({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOut,
      builder: (_, t, child) => Opacity(opacity: t, child: child),
      child: child,
    );
  }
}

/// One of the three tiles: the number and what it is. A null value is the
/// quiet bar shown while the trip is still being read.
class _StatTile extends StatelessWidget {
  const _StatTile({super.key, required this.value, required this.label});

  final String? value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final v = value;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: _kCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            height: 23,
            child: Center(
              child: v == null
                  ? Container(
                      width: 46,
                      height: 12,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(6),
                      ),
                    )
                  : FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        v,
                        maxLines: 1,
                        style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800),
                      ),
                    ),
            ),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            // 12 pt in the drawing's 19.4 pt line.
            style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12, height: 1.62),
          ),
        ],
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip({super.key, required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? _kGold.withValues(alpha: 0.10) : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: selected ? _kGold : Colors.white.withValues(alpha: 0.14)),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? _kGold : Colors.white.withValues(alpha: 0.72),
              fontSize: 13.5,
            ),
          ),
        ),
      ),
    );
  }
}

/// The check inside the gold disc — the drawing's own stroke.
class _CheckPainter extends CustomPainter {
  const _CheckPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    final path = Path()
      ..moveTo(5 * k, 12.5 * k)
      ..lineTo(9.5 * k, 17 * k)
      ..lineTo(19 * k, 7.5 * k);
    canvas.drawPath(
      path,
      Paint()
        ..color = _kBg
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3 * k
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_CheckPainter old) => false;
}

/// The drawing's star: gold and full when chosen, a thin outline when not.
class _StarPainter extends CustomPainter {
  const _StarPainter({required this.on});

  final bool on;

  static const List<Offset> _pts = [
    Offset(12, 2.6),
    Offset(14.9, 8.5),
    Offset(21.4, 9.4),
    Offset(16.7, 14),
    Offset(17.8, 20.5),
    Offset(12, 17.4),
    Offset(6.2, 20.5),
    Offset(7.3, 14),
    Offset(2.6, 9.4),
    Offset(9.1, 8.5),
  ];

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    final path = Path()..moveTo(_pts.first.dx * k, _pts.first.dy * k);
    for (final p in _pts.skip(1)) {
      path.lineTo(p.dx * k, p.dy * k);
    }
    path.close();
    if (on) {
      canvas.drawPath(path, Paint()..color = _kGold);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = on ? _kGold : Colors.white.withValues(alpha: 0.28)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6 * k
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(_StarPainter old) => old.on != on;
}
