import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../call/call_key_link.dart';
import '../random_id.dart';
import '../state/settings.dart';
import 'plex_api.dart';

/// The person's sign-in to Plex on this device.
///
/// They sign in on Plex's own page in their browser, so the password never comes here. What
/// comes back is a token that opens their whole Plex account. It stays in the system's key
/// store and goes to Plex, and to no Null9 server.
class PlexAccount extends ChangeNotifier {
  PlexAccount({
    required this._settings,
    required this._store,
    required this._openPage,
    PlexApi? api,
    this._pause = const Duration(seconds: 2),
  }) : _api = api ?? PlexApi();

  final Settings _settings;
  final SecretStore _store;
  final Future<bool> Function(Uri page) _openPage;
  final PlexApi _api;
  final Duration _pause;

  static const _clientKey = 'plex.client';

  /// Whose Null9 account this belongs to, or null while nobody is signed in to Null9.
  String? _owner;
  String? _token;
  Uri? _page;
  bool _isSigningIn = false;
  bool _isKept = true;

  /// Grows whenever what was started before no longer counts.
  int _turn = 0;

  bool get isSignedIn => _token != null;

  /// Whether the app waits for the person to sign in on Plex's page.
  bool get isSigningIn => _isSigningIn;

  /// Where the person can sign in, while the app waits for that. They may want to open it in
  /// another browser than the one that opened.
  Uri? get page => _page;

  /// Whether the sign-in is still there after the app was closed.
  bool get isKept => _isKept;

  /// Opens the whole Plex account. Only for Seerr, after the person agreed to what decision
  /// 0019 asks. Never for a Plex server, whose owner could take over the account with it: those
  /// get the token of their own that [servers] gives.
  String? get tokenForSeerr => _token;

  /// This device's own name at Plex. It stays the same, so that the person has one entry for
  /// it in their list of devices there.
  String get _clientId {
    final saved = _settings.choice<String>(_clientKey);
    if (saved != null) return saved;
    final made = randomId();
    _settings.setChoice(_clientKey, made);
    return made;
  }

  /// Someone signed in to Null9 as [owner]. A sign-in to Plex that another account left here
  /// stays out of their reach.
  Future<void> open(String owner) async {
    _forget();
    _owner = owner;
    final turn = _turn;
    if (!_store.wasSaved) return;
    try {
      final saved = await _store.load();
      if (turn != _turn || saved == null) return;
      if (jsonDecode(saved)
          case {'owner': final String of, 'token': final String token}
          when of == owner && PlexApi.isToken(token)) {
        _token = token;
        notifyListeners();
      }
    } on SecretStoreException {
      // They can sign in again.
    } on FormatException {
      // The same.
    }
  }

  /// Nobody is signed in to Null9 any more.
  void close() {
    _forget();
    _owner = null;
  }

  /// Completes once the person has signed in on Plex's page, or has stopped waiting.
  Future<void> signIn() async {
    final owner = _owner;
    if (owner == null) return;
    final turn = ++_turn;
    bool isOver() => turn != _turn;
    _isSigningIn = true;
    _page = null;
    notifyListeners();
    try {
      final id = _clientId;
      final pin = await _api.makePin(id);
      if (isOver()) return;
      final page = _page = PlexApi.signInPage(id, pin.code);
      notifyListeners();
      // If nothing opens, the address is still on the screen.
      unawaited(_openPage(page).catchError((_) => false));
      final waited = Stopwatch()..start();
      String? token;
      while (token == null) {
        if (waited.elapsed > pin.lasts) {
          throw const PlexException(
            'That took too long, and Plex gave up waiting. Try again.',
          );
        }
        await Future<void>.delayed(_pause);
        if (isOver()) return;
        try {
          token = await _api.tokenFor(pin, id);
        } on PlexUnreachable {
          // A phone can lose its connection while the browser is in front.
        }
        if (isOver()) return;
      }
      _token = token;
      _isKept = true;
      try {
        await _store.save(jsonEncode({'owner': owner, 'token': token}));
        // The person signed out while the key store was still at work.
        if (isOver() && _token != token) await _store.clear();
      } on SecretStoreException {
        if (!isOver()) _isKept = false;
      }
    } finally {
      if (!isOver()) {
        _isSigningIn = false;
        _page = null;
        notifyListeners();
      }
    }
  }

  /// Stops waiting for the person to sign in on Plex's page.
  void cancel() {
    if (!_isSigningIn) return;
    _turn++;
    _isSigningIn = false;
    _page = null;
    notifyListeners();
  }

  /// Takes the sign-in off this device. Answers whether nothing is left in the key store. Plex
  /// still lists the device, because ending that would also cut off a Seerr that uses the same
  /// token.
  Future<bool> signOut() async {
    _forget();
    if (!_store.wasSaved) return true;
    try {
      await _store.clear();
      return true;
    } on SecretStoreException {
      return false;
    }
  }

  /// The Plex servers that the person can use, each with a token of its own.
  Future<List<PlexServer>> servers() async {
    final (token, turn) = (_token, _turn);
    if (token == null) throw const PlexSignedOut();
    try {
      return await _api.servers(_clientId, token);
    } on PlexSignedOut {
      if (turn == _turn) await signOut();
      rethrow;
    }
  }

  void _forget() {
    _turn++;
    final hadAny = _token != null || _isSigningIn;
    _token = null;
    _isSigningIn = false;
    _page = null;
    _isKept = true;
    if (hadAny) notifyListeners();
  }
}
