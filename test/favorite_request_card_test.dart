// Favorite drivers (owner 2026-12-26), screens 4 and 5: the rider's
// reservation page while the favorite is being asked — "Pediste a Carlos
// M." / "Esperando que confirme · le quedan 24 min" / "Si Carlos no puede…"
// and "Cambiar a cualquier conductor" — and once they took it, "Tu favorito
// confirmó". The minutes count down by themselves and the page follows the
// server without being reopened (rule #93).
import 'dart:io';

import 'package:cruise_app/services/favorite_drivers_service.dart';
import 'package:cruise_app/widgets/favorite/favorite_request_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'favorite_test_kit.dart';

FavoriteRequestView _view(
  FavoriteRequestState state, {
  DateTime? deadline,
  FavoriteDriver? driver,
}) =>
    FavoriteRequestView(
      state: state,
      driver: driver ?? carlos(),
      deadline: deadline,
      ridesTogether: 14,
    );

void main() {
  group('the card', () {
    testWidgets('waiting: who was asked, the minutes left, what happens if not', (tester) async {
      await pumpFav(
        tester,
        FavoriteRequestCard(
          view: _view(FavoriteRequestState.waiting),
          minutes: 24,
          onSwitch: () {},
        ),
      );
      expect(find.text('Pediste a Carlos M.'), findsOneWidget);
      expect(find.text('Esperando que confirme · le quedan 24 min'), findsOneWidget);
      expect(find.text('Si Carlos no puede, buscamos otro conductor y te avisamos.'),
          findsOneWidget);
      expect(find.text('Cambiar a cualquier conductor'), findsOneWidget);
      expect(find.byKey(const ValueKey('fav-heart-badge')), findsOneWidget);
    });

    testWidgets('a clock that has not started shows no minutes', (tester) async {
      await pumpFav(tester,
          FavoriteRequestCard(view: _view(FavoriteRequestState.waiting), minutes: null));
      expect(find.text('Esperando que confirme'), findsOneWidget);
    });

    testWidgets('under 2 hours: asked together with everyone', (tester) async {
      await pumpFav(tester,
          FavoriteRequestCard(view: _view(FavoriteRequestState.open), minutes: null));
      expect(find.text('Le avisamos junto con otros conductores'), findsOneWidget);
    });

    testWidgets('in English', (tester) async {
      await pumpFav(
        tester,
        FavoriteRequestCard(
            view: _view(FavoriteRequestState.waiting), minutes: 24, onSwitch: () {}),
        lang: 'en',
      );
      expect(find.text('You requested Carlos M.'), findsOneWidget);
      expect(find.text('Waiting for confirmation · 24 min left'), findsOneWidget);
      expect(find.text('If Carlos cannot, we find another driver and let you know.'),
          findsOneWidget);
      expect(find.text('Switch to any driver'), findsOneWidget);
    });

    testWidgets('360 wide with a long name: no overflow', (tester) async {
      await pumpFav(
        tester,
        FavoriteRequestCard(
          view: _view(FavoriteRequestState.waiting, driver: longName()),
          minutes: 24,
          onSwitch: () {},
        ),
        size: kSmallPhone,
      );
      expect(tester.takeException(), isNull);
      expect(
          find.text(
              'Si Maximiliano Alejandro no puede, buscamos otro conductor y te avisamos.'),
          findsOneWidget);
    });
  });

  group('alive without reopening', () {
    testWidgets('the minutes count down on their own tick — no outside rebuild', (tester) async {
      var now = DateTime(2026, 12, 26, 9, 0, 0);
      final c = FavoriteRequestController(
        tripId: 868,
        clock: () => now,
        loader: (_) async => _view(FavoriteRequestState.waiting,
            deadline: DateTime(2026, 12, 26, 9, 24, 0)),
      )..start();
      var outsideBuilds = 0;
      await pumpFav(
        tester,
        Builder(builder: (context) {
          outsideBuilds++;
          return FavoriteRequestPanel(
            controller: c,
            orElse: (_) => const Text('Buscando conductor'),
          );
        }),
      );
      expect(find.text('Esperando que confirme · le quedan 24 min'), findsOneWidget);
      final builds = outsideBuilds;

      now = now.add(const Duration(seconds: 61));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Esperando que confirme · le quedan 23 min'), findsOneWidget);

      now = now.add(const Duration(minutes: 22, seconds: 30));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Esperando que confirme · le queda 1 min'), findsOneWidget);
      expect(outsideBuilds, builds, reason: 'the card redrew itself');
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    });

    testWidgets('time is up: it asks the server again and follows what it says', (tester) async {
      var now = DateTime(2026, 12, 26, 9, 0, 0);
      var reads = 0;
      var state = FavoriteRequestState.waiting;
      final c = FavoriteRequestController(
        tripId: 868,
        clock: () => now,
        loader: (_) async {
          reads++;
          return _view(state,
              deadline: state == FavoriteRequestState.waiting
                  ? DateTime(2026, 12, 26, 9, 0, 30)
                  : null);
        },
      )..start();
      addTearDown(c.dispose);
      await pumpFav(
        tester,
        FavoriteRequestPanel(
            controller: c, orElse: (_) => const Text('Buscando conductor')),
      );
      expect(find.byType(FavoriteRequestCard), findsOneWidget);
      final before = reads;

      now = now.add(const Duration(seconds: 31)); // the 30 minutes ran out
      state = FavoriteRequestState.passed; // the server opened it to everyone
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 10));
      await tester.pump(const Duration(milliseconds: 400));

      expect(reads, greaterThan(before));
      expect(find.byType(FavoriteRequestCard), findsNothing);
      expect(find.text('Buscando conductor'), findsOneWidget);
    });

    testWidgets('the app\'s "a reservation changed" signal re-reads at once', (tester) async {
      final signal = ValueNotifier<int>(0);
      addTearDown(signal.dispose);
      var state = FavoriteRequestState.waiting;
      final c = FavoriteRequestController(
        tripId: 868,
        refreshOn: signal,
        loader: (_) async => _view(state,
            deadline: DateTime.now().add(const Duration(minutes: 20))),
      )..start();
      addTearDown(c.dispose);
      await pumpFav(
        tester,
        FavoriteRequestPanel(
            controller: c, orElse: (_) => const Text('el conductor')),
      );
      expect(find.byType(FavoriteRequestCard), findsOneWidget);

      state = FavoriteRequestState.taken; // Carlos took it: a push arrived
      signal.value++;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(FavoriteRequestCard), findsNothing);
      expect(find.text('el conductor'), findsOneWidget);
      expect(c.view!.state, FavoriteRequestState.taken);
    });

    testWidgets('no answer keeps what is shown', (tester) async {
      var fail = false;
      final c = FavoriteRequestController(
        tripId: 868,
        loader: (_) async => fail
            ? null
            : _view(FavoriteRequestState.waiting,
                deadline: DateTime.now().add(const Duration(minutes: 20))),
      )..start();
      await pumpFav(tester,
          FavoriteRequestPanel(controller: c, orElse: (_) => const Text('x')));
      fail = true;
      await c.refresh();
      await tester.pump();
      expect(find.byType(FavoriteRequestCard), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
    });

    testWidgets('"Cambiar a cualquier conductor" asks first, then the card leaves', (tester) async {
      var switched = 0;
      final c = FavoriteRequestController(
        tripId: 868,
        loader: (_) async => _view(FavoriteRequestState.waiting,
            deadline: DateTime.now().add(const Duration(minutes: 20))),
        switcher: (_) async {
          switched++;
          return _view(FavoriteRequestState.cancelled);
        },
      )..start();
      addTearDown(c.dispose);
      await pumpFav(
        tester,
        Builder(
          builder: (context) => FavoriteRequestPanel(
            controller: c,
            orElse: (_) => const Text('Buscando conductor'),
            onSwitch: () async {
              final ok = await confirmSwitchToAnyDriver(context, 'Carlos');
              if (ok) await c.switchToAny();
            },
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('favorite-switch-any')));
      await tester.pumpAndSettle(const Duration(milliseconds: 100),
          EnginePhase.sendSemanticsUpdate, const Duration(seconds: 2));
      expect(find.text('¿Cambiar a cualquier conductor?'), findsOneWidget);
      expect(switched, 0, reason: 'nothing changes before the rider confirms');

      await tester.tap(find.byKey(const ValueKey('favorite-switch-confirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(switched, 1);
      expect(find.byType(FavoriteRequestCard), findsNothing);
      expect(find.text('Buscando conductor'), findsOneWidget);
    });

    testWidgets('disposing stops every timer', (tester) async {
      final c = FavoriteRequestController(
        tripId: 868,
        loader: (_) async => _view(FavoriteRequestState.waiting,
            deadline: DateTime.now().add(const Duration(minutes: 20))),
      )..start();
      await tester.pump();
      c.dispose();
      // The test binding fails a test that ends with a timer still pending.
      await tester.pump(const Duration(seconds: 40));
    });
  });

  group('wired into the reservation page', () {
    final page =
        File('lib/screens/ride_booking_confirmed_screen.dart').readAsStringSync();

    test('the card takes the "who is coming" place, fed by the page signal', () {
      expect(page.contains('FavoriteRequestPanel('), isTrue);
      final init = page.indexOf('_fav = FavoriteRequestController(');
      expect(init, isNonNegative);
      expect(
          page.substring(init, init + 300).contains(
              'refreshOn: HomeScreen.scheduledRideRefresh'),
          isTrue);
      expect(page.contains("..removeListener(_onFavoriteChanged)\n      ..dispose();"),
          isTrue);
    });

    test('confirmed: "Tu favorito confirmó" only when the favorite holds it', () {
      final holds = page.indexOf('bool _favoriteHolds(Reservation r)');
      final body = page.substring(holds, holds + 420);
      expect(body.contains('FavoriteRequestState.taken'), isTrue);
      expect(body.contains("r.trip['driver_id']"), isTrue);
      expect(page.contains('_favoriteHolds(r) ? s.favConfirmed : null'), isTrue);
    });

    test('changing to any driver asks first', () {
      final fn = page.indexOf('Future<void> _switchFavoriteToAny()');
      final body = page.substring(fn, fn + 520);
      expect(
          body.indexOf('confirmSwitchToAnyDriver(') <
              body.indexOf('fav.switchToAny()'),
          isTrue);
    });
  });
}
