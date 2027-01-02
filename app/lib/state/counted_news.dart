import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';

/// How many of something wait for a moderator on each server, such as new reports, and when a
/// list of them is out of date.
class CountedNews extends ChangeNotifier {
  CountedNews(this._count);

  final Future<int> Function(String serverId) _count;

  /// Null until the server has said it.
  final _counts = <String, int?>{};
  final _versions = <String, int>{};
  bool _isDisposed = false;

  /// How many there nobody has looked after yet.
  int newOn(String serverId) => _counts[serverId] ?? 0;

  /// Changes whenever the list there may have changed.
  int versionOf(String serverId) => _versions[serverId] ?? 0;

  /// To call for a server whose number is about to be shown.
  void follow(String serverId) {
    if (_counts.containsKey(serverId)) return;
    _counts[serverId] = null;
    unawaited(_refresh(serverId));
  }

  /// A list that was just loaded had [count] new ones.
  void heard(String serverId, int count) {
    if (_isDisposed || _counts[serverId] == count) return;
    _counts[serverId] = count;
    notifyListeners();
  }

  void changed(String serverId) {
    _versions[serverId] = versionOf(serverId) + 1;
    if (_counts.containsKey(serverId)) unawaited(_refresh(serverId));
    notifyListeners();
  }

  /// To call after every new connection, since a change may have been missed.
  void reconnected() => [..._counts.keys].forEach(changed);

  void forget(String serverId) => _counts.remove(serverId);

  Future<void> _refresh(String serverId) async {
    final version = versionOf(serverId);
    try {
      final count = await _count(serverId);
      if (version == versionOf(serverId) && _counts.containsKey(serverId)) {
        heard(serverId, count);
      }
    } on ApiException {
      // The person may no longer see them. The next change or connection tries again.
      if (_counts[serverId] == null) _counts.remove(serverId);
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
