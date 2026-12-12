import 'dart:io';

import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/l10n/tier_strings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The line under the picked tier on the choose-a-ride sheet. The quote
/// model writes it in English only and the sheet printed it as is: a rider
/// with the app in Spanish read "Clean • Safe • Efficient" (real render,
/// 2026-12-11).
void main() {
  test('every tier has its line in both languages', () {
    final es = S(const Locale('es'));
    final en = S(const Locale('en'));
    expect(es.tierTagline('fusion'), 'Limpio • Seguro • Eficiente');
    expect(en.tierTagline('fusion'), 'Clean • Safe • Efficient');
    for (final id in ['suburban', 'suv_xl', 'electric_pro', 'camry', 'fusion']) {
      expect(es.tierTagline(id), isNot(en.tierTagline(id)), reason: id);
      expect(es.tierTagline(id), isNotEmpty);
    }
  });

  test('the sheet never prints the English model text', () {
    final src =
        File('lib/screens/ride_request_widgets.dart').readAsStringSync();
    expect(src.contains('S.of(context).tierTagline(opt.id)'), isTrue);
    expect(src.contains('return opt.description;'), isFalse);
    expect(RegExp(r'Text\(\s*opt\.description').hasMatch(src), isFalse);
  });
}
