import 'dart:async';

import 'package:dori_dock/core/api_client.dart';
import 'package:dori_dock/core/identity.dart';
import 'package:dori_dock/core/settings_store.dart';
import 'package:dori_dock/features/composer/composer_draft.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_chat_api_client.dart';

enum _Event { type, voice, success, failure, lateVoice, second, reopen }

Iterable<List<_Event>> _orders([List<_Event> prefix = const []]) sync* {
  if (prefix.isNotEmpty) yield prefix;
  if (prefix.length == 5) return;
  for (final event in _Event.values) {
    if (!prefix.contains(event)) yield* _orders([...prefix, event]);
  }
}

class _Client extends FakeChatApiClient {
  _Client(AppSettingsStore store)
    : super(secureStore: InMemorySecureStore(), settingsStore: store);

  Completer<void>? gate;

  @override
  Future<Map<String, dynamic>> callChat(
    String method,
    Map<String, dynamic> params,
  ) async {
    await gate?.future;
    return super.callChat(method, params);
  }
}

const _rejection = BridgeApiException(
  code: 'bad_request',
  statusCode: 400,
  message: 'Rejected',
);

Future<void> _exercise(List<_Event> order, {required bool overlap}) async {
  SharedPreferences.setMockInitialValues({});
  final prefs = await SharedPreferences.getInstance();
  final client = _Client(AppSettingsStore(prefs));
  ComposerDraftController open(String? thread) => ComposerDraftController(
    apiClient: client,
    profile: 'work',
    thread: thread,
  );

  var draft = open(null);
  var unsent = '';
  final sent = <String>{};
  Future<void>? delivery;
  try {
    for (final (index, event) in order.indexed) {
      final trace = '${order.take(index + 1)} (overlap: $overlap)';
      switch (event) {
        case _Event.type:
        case _Event.second:
          // An explicit replacement supersedes the previous field contents.
          unsent = event == _Event.type ? 'follow up' : 'second';
          sent.remove(unsent);
          draft.updateTextFromKeyboard(unsent);
        case _Event.voice:
        case _Event.lateVoice:
          await draft.retarget((
            profile: 'work',
            thread: event == _Event.voice ? 'voice' : 'late',
          ));
        case _Event.success:
        case _Event.failure:
          if (unsent.isEmpty) break;
          if (event == _Event.failure) client.nextSendError = _rejection;
          delivery ??= draft.submit().then<void>((_) {});
          client.gate?.complete();
          client.gate = null;
          if (event == _Event.failure) {
            await expectLater(delivery, throwsA(isA<BridgeApiException>()));
          } else {
            await delivery;
            sent.add(unsent);
            unsent = '';
          }
          delivery = null;
        case _Event.reopen:
          draft.dispose();
          draft = open(draft.thread);
      }

      expect(draft.text, unsent, reason: trace);
      expect(draft.store.read(draft.key), draft.text, reason: trace);
      final saved = [
        for (final key in prefs.getKeys())
          if (key.startsWith('dori_dock.draft.')) prefs.getString(key),
      ];
      expect(saved.where(sent.contains), isEmpty, reason: trace);
      expect(saved, [if (unsent.isNotEmpty) unsent], reason: trace);

      // Also dispatch before intervening handoffs or navigation, not only
      // immediately before the result. A busy field cannot be edited.
      if (!overlap || delivery != null || unsent.isEmpty) continue;
      final next = order
          .skip(index + 1)
          .where(
            (e) =>
                e != _Event.voice &&
                e != _Event.lateVoice &&
                e != _Event.reopen,
          );
      if (next.isNotEmpty &&
          (next.first == _Event.success || next.first == _Event.failure)) {
        client.gate = Completer<void>();
        delivery = draft.submit().then<void>((_) {});
      }
    }
  } finally {
    client.dispose();
  }
}

void main() {
  test('a conflicting handoff preserves both drafts', () async {
    final client = await FakeChatApiClient.create();
    addTearDown(client.dispose);
    final voice = ComposerDraftController(
      apiClient: client,
      profile: 'work',
      thread: 'voice',
    );
    voice.updateTextFromKeyboard('existing');
    final draft = ComposerDraftController(apiClient: client, profile: 'work');
    draft.updateTextFromKeyboard('for New');
    await draft.retarget((profile: 'work', thread: 'voice'));
    expect(draft.text, 'existing');
    draft.updateTextFromKeyboard('edited');
    expect(client.settingsStore.loadDraft('work', 'voice'), 'edited');
    expect(client.settingsStore.loadDraft('work', null), 'for New');
  });

  test('only unsent text survives every order through length 5', () async {
    var count = 0;
    for (final order in _orders()) {
      await _exercise(order, overlap: false);
      await _exercise(order, overlap: true);
      count++;
    }
    expect(count, 3619);
  });
}
