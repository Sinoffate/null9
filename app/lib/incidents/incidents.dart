import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import 'incident.dart';
import 'incident_api.dart';
import 'write_up_draft.dart';

/// The timelines of what broke, for those on screen.
class Incidents extends ChangeNotifier {
  Incidents(this._api);

  final IncidentApi _api;

  final Map<String, IncidentTimeline> _known = {};

  /// The write-ups that someone began, so that nothing is lost or posted twice when their
  /// window closes.
  final Map<String, WriteUpDraft> drafts = {};

  /// How many places show each of them.
  final Map<String, int> _shown = {};
  final Set<String> _failed = {};
  final Set<String> _loading = {};
  final Set<String> _stale = {};
  final Map<String, Timer> _later = {};
  bool _isDisposed = false;

  static const _pause = Duration(seconds: 5);

  /// Null until the server said so.
  IncidentTimeline? of(String id) => _known[id];

  /// Whether the last try did not work out. The next one comes by itself.
  bool hasFailed(String id) => _failed.contains(id);

  /// Loads a timeline, and keeps it up to date until [hide].
  void show(String id) {
    _shown[id] = (_shown[id] ?? 0) + 1;
    if (!_known.containsKey(id) || _stale.contains(id)) unawaited(load(id));
  }

  void hide(String id) {
    final left = _shown[id]! - 1;
    if (left > 0) {
      _shown[id] = left;
      return;
    }
    _shown.remove(id);
    _later.remove(id)?.cancel();
  }

  /// To call when the server says that one of them changed.
  void changed(String id) {
    _stale.add(id);
    if (_shown.containsKey(id)) unawaited(load(id));
  }

  /// To call when any of them may have changed.
  void missed() =>
      {..._known.keys, ..._loading, ..._shown.keys}.forEach(changed);

  Future<void> load(String id) async {
    _later.remove(id)?.cancel();
    // The one that is running starts over, as its answer may be from before.
    if (!_loading.add(id)) {
      _stale.add(id);
      return;
    }
    do {
      _stale.remove(id);
      try {
        final timeline = await _api.show(id);
        if (_isDisposed) return;
        _known[id] = timeline;
        _failed.remove(id);
      } on ApiException catch (error) {
        if (_isDisposed) return;
        // Otherwise the person may no longer be allowed to see it.
        if (!error.isPassing) _known.remove(id);
        _failed.add(id);
      }
      notifyListeners();
    } while (_stale.contains(id) && _shown.containsKey(id));
    _loading.remove(id);
    if (_failed.contains(id) && _shown.containsKey(id)) {
      _later[id] = Timer(_pause, () => load(id));
    }
  }

  /// Does something to one of them, and looks at it again whether or not it worked. Throws an
  /// [ApiException].
  Future<T> _change<T>(String id, Future<T> Function() how) async {
    try {
      return await how();
    } finally {
      if (!_isDisposed) changed(id);
    }
  }

  Future<void> addMessage(String id, String messageId) =>
      _change(id, () => _api.addMessage(id, messageId));

  Future<void> addWords(String id, String words, {required DateTime? at}) =>
      _change(id, () => _api.addWords(id, words, at: at));

  Future<void> removeEntry(String id, String entryId) =>
      _change(id, () => _api.removeEntry(id, entryId));

  /// Puts this person in charge, unless someone else than in [seen] is by now.
  Future<void> takeOver(Incident seen) =>
      _change(seen.id, () => _api.takeOver(seen.id, insteadOf: seen.inCharge));

  @override
  void dispose() {
    _isDisposed = true;
    for (final timer in _later.values) {
      timer.cancel();
    }
    super.dispose();
  }
}
