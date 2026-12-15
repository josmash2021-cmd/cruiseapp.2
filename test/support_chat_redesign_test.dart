// The support chat redesign (owner 2026-12-14, drawing
// https://claude.ai/artifact/WScY7v9wH9VSBf8uEviVkE): grouped bubbles, a
// closed chat that only the panel reopens, the input that grows to 6 lines,
// voice notes with their transcript, "Tus conversaciones", and the push
// that opens THAT conversation.
import 'package:cruise_app/l10n/app_localizations.dart';
import 'package:cruise_app/screens/help_screen.dart';
import 'package:cruise_app/screens/support_conversations_screen.dart';
import 'package:cruise_app/services/support_chat_model.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _at(int h, int m, [int s = 0, int daysAgo = 0]) {
  final n = DateTime.now().subtract(Duration(days: daysAgo));
  return DateTime(n.year, n.month, n.day, h, m, s).toUtc().toIso8601String();
}

Map<String, dynamic> _row(int id, String role, String text, String at,
        {String name = '', bool read = true, Map<String, dynamic>? extra}) =>
    {
      'id': id,
      'sender_role': role,
      'sender_name': name,
      'message': text,
      'created_at': at,
      'is_read': read,
      ...?extra,
    };

Widget _app(Widget home, {Locale locale = const Locale('es')}) => MaterialApp(
      locale: locale,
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
    // No session in tests: the typing heartbeat finds no token and stays
    // quiet instead of reaching the network.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
      (call) async => null,
    );
  });

  Future<void> pumpChat(WidgetTester t, SupportChatPreview p,
      {double height = 1400}) async {
    t.view.physicalSize = Size(390 * 2, height * 2);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(CruiseSupportChatScreen(preview: p)));
    await t.pumpAndSettle();
  }

  final riderChat = [
    _row(1, 'bot', 'Hola María, soy Sofía. ¿En qué te ayudo?', _at(15, 20),
        name: 'Sofía'),
    _row(2, 'rider', 'Hola', _at(15, 22, 0)),
    _row(3, 'rider', 'mi conductor no llegó al punto', _at(15, 22, 5)),
    _row(4, 'rider', 'y me cobraron \$5 de cancelación', _at(15, 22, 10)),
    _row(5, 'bot', 'Siento mucho lo que pasó, María.', _at(15, 23, 0),
        name: 'Sofía'),
    _row(6, 'bot', 'Por eso ya pedí que te devuelvan los \$5.', _at(15, 23, 1),
        name: 'Sofía'),
    _row(7, 'bot', '¿Quieres que te busque otro conductor ahora?',
        _at(15, 23, 2),
        name: 'Sofía',
        extra: {
          'quick_replies': ['Sí, otro conductor', 'No, gracias'],
        }),
  ];

  group('conversation', () {
    testWidgets('consecutive messages stick together: name above the first, '
        'avatar and time on the last', (t) async {
      await pumpChat(
        t,
        SupportChatPreview(
          chatId: 9,
          messages: riderChat,
          agentName: 'Sofía',
          summary: SupportChatSummary.fromJson(const {'id': 9, 'status': 'open'}),
        ),
      );

      // 3 groups: Sofía (1) · the rider (3) · Sofía (3).
      expect(find.byKey(const ValueKey('support-meta')), findsNWidgets(3),
          reason: 'the time sits under the LAST message of each group only');
      expect(find.byKey(const ValueKey('support-avatar')), findsNWidgets(2),
          reason: 'one avatar per support group, on its last bubble');
      expect(find.text('Sofía · Soporte Cruise'), findsOneWidget,
          reason: 'the name goes above when someone new starts talking — '
              'Sofía\'s second group has none (drawing)');
      expect(find.text('Hoy'), findsOneWidget, reason: 'one day chip');
      expect(find.text('Soporte Cruise · En línea'), findsOneWidget);
      expect(find.byKey(const ValueKey('support-online-dot')), findsOneWidget);
      // Server-sent answer buttons under the robot's last message.
      expect(find.text('Sí, otro conductor'), findsOneWidget);
      expect(find.text('No, gracias'), findsOneWidget);
      // Read own message → gold double check ("visto").
      expect(find.byKey(const ValueKey('support-seen')), findsOneWidget);
    });

    testWidgets('no answer buttons unless the server sent them', (t) async {
      await pumpChat(
        t,
        SupportChatPreview(
          chatId: 9,
          messages: riderChat.sublist(0, 6),
          agentName: 'Sofía',
        ),
      );
      expect(find.byKey(const ValueKey('support-quick-replies')), findsNothing);
    });

    testWidgets('while the person types: "Leyendo…" and the robot waits',
        (t) async {
      await pumpChat(
        t,
        SupportChatPreview(
          chatId: 9,
          messages: riderChat.sublist(0, 3),
          agentName: 'Sofía',
          userTyping: true,
        ),
      );
      expect(find.text('Leyendo…'), findsOneWidget);
      expect(find.text('Sofía espera a que termines de escribir'),
          findsOneWidget);
    });

    testWidgets('driver: the trip card says who to pick up', (t) async {
      await pumpChat(
        t,
        SupportChatPreview(
          chatId: 4,
          role: 'driver',
          agentName: 'Diego',
          messages: [
            _row(1, 'driver', 'el pasajero no sale', _at(15, 20)),
          ],
          trip: const {
            'id': 880,
            'status': 'arrived',
            'pickup_address': '617 SE 17th St, Fort Lauderdale, FL',
            'dropoff_address': 'FLL Terminal 1',
            'rider_name': 'María González',
          },
        ),
      );
      expect(find.text('Viaje en curso · Recoger a María G.'), findsOneWidget);
      expect(find.text('Soporte para conductores · En línea'), findsOneWidget);
    });
  });

  group('closed chat', () {
    testWidgets('read-only: no reopen button, only "Nueva conversación"',
        (t) async {
      await pumpChat(
        t,
        SupportChatPreview(
          chatId: 5,
          agentName: 'Sofía',
          summary: SupportChatSummary.fromJson({
            'id': 5,
            'status': 'closed',
            'title': 'Objeto olvidado',
            'closed_at': _at(10, 13, 0, 6),
          }),
          messages: [
            _row(1, 'rider', 'dejé mi sombrilla en el carro', _at(18, 2, 0, 6)),
            _row(2, 'bot', 'Ya le avisé a tu conductor.', _at(18, 3, 0, 6),
                name: 'Sofía'),
          ],
        ),
      );
      expect(find.text('Objeto olvidado'), findsOneWidget);
      expect(find.text('Nueva conversación'), findsOneWidget);
      expect(find.byKey(const ValueKey('support-input')), findsNothing,
          reason: 'a closed chat has no text field');
      expect(find.byKey(const ValueKey('support-closed-divider')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('support-online-dot')), findsNothing);
      expect(find.textContaining('Reabrir'), findsNothing);
      expect(find.textContaining('reabrir'), findsNothing);
      expect(find.textContaining('Si soporte la reabre'), findsOneWidget);
    });

    testWidgets('a reopen mark from the server is a gold divider', (t) async {
      await pumpChat(
        t,
        SupportChatPreview(
          chatId: 5,
          agentName: 'Laura',
          messages: [
            _row(1, 'rider', 'me cobraron', _at(15, 22, 0, 1)),
            _row(2, 'system', 'Soporte reabrió tu conversación', _at(10, 14)),
            _row(3, 'dispatch', 'Hola María, ya salió tu reembolso.',
                _at(10, 15),
                name: 'Laura'),
          ],
        ),
      );
      expect(find.textContaining('Soporte reabrió tu conversación · hoy'),
          findsOneWidget);
      expect(find.text('Laura · Soporte Cruise'), findsOneWidget);
    });
  });

  group('input bar', () {
    testWidgets('grows up to 6 lines, then scrolls inside', (t) async {
      await pumpChat(
        t,
        SupportChatPreview(chatId: 9, messages: riderChat.sublist(0, 2)),
        height: 900,
      );
      final field = find.byKey(const ValueKey('support-input'));
      expect(find.byKey(const ValueKey('support-mic')), findsOneWidget,
          reason: 'empty field → the mic');
      final h1 = t.getSize(field).height;

      await t.enterText(field, List.filled(6, 'línea').join('\n'));
      await t.pump();
      final h6 = t.getSize(field).height;
      expect(find.byKey(const ValueKey('support-send')), findsOneWidget,
          reason: 'text → the gold send button');

      await t.enterText(field, List.filled(12, 'línea').join('\n'));
      await t.pump();
      final h12 = t.getSize(field).height;

      expect(h6, greaterThan(h1 * 3), reason: 'it grows with the text');
      expect(h12, h6, reason: 'stops at 6 lines and scrolls inside');

      // Leaving the screen: the heartbeat timers die with it.
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('the mic says voice notes come with the next version',
        (t) async {
      await pumpChat(
        t,
        SupportChatPreview(chatId: 9, messages: riderChat.sublist(0, 2)),
        height: 900,
      );
      await t.tap(find.byKey(const ValueKey('support-mic')));
      await t.pumpAndSettle();
      expect(
          find.text('Las notas de voz llegan con la próxima versión de la app'),
          findsOneWidget);
    });
  });

  group('voice notes', () {
    testWidgets('a voice bubble shows its length and its transcript',
        (t) async {
      const transcript =
          'Hola, el conductor me dejó en la otra entrada del edificio.';
      await pumpChat(
        t,
        SupportChatPreview(chatId: 9, messages: [
          _row(1, 'rider', '||ATT||voice/abc.m4a', _at(15, 41), extra: {
            'attachment': {
              'kind': 'voice',
              'url': 'https://cdn.example.com/voice/abc.m4a?sig=1',
              'duration_s': 12,
              'transcript': transcript,
            },
          }),
        ]),
      );
      expect(find.text(transcript), findsOneWidget);
      expect(find.text('0:12'), findsOneWidget);
      expect(find.textContaining('nota de voz'), findsOneWidget);
      expect(find.byKey(const ValueKey('support-voice-play')), findsOneWidget);
    });

    test('voice payloads are read defensively', () {
      final full = parseSupportVoice({
        'message': '||ATT||x',
        'payload': {
          'kind': 'voice',
          'url': 'https://a/b.m4a',
          'duration_s': '7.5',
          'transcript': 'hola',
        },
      })!;
      expect(full.url, 'https://a/b.m4a');
      expect(full.durationS, 7.5);
      expect(full.transcript, 'hola');

      final inMarker = parseSupportVoice({
        'message': '||ATT||{"kind":"voice","url":"https://a/c.ogg"}',
      })!;
      expect(inMarker.url, 'https://a/c.ogg');
      expect(inMarker.transcript, isNull);

      final bareAudio =
          parseSupportVoice({'message': '||ATT||https://a/d.m4a?sig=2'})!;
      expect(bareAudio.url, 'https://a/d.m4a?sig=2');

      expect(parseSupportVoice({'message': '||ATT||https://a/photo.jpg'}),
          isNull);
      expect(parseSupportVoice({'message': 'hola'}), isNull);
    });
  });

  group('push routing', () {
    test('a support push opens THAT chat', () {
      expect(supportPushRoute({'type': 'support_reopened', 'chat_id': '42'}),
          (chatId: 42));
      expect(supportPushRoute({'type': 'support_message', 'chat_id': 7}),
          (chatId: 7));
      expect(supportPushRoute({'type': 'support_followup', 'chat_id': '13'}),
          (chatId: 13));
    });

    test('no chat id = the default chat; not a support push = null', () {
      expect(supportPushRoute({'type': 'support_message'}), (chatId: null));
      expect(supportPushRoute({'type': 'support_message', 'chat_id': 'x'}),
          (chatId: null));
      expect(supportPushRoute({'type': 'chat_message', 'chat_id': '3'}),
          isNull);
      expect(supportPushRoute({'chat_id': '3'}), isNull);
    });
  });

  group('pure rules', () {
    test('grouping breaks on side, sender, day, gap and system rows', () {
      final base = DateTime(2026, 12, 14, 15, 0);
      SupportGroupInput me(int min) => SupportGroupInput(
          side: 'me', sender: '', time: base.add(Duration(minutes: min)));
      SupportGroupInput sup(int min, String who) => SupportGroupInput(
          side: 'support', sender: who, time: base.add(Duration(minutes: min)));
      final pos = supportGroupPositions([
        sup(0, 'Sofía'),
        me(1),
        me(1),
        me(30), // > 10 min later: a new group
        sup(31, 'Sofía'),
        sup(31, 'Laura'), // another person: a new group
        SupportGroupInput(
            side: 'support', sender: '', time: base.add(const Duration(minutes: 32)),
            standalone: true),
        sup(33, 'Laura'),
      ]);
      expect([for (final p in pos) p.first],
          [true, true, false, true, true, true, true, true]);
      expect([for (final p in pos) p.last],
          [true, false, true, true, true, true, true, true]);
      expect(pos.first.dayBreak, isTrue);
      expect(pos[1].dayBreak, isFalse);
    });

    test('system rows: close and reopen marks', () {
      expect(
          supportSystemEvent(role: 'system', text: 'Chat cerrado por soporte'),
          SupportSystemEvent.closed);
      expect(
          supportSystemEvent(
              role: 'system', text: 'Soporte reabrió tu conversación'),
          SupportSystemEvent.reopened);
      expect(
          supportSystemEvent(
              role: 'system', text: 'Un supervisor se ha conectado al chat'),
          SupportSystemEvent.none);
      expect(supportSystemEvent(role: 'bot', text: 'cerraré este chat'),
          SupportSystemEvent.none);
      expect(supportSystemEvent(role: 'system', text: '', event: 'reopened'),
          SupportSystemEvent.reopened);
    });

    test('quick replies: only what the server sends', () {
      expect(parseSupportQuickReplies({'message': 'hola'}), isEmpty);
      final r = parseSupportQuickReplies({
        'options': [
          'Sí',
          {'label': 'Lo cancelo', 'value': 'Quiero cancelar'},
          {'nope': 1},
        ],
      });
      expect([for (final q in r) q.label], ['Sí', 'Lo cancelo']);
      expect(r[1].send, 'Quiero cancelar');
    });
  });

  group('Tus conversaciones', () {
    testWidgets('a new-conversation card and every chat, open and closed',
        (t) async {
      t.view.physicalSize = const Size(390 * 2, 844 * 2);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(_app(SupportConversationsScreen(
        load: () async => [
          {
            'id': 31,
            'status': 'open',
            'title': 'Cobro de cancelación',
            'last_message': 'el reembolso de \$5 ya salió',
            'last_sender': 'support',
            'last_sender_name': 'Laura',
            'agent_name': 'Laura',
            'updated_at': _at(10, 14),
          },
          {
            'id': 30,
            'status': 'closed',
            'title': 'Objeto olvidado',
            'last_message': 'gracias, ya lo recogí',
            'last_sender': 'you',
            'agent_name': 'Sofía',
            'closed_at': _at(10, 13, 0, 6),
          },
        ],
      )));
      await t.pumpAndSettle();
      expect(find.text('Nueva conversación'), findsOneWidget);
      expect(find.text('TUS CONVERSACIONES'), findsOneWidget);
      expect(find.text('Cobro de cancelación'), findsOneWidget);
      expect(find.text('Laura: el reembolso de \$5 ya salió'), findsOneWidget);
      expect(find.text('Tú: gracias, ya lo recogí'), findsOneWidget);
      expect(find.text('Abierta'), findsOneWidget);
      expect(find.text('Cerrada'), findsOneWidget);
    });
  });
}
