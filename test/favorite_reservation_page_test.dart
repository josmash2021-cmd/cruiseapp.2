// Favorite drivers (owner 2026-12-26), screens 4 and 5 on the REAL
// reservation page (RideBookingConfirmedScreen.reservation): while the
// favorite is being asked the "who is coming" place is the gold card with
// its minutes and "Cambiar a cualquier conductor"; once they took it the
// driver row says "Tu favorito confirmó" with the car and the state plate;
// if they did not, "Buscando conductor" says so. The VIP page says the
// same inside its own gold card. An ordinary reservation is untouched.
import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/screens/ride_booking_confirmed_screen.dart';
import 'package:cruise_app/services/favorite_drivers_service.dart';
import 'package:cruise_app/widgets/favorite/favorite_request_card.dart';
import 'package:cruise_app/widgets/reservation_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'favorite_test_kit.dart';

Map<String, dynamic> _trip({
  bool driver = false,
  int driverId = 469,
  String tier = 'Comfort',
}) =>
    {
      'id': 990868,
      'status': driver ? 'scheduled_accepted' : 'scheduled',
      'scheduled_at': DateTime.now()
          .add(const Duration(days: 2, hours: 3))
          .toUtc()
          .toIso8601String(),
      'pickup_address': '1601 Collins Ave, Miami Beach, FL',
      'dropoff_address': 'MIA · Miami Intl — Iberia',
      'vehicle_type': tier,
      'fare': 134.05,
      'driver_id': driver ? driverId : null,
      if (driver) ...{
        'driver_name': 'Carlos Martinez',
        'driver_rating': 4.9,
        'vehicle_make': 'Chevrolet',
        'vehicle_model': 'Suburban',
        'vehicle_color': 'Black',
        'vehicle_year': '2024',
        'vehicle_plate': 'RBNK42',
        'vehicle_plate_state': 'FL',
      },
    };

FavoriteRequestView _view(FavoriteRequestState state, {int? minutes = 24}) =>
    FavoriteRequestView(
      state: state,
      driver: carlos(),
      deadline: state == FavoriteRequestState.waiting && minutes != null
          ? DateTime.now().add(Duration(minutes: minutes, seconds: -20))
          : null,
      ridesTogether: 14,
    );

Future<void> _pump(WidgetTester t, Map<String, dynamic> m,
    {String lang = 'es', FavoriteRequestView? fav, List<int>? reads}) async {
  // Wide: the test font draws every letter as a full block.
  t.view.physicalSize = const Size(900 * 3, 1700 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  RideBookingConfirmedScreen.debugFavoriteLoader = (id) async {
    reads?.add(id);
    return fav;
  };
  addTearDown(() => RideBookingConfirmedScreen.debugFavoriteLoader = null);
  await t.pumpWidget(MaterialApp(
    locale: Locale(lang),
    localizationsDelegates: const [
      S.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: const [Locale('es'), Locale('en')],
    home: RideBookingConfirmedScreen.reservation(Reservation.fromTrip(m)!),
  ));
  for (var i = 0; i < 30; i++) {
    await t.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _leave(WidgetTester t) async {
  await t.pumpWidget(const SizedBox());
  await t.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('waiting: the gold card takes the place of "Buscando conductor"', (t) async {
    final reads = <int>[];
    await _pump(t, _trip(),
        fav: _view(FavoriteRequestState.waiting), reads: reads);
    expect(reads, contains(990868));
    expect(find.byType(FavoriteRequestCard), findsOneWidget);
    expect(find.text('Pediste a Carlos M.'), findsOneWidget);
    expect(find.text('Esperando que confirme · le quedan 24 min'), findsOneWidget);
    expect(find.text('Si Carlos no puede, buscamos otro conductor y te avisamos.'),
        findsOneWidget);
    expect(find.text('Cambiar a cualquier conductor'), findsOneWidget);
    expect(find.text('Buscando conductor'), findsNothing);
    // The rest of the page is the page.
    expect(find.byKey(const ValueKey('reservation-cancel')), findsOneWidget);
    expect(t.takeException(), isNull);
    await _leave(t);
  });

  testWidgets('confirmed by the favorite: "Tu favorito confirmó", the car, the state plate', (t) async {
    await _pump(t, _trip(driver: true), fav: _view(FavoriteRequestState.taken));
    expect(find.byType(FavoriteRequestCard), findsNothing);
    expect(find.text('Carlos M.'), findsOneWidget);
    expect(find.byKey(const ValueKey('resv-favorite-confirmed')), findsOneWidget);
    expect(find.text('Tu favorito confirmó'), findsOneWidget);
    expect(find.text('Chevrolet Suburban negro'), findsOneWidget);
    expect(find.text('RBNK42'), findsOneWidget);
    expect(find.text('FLORIDA'), findsOneWidget);
    await _leave(t);
  });

  testWidgets('another driver holds it: never "Tu favorito confirmó"', (t) async {
    await _pump(t, _trip(driver: true, driverId: 3),
        fav: _view(FavoriteRequestState.passed));
    expect(find.byKey(const ValueKey('resv-favorite-confirmed')), findsNothing);
    expect(find.text('Chevrolet Suburban negro'), findsOneWidget);
    await _leave(t);
  });

  testWidgets('it passed to everyone: "Buscando conductor" says the favorite did not take it', (t) async {
    await _pump(t, _trip(), fav: _view(FavoriteRequestState.passed));
    expect(find.byType(FavoriteRequestCard), findsNothing);
    expect(find.text('Buscando conductor'), findsOneWidget);
    expect(find.text('Carlos no la tomó · ya la ven otros conductores'), findsOneWidget);
    await _leave(t);
  });

  testWidgets('an ordinary reservation, or a server without the feature: the page as it was', (t) async {
    await _pump(t, _trip(), fav: _view(FavoriteRequestState.none));
    expect(find.byType(FavoriteRequestCard), findsNothing);
    expect(find.text('Buscando conductor'), findsOneWidget);
    expect(find.text('Te avisamos cuando alguien la tome'), findsOneWidget);
    await _leave(t);

    await _pump(t, _trip(), fav: null);
    expect(find.text('Buscando conductor'), findsOneWidget);
    expect(find.text('Te avisamos cuando alguien la tome'), findsOneWidget);
    await _leave(t);
  });

  testWidgets('in English', (t) async {
    await _pump(t, _trip(), lang: 'en', fav: _view(FavoriteRequestState.waiting));
    expect(find.text('You requested Carlos M.'), findsOneWidget);
    expect(find.text('Waiting for confirmation · 24 min left'), findsOneWidget);
    expect(find.text('Switch to any driver'), findsOneWidget);
    await _leave(t);
  });

  testWidgets('VIP page, waiting: its gold card names the favorite, the control sits under it', (t) async {
    await _pump(t, _trip(tier: 'vip'), fav: _view(FavoriteRequestState.waiting));
    expect(find.text('Pediste a Carlos M.'), findsOneWidget);
    expect(find.text('Esperando que confirme · le quedan 24 min'), findsOneWidget);
    expect(find.byType(FavoriteAskedFooter), findsOneWidget);
    expect(find.text('Cambiar a cualquier conductor'), findsOneWidget);
    expect(find.text('Buscando conductor'), findsNothing);
    expect(t.takeException(), isNull);
    await _leave(t);
  });

  testWidgets('VIP page, confirmed: the green pill says "Tu favorito confirmó"', (t) async {
    await _pump(t, _trip(tier: 'vip', driver: true),
        fav: _view(FavoriteRequestState.taken));
    expect(find.text('Tu favorito confirmó'), findsOneWidget);
    expect(find.text('Chofer asignado'), findsNothing);
    expect(find.byType(FavoriteAskedFooter), findsNothing);
    await _leave(t);
  });

  testWidgets('right after booking with a favorite: "Le avisamos primero a Carlos."', (t) async {
    t.view.physicalSize = const Size(900 * 3, 1700 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(favApp(RideBookingConfirmedScreen(
      scheduledAt: DateTime.now().add(const Duration(days: 2)),
      pickupAddress: '1601 Collins Ave, Miami Beach, FL',
      dropoffAddress: 'MIA · Miami Intl — Iberia',
      vehicleType: 'VIP',
      fare: 134.05,
      askedFavoriteName: 'Carlos',
    )));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
    expect(find.byKey(const ValueKey('booked-favorite-asked')), findsOneWidget);
    expect(find.text('Le avisamos primero a Carlos.'), findsOneWidget);
    await _leave(t);
  });
}
