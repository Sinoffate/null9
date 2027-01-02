import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../api/null9_api.dart';
import '../notifications/notice_text.dart';
import '../notifications/notification_settings.dart';
import '../notifications/notifier.dart';
import '../notifications/system_notices.dart';
import '../state/session.dart';
import '../state/settings.dart';
import 'world.dart';

/// What someone wants to see after a notification about a world.
typedef OpenedWorld = ({WorldNotice notice, bool givesBack});

/// Turns what the server says about a person's shared worlds into notifications. The server
/// keeps each until someone has seen it, so nothing is lost while it can't show.
class WorldNotices {
  WorldNotices({
    required this._notifier,
    required this._settings,
    required this._device,
    required this._session,
    required this._open,
    required this._isHeldBack,
  });

  static const _seenKey = 'worlds.seen';
  static const _mostSeen = 100;
  static const _give = 'give', _later = 'later';

  final Notifier _notifier;
  final ValueListenable<NotificationSettings> _settings;
  final Settings _device;
  final Session? Function() _session;
  final void Function(OpenedWorld opened) _open;

  /// Whether nothing may show now, because others can see the screen.
  final bool Function() _isHeldBack;

  /// All that the person has not seen, as the server said the last time.
  List<WorldNotice> _all = const [];

  /// What is on screen, by its id.
  final _shown = <String, WorldNotice>{};

  /// Asks the server again. What it knew stays if there is no answer.
  Future<void> load() async {
    final session = _session();
    if (session == null || !session.triesLater) return replace(const []);
    try {
      final all = await session.api.worlds.notices();
      if (_session() == session) replace(all);
    } on ApiException {
      // An older server, or no connection. Connecting again asks again.
    }
  }

  void replace(List<WorldNotice> all) {
    _all = all;
    refresh();
  }

  /// Shows what may show now and was not there before, and takes away the rest.
  void refresh() {
    final may = !_isHeldBack() && !_settings.value.doNotDisturb;
    final ids = {
      if (!_isHeldBack())
        for (final notice in _all) notice.id,
    };
    for (final notice in [..._shown.values]) {
      if (ids.contains(notice.id)) continue;
      _clear(notice);
      // It comes back once nobody else sees the screen.
      if (_all.any((other) => other.id == notice.id)) _forget(notice);
    }
    if (!may) return;
    final seen = _seen;
    for (final notice in _all) {
      if (seen.contains(notice.id) || _shown.containsKey(notice.id)) continue;
      _remember(notice);
      _show(notice);
    }
  }

  void clearAll() {
    _all = const [];
    [..._shown.values].forEach(_clear);
  }

  // What this device showed before. An app starts often, and gets the same again.

  List<String> get _seen => [
    for (final id in (_device.choice<String>(_seenKey) ?? '').split(' '))
      if (id.isNotEmpty) id,
  ];

  void _write(List<String> seen) => _device.setChoice(
    _seenKey,
    seen.skip(max(0, seen.length - _mostSeen)).join(' '),
  );

  void _remember(WorldNotice notice) => _write([..._seen, notice.id]);

  void _forget(WorldNotice notice) => _write(_seen..remove(notice.id));

  static String _keyOf(WorldNotice notice) => 'world ${notice.id}';

  void _clear(WorldNotice notice) {
    _shown.remove(notice.id);
    unawaited(_notifier.clearOther(_keyOf(notice)));
  }

  void _show(WorldNotice notice) {
    _shown[notice.id] = notice;
    final (title, body) = worldNoticeText(
      notice,
      hidesText: _settings.value.hideText,
    );
    final isOnComputer = defaultTargetPlatform != TargetPlatform.android;
    unawaited(
      _notifier.showOther(
        _keyOf(notice),
        title: title,
        body: body,
        lockedTitle: 'A shared world',
        lockedBody: 'Open Null9 to see more.',
        actions: [
          if (notice.kind == WorldNews.stillYours && isOnComputer) ...[
            const NoticeAction(_give, 'Give it back…'),
            const NoticeAction(_later, 'Not yet'),
          ] else
            NoticeAction.open,
        ],
        onAction: (action) => unawaited(_onAction(notice, action)),
      ),
    );
  }

  Future<void> _onAction(WorldNotice notice, String action) async {
    _clear(notice);
    if (action != _later) {
      _open((notice: notice, givesBack: action == _give));
    }
    try {
      await _session()?.api.worlds.sawNotice(notice.worldId);
    } on ApiException {
      // This device knows that it was seen. Another one may say it again.
    }
  }
}

/// The title and the text of the notification about [notice].
(String, String) worldNoticeText(
  WorldNotice notice, {
  required bool hidesText,
}) {
  final what = hidesText ? 'a shared world' : noticeText(notice.worldName);
  return switch (notice.kind) {
    WorldNews.stillYours => (
      'You still have $what',
      'You have had it for a day. Nobody else can play it until you give it '
          'back.',
    ),
    WorldNews.released => (
      hidesText
          ? 'Someone released a shared world'
          : '${noticeText(notice.byName ?? 'Someone')} released $what',
      'What you played since is still in your folder.',
    ),
  };
}
