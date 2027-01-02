import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Whether the server answers a device that asks for its own address, as an app does before
/// a call. That goes over UDP, in the format of RFC 8489 (STUN).
Future<bool> findsOwnAddress(
  String host, {
  int port = 3478,
  Duration patience = const Duration(seconds: 3),
  required Future<void> stopped,
}) async {
  final sockets = <RawDatagramSocket>[];
  Timer? again;
  final answered = Completer<bool>();
  void finish(bool isFine) {
    if (!answered.isCompleted) answered.complete(isFine);
  }

  final timer = Timer(patience, () => finish(false));
  unawaited(stopped.then((_) => finish(false)));
  try {
    final question = _question();
    final found = await Future.any([
      InternetAddress.lookup(host),
      answered.future.then((_) => <InternetAddress>[]),
    ]);
    final asks = <void Function()>[];
    for (final address in found) {
      final isV6 = address.type == InternetAddressType.IPv6;
      try {
        final socket = await RawDatagramSocket.bind(
          isV6 ? InternetAddress.anyIPv6 : InternetAddress.anyIPv4,
          0,
        );
        sockets.add(socket);
        socket.listen((event) {
          if (event != RawSocketEvent.read) return;
          final answer = socket.receive()?.data;
          if (answer != null && _answers(answer, question)) finish(true);
        }, onError: (_) {});
        asks.add(() => socket.send(question, address, port));
      } on SocketException {
        // This device has no such address.
      }
    }
    void ask() {
      for (final ask in asks) {
        try {
          ask();
        } on SocketException {
          // There is no way there from this network.
        }
      }
    }

    if (!answered.isCompleted) {
      ask();
      // A packet can get lost.
      again = Timer.periodic(const Duration(milliseconds: 500), (_) => ask());
    }
    return await answered.future;
  } on SocketException {
    return false;
  } finally {
    timer.cancel();
    again?.cancel();
    for (final socket in sockets) {
      socket.close();
    }
  }
}

const _cookie = 0x2112A442;

/// The type, no contents, a fixed number, and 12 random bytes that the answer repeats.
Uint8List _question() {
  final random = Random.secure();
  final question = Uint8List(20);
  ByteData.sublistView(question)
    ..setUint16(0, 0x0001)
    ..setUint16(2, 0)
    ..setUint32(4, _cookie);
  for (var i = 8; i < 20; i++) {
    question[i] = random.nextInt(256);
  }
  return question;
}

bool _answers(Uint8List answer, Uint8List question) {
  if (answer.length < 20) return false;
  if (ByteData.sublistView(answer).getUint16(0) != 0x0101) return false;
  for (var i = 4; i < 20; i++) {
    if (answer[i] != question[i]) return false;
  }
  return true;
}
