import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dori_dock/app.dart';
import 'package:dori_dock/core/api_client.dart';
import 'package:dori_dock/core/identity.dart';
import 'package:dori_dock/core/pairing_state.dart';
import 'package:dori_dock/core/settings_store.dart';
import 'package:dori_dock/features/push/push_controller.dart';
import 'package:dori_dock/features/push/push_platform_driver.dart';
import 'package:dori_dock/features/voice/voice_thread_session_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fake_chat_api_client.dart';

Map<String, dynamic> _thread(String id, String title) => <String, dynamic>{
  'id': id,
  'title': title,
  'displayTitle': title,
  'status': 'done',
  'createdAt': '2026-12-25T08:00:00Z',
  'updatedAt': '2026-12-25T09:00:00Z',
  'finishedAt': '2026-12-25T09:00:00Z',
  'lastSeenAt': null,
  'laneKey': null,
  'laneStatus': null,
  'unseenDone': true,
};

/// A paired client whose profiles.list answers only when [profilesGate] opens.
class _Client extends FakeChatApiClient {
  _Client({required super.settingsStore})
    : super(
        secureStore: InMemorySecureStore(),
        threadsByProfile: <String, List<Map<String, dynamic>>>{
          'work': <Map<String, dynamic>>[
            _thread('AAAA0001', 'Thread A'),
            _thread('BBBB0002', 'Thread B'),
          ],
          'personal': <Map<String, dynamic>>[
            _thread('4F0C2B9A', 'Check the release'),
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

  bool paired = true;
  Completer<void>? profilesGate;

  @override
  BridgeConnectionPhase get phase =>
      paired ? BridgeConnectionPhase.paired : BridgeConnectionPhase.unpaired;

  @override
  PairingRecord? get pairing => paired ? super.pairing : null;

  Future<void> unpair() async {
    paired = false;
    await settingsStore.clearPushState('dev_test');
    notifyListeners();
  }

  void completePairing() {
    paired = true;
    notifyListeners();
  }

  @override
  Future<Map<String, dynamic>> callChat(
    String method,
    Map<String, dynamic> params,
  ) async {
    if (method == 'profiles.list') await profilesGate?.future;
    return super.callChat(method, params);
  }
}

class _IosDriver implements IosPushPlatformDriver {
  late void Function(Object? payload) onTap;

  @override
  Future<void> initialize({
    required void Function(String token) onToken,
    required void Function(Object? payload) onNotificationTap,
  }) async {
    onTap = onNotificationTap;
  }

  @override
  Future<void> requestPermission() async {}

  @override
  Future<void> register({required String pairing, required String? key}) async {}

  @override
  Future<void> stop() async {}
}

var _seq = 0;

Map<String, dynamic> _tap(String profile, String thread) => <String, dynamic>{
  'pairing': 'pair_test',
  'profile': profile,
  'thread': thread,
  'seq': ++_seq,
};

/// The home list, loaded, with a controller whose taps arrive through [ios].
Future<(_Client, _IosDriver)> _openHome(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final client = _Client(
    settingsStore: AppSettingsStore(await SharedPreferences.getInstance()),
  );
  addTearDown(client.dispose);
  final ios = _IosDriver();
  final controller = PushNotificationController(
    apiClient: client,
    platform: TargetPlatform.iOS,
    iosDriver: ios,
  );
  addTearDown(controller.dispose);
  await controller.initialize();
  await tester.pumpWidget(
    DoriDockApp(apiClient: client, pushController: controller),
  );
  await tester.pumpAndSettle();
  return (client, ios);
}

final _conversations = find.byType(
  VoiceThreadSessionScreen,
  skipOffstage: false,
);

Future<void> _expectOneBackToHome(WidgetTester tester) async {
  expect(_conversations, findsOneWidget);
  await tester.pageBack();
  await tester.pumpAndSettle();
  expect(_conversations, findsNothing);
  expect(find.text('Thread A'), findsOneWidget);
}

void main() {
  testWidgets('a thread opened from the list while its notification is '
      'opening shows once', (tester) async {
    final (client, ios) = await _openHome(tester);
    final lookup = client.profilesGate = Completer<void>();

    ios.onTap(_tap('work', 'AAAA0001'));
    await tester.pump();
    // The list is still in front only while the notification has not opened.
    if (find.byType(VoiceThreadSessionScreen).evaluate().isEmpty) {
      await tester.tap(find.text('Thread A'));
      await tester.pump();
    }
    lookup.complete();
    await tester.pumpAndSettle();

    await _expectOneBackToHome(tester);
  });

  testWidgets('taps on A, B and A in quick succession leave one A open', (
    tester,
  ) async {
    final (client, ios) = await _openHome(tester);
    final lookup = client.profilesGate = Completer<void>();

    ios.onTap(_tap('work', 'AAAA0001'));
    await tester.pump();
    ios.onTap(_tap('work', 'BBBB0002'));
    await tester.pump();
    ios.onTap(_tap('work', 'AAAA0001'));
    await tester.pump();
    lookup.complete();
    await tester.pumpAndSettle();

    final opened = tester.widget<VoiceThreadSessionScreen>(_conversations);
    expect((opened.profile, opened.threadId), ('work', 'AAAA0001'));
    await _expectOneBackToHome(tester);
  });

  testWidgets('after pairing ends while a notification is opening, a new '
      'notification for the same thread opens it', (tester) async {
    final (client, ios) = await _openHome(tester);
    final lookup = client.profilesGate = Completer<void>();

    ios.onTap(_tap('work', 'AAAA0001'));
    await tester.pump();
    await client.unpair();
    await tester.pump();
    lookup.complete();
    await tester.pumpAndSettle();
    expect(_conversations, findsNothing);

    client.completePairing();
    await tester.pumpAndSettle();
    ios.onTap(_tap('work', 'AAAA0001'));
    await tester.pumpAndSettle();

    final opened = tester.widget<VoiceThreadSessionScreen>(_conversations);
    expect((opened.profile, opened.threadId), ('work', 'AAAA0001'));
  });

  testWidgets('a thread opened from a notification shows its profile name '
      'once the Mac lists the profiles', (tester) async {
    final (client, ios) = await _openHome(tester);
    final lookup = client.profilesGate = Completer<void>();
    Finder inBubble(Finder matching) => find.descendant(
      of: find.byKey(const Key('message_dori_m_dori')),
      matching: matching,
    );

    ios.onTap(_tap('personal', '4F0C2B9A'));
    await tester.pumpAndSettle();
    expect(inBubble(find.text('Dori')), findsOneWidget);
    expect(inBubble(find.text('Personal Dori')), findsNothing);

    lookup.complete();
    await tester.pumpAndSettle();
    expect(inBubble(find.text('Personal Dori')), findsOneWidget);
    expect(inBubble(find.text('P')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.text('Personal Dori'),
      ),
      findsOneWidget,
    );
  });
}
