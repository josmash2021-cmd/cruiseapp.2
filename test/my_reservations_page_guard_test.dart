import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Owner-approved drawing 2026-11-03: the driver's reservations page as
/// Lyft-style cards — no tabs, no count; a dismissable note; per card the
/// time, pay, go-online deadline, pickup/drop-off, stops (the app's gold
/// stop mark), the rider and the ride type; "Ver detalles" (or "Navegar a
/// la recogida" once confirmed); the FAQ at the end.
///
/// 2026-12-26 (drawing res.html): the card itself is MyReservationCard
/// (reservation_live_cards.dart) — the same things plus its four steps on
/// one rail, with the server's times. How it looks and updates is tested
/// in reservation_live_cards_test.dart; this guards the page around it.
void main() {
  String read(String p) =>
      File(p).readAsStringSync().replaceAll('\r\n', '\n');
  final page = read('lib/screens/driver/my_reservations_page.dart');
  final card = read('lib/screens/driver/reservation_live_cards.dart');
  final map = read('lib/screens/driver/scheduled_rides_map_screen.dart');

  test('the list and the map count share one filter', () {
    // 2026-11-03: "Tus viajes (N)" counted every row the server sent; a
    // web booking "for now" (scheduled_at < created_at + 3 min) also
    // showed as an EN CAMINO reservation.
    expect(page, contains('final fresh = myReservationRows(all, DateTime.now());'));
    expect(map, contains('myReservationRows(trips, DateTime.now()).length'));
    expect(page, contains("at.isBefore(created.add(const Duration(minutes: 3)))"));
    // A refresh asked for mid-load is queued, not dropped.
    expect(page, contains('_reloadQueued = true;'));
  });

  test('the map opens it; the old tabbed list is gone', () {
    expect(map, contains('slideFromRightRoute(const MyReservationsPage())'));
    expect(File('lib/screens/driver/scheduled_rides_screen.dart').existsSync(),
        isFalse);
    expect(page, isNot(contains('TabBar')));
  });

  test('a card: the CTA follows the ride, the stop mark is the app\'s', () {
    // The page hands the card its two actions and the stop count …
    expect(page, contains('child: MyReservationCard('));
    expect(page, contains('onDetails: () => _openDetails(t),'));
    expect(page, contains('onNavigate: () => unawaited(_navigate(t)),'));
    expect(page, contains("stops: _stopCount(t['stops']),"));
    // … and the card picks the button by the ride: details, or navigate
    // once it is on its way.
    expect(card, contains("final enRoute = _str(t['status']) == 'driver_en_route';"));
    expect(card, contains('label: s.myResNavigate,'));
    expect(card, contains('label: s.myResDetails,'));
    expect(card, contains('child: FittedBox(child: RiderStopPin()),'));
    expect(card, contains('s.myResStops(stops)'));
    expect(card, contains('title: enRoute ? s.resStepLeaveDone : s.resStepLeaveTitle,'));
  });

  test('details open the glass page; the end opens the FAQ', () {
    expect(page, contains('showReservationDetail(context, trip, onCancelled: _load)'));
    expect(page, contains('unawaited(showReservationFaq(context));'));
  });

  test('the note can be closed, and stays closed', () {
    expect(page, contains("const _kNoteHiddenKey = 'my_res_note_hidden';"));
    expect(page, contains('if (!_noteHidden) _note(s),'));
  });

  test('Spanish dates without DateFormat locales', () {
    expect(page, isNot(matches(RegExp(r"DateFormat\([^)]*'es'"))));
  });
}
