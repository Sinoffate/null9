import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/mods/mod_list.dart';
import 'package:null9/mods/terraria_mods.dart';

import 'locked_folders.dart';

/// Writes texts and numbers as C# does.
class _Writer {
  final _out = BytesBuilder();

  void number(int number, [int size = 4]) {
    for (var i = 0; i < size; i++) {
      _out.addByte((number >> (8 * i)) & 0xFF);
    }
  }

  void text(String text) {
    final bytes = utf8.encode(text);
    var length = bytes.length;
    while (length > 0x7F) {
      _out.addByte(length & 0x7F | 0x80);
      length >>= 7;
    }
    _out
      ..addByte(length)
      ..add(bytes);
  }

  void bytes(List<int> bytes) => _out.add(bytes);
  Uint8List take() => _out.takeBytes();
}

/// The facts about a mod, in the order in which tModLoader writes them.
Uint8List _info({String? title, int? side, String? strange}) {
  final out = _Writer();
  out
    ..text('modReferences')
    ..text('SomeLibrary@1.0')
    ..text('side')
    ..text('')
    ..text('author')
    ..text('someone')
    ..text('version')
    ..text('1.0');
  if (title != null) {
    out
      ..text('displayName.de-DE')
      ..text('Deutscher Name')
      ..text('displayName.en-US')
      ..text(title);
  }
  out
    ..text('description')
    ..text('x' * 300)
    ..text('!hideCode');
  if (strange != null) out.text(strange);
  if (side != null) {
    out
      ..text('side')
      ..number(side, 1);
  }
  out
    ..text('buildVersion')
    ..text('2026.10.1.0')
    ..text('');
  return out.take();
}

Uint8List _tmod(
  String name, {
  String version = '1.0',
  Uint8List? info,
  bool isPacked = true,
  String mark = 'TMOD',
  int? count,
  int? size,
  String infoName = 'Info',
}) {
  final facts = info ?? _info();
  final packed = isPacked ? ZLibEncoder(raw: true).convert(facts) : facts;
  final out = _Writer()
    ..bytes(ascii.encode(mark))
    ..text('2026.10.3.0')
    ..bytes(List.filled(20 + 256, 7))
    ..number(1000)
    ..text(name)
    ..text(version)
    ..number(count ?? 2)
    ..text('Assets/icon.png')
    ..number(5)
    ..number(5)
    ..text(infoName)
    ..number(size ?? facts.length)
    ..number(packed.length)
    ..bytes([1, 2, 3, 4, 5])
    ..bytes(packed);
  return out.take();
}

void main() {
  late Directory top;
  late String folder;
  late String workshop;

  setUp(() {
    top = Directory.systemTemp.createTempSync('null9-mods');
    folder = '${top.path}/Mods';
    workshop = '${top.path}/workshop';
    Directory(folder).createSync();
  });
  tearDown(() => top.deleteSync(recursive: true));

  void put(String path, List<int> bytes) => File('${top.path}/$path')
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(bytes);

  void turnOn(List<String> names) =>
      put('Mods/enabled.json', utf8.encode(jsonEncode(names)));

  ModList read([ModLimits limits = const ModLimits()]) =>
      readTerrariaMods(folder, workshop: [workshop], limits: limits)!;

  List<String> lines(ModList list) => [
    for (final mod in list.mods) '${mod.id}|${mod.name}|${mod.version}',
  ];

  test('reads the mods that are on', () {
    put('Mods/Big.tmod', _tmod('Big', version: '2.0.4.1'));
    put('Mods/Off.tmod', _tmod('Off'));
    turnOn(['Big', 'NotThere']);
    final list = read();
    expect(lines(list), ['Big|Big|2.0.4.1']);
    expect(list.unread, isEmpty);
    expect(list.isComplete, isTrue);
  });

  test('has no mods if none was ever turned on', () {
    put('Mods/Big.tmod', _tmod('Big'));
    expect(lines(read()), isEmpty);
  });

  test('shows the title of a mod without its colors', () {
    turnOn(['A']);
    for (final isPacked in [true, false]) {
      final info = _info(title: '[c/FF00aa:Fancy] Mod [i:123]');
      put('Mods/A.tmod', _tmod('A', info: info, isPacked: isPacked));
      expect(lines(read()), ['A|Fancy Mod|1.0']);
    }
  });

  test('finds mods from the workshop, and takes the newest version', () {
    put('Mods/A.tmod', _tmod('A', version: '1.9'));
    put('workshop/123/2025.9/A.tmod', _tmod('A', version: '1.10'));
    put('workshop/123/2024.1/A.tmod', _tmod('A', version: '1.2'));
    put('workshop/456/B.tmod', _tmod('B'));
    put('Mods/inner/C.tmod', _tmod('C'));
    turnOn(['A', 'B', 'C']);
    expect(lines(read()), ['A|A|1.10', 'B|B|1.0']);
  });

  test('needs no workshop', () {
    put('Mods/A.tmod', _tmod('A'));
    turnOn(['A']);
    final list = read();
    expect(list.mods, hasLength(1));
    expect(list.isComplete, isTrue);
  });

  test('leaves out mods that matter only on one side', () {
    turnOn(['A']);
    for (final (side, count) in [(0, 1), (1, 0), (2, 0), (3, 0), (9, 1)]) {
      put('Mods/A.tmod', _tmod('A', info: _info(side: side)));
      expect(read().mods, hasLength(count), reason: '$side');
      expect(read().unread, isEmpty);
    }
  });

  test('bears a fact that it does not know', () {
    turnOn(['A']);
    final info = _info(title: 'Title', strange: 'somethingNew', side: 1);
    put('Mods/A.tmod', _tmod('A', info: info));
    expect(lines(read()), ['A|Title|1.0']);
  });

  test('skips broken files and keeps the others', () {
    final good = _tmod('Good');
    put('Mods/Good.tmod', good);
    final bad = {
      'empty': <int>[],
      'another mark': _tmod('Good', mark: 'NOPE'),
      'cut short': good.sublist(0, good.length - 1),
      'cut in the head': good.sublist(0, 200),
      'without facts': _tmod('Good', infoName: 'Other'),
      'too many files': _tmod('Good', count: 0x7FFFFFFF),
      'fewer than no files': _tmod('Good', count: 0xFFFFFFFF),
      'wrong size': _tmod('Good', size: 7),
      'huge facts': _tmod('Good', size: 0x7FFFFFFF),
      'endless list': _tmod(
        'Good',
        info:
            (_Writer()
                  ..text('modReferences')
                  ..text('a'))
                .take(),
      ),
      'no version': _tmod('Good', version: 'x'),
      'no name': _tmod(''),
    };
    bad.forEach((name, bytes) => put('Mods/$name.tmod', bytes));
    turnOn(['Good']);
    final list = read();
    expect(lines(list), ['Good|Good|1.0']);
    expect(
      list.unread,
      unorderedEquals([for (final name in bad.keys) '$name.tmod']),
    );
  });

  test('bears any single wrong byte', () {
    final good = _tmod('A', info: _info(title: 'T', side: 0));
    turnOn(['A']);
    for (var place = 0; place < good.length; place++) {
      for (final wrong in [0, 0x7F, 0xFF]) {
        put('Mods/A.tmod', Uint8List.fromList(good)..[place] = wrong);
        final list = read();
        expect(list.mods.length + list.unread.length, lessThanOrEqualTo(1));
      }
    }
  });

  test('says if the list of mods that are on is broken', () {
    put('Mods/A.tmod', _tmod('A'));
    for (final broken in ['{', '{}', '3']) {
      put('Mods/enabled.json', utf8.encode(broken));
      expect(read().mods, isEmpty);
      expect(read().unread, ['enabled.json']);
    }
  });

  test('is not led in circles by links', () {
    put('workshop/1/A.tmod', _tmod('A'));
    Link('$workshop/1/again').createSync(workshop);
    Link('$workshop/2').createSync(workshop);
    turnOn(['A']);
    expect(lines(read()), ['A|A|1.0']);
  }, skip: Platform.isWindows);

  test('stops at the limits, and says so', () {
    final names = ['A', 'B', 'C'];
    for (final name in names) {
      put('Mods/$name.tmod', _tmod(name));
    }
    turnOn(names);
    final list = read(const ModLimits(mods: 2));
    expect(list.mods, hasLength(2));
    expect(list.isComplete, isFalse);
  });

  test('says if a folder of the workshop can not be read', () {
    put('Mods/A.tmod', _tmod('A'));
    put('workshop/1/B.tmod', _tmod('B'));
    turnOn(['A', 'B']);
    for (final locked in [workshop, '$workshop/1']) {
      final list = withLockedFolder(locked, read);
      expect(lines(list), ['A|A|1.0']);
      expect(list.isComplete, isFalse);
    }
  });

  test('says if the folder is not there', () {
    expect(readTerrariaMods('${top.path}/none'), isNull);
  });
}
