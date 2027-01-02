import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:null9/updates/release.dart';
import 'package:null9/updates/update_file.dart';

void main() {
  const version = AppVersion(0, 3, 0);
  Map<String, Object?> file() => {
    'system': 'linux-x64',
    'name': 'null9-linux-x64.tar.gz',
    'size': 7,
    'sha256': 'ab' * 32,
  };
  UpdateFile parse(Object? json) => UpdateFile.parse(
    jsonEncode(json),
    version: version,
    system: UpdateSystem.linux,
  );
  Map<String, Object?> list(Object? files, {Object? version = '0.3.0'}) => {
    'format': 1,
    'version': version,
    'files': files,
  };

  test('finds the file for this system', () {
    final found = parse(
      list([
        {...file(), 'system': 'android', 'name': 'null9-android.apk'},
        file(),
      ]),
    );
    expect(found.size, 7);
    expect(found.sha256, 'ab' * 32);
    expect(found.version, version);
  });

  test('refuses a list for another release', () {
    for (final other in ['0.2.0', '0.4.0', 'v0.3.0', 3, null]) {
      expect(
        () => parse(list([file()], version: other)),
        throwsFormatException,
      );
    }
  });

  test('refuses anything it does not expect', () {
    for (final json in [
      [],
      {
        ...list([file()]),
        'format': 2,
      },
      list([]),
      list('text'),
      for (final change in <Map<String, Object?>>[
        {'name': '../../null9-linux-x64.tar.gz'},
        {'name': 'other.tar.gz'},
        {'system': 'windows-x64'},
        {'size': 0},
        {'size': -1},
        {'size': 1 << 40},
        {'size': '7'},
        {'sha256': 'AB' * 32},
        {'sha256': 'ab' * 31},
        {'sha256': null},
      ])
        list([
          {...file(), ...change},
        ]),
    ]) {
      expect(() => parse(json), throwsFormatException, reason: '$json');
    }
  });

  group('on a phone with a 64-bit ARM processor', () {
    Map<String, Object?> android(String kind, {int size = 7}) => {
      ...file(),
      'system': 'android$kind',
      'name': 'null9-android$kind.apk',
      'size': size,
    };
    UpdateFile parse(List<Object?> files) => UpdateFile.parse(
      jsonEncode(list(files)),
      version: version,
      system: UpdateSystem.androidArm64,
    );

    test('takes the small file, wherever it stands', () {
      for (final files in [
        [android('', size: 9), android('-arm64')],
        [android('-arm64'), android('', size: 9)],
      ]) {
        final found = parse(files);
        expect((found.system, found.size), (UpdateSystem.androidArm64, 7));
      }
    });

    test('takes the one for all phones from a list without a small one', () {
      final found = parse([file(), android('', size: 9)]);
      expect((found.system, found.size), (UpdateSystem.android, 9));
    });

    test('takes no other one when the entry of the small one is wrong', () {
      for (final change in <Map<String, Object?>>[
        {'name': 'null9-android.apk'},
        {'size': 0},
        {'size': null},
        {'sha256': 'ab'},
      ]) {
        final files = [
          {...android('-arm64'), ...change},
          android(''),
        ];
        expect(() => parse(files), throwsFormatException, reason: '$change');
      }
    });
  });

  group('on Linux with xz', () {
    final small = {
      ...file(),
      'system': 'linux-x64-xz',
      'name': 'null9-linux-x64.tar.xz',
      'size': 5,
    };
    UpdateFile parseXz(List<Object?> files) => UpdateFile.parse(
      jsonEncode(list(files)),
      version: version,
      system: UpdateSystem.linuxXz,
    );

    test('takes the smaller archive, or the other from an older list', () {
      final found = parseXz([file(), small]);
      expect((found.system, found.size), (UpdateSystem.linuxXz, 5));
      final older = parseXz([file()]);
      expect((older.system, older.size), (UpdateSystem.linux, 7));
    });

    test('takes no other one when the entry of the smaller one is wrong', () {
      for (final change in <Map<String, Object?>>[
        {'name': 'null9-linux-x64.tar.gz'},
        {'size': 0},
        {'sha256': 'ab'},
      ]) {
        expect(
          () => parseXz([
            {...small, ...change},
            file(),
          ]),
          throwsFormatException,
          reason: '$change',
        );
      }
    });

    test('an app that does not know it passes over it', () {
      final found = parse(list([small, file()]));
      expect((found.system, found.size), (UpdateSystem.linux, 7));
    });
  });

  test('other phones never take the small file', () {
    final small = {
      ...file(),
      'system': 'android-arm64',
      'name': 'null9-android-arm64.apk',
    };
    expect(
      () => UpdateFile.parse(
        jsonEncode(list([small])),
        version: version,
        system: UpdateSystem.android,
      ),
      throwsFormatException,
    );
  });
}
