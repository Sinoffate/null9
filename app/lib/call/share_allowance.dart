import 'dart:math';

/// How much of the upload a share from a separate program may use.
///
/// Voice and picture have a connection each, and neither knows of the other. So the share
/// gets less while the voice takes longer than usual or gets lost.
class ShareAllowance {
  /// In kilobits per second. With less, a picture can hardly be read.
  static const least = 300;

  static const _slower = Duration(milliseconds: 80);
  static const _moreLost = 0.05;

  /// How many looks in a row must agree before anything but less is allowed.
  static const _patience = 5;

  /// Null while there is no limit from here.
  int? _kbps;
  Duration? _usualDelay;
  double _usualLoss = 0;
  int _good = 0;
  int _bad = 0;

  /// What to send out of [wanted] kilobits per second.
  int apply(int wanted) => min(wanted, _kbps ?? wanted);

  /// Takes in how the voice does without a share, as [look] does.
  void rest({required Duration delay, required double loss}) {
    _kbps = null;
    _good = _bad = 0;
    _usualDelay = delay;
    _usualLoss = loss;
  }

  /// Takes in how the voice does during a share: how long it takes to the server and back, and how
  /// much of it was lost, from 0 to 1. Call this every few seconds.
  void look({
    required Duration delay,
    required double loss,
    required int wanted,
  }) {
    final usual = _usualDelay;
    if (usual == null || delay < usual) _usualDelay = delay;
    _usualLoss = min(_usualLoss, loss);
    final isBad =
        delay > (_usualDelay! + _slower) || loss > _usualLoss + _moreLost;
    final now = apply(wanted);
    if (!isBad) {
      _bad = 0;
      if (_kbps == null || ++_good < _patience) return;
      _good = 0;
      final more = now * 5 ~/ 4;
      _kbps = more < wanted ? more : null;
      return;
    }
    _good = 0;
    if (now > least) {
      _kbps = max(least, now * 3 ~/ 5);
    } else if (++_bad >= _patience) {
      // It is not because of the share, so this is how the connection is.
      _bad = 0;
      _usualDelay = delay;
      _usualLoss = loss;
    }
  }
}
