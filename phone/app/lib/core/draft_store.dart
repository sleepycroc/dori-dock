import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

typedef DraftKey = ({String profile, String? thread});

/// A submission keeps its original snapshot, but the same draft can be
/// reopened and moved by a different composer while delivery is pending.
class DraftSubmission {
  DraftSubmission._(this.key, this.text) : _location = key;

  final DraftKey key;
  final String text;
  DraftKey? _location;
}

class DraftStore extends ChangeNotifier {
  DraftStore(this._prefs);

  final SharedPreferences _prefs;
  final _pending = <DraftSubmission>{};
  final _moves = <DraftKey, Object>{};

  String _key(DraftKey key) =>
      'dori_dock.draft.${key.profile}.${key.thread ?? 'new'}';

  String read(DraftKey key) => _prefs.getString(_key(key)) ?? '';

  Future<bool> write(DraftKey key, String text) {
    _moves.remove(key);
    for (final submission in _pending) {
      if (submission._location == key && submission.text != text) {
        submission._location = null;
      }
    }
    return text.isEmpty
        ? _prefs.remove(_key(key))
        : _prefs.setString(_key(key), text);
  }

  DraftSubmission capture(DraftKey key) {
    final submission = DraftSubmission._(key, read(key));
    _pending.add(submission);
    return submission;
  }

  void release(DraftSubmission submission) => _pending.remove(submission);

  void clearSubmittedIfUnchanged(DraftSubmission submission, DraftKey? active) {
    final current = submission._location;
    if (current != null) {
      // Once moved, the original key may already belong to another draft.
      if (current == submission.key || _moves.containsKey(submission.key)) {
        unawaited(clearIfUnchanged(submission.key, submission.text));
      }
      if (current != submission.key) {
        unawaited(clearIfUnchanged(current, submission.text));
      }
    }
    // The preferences cache is the field model. Re-publish its current
    // value synchronously, never the text captured before awaiting delivery.
    if (active != null) unawaited(write(active, read(active)));
    notifyListeners();
  }

  Future<void> clearIfUnchanged(DraftKey key, String text) async {
    if (read(key) == text) await write(key, '');
  }

  Future<void> moveIfUnchanged(DraftKey from, DraftKey to, String text) async {
    if (from == to || text.isEmpty || read(from) != text) return;
    final existing = read(to);
    if (existing.isNotEmpty && existing != text) return;
    final move = _moves[from] = Object();
    for (final submission in _pending) {
      if (submission._location == from) submission._location = to;
    }
    try {
      if (!await write(to, text)) return;
      // Moving back or editing the source invalidates even a same-text copy.
      if (_moves[from] == move) await clearIfUnchanged(from, text);
    } finally {
      if (_moves[from] == move) _moves.remove(from);
    }
  }
}
