import 'dart:typed_data';

import '../api/models.dart';
import '../api/null9_api.dart';
import '../permissions/http_permission_api.dart' show Ask;
import '../profiles/picture_format.dart' show largestShelfPicture;
import 'shelf.dart';

/// Everything that the app asks of a server about its game shelf. Each call throws an
/// [ApiException] when it does not work out.
///
/// Something that this person may not see gives [ApiProblem.notFound], like something that
/// was never there. A change that builds on an old revision gives [ApiProblem.conflict].
abstract interface class ShelfApi {
  Future<Shelf> shelf(String serverId);
  Future<ShelfGame> game(String gameId);
  Future<List<FoundSection>> search(String serverId, String words);
  Future<Uint8List> picture(String pictureId);

  /// Answers with its id.
  Future<String> addGame(
    String serverId, {
    required String name,
    required List<String>? roleIds,
  });

  /// [roleIds] is left as it was without a record around it.
  Future<void> changeGame(
    String gameId, {
    required String revision,
    String? name,
    (List<String>?,)? roleIds,
  });
  Future<void> setPicture(String gameId, Uint8List png);
  Future<void> removePicture(String gameId);

  /// It can come back, but its shared [worlds] can't. The person was told of that many. If there
  /// are more or fewer now, it is [ApiProblem.worldsWouldGo].
  Future<void> takeOffGame(String gameId, {int worlds = 0});
  Future<void> restoreGame(String gameId);

  Future<ShelfSection> addSection(
    String gameId,
    SectionContents contents, {
    required List<String>? roleIds,
  });
  Future<ShelfSection> changeSection(
    String sectionId, {
    required String revision,
    SectionContents? contents,
    (List<String>?,)? roleIds,
  });

  /// Puts it right after another one. Null puts it first.
  Future<void> placeSection(String sectionId, {required String? after});
  Future<void> deleteSection(String sectionId);
  Future<void> restoreSection(String sectionId);

  /// The newest first. The first one is the one that counts.
  Future<List<SectionVersion>> versions(String sectionId);
  Future<OldSection> version(String versionId);
  Future<AllTakenOff> takenOff(String serverId);

  /// The ids of everyone who could read something with this choice of roles, in [gameId] if
  /// it is a section.
  Future<List<String>> readers(
    String serverId, {
    required List<String>? roleIds,
    String? gameId,
  });

  /// Makes room for a file, and answers with its id.
  Future<String> announceFile(
    String serverId, {
    required String name,
    required int size,
  });
}

/// Sends a small file as it is, and answers with the JSON that came back.
typedef SendFile = Future<Object?> Function(
  String method,
  String path,
  Uint8List file,
);

class HttpShelfApi implements ShelfApi {
  const HttpShelfApi(this._ask, this._send, this._read);

  final Ask _ask;
  final SendFile _send;
  final Future<Uint8List> Function(String path, int most) _read;

  static String _of(String serverId) => '/servers/$serverId/shelf';

  @override
  Future<Shelf> shelf(String serverId) =>
      readAnswer(_ask('GET', _of(serverId)), Shelf.fromJson);

  @override
  Future<ShelfGame> game(String gameId) =>
      readAnswer(_ask('GET', '/shelf/games/$gameId'), ShelfGame.fromJson);

  @override
  Future<List<FoundSection>> search(String serverId, String words) =>
      readAnswers(
        _ask('POST', '${_of(serverId)}/search', body: {'query': words}),
        (json) => (
          id: json['id'] as String,
          title: json['title'] as String,
          gameId: json['game_id'] as String,
          gameName: json['game_name'] as String,
        ),
      );

  @override
  Future<Uint8List> picture(String pictureId) =>
      _read('/shelf/pictures/$pictureId', largestShelfPicture);

  @override
  Future<String> addGame(
    String serverId, {
    required String name,
    required List<String>? roleIds,
  }) => readAnswer(
    _ask(
      'POST',
      '${_of(serverId)}/games',
      body: {'name': name, 'role_ids': roleIds},
    ),
    (json) => json['id'] as String,
  );

  @override
  Future<void> changeGame(
    String gameId, {
    required String revision,
    String? name,
    (List<String>?,)? roleIds,
  }) => _ask(
    'PATCH',
    '/shelf/games/$gameId',
    body: {
      'revision': revision,
      'name': ?name,
      if (roleIds case (final ids,)) 'role_ids': ids,
    },
  );

  @override
  Future<void> setPicture(String gameId, Uint8List png) =>
      _send('PUT', '/shelf/games/$gameId/picture', png);

  @override
  Future<void> removePicture(String gameId) =>
      _ask('DELETE', '/shelf/games/$gameId/picture');

  @override
  Future<void> takeOffGame(String gameId, {int worlds = 0}) => _ask(
    'DELETE',
    '/shelf/games/$gameId',
    query: worlds == 0 ? null : {'worlds': '$worlds'},
  );

  @override
  Future<void> restoreGame(String gameId) =>
      _ask('POST', '/shelf/games/$gameId/restore');

  @override
  Future<ShelfSection> addSection(
    String gameId,
    SectionContents contents, {
    required List<String>? roleIds,
  }) => readAnswer(
    _ask(
      'POST',
      '/shelf/games/$gameId/sections',
      body: {...contents.toJson(), 'role_ids': roleIds},
    ),
    ShelfSection.fromJson,
  );

  @override
  Future<ShelfSection> changeSection(
    String sectionId, {
    required String revision,
    SectionContents? contents,
    (List<String>?,)? roleIds,
  }) => readAnswer(
    _ask(
      'PATCH',
      '/shelf/sections/$sectionId',
      body: {
        'revision': revision,
        ...?contents?.toJson(),
        if (roleIds case (final ids,)) 'role_ids': ids,
      },
    ),
    ShelfSection.fromJson,
  );

  @override
  Future<void> placeSection(String sectionId, {required String? after}) =>
      _ask('PUT', '/shelf/sections/$sectionId/place', body: {'after': after});

  @override
  Future<void> deleteSection(String sectionId) =>
      _ask('DELETE', '/shelf/sections/$sectionId');

  @override
  Future<void> restoreSection(String sectionId) =>
      _ask('POST', '/shelf/sections/$sectionId/restore');

  @override
  Future<List<SectionVersion>> versions(String sectionId) => readAnswer(
    _ask('GET', '/shelf/sections/$sectionId/versions'),
    (json) => listOf(json['versions'], SectionVersion.fromJson),
  );

  @override
  Future<OldSection> version(String versionId) => readAnswer(
    _ask('GET', '/shelf/versions/$versionId'),
    OldSection.fromJson,
  );

  @override
  Future<AllTakenOff> takenOff(String serverId) => readAnswer(
    _ask('GET', '${_of(serverId)}/deleted'),
    (json) => (
      games: listOf(json['games'], TakenOff.fromJson),
      sections: listOf(json['sections'], TakenOff.fromJson),
    ),
  );

  @override
  Future<List<String>> readers(
    String serverId, {
    required List<String>? roleIds,
    String? gameId,
  }) => readAnswer(
    _ask(
      'POST',
      '${_of(serverId)}/readers',
      body: {'role_ids': roleIds, 'game_id': ?gameId},
    ),
    (json) => (json['user_ids'] as List).cast<String>(),
  );

  @override
  Future<String> announceFile(
    String serverId, {
    required String name,
    required int size,
  }) => readAnswer(
    _ask('POST', '${_of(serverId)}/files', body: {'name': name, 'size': size}),
    (json) => json['id'] as String,
  );
}
