import 'dart:math';

/// How much of the upload a share from a separate program may use.
///
/// Voice and picture have a connection each, and neither knows of the other. So the share
/// starts low, and gets less when the voice takes longer than usual or gets lost.
class ShareAllowance {
  /// In kilobits per second. With less, a picture can hardly be read.
  static const least = 300;

  /// What a share starts with. Fast connections allow everything within ten seconds.
  static const first = 1500;

  static const _slower = Duration(milliseconds: 80);
  static const _moreLost = 0.05;

  /// How many looks in a row must agree before more is allowed again.
  static const _patience = 5;

  /// Null while there is no limit from here.
  int? _kbps = first;

  /// Whether the voice has suffered during this share. Then more could be too much.
  bool _isCareful = false;
  bool get isCareful => _isCareful;
  Duration? _usualDelay;
  double _usualLoss = 0;
  int _good = 0;
  int _bad = 0;

  /// What to send out of [wanted] kilobits per second.
  int apply(int wanted) => min(wanted, _kbps ?? wanted);

  /// Takes in how the voice does without a share, as [look] does.
  void rest({required Duration delay, required double loss}) {
    _kbps = first;
    _isCareful = false;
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
      if (_kbps == null || ++_good < (_isCareful ? _patience : 1)) return;
      _good = 0;
      final more = now * (_isCareful ? 23 : 30) ~/ 20;
      _kbps = more < wanted ? more : null;
      return;
    }
    _good = 0;
    _isCareful = true;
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
