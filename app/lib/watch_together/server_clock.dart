import 'dart:async';

/// Knows what time it is on the server, so that a wrong clock here does no harm. It asks a few
/// times and trusts the answer that came back fastest, then asks again every minute, because
/// clocks can be set or stand still while a device sleeps.
class ServerClock {
  ServerClock({required this._ask, required this._onSet, required this._time});

  /// Asks the server for its time. The number comes back with the answer.
  final void Function(int number) _ask;

  /// Called when the time here has changed.
  final void Function() _onSet;
  final DateTime Function() _time;

  static const _questions = 5;
  static const _between = Duration(milliseconds: 300);
  static const _again = Duration(minutes: 1);

  /// When each question went out.
  final _asked = <int, DateTime>{};
  int _last = 0;
  Timer? _next;

  /// How much the server's clock is ahead. Null until the first answer.
  Duration? _ahead;

  /// How long the best answer of this round took.
  Duration? _took;

  /// Null until the server has answered.
  DateTime? get now => switch (_ahead) {
    final ahead? => _time().add(ahead),
    null => null,
  };

  void start() {
    _asked.clear();
    _took = null;
    _askNow(1);
  }

  void stop() {
    _next?.cancel();
    _asked.clear();
  }

  void _askNow(int count) {
    _asked[++_last] = _time();
    _ask(_last);
    _next?.cancel();
    _next = count < _questions
        ? Timer(_between, () => _askNow(count + 1))
        : Timer(_again, start);
  }

  void onAnswer(int number, DateTime serverTime) {
    final asked = _asked.remove(number);
    if (asked == null) return;
    final now = _time();
    final took = now.difference(asked);
    // The clock was set back meanwhile.
    if (took.isNegative) return;
    if (_took case final best? when took >= best) return;
    _took = took;
    // It was the server's time about half way.
    _ahead = serverTime.add(took ~/ 2).difference(now);
    _onSet();
  }
}
