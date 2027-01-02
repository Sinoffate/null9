import '../api/null9_api.dart';
import '../permissions/http_permission_api.dart' show Ask;
import 'game_news.dart';

/// The games whose news the server posts. Everything throws an [ApiException] if it does not
/// work out.
abstract interface class GameNewsApi {
  Future<NewsGames> list(String serverId);

  Future<NewsGame> add(
    String serverId, {
    required int appId,
    required String name,
    required String channelId,
    required bool onlyUpdates,
  });

  Future<NewsGame> change(
    String id, {
    required String name,
    required String channelId,
    required bool onlyUpdates,
  });

  Future<void> remove(String id);
}

class HttpGameNewsApi implements GameNewsApi {
  const HttpGameNewsApi(this._ask);

  final Ask _ask;

  @override
  Future<NewsGames> list(String serverId) => readAnswer(
    _ask('GET', '/servers/$serverId/game-news'),
    NewsGames.fromJson,
  );

  @override
  Future<NewsGame> add(
    String serverId, {
    required int appId,
    required String name,
    required String channelId,
    required bool onlyUpdates,
  }) => readAnswer(
    _ask(
      'POST',
      '/servers/$serverId/game-news',
      body: {
        'app_id': appId,
        'name': name,
        'channel_id': channelId,
        'only_updates': onlyUpdates,
      },
    ),
    NewsGame.fromJson,
  );

  @override
  Future<NewsGame> change(
    String id, {
    required String name,
    required String channelId,
    required bool onlyUpdates,
  }) => readAnswer(
    _ask(
      'PATCH',
      '/game-news/$id',
      body: {
        'name': name,
        'channel_id': channelId,
        'only_updates': onlyUpdates,
      },
    ),
    NewsGame.fromJson,
  );

  @override
  Future<void> remove(String id) => _ask('DELETE', '/game-news/$id');
}
