import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../api/one_origin.dart';
import '../call/call_key_link.dart';
import '../plex/plex_account.dart';
import '../plex/plex_api.dart';
import 'seerr_address.dart';
import 'seerr_api.dart';

/// The person has to sign in to Plex first.
class SeerrNeedsPlex extends SeerrProblem {
  const SeerrNeedsPlex() : super('Sign in to Plex first.');
}

class _Link {
  _Link(this.address, this.api);

  /// The one address that the person agreed to.
  final String address;
  final SeerrApi api;
  SeerrUser? user;
  Future<SeerrUser>? signingIn;
}

/// The person's sign-ins to the Seerr of each Null9 server, on this device.
///
/// This is the only code that sends a Plex token anywhere but to Plex. It does that only after
/// the person agreed to the exact address, as decision 0019 says, and never through a Null9
/// server.
class SeerrAccounts extends ChangeNotifier {
  SeerrAccounts({
    required this._plex,
    required this._store,
    SeerrApi Function(String address)? makeApi,
  }) : _makeApi =
           makeApi ?? ((address) => SeerrApi(OneOrigin(Uri.parse(address))));

  final PlexAccount _plex;
  final SecretStore _store;
  final SeerrApi Function(String address) _makeApi;

  String? _owner;

  /// By Null9 server.
  final Map<String, _Link> _links = {};

  /// The newest address of each server that the app has heard of.
  final Map<String, String?> _seen = {};
  late Future<void> _saving = Future.value();
  bool _isKept = true;

  /// Grows whenever another person may be here.
  int _turn = 0;

  /// Whether the answers and sessions are still there after the app was closed.
  bool get isKept => _isKept;

  /// Someone signed in to Null9 as [owner].
  Future<void> open(String owner) async {
    _forget();
    _owner = owner;
    final turn = _turn;
    if (!_store.wasSaved) return;
    try {
      await _saving;
      final saved = await _store.load();
      if (turn != _turn || saved == null) return;
      if (jsonDecode(saved)
          case {
            'owner': final String of,
            'servers': final Map<String, Object?> servers,
          }
          when of == owner) {
        for (final MapEntry(key: serverId, :value) in servers.entries) {
          if (value case {'address': final String said}) {
            final address = seerrAddressIn(said);
            if (address == null || _links.containsKey(serverId)) continue;
            final api = _makeApi(address);
            if (value['session'] case final String session) {
              api.session = session;
            }
            _links[serverId] = _Link(address, api);
          }
        }
        for (final MapEntry(:key, :value) in {..._seen}.entries) {
          see(key, value);
        }
        notifyListeners();
      }
    } on SecretStoreException {
      // They can agree and sign in again.
    } on FormatException {
      // The same.
    }
  }

  /// Nobody is signed in to Null9 any more.
  void close() {
    _forget();
    _owner = null;
  }

  /// A Null9 server says that its Seerr is at [address], or that it has none. Any other
  /// address than the one the person agreed to ends that, also if it changes back later.
  void see(String serverId, String? address) {
    _seen[serverId] = address;
    final link = _links[serverId];
    if (link == null || link.address == address) return;
    _drop(serverId);
    unawaited(_save());
    notifyListeners();
  }

  /// Whether the person agreed to send their Plex token to exactly this address, for this
  /// Null9 server.
  bool hasAgreed(String serverId, String address) =>
      _links[serverId]?.address == address;

  /// The person read what is at stake at [address], and said yes.
  Future<void> agree(String serverId, String address) async {
    if (_owner == null || seerrAddressIn(address) == null) return;
    if (hasAgreed(serverId, address)) return;
    _drop(serverId);
    _links[serverId] = _Link(address, _makeApi(address));
    notifyListeners();
    await _save();
  }

  /// The person signed in to Plex with perhaps another account, so what Seerr gave the one
  /// before no longer counts.
  void startOver(String serverId) => _links[serverId]
    ?..user = null
    ..api.session = null;

  /// Does [work] at the Seerr of a Null9 server, and signs in there first where that is
  /// needed.
  Future<T> use<T>(
    String serverId,
    String address,
    Future<T> Function(SeerrApi api, SeerrUser user) work,
  ) async {
    final link = _links[serverId];
    if (link == null || link.address != address) {
      throw StateError('The person did not agree to this address');
    }
    final user = await _userOf(serverId, link);
    try {
      return await work(link.api, user);
    } on SeerrSignedOut {
      link.user = null;
      link.api.session = null;
      return work(link.api, await _userOf(serverId, link));
    }
  }

  Future<SeerrUser> _userOf(String serverId, _Link link) async {
    if (link.user case final user?) return user;
    final running = link.signingIn ??= _signIn(serverId, link);
    try {
      return link.user = await running;
    } finally {
      if (link.signingIn == running) link.signingIn = null;
    }
  }

  Future<SeerrUser> _signIn(String serverId, _Link link) async {
    final api = link.api;
    if (api.session != null) {
      try {
        return await api.me();
      } on SeerrSignedOut {
        api.session = null;
      }
    }
    if (_links[serverId] != link) throw const SeerrSignedOut();
    if (!_plex.isSignedIn) throw const SeerrNeedsPlex();
    await api.check();
    // Much can have happened since. The token goes out only if all of it still holds.
    final token = _plex.tokenForSeerr;
    if (token == null) throw const SeerrNeedsPlex();
    if (_links[serverId] != link) throw const SeerrSignedOut();
    final SeerrUser user;
    try {
      user = await api.signIn(token);
    } on SeerrRefusedToken {
      await _askPlex();
      rethrow;
    }
    // They may have signed out meanwhile, and then nothing may stay.
    if (_links[serverId] != link) {
      unawaited(_end(api));
      throw const SeerrSignedOut();
    }
    await _save();
    return user;
  }

  /// Seerr does not say why it refused a token. If Plex refuses it too, the person has to
  /// sign in there again.
  Future<void> _askPlex() async {
    try {
      await _plex.servers();
    } on PlexSignedOut {
      throw const SeerrNeedsPlex();
    } on PlexException {
      // Then that is not the reason, as far as anyone can tell.
    }
  }

  /// Ends the session at the Seerr of one server, and forgets that the person agreed to it.
  Future<void> leave(String serverId) async {
    final api = _links[serverId]?.api;
    if (api == null) return;
    _links.remove(serverId);
    notifyListeners();
    unawaited(_end(api));
    await _save();
  }

  /// Ends every session and takes all of this off the device. Answers whether nothing is left
  /// in the key store.
  Future<bool> signOut() async {
    final apis = [for (final link in _links.values) link.api];
    _links.clear();
    _forget();
    for (final api in apis) {
      unawaited(_end(api));
    }
    await _saving;
    if (!_store.wasSaved) return true;
    try {
      await _store.clear();
      return true;
    } on SecretStoreException {
      return false;
    }
  }

  static Future<void> _end(SeerrApi api) async {
    try {
      if (api.session != null) await api.signOut();
    } on SeerrProblem {
      // The session is gone from here, and ends by itself after 30 days.
    } finally {
      api.close();
    }
  }

  void _drop(String serverId) => _links.remove(serverId)?.api.close();

  void _forget() {
    _turn++;
    final hadAny = _links.isNotEmpty;
    [..._links.keys].forEach(_drop);
    _seen.clear();
    _isKept = true;
    if (hadAny) notifyListeners();
  }

  /// One after another, so that the newest stays.
  Future<void> _save() {
    final turn = _turn;
    return _saving = _saving.then((_) async {
      if (turn != _turn) return;
      try {
        if (_links.isEmpty) {
          if (_store.wasSaved) await _store.clear();
        } else {
          await _store.save(
            jsonEncode({
              'owner': _owner,
              'servers': {
                for (final MapEntry(:key, value: link) in _links.entries)
                  key: {'address': link.address, 'session': ?link.api.session},
              },
            }),
          );
        }
        if (turn == _turn) _isKept = true;
      } on SecretStoreException {
        if (turn == _turn) _isKept = false;
      }
    });
  }
}
