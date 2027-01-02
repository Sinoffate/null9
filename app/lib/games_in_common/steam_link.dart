import 'dart:convert';

import '../call/call_key_link.dart';
import '../state/settings.dart';
import 'models.dart';
import 'steam.dart';

/// Steam wants its key again, because this device could not keep it.
class SteamKeyNeeded implements Exception {
  const SteamKeyNeeded();
}

/// The person changed their mind, or signed out, while Steam was asked.
class SteamCancelled implements Exception {
  const SteamCancelled();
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
  String get _tried => 'my_games.steam_tried.$_accountId';
  String get _several => 'my_games.steam_several.$_accountId';
  String get _daily => 'my_games.steam_daily.$_accountId';

  /// Changes whenever what is under way no longer counts.
  int _turn = 0;

  /// Nothing that Steam still answers is kept, and neither is the key that went with it.
  void cancel() => _turn++;

  void _check(int turn) {
    if (turn != _turn) throw const SteamCancelled();
  }

  /// Forgets what the settings hold about the Steam of an account. The key is elsewhere.
  static void forget(Settings settings, String accountId) {
    for (final name in [
      _listOf(accountId),
      'my_games.steam_daily.$accountId',
      'my_games.steam_tried.$accountId',
      'my_games.steam_several.$accountId',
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
      _isLongAgo(last.at.millisecondsSinceEpoch) &&
          _isLongAgo(_settings.choice<int>(_tried) ?? 0),
    _ => false,
  };

  bool _isLongAgo(int time) =>
      _clock().millisecondsSinceEpoch - time >=
      const Duration(days: 1).inMilliseconds;

  /// Reads the games of the profile at the address [profile] with [key]. Answers whether this
  /// device kept the key. Throws a [SteamException] or [SteamCancelled], and then keeps nothing.
  Future<bool> connect({required String key, required String profile}) async {
    final read = readSteamKey(key);
    final (:id, :name) = readSteamProfile(profile);
    final turn = _turn;
    final steamId = id ?? await _api.idOf(name!, key: read);
    _check(turn);
    final games = await _api.gamesOf(steamId, key: read);
    _check(turn);
    final isKept = await _keep(read, turn);
    _save(steamId, games);
    return isKept;
  }

  /// Reads the games again. [key] is only for a device that did not keep it. Throws a
  /// [SteamKeyNeeded] without one, a [SteamException] or a [SteamCancelled].
  Future<void> sync({String? key}) async {
    final turn = _turn;
    final steamId = last!.steamId;
    final typed = key == null ? null : readSteamKey(key);
    final used = typed ?? await _kept() ?? (throw const SteamKeyNeeded());
    _check(turn);
    final List<SharedGame> games;
    try {
      games = await _api.gamesOf(steamId, key: used);
    } on SteamException {
      _check(turn);
      // So that it does not try again at once by itself.
      _settings.setChoice(_tried, _clock().millisecondsSinceEpoch);
      rethrow;
    }
    _check(turn);
    if (typed != null) await _keep(typed, turn);
    _save(steamId, games);
  }

  /// What Steam's store said about games for several people. Empty once it is a month old, because
  /// games change.
  ({int at, Set<int> asked, Set<int> several}) get _signs {
    final now = _clock().millisecondsSinceEpoch;
    try {
      if (jsonDecode(_settings.choice<String>(_several) ?? 'null')
          case {
            'at': final int at,
            'asked': final List<Object?> asked,
            'several': final List<Object?> several,
          }
          when now - at < const Duration(days: 30).inMilliseconds) {
        return (
          at: at,
          asked: {...asked.whereType<int>()},
          several: {...several.whereType<int>()},
        );
      }
    } on FormatException {
      // It asks again.
    }
    return (at: now, asked: {}, several: {});
  }

  /// The folded names of this person's games on Steam that are for several people, as far as
  /// this device knows.
  Set<String> get forSeveral {
    final several = _signs.several;
    if (several.isEmpty) return const {};
    return {
      for (final game in last?.games ?? const <SharedGame>[])
        if (several.contains(game.steamApp)) game.folded,
    };
  }

  Future<void>? _finding;

  /// Asks Steam's store about the person's games that it was not asked about yet. It asks about all
  /// of them and not only those in common, which would tell Steam what a group looks at. Without an answer,
  /// the games only have no sign.
  Future<void> findSeveral() =>
      _finding ??= _findSeveral().whenComplete(() => _finding = null);

  Future<void> _findSeveral() async {
    final from = last;
    if (from == null) return;
    var signs = _signs;
    final left = {
      for (final game in from.games)
        if (!signs.asked.contains(game.steamApp)) game.steamApp!,
    }.toList();
    for (var at = 0; at < left.length; at += SteamApi.mostAtOnce) {
      final part = left.skip(at).take(SteamApi.mostAtOnce).toList();
      final Set<int> several;
      try {
        several = await _api.forSeveral(part);
      } on SteamException {
        return;
      }
      // The person may have disconnected or signed out meanwhile.
      if (last?.steamId != from.steamId) return;
      signs = (
        at: signs.at,
        asked: {...signs.asked, ...part},
        several: {...signs.several, ...several},
      );
      _settings.setChoice(
        _several,
        jsonEncode({
          'at': signs.at,
          'asked': [...signs.asked],
          'several': [...signs.several],
        }),
      );
    }
  }

  /// Forgets the key and the games. Answers whether nothing is left of the key.
  Future<bool> disconnect() async {
    cancel();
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
  Future<bool> _keep(String key, int turn) async {
    final keys = _keys;
    if (keys == null) return false;
    try {
      await keys.save(
        jsonEncode({'server': _server, 'account': _accountId, 'key': key}),
      );
    } on SecretStoreException {
      _check(turn);
      return false;
    }
    if (turn != _turn) {
      // Whoever cancelled may have cleared the key store before this was in it.
      try {
        if (await _kept() == key) await keys.clear();
      } on SecretStoreException {
        // Nothing more can be done here.
      }
      throw const SteamCancelled();
    }
    return true;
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
