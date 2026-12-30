import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import '../../core/pairing_state.dart';

/// Destination route opened when a user taps a push notification.
@immutable
class PushThreadRoute {
  const PushThreadRoute({
    required this.profile,
    required this.threadId,
    this.seq,
    this.pairing,
  });

  final String profile;
  final String threadId;
  final int? seq;

  /// The pairing the Mac sent the push to, or null when the push names none.
  /// It must equal [PairingRecord.pairingId], or the push is not for this phone.
  final String? pairing;

  /// Text that [parsePushThreadRoute] reads back.
  String encode() => jsonEncode(<String, dynamic>{
    'profile': profile,
    'thread': threadId,
    if (seq != null) 'seq': seq,
    if (pairing != null) 'pairing': pairing,
  });

  @override
  bool operator ==(Object other) {
    return other is PushThreadRoute &&
        other.profile == profile &&
        other.threadId == threadId &&
        other.seq == seq &&
        other.pairing == pairing;
  }

  @override
  int get hashCode => Object.hash(profile, threadId, seq, pairing);

  @override
  String toString() =>
      'PushThreadRoute(profile: $profile, threadId: $threadId, seq: $seq, '
      'pairing: $pairing)';
}

/// What Android shows for a push. [route] is null for a phone that paired
/// without a push key: it gets the generic alert, which opens no thread.
@immutable
class PushAlert {
  const PushAlert({required this.title, this.body, this.route});

  final String title;
  final String? body;
  final PushThreadRoute? route;
}

/// Reads the route of a tapped notification: the map the iOS app sends, or the
/// JSON text the Android app stored with it. Both hold decrypted content only.
///
/// Returns `null` when required routing fields (`profile`, `thread`) are missing,
/// empty, or malformed.
PushThreadRoute? parsePushThreadRoute(Object? rawPayload) {
  final map = _coerceStringKeyedMap(rawPayload);
  return map == null ? null : _extractRouteFromFields(map);
}

/// Returns null for a push that is not for [pairing] or cannot be decrypted
/// with its key. Such a push must not be shown.
Future<PushAlert?> openFcmPush(
  Map<String, dynamic> data,
  PairingRecord pairing,
) async {
  final pairingId = pairing.pairingId;
  final title = _nonEmptyString(data['title']);
  if (pairingId == null || title == null || data['pairing'] != pairingId) {
    return null;
  }
  final sealed = data['sealed'];
  final key = pairing.pushKey;
  if (sealed == null && key == null) {
    return PushAlert(title: title);
  }
  if (sealed is! String || key == null) {
    return null;
  }
  final content = await _unseal(sealed, key: key, pairingId: pairingId);
  final route = _extractRouteFromFields({...?content, 'pairing': pairingId});
  if (route == null) {
    return null;
  }
  return PushAlert(
    title: title,
    body: _nonEmptyString(content?['title']),
    route: route,
  );
}

Future<Map<String, dynamic>?> _unseal(
  String sealed, {
  required String key,
  required String pairingId,
}) async {
  final cipher = AesGcm.with256bits();
  final macLength = cipher.macAlgorithm.macLength;
  try {
    final bytes = base64Decode(sealed);
    if (bytes.length < cipher.nonceLength + macLength) return null;
    final plaintext = await cipher.decrypt(
      SecretBox.fromConcatenation(
        bytes,
        nonceLength: cipher.nonceLength,
        macLength: macLength,
      ),
      secretKey: SecretKey(base64Decode(key)),
      aad: utf8.encode(pairingId),
    );
    return _coerceDynamicMap(jsonDecode(utf8.decode(plaintext)));
  } on SecretBoxAuthenticationError {
    return null;
  } on FormatException {
    return null;
  }
}

Map<String, dynamic>? _coerceStringKeyedMap(Object? raw) {
  if (raw == null) {
    return null;
  }
  if (raw is String) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    try {
      final decoded = jsonDecode(trimmed);
      return _coerceDynamicMap(decoded);
    } on FormatException {
      return null;
    }
  }
  return _coerceDynamicMap(raw);
}

Map<String, dynamic>? _coerceDynamicMap(Object? raw) {
  if (raw is! Map) {
    return null;
  }
  final result = <String, dynamic>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    if (key is! String) {
      return null;
    }
    result[key] = entry.value;
  }
  return result;
}

PushThreadRoute? _extractRouteFromFields(Map<String, dynamic> fields) {
  final profile = _nonEmptyString(fields['profile']);
  final thread = _nonEmptyString(fields['thread']);
  if (profile == null || thread == null) {
    return null;
  }

  int? seq;
  if (fields.containsKey('seq') && fields['seq'] != null) {
    seq = _parsePositiveSeq(fields['seq']);
    if (seq == null) {
      return null;
    }
  }

  return PushThreadRoute(
    profile: profile,
    threadId: thread,
    seq: seq,
    pairing: _nonEmptyString(fields['pairing']),
  );
}

String? _nonEmptyString(Object? value) {
  if (value is! String) {
    return null;
  }
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

int? _parsePositiveSeq(Object? raw) {
  if (raw is int) {
    return raw >= 1 ? raw : null;
  }
  if (raw is String) {
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(raw)) {
      return null;
    }
    return int.tryParse(raw);
  }
  return null;
}
