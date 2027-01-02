import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/http_permission_api.dart' show Ask;
import '../reactions/reaction_dialogs.dart' show ChosenEmoji;
import 'badge_api.dart';

class HttpBadgeApi implements BadgeApi {
  const HttpBadgeApi(this._ask);

  final Ask _ask;

  static Json _body(ChosenEmoji symbol, String name) => {
    if (symbol.customId case final id?)
      'custom_id': id
    else
      'emoji': symbol.emoji,
    'name': name,
  };

  @override
  Future<List<ServerBadge>> badges(String serverId) => readAnswers(
    _ask('GET', '/servers/$serverId/badges'),
    ServerBadge.fromJson,
  );

  @override
  Future<ServerBadge> make(String serverId, ChosenEmoji symbol, String name) =>
      readAnswer(
        _ask('POST', '/servers/$serverId/badges', body: _body(symbol, name)),
        ServerBadge.fromJson,
      );

  @override
  Future<void> change(
    String serverId,
    String badgeId,
    ChosenEmoji symbol,
    String name,
  ) => _ask(
    'PATCH',
    '/servers/$serverId/badges/$badgeId',
    body: _body(symbol, name),
  );

  @override
  Future<void> delete(String serverId, String badgeId) =>
      _ask('DELETE', '/servers/$serverId/badges/$badgeId');

  @override
  Future<List<BadgeHolder>> people(String serverId, String badgeId) =>
      readAnswers(
        _ask('GET', '/servers/$serverId/badges/$badgeId/people'),
        BadgeHolder.fromJson,
      );

  @override
  Future<PersonBadges?> of(String serverId, String userId) async {
    try {
      return await readAnswer(
        _ask('GET', '/servers/$serverId/members/$userId/badges'),
        PersonBadges.fromJson,
      );
    } on ApiException catch (error) {
      if (error.problem == ApiProblem.notFound) return null;
      rethrow;
    }
  }

  @override
  Future<void> give(
    String serverId,
    String userId,
    String badgeId,
    String reason,
  ) => _ask(
    'PUT',
    '/servers/$serverId/members/$userId/badges/$badgeId',
    body: {'reason': reason},
  );

  @override
  Future<void> takeAway(String serverId, String userId, String badgeId) =>
      _ask('DELETE', '/servers/$serverId/members/$userId/badges/$badgeId');

  @override
  Future<void> show(String badgeId, {required bool isShown}) =>
      _ask('PUT', '/me/badges/$badgeId', body: {'shown': isShown});

  @override
  Future<void> refuse(String badgeId) => _ask('DELETE', '/me/badges/$badgeId');
}
