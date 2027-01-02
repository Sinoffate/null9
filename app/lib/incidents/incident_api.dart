import '../api/null9_api.dart';
import '../permissions/http_permission_api.dart' show Ask;
import '../api/models.dart';
import 'incident.dart';

/// Everything the app asks of a Null9 server about what broke.
///
/// Each call throws an [ApiException] when it does not work out.
abstract interface class IncidentApi {
  /// Makes both channels, or none. The same [nonce] again makes nothing new.
  Future<Incident> open(
    String serverId, {
    required String line,
    required String roleId,
    required String inCharge,
    required String nonce,
  });

  Future<IncidentTimeline> show(String id);

  /// Puts a message of the channel in the timeline. Doing it again changes nothing.
  Future<void> addMessage(String id, String messageId);

  /// Without [at], it happened now.
  Future<void> addWords(String id, String words, {DateTime? at});

  Future<void> removeEntry(String id, String entryId);

  /// Puts this person in charge. Fails with [ApiProblem.conflict] if someone else than
  /// [insteadOf] is by now.
  Future<Incident> takeOver(String id, {required String? insteadOf});

  /// [writeUpId] is this person's own message about it.
  Future<Incident> end(String id, {String? writeUpId});

  Future<Incident> openAgain(String id);

  /// Says that the person knows of it.
  Future<void> seen(String id);
}

class HttpIncidentApi implements IncidentApi {
  const HttpIncidentApi(this._ask);

  final Ask _ask;

  @override
  Future<Incident> open(
    String serverId, {
    required String line,
    required String roleId,
    required String inCharge,
    required String nonce,
  }) => readAnswer(
    _ask(
      'POST',
      '/servers/$serverId/incidents',
      body: {
        'line': line,
        'role_id': roleId,
        'in_charge': inCharge,
        'nonce': nonce,
      },
    ),
    Incident.fromJson,
  );

  @override
  Future<IncidentTimeline> show(String id) => readAnswer(
    _ask('GET', '/incidents/$id'),
    (json) => (
      incident: Incident.fromJson(json),
      entries: listOf(json['entries'], TimelineEntry.fromJson),
    ),
  );

  @override
  Future<void> addMessage(String id, String messageId) =>
      _ask('POST', '/incidents/$id/entries', body: {'message_id': messageId});

  @override
  Future<void> addWords(String id, String words, {DateTime? at}) => _ask(
    'POST',
    '/incidents/$id/entries',
    body: {'words': words, 'at': ?at?.toUtc().toIso8601String()},
  );

  @override
  Future<void> removeEntry(String id, String entryId) =>
      _ask('DELETE', '/incidents/$id/entries/$entryId');

  @override
  Future<Incident> takeOver(String id, {required String? insteadOf}) =>
      readAnswer(
        _ask(
          'PUT',
          '/incidents/$id/in-charge',
          body: {'instead_of': insteadOf},
        ),
        Incident.fromJson,
      );

  @override
  Future<Incident> end(String id, {String? writeUpId}) => readAnswer(
    _ask('POST', '/incidents/$id/end', body: {'write_up_id': ?writeUpId}),
    Incident.fromJson,
  );

  @override
  Future<Incident> openAgain(String id) =>
      readAnswer(_ask('POST', '/incidents/$id/open-again'), Incident.fromJson);

  @override
  Future<void> seen(String id) => _ask('PUT', '/incidents/$id/seen');
}
