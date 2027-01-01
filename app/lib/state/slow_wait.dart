import 'dart:async';

import 'package:flutter/foundation.dart';

/// How long this person has to wait before they can write in a channel with slow mode again.
/// The threads of the channel share it.
///
/// It counts seconds by itself, so a wrong clock does no harm.
class SlowWait extends ChangeNotifier {
  SlowWait(this._every);

  final int Function() _every;

  /// How many seconds lie between two messages now. 0 for someone who is not slowed.
  int get every => _every();

  int _left = 0;
  Timer? _timer;
  bool _isDisposed = false;

  /// The newest message of this person that the server told of.
  int _lastSeq = 0;

  /// Whether a message is on its way, so that nobody knows yet if the server has it.
  bool _isOnItsWay = false;

  /// Counts the waits, so that a new one can be told from the old one going on.
  int get round => _round;
  int _round = 0;

  /// In seconds.
  int get left => every == 0 ? 0 : _left;
  bool get isOn => left > 0;

  /// This person wrote something. [seq] is that of the message, once the server has it.
  void start({int? seq}) {
    if (seq == null) {
      _isOnItsWay = true;
    } else {
      _isOnItsWay = false;
      if (seq <= _lastSeq) return;
      _lastSeq = seq;
    }
    _count(every);
  }

  /// The server refused a message, because there are [seconds] left.
  void refused(int seconds) {
    _isOnItsWay = false;
    _count(seconds);
  }

  /// The message did not go, but not because of the wait.
  void stop() {
    _isOnItsWay = false;
    _count(0);
  }

  /// The server said that there are [seconds] left, when it had everything up to [seq].
  void tell(int seconds, {required int seq}) {
    if (_isOnItsWay || seq < _lastSeq) return;
    _lastSeq = seq;
    _count(seconds);
  }

  void _count(int seconds) {
    _timer?.cancel();
    if (_isDisposed) return;
    final from = every == 0 ? 0 : seconds;
    final isChanged = from != _left;
    _left = from;
    if (from > 0) {
      _round++;
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        // The ticks count on while the device sleeps.
        _left = from > timer.tick ? from - timer.tick : 0;
        if (_left == 0) timer.cancel();
        // Above a minute, only the minutes show.
        if (_left <= 60 || _left % 60 == 0) notifyListeners();
      });
    }
    if (isChanged) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
