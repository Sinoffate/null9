// The kit has no public way to replace this part.
// ignore_for_file: implementation_imports
import 'dart:async';
import 'dart:io' as io;

import 'package:livekit_client/livekit_client.dart' show NetworkOptions;
import 'package:livekit_client/src/support/websocket.dart';

/// The connection to the call server over which a call is set up.
///
/// The kit has its own, but only stops waiting for an attempt that takes too long. When
/// the network returns, that attempt still goes through, and the server then takes us
/// for a second copy of ourselves and removes the first. This one ends the attempt.
class CallSocket extends LiveKitWebSocket {
  CallSocket._(this._socket, WebSocketEventHandlers? handlers) {
    _socket.listen(
      (message) {
        if (!isDisposed) handlers?.onData?.call(message);
      },
      onError: (_) {}, // It also ends then.
      onDone: () => handlers?.onDispose?.call(),
    );
    onDispose(_socket.close);
  }

  final io.WebSocket _socket;

  /// How long an attempt may take. The kit must not give up on it sooner.
  static const limit = Duration(seconds: 10);

  /// How long a resumed call goes on trying while its device can't reach anything.
  static const patience = Duration(seconds: 3);

  /// A phone that changes its network has none for some milliseconds. After one failed
  /// attempt to resume, the kit would build the whole call again, and the others would hear
  /// nothing for about 3 seconds.
  static Future<CallSocket> connect(
    Uri address, {
    WebSocketEventHandlers? options,
    Map<String, String>? headers,
    NetworkOptions? networkOptions,
    Duration limit = CallSocket.limit,
  }) async {
    final isResumed = address.queryParameters['reconnect'] == '1';
    final spent = Stopwatch()..start();
    while (true) {
      try {
        return await _connect(
          address,
          options: options,
          headers: headers,
          networkOptions: networkOptions,
          limit: limit - spent.elapsed,
        );
      } on WebSocketException catch (failure) {
        final mayTryAgain = isResumed && failure.error is io.SocketException;
        if (!mayTryAgain || spent.elapsed > patience) rethrow;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  static Future<CallSocket> _connect(
    Uri address, {
    required Duration limit,
    WebSocketEventHandlers? options,
    Map<String, String>? headers,
    NetworkOptions? networkOptions,
  }) async {
    if (networkOptions?.certificatePinning?.isEnabled ?? false) {
      throw UnsupportedError('Certificate pinning');
    }
    final client = io.HttpClient();
    var isLate = false;
    // This does not end a TLS handshake, so the check below closes the connection
    // after one, before anything is sent over it.
    final giveUp = Timer(limit, () {
      isLate = true;
      client.close(force: true);
    });
    client.connectionFactory = (url, proxyHost, proxyPort) async {
      final attempt = await switch (proxyHost) {
        final proxy? => io.Socket.startConnect(proxy, proxyPort!),
        _ when url.isScheme('https') => io.SecureSocket.startConnect(
          url.host,
          url.port,
        ),
        _ => io.Socket.startConnect(url.host, url.port),
      };
      final socket = attempt.socket.then((socket) {
        if (!isLate) return socket;
        socket.destroy();
        throw const io.SocketException('Took too long');
      });
      return io.ConnectionTask.fromSocket(socket, attempt.cancel);
    };
    try {
      return CallSocket._(
        await io.WebSocket.connect(
          address.toString(),
          headers: headers,
          customClient: client,
        ),
        options,
      );
    } catch (error) {
      throw WebSocketException('Failed to connect', error);
    } finally {
      giveUp.cancel();
      client.close();
    }
  }

  @override
  void send(List<int> data) {
    if (_socket.readyState == io.WebSocket.open) _socket.add(data);
  }
}
