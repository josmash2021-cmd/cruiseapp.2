// The driver's screen never turns off while he works (owner 2026-11-17: "en
// android la pantalla del teléfono se apaga después de unos segundos o unos
// minutos"). Nothing in the app held it before: the phone's own timeout won.
import 'dart:io';

import 'package:cruise_app/services/screen_awake.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

String _read(String p) => File(p).readAsStringSync();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('cruise/screen');
  final sent = <Object?>[];

  setUp(() {
    ScreenAwake.resetForTest();
    sent.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'keepOn');
      sent.add(call.arguments);
      return null;
    });
  });

  test('on with the first reason, off only when the last one lets go', () async {
    ScreenAwake.hold('online:1');
    ScreenAwake.hold('trip:2'); // the trip opens over the online map
    ScreenAwake.hold('trip:2'); // same reason twice: nothing new
    ScreenAwake.release('online:1'); // offline mid-trip: still navigating
    await Future<void>.delayed(Duration.zero);
    expect(sent, [true]);
    expect(ScreenAwake.isOn, isTrue);
    ScreenAwake.release('trip:2');
    await Future<void>.delayed(Duration.zero);
    expect(sent, [true, false]);
    expect(ScreenAwake.isOn, isFalse);
  });

  test('a build without the native channel never throws', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null); // MissingPluginException
    ScreenAwake.hold('online:1');
    ScreenAwake.release('online:1');
    await Future<void>.delayed(Duration.zero);
  });

  test('online, a trip and a zone navigation hold it; leaving releases', () {
    final ctrl = _read('lib/screens/driver/driver_online_controller.dart');
    final on = ctrl.indexOf('_driverOnline = true;');
    expect(ctrl.indexOf('ScreenAwake.hold(_awakeKey)', on), greaterThan(on));
    final off = ctrl.indexOf('_driverOnline = false;');
    expect(ctrl.indexOf('ScreenAwake.release(_awakeKey)', off), greaterThan(off));
    final screen = _read('lib/screens/driver/driver_online_screen.dart');
    final dispose = screen.indexOf('DriverOnlineScreen.mountedCount--;');
    expect(screen.substring(dispose, dispose + 200),
        contains('ScreenAwake.release(_awakeKey)'));
    for (final f in [
      'lib/screens/driver/driver_trip_accept_screen.dart',
      'lib/screens/driver/zone_nav_screen.dart',
    ]) {
      final src = _read(f);
      expect(src, contains('ScreenAwake.hold(_awakeKey)'), reason: f);
      expect(src, contains('ScreenAwake.release(_awakeKey)'), reason: f);
    }
  });

  test('both native sides answer keepOn', () {
    final android = _read(
        'android/app/src/main/kotlin/com/cruiseinride/app/MainActivity.kt');
    expect(android, contains('"cruise/screen"'));
    expect(android, contains('FLAG_KEEP_SCREEN_ON'));
    final ios = _read('ios/Runner/AppDelegate.swift');
    expect(ios, contains('"cruise/screen"'));
    expect(ios, contains('isIdleTimerDisabled = on'));
  });
}
