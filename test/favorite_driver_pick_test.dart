// Favorite drivers (owner 2026-12-26), screens 2 and 3: while RESERVING,
// a row "Conductor · Cualquier conductor" opens "¿Quién te lleva?", where
// the rider may pick one of their favorites. A ride for now never shows
// the row; neither does a rider with no favorites. A favorite whose car
// cannot take the picked category is dimmed and cannot be chosen. And the
// reservation is never held up by any of it.
import 'dart:io';

import 'package:cruise_app/services/favorite_drivers_service.dart';
import 'package:cruise_app/widgets/favorite/favorite_bits.dart';
import 'package:cruise_app/widgets/favorite/favorite_driver_pick.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'favorite_test_kit.dart';

final _now = DateTime(2026, 12, 26, 9, 0);
final _tomorrow = DateTime(2026, 12, 27, 11, 0);

FavoritePickController _ctrl(List<FavoriteDriver>? list,
        {List<String>? log}) =>
    FavoritePickController(
      listLoader: (tier) async {
        log?.add('list:$tier');
        return list;
      },
      intent: (id, at, tier) async {
        log?.add('intent:$id:$tier');
        return (exclusive: true, waitMinutes: 30);
      },
      clear: () async => log?.add('clear'),
      ask: (trip, id) async {
        log?.add('ask:$trip:$id');
        return FavoriteRequestView(
            state: FavoriteRequestState.waiting, driver: carlos());
      },
    );

Future<void> _pumpSheet(
  WidgetTester tester, {
  required List<FavoriteDriver> favorites,
  FavoriteDriver? picked,
  DateTime? at,
  String lang = 'es',
  Size size = kPhone,
  void Function(FavoriteSheetResult)? onDone,
}) =>
    pumpFav(
      tester,
      FavoriteDriverSheet(
        favorites: favorites,
        picked: picked,
        tier: 'vip',
        scheduledAt: at ?? _tomorrow,
        now: _now,
        onDone: onDone ?? (_) {},
      ),
      lang: lang,
      size: size,
      atBottom: true,
    );

void main() {
  group('the row', () {
    testWidgets('a reservation with favorites: "Conductor · Cualquier conductor"', (tester) async {
      final c = _ctrl([carlos(canTake: true)]);
      addTearDown(c.dispose);
      await pumpFav(tester,
          FavoriteDriverRow(controller: c, tier: 'vip', scheduledAt: _tomorrow));
      expect(find.text('Conductor'), findsOneWidget);
      expect(find.text('Cualquier conductor'), findsOneWidget);
      expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);
    });

    testWidgets('a ride for now never shows it — and never asks the server', (tester) async {
      final log = <String>[];
      final c = _ctrl([carlos(canTake: true)], log: log);
      addTearDown(c.dispose);
      await pumpFav(tester,
          FavoriteDriverRow(controller: c, tier: 'vip', scheduledAt: null));
      expect(find.byKey(const ValueKey('favorite-driver-row')), findsNothing);
      expect(log, isEmpty);
    });

    testWidgets('no favorites, or a server without the feature: no row', (tester) async {
      final none = _ctrl(const []);
      addTearDown(none.dispose);
      await pumpFav(tester,
          FavoriteDriverRow(controller: none, tier: 'vip', scheduledAt: _tomorrow));
      expect(find.byKey(const ValueKey('favorite-driver-row')), findsNothing);

      final dead = _ctrl(null);
      addTearDown(dead.dispose);
      await pumpFav(tester,
          FavoriteDriverRow(controller: dead, tier: 'vip', scheduledAt: _tomorrow));
      expect(find.byKey(const ValueKey('favorite-driver-row')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('tapping opens the sheet; picking Carlos shows him on the row', (tester) async {
      final c = _ctrl([carlos(canTake: true), rosa(canTake: false)]);
      addTearDown(c.dispose);
      await pumpFav(tester,
          FavoriteDriverRow(controller: c, tier: 'vip', scheduledAt: _tomorrow));
      await tester.tap(find.byKey(const ValueKey('favorite-driver-row')));
      await tester.pumpAndSettle();
      expect(find.text('¿Quién te lleva?'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('fav-option-469')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('fav-sheet-button')));
      await tester.pumpAndSettle();

      expect(find.text('¿Quién te lleva?'), findsNothing);
      expect(c.picked?.driverId, 469);
      expect(find.text('Carlos M. · favorito'), findsOneWidget);
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
    });

    testWidgets('another category his car cannot take: the pick is dropped', (tester) async {
      final lists = {
        'premium': [carlos(canTake: true)],
        'vip': [carlos(canTake: false)],
      };
      final c = FavoritePickController(listLoader: (t) async => lists[t]);
      addTearDown(c.dispose);
      await c.load('premium');
      c.pick(c.favorites.single);
      expect(c.picked, isNotNull);
      await c.load('vip');
      expect(c.picked, isNull);
      expect(c.hasFavorites, isTrue, reason: 'still listed, dimmed');
    });

    testWidgets('360 wide with a long name: one line, no overflow', (tester) async {
      final c = _ctrl([longName(canTake: true)]);
      addTearDown(c.dispose);
      await c.load('electric_pro');
      c.pick(c.favorites.single);
      await pumpFav(
        tester,
        FavoriteDriverRow(
            controller: c, tier: 'electric_pro', scheduledAt: _tomorrow),
        size: kSmallPhone,
        lang: 'en',
      );
      expect(find.text('Driver'), findsOneWidget);
      expect(find.text('Maximiliano Alejandro F. · favorite'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('"¿Quién te lleva?"', () {
    testWidgets('any driver, then the favorites with car, category and rides', (tester) async {
      await _pumpSheet(tester,
          favorites: [carlos(canTake: true), rosa(canTake: false)]);
      expect(find.text('¿Quién te lleva?'), findsOneWidget);
      expect(find.text('Mañana 11:00 AM'), findsOneWidget);
      expect(find.text('Cualquier conductor'), findsOneWidget);
      expect(find.text('El primero disponible cerca de ti'), findsOneWidget);
      expect(find.text('TUS FAVORITOS'), findsOneWidget);
      expect(find.text('Carlos M.'), findsOneWidget);
      expect(find.text('4.9'), findsOneWidget);
      expect(find.text('Suburban negro · VIP'), findsOneWidget);
      expect(find.text('14 viajes contigo'), findsOneWidget);
      expect(find.byKey(const ValueKey('fav-heart-badge')), findsNWidgets(2));
      // Nothing picked yet: any driver is on, no note, the plain button.
      expect(tester.widget<FavRadio>(find.descendant(
              of: find.byKey(const ValueKey('fav-option-any')),
              matching: find.byType(FavRadio))).on, isTrue);
      expect(find.byKey(const ValueKey('fav-sheet-note')), findsNothing);
      expect(find.text('Usar cualquier conductor'), findsOneWidget);
    });

    testWidgets('a favorite without a car for the category is dimmed and cannot be picked', (tester) async {
      FavoriteSheetResult? result;
      await _pumpSheet(tester,
          favorites: [carlos(canTake: true), rosa(canTake: false)],
          onDone: (r) => result = r);
      expect(find.text('Camry gris'), findsOneWidget);
      expect(find.text('No tiene carro VIP'), findsOneWidget);
      expect(find.byKey(const ValueKey('fav-option-dim-242')), findsOneWidget);
      expect(
          tester.widget<Opacity>(find.byKey(const ValueKey('fav-option-dim-242'))).opacity,
          lessThan(0.5));

      await tester.tap(find.byKey(const ValueKey('fav-option-242')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Usar cualquier conductor'), findsOneWidget,
          reason: 'the dimmed one is not selectable');
      await tester.tap(find.byKey(const ValueKey('fav-sheet-button')));
      expect(result!.driver, isNull);
    });

    testWidgets('picking Carlos: the note and "Pedir a Carlos"', (tester) async {
      FavoriteSheetResult? result;
      await _pumpSheet(tester,
          favorites: [carlos(canTake: true)], onDone: (r) => result = r);
      await tester.tap(find.byKey(const ValueKey('fav-option-469')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(
          find.text(
              'Le avisamos primero a Carlos. Si no la toma en 30 min, pasa a otros conductores.'),
          findsOneWidget);
      expect(find.text('Pedir a Carlos'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('fav-sheet-button')));
      expect(result!.driver!.driverId, 469);
    });

    testWidgets('back to any driver clears the pick', (tester) async {
      FavoriteSheetResult? result;
      await _pumpSheet(tester,
          favorites: [carlos(canTake: true)],
          picked: carlos(canTake: true),
          onDone: (r) => result = r);
      expect(find.text('Pedir a Carlos'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('fav-option-any')));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byKey(const ValueKey('fav-sheet-button')));
      expect(result!.driver, isNull);
    });

    testWidgets('a pickup under 2 hours away: nobody waits, and the note says it', (tester) async {
      await _pumpSheet(tester,
          favorites: [carlos(canTake: true)],
          picked: carlos(canTake: true),
          at: _now.add(const Duration(minutes: 90)));
      expect(
          find.text(
              'Tu recogida es en menos de 2 horas: le avisamos a Carlos y a otros conductores a la vez.'),
          findsOneWidget);
    });

    test('the minutes alone mirror the server: 30, never past the 2-hour mark', () {
      DateTime inMin(int m) => _now.add(Duration(minutes: m));
      expect(favoriteExclusiveMinutes(inMin(24 * 60), _now), 30);
      expect(favoriteExclusiveMinutes(inMin(150), _now), 30);
      expect(favoriteExclusiveMinutes(inMin(140), _now), 20);
      expect(favoriteExclusiveMinutes(inMin(125), _now), 5);
      expect(favoriteExclusiveMinutes(inMin(124), _now), isNull);
      expect(favoriteExclusiveMinutes(inMin(60), _now), isNull);
    });

    testWidgets('in English', (tester) async {
      await _pumpSheet(tester,
          favorites: [carlos(canTake: true), rosa(canTake: false)],
          picked: carlos(canTake: true),
          lang: 'en');
      expect(find.text('Who drives you?'), findsOneWidget);
      expect(find.text('Any driver'), findsOneWidget);
      expect(find.text('The first one available near you'), findsOneWidget);
      expect(find.text('YOUR FAVORITES'), findsOneWidget);
      expect(find.text('Black Suburban · VIP'), findsOneWidget);
      expect(find.text('14 rides with you'), findsOneWidget);
      expect(find.text('Gray Camry'), findsOneWidget);
      expect(find.text('No VIP car'), findsOneWidget);
      expect(
          find.text(
              'We ask Carlos first. If it is not taken in 30 min, it goes to other drivers.'),
          findsOneWidget);
      expect(find.text('Request Carlos'), findsOneWidget);
    });

    testWidgets('360 wide, long names: no overflow, the button stays on screen', (tester) async {
      await _pumpSheet(tester,
          favorites: [longName(canTake: true), carlos(canTake: true), rosa(canTake: false)],
          picked: longName(canTake: true),
          size: kSmallPhone);
      expect(tester.takeException(), isNull);
      expect(find.text('Pedir a Maximiliano Alejandro'), findsOneWidget);
      final button = tester.getRect(find.byKey(const ValueKey('fav-sheet-button')));
      expect(button.bottom, lessThanOrEqualTo(800));
      expect(button.width, 360 - 36);
    });

    testWidgets('ten favorites on a small phone: the list scrolls, the button does not leave', (tester) async {
      final many = [
        for (var i = 0; i < 10; i++)
          FavoriteDriver(
              driverId: 1000 + i,
              name: 'Driver $i.',
              firstName: 'Driver$i',
              rating: 4.8,
              vehicleMake: 'Toyota',
              vehicleModel: 'Camry',
              vehicleColor: 'gray',
              vehicleType: 'standard',
              ridesTogether: i + 1,
              canTake: true),
      ];
      await _pumpSheet(tester, favorites: many, size: kSmallPhone);
      expect(tester.takeException(), isNull);
      final sheet = tester.getRect(find.byType(FavoriteDriverSheet));
      expect(sheet.top, greaterThanOrEqualTo(0));
      final button = tester.getRect(find.byKey(const ValueKey('fav-sheet-button')));
      expect(button.bottom, lessThanOrEqualTo(800));
      expect(find.byType(SingleChildScrollView), findsWidgets);
    });

    testWidgets('the button clears the system navigation bar whole (Android)', (tester) async {
      tester.view.physicalSize = kSmallPhone * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(favApp(
        MediaQuery(
          data: const MediaQueryData(
              size: kSmallPhone, padding: EdgeInsets.only(bottom: 48)),
          child: Scaffold(
            body: Stack(children: [
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: FavoriteDriverSheet(
                  favorites: [carlos(canTake: true)],
                  picked: null,
                  tier: 'vip',
                  scheduledAt: _tomorrow,
                  now: _now,
                  onDone: (_) {},
                ),
              ),
            ]),
          ),
        ),
      ));
      await tester.pump();
      final button = tester.getRect(find.byKey(const ValueKey('fav-sheet-button')));
      expect(button.bottom, lessThanOrEqualTo(800 - 48 - 16));
    });
  });

  group('reserving', () {
    test('with a favorite: the server hears it BEFORE the reservation, then is asked for the trip', () async {
      final log = <String>[];
      final c = _ctrl([carlos(canTake: true)], log: log);
      await c.load('vip');
      c.pick(c.favorites.single);
      log.clear();

      await c.beforeReserve(scheduledAt: _tomorrow, tier: 'vip');
      log.add('createTrip');
      final view = await c.afterReserve(868);

      expect(log, ['intent:469:vip', 'createTrip', 'ask:868:469']);
      expect(view!.asking, isTrue);
      c.dispose();
    });

    test('any driver: not one extra call', () async {
      final log = <String>[];
      final c = _ctrl([carlos(canTake: true)], log: log);
      await c.load('vip');
      log.clear();
      await c.beforeReserve(scheduledAt: _tomorrow, tier: 'vip');
      expect(await c.afterReserve(868), isNull);
      expect(log, isEmpty);
      c.dispose();
    });

    test('the reservation failed: the word given to the server is taken back', () async {
      final log = <String>[];
      final c = _ctrl([carlos(canTake: true)], log: log);
      await c.load('vip');
      c.pick(c.favorites.single);
      await c.beforeReserve(scheduledAt: _tomorrow, tier: 'vip');
      log.clear();
      c.reserveFailed();
      await Future<void>.delayed(Duration.zero);
      expect(log, ['clear']);
      c.dispose();
    });

    test('picked, then back to any driver before reserving again: the old word is taken back', () async {
      final log = <String>[];
      final c = _ctrl([carlos(canTake: true)], log: log);
      await c.load('vip');
      c.pick(c.favorites.single);
      await c.beforeReserve(scheduledAt: _tomorrow, tier: 'vip');
      c.pick(null);
      log.clear();
      await c.beforeReserve(scheduledAt: _tomorrow, tier: 'vip');
      expect(log, ['clear']);
      c.dispose();
    });

    test('a server that never answers does not hold the reservation', () async {
      final c = FavoritePickController(
        listLoader: (_) async => [carlos(canTake: true)],
        intent: (_, __, ___) => Future.error(StateError('down')),
        ask: (_, __) => Future.error(StateError('down')),
      );
      await c.load('vip');
      c.pick(c.favorites.single);
      await c.beforeReserve(scheduledAt: _tomorrow, tier: 'vip');
      expect(await c.afterReserve(868), isNull);
      c.dispose();
    });
  });

  group('wired into the reserve sheet', () {
    final widgets =
        File('lib/screens/ride_request_widgets.dart').readAsStringSync();
    final ctrl =
        File('lib/screens/ride_request_controller.dart').readAsStringSync();
    final screen =
        File('lib/screens/ride_request_screen.dart').readAsStringSync();

    test('the row sits in the action panel, fed only by a reservation time', () {
      final panel = widgets.indexOf('Widget _buildActionPanel(');
      final row = widgets.indexOf('FavoriteDriverRow(', panel);
      final pay = widgets.indexOf('_PaymentMethodButton(', panel);
      expect(panel, isNonNegative);
      expect(row > panel && row < pay, isTrue,
          reason: 'above the payment method, inside the panel');
      expect(
          widgets.substring(row, row + 260).contains(
              'scheduledAt: _ctrl.state.scheduledAt ?? widget.scheduledAt'),
          isTrue,
          reason: 'a ride for now has no time: the row draws nothing');
    });

    test('the favorite is told before createTrip and asked right after', () {
      final start = ctrl.indexOf('Future<void> _createScheduledTrip()');
      final before = ctrl.indexOf('_favPick.beforeReserve(', start);
      final create = ctrl.indexOf('ApiService.createTrip(', start);
      final after = ctrl.indexOf('_favPick.afterReserve(', start);
      final failed = ctrl.indexOf('_favPick.reserveFailed();', after);
      expect(start < before && before < create && create < after, isTrue);
      expect(failed > after, isTrue,
          reason: 'a failed reservation takes the word back');
    });

    test('the controller is disposed with the page', () {
      expect(screen.contains('_favPick.dispose();'), isTrue);
    });
  });
}
