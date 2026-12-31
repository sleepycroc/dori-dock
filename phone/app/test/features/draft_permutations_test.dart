import 'package:dori_dock/features/composer/composer.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/draft_session.dart';

enum _Event { voice, typed, edit, reopen }

Iterable<List<_Event>> _orders(
  List<_Event> remaining, [
  List<_Event> prefix = const [],
]) sync* {
  if (remaining.isEmpty) yield prefix;
  for (final event in remaining) {
    // Editing becomes possible after the response or in a fresh composer.
    if (event == _Event.edit &&
        !prefix.contains(_Event.typed) &&
        !prefix.contains(_Event.reopen)) {
      continue;
    }
    yield* _orders([...remaining]..remove(event), [...prefix, event]);
  }
}

Future<void> _exercise(
  WidgetTester tester,
  List<_Event> order,
  bool reject,
) async {
  final s = await DraftSession.create(tester);
  String? thread;
  var unsent = '';
  var reopened = false;
  const thirdThread = 'NEW_THREAD_3';

  void check(String step) {
    expect(
      tester.widget<Composer>(find.byType(Composer)).thread,
      thread,
      reason: step,
    );
    expect(s.text, unsent, reason: step);
    for (final key in [null, voiceThread, typedThread, thirdThread]) {
      expect(s.saved(key), key == thread ? unsent : '', reason: '$step at $key');
    }
  }

  await s.open();
  check('open');
  await s.type(' first ');
  unsent = ' first ';
  check('type');
  await s.startVoice();
  check('voice request');
  await s.finishVoice();
  check('finish');
  await s.send('first', null);
  check('typed request');

  for (final event in order) {
    switch (event) {
      case _Event.voice:
        await s.voiceReply();
        if (!reopened) thread = voiceThread;
      case _Event.typed:
        await s.typedReply(reject: reject);
        if (!reject) {
          if (!reopened) thread = typedThread;
          if (unsent == ' first ') unsent = '';
        }
      case _Event.edit:
        await s.type('second');
        unsent = 'second';
      case _Event.reopen:
        await s.open(thread);
        reopened = true;
    }
    check(event.name);
  }

  await s.send('second', thread);
  await tester.pumpAndSettle();
  thread ??= thirdThread;
  unsent = '';
  check('second success');
}

void main() {
  for (final order in [
    ..._orders([_Event.voice, _Event.typed, _Event.edit]),
    ..._orders(_Event.values),
  ]) {
    for (final reject in [false, true]) {
      testWidgets(
        'draft ${order.map((e) => e.name).join('/')} reject=$reject',
        (tester) => _exercise(tester, order, reject),
      );
    }
  }
}
