/// Turns the desktop's shortcut signals into single presses of hotkeys.
///
/// GNOME repeats "activated" while a key is held, and can lose its release. See issue 74.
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
  var _quietUntil = startGap;
  var _isLocked = false;

  /// GNOME waits up to 2 seconds before it repeats a key, if the person set it to. Two
  /// signs closer together than this are one press, unless a release came between them.
  static const repeatGap = Duration(milliseconds: 2500);

  /// A sign this soon after the start or an unlock can come from a key that was down
  /// before.
  static const startGap = Duration(milliseconds: 500);

  void activated(String name) {
    final now = _now();
    final last = _lastSign[name];
    _lastSign[name] = now;
    if (_isLocked || now < _quietUntil) return;
    if (last != null && now - last < repeatGap) return;
    _onPress(name);
  }

  void deactivated(String name) => _lastSign.remove(name);

  void lockChanged({required bool locked}) {
    _isLocked = locked;
    if (!locked) _quietUntil = _now() + startGap;
  }
}
