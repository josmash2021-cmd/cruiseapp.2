// Saving Apple Pay / Google Pay for a reservation (2026-12-10).
//
// Not one wallet save had ever succeeded at Stripe: 47 SetupIntents, 10
// cards, 0 wallets, and the wallet ones never reached Stripe (no error on
// the intent). The sheet was a single $0.00 FINAL item — a shape no Stripe
// example uses — and every failure returned silently, so nobody saw why.
// These pins fail if either comes back.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final src = File('lib/screens/ride_request_controller.dart').readAsStringSync();
  final start = src.indexOf('Future<bool> _saveCardViaWalletSheet(');
  final body = src.substring(start, src.indexOf('Future<bool> _confirmCardSheet(', start));

  test('the sheet shows the reservation price as pending, never \$0.00', () {
    expect(start, greaterThan(0));
    expect(body.contains("amount: '0.00'"), isFalse);
    expect(body.contains('isPending: true'), isTrue);
    expect(src.contains('_saveCardViaWalletSheet(_holdAmountCents(option))'), isTrue);
  });

  test('a wallet that is not set up says so before asking Stripe', () {
    final check = body.indexOf('isPlatformPaySupported');
    expect(check, greaterThan(0));
    expect(check, lessThan(body.indexOf('createSetupIntent')));
    expect(body.contains('applePayNotSetUp'), isTrue);
  });

  test('a failure is shown, a cancel is not', () {
    expect(body.contains('FailureCode.Canceled'), isTrue);
    expect(body.contains('applePayError('), isTrue);
    expect(body.contains('googlePayError('), isTrue);
  });
}
