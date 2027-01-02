import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/live_updates.dart';
import '../api/null9_api.dart';
import '../state/session.dart';
import 'models.dart';

/// The waiting list of one channel, for as long as something shows it. All of it comes from
/// the server, and nothing is kept on this device.
class FollowedList extends ChangeNotifier {
  FollowedList(
    this._session,
    this.channelId, {
    this.onNews,
    this._retryAfter = const Duration(seconds: 2),
  }) {
    _listening = [
      _session.waitingNews.listen(_hear),
      _session.waitingMisses.listen((_) => unawaited(load())),
    ];
    unawaited(load());
  }

  final Session _session;
  final String channelId;

  /// Gets what was there before each live update. Not for what was only loaded.
  final void Function(WaitingList? before, WaitingList? now)? onNews;

  /// How long to wait after a first failure to load. It doubles with each one.
  final Duration _retryAfter;
  static const _longestWait = Duration(seconds: 30);

  late final List<StreamSubscription<void>> _listening;
  Timer? _retry;
  bool _isDisposed = false;

  /// Counts the loads and the live updates. An answer from before the latest one is old: each
  /// update has the whole list, and another one follows every change.
  int _count = 0;

  /// Null if there is none.
  WaitingList? get list => _list;
  WaitingList? _list;

  /// Whether the server has said what there is.
  bool get isLoaded => _isLoaded;
  bool _isLoaded = false;

  Future<void> load([Duration? wait]) async {
    final count = ++_count;
    _retry?.cancel();
    final WaitingList? list;
    try {
      list = await _session.api.waitingLists.show(channelId);
    } on ApiException {
      if (count != _count || _isDisposed) return;
      final now = wait ?? _retryAfter;
      final next = now * 2;
      _retry = Timer(
        now,
        () => unawaited(load(next > _longestWait ? _longestWait : next)),
      );
      return;
    }
    if (count == _count && !_isDisposed) _set(list);
  }

  void _hear(LiveWaitingList news) {
    if (news.channelId != channelId) return;
    _count++;
    _retry?.cancel();
    final before = _list;
    final wasLoaded = _isLoaded;
    _list = news.list;
    _isLoaded = true;
    if (wasLoaded) onNews?.call(before, news.list);
    notifyListeners();
  }

  void _set(WaitingList? list) {
    _list = list;
    _isLoaded = true;
    notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _retry?.cancel();
    for (final one in _listening) {
      unawaited(one.cancel());
    }
    super.dispose();
  }
}
