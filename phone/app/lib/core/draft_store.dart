import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef DraftKey = ({String profile, String? thread});

const _prefix = 'dori_dock.draft.';
const _storageKey = 'dori_dock.drafts.v1';

extension on DraftKey {
  String get name => '$_prefix$profile.${thread ?? 'new'}';
}

/// Edits replace this object, but a handoff moves it. A pending send can
/// therefore follow the original text even if its composer was closed.
class DraftSnapshot {
  DraftSnapshot._(this._location, this.text);

  String _location;
  final String text;
}

class DraftStore extends ChangeNotifier {
  DraftStore(this._prefs) {
    final legacy = _prefs.getKeys().where((k) => k.startsWith(_prefix)).toList();
    final saved = _prefs.getString(_storageKey);
    // Even an empty snapshot supersedes every old key. A crash during cleanup
    // must never cause the next launch to re-import a retired draft.
    final values = saved == null
        ? {for (final name in legacy) name: _prefs.getString(name)}
        : (jsonDecode(saved) as Map<String, dynamic>);
    for (final entry in values.entries) {
      final text = entry.value;
      if (text is String && text.isNotEmpty) {
        _entries[entry.key] = DraftSnapshot._(entry.key, text);
      }
    }
    if (legacy.isNotEmpty) _persist(legacy: legacy);
  }

  final SharedPreferences _prefs;
  final _entries = <String, DraftSnapshot>{};
  Future<void> _tail = Future.value();

  Future<void> flush() => _tail;

  DraftSnapshot? capture(DraftKey key) => _entries[key.name];
  String read(DraftKey key) => capture(key)?.text ?? '';

  void set(DraftKey key, String text) {
    if (read(key) == text) return;
    final name = key.name;
    if (text.isEmpty) {
      _entries.remove(name);
    } else {
      _entries[name] = DraftSnapshot._(name, text);
    }
    _publish();
  }

  void clearIfUnchanged(DraftSnapshot snapshot) {
    final name = snapshot._location;
    if (_entries[name] != snapshot) return;
    _entries.remove(name);
    _publish();
  }

  void retarget(DraftKey from, DraftKey to, String text) {
    final entry = capture(from);
    if (from == to || entry == null || entry.text != text) return;
    final existing = read(to);
    if (existing.isNotEmpty && existing != text) return;
    _entries.remove(from.name);
    entry._location = to.name;
    _entries[to.name] = entry;
    _publish();
  }

  void _publish() {
    _persist();
    // A handoff can happen during didUpdateWidget. Other mounted composers
    // must not rebuild until that build has finished.
    scheduleMicrotask(notifyListeners);
  }

  // Freeze the entire operation before queuing it. A restart can recover
  // either side of a move, never a copy at both locations.
  void _persist({List<String> legacy = const []}) {
    final snapshot = jsonEncode({
      for (final entry in _entries.entries) entry.key: entry.value.text,
    });
    _tail = _tail.then((_) async {
      if (!await _prefs.setString(_storageKey, snapshot)) {
        throw StateError('Could not persist composer text');
      }
      for (final name in legacy) {
        if (!await _prefs.remove(name)) {
          throw StateError('Could not remove legacy composer text');
        }
      }
    }).catchError((Object error, StackTrace stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
    });
  }
}
