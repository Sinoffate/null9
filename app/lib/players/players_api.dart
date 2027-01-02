import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/http_permission_api.dart' show Ask;
import 'player_ask.dart';

/// Everything the app asks of a Null9 server about messages that ask for players, and about
/// saved spots. Everything throws an [ApiException] if it does not work out.
abstract interface class PlayersApi {
  /// Says that the person is in, or not. Throws [ApiProblem.full] if someone was faster.
  Future<Message> answer(
    String messageId, {
    required bool isIn,
    String? spotId,
  });

  /// Opens the voice channel now. Another [channelId] takes the place of the chosen one.
  Future<Message> start(String messageId, {String? channelId});
  Future<Message> takeBack(String messageId);

  /// Changes all spots. Those that stay need their ids.
  Future<Message> changeSpots(String messageId, List<NewSpot> spots);

  /// Asks to be told when a spot opens, or when any does if [spotId] is null.
  Future<Message> standBy(
    String messageId, {
    required bool isOn,
    String? spotId,
  });

  /// All of a server, for every game.
  Future<List<SpotSet>> spotSets(String serverId);

  /// Takes the place of the set with this name for this game, if there is one.
  Future<SpotSet> saveSet(
    String serverId, {
    required String game,
    required String name,
    required List<NewSpot> spots,
  });
  Future<void> deleteSet(String setId);
}

class HttpPlayersApi implements PlayersApi {
  const HttpPlayersApi(this._ask);

  final Ask _ask;

  @override
  Future<Message> answer(
    String messageId, {
    required bool isIn,
    String? spotId,
  }) => readAnswer(
    _ask(
      'PUT',
      '/messages/$messageId/players',
      body: {'in': isIn, 'spot_id': ?spotId},
    ),
    Message.fromJson,
  );

  @override
  Future<Message> start(String messageId, {String? channelId}) => readAnswer(
    _ask(
      'POST',
      '/messages/$messageId/players/start',
      body: {'channel_id': ?channelId},
    ),
    Message.fromJson,
  );

  @override
  Future<Message> takeBack(String messageId) => readAnswer(
    _ask('POST', '/messages/$messageId/players/take-back'),
    Message.fromJson,
  );

  @override
  Future<Message> changeSpots(String messageId, List<NewSpot> spots) =>
      readAnswer(
        _ask(
          'PUT',
          '/messages/$messageId/players/spots',
          body: {
            'spots': [for (final spot in spots) spotToJson(spot)],
          },
        ),
        Message.fromJson,
      );

  @override
  Future<Message> standBy(
    String messageId, {
    required bool isOn,
    String? spotId,
  }) => readAnswer(
    _ask(
      'PUT',
      '/messages/$messageId/players/stand-by',
      body: {'on': isOn, 'spot_id': ?spotId},
    ),
    Message.fromJson,
  );

  @override
  Future<List<SpotSet>> spotSets(String serverId) => readAnswers(
    _ask('GET', '/servers/$serverId/spot-sets'),
    SpotSet.fromJson,
  );

  @override
  Future<SpotSet> saveSet(
    String serverId, {
    required String game,
    required String name,
    required List<NewSpot> spots,
  }) => readAnswer(
    _ask(
      'POST',
      '/servers/$serverId/spot-sets',
      body: {
        'game': game,
        'name': name,
        'spots': [for (final spot in spots) spotToJson(spot)],
      },
    ),
    SpotSet.fromJson,
  );

  @override
  Future<void> deleteSet(String setId) => _ask('DELETE', '/spot-sets/$setId');
}
