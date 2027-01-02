import 'dart:async';
import 'dart:typed_data';

import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/game_shelf/shelf.dart';
import 'package:null9/game_shelf/shelf_api.dart';

import '../fake_null9_api.dart';

class FakeGame {
  FakeGame(this.id, this.name, this.roleIds);

  final String id;
  String name;
  List<String>? roleIds;
  String? picture;
  int revision = 1;
  bool isOff = false;
  final List<FakeSection> sections = [];
}

class FakeSection {
  FakeSection(this.id, this.contents, this.roleIds, this.change);

  final String id;
  SectionContents contents;
  List<String>? roleIds;
  ShelfChange change;
  int revision = 1;
  bool isOff = false;

  /// What it said before, the newest first.
  final List<(SectionContents, ShelfChange)> before = [];
}

/// The shelf of one server in memory, as Ann gets it. Like the real one, it tells of nothing
/// that she may not see.
class FakeShelfApi implements ShelfApi {
  FakeShelfApi(this._server);

  final FakeNull9Api _server;

  /// What Ann may do and which roles she has.
  bool canEdit = true;
  Set<String> held = const {};
  final List<FakeGame> games = [];
  final Map<String, Uint8List> pictures = {};
  final Map<String, SharedFile> files = {};
  ApiException? failure;

  /// Only for pictures of games.
  ApiException? pictureFailure;

  /// Holds back a change to a section until it completes.
  Completer<void>? hold;

  /// Holds back what was found about a game.
  Completer<void>? holdGame;

  /// Runs before a change is taken, such as someone else who is faster.
  void Function()? beforeChange;
  int _ids = 0;

  /// By role, and everyone for null.
  Map<String?, Set<String>> people = {
    null: {'ann', 'tess', 'mako', 'vee'},
    'builder': {'tess'},
    'lead': {'mako'},
    'mod': {},
  };

  ShelfChange changeBy(String id, String name, [DateTime? at]) =>
      ShelfChange(at: at ?? DateTime.now(), by: id, byName: name);

  FakeGame put(String name, {List<String>? roleIds}) {
    final game = FakeGame('g${++_ids}', name, roleIds);
    games.add(game);
    return game;
  }

  FakeSection write(
    FakeGame game,
    String title, {
    String text = '',
    List<ShelfField> fields = const [],
    List<String> fileIds = const [],
    List<String>? roleIds,
    ShelfChange? change,
  }) {
    final section = FakeSection(
      'x${++_ids}',
      SectionContents(
        title: title,
        text: text,
        fields: fields,
        fileIds: fileIds,
      ),
      roleIds,
      change ?? changeBy('mako', 'Mako'),
    );
    _take(fileIds, section);
    game.sections.add(section);
    return section;
  }

  void _check(String what, {bool isChange = false}) {
    _server.check(what);
    if (failure case final failure?) throw failure;
    if (isChange && !canEdit) throw _gone;
  }

  static const _gone = ApiException(ApiProblem.notFound, 'Not found.');

  bool _sees(List<String>? roleIds) =>
      canEdit || roleIds == null || roleIds.any(held.contains);

  FakeGame _game(String id) => games.firstWhere(
    (game) => game.id == id && !game.isOff && _sees(game.roleIds),
    orElse: () => throw _gone,
  );

  FakeSection _section(String id) => games
      .where((game) => !game.isOff)
      .expand((game) => game.sections)
      .firstWhere(
        (section) => section.id == id && !section.isOff,
        orElse: () => throw _gone,
      );

  Iterable<FakeSection> _seen(FakeGame game) => game.sections.where(
    (section) => !section.isOff && _sees(section.roleIds),
  );

  ShelfSection _full(FakeSection section) => ShelfSection(
    id: section.id,
    title: section.contents.title,
    text: section.contents.text,
    fields: section.contents.fields,
    files: [for (final id in section.contents.fileIds) files[id]!],
    roleIds: section.roleIds,
    revision: '${section.revision}',
    change: section.change,
  );

  @override
  Future<Shelf> shelf(String serverId) async {
    _check('shelf');
    final all = games.where((game) => !game.isOff && _sees(game.roleIds));
    return Shelf(
      canEdit: canEdit,
      games: [
        for (final game in all)
          ListedGame(
            id: game.id,
            name: game.name,
            picture: game.picture,
            roleIds: game.roleIds,
            revision: '${game.revision}',
            sections: [
              for (final section in _seen(game))
                (id: section.id, title: section.contents.title),
            ],
            worlds: _server.worlds.of(game.id),
          ),
      ]..sort((a, b) => a.name.compareTo(b.name)),
    );
  }

  @override
  Future<ShelfGame> game(String gameId) async {
    _check('game $gameId');
    final game = _game(gameId);
    final found = ShelfGame(
      id: game.id,
      serverId: 's1',
      name: game.name,
      canEdit: canEdit,
      picture: game.picture,
      roleIds: game.roleIds,
      revision: '${game.revision}',
      sections: [for (final section in _seen(game)) _full(section)],
      worlds: _server.worlds.of(game.id),
    );
    await holdGame?.future;
    return found;
  }

  @override
  Future<List<FoundSection>> search(String serverId, String words) async {
    _check('search the shelf for $words');
    final wanted = words.toLowerCase();
    return [
      for (final game in games)
        if (!game.isOff && _sees(game.roleIds))
          for (final section in _seen(game))
            if ([
              game.name,
              section.contents.title,
              section.contents.text,
            ].any((text) => text.toLowerCase().contains(wanted)))
              (
                id: section.id,
                title: section.contents.title,
                gameId: game.id,
                gameName: game.name,
              ),
    ];
  }

  @override
  Future<Uint8List> picture(String pictureId) async {
    _check('shelf picture $pictureId');
    return pictures[pictureId] ?? (throw _gone);
  }

  @override
  Future<String> addGame(
    String serverId, {
    required String name,
    required List<String>? roleIds,
  }) async {
    _check('add game $name for $roleIds', isChange: true);
    return put(name, roleIds: roleIds).id;
  }

  void _isNew(int revision, String known) {
    if ('$revision' != known) {
      throw const ApiException(ApiProblem.conflict, 'Someone was faster.');
    }
  }

  @override
  Future<void> changeGame(
    String gameId, {
    required String revision,
    String? name,
    (List<String>?,)? roleIds,
  }) async {
    _check('change game $gameId', isChange: true);
    beforeChange?.call();
    final game = _game(gameId);
    _isNew(game.revision, revision);
    game
      ..name = name ?? game.name
      ..revision += 1;
    if (roleIds case (final ids,)) game.roleIds = ids;
  }

  @override
  Future<void> setPicture(String gameId, Uint8List png) async {
    _check('set picture of $gameId', isChange: true);
    if (pictureFailure case final failure?) throw failure;
    final id = 'p${++_ids}';
    pictures[id] = png;
    _game(gameId).picture = id;
  }

  @override
  Future<void> removePicture(String gameId) async {
    _check('remove picture of $gameId', isChange: true);
    if (pictureFailure case final failure?) throw failure;
    _game(gameId).picture = null;
  }

  @override
  Future<void> takeOffGame(String gameId, {int worlds = 0}) async {
    _check('take off $gameId', isChange: true);
    if (_server.worlds.of(gameId).length != worlds) {
      throw const ApiException(ApiProblem.worldsWouldGo, 'Worlds would go.');
    }
    _game(gameId).isOff = true;
  }

  @override
  Future<void> restoreGame(String gameId) async {
    _check('restore $gameId', isChange: true);
    games.firstWhere((game) => game.id == gameId).isOff = false;
  }

  @override
  Future<ShelfSection> addSection(
    String gameId,
    SectionContents contents, {
    required List<String>? roleIds,
  }) async {
    _check('add section ${contents.title} for $roleIds', isChange: true);
    final section = write(
      _game(gameId),
      contents.title,
      text: contents.text,
      fields: contents.fields,
      fileIds: contents.fileIds,
      roleIds: roleIds,
      change: changeBy('ann', 'Ann'),
    );
    return _full(section);
  }

  /// Which section has each file. None can go into another one.
  final Map<String, FakeSection> _homes = {};

  void _take(List<String> ids, FakeSection section) {
    for (final id in ids) {
      if (!files.containsKey(id)) files[id] = _server.announced.remove(id)!;
      if (!identical(_homes.putIfAbsent(id, () => section), section)) {
        throw const ApiException(ApiProblem.refused, 'It belongs elsewhere.');
      }
    }
  }

  @override
  Future<ShelfSection> changeSection(
    String sectionId, {
    required String revision,
    SectionContents? contents,
    (List<String>?,)? roleIds,
  }) async {
    _check('change section $sectionId', isChange: true);
    await hold?.future;
    beforeChange?.call();
    final section = _section(sectionId);
    _isNew(section.revision, revision);
    if (contents != null) change(section, contents, changeBy('ann', 'Ann'));
    if (roleIds case (final ids,)) section.roleIds = ids;
    section.revision++;
    return _full(section);
  }

  /// Someone saves other contents.
  void change(
    FakeSection section,
    SectionContents contents,
    ShelfChange change,
  ) {
    section
      ..before.insert(0, (section.contents, section.change))
      ..contents = contents
      ..change = change
      ..revision += 1;
    _take(contents.fileIds, section);
  }

  @override
  Future<void> placeSection(String sectionId, {required String? after}) async {
    _check('place $sectionId after $after', isChange: true);
    final section = _section(sectionId);
    final all = games
        .firstWhere((game) => game.sections.contains(section))
        .sections;
    all.remove(section);
    all.insert(
      after == null ? 0 : all.indexWhere((one) => one.id == after) + 1,
      section,
    );
  }

  @override
  Future<void> deleteSection(String sectionId) async {
    _check('delete $sectionId', isChange: true);
    _section(sectionId).isOff = true;
  }

  @override
  Future<void> restoreSection(String sectionId) async {
    _check('restore $sectionId', isChange: true);
    games
            .expand((game) => game.sections)
            .firstWhere((section) => section.id == sectionId)
            .isOff =
        false;
  }

  @override
  Future<List<SectionVersion>> versions(String sectionId) async {
    _check('versions of $sectionId', isChange: true);
    final section = _section(sectionId);
    return [
      for (final (index, (contents, change)) in [
        (section.contents, section.change),
        ...section.before,
      ].indexed)
        SectionVersion(
          id: '$sectionId-$index',
          title: contents.title,
          change: change,
        ),
    ];
  }

  @override
  Future<OldSection> version(String versionId) async {
    _check('version $versionId', isChange: true);
    final [sectionId, index] = versionId.split('-');
    final (contents, change) = _section(sectionId).before[int.parse(index) - 1];
    return OldSection(
      id: versionId,
      title: contents.title,
      change: change,
      text: contents.text,
      fields: contents.fields,
      files: [for (final id in contents.fileIds) files[id]!],
    );
  }

  @override
  Future<AllTakenOff> takenOff(String serverId) async {
    _check('taken off', isChange: true);
    TakenOff off(String id, String name, FakeGame game) => TakenOff(
      id: id,
      name: name,
      gameId: game.id,
      gameName: game.name,
      at: DateTime.now(),
      by: 'mako',
    );
    return (
      games: [
        for (final game in games)
          if (game.isOff) off(game.id, game.name, game),
      ],
      sections: [
        for (final game in games)
          if (!game.isOff)
            for (final section in game.sections)
              if (section.isOff) off(section.id, section.contents.title, game),
      ],
    );
  }

  @override
  Future<List<String>> readers(
    String serverId, {
    required List<String>? roleIds,
    String? gameId,
  }) async {
    _check('readers for $roleIds', isChange: true);
    final game = gameId == null ? null : _game(gameId);
    Set<String> of(List<String>? ids) =>
        ids == null ? people[null]! : {for (final id in ids) ...?people[id]};
    return [
      ...{
        // Whoever edits the shelf reads all of it.
        'ann',
        ...of(roleIds).intersection(of(game?.roleIds)),
      },
    ];
  }

  @override
  Future<String> announceFile(
    String serverId, {
    required String name,
    required int size,
  }) async {
    _check('announce $name for the shelf', isChange: true);
    final id = 'f${++_ids}';
    _server.announced[id] = SharedFile(id: id, name: name, size: size);
    return id;
  }
}
