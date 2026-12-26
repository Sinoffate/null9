import 'dart:async';

/// Turns the desktop's shortcut signals into single presses of hotkeys.
///
/// GNOME repeats "activated" while a key is held, and loses its release when Ctrl, Shift or
/// Alt goes up first. See issue 74. A new press then looks like a repeat, but the next
/// repeat follows within [repeatWait], and after a press nothing does.
class HotkeyPresses {
  HotkeyPresses(this._onPress, {Duration Function()? now})
    : _now = now ?? _running();

  static Duration Function() _running() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final void Function(String name) _onPress;

  /// The time since this began.
  final Duration Function() _now;
  final _lastSign = <String, Duration>{};

  /// The keys that were down before anything counted. Their signs are repeats until they
  /// were let go, or quiet for [repeatGap].
  final _heldBefore = <String>{};

  /// Signs that can be a repeat or a press.
  final _inDoubt = <String, Timer>{};
  Duration? _quietUntil;
  var _isLocked = false;

  /// GNOME waits up to 2 seconds before it repeats a key, if the person set it to. A sign
  /// after more than this is a press.
  static const repeatGap = Duration(milliseconds: 2500);

  /// Longer than GNOME ever leaves between two repeats.
  static const repeatWait = Duration(milliseconds: 150);

  /// Nobody lets go of a key this soon after pressing it, so the sign before was a repeat.
  static const shortestPress = Duration(milliseconds: 40);

  /// A sign this soon after the start or an unlock can come from a key that was down
  /// before.
  static const startGap = Duration(milliseconds: 500);

  /// The desktop has agreed to the hotkeys. Nothing counts before this.
  void begin() => _quietUntil = _now() + startGap;

  void activated(String name) {
    final now = _now();
    final last = _lastSign[name];
    _lastSign[name] = now;
    final doubt = _inDoubt.remove(name)?..cancel();
    final quietUntil = _quietUntil;
    if (_isLocked || quietUntil == null || now < quietUntil) {
      _heldBefore.add(name);
      return;
    }
    if (last == null || now - last >= repeatGap) {
      _heldBefore.remove(name);
      return _onPress(name);
    }
    if (doubt != null || now - last <= repeatWait) return;
    if (_heldBefore.contains(name)) return;
    _inDoubt[name] = Timer(repeatWait, () {
      _inDoubt.remove(name);
      _onPress(name);
    });
  }

  void deactivated(String name) {
    _heldBefore.remove(name);
    final last = _lastSign.remove(name);
    final doubt = _inDoubt.remove(name)?..cancel();
    if (doubt != null && _now() - last! >= shortestPress) _onPress(name);
  }

  void stop() {
    for (final timer in _inDoubt.values) {
      timer.cancel();
    }
    _inDoubt.clear();
  }

  void lockChanged({required bool locked}) {
    _isLocked = locked;
    stop();
    if (!locked && _quietUntil != null) begin();
  }
}
