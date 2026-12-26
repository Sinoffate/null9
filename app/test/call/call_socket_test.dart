// ignore_for_file: implementation_imports
import 'dart:async';
import 'dart:io' hide WebSocketException;

import 'package:flutter_test/flutter_test.dart';
import 'package:livekit_client/src/support/websocket.dart';
import 'package:null9/call/call_room.dart';
import 'package:null9/call/call_socket.dart';

void main() {
  test('carries messages both ways and says when it ends', () async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    final asked = Completer<String?>();
    server.listen((request) async {
      asked.complete(request.headers.value('authorization'));
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((message) async {
        socket.add(message);
        await socket.close();
      });
    });

    final heard = <Object?>[];
    final ended = Completer<void>();
    final socket = await CallSocket.connect(
      Uri.parse('ws://127.0.0.1:${server.port}/rtc'),
      headers: {'Authorization': 'Bearer token'},
      options: WebSocketEventHandlers(
        onData: heard.add,
        onDispose: ended.complete,
      ),
    );
    socket.send([1, 2, 3]);
    await ended.future;
    expect(await asked.future, 'Bearer token');
    expect(heard, [
      [1, 2, 3],
    ]);
    socket.send([4]); // Too late, and that is not an error.
    await socket.dispose();
  });

  test('an attempt that was given up on cannot join later', () async {
    final server = await ServerSocket.bind('127.0.0.1', 0);
    addTearDown(server.close);
    final isClosed = Completer<void>();
    server.listen((socket) {
      // It never answers.
      socket.listen((_) {}, onDone: isClosed.complete, onError: (_) {});
    });

    await expectLater(
      CallSocket.connect(
        Uri.parse('ws://127.0.0.1:${server.port}/rtc'),
        limit: const Duration(milliseconds: 200),
      ),
      throwsA(isA<WebSocketException>()),
    );
    await isClosed.future.timeout(const Duration(seconds: 2));
  });

  test('the call uses it, and gives up no later than the kit', () {
    expect(
      CallSocket.limit,
      lessThanOrEqualTo(callConnection.timeouts.connection),
    );
  });
}
