import 'dart:async';

import 'hold_trigger.dart';
import 'start_result.dart';

/// Watches one key or mouse button.
abstract interface class HoldWatcher {
  /// True when the key goes down, false when it goes up. Also false whenever the watcher
  /// can no longer be sure that the key is down.
  Stream<bool> get changes;

  bool get isHeld;

  /// Fires when watching ends by itself, such as when the desktop's shortcut service
  /// restarts. The key does nothing until [start] is called again.
  Stream<void> get lost;

  /// Starts watching [trigger] instead of any earlier one. On Wayland this can show a
  /// prompt and then waits for the person.
  ///
  /// With [afterRelease], a key that is down already counts only from its next press.
  Future<StartResult> start(HoldTrigger trigger, {bool afterRelease = false});

  Future<void> stop();
}

/// Keeps the state and reports each change once.
class HeldState {
  final _changes = StreamController<bool>.broadcast(sync: true);
  var _held = false;

  Stream<bool> get changes => _changes.stream;
  bool get isHeld => _held;

  void set(bool held) {
    if (held == _held) return;
    _held = held;
    _changes.add(held);
  }
}
