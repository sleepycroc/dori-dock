import 'package:dori_dock/core/identity.dart';
import 'package:dori_dock/core/settings_store.dart';
import 'package:dori_dock/core/theme/dock_theme.dart';
import 'package:dori_dock/features/composer/composer.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_chat_api_client.dart';
import '../helpers/fake_speech.dart';

Widget _composer(
  FakeChatApiClient client, {
  String profile = 'work',
  String? thread,
  void Function(String threadId)? onSent,
}) => MaterialApp(
  theme: DockTheme.light(),
  home: Scaffold(
    body: Align(
      alignment: Alignment.bottomCenter,
      child: Composer(
        profile: profile,
        thread: thread,
        apiClient: client,
        speechInput: FakeSpeechInput(),
        onSent: onSent ?? (_) {},
      ),
    ),
  ),
);

final _field = find.byKey(const Key('composer_text_field'));

String _fieldText(WidgetTester tester) =>
    tester.widget<TextField>(_field).controller!.text;

Future<void> _leave(WidgetTester tester) =>
    tester.pumpWidget(const MaterialApp(home: SizedBox()));

void main() {
  testWidgets('each conversation keeps its own unsent text', (tester) async {
    final client = await FakeChatApiClient.create();
    addTearDown(client.dispose);
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(_composer(client, thread: 'th_1'));
    await tester.enterText(_field, 'half a thought');
    await tester.pump();
    expect(prefs.getString('dori_dock.draft.work.th_1'), 'half a thought');

    await _leave(tester);
    await tester.pumpWidget(_composer(client, thread: 'th_2'));
    expect(_fieldText(tester), isEmpty);
    await tester.enterText(_field, 'a new question');
    await tester.pump();

    await _leave(tester);
    await tester.pumpWidget(_composer(client));
    expect(_fieldText(tester), isEmpty);
    await tester.enterText(_field, 'start something');
    await tester.pump();
    expect(prefs.getString('dori_dock.draft.work.new'), 'start something');

    await _leave(tester);
    await tester.pumpWidget(_composer(client, thread: 'th_1'));
    expect(_fieldText(tester), 'half a thought');
    // The send button reads the restored text as a draft.
    expect(
      tester
          .widget<IconButton>(find.byKey(const Key('composer_send_button')))
          .onPressed,
      isNotNull,
    );

    await _leave(tester);
    await tester.pumpWidget(_composer(client));
    expect(_fieldText(tester), 'start something');
  });

  testWidgets('a saved draft survives a restart', (tester) async {
    // Preferences as a previous run of the app left them.
    SharedPreferences.setMockInitialValues(<String, Object>{
      'dori_dock.draft.work.th_1': 'written before the restart',
    });
    final client = FakeChatApiClient(
      secureStore: InMemorySecureStore(),
      settingsStore: AppSettingsStore(await SharedPreferences.getInstance()),
    );
    addTearDown(client.dispose);

    await tester.pumpWidget(_composer(client, thread: 'th_1'));
    expect(_fieldText(tester), 'written before the restart');
  });

  testWidgets('switching profiles shows that profile\'s draft', (tester) async {
    final client = await FakeChatApiClient.create();
    addTearDown(client.dispose);

    await tester.pumpWidget(_composer(client, thread: 'th_1'));
    await tester.enterText(_field, 'for work');
    await tester.pump();

    await tester.pumpWidget(
      _composer(client, profile: 'personal', thread: 'th_1'),
    );
    expect(_fieldText(tester), isEmpty);
    await tester.enterText(_field, 'for me');
    await tester.pump();

    await tester.pumpWidget(_composer(client, thread: 'th_1'));
    expect(_fieldText(tester), 'for work');
  });

  testWidgets('sending or discarding clears the draft', (tester) async {
    final client = await FakeChatApiClient.create();
    addTearDown(client.dispose);
    final prefs = await SharedPreferences.getInstance();

    String? sentTo;
    await tester.pumpWidget(_composer(client, onSent: (id) => sentTo = id));
    await tester.enterText(_field, 'please start');
    await tester.pump();
    await tester.tap(find.byKey(const Key('composer_send_button')));
    await tester.pumpAndSettle();
    expect(sentTo, isNotNull);
    expect(prefs.containsKey('dori_dock.draft.work.new'), isFalse);
    expect(prefs.containsKey('dori_dock.draft.work.$sentTo'), isFalse);

    await _leave(tester);
    await tester.pumpWidget(_composer(client));
    expect(_fieldText(tester), isEmpty);

    await tester.pumpWidget(_composer(client, thread: 'th_1'));
    await tester.enterText(_field, 'never mind');
    await tester.pump();
    expect(prefs.getString('dori_dock.draft.work.th_1'), 'never mind');
    await tester.tap(find.byKey(const Key('composer_discard_button')));
    await tester.pumpAndSettle();
    expect(prefs.containsKey('dori_dock.draft.work.th_1'), isFalse);
  });

  testWidgets('a failed send keeps the draft', (tester) async {
    final client = await FakeChatApiClient.create();
    addTearDown(client.dispose);
    final prefs = await SharedPreferences.getInstance();
    client.nextSendError = Exception('rejected');

    await tester.pumpWidget(_composer(client, thread: 'th_1'));
    await tester.enterText(_field, 'try again later');
    await tester.pump();
    await tester.tap(find.byKey(const Key('composer_send_button')));
    await tester.pumpAndSettle();

    expect(prefs.getString('dori_dock.draft.work.th_1'), 'try again later');
  });
}
