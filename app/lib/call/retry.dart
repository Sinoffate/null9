/// Runs [action] up to five times within half a second, until it works.
Future<void> retryBriefly(Future<void> Function() action) async {
  for (var triesLeft = 4; ; triesLeft--) {
    try {
      return await action();
    } catch (_) {
      if (triesLeft == 0) rethrow;
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}
