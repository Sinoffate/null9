/// Whether a share may come in while the person is in another call.
///
/// Voice and picture then have a connection each, and neither knows of the other. A share
/// has one size, so a viewer can't ask for less of it. When the voice suffers, the
/// picture pauses, and comes back later.
class WatchAllowance {
  static const _slower = Duration(milliseconds: 80);
  static const _moreLost = 0.05;

  /// With fewer packets than this since the last look, the share of lost ones says little.
  static const _enough = 20;

  /// How many looks in a row must be bad before the picture pauses.
  static const _patience = 2;

  static const _firstPause = Duration(seconds: 15);
  static const _longestPause = Duration(minutes: 2);

  /// How long all must be well before the next pause is a short one again.
  static const _longGood = Duration(minutes: 1);

  bool _isPaused = false;
  Duration _pause = _firstPause;

  /// When the picture paused, or came back.
  Duration _since = Duration.zero;
  Duration? _usualDelay;
  double? _usualLoss;
  int _received = 0;
  int _lost = 0;
  int _bad = 0;

  bool get isPaused => _isPaused;

  /// Takes in how the voice of the call does at the time [now]: how long it takes to the
  /// server and back, and how many packets have arrived and got lost so far. Call this
  /// every few seconds, also when nothing of another channel is watched.
  void look({
    required Duration now,
    required Duration? delay,
    required int received,
    required int lost,
    required bool isWatching,
  }) {
    final loss = _lossSince(received, lost);
    if (!isWatching) {
      _isPaused = false;
      _pause = _firstPause;
      _since = now;
      _bad = 0;
      _usualDelay = delay ?? _usualDelay;
      _usualLoss = loss ?? _usualLoss;
      return;
    }
    if (delay != null && delay < (_usualDelay ??= delay)) _usualDelay = delay;
    if (loss != null && loss < (_usualLoss ??= loss)) _usualLoss = loss;
    final isBad =
        delay != null && delay > _usualDelay! + _slower ||
        loss != null && loss > _usualLoss! + _moreLost;
    _bad = isBad ? _bad + 1 : 0;
    if (!_isPaused) {
      if (now - _since >= _longGood) _pause = _firstPause;
      if (_bad < _patience) return;
      _isPaused = true;
      _since = now;
      _bad = 0;
      return;
    }
    if (now - _since < _pause) return;
    if (isBad) {
      // It is not because of the share, so this is how the connection is.
      _usualDelay = delay ?? _usualDelay;
      _usualLoss = loss ?? _usualLoss;
    }
    _isPaused = false;
    _since = now;
    _bad = 0;
    _pause = _pause * 2 > _longestPause ? _longestPause : _pause * 2;
  }

  double? _lossSince(int received, int lost) {
    final newReceived = received - _received;
    final newLost = lost - _lost;
    _received = received;
    _lost = lost;
    // Someone left, or packets that counted as lost came after all.
    if (newReceived < 0 || newLost < 0) return null;
    final all = newReceived + newLost;
    return all < _enough ? null : newLost / all;
  }
}
