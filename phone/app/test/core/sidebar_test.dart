import 'dart:convert';
import 'dart:io';

import 'package:dori_dock/core/api_client.dart';
import 'package:dori_dock/core/chat_models.dart';
import 'package:dori_dock/core/identity.dart';
import 'package:dori_dock/core/settings_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> fixture(String name) =>
    jsonDecode(File('../proto/fixtures/$name.json').readAsStringSync())
        as Map<String, dynamic>;

class _SidebarClient extends BridgeApiClient {
  _SidebarClient(SharedPreferences prefs)
    : super(
        secureStore: InMemorySecureStore(),
        settingsStore: AppSettingsStore(prefs),
      );

  @override
  Future<Map<String, dynamic>> callChat(
    String method,
    Map<String, dynamic> params,
  ) async {
    expect(method, 'views.list');
    expect(params, fixture('chat-views-list-params'));
    return fixture('chat-views-list-result');
  }
}

void main() {
  test('viewsList preserves ordered groups and shared membership', () async {
    SharedPreferences.setMockInitialValues({});
    final client = _SidebarClient(await SharedPreferences.getInstance());
    addTearDown(client.dispose);

    final views = await client.viewsList(profile: 'work');
    expect(views.map((view) => view.id), ['main', 'teams', 'done']);
    expect(views.first.builtin, isTrue);
    expect(views.first.groups.single.title, isNull);
    expect(views.first.groups.single.threadIds, ['B', 'A']);
    expect(views[1].builtin, isFalse);
    expect(views[1].name, 'Teams');
    expect(views[1].groups.map((group) => group.id), ['design', 'dev']);
    expect(views[1].groups.first.threadIds, ['A']);
    expect(views[1].groups.last.threadIds, ['B', 'A']);
    expect(views.last.groups, isEmpty);
  });

  test('Slack detail retains sidebar fields through cache serialization', () {
    final detail = ChatThreadDetail.fromJson(
      fixture('chat-threads-get-result.slack'),
    );
    expect(detail.messages.single.isRequester, isTrue);
    final row = ChatThread.fromJson(detail.thread.toJson());
    expect(row.placement, 'main');
    expect(row.source, 'slack');
    expect(row.slackSenderName, 'Sam');
    expect(row.slackChannelName, '#dev');
    expect(row.slackOwnerMention, isTrue);
    expect(row.slackLinked, isTrue);
    expect(row.openTodoCount, 2);
    expect(row.customStatus, 'review');
    expect(row.customStatusLabel, 'In review');
    expect(row.customStatusColor, 'purple');
    expect(row.labels, ['channel:dev', 'source:slack']);
  });

  test('legacy rows have no badges or labels', () {
    final rows = fixture('chat-threads-list-result')['threads'] as List;
    final row = ChatThread.fromJson(rows.first as Map<String, dynamic>);
    expect(row.slackOwnerMention, isFalse);
    expect(row.slackLinked, isFalse);
    expect(row.openTodoCount, 0);
    expect(row.customStatusLabel, isNull);
    expect(row.labels, isEmpty);
  });
}
