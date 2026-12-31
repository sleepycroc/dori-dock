import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef DraftKey = ({String profile, String? thread});

const _prefix = 'dori_dock.draft.';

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
    for (final name in _prefs.getKeys().where((k) => k.startsWith(_prefix))) {
      final text = _prefs.getString(name);
      if (text != null && text.isNotEmpty) {
        _entries[name] = DraftSnapshot._(name, text);
      }
    }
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
    _publish({name: text});
  }

  void clearIfUnchanged(DraftSnapshot snapshot) {
    final name = snapshot._location;
    if (_entries[name] != snapshot) return;
    _entries.remove(name);
    _publish({name: ''});
  }

  void retarget(DraftKey from, DraftKey to, String text) {
    final entry = capture(from);
    if (from == to || entry == null || entry.text != text) return;
    final existing = read(to);
    if (existing.isNotEmpty && existing != text) return;
    _entries.remove(from.name);
    entry._location = to.name;
    _entries[to.name] = entry;
    _publish({to.name: text, from.name: ''});
  }

  // Queue immutable values, not references to entries that may move again.
  // Write the destination before deleting the source, even on a slow device.
  void _publish(Map<String, String> changes) {
    _tail = _tail.then((_) async {
      for (final change in changes.entries) {
        final saved = await (change.value.isEmpty
            ? _prefs.remove(change.key)
            : _prefs.setString(change.key, change.value));
        if (!saved) throw StateError('Could not persist composer text');
      }
    }).catchError((Object error, StackTrace stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack),
      );
    });
    // A handoff can happen during didUpdateWidget. Other mounted composers
    // must not rebuild until that build has finished.
    scheduleMicrotask(notifyListeners);
  }
}
