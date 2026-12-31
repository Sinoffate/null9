/// Something to press on a notification.
class NoticeButton {
  const NoticeButton(this.key, this.text);

  /// Does the same as a click on the notification.
  static const open = NoticeButton('open', 'Open');

  /// What [SystemNotices.start] says when it is pressed. Letters and hyphens only.
  final String key;
  final String text;
}

/// A notification as the system shows it.
class Notice {
  const Notice({
    required this.id,
    required this.title,
    required this.body,
    this.alerts = true,
    this.isPrivate = true,
    this.lockedTitle,
    this.isSilent = false,
    this.actions = const [],
  });

  /// Showing another notice with the same id replaces the first.
  final int id;
  final String title;
  final String body;

  /// Whether to make a sound.
  final bool alerts;

  /// Whether a locked phone hides the words, unless the person chose otherwise. False only
  /// for words that name nobody and no channel.
  final bool isPrivate;

  /// What a locked phone shows in place of the words. Null for a new message.
  final String? lockedTitle;

  /// Whether it never makes a sound or lights up a dark screen, on a computer too.
  final bool isSilent;

  /// Buttons, where the system shows any. On a locked phone, only those of a notice that is
  /// not private work without unlocking it.
  final List<NoticeAction> actions;
}

/// A button of a [Notice]. Its [id] has no spaces.
class NoticeAction {
  const NoticeAction(this.id, this.label);

  /// Does the same as a click on the notice.
  static const open = NoticeAction('open', 'Open');

  final String id;
  final String label;
}

/// The system's own notifications. The only thing the app knows about them.
abstract interface class SystemNotices {
  /// Call once, before anything else. Clears what an earlier run left behind.
  /// [onOpened] gets the id of a notice that the person clicked, and [onAction] that of a
  /// notice and of its button.
  Future<void> start({
    required void Function(int id) onOpened,
    required void Function(int id, String action) onAction,
  });

  Future<void> show(Notice notice);

  Future<void> clear(int id);

  Future<void> clearAll();
}
