import 'dart:convert';

import 'package:dori_dock/core/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/draft_session.dart';

const _snapshot = 'dori_dock.drafts.v1';
const _work = (profile: 'work', thread: null);
const _personal = (profile: 'personal', thread: 'thread.2');
const _legacy = {
  'dori_dock.draft.work.new': 'old',
  'dori_dock.draft.personal.thread.2': 'other',
  'dori_dock.view.work': 'view',
};

void main() {
  testWidgets('migration resumes at every commit without importing twice', (
    tester,
  ) async {
    final prefs = DelayedPreferences()
      ..disk.addAll(_legacy)
      ..cache.addAll(_legacy);
    final drafts = AppSettingsStore(prefs).drafts;
    expect(drafts.read(_work), 'old');
    expect(drafts.read(_personal), 'other');
    final states = [{...prefs.disk}];
    await tester.pump();
    while (prefs.pending.isNotEmpty) {
      await tester.pump();
      prefs.pending.removeLast().complete();
      await tester.pump();
      states.add({...prefs.disk});
    }
    await drafts.flush();
    expect(states.last.keys, unorderedEquals([_snapshot, 'dori_dock.view.work']));
    for (final state in states) {
      SharedPreferences.setMockInitialValues({...state});
      final restored = await SharedPreferences.getInstance();
      final restarted = AppSettingsStore(restored).drafts;
      expect(restarted.read(_work), 'old');
      expect(restarted.read(_personal), 'other');
      restarted.set(_work, '');
      await restarted.flush();
      expect(restored.getKeys(), {_snapshot, 'dori_dock.view.work'});
      expect(restored.getString('dori_dock.view.work'), 'view');
      final next = AppSettingsStore(restored).drafts;
      expect(next.read(_work), isEmpty);
      expect(next.read(_personal), 'other');
    }
  });

  test('a committed empty map wins over leftover legacy keys', () async {
    SharedPreferences.setMockInitialValues({..._legacy, _snapshot: '{}'});
    final prefs = await SharedPreferences.getInstance();
    final drafts = AppSettingsStore(prefs).drafts;
    await drafts.flush();
    expect(drafts.read(_work), isEmpty);
    expect(drafts.read(_personal), isEmpty);
    expect(prefs.getKeys(), {_snapshot, 'dori_dock.view.work'});
    expect(jsonDecode(prefs.getString(_snapshot)!), isEmpty);
  });
}
