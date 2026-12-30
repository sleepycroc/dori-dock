// allow: SIZE_OK — debug-only in-app fake client with sample threads, replies, lane report, image, missing file and URL
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import 'api_client.dart';
import 'events.dart';
import 'pairing_state.dart';
import '../features/voice/speech_engine.dart';

bool get isDebugDemoEnabled {
  var enabled = false;
  assert(() {
    enabled = const String.fromEnvironment('DORI_DOCK_PHONE_DEMO') == '1';
    return true;
  }());
  return enabled;
}

class DemoSpeechInput implements SpeechInput {
  DemoSpeechInput({this.initialPartial = 'Check the login screen layout'});

  final String initialPartial;
  bool _listening = false;

  @override
  Future<bool> startListening({
    required String localeId,
    required void Function(SpeechCaptureUpdate update) onResult,
    required void Function() onEndedWithoutSpeech,
    required void Function(String errorMessage) onError,
  }) async {
    _listening = true;
    if (initialPartial.isNotEmpty) {
      Future<void>.microtask(() {
        if (_listening) {
          onResult(SpeechCaptureUpdate(text: initialPartial, isFinal: false));
        }
      });
    }
    return true;
  }

  @override
  Future<void> stopListening() async {
    _listening = false;
  }

  @override
  Future<void> cancelListening() async {
    _listening = false;
  }
}

class DemoSpeechOutput implements SpeechOutput {
  const DemoSpeechOutput();

  @override
  Future<void> speak({
    required String text,
    required String localeId,
    required void Function() onComplete,
    required void Function(String errorMessage) onError,
  }) async {
    onComplete();
  }

  @override
  Future<void> stop() async {}
}

class DemoBridgeApiClient extends BridgeApiClient {
  DemoBridgeApiClient({
    required super.secureStore,
    required super.settingsStore,
  }) : super(
         connectivityStream: const Stream<List<ConnectivityResult>>.empty(),
       );

  static const String sampleImageSha =
      '9f86d081884c7d659a2feaa0c55ad015a3bf4f1b2b0b822cd15d6c15b0f00a08';
  static const String sampleReportSha =
      '60303ae22b998861bce3b28f33eec1be758a213c86c93c076dbe9f558c11c752';
  static const String sampleDraftAttachmentSha =
      '2c26b46b68ffc68ff99b453c1d30413413422d706483bfa0f98a5e886266e7ae';

  static const BlobMetadata sampleDraftBlob = BlobMetadata(
    sha256: sampleDraftAttachmentSha,
    size: 84210,
    name: 'screenshot.png',
    mime: 'image/png',
  );

  // Valid 220x140 PNG generated with proper zlib/CRC chunks for clean demo thumbnail preview.
  static final Uint8List _tinyBluePng = base64Decode(
    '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',
  );

  final StreamController<BridgeEvent> _demoEvents =
      StreamController<BridgeEvent>.broadcast();

  static const PairingRecord _demoPairing = PairingRecord(
    deviceId: 'demo_ios_01',
    pairingId: 'demo',
    hosts: <String>['100.104.202.112'],
    port: 7414,
    fingerprint:
        'c0ffee00112233445566778899aabbccddeeff00112233445566778899aabbcc',
    macName: 'MacBook Pro',
    retention: RetentionPolicy.idle30Days,
  );

  final Map<String, List<Map<String, dynamic>>> _threadsByProfile =
      <String, List<Map<String, dynamic>>>{
        'work': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'A81D77E3',
            'title': 'Check the phone connection',
            'displayTitle': 'Check the phone connection',
            'status': 'working',
            'createdAt': '2026-12-26T00:40:00Z',
            'updatedAt': '2026-12-26T01:12:00Z',
            'finishedAt': null,
            'lastSeenAt': '2026-12-26T01:10:00Z',
            'laneKey': 'bridge-qa',
            'laneStatus': 'running',
            'unseenDone': false,
          },
          <String, dynamic>{
            'id': 'C19E41B0',
            'title': 'Check the release schedule',
            'displayTitle': 'Check the release schedule',
            'status': 'waiting',
            'createdAt': '2026-12-25T23:10:00Z',
            'updatedAt': '2026-12-26T00:50:00Z',
            'finishedAt': null,
            'lastSeenAt': '2026-12-26T00:50:00Z',
            'laneKey': null,
            'laneStatus': null,
            'unseenDone': false,
          },
          <String, dynamic>{
            'id': '4F0C2B9A',
            'title': 'Fix the login bug',
            'displayTitle': 'Fix the login bug',
            'status': 'done',
            'createdAt': '2026-12-25T21:00:00Z',
            'updatedAt': '2026-12-25T22:15:00Z',
            'finishedAt': '2026-12-25T22:15:00Z',
            'lastSeenAt': '2026-12-25T21:30:00Z',
            'laneKey': 'fix-login',
            'laneStatus': 'verified-done',
            'unseenDone': true,
          },
        ],
        'personal': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'P001',
            'title': 'Organize the weekend shopping list',
            'displayTitle': 'Organize the weekend shopping list',
            'status': 'done',
            'createdAt': '2026-12-24T11:00:00Z',
            'updatedAt': '2026-12-24T11:20:00Z',
            'finishedAt': '2026-12-24T11:20:00Z',
            'lastSeenAt': '2026-12-24T11:25:00Z',
            'laneKey': null,
            'laneStatus': null,
            'unseenDone': false,
          },
        ],
      };

  late final Map<String, List<Map<String, dynamic>>> _messagesByThread =
      <String, List<Map<String, dynamic>>>{
        '4F0C2B9A': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'm1',
            'role': 'owner',
            'source': 'voice',
            'createdAt': '2026-12-25T21:00:00Z',
            'laneKey': null,
            'segments': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'text',
                'text': 'Check the broken login button.',
              },
              <String, dynamic>{
                'type': 'file',
                'blob': <String, dynamic>{
                  'sha256': sampleImageSha,
                  'size': 48213,
                  'name': 'login.png',
                  'mime': 'image/png',
                },
              },
              <String, dynamic>{
                'type': 'missing_file',
                'name': 'previous-log.txt',
              },
            ],
            'evidence': const <Map<String, dynamic>>[],
          },
          <String, dynamic>{
            'id': 'm2',
            'role': 'system',
            'source': 'cli',
            'createdAt': '2026-12-25T21:01:00Z',
            'laneKey': null,
            'segments': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'text',
                'text': 'Thread renamed to "Fix the login bug".',
              },
            ],
            'evidence': const <Map<String, dynamic>>[],
          },
          <String, dynamic>{
            'id': 'm3',
            'role': 'lane',
            'source': 'cli',
            'createdAt': '2026-12-25T21:50:00Z',
            'laneKey': 'fix-login',
            'segments': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'text',
                'text': 'All widget tests passed after the padding fix.',
              },
            ],
            'evidence': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'url',
                'url': 'https://github.com/sleepycroc/dori-dock/pull/12',
              },
              <String, dynamic>{
                'type': 'file',
                'blob': <String, dynamic>{
                  'sha256': sampleReportSha,
                  'size': 120450,
                  'name': 'test-report.pdf',
                  'mime': 'application/pdf',
                },
              },
            ],
          },
          <String, dynamic>{
            'id': 'm4',
            'role': 'dori',
            'source': 'cli',
            'createdAt': '2026-12-25T22:15:00Z',
            'laneKey': null,
            'segments': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'text',
                'text': 'I fixed the login button alignment and verified it.',
              },
            ],
            'evidence': const <Map<String, dynamic>>[],
          },
        ],
      };

  @override
  BridgeConnectionPhase get phase => BridgeConnectionPhase.paired;

  @override
  PairingRecord? get pairing => _demoPairing;

  @override
  Stream<BridgeEvent> get events => _demoEvents.stream;

  @override
  Future<void> initialize({bool connectEvents = true}) async {}

  @override
  Future<Map<String, dynamic>> callChat(
    String method,
    Map<String, dynamic> params,
  ) async {
    return switch (method) {
      'profiles.list' => <String, dynamic>{
        'profiles': <Map<String, dynamic>>[
          <String, dynamic>{'id': 'work', 'name': 'Work Dori', 'selected': true},
          <String, dynamic>{
            'id': 'personal',
            'name': 'Personal Dori',
            'selected': false,
          },
        ],
      },
      'threads.list' => _listThreads(params),
      'threads.get' => _getThread(params),
      'threads.markSeen' => _markSeen(params),
      'threads.send' => _sendMessage(params),
      _ => const <String, dynamic>{},
    };
  }

  Map<String, dynamic> _listThreads(Map<String, dynamic> params) {
    final profile = params['profile'] as String? ?? 'work';
    final query = (params['query'] as String? ?? '').trim().toLowerCase();
    final list = _threadsByProfile[profile] ?? const <Map<String, dynamic>>[];
    final filtered = query.isEmpty
        ? list
        : list
              .where(
                (t) => (t['displayTitle'] as String)
                    .toLowerCase()
                    .contains(query),
              )
              .toList();
    return <String, dynamic>{'threads': filtered};
  }

  Map<String, dynamic> _getThread(Map<String, dynamic> params) {
    final profile = params['profile'] as String? ?? 'work';
    final threadId = params['thread'] as String? ?? '4F0C2B9A';
    final threads = _threadsByProfile[profile] ?? const <Map<String, dynamic>>[];
    final thread = threads.firstWhere(
      (t) => t['id'] == threadId,
      orElse: () => _threadsByProfile['work']!.last,
    );
    final messages =
        _messagesByThread[threadId] ?? const <Map<String, dynamic>>[];
    return <String, dynamic>{'thread': thread, 'messages': messages};
  }

  Map<String, dynamic> _markSeen(Map<String, dynamic> params) {
    final profile = params['profile'] as String? ?? 'work';
    final threadId = params['thread'] as String?;
    final list = _threadsByProfile[profile];
    if (list != null && threadId != null) {
      for (final item in list) {
        if (item['id'] == threadId) {
          item['unseenDone'] = false;
        }
      }
    }
    return const <String, dynamic>{};
  }

  Map<String, dynamic> _sendMessage(Map<String, dynamic> params) {
    final threadId = params['thread'] as String? ?? 'DEMO_NEW';
    return <String, dynamic>{
      'threadId': threadId,
      'messageId': params['idempotencyKey'] as String? ?? 'm_new',
      'status': 'working',
    };
  }

  @override
  Future<void> registerPushToken({
    required String provider,
    required String token,
  }) async {}

  @override
  Future<Map<String, dynamic>> fetchPushConfig() async =>
      const <String, dynamic>{};

  @override
  Future<Uint8List> downloadBlobBytes(String sha256) async => _tinyBluePng;

  @override
  Future<File> downloadBlobToCache(BlobMetadata blob) async {
    final file = File(
      '${Directory.systemTemp.path}/dori_dock_demo_${blob.sha256}/${blob.name}',
    );
    await file.parent.create(recursive: true);
    await file.writeAsBytes(_tinyBluePng, flush: true);
    return file;
  }

  @override
  void dispose() {
    unawaited(_demoEvents.close());
    super.dispose();
  }
}
