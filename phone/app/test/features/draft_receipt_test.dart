import 'dart:async';

import 'package:dori_dock/core/api_client.dart';
import 'package:dori_dock/core/identity.dart';
import 'package:dori_dock/core/pairing_state.dart';
import 'package:dori_dock/core/settings_store.dart';
import 'package:dori_dock/features/composer/composer_draft.dart';
import 'package:dori_dock/features/voice/voice_conversation_controller.dart';
import 'package:dori_dock/features/voice/voice_thread_session_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/draft_session.dart';
import '../helpers/fake_chat_api_client.dart';
import '../helpers/fake_speech.dart';

// Like SendJournal, deliver once per UUID even when recording history fails.
class _Journal extends FakeChatApiClient {
  _Journal(SharedPreferences prefs)
    : super(
        secureStore: InMemorySecureStore(),
        settingsStore: AppSettingsStore(prefs),
      );

  final deliveries = <String, Map<String, dynamic>>{};
  final retry = Completer<void>();
  final voice = Completer<void>();
  final history = Completer<void>();
  bool returnOldReceipt = false;

  @override
  Future<Map<String, dynamic>> callChat(
    String method,
    Map<String, dynamic> params,
  ) async {
    final result = await super.callChat(method, params);
    if (method != 'threads.send') return result;
    if (params['source'] == 'voice') {
      await voice.future;
      return result;
    }
    final id = params['idempotencyKey'] as String;
    if (returnOldReceipt) {
      return {...result, 'messageId': deliveries.keys.first};
    }
    final first = deliveries.isEmpty;
    deliveries.putIfAbsent(id, () => params);
    if (first) {
      await history.future;
      throw const BridgeApiException(
        code: 'app_error',
        statusCode: 502,
        message: 'History insertion failed',
      );
    }
    await retry.future;
    return result;
  }
}

enum _Edit { none, text, whitespace, attachment, rename, remove }

void main() {
  late _Journal client;
  late ComposerDraftController composer;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    client = _Journal(await SharedPreferences.getInstance());
    addTearDown(client.dispose);
    composer = ComposerDraftController(apiClient: client, profile: 'work');
    addTearDown(composer.dispose);
    composer.updateTextFromKeyboard('original');
  });

  Future<void> failHistory() async {
    client.history.complete();
    await expectLater(composer.submit(), throwsA(isA<BridgeApiException>()));
    await client.settingsStore.drafts.flush();
    expect(composer.text, 'original');
    expect(client.deliveries.values.single['text'], 'original');
  }

  const file = BlobMetadata(
    sha256: 'abc',
    size: 1,
    name: 'one.txt',
    mime: 'text/plain',
  );

  for (final edit in _Edit.values) {
    test('B1g: history repair after ${edit.name} confirms only its payload',
        () async {
      if (edit == _Edit.remove || edit == _Edit.rename) {
        composer.addUploadedBlob(file);
      }
      await failHistory();
      switch (edit) {
        case _Edit.none:
          break;
        case _Edit.text:
          composer.updateTextFromKeyboard('retry');
        case _Edit.whitespace:
          composer.updateTextFromKeyboard(' original ');
        case _Edit.attachment:
          composer.addUploadedBlob(file);
        case _Edit.remove:
        case _Edit.rename:
          composer.removeAttachment(composer.attachments.single.id);
          if (edit == _Edit.rename) {
            composer.addUploadedBlob(const BlobMetadata(
              sha256: 'abc',
              size: 1,
              name: 'renamed.txt',
              mime: 'text/plain',
            ));
          }
      }
      await client.settingsStore.drafts.flush();
      client.retry.complete();
      await composer.submit();
      await client.settingsStore.drafts.flush();
      expect(client.deliveries.values.map((p) => p['text']), [
        'original',
        if (edit != _Edit.none) edit == _Edit.text ? 'retry' : 'original',
      ]);
      final delivered = client.deliveries.values.last;
      expect(delivered['attachments'], [
        if (edit == _Edit.attachment || edit == _Edit.rename) 'abc',
      ]);
      if (edit == _Edit.rename) {
        expect(delivered['attachmentNames'], ['renamed.txt']);
      }
      expect(composer.text, isEmpty);
    });
  }

  test('a receipt for original cannot clear the edited retry', () async {
    await failHistory();
    composer.updateTextFromKeyboard('retry');
    client.returnOldReceipt = true;
    await expectLater(composer.submit(), throwsA(isA<StateError>()));
    expect(composer.text, 'retry');
    await client.settingsStore.drafts.flush();
    final restarted = AppSettingsStore(await SharedPreferences.getInstance());
    expect(restarted.drafts.read((profile: 'work', thread: null)), 'retry');
  });

  for (var index = 0; index <= 4; index++) {
    final order = ['fail', 'edit', 'retry', 'confirm']..insert(index, 'voice');
    testWidgets('history and restart: ${order.join('/')}', (tester) async {
      final prefs = DelayedPreferences();
      final journal = _Journal(prefs);
      addTearDown(journal.dispose);
      final speech = FakeSpeechInput();
      await tester.pumpWidget(MaterialApp(
        home: VoiceThreadSessionScreen(
          apiClient: journal,
          profile: 'work',
          speechInput: speech,
          speechOutput: FakeSpeechOutput(),
        ),
      ));
      final field = find.byKey(const Key('composer_text_field'));
      final send = find.byKey(const Key('composer_send_button'));
      await tester.enterText(field, 'original');
      await tester.tap(find.byKey(const Key('thread_header_voice_button')));
      await tester.pump();
      speech.emitSpeech('first voice turn');
      await tester.pump(VoiceConversationController.countdownDuration);
      await tester.pump();
      await tester.tap(find.byKey(const Key('voice_conversation_end_button')));
      await tester.pumpAndSettle();
      await tester.tap(send);
      await tester.pump();
      var expected = 'original';
      String? owner;
      final snapshots = <Map<String, String>>[{}, {'new': expected}];
      for (final event in order) {
        switch (event) {
          case 'voice':
            journal.voice.complete();
            owner = voiceThread;
            if (expected.isNotEmpty) snapshots.add({owner: expected});
          case 'fail':
            journal.history.complete();
          case 'edit':
            await tester.enterText(field, 'edited');
            expected = 'edited';
            snapshots.add({owner ?? 'new': expected});
          case 'retry':
            await tester.tap(send);
          case 'confirm':
            journal.retry.complete();
            expected = '';
            snapshots.add({});
        }
        await tester.pump();
        await tester.pump();
        expect(tester.widget<TextField>(field).controller!.text, expected);
      }
      expect(journal.deliveries.values.map((p) => p['text']), [
        'original', 'edited',
      ]);

      // Reboot from each committed prefix, including when delivery overtook
      // persistence. A queued edit may not be durable yet, but never duplicates.
      final actual = <Map<String, String>>[];
      while (true) {
        SharedPreferences.setMockInitialValues({...prefs.disk});
        final store = AppSettingsStore(await SharedPreferences.getInstance());
        final loaded = <String, String>{};
        for (final key in [null, voiceThread, typedThread, 'NEW_THREAD_3']) {
          final value = store.drafts.read((profile: 'work', thread: key));
          if (value.isNotEmpty) loaded[key ?? 'new'] = value;
        }
        actual.add(loaded);
        if (prefs.pending.isEmpty) break;
        prefs.pending.removeLast().complete();
        await tester.pump();
      }
      expect(actual, snapshots);
    });
  }
}
