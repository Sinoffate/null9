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

/// A phone's app starts often, and gets news again that it showed before. This is more than
/// anyone has news at a time.
const _mostSeen = 200;

/// Whether the notice with this [id] is new on this device, which then knows it. [key] is where
/// it remembers such notices.
bool isNewNotice(Settings device, String key, String id) {
  final seen = (device.choice<String>(key) ?? '').split(' ');
  if (seen.contains(id)) return false;
  device.setChoice(
    key,
    [...seen.skip(max(0, seen.length - _mostSeen)), id].join(' '),
  );
  return true;
}

/// The time of day as this device writes it. A notification has no context to ask.
String noticeClock(DateTime time) =>
    const DefaultMaterialLocalizations().formatTimeOfDay(
      TimeOfDay.fromDateTime(time),
      alwaysUse24HourFormat: PlatformDispatcher.instance.alwaysUse24HourFormat,
    );

/// Turns news about events into notifications: one for each event, with its newest news.
class EventNotices {
  EventNotices({
    required this._notifier,
    required this._settings,
    required this._device,
    required this._session,
    required this._open,
    required this._isHeldBack,
    required this._isLiveHeldBack,
    required this._namesNobody,
    this._now = DateTime.now,
  });

  static const _seenKey = 'events.seen';

  static const _noReminder = 'no-reminder', _notComing = 'not-coming';

  final Notifier _notifier;
  final ValueListenable<NotificationSettings> _settings;
  final Settings _device;
  final Session? Function() _session;
  final void Function(EventNotice notice) _open;

  /// Whether nothing may show now, because others can see the screen.
  final bool Function() _isHeldBack;

  /// The same for what says that someone streams now or soon.
  final bool Function() _isLiveHeldBack;

  /// Whether that leaves out who, for the same reason.
  final bool Function() _namesNobody;
  final DateTime Function() _now;

  /// What is on screen, by event.
  final _shown = <String, EventNotice>{};

  /// What waits until nobody else sees the screen, by event.
  final _held = <String, EventNotice>{};

  /// The server says that a stream started only as long as it runs.
  bool _isOld(EventNotice notice) => switch (notice.news) {
    EventNews.calledOff || EventNews.started => false,
    _ => !_now().isBefore(notice.startsAt),
  };

  bool _holds(EventNotice notice) =>
      notice.isOfStreaming ? _isLiveHeldBack() : _isHeldBack();

  /// Leaves [notice] for later. A stream may be over by then.
  void _keep(EventNotice notice) {
    if (notice.news != EventNews.started) _held[notice.eventId] = notice;
  }

  /// Whether [notice] is news, for something else that shows it from now on. Takes away what
  /// was there about its event.
  bool saw(EventNotice notice) {
    if (!isNewNotice(_device, _seenKey, notice.id)) return false;
    _held.remove(notice.eventId);
    _clearWhere((old) => old.eventId == notice.eventId);
    return true;
  }

  void arrived(EventNotice notice) {
    if (!isNewNotice(_device, _seenKey, notice.id) ||
        _settings.value.doNotDisturb ||
        _isOld(notice)) {
      return;
    }
    if (_holds(notice)) {
      if (_shown[notice.eventId] case final old?) _clear(old);
      _held.remove(notice.eventId);
      _keep(notice);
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
    bool mustGo(EventNotice notice) =>
        _holds(notice) || notice.isOfStreaming && _namesNobody();
    _shown.values.where(mustGo).forEach(_keep);
    _clearWhere(mustGo);
  }

  /// Shows what waited for the end of that.
  void showHeld() {
    final free = [
      for (final notice in _held.values)
        if (!_holds(notice) && !(notice.isOfStreaming && _namesNobody()))
          notice,
    ];
    _held.removeWhere((_, notice) => free.contains(notice));
    if (_settings.value.doNotDisturb) return;
    free.where((notice) => !_isOld(notice)).forEach(_show);
  }

  /// Whoever read a channel knows of the stream in it.
  void readChannel(String channelId) => _clearWhere(
    (notice) =>
        notice.news == EventNews.started && notice.channelId == channelId,
  );

  void deleted(String messageId) =>
      _clearWhere((notice) => notice.streamId == messageId);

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
      namesNobody: _namesNobody(),
    );
    final isStream = notice.streamerName != null;
    unawaited(
      _notifier.showOther(
        _keyOf(notice),
        title: title,
        body: problem ?? body,
        lockedTitle: notice.isOfStreaming
            ? eventNoticeText(
                notice,
                _now(),
                hidesText: true,
                namesNobody: true,
              ).$1
            : isStream
            ? 'News about a stream'
            : 'News about an event',
        lockedBody: notice.news == EventNews.started && !_namesNobody()
            ? 'In ${noticeText(notice.channelName)}'
            : null,
        actions: [
          NoticeAction.open,
          ...switch (notice.news) {
            EventNews.started => const [],
            // Without a reminder, nothing would say that it starts either.
            EventNews.reminder when isStream => const [],
            EventNews.reminder => const [
              NoticeAction(_noReminder, 'No reminder'),
            ],
            EventNews.moved => [
              NoticeAction(
                _notComing,
                isStream ? "Don't remind me" : 'Not coming',
              ),
            ],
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
      if (_holds(notice) || _session()?.events != events) return;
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
  bool namesNobody = false,
}) {
  final EventNotice(:startsAt, :oldStartsAt) = notice;
  final day = dayText(startsAt, now);
  final start = noticeClock(startsAt);
  final streamer = switch (notice.streamerName) {
    final name? when !namesNobody => noticeText(name),
    _ => null,
  };
  // Names stay in it, as in what says that someone else is live.
  if (notice.isOfStreaming) {
    final place = noticeText(notice.channelName);
    final title = hidesText ? '' : '${noticeText(notice.title)}. ';
    return notice.news == EventNews.started
        ? streamer == null
              ? (someoneStreams, 'Open Null9 to see who.')
              : ('$streamer is live', '${title}In $place')
        : (
            '${streamer == null ? 'A stream starts' : '$streamer streams'} in '
                '${lengthText(startsAt.difference(now))}',
            streamer == null ? 'At $start' : '${title}At $start in $place',
          );
  }
  final what = hidesText
      ? notice.streamerName == null
            ? 'An event'
            : 'A stream'
      : noticeText(notice.title);
  final place = hidesText
      ? ''
      : ' In ${noticeText(notice.channelName)} on '
            '${noticeText(notice.serverName)}.';
  switch (notice.news) {
    case EventNews.reminder || EventNews.started:
      final spot = switch (notice.spotName) {
        final name? when !hidesText => ' You have ${noticeText(name)}.',
        _ => '',
      };
      return ('$what starts at $start', '$day at $start.$place$spot');
    case EventNews.moved:
      final old = switch (oldStartsAt) {
        null => '',
        _ when DateUtils.isSameDay(oldStartsAt, startsAt) =>
          ', no longer ${noticeClock(oldStartsAt)}',
        _ =>
          ', no longer ${dayInWords(oldStartsAt)}, ${noticeClock(oldStartsAt)}',
      };
      return ('$what has a new time', '$day at $start$old.$place');
    case EventNews.calledOff:
      return (
        '$what was called off',
        'It was planned for ${day.startsWith('To') ? day.toLowerCase() : day} at $start.$place',
      );
  }
}
