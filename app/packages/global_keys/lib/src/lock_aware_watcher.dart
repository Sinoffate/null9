import 'package:dbus/dbus.dart';

import 'hold_trigger.dart';
import 'hold_watcher.dart';
import 'screen_lock.dart';
import 'start_result.dart';

/// Stops another watcher from reporting the key while the screen is locked.
///
/// X11 still tells apps about keys then, so typing a password would open the microphone.
class LockAwareWatcher implements HoldWatcher {
  LockAwareWatcher(this._inner, {DBusClient Function()? connect})
    : _lock = ScreenLock(connect ?? DBusClient.session) {
    _inner.changes.listen((_) => _update());
    _lock.changes.listen((_) => _update());
  }

  final HoldWatcher _inner;
  final ScreenLock _lock;
  final _state = HeldState();
  var _turn = 0;

  @override
  Stream<bool> get changes => _state.changes;

  @override
  bool get isHeld => _state.isHeld;

  @override
  Stream<void> get lost => _inner.lost;

  @override
  Future<StartResult> start(
    HoldTrigger trigger, {
    bool afterRelease = false,
  }) async {
    // Counted before any wait, so that a later stop() or start() always wins.
    final turn = ++_turn;
    const overtaken = CannotWatch(CannotWatchReason.stopped);
    await _inner.stop();
    if (turn != _turn || !await _lock.start()) return overtaken;
    return _inner.start(trigger, afterRelease: afterRelease);
  }

  void _update() => _state.set(_inner.isHeld && !_lock.isLocked);

  @override
  Future<void> stop() async {
    _turn++;
    await _inner.stop();
    await _lock.stop();
  }
}
