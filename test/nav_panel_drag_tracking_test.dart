import 'dart:io';

import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/screens/driver/nav_trip_panel.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

/// Owner 2026-12-15: "el sheet de navegación no se abre y se cierra fluido,
/// es como si estuviera pesado, un poco lento o ralentizado". Measured on
/// the real panel: the swipe lost its first 18 px (the touch slop: the
/// drag began where the slop ended, not where the finger came down), and
/// opening the options the top edge rose 0.83 px per px of finger — its
/// travel counted the bottom margin that melts away as it opens. Together
/// the sheet trailed the finger by 28–40 px the whole way up (finger 120 →
/// panel 80). Now it sits under the finger.
void main() {
  Widget host({required bool moving, required ValueChanged<double> onH}) =>
      MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: const [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('es'), Locale('en')],
        home: MediaQuery(
          data: const MediaQueryData(
            size: Size(390, 844),
            padding: EdgeInsets.only(top: 47, bottom: 34),
          ),
          child: Scaffold(
            backgroundColor: const Color(0xFF0A1430),
            body: Stack(children: [
              Positioned.fill(
                child: NavTripPanel(
                  hintTripId: 7,
                  onHeightChanged: onH,
                  etaLabel: '7 min · 2.9 mi',
                  riderName: 'William Smith',
                  riderPhotoUrl: '',
                  riderId: null,
                  riderRating: 4.9,
                  riderTrips: 34,
                  riderDays: 25,
                  riderVerified: true,
                  toPickup: true,
                  stopLeg: false,
                  pickupAddress: '1102 Garden Woods Dr',
                  dropoffAddress: 'Pelham Civic Complex',
                  stopLabel: 'AutoZone · 2180 Pelham Pkwy',
                  hasStop: true,
                  fare: 17.02,
                  moving: moving,
                  stage: NavPanelStage.driving,
                  canPickUp: true,
                  waitClock: '2:27',
                  waitProgress: 0,
                  receivingRides: true,
                  lastTrip: false,
                  supportUnread: 0,
                  queuedCanceled: false,
                  onOpenChat: () {},
                  onSupport: () {},
                  onCancelTrip: () {},
                  onArrived: () {},
                  onSlidePickUp: () {},
                  onSlideFinish: () {},
                  onToggleReceiving: () {},
                  onToggleLastTrip: () {},
                  onNoShow: () {},
                ),
              ),
            ]),
          ),
        ),
      );

  // Finger travel → how far the panel's top edge rose, sampled while the
  // finger is still down.
  Future<List<(double, double)>> swipeUp(WidgetTester t,
      {required bool moving}) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final heights = <double>[];
    await t.pumpWidget(host(moving: moving, onH: heights.add));
    await t.pump(const Duration(seconds: 6)); // the swipe hint is gone
    final h0 = heights.last;
    final g = await t.startGesture(t.getCenter(find.text('7 min · 2.9 mi')));
    final out = <(double, double)>[];
    var finger = 0.0;
    for (var i = 0; i < 9; i++) {
      await g.moveBy(const Offset(0, -12));
      finger += 12;
      await t.pump(const Duration(milliseconds: 16));
      out.add((finger, heights.last - h0));
    }
    await g.up();
    await t.pumpAndSettle();
    return out;
  }

  testWidgets('driving: opening the options, the panel stays under the finger',
      (t) async {
    final s = await swipeUp(t, moving: true);
    // Past the slop (18 px) every sample: within 1 px of the finger.
    for (final (finger, rose) in s.where((e) => e.$1 >= 36)) {
      expect(rose, closeTo(finger, 1.0),
          reason: 'finger $finger px → panel $rose px (was ~0.83× minus '
              'the 18 px slop: 120 → 80)');
    }
  });

  testWidgets('parked: opening the whole trip, the panel stays under the '
      'finger', (t) async {
    final s = await swipeUp(t, moving: false);
    for (final (finger, rose) in s.where((e) => e.$1 >= 36)) {
      expect(rose, closeTo(finger, 1.0),
          reason: 'finger $finger px → panel $rose px');
    }
  });

  test('the drag starts where the finger came down; travel = the top edge',
      () {
    final src = File('lib/screens/driver/nav_trip_panel.dart')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(src, contains('dragStartBehavior: DragStartBehavior.down,\n'
        '          onVerticalDragStart: _dragStart,'));
    expect(
        src,
        contains('math.max(60.0, (_bodyH ?? _faceH + 420) - _faceH - '
            '_dockMargin);'),
        reason: 'the margin that melts away is not finger travel');
    expect(src, contains('_dockMargin = 8 + dockInset;'));
  });
}
