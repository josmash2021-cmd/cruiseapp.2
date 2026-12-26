// Favorite drivers (owner 2026-12-26), screen 1 and the profile's heart:
// after a ride rated 4 or 5 stars a gold card offers "Guardar a Carlos como
// favorito"; a driver saved already says so instead; a full list says how
// to make room. And on the driver's profile during a trip, a heart saves
// or removes them — drawn only when that driver CAN be saved.
import 'dart:io';

import 'package:cruise_app/services/favorite_drivers_service.dart';
import 'package:cruise_app/widgets/favorite/favorite_bits.dart';
import 'package:cruise_app/widgets/favorite/favorite_heart_button.dart';
import 'package:cruise_app/widgets/favorite/save_favorite_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'favorite_test_kit.dart';

class _Host extends StatefulWidget {
  const _Host({required this.status});
  final FavoriteTripStatus? status;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  bool on = false;
  int stars = 5;

  @override
  Widget build(BuildContext context) => Column(children: [
        GestureDetector(
          key: const ValueKey('stars-3'),
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => stars = 3),
          child: const SizedBox(width: 40, height: 40),
        ),
        GestureDetector(
          key: const ValueKey('stars-4'),
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => stars = 4),
          child: const SizedBox(width: 40, height: 40),
        ),
        SaveFavoriteSection(
          tripId: 868,
          driverName: 'Carlos Martinez',
          stars: stars,
          value: on,
          onChanged: (v) => setState(() => on = v),
          loader: (_) async => widget.status,
        ),
        Text(on ? 'ON' : 'OFF'),
      ]);
}

void main() {
  testWidgets('with 5 stars the gold card offers to save, off until tapped', (tester) async {
    await pumpFav(tester, _Host(status: tripStatus()));
    expect(find.text('Guardar a Carlos como favorito'), findsOneWidget);
    expect(find.text('Podrás pedir a Carlos en tus próximas reservas'), findsOneWidget);
    expect(tester.widget<FavSwitch>(find.byType(FavSwitch)).value, isFalse);
    expect(find.text('OFF'), findsOneWidget);

    await tester.tap(find.text('Guardar a Carlos como favorito'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<FavSwitch>(find.byType(FavSwitch)).value, isTrue);
    expect(find.text('ON'), findsOneWidget);
    expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
  });

  testWidgets('3 stars: no card; back to 4: it returns', (tester) async {
    await pumpFav(tester, _Host(status: tripStatus()));
    await tester.tap(find.byKey(const ValueKey('stars-3')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SaveFavoriteCard), findsNothing);
    await tester.tap(find.byKey(const ValueKey('stars-4')));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SaveFavoriteCard), findsOneWidget);
  });

  testWidgets('already a favorite: it says so, with no switch', (tester) async {
    await pumpFav(tester, _Host(status: tripStatus(isFavorite: true)));
    expect(find.text('Carlos ya está en tus favoritos'), findsOneWidget);
    expect(find.text('Puedes pedir a Carlos al hacer una reserva'), findsOneWidget);
    expect(find.byType(FavSwitch), findsNothing);
    expect(find.byKey(const ValueKey('fav-saved-check')), findsOneWidget);
    await tester.tap(find.text('Carlos ya está en tus favoritos'));
    await tester.pump();
    expect(find.text('OFF'), findsOneWidget, reason: 'nothing to toggle');
  });

  testWidgets('ten favorites already: how to make room, no switch', (tester) async {
    await pumpFav(tester, _Host(status: tripStatus(count: 10)));
    expect(find.text('Ya tienes 10 favoritos'), findsOneWidget);
    expect(find.text('Quita uno en Cuenta para guardar a Carlos'), findsOneWidget);
    expect(find.byType(FavSwitch), findsNothing);
  });

  testWidgets('no answer, or a driver who cannot be saved yet: nothing is drawn', (tester) async {
    await pumpFav(tester, const _Host(status: null));
    expect(find.byType(SaveFavoriteCard), findsNothing);
    await pumpFav(tester, _Host(status: tripStatus(canSave: false)));
    expect(find.byType(SaveFavoriteCard), findsNothing);
  });

  testWidgets('in English', (tester) async {
    await pumpFav(tester, _Host(status: tripStatus()), lang: 'en');
    expect(find.text('Save Carlos as a favorite'), findsOneWidget);
    expect(find.text('Request Carlos for your next reservations'), findsOneWidget);
  });

  testWidgets('360 wide with a long name: wraps, no overflow', (tester) async {
    await pumpFav(
      tester,
      _Host(status: tripStatus(firstName: 'Maximiliano Alejandro')),
      size: kSmallPhone,
    );
    expect(find.text('Guardar a Maximiliano Alejandro como favorito'), findsOneWidget);
    expect(tester.takeException(), isNull);
    final card = tester.getSize(find.byType(SaveFavoriteCard));
    expect(card.width, 320);
  });

  group('the heart on the driver profile', () {
    testWidgets('saves with one tap and removes with another', (tester) async {
      final saved = <int>[];
      final removed = <int>[];
      await pumpFav(
        tester,
        FavoriteHeartButton(
          tripId: 868,
          loader: (_) async => tripStatus(),
          saver: (id) async {
            saved.add(id);
            return FavoriteSaveResult.saved;
          },
          remover: (id) async {
            removed.add(id);
            return true;
          },
        ),
      );
      expect(find.text('Guardar como favorito'), findsOneWidget);
      expect(find.byIcon(Icons.favorite_border_rounded), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('favorite-heart-button')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(saved, [469]);
      expect(find.text('En tus favoritos'), findsOneWidget);
      expect(find.text('Carlos está en tus favoritos'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('favorite-heart-button')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(removed, [469]);
      expect(find.text('Guardar como favorito'), findsOneWidget);
    });

    testWidgets('a first trip with this driver: no heart yet', (tester) async {
      await pumpFav(
        tester,
        FavoriteHeartButton(
            tripId: 868, loader: (_) async => tripStatus(canSave: false)),
      );
      expect(find.byKey(const ValueKey('favorite-heart-button')), findsNothing);
    });

    testWidgets('a full list says so and saves nothing', (tester) async {
      await pumpFav(
        tester,
        FavoriteHeartButton(
          tripId: 868,
          loader: (_) async => tripStatus(count: 10),
          saver: (_) async => FavoriteSaveResult.full,
        ),
        lang: 'en',
      );
      await tester.tap(find.byKey(const ValueKey('favorite-heart-button')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('You already have 10 favorites. Remove one in Account.'),
          findsOneWidget);
      expect(find.text('Save as a favorite'), findsOneWidget);
    });
  });

  group('wired into the real screens', () {
    final rating = File('lib/screens/rider_rating_screen.dart').readAsStringSync();
    final profile =
        File('lib/screens/driver_public_profile_page.dart').readAsStringSync();

    test('the rating page shows the card and saves when the rating is sent', () {
      expect(rating.contains('SaveFavoriteSection('), isTrue);
      expect(rating.contains('s.favoriteThisDriver'), isFalse,
          reason: 'the old checkbox promised to save a driver and saved nothing');
      final extras = rating.indexOf('Future<void> _sendExtras()');
      expect(extras, isNonNegative);
      final body = rating.substring(extras, extras + 900);
      expect(body.contains('stars >= 4 && _saveDriver'), isTrue);
      expect(body.contains('FavoriteDriversService.save(tripId: tripId)'), isTrue);
      // After the rating itself, never instead of it.
      final submit = rating.indexOf('Future<void> _submit()');
      final rate = rating.indexOf('ApiService.rateTrip(', submit);
      final send = rating.indexOf('await _sendExtras();', submit);
      expect(rate < send, isTrue);
    });

    test('the compliments of a 5-star rating are really sent', () {
      expect(rating.contains('const chipOptions = kComplimentKeys;'), isTrue);
      expect(rating.contains('ApiService.sendTripCompliments(tripId, keys)'), isTrue);
    });

    test('the driver profile carries the heart', () {
      expect(profile.contains('FavoriteHeartButton(tripId: widget.tripId'), isTrue);
    });
  });
}
