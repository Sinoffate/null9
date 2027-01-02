import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import 'ai_api.dart';
import 'models.dart';

/// The questions that wait for the AI, in the channels that someone looked at.
class AiLine extends ChangeNotifier {
  AiLine(this._api);

  final AiApi _api;
  final Map<String, List<AiWaiting>> _waiting = {};

  /// The channels that someone looks at, by how many do.
  final Map<String, int> _shown = {};

  /// Counts what was heard about each, so that an answer from before that is not used.
  final Map<String, int> _heard = {};
  bool _isDisposed = false;

  /// Null if it waits no more, or nothing is known about it yet.
  AiWaiting? find(String channelId, String questionId) => _waiting[channelId]
      ?.where((question) => question.questionId == questionId)
      .firstOrNull;

  /// Keeps what waits in a channel up to date until [hide].
  void show(String channelId) {
    final count = _shown[channelId] = (_shown[channelId] ?? 0) + 1;
    if (count == 1) unawaited(_load(channelId));
  }

  void hide(String channelId) {
    final count = (_shown[channelId] ?? 1) - 1;
    if (count > 0) {
      _shown[channelId] = count;
    } else {
      _shown.remove(channelId);
      _waiting.remove(channelId);
    }
  }

  void hear(String channelId, List<AiWaiting> questions) {
    if (!_shown.containsKey(channelId)) return;
    _heard[channelId] = (_heard[channelId] ?? 0) + 1;
    _waiting[channelId] = questions;
    notifyListeners();
  }

  /// The server repeats none of this after a lost connection.
  void reconnected() => _shown.keys.forEach(_load);

  Future<void> _load(String channelId) async {
    final heard = _heard[channelId];
    try {
      final now = await _api.now(channelId);
      if (_isDisposed ||
          heard != _heard[channelId] ||
          !_shown.containsKey(channelId)) {
        return;
      }
      _waiting[channelId] = now.questions;
      notifyListeners();
    } on ApiException {
      // The question then says that it waits, without its place.
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
