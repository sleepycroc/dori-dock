import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/draft_session.dart';

Future<void> _checkEmpty(DraftSession s) async {
  for (final thread in [null, voiceThread, typedThread]) {
    expect(s.saved(thread), isEmpty);
    await s.open(thread);
    expect(s.text, isEmpty, reason: 'Reopened ${thread ?? "New"}');
  }
}

void main() {
  testWidgets('B1: a voice-created thread owns the unsent follow-up', (
    tester,
  ) async {
    final s = await DraftSession.create(tester);
    await s.open();
    await s.type('follow up');
    await s.startVoice();
    await s.voiceReply();
    await s.finishVoice();
    await s.open(voiceThread);
    expect(s.text, 'follow up');
    await s.send('follow up', voiceThread);
    await s.typedReply();
    await _checkEmpty(s);
  });

  testWidgets('B1a: a late attachment success preserves a later New draft', (
    tester,
  ) async {
    final s = await DraftSession.create(tester);
    await s.open();
    await s.startVoice();
    await s.voiceReply();
    await s.finishVoice();
    await tester.tap(find.byKey(const Key('composer_attach_button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('composer_pick_file_option')));
    await tester.pumpAndSettle();
    await s.send('', voiceThread);
    expect(s.client.sends.last.params['attachmentNames'], ['note.txt']);

    await s.open();
    await s.type('keep me');
    await tester.pumpWidget(const SizedBox());
    await s.typedReply();
    await s.open();
    expect(s.text, 'keep me');
    expect(s.saved(null), 'keep me');
  });

  for (final (scenario, typedFirst, reject) in [
    ('B1b: voice reply during typed send leaves no sent copy', false, false),
    ('B1c: rejection after handoff keeps text until retry succeeds', false, true),
    ('B1d: late voice after typed success moves the next edit', true, false),
  ]) {
    testWidgets(scenario, (tester) async {
      final s = await DraftSession.create(tester);
      await s.open();
      await s.type('follow up');
      await s.startVoice();
      await s.finishVoice();
      await s.send('follow up', null);

      if (typedFirst) {
        await s.typedReply();
        await s.type('second');
        expect(s.saved(typedThread), 'second');
        await s.voiceReply();
        expect(s.text, 'second');
        await s.send('second', voiceThread);
      } else {
        await s.voiceReply();
        await s.typedReply(reject: reject);
        if (reject) {
          expect(find.byKey(const Key('composer_error_text')), findsOneWidget);
          expect(s.text, 'follow up');
          await s.send('follow up', voiceThread);
        }
      }
      await tester.pumpAndSettle();
      expect(s.text, isEmpty);
      await _checkEmpty(s);
    });
  }

  testWidgets('B1e: New cannot submit a copy after the voice handoff', (
    tester,
  ) async {
    final s = await DraftSession.create(tester);
    await s.open();
    await s.type('follow up');
    expect(s.saved(null), 'follow up');
    await s.startVoice();
    await s.voiceReply();
    await s.finishVoice();
    expect(s.saved(null), isEmpty);
    expect(s.saved(voiceThread), 'follow up');
    await s.open();
    expect(s.text, isEmpty);
    expect(tester.widget<IconButton>(s.button).onPressed, isNull);
    await s.open(voiceThread);
    expect(s.text, 'follow up');
    await s.send('follow up', voiceThread);
    await s.typedReply();
    await _checkEmpty(s);
  });

  testWidgets('a disposed sender follows the draft moved by a new composer', (
    tester,
  ) async {
    final s = await DraftSession.create(tester);
    await s.open();
    await s.type('in flight');
    await s.send('in flight', null);
    await s.open();
    await s.startVoice();
    await s.voiceReply();
    await s.finishVoice();
    expect(s.text, 'in flight');
    await s.typedReply();
    expect(s.text, isEmpty);
    await _checkEmpty(s);
  });

  testWidgets('a conflicting voice target keeps both drafts separate', (
    tester,
  ) async {
    final s = await DraftSession.create(tester);
    await s.open(voiceThread);
    await s.type('existing reply');
    await s.open();
    await s.type('for New');
    await s.startVoice();
    await s.voiceReply();
    await s.finishVoice();
    expect(s.text, 'existing reply');
    await s.send('existing reply', voiceThread);
    await s.typedReply();
    await s.open();
    expect(s.text, 'for New');
    expect(s.saved(null), 'for New');
  });

  testWidgets('an edit survives late delivery after an atomic handoff', (
    tester,
  ) async {
    final s = await DraftSession.create(tester);
    await s.open();
    await s.type('in flight');
    await s.send('in flight', null);
    await s.open();
    await s.startVoice();
    await s.voiceReply();
    await s.finishVoice();
    expect(s.saved(null), isEmpty);
    expect(s.saved(typedThread), 'in flight');
    expect(tester.widget<TextField>(s.field).enabled, isTrue);
    await s.type('newer');
    expect(s.text, 'newer');
    await s.typedReply();
    expect(s.text, 'newer');
    expect(s.saved(typedThread), 'newer');
  });
}
