import 'dart:async';

import 'package:global_keys/global_keys.dart';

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

  void hold(bool held) {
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
    return result;
  }

  @override
  Future<void> stop() async {
    watching = null;
    if (isHeld) hold(false);
  }
}
