import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../l10n/receipt_strings.dart';
import '../../l10n/waybill_strings.dart';
import '../../models/lat_lng.dart';
import '../../services/api_service.dart';
import '../../widgets/receipt/receipt_parts.dart';
import 'waybill_screen.dart';

/// One trip of the driver's history (owner 2026-12-14, drawing
/// UYudYaqArtSnUrpsRJ3FRt — it used to be a small sheet): the date and
/// hours, the map with the route, the trip's Waybill (with his licence) and
/// what he earned.
///
/// Only what HE earns (owner: no "Cruise commission" line): the ride's
/// earnings and the tip, adding up to the trip's `driver_earnings` from
/// GET /drivers/{id}/trips — never the rider's fare. The hours, the tier
/// and the stops come from GET /trips/{id}/fare-breakdown's receipt keys.
class DriverTripDetailScreen extends StatefulWidget {
  const DriverTripDetailScreen({
    super.key,
    required this.trip,
    this.initialBreakdown,
    this.loadNetwork = true,
  });

  /// The row of GET /drivers/{id}/trips (driver-visible amounts).
  final Map<String, dynamic> trip;

  /// The receipt keys already in hand (tests): not asked again.
  final Map<String, dynamic>? initialBreakdown;

  /// Off in tests: no streets image, no route request.
  final bool loadNetwork;

  @override
  State<DriverTripDetailScreen> createState() => _DriverTripDetailScreenState();
}

class _DriverTripDetailScreenState extends State<DriverTripDetailScreen> {
  Map<String, dynamic>? _raw;

  Map<String, dynamic> get trip => widget.trip;

  int? get _tripId => (trip['id'] as num?)?.toInt() ?? (trip['trip_id'] as num?)?.toInt();

  @override
  void initState() {
    super.initState();
    _raw = widget.initialBreakdown;
    if (_raw == null) unawaited(_load());
  }

  Future<void> _load() async {
    final id = _tripId;
    if (id == null) return;
    try {
      final data = await ApiService.getFareBreakdown(id);
      if (!mounted) return;
      setState(() => _raw = data);
    } catch (e) {
      // The page still shows the trip and the money from the history row.
      debugPrint('[DriverTripDetail] receipt keys failed for trip $id: $e');
    }
  }

  static int _cents(dynamic v) {
    if (v is num) return (v * 100).round();
    final d = double.tryParse('${v ?? ''}');
    return d == null ? 0 : (d * 100).round();
  }

  static double? _double(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}');

  String _s(String k) => '${trip[k] ?? ''}'.trim();

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final media = MediaQuery.of(context);
    final d = _raw == null ? null : ReceiptData.fromBreakdown(_raw!, es: s.isSpanish);

    final status = _s('status').toLowerCase();
    final completed = status == 'completed';
    final cancelled = status.startsWith('cancel');

    // What he earned: the row's driver_earnings (tip included), split into
    // the ride and the tip so the two lines always add up to it.
    final totalCents = _cents(trip['driver_earnings'] ?? trip['fare']);
    final baseRaw = trip['driver_base_earnings'];
    final baseCents = baseRaw == null
        ? (totalCents - _cents(trip['tip_amount'] ?? trip['tip'])).clamp(0, totalCents)
        : _cents(baseRaw).clamp(0, totalCents);
    final tipCents = totalCents - baseCents;

    final pickupAt = d?.pickupAt;
    final dropoffAt = d?.dropoffAt;
    final created = DateTime.tryParse(_s('created_at'))?.toLocal();
    final dayOf = pickupAt ?? d?.requestedAt ?? created ?? DateTime.now();
    final hours = receiptHoursLine(s, pickupAt ?? d?.requestedAt ?? created, dropoffAt);
    final tier = d?.tier ?? 'standard';
    final id = _tripId;

    final miles = d?.miles ?? _double(trip['distance_miles']) ?? _double(trip['distance']);
    final minutes = d?.minutes ?? _double(trip['duration_minutes'])?.round() ?? _double(trip['duration'])?.round();
    final chip = [
      if (miles != null && miles > 0) receiptMiles(miles),
      if (minutes != null && minutes > 0) receiptMinutes(minutes),
    ].join(' · ');

    LatLng? ll(String a, String b) {
      final la = _double(trip[a]), ln = _double(trip[b]);
      return la == null || ln == null ? null : LatLng(la, ln);
    }

    final (pillText, pillColor, pillIcon) = cancelled
        ? (s.receiptCancelled, kReceiptRed, Icons.cancel_rounded)
        : completed
            ? (s.receiptCompleted, kReceiptGreen, Icons.check_circle_rounded)
            : (s.receiptInProgress, kReceiptGold, Icons.schedule_rounded);

    return Scaffold(
      backgroundColor: kReceiptPage,
      body: Column(
        children: [
          SizedBox(height: media.padding.top),
          ReceiptTopBar(title: s.driverTripPageTitle),
          Expanded(
            child: ListView(
              physics: const BouncingScrollPhysics(),
              padding: EdgeInsets.fromLTRB(18, 8, 18, 28 + media.padding.bottom),
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ReceiptHeadline(
                    date: s.receiptLongDate(dayOf),
                    subline: [hours, s.receiptTierName(tier), if (id != null) '#$id']
                        .where((p) => p.isNotEmpty)
                        .join(' · '),
                  ),
                ),
                const SizedBox(height: 18),
                ReceiptRouteCard(
                  pickup: d?.pickup ?? ll('pickup_lat', 'pickup_lng'),
                  dropoff: d?.dropoff ?? ll('dropoff_lat', 'dropoff_lng'),
                  stops: d?.stops ?? const [],
                  pickupAddress: _s('pickup_address').isNotEmpty ? _s('pickup_address') : _s('pickup'),
                  dropoffAddress: _s('dropoff_address').isNotEmpty ? _s('dropoff_address') : _s('dropoff'),
                  pickupTime: pickupAt == null ? null : s.receiptClock(pickupAt),
                  dropoffTime: dropoffAt == null ? null : s.receiptClock(dropoffAt),
                  chip: chip,
                  loadNetwork: widget.loadNetwork,
                ),
                if (id != null) ...[
                  const SizedBox(height: 14),
                  ReceiptCard(
                    padding: EdgeInsets.zero,
                    borderColor: kReceiptGold.withValues(alpha: 0.45),
                    child: ReceiptOptionRow(
                      key: const ValueKey('driver-trip-waybill'),
                      icon: Icons.description_outlined,
                      title: s.waybill,
                      subtitle: s.receiptWaybillSub,
                      gold: true,
                      onTap: () => openTripWaybill(context, tripId: id),
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                ReceiptCard(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(s.receiptEarned,
                              style: const TextStyle(
                                  color: kReceiptMuted, fontSize: 15, fontWeight: FontWeight.w500)),
                          const Spacer(),
                          ReceiptStatusPill(text: pillText, color: pillColor, icon: pillIcon),
                        ],
                      ),
                      const SizedBox(height: 4),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          receiptMoney(totalCents),
                          key: const ValueKey('driver-trip-earned'),
                          style: const TextStyle(
                            color: kReceiptGold,
                            fontSize: 42,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -1,
                          ),
                        ),
                      ),
                      receiptHairline(vertical: 12),
                      ReceiptMoneyRow(label: s.earningsRideLine, amount: receiptMoney(baseCents)),
                      if (tipCents > 0)
                        ReceiptMoneyRow(label: s.earningsTipLine, amount: receiptMoney(tipCents)),
                      receiptHairline(vertical: 8),
                      ReceiptMoneyRow(
                        label: s.earningsTotalLine,
                        amount: receiptMoney(totalCents),
                        strong: true,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
