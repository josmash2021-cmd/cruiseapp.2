import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guardian for the Lyft-structure / Cruise-visual scheduled-rides map
/// screen.
///
/// Pure source-grep (same style as driver_scheduled_neu_guard_test.dart):
/// the screen needs network, GPS and a native map, so what a unit test CAN
/// pin is that the load-bearing pieces are wired where they belong:
///   1. The map-surface owner id is unique per instance — a shared static
///      id makes the coordinator skip the revoke, the old surface stays
///      alive underneath, and two native MapWidgets crash iOS.
///   2. The Reserve button lives INSIDE the sheet flow, below the ride
///      card — the old floating pill over the map is gone for good.
///   3. The claim keeps the 403/409 error mapping (409 = another driver
///      took it) so the loser reads a sentence instead of a raw exception.
void main() {
  final screen = File('lib/screens/driver/scheduled_rides_map_screen.dart')
      .readAsStringSync();

  group('map surface ownership', () {
    test('owner id is unique per instance', () {
      expect(screen, contains('static int _nextMapSurfaceId'));
      expect(screen, contains("'ScheduledRidesMap-"));
      expect(screen, contains('++_nextMapSurfaceId'));
    });

    test('claims and releases the one surface via the coordinator', () {
      expect(screen, contains('MapSurfaceCoordinator.instance.acquire('));
      expect(screen, contains('MapSurfaceCoordinator.instance.release('));
      expect(screen, contains('surfaceRemoved()'));
    });
  });

  group('reserve button placement', () {
    // The card builder must not contain the Reserve button — it rides
    // right below the card (owner 2026-11-03: the selected ride floats
    // like an offer card, Reservar under it).
    final cardStart = screen.indexOf('Widget _rideCard(');
    final cardEnd = screen.indexOf('Widget _lyftRail(');
    final cardBlock = cardStart >= 0 && cardEnd > cardStart
        ? screen.substring(cardStart, cardEnd)
        : '';

    test('the ride card does not contain the reserve button', () {
      expect(cardBlock, isNotEmpty,
          reason: '_rideCard builder not found — structure changed?');
      expect(cardBlock.contains('_buildReserveButton'), isFalse);
      expect(cardBlock.contains('schedMapReserve'), isFalse);
    });

    test('reserve sits right below the floating card', () {
      final start = screen.indexOf('Widget _buildFloatingDetail(');
      expect(start, greaterThan(-1));
      final block = screen.substring(start, start + 1400);
      // The offer card and its Reservar (owner 2026-11-04).
      final cardIdx = block.indexOf('ReservationOfferCard(');
      final reserveIdx = block.indexOf('ReserveOfferButton(');
      expect(cardIdx, greaterThan(-1));
      expect(reserveIdx, greaterThan(cardIdx),
          reason: 'Reservar builds right after the card, below it.');
    });

    test('no floating reserve pill survives in the root Stack', () {
      expect(screen.contains('_buildReservePill'), isFalse,
          reason:
              'The old floating RESERVE pill over the map was removed — do not bring it back.');
    });
  });

  group('claim error mapping', () {
    final claimStart = screen.indexOf('Future<void> _claimTrip');
    final claimBlock = claimStart >= 0
        // 4000: the taken-on-card branch (2026-11-16) pushed the 409
        // line past the old 3200-char window.
        ? screen.substring(claimStart, claimStart + 4000)
        : '';

    test('403 maps to the out-of-state sentence', () {
      expect(claimBlock, contains('e.statusCode == 403'));
      expect(claimBlock, contains('scheduledOutOfState'));
    });

    test('409 maps to scheduledRideTaken', () {
      // 2026-11-03: a 409 "go_online_first" (inside the last hour, offline)
      // has its own sentence; every other 409 is "taken" — and the taken
      // ride's card closes and the board re-reads at once.
      expect(claimBlock, contains("e.message == 'go_online_first'"));
      expect(claimBlock,
          contains('final taken = e is ApiException && e.statusCode == 409 && !goOnline;'));
      expect(claimBlock, contains('? S.of(context).scheduledRideTaken'));
      expect(claimBlock, contains('if (taken) _dismissSelection();'));
      expect(claimBlock, contains('_loadAvailable(force: taken);'));
    });

    test('success haptic + list refresh on claim', () {
      expect(claimBlock, contains('HapticService.mediumImpact()'));
      expect(claimBlock, contains('_loadAvailable(force: true)'));
    });
  });

  group('push deep-link into the ride detail (user spec 2026-09-27)', () {
    test('the screen takes initialTripId and selects it once data + map are up',
        () {
      expect(screen, contains('final int? initialTripId'));
      expect(screen, contains('_pendingSelectTripId = widget.initialTripId'));
      expect(screen, contains('void _tryConsumePendingSelect()'),
          reason: 'the selection waits for BOTH the fresh list and the live '
              'map — drawing the route pre-map leaves a detail with no line');
      expect(screen, contains('_selectTrip(hit)'));
    });

    test('a trip gone from the fresh list gets an honest toast', () {
      expect(screen, contains('scheduledRideNoLongerAvailable'),
          reason: 'claimed by another driver / filtered out must never be a '
              'silent no-op');
    });

    test('main.dart routes the scheduled_ride tap to this screen', () {
      final main = File('lib/main.dart').readAsStringSync();
      expect(main.contains("if (type == 'scheduled_ride')"), isTrue,
          reason: 'before this there was NO handler — the tap did nothing');
      expect(
          main.contains('ScheduledRidesMapScreen(initialTripId: tripId)'),
          isTrue);
      expect(main.contains("if (mode != 'driver') return;"), isTrue,
          reason: 'the marketplace is drivers-only — role gate on the tap');
    });

    test('the backend fan-out replaced the country-wide topic broadcast', () {
      final trips = File('backend/routers/trips.py').readAsStringSync();
      final payments = File('backend/routers/payments.py').readAsStringSync();
      final broadcast =
          File('backend/services/scheduled_broadcast.py').readAsStringSync();
      expect(trips.contains('notify_new_scheduled_ride(trip.id)'), isTrue);
      expect(payments.contains('notify_new_scheduled_ride(trip.id)'), isTrue);
      expect(trips.contains('topic="drivers_available"'), isFalse,
          reason: 'the state-less broadcast is what spammed every driver in '
              'the country — it must not come back');
      expect(broadcast.contains('_state_for'), isTrue,
          reason: 'the state filter is the headline ask');
      expect(broadcast.contains('"Open to accept the ride"'), isTrue,
          reason: 'bare body — no price, no addresses');
    });
  });

  group('browse error surfaces the real reason (2026-10-26)', () {
    test('never raw ApiException; 403 reads as account under review', () {
      // Since 2026-10-31 through the shared friendlyLoadError (no signal
      // printed "ClientException with SocketException…" — the non-API
      // branch still fell through to e.toString()).
      expect(screen, contains('friendlyLoadError(context, e, pendingOn403: true)'));
      final helper = File('lib/utils/friendly_load_error.dart').readAsStringSync();
      expect(helper, contains('return s.accountPendingDesc;'));
      expect(screen, isNot(contains('_errorAvail = e.toString();')),
          reason: 'raw wrapper made drivers think the marketplace was down');
    });
  });

  test('sheet title is always a count, 0 included', () {
    // Owner spec 2026-10-31: "0 Rides available", then 2, 3, 4...
    final l10n = File('lib/l10n/app_localizations.dart').readAsStringSync();
    expect(screen, contains('s.schedMapRidesAvailable(trips.length),'));
    expect(screen, isNot(contains('s.schedMapAvailable')));
    expect(l10n, contains("'\$count Rides available'"));
    expect(l10n, contains("'\$count Viajes disponibles'"));
  });
}
