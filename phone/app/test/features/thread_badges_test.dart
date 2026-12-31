import 'package:dori_dock/core/chat_models.dart';
import 'package:dori_dock/core/theme/dock_theme.dart';
import 'package:dori_dock/features/thread/thread_screen.dart';
import 'package:dori_dock/features/threads/thread_widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/fake_chat_api_client.dart';

Map<String, dynamic> _threadJson({
  String id = 'th_1',
  String? customStatusLabel,
  String? customStatusColor,
  List<String> labels = const [],
  String? slackSenderName,
  String? slackChannelName,
  bool slackOwnerMention = false,
  bool slackLinked = false,
  int openTodoCount = 0,
}) => <String, dynamic>{
  'id': id,
  'title': 'Answer the deploy question',
  'displayTitle': 'Answer the deploy question',
  'status': 'waiting',
  'createdAt': '2026-12-25T20:00:00Z',
  'updatedAt': '2026-12-25T21:00:00Z',
  'finishedAt': null,
  'lastSeenAt': null,
  'laneKey': null,
  'laneStatus': null,
  'unseenDone': false,
  'customStatus': customStatusLabel == null ? null : 'st_1',
  'customStatusLabel': customStatusLabel,
  'customStatusColor': customStatusColor,
  'labels': labels,
  'slackSenderName': slackSenderName,
  'slackChannelName': slackChannelName,
  'slackOwnerMention': slackOwnerMention,
  'slackLinked': slackLinked,
  'openTodoCount': openTodoCount,
};

final _slackThread = _threadJson(
  customStatusLabel: 'Blocked',
  customStatusColor: 'purple',
  labels: ['bug', 'ui'],
  slackSenderName: 'Mina',
  slackChannelName: '#general',
  slackOwnerMention: true,
  slackLinked: true,
  openTodoCount: 2,
);

Future<void> _pumpRow(WidgetTester tester, Map<String, dynamic> json) {
  return tester.pumpWidget(
    MaterialApp(
      theme: DockTheme.light(),
      home: Scaffold(
        body: ThreadRowTile(
          thread: ChatThread.fromJson(json),
          onTap: () {},
          now: DateTime.utc(2026, 12, 25, 21, 30),
        ),
      ),
    ),
  );
}

Color _dotColor(WidgetTester tester, Key key) =>
    (tester.widget<Container>(find.byKey(key)).decoration! as BoxDecoration)
        .color!;

void main() {
  testWidgets('a Slack row shows its sender, badges, labels and to-dos', (
    tester,
  ) async {
    await _pumpRow(tester, _slackThread);

    expect(find.byKey(const Key('thread_slack_badge_th_1')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('thread_owner_mention_th_1')),
        matching: find.text('@you'),
      ),
      findsOneWidget,
    );
    expect(find.text('Mina · #general'), findsOneWidget);
    expect(find.text('Slack linked'), findsOneWidget);
    expect(find.text('bug'), findsOneWidget);
    expect(find.text('ui'), findsOneWidget);
    expect(find.text('2 to-dos'), findsOneWidget);
    expect(
      tester
          .widget<Semantics>(
            find
                .descendant(
                  of: find.byKey(const Key('thread_todo_badge_th_1')),
                  matching: find.byType(Semantics),
                )
                .first,
          )
          .properties
          .label,
      '2 open to-dos',
    );

    expect(
      tester.widget<Text>(find.byKey(const Key('thread_status_text_th_1'))).data,
      'Blocked',
    );
    expect(
      _dotColor(tester, const Key('thread_status_dot_th_1')),
      DockColors.light.customStatus,
    );
  });

  testWidgets('a plain row shows none of the Slack details', (tester) async {
    await _pumpRow(tester, _threadJson());

    expect(find.byKey(const Key('thread_slack_badge_th_1')), findsNothing);
    expect(find.byKey(const Key('thread_owner_mention_th_1')), findsNothing);
    expect(find.byKey(const Key('thread_slack_subtitle_th_1')), findsNothing);
    expect(find.byKey(const Key('thread_todo_badge_th_1')), findsNothing);
    expect(find.byKey(const Key('thread_labels_th_1')), findsNothing);
    expect(find.byKey(const Key('thread_slack_linked_th_1')), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const Key('thread_status_text_th_1'))).data,
      'Waiting',
    );
    expect(
      _dotColor(tester, const Key('thread_status_dot_th_1')),
      DockColors.light.waiting,
    );
  });

  testWidgets('one open to-do reads in the singular', (tester) async {
    await _pumpRow(
      tester,
      _threadJson(slackChannelName: 'DM', openTodoCount: 1),
    );

    expect(find.text('1 to-do'), findsOneWidget);
    expect(find.text('DM'), findsOneWidget);
  });

  test('custom status colors fall back to purple', () {
    const colors = DockColors.light;
    expect(colors.customStatusTint('purple'), colors.customStatus);
    expect(colors.customStatusTint(null), colors.customStatus);
    expect(colors.customStatusTint('chartreuse'), colors.customStatus);
    expect(colors.customStatusTint('#112233'), const Color(0xFF112233));
    expect(colors.customStatusTint('teal'), colors.ownerMention);
  });

  testWidgets('the thread header shows the custom status and Slack details', (
    tester,
  ) async {
    final client = await FakeChatApiClient.create(
      threadsByProfile: <String, List<Map<String, dynamic>>>{
        'work': <Map<String, dynamic>>[_slackThread],
      },
    );
    addTearDown(client.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: DockTheme.light(),
        home: ThreadScreen(
          apiClient: client,
          profile: 'work',
          profileName: 'Work Dori',
          threadId: 'th_1',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      tester.widget<Text>(find.byKey(const Key('thread_header_status_text'))).data,
      'Blocked',
    );
    expect(
      _dotColor(tester, const Key('thread_header_status_dot')),
      DockColors.light.customStatus,
    );
    final badges = find.byKey(const Key('thread_header_badges'));
    for (final text in [
      'Slack',
      '@you',
      'Mina · #general',
      '2 to-dos',
      'Slack linked',
      'bug',
      'ui',
    ]) {
      expect(
        find.descendant(of: badges, matching: find.text(text)),
        findsOneWidget,
        reason: text,
      );
    }
    // The badge line fits inside the header below the title.
    final header = tester.getRect(find.byType(AppBar));
    expect(tester.getRect(badges).bottom, lessThanOrEqualTo(header.bottom));
  });
}
