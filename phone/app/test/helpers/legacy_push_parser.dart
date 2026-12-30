// Exercises the routing fields of an unencrypted notification.
import 'dart:convert';

import 'package:flutter/foundation.dart';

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

  /// Device id of the pairing the notification was shown under. The phone adds
  /// it; it is null when that pairing is unknown.
  final String? pairing;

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

/// Alert fields plus routing data parsed from an FCM data-only payload.
@immutable
class FcmNotificationPayload {
  const FcmNotificationPayload({
    required this.title,
    required this.body,
    required this.route,
    required this.notificationId,
    required this.serializedPayload,
  });

  final String title;
  final String body;
  final PushThreadRoute route;
  final int notificationId;
  final String serializedPayload;
}

/// Pure function mapping either an APNs payload map, an FCM data map, or a
/// JSON-encoded string of either shape into a [PushThreadRoute].
///
/// Supported shapes:
/// - APNs: `{"aps": {...}, "doriDock": {"profile": "...", "thread": "...", "seq": 42}}`
/// - FCM: `{"title": "...", "body": "...", "profile": "...", "thread": "...", "seq": "42"}`
///
/// Either shape may carry a `pairing` key next to these, see
/// [PushThreadRoute.pairing].
///
/// Returns `null` when required routing fields (`profile`, `thread`) are missing,
/// empty, or malformed.
PushThreadRoute? parsePushThreadRoute(Object? rawPayload) {
  final map = _coerceStringKeyedMap(rawPayload);
  if (map == null) {
    return null;
  }

  final nested = map['doriDock'];
  if (map.containsKey('doriDock')) {
    final doriDockMap = _coerceDynamicMap(nested);
    if (doriDockMap == null) {
      return null;
    }
    return _extractRouteFromFields(doriDockMap, map['pairing']);
  }

  return _extractRouteFromFields(map, map['pairing']);
}

FcmNotificationPayload? parseFcmNotificationPayload(
  Map<String, dynamic> rawData, {
  required String pairing,
}) {
  final route = parsePushThreadRoute(rawData);
  if (route == null) {
    return null;
  }
  final titleRaw = rawData['title'];
  final bodyRaw = rawData['body'];
  if (titleRaw is! String || titleRaw.trim().isEmpty) {
    return null;
  }
  if (bodyRaw != null && bodyRaw is! String) {
    return null;
  }
  final title = titleRaw.trim();
  final body = (bodyRaw as String?) ?? '';
  final idSeed = route.seq ?? Object.hash(route.profile, route.threadId);
  final notificationId = idSeed.abs() & 0x7fffffff;
  final serialized = jsonEncode(<String, dynamic>{
    'profile': route.profile,
    'thread': route.threadId,
    if (route.seq != null) 'seq': route.seq.toString(),
    'pairing': pairing,
  });
  return FcmNotificationPayload(
    title: title,
    body: body,
    route: route,
    notificationId: notificationId,
    serializedPayload: serialized,
  );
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

PushThreadRoute? _extractRouteFromFields(
  Map<String, dynamic> fields,
  Object? pairing,
) {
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
    pairing: _nonEmptyString(pairing),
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
