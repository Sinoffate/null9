import 'dart:async';

import 'package:flutter/foundation.dart';

import '../state/session.dart';
import 'notice_text.dart';
import 'notification_settings.dart';
import 'system_notices.dart';

/// The thread, channel or stream. Each has one notification at a time, and is read as a
/// whole.
extension on ArrivedMessage {
  String get conversationId =>
      isStream ? message.id : message.threadRootId ?? message.channelId;
}

class _Shown {
  _Shown(this.id, this.arrival);

  final int id;
  final ArrivedMessage arrival;
}

/// Decides which messages become notifications, and clears them once they are read.
class Notifier {
  Notifier({
    required this._system,
    required this._settings,
    required this._isOnScreen,
    required this._open,
    required this._textOf,
    this._isHeldBack = _holdsNothing,
    this._namesNobody = _never,
    this._now = DateTime.now,
  });

  /// After a lost connection the server sends what was missed. Older messages than
  /// this only show as unread, so that nobody gets a pile of old news.
  static const _fresh = Duration(minutes: 2);

  final SystemNotices _system;
  final ValueListenable<NotificationSettings> _settings;
  final bool Function(ArrivedMessage arrival) _isOnScreen;
  final void Function(ArrivedMessage arrival) _open;

  /// The message as plain text, with names in place of user ids.
  final String Function(ArrivedMessage arrival) _textOf;

  /// Whether something may not show now, because others can see the screen.
  final bool Function(ArrivedMessage arrival) _isHeldBack;

  /// Whether what says that someone went live leaves out who, for the same reason.
  final bool Function() _namesNobody;
  final DateTime Function() _now;

  static bool _never() => false;
  static bool _holdsNothing(ArrivedMessage arrival) => false;

  final _ids = <String, int>{};
  final _shown = <String, _Shown>{};
  final _read = <String, int>{};

  /// The newest message in each conversation that was shown.
  final _alerted = <String, int>{};
  Future<void> _last = Future.value();

  final _working = ValueNotifier(true);

  /// False when the system refused the last notification, such as on a Linux desktop
  /// without a notification service.
  ValueListenable<bool> get working => _working;

  Future<void> start() => _inOrder(() => _system.start(onOpened: _opened));

  Future<void> arrived(ArrivedMessage arrival) {
    // The server repeats messages that came in on the other connection of a phone.
    if (!_wanted(arrival) || !_isNews(arrival)) return Future.value();
    if (_isHeldBack(arrival)) return _skip(arrival);
    return _show(arrival);
  }

  bool _isNews(ArrivedMessage arrival) =>
      arrival.message.seq > (_alerted[arrival.conversationId] ?? 0);

  /// Shows [wanted] and nothing else. The server chose them, so the settings and the
  /// read marks are not looked at. [known] has the newest event that the app saw in each
  /// server: it decided about messages up to there by itself.
  Future<void> replace(List<ArrivedMessage> wanted, Map<String, int> known) {
    wanted.where(_isHeldBack).forEach(_skip);
    final shown = [
      for (final arrival in wanted)
        if (!_isHeldBack(arrival)) arrival,
    ];
    final conversations = {for (final arrival in shown) arrival.conversationId};
    return Future.wait([
      _clearWhere((old) => !conversations.contains(old.conversationId)),
      // The newest is first, and should also be the last to appear.
      for (final arrival in shown.reversed)
        if (_isChange(arrival, known[arrival.serverId] ?? 0)) _show(arrival),
    ]);
  }

  bool _isChange(ArrivedMessage arrival, int known) {
    final shown = _shown[arrival.conversationId]?.arrival.message;
    if (shown == null) return _isNews(arrival) && arrival.message.seq > known;
    return shown.id != arrival.message.id;
  }

  /// Leaves the message as unread. It does not pop up later either, when it is old.
  Future<void> _skip(ArrivedMessage arrival) {
    if (_isNews(arrival)) {
      _alerted[arrival.conversationId] = arrival.message.seq;
    }
    return Future.value();
  }

  /// Takes off the screen what others may not see. The other notices name nobody, and stay.
  Future<void> hold() => _clearWhere(
    (arrival) => _isHeldBack(arrival) || (arrival.isStream && _namesNobody()),
  );

  Future<void> _show(ArrivedMessage arrival) {
    final conversation = arrival.conversationId;
    final isNews = _isNews(arrival);
    if (isNews) _alerted[conversation] = arrival.message.seq;
    final id = _ids.putIfAbsent(conversation, () => _ids.length + 1);
    _shown[conversation] = _Shown(id, arrival);
    final notice = arrival.isStream
        ? _liveNotice(id, arrival, alerts: isNews)
        : Notice(
            id: id,
            title: noticeTitle(arrival),
            body: switch (arrival.message.body) {
              _ when _settings.value.hideText => 'Sent a message',
              '' => 'Sent a file',
              _ => noticeText(_textOf(arrival)),
            },
            alerts: isNews,
          );
    return _inOrder(() => _system.show(notice));
  }

  Notice _liveNotice(int id, ArrivedMessage stream, {required bool alerts}) =>
      _namesNobody()
      ? Notice(
          id: id,
          title: someoneIsLive,
          body: 'Open Null9 to see who.',
          alerts: alerts,
          isPrivate: false,
        )
      : Notice(
          id: id,
          title: liveTitle(stream),
          body: _settings.value.hideText ? livePlace(stream) : liveText(stream),
          alerts: alerts,
          hiddenTitle: someoneIsLive,
          lockedBody: livePlace(stream),
        );

  /// The person read a channel or thread up to [seq], on this device or another. Whoever
  /// read a channel knows of the streams in it.
  Future<void> read(String conversationId, int seq) {
    if (seq > (_read[conversationId] ?? 0)) _read[conversationId] = seq;
    return _clearWhere(
      (arrival) =>
          arrival.message.seq <= seq &&
          (arrival.conversationId == conversationId ||
              (arrival.isStream && arrival.channel.id == conversationId)),
    );
  }

  Future<void> deleted(String messageId) =>
      _clearWhere((arrival) => arrival.message.id == messageId);

  /// The person can no longer see this channel, so its threads go too.
  Future<void> lostChannel(String channelId) =>
      _clearWhere((arrival) => arrival.channel.id == channelId);

  Future<void> _clearWhere(bool Function(ArrivedMessage arrival) test) {
    final gone = [
      for (final shown in _shown.values)
        if (test(shown.arrival)) shown,
    ];
    for (final shown in gone) {
      _shown.remove(shown.arrival.conversationId);
    }
    return Future.wait([
      for (final shown in gone) _inOrder(() => _system.clear(shown.id)),
    ]);
  }

  /// No conversation has this one.
  static const _callId = 0;
  static const _watchId = -1;

  /// Says that the app ended the call by itself. This ignores do not disturb, because the
  /// person thinks that others hear them. It names no channel and nobody in it.
  Future<void> tookOutOfCall() => _inOrder(
    () => _system.show(
      const Notice(
        id: _callId,
        title: 'Null9 took you out of the call',
        body: 'Open Null9 to see why.',
      ),
    ),
  );

  Future<void> clearCall() => _inOrder(() => _system.clear(_callId));

  /// The phone's own lasting notification has -1.
  static const _stillThereId = -2;

  /// Asks someone who has been away from a call whether they are still there. Turning the
  /// screen on is an answer, so this needs no button. [isHeard] is whether speaking is one.
  Future<void> askStillThere({required bool isHeard}) => _inOrder(
    () => _system.show(
      Notice(
        id: _stillThereId,
        title: 'Are you still there?',
        body:
            'You have been quiet in a call, and will be moved to the away channel in a '
            'minute. Turn on the screen ${isHeard ? 'or speak ' : ''}to stay.',
        isPrivate: false,
      ),
    ),
  );

  Future<void> clearStillThere() =>
      _inOrder(() => _system.clear(_stillThereId));

  /// Says that someone waits to be let in to what this person shares. It names nobody,
  /// because the notification could be in the picture.
  Future<void> askedToWatch() async {
    if (_settings.value.doNotDisturb) return;
    await _inOrder(
      () => _system.show(
        const Notice(
          id: _watchId,
          title: 'Someone wants to watch your screen',
          body: 'Open Null9 to answer.',
        ),
      ),
    );
  }

  Future<void> clearAsked() => _inOrder(() => _system.clear(_watchId));

  static const _pokeId = -3;

  /// Says that [name] poked this person. The newest poke replaces the one before.
  Future<void> poked(String name, String message) => _inOrder(
    () => _system.show(
      Notice(
        id: _pokeId,
        title: '${noticeText(name)} poked you',
        body: message.isEmpty || _settings.value.hideText
            ? 'Open Null9 to answer.'
            : noticeText(message),
      ),
    ),
  );

  Future<void> clearPoke() => _inOrder(() => _system.clear(_pokeId));

  /// For when the session ends, or the person turns notifications off.
  Future<void> clearAll() {
    // Ids and read marks too: someone else may sign in next.
    _shown.clear();
    _ids.clear();
    _read.clear();
    _alerted.clear();
    return _inOrder(_system.clearAll);
  }

  bool _wanted(ArrivedMessage arrival) {
    final message = arrival.message;
    final settings = _settings.value;
    if (settings.doNotDisturb ||
        message.seq <= (_read[arrival.conversationId] ?? 0) ||
        _now().difference(message.createdAt) > _fresh ||
        _isOnScreen(arrival)) {
      return false;
    }
    final level = settings.levelFor(
      serverId: arrival.serverId,
      channelId: arrival.channel.id,
    );
    if (arrival.isStream) return level != NotifyLevel.nothing;
    final personal = arrival.isMention || arrival.isFollowedThread;
    return switch (level) {
      NotifyLevel.nothing => false,
      NotifyLevel.mentions => personal,
      // A thread's replies are not in the channel's own list.
      NotifyLevel.all => personal || message.threadRootId == null,
    };
  }

  void _opened(int id) {
    for (final shown in _shown.values) {
      if (shown.id == id) return _open(shown.arrival);
    }
  }

  /// One at a time, so that clearing a notice can't overtake showing it.
  Future<void> _inOrder(Future<void> Function() step) =>
      _last = _last.then((_) async {
        try {
          await step();
          _working.value = true;
        } catch (_) {
          // The error could quote the message, so it goes nowhere.
          _working.value = false;
        }
      });
}
