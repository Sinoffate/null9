import 'dart:async';

import 'held_keys.dart';
import 'hold_trigger.dart';
import 'polling_watcher.dart';
import 'screen_lock.dart';
import 'start_result.dart';

/// Asks about the chosen keys many times a second, for the reasons that [PollingWatcher]
/// gives.
class PollingHeldKeys implements HeldKeysWatcher {
  PollingHeldKeys(
    this._open, {
    this._lock,
    this.interval = const Duration(milliseconds: 10),
  }) {
    _lock?.changes.listen((locked) {
      if (locked) _keys.loseAll();
    });
  }

  final KeyReader Function() _open;

  /// Null where the system itself hides keys that are pressed on the lock screen.
  final ScreenLock? _lock;
  final Duration interval;

  final _keys = HeldKeys();
  final _lost = StreamController<void>.broadcast();
  KeyReader? _reader;
  Timer? _timer;
  var _turn = 0;

  @override
  Stream<(String, HeldSign)> get changes => _keys.changes;

  @override
  Stream<void> get lost => _lost.stream;

  @override
  Future<Map<String, StartResult>> start(Map<String, HoldTrigger> keys) async {
    // Counted before any wait, so that a later stop() or start() always wins.
    final turn = ++_turn;
    _close();
    if (keys.isEmpty) {
      await _lock?.stop();
      return const {};
    }
    Map<String, StartResult> all(StartResult result) => {
      for (final action in keys.keys) action: result,
    };
    final isFollowingLock = await _lock?.start() ?? true;
    if (!isFollowingLock || turn != _turn) {
      return all(const CannotWatch(CannotWatchReason.stopped));
    }
    try {
      final reader = _reader = _open();
      keys.values.forEach(reader.isDown);
      final wasDown = {...keys.keys};
      _timer = Timer.periodic(interval, (_) => _check(reader, keys, wasDown));
      return all(const Watching());
    } on Object {
      _close();
      return all(const CannotWatch(CannotWatchReason.systemError));
    }
  }

  /// The program that was in front when each key was last seen to be down. Windows does not
  /// hide the keys from us while that one is in front.
  final _seenBehind = <String, int>{};

  void _check(
    KeyReader reader,
    Map<String, HoldTrigger> keys,
    Set<String> wasDown,
  ) {
    if (_lock?.isLocked ?? false) {
      wasDown.addAll(keys.keys);
      return;
    }
    try {
      int front() => reader is HidingKeyReader ? reader.front : 1;
      final before = front();
      final down = {
        for (final MapEntry(key: action, value: trigger) in keys.entries)
          if (reader.isDown(trigger)) action,
      };
      final after = front();
      for (final action in keys.keys) {
        if (down.contains(action)) {
          _seenBehind[action] = before == after ? after : 0;
          if (wasDown.add(action)) _keys.down(action);
        } else if (_keys.isHeld(action) &&
            (after == 0 || before != after || after != _seenBehind[action])) {
          // It may only be hidden. This looks again until the window is one that shows it.
          _keys.lose(action);
        } else {
          wasDown.remove(action);
          _keys.up(action);
        }
      }
    } on Object {
      _close();
      _lost.add(null);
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
    _keys.loseAll();
  }
}
