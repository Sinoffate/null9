/// Notices what stays closed for longer than a check of its encryption takes.
class Overdue {
  /// A new track, a key change and a short cut in the connection all take less.
  static const patience = Duration(seconds: 5);

  final _since = <String, Duration>{};

  /// Whether something will be overdue soon, if nothing changes.
  bool get isWaiting => _since.isNotEmpty;

  /// Answers which of [closed] have been closed since at least [patience] before [now].
  /// Give all that are closed each time, because anything left out starts anew.
  Set<String> update(Iterable<String> closed, Duration now) {
    final all = closed.toSet();
    _since.removeWhere((id, _) => !all.contains(id));
    return {
      for (final id in all)
        if (now - _since.putIfAbsent(id, () => now) >= patience) id,
    };
  }

  void clear() => _since.clear();
}
