import 'dart:async';
import 'dart:typed_data';

import 'package:null9/security_keys/key_order.dart';
import 'package:null9/security_keys/key_reader.dart';

/// A security key that answers when a test says so.
class FakeKeyReader implements KeyReader {
  final List<(KeyOrder, String?)> asked = [];
  Completer<KeyAnswer>? _waiting;

  bool get isWaiting => _waiting != null;

  @override
  bool hasOwnWindow = false;

  @override
  bool canTap = false;

  @override
  Future<KeyAnswer> ask(KeyOrder order, {String? pin}) {
    if (isWaiting) throw const KeyException(KeyProblem.failed);
    asked.add((order, pin));
    return (_waiting = Completer()).future;
  }

  void touch() {
    final bytes = Uint8List.fromList([1, 2, 3]);
    _take().complete(
      asked.last.$1.isNew
          ? KeyAnswer.added(id: bytes, attestation: bytes)
          : KeyAnswer.signed(
              id: bytes,
              authenticatorData: bytes,
              signature: bytes,
            ),
    );
  }

  void fail(KeyProblem problem, {int? triesLeft}) =>
      _take().completeError(KeyException(problem, triesLeft: triesLeft));

  /// Something that no reader should do.
  void crash() => _take().completeError(ArgumentError());

  @override
  void cancel() {
    if (isWaiting) fail(KeyProblem.cancelled);
  }

  Completer<KeyAnswer> _take() {
    final waiting = _waiting!;
    _waiting = null;
    return waiting;
  }
}
