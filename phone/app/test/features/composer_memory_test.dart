import 'package:dori_dock/core/api_client.dart';
import 'package:dori_dock/features/composer/composer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/draft_session.dart';
import '../helpers/fake_speech.dart';

void main() {
  final field = find.byKey(const Key('composer_text_field'));
  final send = find.byKey(const Key('composer_send_button'));

  testWidgets('drafts survive navigation and profile switches but not restart',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'dori_dock.view.work': 'done',
      'dori_dock.draft.work.new': 'abandoned',
      'dori_dock.draft.personal.A': 'old reply',
      'dori_dock.drafts.v1': '{"pending":[{"text":"do not send"}]}',
    });
    final prefs = await SharedPreferences.getInstance();
    var client = DraftClient(prefs);
    addTearDown(client.dispose);
    await client.settingsStore.removeLegacyDrafts();
    expect(prefs.getKeys(), {'dori_dock.view.work'});
    expect(prefs.getString('dori_dock.view.work'), 'done');
    expect(client.sends, isEmpty);
    String text() => tester.widget<TextField>(field).controller!.text;
    Future<void> open(String profile, String? thread) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Composer(
            key: ValueKey(thread),
            apiClient: client,
            profile: profile,
            thread: thread,
            speechInput: FakeSpeechInput(),
            onSent: (_) {},
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    await open('work', 'A');
    await tester.enterText(field, 'reply');
    await open('personal', 'A');
    expect(text(), isEmpty);
    await tester.enterText(field, 'private');
    await open('work', null);
    expect(text(), isEmpty);
    await tester.enterText(field, 'start');
    await open('personal', 'A');
    expect(text(), 'private');
    await open('work', 'A');
    expect(text(), 'reply');
    await tester.tap(find.byKey(const Key('composer_discard_button')));
    await open('work', null);
    expect(text(), 'start');
    await open('work', 'A');
    expect(text(), isEmpty);

    await tester.pumpWidget(const SizedBox());
    client = DraftClient(prefs);
    addTearDown(client.dispose);
    await open('work', null);
    expect(text(), isEmpty);
    await open('personal', 'A');
    expect(text(), isEmpty);
    expect(client.sends, isEmpty);
    expect(prefs.getKeys(), {'dori_dock.view.work'});
  });

  testWidgets('leaving offline cancels retry and restores an editable draft',
      (tester) async {
    final s = await DraftSession.create(tester);
    await s.open('A');
    await s.type('original');
    s.client.nextSendError = const BridgeNetworkException('Offline');
    await s.send('original', 'A');
    expect(find.byKey(const Key('composer_waiting_text')), findsOneWidget);
    await s.open('A');
    s.client.connectionBus.add(null);
    await tester.pump();
    expect(s.client.sends, hasLength(1));
    expect(s.text, 'original');
    expect(tester.widget<TextField>(field).enabled, isTrue);
    await s.type('edited');
    await tester.tap(send);
    await s.typedReply();
    expect(s.client.sends.last.params['text'], 'edited');
    expect(s.text, isEmpty);
  });
}
