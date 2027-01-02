import '../api/null9_api.dart';
import '../permissions/http_permission_api.dart' show Ask;
import 'models.dart';

/// Everything about the checks for new members that the app asks of a server. Each call
/// throws an [ApiException] when it does not work out.
abstract interface class NewcomerApi {
  /// Every server that this person is on their way into, and those that let them in lately.
  Future<List<Joining>> joining();

  /// Accepts the rules with this id. Refused if others have taken their place since.
  Future<Joining> acceptRules(String serverId, String rulesId);

  /// Asks to be let in.
  Future<Joining> ask(String serverId, {String answer = ''});

  /// Gives up joining.
  Future<void> takeBack(String serverId);

  /// Says that the person knows that they were let in.
  Future<void> seen(String serverId);

  /// Those who wait to be let in.
  Future<WaitingPeople> waiting(String serverId);
  Future<void> letIn(String serverId, String userId);
  Future<void> refuse(String serverId, String userId);

  Future<NewcomerChecks> checks(String serverId);
  Future<void> setChecks(String serverId, NewcomerChecks checks);
}

class HttpNewcomerApi implements NewcomerApi {
  const HttpNewcomerApi(this._ask);

  final Ask _ask;

  static String _joining(String serverId) => '/servers/$serverId/joining';
  static String _waiting(String serverId) => '/servers/$serverId/newcomers';
  static String _checks(String serverId) =>
      '/servers/$serverId/newcomer-checks';

  @override
  Future<List<Joining>> joining() =>
      readAnswers(_ask('GET', '/me/joining'), Joining.fromJson);

  @override
  Future<Joining> acceptRules(String serverId, String rulesId) => readAnswer(
    _ask('POST', '${_joining(serverId)}/rules', body: {'rules_id': rulesId}),
    Joining.fromJson,
  );

  @override
  Future<Joining> ask(String serverId, {String answer = ''}) => readAnswer(
    _ask(
      'POST',
      '${_joining(serverId)}/request',
      body: {if (answer.isNotEmpty) 'answer': answer},
    ),
    Joining.fromJson,
  );

  @override
  Future<void> takeBack(String serverId) => _ask('DELETE', _joining(serverId));

  @override
  Future<void> seen(String serverId) =>
      _ask('POST', '${_joining(serverId)}/seen');

  @override
  Future<WaitingPeople> waiting(String serverId) =>
      readAnswer(_ask('GET', _waiting(serverId)), WaitingPeople.fromJson);

  @override
  Future<void> letIn(String serverId, String userId) =>
      _ask('PUT', '${_waiting(serverId)}/$userId');

  @override
  Future<void> refuse(String serverId, String userId) =>
      _ask('DELETE', '${_waiting(serverId)}/$userId');

  @override
  Future<NewcomerChecks> checks(String serverId) =>
      readAnswer(_ask('GET', _checks(serverId)), NewcomerChecks.fromJson);

  @override
  Future<void> setChecks(String serverId, NewcomerChecks checks) =>
      _ask('PUT', _checks(serverId), body: checks.toJson());
}
