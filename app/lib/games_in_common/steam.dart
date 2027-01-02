import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../activity/game_activity.dart' show tidyLine;
import '../api/models.dart';
import 'models.dart';

/// Where Steam gives out keys, and cancels them.
final steamKeyPage = Uri.https('steamcommunity.com', '/dev/apikey');

/// What went wrong with Steam, for the person. It never holds the key or an address.
class SteamException implements Exception {
  const SteamException(this.message);

  static const offline = SteamException(
    'Steam did not answer. Check your connection, and try again later.',
  );
  static const wrongKey = SteamException(
    'Steam did not accept that key. Copy it again from its page.',
  );
  static const busy = SteamException(
    'Steam has had too many requests with this key. Try again tomorrow.',
  );
  static const unknownProfile = SteamException(
    'Steam knows no profile at that address.',
  );
  static const notAProfile = SteamException(
    'That is no address of a Steam profile. It starts with '
    'steamcommunity.com/id/ or steamcommunity.com/profiles/.',
  );
  static const hidden = SteamException(
    'Steam gave no games. If you have some, open your profile on Steam, then '
    '"Edit Profile" and "Privacy Settings", and make "Game details" public. You '
    'can set it back afterwards.',
  );

  final String message;

  @override
  String toString() => message;
}

/// The only questions that this app asks Steam.
abstract interface class SteamApi {
  /// Every game on the account with the number [steamId].
  Future<List<SharedGame>> gamesOf(String steamId, {required String key});

  /// The number of the account that calls its profile [name].
  Future<String> idOf(String name, {required String key});

  /// Which of these [games] are for several people, at most [mostAtOnce] of them. It needs no key.
  Future<Set<int>> forSeveral(List<int> games);

  static const mostAtOnce = 100;
}

/// Asks at the one address that Steam documents, and nowhere else. Only the question of
/// [forSeveral] is not in Steam's documents, so it may stop working.
class HttpSteam implements SteamApi {
  HttpSteam({Uri? address, this.timeout = const Duration(seconds: 30)})
    : _address = address ?? Uri.https('api.steampowered.com');

  final Uri _address;
  final Duration timeout;

  /// Several times more than the longest list of games.
  static const _largestAnswer = 8 * 1024 * 1024;

  @override
  Future<List<SharedGame>> gamesOf(
    String steamId, {
    required String key,
  }) async {
    final answer = await _ask('/IPlayerService/GetOwnedGames/v1/', key, {
      'steamid': steamId,
      'include_appinfo': 'true',
      'include_played_free_games': 'true',
      'format': 'json',
    });
    final games = answer['games'];
    if (games is! List) throw SteamException.hidden;
    return [
      for (final game in games)
        if (game case {'appid': final int number, 'name': final String name})
          if (tidyLine(name) case final name?)
            SharedGame(name, steamApp: number),
    ];
  }

  @override
  Future<String> idOf(String name, {required String key}) async {
    final answer = await _ask('/ISteamUser/ResolveVanityURL/v1/', key, {
      'vanityurl': name,
      'format': 'json',
    });
    return switch (answer['steamid']) {
      final String id when _steamId.hasMatch(id) => id,
      _ => throw SteamException.unknownProfile,
    };
  }

  /// What Steam's store calls the ways to play with others: multi-player, co-op, a shared
  /// screen, a local network, and so on.
  static const _withOthers = {1, 9, 20, 24, 27, 36, 37, 38, 39, 47, 48, 49};

  @override
  Future<Set<int>> forSeveral(List<int> games) async {
    final answer = await _ask('/IStoreBrowseService/GetItems/v1/', null, {
      'input_json': jsonEncode({
        'ids': [
          for (final game in games) {'appid': game},
        ],
        // It does not answer without one. What we read is the same everywhere.
        'context': {'country_code': 'US'},
      }),
    });
    final items = answer['store_items'];
    if (items is! List) throw SteamException.offline;
    return {
      for (final item in items)
        if (item
            case {
              'appid': final int game,
              'categories': {
                'supported_player_categoryids': final List<Object?> ways,
              },
            }
            when games.contains(game) && ways.any(_withOthers.contains))
          game,
    };
  }

  /// The key goes into a header, because addresses end up in errors and logs.
  Future<Json> _ask(String path, String? key, Map<String, String> query) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      return await () async {
        final request = await client.getUrl(
          _address.replace(path: path, queryParameters: query),
        );
        // It could lead the key elsewhere.
        request.followRedirects = false;
        if (key != null) request.headers.set('x-webapi-key', key);
        final response = await request.close();
        switch (response.statusCode) {
          case 200:
            break;
          case 401 || 403:
            throw SteamException.wrongKey;
          case 429:
            throw SteamException.busy;
          default:
            throw SteamException.offline;
        }
        final bytes = BytesBuilder(copy: false);
        await for (final part in response) {
          bytes.add(part);
          if (bytes.length > _largestAnswer) throw SteamException.offline;
        }
        return switch (jsonDecode(utf8.decode(bytes.takeBytes()))) {
          {'response': final Json response} => response,
          _ => throw SteamException.offline,
        };
      }().timeout(timeout);
    } on SteamException {
      rethrow;
    } on Exception {
      // What it says could name the request, so nobody gets to see it.
      throw SteamException.offline;
    } finally {
      client.close(force: true);
    }
  }
}

final _key = RegExp(r'^[0-9A-Fa-f]{32}$');
final _steamId = RegExp(r'^\d{17}$');
final _name = RegExp(r'^[A-Za-z0-9_-]{2,32}$');

/// The key that the person pasted, without what came along. Throws a [SteamException] if it
/// can't be one.
String readSteamKey(String text) {
  final key = text.trim();
  if (!_key.hasMatch(key)) {
    throw const SteamException(
      'That is no key from Steam. A key has 32 letters and numbers.',
    );
  }
  return key;
}

/// The number or the name of a profile, from its address. Throws a [SteamException] if it is
/// something else.
({String? id, String? name}) readSteamProfile(String text) {
  final trimmed = text.trim();
  if (_steamId.hasMatch(trimmed)) return (id: trimmed, name: null);
  final address = Uri.tryParse(
    trimmed.contains('://') ? trimmed : 'https://$trimmed',
  );
  // No profile has signs that need a percent sign, and a wrong one could not be read.
  if (address != null &&
      !address.path.contains('%') &&
      (address.host == 'steamcommunity.com' ||
          address.host == 'www.steamcommunity.com')) {
    switch (address.pathSegments) {
      case ['profiles', final id, ...] when _steamId.hasMatch(id):
        return (id: id, name: null);
      case ['id', final name, ...] when _name.hasMatch(name):
        return (id: null, name: name);
    }
  }
  throw SteamException.notAProfile;
}
