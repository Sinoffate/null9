import 'dart:async';

import 'hold_trigger.dart';
import 'hotkey.dart';
import 'hotkey_watcher.dart';
import 'polling_watcher.dart';
import 'screen_lock.dart';
import 'start_result.dart';

/// Asks about the chosen keys many times a second, for the reasons that [PollingWatcher]
/// gives.
class PollingHotkeys implements HotkeyWatcher {
  PollingHotkeys(
    this._open, {
    this._lock,
    this.interval = const Duration(milliseconds: 10),
  });

  final KeyReader Function() _open;

  /// Null where the system itself hides keys that are pressed on the lock screen.
  final ScreenLock? _lock;
  final Duration interval;

  final _presses = StreamController<String>.broadcast();
  final _lost = StreamController<void>.broadcast();
  KeyReader? _reader;
  Timer? _timer;
  var _turn = 0;

  @override
  Stream<String> get presses => _presses.stream;

  @override
  Stream<void> get lost => _lost.stream;

  @override
  Future<Map<String, StartResult>> start(Map<String, Hotkey> hotkeys) async {
    // Counted before any wait, so that a later stop() or start() always wins.
    final turn = ++_turn;
    _close();
    if (hotkeys.isEmpty) {
      await _lock?.stop();
      return const {};
    }
    Map<String, StartResult> all(StartResult result) => {
      for (final action in hotkeys.keys) action: result,
    };
    final isFollowingLock = await _lock?.start() ?? true;
    if (!isFollowingLock || turn != _turn) {
      return all(const CannotWatch(CannotWatchReason.stopped));
    }
    try {
      final reader = _reader = _open();
      final triggers = {for (final hotkey in hotkeys.values) hotkey.trigger};
      triggers.forEach(reader.isDown);
      // A key that is down already was not pressed to set off anything.
      final wasDown = {...triggers};
      _timer = Timer.periodic(
        interval,
        (_) => _check(reader, hotkeys, triggers, wasDown),
      );
      return all(const Watching());
    } on Object {
      _close();
      return all(const CannotWatch(CannotWatchReason.systemError));
    }
  }

  void _check(
    KeyReader reader,
    Map<String, Hotkey> hotkeys,
    Set<HoldTrigger> triggers,
    Set<HoldTrigger> wasDown,
  ) {
    if (_lock?.isLocked ?? false) {
      wasDown.addAll(triggers);
      return;
    }
    try {
      for (final trigger in triggers) {
        if (!reader.isDown(trigger)) {
          wasDown.remove(trigger);
        } else if (wasDown.add(trigger)) {
          _press(reader, hotkeys, trigger);
        }
      }
    } on Object {
      _close();
      _lost.add(null);
    }
  }

  void _press(
    KeyReader reader,
    Map<String, Hotkey> hotkeys,
    HoldTrigger trigger,
  ) {
    // AltGr. It types characters, and Windows reports a left Ctrl with it.
    if (reader.isDown(HoldKey.altRight)) return;
    bool either(HoldKey left, HoldKey right) =>
        reader.isDown(left) || reader.isDown(right);
    final pressed = Hotkey(
      trigger,
      ctrl: either(HoldKey.controlLeft, HoldKey.controlRight),
      shift: either(HoldKey.shiftLeft, HoldKey.shiftRight),
      alt: reader.isDown(HoldKey.altLeft),
    );
    for (final MapEntry(key: action, value: hotkey) in hotkeys.entries) {
      if (hotkey == pressed) _presses.add(action);
    }
  }

  @override
  Future<void> stop() async {
    _turn++;
    _close();
    await _lock?.stop();
  }

  void _close() {
    _timer?.cancel();
    _timer = null;
    _reader?.close();
    _reader = null;
  }
}
