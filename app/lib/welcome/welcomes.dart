import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import 'models.dart';

/// The message of the day of each server that the person is on.
class Welcomes extends ChangeNotifier {
  Welcomes(this._api, {required this._isOn});

  final Null9Api _api;

  /// Whether the person sees any of this. See `Settings.triesLater`.
  final bool Function() _isOn;

  /// By server. Null for one that is too old for this.
  final _known = <String, Welcome?>{};
  final _loading = <String, Future<void>>{};
  final _again = <String>{};
  final _later = <String, Timer>{};
  final _ends = <String, Timer>{};

  /// The messages that the person put away here. The server may not know it yet.
  final _seen = <String>{};
  bool _isDisposed = false;

  static const _pause = Duration(seconds: 10);

  /// Null while it loads and from a server that is too old. Asks for it once it is needed.
  Welcome? of(String? serverId) {
    if (serverId == null || !_isOn()) return null;
    if (!_known.containsKey(serverId) &&
        !_later.containsKey(serverId) &&
        !_loading.containsKey(serverId)) {
      unawaited(_load(serverId));
    }
    return _known[serverId];
  }

  /// Null if there is none now.
  DailyMessage? messageOf(String? serverId) => switch (of(serverId)?.message) {
    final message? when !message.hasEnded => message,
    _ => null,
  };

  /// The same, if the person has not seen it yet.
  DailyMessage? newMessageOf(String? serverId) => switch (messageOf(serverId)) {
    final message? when message.isNew && !_seen.contains(message.id) => message,
    _ => null,
  };

  Future<void> _load(String serverId) {
    _later.remove(serverId)?.cancel();
    if (_loading[serverId] case final loading?) {
      _again.add(serverId);
      return loading;
    }
    late final Future<void> loading;
    return loading = _loading[serverId] = _loadNow(serverId, () => loading);
  }

  Future<void> _loadNow(String serverId, Future<void> Function() own) async {
    // So that [own] is known, and nobody is told anything while something is drawn.
    await null;
    // Someone can leave a server and join it again meanwhile.
    bool isGone() => _isDisposed || _loading[serverId] != own();
    do {
      _again.remove(serverId);
      try {
        final found = await _api.welcome(serverId);
        if (isGone()) return;
        _known[serverId] = found;
        _watchEnd(serverId, found?.message);
        if (found?.message case DailyMessage(:final id, isNew: true)
            when _seen.contains(id)) {
          unawaited(_tellSeen(serverId, id));
        }
        notifyListeners();
      } on ApiException {
        if (isGone()) return;
        if (_again.contains(serverId)) continue;
        _later[serverId] = Timer(_pause, () => _load(serverId));
      }
    } while (_again.contains(serverId));
    unawaited(_loading.remove(serverId));
  }

  /// The server says nothing when a message ends.
  void _watchEnd(String serverId, DailyMessage? message) {
    _ends.remove(serverId)?.cancel();
    if (message?.endsAt case final end? when !message!.hasEnded) {
      _ends[serverId] = Timer(end.difference(DateTime.now()), notifyListeners);
    }
  }

  /// Something changed. Loads it again if it was needed before.
  void miss(String serverId) {
    if (_known.containsKey(serverId) || _loading.containsKey(serverId)) {
      unawaited(_load(serverId));
    }
  }

  /// Drops what is known about a server that the person left.
  void forget(String serverId) {
    _known.remove(serverId);
    unawaited(_loading.remove(serverId));
    _again.remove(serverId);
    _later.remove(serverId)?.cancel();
    _ends.remove(serverId)?.cancel();
  }

  /// The person read [message]. It is gone at once, also if the server can't be reached.
  void putAway(String serverId, DailyMessage message) {
    if (!message.isNew || !_seen.add(message.id)) return;
    notifyListeners();
    unawaited(_tellSeen(serverId, message.id));
  }

  Future<void> _tellSeen(String serverId, String id) async {
    try {
      await _api.dailyMessageSeen(serverId, id);
    } on ApiException {
      // The next time that it loads tries again.
    }
  }

  /// Replaces the message of the day. Throws an [ApiException].
  Future<void> write(
    String serverId, {
    required String heading,
    required String text,
    DateTime? endsAt,
  }) async {
    await _api.setDailyMessage(
      serverId,
      heading: heading,
      text: text,
      endsAt: endsAt,
    );
    if (!_isDisposed) await _load(serverId);
  }

  /// Takes the message of the day down. Throws an [ApiException].
  Future<void> takeDown(String serverId) async {
    await _api.removeDailyMessage(serverId);
    if (!_isDisposed) await _load(serverId);
  }

  @override
  void dispose() {
    _isDisposed = true;
    for (final timer in [..._later.values, ..._ends.values]) {
      timer.cancel();
    }
    super.dispose();
  }
}
