import '../api/null9_api.dart';
import '../permissions/http_permission_api.dart' show Ask;
import '../two_factor/models.dart';
import 'models.dart';

/// Everything about the stand-in for an owner that the app asks of a server. Each call throws
/// an [ApiException] when it does not work out. An older server gives [ApiProblem.notFound].
///
/// The calls with a password take a proof if the account has a second step.
abstract interface class StandInApi {
  Future<StandInList> mine();

  /// Says that someone uses this device. Only `HereSignal` calls it.
  Future<void> sayHere();

  /// The devices that are signed in to this account.
  Future<List<SignedInDevice>> devices();

  /// Asks a member to be the stand-in once the owner was away for 30, 60 or 90 [days].
  Future<void> ask(
    String serverId,
    String userId,
    String password, {
    required int days,
    Proof? proof,
  });

  Future<void> accept(String serverId, String password, {Proof? proof});

  /// Ends it for either side, or says no to the question.
  Future<void> end(String serverId);

  Future<void> stepIn(String serverId, String password, {Proof? proof});

  /// Stops the last days. The stand-in stays the stand-in.
  Future<void> callOff(String serverId);

  /// Says that this person read the news. From the owner it also means that the stand-in is
  /// still right.
  Future<void> seen(String serverId);

  /// Gives a server back to the person who owned it before.
  Future<void> takeBack(String serverId, String password, {Proof? proof});
}

class HttpStandInApi implements StandInApi {
  const HttpStandInApi(this._ask);

  final Ask _ask;

  static String _at(String serverId) => '/servers/$serverId/stand-in';

  @override
  Future<StandInList> mine() =>
      readAnswer(_ask('GET', '/me/stand-ins'), StandInList.fromJson);

  @override
  Future<void> sayHere() => _ask('POST', '/me/here');

  @override
  Future<List<SignedInDevice>> devices() =>
      readAnswers(_ask('GET', '/me/sessions'), SignedInDevice.fromJson);

  @override
  Future<void> ask(
    String serverId,
    String userId,
    String password, {
    required int days,
    Proof? proof,
  }) => _ask(
    'PUT',
    _at(serverId),
    body: {
      'user_id': userId,
      'days': days,
      'password': password,
      ...?proof?.toJson(),
    },
  );

  @override
  Future<void> accept(String serverId, String password, {Proof? proof}) =>
      _prove('${_at(serverId)}/accept', password, proof);

  @override
  Future<void> end(String serverId) => _ask('DELETE', _at(serverId));

  @override
  Future<void> stepIn(String serverId, String password, {Proof? proof}) =>
      _prove('${_at(serverId)}/step-in', password, proof);

  @override
  Future<void> callOff(String serverId) =>
      _ask('DELETE', '${_at(serverId)}/step-in');

  @override
  Future<void> seen(String serverId) => _ask('POST', '${_at(serverId)}/seen');

  @override
  Future<void> takeBack(String serverId, String password, {Proof? proof}) =>
      _prove('/servers/$serverId/take-back', password, proof);

  Future<void> _prove(String path, String password, Proof? proof) =>
      _ask('POST', path, body: {'password': password, ...?proof?.toJson()});
}
