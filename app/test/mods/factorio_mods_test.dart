import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/mods/factorio_mods.dart';
import 'package:null9/mods/mod_list.dart';

import '../shared_saves/zip_files.dart';

void main() {
  late Directory folder;

  setUp(() => folder = Directory.systemTemp.createTempSync('null9-mods'));
  tearDown(() => folder.deleteSync(recursive: true));

  void put(String name, List<int> bytes) => File('${folder.path}/$name')
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(bytes);

  String about(String name, [String version = '1.0.0', String? title]) =>
      jsonEncode({'name': name, 'version': version, 'title': ?title});

  ZipEntry text(String name, String text) =>
      ZipEntry(name, data: utf8.encode(text));

  void putZip(String name, [String version = '1.0.0', String? title]) => put(
    '${name}_$version.zip',
    zip([
      text('any folder/info.json', about(name, version, title)),
      text('any folder/data.lua', ''),
      text('any folder/inner/info.json', about('inner')),
    ]),
  );

  void choose(Map<String, Object?> mods) => put(
    'mod-list.json',
    utf8.encode(
      jsonEncode({
        'mods': [
          for (final MapEntry(:key, :value) in mods.entries)
            {
              'name': key,
              if (value is bool) 'enabled': value,
              if (value is String) ...{'enabled': true, 'version': value},
            },
        ],
      }),
    ),
  );

  ModList read([ModLimits limits = const ModLimits()]) =>
      readFactorioMods(folder.path, limits: limits)!;

  List<String> lines(ModList list) => [
    for (final mod in list.mods) '${mod.id}|${mod.name}|${mod.version}',
  ];

  test('reads mods in zip files and in folders', () {
    putZip('flib', '0.16.2', 'Factorio Library');
    put('own-mod/info.json', utf8.encode(about('own-mod', '0.0.1')));
    Directory('${folder.path}/no mod').createSync();
    put('notes.txt', [1]);
    final list = read();
    expect(lines(list), [
      'flib|Factorio Library|0.16.2',
      'own-mod|own-mod|0.0.1',
    ]);
    expect(list.unread, isEmpty);
    expect(list.isComplete, isTrue);
  });

  test('leaves out mods that are turned off, and keeps new ones', () {
    for (final name in ['off', 'on', 'new']) {
      putZip(name);
    }
    choose({'base': true, 'off': false, 'on': true, 'not there': true});
    expect(lines(read()), ['new|new|1.0.0', 'on|on|1.0.0']);
  });

  test('names the parts of the expansion that are on', () {
    choose({'base': true, 'space-age': true, 'quality': false});
    expect(lines(read()), ['space-age|Space Age|null']);
  });

  test('takes the newest version of a mod, as the game does', () {
    for (final version in ['0.9.0', '0.10.0', '0.2.11']) {
      putZip('a', version);
    }
    expect(lines(read()), ['a|a|0.10.0']);
  });

  test('takes the version that the person chose, if it is there', () {
    for (final version in ['1.0.0', '2.0.0']) {
      putZip('a', version);
      putZip('b', version);
    }
    choose({'a': '1.0.0', 'b': '1.5.0'});
    expect(lines(read()), ['a|a|1.0.0', 'b|b|2.0.0']);
  });

  test('writes one version in one way', () {
    putZip('a', '0.01.05');
    expect(lines(read()), ['a|a|0.1.5']);
  });

  test('reads all mods if the list of chosen ones is broken, and says so', () {
    putZip('a');
    for (final broken in ['{', '[]', '{"mods": 3}', ' ' * (2 << 20)]) {
      put('mod-list.json', utf8.encode(broken));
      final list = read();
      expect(lines(list), ['a|a|1.0.0']);
      expect(list.unread, ['mod-list.json']);
    }
  });

  test('skips broken mods and keeps the others', () {
    putZip('good');
    put('no zip.zip', [1, 2, 3]);
    put('nothing.zip', zip([text('a/data.lua', '')]));
    put('top.zip', zip([text('info.json', about('top'))]));
    put(
      'two.zip',
      zip([text('a/info.json', about('a')), text('b/info.json', about('b'))]),
    );
    put('version.zip', zip([text('a/info.json', about('a', '1.x'))]));
    put('no name.zip', zip([text('a/info.json', '{"version":"1.0.0"}')]));
    put('list.zip', zip([text('a/info.json', '[]')]));
    put('bad folder/info.json', utf8.encode('{'));
    put('huge folder/info.json', List.filled(2 << 20, 0x20));
    final list = read();
    expect(lines(list), ['good|good|1.0.0']);
    expect(list.unread, [
      'bad folder',
      'huge folder',
      'list.zip',
      'no name.zip',
      'no zip.zip',
      'nothing.zip',
      'top.zip',
      'two.zip',
      'version.zip',
    ]);
  });

  test('stops at the limits, and says so', () {
    for (final name in ['a', 'b', 'c']) {
      putZip(name);
    }
    final list = read(const ModLimits(mods: 2));
    expect(list.mods, hasLength(2));
    expect(list.isComplete, isFalse);
  });

  test('never waits for a pipe', () {
    Process.runSync('mkfifo', ['${folder.path}/mod-list.json']);
    Directory('${folder.path}/a').createSync();
    Process.runSync('mkfifo', ['${folder.path}/a/info.json']);
    expect(read().mods, isEmpty);
  }, skip: !Platform.isLinux);

  test('says if the folder is not there', () {
    expect(readFactorioMods('${folder.path}/none'), isNull);
  });
}
