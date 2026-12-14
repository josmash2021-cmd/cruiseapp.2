import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';

/// Downloads app patches WHILE the app is open (owner 2026-12-14: "cada
/// cambio o actualización no deben de cerrar y abrir la app").
///
/// No app can swap its own running code — Apple and Google forbid it and
/// Flutter loads its compiled code once, at launch. By default Shorebird
/// only looks for a patch at launch and installs it on the NEXT launch, so
/// a driver had to close and reopen the app twice. This asks for the patch
/// every time the app comes back to the screen and every 15 minutes, and
/// downloads it in the background: the next time the app starts — the
/// phone closes idle apps on its own — the new code is already there.
///
/// Silent: no banner, never restarts the app (a driver can be mid-trip).
/// Off in debug builds and wherever Shorebird is not in the build (web,
/// tests): [ShorebirdUpdater.isAvailable] is false there.
class PatchUpdater with WidgetsBindingObserver {
  PatchUpdater._();
  static final PatchUpdater instance = PatchUpdater._();

  static const Duration _every = Duration(minutes: 15);

  final ShorebirdUpdater _updater = ShorebirdUpdater();
  Timer? _timer;
  bool _started = false;
  bool _busy = false;

  /// A patch is downloaded and waits for the next launch.
  bool readyOnRestart = false;

  void start() {
    if (_started) return;
    _started = true;
    if (kDebugMode || !_updater.isAvailable) return;
    WidgetsBinding.instance.addObserver(this);
    unawaited(checkNow());
    _timer = Timer.periodic(_every, (_) => unawaited(checkNow()));
  }

  /// Stops looking (tests; the app itself never stops it).
  void stop() {
    _timer?.cancel();
    _timer = null;
    if (_started) WidgetsBinding.instance.removeObserver(this);
    _started = false;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(checkNow());
  }

  /// Looks for a newer patch and downloads it. Never throws.
  Future<void> checkNow() async {
    if (_busy || readyOnRestart) return;
    _busy = true;
    try {
      final status = await _updater.checkForUpdate();
      if (status == UpdateStatus.outdated) {
        await _updater.update();
        readyOnRestart = true;
        debugPrint('[PatchUpdater] patch downloaded — applies on next launch');
      } else if (status == UpdateStatus.restartRequired) {
        readyOnRestart = true;
      }
    } catch (e) {
      debugPrint('[PatchUpdater] check failed: $e');
    } finally {
      _busy = false;
    }
  }
}
