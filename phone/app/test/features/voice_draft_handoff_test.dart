import 'package:dori_dock/features/voice/voice_thread_session_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/fake_chat_api_client.dart';
import '../helpers/fake_speech.dart';

void main() {
  testWidgets('pending text follows a voice-created thread until sent', (
    tester,
  ) async {
    final client = await FakeChatApiClient.create();
    addTearDown(client.dispose);
    final speech = FakeSpeechInput();
    final field = find.byKey(const Key('composer_text_field'));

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

    const thread = 'NEW_THREAD_1';
    await open(thread);
    expect(tester.widget<TextField>(field).controller!.text, 'follow up');
    expect(client.settingsStore.loadDraft('work', null), isEmpty);
    await tester.tap(find.byKey(const Key('composer_send_button')));
    await tester.pumpAndSettle();
    expect(client.sends.last.params['thread'], thread);
    expect(client.settingsStore.loadDraft('work', thread), isEmpty);
    await open(null);
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
  });
}
