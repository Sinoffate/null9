import 'dart:async';
import 'dart:io';

/// Certificates from a made-up authority, which this test program trusts from then on.
class Certificates {
  Certificates._(this._folder);

  final Directory _folder;

  static Future<Certificates> make() async {
    final folder = await Directory.systemTemp.createTemp('null9-home-');
    final made = Certificates._(folder);
    await made._openssl([
      ...['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '2'],
      ...['-keyout', 'ca.key', '-out', 'ca.pem', '-subj', '/CN=Test'],
    ]);
    SecurityContext.defaultContext.setTrustedCertificates(
      '${folder.path}/ca.pem',
    );
    return made;
  }

  Future<void> _openssl(List<String> arguments) async {
    final done = await Process.run(
      'openssl',
      arguments,
      workingDirectory: _folder.path,
    );
    if (done.exitCode != 0) throw StateError('${done.stderr}');
  }

  /// One for [name], from the authority unless it is [selfMade].
  Future<SecurityContext> of(String name, {bool selfMade = false}) async {
    final file = '${selfMade ? 'self-' : ''}$name';
    await _openssl([
      ...['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1'],
      ...['-keyout', '$file.key', '-out', '$file.pem', '-subj', '/CN=$name'],
      ...['-addext', 'subjectAltName=DNS:$name'],
      ...['-addext', 'basicConstraints=critical,CA:FALSE'],
      if (!selfMade) ...['-CA', 'ca.pem', '-CAkey', 'ca.key'],
    ]);
    return SecurityContext()
      ..useCertificateChain('${_folder.path}/$file.pem')
      ..usePrivateKey('${_folder.path}/$file.key');
  }

  Future<void> delete() => _folder.delete(recursive: true);
}

/// Stands at an address as a Null9 server, or in place of one.
class Machine {
  Machine._(this._server, this._context) : port = _server.port {
    _server.listen(_serve);
  }

  static Future<Machine> start(
    SecurityContext? context, {
    int port = 0,
  }) async => Machine._(
    await ServerSocket.bind(InternetAddress.loopbackIPv4, port),
    context,
  );

  final ServerSocket _server;

  /// Null speaks no TLS at all.
  final SecurityContext? _context;
  final _open = <Socket>[];

  final int port;

  /// How many connections came.
  int connections = 0;

  /// The requests that it could read, each as its path.
  final List<String> heard = [];

  Future<void> _serve(Socket plain) async {
    connections++;
    _open.add(plain);
    final context = _context;
    if (context == null) {
      plain
        ..write('HTTP/1.1 200 OK\r\n\r\n')
        ..listen((_) {}, onError: (_) {});
      return;
    }
    final Socket socket;
    try {
      socket = await SecureSocket.secureServer(plain, context);
    } on IOException {
      return;
    }
    _open.add(socket);
    // One connection is enough for a server of its own.
    final bridge = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final inner = HttpServer.listenOn(bridge);
    inner.listen(_answer);
    final to = await Socket.connect(bridge.address, bridge.port);
    _open.add(to);
    unawaited(socket.cast<List<int>>().pipe(to).then((_) {}, onError: (_) {}));
    unawaited(to.cast<List<int>>().pipe(socket).then((_) {}, onError: (_) {}));
  }

  Future<void> _answer(HttpRequest request) async {
    heard.add(request.uri.path);
    if (WebSocketTransformer.isUpgradeRequest(request)) {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add('{}');
      return;
    }
    request.response.headers.contentType = ContentType.json;
    request.response.write('[]');
    await request.response.close();
  }

  Future<void> stop() async {
    await _server.close();
    for (final socket in _open) {
      socket.destroy();
    }
  }
}
