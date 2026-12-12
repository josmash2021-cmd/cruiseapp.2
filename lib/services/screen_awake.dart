import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Keeps the phone's screen on while the driver works (owner 2026-11-17:
/// "en android la pantalla del teléfono se apaga después de unos segundos o
/// unos minutos"). Nothing in the app held it, so the phone's own timeout
/// (30 s by default on Android, Auto-Lock on iPhone) turned the screen off in
/// the middle of a trip's navigation — Lyft and Google Maps never do that.
///
/// Reasons, not a bool: being online, a trip and a zone navigation overlap
/// (the trip screen opens over the online map), and the screen goes back to
/// the phone's own setting only when the LAST one lets go.
///
/// Native side: channel `cruise/screen`, method `keepOn(bool)` —
/// MainActivity sets/clears `FLAG_KEEP_SCREEN_ON`, AppDelegate flips
/// `isIdleTimerDisabled`. Both only act while the app is on screen, so a
/// driver who goes home with the app in the background is never kept awake.
/// A build without the channel (a Shorebird patch carries this Dart but not
/// the native half) answers MissingPluginException: nothing happens there.
class ScreenAwake {
  ScreenAwake._();

  static const MethodChannel _channel = MethodChannel('cruise/screen');
  static final Set<String> _holders = <String>{};

  /// What the native side was last told; null = nothing sent yet (or it has
  /// to be sent again after coming back to the app).
  static bool? _sent;
  static AppLifecycleListener? _lifecycle;
  static bool _warned = false;

  /// True while some screen asks to stay awake.
  static bool get isOn => _holders.isNotEmpty;

  static void hold(String reason) {
    if (_holders.add(reason)) _sync();
  }

  static void release(String reason) {
    if (_holders.remove(reason)) _sync();
  }

  static void _sync() {
    if (kIsWeb) return;
    // The activity can be rebuilt while the app is in the background: tell
    // the window again on the way back instead of trusting the old flag.
    _lifecycle ??= AppLifecycleListener(onResume: () {
      _sent = null;
      if (_holders.isNotEmpty) _sync();
    });
    final want = _holders.isNotEmpty;
    if (_sent == want) return;
    _sent = want;
    unawaited(_channel.invokeMethod<void>('keepOn', want).catchError(
      (Object e) {
        if (!_warned) {
          _warned = true;
          debugPrint('[ScreenAwake] native side unavailable: $e');
        }
      },
    ));
  }

  @visibleForTesting
  static void resetForTest() {
    _holders.clear();
    _sent = null;
    _lifecycle?.dispose();
    _lifecycle = null;
    _warned = false;
  }
}
