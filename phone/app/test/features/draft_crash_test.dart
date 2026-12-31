import 'package:dori_dock/features/composer/composer_draft.dart';
import 'package:flutter_test/flutter_test.dart';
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
        final drafts = _restored(client);
        recovered.add(drafts);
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
      expect(recovered, [
        {'new': 'follow up'},
        {voiceThread: 'follow up'},
        if (next == _AfterMove.edit) {voiceThread: 'edited'},
        if (next == _AfterMove.send) <String, String>{},
      ]);
    });
  }
}
