// Shared by the favorite-driver tests (owner 2026-12-26): the app shell in
// either language at a phone's size, and the people of the drawing.
import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/services/favorite_drivers_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

const kPhone = Size(390, 844);
const kSmallPhone = Size(360, 800);

FavoriteDriver carlos({bool? canTake, int rides = 14}) => FavoriteDriver(
      driverId: 469,
      name: 'Carlos M.',
      firstName: 'Carlos',
      rating: 4.9,
      vehicleMake: 'Chevrolet',
      vehicleModel: 'Suburban',
      vehicleColor: 'black',
      vehicleType: 'vip',
      ridesTogether: rides,
      lastRideAt: DateTime(2026, 12, 13, 15),
      canTake: canTake,
    );

FavoriteDriver rosa({bool? canTake}) => FavoriteDriver(
      driverId: 242,
      name: 'Rosa D.',
      firstName: 'Rosa',
      rating: 5.0,
      vehicleMake: 'Toyota',
      vehicleModel: 'Camry',
      vehicleColor: 'gray',
      vehicleType: 'standard',
      ridesTogether: 3,
      lastRideAt: DateTime(2026, 12, 2, 9),
      canTake: canTake,
    );

FavoriteDriver luis() => FavoriteDriver(
      driverId: 77,
      name: 'Luis P.',
      firstName: 'Luis',
      rating: 4.8,
      vehicleMake: 'Chevrolet',
      vehicleModel: 'Traverse',
      vehicleColor: 'white',
      vehicleType: 'premium',
      ridesTogether: 1,
      lastRideAt: DateTime(2026, 11, 28, 9),
    );

/// A driver with the longest name and car a card has to survive.
FavoriteDriver longName({bool? canTake}) => FavoriteDriver(
      driverId: 900,
      name: 'Maximiliano Alejandro F.',
      firstName: 'Maximiliano Alejandro',
      rating: 4.95,
      vehicleMake: 'Mercedes-Benz',
      vehicleModel: 'Sprinter Passenger Van 2500',
      vehicleColor: 'champagne metallic',
      vehicleType: 'electric_pro',
      ridesTogether: 128,
      lastRideAt: DateTime(2026, 9, 30, 9),
      canTake: canTake,
    );

FavoriteTripStatus tripStatus({
  bool isFavorite = false,
  bool canSave = true,
  int count = 2,
  int max = 10,
  String firstName = 'Carlos',
}) =>
    FavoriteTripStatus(
      driverId: 469,
      firstName: firstName,
      isFavorite: isFavorite,
      canSave: canSave,
      count: count,
      max: max,
    );

Widget favApp(Widget home, {String lang = 'es'}) => MaterialApp(
      debugShowCheckedModeBanner: false,
      locale: Locale(lang),
      localizationsDelegates: const [
        S.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('es'), Locale('en')],
      theme: ThemeData(brightness: Brightness.dark),
      home: home,
    );

/// [child] on the app's dark ground, [atBottom] = as a sheet.
Future<void> pumpFav(
  WidgetTester tester,
  Widget child, {
  String lang = 'es',
  Size size = kPhone,
  bool atBottom = false,
  bool page = false,
  EdgeInsets padding = const EdgeInsets.all(20),
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(favApp(
    page
        ? child
        : Scaffold(
            backgroundColor: const Color(0xFF14141A),
            body: atBottom
                ? Stack(children: [
                    Positioned(left: 0, right: 0, bottom: 0, child: child),
                  ])
                : SingleChildScrollView(padding: padding, child: child),
          ),
    lang: lang,
  ));
  // The localizations load first; then the widget starts, reads its data
  // (an async loader) and draws; then its entrance settles.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
  await tester.pump(const Duration(milliseconds: 400));
}

/// A fake of the server for [FavoriteDriversService.call]: records every
/// call and answers from [answers] ("METHOD path" → (status, body)).
class FakeFavoriteServer {
  final List<String> calls = [];
  final List<Map<String, dynamic>?> bodies = [];
  final Map<String, ({int status, dynamic body})> answers = {};

  Future<({int status, dynamic body})> call(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Duration timeout = const Duration(seconds: 10),
  }) async {
    calls.add('$method $path');
    bodies.add(body);
    return answers['$method $path'] ?? (status: 200, body: <String, dynamic>{});
  }
}
