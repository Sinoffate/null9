import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/shared_saves/save_archive.dart';
import 'package:null9/shared_saves/save_exception.dart';

import 'zip_files.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('null9-test'));
  tearDown(() => folder.deleteSync(recursive: true));

  /// Opens the zip and reads all of it, as unpacking does.
  Map<String, List<int>> read(
    List<int> bytes, [
    SaveLimits limits = const SaveLimits(),
  ]) {
    final file = File('${folder.path}/save.zip')..writeAsBytesSync(bytes);
    final open = file.openSync();
    try {
      final archive = SaveArchive.read(open, limits);
      return {
        for (final entry in archive.entries)
          entry.parts.join('/'): [
            for (final piece in archive.contentOf(entry)) ...piece,
          ],
      };
    } finally {
      open.closeSync();
    }
  }

  SaveProblem? problemOf(
    List<int> bytes, [
    SaveLimits limits = const SaveLimits(),
  ]) {
    try {
      read(bytes, limits);
      return null;
    } on SaveRefused catch (refused) {
      return refused.problem;
    }
  }

  test('reads packed and unpacked files, empty ones and folders', () {
    final random = Random(1);
    final large = [for (var i = 0; i < 300000; i++) random.nextInt(9)];
    final files = read(
      zip([
        ZipEntry('level.dat', data: utf8.encode('winter')),
        ZipEntry.folder('region/'),
        ZipEntry('region/large', data: large),
        ZipEntry('region/plain', data: large, method: 0),
        ZipEntry('empty', data: []),
        ZipEntry('Größe', data: [1]),
      ]),
    );
    expect(utf8.decode(files['level.dat']!), 'winter');
    expect(files['region/large'], large);
    expect(files['region/plain'], large);
    expect(files['empty'], isEmpty);
    expect(files.keys, containsAll(['region', 'Größe']));
  });

  test('reads what another program packed', () {
    // Python's zipfile: writestr("level.dat", b"winter" * 9), then writestr("a/b", b"x").
    final files = read(
      base64.decode(
        File('test/shared_saves/python.zip.txt').readAsStringSync().trim(),
      ),
    );
    expect(files, {
      'level.dat': utf8.encode('winter' * 9),
      'a/b': utf8.encode('x'),
    });
  });

  test('refuses links and special files', () {
    for (final kind in [
      0xA000, // A link.
      0x6000, // A drive.
      0x2000, // A device.
      0x1000, // A pipe.
      0xC000, // A socket.
    ]) {
      expect(
        problemOf(zip([ZipEntry('a', attributes: (kind | 0x1FF) << 16)])),
        SaveProblem.leadsElsewhere,
        reason: kind.toRadixString(16),
      );
    }
    // Windows' own mark for a link, and for a device.
    for (final mark in [0x400, 0x40]) {
      expect(
        problemOf(zip([ZipEntry('a', attributes: mark)])),
        SaveProblem.leadsElsewhere,
      );
    }
    expect(
      problemOf(zip([ZipEntry('a', attributes: 0x81ED0000 | 0x20)])),
      null,
    );
  });

  test('refuses a folder that says it is a file, and the reverse', () {
    expect(
      problemOf(zip([ZipEntry('a/', attributes: 0x81ED0000, data: [])])),
      SaveProblem.leadsElsewhere,
    );
    expect(
      problemOf(zip([ZipEntry('a', attributes: 0x41ED0000)])),
      SaveProblem.leadsElsewhere,
    );
    expect(
      problemOf(
        zip([
          ZipEntry('a/', data: [1]),
        ]),
      ),
      SaveProblem.damaged,
    );
  });

  test(
    'refuses names that lead elsewhere, also when only one place says so',
    () {
      expect(
        problemOf(zip([ZipEntry('good'), ZipEntry('../evil')])),
        SaveProblem.leadsElsewhere,
      );
      expect(
        problemOf(zip([ZipEntry('good', localName: '../evil')])),
        SaveProblem.damaged,
      );
    },
  );

  test('refuses two files that a computer would write into one', () {
    for (final (one, other) in [
      ('a.txt', 'a.txt'),
      ('a.txt', 'A.TXT'),
      ('World/a', 'world/b'),
      ('a', 'a/b'),
      ('a/b', 'a'),
      ('é', 'É'),
    ]) {
      expect(
        problemOf(zip([ZipEntry(one), ZipEntry(other)])),
        SaveProblem.badName,
        reason: '$one, $other',
      );
    }
  });

  test('refuses names that are not text', () {
    expect(
      problemOf(
        zip([
          ZipEntry('a', nameBytes: [0x61, 0xFF]),
        ]),
      ),
      SaveProblem.badName,
    );
    // Without the mark for UTF-8, each program reads another name.
    expect(problemOf(zip([ZipEntry('ä', flags: 0)])), SaveProblem.badName);
  });

  test('refuses too many files, and counts folders that are only in names', () {
    const limits = SaveLimits(files: 3);
    expect(
      problemOf(zip([for (var i = 0; i < 3; i++) ZipEntry('$i')]), limits),
      null,
    );
    expect(
      problemOf(zip([for (var i = 0; i < 4; i++) ZipEntry('$i')]), limits),
      SaveProblem.tooLarge,
    );
    expect(problemOf(zip([ZipEntry('a/b/c/d')]), limits), SaveProblem.tooLarge);
  });

  test('refuses files that are too large, alone or together', () {
    const limits = SaveLimits(oneFile: 10, all: 15);
    ZipEntry of(String name, int size) =>
        ZipEntry(name, data: List.filled(size, 1), method: 0);
    expect(problemOf(zip([of('a', 10), of('b', 5)]), limits), null);
    expect(problemOf(zip([of('a', 11)]), limits), SaveProblem.tooLarge);
    expect(
      problemOf(zip([of('a', 8), of('b', 8)]), limits),
      SaveProblem.tooLarge,
    );
  });

  test('refuses what was packed too far', () {
    const limits = SaveLimits(packedFrom: 100000, packedTimes: 100);
    expect(
      problemOf(zip([ZipEntry('a', data: List.filled(100000, 0))]), limits),
      null,
    );
    expect(
      problemOf(zip([ZipEntry('a', data: List.filled(200000, 0))]), limits),
      SaveProblem.tooLarge,
    );
  });

  test('stops where a file says it ends, whatever is packed in it', () {
    final bomb = ZLibEncoder(raw: true).convert(List.filled(50000000, 0));
    final file = File('${folder.path}/save.zip')
      ..writeAsBytesSync(
        zip([
          ZipEntry('a', data: [0, 0], packed: bomb),
        ]),
      );
    final open = file.openSync();
    var got = 0;
    try {
      final archive = SaveArchive.read(open, const SaveLimits());
      expect(
        () {
          for (final piece in archive.contentOf(archive.entries.single)) {
            got += piece.length;
          }
        },
        throwsA(
          isA<SaveRefused>().having(
            (refused) => refused.problem,
            'problem',
            SaveProblem.damaged,
          ),
        ),
      );
    } finally {
      open.closeSync();
    }
    expect(got, lessThanOrEqualTo(2));
  });

  test('refuses sizes that are not so', () {
    for (final entry in [
      ZipEntry('a', data: [1, 2, 3], size: 2),
      ZipEntry('a', data: [1, 2, 3], size: 4),
      ZipEntry('a', data: [1, 2, 3], localSize: 2),
      ZipEntry('a', data: [1, 2, 3], method: 0, size: 2),
      ZipEntry('a', data: [1, 2, 3], method: 0, packedSize: 2, size: 2),
      ZipEntry('a', data: [1, 2, 3], packedSize: 3),
    ]) {
      expect(problemOf(zip([entry])), SaveProblem.damaged);
    }
  });

  test('refuses a file that changed', () {
    for (final method in [0, 8]) {
      expect(
        problemOf(zip([ZipEntry('a', method: method, crc: 5)])),
        SaveProblem.damaged,
      );
    }
    expect(
      problemOf(
        zip([
          ZipEntry('a', packed: [0xFF, 0xFF, 0xFF, 0xFF]),
        ]),
      ),
      SaveProblem.damaged,
    );
  });

  test('refuses files that share their place, or hide something', () {
    expect(
      problemOf(zip([ZipEntry('a'), ZipEntry('b', localName: 'a', offset: 0)])),
      SaveProblem.damaged,
    );
    final entry = ZipEntry('a');
    expect(problemOf(zip([entry], before: [1])), SaveProblem.damaged);
    expect(problemOf(zip([entry], beforeDirectory: [1])), SaveProblem.damaged);
    expect(problemOf(zip([entry], after: [1])), SaveProblem.damaged);
    expect(
      problemOf([
        ...zip([entry]),
        1,
      ]),
      SaveProblem.damaged,
    );
    expect(
      problemOf(
        zip([
          ZipEntry('a', extra: [1, 0, 0, 0]),
        ]),
      ),
      SaveProblem.damaged,
    );
    for (final count in [0, 2]) {
      expect(problemOf(zip([entry], count: count)), SaveProblem.damaged);
    }
  });

  test('refuses other ways to pack, and files with a password', () {
    expect(problemOf(zip([ZipEntry('a', method: 12)])), SaveProblem.damaged);
    expect(problemOf(zip([ZipEntry('a', flags: 1)])), SaveProblem.damaged);
    // The size would only come after the file.
    expect(problemOf(zip([ZipEntry('a', flags: 8)])), SaveProblem.damaged);
  });

  test('refuses what is no zip, and a save without files', () {
    expect(problemOf([]), SaveProblem.damaged);
    expect(problemOf(List.filled(500, 7)), SaveProblem.damaged);
    expect(problemOf(zip([])), SaveProblem.damaged);
  });

  test('never fails in another way, whatever is broken in it', () {
    final good = zip([
      ZipEntry('level.dat', data: List.generate(300, (i) => i % 7)),
      ZipEntry.folder('a/'),
      ZipEntry('a/b', method: 0),
    ]);
    // A cut at every place.
    for (var length = 0; length < good.length; length++) {
      expect(problemOf(good.sublist(0, length)), isNotNull);
    }
    final random = Random(9);
    for (var round = 0; round < 4000; round++) {
      final broken = [...good];
      for (var i = random.nextInt(3); i >= 0; i--) {
        broken[random.nextInt(broken.length)] = random.nextInt(256);
      }
      // Anything but a SaveRefused would end the test.
      problemOf(broken);
    }
  });
}
