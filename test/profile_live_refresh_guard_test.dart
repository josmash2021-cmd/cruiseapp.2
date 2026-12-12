// Owner 2026-12-12: "si cambio una info del perfil desde el dispatcher no se
// cambia en la app live". The app kept the profile on the phone and only a
// cold start rewrote it; the resume call to /auth/me threw its answer away
// and the panel never said anything. Now the panel sends `profile_updated`
// (backend/tests/test_admin_profile_live.py) and the app re-reads on it and
// on every resume; the screens that stay open follow.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _read(String p) => File(p).readAsStringSync().replaceAll('\r\n', '\n');

void main() {
  final session = _read('lib/services/user_session.dart');
  final socket = _read('lib/services/socket_service.dart');
  final main = _read('lib/main.dart');

  test('the refresh reads fresh, never signs out, and says what changed', () {
    expect(session.contains('await ApiService.getMe(fresh: true);'), isTrue,
        reason: 'the 10 s cache would hand back the old profile');
    expect(session.contains('if (profile == null) return;'), isTrue,
        reason: 'no answer = keep the cache, never a sign-out (rule 21)');
    expect(session.contains('profileChanged.value++;'), isTrue);
    expect(session.contains("if (uid.isEmpty || (cachedUid.isNotEmpty && cachedUid != uid)) return;"),
        isTrue,
        reason: 'a profile of another account never lands in this cache');
  });

  test('the panel event and the resume both refresh', () {
    expect(socket.contains("_socket!.on('profile_updated'"), isTrue);
    expect(socket.contains('unawaited(UserSession.refreshProfile());'), isTrue);
    expect(main.contains('unawaited(UserSession.refreshProfile());'), isTrue);
    expect(main.contains('      ApiService.getMe();\n'), isFalse,
        reason: 'the bare resume ping threw the answer away');
  });

  test('screens that stay open follow the change', () {
    for (final p in [
      'lib/screens/home_screen.dart',
      'lib/screens/account_screen.dart',
      'lib/screens/driver/driver_menu_screen.dart',
    ]) {
      final src = _read(p);
      expect(src.contains('UserSession.profileChanged.addListener('), isTrue,
          reason: p);
      expect(src.contains('UserSession.profileChanged.removeListener('), isTrue,
          reason: p);
    }
  });
}
