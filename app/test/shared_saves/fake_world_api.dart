import 'package:crypto/crypto.dart';
import 'package:null9/api/models.dart';
import 'package:null9/api/null9_api.dart';
import 'package:null9/shared_saves/world.dart';
import 'package:null9/shared_saves/world_api.dart';

import '../fake_null9_api.dart';

class FakeWorld {
  FakeWorld(this.id, this.gameId, this.name, this.roleIds);

  final String id;
  final String gameId;
  String name;
  List<String>? roleIds;
  int revision = 1;
  final List<Save> saves = [];
  final List<Save> copies = [];
  WorldTaken? taken;
  ({String? byName, DateTime at})? released;
}

/// The shared worlds of one server in memory, as Ann gets them.
class FakeWorldApi implements WorldApi {
  FakeWorldApi(this._server);

  final FakeNull9Api _server;
  final List<FakeWorld> all = [];
  List<WorldNotice> news = [];
  int people = 6;
  int? mostBytes;

  /// Thrown by the next request with this word, once. The request was made all the same if
  /// [isLost].
  (String, ApiException)? failure;
  bool isLost = false;

  /// Runs before a request with this word is taken.
  (String, void Function())? before;
  int _ids = 0;
  final Map<String, String> _sums = {};

  FakeWorld put(String gameId, String name, {List<String>? roleIds}) {
    final world = FakeWorld('w${++_ids}', gameId, name, roleIds);
    all.add(world);
    return world;
  }

  /// Someone gave back a save.
  Save give(
    FakeWorld world,
    List<int> zip, {
    String by = 'tess',
    String name = 'Tess',
    String words = '',
    int? files,
    int? unpackedSize,
    DateTime? at,
    bool isCopy = false,
    String? buildsOn,
  }) {
    final fileId = 'file${++_ids}';
    _server.contents[fileId] = zip;
    return _put(
      isCopy ? world.copies : world.saves,
      fileId,
      sha256.convert(zip).toString(),
      by: by,
      name: name,
      words: words,
      files: files ?? 3,
      unpackedSize: unpackedSize ?? zip.length,
      at: at,
      buildsOn: buildsOn ?? world.saves.firstOrNull?.id,
    );
  }

  Save _put(
    List<Save> list,
    String fileId,
    String sum, {
    String by = 'ann',
    String name = 'Ann',
    String words = '',
    int files = 1,
    int unpackedSize = 1,
    DateTime? at,
    String? buildsOn,
  }) {
    final save = Save(
      id: 'v${++_ids}',
      fileId: fileId,
      size: _server.contents[fileId]!.length,
      sha256: sum,
      files: files,
      unpackedSize: unpackedSize,
      madeBy: by,
      madeByName: name,
      madeAt: at ?? DateTime.now(),
      words: words,
      buildsOn: buildsOn,
    );
    list.insert(0, save);
    all.forEach(_dropOldest);
    return save;
  }

  void _dropOldest(FakeWorld world) {
    final stay = savesThatStay(world.saves);
    world.saves.removeWhere((save) => !stay.contains(save));
    if (world.copies.length > mostSaves) world.copies.removeLast();
  }

  void takenBy(FakeWorld world, String by, String name, {DateTime? at}) =>
      world.taken = WorldTaken(
        id: 't${++_ids}',
        by: by,
        byName: name,
        at: at ?? DateTime.now(),
        device: by == 'ann' ? 'Null9 on Linux' : null,
      );

  List<World> of(String gameId) => [
    for (final world in all)
      if (world.gameId == gameId) _page(world),
  ]..sort((a, b) => a.name.compareTo(b.name));

  WorldPage _page(FakeWorld world) => WorldPage(
    id: world.id,
    gameId: world.gameId,
    name: world.name,
    revision: '${world.revision}',
    roleIds: world.roleIds,
    newest: world.saves.firstOrNull,
    taken: world.taken,
    released: world.released,
    serverId: 's1',
    canEdit: _server.shelf.canEdit,
    people: people,
    saves: [...world.saves],
    copies: [...world.copies],
  );

  static const _gone = ApiException(ApiProblem.notFound, 'Not found.');
  static Never _no(ApiProblem problem) => throw ApiException(problem, 'No.');

  FakeWorld _world(String id) =>
      all.firstWhere((world) => world.id == id, orElse: () => throw _gone);

  /// Runs [work], with what a test wants to go wrong.
  Future<T> _do<T>(String what, T Function() work) async {
    _server.check(what);
    if (before case (final word, final act) when what.contains(word)) {
      before = null;
      act();
    }
    if (failure case (final word, final error) when what.contains(word)) {
      failure = null;
      if (isLost) work();
      throw error;
    }
    return work();
  }

  @override
  Future<WorldPage> world(String worldId) =>
      _do('world $worldId', () => _page(_world(worldId)));

  @override
  Future<WorldPage> take(String worldId) => _do('take $worldId', () {
    final world = _world(worldId);
    if (world.taken != null) _no(ApiProblem.worldTaken);
    takenBy(world, 'ann', 'Ann');
    world.released = null;
    return _page(world);
  });

  @override
  Future<String> announce(
    String worldId, {
    required int size,
    required String sha256,
  }) => _do('announce a save for $worldId', () {
    _world(worldId);
    if (size > (mostBytes ?? size)) _no(ApiProblem.saveTooLarge);
    final id = 'file${++_ids}';
    _server.announced[id] = SharedFile(id: id, name: 'save.zip', size: size);
    _sums[id] = sha256;
    return id;
  });

  String _arrived(String fileId) {
    final sum = sha256.convert(_server.contents[fileId]!).toString();
    if (sum != _sums[fileId]) _no(ApiProblem.saveRefused);
    return sum;
  }

  @override
  Future<WorldPage> giveBack(
    String worldId, {
    required String take,
    String? fileId,
    String? buildsOn,
    String? words,
  }) => _do('give back $worldId ${fileId == null ? 'as it was' : ''}', () {
    final world = _world(worldId);
    if (world.taken?.id != take) _no(ApiProblem.worldReleased);
    if (fileId != null) {
      if (buildsOn != world.saves.firstOrNull?.id) _no(ApiProblem.saveOutdated);
      _put(
        world.saves,
        fileId,
        _arrived(fileId),
        words: words ?? '',
        buildsOn: buildsOn,
      );
    }
    world.taken = null;
    return _page(world);
  });

  @override
  Future<WorldPage> keepCopy(
    String worldId, {
    required String fileId,
    required String? buildsOn,
    required String words,
  }) => _do('keep a copy in $worldId', () {
    final world = _world(worldId)..released = null;
    _put(
      world.copies,
      fileId,
      _arrived(fileId),
      words: words,
      buildsOn: buildsOn,
    );
    return _page(world);
  });

  @override
  Future<WorldPage> makeNewest(String saveId) => _do('newest $saveId', () {
    final world = all.firstWhere(
      (world) =>
          [...world.saves, ...world.copies].any((save) => save.id == saveId),
    );
    final save = [
      ...world.saves,
      ...world.copies,
    ].firstWhere((save) => save.id == saveId);
    world.saves.remove(save);
    world.copies.remove(save);
    world.saves.insert(0, save);
    _dropOldest(world);
    return _page(world);
  });

  @override
  Future<WorldPage> add(
    String gameId, {
    required String name,
    required List<String>? roleIds,
  }) => _do(
    'add world $name for $roleIds',
    () => _page(put(gameId, name, roleIds: roleIds)),
  );

  @override
  Future<WorldPage> change(
    String worldId, {
    required String revision,
    String? name,
    (List<String>?,)? roleIds,
  }) => _do('change world $worldId', () {
    final world = _world(worldId);
    if ('${world.revision}' != revision) _no(ApiProblem.conflict);
    world
      ..name = name ?? world.name
      ..revision += 1;
    if (roleIds case (final ids,)) world.roleIds = ids;
    return _page(world);
  });

  @override
  Future<WorldPage> release(String worldId, {required String take}) =>
      _do('release $worldId', () {
        final world = _world(worldId);
        if (world.taken?.id != take) _no(ApiProblem.conflict);
        world.taken = null;
        return _page(world);
      });

  @override
  Future<void> delete(String worldId) => _do(
    'delete world $worldId',
    () => all.removeWhere((world) => world.id == worldId),
  );

  @override
  Future<List<WorldNotice>> notices() => _do('world notices', () => [...news]);

  @override
  Future<void> sawNotice(String worldId) => _do(
    'saw news of $worldId',
    () => news = [
      for (final one in news)
        if (one.worldId != worldId) one,
    ],
  );
}
