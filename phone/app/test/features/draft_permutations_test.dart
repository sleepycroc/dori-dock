import 'dart:convert';

import 'package:dori_dock/features/composer/composer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/draft_session.dart';

enum _Event { voice, typed, edit, write }

// A field is disabled until the typed request returns. Every other ordering
// is possible, including a write landing between either response and an edit.
Iterable<List<_Event>> _orders(List<_Event> remaining) sync* {
  if (remaining.isEmpty) yield [];
  for (final event in remaining) {
    if (event == _Event.edit && remaining.contains(_Event.typed)) continue;
    for (final rest in _orders([...remaining]..remove(event))) {
      yield [event, ...rest];
    }
  }
}

class _Oracle {
  _Oracle(this.session);

  final DraftSession session;
  final checkpoints = <Future<void Function()>>[];
  String? thread;
  String unsent = '';

  void check(String step) {
    final store = session.client.settingsStore.drafts;
    final tester = session.tester;
    expect(
      tester.widget<Composer>(find.byType(Composer)).thread,
      thread,
      reason: step,
    );
    expect(session.text, unsent, reason: step);
    final expected = <String, String>{
      if (unsent.isNotEmpty) '$prefix${thread ?? 'new'}': unsent,
    };
    for (final key in [null, voiceThread, typedThread]) {
      expect(
        store.read((profile: 'work', thread: key)),
        expected['$prefix${key ?? 'new'}'] ?? '',
        reason: '$step at $key',
      );
    }
    // Observe this prefix's flush without draining it before the next event.
    checkpoints.add(
      store.flush().then((_) {
        final raw = session.prefs.disk['dori_dock.drafts.v1'];
        final disk = raw == null
            ? <String, dynamic>{}
            : jsonDecode(raw) as Map<String, dynamic>;
        disk.remove('pending');
        return () => expect(
          disk,
          expected,
          reason: 'Persisted after $step',
        );
      }),
    );
  }
}

Future<void> _exercise(
  WidgetTester tester,
  List<_Event> order,
  bool reject,
) async {
  final s = DraftSession(tester);
  final oracle = _Oracle(s);
  await s.open();
  oracle.check('open');
  await s.type(' first ');
  oracle.unsent = ' first ';
  oracle.check('type');
  await s.startVoice();
  oracle.check('voice request');
  await s.finishVoice();
  oracle.check('finish');
  await s.send('first', null);
  oracle.check('typed request');

  for (final event in order) {
    switch (event) {
      case _Event.voice:
        await s.voiceReply();
        oracle.thread = voiceThread;
      case _Event.typed:
        await s.typedReply(reject: reject);
        if (!reject) {
          oracle.thread = typedThread;
          oracle.unsent = '';
        }
      case _Event.edit:
        await s.type('second');
        oracle.unsent = 'second';
      case _Event.write:
        await s.flush();
    }
    oracle.check(event.name);
  }

  await s.send('second', oracle.thread);
  await tester.pumpAndSettle();
  oracle.unsent = '';
  oracle.check('second success');
  await s.flush();
  for (final verify in await Future.wait(oracle.checkpoints)) {
    verify();
  }
  expect(s.prefs.disk, {'dori_dock.drafts.v1': '{}'});
}

void main() {
  for (final order in _orders(_Event.values)) {
    for (final reject in [false, true]) {
      testWidgets(
        'draft ${order.map((e) => e.name).join('/')} reject=$reject',
        (tester) => _exercise(tester, order, reject),
      );
    }
  }

  testWidgets('restart loads only unsent text by profile and thread', (
    tester,
  ) async {
    final s = DraftSession(tester);
    await s.open();
    await s.type('moved');
    await s.startVoice();
    await s.voiceReply();
    await s.finishVoice();
    await s.open();
    await s.type('another draft');
    await s.open('old');
    await s.type('delivered');
    await s.send('delivered', 'old');
    await s.typedReply();
    await s.flush();

    await tester.pumpWidget(const SizedBox());
    SharedPreferences.setMockInitialValues({...s.prefs.disk});
    final client = DraftClient(await SharedPreferences.getInstance());
    addTearDown(client.dispose);
    Future<void> show(String profile, String? thread) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Composer(
            key: ValueKey(thread),
            apiClient: client,
            profile: profile,
            thread: thread,
            onSent: (_) {},
          ),
        ),
      ),
    );

    await show('work', 'old');
    expect(s.text, isEmpty);
    await show('work', voiceThread);
    expect(s.text, 'moved');
    await show('personal', voiceThread);
    expect(s.text, isEmpty);
    await show('work', voiceThread);
    expect(s.text, 'moved');
    await tester.tap(find.byKey(const Key('composer_discard_button')));
    await tester.pump();
    await show('work', null);
    expect(s.text, 'another draft');
    await show('work', voiceThread);
    expect(s.text, isEmpty);
  });
}
