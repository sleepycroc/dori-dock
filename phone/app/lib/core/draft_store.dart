import 'dart:async';

import 'package:flutter/foundation.dart';

typedef DraftKey = ({String profile, String? thread});

/// A handoff moves the same revision. Editing replaces it, so a late receipt
/// can follow a move without clearing a newer edit, even one with equal text.
class DraftSnapshot {
  DraftSnapshot._(this._key, this.text);

  DraftKey _key;
  final String text;
}

class DraftStore extends ChangeNotifier {
  final _entries = <DraftKey, DraftSnapshot>{};

  DraftSnapshot? capture(DraftKey key) => _entries[key];
  String read(DraftKey key) => capture(key)?.text ?? '';

  void set(DraftKey key, String text) {
    if (read(key) == text) return;
    if (text.isEmpty) {
      _entries.remove(key);
    } else {
      _entries[key] = DraftSnapshot._(key, text);
    }
    notifyListeners();
  }

  void clearIfUnchanged(DraftSnapshot? snapshot) {
    if (snapshot == null || capture(snapshot._key) != snapshot) return;
    _entries.remove(snapshot._key);
    notifyListeners();
  }

  void retarget(DraftKey from, DraftKey to, DraftSnapshot? entry) {
    if (from == to || entry == null || capture(from) != entry) return;
    final existing = read(to);
    if (existing.isNotEmpty && existing != entry.text) return;
    _entries.remove(from);
    entry._key = to;
    _entries[to] = entry;
    // didUpdateWidget can move a draft during build. Only the notification
    // to other mounted composers needs to wait, never the move itself.
    scheduleMicrotask(notifyListeners);
  }
}
