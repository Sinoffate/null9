import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import '../events/event_notices.dart';
import '../events/event_words.dart';
import '../notifications/notice_text.dart';
import '../notifications/notification_settings.dart';
import '../notifications/notifier.dart';
import '../notifications/system_notices.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'vote_notice.dart';

/// Turns what the server tells about votes on a game night into notifications: one for each
/// vote.
class VoteNotices {
  VoteNotices({
    required this._notifier,
    required this._settings,
    required this._device,
    required this._session,
    required this._open,
    required this._isHeldBack,
  });

  static const _seenKey = 'game_votes.seen';
  static const _coming = 'coming';

  final Notifier _notifier;
  final ValueListenable<NotificationSettings> _settings;
  final Settings _device;
  final Session? Function() _session;
  final void Function(VoteNotice notice) _open;

  /// Whether nothing may show now, because others can see the screen.
  final bool Function() _isHeldBack;

  /// What is on screen, and what waits until nobody else sees that. Both by message.
  final _shown = <String, VoteNotice>{}, _held = <String, VoteNotice>{};

  static bool _isOld(VoteNotice notice) =>
      !DateTime.now().isBefore(notice.until);

  void arrived(VoteNotice notice) {
    if (!isNewNotice(_device, _seenKey, notice.id) ||
        _settings.value.doNotDisturb ||
        _isOld(notice)) {
      return;
    }
    if (_isHeldBack()) {
      _held[notice.messageId] = notice;
    } else {
      _show(notice);
    }
  }

  /// Shows what is new of [all], and takes away what is no longer among it.
  void replace(List<VoteNotice> all) {
    final ids = {for (final notice in all) notice.id};
    _clearWhere((notice) => !ids.contains(notice.id));
    all.forEach(arrived);
  }

  /// Takes them off the screen for as long as others can see it.
  void hold() {
    _held.addAll(_shown);
    [..._shown.values].forEach(_clear);
  }

  /// Shows what waited for the end of that.
  void showHeld() {
    final held = [..._held.values];
    _held.clear();
    if (_settings.value.doNotDisturb) return;
    held.where((notice) => !_isOld(notice)).forEach(_show);
  }

  /// Takes back what asks the person to decide, once there is nothing to decide.
  void decided(String messageId) => _clearWhere(
    (notice) => notice is VoteTied && notice.messageId == messageId,
  );

  void deleted(String messageId) =>
      _clearWhere((notice) => notice.messageId == messageId);

  /// The person can no longer see this channel.
  void lostChannel(String channelId) =>
      _clearWhere((notice) => notice.isIn(channelId));

  void clearAll() => _clearWhere((_) => true);

  void _clearWhere(bool Function(VoteNotice notice) test) {
    _held.removeWhere((_, notice) => test(notice));
    [..._shown.values.where(test)].forEach(_clear);
  }

  void _clear(VoteNotice notice) {
    _shown.remove(notice.messageId);
    unawaited(_notifier.clearOther(_keyOf(notice)));
  }

  static String _keyOf(VoteNotice notice) => 'game vote ${notice.messageId}';

  void _show(VoteNotice notice, {String? problem}) {
    _shown[notice.messageId] = notice;
    final (title, body) = _textOf(notice, hidesText: _settings.value.hideText);
    unawaited(
      _notifier.showOther(
        _keyOf(notice),
        title: title,
        body: problem ?? body,
        lockedTitle: 'News about a game night',
        actions: [
          NoticeAction.open,
          if (notice is VoteWon) const NoticeAction(_coming, "I'm coming"),
        ],
        onAction: (action) => unawaited(_onAction(notice, action)),
      ),
    );
  }

  static (String, String) _textOf(
    VoteNotice notice, {
    required bool hidesText,
  }) {
    final day = dayText(notice.until, DateTime.now());
    final clock = noticeClock(notice.until);
    final server = noticeText(notice.serverName);
    switch (notice) {
      case VoteWon(:final game, :final voiceChannelName):
        return hidesText
            ? ('A game night vote has a result', '$day at $clock.')
            : (
                '${noticeText(game)} won the vote',
                '$day at $clock. In ${noticeText(voiceChannelName)} on $server.',
              );
      case VoteTied(:final channelName):
        final before = day.startsWith('To') ? day.toLowerCase() : day;
        return (
          'Your game night vote has a tie. You decide',
          'Choose before $before, $clock'
              '${hidesText ? '' : ', in ${noticeText(channelName)} on $server'}.',
        );
    }
  }

  Future<void> _onAction(VoteNotice notice, String action) async {
    _clear(notice);
    if (action != _coming || notice is! VoteWon) return _open(notice);
    final events = _session()?.events;
    try {
      await events?.answer(notice.serverId, notice.eventId, isComing: true);
    } on ApiException {
      if (_isHeldBack() || _session()?.events != events) return;
      _show(notice, problem: 'That was not saved. Open the vote to try again.');
    }
  }
}
