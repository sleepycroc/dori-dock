import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dori_dock/features/thread/thread_screen.dart';

import '../helpers/fake_chat_api_client.dart';

void main() {
  for (final (profile, name, initial) in const [
    ('qa', 'QA Dori', 'Q'),
    ('mine', 'My Dori', 'M'),
  ]) {
    testWidgets(
      'Dori messages carry the profile name "$name" and its initial',
      (tester) async {
        final client = await FakeChatApiClient.create(
          threadsByProfile: <String, List<Map<String, dynamic>>>{
            profile: <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'th_1',
                'title': 'Check the release',
                'displayTitle': 'Check the release',
                'status': 'done',
                'createdAt': '2026-12-25T08:00:00Z',
                'updatedAt': '2026-12-25T09:00:00Z',
                'finishedAt': '2026-12-25T09:00:00Z',
                'lastSeenAt': null,
                'laneKey': null,
                'laneStatus': null,
                'unseenDone': false,
              },
            ],
          },
          messagesByThread: <String, List<Map<String, dynamic>>>{
            'th_1': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'm_dori',
                'role': 'dori',
                'source': 'cli',
                'createdAt': '2026-12-25T09:00:00Z',
                'laneKey': null,
                'segments': <Map<String, dynamic>>[
                  <String, dynamic>{'type': 'text', 'text': 'Release checked.'},
                ],
                'evidence': const <Map<String, dynamic>>[],
              },
            ],
          },
        );
        addTearDown(client.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: ThreadScreen(
              apiClient: client,
              profile: profile,
              profileName: name,
              threadId: 'th_1',
            ),
          ),
        );
        await tester.pumpAndSettle();

        Finder inBubble(Finder matching) => find.descendant(
          of: find.byKey(const Key('message_dori_m_dori')),
          matching: matching,
        );
        expect(inBubble(find.text(name)), findsOneWidget);
        expect(inBubble(find.text(initial)), findsOneWidget);
        expect(inBubble(find.text('Dori')), findsNothing);
        expect(inBubble(find.text('D')), findsNothing);
      },
    );
  }
}
