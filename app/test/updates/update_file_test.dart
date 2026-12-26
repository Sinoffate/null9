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
}
