import 'package:flutter/foundation.dart';

import 'setup_message.dart';

enum DirectState { connecting, open, ended }

/// A way straight to one other device. Everything that comes over it is untrusted.
abstract interface class DirectWay {
  /// The most bytes in one piece. A sealed message has up to 44 KB.
  static const largest = 64 * 1024;

  ValueListenable<DirectState> get state;

  /// What the other side sent, in order. Listen soon, and only once.
  Stream<Uint8List> get received;

  /// Uses what the other device told us through the server.
  void hear(SetupMessage message);

  /// Sends sealed bytes. Fails once the way has ended.
  Future<void> send(Uint8List sealed);

  Future<void> close();
}

/// Makes ways to other devices. Either shows them our internet address.
abstract interface class DirectWays {
  /// [tell] passes something to the other device through the server.
  Future<DirectWay> start(void Function(String data) tell);

  Future<DirectWay> answer(Offer offer, void Function(String data) tell);
}
