import 'dart:io';

import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/screens/driver/driver_rate_rider_screen.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The driver's end-of-trip page (owner 2026-12-25, option A of the drawing:
/// "modernicemos esa página pero sin que aparezca el monto" and "si colocan
/// menos de 3 estrellas abre una nota para dejar un reporte").
///
/// What must hold: no money anywhere, the three tiles are the trip's own
/// numbers (a missing one is left out, never guessed), past an hour the
/// duration reads in hours, under 3 stars the note opens, is required and is
/// what gets sent, and the buttons stay pinned and whole on a small screen.
///
/// And since 2026-12-26 the stars themselves are kept: every rating, 1 to 5,
/// goes to the driver's own endpoint (`POST /trips/{id}/driver-rating` —
/// `/rate` has refused drivers since 2026-10-24), and a failure there never
/// holds the driver on the page.

/// GET /trips/901/fare-breakdown as the server sends it — WITH its money, so
/// the test proves the page does not print it.
Map<String, dynamic> _trip({
  String? pickup = '2026-12-25T20:12:40',
  String? dropoff = '2026-12-25T20:42:05',
  double? miles = 12.0,
}) =>
    {
      'trip_id': 901,
      'items': const [
        {'key': 'trip_fare', 'label_es': 'Tarifa', 'label_en': 'Fare', 'amount': 48.5, 'amount_cents': 4850},
        {'key': 'tip', 'label_es': 'Propina', 'label_en': 'Tip', 'amount': 6.0, 'amount_cents': 600},
      ],
      'total': 54.5,
      'total_cents': 5450,
      'fare': 48.5,
      'tip_amount': 6.0,
      'driver_earnings': 39.95,
      'is_final': true,
      'distance_miles': miles,
      'duration_minutes': 27,
      'pickup_address': 'NE 4th St, Hallandale Beach, FL 33009, USA',
      'dropoff_address': 'MIA · Miami Intl — Iberia',
      'trip_status': 'completed',
      'pickup_lat': 25.9935,
      'pickup_lng': -80.1466,
      'dropoff_lat': 25.7954,
      'dropoff_lng': -80.2788,
      'stop_points': const [],
      'local_times': {
        'requested': '2026-12-25T20:01:00',
        'pickup': pickup,
        'dropoff': dropoff,
      },
    };

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  void screen(WidgetTester t, [Size size = const Size(390, 844)]) {
    t.view.physicalSize = size * 3;
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
  }

  final sent = <TripEndFeedback>[];
  var left = 0;
  var sendOk = true;

  setUp(() {
    sent.clear();
    left = 0;
    sendOk = true;
  });

  Widget page({
    String lang = 'es',
    String name = 'María García',
    Map<String, dynamic>? trip,
    String pickupAddress = 'NE 4th St, Hallandale Beach, FL 33009, USA',
    String dropoffAddress = 'MIA · Miami Intl — Iberia',
    bool withTrip = true,
  }) =>
      MaterialApp(
        locale: Locale(lang),
        localizationsDelegates: const [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('es'), Locale('en')],
        home: DriverRateRiderScreen(
          tripId: 901,
          riderName: name,
          riderId: 77,
          // What the driver earned: passed by the trip screen, never shown.
          fare: 39.95,
          pickupLat: 25.9935,
          pickupLng: -80.1466,
          dropoffLat: 25.7954,
          dropoffLng: -80.2788,
          pickupAddress: pickupAddress,
          dropoffAddress: dropoffAddress,
          endedAt: DateTime(2026, 12, 25, 20, 43),
          initialTrip: withTrip ? (trip ?? _trip()) : null,
          loadNetwork: false,
          sender: (f) async {
            sent.add(f);
            return sendOk;
          },
          onLeave: () => left++,
        ),
      );

  Finder star(int n) => find.byKey(ValueKey('trip-end-star-$n'));
  final send = find.byKey(const ValueKey('trip-end-send'));
  final skip = find.byKey(const ValueKey('trip-end-skip'));
  final note = find.byKey(const ValueKey('trip-end-note'));
  final noteError = find.byKey(const ValueKey('trip-end-note-error'));

  Future<void> open(WidgetTester t, Widget w) async {
    await t.pumpWidget(w);
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f);
    await t.pumpAndSettle();
    await t.tap(f);
    await t.pumpAndSettle();
  }

  /// "Enviar y seguir": once it leaves, the button keeps its spinner (the
  /// real page is replaced by the next one), so this pumps by the clock.
  Future<void> submit(WidgetTester t) async {
    await t.ensureVisible(send);
    await t.pumpAndSettle();
    await t.tap(send);
    await t.pump();
    await t.pump(const Duration(milliseconds: 700));
    await t.pump(const Duration(milliseconds: 700));
  }

  void expectNoMoney() {
    expect(find.textContaining('\$', findRichText: true), findsNothing, reason: 'no amount on this page');
    for (final amount in const ['39.95', '48.5', '54.5', '6.00']) {
      expect(find.textContaining(amount, findRichText: true), findsNothing, reason: amount);
    }
  }

  /// The pinned buttons are whole, inside the screen, and nothing that
  /// scrolls is painted over them.
  void expectButtonsWhole(WidgetTester t) {
    final h = t.view.physicalSize.height / t.view.devicePixelRatio;
    final w = t.view.physicalSize.width / t.view.devicePixelRatio;
    final b = t.getRect(send);
    final s = t.getRect(skip);
    expect(b.height, 54);
    expect(b.left, greaterThanOrEqualTo(0));
    expect(b.right, lessThanOrEqualTo(w));
    expect(s.top, greaterThanOrEqualTo(b.bottom), reason: 'Omitir sits under the button');
    expect(s.bottom, lessThanOrEqualTo(h - 33.9), reason: 'the drawing keeps 34 under Omitir');
    final scroll = t.getRect(find.byType(SingleChildScrollView));
    expect(scroll.bottom, lessThanOrEqualTo(b.top), reason: 'the middle ends above the buttons');
  }

  testWidgets('the page as drawn: title, the trip\'s three numbers, the rail, no amount', (t) async {
    screen(t);
    await open(t, page());

    expect(find.text('Viaje terminado'), findsOneWidget);
    expect(find.text('Dejaste a María en su destino'), findsOneWidget);
    expect(find.text('12.0 mi'), findsOneWidget);
    expect(find.text('Recorrido'), findsOneWidget);
    expect(find.text('30 min'), findsOneWidget, reason: '8:12 → 8:42, as the two hours read');
    expect(find.text('Duración'), findsOneWidget);
    expect(find.text('Llegada'), findsOneWidget);
    // The arrival hour: on its tile and at the drop-off's end of the rail.
    expect(find.text('8:42 PM'), findsNWidgets(2));
    expect(find.text('8:12 PM'), findsOneWidget);
    expect(find.text('NE 4th St, Hallandale Beach'), findsOneWidget);
    expect(find.text('MIA · Miami Intl — Iberia'), findsOneWidget);
    expect(find.text('¿Cómo te fue con María?'), findsOneWidget);
    expect(find.text('Tu calificación es privada'), findsOneWidget);
    expect(find.text('MG'), findsOneWidget);
    expect(find.text('Enviar y seguir'), findsOneWidget);
    expect(find.text('Omitir'), findsOneWidget);
    // Nothing to choose from until a star is chosen.
    expect(find.text('Puntual'), findsNothing);
    expect(note, findsNothing);
    expectNoMoney();
    expectButtonsWhole(t);
    // The route's box is there even with no streets image (tests have no
    // network): the page never shows a broken top.
    expect(t.takeException(), isNull);
  });

  testWidgets('5 stars: the chips open, and the rating goes with them', (t) async {
    screen(t);
    await open(t, page());

    // Without a star the button does nothing.
    await submit(t);
    expect(sent, isEmpty);
    expect(left, 0);

    await tap(t, star(5));
    for (final chip in const ['Puntual', 'Amable', 'Con respeto', 'Buen trato']) {
      expect(find.text(chip), findsOneWidget, reason: chip);
    }
    expect(note, findsNothing, reason: 'no note is asked for from 3 stars up');
    expectNoMoney();

    await tap(t, find.text('Puntual'));
    await tap(t, find.text('Amable'));
    await tap(t, find.text('Buen trato'));
    await tap(t, find.text('Buen trato')); // off again
    await submit(t);

    expect(sent, hasLength(1));
    expect(sent.single.stars, 5);
    expect(sent.single.tags, ['Puntual', 'Amable']);
    expect(sent.single.report, isNull);
    expect(left, 1, reason: 'Enviar y seguir leaves the page');
  });

  testWidgets('2 stars: the note opens, is required, and is sent as the report', (t) async {
    screen(t);
    await open(t, page());

    await tap(t, star(2));
    expect(note, findsOneWidget);
    expect(find.text('¿Qué pasó?'), findsOneWidget);
    expect(find.textContaining('María no lo ve'), findsOneWidget);
    expect(find.text('0/500'), findsOneWidget);
    expect(find.text('Puntual'), findsNothing, reason: 'the chips give way to the note');
    expectNoMoney();
    expectButtonsWhole(t);

    // Nothing written: it is not sent, and the page says why.
    await submit(t);
    expect(sent, isEmpty);
    expect(left, 0);
    expect(noteError, findsOneWidget);
    expect(find.text('Escribe qué pasó para enviar tu reporte.'), findsOneWidget);

    // Spaces are not a report either.
    await t.enterText(note, '    ');
    await t.pumpAndSettle();
    await submit(t);
    expect(sent, isEmpty);

    await t.enterText(note, '  Fumó dentro del carro y no quiso apagarlo. ');
    await t.pumpAndSettle();
    expect(noteError, findsNothing, reason: 'the complaint goes once something is written');
    expect(find.text('45/500'), findsOneWidget);
    await submit(t);

    expect(sent, hasLength(1));
    expect(sent.single.stars, 2);
    expect(sent.single.report, 'Fumó dentro del carro y no quiso apagarlo.');
    expect(sent.single.tags, isEmpty);
    expect(left, 1);
  });

  testWidgets('1 star is a report too; 3 stars is not', (t) async {
    screen(t);
    await open(t, page());

    await tap(t, star(1));
    expect(note, findsOneWidget);
    await tap(t, star(3));
    expect(note, findsNothing);
    expect(find.text('Puntual'), findsOneWidget);
    await submit(t);
    expect(sent.single.stars, 3);
    expect(sent.single.report, isNull);
    expect(left, 1);
  });

  testWidgets('a note written and then 4 stars: nothing of the note is sent', (t) async {
    screen(t);
    await open(t, page());

    await tap(t, star(4));
    await tap(t, find.text('Amable'));
    await tap(t, star(2));
    await t.enterText(note, 'Me equivoqué de estrella');
    await t.pumpAndSettle();
    await tap(t, star(4));
    expect(note, findsNothing);
    await submit(t);
    expect(sent.single.stars, 4);
    expect(sent.single.report, isNull);
    expect(sent.single.tags, ['Amable']);
  });

  testWidgets('a report that does not go is not dropped in silence', (t) async {
    screen(t);
    await open(t, page());
    sendOk = false;

    await tap(t, star(1));
    await t.enterText(note, 'No quiso bajarse del carro.');
    await t.pumpAndSettle();
    await submit(t);

    expect(sent, hasLength(1));
    expect(left, 0, reason: 'the page stays: the driver wrote something');
    expect(find.text('No se pudo enviar tu reporte. Revisa tu conexión e intenta otra vez.'), findsOneWidget);
    expect(t.widget<TextField>(note).controller!.text, 'No quiso bajarse del carro.');

    // Again, and now it goes.
    sendOk = true;
    await submit(t);
    expect(sent, hasLength(2));
    expect(left, 1);
  });

  testWidgets('Omitir leaves without sending anything, once', (t) async {
    screen(t);
    await open(t, page());

    await tap(t, star(2));
    await t.enterText(note, 'algo');
    await t.pumpAndSettle();
    await tap(t, skip);
    expect(sent, isEmpty);
    expect(left, 1);
    // A second tap while it leaves is the same departure.
    await t.tap(skip, warnIfMissed: false);
    await t.pumpAndSettle();
    expect(left, 1);
  });

  testWidgets('past an hour the duration reads in hours', (t) async {
    screen(t);
    await open(t, page(trip: _trip(pickup: '2026-12-25T19:30:10', dropoff: '2026-12-25T20:42:00')));

    expect(find.text('1 h 12 min'), findsOneWidget);
    expect(find.textContaining('72 min'), findsNothing);
    expect(find.text('7:30 PM'), findsOneWidget);
  });

  testWidgets('a number the trip does not have is left out, never guessed', (t) async {
    screen(t);
    // No miles on the record and the trip's start hour unknown.
    await open(t, page(trip: _trip(pickup: null, miles: null)));

    expect(find.byKey(const ValueKey('trip-end-distance')), findsNothing);
    expect(find.text('Recorrido'), findsNothing);
    expect(find.byKey(const ValueKey('trip-end-duration')), findsNothing);
    expect(find.text('Duración'), findsNothing);
    expect(find.textContaining(' mi'), findsNothing);
    expect(find.textContaining(' min'), findsNothing);
    // The arrival is known either way.
    expect(find.text('Llegada'), findsOneWidget);
    expect(find.text('8:42 PM'), findsNWidgets(2));
    expect(find.text('—'), findsNothing);
    expectNoMoney();
  });

  testWidgets('with no answer from the server: the phone\'s own end hour, and nothing else', (t) async {
    screen(t);
    await open(t, page(withTrip: false));

    expect(find.text('8:43 PM'), findsNWidgets(2), reason: 'when the trip ended on this phone');
    expect(find.text('Recorrido'), findsNothing);
    expect(find.text('Duración'), findsNothing);
    // What the trip screen handed over is still there.
    expect(find.text('NE 4th St, Hallandale Beach'), findsOneWidget);
    expect(find.text('Viaje terminado'), findsOneWidget);
    expectNoMoney();
  });

  testWidgets('360 wide, long name and long addresses, the note open: nothing cut, buttons pinned', (t) async {
    screen(t, const Size(360, 800));
    await open(
      t,
      page(
        name: 'Maximiliano Alejandro Fernández de la Vega',
        pickupAddress: 'Residencias Los Jardines del Country Club Norte, 12345 Northwest One Hundred Twenty-Third Avenue, '
            'Hialeah Gardens, FL 33018, USA',
        dropoffAddress: 'Fort Lauderdale-Hollywood International Airport · Terminal 1 — Southwest Airlines',
        trip: _trip(pickup: '2026-12-25T09:05:00', dropoff: '2026-12-25T12:59:00', miles: 1234.5),
      ),
    );
    expect(t.takeException(), isNull, reason: 'no overflow at 360');
    expect(find.text('3 h 54 min'), findsOneWidget);
    expect(find.text('1234.5 mi'), findsOneWidget);
    expect(find.text('12:59 PM'), findsNWidgets(2));
    expect(find.textContaining('Maximiliano'), findsNWidgets(2));
    expectButtonsWhole(t);

    // On a small screen the card opens below the fold: what opened comes
    // into view by itself, whole, above the pinned buttons.
    await tap(t, star(5));
    expect(t.takeException(), isNull);
    expectButtonsWhole(t);
    for (final chip in const ['Puntual', 'Amable', 'Con respeto', 'Buen trato']) {
      expect(t.getRect(find.text(chip)).bottom, lessThanOrEqualTo(t.getRect(send).top), reason: chip);
    }

    await tap(t, star(2));
    expect(t.takeException(), isNull);
    expectButtonsWhole(t);
    expect(t.getRect(note).bottom, lessThanOrEqualTo(t.getRect(send).top),
        reason: 'the note is in view without scrolling for it');
    expect(t.getRect(note).top, greaterThanOrEqualTo(0));
    await t.enterText(note, 'x' * 600);
    await t.pumpAndSettle();
    expect(t.widget<TextField>(note).controller!.text.length, 500, reason: 'the server takes 500');
    expect(find.text('500/500'), findsOneWidget);
    expect(t.takeException(), isNull);
    expectNoMoney();
  });

  testWidgets('English, 360 wide: every string has its translation and fits', (t) async {
    screen(t, const Size(360, 800));
    await open(t, page(lang: 'en', name: 'Christopher Montgomery'));

    expect(find.text('Trip complete'), findsOneWidget);
    expect(find.text('You dropped Christopher off'), findsOneWidget);
    expect(find.text('Distance'), findsOneWidget);
    expect(find.text('Duration'), findsOneWidget);
    expect(find.text('Arrival'), findsOneWidget);
    expect(find.text('How did it go with Christopher?'), findsOneWidget);
    expect(find.text('Your rating is private'), findsOneWidget);
    expect(find.text('Send and continue'), findsOneWidget);
    expect(find.text('Skip'), findsOneWidget);
    await tap(t, star(4));
    for (final chip in const ['On time', 'Friendly', 'Respectful', 'Courteous']) {
      expect(find.text(chip), findsOneWidget, reason: chip);
    }
    await tap(t, star(2));
    expect(find.text('What happened?'), findsOneWidget);
    expect(find.textContaining('Christopher does not see it'), findsOneWidget);
    await submit(t);
    expect(find.text('Write what happened to send your report.'), findsOneWidget);
    // The team's words stay the same whatever the page's language.
    await tap(t, star(5));
    await tap(t, find.text('On time'));
    await submit(t);
    expect(sent.single.tags, ['Puntual']);
    expect(t.takeException(), isNull);
    expectNoMoney();
  });

  testWidgets('a passenger without a name: no sentence built around a missing word', (t) async {
    screen(t);
    await open(t, page(name: 'Rider'));

    expect(find.text('Llegaste al destino'), findsOneWidget);
    expect(find.text('¿Cómo te fue en este viaje?'), findsOneWidget);
    expect(find.textContaining('Rider'), findsNothing);
    await tap(t, star(1));
    expect(find.textContaining('nadie más'), findsOneWidget);
  });

  testWidgets('Android 360×800 with the 3-button bar: the buttons clear ALL of it (rule 77d)', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    screen(t, const Size(360, 800));
    t.view.padding = const FakeViewPadding(top: 24 * 3, bottom: 48 * 3);
    await open(t, page());
    await tap(t, star(2));

    // Omitir ends above the bar with a margin: 800 − 48 − 12.
    expect(t.getRect(skip).bottom, lessThanOrEqualTo(740.1));
    expect(t.getRect(send).bottom, lessThan(t.getRect(skip).top + 12.1));
    expectButtonsWhole(t);
    expect(t.takeException(), isNull);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('iPhone 390×844: the drawing\'s 34 under Omitir, the button where it was drawn', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    screen(t);
    t.view.padding = const FakeViewPadding(top: 47 * 3, bottom: 34 * 3);
    await open(t, page());

    expect(t.getRect(skip).bottom, closeTo(810, 0.6));
    expect(t.getRect(send).top, closeTo(727, 1.0));
    // The header sits over the map's faded bottom, where it was drawn.
    final title = t.getRect(find.text('Viaje terminado'));
    expect(title.top, greaterThanOrEqualTo(232));
    expect(title.top, lessThan(300), reason: 'over the map, not under it');
    debugDefaultTargetPlatformOverride = null;
  });

  group('the page\'s rules', () {
    test('Android clears the whole navigation bar; the drawing\'s 34 is the floor', () {
      // 3-button bar (48): all of it and a margin, never half.
      expect(tripEndBottomInset(systemBottom: 48, android: true), 60);
      // Gesture bar (24).
      expect(tripEndBottomInset(systemBottom: 24, android: true), 36);
      expect(tripEndBottomInset(systemBottom: 0, android: true), 34);
      // iPhone: the home indicator's own 34, as drawn.
      expect(tripEndBottomInset(systemBottom: 34, android: false), 34);
      expect(tripEndBottomInset(systemBottom: 0, android: false), 34);
      // The keyboard is up: there is no bar under the buttons.
      expect(tripEndBottomInset(systemBottom: 0, android: true, keyboardOpen: true), 12);
    });

    test('a place is one line without its state, zip and country', () {
      expect(tripEndPlaceLine('NE 4th St, Hallandale Beach, FL 33009, USA'), 'NE 4th St, Hallandale Beach');
      expect(tripEndPlaceLine('3659 Lorna Rd, Hoover, AL, USA'), '3659 Lorna Rd, Hoover');
      expect(tripEndPlaceLine('Crunch Fitness, 1761 E Hallandale Beach Blvd, Hallandale Beach, FL 33009'),
          'Crunch Fitness, 1761 E Hallandale Beach Blvd');
      expect(tripEndPlaceLine('MIA · Miami Intl — Iberia'), 'MIA · Miami Intl — Iberia');
      expect(tripEndPlaceLine('Miami'), 'Miami');
      expect(tripEndPlaceLine('  '), '');
    });

    test('minutes are the difference of the two hours as printed, or nothing', () {
      DateTime at(int h, int m, [int s = 0]) => DateTime(2026, 12, 25, h, m, s);
      expect(tripEndMinutes(at(20, 12, 50), at(20, 42, 5)), 30);
      expect(tripEndMinutes(at(19, 30), at(20, 42)), 72);
      expect(tripEndMinutes(at(20, 12), at(20, 12, 40)), isNull, reason: 'not a stretch of time');
      expect(tripEndMinutes(at(20, 42), at(20, 12)), isNull, reason: 'backwards is bad data');
      expect(tripEndMinutes(null, at(20, 42)), isNull);
      expect(tripEndMinutes(at(20, 12), null), isNull);
    });

    test('the report limit is the server\'s', () {
      expect(kTripEndReportMaxChars, 500);
      expect(kTripEndReportBelowStars, 3);
    });
  });

  group('the stars go to the driver\'s own endpoint', () {
    ({int status, String detail}) answer(int status, [String detail = '']) => (status: status, detail: detail);

    test('kept at the first answer', () async {
      var calls = 0;
      final ok = await sendTripEndStars(() async {
        calls++;
        return answer(200);
      });
      expect(ok, isTrue);
      expect(calls, 1);
    });

    test('the completion still on its way: asked once more, and no more than that', () async {
      var calls = 0;
      final ok = await sendTripEndStars(() async {
        calls++;
        return calls == 1 ? answer(409, 'trip_not_finished') : answer(200);
      }, retryAfter: Duration.zero);
      expect(ok, isTrue);
      expect(calls, 2);

      calls = 0;
      final never = await sendTripEndStars(() async {
        calls++;
        return answer(409, 'trip_not_finished');
      }, retryAfter: Duration.zero);
      expect(never, isFalse);
      expect(calls, 2, reason: 'one retry, not a loop');
    });

    test('a refusal is not retried, and nothing is ever thrown', () async {
      for (final status in [403, 404, 422, 500]) {
        var calls = 0;
        final ok = await sendTripEndStars(() async {
          calls++;
          return answer(status, 'no');
        }, retryAfter: Duration.zero);
        expect(ok, isFalse, reason: '$status');
        expect(calls, 1, reason: '$status');
      }
      var calls = 0;
      final ok = await sendTripEndStars(() async {
        calls++;
        throw const SocketException('no network');
      }, retryAfter: Duration.zero);
      expect(ok, isFalse);
      expect(calls, 1);
    });

    test('the page sends every rating there, capped at 6 s like its other writes', () {
      final src = File('lib/screens/driver/driver_rate_rider_screen.dart').readAsStringSync().replaceAll('\r\n', '\n');
      final save = src.substring(src.indexOf('Future<void> _saveRating('), src.indexOf('Future<void> _goOnline('));
      // Inside the same guard as the others: its own try, its own 6 s.
      expect(save, contains("await write().timeout(const Duration(seconds: 6));"));
      expect(
        save,
        contains("guarded('driver rating', () async {\n"
            "        await sendTripEndStars(\n"
            "          () => ApiService.rateTripRider(tripId: widget.tripId, stars: f.stars, tags: f.tags),"),
      );
      // Every rating: no star count decides whether it is sent.
      expect(save, isNot(contains('f.stars >')));
      expect(save, isNot(contains('f.stars <')));
      expect(save, isNot(contains('if (f.report')));
      // Its other writes are still there.
      expect(save, contains('ApiService.rateTrip(tripId: widget.tripId'));
      expect(save, contains("ref('ratings/riders')"));
      expect(save, contains("'riderRating': f.stars"));
      // The report still goes first, and only it can keep the driver here.
      final send = src.substring(src.indexOf('Future<bool> _send('), src.indexOf('Future<bool> _sendReport('));
      expect(send, contains('if (f.report != null && !await _sendReport(f)) return false;'));
      expect(send, contains('await _saveRating(f);\n    return true;'));
    });

    test('the call is POST /trips/{id}/driver-rating with the stars and the chips, never money or words', () {
      final api = File('lib/services/api_service.dart').readAsStringSync().replaceAll('\r\n', '\n');
      final start = api.indexOf('static Future<({int status, String detail})> rateTripRider({');
      expect(start, greaterThan(0));
      final body = api.substring(start, api.indexOf('/// Get ratings for a user.', start));
      expect(body, contains(r"Uri.parse('$_baseUrl/trips/$tripId/driver-rating')"));
      expect(body, contains("'stars': stars,"));
      expect(body, contains("if (tags.isNotEmpty) 'tags': tags,"));
      expect(body, isNot(contains('tip')));
      expect(body, isNot(contains('comment')));
      expect(body, contains('.timeout(const Duration(seconds: 10))'));
    });
  });
}
