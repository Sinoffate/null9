import 'dart:async';

import 'package:flutter/foundation.dart';

import 'notice_text.dart';
import 'notification_settings.dart';
import 'system_notices.dart';

/// A message from someone else that has just reached this device.
class Arrival {
  const Arrival({
    required this.messageId,
    required this.serverId,
    required this.channelId,
    required this.threadRootId,
    required this.seq,
    required this.createdAt,
    required this.authorName,
    required this.channelName,
    required this.serverName,
    required this.text,
    required this.isMention,
    required this.isFollowedThread,
  });

  final String messageId;
  final String serverId;
  final String channelId;

  /// The message that started the thread. Null outside a thread.
  final String? threadRootId;
  final int seq;
  final DateTime createdAt;
  final String authorName;
  final String channelName;
  final String serverName;

  /// The message as plain text, with names in place of user ids.
  final String text;
  final bool isMention;
  final bool isFollowedThread;

  /// The thread or channel. Each has one notification at a time, and is read as a whole.
  String get conversationId => threadRootId ?? channelId;
}

class _Shown {
  _Shown(this.id, this.arrival);

  final int id;
  final Arrival arrival;
}

/// Decides which messages become notifications, and clears them once they are read.
class Notifier {
  Notifier({
    required this._system,
    required this._settings,
    required this._isOnScreen,
    required this._open,
    this._now = DateTime.now,
  });

  /// After a lost connection the server sends what was missed. Older messages than
  /// this only show as unread, so that nobody gets a pile of old news.
  static const _fresh = Duration(minutes: 2);

  final SystemNotices _system;
  final ValueListenable<NotificationSettings> _settings;
  final bool Function(Arrival arrival) _isOnScreen;
  final void Function(Arrival arrival) _open;
  final DateTime Function() _now;

  final _ids = <String, int>{};
  final _shown = <String, _Shown>{};
  final _read = <String, int>{};
  Future<void> _last = Future.value();

  final _working = ValueNotifier(true);

  /// False when the system refused the last notification, such as on a Linux desktop
  /// without a notification service.
  ValueListenable<bool> get working => _working;

  Future<void> start() => _inOrder(() => _system.start(onOpened: _opened));

  Future<void> arrived(Arrival arrival) {
    if (!_wanted(arrival)) return Future.value();
    final conversation = arrival.conversationId;
    final id = _ids.putIfAbsent(conversation, () => _ids.length + 1);
    _shown[conversation] = _Shown(id, arrival);
    final notice = Notice(
      id: id,
      title: noticeTitle(arrival),
      body: _settings.value.hideText
          ? 'Sent a message'
          : noticeText(arrival.text),
    );
    return _inOrder(() => _system.show(notice));
  }

  /// The person read a channel or thread up to [seq], on this device or another.
  Future<void> read(String conversationId, int seq) {
    if (seq > (_read[conversationId] ?? 0)) _read[conversationId] = seq;
    final shown = _shown[conversationId];
    if (shown == null || shown.arrival.seq > seq) return Future.value();
    _shown.remove(conversationId);
    return _inOrder(() => _system.clear(shown.id));
  }

  Future<void> deleted(String messageId) =>
      _clearWhere((arrival) => arrival.messageId == messageId);

  /// The person can no longer see this channel, so its threads go too.
  Future<void> lostChannel(String channelId) =>
      _clearWhere((arrival) => arrival.channelId == channelId);

  Future<void> _clearWhere(bool Function(Arrival arrival) test) async {
    final gone = [
      for (final MapEntry(:key, :value) in _shown.entries)
        if (test(value.arrival)) key,
    ];
    gone.forEach(_shown.remove);
    await Future.wait([
      for (final conversation in gone)
        _inOrder(() => _system.clear(_ids[conversation]!)),
    ]);
  }

  /// For when the session ends, here or from another device.
  Future<void> clearAll() {
    // Ids and read marks too: someone else may sign in next.
    _shown.clear();
    _ids.clear();
    _read.clear();
    return _inOrder(_system.clearAll);
  }

  bool _wanted(Arrival arrival) {
    final settings = _settings.value;
    if (settings.doNotDisturb ||
        arrival.seq <= (_read[arrival.conversationId] ?? 0) ||
        _now().difference(arrival.createdAt) > _fresh ||
        _isOnScreen(arrival)) {
      return false;
    }
    final level = settings.levelFor(
      serverId: arrival.serverId,
      channelId: arrival.channelId,
    );
    final personal = arrival.isMention || arrival.isFollowedThread;
    return switch (level) {
      NotifyLevel.nothing => false,
      NotifyLevel.mentions => personal,
      // A thread's replies are not in the channel's own list.
      NotifyLevel.all => personal || arrival.threadRootId == null,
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
