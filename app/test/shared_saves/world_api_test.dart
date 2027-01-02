import 'package:flutter_test/flutter_test.dart';
import 'package:null9/game_shelf/shelf.dart';
import 'package:null9/shared_saves/world.dart';
import 'package:null9/shared_saves/world_api.dart';

Map<String, Object?> save(String id, {String? buildsOn}) => {
  'id': id,
  'file_id': 'file-$id',
  'size': 38000000,
  'sha256': 'ab' * 32,
  'files': 214,
  'unpacked_size': 90000000,
  'words': 'Bridge is done',
  'made_by': 'tess',
  'made_by_name': 'Tess',
  'made_at': '2026-12-30T01:12:00Z',
  'builds_on': buildsOn,
};

Map<String, Object?> world({Object? taken, Object? released}) => {
  'id': 'w1',
  'game_id': 'g1',
  'name': 'The long winter',
  'role_ids': ['lead'],
  'revision': 'r1',
  'newest': save('v2', buildsOn: 'v1'),
  'taken': taken,
  'released': released,
};

Map<String, Object?> page({Object? taken}) => {
  ...world(taken: taken),
  'server_id': 's1',
  'can_edit': true,
  'people': 6,
  'saves': [save('v2', buildsOn: 'v1'), save('v1')],
  'copies': <Object>[],
};

void main() {
  final asked = <List<Object?>>[];
  Object? answer;
  late HttpWorldApi api;

  setUp(() {
    asked.clear();
    answer = page();
    api = HttpWorldApi((method, path, {body, query}) async {
      asked.add([method, path, body]);
      return answer;
    });
  });

  test('a world says what it has, who has it and who can load it', () async {
    answer = page(
      taken: {
        'id': 't1',
        'by': 'mako',
        'by_name': 'Mako',
        'at': '2026-12-29T21:10:00Z',
      },
    );
    final it = await api.world('w1');
    expect(asked.single, ['GET', '/shelf/worlds/w1', null]);
    expect((it.serverId, it.canEdit, it.people), ('s1', true, 6));
    expect(it.newest!.buildsOn, 'v1');
    expect(it.newest!.files, 214);
    expect(it.saves.map((save) => save.id), ['v2', 'v1']);
    expect((it.taken!.id, it.taken!.byName), ('t1', 'Mako'));
    expect(it.taken!.device, isNull);
    expect(it.taken!.at, DateTime.utc(2026, 12, 29, 21, 10).toLocal());
  });

  test('a game on the shelf has its worlds, and none on an older server', () {
    Map<String, Object?> game(Object? worlds) => {
      'id': 'g1',
      'server_id': 's1',
      'name': 'Factorio',
      'can_edit': false,
      'picture': null,
      'role_ids': null,
      'revision': 'r',
      'sections': <Object>[],
      'worlds': ?worlds,
    };
    final found = ShelfGame.fromJson(
      game([
        world(released: {'by_name': null, 'at': '2026-12-30T18:20:00Z'}),
      ]),
    );
    expect(found.worlds.single.released!.byName, isNull);
    expect(ShelfGame.fromJson(game(null)).worlds, isEmpty);
    expect(ListedGame.fromJson(game([world()])).worlds.single.id, 'w1');
  });

  test('each request says what the server needs', () async {
    await api.take('w1');
    await api.giveBack(
      'w1',
      take: 't1',
      fileId: 'f1',
      buildsOn: 'v2',
      words: 'Nuclear power works now',
    );
    await api.giveBack('w1', take: 't1');
    await api.keepCopy('w1', fileId: 'f1', buildsOn: null, words: '');
    await api.makeNewest('v1');
    await api.add('g1', name: 'Winter', roleIds: null);
    await api.change('w1', revision: 'r1', name: 'Winter');
    await api.change('w1', revision: 'r1', roleIds: (null,));
    await api.release('w1', take: 't1');
    await api.delete('w1');
    await api.sawNotice('w1');
    expect(asked, [
      ['POST', '/shelf/worlds/w1/take', null],
      [
        'POST',
        '/shelf/worlds/w1/give-back',
        {
          'take': 't1',
          'file_id': 'f1',
          'builds_on': 'v2',
          'words': 'Nuclear power works now',
        },
      ],
      [
        'POST',
        '/shelf/worlds/w1/give-back',
        {'take': 't1', 'builds_on': null},
      ],
      [
        'POST',
        '/shelf/worlds/w1/copies',
        {'file_id': 'f1', 'builds_on': null, 'words': ''},
      ],
      ['POST', '/shelf/saves/v1/newest', null],
      [
        'POST',
        '/shelf/games/g1/worlds',
        {'name': 'Winter', 'role_ids': null},
      ],
      [
        'PATCH',
        '/shelf/worlds/w1',
        {'revision': 'r1', 'name': 'Winter'},
      ],
      [
        'PATCH',
        '/shelf/worlds/w1',
        {'revision': 'r1', 'role_ids': null},
      ],
      [
        'POST',
        '/shelf/worlds/w1/release',
        {'take': 't1'},
      ],
      ['DELETE', '/shelf/worlds/w1', null],
      ['PUT', '/me/world-notices/w1/seen', null],
    ]);
  });

  test('announcing a save gives the id of its file', () async {
    answer = {'id': 'f1', 'name': 'save.zip', 'size': 5};
    expect(await api.announce('w1', size: 5, sha256: 'ab' * 32), 'f1');
    expect(asked.single.last, {'size': 5, 'sha256': 'ab' * 32});
  });

  test('a kind of notice from a newer server is left out', () async {
    Map<String, Object?> notice(String kind) => {
      'world_id': 'w1',
      'world_name': 'Winter',
      'game_id': 'g1',
      'game_name': 'Factorio',
      'server_id': 's1',
      'server_name': 'nullHybrid',
      'kind': kind,
      'at': '2026-12-30T18:20:00Z',
    };
    answer = {
      'notices': [notice('still_yours'), notice('released'), notice('eaten')],
    };
    final all = await api.notices();
    expect(all.map((one) => one.kind), WorldNews.values);
    expect(all.last.byName, isNull);
  });
}
