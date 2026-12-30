import 'package:dori_dock/core/identity.dart';
import 'package:dori_dock/core/settings_store.dart';
import 'package:dori_dock/core/theme/dock_theme.dart';
import 'package:dori_dock/features/threads/thread_widgets.dart';
import 'package:dori_dock/features/threads/threads_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_chat_api_client.dart';

class _ProfilesClient extends FakeChatApiClient {
  _ProfilesClient(AppSettingsStore store)
    : super(secureStore: InMemorySecureStore(), settingsStore: store);

  @override
  Future<Map<String, dynamic>> callChat(
    String method,
    Map<String, dynamic> params,
  ) async {
    if (method != 'views.list') return super.callChat(method, params);
    return {
      'views': [
        for (final id in ['main', 'working', 'done'])
          {'id': id, 'name': id, 'builtin': true, 'groups': []},
      ],
    };
  }
}

void main() {
  testWidgets('refresh restores the saved view of the replacement profile', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'dori_dock.view.personal': 'done'});
    final store = AppSettingsStore(await SharedPreferences.getInstance());
    final client = _ProfilesClient(store);
    addTearDown(client.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: DockTheme.light(),
        home: ThreadsScreen(apiClient: client),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('threads_view_working')));
    await tester.pumpAndSettle();
    expect(store.loadSelectedView('work'), 'working');

    client.profiles.removeWhere((profile) => profile['id'] == 'work');
    final refresh = tester.widget<RefreshIndicator>(find.byType(RefreshIndicator));
    await refresh.onRefresh();
    await tester.pumpAndSettle();

    expect(find.text('Personal Dori'), findsOneWidget);
    final switcher = tester.widget<ThreadViewSwitcher>(
      find.byType(ThreadViewSwitcher),
    );
    expect(switcher.selectedViewId, 'done');
    await tester.tap(find.byKey(const Key('threads_view_main')));
    await tester.pumpAndSettle();
    expect(store.loadSelectedView('personal'), 'main');
    expect(store.loadSelectedView('work'), 'working');
  });
}
