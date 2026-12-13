// The rider's trip sheet answers a swipe, and its buttons answer after it
// opened and closed (owner 2026-12-13: "si lo deslizan no se abre todo porque
// hay que dejarlo presionado y arrastrarlo… cuando estaba cerrado el sheet no
// funcionaban los botones").
import 'dart:io';

import 'package:cruise_app/widgets/tracking/rider_trip_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  var taps = 0;
  var closed = 0;
  late RiderTripSheetController ctrl;

  Widget host() => MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(390, 844), padding: EdgeInsets.only(top: 47, bottom: 34)),
          child: Scaffold(
            body: Stack(children: [
              Positioned.fill(
                child: RiderTripSheet(
                  controller: ctrl,
                  hint: null,
                  onClosed: () => closed++,
                  face: SizedBox(
                    height: 230,
                    child: Center(
                      child: GestureDetector(
                        key: const Key('btn'),
                        behavior: HitTestBehavior.opaque,
                        onTap: () => taps++,
                        child: const SizedBox(width: 80, height: 60, child: Text('BTN')),
                      ),
                    ),
                  ),
                  // Like the real body: a Column the sheet scrolls itself.
                  body: Column(
                    children: List.generate(
                        30, (i) => SizedBox(height: 48, child: Text('ROW $i'))),
                  ),
                ),
              ),
            ]),
          ),
        ),
      );

  Future<void> phone(WidgetTester t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    taps = 0;
    closed = 0;
    ctrl = RiderTripSheetController();
    await t.pumpWidget(host());
    await t.pumpAndSettle();
  }

  testWidgets('a short swipe up opens it, even when its speed reads 0', (t) async {
    await phone(t);
    // 44 px, every event at the same instant: no velocity estimate at all.
    final g = await t.startGesture(t.getCenter(find.text('BTN')) + const Offset(120, 0));
    for (var i = 0; i < 4; i++) {
      await g.moveBy(const Offset(0, -11));
    }
    await g.up();
    await t.pumpAndSettle();
    expect(ctrl.isOpen, isTrue);
  });

  testWidgets('a short swipe down closes it', (t) async {
    await phone(t);
    ctrl.open();
    await t.pumpAndSettle();
    final g = await t.startGesture(t.getCenter(find.text('ROW 0')));
    for (var i = 0; i < 4; i++) {
      await g.moveBy(const Offset(0, 11));
    }
    await g.up();
    await t.pumpAndSettle();
    expect(ctrl.isOpen, isFalse);
    expect(closed, 1);
  });

  testWidgets('the buttons answer after every way of opening and closing', (t) async {
    await phone(t);
    await t.tap(find.byKey(const Key('btn')));
    // drag open, drag closed
    await t.drag(find.text('BTN'), const Offset(0, -300));
    await t.pumpAndSettle();
    await t.drag(find.text('ROW 0'), const Offset(0, 400));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('btn')));
    // controller
    ctrl.open();
    await t.pumpAndSettle();
    ctrl.close();
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('btn')));
    // tap open, handle closed
    await t.tapAt(const Offset(30, 844 - 100));
    await t.pumpAndSettle();
    expect(ctrl.isOpen, isTrue);
    await t.tap(find.byKey(const ValueKey('rider-sheet-handle')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('btn')));
    expect(taps, 4);
  });

  test('the face stays live until the sheet is clearly opening', () {
    final src = File('lib/widgets/tracking/rider_trip_sheet.dart').readAsStringSync();
    expect(src, contains('dragStartBehavior: DragStartBehavior.down'));
    expect(src, contains('ignoring: t > _kFaceLive'));
    expect(src, isNot(contains('ignoring: t > 0.02')));
    expect(src, contains('_bodyPulling'));
  });
}
