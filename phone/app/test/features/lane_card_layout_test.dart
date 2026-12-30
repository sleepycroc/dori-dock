import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dori_dock/core/chat_models.dart';
import 'package:dori_dock/core/theme/dock_theme.dart';
import 'package:dori_dock/features/thread/message_widgets.dart';

import '../helpers/fake_chat_api_client.dart';

final _createdAt = DateTime.utc(2026, 12, 25, 9, 4);

Future<void> _pumpLaneCard(WidgetTester tester, String laneKey) async {
  final client = await FakeChatApiClient.create();
  addTearDown(client.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: DockTheme.light(),
      home: Scaffold(
        body: SizedBox(
          width: 390,
          child: MessageRowWidget(
            message: ChatMessage(
              id: 'm_lane',
              role: ChatMessageRole.lane,
              source: 'cli',
              createdAt: _createdAt,
              laneKey: laneKey,
              segments: const [TextChatSegment('Verification passed')],
              evidence: const [],
            ),
            apiClient: client,
            onOpenBlob: (_) async {},
            onOpenUrl: (_) async {},
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('the lane card time sits flush with the trailing edge', (
    tester,
  ) async {
    await _pumpLaneCard(tester, 'qa');

    final card = tester.getRect(find.byKey(const Key('message_lane_m_lane')));
    final time = tester.getRect(
      find.text(MessageRowWidget.formatMessageTime(_createdAt)),
    );
    // The card insets its content by the padding and its 1pt border.
    expect(
      time.right,
      closeTo(card.right - DockMetrics.laneCardPadding.right - 1, 0.5),
    );
  });

  testWidgets('a lane key that fits the heading is not cut short', (
    tester,
  ) async {
    await _pumpLaneCard(tester, 'fix-login');

    final key = tester.renderObject<RenderParagraph>(
      find.descendant(
        of: find.text('fix-login'),
        matching: find.byType(RichText),
      ),
    );
    expect(key.didExceedMaxLines, isFalse);
  });
}
