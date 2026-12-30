import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dori_dock/core/events.dart';
import 'package:dori_dock/features/threads/threads_screen.dart';

import '../helpers/fake_chat_api_client.dart';

Map<String, dynamic> _threadJson({
  required String id,
  required String displayTitle,
  required String status,
  bool unseenDone = false,
}) {
  return <String, dynamic>{
    'id': id,
    'title': displayTitle,
    'displayTitle': displayTitle,
    'status': status,
    'createdAt': '2026-12-25T20:00:00Z',
    'updatedAt': '2026-12-25T21:00:00Z',
    'finishedAt': status == 'done' ? '2026-12-25T21:00:00Z' : null,
    'lastSeenAt': null,
    'laneKey': null,
    'laneStatus': null,
    'unseenDone': unseenDone,
  };
}

void main() {
  testWidgets(
    'ThreadsScreen groups working, waiting, and done sections, renders unseenDone dot, filters on search, and switches Doris',
    (tester) async {
      final client = await FakeChatApiClient.create(
        threadsByProfile: <String, List<Map<String, dynamic>>>{
          'work': <Map<String, dynamic>>[
            _threadJson(
              id: 't_work',
              displayTitle: 'Implement the mobile bridge',
              status: 'working',
            ),
            _threadJson(
              id: 't_wait',
              displayTitle: 'Review permission copy',
              status: 'waiting',
            ),
            _threadJson(
              id: 't_done',
              displayTitle: 'Fix the login bug',
              status: 'done',
              unseenDone: true,
            ),
          ],
          'personal': <Map<String, dynamic>>[
            _threadJson(
              id: 't_personal',
              displayTitle: 'Weekend travel plans',
              status: 'done',
              unseenDone: false,
            ),
          ],
        },
      );
      addTearDown(client.dispose);

      String? openedProfile;
      String? openedThreadId;

      await tester.pumpWidget(
        MaterialApp(
          home: ThreadsScreen(
            apiClient: client,
            onOpenThread:
                (
                  _, {
                  required profile,
                  required profileName,
                  threadId,
                  initialTitle,
                }) async {
                  openedProfile = profile;
                  openedThreadId = threadId;
                },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Sections and thread titles are rendered.
      expect(find.text('Work Dori'), findsOneWidget);
      expect(find.text('Working (1)'), findsOneWidget);
      expect(find.text('Waiting (1)'), findsOneWidget);
      expect(find.text('Done (1)'), findsOneWidget);
      for (final (id, chip) in [
        ('t_work', 'Working'),
        ('t_wait', 'Waiting'),
        ('t_done', 'Done'),
      ]) {
        expect(
          find.descendant(
            of: find.byKey(Key('thread_tile_$id')),
            matching: find.text(chip),
          ),
          findsOneWidget,
        );
      }
      expect(find.text('Implement the mobile bridge'), findsOneWidget);
      expect(find.text('Review permission copy'), findsOneWidget);
      expect(find.text('Fix the login bug'), findsOneWidget);

      // Green dot appears only on unseenDone thread.
      expect(find.byKey(const Key('thread_unseen_dot_t_done')), findsOneWidget);
      expect(find.byKey(const Key('thread_unseen_dot_t_work')), findsNothing);

      // Search filters threads through threads.list query.
      await tester.enterText(
        find.byKey(const Key('threads_search_field')),
        'login',
      );
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pumpAndSettle();

      expect(find.text('Fix the login bug'), findsOneWidget);
      expect(find.text('Implement the mobile bridge'), findsNothing);
      expect(find.text('Review permission copy'), findsNothing);

      // Clearing search restores all sections.
      await tester.tap(find.byTooltip('Clear search'));
      await tester.pumpAndSettle();
      expect(find.text('Implement the mobile bridge'), findsOneWidget);

      // New conversation button opens null threadId on current profile.
      await tester.tap(find.byKey(const Key('threads_new_conversation_button')));
      await tester.pumpAndSettle();
      expect(openedProfile, 'work');
      expect(openedThreadId, isNull);

      // Switch Dori profile and verify persisted selection + reloaded threads.
      await tester.tap(find.byKey(const Key('dori_profile_switcher')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('dori_profile_item_personal')));
      await tester.pumpAndSettle();

      expect(find.text('Personal Dori'), findsOneWidget);
      expect(find.text('Weekend travel plans'), findsOneWidget);
      expect(find.text('Fix the login bug'), findsNothing);
      expect(client.settingsStore.loadSelectedProfile(), 'personal');

      // Live event updates list automatically.
      client.threadsByProfile['personal']!.add(
        _threadJson(
          id: 't_live',
          displayTitle: 'Live conversation',
          status: 'working',
        ),
      );
      client.emitEvent(
        const BridgeEvent(
          seq: 10,
          type: 'thread.changed',
          profile: 'personal',
          payload: <String, dynamic>{},
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Live conversation'), findsOneWidget);

      // thread.done moves the thread to Done with its unseen dot.
      client.threadsByProfile['personal']!.last
        ..['status'] = 'done'
        ..['unseenDone'] = true;
      client.emitEvent(
        const BridgeEvent(
          seq: 11,
          type: 'thread.done',
          profile: 'personal',
          payload: <String, dynamic>{},
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Done (2)'), findsOneWidget);
      expect(find.byKey(const Key('thread_unseen_dot_t_live')), findsOneWidget);

      // Pull to refresh fetches without any event.
      client.threadsByProfile['personal']!.add(
        _threadJson(
          id: 't_pulled',
          displayTitle: 'Pulled conversation',
          status: 'waiting',
        ),
      );
      await tester.fling(find.text('Done (2)'), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(find.text('Pulled conversation'), findsOneWidget);
    },
  );
}
