import 'dart:async';

import 'package:global_keys/global_keys.dart';

class FakeHeldKeysWatcher implements HeldKeysWatcher {
  final _changes = StreamController<(String, HeldSign)>.broadcast(sync: true);
  final _lost = StreamController<void>.broadcast(sync: true);
  Map<String, HoldTrigger>? watching;

  void say(String id, HeldSign sign) => _changes.add((id, sign));

  void lose() {
    watching = null;
    _lost.add(null);
  }

  @override
  Stream<(String, HeldSign)> get changes => _changes.stream;

  @override
  Stream<void> get lost => _lost.stream;

  @override
  Future<Map<String, StartResult>> start(Map<String, HoldTrigger> keys) async {
    watching = keys;
    return keys.map((id, _) => MapEntry(id, const Watching()));
  }

  @override
  Future<void> stop() async => watching = null;
}
