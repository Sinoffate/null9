import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'home_link.dart';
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
    HomeLink? link,
  }) : _link =
           link ?? (Platform.isAndroid ? const PhoneLink() : const HomeLink());

  final HomeLink _link;

  /// How long a connection to the name is alone.
  final Duration headStart;

  /// How long one attempt at home may take.
  final Duration patience;

  /// How often to look whether the name answers again.
  final Duration looksEvery;

  final Map<String, _Way> _open = {};
  final Map<String, DateTime> _certificateEnds = {};

  /// Those that still wait for an answer at the name, from before the way was open.
  final Set<_Race> _toNames = {};

  /// How many look for a server at home right now.
  int _looking = 0;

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
    if (_looking++ == 0 && !hasOpen) _link.hold();
    try {
      return await _look(url, place, onEnd);
    } finally {
      _looking--;
      _letGo();
    }
  }

  Future<HomeAnswer> _look(
    Uri url,
    HomePlace place,
    void Function(HomeEnd why)? onEnd,
  ) async {
    try {
      final socket = await _atHome(url, place);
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
    // Without internet the system can take half a minute to find out that a name leads nowhere.
    for (final race in [..._toNames]) {
      if (_keyOf(race._url) == key) race.goHome(place);
    }
    notifyListeners();
    return HomeAnswer.found;
  }

  void close(Uri url) => _close(url, HomeEnd.closed);

  void _close(Uri url, HomeEnd why, [HomePlace? only]) {
    final way = _open[_keyOf(url)];
    if (way == null || only != null && way.place != only) return;
    _open.remove(_keyOf(url));
    way.timer.cancel();
    _letGo();
    notifyListeners();
    way.onEnd?.call(why);
  }

  void _letGo() {
    if (_open.isEmpty && _looking == 0) _link.release();
  }

  Future<void> _tryName(Uri url) async {
    try {
      final socket = await _atName(url);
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
      final race = _Race.toName(this, url);
      _toNames.add(race);
      final winner = race.winner.future.whenComplete(
        () => _toNames.remove(race),
      );
      return ConnectionTask.fromSocket(winner, race.cancel);
    }
    final race = _Race(this, url, place);
    return ConnectionTask.fromSocket(race.winner.future, race.cancel);
  }

  Future<SecureSocket> _atName(Uri url) =>
      _secured(url, Socket.connect(url.host, _portOf(url), timeout: patience));

  Future<SecureSocket> _atHome(Uri url, HomePlace place) =>
      _secured(url, _link.connect(place, patience));

  /// Lets whoever [connecting] leads to prove to be the server of [url].
  Future<SecureSocket> _secured(Uri url, Future<Socket> connecting) async {
    final plain = await connecting;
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
    if (hasOpen) _link.release();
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

/// Connects to the name, and a moment later at home too if the way there is open. The first one
/// that proves to be the server wins.
class _Race {
  _Race(this._ways, this._url, HomePlace place) : _place = place {
    unawaited(_run(() => _ways._atName(_url)));
    _later = Timer(_ways.headStart, _startHome);
  }

  /// While the way at home is closed. The name has all the time that the system gives it.
  _Race.toName(this._ways, this._url) {
    final usual = SecureSocket.startConnect(_url.host, HomeWays._portOf(_url));
    _stop = () => usual.then((task) => task.cancel()).ignore();
    unawaited(_run(() async => (await usual).socket));
  }

  final HomeWays _ways;
  final Uri _url;
  HomePlace? _place;
  final winner = Completer<Socket>();
  Timer? _later;
  void Function()? _stop;
  var _isHomeStarted = false;
  var _running = 0;
  Object? _problem;

  /// The way at home opened meanwhile.
  void goHome(HomePlace place) {
    _place = place;
    _startHome();
  }

  void _startHome() {
    final place = _place;
    if (place == null || _isHomeStarted || winner.isCompleted) return;
    _isHomeStarted = true;
    _later?.cancel();
    unawaited(_run(() => _ways._atHome(_url, place), at: place));
  }

  /// Connects to the name, or [at] home.
  Future<void> _run(
    Future<SecureSocket> Function() connect, {
    HomePlace? at,
  }) async {
    _running++;
    try {
      final socket = await connect();
      _ways._keep(_url, socket);
      if (at == null) _ways._close(_url, HomeEnd.nameAnswers);
      if (winner.isCompleted) return socket.destroy();
      winner.complete(socket);
      if (at != null) _stop?.call();
    } on Object catch (error) {
      // What is wrong at home says more than that the name leads nowhere.
      if (_problem == null || at != null) _problem = error;
      if (at != null && error is TlsException) {
        // The device may be in another network by now.
        _ways._close(_url, HomeEnd.other, at);
      }
      _running--;
      if (at == null) _startHome();
      if (_running == 0 && !winner.isCompleted) {
        winner.completeError(_problem!);
      }
    }
  }

  void cancel() {
    _later?.cancel();
    _stop?.call();
    if (!winner.isCompleted) {
      winner.completeError(const SocketException('Connection was cancelled'));
    }
  }
}

/// Those of this app.
final homeWays = HomeWays();
