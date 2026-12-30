/// A notification as the system shows it.
class Notice {
  const Notice({
    required this.id,
    required this.title,
    required this.body,
    this.alerts = true,
    this.isPrivate = true,
    this.hiddenTitle,
    this.lockedBody,
  });

  /// Showing another notice with the same id replaces the first.
  final int id;
  final String title;
  final String body;

  /// Whether to make a sound. Only phones listen to this, because computers only get
  /// notices that should.
  final bool alerts;

  /// Whether a locked phone hides the words, unless the person chose otherwise. False only
  /// for words that name nobody and no channel.
  final bool isPrivate;

  /// All that a locked phone shows while it hides the words. It names nobody and no
  /// channel. Null for "New message".
  final String? hiddenTitle;

  /// Takes the place of [body] on a locked phone that shows the words. Null for [body].
  final String? lockedBody;
}

/// The system's own notifications. The only thing the app knows about them.
abstract interface class SystemNotices {
  /// Call once, before anything else. Clears what an earlier run left behind.
  /// [onOpened] gets the id of a notice that the person clicked.
  Future<void> start({required void Function(int id) onOpened});

  Future<void> show(Notice notice);

  Future<void> clear(int id);

  Future<void> clearAll();
}
