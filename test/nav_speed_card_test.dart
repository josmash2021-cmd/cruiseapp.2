import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/screens/driver/nav_speed_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

/// Owner 2026-12-11: option 1 ("una sola pieza") — the limit in white on
/// top of the speed, one card; "cuando no hay letrero cómo se ve, cómo
/// aparece animado smooth y cómo se esconde".
void main() {
  Widget host(int mph, int? limit) => MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: const [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('es'), Locale('en')],
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomLeft,
            child: NavSpeedCard(mph: mph, limit: limit),
          ),
        ),
      );

  double limitHeight(WidgetTester t) {
    final part = find.byKey(const ValueKey('speed-limit-part'));
    if (part.evaluate().isEmpty) return 0;
    // The visible height = the clip around it.
    final clip = find.ancestor(of: part, matching: find.byType(ClipRect)).first;
    return t.getSize(clip).height;
  }

  testWidgets('no limit = just the speed; a limit grows up out of it', (t) async {
    await t.pumpWidget(host(27, null));
    await t.pumpAndSettle();
    expect(limitHeight(t), 0);
    expect(find.text('27'), findsOneWidget);
    await t.pumpWidget(host(27, 35));
    await t.pump(const Duration(milliseconds: 60));
    final early = limitHeight(t);
    expect(early, greaterThan(0));
    await t.pump(NavSpeedCard.revealDuration);
    final full = limitHeight(t);
    expect(full, greaterThan(early), reason: 'it grows, not pops');
    expect(full, greaterThan(30));
    expect(find.text('35'), findsOneWidget);
    expect(find.text('LÍMITE'), findsOneWidget);
  });

  testWidgets('it folds away the same way, still showing its number', (t) async {
    await t.pumpWidget(host(27, 35));
    await t.pumpAndSettle();
    final full = limitHeight(t);
    await t.pumpWidget(host(27, null));
    await t.pump(const Duration(milliseconds: 120));
    final mid = limitHeight(t);
    expect(mid, inExclusiveRange(0, full));
    expect(find.text('35'), findsOneWidget,
        reason: 'the number stays while it folds — never blank first');
    await t.pumpAndSettle();
    expect(limitHeight(t), 0);
  });

  testWidgets('a new limit swaps the number in place', (t) async {
    await t.pumpWidget(host(27, 35));
    await t.pumpAndSettle();
    await t.pumpWidget(host(27, 30));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('30'), findsOneWidget);
    await t.pumpAndSettle();
    expect(find.text('35'), findsNothing);
    expect(find.text('30'), findsOneWidget);
  });

  testWidgets('more than 2 mph over turns the speed red', (t) async {
    Color colorOf(String text) =>
        t.widget<Text>(find.text(text)).style!.color!;
    await t.pumpWidget(host(37, 35));
    await t.pumpAndSettle();
    expect(colorOf('37'), isNot(kSpeedingRed));
    await t.pumpWidget(host(41, 35));
    expect(colorOf('41'), kSpeedingRed);
    await t.pumpWidget(host(41, null));
    expect(colorOf('41'), isNot(kSpeedingRed), reason: 'no limit, no red');
  });
}
