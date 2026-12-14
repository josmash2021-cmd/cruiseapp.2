import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../config/page_transitions.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/waybill_strings.dart';
import '../../services/api_service.dart';
import '../../widgets/neu_style.dart';

/// The driver's Waybill, laid out like Lyft's (owner 2026-12-14, "hazlo
/// como el de Lyft, que diga waybill y todo"): a light page, "Waybill", and
/// the fields in Lyft's order — what an airport or port officer asks for.
/// English on purpose ([WaybillLabels]). Under the title a clock that keeps
/// ticking, so the officer sees a live screen, not a picture: Miami's TNC
/// rules count an altered waybill as a violation.
///
/// Opened from the navigation panel (driving: ⋮ → Waybill; parked: the
/// whole trip → Waybill) and from the menu. Florida only for now.
class WaybillScreen extends StatefulWidget {
  const WaybillScreen({super.key, this.initial});

  /// What the opener already fetched, painted at once.
  final Map<String, dynamic>? initial;

  @override
  State<WaybillScreen> createState() => _WaybillScreenState();
}

const _page = Color(0xFFF7F8F9);
const _labelC = Color(0xFF333A44);
const _valueC = Color(0xFF5E6670);
const _live = Color(0xFF1E9E4A);
const _brand = Color(0xFFB8901C);

class _WaybillScreenState extends State<WaybillScreen> {
  Map<String, dynamic>? _data;
  bool _failed = false;
  bool _loading = false;
  DateTime _now = DateTime.now();
  Timer? _tick;
  Timer? _refresh;

  void _setState(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  @override
  void initState() {
    super.initState();
    _data = widget.initial;
    _load();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => _setState(() => _now = DateTime.now()));
    // The trip moves on while the officer reads (picked up, dropped off).
    _refresh = Timer.periodic(const Duration(seconds: 30), (_) => _load());
  }

  @override
  void dispose() {
    _tick?.cancel();
    _refresh?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading) return;
    _loading = true;
    final data = await ApiService.getDriverWaybill();
    _loading = false;
    if (!mounted) return;
    _setState(() {
      if (data != null) _data = data;
      _failed = data == null && _data == null;
    });
  }

  String _s(String key) => (_data?[key] ?? '').toString().trim();

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      // Light status-bar icons over the dark top bar.
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: _page,
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _topBar(top),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _topBar(double top) {
    final photo = _s('driver_photo_url');
    return Container(
      padding: EdgeInsets.only(top: top),
      decoration: const BoxDecoration(
        // The app's dark grey like every other page (owner 2026-12-14);
        // the document below stays light, as Lyft's.
        color: neuBase,
        boxShadow: [BoxShadow(color: Color(0x40000000), blurRadius: 6, offset: Offset(0, 2))],
      ),
      child: SizedBox(
        height: 56,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                icon: const Icon(Icons.arrow_back_rounded, color: Colors.white, size: 26),
                onPressed: () => Navigator.maybeOf(context)?.maybePop(),
              ),
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset('assets/images/cruise_logo.png', width: 26, height: 26),
                const SizedBox(width: 7),
                const Text('Cruise in Ride',
                    style: TextStyle(color: _brand, fontSize: 17, fontWeight: FontWeight.w800)),
              ],
            ),
            // The driver's colour photo (Miami OD 18-03 I.1).
            Positioned(
              right: 14,
              child: ClipOval(
                child: SizedBox(
                  width: 36,
                  height: 36,
                  child: photo.isEmpty
                      ? const ColoredBox(
                          color: Color(0xFF2A3550),
                          child: Icon(Icons.person_rounded, color: Color(0xFFB9C3D9), size: 24),
                        )
                      : Image(
                          image: CachedNetworkImageProvider(photo),
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const ColoredBox(color: Color(0xFF2A3550)),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() {
    if (_data == null) {
      if (!_failed) {
        return const Center(child: CircularProgressIndicator(color: _brand, strokeWidth: 2.5));
      }
      return Center(
        child: TextButton(
          onPressed: () {
            _setState(() => _failed = false);
            _load();
          },
          child: Text(S.of(context).waybillLoadError,
              textAlign: TextAlign.center, style: const TextStyle(color: _valueC, fontSize: 15)),
        ),
      );
    }
    final trip = _data!['trip'] is Map ? Map<String, dynamic>.from(_data!['trip'] as Map) : null;
    String t(String k) => (trip?[k] ?? '').toString().trim();
    final done = t('status') == 'completed';
    return RefreshIndicator(
      color: _brand,
      onRefresh: _load,
      child: ListView(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 24 + MediaQuery.paddingOf(context).bottom),
        children: [
          const Text(WaybillLabels.title,
              style: TextStyle(color: _labelC, fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Row(
            children: [
              Container(width: 7, height: 7, decoration: const BoxDecoration(shape: BoxShape.circle, color: _live)),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  '${WaybillLabels.live} · ${WaybillScreenClock.line(_now)}',
                  style: const TextStyle(
                    color: _valueC,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          _field(WaybillLabels.driverName, _s('driver_name')),
          _field(WaybillLabels.plate, _s('plate')),
          _field(WaybillLabels.license, _s('license').isEmpty ? WaybillLabels.notOnFile : _s('license')),
          _field(WaybillLabels.vehicle, _s('vehicle')),
          _field(WaybillLabels.requestedVia, _s('requested_via')),
          if (trip == null)
            _field(WaybillLabels.passengerName, WaybillLabels.noTrip)
          else ...[
            _field(WaybillLabels.passengerName, t('passenger_name')),
            _field(WaybillLabels.from, t('from')),
            _field(WaybillLabels.to, t('to')),
            _field(WaybillLabels.requestedAt, t('requested_at')),
            _field(
              WaybillLabels.status,
              done
                  ? [WaybillLabels.completed, t('completed_at')].where((p) => p.isNotEmpty).join(' · ')
                  : WaybillLabels.inProgress,
            ),
          ],
        ],
      ),
    );
  }

  Widget _field(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 17),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label,
                style: const TextStyle(color: _labelC, fontSize: 15, fontWeight: FontWeight.w700, height: 1.3)),
            const SizedBox(height: 2),
            SelectableText(value.isEmpty ? '—' : value,
                style: const TextStyle(color: _valueC, fontSize: 15, height: 1.4)),
          ],
        ),
      );
}

/// "Mon, Dec 14, 2026 · 7:42:16 PM" — by hand: the app never loads intl's
/// date symbols (see _fmtClock in the booking page).
abstract final class WaybillScreenClock {
  static String _two(int v) => v.toString().padLeft(2, '0');

  static String line(DateTime d) {
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    return '${days[d.weekday - 1]}, ${months[d.month - 1]} ${d.day}, ${d.year} · '
        '$h:${_two(d.minute)}:${_two(d.second)} ${d.hour < 12 ? 'AM' : 'PM'}';
  }
}

/// Opens the Waybill page (the menu and the trip screen). `maybeOf`: the
/// trip screen calls it from a panel callback (rule #26).
Future<void> openWaybill(BuildContext context, {Map<String, dynamic>? initial}) async {
  final nav = Navigator.maybeOf(context);
  if (nav == null) return;
  await nav.push(slideFromRightRoute<void>(WaybillScreen(initial: initial)));
}
