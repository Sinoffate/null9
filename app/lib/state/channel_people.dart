import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';

/// Who can see the channels whose people are on screen. The server works it out, with the
/// rules that also decide who gets the messages.
class ChannelPeople extends ChangeNotifier {
  ChannelPeople(this._api);

  final Null9Api _api;

  final Map<String, Set<String>> _known = {};

  /// How many places show the people of a channel.
  final Map<String, int> _shown = {};
  final Set<String> _failed = {};
  final Set<String> _loading = {};
  final Set<String> _stale = {};
  final Map<String, Timer> _later = {};
  bool _isDisposed = false;

  static const _pause = Duration(seconds: 5);

  /// The ids of those who can see a channel. Null until the server said so.
  Set<String>? of(String channelId) => _known[channelId];

  /// Whether the last try did not work out. The next one comes by itself.
  bool hasFailed(String channelId) => _failed.contains(channelId);

  /// Loads the people of a channel, and keeps them up to date until [hide].
  void show(String channelId) {
    _shown[channelId] = (_shown[channelId] ?? 0) + 1;
    if (!_known.containsKey(channelId) || _stale.contains(channelId)) {
      unawaited(_load(channelId));
    }
  }

  void hide(String channelId) {
    final left = _shown[channelId]! - 1;
    if (left > 0) {
      _shown[channelId] = left;
      return;
    }
    _shown.remove(channelId);
    _later.remove(channelId)?.cancel();
  }

  /// To call when someone came, left, or may see something else.
  void changed() {
    _stale.addAll(_known.keys);
    _stale.addAll(_loading);
    _shown.keys.forEach(_load);
  }

  Future<void> _load(String channelId) async {
    _later.remove(channelId)?.cancel();
    // The one that is running starts over, as its answer may be from before.
    if (!_loading.add(channelId)) return;
    do {
      _stale.remove(channelId);
      try {
        final people = await _api.viewers(channelId);
        if (_isDisposed) return;
        _known[channelId] = people;
        _failed.remove(channelId);
      } on ApiException {
        if (_isDisposed) return;
        // Whoever was there may no longer be allowed.
        _known.remove(channelId);
        _failed.add(channelId);
      }
      notifyListeners();
    } while (_stale.contains(channelId) && _shown.containsKey(channelId));
    _loading.remove(channelId);
    if (_failed.contains(channelId) && _shown.containsKey(channelId)) {
      _later[channelId] = Timer(_pause, () => _load(channelId));
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    for (final timer in _later.values) {
      timer.cancel();
    }
    super.dispose();
  }
}
