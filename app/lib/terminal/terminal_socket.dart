import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import '../api/server_address.dart';

/// The connection that carries the sealed messages of one terminal.
abstract interface class TerminalSocket {
  /// Ends with the connection.
  Stream<Uint8List> get messages;

  /// Completes once there is room for the next message, or the connection is over. Wait for
  /// that, because the server reads more slowly if we send too much.
  Future<void> send(Uint8List message);
  void close();
}

/// Opens the connection of the terminal that has [groupId]. Null if there is none right now, or
/// if this device has no part in that terminal yet. Guests have an address of their own.
Future<TerminalSocket?> connectTerminal(
  ServerAddress address,
  String token,
  String groupId, {
  bool isGuest = false,
}) async {
  try {
    final socket = await WebSocket.connect(
      '${isGuest ? address.guestTerminal(groupId) : address.terminal(groupId)}',
      headers: {HttpHeaders.authorizationHeader: 'Bearer $token'},
      // It could show how much of a message is alike. They are sealed, so it gains nothing.
      compression: CompressionOptions.compressionOff,
    ).timeout(const Duration(seconds: 15));
    // Notices a connection that died without a word.
    socket.pingInterval = const Duration(seconds: 15);
    return _NetworkSocket(socket);
  } on Exception {
    return null;
  }
}

class _NetworkSocket implements TerminalSocket {
  _NetworkSocket(this._socket);

  final WebSocket _socket;
  Future<void>? _sending;

  @override
  Stream<Uint8List> get messages => _socket
      .where((message) => message is List<int>)
      .map((message) => Uint8List.fromList(message as List<int>));

  @override
  Future<void> send(Uint8List message) async {
    await _sending;
    if (_socket.readyState != WebSocket.open) return;
    // Unlike `add`, this waits while the network is slower than we are.
    final sending = _socket.addStream(Stream.value(message));
    _sending = sending.catchError((_) {});
    await _sending;
    _sending = null;
  }

  @override
  void close() {
    // It can't be closed while something is on its way. If that never gets through, the missing
    // answer to a ping ends it.
    unawaited(
      (_sending ?? Future<void>.value())
          .then((_) => _socket.close())
          .then((_) {}, onError: (_) {}),
    );
  }
}
