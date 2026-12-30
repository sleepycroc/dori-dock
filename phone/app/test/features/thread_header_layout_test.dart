import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dori_dock/core/theme/dock_theme.dart';
import 'package:dori_dock/features/voice/voice_thread_session_screen.dart';

import '../helpers/fake_chat_api_client.dart';
import '../helpers/fake_speech.dart';

void main() {
  testWidgets(
    'a 27-character title is not truncated at 390pt beside the voice button',
    (tester) async {
      tester.view.physicalSize = const Size(390 * 3, 844 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      const title = 'Fix the login bug on iPhone';
      expect(title.length, 27);
      final client = await FakeChatApiClient.create(
        threadsByProfile: <String, List<Map<String, dynamic>>>{
          'qa': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'th_1',
              'title': title,
              'displayTitle': title,
              'status': 'working',
              'createdAt': '2026-12-25T08:00:00Z',
              'updatedAt': '2026-12-25T09:00:00Z',
              'finishedAt': null,
              'lastSeenAt': null,
              'laneKey': null,
              'laneStatus': null,
              'unseenDone': false,
            },
          ],
        },
      );
      addTearDown(client.dispose);

      await tester.pumpWidget(
        MaterialApp(theme: DockTheme.light(), home: const Scaffold()),
      );
      // Pushed like the app does, so the header also holds a back button.
      tester
          .state<NavigatorState>(find.byType(Navigator))
          .push(
            MaterialPageRoute<void>(
              builder: (_) => VoiceThreadSessionScreen(
                apiClient: client,
                profile: 'qa',
                profileName: 'QA Dori',
                threadId: 'th_1',
                speechInput: FakeSpeechInput(),
                speechOutput: FakeSpeechOutput(),
              ),
            ),
          );
      await tester.pumpAndSettle();

      final titleFinder = find.byKey(const Key('thread_header_title'));
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: titleFinder, matching: find.byType(RichText)),
      );
      expect(paragraph.text.toPlainText(), title);
      expect(paragraph.didExceedMaxLines, isFalse);

      final voice = find.byKey(const Key('thread_header_voice_button'));
      expect(find.byTooltip('Conversation'), findsOneWidget);
      expect(find.text('Conversation'), findsNothing);
      final voiceRect = tester.getRect(voice);
      expect(voiceRect.width, greaterThanOrEqualTo(44));
      expect(voiceRect.height, greaterThanOrEqualTo(44));
      expect(tester.getRect(titleFinder).right, lessThanOrEqualTo(voiceRect.left));

      // Status reads as the Mac's dot and text beside the Dori name.
      expect(find.text('QA Dori'), findsWidgets);
      expect(
        tester.widget<Text>(find.byKey(const Key('thread_header_status_text'))).data,
        'Working',
      );
      final dot = find.byKey(const Key('thread_header_status_dot'));
      expect(tester.getSize(dot), const Size(8, 8));
      expect(
        (tester.widget<Container>(dot).decoration! as BoxDecoration).color,
        DockColors.light.working,
      );
    },
  );
}
