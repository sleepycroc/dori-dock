import 'package:dori_dock/core/api_client.dart';
import 'package:dori_dock/core/pairing_state.dart';
import 'package:dori_dock/core/settings_store.dart';
import 'package:dori_dock/features/composer/composer_draft.dart';
import 'package:dori_dock/features/composer/draft_delivery.dart';
import 'package:dori_dock/features/voice/voice_conversation_controller.dart';
import 'package:dori_dock/features/voice/voice_thread_session_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/draft_session.dart';
import '../helpers/fake_speech.dart';
import '../helpers/journal_client.dart';

enum _Edit { none, text, whitespace, attachment, rename, remove }

void main() {
  late JournalClient client;
  late ComposerDraftController composer;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    client = JournalClient(await SharedPreferences.getInstance());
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

  for (final undo in ['type', 'attach']) {
    test('N1: $undo then undo repairs history without redelivery', () async {
      await failHistory();
      if (undo == 'type') {
        composer.updateTextFromKeyboard('original!');
        composer.updateTextFromKeyboard('original');
      } else {
        composer.addUploadedBlob(file);
        composer.removeAttachment(composer.attachments.single.id);
      }
      await client.settingsStore.drafts.flush();
      client.retry.complete();
      await composer.submit();
      expect(client.deliveries.values.map((p) => p['text']), ['original']);
      expect(client.sends.last.params, client.sends.first.params);
      expect(composer.text, isEmpty);
    });
  }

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

  for (final (index, undo) in [
    for (var i = 0; i <= 4; i++) ...[(i, false), (i, true)],
  ]) {
    final order = ['fail', 'edit', 'retry', 'confirm']..insert(index, 'voice');
    testWidgets('history and restart: ${order.join('/')} undo=$undo', (tester) async {
      final prefs = DelayedPreferences();
      final journal = JournalClient(prefs);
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
      final snapshots = <Map<String, String>>[{}, {'new': expected}, {'new': expected}];
      final commits = [{...prefs.disk}];
      Future<void> commit() async {
        prefs.pending.removeLast().complete();
        await tester.pump();
        commits.add({...prefs.disk});
      }
      while (prefs.pending.isNotEmpty) {
        await commit();
      }
      expect(journal.deliveries, hasLength(1));
      var acknowledgedAt = -1;
      for (final event in order) {
        switch (event) {
          case 'voice':
            journal.voice.complete();
            owner = voiceThread;
            if (expected.isNotEmpty) snapshots.add({owner: expected});
          case 'fail':
            journal.history.complete();
            snapshots.add({owner ?? 'new': expected});
          case 'edit':
            await tester.enterText(field, 'edited');
            expected = 'edited';
            snapshots.add({owner ?? 'new': expected});
            if (undo) {
              await tester.enterText(field, 'original');
              expected = 'original';
              snapshots.add({owner ?? 'new': expected});
            }
          case 'retry':
            await tester.tap(send);
            await tester.pump();
            snapshots.add({owner ?? 'new': expected});
            while (prefs.pending.isNotEmpty) {
              await commit();
            }
          case 'confirm':
            acknowledgedAt = commits.length - 1;
            journal.retry.complete();
            expected = '';
            snapshots.add({});
        }
        await tester.pump();
        await tester.pump();
        expect(tester.widget<TextField>(field).controller!.text, expected);
      }
      expect(journal.deliveries.values.map((p) => p['text']), [
        'original', if (!undo) 'edited',
      ]);

      while (prefs.pending.isNotEmpty) {
        await commit();
      }
      // Every prefix at or after acknowledgement must recover without
      // returning the submitted text to an editable field.
      final actual = <Map<String, String>>[];
      for (final (step, disk) in commits.indexed) {
        SharedPreferences.setMockInitialValues({...disk});
        final restarted = DraftClient(await SharedPreferences.getInstance());
        addTearDown(restarted.dispose);
        final store = restarted.settingsStore;
        final loaded = <String, String>{};
        for (final key in [null, voiceThread, typedThread, 'NEW_THREAD_3']) {
          final value = store.drafts.read((profile: 'work', thread: key));
          if (value.isNotEmpty) loaded[key ?? 'new'] = value;
        }
        actual.add(loaded);
        if (step < acknowledgedAt) continue;
        restarted.typed.complete();
        resumeDraftSends(restarted);
        await tester.pump();
        if (step < commits.length - 1) {
          expect(restarted.sends.single.params, journal.sends.last.params);
        }
        expect(store.drafts.pending, isEmpty);
        for (final key in [null, voiceThread, typedThread, 'NEW_THREAD_3']) {
          expect(store.drafts.read((profile: 'work', thread: key)), isEmpty);
        }
      }
      expect(actual, snapshots);
    });
  }
}
