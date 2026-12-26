import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../config/api_keys.dart';
import '../../config/mapbox_config.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/receipt_strings.dart';
import '../../map/flat_map_projection.dart';
import '../../models/lat_lng.dart';
import '../../services/directions_service.dart';
import '../reservation_card.dart' show splitBookedAddress;
import '../tier_showcase.dart' show TierRouteCard, kTierNavyStreets;

// ═══════════════════════════════════════════════════════════════════
//  The new trip receipt (owner 2026-12-14, drawing
//  UYudYaqArtSnUrpsRJ3FRt): the parts the rider's receipt and the
//  driver's trip details share — the page chrome, the map card with the
//  route and the hours, the status pill, the money lines and the option
//  rows. Money always comes from GET /trips/{id}/fare-breakdown, whose
//  items add up to its total (rule #56e); nothing here invents a number.
// ═══════════════════════════════════════════════════════════════════

const Color kReceiptPage = Color(0xFF0E0E12);
const Color kReceiptCard = Color(0xFF1B1B21);
const Color kReceiptGold = Color(0xFFE8C547);
const Color kReceiptGreen = Color(0xFF34C759);
const Color kReceiptRed = Color(0xFFFF6B6B);
const Color kReceiptMuted = Color(0xFF9A9AA6);
const Color _navy = Color(0xFF0A1128);

/// One money line of the receipt.
@immutable
class ReceiptLine {
  const ReceiptLine({
    required this.key,
    required this.label,
    required this.cents,
    this.detail,
  });

  final String key;
  final String label;
  final String? detail;
  final int cents;

  /// Promotions, Cruise Cash and refunds — what came off the price.
  bool get isCredit => cents < 0;
}

/// "$134.05" / "−$10.00" from cents (a real minus sign).
String receiptMoney(int cents) {
  final abs = cents.abs();
  final s = '\$${abs ~/ 100}.${(abs % 100).toString().padLeft(2, '0')}';
  return cents < 0 ? '−$s' : s;
}

int _cents(dynamic v) {
  if (v is int) return v;
  if (v is num) return (v * 100).round();
  final d = double.tryParse('${v ?? ''}');
  return d == null ? 0 : (d * 100).round();
}

double? _double(dynamic v) =>
    v is num ? v.toDouble() : double.tryParse('${v ?? ''}');

/// "2026-12-13T15:42:00" (the pickup's wall clock, no zone) → a DateTime
/// with exactly those numbers, printed as is wherever the phone is.
DateTime? _wall(dynamic v) {
  final s = '${v ?? ''}'.trim();
  if (s.isEmpty) return null;
  final noZone = s.replaceAll(RegExp(r'(Z|[+-]\d\d:\d\d)$'), '');
  return DateTime.tryParse(noZone);
}

/// GET /trips/{id}/fare-breakdown, as the receipt reads it.
class ReceiptData {
  ReceiptData._(this.raw, this.lines);

  final Map<String, dynamic> raw;
  final List<ReceiptLine> lines;

  factory ReceiptData.fromBreakdown(Map<String, dynamic> raw, {required bool es}) {
    final lines = <ReceiptLine>[];
    final items = raw['items'];
    if (items is List) {
      for (final it in items.whereType<Map>()) {
        final cents = it['amount_cents'] is int
            ? it['amount_cents'] as int
            : _cents(it['amount']);
        final label = '${(es ? it['label_es'] : it['label_en']) ?? it['key'] ?? ''}';
        final detail = it['detail'] == null ? null : '${it['detail']}';
        lines.add(ReceiptLine(
          key: '${it['key'] ?? ''}',
          label: label,
          detail: (detail ?? '').trim().isEmpty ? null : detail,
          cents: cents,
        ));
      }
    }
    return ReceiptData._(raw, lines);
  }

  String _s(String k) => '${raw[k] ?? ''}'.trim();

  int get tripId => (raw['trip_id'] as num?)?.toInt() ?? 0;
  String get receiptNumber {
    final n = _s('receipt_number');
    return n.isNotEmpty ? n : 'CR-${tripId.toString().padLeft(8, '0')}';
  }

  /// What the receipt adds up to — the server's own total.
  int get totalCents => raw['total_cents'] is int
      ? raw['total_cents'] as int
      : lines.fold(0, (a, l) => a + l.cents);

  bool get isFinal => raw['is_final'] == true;
  String get tripStatus => _s('trip_status').toLowerCase();
  String get paymentStatus => _s('payment_status').toLowerCase();
  bool get cancelled => tripStatus.startsWith('cancel');
  String get tier => _s('tier').isEmpty ? 'standard' : _s('tier');

  /// "Visa •••• 4242", only once the trip is settled.
  String get paymentMethod =>
      _s('payment_method').replaceAll('****', '••••').replaceAll('***', '•••');

  /// What the promotion took off (the green line under the total).
  int get promoSavedCents => lines
      .where((l) => (l.key == 'promo' || l.key == 'courtesy') && l.cents < 0)
      .fold(0, (a, l) => a - l.cents);

  double? get miles {
    final m = _double(raw['distance_miles']);
    return m != null && m > 0 ? m : null;
  }

  int? get minutes {
    final m = _double(raw['duration_minutes'])?.round();
    return m != null && m > 0 ? m : null;
  }

  String get pickupAddress => _s('pickup_address');
  String get dropoffAddress => _s('dropoff_address');

  LatLng? _ll(String a, String b) {
    final la = _double(raw[a]), ln = _double(raw[b]);
    return la == null || ln == null ? null : LatLng(la, ln);
  }

  LatLng? get pickup => _ll('pickup_lat', 'pickup_lng');
  LatLng? get dropoff => _ll('dropoff_lat', 'dropoff_lng');
  List<LatLng> get stops => [
        for (final s in (raw['stop_points'] is List ? raw['stop_points'] as List : const []).whereType<Map>())
          if (_double(s['lat']) != null && _double(s['lng']) != null)
            LatLng(_double(s['lat'])!, _double(s['lng'])!),
      ];

  Map<String, dynamic> get _times =>
      raw['local_times'] is Map ? Map<String, dynamic>.from(raw['local_times'] as Map) : const {};
  DateTime? get requestedAt => _wall(_times['requested']);
  DateTime? get pickupAt => _wall(_times['pickup']);
  DateTime? get dropoffAt => _wall(_times['dropoff']);

  Map<String, dynamic>? get driver =>
      raw['driver'] is Map ? Map<String, dynamic>.from(raw['driver'] as Map) : null;
  int? get myRating => (raw['my_rating'] as num?)?.toInt();
}

/// "Brickell City Centre" / "701 S Miami Ave, Miami" — the state and zip
/// at the end are the receipt's least useful words, so they go.
(String, String) receiptAddressLines(String address) {
  final (title, sub) = splitBookedAddress(address);
  final parts = sub.split(',').map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
  if (parts.length > 1 && RegExp(r'^[A-Z]{2}(\s+\d{5}(-\d{4})?)?$').hasMatch(parts.last)) {
    parts.removeLast();
  }
  return (title, parts.join(', '));
}

/// "7.8 mi" / "20 min" / "2 h 5 min".
String receiptMiles(double miles) => '${miles.toStringAsFixed(1)} mi';
String receiptMinutes(int minutes) {
  if (minutes < 60) return '$minutes min';
  final h = minutes ~/ 60, m = minutes % 60;
  return m == 0 ? '$h h' : '$h h $m min';
}

// ── Page chrome ──────────────────────────────────────────────────────

/// The round back button and the centred title.
class ReceiptTopBar extends StatelessWidget {
  const ReceiptTopBar({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 56,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Semantics(
                button: true,
                label: MaterialLocalizations.of(context).backButtonTooltip,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.maybeOf(context)?.maybePop(),
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF1C1C22),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                    ),
                    child: const Icon(Icons.chevron_left_rounded, color: Colors.white, size: 26),
                  ),
                ),
              ),
            ),
          ),
          Text(
            title,
            style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}

/// "Domingo 13 de diciembre, 2026" over "3:42 PM – 4:02 PM · VIP".
class ReceiptHeadline extends StatelessWidget {
  const ReceiptHeadline({super.key, required this.date, required this.subline});

  final String date;
  final String subline;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          date,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 24,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
            height: 1.2,
          ),
        ),
        if (subline.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(subline, style: const TextStyle(color: kReceiptMuted, fontSize: 14.5)),
        ],
      ],
    );
  }
}

/// A card of the page.
class ReceiptCard extends StatelessWidget {
  const ReceiptCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      padding: padding,
      decoration: BoxDecoration(
        color: kReceiptCard,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: borderColor ?? Colors.white.withValues(alpha: 0.06)),
      ),
      child: child,
    );
  }
}

Widget receiptHairline({double vertical = 14}) => Padding(
      padding: EdgeInsets.symmetric(vertical: vertical),
      child: Container(height: 1, color: Colors.white.withValues(alpha: 0.07)),
    );

/// "✓ Pagado" — green when settled, red when cancelled, gold in between.
class ReceiptStatusPill extends StatelessWidget {
  const ReceiptStatusPill({super.key, required this.text, required this.color, this.icon});

  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 12, 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
          ],
          Text(text, style: TextStyle(color: color, fontSize: 13.5, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

/// One money line: "Distancia · 7.8 mi ........ $68.25".
class ReceiptMoneyRow extends StatelessWidget {
  const ReceiptMoneyRow({
    super.key,
    required this.label,
    required this.amount,
    this.detail,
    this.color = Colors.white,
    this.strong = false,
  });

  final String label;
  final String? detail;
  final String amount;
  final Color color;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final size = strong ? 17.0 : 15.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(children: [
                TextSpan(text: label),
                if (detail != null && detail!.isNotEmpty)
                  TextSpan(
                    text: '  ·  $detail',
                    style: const TextStyle(color: kReceiptMuted, fontWeight: FontWeight.w400),
                  ),
              ]),
              style: TextStyle(
                color: color,
                fontSize: size,
                fontWeight: strong ? FontWeight.w800 : FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            amount,
            style: TextStyle(
              color: color,
              fontSize: size,
              fontWeight: strong ? FontWeight.w800 : FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
    );
  }
}

/// A row of the options card (and the driver's stand-alone Waybill row).
class ReceiptOptionRow extends StatelessWidget {
  const ReceiptOptionRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.onTap,
    this.gold = false,
    this.busy = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final bool gold;

  /// A spinner instead of the chevron while its request runs.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: busy ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: gold ? kReceiptGold.withValues(alpha: 0.14) : Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(13),
                  border: gold ? Border.all(color: kReceiptGold.withValues(alpha: 0.55)) : null,
                ),
                child: Icon(icon, size: 22, color: gold ? kReceiptGold : Colors.white),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(subtitle!, style: const TextStyle(color: kReceiptMuted, fontSize: 13.5)),
                    ],
                  ],
                ),
              ),
              if (busy)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2, color: kReceiptGold),
                )
              else
                Icon(Icons.chevron_right_rounded, color: Colors.white.withValues(alpha: 0.45), size: 24),
            ],
          ),
        ),
      ),
    );
  }
}

// ── The route card ───────────────────────────────────────────────────

/// The map with the route, then pickup → drop-off on the rail with their
/// hours. The map is ONE static streets image (never a second live
/// Mapbox map, which closes the app on iOS) with the line and the rings
/// drawn over it, like the choose-car card (TierRouteCard).
class ReceiptRouteCard extends StatelessWidget {
  const ReceiptRouteCard({
    super.key,
    required this.pickup,
    required this.dropoff,
    this.stops = const [],
    required this.pickupAddress,
    required this.dropoffAddress,
    this.pickupTime,
    this.dropoffTime,
    this.chip = '',
    this.loadNetwork = true,
  });

  final LatLng? pickup;
  final LatLng? dropoff;
  final List<LatLng> stops;
  final String pickupAddress;
  final String dropoffAddress;
  final String? pickupTime;
  final String? dropoffTime;

  /// "7.8 mi · 20 min" on the map's corner.
  final String chip;

  /// Off in tests: no streets image, no route request.
  final bool loadNetwork;

  @override
  Widget build(BuildContext context) {
    final (pTitle, pSub) = receiptAddressLines(pickupAddress);
    final (dTitle, dSub) = receiptAddressLines(dropoffAddress);
    return ReceiptCard(
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (pickup != null && dropoff != null)
            SizedBox(
              height: 178,
              child: ReceiptRouteMap(
                pickup: pickup!,
                dropoff: dropoff!,
                stops: stops,
                chip: chip,
                loadNetwork: loadNetwork,
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 20,
                    child: Column(
                      children: [
                        const SizedBox(height: 4),
                        const _Ring(gold: true),
                        Expanded(
                          child: Center(
                            child: Container(width: 2, color: kReceiptGold.withValues(alpha: 0.85)),
                          ),
                        ),
                        const _Ring(gold: false),
                        const SizedBox(height: 22),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _stop(pTitle, pSub, pickupTime),
                        const SizedBox(height: 16),
                        _stop(dTitle, dSub, dropoffTime),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _stop(String title, String sub, String? time) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title.isEmpty ? '—' : title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700)),
                if (sub.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(sub,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: kReceiptMuted, fontSize: 13.5)),
                ],
              ],
            ),
          ),
          if (time != null && time.isNotEmpty) ...[
            const SizedBox(width: 10),
            Text(time, style: const TextStyle(color: kReceiptMuted, fontSize: 13.5)),
          ],
        ],
      );
}

class _Ring extends StatelessWidget {
  const _Ring({required this.gold});

  final bool gold;

  @override
  Widget build(BuildContext context) {
    final c = gold ? kReceiptGold : Colors.white;
    return Container(
      width: 16,
      height: 16,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: kReceiptCard,
        border: Border.all(color: c, width: 2.4),
      ),
      child: gold
          ? Center(
              child: Container(
                width: 6,
                height: 6,
                decoration: const BoxDecoration(shape: BoxShape.circle, color: kReceiptGold),
              ),
            )
          : null,
    );
  }
}

/// The map of the receipt: the streets (one static image), the route as a
/// gold→white line, a gold ring with its dot at the pickup and a white ring
/// at the drop-off.
class ReceiptRouteMap extends StatefulWidget {
  const ReceiptRouteMap({
    super.key,
    required this.pickup,
    required this.dropoff,
    this.stops = const [],
    this.chip = '',
    this.loadNetwork = true,
    this.fitPadding,
    this.background = _navy,
    this.fadeTo = kReceiptCard,
    this.fadeHeight = 34,
    this.lineWidth = 3.6,
    this.ringSize = 20,
    this.pickupDot = true,
    this.holdForRoute = false,
    this.streetsFilter = kTierNavyStreets,
    this.streetsDim = 0.30,
    this.straightLineFallback = true,
  });

  final LatLng pickup;
  final LatLng dropoff;
  final List<LatLng> stops;
  final String chip;
  final bool loadNetwork;

  // What follows is for the pages that are not the receipt card (the
  // driver's end-of-trip page draws this same map as its top); every
  // default is the receipt's own look.

  /// Room kept around the route. Null = the receipt's.
  final EdgeInsets? fitPadding;

  /// What shows before the streets arrive, and if they never do.
  final Color background;

  /// The colour the map's bottom edge melts into, and over how many points.
  final Color fadeTo;
  final double fadeHeight;

  /// The route line's width and the end rings' size.
  final double lineWidth;
  final double ringSize;

  /// The dot inside the pickup's ring.
  final bool pickupDot;

  /// Draw nothing but [background] until the road route has answered (or
  /// failed), then bring the map in with a short fade: the camera depends on
  /// the route, so drawing first on the straight line buys a streets image
  /// that is thrown away a moment later.
  final bool holdForRoute;

  /// The tint the streets image is drawn through, and how much navy is
  /// laid over it (0 = none).
  final List<double> streetsFilter;
  final double streetsDim;

  /// Without a road route, join the ends with a straight line (the
  /// receipt). False = draw the two ends and no line at all, where a line
  /// that no car drove would read as the trip's route.
  final bool straightLineFallback;

  @override
  State<ReceiptRouteMap> createState() => _ReceiptRouteMapState();
}

class _ReceiptRouteMapState extends State<ReceiptRouteMap> {
  List<LatLng>? _route;

  /// The route request has answered, either way.
  bool _routeAsked = false;

  @override
  void initState() {
    super.initState();
    if (widget.loadNetwork) {
      unawaited(_loadRoute());
    } else {
      _routeAsked = true;
    }
  }

  /// The road between the two ends (the same directions call the booking
  /// pages make; cached by DirectionsService). A trip does not keep the
  /// line it drove, so this is the road between its ends; without it the
  /// map draws the straight line.
  Future<void> _loadRoute() async {
    try {
      final r = await DirectionsService(ApiKeys.webServices).getRoute(
        origin: widget.pickup,
        destination: widget.dropoff,
        waypoints: widget.stops.isEmpty ? null : widget.stops,
      );
      if (!mounted) return;
      if (r != null && r.points.length >= 2) {
        setState(() {
          _route = r.points;
          _routeAsked = true;
        });
      } else {
        debugPrint('[Receipt] no road route — drawing the straight line');
        setState(() => _routeAsked = true);
      }
    } catch (e) {
      debugPrint('[Receipt] route failed: $e — drawing the straight line');
      if (mounted) setState(() => _routeAsked = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final size = Size(box.maxWidth.floorToDouble(), box.maxHeight.floorToDouble());
      if (!size.width.isFinite || !size.height.isFinite || size.width < 40 || size.height < 40) {
        return const SizedBox.shrink();
      }
      final line = (_route != null && _route!.length >= 2)
          ? _route!
          : [widget.pickup, ...widget.stops, widget.dropoff];
      if (widget.holdForRoute && !_routeAsked) {
        return ColoredBox(color: widget.background);
      }
      final fit = widget.fitPadding;
      final cam = FlatMapProjection.fitFlat(
        points: [...line, widget.pickup, widget.dropoff],
        viewport: size,
        top: fit?.top ?? (widget.chip.isEmpty ? 26 : 52),
        bottom: fit?.bottom ?? 30,
        left: fit?.left ?? 34,
        right: fit?.right ?? 34,
        maxZoom: 15.5,
      );
      if (cam == null) return ColoredBox(color: widget.background);
      final center = LatLng(
        double.parse(cam.center.latitude.toStringAsFixed(5)),
        double.parse(cam.center.longitude.toStringAsFixed(5)),
      );
      final zoom = double.parse(cam.zoom.toStringAsFixed(2));
      Offset at(LatLng p) =>
          FlatMapProjection.screenOffsetFlat(
            target: p,
            cameraCenter: center,
            zoom: zoom,
            bearingDeg: 0,
            pitchDeg: 0,
            viewport: size,
          ) ??
          Offset(size.width / 2, size.height / 2);
      final hasRoad = _route != null && _route!.length >= 2;
      final pts = hasRoad || widget.straightLineFallback ? [for (final p in line) at(p)] : const <Offset>[];
      final a = at(widget.pickup);
      final b = at(widget.dropoff);
      final showStreets = widget.loadNetwork && MapboxConfig.accessToken.isNotEmpty;
      final ring = widget.ringSize;
      final map = Stack(
        clipBehavior: Clip.hardEdge,
        children: [
          Positioned.fill(child: ColoredBox(color: widget.background)),
          if (showStreets)
            Positioned.fill(
              child: ColorFiltered(
                colorFilter: ColorFilter.matrix(widget.streetsFilter),
                child: Image.network(
                  TierRouteCard.streetsUrl(center, zoom, size.width.toInt(), size.height.toInt()),
                  fit: BoxFit.fill,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  frameBuilder: widget.holdForRoute
                      ? (_, child, frame, sync) => AnimatedOpacity(
                            opacity: sync || frame != null ? 1 : 0,
                            duration: const Duration(milliseconds: 300),
                            child: child,
                          )
                      : null,
                ),
              ),
            ),
          if (widget.streetsDim > 0)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(color: _navy.withValues(alpha: widget.streetsDim)),
              ),
            ),
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(painter: ReceiptRoutePainter(pts, width: widget.lineWidth)),
            ),
          ),
          for (final s in widget.stops)
            _ringAt(at(s), _MapRing(color: kReceiptGold, dot: false, size: ring * 0.6)),
          _ringAt(a, _MapRing(color: kReceiptGold, dot: widget.pickupDot, size: ring)),
          _ringAt(b, _MapRing(color: Colors.white, dot: false, size: ring)),
          // The map melts into what is below it.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: widget.fadeHeight,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [widget.fadeTo.withValues(alpha: 0), widget.fadeTo],
                  ),
                ),
              ),
            ),
          ),
          if (widget.chip.isNotEmpty)
            Positioned(
              left: 14,
              top: 14,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xE6121217),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(widget.chip,
                    style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
              ),
            ),
        ],
      );
      if (!widget.holdForRoute) return map;
      return TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOut,
        builder: (_, t, child) => Opacity(opacity: t, child: child),
        child: map,
      );
    });
  }

  Widget _ringAt(Offset p, _MapRing ring) => Positioned(
        left: p.dx - ring.size / 2,
        top: p.dy - ring.size / 2,
        child: ring,
      );
}

class _MapRing extends StatelessWidget {
  const _MapRing({required this.color, required this.dot, required this.size});

  final Color color;
  final bool dot;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _navy,
        border: Border.all(color: color, width: size * 0.15),
      ),
      child: dot
          ? Center(
              child: Container(
                width: size * 0.36,
                height: size * 0.36,
                decoration: BoxDecoration(shape: BoxShape.circle, color: color),
              ),
            )
          : null,
    );
  }
}

/// The route drawn gold at the pickup fading to white at the drop-off,
/// over a dark casing so it reads on any street.
class ReceiptRoutePainter extends CustomPainter {
  ReceiptRoutePainter(this.pts, {this.width = 3.6});

  final List<Offset> pts;

  /// The gold line's width; its dark casing is 3.4 wider.
  final double width;

  @override
  void paint(Canvas canvas, Size size) {
    if (pts.length < 2) return;
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (final p in pts.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0x990A1128)
        ..style = PaintingStyle.stroke
        ..strokeWidth = width + 3.4
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    // Gold from the pickup, turning white toward the drop-off — one shader
    // along the trip, so a short or straight line shows it too.
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if ((pts.last - pts.first).distance < 1) {
      paint.color = kReceiptGold;
    } else {
      paint.shader = ui.Gradient.linear(
        pts.first,
        pts.last,
        const [kReceiptGold, kReceiptGold, Color(0xFFF7F1DC), Colors.white],
        const [0.0, 0.45, 0.8, 1.0],
      );
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(ReceiptRoutePainter old) {
    if (old.width != width || old.pts.length != pts.length) return true;
    for (var i = 0; i < pts.length; i++) {
      if (old.pts[i] != pts[i]) return true;
    }
    return false;
  }
}

/// The 2×2 facts: distance, duration, pickup and arrival hours.
class ReceiptFactsGrid extends StatelessWidget {
  const ReceiptFactsGrid({super.key, required this.facts});

  /// (label, value) × 4, in reading order.
  final List<(String, String)> facts;

  @override
  Widget build(BuildContext context) {
    Widget cell((String, String) f) => Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 12, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(f.$1, style: const TextStyle(color: kReceiptMuted, fontSize: 13.5)),
              const SizedBox(height: 6),
              Text(f.$2,
                  style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700)),
            ],
          ),
        );
    final line = Colors.white.withValues(alpha: 0.07);
    Widget row(int i) => IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: cell(facts[i])),
              Container(width: 1, color: line),
              Expanded(child: cell(facts[i + 1])),
            ],
          ),
        );
    return ReceiptCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          row(0),
          Container(height: 1, color: line),
          row(2),
        ],
      ),
    );
  }
}

/// The hours under the date: "3:42 PM – 4:02 PM".
String receiptHoursLine(S s, DateTime? from, DateTime? to) {
  if (from == null && to == null) return '';
  if (from == null) return s.receiptClock(to!);
  if (to == null) return s.receiptClock(from);
  return '${s.receiptClock(from)} – ${s.receiptClock(to)}';
}
