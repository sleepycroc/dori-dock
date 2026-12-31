import 'package:dori_dock/core/chat_models.dart';
import 'package:dori_dock/core/pairing_state.dart';
import 'package:dori_dock/core/theme/dock_theme.dart';
import 'package:dori_dock/features/thread/message_widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/fake_chat_api_client.dart';

const _image = BlobMetadata(
  sha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
  size: 68,
  name: 'screen.png',
  mime: 'image/png',
);

const _file = BlobMetadata(
  sha256: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
  size: 12,
  name: 'notes.txt',
  mime: 'text/plain',
);

Future<List<BlobMetadata>> _pump(WidgetTester tester) async {
  final client = await FakeChatApiClient.create();
  addTearDown(client.dispose);
  final opened = <BlobMetadata>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: DockTheme.light(),
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: MessageRowWidget(
            message: ChatMessage(
              id: 'm_1',
              role: ChatMessageRole.dori,
              source: 'text',
              createdAt: DateTime.utc(2026, 12, 25, 9),
              laneKey: null,
              segments: const [
                TextChatSegment('Here is the screen.'),
                FileChatSegment(_image),
                FileChatSegment(_file),
              ],
              evidence: const [],
            ),
            apiClient: client,
            onOpenBlob: (blob) async => opened.add(blob),
            onOpenUrl: (_) async {},
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return opened;
}

double _scale(WidgetTester tester) => tester
    .widget<InteractiveViewer>(find.byKey(const Key('image_viewer_zoom')))
    .transformationController!
    .value
    .getMaxScaleOnAxis();

void main() {
  testWidgets('an image shows a thumbnail that opens a zoomable viewer', (
    tester,
  ) async {
    final opened = await _pump(tester);

    expect(find.byKey(Key('image_thumbnail_${_image.sha256}')), findsOneWidget);
    expect(find.text('[Image1] screen.png'), findsOneWidget);

    await tester.tap(find.byKey(Key('image_thumbnail_${_image.sha256}')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('image_viewer')), findsOneWidget);
    expect(find.text('screen.png'), findsOneWidget);
    expect(opened, isEmpty);
    expect(_scale(tester), 1);

    // Pinch out with two fingers.
    final center = tester.getCenter(find.byKey(const Key('image_viewer_zoom')));
    final first = await tester.startGesture(
      center - const Offset(20, 0),
      pointer: 1,
    );
    final second = await tester.startGesture(
      center + const Offset(20, 0),
      pointer: 2,
    );
    await tester.pump();
    for (var step = 0; step < 6; step++) {
      await first.moveBy(const Offset(-15, 0));
      await second.moveBy(const Offset(15, 0));
      await tester.pump();
    }
    await first.up();
    await second.up();
    await tester.pumpAndSettle();
    expect(_scale(tester), greaterThan(1.5));

    // The viewer can still hand the file to another app.
    await tester.tap(find.byKey(const Key('image_viewer_open')));
    await tester.pumpAndSettle();
    expect(opened, [_image]);

    await tester.tap(find.byKey(const Key('image_viewer_close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('image_viewer')), findsNothing);
  });

  testWidgets('a file that is not an image keeps only its token', (
    tester,
  ) async {
    final opened = await _pump(tester);

    expect(find.byKey(Key('image_thumbnail_${_file.sha256}')), findsNothing);
    expect(find.text('[File1] notes.txt'), findsOneWidget);
    await tester.tap(find.byKey(Key('file_token_${_file.sha256}')));
    await tester.pumpAndSettle();
    expect(opened, [_file]);
    expect(find.byKey(const Key('image_viewer')), findsNothing);
  });
}
