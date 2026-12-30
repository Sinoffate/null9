import 'dart:convert';

import '../call/call_key_link.dart';
import '../state/settings.dart';
import 'models.dart';
import 'steam.dart';

/// Steam wants its key again, because this device could not keep it.
class SteamKeyNeeded implements Exception {
  const SteamKeyNeeded();
}

/// Someone's own connection to Steam on this device. Null9's servers learn nothing of it but
/// the games that the person shares.
class SteamLink {
  SteamLink({
    required this._api,
    required this._settings,
    required this._keys,
    required this._server,
    required this._accountId,
    this._clock = DateTime.now,
  });

  final SteamApi _api;
  final Settings _settings;

  /// Null where nothing can be kept safely.
  final SecretStore? _keys;
  final String _server;
  final String _accountId;
  final DateTime Function() _clock;

  static String _listOf(String accountId) => 'my_games.steam.$accountId';
  String get _list => _listOf(_accountId);
  String get _daily => 'my_games.steam_daily.$_accountId';

  /// Forgets what the settings hold about the Steam of an account. The key is elsewhere.
  static void forget(Settings settings, String accountId) {
    for (final name in [
      _listOf(accountId),
      'my_games.steam_daily.$accountId',
    ]) {
      settings.setChoice(name, null);
    }
  }

  /// What Steam said last. Null while it is not connected.
  ({String steamId, DateTime at, List<SharedGame> games})? get last {
    try {
      if (jsonDecode(_settings.choice<String>(_list) ?? 'null') case {
        'id': final String id,
        'at': final int at,
        'games': final List<Object?> games,
      }) {
        return (
          steamId: id,
          at: DateTime.fromMillisecondsSinceEpoch(at),
          games: [
            for (final game in games)
              if (game case [final int number, final String name])
                SharedGame(name, steamApp: number),
          ],
        );
      }
    } on FormatException {
      // It looks as if it was never connected.
    }
    return null;
  }

  /// Whether to ask Steam again when the person opens their games, once a day. Off at first.
  bool get isDaily => _settings.choice<bool>(_daily) ?? false;
  set isDaily(bool isDaily) =>
      _settings.setChoice(_daily, isDaily ? true : null);

  bool get isDue => switch (last) {
    final last? when isDaily =>
      _clock().difference(last.at) >= const Duration(days: 1),
    _ => false,
  };

  /// Reads the games of the profile at the address [profile] with [key]. Answers whether this
  /// device kept the key. Throws a [SteamException], and then keeps nothing.
  Future<bool> connect({required String key, required String profile}) async {
    final read = readSteamKey(key);
    final (:id, :name) = readSteamProfile(profile);
    final steamId = id ?? await _api.idOf(name!, key: read);
    final games = await _api.gamesOf(steamId, key: read);
    _save(steamId, games);
    return _keep(read);
  }

  /// Reads the games again. [key] is only for a device that did not keep it. Throws a
  /// [SteamKeyNeeded] without one, or a [SteamException].
  Future<void> sync({String? key}) async {
    final steamId = last!.steamId;
    final typed = key == null ? null : readSteamKey(key);
    final used = typed ?? await _kept() ?? (throw const SteamKeyNeeded());
    final games = await _api.gamesOf(steamId, key: used);
    // The person may have disconnected meanwhile.
    if (last?.steamId != steamId) return;
    _save(steamId, games);
    if (typed != null) await _keep(typed);
  }

  /// Forgets the key and the games. Answers whether nothing is left of the key.
  Future<bool> disconnect() async {
    forget(_settings, _accountId);
    try {
      await _keys?.clear();
      return true;
    } on SecretStoreException {
      return false;
    }
  }

  void _save(String steamId, List<SharedGame> games) => _settings.setChoice(
    _list,
    jsonEncode({
      'id': steamId,
      'at': _clock().millisecondsSinceEpoch,
      'games': [
        for (final game in games) [game.steamApp, game.name],
      ],
    }),
  );

  /// The key says whose it is, because someone else could sign in on this device.
  Future<bool> _keep(String key) async {
    final keys = _keys;
    if (keys == null) return false;
    try {
      await keys.save(
        jsonEncode({'server': _server, 'account': _accountId, 'key': key}),
      );
      return true;
    } on SecretStoreException {
      return false;
    }
  }

  Future<String?> _kept() async {
    try {
      final saved = await _keys?.load();
      if (saved == null) return null;
      if (jsonDecode(saved)
          case {
            'server': final String server,
            'account': final String account,
            'key': final String key,
          }
          when server == _server && account == _accountId) {
        return key;
      }
    } on SecretStoreException {
      // The person can type it again.
    } on FormatException {
      // It is damaged, which is the same.
    }
    return null;
  }
}
