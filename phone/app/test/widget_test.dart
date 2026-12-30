// allow: SIZE_OK — widget tests covering pairing, devices, and settings screens together
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:dori_dock/app.dart';
import 'package:dori_dock/core/api_client.dart';
import 'package:dori_dock/core/identity.dart';
import 'package:dori_dock/core/pairing_state.dart';
import 'package:dori_dock/core/settings_store.dart';
import 'package:dori_dock/features/devices/devices_screen.dart';
import 'package:dori_dock/features/pairing/pairing_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'helpers/faulty_storage.dart';

class _FakeBridgeApiClient extends BridgeApiClient {
  _FakeBridgeApiClient({
    required super.secureStore,
    required super.settingsStore,
    BridgeConnectionPhase initialPhase = BridgeConnectionPhase.unpaired,
    PairingRecord? initialPairing,
    List<DeviceInfo>? devices,
  }) : _fakePhase = initialPhase,
       _fakePairing = initialPairing,
       _fakeDevices = devices ?? const <DeviceInfo>[],
       super(
         connectivityStream: const Stream<List<ConnectivityResult>>.empty(),
       );

  BridgeConnectionPhase _fakePhase;
  PairingRecord? _fakePairing;
  List<DeviceInfo> _fakeDevices;
  PairSubmission? lastSubmission;
  final List<String> revokedIds = <String>[];
  bool offline = false;

  @override
  Future<void> transitionToUnpaired({String? notice}) async {
    _fakePairing = null;
    _fakePhase = BridgeConnectionPhase.unpaired;
    notifyListeners();
  }

  @override
  BridgeConnectionPhase get phase => _fakePhase;

  @override
  PairingRecord? get pairing => _fakePairing;

  @override
  Future<PairingRecord> pair(
    PairSubmission submission, {
    bool connectEvents = true,
  }) async {
    lastSubmission = submission;
    final record = PairingRecord(
      deviceId: 'dev_01',
      pairingId: 'pair_01',
      hosts: submission.link.hosts,
      port: submission.link.port,
      fingerprint: submission.link.fingerprint,
      macName: submission.link.macName,
      retention: submission.retention,
    );
    _fakePairing = record;
    _fakePhase = BridgeConnectionPhase.paired;
    notifyListeners();
    return record;
  }

  @override
  Future<List<DeviceInfo>> listDevices() async => _fakeDevices;

  @override
  Future<void> revokeDevice(String deviceId, {required bool isCurrent}) async {
    revokedIds.add(deviceId);
    if (offline) throw const BridgeNetworkException('offline');
    if (isCurrent) {
      _fakePairing = null;
      _fakePhase = BridgeConnectionPhase.unpaired;
      notifyListeners();
      return;
    }
    _fakeDevices = _fakeDevices.where((d) => d.id != deviceId).toList();
  }

  @override
  Future<Map<String, dynamic>> callChat(
    String method,
    Map<String, dynamic> params,
  ) async {
    return switch (method) {
      'profiles.list' => <String, dynamic>{
        'profiles': <Map<String, dynamic>>[
          <String, dynamic>{'id': 'work', 'name': 'Work', 'selected': true},
        ],
      },
      'threads.list' => <String, dynamic>{'threads': <Map<String, dynamic>>[]},
      _ => const <String, dynamic>{},
    };
  }
}

Future<_FakeBridgeApiClient> _buildFakeClient({
  BridgeConnectionPhase initialPhase = BridgeConnectionPhase.unpaired,
  PairingRecord? initialPairing,
  List<DeviceInfo>? devices,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{});
  final prefs = await SharedPreferences.getInstance();
  return _FakeBridgeApiClient(
    secureStore: InMemorySecureStore(),
    settingsStore: AppSettingsStore(prefs),
    initialPhase: initialPhase,
    initialPairing: initialPairing,
    devices: devices,
  );
}

void main() {
  const validFp =
      'c0ffee00112233445566778899aabbccddeeff00112233445566778899aabbcc';
  const validCode = 'MFRGGZDFMZTWQ2LKNNWG23TPOBYXE43U';
  const validLink =
      'dori-dock://pair?v=1&h=100.104.202.112&p=7414&fp=$validFp&c=$validCode&n=MacBook';

  testWidgets('startup storage failure offers retry instead of pairing', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final storage = FaultyStorage()..inaccessible = PairingStore.storageKey;
    final client = BridgeApiClient(
      secureStore: FlutterKeyValueSecureStore(storage),
      settingsStore: AppSettingsStore(await SharedPreferences.getInstance()),
    );
    addTearDown(client.dispose);
    await client.initialize();
    await tester.pumpWidget(DoriDockApp(apiClient: client));
    expect(find.text('Connect to Mac'), findsNothing);
    storage.inaccessible = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Connect to Mac'), findsOneWidget);
  });

  testWidgets(
    'offline self disconnect requires a second local-only confirmation',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final client = await _buildFakeClient(
        initialPhase: BridgeConnectionPhase.paired,
        initialPairing: const PairingRecord(
          deviceId: 'self',
          pairingId: 'pair_self',
          hosts: ['localhost'],
          port: 7414,
          fingerprint: validFp,
          macName: 'Mac',
          retention: RetentionPolicy.forever,
        ),
      );
      client.offline = true;
      addTearDown(client.dispose);
      await tester.pumpWidget(DoriDockApp(apiClient: client));
      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();
      for (final action in ['Cancel', 'Remove from this phone only']) {
        await tester.tap(
          find.byKey(const Key('settings_disconnect_self_tile')),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(FilledButton, 'Disconnect'));
        await tester.pumpAndSettle();
        expect(
          find.text('Could not reach the Mac to disconnect. Please try again.'),
          findsOneWidget,
        );
        expect(find.textContaining('still appear on your Mac'), findsOneWidget);
        expect(client.pairing, isNotNull);
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        if (action == 'Cancel') expect(client.pairing, isNotNull);
      }
      expect(find.text('Connect to Mac'), findsOneWidget);
    },
  );

  testWidgets(
    'pairing screen shows retention options with 30 days preselected and submits pairing',
    (tester) async {
      final client = await _buildFakeClient();
      addTearDown(client.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: PairingScreen(
            apiClient: client,
            initialDeviceName: 'My iPhone',
            platformOverride: 'ios',
            onOpenQrScanner: (_) async => validLink,
          ),
        ),
      );

      expect(find.text('Connect to Mac'), findsOneWidget);
      expect(find.text('Scan QR code'), findsOneWidget);
      expect(find.text('Disconnect after 7 inactive days'), findsOneWidget);
      expect(find.text('Disconnect after 30 inactive days'), findsOneWidget);
      expect(find.text('Disconnect after 90 inactive days'), findsOneWidget);
      expect(find.text('Until I disconnect'), findsOneWidget);

      final radioGroup = tester.widget<RadioGroup<RetentionPolicy>>(
        find.byType(RadioGroup<RetentionPolicy>),
      );
      expect(radioGroup.groupValue, RetentionPolicy.idle30Days);

      // Scan populates the link field.
      await tester.tap(find.byKey(const Key('pairing_qr_scan_button')));
      await tester.pumpAndSettle();

      final connectButton = find.byKey(const Key('pairing_connect_button'));
      await tester.scrollUntilVisible(
        connectButton,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(connectButton);
      await tester.pumpAndSettle();

      expect(client.lastSubmission, isNotNull);
      expect(client.lastSubmission!.deviceName, 'My iPhone');
      expect(client.lastSubmission!.retention, RetentionPolicy.idle30Days);
      expect(client.phase, BridgeConnectionPhase.paired);
    },
  );

  testWidgets(
    'pairing screen shows validation error on malformed link and allows retention change',
    (tester) async {
      final client = await _buildFakeClient();
      addTearDown(client.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: PairingScreen(
            apiClient: client,
            initialDeviceName: 'Pixel',
            platformOverride: 'android',
          ),
        ),
      );

      await tester.enterText(
        find.byKey(const Key('pairing_link_field')),
        'https://wrong.example.com',
      );
      final scrollable = find.byType(Scrollable).first;
      final foreverOption = find.text('Until I disconnect');
      await tester.scrollUntilVisible(
        foreverOption,
        150,
        scrollable: scrollable,
      );
      await tester.tap(foreverOption);
      await tester.pumpAndSettle();

      final connectButton = find.byKey(const Key('pairing_connect_button'));
      await tester.scrollUntilVisible(
        connectButton,
        200,
        scrollable: scrollable,
      );
      await tester.tap(connectButton);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('pairing_error_text')), findsOneWidget);
      expect(client.lastSubmission, isNull);

      final linkField = find.byKey(const Key('pairing_link_field'));
      await tester.scrollUntilVisible(linkField, -200, scrollable: scrollable);
      await tester.enterText(linkField, validLink);
      await tester.scrollUntilVisible(
        connectButton,
        200,
        scrollable: scrollable,
      );
      await tester.tap(connectButton);
      await tester.pumpAndSettle();

      expect(client.lastSubmission?.retention, RetentionPolicy.forever);
    },
  );

  testWidgets(
    'devices screen marks the current device and confirms before disconnecting',
    (tester) async {
      final devices = <DeviceInfo>[
        DeviceInfo(
          id: 'dev_self',
          name: 'My iPhone',
          platform: 'ios',
          createdAt: DateTime.utc(2026, 12, 20),
          lastSeenAt: DateTime.utc(2026, 12, 25, 9, 0),
          retention: RetentionPolicy.idle30Days,
          current: true,
        ),
        DeviceInfo(
          id: 'dev_other',
          name: 'Pixel',
          platform: 'android',
          createdAt: DateTime.utc(2026, 12, 21),
          lastSeenAt: DateTime.utc(2026, 12, 25, 8, 0),
          retention: RetentionPolicy.forever,
          current: false,
        ),
      ];
      final client = await _buildFakeClient(
        initialPhase: BridgeConnectionPhase.paired,
        devices: devices,
      );
      addTearDown(client.dispose);

      await tester.pumpWidget(
        MaterialApp(home: DevicesScreen(apiClient: client)),
      );
      await tester.pumpAndSettle();

      expect(find.text('My iPhone'), findsOneWidget);
      expect(find.text('Pixel'), findsOneWidget);
      expect(find.text('This device'), findsOneWidget);
      expect(find.text('Disconnect'), findsNWidgets(2));

      // Disconnect the other device via confirmation dialog.
      await tester.tap(find.byKey(const Key('disconnect_device_dev_other')));
      await tester.pumpAndSettle();

      expect(find.text('Disconnect “Pixel”?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Disconnect'));
      await tester.pumpAndSettle();

      expect(client.revokedIds, <String>['dev_other']);
      expect(find.text('Pixel'), findsNothing);
    },
  );

  testWidgets(
    'settings screen persists voice preferences in SharedPreferences and routes app root on disconnect',
    (tester) async {
      const record = PairingRecord(
        deviceId: 'dev_self',
        pairingId: 'pair_self',
        hosts: <String>['100.104.202.112'],
        port: 7414,
        fingerprint: validFp,
        macName: 'MacBook Pro',
        retention: RetentionPolicy.idle30Days,
      );
      final client = await _buildFakeClient(
        initialPhase: BridgeConnectionPhase.paired,
        initialPairing: record,
      );
      addTearDown(client.dispose);

      await tester.pumpWidget(DoriDockApp(apiClient: client));
      await tester.pumpAndSettle();

      expect(find.text('No conversations yet.'), findsOneWidget);

      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();

      expect(find.text('Read replies aloud'), findsOneWidget);
      expect(find.text('Send automatically when I stop talking'), findsOneWidget);

      await tester.tap(find.byKey(const Key('settings_read_aloud_switch')));
      await tester.pumpAndSettle();
      expect(client.settingsStore.load().readRepliesAloud, isFalse);

      // Disconnect self returns to pairing screen.
      await tester.tap(find.byKey(const Key('settings_disconnect_self_tile')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Disconnect'));
      await tester.pumpAndSettle();

      expect(client.phase, BridgeConnectionPhase.unpaired);
      expect(find.text('Connect to Mac'), findsOneWidget);
    },
  );
}
