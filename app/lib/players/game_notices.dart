import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../notifications/notice_text.dart';
import '../notifications/notification_settings.dart';
import '../notifications/notifier.dart';
import '../notifications/system_notices.dart';
import '../state/settings.dart';
import 'player_ask.dart';

/// Turns news about games into a card while Null9 is in front, and into notifications
/// otherwise: one for each ask or spot, with its newest news.
class GameNotices {
  GameNotices({
    required this._notifier,
    required this._settings,
    required this._device,
    required this._open,
    required this._isInFront,
    required this._isHeldBack,
    required this._joinsOutside,
    this._now = DateTime.now,
  });

  static const _seenKey = 'players.seen';

  /// A phone's app starts often, and gets news again that it showed before.
  static const _mostSeen = 200;

  /// Nobody waits longer in the voice channel. The server tells nobody after that either.
  static const _stays = Duration(minutes: 15);
  static const _act = 'act', _notNow = 'not-now';

  /// Null where the app shows no notifications.
  final Notifier? _notifier;
  final ValueListenable<NotificationSettings> _settings;
  final Settings _device;

  /// Shows what the notice is about. With [acts], the person pressed its button.
  final void Function(GameNotice notice, {required bool acts}) _open;
  final bool Function() _isInFront;

  /// Whether nothing may show now, because others can see the screen.
  final bool Function() _isHeldBack;

  /// Whether a button outside Null9 brings Null9 to the front. On a phone it does not, and
  /// then a press on the notification shows the card.
  final bool _joinsOutside;
  final DateTime Function() _now;

  /// What stands in Null9 itself. The newest is the last.
  ValueListenable<List<GameNotice>> get cards => _cards;
  final _cards = ValueNotifier(const <GameNotice>[]);

  final _shown = <String, GameNotice>{};

  /// What waits until nobody else sees the screen, and since when.
  final _held = <String, (GameNotice, DateTime)>{};

  bool _isNews(GameNotice notice) {
    final seen = (_device.choice<String>(_seenKey) ?? '').split(' ');
    if (seen.contains(notice.id)) return false;
    _device.setChoice(
      _seenKey,
      [...seen.skip(max(0, seen.length - _mostSeen)), notice.id].join(' '),
    );
    return true;
  }

  void arrived(GameNotice notice) {
    if (!_isNews(notice)) return;
    // What was there about it is no longer right.
    _drop((old) => old.about == notice.about);
    if (_settings.value.doNotDisturb) return;
    if (_isHeldBack()) {
      _held[notice.about] = (notice, _now());
    } else {
      _show(notice);
    }
  }

  /// Shows what is new of [all], and takes away what is no longer among it.
  void replace(List<GameNotice> all) {
    final ids = {for (final notice in all) notice.id};
    _drop((notice) => !ids.contains(notice.id));
    all.forEach(arrived);
  }

  void _show(GameNotice notice) {
    if (_isInFront()) {
      _cards.value = [..._cards.value, notice];
    } else if (_notifier != null) {
      _notify(notice);
    }
  }

  /// Shows [notice] in Null9, for someone who pressed its notification.
  void showCard(GameNotice notice) {
    _drop((old) => old.about == notice.about);
    _cards.value = [..._cards.value, notice];
  }

  void closeCard(GameNotice notice) => _cards.value = [
    for (final other in _cards.value)
      if (other != notice) other,
  ];

  /// Takes everything off the screen for as long as others can see it.
  void hold() {
    final all = [..._shown.values, ..._cards.value];
    final now = _now();
    _drop((_) => true);
    for (final notice in all) {
      _held[notice.about] = (notice, now);
    }
  }

  void showHeld() {
    final now = _now();
    final all = [..._held.values];
    _held.clear();
    if (_settings.value.doNotDisturb) return;
    for (final (notice, since) in all) {
      final isStart =
          notice is PlayersNotice && notice.news == PlayersNews.started;
      if (!isStart || now.difference(since) < _stays) _show(notice);
    }
  }

  void deleted(String messageId) => _drop(
    (notice) => switch (notice) {
      PlayersNotice() => notice.messageId == messageId,
      SpotNotice() => notice.messageId == messageId,
    },
  );

  /// The person can no longer see this channel.
  void lostChannel(String channelId) =>
      _drop((notice) => notice.channelId == channelId);

  void clearAll() => _drop((_) => true);

  void dispose() => _cards.dispose();

  void _drop(bool Function(GameNotice notice) test) {
    _held.removeWhere((_, held) => test(held.$1));
    if (_cards.value.any(test)) {
      _cards.value = [
        for (final notice in _cards.value)
          if (!test(notice)) notice,
      ];
    }
    for (final notice in [..._shown.values]) {
      if (test(notice)) _clear(notice);
    }
  }

  void _clear(GameNotice notice) {
    _shown.remove(notice.about);
    unawaited(_notifier!.clearOther(notice.about));
  }

  void _notify(GameNotice notice) {
    _shown[notice.about] = notice;
    final (title, body) = gameNoticeText(
      notice,
      hidesText: _settings.value.hideText,
    );
    unawaited(
      _notifier!.showOther(
        notice.about,
        title: title,
        body: body,
        lockedTitle: 'News about a game',
        actions: [
          if (_joinsOutside && actionOf(notice) != showIt)
            NoticeAction(_act, actionOf(notice))
          else
            NoticeAction.open,
          const NoticeAction(_notNow, 'Not now'),
        ],
        onAction: (action) {
          _clear(notice);
          if (action != _notNow) _open(notice, acts: action == _act);
        },
      ),
    );
  }
}

const showIt = 'Show';

/// What the button about [notice] says.
String actionOf(GameNotice notice) => switch (notice) {
  PlayersNotice(news: PlayersNews.started, voiceChannelId: _?) => 'Join',
  PlayersNotice() => showIt,
  SpotNotice() => 'Take it',
};

/// "Mako, Tess and you", without the person themselves by name.
String _withYou(List<Player> people, String? ownId) {
  final others = [
    for (final one in people)
      if (one.id != ownId) noticeText(one.name),
  ];
  const most = 4;
  final more = others.length - most;
  return [
    others.take(most).join(', '),
    if (more > 0) ', $more more',
    others.isEmpty ? 'You' : ' and you',
  ].join();
}

/// The title and the text about [notice]. [ownId] is this person, who is not named then.
(String, String) gameNoticeText(
  GameNotice notice, {
  required bool hidesText,
  String? ownId,
}) {
  final place = noticeText(notice.channelName);
  switch (notice) {
    case SpotNotice(:final title, :final spotName, :final freedBy):
      if (hidesText) return ('A spot is open', 'Open Null9 to see it.');
      return (
        '${noticeText(spotName)} is open',
        '${freedBy == null ? '' : "${noticeText(freedBy)} can't make it. "}'
            '${noticeText(title)}, in $place',
      );
    case PlayersNotice(:final news, :final people, :final places):
      final game = hidesText ? 'A game' : noticeText(notice.game);
      final count = '${people.length} of $places are in';
      return switch (news) {
        PlayersNews.started => (
          '$game starts',
          hidesText
              ? 'Open Null9 to join.'
              : ownId == null
              ? '${[for (final one in people) noticeText(one.name)].join(', ')}.'
              : '${_withYou(people, ownId)}.',
        ),
        PlayersNews.takenBack => (
          '$game was taken back',
          hidesText ? 'Open Null9 to see it.' : 'It was asked in $place.',
        ),
        PlayersNews.time => (
          'It is time for ${hidesText ? 'a game' : game}',
          '$count. Start it, or wait for more.',
        ),
        PlayersNews.needsChannel => (
          '$game needs a voice channel',
          'It is full. Choose where you play.',
        ),
      };
  }
}
