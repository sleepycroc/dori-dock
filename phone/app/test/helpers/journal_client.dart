import 'dart:async';

import 'package:dori_dock/core/api_client.dart';
import 'package:dori_dock/core/identity.dart';
import 'package:dori_dock/core/settings_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_chat_api_client.dart';

// Like SendJournal, deliver once per UUID even when recording history fails.
class JournalClient extends FakeChatApiClient {
  JournalClient(SharedPreferences prefs)
    : super(
        secureStore: InMemorySecureStore(),
        settingsStore: AppSettingsStore(prefs),
      );

  final deliveries = <String, Map<String, dynamic>>{};
  final retry = Completer<void>();
  final voice = Completer<void>();
  final history = Completer<void>();
  bool returnOldReceipt = false;

  @override
  Future<Map<String, dynamic>> callChat(
    String method,
    Map<String, dynamic> params,
  ) async {
    final result = await super.callChat(method, params);
    if (method != 'threads.send') return result;
    if (params['source'] == 'voice') {
      await voice.future;
      return result;
    }
    final id = params['idempotencyKey'] as String;
    if (returnOldReceipt) {
      return {...result, 'messageId': deliveries.keys.first};
    }
    final first = deliveries.isEmpty;
    deliveries.putIfAbsent(id, () => params);
    if (first) {
      await history.future;
      throw const BridgeApiException(
        code: 'app_error',
        statusCode: 502,
        message: 'History insertion failed',
      );
    }
    await retry.future;
    return result;
  }
}
