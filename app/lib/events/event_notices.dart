import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../api/null9_api.dart';
import '../notifications/notice_text.dart';
import '../notifications/notification_settings.dart';
import '../notifications/notifier.dart';
import '../notifications/system_notices.dart';
import '../screens/parts.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'event_words.dart';
import 'planned_event.dart';

/// Turns news about events into notifications: one for each event, with its newest news.
class EventNotices {
  EventNotices({
    required this._notifier,
    required this._settings,
    required this._device,
    required this._session,
    required this._open,
    required this._isHeldBack,
    this._now = DateTime.now,
  });

  static const _seenKey = 'events.seen';

  /// A phone's app starts often, and gets news again that it showed before. This is more
  /// than anyone has news at a time.
  static const _mostSeen = 200;

  static const _noReminder = 'no-reminder', _notComing = 'not-coming';

  final Notifier _notifier;
  final ValueListenable<NotificationSettings> _settings;
  final Settings _device;
  final Session? Function() _session;
  final void Function(EventNotice notice) _open;

  /// Whether nothing may show now, because others can see the screen.
  final bool Function() _isHeldBack;
  final DateTime Function() _now;

  /// What is on screen, by event.
  final _shown = <String, EventNotice>{};

  /// What waits until nobody else sees the screen, by event.
  final _held = <String, EventNotice>{};

  /// Whether it is new on this device, which then knows it.
  bool _isNews(EventNotice notice) {
    final seen = (_device.choice<String>(_seenKey) ?? '').split(' ');
    if (seen.contains(notice.id)) return false;
    _device.setChoice(
      _seenKey,
      [...seen.skip(max(0, seen.length - _mostSeen)), notice.id].join(' '),
    );
    return true;
  }

  bool _isOld(EventNotice notice) =>
      notice.news != EventNews.calledOff && !_now().isBefore(notice.startsAt);

  void arrived(EventNotice notice) {
    if (!_isNews(notice) || _settings.value.doNotDisturb || _isOld(notice)) {
      return;
    }
    if (_isHeldBack()) {
      _held[notice.eventId] = notice;
    } else {
      _show(notice);
    }
  }

  /// Shows what is new of [all], and takes away what is no longer among it.
  void replace(List<EventNotice> all) {
    final ids = {for (final notice in all) notice.id};
    _held.removeWhere((_, notice) => !ids.contains(notice.id));
    _clearWhere((notice) => !ids.contains(notice.id));
    all.forEach(arrived);
  }

  /// Takes them off the screen for as long as others can see it.
  void hold() {
    _held.addAll(_shown);
    _clearWhere((_) => true);
  }

  /// Shows what waited for the end of that.
  void showHeld() {
    final held = [..._held.values];
    _held.clear();
    if (_settings.value.doNotDisturb) return;
    held.where((notice) => !_isOld(notice)).forEach(_show);
  }

  /// The person can no longer see this channel.
  void lostChannel(String channelId) {
    _held.removeWhere((_, notice) => notice.channelId == channelId);
    _clearWhere((notice) => notice.channelId == channelId);
  }

  void clearAll() {
    _held.clear();
    _clearWhere((_) => true);
  }

  void _clearWhere(bool Function(EventNotice notice) test) => [
    for (final notice in _shown.values)
      if (test(notice)) notice,
  ].forEach(_clear);

  void _clear(EventNotice notice) {
    _shown.remove(notice.eventId);
    unawaited(_notifier.clearOther(_keyOf(notice)));
  }

  static String _keyOf(EventNotice notice) => 'event ${notice.eventId}';

  void _show(EventNotice notice, {String? problem}) {
    _shown[notice.eventId] = notice;
    final (title, body) = eventNoticeText(
      notice,
      _now(),
      hidesText: _settings.value.hideText,
    );
    unawaited(
      _notifier.showOther(
        _keyOf(notice),
        title: title,
        body: problem ?? body,
        lockedTitle: 'News about an event',
        actions: [
          NoticeAction.open,
          ...switch (notice.news) {
            EventNews.reminder => const [
              NoticeAction(_noReminder, 'No reminder'),
            ],
            EventNews.moved => const [NoticeAction(_notComing, 'Not coming')],
            EventNews.calledOff => const [],
          },
        ],
        onAction: (action) => unawaited(_onAction(notice, action)),
      ),
    );
  }

  Future<void> _onAction(EventNotice notice, String action) async {
    _clear(notice);
    final events = _session()?.events;
    try {
      switch (action) {
        case _noReminder:
          await events?.setReminder(notice.serverId, notice.eventId, on: false);
        case _notComing:
          await events?.answer(
            notice.serverId,
            notice.eventId,
            isComing: false,
          );
        case _:
          _open(notice);
      }
    } on ApiException {
      if (_isHeldBack() || _session()?.events != events) return;
      _show(
        notice,
        problem: 'That was not saved. Open the event to try again.',
      );
    }
  }
}

/// The title and the text of the notification about [notice].
@visibleForTesting
(String, String) eventNoticeText(
  EventNotice notice,
  DateTime now, {
  required bool hidesText,
}) {
  String clock(DateTime time) =>
      const DefaultMaterialLocalizations().formatTimeOfDay(
        TimeOfDay.fromDateTime(time),
        alwaysUse24HourFormat:
            PlatformDispatcher.instance.alwaysUse24HourFormat,
      );
  final EventNotice(:startsAt, :oldStartsAt) = notice;
  final day = dayText(startsAt, now);
  final start = clock(startsAt);
  final what = hidesText ? 'An event' : noticeText(notice.title);
  final place = hidesText
      ? ''
      : ' In ${noticeText(notice.channelName)} on '
            '${noticeText(notice.serverName)}.';
  switch (notice.news) {
    case EventNews.reminder:
      return ('$what starts at $start', '$day at $start.$place');
    case EventNews.moved:
      final old = switch (oldStartsAt) {
        null => '',
        _ when DateUtils.isSameDay(oldStartsAt, startsAt) =>
          ', no longer ${clock(oldStartsAt)}',
        _ => ', no longer ${dayInWords(oldStartsAt)}, ${clock(oldStartsAt)}',
      };
      return ('$what has a new time', '$day at $start$old.$place');
    case EventNews.calledOff:
      return (
        '$what was called off',
        'It was planned for ${day.startsWith('To') ? day.toLowerCase() : day} at $start.$place',
      );
  }
}
