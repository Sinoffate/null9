import 'dart:async';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:null9/certificates/card_order.dart';
import 'package:null9/certificates/card_reader.dart';
import 'package:null9/security_keys/key_order.dart' show textFrom;

/// A smart card that answers when a test says so.
class FakeCardReader implements CardReader {
  final List<(CardOrder, String?, Uint8List?)> asked = [];
  Completer<CardAnswer>? _waiting;

  bool get isWaiting => _waiting != null;

  @override
  bool hasOwnWindow = false;

  @override
  bool canTap = false;

  /// The public key of the card with this number.
  static Uint8List keyOf(int number) => Uint8List.fromList([number]);

  static String hashOf(int number) =>
      textFrom(Uint8List.fromList(sha256.convert(keyOf(number)).bytes));

  @override
  Future<CardAnswer> ask(CardOrder order, {String? pin, Uint8List? chosen}) {
    if (isWaiting) throw const CardException(CardProblem.failed);
    asked.add((order, pin, chosen));
    return (_waiting = Completer()).future;
  }

  void sign() =>
      _take().complete(CardAnswer(keyOf(0), Uint8List.fromList([1, 2, 3])));

  void fail(CardException problem) => _take().completeError(problem);

  /// Something that no reader should do.
  void crash() => _take().completeError(ArgumentError());

  @override
  void cancel() {
    if (isWaiting) fail(const CardException(CardProblem.cancelled));
  }

  Completer<CardAnswer> _take() {
    final waiting = _waiting!;
    _waiting = null;
    return waiting;
  }
}
