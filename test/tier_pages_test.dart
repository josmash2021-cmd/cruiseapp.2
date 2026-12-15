// The choose-a-car redesign (owner 2026-12-13, drawings priceart / vipart6):
//  - the picked tier is the BIG card ("SELECCIONADO"; VIP keeps
//    "EXCLUSIVO"), the others are rows (VIP's row wears a small EXCLUSIVO);
//  - the FIRST tap on a tier row in a booking grows it into the tier's own
//    "Conoce …" page; later taps only pick; "Ver detalles" reopens it;
//  - VIP's page: EXCLUSIVO, Chevy Suburban / o Cadillac Escalade, and
//    10 min gratis of wait (the others 5);
//  - price option #2: the struck fare only for a REAL discount.
import 'dart:io';

import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/l10n/tier_page_strings.dart';
import 'package:cruise_app/models/ride_quote.dart';
import 'package:cruise_app/widgets/tier_showcase.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

String _read(String path) =>
    File(path).readAsStringSync().replaceAll('\r\n', '\n');

RideOption _option(String id, {int original = 4410, int? promo}) {
  final p = promo ?? original;
  return RideOption(
    id: id,
    name: id,
    description: '',
    priceEstimate: p / 100,
    etaMinutes: 5,
    icon: '',
    capacity: id == 'suburban' ? 7 : 6,
    originalTotalCents: original,
    promoTotalCents: p,
    discountAmountCents: original - p,
  );
}

Future<void> _pump(WidgetTester t, Widget child, {String lang = 'es'}) async {
  t.view.physicalSize = const Size(390 * 3, 844 * 3);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    locale: Locale(lang),
    localizationsDelegates: const [
      S.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: const [Locale('es'), Locale('en')],
    home: Scaffold(body: child),
  ));
  await t.pump(const Duration(milliseconds: 50));
}

Widget _page(S s, String id, {VoidCallback? onBack, VoidCallback? onSelect}) {
  final o = _option(id);
  return TierShowcaseMorph(
    t: 1,
    origin: const Rect.fromLTWH(14, 400, 362, kTierBigCardHeight),
    fromCard: true,
    originContent: const SizedBox(),
    car: const SizedBox(),
    vip: id == 'suburban',
    header: s.tierPageHeader(id == 'suburban' ? 'VIP' : 'Premium'),
    kicker: s.tierPageKicker(id),
    title: s.tierPageTitle(id),
    subtitle: s.tierPageSubtitle(id),
    specs: tierSpecs(s, id, o.capacity),
    price: TierPriceBlock(price: TierPrice.of(o), freeLabel: s.free),
    selectLabel: s.selectTierLabel('VIP'),
    interactive: true,
    onBack: onBack,
    onSelect: onSelect,
  );
}

void main() {
  final widgets = _read('lib/screens/ride_request_widgets.dart');

  group('the picked tier is the big card, the others rows', () {
    test('the sheet builds the big card for the pick and rows for the rest',
        () {
      expect(widgets,
          contains('if (selected) return _buildTierBigCard(c, opt, waitText: waitText);'));
      expect(widgets, contains('final card = TierBigCard('));
      expect(widgets, contains('return TierListRow('));
      // SELECCIONADO for every tier, EXCLUSIVO for VIP.
      expect(widgets,
          contains('kicker: vip ? s.tierExclusiveKicker : s.tierSelectedKicker,'));
      // The big card sits on top; the picked tier's own row folds away.
      expect(widgets, contains('child: _buildTierRow(c, option, true),'));
      expect(widgets, contains('(o.id == option.id || _sheetCollapsed),'));
      // VIP's row carries the small gold tag.
      expect(widgets,
          contains('TierExclusiveTag(S.of(context).tierExclusiveKicker)'));
    });

    test('the words', () {
      final es = S(const Locale('es'));
      final en = S(const Locale('en'));
      expect(es.tierSelectedKicker, 'SELECCIONADO');
      expect(es.tierExclusiveKicker, 'EXCLUSIVO');
      expect(en.tierSelectedKicker, 'SELECTED');
      expect(es.tierSeeDetails, 'Ver detalles');
      expect(es.tierPageHeader('VIP'), 'Conoce VIP');
    });
  });

  group('first tap opens the page, later taps only pick', () {
    test('the memory says yes once per tier', () {
      final m = TierPageMemory();
      expect(m.firstTap('suv_xl'), isTrue);
      expect(m.firstTap('suv_xl'), isFalse);
      expect(m.firstTap('suburban'), isTrue);
      m.markSeen('fusion');
      expect(m.firstTap('fusion'), isFalse,
          reason: '"Ver detalles" already showed it');
    });

    test('the row tap: page the first time, a plain pick after', () {
      final start = widgets.indexOf('void _onTierRowTap(');
      final body = widgets.substring(start, widgets.indexOf('\n  }\n', start));
      final open = body.indexOf('_tierPageMemory.firstTap(opt.id)');
      final page = body.indexOf('_openTierPage(opt, rect, fromCard: false);');
      final pick = body.indexOf('_ctrl.selectRideOption(opt);');
      expect(open, greaterThan(0));
      expect(page, greaterThan(open));
      expect(pick, greaterThan(page), reason: 'later taps only pick');
      // "Ver detalles" reopens it from the big card; back shrinks into it.
      expect(widgets, contains('onTap: () => _openTierPageFromCard(opt),'));
      expect(widgets, contains('await _tierPageCtrl.reverse().orCancel;'));
      final screen = _read('lib/screens/ride_request_screen.dart');
      expect(screen, contains('canPop: !blockBack && !tierPageOpen,'),
          reason: 'Android back closes the page first');
      expect(screen, contains('if (tierPageOpen) _buildTierPageOverlay(c),'));
    });

    testWidgets('the page answers back and Seleccionar', (t) async {
      var back = 0, select = 0;
      await _pump(
          t,
          Builder(
              builder: (ctx) => _page(S.of(ctx), 'suburban',
                  onBack: () => back++, onSelect: () => select++)));
      await t.tap(find.byKey(const ValueKey('tierPageBack')));
      await t.tap(find.byKey(const ValueKey('tierPageSelect')));
      expect(back, 1);
      expect(select, 1);
    });
  });

  group('the facts are the code\'s', () {
    testWidgets('VIP: EXCLUSIVO, Suburban / Escalade, 10 min gratis',
        (t) async {
      await _pump(t, Builder(builder: (ctx) => _page(S.of(ctx), 'suburban')));
      expect(find.text('EXCLUSIVO'), findsOneWidget);
      expect(find.text('Chevy\nSuburban'), findsOneWidget);
      expect(find.text('o Cadillac Escalade'), findsOneWidget);
      expect(find.text('7 puestos'), findsOneWidget);
      expect(find.text('10 min gratis'), findsOneWidget);
      expect(find.text('5 min gratis'), findsNothing);
      expect(find.text('Conoce VIP'), findsOneWidget);
    });

    testWidgets('Premium: Traverse or any 3-row SUV 2018+, 5 min gratis',
        (t) async {
      await _pump(t, Builder(builder: (ctx) => _page(S.of(ctx), 'suv_xl')));
      expect(find.text('PREMIUM'), findsOneWidget);
      expect(find.text('Chevy Traverse'), findsOneWidget);
      expect(find.text('o una SUV de 3 filas · 2018 o más nueva'),
          findsOneWidget);
      expect(find.text('6 puestos'), findsOneWidget);
      expect(find.text('Equipaje XL'), findsOneWidget);
      expect(find.text('5 min gratis'), findsOneWidget);
    });

    test('free wait: VIP 10, every other tier 5', () {
      expect(tierFreeWaitMinutes('suburban'), 10);
      for (final id in ['suv_xl', 'electric_pro', 'camry', 'fusion']) {
        expect(tierFreeWaitMinutes(id), 5, reason: id);
      }
    });

    test('the cars and years match backend/services/vehicle_tiers.py', () {
      final tiers = _read('backend/services/vehicle_tiers.py');
      expect(tiers, contains('VIP_MIN_YEAR = 2018'));
      expect(tiers, contains('PREMIUM_MIN_YEAR = 2018'));
      expect(tiers, contains('COMPACT_MIN_YEAR = 2018'));
      expect(tiers, contains('"suburban", "tahoe"'));
      expect(tiers, contains('"escalade", "escalade esv"'));
      expect(tiers, contains('"telluride", "palisade", "ascent", "pathfinder", "highlander",'));
      expect(tiers, contains('"grand highlander", "pilot", "traverse"'));
      final strings = _read('lib/l10n/tier_page_strings.dart');
      // Never "detalles dorados": no car has gold trim (owner 2026-12-13).
      expect(strings.toLowerCase(), isNot(contains('dorad')));
      expect(strings.toLowerCase(), isNot(contains('gold trim')));
    });
  });

  testWidgets('the big card and a row fit a 360-wide phone', (t) async {
    t.view.physicalSize = const Size(360 * 3, 800 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final o = RideOption(
      id: 'electric_pro',
      name: 'Electric Pro',
      description: '',
      priceEstimate: 115.40,
      etaMinutes: 5,
      icon: '',
      capacity: 5,
      originalTotalCents: 12540,
      promoTotalCents: 11540,
      discountAmountCents: 1000,
    );
    Widget name(double size) => Text('Electric Pro',
        maxLines: 1, style: TextStyle(fontSize: size));
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Column(children: [
            TierBigCard(
              vip: false,
              kicker: 'SELECCIONADO',
              title: name(TierBigCard.nameSize('Electric Pro')),
              subtitle: 'Eléctrico · silencioso',
              price: TierPriceBlock(price: TierPrice.of(o), freeLabel: 'Gratis'),
              priceLines: const [Text('Sin conductores cerca')],
              bottom: Row(children: [
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(mainAxisSize: MainAxisSize.min, children: const [
                        TierChip(icon: Icons.person_rounded, label: '5'),
                        SizedBox(width: 6),
                        TierChip(icon: Icons.schedule_rounded, label: '10-14 min'),
                      ]),
                    ),
                  ),
                ),
                TierSeeDetails(label: 'Ver detalles', onTap: () {}),
              ]),
              car: const SizedBox.expand(),
            ),
            TierListRow(
              car: const SizedBox.expand(),
              title: Row(children: [Flexible(child: name(15.5))]),
              line: 'Sin conductores cerca · Reserva',
              price: TierRowPrice(price: TierPrice.of(o), freeLabel: 'Gratis'),
            ),
          ]),
        ),
      ),
    ));
    await t.pump();
    expect(t.takeException(), isNull, reason: 'no overflow at 360 wide');
    expect(t.getSize(find.byType(TierBigCard)).height, kTierBigCardHeight);
  });

  group('the strike only for a real discount', () {
    testWidgets(r'$10 off: struck full fare, gold −$10, the new price',
        (t) async {
      final o = RideOption(
        id: 'suv_xl',
        name: 'SUV XL',
        description: '',
        priceEstimate: 88.20,
        etaMinutes: 5,
        icon: '',
        originalTotalCents: 9820,
        promoTotalCents: 8820,
        discountAmountCents: 1000,
      );
      await _pump(
          t, TierPriceBlock(price: TierPrice.of(o), freeLabel: 'Gratis'));
      expect(find.byKey(const ValueKey('tierPriceStruck')), findsOneWidget);
      expect(find.text('\$98.20'), findsOneWidget);
      expect(find.text('−\$10'), findsOneWidget);
      expect(find.text('\$88.20'), findsOneWidget);
    });

    testWidgets('no promo: one price, nothing struck, no pill', (t) async {
      await _pump(
          t,
          TierPriceBlock(
              price: TierPrice.of(_option('suv_xl', original: 9820)),
              freeLabel: 'Gratis'));
      expect(find.byKey(const ValueKey('tierPriceStruck')), findsNothing);
      expect(find.byKey(const ValueKey('tierPricePill')), findsNothing);
      expect(find.text('\$98.20'), findsOneWidget);
      await _pump(
          t,
          TierRowPrice(
              price: TierPrice.of(_option('suv_xl', original: 9820)),
              freeLabel: 'Gratis'));
      expect(find.byKey(const ValueKey('tierRowStruck')), findsNothing);
    });

    test('a gap without a promotion is no discount; unknown is a dash', () {
      // Full above charged but no promo on the quote: never struck.
      const anchor = RideOption(
        id: 'fusion',
        name: 'Comfort',
        description: '',
        priceEstimate: 20,
        etaMinutes: 5,
        icon: '',
        originalTotalCents: 3000,
        promoTotalCents: 2000,
      );
      expect(TierPrice.of(anchor).discounted, isFalse);
      const unknown = RideOption(
        id: 'fusion',
        name: 'Comfort',
        description: '',
        priceEstimate: 0,
        etaMinutes: 0,
        icon: '',
      );
      expect(TierPrice.of(unknown).known, isFalse);
      expect(TierPrice.of(unknown).discounted, isFalse);
    });

    testWidgets('the entrance draws the strike and counts down once',
        (t) async {
      final ctrl = AnimationController(
          vsync: const TestVSync(), duration: const Duration(seconds: 1));
      addTearDown(ctrl.dispose);
      final o = _option('suv_xl', original: 9820, promo: 8820);
      await _pump(
          t,
          TierPriceBlock(
              price: TierPrice.of(o), freeLabel: 'Gratis', intro: ctrl));
      // At 0: the full fare, the strike not drawn yet, no pill.
      expect(find.text('\$98.20'), findsNWidgets(2));
      ctrl.value = 1;
      await t.pump();
      expect(find.text('\$88.20'), findsOneWidget);
      expect(find.text('−\$10'), findsOneWidget);
    });
  });

  // Owner 2026-12-15, "el mapa pega del carro": VIP's top-view SUV hangs
  // below the specs; the map has to start past its rear, never over it.
  for (final w in const [360.0, 390.0, 430.0]) {
    testWidgets('VIP page: the map starts below the SUV at $w', (t) async {
      t.view.physicalSize = Size(w * 3, (w == 360 ? 800 : 844) * 3);
      t.view.devicePixelRatio = 3;
      addTearDown(t.view.reset);
      final s = S(const Locale('es'));
      final o = _option('suburban');
      const mapKey = Key('vip-map');
      await t.pumpWidget(MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: const [
          S.delegate,
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        supportedLocales: const [Locale('es'), Locale('en')],
        home: Scaffold(
          body: TierShowcaseMorph(
            t: 1,
            origin: const Rect.fromLTWH(14, 400, 362, kTierBigCardHeight),
            fromCard: true,
            originContent: const SizedBox(),
            car: const SizedBox(),
            vip: true,
            header: s.tierPageHeader('VIP'),
            kicker: s.tierPageKicker('suburban'),
            title: s.tierPageTitle('suburban'),
            subtitle: s.tierPageSubtitle('suburban'),
            specs: tierSpecs(s, 'suburban', o.capacity),
            price: TierPriceBlock(price: TierPrice.of(o), freeLabel: s.free),
            selectLabel: s.selectTierLabel('VIP'),
            mapCard: const SizedBox.expand(key: mapKey),
            interactive: true,
          ),
        ),
      ));
      await t.pump(const Duration(milliseconds: 50));
      final car = t.getRect(find.byType(TierTopViewCar));
      final map = t.getRect(find.byKey(mapKey));
      expect(map.height, greaterThan(90));
      expect(map.top - car.bottom, greaterThanOrEqualTo(28),
          reason: 'car bottom ${car.bottom}, map top ${map.top}');
    });
  }
}
