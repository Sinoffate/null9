import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/mods/mod_list.dart';
import 'package:null9/mods/valheim_mods.dart';

import 'dll_files.dart';
import 'locked_folders.dart';

Plugin _plugin(String id, [String version = '1.0.0', String? name]) =>
    (id: id, name: name ?? id, version: version);

void main() {
  late Directory folder;

  setUp(() => folder = Directory.systemTemp.createTempSync('null9-mods'));
  tearDown(() => folder.deleteSync(recursive: true));

  void put(String name, List<int> bytes) => File('${folder.path}/$name')
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(bytes);

  ModList read([ModLimits limits = const ModLimits()]) =>
      readValheimMods(folder.path, limits: limits)!;

  List<String> lines(ModList list) => [
    for (final mod in list.mods) '${mod.id}|${mod.name}|${mod.version}',
  ];

  test('reads what each mod says to BepInEx, also in inner folders', () {
    put('a.dll', dll([_plugin('com.me.a', '1.2.3', 'Better Boats')]));
    put('Author-Mod/plugins/B.DLL', dll([_plugin('b'), _plugin('c')]));
    put('Author-Mod/manifest.json', [1]);
    put('off.dll.old', dll([_plugin('off')]));
    final list = read();
    expect(lines(list), [
      'b|b|1.0.0',
      'com.me.a|Better Boats|1.2.3',
      'c|c|1.0.0',
    ]);
    expect(list.unread, isEmpty);
    expect(list.isComplete, isTrue);
  });

  test('reads large programs, whose places need more bytes', () {
    final long = 'x' * 300;
    put('a.dll', dll([_plugin('a', '1.0', long)], hasWideHeaps: true));
    expect(lines(read()), ['a|${long.substring(0, 100)}|1.0']);
  });

  test('takes the newest version of a mod, as BepInEx does', () {
    put('1.dll', dll([_plugin('a', '1.9.0')]));
    put('2.dll', dll([_plugin('a', '1.10.0')]));
    put('3.dll', dll([_plugin('a', '1.2.0')]));
    put('4.dll', dll([_plugin('b', '1.0-beta')]));
    expect(lines(read()), ['a|a|1.10.0', 'b|b|1.0-beta']);
  });

  test('does not name files that are no mods', () {
    put('library.dll', dll([]));
    put('native.dll', dll([], isForNet: false));
    put('other.dll', dll([_plugin('a')], attribute: 'Other'));
    put('fake.dll', dll([_plugin('a')], space: 'Other'));
    final list = read();
    expect(list.mods, isEmpty);
    expect(list.unread, isEmpty);
  });

  test('skips broken files and keeps the others', () {
    final good = dll([_plugin('good')]);
    put('good.dll', good);
    final bad = {
      'empty': <int>[],
      'no program': List.filled(5000, 7),
      'cut short': good.sublist(0, good.length - 10),
      'cut in the head': good.sublist(0, 100),
      'too many members': dll([_plugin('a')], rowsOfMembers: 0x7FFFFFFF),
      'huge tables': dll([_plugin('a')], metadataSize: 0x7FFFFFFF),
      'small tables': dll([_plugin('a')], metadataSize: 40),
      'endless name': dll([_plugin('a')], blob: [1, 0, 0xDF, 0xFF, 0xFF, 0xFF]),
      'no name': dll([_plugin('a')], blob: [1, 0, 0xFF, 0xFF, 0xFF]),
      'no id': dll([_plugin('')]),
    };
    bad.forEach((name, bytes) => put('$name.dll', bytes));
    final list = read();
    expect(lines(list), ['good|good|1.0.0']);
    expect(
      list.unread,
      unorderedEquals([for (final name in bad.keys) '$name.dll']),
    );
  });

  test('bears any single wrong byte', () {
    final good = dll([_plugin('a')]);
    for (var place = 0; place < good.length; place++) {
      for (final wrong in [0, 0x7F, 0xFF]) {
        put('a.dll', Uint8List.fromList(good)..[place] = wrong);
        final list = read();
        expect(list.mods.length + list.unread.length, lessThanOrEqualTo(1));
      }
    }
  });

  test('stops at the limits, and says so', () {
    for (final id in ['a', 'b', 'c']) {
      put('$id.dll', dll([_plugin(id)]));
    }
    final list = read(const ModLimits(mods: 2));
    expect(list.mods, hasLength(2));
    expect(list.isComplete, isFalse);
  });

  test('skips a file that says that it holds very many mods', () {
    put('a.dll', dll(List.filled(1001, _plugin('a')), sharesFacts: true));
    put('b.dll', dll([_plugin('b')]));
    final list = read();
    expect(lines(list), ['b|b|1.0.0']);
    expect(list.unread, ['a.dll']);
  });

  test('counts a text again each time that a small file points to it', () {
    final long = _plugin('a', '1.0', 'x' * 10000);
    put('a.dll', dll(List.filled(500, long), sharesFacts: true));
    final list = read(const ModLimits(all: 1 << 20));
    expect(list.isComplete, isFalse);
  });

  test('says if a folder can not be read', () {
    put('a.dll', dll([_plugin('a')]));
    put('inner/b.dll', dll([_plugin('b')]));
    final top = folder.path;
    expect(withLockedFolder(top, () => readValheimMods(top)), isNull);
    final list = withLockedFolder('$top/inner', read);
    expect(lines(list), ['a|a|1.0.0']);
    expect(list.isComplete, isFalse);
  });

  test('says if the folder is not there', () {
    expect(readValheimMods('${folder.path}/none'), isNull);
  });
}
