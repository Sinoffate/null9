import 'dart:async';

import 'hold_trigger.dart';
import 'start_result.dart';

/// What is known about a key that the person holds.
enum HeldSign {
  down,

  /// It was let go. Only said when that is certain, because the person's normal microphone
  /// may open after it.
  up,

  /// It was down, and may still be. [up] or [down] can follow.
  unsure,
}

/// Watches several keys and mouse buttons that the person holds, each for an action of its
/// own.
abstract interface class HeldKeysWatcher {
  /// The name of an action, and what happened to its key. A key that is down when watching
  /// starts does not count until it is pressed again.
  Stream<(String action, HeldSign sign)> get changes;

  /// Fires when watching ends by itself. The keys do nothing until [start] is called again.
  Stream<void> get lost;

  /// Starts watching [keys], by the names of their actions, instead of any earlier ones.
  /// Answers for each of them. On Wayland this can show a prompt and then waits for the
  /// person.
  Future<Map<String, StartResult>> start(Map<String, HoldTrigger> keys);

  /// Whatever was held is [HeldSign.unsure] after this.
  Future<void> stop();
}

/// Keeps what is known about each key, and reports each change once.
class HeldKeys {
  final _changes = StreamController<(String, HeldSign)>.broadcast(sync: true);

  /// Whether each key that was not seen to go up is certain to be down.
  final _isSure = <String, bool>{};

  Stream<(String, HeldSign)> get changes => _changes.stream;

  /// Whether it is down, or may be.
  bool isHeld(String action) => _isSure.containsKey(action);

  void down(String action) {
    if (_isSure[action] == true) return;
    _isSure[action] = true;
    _changes.add((action, HeldSign.down));
  }

  void up(String action) {
    if (_isSure.remove(action) != null) _changes.add((action, HeldSign.up));
  }

  void lose(String action) {
    if (_isSure[action] != true) return;
    _isSure[action] = false;
    _changes.add((action, HeldSign.unsure));
  }

  void loseAll() => _isSure.keys.toList().forEach(lose);
}
