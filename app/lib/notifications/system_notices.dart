/// A notification as the system shows it.
class Notice {
  const Notice({required this.id, required this.title, required this.body});

  /// Showing another notice with the same id replaces the first.
  final int id;
  final String title;
  final String body;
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
