// Only for the trial of issue 971. Not for the app as people get it.
import 'dart:async';
import 'dart:io';

/// Where a server stands in the home network. Only a hint where to ask: whoever answers
/// there must have the certificate of the server's own name.
class HomeNetwork {
  HomeNetwork._();

  /// By the name of the server. The port can be another one than outside.
  static final Map<String, ({InternetAddress address, int port})> known = {};

  /// How long the usual way is alone.
  static Duration headStart = const Duration(milliseconds: 300);

  /// Says what happened to each attempt.
  static void Function(Map<String, Object?> what)? onTry;

  /// For [HttpClient.connectionFactory].
  static Future<ConnectionTask<Socket>> connect(
    Uri url,
    String? proxyHost,
    int? proxyPort,
  ) async {
    // A "wss" address without a port comes here with 0.
    if (url.port == 0) url = url.replace(port: 443);
    final home = proxyHost == null && url.isScheme('https')
        ? known[url.host]
        : null;
    if (home == null) {
      return switch (proxyHost) {
        final proxy? => Socket.startConnect(proxy, proxyPort!),
        _ when url.isScheme('https') => SecureSocket.startConnect(
          url.host,
          url.port,
        ),
        _ => Socket.startConnect(url.host, url.port),
      };
    }
    final race = _Race(url, home.address, home.port);
    return ConnectionTask.fromSocket(race.winner.future, race.cancel);
  }
}

class _Race {
  _Race(this._url, this._address, this._port) {
    unawaited(_try('usual', _url.host, _url.port));
    _later = Timer(HomeNetwork.headStart, _home);
  }

  final Uri _url;
  final InternetAddress _address;
  final int _port;
  final winner = Completer<Socket>();
  final _since = Stopwatch()..start();
  late final Timer _later;
  final _open = <ConnectionTask<Socket>>{};
  var _isHomeTried = false;
  var _running = 0;
  Object? _first;

  void _home() {
    if (_isHomeTried || winner.isCompleted) return;
    _isHomeTried = true;
    unawaited(_try('home', _address, _port));
  }

  Future<void> _try(String way, Object host, int port) async {
    _running++;
    try {
      final attempt = await Socket.startConnect(host, port);
      if (winner.isCompleted) return attempt.cancel();
      _open.add(attempt);
      final plain = await attempt.socket;
      _open.remove(attempt);
      if (winner.isCompleted) return plain.destroy();
      // The name, never the address, is what the certificate must be for.
      final secure = await SecureSocket.secure(
        plain,
        host: _url.host,
      ).timeout(const Duration(seconds: 10), onTimeout: () {
        plain.destroy();
        throw const SocketException('Took too long');
      });
      _tell(way, 'connected');
      if (winner.isCompleted) return secure.destroy();
      winner.complete(secure);
      cancel();
    } on Object catch (error) {
      _tell(way, '$error'.split('\n').first);
      if (winner.isCompleted) return;
      // What is wrong with the certificate matters more than that nobody is there.
      if (_first is! TlsException) _first = error;
      _running--;
      if (!_isHomeTried) return _home();
      if (_running == 0) winner.completeError(_first!);
    }
  }

  void _tell(String way, String what) => HomeNetwork.onTry?.call({
    'way': way,
    'path': _url.path,
    'ms': _since.elapsedMilliseconds,
    'what': what,
  });

  void cancel() {
    _later.cancel();
    for (final one in _open) {
      one.cancel();
    }
    _open.clear();
  }
}
