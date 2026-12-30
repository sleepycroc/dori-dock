import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:dori_dock/core/pairing_state.dart';
import 'package:dori_dock/features/push/push_payload.dart';

import '../helpers/sealed_push.dart';

PairingRecord _pairing({
  String? id = 'pair_test',
  String? key,
  bool keyed = true,
}) => PairingRecord(
  deviceId: 'dev_test',
  pairingId: id,
  pushKey: keyed ? key ?? testPushKey : null,
  hosts: const ['localhost'],
  port: 7414,
  fingerprint: 'c0ffee',
  macName: 'Mac',
  retention: RetentionPolicy.forever,
);

const _content = <String, Object?>{
  'title': 'Fix the login bug',
  'profile': 'work',
  'thread': '4F0C2B9A',
  'seq': 42,
};

void main() {
  const route = PushThreadRoute(
    profile: 'work',
    threadId: '4F0C2B9A',
    seq: 42,
    pairing: 'pair_test',
  );

  Map<String, dynamic> message(String? sealed, {String? pairing}) => {
    'title': 'Dori finished a task',
    'pairing': pairing ?? 'pair_test',
    'sealed': ?sealed,
  };

  test('opens the sealed push of proto/fixtures', () async {
    final vector = jsonDecode(
      File('../proto/fixtures/push-sealed.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final alert = await openFcmPush(
      message(vector['sealed'] as String, pairing: vector['pairing'] as String),
      _pairing(id: vector['pairing'] as String, key: vector['key'] as String),
    );
    final content = vector['content'] as Map<String, dynamic>;
    expect(alert!.title, 'Dori finished a task');
    expect(alert.body, content['title']);
    expect(alert.route!.threadId, content['thread']);
    expect(alert.route!.seq, content['seq']);
  });

  test('a decrypted route survives being stored with a notification', () async {
    final sealed = await sealPush(_content, pairing: 'pair_test');
    final alert = await openFcmPush(message(sealed), _pairing());
    expect(alert!.route, route);
    expect(parsePushThreadRoute(alert.route!.encode()), route);
  });

  test('opens nothing that is not sealed for this pairing', () async {
    final sealed = await sealPush(_content, pairing: 'pair_test');
    final otherKey = base64Encode(List.filled(32, 8));
    final otherPairing = await sealPush(_content, pairing: 'pair_other');
    for (final (data, pairing) in [
      (message(sealed, pairing: 'pair_other'), _pairing()),
      (message(sealed)..remove('pairing'), _pairing()),
      (message(sealed), _pairing(key: otherKey)),
      (message(sealed), _pairing(keyed: false)),
      (message(sealed), _pairing(id: null)),
      (message(otherPairing), _pairing()),
      (message(null), _pairing()),
      (message('AAAA'), _pairing()),
      (message('not base64'), _pairing()),
      (message(await sealPush({}, pairing: 'pair_test')), _pairing()),
    ]) {
      expect(await openFcmPush(data, pairing), isNull, reason: '$data');
    }
  });

  test('never reads the thread from clear fields', () async {
    final alert = await openFcmPush({
      ...message(null),
      ..._content,
      'title': 'Dori finished a task',
    }, _pairing(keyed: false));
    expect(alert!.title, 'Dori finished a task');
    expect((alert.body, alert.route), (null, null));
  });

  final malformed = <String, Object?>{
    'nothing': null,
    'text that is not JSON': 'not json',
    'a JSON list': '[1]',
    'an unopened push': <String, Object?>{
      'aps': <String, Object?>{},
      'doriDock': <String, Object?>{'pairing': 'pair_test', 'sealed': 'AAAA'},
    },
    'no profile': <String, Object?>{'thread': '4F0C2B9A'},
    'no thread': <String, Object?>{'profile': 'work'},
    'blank thread': <String, Object?>{'profile': 'work', 'thread': ' '},
    'thread that is not text': <String, Object?>{'profile': 'work', 'thread': 7},
    'seq that is not a number': <String, Object?>{
      'profile': 'work',
      'thread': '4F0C2B9A',
      'seq': 'x',
    },
  };
  for (final MapEntry(key: name, value: payload) in malformed.entries) {
    test('a tap opens nothing for $name', () {
      expect(parsePushThreadRoute(payload), isNull);
    });
  }
}
