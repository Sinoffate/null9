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

  test(
    'a resumed call waits for the new network, a new one does not',
    () async {
      final place = await ServerSocket.bind('127.0.0.1', 0);
      final port = place.port;
      await place.close();
      Uri address(String how) => Uri.parse('ws://127.0.0.1:$port/rtc?$how');

      await expectLater(
        CallSocket.connect(address('auto_subscribe=0')),
        throwsA(isA<WebSocketException>()),
      );
      final resumed = CallSocket.connect(address('reconnect=1'));
      await Future<void>.delayed(const Duration(milliseconds: 250));
      final server = await HttpServer.bind('127.0.0.1', port);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        await WebSocketTransformer.upgrade(request);
      });
      await (await resumed).dispose();
    },
  );

  test('a resumed call takes a refusal by the server at once', () async {
    final server = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => server.close(force: true));
    var asked = 0;
    server.listen((request) {
      asked++;
      request.response.statusCode = 404;
      unawaited(request.response.close());
    });
    await expectLater(
      CallSocket.connect(
        Uri.parse('ws://127.0.0.1:${server.port}/rtc?reconnect=1'),
      ),
      throwsA(isA<WebSocketException>()),
    );
    expect(asked, 1);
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

  test('nor can one that was given up on during its TLS handshake', () async {
    final folder = await Directory.systemTemp.createTemp('null9-test-');
    addTearDown(() => folder.delete(recursive: true));
    final key = '${folder.path}/key.pem';
    final certificate = '${folder.path}/certificate.pem';
    final made = await Process.run('openssl', [
      ...['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1'],
      ...['-keyout', key, '-out', certificate, '-subj', '/CN=localhost'],
      ...['-addext', 'subjectAltName=DNS:localhost'],
    ]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    // For the rest of this test file, and only here.
    SecurityContext.defaultContext.setTrustedCertificates(certificate);
    final ours = SecurityContext()
      ..useCertificateChain(certificate)
      ..usePrivateKey(key);

    final server = await ServerSocket.bind('localhost', 0);
    addTearDown(server.close);
    var wait = Duration.zero;
    var ended = Completer<int>();
    server.listen((socket) async {
      await Future<void>.delayed(wait);
      final secure = await SecureSocket.secureServer(socket, ours);
      var bytes = 0;
      secure.listen(
        (data) {
          bytes += data.length;
          secure.destroy();
          ended.complete(bytes);
        },
        onDone: () => ended.isCompleted ? null : ended.complete(bytes),
        onError: (_) {},
      );
    });
    Future<void> attempt() => expectLater(
      CallSocket.connect(
        Uri.parse('wss://localhost:${server.port}/rtc'),
        limit: const Duration(milliseconds: 300),
      ),
      throwsA(isA<WebSocketException>()),
    );

    await attempt();
    expect(await ended.future, isPositive, reason: 'in time, it asks to join');

    wait = const Duration(milliseconds: 600);
    ended = Completer();
    await attempt();
    expect(await ended.future, 0);
  });

  test('the call uses it, and gives up no later than the kit', () {
    expect(
      CallSocket.limit,
      lessThanOrEqualTo(callConnection.timeouts.connection),
    );
  });
}
