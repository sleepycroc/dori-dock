import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dori_dock/core/theme/dock_theme.dart';
import 'package:dori_dock/features/composer/composer.dart';
import 'package:dori_dock/features/voice/voice_conversation_controller.dart';

import '../helpers/fake_chat_api_client.dart';
import '../helpers/fake_speech.dart';

const _attach = Key('composer_attach_button');
const _mic = Key('composer_mic_button');
const _voice = Key('composer_voice_mode_button');
const _more = Key('composer_more_button');
const _field = Key('composer_text_field');

void main() {
  testWidgets(
    'typing folds attach, dictate and voice mode into one menu so the text gets the width',
    (tester) async {
      final client = await FakeChatApiClient.create();
      addTearDown(client.dispose);
      final voice = VoiceConversationController(
        speechInput: FakeSpeechInput(),
        speechOutput: FakeSpeechOutput(),
        sendVoiceMessage:
            ({required text, required threadId, required idempotencyKey}) =>
                throw StateError('no voice turn is sent in this test'),
      );
      addTearDown(voice.dispose);
      var voiceToggles = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: DockTheme.light(),
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                width: 390,
                child: Composer(
                  profile: 'work',
                  thread: 'th_1',
                  apiClient: client,
                  speechInput: FakeSpeechInput(),
                  voiceController: voice,
                  onToggleVoiceConversation: () => voiceToggles += 1,
                  onSent: (_) {},
                ),
              ),
            ),
          ),
        ),
      );

      // Empty and unfocused: the three leading buttons sit in the capsule.
      expect(find.byKey(_attach), findsOneWidget);
      expect(find.byKey(_mic), findsOneWidget);
      expect(find.byKey(_voice), findsOneWidget);
      expect(find.byKey(_more), findsNothing);
      final emptyWidth = tester.getSize(find.byKey(_field)).width;

      // Focus alone collapses them.
      await tester.tap(find.byKey(_field));
      await tester.pump();
      expect(find.byKey(_more), findsOneWidget);
      expect(find.byKey(_attach), findsNothing);

      await tester.enterText(find.byKey(_field), 'Reply to Work Dori');
      await tester.pump();
      expect(find.byKey(_attach), findsNothing);
      expect(find.byKey(_mic), findsNothing);
      expect(find.byKey(_voice), findsNothing);
      final moreSize = tester.getSize(find.byKey(_more));
      expect(moreSize.width, greaterThanOrEqualTo(DockMetrics.minTouchTarget));
      expect(moreSize.height, greaterThanOrEqualTo(DockMetrics.minTouchTarget));
      // Discard joins the row, yet the text still gains a button slot.
      expect(
        tester.getSize(find.byKey(_field)).width,
        greaterThanOrEqualTo(emptyWidth + DockMetrics.minTouchTarget),
      );

      // The menu keeps every action, its key and its label.
      await tester.tap(find.byKey(_more));
      await tester.pumpAndSettle();
      expect(find.byKey(_attach), findsOneWidget);
      expect(find.byKey(_mic), findsOneWidget);
      expect(find.text('Attach file'), findsOneWidget);
      expect(find.text('Dictate'), findsOneWidget);
      expect(find.text('Voice mode'), findsOneWidget);
      await tester.tap(find.byKey(_voice));
      await tester.pumpAndSettle();
      expect(voiceToggles, 1);
      expect(find.text('Voice mode'), findsNothing);

      await tester.tap(find.byKey(_more));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_attach));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('composer_pick_photo_option')), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      // Empty and unfocused again: the buttons come back.
      await tester.enterText(find.byKey(_field), '');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();
      expect(find.byKey(_more), findsNothing);
      expect(find.byKey(_attach), findsOneWidget);
    },
  );
}
