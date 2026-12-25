// What cancelling costs is read from the server and shown before the rider
// confirms (owner 2026-12-25): the road the driver drove, 60 % on a VIP
// whose driver waits, and the amount shown is the amount charged.
import 'dart:async';
import 'dart:io';

import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/widgets/tracking/cancel_fee_line.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _host(Widget child, {Locale locale = const Locale('es')}) => MaterialApp(
      locale: locale,
      localizationsDelegates: const [
        S.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('es'), Locale('en')],
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  final es = S(const Locale('es'));
  final en = S(const Locale('en'));

  test('every rule has its own sentence', () {
    expect(
      cancelQuoteText(es, {'rule': 'distance', 'fee': 7.4, 'miles': 3.2}),
      'Cancelar ahora cuesta \$7.40: tu conductor ya manejó 3.2 mi hacia ti.',
    );
    expect(
      cancelQuoteText(en, {'rule': 'distance', 'fee': 7.4, 'miles': 3.2}),
      'Cancelling now costs \$7.40: your driver has already driven 3.2 mi toward you.',
    );
    expect(
      cancelQuoteText(es, {'rule': 'vip_at_pickup', 'fee': 72}),
      contains('60 % del viaje'),
    );
    expect(cancelQuoteText(es, {'rule': 'free', 'fee': 0}),
        'Cancelar ahora es gratis.');
    expect(
      cancelQuoteText(es, {'rule': 'free_window', 'fee': 0, 'free_seconds_left': 80}),
      contains('1 min 20 s'),
    );
    // Nobody measured the stretch: the amount alone, never "0.0 mi".
    expect(cancelQuoteText(es, {'rule': 'distance', 'fee': 5, 'miles': null}),
        'Cancelar ahora cuesta \$5.00.');
    expect(cancelQuoteText(es, {'rule': 'reservation', 'fee': 10}),
        'Cancelar ahora cuesta \$10.00.');
    expect(
      cancelQuoteText(es, {'rule': 'full_fare', 'fee': 25.5}, inTripText: 'aboard'),
      'aboard',
    );
  });

  testWidgets('shows the quote and hands back its token', (tester) async {
    String? token;
    final answer = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(_host(CancelFeeLine(
      tripId: 7,
      fallback: 'old five dollars',
      style: const TextStyle(),
      onToken: (t) => token = t,
      loader: (_) => answer.future,
    )));
    await tester.pump();
    expect(find.textContaining('Calculando'), findsOneWidget);
    answer.complete(
        {'rule': 'distance', 'fee': 9.1, 'miles': 4.0, 'token': 'signed'});
    await tester.pumpAndSettle();
    expect(find.textContaining('\$9.10'), findsOneWidget);
    expect(find.textContaining('4.0 mi'), findsOneWidget);
    expect(token, 'signed');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('with no quote the older sentence stays and no token goes out',
      (tester) async {
    String? token = 'stale';
    await tester.pumpWidget(_host(CancelFeeLine(
      tripId: 7,
      fallback: 'old five dollars',
      style: const TextStyle(),
      onToken: (t) => token = t,
      loader: (_) async => throw Exception('offline'),
    )));
    await tester.pumpAndSettle();
    expect(find.text('old five dollars'), findsOneWidget);
    expect(token, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the amount is read again while the dialog is open', (tester) async {
    var fee = 6.0;
    final tokens = <String?>[];
    await tester.pumpWidget(_host(CancelFeeLine(
      tripId: 7,
      fallback: 'old',
      style: const TextStyle(),
      refresh: const Duration(seconds: 20),
      onToken: tokens.add,
      loader: (_) async =>
          {'rule': 'distance', 'fee': fee, 'miles': 2.0, 'token': 't$fee'},
    )));
    await tester.pumpAndSettle();
    expect(find.textContaining('\$6.00'), findsOneWidget);
    fee = 8.5;
    await tester.pump(const Duration(seconds: 21));
    await tester.pumpAndSettle();
    expect(find.textContaining('\$8.50'), findsOneWidget);
    expect(tokens.last, 't8.5');
    await tester.pumpWidget(const SizedBox());
  });

  test('the rider dialog sends the token of the amount it showed', () {
    final card = File('lib/widgets/tracking/driver_info_card.dart').readAsStringSync();
    expect(card, contains('CancelFeeLine('));
    expect(card, contains('onToken: (t) => quoteToken = t'));
    expect(card, contains('_cancelTripInstantly(reason: reason, quoteToken: quoteToken)'));
    final api = File('lib/services/api_service.dart').readAsStringSync();
    expect(api, contains("'quote_token': quoteToken"));
    expect(api, contains('/cancel-quote'));
  });
}
