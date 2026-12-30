import 'package:dori_dock/core/identity.dart';
import 'package:dori_dock/core/settings_store.dart';
import 'package:dori_dock/core/theme/dock_theme.dart';
import 'package:dori_dock/features/threads/threads_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_chat_api_client.dart';

/// Serves `views.list` per profile, which the shared fake leaves empty.
class _ViewsClient extends FakeChatApiClient {
  _ViewsClient({
    required super.secureStore,
    required super.settingsStore,
    super.threadsByProfile,
    required this.viewsByProfile,
  });

  final Map<String, List<Map<String, dynamic>>> viewsByProfile;

  static Future<_ViewsClient> create({
    required Map<String, List<Map<String, dynamic>>> threadsByProfile,
    required Map<String, List<Map<String, dynamic>>> viewsByProfile,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    return _ViewsClient(
      secureStore: InMemorySecureStore(),
      settingsStore: AppSettingsStore(await SharedPreferences.getInstance()),
      threadsByProfile: threadsByProfile,
      viewsByProfile: viewsByProfile,
    );
  }

  @override
  Future<Map<String, dynamic>> callChat(
    String method,
    Map<String, dynamic> params,
  ) async {
    if (method != 'views.list') return super.callChat(method, params);
    calls.add(RecordedChatCall(method, Map<String, dynamic>.from(params)));
    return <String, dynamic>{
      'views': viewsByProfile[params['profile']] ?? <Map<String, dynamic>>[],
    };
  }
}

Map<String, dynamic> _thread(String id, String status) => <String, dynamic>{
  'id': id,
  'title': 'Thread $id',
  'displayTitle': 'Thread $id',
  'status': status,
  'createdAt': '2026-12-25T20:00:00Z',
  'updatedAt': '2026-12-25T21:00:00Z',
  'finishedAt': null,
  'lastSeenAt': null,
  'laneKey': null,
  'laneStatus': null,
  'unseenDone': false,
};

Map<String, dynamic> _view(
  String id,
  String name,
  List<(String, String?, List<String>)> groups,
) => <String, dynamic>{
  'id': id,
  'name': name,
  'builtin': id == 'main',
  'groups': <Map<String, dynamic>>[
    for (final (groupId, title, threadIds) in groups)
      <String, dynamic>{'id': groupId, 'title': title, 'threadIds': threadIds},
  ],
};

final _threads = <String, List<Map<String, dynamic>>>{
  'work': <Map<String, dynamic>>[
    _thread('a', 'working'),
    _thread('b', 'waiting'),
    _thread('c', 'done'),
  ],
};

final _views = <String, List<Map<String, dynamic>>>{
  'work': <Map<String, dynamic>>[
    _view('labels', 'By label', [
      ('bug', 'bug', ['a', 'c']),
      ('ui', 'ui', ['c']),
    ]),
    _view('main', 'Main', [
      ('main', null, ['a', 'b', 'c']),
    ]),
    _view('empty', 'Empty', []),
  ],
};

Widget _app(FakeChatApiClient client, {Key? key}) => MaterialApp(
  theme: DockTheme.light(),
  home: ThreadsScreen(key: key, apiClient: client),
);

List<String> _viewOrder(WidgetTester tester) => [
  for (final element in find
      .descendant(
        of: find.byKey(const Key('threads_view_switcher')),
        matching: find.byType(InkWell),
      )
      .evaluate())
    (element.widget.key! as ValueKey<String>).value,
];

void main() {
  testWidgets('lists the views in Mac order with counts and opens main first', (
    tester,
  ) async {
    final client = await _ViewsClient.create(
      threadsByProfile: _threads,
      viewsByProfile: _views,
    );
    addTearDown(client.dispose);

    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();

    expect(_viewOrder(tester), [
      'threads_view_labels',
      'threads_view_main',
      'threads_view_empty',
    ]);
    String count(String id) =>
        tester.widget<Text>(find.byKey(Key('threads_view_count_$id'))).data!;
    expect(count('labels'), '3');
    expect(count('main'), '3');
    expect(count('empty'), '0');

    // A group without a title takes the view's name.
    expect(find.text('Main (3)'), findsOneWidget);
    expect(find.byKey(const Key('threads_section_working')), findsNothing);
  });

  testWidgets(
    'selecting a view shows its groups and is restored for the profile',
    (tester) async {
      final client = await _ViewsClient.create(
        threadsByProfile: _threads,
        viewsByProfile: _views,
      );
      addTearDown(client.dispose);

      await tester.pumpWidget(_app(client));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('threads_view_labels')));
      await tester.pumpAndSettle();

      expect(find.text('bug (2)'), findsOneWidget);
      expect(find.text('ui (1)'), findsOneWidget);
      // A thread in two groups shows in each, and one in none is left out.
      expect(find.byKey(const Key('thread_tile_c')), findsNWidgets(2));
      expect(find.byKey(const Key('thread_tile_b')), findsNothing);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('dori_dock.view.work'), 'labels');

      // A fresh screen, as after a restart, opens the saved view.
      await tester.pumpWidget(_app(client, key: UniqueKey()));
      await tester.pumpAndSettle();
      expect(find.text('bug (2)'), findsOneWidget);

      await tester.tap(find.byKey(const Key('threads_view_empty')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('threads_view_no_threads')), findsOneWidget);
    },
  );

  testWidgets('a search shows its results in one section', (tester) async {
    final client = await _ViewsClient.create(
      threadsByProfile: _threads,
      viewsByProfile: _views,
    );
    addTearDown(client.dispose);

    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('threads_search_field')),
      'Thread b',
    );
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pumpAndSettle();

    expect(find.text('Search results (1)'), findsOneWidget);
    expect(find.byKey(const Key('thread_tile_b')), findsOneWidget);
  });

  testWidgets('a profile without views keeps the status grouping', (
    tester,
  ) async {
    final client = await _ViewsClient.create(
      threadsByProfile: _threads,
      viewsByProfile: <String, List<Map<String, dynamic>>>{},
    );
    addTearDown(client.dispose);

    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('threads_view_switcher')), findsNothing);
    expect(find.text('Working (1)'), findsOneWidget);
    expect(find.text('Waiting (1)'), findsOneWidget);
    expect(find.text('Done (1)'), findsOneWidget);
  });

  testWidgets('a bridge that cannot list views keeps the status grouping', (
    tester,
  ) async {
    final client = await FakeChatApiClient.create(threadsByProfile: _threads);
    addTearDown(client.dispose);

    await tester.pumpWidget(_app(client));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('threads_view_switcher')), findsNothing);
    expect(find.text('Working (1)'), findsOneWidget);
  });
}
