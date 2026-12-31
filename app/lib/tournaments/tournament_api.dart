import '../api/null9_api.dart';
import '../permissions/http_permission_api.dart' show Ask;
import 'models.dart';

/// Tournaments on the server. Everything throws an [ApiException] if it does not work out.
abstract interface class TournamentApi {
  /// Of every channel that the person can see. Those that still go on come first.
  Future<List<TournamentSummary>> list(String serverId);

  Future<Tournament> get(String id);

  Future<Tournament> create(
    String channelId, {
    required String title,
    required TournamentKind kind,
    required List<Entrant> entrants,
  });

  Future<Tournament> letPlayersReport(String id, {required bool on});

  /// Enters or corrects a result, or takes it back with null.
  Future<Tournament> setResult(
    String id,
    TournamentMatch match,
    MatchResult? result,
  );

  Future<void> leave(String id);
  Future<void> delete(String id);
}

class HttpTournamentApi implements TournamentApi {
  const HttpTournamentApi(this._ask);

  final Ask _ask;

  @override
  Future<List<TournamentSummary>> list(String serverId) => readAnswer(
    _ask('GET', '/servers/$serverId/tournaments'),
    TournamentSummary.listFrom,
  );

  @override
  Future<Tournament> get(String id) =>
      readAnswer(_ask('GET', '/tournaments/$id'), Tournament.fromJson);

  @override
  Future<Tournament> create(
    String channelId, {
    required String title,
    required TournamentKind kind,
    required List<Entrant> entrants,
  }) => readAnswer(
    _ask(
      'POST',
      '/channels/$channelId/tournaments',
      body: {
        'title': title,
        'kind': kind.name,
        'entrants': [for (final entrant in entrants) entrant.toJson()],
      },
    ),
    Tournament.fromJson,
  );

  @override
  Future<Tournament> letPlayersReport(String id, {required bool on}) =>
      readAnswer(
        _ask('PATCH', '/tournaments/$id', body: {'players_report': on}),
        Tournament.fromJson,
      );

  @override
  Future<Tournament> setResult(
    String id,
    TournamentMatch match,
    MatchResult? result,
  ) => readAnswer(
    _ask(
      'PUT',
      '/tournaments/$id/matches/${match.number}',
      body: {'version': match.version, 'result': result?.toJson()},
    ),
    Tournament.fromJson,
  );

  @override
  Future<void> leave(String id) => _ask('DELETE', '/tournaments/$id/me');

  @override
  Future<void> delete(String id) => _ask('DELETE', '/tournaments/$id');
}
