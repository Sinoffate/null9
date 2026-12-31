import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/shared_saves/folder_rules.dart';
import 'package:null9/shared_saves/save_archive.dart';
import 'package:null9/shared_saves/save_exception.dart';
import 'package:null9/shared_saves/unpack_save.dart';
import 'package:path/path.dart' as p;

import 'zip_files.dart';

void main() {
  late Directory temporary;
  late Directory saves;
  late Directory world;
  late Directory aside;
  late FolderRules rules;
  final now = DateTime(2026, 12, 31, 9, 5, 7);

  setUp(() {
    temporary = Directory.systemTemp.createTempSync('null9-test');
    // Windows can give the short form of it.
    saves = Directory(p.join(temporary.resolveSymbolicLinksSync(), 'saves'))
      ..createSync();
    world = Directory(p.join(saves.path, 'winter'));
    aside = Directory(p.join(saves.path, 'Put aside by Null9'));
    rules = FolderRules.ofThisComputer(own: const []);
  });
  tearDown(() => temporary.deleteSync(recursive: true));

  File save(List<ZipEntry> entries) =>
      File(p.join(temporary.path, 'save.zip'))..writeAsBytesSync(zip(entries));

  Future<void> unpack(
    List<ZipEntry> entries, {
    Directory? into,
    DateTime? at,
    SaveLimits limits = const SaveLimits(),
  }) => unpackSave(
    save(entries),
    (into ?? world).path,
    rules: rules,
    limits: limits,
    now: at ?? now,
  );

  void writeWorld(String text) => File(p.join(world.path, 'level.dat'))
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  /// Every file and folder below [folder], with what is in the files.
  Map<String, String?> all(Directory folder) => {
    for (final found in folder.listSync(recursive: true, followLinks: false))
      p.split(p.relative(found.path, from: folder.path)).join('/'):
          found is File ? found.readAsStringSync() : null,
  };

  Matcher refusedAs(SaveProblem problem) => throwsA(
    isA<SaveRefused>().having((refused) => refused.problem, 'problem', problem),
  );

  test('unpacks into a folder that is not there yet', () async {
    await unpack([
      ZipEntry('level.dat'),
      ZipEntry('region/deep/r.0.mca'),
      ZipEntry.folder('empty/'),
    ]);
    expect(all(saves), {
      'winter': null,
      'winter/level.dat': 'what is in level.dat',
      'winter/region': null,
      'winter/region/deep': null,
      'winter/region/deep/r.0.mca': 'what is in region/deep/r.0.mca',
      'winter/empty': null,
    });
  });

  test('puts nothing aside when the folder was empty', () async {
    world.createSync();
    await unpack([ZipEntry('level.dat')]);
    expect(all(saves).keys, ['winter', 'winter/level.dat']);
  });

  test('puts aside all that was in the folder', () async {
    writeWorld('mine');
    File(p.join(world.path, 'notes.txt')).writeAsStringSync('also mine');
    await unpack([ZipEntry('level.dat')]);
    expect(all(world), {'level.dat': 'what is in level.dat'});
    expect(all(aside), {
      'winter 2026-12-31 09.05.07': null,
      'winter 2026-12-31 09.05.07/level.dat': 'mine',
      'winter 2026-12-31 09.05.07/notes.txt': 'also mine',
    });
  });

  test(
    'keeps the last 3 that it put aside, and what others put there',
    () async {
      for (final other in [
        'summer 2026-01-01 00.00.00',
        'winter, the best one',
      ]) {
        Directory(p.join(aside.path, other)).createSync(recursive: true);
      }
      for (var minute = 0; minute < 5; minute++) {
        writeWorld('$minute');
        await unpack([ZipEntry('new')], at: DateTime(2026, 12, 31, 10, minute));
      }
      expect(aside.listSync().map((found) => p.basename(found.path)).toSet(), {
        'summer 2026-01-01 00.00.00',
        'winter, the best one',
        'winter 2026-12-31 10.02.00',
        'winter 2026-12-31 10.03.00',
        'winter 2026-12-31 10.04.00',
      });
    },
  );

  test(
    'never deletes what it just put aside, whatever the clock says',
    () async {
      for (var day = 1; day <= 3; day++) {
        Directory(p.join(aside.path, 'winter 2030-01-0$day 00.00.00'))
            .createSync(recursive: true);
      }
      writeWorld('mine');
      await unpack([ZipEntry('new')]);
      expect(all(aside)['winter 2026-12-31 09.05.07/level.dat'], 'mine');
      expect(aside.listSync(), hasLength(3));
    },
  );

  test('puts aside twice in one second', () async {
    writeWorld('first');
    await unpack([ZipEntry('level.dat')]);
    await unpack([ZipEntry('level.dat')]);
    expect(aside.listSync(), hasLength(2));
  });

  test('changes nothing when it refuses a save', () async {
    writeWorld('mine');
    final before = all(saves);
    for (final (entries, problem) in [
      ([ZipEntry('good'), ZipEntry('../evil.txt')], SaveProblem.leadsElsewhere),
      (
        [ZipEntry('good'), ZipEntry('link', attributes: 0xA1FF0000)],
        SaveProblem.leadsElsewhere,
      ),
      (
        [ZipEntry('good'), ZipEntry('region/Winter.LNK')],
        SaveProblem.actsByItself,
      ),
      // Only found while unpacking.
      ([ZipEntry('good'), ZipEntry('bad', crc: 1)], SaveProblem.damaged),
      ([ZipEntry('good'), ZipEntry('bad', size: 2)], SaveProblem.damaged),
    ]) {
      await expectLater(unpack(entries), refusedAs(problem));
      expect(all(saves), before);
    }
    await expectLater(
      unpack([ZipEntry('a')], limits: const SaveLimits(all: 3)),
      refusedAs(SaveProblem.tooLarge),
    );
    expect(all(saves), before);
    expect(temporary.listSync(), hasLength(2));
  });

  test('changes nothing when the save can not be read', () async {
    writeWorld('mine');
    await expectLater(
      unpackSave(
        File(p.join(temporary.path, 'none.zip')),
        world.path,
        rules: rules,
        now: now,
      ),
      throwsA(isA<FileSystemException>()),
    );
    expect(all(saves), {'winter': null, 'winter/level.dat': 'mine'});
  });

  test(
    'refuses a folder that the rules forbid, before it reads the save',
    () async {
      final home =
          Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME']!;
      for (final folder in [home, p.rootPrefix(p.absolute(home)), 'winter']) {
        await expectLater(
          unpack([ZipEntry('../evil')], into: Directory(folder)),
          throwsA(isA<SaveFolderException>()),
        );
      }
    },
  );

  test('refuses a file in the place of the folder', () async {
    File(world.path).writeAsStringSync('mine');
    await expectLater(
      unpack([ZipEntry('a')]),
      throwsA(isA<SaveFolderException>()),
    );
    expect(File(world.path).readAsStringSync(), 'mine');
  });

  test('refuses when the folder around it is not there', () async {
    await expectLater(
      unpack([ZipEntry('a')], into: Directory(p.join(saves.path, 'no', 'no'))),
      throwsA(isA<SaveFolderException>()),
    );
    expect(saves.listSync(), isEmpty);
  });

  group('with links', () {
    test('looks at where a link leads before it takes a folder', () async {
      final home =
          Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME']!;
      final link = Link(p.join(saves.path, 'home'))..createSync(home);
      await expectLater(
        unpack([ZipEntry('a')], into: Directory(link.path)),
        throwsA(isA<SaveFolderException>()),
      );
      await expectLater(
        unpack([ZipEntry('a')], into: Directory(p.join(link.path, '.ssh'))),
        throwsA(isA<SaveFolderException>()),
      );
    });

    test('keeps a link that the person made to their world', () async {
      writeWorld('mine');
      final link = Link(p.join(temporary.path, 'link'))..createSync(world.path);
      await unpack([ZipEntry('level.dat')], into: Directory(link.path));
      expect(link.targetSync(), world.path);
      expect(all(world), {'level.dat': 'what is in level.dat'});
      expect(all(aside)['winter 2026-12-31 09.05.07/level.dat'], 'mine');
    });

    test('puts a link in the old world aside, and nothing behind it', () async {
      final other = Directory(p.join(temporary.path, 'other'))..createSync();
      File(p.join(other.path, 'kept')).writeAsStringSync('mine');
      writeWorld('mine');
      Link(p.join(world.path, 'link')).createSync(other.path);
      for (var minute = 0; minute < 5; minute++) {
        await unpack([
          ZipEntry('link/new'),
        ], at: DateTime(2026, 12, 31, 10, minute));
      }
      expect(all(other), {'kept': 'mine'});
      expect(all(world).keys, containsAll(['link/new']));
    });

    test('puts nothing aside through a link', () async {
      final other = Directory(p.join(temporary.path, 'other'))..createSync();
      Link(aside.path).createSync(other.path);
      writeWorld('mine');
      await expectLater(
        unpack([ZipEntry('a')]),
        throwsA(isA<SaveFolderException>()),
      );
      expect(other.listSync(), isEmpty);
      expect(all(world), {'level.dat': 'mine'});
    });
  });

  test('writes nothing through a link that appears meanwhile', () {
    final other = Directory(p.join(temporary.path, 'other'))..createSync();
    world.createSync();
    Link(p.join(world.path, 'region')).createSync(other.path);
    final open = save([ZipEntry('region/a')]).openSync();
    addTearDown(open.closeSync);
    final archive = SaveArchive.read(open, const SaveLimits());
    expect(writeSave(archive, world), refusedAs(SaveProblem.leadsElsewhere));
    expect(other.listSync(), isEmpty);
  });

  test('never writes over a file that is there', () {
    world.createSync();
    writeWorld('mine');
    final open = save([ZipEntry('level.dat')]).openSync();
    addTearDown(open.closeSync);
    final archive = SaveArchive.read(open, const SaveLimits());
    expect(writeSave(archive, world), throwsA(isA<FileSystemException>()));
    expect(all(world), {'level.dat': 'mine'});
  });

  test('puts the old folder back when the new one can not take its place', () {
    writeWorld('mine');
    final fresh = Directory(p.join(aside.path, 'gone'));
    aside.createSync();
    expect(
      () => swapFolders(fresh, world, Directory(p.join(aside.path, 'old'))),
      throwsA(isA<FileSystemException>()),
    );
    expect(all(world), {'level.dat': 'mine'});
    expect(aside.listSync(), isEmpty);
  });

  test('removes what a stopped app left behind a day ago', () async {
    final left = Directory(p.join(aside.path, 'Unpacking old'))
      ..createSync(recursive: true);
    // Another world could be on its way right now.
    await unpack([ZipEntry('a')], at: DateTime.now());
    expect(left.existsSync(), isTrue);
    await unpack([
      ZipEntry('a'),
    ], at: DateTime.now().add(const Duration(days: 2)));
    expect(left.existsSync(), isFalse);
  });

  test('lets other programs of this computer read the world', () async {
    final usual = Directory(p.join(temporary.path, 'usual'))..createSync();
    await unpack([ZipEntry('a')]);
    expect(world.statSync().mode, usual.statSync().mode);
  }, testOn: 'linux');

  test('finds what was put aside last', () async {
    expect(lastPutAside(world.path), isNull);
    writeWorld('old');
    await unpack([ZipEntry('a')], at: DateTime(2026, 12, 30));
    writeWorld('newer');
    await unpack([ZipEntry('a')]);
    // As if the power went before the new one took its place.
    world.deleteSync(recursive: true);
    final last = p.join(aside.path, 'winter 2026-12-31 09.05.07');
    expect(lastPutAside(world.path), last);
    expect(File(p.join(last, 'level.dat')).readAsStringSync(), 'newer');
  });

  test('gives no file the right to run', () async {
    await unpack([ZipEntry('run.sh', attributes: 0x81FF0000)]);
    expect(File(p.join(world.path, 'run.sh')).statSync().mode & 0x49, 0);
  }, testOn: 'linux');

  test('marks files as from someone else', () async {
    await unpack([ZipEntry('run.bat')]);
    expect(
      File('${p.join(world.path, 'run.bat')}:Zone.Identifier')
          .readAsStringSync(),
      contains('ZoneId=3'),
    );
  }, testOn: 'windows');
}
