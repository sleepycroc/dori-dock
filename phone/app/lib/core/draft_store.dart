import 'package:shared_preferences/shared_preferences.dart';

typedef DraftKey = ({String profile, String? thread});

class DraftStore {
  const DraftStore(this._prefs);

  final SharedPreferences _prefs;

  String _key(DraftKey key) =>
      'dori_dock.draft.${key.profile}.${key.thread ?? 'new'}';

  String read(DraftKey key) => _prefs.getString(_key(key)) ?? '';

  Future<bool> write(DraftKey key, String text) => text.isEmpty
      ? _prefs.remove(_key(key))
      : _prefs.setString(_key(key), text);

  Future<void> clearIfUnchanged(DraftKey key, String text) async {
    if (read(key) == text) await write(key, '');
  }

  Future<void> moveIfUnchanged(DraftKey from, DraftKey to, String text) async {
    if (from == to || text.isEmpty || read(from) != text) return;
    final existing = read(to);
    if (existing.isNotEmpty && existing != text) return;
    if (!await write(to, text)) return;
    // Another composer may have edited the source during the write.
    await clearIfUnchanged(from, text);
  }
}
