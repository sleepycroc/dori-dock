// allow: SIZE_OK — theme token behavior guards and light/dark golden tests for Mac design components
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dori_dock/core/chat_models.dart';
import 'package:dori_dock/core/pairing_state.dart';
import 'package:dori_dock/core/theme/dock_theme.dart';
import 'package:dori_dock/features/composer/composer.dart';
import 'package:dori_dock/features/thread/message_widgets.dart';
import 'package:dori_dock/features/threads/thread_widgets.dart';

import 'helpers/fake_chat_api_client.dart';
import 'helpers/fake_speech.dart';

Widget _harness({
  required Brightness brightness,
  required Widget child,
  Color? background,
}) {
  final theme = DockTheme.fromBrightness(brightness);
  final colors = brightness == Brightness.dark
      ? DockColors.dark
      : DockColors.light;
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: DockTheme.light(),
    darkTheme: DockTheme.dark(),
    themeMode: brightness == Brightness.dark ? ThemeMode.dark : ThemeMode.light,
    home: Theme(
      data: theme,
      child: Scaffold(
        backgroundColor: background ?? colors.background,
        body: Center(child: child),
      ),
    ),
  );
}

ChatThread _sampleThread({
  required String id,
  required ChatThreadStatus status,
  bool unseenDone = false,
  String? laneKey,
}) {
  return ChatThread(
    id: id,
    title: 'Fix the login bug',
    displayTitle: 'Fix the login bug',
    status: status,
    createdAt: DateTime.utc(2026, 12, 25, 20, 0),
    updatedAt: DateTime.utc(2026, 12, 25, 20, 48),
    finishedAt: status == ChatThreadStatus.done
        ? DateTime.utc(2026, 12, 25, 20, 48)
        : null,
    lastSeenAt: null,
    laneKey: laneKey,
    laneStatus: null,
    unseenDone: unseenDone,
  );
}

void main() {
  group('Mac design behavior guards', () {
    testWidgets(
      'ThreadRowTile maps status and customStatus to 8pt status dot and unseenDone to 7pt accent dot',
      (tester) async {
        final now = DateTime.utc(2026, 12, 25, 21, 0);
        for (final brightness in [Brightness.light, Brightness.dark]) {
          final colors = brightness == Brightness.dark
              ? DockColors.dark
              : DockColors.light;

          for (final (status, customName, expectedColor) in [
            (ChatThreadStatus.working, null, colors.working),
            (ChatThreadStatus.waiting, null, colors.waiting),
            (ChatThreadStatus.done, null, colors.done),
            (ChatThreadStatus.working, 'Blocked', colors.customStatus),
          ]) {
            final thread = _sampleThread(
              id: 'th_${status.name}_${customName ?? "auto"}',
              status: status,
              unseenDone: status == ChatThreadStatus.done,
            );
            await tester.pumpWidget(
              _harness(
                brightness: brightness,
                child: ThreadRowTile(
                  thread: thread,
                  onTap: () {},
                  now: now,
                  customStatusName: customName,
                ),
              ),
            );

            final dot = tester.widget<Container>(
              find.byKey(Key('thread_status_dot_${thread.id}')),
            );
            final decoration = dot.decoration! as BoxDecoration;
            expect(decoration.color, expectedColor);
            expect(tester.getSize(find.byWidget(dot)), const Size(8, 8));

            final unseenFinder = find.byKey(
              Key('thread_unseen_dot_${thread.id}'),
            );
            if (status == ChatThreadStatus.done) {
              expect(unseenFinder, findsOneWidget);
              final unseenDot = tester.widget<Container>(unseenFinder);
              final unseenDecoration = unseenDot.decoration! as BoxDecoration;
              expect(unseenDecoration.color, colors.accent);
              expect(
                tester.getSize(unseenFinder),
                const Size(7, 7),
              );
            } else {
              expect(unseenFinder, findsNothing);
            }
          }
        }
      },
    );

    testWidgets(
      'MessageRowWidget aligns owner right in accent, Dori left in secondary background, requester left in indigo, and lane full width',
      (tester) async {
        final client = await FakeChatApiClient.create();
        addTearDown(client.dispose);

        final ownerMsg = ChatMessage(
          id: 'm_owner',
          role: ChatMessageRole.owner,
          source: 'text',
          createdAt: DateTime.utc(2026, 12, 25, 9, 0),
          laneKey: null,
          segments: const [TextChatSegment('Ship the restyled phone client.')],
          evidence: const [],
        );
        final doriMsg = ChatMessage(
          id: 'm_dori',
          role: ChatMessageRole.dori,
          source: 'cli',
          createdAt: DateTime.utc(2026, 12, 25, 9, 2),
          laneKey: null,
          segments: const [TextChatSegment('All tests and builds are green.')],
          evidence: const [],
        );
        final requesterMsg = ChatMessage(
          id: 'm_req',
          role: ChatMessageRole.requester,
          source: 'slack',
          createdAt: DateTime.utc(2026, 12, 25, 9, 3),
          laneKey: null,
          segments: const [TextChatSegment('Can we check the mobile layout?')],
          evidence: const [],
        );
        final laneMsg = ChatMessage(
          id: 'm_lane',
          role: ChatMessageRole.lane,
          source: 'cli',
          createdAt: DateTime.utc(2026, 12, 25, 9, 4),
          laneKey: 'phone-design',
          segments: const [TextChatSegment('Verified light and dark goldens.')],
          evidence: const [],
        );

        await tester.pumpWidget(
          _harness(
            brightness: Brightness.light,
            child: SizedBox(
              width: 390,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MessageRowWidget(
                      message: ownerMsg,
                      apiClient: client,
                      onOpenBlob: (_) async {},
                      onOpenUrl: (_) async {},
                    ),
                    const SizedBox(height: 12),
                    MessageRowWidget(
                      message: doriMsg,
                      apiClient: client,
                      onOpenBlob: (_) async {},
                      onOpenUrl: (_) async {},
                    ),
                    const SizedBox(height: 12),
                    MessageRowWidget(
                      message: requesterMsg,
                      requesterName: 'Mina',
                      showsOwnerMentionBadge: true,
                      apiClient: client,
                      onOpenBlob: (_) async {},
                      onOpenUrl: (_) async {},
                    ),
                    const SizedBox(height: 12),
                    MessageRowWidget(
                      message: laneMsg,
                      apiClient: client,
                      onOpenBlob: (_) async {},
                      onOpenUrl: (_) async {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

        final ownerRect = tester.getRect(
          find.byKey(const Key('message_owner_m_owner')),
        );
        final doriRect = tester.getRect(
          find.byKey(const Key('message_dori_m_dori')),
        );
        final requesterRect = tester.getRect(
          find.byKey(const Key('message_requester_m_req')),
        );
        final laneRect = tester.getRect(
          find.byKey(const Key('message_lane_m_lane')),
        );

        // Owner sits on the right edge; Dori and requester sit on the left edge; lane spans full width.
        expect(ownerRect.left, greaterThan(doriRect.left));
        expect(ownerRect.right, closeTo(laneRect.right, 0.5));
        expect(doriRect.left, closeTo(laneRect.left, 0.5));
        expect(requesterRect.left, closeTo(laneRect.left, 0.5));
        expect(laneRect.width, closeTo(390 - 28, 0.5));
      },
    );

    testWidgets(
      'Composer capsule border switches between 25% secondary unfocused and 60% accent focused, and discard clears draft',
      (tester) async {
        final client = await FakeChatApiClient.create();
        addTearDown(client.dispose);

        await tester.pumpWidget(
          _harness(
            brightness: Brightness.light,
            child: SizedBox(
              width: 390,
              child: Composer(
                profile: 'work',
                thread: 'th_1',
                apiClient: client,
                speechInput: FakeSpeechInput(),
                onSent: (_) {},
              ),
            ),
          ),
        );

        BoxDecoration capsuleDecoration() {
          final box = tester.widget<DecoratedBox>(
            find.byKey(const Key('composer_capsule')),
          );
          return box.decoration as BoxDecoration;
        }

        expect(
          (capsuleDecoration().border! as Border).top.color,
          DockColors.light.composerUnfocusedBorder,
        );
        expect(find.byKey(const Key('composer_discard_button')), findsNothing);

        await tester.tap(find.byKey(const Key('composer_text_field')));
        await tester.pump();
        expect(
          (capsuleDecoration().border! as Border).top.color,
          DockColors.light.composerFocusedBorder,
        );

        await tester.enterText(
          find.byKey(const Key('composer_text_field')),
          'Draft text',
        );
        await tester.pump();
        expect(
          find.byKey(const Key('composer_discard_button')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const Key('composer_discard_button')));
        await tester.pump();
        expect(find.text('Draft text'), findsNothing);
        expect(find.byKey(const Key('composer_discard_button')), findsNothing);
      },
    );
  });

  group('Mac design golden tests', () {
    for (final (mode, brightness) in [
      ('light', Brightness.light),
      ('dark', Brightness.dark),
    ]) {
      testWidgets('thread list row golden ($mode)', (tester) async {
        tester.view.physicalSize = const Size(780, 420);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);

        final colors = brightness == Brightness.dark
            ? DockColors.dark
            : DockColors.light;
        final now = DateTime.utc(2026, 12, 25, 21, 0);

        await tester.pumpWidget(
          _harness(
            brightness: brightness,
            background: colors.groupedBackground,
            child: RepaintBoundary(
              key: const Key('golden_thread_rows'),
              child: Container(
                width: 390,
                color: colors.groupedBackground,
                padding: const EdgeInsets.all(16),
                child: DockGroupedSection(
                  header: 'Conversations (2)',
                  children: [
                    ThreadRowTile(
                      thread: _sampleThread(
                        id: 't_working',
                        status: ChatThreadStatus.working,
                        laneKey: 'ui-restyle',
                      ),
                      now: now,
                      onTap: () {},
                    ),
                    ThreadRowTile(
                      thread: _sampleThread(
                        id: 't_done',
                        status: ChatThreadStatus.done,
                        unseenDone: true,
                      ),
                      now: now,
                      onTap: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await expectLater(
          find.byKey(const Key('golden_thread_rows')),
          matchesGoldenFile('goldens/thread_list_row_$mode.png'),
        );
      });

      testWidgets('owner and Dori bubble golden ($mode)', (tester) async {
        tester.view.physicalSize = const Size(780, 640);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);

        final client = await FakeChatApiClient.create();
        addTearDown(client.dispose);
        final colors = brightness == Brightness.dark
            ? DockColors.dark
            : DockColors.light;

        final ownerMsg = ChatMessage(
          id: 'g_owner',
          role: ChatMessageRole.owner,
          source: 'voice',
          createdAt: DateTime(2026, 12, 25, 14, 5).toUtc(),
          laneKey: null,
          segments: const [
            TextChatSegment('Match the Mac conversation bubbles.'),
          ],
          evidence: const [],
        );
        final doriMsg = ChatMessage(
          id: 'g_dori',
          role: ChatMessageRole.dori,
          source: 'cli',
          createdAt: DateTime(2026, 12, 25, 14, 6).toUtc(),
          laneKey: null,
          segments: const [
            TextChatSegment('Updated both bubbles with system colors.'),
          ],
          evidence: const [],
        );

        await tester.pumpWidget(
          _harness(
            brightness: brightness,
            child: RepaintBoundary(
              key: const Key('golden_bubbles'),
              child: Container(
                width: 390,
                color: colors.background,
                padding: const EdgeInsets.all(14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    MessageRowWidget(
                      message: ownerMsg,
                      apiClient: client,
                      onOpenBlob: (_) async {},
                      onOpenUrl: (_) async {},
                    ),
                    const SizedBox(height: 12),
                    MessageRowWidget(
                      message: doriMsg,
                      doriName: 'Work Dori',
                      apiClient: client,
                      onOpenBlob: (_) async {},
                      onOpenUrl: (_) async {},
                      onSpeakReply: () {},
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await expectLater(
          find.byKey(const Key('golden_bubbles')),
          matchesGoldenFile('goldens/owner_dori_bubble_$mode.png'),
        );
      });

      testWidgets('lane card golden ($mode)', (tester) async {
        tester.view.physicalSize = const Size(780, 420);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);

        final client = await FakeChatApiClient.create();
        addTearDown(client.dispose);
        final colors = brightness == Brightness.dark
            ? DockColors.dark
            : DockColors.light;

        final laneMsg = ChatMessage(
          id: 'g_lane',
          role: ChatMessageRole.lane,
          source: 'cli',
          createdAt: DateTime(2026, 12, 25, 14, 20).toUtc(),
          laneKey: 'feat-127-restyle',
          segments: const [
            TextChatSegment(
              'All widget tests and mobile debug builds succeeded.',
            ),
          ],
          evidence: const [
            UrlChatEvidence('https://github.com/sleepycroc/dori-dock/pull/127'),
            FileChatEvidence(
              BlobMetadata(
                sha256:
                    '60303ae22b998861bce3b28f33eec1be758a213c86c93c076dbe9f558c11c752',
                size: 2048,
                name: 'verification-report.pdf',
                mime: 'application/pdf',
              ),
            ),
          ],
        );

        await tester.pumpWidget(
          _harness(
            brightness: brightness,
            child: RepaintBoundary(
              key: const Key('golden_lane_card'),
              child: Container(
                width: 390,
                color: colors.background,
                padding: const EdgeInsets.all(14),
                child: MessageRowWidget(
                  message: laneMsg,
                  apiClient: client,
                  onOpenBlob: (_) async {},
                  onOpenUrl: (_) async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await expectLater(
          find.byKey(const Key('golden_lane_card')),
          matchesGoldenFile('goldens/lane_card_$mode.png'),
        );
      });

      testWidgets('composer golden ($mode)', (tester) async {
        tester.view.physicalSize = const Size(780, 280);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);

        final client = await FakeChatApiClient.create();
        addTearDown(client.dispose);
        final colors = brightness == Brightness.dark
            ? DockColors.dark
            : DockColors.light;

        await tester.pumpWidget(
          _harness(
            brightness: brightness,
            child: RepaintBoundary(
              key: const Key('golden_composer'),
              child: Container(
                width: 390,
                color: colors.background,
                child: Composer(
                  profile: 'work',
                  thread: 'th_1',
                  apiClient: client,
                  speechInput: FakeSpeechInput(),
                  onSent: (_) {},
                ),
              ),
            ),
          ),
        );
        await tester.enterText(
          find.byKey(const Key('composer_text_field')),
          'Reply to Work Dori',
        );
        await tester.pumpAndSettle();

        await expectLater(
          find.byKey(const Key('golden_composer')),
          matchesGoldenFile('goldens/composer_$mode.png'),
        );
      });
    }
  });
}
