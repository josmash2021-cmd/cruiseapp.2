// Driver Levels page (owner 2026-12-11, drawing
// https://claude.ai/artifact/FGATyNVc5wJKP86KVSK9Zy): solid flat badges with
// their own loop, the server's monthly level and points, only perks the
// server really applies, Spanish and English, the one-time level-up.
import 'dart:io';

import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/screens/driver/cruise_level_screen.dart';
import 'package:cruise_app/widgets/level_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _sample({String level = 'oro', int points = 1240, String? next = 'platino'}) => {
      'driver_id': 7,
      'level': level,
      'month_start_level': level,
      'month': '2026-12',
      'days_left': 20,
      'points': points,
      'level_points': 600,
      'next_level': next,
      'next_points': next == null ? null : 1500,
      'points_to_next': next == null ? 0 : 1500 - points,
      'next_rating': next == null ? null : 4.85,
      'next_rating_ok': true,
      'next_month_level': level,
      'kept_through': '2027-01-31',
      'rating': 4.93,
      'acceptance_rate': .91,
      'acceptance_bonus': true,
      'week': [
        for (var i = 0; i < 7; i++) {'date': '2026-12-${14 + i}', 'points': [140, 210, 90, 260, 330, 150, 60][i]},
      ],
      'levels': [
        {'key': 'plata', 'points': 0, 'rating': null},
        {'key': 'oro', 'points': 600, 'rating': 4.8},
        {'key': 'platino', 'points': 1500, 'rating': 4.85},
        {'key': 'elite', 'points': 3000, 'rating': 4.9},
      ],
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

Future<void> _settle(WidgetTester t, [int frames = 25]) async {
  for (var i = 0; i < frames; i++) {
    await t.pump(const Duration(milliseconds: 80));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('every badge paints through its whole loop', (t) async {
    await t.pumpWidget(_app(Row(children: [for (var i = 0; i < 4; i++) LevelBadge(level: i, size: 64)])));
    await _settle(t, 60); // 4.8 s: past the longest loop (Platino 4.2 s)
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a still badge when the phone asks for reduced motion', (t) async {
    await t.pumpWidget(MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: _app(const LevelBadge(level: 1)),
    ));
    await t.pump(const Duration(seconds: 1));
    expect(t.hasRunningAnimations, isFalse);
  });

  testWidgets('shows the server level, points and what is missing (es)', (t) async {
    await t.pumpWidget(_app(CruiseLevelScreen(loader: () async => _sample())));
    await _settle(t);
    expect(find.text('Oro'), findsWidgets);
    expect(find.text('1,240'), findsOneWidget);
    expect(find.textContaining('260 puntos', findRichText: true), findsOneWidget);
    expect(find.textContaining('quedan 20 días', findRichText: true), findsOneWidget);
    expect(find.text('Oro hasta el 31 ene'), findsOneWidget);
    expect(find.text('Soporte con prioridad'), findsOneWidget);

    await t.tap(find.text('Soporte con prioridad'));
    await _settle(t, 8);
    expect(find.text('Lo tienes por ser Oro.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('English', (t) async {
    await t.pumpWidget(_app(CruiseLevelScreen(loader: () async => _sample()), locale: const Locale('en')));
    await _settle(t);
    expect(find.text('Gold'), findsWidgets);
    expect(find.textContaining('260 more points', findRichText: true), findsOneWidget);
    expect(find.text('Priority support'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('Élite: the top, no "points to next"', (t) async {
    await t.pumpWidget(_app(CruiseLevelScreen(loader: () async => _sample(level: 'elite', points: 3400, next: null))));
    await _settle(t);
    expect(find.text('Estás en el nivel más alto.'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('a failed load says so and retries', (t) async {
    var calls = 0;
    await t.pumpWidget(_app(CruiseLevelScreen(loader: () async {
      calls++;
      return calls == 1 ? null : _sample();
    })));
    await _settle(t, 5);
    expect(find.text('No pudimos cargar tus niveles.'), findsOneWidget);
    await t.tap(find.text('Reintentar'));
    await _settle(t);
    expect(find.text('1,240'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('the level-up plays once when the level went up', (t) async {
    SharedPreferences.setMockInitialValues({'levels_seen_7_v1': 1});
    await t.pumpWidget(_app(CruiseLevelScreen(loader: () async => _sample(level: 'platino', points: 1600, next: 'elite'))));
    await _settle(t, 14);
    expect(find.text('¡Subiste a Platino!'), findsOneWidget);
    expect(find.text('Desde hoy: Primero en el aeropuerto.'), findsOneWidget);
    await _settle(t, 40);
    expect(find.text('¡Subiste a Platino!'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('levels_seen_7_v1'), 2);
    await t.pumpWidget(const SizedBox());
  });

  test('the page never promises what the server does not do', () {
    final page = File('lib/screens/driver/cruise_level_screen.dart').readAsStringSync();
    final strings = File('lib/l10n/levels_strings.dart').readAsStringSync();
    for (final src in [page, strings]) {
      for (final banned in [
        'Multiplicador', 'multiplier', 'conserje', 'Concierge', 'Cola prioritaria',
        'Acceso prioritario', 'antes que Plata', 'Lyft', 'dispatch', 'despacho',
      ]) {
        expect(src.contains(banned), isFalse, reason: '"$banned" in the Levels page');
      }
    }
    expect(page.contains('ApiService.getDriverLevel'), isTrue, reason: 'reads the server, not a local guess');
    expect(File('lib/screens/driver/cruise_level_info_screen.dart').existsSync(), isFalse);
  });

  test('menu and profile show the monthly level, not Bronze..Diamond', () {
    for (final p in ['lib/screens/driver/driver_menu_screen.dart', 'lib/screens/driver/driver_profile_screen.dart']) {
      final src = File(p).readAsStringSync();
      expect(src.contains("stats['level']"), isTrue, reason: p);
      expect(src.contains("'Diamond'") || src.contains("'diamond'"), isFalse, reason: p);
    }
  });
}
