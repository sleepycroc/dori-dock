import 'dart:async';

import 'package:dori_dock/core/api_client.dart';
import 'package:dori_dock/core/identity.dart';
import 'package:dori_dock/core/settings_store.dart';
import 'package:dori_dock/features/voice/voice_thread_session_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_chat_api_client.dart';
import '../helpers/fake_speech.dart';

class _Client extends FakeChatApiClient {
  _Client(AppSettingsStore store)
    : super(secureStore: InMemorySecureStore(), settingsStore: store);

  final voice = Completer<void>();
  final typed = Completer<void>();

  @override
  Future<Map<String, dynamic>> callChat(
    String method,
    Map<String, dynamic> params,
  ) async {
    final response = await super.callChat(method, params);
    if (method == 'threads.send' && params['thread'] == null) {
      await (params['source'] == 'voice' ? voice : typed).future;
    }
    return response;
  }
}

void main() {
  for (final retry in [true, false]) {
    final scenario = retry
        ? 'B1c: retry after voice handoff clears New'
        : 'B1d: sending after late voice clears the typed thread';
    testWidgets(scenario, (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final client = _Client(AppSettingsStore(prefs));
      addTearDown(client.dispose);
      final speech = FakeSpeechInput();
      final field = find.byKey(const Key('composer_text_field'));
      final send = find.byKey(const Key('composer_send_button'));
      String text() => tester.widget<TextField>(field).controller!.text;

      Future<void> open(String? thread) async {
        await tester.pumpWidget(
          MaterialApp(
            home: VoiceThreadSessionScreen(
              key: UniqueKey(),
              apiClient: client,
              profile: 'work',
              threadId: thread,
              speechInput: speech,
              speechOutput: FakeSpeechOutput(),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open(null);
      await tester.enterText(field, 'follow up');
      await tester.pump();
      await tester.tap(find.byKey(const Key('thread_header_voice_button')));
      await tester.pump();
      speech.emitSpeech('Start by voice');
      await tester.pump(const Duration(milliseconds: 1500));
      await tester.pump();
      await tester.tap(find.byKey(const Key('voice_conversation_end_button')));
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pump();
      expect(client.sends.map((c) => c.params['source']), ['voice', 'text']);
      expect(client.sends.last.params['thread'], isNull);

      if (retry) {
        client.voice.complete();
        await tester.pump();
        await tester.pump();
        client.typed.completeError(
          const BridgeApiException(
            code: 'bad_request',
            statusCode: 400,
            message: 'Rejected',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('composer_error_text')), findsOneWidget);
      } else {
        client.typed.complete();
        await tester.pumpAndSettle();
        await tester.enterText(field, 'second');
        await tester.pump();
        expect(
          client.settingsStore.loadDraft('work', 'NEW_THREAD_2'),
          'second',
        );
        client.voice.complete();
        await tester.pumpAndSettle();
      }

      final expected = retry ? 'follow up' : 'second';
      expect(text(), expected);
      await tester.tap(send);
      await tester.pumpAndSettle();
      expect(client.sends.last.params['thread'], 'NEW_THREAD_1');
      expect(client.sends.last.params['text'], expected);
      expect(text(), isEmpty);
      for (final thread in [null, 'NEW_THREAD_2', 'NEW_THREAD_1']) {
        await open(thread);
        expect(text(), isEmpty, reason: 'Reopened ${thread ?? "New"}');
      }
    });
  }
}
