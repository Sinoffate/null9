import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'home_place.dart';

/// What looking for a server in this network found.
enum HomeAnswer {
  found,
  nobody,

  /// Something answered that can't prove to be the server.
  other,
}

/// Why the app no longer goes to a server over the home network.
enum HomeEnd { nameAnswers, other, closed }

/// The ways to servers in the home network that are open now. Every connection of the app to a
/// server goes through [connect].
///
/// A way opens only when the person asks for it, and closes as soon as the server answers at its
/// name again. The system checks the certificate, always for the name of the server and never
/// for the address, and there is no way around that check.
class HomeWays extends ChangeNotifier {
  HomeWays({
    this.headStart = const Duration(milliseconds: 300),
    this.patience = const Duration(seconds: 5),
    this.looksEvery = const Duration(seconds: 20),
  });

  /// How long a connection to the name is alone.
  final Duration headStart;

  /// How long one attempt at home may take.
  final Duration patience;

  /// How often to look whether the name answers again.
  final Duration looksEvery;

  final Map<String, _Way> _open = {};
  final Map<String, DateTime> _certificateEnds = {};

  bool get hasOpen => _open.isNotEmpty;

  /// Where to find the server of [url] in this network. Null while the way there is closed.
  HomePlace? placeOf(Uri url) => _open[_keyOf(url)]?.place;

  /// When the certificate ends that the server showed last, if this app has seen it.
  DateTime? certificateEndsOf(Uri url) => _certificateEnds[_keyOf(url)];

  /// Asks at [place] for the server of [url], and opens the way there if that is it. Nothing but
  /// the name of the server goes there before its certificate was checked.
  Future<HomeAnswer> look(
    Uri url,
    HomePlace place, {
    void Function(HomeEnd why)? onEnd,
  }) async {
    try {
      final socket = await _secured(url, place.address, place.port);
      _keep(url, socket);
      socket.destroy();
    } on TlsException {
      return HomeAnswer.other;
    } on IOException {
      return HomeAnswer.nobody;
    } on TimeoutException {
      return HomeAnswer.nobody;
    }
    final key = _keyOf(url);
    _open[key]?.timer.cancel();
    _open[key] = _Way(
      place,
      onEnd,
      Timer.periodic(looksEvery, (_) => unawaited(_tryName(url))),
    );
    notifyListeners();
    return HomeAnswer.found;
  }

  void close(Uri url) => _close(url, HomeEnd.closed);

  void _close(Uri url, HomeEnd why, [HomePlace? only]) {
    final way = _open[_keyOf(url)];
    if (way == null || only != null && way.place != only) return;
    _open.remove(_keyOf(url));
    way.timer.cancel();
    notifyListeners();
    way.onEnd?.call(why);
  }

  Future<void> _tryName(Uri url) async {
    try {
      final socket = await _secured(url, url.host, _portOf(url));
      _keep(url, socket);
      socket.destroy();
      _close(url, HomeEnd.nameAnswers);
    } on IOException {
      // Not yet.
    } on TimeoutException {
      // Not yet.
    }
  }

  /// For [HttpClient.connectionFactory].
  Future<ConnectionTask<Socket>> connect(
    Uri url,
    String? proxyHost,
    int? proxyPort,
  ) async {
    if (proxyHost != null) return Socket.startConnect(proxyHost, proxyPort!);
    if (!url.isScheme('https') && !url.isScheme('wss')) {
      return Socket.startConnect(url.host, url.port);
    }
    final place = placeOf(url);
    if (place == null) {
      final usual = await SecureSocket.startConnect(url.host, _portOf(url));
      return ConnectionTask.fromSocket(
        usual.socket.then((socket) {
          _keep(url, socket);
          return socket;
        }),
        usual.cancel,
      );
    }
    final race = _Race(this, url, place);
    return ConnectionTask.fromSocket(race.winner.future, race.cancel);
  }

  /// A connection to [host] that proved to lead to the server of [url].
  Future<SecureSocket> _secured(Uri url, Object host, int port) async {
    final plain = await Socket.connect(host, port, timeout: patience);
    // Not the address, but the name is what the certificate must be for.
    final handshake = SecureSocket.secure(plain, host: url.host);
    try {
      return await handshake.timeout(patience);
    } on TimeoutException {
      plain.destroy();
      handshake.then((late) => late.destroy()).ignore();
      rethrow;
    }
  }

  void _keep(Uri url, SecureSocket socket) {
    final ends = socket.peerCertificate?.endValidity;
    if (ends == null || _certificateEnds[_keyOf(url)] == ends) return;
    _certificateEnds[_keyOf(url)] = ends;
    notifyListeners();
  }

  // The port of a "wss" address is 0 if it has none.
  static int _portOf(Uri url) => url.port == 0 ? 443 : url.port;
  static String _keyOf(Uri url) => '${url.host.toLowerCase()}:${_portOf(url)}';

  @override
  void dispose() {
    for (final way in _open.values) {
      way.timer.cancel();
    }
    _open.clear();
    super.dispose();
  }
}

class _Way {
  _Way(this.place, this.onEnd, this.timer);

  final HomePlace place;
  final void Function(HomeEnd why)? onEnd;
  final Timer timer;
}

/// Connects to the name, and a moment later at home too. The first one that proves to be the
/// server wins.
class _Race {
  _Race(this._ways, this._url, this._place) {
    unawaited(_run(isHome: false));
    _later = Timer(_ways.headStart, _startHome);
  }

  final HomeWays _ways;
  final Uri _url;
  final HomePlace _place;
  final winner = Completer<Socket>();
  late final Timer _later;
  var _isHomeStarted = false;
  var _running = 0;
  Object? _problem;

  void _startHome() {
    if (_isHomeStarted || winner.isCompleted) return;
    _isHomeStarted = true;
    _later.cancel();
    unawaited(_run(isHome: true));
  }

  Future<void> _run({required bool isHome}) async {
    _running++;
    try {
      final socket = isHome
          ? await _ways._secured(_url, _place.address, _place.port)
          : await _ways._secured(_url, _url.host, HomeWays._portOf(_url));
      _ways._keep(_url, socket);
      if (!isHome) _ways._close(_url, HomeEnd.nameAnswers);
      if (winner.isCompleted) return socket.destroy();
      winner.complete(socket);
    } on Exception catch (error) {
      // What is wrong at home says more than that the name leads nowhere.
      if (_problem == null || isHome) _problem = error;
      if (isHome && error is TlsException) {
        // The device may be in another network by now.
        _ways._close(_url, HomeEnd.other, _place);
      }
      _running--;
      if (!isHome) _startHome();
      if (_running == 0 && !winner.isCompleted) {
        winner.completeError(_problem!);
      }
    }
  }

  void cancel() {
    _later.cancel();
    if (!winner.isCompleted) {
      winner.completeError(const SocketException('Connection was cancelled'));
    }
  }
}

/// Those of this app.
final homeWays = HomeWays();
