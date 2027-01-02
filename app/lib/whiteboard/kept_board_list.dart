import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../state/session.dart';
import '../state/settings.dart';

/// The whiteboards that were kept in the voice channel on screen. It says whether there is a
/// tab for them at all.
class KeptBoardList extends ChangeNotifier {
  KeptBoardList(this._session, this._settings) {
    _session.addListener(_look);
    _settings.addListener(_look);
    _look();
  }

  final Session _session;
  final Settings _settings;
  String? _channelId;
  String? _openId;
  List<BoardDetails> _boards = const [];

  /// Counts the loads. Answers from before the latest one no longer fit.
  int _loads = 0;

  /// The newest first. Empty for any other channel than the one on screen.
  List<BoardDetails> of(String channelId) =>
      channelId == _channelId ? _boards : const [];

  void _look() {
    final channel = _session.channel;
    final channelId =
        _settings.triesLater &&
            channel?.kind == ChannelKind.voice &&
            (_session.server?.hasBoards ?? false)
        ? channel!.id
        : null;
    final openId = channelId == null ? null : _session.boardOf(channelId)?.id;
    final isSame = channelId == _channelId;
    // One may have been kept before it closed.
    if (isSame && openId == _openId) return;
    _channelId = channelId;
    _openId = openId;
    if (!isSame && _boards.isNotEmpty) {
      _boards = const [];
      notifyListeners();
    }
    unawaited(load());
  }

  Future<void> load() async {
    final load = ++_loads;
    final channelId = _channelId;
    if (channelId == null) return;
    try {
      final boards = await _session.api.boards(channelId);
      if (load != _loads) return;
      _boards = [
        for (final board in boards)
          if (board.isKept && !board.isOpen) board,
      ];
      notifyListeners();
    } on ApiException {
      // What was there before is still the best guess. Opening the tab loads it again.
    }
  }

  @override
  void dispose() {
    _loads++;
    _session.removeListener(_look);
    _settings.removeListener(_look);
    super.dispose();
  }
}
