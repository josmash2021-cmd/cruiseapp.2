// Favorite drivers (owner 2026-12-26), screen 8 — the DRIVER: a rider
// asked for them. The reservation's card wears the gold pill "TE ELIGIÓ
// COMO FAVORITO", says "14 viajes contigo" and how long it is theirs
// alone, keeps the normal Reservar, and adds "No puedo ese día".
import 'dart:convert';
import 'dart:io';

import 'package:cruise_app/screens/driver/reservation_offer_card.dart';
import 'package:cruise_app/widgets/favorite/driver_favorite_request.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'favorite_test_kit.dart';

Map<String, dynamic> _trip({
  bool favorite = true,
  int? secondsLeft = 24 * 60,
  int rides = 14,
  String rider = 'María González',
  String pickup = '1601 Collins Ave, Miami Beach',
  String dropoff = 'MIA · Miami Intl — Iberia',
}) =>
    {
      'id': 868,
      'fare': 93.80,
      'pickup_address': pickup,
      'dropoff_address': dropoff,
      'pickup_lat': 25.7907,
      'pickup_lng': -80.13,
      'dropoff_lat': 25.7954,
      'dropoff_lng': -80.2788,
      'vehicle_type': 'vip',
      'scheduled_at': '2026-12-27T16:00:00+00:00',
      'duration_minutes': 24,
      'distance_miles': 12.0,
      'rider_name': rider,
      'rider_rating': 4.9,
      'rider_verified': true,
      if (favorite) ...{
        'favorite_request': true,
        'favorite_until': '2026-12-26T14:24:00+00:00',
        'favorite_seconds_left': secondsLeft,
        'rides_together': rides,
      },
    };

void main() {
  setUp(FavoriteDeadlines.resetForTest);

  group('the deadline', () {
    test('fixed once per trip: the board compares equal poll after poll', () {
      final t0 = DateTime(2026, 12, 26, 9, 0, 0);
      final first = [_trip(secondsLeft: 1440)];
      FavoriteDeadlines.settle(first, now: t0);
      // 15 s later the server says 15 s less — the same instant.
      final second = [_trip(secondsLeft: 1425)];
      FavoriteDeadlines.settle(second, now: t0.add(const Duration(seconds: 15)));
      expect(jsonEncode(second), jsonEncode(first),
          reason: 'a list that "changed" every poll redrew the whole map');
      expect(first.single.containsKey('favorite_seconds_left'), isFalse);
      expect(FavoriteDeadlines.minutesLeft(first.single, t0), 24);
      expect(
          FavoriteDeadlines.minutesLeft(
              first.single, t0.add(const Duration(minutes: 23, seconds: 10))),
          1);
      expect(
          FavoriteDeadlines.minutesLeft(
              first.single, t0.add(const Duration(minutes: 25))),
          0);
    });

    test('a clock that really moved (a new request) is taken', () {
      final t0 = DateTime(2026, 12, 26, 9, 0, 0);
      final a = [_trip(secondsLeft: 300)];
      FavoriteDeadlines.settle(a, now: t0);
      final b = [_trip(secondsLeft: 1800)];
      FavoriteDeadlines.settle(b, now: t0.add(const Duration(seconds: 15)));
      expect(FavoriteDeadlines.minutesLeft(b.single, t0), greaterThan(29));
    });

    test('asked together with everyone: no clock; other cards untouched', () {
      final open = _trip(secondsLeft: null);
      final plain = _trip(favorite: false);
      final before = jsonEncode(plain);
      FavoriteDeadlines.settle([open, plain]);
      expect(FavoriteDeadlines.minutesLeft(open, DateTime.now()), isNull);
      expect(jsonEncode(plain), before);
    });
  });

  group('the card', () {
    Future<void> pumpCard(WidgetTester tester, Map<String, dynamic> trip,
        {String lang = 'es', Size size = kPhone}) async {
      FavoriteDeadlines.settle([trip]);
      await pumpFav(
        tester,
        ReservationOfferCard(trip: trip, whenLabel: 'sáb 27 dic · 11:00 AM'),
        lang: lang,
        size: size,
      );
    }

    testWidgets('the gold pill, the rides together, the minutes; the rest as always', (tester) async {
      await pumpCard(tester, _trip());
      expect(find.byKey(const ValueKey('favorite-picked-you')), findsOneWidget);
      expect(find.text('TE ELIGIÓ COMO FAVORITO'), findsOneWidget);
      expect(find.text('14 viajes contigo'), findsOneWidget);
      expect(find.text('Tienes 24 min para tomarla. Después pasa a otros conductores.'),
          findsOneWidget);
      // The card itself did not change.
      expect(find.text('\$93.80'), findsOneWidget);
      expect(find.text('María G.'), findsOneWidget);
      expect(find.text('sáb 27 dic · 11:00 AM'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an ordinary reservation carries none of it', (tester) async {
      await pumpCard(tester, _trip(favorite: false));
      expect(find.byKey(const ValueKey('favorite-picked-you')), findsNothing);
      expect(find.byType(FavoriteDriverNote), findsNothing);
    });

    testWidgets('asked together with everyone: no minutes promised', (tester) async {
      await pumpCard(tester, _trip(secondsLeft: null));
      expect(find.text('TE ELIGIÓ COMO FAVORITO'), findsOneWidget);
      expect(find.text('Otros conductores también la ven.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('in English', (tester) async {
      await pumpCard(tester, _trip(rides: 1), lang: 'en');
      expect(find.text('PICKED YOU AS A FAVORITE'), findsOneWidget);
      expect(find.text('1 ride with you'), findsOneWidget);
      expect(find.text('You have 24 min to take it. Then it goes to other drivers.'),
          findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('360 wide with long texts: no overflow', (tester) async {
      await pumpCard(
        tester,
        _trip(
          rider: 'Maximiliano Alejandro Fernández',
          pickup: '10500 Northwest 107th Avenue Apartment 2204, Hialeah Gardens, FL 33018',
          dropoff: 'Fort Lauderdale-Hollywood International Airport · Terminal 1 — United Airlines',
        ),
        size: kSmallPhone,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('the minutes count down by themselves', (tester) async {
      var now = DateTime(2026, 12, 26, 9, 0, 0);
      final trip = _trip();
      FavoriteDeadlines.settle([trip], now: now);
      var outsideBuilds = 0;
      await pumpFav(
        tester,
        Builder(builder: (_) {
          outsideBuilds++;
          return FavoriteDriverNote(trip: trip, clock: () => now);
        }),
      );
      expect(find.text('Tienes 24 min para tomarla. Después pasa a otros conductores.'),
          findsOneWidget);
      final builds = outsideBuilds;
      now = now.add(const Duration(minutes: 2, seconds: 5));
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Tienes 22 min para tomarla. Después pasa a otros conductores.'),
          findsOneWidget);
      expect(outsideBuilds, builds);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('"No puedo ese día"', () {
    testWidgets('asks first; "Volver" declines nothing', (tester) async {
      var declined = 0;
      var left = 0;
      await pumpFav(
        tester,
        FavoriteDeclineAction(
          tripId: 868,
          onDeclined: () => left++,
          decline: (_) async {
            declined++;
            return true;
          },
        ),
      );
      expect(find.text('No puedo ese día'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('favorite-decline')));
      await tester.pumpAndSettle();
      expect(find.text('¿No puedes ese día?'), findsOneWidget);
      expect(find.text('La reserva pasa a otros conductores y ya no la verás.'),
          findsOneWidget);
      await tester.tap(find.text('Volver'));
      await tester.pumpAndSettle();
      expect(declined, 0);
      expect(left, 0);

      await tester.tap(find.byKey(const ValueKey('favorite-decline')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('favorite-decline-confirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(declined, 1);
      expect(left, 1, reason: 'the card leaves the board');
      expect(find.text('Listo. La reserva pasó a otros conductores.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('a decline that did not go through keeps the card', (tester) async {
      var left = 0;
      await pumpFav(
        tester,
        FavoriteDeclineAction(
            tripId: 868, onDeclined: () => left++, decline: (_) async => false),
        lang: 'en',
      );
      expect(find.text("I can't that day"), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('favorite-decline')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('favorite-decline-confirm')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(left, 0);
      expect(find.text('Could not send. Try again.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('wired into the reservations map', () {
    final map =
        File('lib/screens/driver/scheduled_rides_map_screen.dart').readAsStringSync();
    final main = File('lib/main.dart').readAsStringSync();

    test('the changing seconds are settled BEFORE the list is compared', () {
      final load = map.indexOf('ApiService.getAvailableScheduledTrips(');
      final settle = map.indexOf('FavoriteDeadlines.settle(trips);', load);
      final compare = map.indexOf('final freshJson = jsonEncode(trips);', load);
      expect(load < settle && settle < compare, isTrue);
    });

    test('"No puedo ese día" sits under Reservar, only on a favorite request', () {
      final detail = map.indexOf('Widget _buildFloatingDetail(');
      final body = map.substring(detail, detail + 2600);
      final button = body.lastIndexOf('button,');
      final decline = body.indexOf('FavoriteDeclineAction(');
      expect(decline > button, isTrue);
      expect(
          body.substring(button, decline).contains('if (isFavoriteRequest(trip))'),
          isTrue);
      expect(body.contains('_confirmReserve(trip)'), isTrue,
          reason: 'Reservar is the normal one');
    });

    test('the push banner of a favorite request wears the heart', () {
      expect(
          main.contains(
              "icon: message.data['favorite'] == '1'\n        ? Icons.favorite_rounded"),
          isTrue);
    });
  });
}
