import 'dart:async';
import 'dart:typed_data';

import 'package:dori_dock/core/api_client.dart';
import 'package:dori_dock/core/identity.dart';
import 'package:dori_dock/core/settings_store.dart';
import 'package:dori_dock/features/composer/attachment_picker.dart';
import 'package:dori_dock/features/voice/voice_conversation_controller.dart';
import 'package:dori_dock/features/voice/voice_thread_session_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_chat_api_client.dart';
import 'fake_speech.dart';

const voiceThread = 'NEW_THREAD_1';
const typedThread = 'NEW_THREAD_2';

class DraftClient extends FakeChatApiClient {
  DraftClient(SharedPreferences preferences)
    : super(
        secureStore: InMemorySecureStore(),
        settingsStore: AppSettingsStore(preferences),
      );

  final voice = Completer<void>();
  final typed = Completer<void>();
  bool _firstTyped = true;

  @override
  Future<Map<String, dynamic>> callChat(
    String method,
    Map<String, dynamic> params,
  ) async {
    final response = await super.callChat(method, params);
    if (method == 'threads.send') {
      if (params['source'] == 'voice') {
        await voice.future;
      } else if (_firstTyped) {
        _firstTyped = false;
        await typed.future;
      }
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

class DraftSession {
  DraftSession._(this.tester, this.client);

  static Future<DraftSession> create(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final client = DraftClient(await SharedPreferences.getInstance());
    addTearDown(client.dispose);
    return DraftSession._(tester, client);
  }

  final WidgetTester tester;
  final DraftClient client;
  String saved(String? thread) =>
      client.drafts.read((profile: 'work', thread: thread));
  final speech = FakeSpeechInput();
  final field = find.byKey(const Key('composer_text_field'));
  final button = find.byKey(const Key('composer_send_button'));
  String get text => tester.widget<TextField>(field).controller!.text;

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

  Future<void> type(String value) async {
    await tester.enterText(field, value);
    await tester.pump();
  }

  Future<void> startVoice() async {
    await tester.tap(find.byKey(const Key('thread_header_voice_button')));
    await tester.pump();
    speech.emitSpeech('First turn');
    await tester.pump(VoiceConversationController.countdownDuration);
    await tester.pump();
    expect(client.sends.last.params['source'], 'voice');
  }

  Future<void> finishVoice() async {
    await tester.tap(find.byKey(const Key('voice_conversation_end_button')));
    await tester.pumpAndSettle();
  }

  Future<void> send(String value, String? thread) async {
    final count = client.sends.length;
    await tester.tap(button);
    await tester.pump();
    expect(client.sends, hasLength(count + 1));
    expect(client.sends.last.params['text'], value);
    expect(client.sends.last.params['thread'], thread);
  }

  Future<void> voiceReply() async {
    client.voice.complete();
    await tester.pump();
    await tester.pump();
  }

  Future<void> typedReply({bool reject = false}) async {
    if (reject) {
      client.typed.completeError(
        const BridgeApiException(
          code: 'bad_request',
          statusCode: 400,
          message: 'Rejected',
        ),
      );
    } else {
      client.typed.complete();
    }
    await tester.pumpAndSettle();
  }
}
