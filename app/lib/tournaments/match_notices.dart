import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../big_screen/pick.dart';
import '../notifications/notice_text.dart';
import '../notifications/notification_settings.dart';
import '../notifications/notifier.dart';
import '../notifications/system_notices.dart';
import '../screens/parts.dart';
import '../theme/palette.dart';
import 'tournament_parts.dart';
import 'tournaments.dart';

/// Notifications about matches, for someone who looks at another app.
class MatchNotices {
  MatchNotices({
    required this._notifier,
    required this._settings,
    required this._open,
  });

  final Notifier _notifier;
  final ValueListenable<NotificationSettings> _settings;
  final void Function(ReadyMatch match) _open;

  final _shown = <ReadyMatch>{};

  static String _keyOf(ReadyMatch match) => 'match ${match.id}';

  void show(ReadyMatch match) {
    _shown
      ..removeWhere((one) => one.id == match.id)
      ..add(match);
    final hidesText = _settings.value.hideText;
    unawaited(
      _notifier.showOther(
        _keyOf(match),
        title: hidesText
            ? 'You can play your match now'
            : noticeText(match.title),
        body: hidesText ? 'Open Null9 to see it.' : noticeText(match.detail),
        lockedTitle: 'News about a tournament',
        actions: const [NoticeAction.open],
        onAction: (_) {
          clear(match);
          _open(match);
        },
      ),
    );
  }

  void clear(ReadyMatch match) {
    if (_shown.remove(match)) unawaited(_notifier.clearOther(_keyOf(match)));
  }

  void clearAll() => [..._shown].forEach(clear);

  /// The person can no longer see this channel.
  void lostChannel(String channelId) =>
      _shown.where((one) => one.channelId == channelId).toList().forEach(clear);
}

/// Says in the app that a match can be played. It has a place of its own above the page, so
/// that it never covers the buttons of a call.
class ReadyMatchNote extends StatelessWidget {
  const ReadyMatchNote(
    this.match, {
    super.key,
    required this.onShow,
    required this.onLater,
  });

  final ReadyMatch match;
  final VoidCallback onShow;
  final VoidCallback onLater;

  @override
  Widget build(BuildContext context) => Padding(
    padding: context.palette.notice,
    child: Note(
      icon: tournamentIcon,
      title: '${match.title}.',
      text: '${match.detail}.',
      isBelow: true,
      action: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        spacing: 8,
        children: [
          Careful(
            child: TextButton(onPressed: onLater, child: const Text('Later')),
          ),
          FilledButton(onPressed: onShow, child: const Text('Show')),
        ],
      ),
    ),
  );
}
