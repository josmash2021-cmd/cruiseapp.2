import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Patches download while the app is open (owner 2026-12-14): on every
/// return to the screen and every 15 minutes, silently, never a restart.
void main() {
  test('started at launch, checks on resume and every 15 min, never restarts', () {
    final main = File('lib/main.dart').readAsStringSync().replaceAll('\r\n', '\n');
    expect(main, contains('runApp(const UberCloneApp());'));
    expect(main, contains('PatchUpdater.instance.start();'));
    final src = File('lib/services/patch_updater.dart').readAsStringSync();
    expect(src, contains('state == AppLifecycleState.resumed'));
    expect(src, contains('Duration(minutes: 15)'));
    expect(src, contains('UpdateStatus.outdated'));
    expect(src, contains('await _updater.update();'));
    expect(src, contains('kDebugMode || !_updater.isAvailable'));
    // Silent: nothing in it may restart or close the app mid-trip.
    expect(src, isNot(contains('SystemNavigator')));
    expect(src, isNot(contains('exit(')));
  });

  test('the package is pure Dart (a Shorebird patch can carry it)', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('shorebird_code_push:'));
  });
}
