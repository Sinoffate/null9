import 'dart:convert';
import 'dart:io';

import 'package:null9/api/one_origin.dart';
import 'package:null9/plex/plex_api.dart';

/// A server that answers like Plex does.
class FakePlex {
  FakePlex._(this._server) {
    _server.listen(_answer);
  }

  static Future<FakePlex> start() async =>
      FakePlex._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _server;

  /// What the person's sign-in on the page gives, once they did it.
  String? token;
  int pinStatus = 200;
  int seconds = 900;

  /// How many of the next questions about the code get no answer.
  int lost = 0;
  int resourcesStatus = 200;
  List<Object?> resources = [];
  final asked =
      <({String line, String? clientId, String? token, String? body})>[];

  late final api = PlexApi(
    origin: OneOrigin.unchecked(
      Uri.parse('http://127.0.0.1:${_server.port}'),
      timeout: const Duration(seconds: 2),
    ),
  );

  Future<void> _answer(HttpRequest request) async {
    asked.add((
      line: '${request.method} ${request.uri}',
      clientId: request.headers.value('X-Plex-Client-Identifier'),
      token: request.headers.value('X-Plex-Token'),
      body: await utf8.decodeStream(request),
    ));
    final (int, Object?) answer;
    switch (request.uri.path) {
      case '/api/v2/pins':
        answer = (201, {'id': 7, 'code': 'a b&c', 'expiresIn': seconds});
      case '/api/v2/pins/7':
        if (lost > 0) {
          lost--;
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          socket.destroy();
          return;
        }
        answer = (pinStatus, {'authToken': token});
      case '/api/v2/resources':
        answer = (resourcesStatus, resources);
      default:
        answer = (404, null);
    }
    request.response.statusCode = answer.$1;
    request.response.write(jsonEncode(answer.$2));
    await request.response.close();
  }

  Future<void> stop() => _server.close(force: true);
}
