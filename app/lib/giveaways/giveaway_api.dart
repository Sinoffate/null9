import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/http_permission_api.dart' show Ask;
import 'giveaway.dart';

/// Everything the app asks of a Null9 server about what people give away. Nothing here takes a
/// key.
///
/// Each call throws an [ApiException] when it does not work out, and those that change
/// something answer the message as it is then.
abstract interface class GiveawayApi {
  /// What this person gives away on a server, the newest first.
  Future<List<OwnGiveaway>> mine(String serverId);

  /// Puts the person in, or takes them out.
  Future<Message> enter(String messageId, {required bool isIn});

  /// Draws before the end.
  Future<Message> drawNow(String messageId);

  /// Calls it off before the draw, or ends it after, when some keys are left.
  Future<Message> end(String messageId);

  /// Gives away once more what is left.
  Future<Message> again(String messageId, {required int minutes});

  /// Draws someone else in place of this winner.
  Future<Message> drawInstead(String messageId, String userId);

  /// Says that this winner knows, and with [hasKey] that their app has the key.
  Future<void> seen(String messageId, {required bool hasKey});
}

class HttpGiveawayApi implements GiveawayApi {
  const HttpGiveawayApi(this._ask);

  final Ask _ask;

  Future<Message> _change(
    String method,
    String messageId,
    String what, {
    Json? body,
  }) => readAnswer(
    _ask(method, '/messages/$messageId/giveaway/$what', body: body),
    Message.fromJson,
  );

  @override
  Future<List<OwnGiveaway>> mine(String serverId) => readAnswers(
    _ask('GET', '/servers/$serverId/giveaways'),
    OwnGiveaway.fromJson,
  );

  @override
  Future<Message> enter(String messageId, {required bool isIn}) =>
      _change('PUT', messageId, 'entry', body: {'entered': isIn});

  @override
  Future<Message> drawNow(String messageId) =>
      _change('POST', messageId, 'draw');

  @override
  Future<Message> end(String messageId) => _change('POST', messageId, 'end');

  @override
  Future<Message> again(String messageId, {required int minutes}) =>
      _change('POST', messageId, 'again', body: {'minutes': minutes});

  @override
  Future<Message> drawInstead(String messageId, String userId) =>
      _change('POST', messageId, 'draw-instead', body: {'user_id': userId});

  @override
  Future<void> seen(String messageId, {required bool hasKey}) =>
      _ask('PUT', '/messages/$messageId/giveaway/seen', body: {'got': hasKey});
}
