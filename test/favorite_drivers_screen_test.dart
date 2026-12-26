// Favorite drivers (owner 2026-12-26), screens 6 and 7: Cuenta →
// "Conductores favoritos" and its page — one card per saved driver, with
// "Quitar" (asks first), how to add someone, and an empty state.
import 'dart:io';

import 'package:cruise_app/screens/favorite_drivers_screen.dart';
import 'package:cruise_app/services/favorite_drivers_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'favorite_test_kit.dart';

void main() {
  setUp(FavoriteDriversService.resetForTest);
  tearDown(FavoriteDriversService.resetForTest);

  testWidgets('one card per favorite: name, ★, car · category, rides and the last one', (tester) async {
    await pumpFav(
      tester,
      FavoriteDriversScreen(loader: () async => [carlos(), rosa(), luis()]),
      page: true,
    );
    expect(find.text('Conductores favoritos'), findsOneWidget);
    expect(find.text('Puedes pedirlos al hacer una reserva.'), findsOneWidget);
    expect(find.text('Carlos M.'), findsOneWidget);
    expect(find.text('Suburban negro · VIP'), findsOneWidget);
    expect(find.text('14 viajes contigo · último el 13 dic'), findsOneWidget);
    expect(find.text('Camry gris · Standard'), findsOneWidget);
    expect(find.text('3 viajes contigo · último el 2 dic'), findsOneWidget);
    expect(find.text('Traverse blanco · Premium'), findsOneWidget);
    expect(find.text('1 viaje contigo · el 28 nov'), findsOneWidget);
    expect(find.text('Quitar'), findsNWidgets(3));
    expect(find.byKey(const ValueKey('fav-heart-badge')), findsNWidgets(3));
    expect(
        find.text(
            'Para agregar a alguien, toca «Guardar como favorito» al terminar un viaje, o toca su foto durante el viaje.'),
        findsOneWidget);
  });

  testWidgets('"Quitar" asks first; cancelling keeps the driver', (tester) async {
    final removed = <int>[];
    await pumpFav(
      tester,
      FavoriteDriversScreen(
        loader: () async => [carlos(), rosa()],
        remover: (id) async {
          removed.add(id);
          return true;
        },
      ),
      page: true,
    );
    await tester.tap(find.byKey(const ValueKey('favorite-remove-469')));
    await tester.pumpAndSettle();
    expect(find.text('¿Quitar a Carlos de tus favoritos?'), findsOneWidget);
    expect(find.text('Podrás guardar a Carlos otra vez al terminar un viaje.'),
        findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(removed, isEmpty);
    expect(find.text('Carlos M.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('favorite-remove-469')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('favorite-remove-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(removed, [469]);
    expect(find.text('Carlos M.'), findsNothing);
    expect(find.text('Rosa D.'), findsOneWidget);
    expect(find.text('Quitaste a Carlos de tus favoritos'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('a removal the server refused keeps the card and says so', (tester) async {
    await pumpFav(
      tester,
      FavoriteDriversScreen(
          loader: () async => [carlos()], remover: (_) async => false),
      page: true,
    );
    await tester.tap(find.byKey(const ValueKey('favorite-remove-469')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('favorite-remove-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Carlos M.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('nobody saved yet: the empty state says how', (tester) async {
    await pumpFav(tester, FavoriteDriversScreen(loader: () async => const []),
        page: true);
    expect(find.byKey(const ValueKey('favorites-empty')), findsOneWidget);
    expect(find.text('Aún no tienes favoritos'), findsOneWidget);
    expect(find.text('Quitar'), findsNothing);
  });

  testWidgets('no answer: an error with Reintentar, which loads the list', (tester) async {
    var ok = false;
    await pumpFav(
      tester,
      FavoriteDriversScreen(loader: () async => ok ? [carlos()] : null),
      page: true,
    );
    expect(find.text('No pudimos cargar tus favoritos'), findsOneWidget);
    ok = true;
    await tester.tap(find.byKey(const ValueKey('favorites-retry')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Carlos M.'), findsOneWidget);
  });

  testWidgets('a favorite saved elsewhere appears without reopening the page', (tester) async {
    var list = [carlos()];
    await pumpFav(tester, FavoriteDriversScreen(loader: () async => list),
        page: true);
    expect(find.text('Rosa D.'), findsNothing);
    list = [rosa(), carlos()];
    FavoriteDriversService.changed.value++;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Rosa D.'), findsOneWidget);
  });

  testWidgets('in English', (tester) async {
    await pumpFav(
      tester,
      FavoriteDriversScreen(loader: () async => [carlos(), luis()]),
      page: true,
      lang: 'en',
    );
    expect(find.text('Favorite drivers'), findsOneWidget);
    expect(find.text('You can request them when you reserve.'), findsOneWidget);
    expect(find.text('Black Suburban · VIP'), findsOneWidget);
    expect(find.text('14 rides with you · last on Dec 13'), findsOneWidget);
    expect(find.text('1 ride with you · Nov 28'), findsOneWidget);
    expect(find.text('Remove'), findsNWidgets(2));
  });

  testWidgets('360 wide with long names and cars: no overflow', (tester) async {
    await pumpFav(
      tester,
      FavoriteDriversScreen(loader: () async => [longName(), carlos()]),
      page: true,
      size: kSmallPhone,
    );
    expect(tester.takeException(), isNull);
    final remove =
        tester.getRect(find.byKey(const ValueKey('favorite-remove-900')));
    expect(remove.right, lessThanOrEqualTo(360 - 22 - 14 + 0.5));
  });

  group('the Account row', () {
    final account = File('lib/screens/account_screen.dart').readAsStringSync();

    test('"Conductores favoritos" sits under Viajes Programados and opens the page', () {
      final sched = account.indexOf("_MenuItem('scheduled'");
      final fav = account.indexOf("_MenuItem('favorites', Icons.favorite_rounded, s.favDriversTitle");
      final payments = account.indexOf('_MenuSection(s.accountSectionPayments');
      expect(sched < fav && fav < payments, isTrue);
      final tap = account.indexOf("case 'favorites':");
      expect(
          account.substring(tap, tap + 520).contains('const FavoriteDriversScreen()'),
          isTrue);
    });

    test('NUEVO goes away once the rider opened it', () {
      expect(account.contains('badge: _favNew ? s.favNewTag : null'), isTrue);
      final tap = account.indexOf("case 'favorites':");
      expect(account.substring(tap, tap + 300).contains('_favNew = false'), isTrue);
    });
  });
}
