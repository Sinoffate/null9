import 'dart:async';
import 'dart:typed_data';

import 'package:null9/call/media_keys.dart';

/// Writes down what it is told. While it is frozen, it confirms nothing.
class FakeKeyHolder implements KeyHolder {
  final said = <String>[];
  bool isFrozen = false;
  final _waiting = <Completer<void>>[];

  void thaw() {
    isFrozen = false;
    for (final one in _waiting) {
      one.complete();
    }
    _waiting.clear();
  }

  Future<void> _hear(String what) {
    said.add(what);
    if (!isFrozen) return Future.value();
    final done = Completer<void>();
    _waiting.add(done);
    return done.future;
  }

  @override
  Future<void> setKey(int slot, Uint8List key, [Uint8List? sound]) => _hear(
    ['key $slot ${key.first}', if (sound != null) '${sound.first}'].join(' '),
  );
  @override
  Future<void> forget(int slot) => _hear('forget $slot');
  @override
  Future<void> useSlot(int? slot) => _hear('use $slot');
}
