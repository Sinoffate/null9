@TestOn('linux')
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/updates/release.dart';
import 'package:null9/updates/update_download.dart';
import 'package:null9/updates/update_file.dart';
import 'package:null9/updates/update_installer.dart';

const _running = AppVersion(0, 2, 0);
const _fresh = AppVersion(0, 3, 0);

/// Uses the script that real archives carry.
void main() {
  late Directory home;
  late Directory base;
  late HttpServer server;
  late Map<String, String> environment;

  setUp(() async {
    home = await Directory.systemTemp.createTemp('null9-test-');
    base = Directory('${home.path}/data/null9')..createSync(recursive: true);
    // The script refuses root, which is who runs the tests in some containers.
    File('${home.path}/bin/id')
      ..createSync(recursive: true)
      ..writeAsStringSync('#!/bin/sh\necho 1000\n');
    Process.runSync('chmod', ['+x', '${home.path}/bin/id']);
    environment = {
      'HOME': home.path,
      'XDG_DATA_HOME': '${home.path}/data',
      'PATH': '${home.path}/bin:${Platform.environment['PATH']}',
    };
    for (final version in ['0.1.0', '0.2.0']) {
      File('${base.path}/$version/null9').createSync(recursive: true);
    }
    Link('${base.path}/current').createSync('0.2.0');
  });
  tearDown(() async {
    await server.close(force: true);
    await home.delete(recursive: true);
  });

  /// Archives an app that only notes that it was started, and downloads it.
  Future<CheckedUpdate> makeUpdate({
    String? script,
    String version = '0.3.0',
    UpdateSystem system = UpdateSystem.linux,
    bool isBroken = false,
  }) async {
    final app = '${home.path}/make/null9';
    void write(String name, String text) => File('$app/$name')
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
    write('null9', '#!/bin/sh\necho started > "${home.path}/started"\n');
    write('data/flutter_assets/version.json', '{"version":"$version"}');
    write('null9.svg', '<svg/>');
    write(
      'install.sh',
      script ?? File('../release/linux/install.sh').readAsStringSync(),
    );
    Process.runSync('chmod', ['+x', '$app/null9']);
    final archive = '${home.path}/archive';
    Process.runSync('tar', [
      system == UpdateSystem.linuxXz ? '-cJf' : '-czf',
      archive,
      '-C',
      '${home.path}/make',
      'null9',
    ]);
    final content = File(archive).readAsBytesSync();
    if (isBroken) content[content.length ~/ 2] ^= 255;
    final list = jsonEncode({
      'format': 1,
      'version': '0.3.0',
      'files': [
        {
          'system': system.id,
          'name': system.fileName,
          'size': content.length,
          'sha256': '${sha256.convert(content)}',
        },
      ],
    });
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(
      (request) => request.response
        ..add(
          request.uri.path.endsWith(system.fileName)
              ? content
              : utf8.encode(list),
        )
        ..close(),
    );
    return UpdateDownload(
      system: UpdateSystem.linuxXz,
      folder: () async => Directory('${home.path}/cache'),
      downloads: Uri.parse('http://127.0.0.1:${server.port}/'),
      isSigned: ({required list, required signature, required isTest}) async =>
          true,
    ).fetch([_fresh], installed: _running);
  }

  LinuxInstaller? find(String executable) => LinuxInstaller.find(
    _running,
    executable: executable,
    environment: environment,
  );

  test(
    'installs the new version, starts it and keeps the running one',
    () async {
      final update = await makeUpdate();
      final installer = find('${base.path}/current/null9')!;
      await installer.install(update);
      expect(Link('${base.path}/current').targetSync(), '0.3.0');
      expect(
        base.listSync(followLinks: false).map((e) => e.path.split('/').last),
        unorderedEquals(['current', '0.2.0', '0.3.0']),
      );
      final started = File('${home.path}/started');
      expect(started.existsSync(), isFalse);
      await installer.start(update);
      for (var n = 0; n < 50 && !started.existsSync(); n++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(started.existsSync(), isTrue);
    },
  );

  test('installs the smaller archive too', () async {
    final update = await makeUpdate(system: UpdateSystem.linuxXz);
    expect(update.file.path, endsWith('.tar.xz'));
    await find('${base.path}/0.2.0/null9')!.install(update);
    expect(Link('${base.path}/current').targetSync(), '0.3.0');
  });

  test('stops when a signed archive can not be unpacked', () async {
    final update = await makeUpdate(
      system: UpdateSystem.linuxXz,
      isBroken: true,
    );
    await expectLater(
      find('${base.path}/0.2.0/null9')!.install(update),
      throwsA(isA<UpdateException>()),
    );
    expect(Link('${base.path}/current').targetSync(), '0.2.0');
    expect(
      base.listSync(followLinks: false).map((e) => e.path.split('/').last),
      unorderedEquals(['current', '0.1.0', '0.2.0']),
    );
  });

  test('asks for the smaller archive only where xz can unpack it', () {
    final running = '${base.path}/0.2.0/null9';
    final bin = Directory('${home.path}/other')..createSync();
    environment['PATH'] = '/missing:${bin.path}';
    expect(find(running)!.system, UpdateSystem.linux);
    File('${bin.path}/xz').createSync();
    expect(find(running)!.system, UpdateSystem.linuxXz);
    environment.remove('PATH');
    expect(find(running)!.system, UpdateSystem.linux);
  });

  test('changes nothing when the script refuses, and says why', () async {
    final update = await makeUpdate(script: 'echo "No libsecret." >&2; exit 1');
    await expectLater(
      find('${base.path}/0.2.0/null9')!.install(update),
      throwsA(
        isA<UpdateException>().having((e) => e.message, 'why', 'No libsecret.'),
      ),
    );
    expect(Link('${base.path}/current').targetSync(), '0.2.0');
    expect(
      base.listSync(followLinks: false).map((e) => e.path.split('/').last),
      unorderedEquals(['current', '0.1.0', '0.2.0']),
    );
  });

  test('refuses an archive that holds another version', () async {
    final update = await makeUpdate(version: '0.4.0');
    await expectLater(
      find('${base.path}/0.2.0/null9')!.install(update),
      throwsA(isA<UpdateException>()),
    );
    expect(Link('${base.path}/current').targetSync(), '0.2.0');
    expect(
      base.listSync(followLinks: false).map((e) => e.path.split('/').last),
      unorderedEquals(['current', '0.1.0', '0.2.0']),
    );
  });

  test('leaves an app alone that something else installed', () async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final elsewhere = File('${home.path}/usr/bin/null9')
      ..createSync(recursive: true);
    expect(find(elsewhere.path), isNull);
    // Another version than this one says it is.
    expect(find('${base.path}/0.1.0/null9'), isNull);
    expect(find('${home.path}/missing'), isNull);
    expect(
      LinuxInstaller.find(
        _running,
        executable: elsewhere.path,
        environment: {},
      ),
      isNull,
    );
  });
}
