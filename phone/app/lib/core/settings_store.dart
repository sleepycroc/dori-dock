import 'package:shared_preferences/shared_preferences.dart';

class AppSettings {
  const AppSettings({
    this.speechLocale = 'ko-KR',
    this.readRepliesAloud = true,
    this.autoSendOnSpeechPause = true,
  });

  final String speechLocale;
  final bool readRepliesAloud;
  final bool autoSendOnSpeechPause;

  AppSettings copyWith({
    String? speechLocale,
    bool? readRepliesAloud,
    bool? autoSendOnSpeechPause,
  }) {
    return AppSettings(
      speechLocale: speechLocale ?? this.speechLocale,
      readRepliesAloud: readRepliesAloud ?? this.readRepliesAloud,
      autoSendOnSpeechPause:
          autoSendOnSpeechPause ?? this.autoSendOnSpeechPause,
    );
  }
}

class AppSettingsStore {
  const AppSettingsStore(this._prefs);

  static const String speechLocaleKey = 'dori_dock.settings.speech_locale';
  static const String readRepliesAloudKey =
      'dori_dock.settings.read_replies_aloud';
  static const String autoSendOnSpeechPauseKey =
      'dori_dock.settings.auto_send_on_speech_pause';
  static const String lastEventSeqPrefix = 'dori_dock.events.last_seq.';
  static const String selectedProfileKey = 'dori_dock.chat.selected_profile';
  static const String selectedViewPrefix = 'dori_dock.view.';
  static const String draftPrefix = 'dori_dock.draft.';
  static const String androidPushConfigKey = 'dori_dock.push.android_config';
  static const String staleFcmTokenKey = 'dori_dock.push.stale_fcm_token';
  static const String registeredPushTokenPrefix =
      'dori_dock.push.registered_token.';
  static const unpairedKey = 'dori_dock.unpaired';

  final SharedPreferences _prefs;

  // Remains readable even if secure storage is unavailable during revocation.
  String? get unpairedDeviceId => _prefs.getString(unpairedKey);

  Future<bool> markUnpaired(String deviceId) =>
      _prefs.setString(unpairedKey, deviceId);

  Future<bool> clearUnpairedMarker() => _prefs.remove(unpairedKey);

  AppSettings load() {
    return AppSettings(
      speechLocale: _prefs.getString(speechLocaleKey) ?? 'ko-KR',
      readRepliesAloud: _prefs.getBool(readRepliesAloudKey) ?? true,
      autoSendOnSpeechPause: _prefs.getBool(autoSendOnSpeechPauseKey) ?? true,
    );
  }

  Future<void> setSpeechLocale(String locale) async {
    await _prefs.setString(speechLocaleKey, locale);
  }

  Future<void> setReadRepliesAloud(bool enabled) async {
    await _prefs.setBool(readRepliesAloudKey, enabled);
  }

  Future<void> setAutoSendOnSpeechPause(bool enabled) async {
    await _prefs.setBool(autoSendOnSpeechPauseKey, enabled);
  }

  int loadLastEventSeq(String deviceId) {
    return _prefs.getInt('$lastEventSeqPrefix$deviceId') ?? 0;
  }

  Future<void> saveLastEventSeq(String deviceId, int seq) async {
    if (!await _prefs.setInt('$lastEventSeqPrefix$deviceId', seq)) {
      throw StateError('Failed to save event cursor');
    }
  }

  Future<void> clearLastEventSeq(String deviceId) async {
    await _prefs.remove('$lastEventSeqPrefix$deviceId');
  }

  String? loadSelectedProfile() => _prefs.getString(selectedProfileKey);

  Future<void> saveSelectedProfile(String profileId) async {
    await _prefs.setString(selectedProfileKey, profileId);
  }

  String? loadSelectedView(String profile) =>
      _prefs.getString('$selectedViewPrefix$profile');

  Future<void> saveSelectedView(String profile, String viewId) async {
    await _prefs.setString('$selectedViewPrefix$profile', viewId);
  }

  /// The unsent composer text for [thread], or for a new conversation when
  /// [thread] is null.
  String loadDraft(String profile, String? thread) =>
      _prefs.getString(_draftKey(profile, thread)) ?? '';

  /// Saves the composer text, removing the draft when [text] is empty.
  Future<void> saveDraft(String profile, String? thread, String text) async {
    final key = _draftKey(profile, thread);
    if (text.isEmpty) {
      await _prefs.remove(key);
    } else {
      await _prefs.setString(key, text);
    }
  }

  static String _draftKey(String profile, String? thread) =>
      '$draftPrefix$profile.${thread ?? 'new'}';

  String? loadPersistedAndroidPushConfig() =>
      _prefs.getString(androidPushConfigKey);

  Future<void> savePersistedAndroidPushConfig(String encodedConfig) async {
    await _prefs.setString(androidPushConfigKey, encodedConfig);
  }

  Future<void> clearPersistedAndroidPushConfig() async {
    await _prefs.remove(androidPushConfigKey);
  }

  String? loadRegisteredPushToken({
    required String deviceId,
    required String provider,
  }) {
    return _prefs.getString('$registeredPushTokenPrefix$deviceId.$provider');
  }

  Future<void> saveRegisteredPushToken({
    required String deviceId,
    required String provider,
    required String token,
  }) async {
    await _prefs.setString(
      '$registeredPushTokenPrefix$deviceId.$provider',
      token,
    );
  }

  /// Whether FCM still has to be told to reject an ended pairing's token.
  bool get hasStaleFcmToken => _prefs.getBool(staleFcmTokenKey) ?? false;

  Future<void> clearStaleFcmToken() async {
    await _prefs.remove(staleFcmTokenKey);
  }

  Future<void> clearPushState(String deviceId) async {
    // Deleting the token needs these options and the network, so what is left
    // to do has to outlive them.
    if (_prefs.containsKey(androidPushConfigKey)) {
      await _prefs.setBool(staleFcmTokenKey, true);
    }
    await _prefs.remove(androidPushConfigKey);
    if (deviceId.isNotEmpty) {
      await _prefs.remove('$registeredPushTokenPrefix$deviceId.apns');
      await _prefs.remove('$registeredPushTokenPrefix$deviceId.fcm');
    }
  }
}
