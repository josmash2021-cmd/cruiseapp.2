// Driver profile, design B (owner 2026-12-11, real captures
// https://claude.ai/artifact/GzMSyAUwo5kDVgXZBTTtXk): only real data, a page
// for each part, compliments only with 5 stars, and the rider sees the
// driver's public card from the trip.
import 'dart:io';

import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/screens/driver/driver_profile_pages.dart';
import 'package:cruise_app/screens/driver/driver_profile_screen.dart';
import 'package:cruise_app/screens/driver_public_profile_page.dart';
import 'package:cruise_app/screens/ride_rating_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _me = <String, dynamic>{'first_name': 'Jhon', 'last_name': 'Martinez', 'photo_url': ''};
final _stats = <String, dynamic>{
  'completed_trips': 412,
  'acceptance_rate': 91.0,
  'cancellation_rate': 2.0,
  'on_time_rate': 96.0,
  'avg_rating': 4.93,
  'level': 'oro',
};
Map<String, dynamic> _profile({Map<String, dynamic>? about}) => {
      'driver_id': 3,
      'first_name': 'Jhon',
      'last_name': 'Martinez',
      'city': 'Miami',
      'state': 'FL',
      'since': '2026-03-14',
      'rating': 4.93,
      'ratings': {
        'count': 312,
        'distribution': {'5': 287, '4': 19, '3': 3, '2': 2, '1': 1},
        'comments': [
          {'stars': 5, 'text': 'Muy amable y el carro impecable.', 'date': '2026-12-03'},
        ],
      },
      'compliments': {
        'total': 82,
        'counts': {'friendly': 44, 'clean_car': 38, 'smooth_driving': 0, 'great_route': 0, 'conversation': 0, 'music': 0},
      },
      'achievements': {
        'earned_count': 3,
        'earned': [
          {'family': 'trips', 'n': 100, 'at': '2026-06-20T00:00:00+00:00'},
          {'family': 'trips', 'n': 50, 'at': '2026-05-02T00:00:00+00:00'},
          {'family': 'trips', 'n': 1, 'at': '2026-03-14T00:00:00+00:00'},
        ],
        'families': [
          {'key': 'trips', 'next': {'n': 500, 'progress': 412, 'goal': 500}},
          {'key': 'five_star', 'next': {'n': 25, 'progress': 12, 'goal': 25}},
        ],
      },
      'about': about,
      'vehicle': {'make': 'Toyota', 'model': 'Camry', 'year': 2022, 'color': 'Gris', 'plate': 'QXR4821', 'vehicle_type': 'standard'},
      'level': {'level': 'oro', 'points': 1240, 'next_level': 'platino', 'next_points': 1500, 'points_to_next': 260},
    };

Widget _app(Widget home, {Locale locale = const Locale('es')}) => MaterialApp(
      locale: locale,
      localizationsDelegates: const [
        S.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('es'), Locale('en')],
      home: home,
    );

Future<void> _settle(WidgetTester t, [int frames = 30]) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the profile shows only real data, each part with its page', (t) async {
    t.view.physicalSize = const Size(1170, 9000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(DriverProfileScreen(loader: () async => (_me, _stats, _profile()))));
    await _settle(t);
    expect(find.text('Jhon Martinez'), findsWidgets);
    expect(find.text('Oro'), findsWidgets);
    expect(find.textContaining('Conductor desde mar 2026 · Miami, FL'), findsOneWidget);
    expect(find.text('“Muy amable y el carro impecable.”'), findsOneWidget);
    expect(find.text('Muy amable'), findsOneWidget);
    expect(find.text('500 viajes'), findsOneWidget);
    expect(find.text('Cuéntales a los pasajeros quién eres.'), findsOneWidget);

    await t.tap(find.text('Cómo vas'));
    await _settle(t);
    expect(find.text('Rendimiento'), findsOneWidget);
    expect(find.text('Baja 1 punto por cada oferta que rechazas'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the page of each part renders', (t) async {
    t.view.physicalSize = const Size(1170, 9000);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final p = _profile(about: {'languages': ['es', 'en'], 'hometown': 'Barranquilla', 'bio': 'Me encanta la salsa.'});
    for (final page in <Widget>[
      ProfileRatingsPage(ratings: p['ratings'] as Map<String, dynamic>, average: 4.93),
      ProfileComplimentsPage(compliments: p['compliments'] as Map<String, dynamic>),
      ProfileAchievementsPage(achievements: p['achievements'] as Map<String, dynamic>),
      ProfileAboutPage(about: p['about'] as Map<String, dynamic>),
    ]) {
      await t.pumpWidget(_app(page));
      await _settle(t, 20);
      expect(t.takeException(), isNull);
    }
    expect(find.text('Español'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('compliments appear only with 5 stars', (t) async {
    t.view.physicalSize = const Size(1800, 4200);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(const RideRatingScreen(driverName: 'Jhon Martinez', rideName: 'Standard', price: '22.40', tripId: 9)));
    await _settle(t, 10);
    expect(find.text('¿Qué te gustó?'), findsNothing);
    await t.tap(find.byIcon(Icons.star_outline_rounded).at(3));
    await _settle(t, 10);
    expect(find.text('¿Qué te gustó?'), findsNothing, reason: '4 stars: no compliments');
    await t.tap(find.byIcon(Icons.star_outline_rounded).last);
    await _settle(t, 10);
    expect(find.text('¿Qué te gustó?'), findsOneWidget);
    expect(find.text('Carro limpio'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the rider sees the public card, never the last name', (t) async {
    await t.pumpWidget(_app(DriverPublicProfilePage(
      tripId: 9,
      loader: () async => {
        'first_name': 'Jhon',
        'last_initial': 'M.',
        'rating': 4.93,
        'trips': 412,
        'since': '2026-03-14',
        'level': 'oro',
        'compliments': [
          {'key': 'friendly', 'count': 44},
        ],
        'about': {'languages': ['es', 'en'], 'hometown': 'Barranquilla', 'bio': 'Me encanta la salsa.'},
        'vehicle': {'make': 'Toyota', 'model': 'Camry', 'color': 'gris', 'plate': 'QXR4821', 'vehicle_type': 'standard'},
      },
    )));
    await _settle(t);
    expect(find.text('Jhon M.'), findsOneWidget);
    expect(find.text('Muy amable · 44'), findsOneWidget);
    expect(find.textContaining('Habla Español · English'), findsOneWidget);
    expect(find.textContaining('Martinez'), findsNothing);
    await t.pumpWidget(const SizedBox());
  });

  test('no invented feedback, and the rider can open the driver card', () {
    final profile = File('lib/screens/driver/driver_profile_screen.dart').readAsStringSync();
    for (final fake in ['feedbackProfessional', 'feedbackCleanVehicle', 'feedbackGreatNavigation', 'feedbackFriendlyDriver', 's.deliveries', '.deliveries']) {
      expect(profile.contains(fake), isFalse, reason: fake);
    }
    expect(profile.contains('ApiService.getDriverProfile'), isTrue);
    final card = File('lib/widgets/tracking/driver_info_card.dart').readAsStringSync();
    expect(card.contains('DriverPublicProfilePage(tripId: id)'), isTrue);
    final strings = File('lib/l10n/profile_strings.dart').readAsStringSync();
    for (final banned in ['Lyft', 'dispatch', 'despacho']) {
      expect(strings.contains(banned), isFalse, reason: banned);
    }
  });
}
