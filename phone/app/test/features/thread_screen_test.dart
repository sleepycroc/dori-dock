import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dori_dock/core/events.dart';
import 'package:dori_dock/features/thread/attachment_opener.dart';
import 'package:dori_dock/features/thread/thread_screen.dart';

import '../helpers/fake_chat_api_client.dart';

class _RecordingOpener implements AttachmentOpener {
  final List<(String path, String mime)> openedFiles = <(String, String)>[];
  final List<Uri> openedUrls = <Uri>[];

  @override
  Future<void> openFile(File file, {required String mimeType}) async {
    openedFiles.add((file.path, mimeType));
  }

  @override
  Future<bool> openUrl(Uri uri) async {
    openedUrls.add(uri);
    return true;
  }
}

void main() {
  const imageSha =
      '9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08';
  const videoSha =
      '1111111111111111111111111111111111111111111111111111111111111111';
  const evidencePdfSha =
      '60303ae22b998861bce3b28f33eec1be758a213c86c93c076dbe9f558c11c752';

  testWidgets(
    'ThreadScreen calls markSeen on open, renders owner/dori/lane/system roles, missing files, tokens, and opens files and URLs via opener',
    (tester) async {
      final client = await FakeChatApiClient.create(
        threadsByProfile: <String, List<Map<String, dynamic>>>{
          'work': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'th_1',
              'title': 'Fix the login bug',
              'displayTitle': 'Fix the login bug',
              'status': 'done',
              'createdAt': '2026-12-25T08:00:00Z',
              'updatedAt': '2026-12-25T09:00:00Z',
              'finishedAt': '2026-12-25T09:00:00Z',
              'lastSeenAt': null,
              'laneKey': 'fix-login',
              'laneStatus': 'verified-done',
              'unseenDone': true,
            },
          ],
        },
        messagesByThread: <String, List<Map<String, dynamic>>>{
          'th_1': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'm_owner',
              'role': 'owner',
              'source': 'voice',
              'createdAt': '2026-12-25T08:00:00Z',
              'laneKey': null,
              'segments': <Map<String, dynamic>>[
                <String, dynamic>{'type': 'text', 'text': 'Fix this screen'},
                <String, dynamic>{
                  'type': 'file',
                  'blob': <String, dynamic>{
                    'sha256': imageSha,
                    'size': 1024,
                    'name': 'screen.png',
                    'mime': 'image/png',
                  },
                },
                <String, dynamic>{
                  'type': 'file',
                  'blob': <String, dynamic>{
                    'sha256': videoSha,
                    'size': 4096,
                    'name': 'reproduction.mp4',
                    'mime': 'video/mp4',
                  },
                },
                <String, dynamic>{'type': 'missing_file', 'name': 'deleted.log'},
              ],
              'evidence': const <Map<String, dynamic>>[],
            },
            <String, dynamic>{
              'id': 'm_sys',
              'role': 'system',
              'source': 'cli',
              'createdAt': '2026-12-25T08:01:00Z',
              'laneKey': null,
              'segments': <Map<String, dynamic>>[
                <String, dynamic>{'type': 'text', 'text': 'Title set.'},
              ],
              'evidence': const <Map<String, dynamic>>[],
            },
            <String, dynamic>{
              'id': 'm_lane',
              'role': 'lane',
              'source': 'cli',
              'createdAt': '2026-12-25T08:30:00Z',
              'laneKey': 'fix-login',
              'segments': <Map<String, dynamic>>[
                <String, dynamic>{'type': 'text', 'text': 'Verification passed'},
              ],
              'evidence': <Map<String, dynamic>>[
                <String, dynamic>{
                  'type': 'url',
                  'url': 'https://github.com/sleepycroc/dori-dock/pull/12',
                },
                <String, dynamic>{
                  'type': 'file',
                  'blob': <String, dynamic>{
                    'sha256': evidencePdfSha,
                    'size': 2048,
                    'name': 'report.pdf',
                    'mime': 'application/pdf',
                  },
                },
              ],
            },
            <String, dynamic>{
              'id': 'm_dori',
              'role': 'dori',
              'source': 'cli',
              'createdAt': '2026-12-25T09:00:00Z',
              'laneKey': null,
              'segments': <Map<String, dynamic>>[
                <String, dynamic>{'type': 'text', 'text': 'All fixed.'},
              ],
              'evidence': const <Map<String, dynamic>>[],
            },
          ],
        },
      );
      addTearDown(client.dispose);

      final opener = _RecordingOpener();

      await tester.pumpWidget(
        MaterialApp(
          home: ThreadScreen(
            apiClient: client,
            profile: 'work',
            profileName: 'Work Dori',
            threadId: 'th_1',
            attachmentOpener: opener,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // markSeen called automatically when opened.
      expect(
        client.calls.any(
          (c) =>
              c.method == 'threads.markSeen' &&
              c.params['profile'] == 'work' &&
              c.params['thread'] == 'th_1',
        ),
        isTrue,
      );

      // Each role has its distinct rendering and labels.
      expect(find.byKey(const Key('message_owner_m_owner')), findsOneWidget);
      expect(find.textContaining('Me ·'), findsOneWidget);
      expect(find.byKey(const Key('message_system_m_sys')), findsOneWidget);
      expect(find.text('System · Title set.'), findsOneWidget);
      expect(find.byKey(const Key('message_lane_m_lane')), findsOneWidget);
      expect(find.text('Lane report'), findsOneWidget);
      expect(find.text('fix-login'), findsOneWidget);
      expect(find.byKey(const Key('message_dori_m_dori')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('message_dori_m_dori')),
          matching: find.text('Work Dori'),
        ),
        findsOneWidget,
      );

      // File tokens, inline thumbnail, and missing file indicator.
      expect(find.text('[Image1] screen.png'), findsOneWidget);
      expect(find.text('[Video1] reproduction.mp4'), findsOneWidget);
      expect(find.byKey(const Key('image_thumbnail_$imageSha')), findsOneWidget);
      expect(find.text('Missing file (deleted.log)'), findsOneWidget);
      expect(find.textContaining('deleted.log'), findsOneWidget);

      // Nothing, the video included, downloads or opens before a tap.
      expect(client.downloadedShas, isEmpty);
      expect(opener.openedFiles, isEmpty);

      // Tap file token downloads to cache and calls opener.
      final imageToken = find.byKey(const Key('file_token_$imageSha'));
      await tester.scrollUntilVisible(
        imageToken,
        -150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(imageToken);
      await tester.pumpAndSettle();
      expect(opener.openedFiles, hasLength(1));
      expect(opener.openedFiles.single.$1, endsWith('screen.png'));
      expect(opener.openedFiles.single.$2, 'image/png');

      // Tap URL evidence opens via url_launcher abstraction.
      final urlFinder = find.byKey(const Key('evidence_url_m_lane_0'));
      await tester.scrollUntilVisible(
        urlFinder,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(urlFinder);
      await tester.pumpAndSettle();
      expect(
        opener.openedUrls,
        <Uri>[Uri.parse('https://github.com/sleepycroc/dori-dock/pull/12')],
      );

      // Tap file evidence downloads to cache and opens like a file.
      final fileEvidenceFinder = find.byKey(
        const Key('evidence_file_m_lane_1'),
      );
      await tester.scrollUntilVisible(
        fileEvidenceFinder,
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(fileEvidenceFinder);
      await tester.pumpAndSettle();
      expect(opener.openedFiles, hasLength(2));
      expect(opener.openedFiles.last.$1, endsWith('report.pdf'));
      expect(opener.openedFiles.last.$2, 'application/pdf');

      // Live event refreshes thread messages.
      client.messagesByThread['th_1']!.add(<String, dynamic>{
        'id': 'm_live',
        'role': 'dori',
        'source': 'cli',
        'createdAt': '2026-12-25T09:05:00Z',
        'laneKey': null,
        'segments': <Map<String, dynamic>>[
          <String, dynamic>{'type': 'text', 'text': 'Follow-up checks passed.'},
        ],
        'evidence': const <Map<String, dynamic>>[],
      });
      client.emitEvent(
        const BridgeEvent(
          seq: 55,
          type: 'thread.changed',
          profile: 'work',
          payload: <String, dynamic>{
            'thread': <String, dynamic>{'id': 'th_1'},
          },
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Follow-up checks passed.'), findsOneWidget);

      final videoToken = find.byKey(const Key('file_token_$videoSha'));
      await tester.scrollUntilVisible(
        videoToken,
        -150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(client.downloadedShas, isNot(contains(videoSha)));
      await tester.tap(videoToken);
      await tester.pumpAndSettle();
      expect(opener.openedFiles.last.$2, 'video/mp4');
    },
  );

  testWidgets('a caption that names two equal files stays beside one token each', (
    tester,
  ) async {
    const file = <String, dynamic>{
      'type': 'file',
      'blob': <String, dynamic>{
        'sha256': imageSha,
        'size': 442,
        'name': 'report.png',
        'mime': 'image/png',
      },
    };
    final client = await FakeChatApiClient.create(
      messagesByThread: <String, List<Map<String, dynamic>>>{
        'th_1': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'm_copies',
            'role': 'owner',
            'source': 'text',
            'createdAt': '2026-12-26T00:00:00Z',
            'laneKey': null,
            'segments': const <Map<String, dynamic>>[
              <String, dynamic>{'type': 'text', 'text': 'report.png:\n'},
              file,
              <String, dynamic>{'type': 'text', 'text': '\n'},
              file,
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
          profile: 'work',
          profileName: 'Work Dori',
          threadId: 'th_1',
          attachmentOpener: _RecordingOpener(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('report.png:'), findsOneWidget);
    expect(find.text('[Image1] report.png'), findsOneWidget);
    expect(find.text('[Image2] report.png'), findsOneWidget);
    expect(find.textContaining('report.png'), findsNWidgets(3));
    expect(find.textContaining('Missing file'), findsNothing);
  });

  testWidgets('equal evidence files and equal missing files each keep a row', (
    tester,
  ) async {
    const missing = <String, dynamic>{'type': 'missing_file', 'name': 'a.log'};
    const file = <String, dynamic>{
      'type': 'file',
      'blob': <String, dynamic>{
        'sha256': evidencePdfSha,
        'size': 4,
        'name': 'proof.pdf',
        'mime': 'application/pdf',
      },
    };
    final client = await FakeChatApiClient.create(
      messagesByThread: <String, List<Map<String, dynamic>>>{
        'th_1': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'm_lane',
            'role': 'lane',
            'source': 'cli',
            'createdAt': '2026-12-26T00:00:00Z',
            'laneKey': null,
            'segments': const <Map<String, dynamic>>[missing, missing],
            'evidence': const <Map<String, dynamic>>[file, file],
          },
        ],
      },
    );
    addTearDown(client.dispose);

    await tester.pumpWidget(
      MaterialApp(
        home: ThreadScreen(apiClient: client, profile: 'work', threadId: 'th_1'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Missing file (a.log)'), findsNWidgets(2));
    expect(find.text('proof.pdf'), findsNWidgets(2));
  });
}
