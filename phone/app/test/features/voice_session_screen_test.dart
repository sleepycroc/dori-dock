// allow: SIZE_OK — one fixture drives every thread, reconnect and speech rule of the session screen
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dori_dock/core/api_client.dart';
import 'package:dori_dock/core/events.dart';
import 'package:dori_dock/features/voice/speech_engine.dart';
import 'package:dori_dock/features/voice/voice_thread_session_screen.dart';

import '../helpers/fake_chat_api_client.dart';
import '../helpers/fake_speech.dart';

const _header = Key('thread_header_voice_button');
const _banner = Key('voice_conversation_banner');
const _waiting = Key('composer_waiting_text');
const _offline = BridgeNetworkException('Disconnected');

class _Session {
  _Session(this.tester, this.client);

  final WidgetTester tester;
  final FakeChatApiClient client;
  final FakeSpeechInput speech = FakeSpeechInput();
  final FakeSpeechOutput tts = FakeSpeechOutput();

  static Future<_Session> open(WidgetTester tester, {String? thread}) async {
    final client = await FakeChatApiClient.create();
    addTearDown(client.dispose);
    final session = _Session(tester, client);
    await tester.pumpWidget(
      MaterialApp(
        home: VoiceThreadSessionScreen(
          apiClient: client,
          profile: 'work',
          threadId: thread,
          speechInput: session.speech,
          speechOutput: session.tts,
        ),
      ),
    );
    await tester.pumpAndSettle();
    return session;
  }

  List<Object?> get sentThreads =>
      client.sends.map((c) => c.params['thread']).toList();

  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
  }

  Future<void> tap(Key key) async {
    await tester.tap(find.byKey(key));
    await settle();
  }

  Future<void> type(String text) async {
    await tester.enterText(find.byKey(const Key('composer_text_field')), text);
    await tester.pump();
    await tap(const Key('composer_send_button'));
  }

  Future<void> say(String text) async {
    speech.emitSpeech(text);
    await tester.pump(const Duration(milliseconds: 1500));
    await settle();
  }

  Future<void> reply(String thread, String id, String text) async {
    client.messagesByThread
        .putIfAbsent(thread, () => <Map<String, dynamic>>[])
        .add(<String, dynamic>{
          'id': id,
          'role': 'dori',
          'source': 'cli',
          'createdAt': '2099-01-01T00:00:00Z',
          'laneKey': null,
          'segments': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': text},
          ],
          'evidence': const <Map<String, dynamic>>[],
        });
    client.emitEvent(
      BridgeEvent(
        seq: 1,
        type: 'thread.changed',
        profile: 'work',
        payload: <String, dynamic>{
          'thread': <String, dynamic>{'id': thread},
        },
      ),
    );
    await settle();
  }

  void expectPhase(String label) => expect(
    tester
        .widget<Text>(find.byKey(const Key('voice_conversation_phase_label')))
        .data,
    label,
  );
}

void main() {
  group('thread continuity', () {
    testWidgets('header voice in an open thread continues that thread', (
      tester,
    ) async {
      final s = await _Session.open(tester, thread: 'th_open');
      await s.tap(_header);
      await s.say('Continue');
      expect(s.sentThreads, <String>['th_open']);
    });

    testWidgets('header voice continues the thread the composer just created', (
      tester,
    ) async {
      final s = await _Session.open(tester);
      await s.type('Start a conversation');
      await s.tap(_header);
      await s.say('Continue');
      expect(s.sentThreads, <String?>[null, 'NEW_THREAD_1']);
    });

    testWidgets(
      'voice without a thread creates one that every later turn and restart reuses',
      (tester) async {
        final s = await _Session.open(tester);
        await s.tap(_header);
        await s.say('First');
        await s.reply('NEW_THREAD_1', 'r1', 'Reply');
        s.tts.finishSpeaking();
        await s.settle();
        await s.say('Second');
        await s.tap(const Key('voice_conversation_end_button'));
        await s.tap(_header);
        await s.say('Third');
        await s.tap(const Key('voice_conversation_end_button'));
        await s.tap(const Key('composer_voice_mode_button'));
        await s.say('Fourth');
        expect(s.sentThreads, <String?>[
          null,
          'NEW_THREAD_1',
          'NEW_THREAD_1',
          'NEW_THREAD_1',
        ]);
      },
    );

    testWidgets(
      'typing and voice cannot both create a thread for one new conversation',
      (tester) async {
        final s = await _Session.open(tester);
        s.client.nextSendError = _offline;
        await s.type('First offline message');
        await s.tap(_header);
        expect(find.byKey(_banner), findsNothing);

        s.client.connectionBus.add(null);
        await s.settle();
        await s.tap(_header);
        expect(find.byKey(_banner), findsOneWidget);
      },
    );
  });

  group('reconnect', () {
    testWidgets(
      'a send that lost its connection waits, then resends once per reconnect with the same payload',
      (tester) async {
        final s = await _Session.open(tester, thread: 'th_1');
        s.client.nextSendError = _offline;
        await s.type('Send only once');
        expect(find.byKey(_waiting), findsOneWidget);
        expect(find.text('Pending'), findsOneWidget);
        await tester.pump(const Duration(minutes: 5));
        expect(s.client.sends, hasLength(1));

        s.client.nextSendError = _offline;
        s.client.connectionBus.add(null);
        await s.settle();
        expect(s.client.sends, hasLength(2));
        expect(find.byKey(_waiting), findsOneWidget);

        s.client.connectionBus.add(null);
        await s.settle();
        expect(find.byKey(_waiting), findsNothing);

        s.client.connectionBus.add(null);
        await s.settle();
        final sends = s.client.sends.toList();
        expect(sends, hasLength(3));
        expect(sends[1].params, sends[0].params);
        expect(sends[2].params, sends[0].params);
      },
    );

    testWidgets('the retry button resends without waiting for a reconnect', (
      tester,
    ) async {
      final s = await _Session.open(tester, thread: 'th_1');
      s.client.nextSendError = _offline;
      await s.type('Retry manually');
      await s.tap(const Key('composer_retry_button'));
      final sends = s.client.sends.toList();
      expect(sends, hasLength(2));
      expect(sends[1].params, sends[0].params);
      expect(find.byKey(_waiting), findsNothing);
    });

    testWidgets('a rejected send is not resent on reconnect', (tester) async {
      final s = await _Session.open(tester, thread: 'th_1');
      s.client.nextSendError = const BridgeApiException(
        code: 'bad_request',
        statusCode: 400,
        message: 'Invalid request.',
      );
      await s.type('Rejected message');
      s.client.connectionBus.add(null);
      await s.settle();
      expect(s.client.sends, hasLength(1));
      expect(find.byKey(_waiting), findsNothing);
      expect(find.text('Invalid request.'), findsOneWidget);
    });

    testWidgets('a voice turn waits and resends the same way', (tester) async {
      final s = await _Session.open(tester, thread: 'th_1');
      await s.tap(_header);
      s.client.nextSendError = _offline;
      await s.say('Send even if disconnected');
      s.expectPhase('Pending');
      expect(
        find.byKey(const Key('voice_conversation_retry_button')),
        findsOneWidget,
      );

      s.client.connectionBus.add(null);
      await s.settle();
      s.expectPhase('Thinking');
      final sends = s.client.sends.toList();
      expect(sends, hasLength(2));
      expect(sends[1].params, sends[0].params);
    });
  });

  group('conversation on the screen', () {
    testWidgets('an event delivers the reply to speech and finish ends it', (
      tester,
    ) async {
      final s = await _Session.open(tester, thread: 'th_1');
      await s.tap(_header);
      await s.say('Check status');
      s.expectPhase('Thinking');
      await s.reply('th_1', 'r1', 'All good.');
      s.expectPhase('Reading…');
      expect(s.tts.spokenTexts, <String>['All good.']);

      final stops = s.tts.stopCount;
      await s.tap(const Key('voice_conversation_end_button'));
      expect(find.byKey(_banner), findsNothing);
      expect(s.tts.stopCount, greaterThan(stops));
      expect(s.speech.startCount, 1);
    });

    testWidgets('with both voice settings off it waits for review and stays silent', (
      tester,
    ) async {
      final s = await _Session.open(tester, thread: 'th_1');
      await s.client.settingsStore.setAutoSendOnSpeechPause(false);
      await s.client.settingsStore.setReadRepliesAloud(false);
      await s.tap(_header);
      await s.say('Draft for review');
      await tester.pump(const Duration(seconds: 10));
      expect(s.client.sends, isEmpty);

      await s.tap(const Key('voice_conversation_send_button'));
      expect(s.client.sends.single.params['text'], 'Draft for review');
      await s.reply('th_1', 'r1', 'Do not read this reply');
      expect(s.tts.spokenTexts, isEmpty);
      s.expectPhase('Listening…');
      expect(s.speech.startCount, 2);
    });
  });

  group('platform speech singleton', () {
    const channel = MethodChannel('plugin.csdcorp.com/speech_to_text');
    late List<String> native;

    setUp(() {
      native = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            native.add(call.method);
            return switch (call.method) {
              'initialize' || 'listen' => true,
              _ => null,
            };
          });
    });

    Future<void> fromNative(String method, String argument) =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              channel.name,
              channel.codec.encodeMethodCall(MethodCall(method, argument)),
              (_) {},
            );

    testWidgets('silence ends the conversation on every screen opened in turn', (
      tester,
    ) async {
      final client = await FakeChatApiClient.create();
      addTearDown(client.dispose);
      for (final (index, (method, argument)) in [
        ('notifyStatus', 'doneNoResult'),
        ('notifyStatus', 'doneNoResult'),
        ('notifyError', '{"errorMsg":"error_no_match","permanent":true}'),
      ].indexed) {
        await tester.pumpWidget(
          MaterialApp(
            home: VoiceThreadSessionScreen(
              key: ValueKey(index),
              apiClient: client,
              profile: 'work',
              threadId: 'th_$index',
              speechOutput: FakeSpeechOutput(),
              autoStartVoiceConversation: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await fromNative('notifyStatus', 'listening');
        await tester.pump();
        expect(find.byKey(_banner), findsOneWidget, reason: 'screen $index');

        await fromNative(method, argument);
        await tester.pumpAndSettle();
        expect(find.byKey(_banner), findsNothing, reason: 'screen $index');
      }
    });

    testWidgets('a closing screen neither hears nor cancels its successor', (
      tester,
    ) async {
      final heard = <String>[];
      Future<bool> start(PlatformSpeechInput input, String name) =>
          input.startListening(
            localeId: 'ko-KR',
            onResult: (update) => heard.add('$name ${update.text}'),
            onEndedWithoutSpeech: () => heard.add('$name silence'),
            onError: (error) => heard.add('$name $error'),
          );
      final first = PlatformSpeechInput();
      final second = PlatformSpeechInput();
      await start(first, 'first');
      await fromNative('notifyStatus', 'listening');
      await start(second, 'second');
      await fromNative('notifyStatus', 'listening');

      native.clear();
      await first.cancelListening();
      expect(native, isEmpty);
      await fromNative('notifyStatus', 'doneNoResult');
      expect(heard, <String>['second silence']);
      await second.cancelListening();
    });
  });
}
