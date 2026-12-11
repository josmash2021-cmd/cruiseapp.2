import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../l10n/profile_strings.dart';
import '../services/api_service.dart';
import '../widgets/driver_public_card.dart';
import 'driver/driver_profile_pages.dart' show ProfilePageScaffold, kProfileGold;

/// What a rider sees about their driver when they tap the driver's photo on
/// the trip (owner 2026-12-11): GET /trips/{id}/driver-profile — photo,
/// "Jhon M.", rating, trips, level, the car, what riders say most and the
/// driver's "About you". Never the phone or the last name.
class DriverPublicProfilePage extends StatefulWidget {
  const DriverPublicProfilePage({super.key, required this.tripId, this.loader});
  final int tripId;

  /// Test seam. Defaults to the server.
  final Future<Map<String, dynamic>?> Function()? loader;

  @override
  State<DriverPublicProfilePage> createState() => _DriverPublicProfilePageState();
}

class _DriverPublicProfilePageState extends State<DriverPublicProfilePage> {
  Map<String, dynamic>? _card;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    Map<String, dynamic>? card;
    try {
      card = await (widget.loader ?? () => ApiService.getTripDriverProfile(widget.tripId))();
    } catch (e) {
      debugPrint('[DriverPublicProfilePage] load failed: $e');
    }
    if (!mounted) return;
    setState(() {
      _card = card ?? _card;
      _failed = card == null && _card == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return ProfilePageScaffold(
      title: s.driverProfileTitle,
      onRefresh: _load,
      children: [
        if (_card != null)
          Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: DriverPublicCard(data: _card!))
        else if (_failed)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 40, 24, 0),
            child: Text(s.profileLoadError,
                textAlign: TextAlign.center, style: TextStyle(color: Colors.white.withValues(alpha: .6))),
          )
        else
          const Padding(
            padding: EdgeInsets.only(top: 80),
            child: Center(child: CircularProgressIndicator(color: kProfileGold, strokeWidth: 2)),
          ),
      ],
    );
  }
}
