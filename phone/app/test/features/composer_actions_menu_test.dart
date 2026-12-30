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
const _capsule = Key('composer_capsule');

// A 390pt-wide phone with a notch, a home indicator and the keyboard up.
const _screen = Size(390, 844);
const _safeTop = 47.0;
const _safeBottom = 34.0;
const _keyboard = 336.0;
const _ratio = 3.0;

void main() {
  for (final (name, theme) in [
    ('light', DockTheme.light()),
    ('dark', DockTheme.dark()),
  ]) {
    testWidgets(
      'the actions menu opens above the capsule, clear of the typed text, in $name',
      (tester) async {
        tester.view
          ..devicePixelRatio = _ratio
          ..physicalSize = _screen * _ratio
          ..padding = const FakeViewPadding(
            top: _safeTop * _ratio,
            bottom: _safeBottom * _ratio,
          )
          ..viewInsets = const FakeViewPadding(bottom: _keyboard * _ratio);
        addTearDown(tester.view.reset);

        final client = await FakeChatApiClient.create();
        addTearDown(client.dispose);
        final voice = VoiceConversationController(
          speechInput: FakeSpeechInput(),
          speechOutput: FakeSpeechOutput(),
          sendVoiceMessage: ({
            required text,
            required threadId,
            required idempotencyKey,
          }) => throw StateError('no voice turn is sent in this test'),
        );
        addTearDown(voice.dispose);

        // The thread screen's layout: the message list above, the composer
        // pinned to the bottom of the safe area.
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: SafeArea(
                child: Column(
                  children: [
                    const Expanded(child: SizedBox.expand()),
                    Composer(
                      profile: 'work',
                      thread: 'th_1',
                      apiClient: client,
                      speechInput: FakeSpeechInput(),
                      voiceController: voice,
                      onToggleVoiceConversation: () {},
                      onSent: (_) {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        // Several lines grow the field above the "+" button.
        await tester.tap(find.byKey(_field));
        await tester.enterText(
          find.byKey(_field),
          'First line of the reply\nSecond line\nThird line',
        );
        await tester.pump();
        await tester.tap(find.byKey(_more));
        await tester.pumpAndSettle();

        final menu = tester.getRect(
          find
              .ancestor(
                of: find.byKey(_attach),
                matching: find.byType(Material),
              )
              .last,
        );
        for (final item in [_attach, _mic, _voice]) {
          final itemRect = tester.getRect(find.byKey(item));
          expect(menu.intersect(itemRect), itemRect, reason: '$item in menu');
        }

        final field = tester.getRect(find.byKey(_field));
        final capsule = tester.getRect(find.byKey(_capsule));
        expect(
          menu.overlaps(field),
          isFalse,
          reason: 'menu $menu field $field',
        );
        expect(menu.bottom, lessThanOrEqualTo(capsule.top));

        final safeArea = Rect.fromLTRB(
          0,
          _safeTop,
          _screen.width,
          _screen.height - _keyboard,
        );
        expect(safeArea.intersect(menu), menu, reason: 'menu $menu');
      },
    );
  }
}
