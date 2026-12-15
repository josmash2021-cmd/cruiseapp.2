import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../config/api_keys.dart';
import '../config/page_transitions.dart';
import '../l10n/app_localizations.dart';
import '../l10n/receipt_strings.dart';
import '../services/api_service.dart';
import '../services/local_data_service.dart';
import '../services/places_service.dart';
import '../widgets/license_plate.dart';
import '../widgets/ota_image.dart';
import '../widgets/receipt/receipt_parts.dart';
import '../widgets/tracking/vehicle_identity.dart' show vehicleCarLine;
import 'driver/waybill_screen.dart';
import 'help_screen.dart' show CruiseSupportChatScreen;

/// The rider's trip receipt (owner 2026-12-14, drawing
/// UYudYaqArtSnUrpsRJ3FRt "Recibo nuevo y Waybill en las apps"): the date
/// and hours on top, the map with the route, the total with its status and
/// what the promotion saved, every line of the charge (they add up to the
/// total — GET /trips/{id}/fare-breakdown, rule #56e), the driver with his
/// plate, the car, the rider's own stars, the four facts, and the options:
/// the trip's Waybill (without the driver's licence) and help with the trip.
///
/// Opened from the trip history, the home's recent trips, and the trip
/// sheet's "Receipt" during a trip (then the pill says "En curso").
class TripReceiptScreen extends StatefulWidget {
  const TripReceiptScreen({
    super.key,
    required this.trip,
    this.initialBreakdown,
    this.loadNetwork = true,
  });

  /// Only the trip id is known (the live trip's sheet).
  TripReceiptScreen.forTrip({
    super.key,
    required int tripId,
    this.initialBreakdown,
    this.loadNetwork = true,
  }) : trip = TripHistoryItem(
          tripId: tripId,
          pickup: '',
          dropoff: '',
          rideName: '',
          price: '',
          miles: '',
          duration: '',
          createdAt: DateTime.now(),
        );

  final TripHistoryItem trip;

  /// GET /trips/{id}/fare-breakdown already in hand (tests): painted at
  /// once and not asked again.
  final Map<String, dynamic>? initialBreakdown;

  /// Off in tests: no streets image, no route request, no reverse geocode.
  final bool loadNetwork;

  @override
  State<TripReceiptScreen> createState() => _TripReceiptScreenState();
}

class _TripReceiptScreenState extends State<TripReceiptScreen> {
  Map<String, dynamic>? _raw;
  bool _loading = false;
  bool _failed = false;

  bool _sendingPdf = false;
  bool _sendingEmail = false;

  /// The pickup street, when the stored address does not name one (a ride
  /// hailed from "Current location"): this is the record they keep.
  String? _resolvedPickup;

  TripHistoryItem get trip => widget.trip;

  void _setState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  @override
  void initState() {
    super.initState();
    _raw = widget.initialBreakdown;
    if (_raw == null) {
      unawaited(_load());
    } else {
      unawaited(_resolvePickup());
    }
  }

  Future<void> _load() async {
    final id = trip.tripId;
    if (id == null) {
      _setState(() => _failed = true);
      return;
    }
    if (_loading) return;
    _setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final data = await ApiService.getFareBreakdown(id);
      if (!mounted) return;
      _setState(() {
        _raw = data;
        _loading = false;
      });
      unawaited(_resolvePickup());
    } catch (e) {
      debugPrint('[TripReceipt] fare breakdown failed: $e');
      _setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _resolvePickup() async {
    if (!widget.loadNetwork) return;
    final data = _raw;
    final addr = ('${data?['pickup_address'] ?? ''}'.trim().isNotEmpty
            ? '${data!['pickup_address']}'
            : trip.pickup)
        .toLowerCase()
        .trim();
    final generic = addr.isEmpty || addr == 'current location' || addr == 'my location' ||
        addr == 'ubicación actual';
    if (!generic) return;
    final lat = (data?['pickup_lat'] as num?)?.toDouble() ?? trip.pickupLat;
    final lng = (data?['pickup_lng'] as num?)?.toDouble() ?? trip.pickupLng;
    if (lat == null || lng == null) return;
    try {
      final found = await PlacesService(ApiKeys.webServices).reverseGeocode(lat: lat, lng: lng);
      if (!mounted) return;
      if (found != null && found.isNotEmpty) _setState(() => _resolvedPickup = found);
    } catch (e) {
      // The stored phrase stays; a receipt is still a receipt without it.
      debugPrint('[TripReceipt] reverse geocode failed: $e');
    }
  }

  // ── The car render (same chain as before: electric streams from
  // /static on builds that do not carry it) ──────────────────────────

  static String _tierAsset(String tier) {
    switch (tier) {
      case 'electric_pro':
        return 'assets/images/car_electric.png';
      case 'premium':
        return 'assets/images/cruisert_suvxl.png';
      case 'vip':
        return 'assets/images/cruisert1.png';
      case 'compact':
        return 'assets/images/cruisert_compact.png';
      default:
        return 'assets/images/cruisert3.png';
    }
  }

  Widget _carImage(String tier) {
    final asset = _tierAsset(tier);
    return SizedBox(
      width: 92,
      height: 40,
      child: Image.asset(
        asset,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => asset.endsWith('car_electric.png')
            ? otaImageFallback(
                'car_electric.png',
                Image.asset(
                  'assets/images/cruisert_compact.png',
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              )
            : const SizedBox.shrink(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final media = MediaQuery.of(context);
    return Scaffold(
      backgroundColor: kReceiptPage,
      body: Column(
        children: [
          SizedBox(height: media.padding.top),
          ReceiptTopBar(title: s.receiptPageTitle),
          Expanded(child: _body(s, media)),
        ],
      ),
    );
  }

  Widget _body(S s, MediaQueryData media) {
    final raw = _raw;
    if (raw == null) {
      return Center(
        child: _failed
            ? TextButton(
                onPressed: _load,
                child: Text(s.receiptLoadError,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: kReceiptMuted, fontSize: 15)),
              )
            : const SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(strokeWidth: 2.4, color: kReceiptGold),
              ),
      );
    }
    final d = ReceiptData.fromBreakdown(raw, es: s.isSpanish);
    final pickupAt = d.pickupAt;
    final dropoffAt = d.dropoffAt;
    final dayOf = pickupAt ?? d.requestedAt ?? trip.createdAt;
    final hours = receiptHoursLine(s, pickupAt ?? d.requestedAt, dropoffAt);
    final miles = d.miles;
    final minutes = d.minutes;
    final chip = [
      if (miles != null) receiptMiles(miles),
      if (minutes != null) receiptMinutes(minutes),
    ].join(' · ');
    final pickupAddress = _resolvedPickup ??
        (d.pickupAddress.isNotEmpty ? d.pickupAddress : trip.pickup);
    final dropoffAddress = d.dropoffAddress.isNotEmpty ? d.dropoffAddress : trip.dropoff;

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(18, 8, 18, 28 + media.padding.bottom),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: ReceiptHeadline(
            date: s.receiptLongDate(dayOf),
            subline: [hours, s.receiptTierName(d.tier)].where((p) => p.isNotEmpty).join(' · '),
          ),
        ),
        const SizedBox(height: 18),
        ReceiptRouteCard(
          pickup: d.pickup,
          dropoff: d.dropoff,
          stops: d.stops,
          pickupAddress: pickupAddress,
          dropoffAddress: dropoffAddress,
          pickupTime: pickupAt == null ? null : s.receiptClock(pickupAt),
          dropoffTime: dropoffAt == null ? null : s.receiptClock(dropoffAt),
          chip: chip,
          loadNetwork: widget.loadNetwork,
        ),
        const SizedBox(height: 14),
        _totalCard(s, d),
        if (d.driver != null) ...[
          const SizedBox(height: 14),
          _driverCard(s, d),
        ],
        const SizedBox(height: 14),
        ReceiptFactsGrid(facts: [
          (s.receiptDistance, miles == null ? '—' : receiptMiles(miles)),
          (s.receiptDuration, minutes == null ? '—' : receiptMinutes(minutes)),
          (s.receiptPickup, pickupAt == null ? '—' : s.receiptClock(pickupAt)),
          (s.receiptArrival, dropoffAt == null ? '—' : s.receiptClock(dropoffAt)),
        ]),
        const SizedBox(height: 26),
        Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 10),
          child: Text(
            s.receiptOptions,
            style: const TextStyle(
                color: kReceiptMuted, fontSize: 12.5, fontWeight: FontWeight.w700, letterSpacing: 1.6),
          ),
        ),
        ReceiptCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              ReceiptOptionRow(
                key: const ValueKey('receipt-waybill'),
                icon: Icons.description_outlined,
                title: s.receiptTripWaybill,
                subtitle: s.receiptWaybillSub,
                gold: true,
                onTap: () => openTripWaybill(context, tripId: d.tripId, showLicense: false),
              ),
              // The PDF and the email exist once the trip has ended.
              if (d.isFinal) ...[
                _optionDivider(),
                ReceiptOptionRow(
                  key: const ValueKey('receipt-pdf'),
                  icon: Icons.download_rounded,
                  title: s.receiptDownloadPdf,
                  busy: _sendingPdf,
                  onTap: () => _downloadPdf(d.tripId),
                ),
                if ('${raw['receipt_email_masked'] ?? ''}'.trim().isNotEmpty) ...[
                  _optionDivider(),
                  ReceiptOptionRow(
                    key: const ValueKey('receipt-email'),
                    icon: Icons.mail_outline_rounded,
                    title: s.receiptSendEmail,
                    subtitle: '${raw['receipt_email_masked']}',
                    busy: _sendingEmail,
                    onTap: () => _sendEmail(d.tripId),
                  ),
                ],
              ],
              _optionDivider(),
              ReceiptOptionRow(
                key: const ValueKey('receipt-help'),
                icon: Icons.help_outline_rounded,
                title: s.receiptHelp,
                subtitle: s.receiptHelpSub,
                onTap: () => _openHelp(d.tripId),
              ),
            ],
          ),
        ),
        const SizedBox(height: 22),
        Center(
          child: Text(
            s.receiptFooter(d.receiptNumber),
            style: TextStyle(color: Colors.white.withValues(alpha: 0.35), fontSize: 12.5),
          ),
        ),
      ],
    );
  }

  Widget _optionDivider() => Padding(
        padding: const EdgeInsets.only(left: 74),
        child: Container(height: 1, color: Colors.white.withValues(alpha: 0.07)),
      );

  /// The PDF through the share sheet (save to Files, Mail, print…).
  Future<void> _downloadPdf(int tripId) async {
    if (_sendingPdf) return;
    final s = S.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    _setState(() => _sendingPdf = true);
    try {
      final bytes = await ApiService.downloadTripReceiptPdf(tripId, lang: s.isSpanish ? 'es' : 'en');
      if (!mounted) return;
      await Share.shareXFiles([
        XFile.fromData(bytes, mimeType: 'application/pdf', name: 'cruise_receipt_$tripId.pdf'),
      ]);
    } catch (e) {
      debugPrint('[TripReceipt] PDF failed: $e');
      messenger?.showSnackBar(SnackBar(content: Text(s.receiptPdfFailed)));
    } finally {
      _setState(() => _sendingPdf = false);
    }
  }

  /// The receipt to the account's own email.
  Future<void> _sendEmail(int tripId) async {
    if (_sendingEmail) return;
    final s = S.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    _setState(() => _sendingEmail = true);
    try {
      final to = await ApiService.emailTripReceipt(tripId, lang: s.isSpanish ? 'es' : 'en');
      if (!mounted) return;
      messenger?.showSnackBar(SnackBar(content: Text(s.receiptEmailSent(to))));
    } catch (e) {
      debugPrint('[TripReceipt] email failed: $e');
      messenger?.showSnackBar(SnackBar(content: Text(s.receiptEmailFailed)));
    } finally {
      _setState(() => _sendingEmail = false);
    }
  }

  /// The support chat every other entry uses, keyed to this trip.
  void _openHelp(int tripId) {
    Navigator.maybeOf(context)?.push(slideFromRightRoute<void>(
      CruiseSupportChatScreen(sessionKey: 'trip:$tripId'),
    ));
  }

  (String, Color, IconData) _pill(S s, ReceiptData d) {
    if (d.cancelled) return (s.receiptCancelled, kReceiptRed, Icons.cancel_rounded);
    if (!d.isFinal) return (s.receiptInProgress, kReceiptGold, Icons.schedule_rounded);
    const settled = {'paid', 'refunded', 'partial', 'pending_refund'};
    if (settled.contains(d.paymentStatus)) {
      return (s.receiptPaid, kReceiptGreen, Icons.check_circle_rounded);
    }
    if (d.totalCents <= 0 || d.paymentStatus == 'not_required') {
      return (s.receiptNoCharge, kReceiptGreen, Icons.check_circle_rounded);
    }
    return (s.receiptPending, const Color(0xFFF5A623), Icons.schedule_rounded);
  }

  Widget _totalCard(S s, ReceiptData d) {
    final (pillText, pillColor, pillIcon) = _pill(s, d);
    final saved = d.promoSavedCents;
    final method = d.paymentMethod;
    final paid = pillColor == kReceiptGreen && !d.cancelled;
    return ReceiptCard(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(s.receiptTotal,
                  style: const TextStyle(color: kReceiptMuted, fontSize: 15, fontWeight: FontWeight.w500)),
              const Spacer(),
              ReceiptStatusPill(text: pillText, color: pillColor, icon: pillIcon),
            ],
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              receiptMoney(d.totalCents),
              key: const ValueKey('receipt-total'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 42,
                fontWeight: FontWeight.w900,
                letterSpacing: -1,
              ),
            ),
          ),
          if (saved > 0) ...[
            const SizedBox(height: 2),
            Text(s.receiptSaved(receiptMoney(saved)),
                style: const TextStyle(color: kReceiptGreen, fontSize: 14.5, fontWeight: FontWeight.w700)),
          ],
          receiptHairline(vertical: 12),
          for (final l in d.lines)
            ReceiptMoneyRow(
              label: l.label,
              detail: l.detail,
              amount: receiptMoney(l.cents),
              color: l.isCredit ? kReceiptGreen : Colors.white,
            ),
          if (method.isNotEmpty && paid) ...[
            receiptHairline(vertical: 8),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  const Icon(Icons.credit_card_rounded, color: kReceiptMuted, size: 18),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(s.receiptPaidWith(method),
                        style: const TextStyle(color: kReceiptMuted, fontSize: 14)),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  Widget _driverCard(S s, ReceiptData d) {
    final drv = d.driver!;
    String t(String k) => '${drv[k] ?? ''}'.trim();
    final name = t('name');
    final photo = t('photo_url');
    final rating = (drv['rating'] as num?)?.toDouble();
    final plate = t('plate');
    final car = vehicleCarLine(
      make: t('vehicle_make'),
      model: t('vehicle_model'),
      color: t('vehicle_color'),
      es: s.isSpanish,
    );
    final initials = name
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .take(2)
        .map((p) => p[0].toUpperCase())
        .join();
    final stars = d.myRating;
    return ReceiptCard(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 52,
                height: 52,
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: kReceiptGold.withValues(alpha: 0.8), width: 1.6),
                ),
                child: ClipOval(
                  child: photo.isEmpty
                      ? _initialsDisc(initials)
                      : Image(
                          image: CachedNetworkImageProvider(photo),
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => _initialsDisc(initials),
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name.isEmpty ? '—' : name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        if (rating != null) ...[
                          const Icon(Icons.star_rounded, color: kReceiptGold, size: 17),
                          const SizedBox(width: 3),
                          Text('${rating.toStringAsFixed(1)} · ',
                              style: const TextStyle(color: kReceiptMuted, fontSize: 14)),
                        ],
                        Flexible(
                          child: Text(s.receiptYourDriver,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: kReceiptMuted, fontSize: 14)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (plate.isNotEmpty) ...[
                const SizedBox(width: 10),
                LicensePlate(
                  plate: plate,
                  state: t('plate_state'),
                  label: s.plateLabel.toUpperCase(),
                ),
              ],
            ],
          ),
          receiptHairline(),
          Row(
            children: [
              _carImage(d.tier),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (car.isNotEmpty)
                      Text(car,
                          style: const TextStyle(color: Colors.white, fontSize: 15.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(s.receiptTierName(d.tier),
                        style: const TextStyle(
                            color: kReceiptGold, fontSize: 13.5, fontWeight: FontWeight.w800, letterSpacing: 0.6)),
                  ],
                ),
              ),
            ],
          ),
          receiptHairline(),
          Row(
            children: [
              Expanded(
                child: Text(s.receiptYourRating,
                    style: const TextStyle(color: Colors.white, fontSize: 15)),
              ),
              if (stars == null)
                Text(s.receiptNotRated, style: const TextStyle(color: kReceiptMuted, fontSize: 14))
              else
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 1; i <= 5; i++)
                      Icon(
                        i <= stars ? Icons.star_rounded : Icons.star_outline_rounded,
                        color: i <= stars ? kReceiptGold : Colors.white24,
                        size: 21,
                      ),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _initialsDisc(String initials) => ColoredBox(
        color: const Color(0xFF24242C),
        child: Center(
          child: initials.isEmpty
              ? const Icon(Icons.person_rounded, color: kReceiptGold, size: 26)
              : Text(initials,
                  style: const TextStyle(color: kReceiptGold, fontSize: 17, fontWeight: FontWeight.w800)),
        ),
      );
}
