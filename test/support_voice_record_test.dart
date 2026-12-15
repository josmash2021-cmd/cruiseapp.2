// Recording voice notes in the support chat (owner 2026-12-14, drawing
// https://claude.ai/artifact/WScY7v9wH9VSBf8uEviVkE "rider_voice",
// CLAUDE.md #132e): hold the mic → red dot, timer, waveform and "‹ Desliza
// para cancelar"; let go → "Pasar a texto" or "Enviar audio". Recording
// needs the `record` plugin, which only a store build (≥ 762) carries — a
// Shorebird patch on an older binary keeps the "next version" sheet.
//
// The recorder, the mic permission, the upload and the clock are fakes
// (SupportVoiceDeps): these tests never touch the plugin or the network.
import 'dart:async';

import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/screens/help_screen.dart';
import 'package:cruise_app/services/api_service.dart';
import 'package:cruise_app/services/support_chat_model.dart';
import 'package:cruise_app/services/support_voice_recorder.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _transcript =
    'Hola, el conductor me dejó en la otra entrada del edificio.';
const _soon = 'Las notas de voz llegan con la próxima versión de la app';
const _hold = 'Mantén presionado el micrófono para grabar.';
const _sendError = 'No se pudo enviar la nota de voz. Intenta de nuevo.';
const _maxReached = 'Las notas de voz duran hasta 2 minutos.';

class _Rig {
  int build = kFirstVoiceRecordBuild;
  SupportMicAccess access = SupportMicAccess.granted;
  Object? startError;
  Object? uploadError;
  String transcript = _transcript;

  int recorders = 0;
  int starts = 0;
  int stops = 0;
  int cancels = 0;
  final uploads = <({int chatId, String path, double seconds})>[];
  final transcribes = <({int chatId, String path, double seconds})>[];
  final deleted = <String>[];
  final levels = StreamController<double>.broadcast();

  SupportVoiceDeps deps(WidgetTester t) => SupportVoiceDeps(
        buildNumber: () async => build,
        recorder: () {
          recorders++;
          return _FakeRecorder(this);
        },
        micAccess: () async => access,
        tempPath: () async => '/tmp/support_voice_$recorders.m4a',
        upload: (chatId, path, seconds) async {
          uploads.add((chatId: chatId, path: path, seconds: seconds));
          final err = uploadError;
          if (err != null) throw err;
          const url = 'https://cdn.example.com/support/9/note.m4a?sig=1';
          return {
            'id': 50,
            'sender_role': 'rider',
            'sender_name': 'María',
            'message': '||ATT||$url',
            'created_at': DateTime.now().toUtc().toIso8601String(),
            'is_read': false,
            'kind': 'voice',
            'voice': {'url': url, 'duration': seconds, 'transcript': transcript},
            'attachment': {
              'kind': 'voice',
              'url': url,
              'duration': seconds,
              'transcript': transcript,
            },
          };
        },
        transcribe: (chatId, path, seconds) async {
          transcribes.add((chatId: chatId, path: path, seconds: seconds));
          return transcript;
        },
        now: () => t.binding.clock.now(),
        deleteFile: (p) async => deleted.add(p),
      );
}

class _FakeRecorder implements SupportVoiceRecorder {
  _FakeRecorder(this.rig);

  final _Rig rig;
  String? _path;

  @override
  Future<void> start(String path) async {
    rig.starts++;
    final err = rig.startError;
    if (err != null) throw err;
    _path = path;
  }

  @override
  Stream<double> levels() => rig.levels.stream;

  @override
  Future<String?> stop() async {
    rig.stops++;
    return _path;
  }

  @override
  Future<void> cancel() async {
    rig.cancels++;
  }

  @override
  Future<void> dispose() async {}
}

Map<String, dynamic> _row(int id, String role, String text) => {
      'id': id,
      'sender_role': role,
      'sender_name': role == 'bot' ? 'Sofía' : '',
      'message': text,
      'created_at': DateTime.now()
          .subtract(const Duration(minutes: 5))
          .toUtc()
          .toIso8601String(),
      'is_read': true,
    };

Widget _app(Widget home) => MaterialApp(
      locale: const Locale('es'),
      localizationsDelegates: const [
        S.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('es'), Locale('en')],
      home: home,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // No session: typing beats and the poll find no token and stay quiet.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => null,
    );
  });

  Future<_Rig> pumpChat(WidgetTester t, {_Rig? rig}) async {
    final r = rig ?? _Rig();
    t.view.physicalSize = const Size(390 * 2, 900 * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(CruiseSupportChatScreen(
      preview: SupportChatPreview(chatId: 9, agentName: 'Sofía', messages: [
        _row(1, 'bot', 'Hola María, soy Sofía. ¿En qué te ayudo?'),
      ]),
      voiceDeps: r.deps(t),
    )));
    await t.pumpAndSettle();
    return r;
  }

  Finder mic() => find.byKey(const ValueKey('support-mic'));
  Finder bar() => find.byKey(const ValueKey('support-voice-bar'));
  Finder timer() => find.byKey(const ValueKey('support-voice-timer'));
  Finder toText() => find.byKey(const ValueKey('support-voice-to-text'));
  Finder sendAudio() => find.byKey(const ValueKey('support-voice-send'));

  /// Press the mic and hold it [hold] (the dot breathes: no pumpAndSettle
  /// while recording).
  Future<TestGesture> holdMic(WidgetTester t, Duration hold) async {
    final g = await t.startGesture(t.getCenter(mic()));
    await t.pump(const Duration(milliseconds: 50));
    if (hold > Duration.zero) await t.pump(hold);
    return g;
  }

  /// Leaves the screen: the controller, its timers and the typing
  /// heartbeat die with it.
  Future<void> leave(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 1));
  }

  group('build gate', () {
    testWidgets('below 762 the mic keeps the "next version" sheet',
        (t) async {
      final rig = await pumpChat(t, rig: _Rig()..build = 761);
      // Holding does nothing…
      final g = await holdMic(t, const Duration(seconds: 2));
      expect(bar(), findsNothing);
      await g.up();
      await t.pumpAndSettle();
      // …and the tap (what the hold ended as) shows the sheet.
      expect(find.text(_soon), findsOneWidget);
      expect(rig.recorders, 0, reason: 'no plugin call below the gate');
      await leave(t);
    });

    testWidgets('a missing plugin falls back to the sheet, once', (t) async {
      final rig = await pumpChat(t,
          rig: _Rig()..startError = MissingPluginException('record'));
      final g = await holdMic(t, const Duration(milliseconds: 300));
      await g.up();
      await t.pumpAndSettle();
      expect(find.text(_soon), findsOneWidget,
          reason: 'one sheet — the tap after the press does not add one');
      expect(bar(), findsNothing);
      // The next press does not even try the plugin.
      Navigator.of(t.element(find.text(_soon))).pop();
      await t.pumpAndSettle();
      await t.tap(mic());
      await t.pumpAndSettle();
      expect(find.text(_soon), findsOneWidget);
      expect(rig.starts, 1);
      await leave(t);
    });

    test('kFirstVoiceRecordBuild is the 1.1.9 store build', () {
      expect(kFirstVoiceRecordBuild, 762);
      expect(kSupportVoiceMax, const Duration(seconds: 120),
          reason: 'the server takes at most 120 s');
    });
  });

  group('recording', () {
    testWidgets('hold → red dot, timer and "Desliza para cancelar"; slide '
        'left → thrown away, nothing sent', (t) async {
      final rig = await pumpChat(t);
      final g = await holdMic(t, const Duration(seconds: 3));
      rig.levels
        ..add(0.4)
        ..add(0.9);
      await t.pump(const Duration(milliseconds: 200));

      expect(bar(), findsOneWidget);
      expect(find.byKey(const ValueKey('support-voice-dot')), findsOneWidget);
      expect(find.text('Desliza para cancelar'), findsOneWidget);
      expect(t.widget<Text>(timer()).data, '0:03');
      expect(rig.starts, 1);

      await g.moveBy(const Offset(-150, 0));
      await t.pump(const Duration(milliseconds: 100));
      expect(bar(), findsNothing, reason: 'the slide cancelled it');
      expect(rig.cancels, 1);
      expect(rig.deleted, ['/tmp/support_voice_1.m4a'],
          reason: 'the temp file goes with it');

      await g.up();
      await t.pump(const Duration(milliseconds: 300));
      expect(sendAudio(), findsNothing);
      expect(rig.uploads, isEmpty);
      expect(mic(), findsOneWidget);
      await leave(t);
    });

    testWidgets('let go → "Enviar audio" sends it and it shows as a voice '
        'bubble with its transcript', (t) async {
      final rig = await pumpChat(t);
      final g = await holdMic(t, const Duration(seconds: 7));
      await g.up();
      await t.pump(const Duration(milliseconds: 300));

      expect(toText(), findsOneWidget);
      expect(sendAudio(), findsOneWidget);
      expect(find.text('Pasar a texto'), findsOneWidget);
      expect(find.text('Enviar audio'), findsOneWidget);
      expect(t.widget<Text>(timer()).data, '0:07');
      expect(rig.stops, 1);
      expect(rig.uploads, isEmpty, reason: 'nothing goes up before a tap');

      await t.tap(sendAudio());
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));

      expect(rig.uploads, hasLength(1));
      expect(rig.uploads.single.chatId, 9);
      expect(rig.uploads.single.seconds, closeTo(7, 0.2));
      expect(rig.deleted, contains('/tmp/support_voice_1.m4a'),
          reason: 'the temp file is deleted after the upload');
      expect(find.byKey(const ValueKey('support-voice-play')), findsOneWidget);
      expect(find.text(_transcript), findsOneWidget);
      expect(sendAudio(), findsNothing);
      expect(mic(), findsOneWidget, reason: 'back to the plain mic');
      await leave(t);
    });

    testWidgets('"Pasar a texto" puts the words in the field — nothing is '
        'sent', (t) async {
      final rig = await pumpChat(t);
      final g = await holdMic(t, const Duration(seconds: 4));
      await g.up();
      await t.pump(const Duration(milliseconds: 300));

      await t.tap(toText());
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));

      expect(rig.transcribes, hasLength(1));
      expect(rig.uploads, isEmpty);
      final field =
          t.widget<TextField>(find.byKey(const ValueKey('support-input')));
      expect(field.controller!.text, _transcript);
      expect(find.byKey(const ValueKey('support-send')), findsOneWidget,
          reason: 'text in the field → the send button, ready to edit');
      expect(find.byKey(const ValueKey('support-voice-play')), findsNothing);
      expect(rig.deleted, contains('/tmp/support_voice_1.m4a'));
      await leave(t);
    });

    testWidgets('stops by itself at 120 s', (t) async {
      final rig = await pumpChat(t);
      final g = await holdMic(t, const Duration(seconds: 121));
      await t.pump(const Duration(milliseconds: 300));

      expect(rig.stops, 1, reason: 'stopped at the limit, finger still down');
      expect(t.widget<Text>(timer()).data, '2:00');
      expect(sendAudio(), findsOneWidget);
      expect(find.text(_maxReached), findsOneWidget);

      // Lifting the finger afterwards changes nothing.
      await g.up();
      await t.pump(const Duration(milliseconds: 300));
      expect(rig.stops, 1);
      expect(sendAudio(), findsOneWidget);

      await t.tap(sendAudio());
      await t.pump(const Duration(milliseconds: 300));
      expect(rig.uploads.single.seconds, closeTo(120, 0.01));
      await leave(t);
    });

    testWidgets('an upload that fails says so and keeps the note to try '
        'again', (t) async {
      final rig = await pumpChat(t,
          rig: _Rig()..uploadError = ApiException(503, 'storage down'));
      final g = await holdMic(t, const Duration(seconds: 3));
      await g.up();
      await t.pump(const Duration(milliseconds: 300));

      await t.tap(sendAudio());
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));

      expect(find.text(_sendError), findsOneWidget);
      expect(find.text('Reintentar'), findsOneWidget);
      expect(sendAudio(), findsOneWidget, reason: 'the note is still there');
      expect(rig.deleted, isEmpty, reason: 'kept for the retry');
      expect(find.byKey(const ValueKey('support-voice-play')), findsNothing);

      // The retry goes through once storage is back.
      rig.uploadError = null;
      await t.tap(find.text('Reintentar'));
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      expect(rig.uploads, hasLength(2));
      expect(find.byKey(const ValueKey('support-voice-play')), findsOneWidget);
      await leave(t);
    });

    testWidgets('a quick tap is not a note: "hold it"', (t) async {
      final rig = await pumpChat(t);
      await t.tap(mic());
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text(_hold), findsOneWidget);
      expect(find.text(_soon), findsNothing);
      expect(sendAudio(), findsNothing);
      expect(bar(), findsNothing);
      // Whether the finger lifted before or after the mic got going, a mic
      // that started was stopped and thrown away.
      expect(rig.cancels, rig.starts);
      expect(rig.uploads, isEmpty);
      await leave(t);
    });

    testWidgets('a refused mic explains and offers "Abrir ajustes"',
        (t) async {
      final rig =
          await pumpChat(t, rig: _Rig()..access = SupportMicAccess.blocked);
      await t.tap(mic());
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('support-voice-permission')),
          findsOneWidget);
      expect(find.text('Abrir ajustes'), findsOneWidget);
      expect(find.text('Permite el micrófono'), findsOneWidget);
      expect(rig.recorders, 0);
      await leave(t);
    });
  });

  group('controller', () {
    testWidgets('letting go while the recorder starts is a tap, not a note',
        (t) async {
      final rig = _Rig();
      final gate = Completer<SupportMicAccess>();
      final base = rig.deps(t);
      final c = SupportVoiceController(SupportVoiceDeps(
        buildNumber: base.buildNumber,
        recorder: base.recorder,
        micAccess: () => gate.future,
        tempPath: base.tempPath,
        upload: base.upload,
        transcribe: base.transcribe,
        now: base.now,
        deleteFile: base.deleteFile,
      ));
      final started = c.start();
      await t.pump();
      expect(c.phase, SupportVoicePhase.starting);
      expect(await c.release(), SupportVoiceStop.pending);
      gate.complete(SupportMicAccess.granted);
      expect(await started, SupportVoiceStart.tooShort);
      expect(c.phase, SupportVoicePhase.idle);
      expect(rig.recorders, 0, reason: 'never started the mic');
      c.dispose();
    });
  });
}
