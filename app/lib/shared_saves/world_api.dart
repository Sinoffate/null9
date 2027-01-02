import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/http_permission_api.dart' show Ask;
import 'world.dart';

/// Everything that the app asks of a server about shared worlds. Each call throws an
/// [ApiException] when it does not work out.
///
/// A world that this person may not see gives [ApiProblem.notFound].
abstract interface class WorldApi {
  Future<WorldPage> world(String worldId);

  /// [ApiProblem.worldTaken] if someone has it, also this person.
  Future<WorldPage> take(String worldId);

  /// Makes room for a zip file, and answers with its id. Only a file with this checksum can go
  /// there.
  Future<String> announce(
    String worldId, {
    required int size,
    required String sha256,
  });

  /// [take] says which time they took it, and [buildsOn] which save they got then. Without a
  /// [fileId] the newest save stays what it is.
  Future<WorldPage> giveBack(
    String worldId, {
    required String take,
    String? fileId,
    String? buildsOn,
    String? words,
  });

  /// Keeps a save beside the world.
  Future<WorldPage> keepCopy(
    String worldId, {
    required String fileId,
    required String? buildsOn,
    required String words,
  });
  Future<WorldPage> makeNewest(String saveId);

  Future<WorldPage> add(
    String gameId, {
    required String name,
    required List<String>? roleIds,
  });

  /// [roleIds] is left as it was without a record around it.
  Future<WorldPage> change(
    String worldId, {
    required String revision,
    String? name,
    (List<String>?,)? roleIds,
  });
  Future<WorldPage> release(String worldId, {required String take});

  /// For good, with all its saves.
  Future<void> delete(String worldId);

  /// What the person has not seen about worlds that they have or had.
  Future<List<WorldNotice>> notices();
  Future<void> sawNotice(String worldId);
}

/// What came with a live connection or the notices of a phone.
List<WorldNotice> readWorldNotices(Object? notices) => [
  for (final notice in (notices as List? ?? const []).cast<Json>())
    ?WorldNotice.read(notice),
];

class HttpWorldApi implements WorldApi {
  const HttpWorldApi(this._ask);

  final Ask _ask;

  static String _of(String worldId) => '/shelf/worlds/$worldId';

  Future<WorldPage> _page(String method, String path, [Json? body]) =>
      readAnswer(_ask(method, path, body: body), WorldPage.fromJson);

  @override
  Future<WorldPage> world(String worldId) => _page('GET', _of(worldId));

  @override
  Future<WorldPage> take(String worldId) =>
      _page('POST', '${_of(worldId)}/take');

  @override
  Future<String> announce(
    String worldId, {
    required int size,
    required String sha256,
  }) => readAnswer(
    _ask(
      'POST',
      '${_of(worldId)}/files',
      body: {'size': size, 'sha256': sha256},
    ),
    (json) => json['id'] as String,
  );

  @override
  Future<WorldPage> giveBack(
    String worldId, {
    required String take,
    String? fileId,
    String? buildsOn,
    String? words,
  }) => _page('POST', '${_of(worldId)}/give-back', {
    'take': take,
    'file_id': ?fileId,
    'builds_on': buildsOn,
    'words': ?words,
  });

  @override
  Future<WorldPage> keepCopy(
    String worldId, {
    required String fileId,
    required String? buildsOn,
    required String words,
  }) => _page('POST', '${_of(worldId)}/copies', {
    'file_id': fileId,
    'builds_on': buildsOn,
    'words': words,
  });

  @override
  Future<WorldPage> makeNewest(String saveId) =>
      _page('POST', '/shelf/saves/$saveId/newest');

  @override
  Future<WorldPage> add(
    String gameId, {
    required String name,
    required List<String>? roleIds,
  }) => _page('POST', '/shelf/games/$gameId/worlds', {
    'name': name,
    'role_ids': roleIds,
  });

  @override
  Future<WorldPage> change(
    String worldId, {
    required String revision,
    String? name,
    (List<String>?,)? roleIds,
  }) => _page('PATCH', _of(worldId), {
    'revision': revision,
    'name': ?name,
    if (roleIds case (final ids,)) 'role_ids': ids,
  });

  @override
  Future<WorldPage> release(String worldId, {required String take}) =>
      _page('POST', '${_of(worldId)}/release', {'take': take});

  @override
  Future<void> delete(String worldId) => _ask('DELETE', _of(worldId));

  @override
  Future<List<WorldNotice>> notices() => readAnswer(
    _ask('GET', '/me/world-notices'),
    (json) => readWorldNotices(json['notices']),
  );

  @override
  Future<void> sawNotice(String worldId) =>
      _ask('PUT', '/me/world-notices/$worldId/seen');
}
