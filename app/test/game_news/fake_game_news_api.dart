import 'package:null9/api/null9_api.dart';
import 'package:null9/game_news/game_news.dart';
import 'package:null9/game_news/game_news_api.dart';

import '../fake_null9_api.dart';

class FakeGameNewsApi implements GameNewsApi {
  FakeGameNewsApi(this._api);

  final FakeNull9Api _api;
  bool isOn = true;
  List<NewsGame> games = [];

  /// Thrown by every change while it is set.
  ApiException? refusal;
  int _count = 0;

  @override
  Future<NewsGames> list(String serverId) async {
    _api.check('game news $serverId');
    return NewsGames(isOn: isOn, games: [...games]);
  }

  void _checkChange(String what) {
    _api.check(what);
    if (refusal case final refusal?) throw refusal;
  }

  @override
  Future<NewsGame> add(
    String serverId, {
    required int appId,
    required String name,
    required String channelId,
    required bool onlyUpdates,
  }) async {
    _checkChange('add $appId $name to $channelId, only updates: $onlyUpdates');
    final game = NewsGame(
      id: 'new${++_count}',
      appId: appId,
      name: name,
      channelId: channelId,
      onlyUpdates: onlyUpdates,
    );
    games = [...games, game];
    return game;
  }

  @override
  Future<NewsGame> change(
    String id, {
    required String name,
    required String channelId,
    required bool onlyUpdates,
  }) async {
    _checkChange('change $id $name in $channelId, only updates: $onlyUpdates');
    final old = games.firstWhere((game) => game.id == id);
    final changed = NewsGame(
      id: id,
      appId: old.appId,
      name: name,
      channelId: channelId,
      onlyUpdates: onlyUpdates,
      works: old.works,
    );
    games = [for (final game in games) game.id == id ? changed : game];
    return changed;
  }

  @override
  Future<void> remove(String id) async {
    _checkChange('remove $id');
    games = [
      for (final game in games)
        if (game.id != id) game,
    ];
  }
}
