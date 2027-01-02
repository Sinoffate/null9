import 'dart:async';

import 'package:global_keys/global_keys.dart';

/// Watches a key as on Windows and X11: one that is down already counts when it starts,
/// unless it was told to leave that out.
class FakeWatcher implements HoldWatcher {
  final _changes = StreamController<bool>.broadcast(sync: true);
  final _lost = StreamController<void>.broadcast(sync: true);
  HoldTrigger? watching;
  var starts = 0;

  /// Whether the last start left out a key that was down already.
  bool? afterRelease;
  StartResult result = const Watching();

  @override
  var isHeld = false;

  /// Whether the person's finger is on the key, whether anyone watches or not.
  var _isDown = false;

  void hold(bool held) {
    _isDown = held;
    _report(held);
  }

  void _report(bool held) {
    isHeld = held;
    _changes.add(held);
  }

  void lose() {
    watching = null;
    _lost.add(null);
  }

  @override
  Stream<bool> get changes => _changes.stream;

  @override
  Stream<void> get lost => _lost.stream;

  @override
  Future<StartResult> start(
    HoldTrigger trigger, {
    bool afterRelease = false,
  }) async {
    starts++;
    this.afterRelease = afterRelease;
    watching = trigger;
    if (_isDown && !afterRelease) _report(true);
    return result;
  }

  @override
  Future<void> stop() async {
    watching = null;
    if (isHeld) _report(false);
  }
}
