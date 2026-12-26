// Favorite drivers (owner 2026-12-26) — the app's side of the server
// contract (backend/routers/favorite_drivers.py): what each answer means,
// that a server WITHOUT the feature only turns the feature off, and that a
// call that got no answer never throws.
import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/l10n/favorite_strings.dart';
import 'package:cruise_app/services/favorite_drivers_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'favorite_test_kit.dart';

Map<String, dynamic> _fav({bool? canTake}) => {
      'driver_id': 469,
      'name': 'Carlos M.',
      'first_name': 'Carlos',
      'photo_url': '',
      'rating': 4.9,
      'car': 'Chevrolet Suburban negro',
      'vehicle_make': 'Chevrolet',
      'vehicle_model': 'Suburban',
      'vehicle_color': 'black',
      'vehicle_type': 'vip',
      'rides_together': 14,
      'last_ride_at': '2026-12-13T20:00:00+00:00',
      'saved_at': '2026-12-14T01:00:00+00:00',
      'can_take': canTake,
    };

void main() {
  late FakeFavoriteServer server;

  setUp(() {
    server = FakeFavoriteServer();
    FavoriteDriversService.resetForTest();
    FavoriteDriversService.call = server.call;
  });
  tearDown(FavoriteDriversService.resetForTest);

  test('the list: what the rider may see of a driver, and nothing else', () async {
    server.answers['GET /favorite-drivers'] = (
      status: 200,
      body: {
        'max': 10,
        'favorites': [_fav()],
      },
    );
    final list = await FavoriteDriversService.list();
    expect(list, hasLength(1));
    final d = list!.single;
    expect(d.name, 'Carlos M.');
    expect(d.shortFirst, 'Carlos');
    expect(d.rating, 4.9);
    expect(d.ridesTogether, 14);
    expect(d.vehicleType, 'vip');
    expect(d.canTake, isNull, reason: 'no category was asked about');
    expect(d.carLine(es: true), 'Chevrolet Suburban negro');
    expect(d.carLine(es: false), 'Black Chevrolet Suburban');
    expect(d.shortCarLine(es: true), 'Suburban negro');
    expect(d.shortCarLine(es: false), 'Black Suburban');
    expect(FavoriteDriversService.supported, isTrue);
    expect(FavoriteDriversService.cached, hasLength(1));
  });

  test('asking for a category sends it and reads who can take it', () async {
    server.answers['GET /favorite-drivers?vehicle_type=vip'] = (
      status: 200,
      body: {
        'favorites': [_fav(canTake: true), {..._fav(canTake: false), 'driver_id': 242}],
      },
    );
    final list = await FavoriteDriversService.list(vehicleType: 'vip');
    expect(list!.map((d) => d.canTake), [true, false]);
    expect(FavoriteDriversService.cached, isNull,
        reason: 'a per-category list is not the plain list');
  });

  test('a server without the feature (404) only turns it off', () async {
    server.answers['GET /favorite-drivers'] =
        (status: 404, body: {'detail': 'Not Found'});
    expect(await FavoriteDriversService.list(), isNull);
    expect(FavoriteDriversService.supported, isFalse);
  });

  test('no answer is null, never a throw', () async {
    server.answers['GET /favorite-drivers'] = (status: 0, body: null);
    expect(await FavoriteDriversService.list(), isNull);
    expect(FavoriteDriversService.supported, isNull);
    server.answers['GET /trips/7/preferred-driver'] = (status: 0, body: null);
    expect(await FavoriteDriversService.requestOf(7), isNull);
    server.answers['GET /favorite-drivers/trip/7'] = (status: 503, body: null);
    expect(await FavoriteDriversService.tripStatus(7), isNull);
  });

  test('saving: by the trip on the rating page, and what each refusal means', () async {
    var changes = 0;
    void onChange() => changes++;
    FavoriteDriversService.changed.addListener(onChange);
    addTearDown(() => FavoriteDriversService.changed.removeListener(onChange));

    server.answers['POST /favorite-drivers'] = (status: 200, body: {'ok': true});
    expect(await FavoriteDriversService.save(tripId: 868),
        FavoriteSaveResult.saved);
    expect(server.bodies.last, {'trip_id': 868});
    expect(changes, 1, reason: 'pages showing the list re-read');

    expect(await FavoriteDriversService.save(driverId: 469),
        FavoriteSaveResult.saved);
    expect(server.bodies.last, {'driver_id': 469});

    server.answers['POST /favorite-drivers'] =
        (status: 409, body: {'detail': 'favorites_full'});
    expect(await FavoriteDriversService.save(driverId: 1),
        FavoriteSaveResult.full);
    server.answers['POST /favorite-drivers'] =
        (status: 409, body: {'detail': 'no_completed_trip'});
    expect(await FavoriteDriversService.save(driverId: 1),
        FavoriteSaveResult.noCompletedTrip);
    server.answers['POST /favorite-drivers'] = (status: 404, body: null);
    expect(await FavoriteDriversService.save(driverId: 1),
        FavoriteSaveResult.gone);
    server.answers['POST /favorite-drivers'] = (status: 0, body: null);
    expect(await FavoriteDriversService.save(driverId: 1),
        FavoriteSaveResult.failed);
    expect(changes, 2);
  });

  test('the trip status: saved already, can be saved, list full', () {
    final st = FavoriteTripStatus.fromJson({
      'driver_id': 469,
      'first_name': 'Carlos',
      'name': 'Carlos M.',
      'is_favorite': false,
      'can_save': true,
      'count': 10,
      'max': 10,
    })!;
    expect(st.hidden, isFalse);
    expect(st.full, isTrue);
    expect(tripStatus(canSave: false).hidden, isTrue,
        reason: 'no completed trip with this driver yet');
    expect(tripStatus(isFavorite: true, canSave: false).hidden, isFalse);
    expect(tripStatus(isFavorite: true, count: 10).full, isFalse);
  });

  test('the intent goes out with the time in UTC and the category', () async {
    server.answers['POST /favorite-drivers/intent'] =
        (status: 200, body: {'ok': true, 'exclusive': true, 'wait_minutes': 30});
    final r = await FavoriteDriversService.registerIntent(
      driverId: 469,
      scheduledAt: DateTime.utc(2026, 12, 27, 16),
      vehicleType: 'vip',
    );
    expect(r, (exclusive: true, waitMinutes: 30));
    expect(server.bodies.last, {
      'driver_id': 469,
      'scheduled_at': '2026-12-27T16:00:00.000Z',
      'vehicle_type': 'vip',
    });
    server.answers['POST /favorite-drivers/intent'] =
        (status: 409, body: {'detail': 'cannot_take_category'});
    expect(
      await FavoriteDriversService.registerIntent(
          driverId: 469, scheduledAt: DateTime.now(), vehicleType: 'vip'),
      isNull,
      reason: 'the reservation goes on as an ordinary one',
    );
  });

  test('the request of a reservation: its state and its clock on THIS phone', () {
    final now = DateTime(2026, 12, 26, 9, 0, 0);
    final v = FavoriteRequestView.fromJson({
      'state': 'waiting',
      'driver': _fav(),
      'until': '2026-12-26T14:24:00+00:00',
      'seconds_left': 24 * 60,
      'rides_together': 14,
    }, now: now)!;
    expect(v.state, FavoriteRequestState.waiting);
    expect(v.asking, isTrue);
    expect(v.driver!.name, 'Carlos M.');
    expect(v.minutesLeft(now), 24);
    expect(v.minutesLeft(now.add(const Duration(seconds: 61))), 23);
    expect(v.minutesLeft(now.add(const Duration(minutes: 23, seconds: 30))), 1);
    expect(v.minutesLeft(now.add(const Duration(minutes: 30))), 0);

    // A VIP waiting for its approval: asked, but the clock has not started.
    final held = FavoriteRequestView.fromJson(
        {'state': 'waiting', 'driver': _fav(), 'until': null, 'seconds_left': null})!;
    expect(held.minutesLeft(now), isNull);

    for (final (raw, state) in [
      ('open', FavoriteRequestState.open),
      ('taken', FavoriteRequestState.taken),
      ('passed', FavoriteRequestState.passed),
      ('declined', FavoriteRequestState.declined),
      ('cancelled', FavoriteRequestState.cancelled),
      ('none', FavoriteRequestState.none),
      ('something new', FavoriteRequestState.none),
    ]) {
      expect(FavoriteRequestView.fromJson({'state': raw})!.state, state);
    }
    expect(FavoriteRequestView.fromJson({'state': 'taken'})!.asking, isFalse);
  });

  test('the driver saying "No puedo ese día": done also when it already opened', () async {
    server.answers['POST /scheduled-trips/9/favorite-decline'] =
        (status: 200, body: {'ok': true});
    expect(await FavoriteDriversService.decline(9), isTrue);
    server.answers['POST /scheduled-trips/9/favorite-decline'] =
        (status: 409, body: {'detail': 'not_waiting'});
    expect(await FavoriteDriversService.decline(9), isTrue);
    server.answers['POST /scheduled-trips/9/favorite-decline'] =
        (status: 403, body: {'detail': 'Not yours'});
    expect(await FavoriteDriversService.decline(9), isFalse);
    server.answers['POST /scheduled-trips/9/favorite-decline'] =
        (status: 0, body: null);
    expect(await FavoriteDriversService.decline(9), isFalse);
  });

  group('the words', () {
    final es = S(const Locale('es'));
    final en = S(const Locale('en'));

    test('Spanish and English, as approved', () {
      expect(es.favSaveTitle('Carlos'), 'Guardar a Carlos como favorito');
      expect(es.favSaveSub('Carlos'),
          'Podrás pedir a Carlos en tus próximas reservas');
      expect(en.favSaveTitle('Carlos'), 'Save Carlos as a favorite');
      expect(en.favSaveSub('Carlos'), 'Request Carlos for your next reservations');
      expect(es.favSheetTitle, '¿Quién te lleva?');
      expect(en.favSheetTitle, 'Who drives you?');
      expect(es.favAskFirstNote('Carlos', 30),
          'Le avisamos primero a Carlos. Si no la toma en 30 min, pasa a otros conductores.');
      expect(en.favAskFirstNote('Carlos', 30),
          'We ask Carlos first. If it is not taken in 30 min, it goes to other drivers.');
      expect(es.favWaiting(24), 'Esperando que confirme · le quedan 24 min');
      expect(en.favWaiting(24), 'Waiting for confirmation · 24 min left');
      expect(es.favWaiting(null), 'Esperando que confirme');
      expect(es.favIfCannot('Carlos'),
          'Si Carlos no puede, buscamos otro conductor y te avisamos.');
      expect(en.favSwitchAny, 'Switch to any driver');
      expect(es.favPickedYou, 'TE ELIGIÓ COMO FAVORITO');
      expect(en.favPickedYou, 'PICKED YOU AS A FAVORITE');
      expect(es.favDriverDeadline(24),
          'Tienes 24 min para tomarla. Después pasa a otros conductores.');
      expect(es.favCannotThatDay, 'No puedo ese día');
      expect(en.favCannotThatDay, "I can't that day");
      expect(es.favRidesWithYou(14), '14 viajes contigo');
      expect(es.favRidesWithYou(1), '1 viaje contigo');
      expect(en.favRidesWithYou(1), '1 ride with you');
      expect(es.favRidesAndLast(14, DateTime(2026, 12, 13)),
          '14 viajes contigo · último el 13 dic');
      expect(es.favRidesAndLast(1, DateTime(2026, 11, 28)),
          '1 viaje contigo · el 28 nov');
      expect(en.favRidesAndLast(14, DateTime(2026, 12, 13)),
          '14 rides with you · last on Dec 13');
      expect(es.favTierName('vip'), 'VIP');
      expect(es.favTierName('electric_pro'), 'Electric Pro');
    });

    test('nothing a user reads says dispatch, and nothing assumes a gender', () {
      for (final s in [es, en]) {
        final all = [
          s.favSaveTitle('X'), s.favSaveSub('X'), s.favAlreadyTitle('X'),
          s.favAlreadySub('X'), s.favFullTitle(10), s.favFullSub('X'),
          s.favRowLabel, s.favAnyDriver, s.favRowPicked('X'), s.favSheetTitle,
          s.favAnySub, s.favYourFavorites, s.favNoCar('VIP'),
          s.favAskFirstNote('X', 30), s.favAskOpenNote('X'),
          s.favRequestBtn('X'), s.favUseAnyBtn, s.favRequested('X'),
          s.favWaiting(3), s.favWaiting(0), s.favOpenLine, s.favIfCannot('X'),
          s.favSwitchAny, s.favSwitchAskTitle, s.favSwitchAskBody('X'),
          s.favSwitchConfirm, s.favConfirmed, s.favPassedSub('X'),
          s.favBookedAsked('X'), s.favDriversTitle, s.favNewTag, s.favListSub,
          s.favRemove, s.favRemoveAsk('X'), s.favRemoveBody('X'), s.favHint,
          s.favEmptyTitle, s.favEmptyBody, s.favLoadError, s.favSaveShort,
          s.favSavedShort, s.favSavedToast('X'), s.favRemovedToast('X'),
          s.favFullToast(10), s.favSaveError, s.favPickedYou,
          s.favDriverDeadline(5), s.favDriverDeadline(0),
          s.favDriverDeadline(null), s.favCannotThatDay, s.favDeclineAskTitle,
          s.favDeclineAskBody, s.favDeclineConfirm, s.favDeclineBack,
          s.favDeclinedToast, s.favDeclineError,
        ];
        for (final text in all) {
          expect(text.trim(), isNotEmpty);
          final low = text.toLowerCase();
          for (final banned in [
            'dispatch', 'despacho', 'operador', 'operator', 'admin',
            ' him', ' her ', ' his ', ' he ', ' she ',
            ' lo ', ' la conductora', 'guárdalo', 'pedirlo ', ' él ',
          ]) {
            expect(low.contains(banned), isFalse,
                reason: '"$text" contains "$banned"');
          }
        }
      }
    });
  });
}
