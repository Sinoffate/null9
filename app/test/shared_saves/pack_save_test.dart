import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/shared_saves/folder_rules.dart';
import 'package:null9/shared_saves/pack_save.dart';
import 'package:null9/shared_saves/save_archive.dart';
import 'package:null9/shared_saves/save_exception.dart';
import 'package:null9/shared_saves/unpack_save.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory home;
  late String world;
  late FolderRules rules;

  File at(String path) => File(p.join(world, path));
  void write(String path, [Object data = 'some']) {
    final file = at(path)..createSync(recursive: true);
    data is List<int>
        ? file.writeAsBytesSync(data)
        : file.writeAsStringSync(data as String);
  }

  setUp(() {
    home = Directory.systemTemp.createTempSync('pack');
    home = Directory(home.resolveSymbolicLinksSync());
    addTearDown(() => home.deleteSync(recursive: true));
    world = p.join(home.path, 'games', 'winter');
    Directory(world).createSync(recursive: true);
    rules = FolderRules.linux(environment: {'HOME': home.path});
  });

  File target() => File(p.join(home.path, 'save.zip'));
  Future<PackedSave> pack([SaveLimits limits = const SaveLimits()]) =>
      packSave(world, target(), rules: rules, limits: limits);

  Matcher refuses(SaveProblem problem, Object? name) => throwsA(
    isA<SaveRefused>()
        .having((it) => it.problem, 'problem', problem)
        .having((it) => it.name, 'name', name),
  );

  test('what was packed comes out again as it was', () async {
    final noise = Uint8List.fromList([
      for (var i = 0; i < 300000; i++) (i * i ~/ 7) & 0xFF,
    ]);
    write('level.dat0', noise);
    write('mods/Größe.txt', 'eins');
    write('empty.txt', '');
    Directory(p.join(world, 'later/none')).createSync(recursive: true);
    final look = await lookAtFolder(world, rules: rules);
    expect(look.files.length, 3);
    expect(look.files.first.path, 'level.dat0');
    expect(look.size, 300005 - 1);

    final packed = await pack();
    expect(packed.size, target().lengthSync());
    expect(packed.sha256, '${sha256.convert(target().readAsBytesSync())}');
    expect(packed.print, look.print);

    final other = p.join(home.path, 'games', 'other');
    await unpackSave(target(), other, rules: rules);
    expect(File(p.join(other, 'level.dat0')).readAsBytesSync(), noise);
    expect(File(p.join(other, 'mods/Größe.txt')).readAsStringSync(), 'eins');
    expect(File(p.join(other, 'empty.txt')).lengthSync(), 0);
    expect(Directory(p.join(other, 'later/none')).existsSync(), isTrue);
  });

  test('a large file full of zeros does not look like a trap', () async {
    write('map', Uint8List(300000));
    const limits = SaveLimits(packedFrom: 100000);
    await pack(limits);
    final file = target().openSync();
    addTearDown(file.closeSync);
    expect(SaveArchive.read(file, limits).entries.single.size, 300000);
  });

  test('shortcuts stay here, and the person can see which', () async {
    write('level.dat');
    write('Factorio.lnk');
    write('sub/desktop.ini');
    final look = await lookAtFolder(world, rules: rules);
    expect(look.leftOut, ['Factorio.lnk', 'sub/desktop.ini']);
    expect(look.files.single.path, 'level.dat');
    await pack();
    final file = target().openSync();
    addTearDown(file.closeSync);
    expect(
      SaveArchive.read(
        file,
        const SaveLimits(),
      ).entries.map((entry) => entry.parts.join('/')),
      // The folder that the shortcut was in stays.
      ['level.dat', 'sub'],
    );
  });

  test('links are not followed, and one that leads out stops it', () async {
    write('level.dat');
    Link(p.join(world, 'newest')).createSync('level.dat');
    expect((await lookAtFolder(world, rules: rules)).leftOut, ['newest']);
    File(p.join(home.path, 'diary.txt')).writeAsStringSync('mine');
    write('sub/x');
    Link(p.join(world, 'sub', 'out')).createSync('../../../diary.txt');
    await expectLater(pack(), refuses(SaveProblem.leadsElsewhere, 'sub/out'));
    expect(target().existsSync(), isFalse);
  });

  test('a folder that is a link counts as where it leads', () async {
    final keys = Directory(p.join(home.path, '.ssh'))..createSync();
    final link = p.join(home.path, 'games', 'link');
    Link(link).createSync(keys.path);
    await expectLater(
      lookAtFolder(link, rules: rules),
      throwsA(isA<SaveFolderException>()),
    );
  });

  test('a folder that is not for a world sends nothing', () async {
    write('level.dat');
    for (final folder in [home.path, p.join(home.path, 'games', 'gone')]) {
      await expectLater(
        lookAtFolder(folder, rules: rules),
        throwsA(isA<SaveFolderException>()),
      );
    }
    // Someone's home folder from another computer.
    write('backup/.ssh/id');
    await expectLater(pack(), throwsA(isA<SaveFolderException>()));
  });

  test('names that not every computer can hold are named', () async {
    write('con.txt');
    await expectLater(pack(), refuses(SaveProblem.badName, 'con.txt'));
    at('con.txt').deleteSync();
    write('a.txt');
    write('A.txt');
    await expectLater(pack(), refuses(SaveProblem.badName, anything));
  });

  test('more than others could unpack is not sent', () async {
    write('a', 'x' * 20);
    write('b', 'x' * 20);
    await expectLater(
      pack(const SaveLimits(oneFile: 10)),
      refuses(SaveProblem.tooLarge, 'a'),
    );
    await expectLater(
      pack(const SaveLimits(all: 30)),
      refuses(SaveProblem.tooLarge, null),
    );
    await expectLater(
      pack(const SaveLimits(files: 1)),
      refuses(SaveProblem.tooLarge, null),
    );
    // Two lines of 46 bytes, each with a name of one letter.
    await pack(const SaveLimits(names: 94));
    await expectLater(
      pack(const SaveLimits(names: 93)),
      refuses(SaveProblem.tooLarge, null),
    );
  });

  test('a file that changed meanwhile stops it', () async {
    write('level.dat');
    final look = await lookAtFolder(world, rules: rules);
    write('level.dat', 'more than before');
    expect((await lookAtFolder(world, rules: rules)).print, isNot(look.print));
    await expectLater(
      packSave(
        world,
        target(),
        rules: rules,
        afterwards: () => File(p.join(world, 'new')).writeAsStringSync('x'),
      ),
      throwsA(isA<FolderBusy>()),
    );
    expect(target().existsSync(), isFalse);
  });

  test('an empty folder is no save', () async {
    await expectLater(pack(), throwsA(isA<EmptyFolder>()));
  });

  test('the files of a save can be listed without unpacking them', () async {
    write('small', 'x');
    write('sub/large', 'x' * 100);
    await pack();
    final files = await filesOfSave(target());
    expect(files.map((file) => (file.path, file.size)), [
      ('sub/large', 100),
      ('small', 1),
    ]);
  });
}
