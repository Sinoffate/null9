import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/mods/minecraft_mods.dart';
import 'package:null9/mods/mod_list.dart';

import '../shared_saves/zip_files.dart';

const _fabric = 'fabric.mod.json';
const _neoForge = 'META-INF/neoforge.mods.toml';
const _forge = 'META-INF/mods.toml';
const _manifest = 'META-INF/MANIFEST.MF';

ZipEntry _text(String name, String text, {List<int> extra = const []}) =>
    ZipEntry(name, data: utf8.encode(text), extra: extra);

Uint8List _fabricJar(Map<String, Object?> about) =>
    zip([_text(_fabric, jsonEncode(about))]);

/// A zip as Java writes it: the sizes come after each file, and both heads have extra fields
/// of different lengths.
Uint8List _javaJar(String name, String text) {
  final data = utf8.encode(text);
  final packed = ZLibEncoder(raw: true).convert(data);
  final nameBytes = ascii.encode(name);
  final out = BytesBuilder();
  void numbers(List<(int, int)> all) {
    for (final (size, number) in all) {
      for (var i = 0; i < size; i++) {
        out.addByte((number >> (8 * i)) & 0xFF);
      }
    }
  }

  numbers([(4, 0x04034B50), (2, 20), (2, 0x808), (2, 8), (4, 0)]);
  numbers([(4, 0), (4, 0), (4, 0), (2, nameBytes.length), (2, 4)]);
  out
    ..add(nameBytes)
    ..add([0xFE, 0xCA, 0, 0])
    ..add(packed);
  numbers([(4, 0x08074B50), (4, slowCrc(data))]);
  numbers([(4, packed.length), (4, data.length)]);
  final list = out.length;
  numbers([(4, 0x02014B50), (2, 20), (2, 20), (2, 0x808), (2, 8), (4, 0)]);
  numbers([(4, slowCrc(data)), (4, packed.length), (4, data.length)]);
  numbers([(2, nameBytes.length), (2, 0), (2, 3), (2, 0), (2, 0), (4, 0)]);
  numbers([(4, 0)]);
  out
    ..add(nameBytes)
    ..add(ascii.encode('hey'));
  final length = out.length - list;
  numbers([(4, 0x06054B50), (4, 0), (2, 1), (2, 1), (4, length), (4, list)]);
  numbers([(2, 5)]);
  out.add(ascii.encode('notes'));
  return out.takeBytes();
}

void main() {
  late Directory folder;

  setUp(() => folder = Directory.systemTemp.createTempSync('null9-mods'));
  tearDown(() => folder.deleteSync(recursive: true));

  void put(String name, List<int> bytes) =>
      File('${folder.path}/$name').writeAsBytesSync(bytes);

  ModList read([ModLimits limits = const ModLimits()]) =>
      readMinecraftMods(folder.path, limits: limits)!;

  List<String> lines(ModList list) => [
    for (final mod in list.mods) '${mod.id}|${mod.name}|${mod.version}',
  ];

  /// What a single file is read as. Nothing if it is skipped.
  List<String> linesOf(List<int> bytes, {bool isRead = true}) {
    put('a.jar', bytes);
    final list = read();
    expect(list.unread, isRead ? isEmpty : ['a.jar']);
    expect(list.isComplete, isTrue);
    return lines(list);
  }

  test('reads a mod for Fabric', () {
    expect(
      linesOf(_fabricJar({'id': 'lithium', 'name': 'Lithium', 'version': '1'})),
      ['lithium|Lithium|1'],
    );
  });

  test('bears line breaks inside the texts of a mod for Fabric', () {
    final jar = zip([
      _text(_fabric, '{"id":"a","version":"2",\n"description":"two\nlines"}'),
    ]);
    expect(linesOf(jar), ['a|a|2']);
  });

  test('reads a mod for Quilt', () {
    final about = {
      'quilt_loader': {
        'id': 'q',
        'version': '3',
        'metadata': {'name': 'Quilted'},
      },
    };
    expect(linesOf(zip([_text('quilt.mod.json', jsonEncode(about))])), [
      'q|Quilted|3',
    ]);
  });

  test('reads every mod in a file for NeoForge or Forge', () {
    for (final place in [_neoForge, _forge]) {
      final jar = zip([
        _text(place, '''
modLoader="javafml"
[[mods]]
modId="one"
version="1.0"
displayName="Mod One"
[[dependencies.one]]
modId="minecraft"
[[mods]]
modId="two"
'''),
      ]);
      expect(linesOf(jar), ['one|Mod One|1.0', 'two|two|null']);
    }
  });

  test('takes the version from the manifest if Forge does', () {
    const about = '[[mods]]\nmodId="a"\nversion="\${file.jarVersion}"';
    expect(
      linesOf(
        zip([
          _text(_manifest, 'A: b\r\nImplementation-Version: 1.2\r\n .3\r\n'),
          _text(_forge, about),
        ]),
      ),
      ['a|a|1.2.3'],
    );
    expect(linesOf(zip([_text(_forge, about)])), ['a|a|null']);
  });

  test('reads a mod for an old Forge, in both forms', () {
    final mods = [
      {'modid': 'old', 'name': 'Old one', 'version': '0.9'},
      {'modid': 'new', 'name': 'New one', 'version': r'${version}'},
    ];
    for (final about in [
      mods,
      {'modListVersion': 2, 'modList': mods},
    ]) {
      expect(linesOf(zip([_text('mcmod.info', jsonEncode(about))])), [
        'new|New one|null',
        'old|Old one|0.9',
      ]);
    }
  });

  test('leaves out mods that matter only on one side', () {
    for (final side in ['client', 'server']) {
      expect(linesOf(_fabricJar({'id': 'a', 'environment': side})), isEmpty);
    }
    expect(linesOf(_fabricJar({'id': 'a', 'environment': '*'})), hasLength(1));
    for (final side in ['client', 'dedicated_server']) {
      final about = {
        'quilt_loader': {'id': 'a'},
        'minecraft': {'environment': side},
      };
      expect(
        linesOf(zip([_text('quilt.mod.json', jsonEncode(about))])),
        isEmpty,
      );
    }
    for (final about in [
      'clientSideOnly=true\n[[mods]]\nmodId="a"',
      '[[mods]]\nmodId="a"\ndisplayTest="IGNORE_ALL_VERSION"',
      '[[mods]]\nmodId="a"\ndisplayTest="IGNORE_SERVER_VERSION"',
    ]) {
      expect(linesOf(zip([_text(_forge, about)])), isEmpty);
    }
  });

  test('reads a zip as Java writes it', () {
    expect(linesOf(_javaJar(_fabric, '{"id":"java","version":"1"}')), [
      'java|java|1',
    ]);
  });

  test('sorts by name, and looks only at jar files right in the folder', () {
    put('1.jar', _fabricJar({'id': 'b', 'name': 'beta'}));
    put('2.JAR', _fabricJar({'id': 'a', 'name': 'Alpha'}));
    put('3.jar.disabled', _fabricJar({'id': 'c'}));
    Directory('${folder.path}/inner.jar').createSync();
    Directory('${folder.path}/inner').createSync();
    put('inner/4.jar', _fabricJar({'id': 'd'}));
    final list = read();
    expect(lines(list), ['a|Alpha|null', 'b|beta|null']);
    expect(list.unread, isEmpty);
  });

  test('says if the folder is not there', () {
    expect(readMinecraftMods('${folder.path}/none'), isNull);
  });

  test('cleans every text, also the name of a file it skips', () {
    expect(
      linesOf(
        _fabricJar({
          'id': 'a\u202Eb',
          'name': 'Two\n lines\u200B ${'x' * 500}',
          'version': '1\u0007.0${'0' * 500}',
        }),
      ),
      ['ab|Two lines ${'x' * 90}|1.0${'0' * 57}'],
    );
    File('${folder.path}/a.jar').deleteSync();
    put('b\u202Ec.jar', [1, 2, 3]);
    expect(read().unread, ['bc.jar']);
  });

  test('skips a mod without an id that can be seen', () {
    for (final id in [null, 5, '', '\u200B']) {
      expect(linesOf(_fabricJar({'id': id}), isRead: false), isEmpty);
    }
  });

  test('skips a broken file and keeps the others', () {
    final good = _fabricJar({'id': 'good'});
    final bad = <String, List<int>>{
      'empty': [],
      'no zip': List.filled(500, 7),
      'cut short': good.sublist(0, good.length - 5),
      'without a list': good.sublist(good.length - 22),
      'nothing known': zip([_text('readme.txt', 'hello')]),
      'no json': zip([_text(_fabric, '{"id":')]),
      'a list': zip([_text(_fabric, '[]')]),
      'deep': zip([_text(_fabric, '[' * 1000000)]),
      'no toml': zip([_text(_forge, 'modId')]),
      'twice': zip([
        _text(_fabric, '{"id":"a"}'),
        _text(_fabric, '{"id":"b"}'),
      ]),
      'password': zip([ZipEntry(_fabric, flags: 0x801)]),
      'other packing': zip([ZipEntry(_fabric, method: 12)]),
      'damaged': zip([
        ZipEntry(_fabric, packed: [0xFF, 0xFF, 0xFF], size: 20),
      ]),
      'longer than it says': zip([
        ZipEntry(_fabric, data: utf8.encode('{"id":"a"}  '), size: 10),
      ]),
      'shorter than it says': zip([
        ZipEntry(_fabric, data: utf8.encode('{"id":"a"}'), size: 11),
      ]),
      'another name inside': zip([
        ZipEntry(_fabric, data: utf8.encode('{"id":"a"}'), localName: 'x' * 15),
      ]),
      'starts after the end': zip([ZipEntry(_fabric, offset: 0xFFFFFFF0)]),
      'packed past the end': zip([ZipEntry(_fabric, packedSize: 100000)]),
      'more files than it has': zip([ZipEntry(_fabric)], count: 2),
      'fewer files than it has': zip([
        ZipEntry(_fabric),
        ZipEntry('b'),
      ], count: 1),
    };
    bad.forEach((name, bytes) => put('$name.jar', bytes));
    put('good.jar', good);
    final list = read();
    expect(lines(list), ['good|good|null']);
    expect(
      list.unread,
      unorderedEquals([for (final name in bad.keys) '$name.jar']),
    );
    expect(list.isComplete, isTrue);
  });

  test('bears any single wrong byte', () {
    final good = _javaJar(_fabric, '{"id":"java","version":"1"}');
    for (var place = 0; place < good.length; place++) {
      for (final wrong in [0, 0x7F, 0xFF]) {
        put('a.jar', Uint8List.fromList(good)..[place] = wrong);
        final list = read();
        expect(list.mods.length + list.unread.length, lessThanOrEqualTo(1));
      }
    }
  });

  test('unpacks no more than it may', () {
    final bomb = ZipEntry(_fabric, data: Uint8List(50 << 20));
    final liar = ZipEntry(_fabric, data: Uint8List(50 << 20), size: 1000);
    expect(linesOf(zip([bomb]), isRead: false), isEmpty);
    expect(linesOf(zip([liar]), isRead: false), isEmpty);
  });

  test('skips a file whose list is too long', () {
    put('a.jar', _fabricJar({'id': 'a'}));
    expect(read(const ModLimits(oneList: 20)).unread, ['a.jar']);
  });

  test('stops at the limits, and says so', () {
    for (final id in ['a', 'b', 'c']) {
      put('$id.jar', _fabricJar({'id': id}));
    }
    final few = read(const ModLimits(mods: 2));
    expect(few.mods, hasLength(2));
    expect(few.isComplete, isFalse);

    final little = read(const ModLimits(all: 400));
    expect(little.mods.length, inExclusiveRange(0, 3));
    expect(little.isComplete, isFalse);
    expect(read(const ModLimits(mods: 3)).isComplete, isTrue);
  });

  test('counts skipped files too', () {
    for (var i = 0; i < 5; i++) {
      put('$i.jar', [i]);
    }
    final list = read(const ModLimits(mods: 3));
    expect(list.unread, hasLength(3));
    expect(list.isComplete, isFalse);
  });

  test('takes many mods from one file only up to the limit', () {
    final about = [for (var i = 0; i < 30; i++) '[[mods]]\nmodId="m$i"'];
    put('a.jar', zip([_text(_forge, about.join('\n'))]));
    final list = read(const ModLimits(mods: 10));
    expect(list.mods, hasLength(10));
    expect(list.isComplete, isFalse);
  });

  test('never waits for a pipe', () {
    Process.runSync('mkfifo', ['${folder.path}/a.jar']);
    final list = read();
    expect(list.mods, isEmpty);
    expect(list.unread, isEmpty);
  }, skip: !Platform.isLinux);

  test('changes nothing in the folder', () {
    final jar = _fabricJar({'id': 'a'});
    put('a.jar', jar);
    read();
    expect(folder.listSync(), hasLength(1));
    expect(File('${folder.path}/a.jar').readAsBytesSync(), jar);
  });
}
