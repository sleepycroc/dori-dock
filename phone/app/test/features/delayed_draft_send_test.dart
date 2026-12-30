import 'dart:async';
import 'dart:typed_data';

import 'package:dori_dock/core/identity.dart';
import 'package:dori_dock/core/settings_store.dart';
import 'package:dori_dock/features/composer/attachment_picker.dart';
import 'package:dori_dock/features/voice/voice_thread_session_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_chat_api_client.dart';
import '../helpers/fake_speech.dart';

class _DelayedClient extends FakeChatApiClient {
  _DelayedClient(AppSettingsStore store)
    : super(secureStore: InMemorySecureStore(), settingsStore: store);

  late final voice = Completer<void>();
  late final typed = Completer<void>();

  @override
  Future<Map<String, dynamic>> callChat(
    String method,
    Map<String, dynamic> params,
  ) async {
    final response = await super.callChat(method, params);
    if (method == 'threads.send') {
      await (params['source'] == 'voice' ? voice : typed).future;
    }
    return response;
  }
}

class _Picker implements ComposerFilePicker {
  @override
  Future<List<PickedLocalFile>> pickFiles() async => [
    PickedLocalFile(
      name: 'note.txt',
      bytes: Uint8List.fromList([65]),
      mimeType: 'text/plain',
    ),
  ];

  @override
  Future<List<PickedLocalFile>> pickPhotos() async => [];
}

class _Session {
  _Session(this.tester, this.client);

  final WidgetTester tester;
  final _DelayedClient client;
  final speech = FakeSpeechInput();
  final field = find.byKey(const Key('composer_text_field'));

  Future<void> open([String? thread]) async {
    await tester.pumpWidget(
      MaterialApp(
        home: VoiceThreadSessionScreen(
          key: UniqueKey(),
          apiClient: client,
          profile: 'work',
          threadId: thread,
          filePicker: _Picker(),
          speechInput: speech,
          speechOutput: FakeSpeechOutput(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> startVoice() async {
    await tester.tap(find.byKey(const Key('thread_header_voice_button')));
    await tester.pump();
    speech.emitSpeech('First turn');
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump();
    expect(client.sends.single.params['source'], 'voice');
  }

  Future<void> finishVoice() async {
    await tester.tap(find.byKey(const Key('voice_conversation_end_button')));
    await tester.pumpAndSettle();
  }

  Future<void> send() async {
    await tester.tap(find.byKey(const Key('composer_send_button')));
    await tester.pump();
    expect(client.sends, hasLength(2));
  }

  String get text => tester.widget<TextField>(field).controller!.text;
}

void main() {
  late _DelayedClient client;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    client = _DelayedClient(AppSettingsStore(prefs));
    addTearDown(client.dispose);
  });

  testWidgets('a late file-only success preserves a later New draft', (
    tester,
  ) async {
    final session = _Session(tester, client);
    await session.open();
    client.voice.complete();
    await session.startVoice();
    await session.finishVoice();
    await tester.tap(find.byKey(const Key('composer_attach_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('composer_pick_file_option')));
    await tester.pumpAndSettle();
    await session.send();
    expect(client.sends.last.params['thread'], 'NEW_THREAD_1');
    expect(client.sends.last.params['text'], isEmpty);
    expect(client.sends.last.params['attachmentNames'], ['note.txt']);

    await session.open();
    await tester.enterText(session.field, 'keep me');
    await tester.pumpWidget(const SizedBox());
    client.typed.complete();
    await tester.pumpAndSettle();

    await session.open();
    expect(session.text, 'keep me');
  });

  testWidgets('a late voice reply cannot move text already being sent', (
    tester,
  ) async {
    final session = _Session(tester, client);
    await session.open();
    await tester.enterText(session.field, 'follow up');
    await tester.pump();
    await session.startVoice();
    await session.finishVoice();
    await session.send();
    expect(client.sends.last.params['thread'], isNull);
    expect(client.sends.last.params['text'], 'follow up');

    client.voice.complete();
    await tester.pump();
    await tester.pump();
    client.typed.complete();
    await tester.pumpAndSettle();

    for (final thread in ['NEW_THREAD_2', null, 'NEW_THREAD_1']) {
      await session.open(thread);
      expect(session.text, isEmpty, reason: 'Reopened ${thread ?? "New"}');
    }
  });
}
