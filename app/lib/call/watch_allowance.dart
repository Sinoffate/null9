/// How many shares have to wait so that the voice of a call stays clear.
///
/// Voice and the picture of another channel have a connection each, and neither knows of
/// the other. When the voice suffers, pictures that come in two sizes go to the light one.
/// If that is not enough, half of them pause, then half of the rest. They come back one by
/// one, and the sharp size last.
class WatchAllowance {
  static const _slower = Duration(milliseconds: 80);
  static const _moreLost = 0.05;

  /// With fewer packets than this since the last look, the share of lost ones says little.
  static const _enough = 20;

  /// How many looks in a row must be bad before pictures pause.
  static const _patience = 2;

  static const _firstPause = Duration(seconds: 15);
  static const _longestPause = Duration(minutes: 2);

  /// How long all must be well before the next pause is a short one again.
  static const _longGood = Duration(minutes: 1);

  int _paused = 0;
  Duration _pause = _firstPause;

  /// When a picture last paused, or came back.
  Duration _since = Duration.zero;

  /// Whether the last thing that happened is that one came back.
  bool _cameBack = false;
  Duration? _usualDelay;
  double? _usualLoss;
  int _received = 0;
  int _lost = 0;
  int _bad = 0;

  /// How many of the pictures have to wait.
  int get paused => _paused;

  /// Whether those that have a light size have to take it.
  bool get isLighter => _isLighter;
  bool _isLighter = false;

  /// Whether the voice did badly at the last look.
  bool get isBad => _isBad;
  bool _isBad = false;

  /// Takes in how the voice of the call does at the time [now]: how long it takes to the
  /// server and back, and how many packets have arrived and got lost so far. Call this
  /// every few seconds, also without a picture that could wait. [pictures] counts those, and
  /// [sharp] those of them that could go from the sharp of two sizes to the light one.
  void look({
    required Duration now,
    required Duration? delay,
    required int received,
    required int lost,
    required int pictures,
    int sharp = 0,
  }) {
    final loss = _lossSince(received, lost);
    _isBad = false;
    if (pictures == 0) {
      _paused = 0;
      _isLighter = false;
      _cameBack = false;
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
    _isBad = isBad;
    _bad = isBad ? _bad + 1 : 0;
    if (_paused > pictures) _paused = pictures;
    final playing = pictures - _paused;
    if (playing > 0 && _bad >= _patience) {
      if (_cameBack) {
        final wasTooEarly = now - _since < _longGood;
        _pause = !wasTooEarly
            ? _firstPause
            : _pause * 2 > _longestPause
            ? _longestPause
            : _pause * 2;
      }
      if (sharp > 0 && !_isLighter) {
        _isLighter = true;
      } else {
        _paused += (playing + 1) ~/ 2;
      }
      _cameBack = false;
      _since = now;
      _bad = 0;
      return;
    }
    if (_paused == 0 && !_isLighter || now - _since < _pause) return;
    if (isBad) {
      // While others play, it may be because of them.
      if (playing > 0) return;
      // It is not because of the shares, so this is how the connection is.
      _usualDelay = delay ?? _usualDelay;
      _usualLoss = loss ?? _usualLoss;
    }
    _paused > 0 ? _paused-- : _isLighter = false;
    _cameBack = true;
    _since = now;
    _bad = 0;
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
