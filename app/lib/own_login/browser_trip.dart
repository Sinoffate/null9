import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../api/server_address.dart';
import 'models.dart';
import 'way_back.dart';

/// Opens an address in the system's own browser, and lets it come back. Tests have their own.
class LoginBrowser {
  const LoginBrowser({required this.open, required this.wait, this.raise});

  /// False if there is no browser.
  final Future<bool> Function(Uri address) open;
  final Future<Doorway> Function(ServerAddress server) wait;

  /// Brings the app to the front.
  final Future<void> Function()? raise;
}

enum TripProblem {
  /// The server gave an address that is not safe to open.
  badAddress,

  /// Nothing opened. The trip goes on, because the person can open the address themselves.
  noBrowser,

  /// The time in the browser is over.
  tooLate,
}

/// One way of a person through their browser, to the login service and back.
///
/// The server starts it and gets only the hash of a secret. The browser brings a ticket to this
/// device. So whoever sends someone else the address gets nothing: the ticket arrives where
/// nobody has the secret for it.
class BrowserTrip extends ChangeNotifier {
  BrowserTrip._(this._browser, this._doorway, this._secret, this.started) {
    _end = Timer(_longest, () => _stop(TripProblem.tooLate));
    unawaited(
      _doorway.ticket.then((ticket) async {
        if (_isOver) return;
        _isOver = true;
        _close();
        if (!_back.isCompleted) {
          _back.complete(FinishedLogin(started.attempt, _secret, ticket));
        }
        await _browser.raise?.call();
      }),
    );
  }

  /// As long as the server waits.
  static const _longest = Duration(minutes: 10);

  /// Asks the server to begin with [begin], and opens the browser. Throws a
  /// [TripException] if the address may not be opened.
  static Future<BrowserTrip> start({
    required LoginBrowser browser,
    required ServerAddress server,
    required LoginService service,
    required Future<StartedLogin> Function(String secretHash, WayBack back)
    begin,
  }) async {
    final doorway = await browser.wait(server);
    try {
      final secret = _random();
      final hash = _text(sha256.convert(ascii.encode(secret)).bytes);
      final started = await begin(hash, doorway.way);
      if (!service.leadsTo(started.address)) {
        throw const TripException(TripProblem.badAddress);
      }
      final trip = BrowserTrip._(browser, doorway, secret, started);
      await trip.open();
      return trip;
    } on Object {
      doorway.close();
      rethrow;
    }
  }

  static String _text(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static String _random() {
    final random = Random.secure();
    return _text([for (var i = 0; i < 32; i++) random.nextInt(256)]);
  }

  final LoginBrowser _browser;
  final Doorway _doorway;
  final String _secret;
  final StartedLogin started;
  final DateTime until = DateTime.now().add(_longest);
  late final Timer _end;
  final _back = Completer<FinishedLogin?>();
  bool _isOver = false;

  /// Whether no browser opened.
  bool get hasNoBrowser => _hasNoBrowser;
  bool _hasNoBrowser = false;

  /// Completes when the browser is back, with null if the person stopped it. Throws a
  /// [TripException] if it took too long.
  Future<FinishedLogin?> get back => _back.future;

  /// Opens the browser, also again.
  Future<void> open() async {
    var isOpen = false;
    try {
      isOpen = await _browser.open(started.address);
    } on Exception {
      // The person can copy the address then.
    }
    if (_isOver) return;
    _hasNoBrowser = !isOpen;
    notifyListeners();
  }

  void cancel() => _stop(null);

  void _stop(TripProblem? problem) {
    if (_isOver) return;
    _isOver = true;
    _close();
    if (problem == null) {
      _back.complete(null);
    } else {
      _back.completeError(TripException(problem));
    }
  }

  void _close() {
    _end.cancel();
    _doorway.close();
  }

  @override
  void dispose() {
    cancel();
    super.dispose();
  }
}

class TripException implements Exception {
  const TripException(this.problem);

  final TripProblem problem;

  @override
  String toString() => 'TripException(${problem.name})';
}
