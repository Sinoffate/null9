import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/api/server_address.dart';
import 'package:null9/terminal/terminal_socket.dart';

/// The connection of a terminal, with a small server on this machine.
void main() {
  for (final isGuest in [false, true]) {
    test('${isGuest ? 'a guest' : 'a member'} asks at their address', () async {
      final server = await HttpServer.bind('localhost', 0);
      addTearDown(() => server.close(force: true));
      late final HttpRequest asked;
      final heard = <Object?>[];
      server.listen((request) async {
        asked = request;
        final socket = await WebSocketTransformer.upgrade(request);
        socket
          ..listen(heard.add)
          ..add([7]);
      });
      final socket = await connectTerminal(
        ServerAddress.parse('http://localhost:${server.port}'),
        'token',
        'g',
        isGuest: isGuest,
      );
      expect(await socket!.messages.first, Uint8List.fromList([7]));
      expect(
        asked.uri.path,
        isGuest ? '/api/v1/guest/terminals/g/live' : '/api/v1/terminals/g/live',
      );
      expect(asked.headers.value('authorization'), 'Bearer token');
      expect(heard, isEmpty);
      socket.close();
    });
  }
}
