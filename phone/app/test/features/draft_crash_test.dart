import 'package:dori_dock/core/api_client.dart';
import 'package:dori_dock/core/pairing_state.dart';
import 'package:dori_dock/features/composer/composer.dart';
import 'package:dori_dock/features/composer/composer_draft.dart';
import 'package:dori_dock/features/composer/draft_delivery.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/draft_session.dart';

Future<DraftClient> _boot(Map<String, String> committed) async {
  SharedPreferences.setMockInitialValues({...committed});
  final client = DraftClient(await SharedPreferences.getInstance());
  addTearDown(client.dispose);
  return client;
}

Map<String, String> _restored(DraftClient client) {
  final store = client.settingsStore.drafts;
  final result = <String, String>{};
  for (final thread in [null, voiceThread, typedThread]) {
    final text = store.read((profile: 'work', thread: thread));
    if (text.isNotEmpty) result[thread ?? 'new'] = text;
  }
  return result;
}

Future<Map<String, String>> _committed(DraftClient client) async {
  await client.settingsStore.drafts.flush();
  final prefs = await SharedPreferences.getInstance();
  return {for (final key in prefs.getKeys()) key: prefs.getString(key)!};
}

enum _AfterMove { leave, edit, send }

void main() {
  testWidgets('restart retries all pending payloads with their original IDs', (
    tester,
  ) async {
    final first = await _boot({});
    final editor = ComposerDraftController(apiClient: first, profile: 'work');
    final other = ComposerDraftController(
      apiClient: first,
      profile: 'personal',
      thread: 'other',
    );
    editor.updateTextFromKeyboard('with files');
    for (final name in ['b.txt', 'a.txt']) {
      editor.addUploadedBlob(BlobMetadata(
        sha256: 'same bytes',
        size: 4,
        name: name,
        mime: 'text/plain',
      ));
    }
    other.setDictatedText('dictated');
    final original = editor.submit();
    await tester.pump();
    // Kill the first process with both requests on the wire.
    final second = other.submit();
    await tester.pump();
    final disk = await _committed(first);
    first.voice.complete();
    await second;
    first.typed.complete();
    await original;
    final restarted = await _boot(disk);
    restarted.nextSendError = const BridgeNetworkException('Offline');
    resumeDraftSends(restarted);
    await tester.pump();
    expect(restarted.sends.map((c) => c.params), first.sends.map((c) => c.params));
    final restored = ComposerDraftController(apiClient: restarted, profile: 'work');
    expect(restored.canSubmit, isFalse);
    expect(restored.waitingForConnection, isTrue);
    expect(restored.text, 'with files');
    restored.retryNow();
    restarted.typed.complete();
    restarted.voice.complete();
    await tester.pump();
    expect(restarted.sends.last.params, first.sends.first.params);
    expect(restored.text, isEmpty);
    final finalBoot = await _boot(await _committed(restarted));
    expect(finalBoot.settingsStore.drafts.pending, isEmpty);
    expect(_restored(finalBoot), isEmpty);
    expect(finalBoot.settingsStore.drafts.read(
      (profile: 'personal', thread: 'other'),
    ), isEmpty);
  });

  for (final next in _AfterMove.values) {
    testWidgets('B1f: restart at every handoff commit, then ${next.name}', (
      tester,
    ) async {
      final s = DraftSession(tester);
      await s.open();
      await s.type('follow up');
      await s.flush();
      await s.startVoice();
      await s.voiceReply();
      await s.finishVoice();
      switch (next) {
        case _AfterMove.leave:
          break;
        case _AfterMove.edit:
          await s.type('edited');
        case _AfterMove.send:
          await s.send('follow up', voiceThread);
          await s.typedReply();
      }

      // Fork a fresh process at prefix zero and after each individual write.
      // Neither the old cache nor the rest of its queue crosses a restart.
      final states = [{...s.prefs.disk}];
      while (s.prefs.pending.isNotEmpty) {
        await s.releaseWrite();
        states.add({...s.prefs.disk});
      }
      final recovered = <Map<String, String>>[];
      for (final (index, state) in states.indexed) {
        final client = await _boot(state);
        resumeDraftSends(client);
        if (next == _AfterMove.send && index == 0) {
          await tester.pumpWidget(MaterialApp(
            home: Scaffold(
              body: Composer(
                apiClient: client,
                profile: 'work',
                thread: voiceThread,
                onSent: (_) {},
              ),
            ),
          ));
          await tester.pump();
          expect(client.sends.single.params, s.client.sends.last.params);
          expect(s.text, 'follow up');
          expect(tester.widget<TextField>(s.field).enabled, isFalse);
          expect(tester.widget<IconButton>(s.button).onPressed, isNull);
          expect(find.byKey(const Key('composer_waiting_text')), findsOneWidget);
          client.typed.complete();
          await tester.pumpAndSettle();
          expect(s.text, isEmpty);
        } else {
          expect(client.sends, isEmpty);
        }
        final drafts = _restored(client);
        recovered.add(drafts);
        if (next == _AfterMove.send) {
          expect(drafts, isEmpty, reason: 'N2: after ack, commit $index');
          final restarted = await _boot(await _committed(client));
          resumeDraftSends(restarted);
          expect(restarted.sends, isEmpty);
          expect(_restored(restarted), isEmpty);
          continue;
        }
        if (drafts.isEmpty) continue;
        final target = drafts.containsKey(voiceThread) ? voiceThread : null;
        final composer = ComposerDraftController(
          apiClient: client,
          profile: 'work',
          thread: target,
        );
        client.typed.complete();
        await composer.submit();
        final restarted = await _boot(await _committed(client));
        expect(_restored(restarted), isEmpty, reason: 'after commit $index');
      }
      if (next == _AfterMove.send) {
        expect(recovered, [isEmpty, isEmpty]);
        return;
      }
      expect(recovered, [
        {'new': 'follow up'},
        {voiceThread: 'follow up'},
        if (next == _AfterMove.edit) {voiceThread: 'edited'},
      ]);
    });
  }
}
