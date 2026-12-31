import 'package:dori_dock/core/theme/dock_theme.dart';
import 'package:dori_dock/features/thread/thread_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/fake_chat_api_client.dart';

Map<String, dynamic> _message(
  String id,
  String role,
  String source,
  String text,
) => <String, dynamic>{
  'id': id,
  'role': role,
  'source': source,
  'createdAt': '2026-12-25T09:0${id.length % 10}:00Z',
  'laneKey': null,
  'segments': <Map<String, dynamic>>[
    <String, dynamic>{'type': 'text', 'text': text},
  ],
  'evidence': <Map<String, dynamic>>[],
};

Future<FakeChatApiClient> _client({required bool ownerMention}) {
  return FakeChatApiClient.create(
    threadsByProfile: <String, List<Map<String, dynamic>>>{
      'work': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': 'th_slack',
          'title': 'Deploy question',
          'displayTitle': 'Deploy question',
          'status': 'waiting',
          'createdAt': '2026-12-25T09:00:00Z',
          'updatedAt': '2026-12-25T09:05:00Z',
          'finishedAt': null,
          'lastSeenAt': null,
          'laneKey': null,
          'laneStatus': null,
          'unseenDone': false,
          'source': 'slack',
          'slackSenderName': 'Mina',
          'slackChannelName': '#deploys',
          'slackOwnerMention': ownerMention,
        },
      ],
    },
    messagesByThread: <String, List<Map<String, dynamic>>>{
      'th_slack': <Map<String, dynamic>>[
        _message('m_ask', 'requester', 'slack', 'Can we ship today?'),
        _message('m_answer', 'dori', 'slack', 'Yes, after the checks.'),
        _message('m_note', 'system', 'slack', 'Also the hotfix?'),
        _message('m_again', 'requester', 'slack', 'Any update?'),
      ],
    },
  );
}

Future<void> _pump(WidgetTester tester, FakeChatApiClient client) async {
  tester.view.physicalSize = const Size(390 * 3, 1400 * 3);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: DockTheme.light(),
      home: ThreadScreen(
        apiClient: client,
        profile: 'work',
        profileName: 'Work Dori',
        threadId: 'th_slack',
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Slack questions show as indigo bubbles on the left with the '
      'sender name', (tester) async {
    final client = await _client(ownerMention: false);
    addTearDown(client.dispose);
    await _pump(tester, client);

    for (final id in ['m_ask', 'm_note', 'm_again']) {
      final bubble = find.byKey(Key('message_requester_$id'));
      expect(bubble, findsOneWidget, reason: id);
      expect(
        find.descendant(of: bubble, matching: find.text('Mina')),
        findsOneWidget,
        reason: id,
      );
      expect(
        find.descendant(of: bubble, matching: find.text('Slack')),
        findsOneWidget,
      );
      // Left-aligned like the Mac's requester bubble.
      expect(tester.getRect(bubble).left, lessThan(30));

      expect(
        find.descendant(
          of: bubble,
          matching: find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).color ==
                    DockColors.light.slack.withValues(alpha: 0.08) &&
                (w.decoration as BoxDecoration).borderRadius ==
                    BorderRadius.circular(
                      DockMetrics.slackRequesterBubbleRadius,
                    ),
          ),
        ),
        findsOneWidget,
        reason: id,
      );
    }
    expect(find.text('Owner mention'), findsNothing);

    // Dori's Slack answer stays Dori's bubble, marked as sent to Slack.
    final answer = find.byKey(const Key('message_dori_m_answer'));
    expect(answer, findsOneWidget);
    expect(
      find.descendant(of: answer, matching: find.text('Sent to Slack')),
      findsOneWidget,
    );
  });

  testWidgets('the latest Slack question carries the owner mention', (
    tester,
  ) async {
    final client = await _client(ownerMention: true);
    addTearDown(client.dispose);
    await _pump(tester, client);

    expect(find.text('Owner mention'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const Key('message_requester_m_again')),
        matching: find.text('Owner mention'),
      ),
      findsOneWidget,
    );
  });
}
