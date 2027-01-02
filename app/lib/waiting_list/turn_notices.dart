import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import '../notifications/notice_text.dart';
import '../notifications/notification_settings.dart';
import '../notifications/notifier.dart';
import '../notifications/system_notices.dart';
import '../state/session.dart';
import 'call_waiting_list.dart';

/// Tells someone who looks at another app that they play now, until they answered.
class TurnNotices {
  TurnNotices(
    this._session, {
    required this._notifier,
    required this._settings,
    required this._isReady,
    required this._mayShow,
    required this._namesNobody,
    required this._open,
  }) {
    _session.waiting.addListener(_look);
    _look();
  }

  final Session _session;
  final Notifier _notifier;
  final ValueListenable<NotificationSettings> _settings;

  /// Waits for the settings.
  final Future<void> Function() _isReady;
  final bool Function() _mayShow;
  final bool Function() _namesNobody;

  /// Shows a voice channel.
  final void Function(String channelId) _open;

  static const _key = 'own turn';
  static const _in = 'in', _notNow = 'not_now';

  /// The turn that the person was told of.
  OwnTurn? _turn;
  bool _isDisposed = false;

  Future<void> _look() async {
    final turn = _session.waiting.turn;
    if (turn == _turn) return;
    _turn = turn;
    if (turn == null) return _notifier.clearOther(_key);
    await _isReady();
    _show(turn);
  }

  void _show(OwnTurn turn, {bool hasFailed = false}) {
    if (_isDisposed || turn != _turn || !_mayShow()) return;
    final place = 'In ${turn.channel}';
    unawaited(
      _notifier.showOther(
        _key,
        title: hasFailed ? 'That did not work. Try again' : 'You play now',
        body: _settings.value.hideText
            ? 'Open Null9 to see it.'
            : noticeText(
                turn.whoWentOut.isEmpty || _namesNobody()
                    ? place
                    : '$place. ${turn.whoWentOut}',
              ),
        lockedTitle: 'You play now',
        lockedBody: noticeText(place),
        actions: const [
          NoticeAction(_in, "I'm in"),
          NoticeAction(_notNow, 'Not now'),
        ],
        onAction: (action) => unawaited(_answer(turn, action)),
      ),
    );
  }

  Future<void> _answer(OwnTurn turn, String action) async {
    unawaited(_notifier.clearOther(_key));
    if (action != _in && action != _notNow) return _open(turn.channelId);
    if (_isDisposed || _session.waiting.turn != turn) return;
    try {
      await _session.waiting.answer(isIn: action == _in);
    } on ApiException {
      // The person looks at another app, so it has to say so there.
      _show(turn, hasFailed: true);
    }
  }

  void dispose() {
    _isDisposed = true;
    _session.waiting.removeListener(_look);
  }
}
