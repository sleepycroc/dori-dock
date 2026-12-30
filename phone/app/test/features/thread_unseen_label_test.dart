import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dori_dock/core/chat_models.dart';
import 'package:dori_dock/core/theme/dock_theme.dart';
import 'package:dori_dock/features/threads/thread_widgets.dart';

void main() {
  testWidgets('an unseen result reads as "Task complete" to screen readers', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final thread = ChatThread.fromJson(<String, dynamic>{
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
      'unseenDone': true,
    });

    await tester.pumpWidget(
      MaterialApp(
        theme: DockTheme.light(),
        home: Scaffold(
          body: ThreadRowTile(thread: thread, onTap: () {}),
        ),
      ),
    );

    final dot = find.byKey(const Key('thread_unseen_dot_th_1'));
    expect(dot, findsOneWidget);
    expect(tester.getSemantics(dot).label, contains('Task complete'));
    semantics.dispose();
  });
}
