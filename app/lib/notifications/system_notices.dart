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
    this.buttons = const [],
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
  final List<NoticeButton> buttons;
}

/// The system's own notifications. The only thing the app knows about them.
abstract interface class SystemNotices {
  /// Call once, before anything else. Clears what an earlier run left behind.
  /// [onOpened] gets the id of a notice that the person clicked. [onButton] also gets the
  /// key of its button. The app stays where it is then.
  Future<void> start({
    required void Function(int id) onOpened,
    required void Function(int id, String key) onButton,
  });

  Future<void> show(Notice notice);

  Future<void> clear(int id);

  Future<void> clearAll();
}
