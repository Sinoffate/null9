import 'dart:async';

import 'hold_trigger.dart';
import 'hold_watcher.dart';
import 'start_result.dart';

/// Asks the system about one key or button.
abstract interface class KeyReader {
  bool isDown(HoldTrigger trigger);
  void close();
}

/// Reads keys on a system that answers "not down" for all of them while some windows are in
/// front.
abstract interface class HidingKeyReader implements KeyReader {
  /// Stands for the program in front. 0 while there is none, as on the lock screen.
  int get front;
}

/// Asks "is this key down?" many times a second.
///
/// Listening for key presses would mean receiving every key a person types, and one missed
/// release would leave the microphone open. Asking has neither problem.
class PollingWatcher implements HoldWatcher {
  PollingWatcher(
    this._open, {
    this.interval = const Duration(milliseconds: 10),
  });

  final KeyReader Function() _open;
  final Duration interval;
  final _state = HeldState();
  KeyReader? _reader;
  final _lost = StreamController<void>.broadcast();
  Timer? _timer;

  /// Whether the key has been down since before the start, and does not count yet.
  var _isLeftOut = false;

  @override
  Stream<bool> get changes => _state.changes;

  @override
  bool get isHeld => _state.isHeld;

  @override
  Stream<void> get lost => _lost.stream;

  @override
  Future<StartResult> start(
    HoldTrigger trigger, {
    bool afterRelease = false,
  }) async {
    _stop();
    try {
      final reader = _reader = _open();
      _isLeftOut = reader.isDown(trigger) && afterRelease;
      _timer = Timer.periodic(interval, (_) => _check(reader, trigger));
      return const Watching();
    } on Object {
      _stop();
      return const CannotWatch(CannotWatchReason.systemError);
    }
  }

  void _check(KeyReader reader, HoldTrigger trigger) {
    final bool down;
    try {
      down = reader.isDown(trigger);
    } on Object {
      _stop();
      _lost.add(null);
      return;
    }
    if (!down) _isLeftOut = false;
    _state.set(down && !_isLeftOut);
  }

  @override
  Future<void> stop() async => _stop();

  /// Has no wait in it, so that a start can't be overtaken halfway.
  void _stop() {
    _timer?.cancel();
    _timer = null;
    _reader?.close();
    _reader = null;
    _state.set(false);
  }
}
