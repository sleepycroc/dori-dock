import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dori_dock/app.dart';
import 'package:dori_dock/features/push/push_controller.dart';
import 'package:dori_dock/features/push/push_platform_driver.dart';
import 'package:dori_dock/features/voice/voice_thread_session_screen.dart';

import '../helpers/fake_chat_api_client.dart';

class _IosDriver implements IosPushPlatformDriver {
  _IosDriver(this.launchPayload);

  final Object? launchPayload;

  @override
  Future<void> initialize({
    required void Function(String token) onToken,
    required void Function(Object? payload) onNotificationTap,
  }) async {
    onNotificationTap(launchPayload);
  }

  @override
  Future<void> requestPermission() async {}

  @override
  Future<void> register({required String pairing, required String? key}) async {}

  @override
  Future<void> stop() async {}
}

void main() {
  testWidgets('a thread opened from a notification shows the name of the '
      'profile the notification is for', (tester) async {
    final client = await FakeChatApiClient.create(
      threadsByProfile: <String, List<Map<String, dynamic>>>{
        'personal': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': '4F0C2B9A',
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
          },
        ],
      },
      messagesByThread: <String, List<Map<String, dynamic>>>{
        '4F0C2B9A': <Map<String, dynamic>>[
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
    final controller = PushNotificationController(
      apiClient: client,
      platform: TargetPlatform.iOS,
      iosDriver: _IosDriver(const <String, dynamic>{
        'pairing': 'pair_test',
        'profile': 'personal',
        'thread': '4F0C2B9A',
        'seq': 1,
      }),
    );
    addTearDown(controller.dispose);
    await controller.initialize();

    await tester.pumpWidget(
      DoriDockApp(apiClient: client, pushController: controller),
    );
    await tester.pumpAndSettle();

    final opened = tester.widget<VoiceThreadSessionScreen>(
      find.byType(VoiceThreadSessionScreen),
    );
    expect(
      (opened.profile, opened.threadId, opened.profileName),
      ('personal', '4F0C2B9A', 'Personal Dori'),
    );
    Finder inBubble(Finder matching) => find.descendant(
      of: find.byKey(const Key('message_dori_m_dori')),
      matching: matching,
    );
    expect(inBubble(find.text('Personal Dori')), findsOneWidget);
    expect(inBubble(find.text('P')), findsOneWidget);
    expect(inBubble(find.text('Dori')), findsNothing);
  });
}
