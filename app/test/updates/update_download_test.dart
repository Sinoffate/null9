import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/updates/release.dart';
import 'package:null9/updates/update_download.dart';
import 'package:null9/updates/update_file.dart';

const _file = 'null9-linux-x64.tar.gz';
const _installed = AppVersion(0, 2, 0);
AppVersion _v(String text) => AppVersion.tryParse(text)!;

void main() {
  late HttpServer server;
  late Directory home;

  /// Path to content. A path to a [String] sends the app on to that address.
  late Map<String, Object> pages;
  late List<String> asked;

  /// Keys that this app knows. A signature is the key and the list's hash.
  late Set<String> knownKeys;
  var stalls = false;

  setUp(() async {
    pages = {};
    asked = [];
    knownKeys = {'main', 'backup'};
    stalls = false;
    home = await Directory.systemTemp.createTemp('null9-test-');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      asked.add(request.uri.path);
      final page = pages[request.uri.path];
      final response = request.response;
      if (page is String) {
        response
          ..statusCode = HttpStatus.found
          ..headers.set('location', page);
      } else if (page is List<int>) {
        response.contentLength = -1;
        response.add(stalls && page.length > 10000 ? page.sublist(0, 9) : page);
        if (stalls && page.length > 10000) {
          await response.flush();
          return;
        }
      } else {
        response.statusCode = HttpStatus.notFound;
      }
      await response.close();
    });
  });
  tearDown(() async {
    await server.close(force: true);
    await home.delete(recursive: true);
  });

  final content = [
    for (var i = 0, random = Random(1); i < 200000; i++) random.nextInt(256),
  ];

  /// Puts a release on the server, right in every way unless told otherwise.
  void publish(
    String version, {
    String key = 'main',
    String? listed,
    int? size,
    List<int>? file,
  }) {
    final list = utf8.encode(
      jsonEncode({
        'format': 1,
        'version': listed ?? version,
        'files': [
          {
            'system': 'linux-x64',
            'name': _file,
            'size': size ?? content.length,
            'sha256': '${sha256.convert(content)}',
          },
        ],
      }),
    );
    pages['/$version/null9-update.json'] = list;
    pages['/$version/null9-update.json.minisig'] = utf8.encode(
      '$key ${sha256.convert(list)}',
    );
    pages['/$version/$_file'] = file ?? content;
  }

  UpdateDownload download({
    Uri? from,
    UpdateSystem system = UpdateSystem.linux,
  }) => UpdateDownload(
    system: system,
    folder: () async => home,
    downloads: from ?? Uri.parse('http://127.0.0.1:${server.port}/'),
    stall: const Duration(milliseconds: 400),
    isSigned: ({required list, required signature, required isTest}) async =>
        (isTest ? {'test'} : knownKeys).any(
          (key) => signature == '$key ${sha256.convert(list)}',
        ),
  );

  Future<CheckedUpdate> fetch(
    List<String> releases, {
    void Function(double)? onProgress,
  }) => download().fetch(
    [for (final version in releases) _v(version)],
    installed: _installed,
    onProgress: onProgress,
  );

  Future<void> expectRefused(Future<Object> fetching, String why) async {
    await expectLater(
      fetching,
      throwsA(
        isA<UpdateException>().having((e) => e.message, 'why', contains(why)),
      ),
    );
    expect(home.listSync(), isEmpty, reason: 'nothing may be left');
  }

  group('on a phone with a 64-bit ARM processor', () {
    const small = 'null9-android-arm64.apk', large = 'null9-android.apk';
    final other = content.sublist(1000);

    /// A release with the large file, and with the small one if it has [content].
    void publishPhone({bool hasSmall = true}) {
      final files = {'android': (large, other)};
      if (hasSmall) files['android-arm64'] = (small, content);
      final list = utf8.encode(
        jsonEncode({
          'format': 1,
          'version': '0.3.0',
          'files': [
            for (final MapEntry(:key, value: (name, bytes)) in files.entries)
              {
                'system': key,
                'name': name,
                'size': bytes.length,
                'sha256': '${sha256.convert(bytes)}',
              },
          ],
        }),
      );
      pages['/0.3.0/null9-update.json'] = list;
      pages['/0.3.0/null9-update.json.minisig'] = utf8.encode(
        'main ${sha256.convert(list)}',
      );
      for (final (name, bytes) in files.values) {
        pages['/0.3.0/$name'] = bytes;
      }
    }

    Future<CheckedUpdate> fetch() =>
        download(system: UpdateSystem.androidArm64)
            .fetch([_v('0.3.0')], installed: _installed);

    test('fetches only the small file', () async {
      publishPhone();
      final update = await fetch();
      expect(update.file.path, endsWith('/$small'));
      expect([await for (final part in update.read()) ...part], content);
      expect(asked, isNot(contains('/0.3.0/$large')));
      await update.delete();
    });

    test('fetches the large file of a release without a small one', () async {
      publishPhone(hasSmall: false);
      final update = await fetch();
      expect(update.file.path, endsWith('/$large'));
      expect([await for (final part in update.read()) ...part], other);
      await update.delete();
    });

    test(
      'never goes on to the large file when the small one is wrong',
      () async {
        publishPhone();
        pages['/0.3.0/$small'] = [...content]..[5] ^= 1;
        await expectRefused(fetch(), 'not the one that was signed');
        pages.remove('/0.3.0/$small');
        await expectRefused(fetch(), '');
        expect(asked, isNot(contains('/0.3.0/$large')));
      },
    );
  }, skip: Platform.isWindows);

  test('fetches the newest release and hands over the same file', () async {
    publish('0.3.0');
    publish('0.10.0');
    final steps = <double>[];
    final update = await fetch(['0.3.0', '0.10.0'], onProgress: steps.add);
    expect(update.version, _v('0.10.0'));
    expect(steps.last, 1);
    expect([await for (final part in update.read()) ...part], content);
    expect(asked.where((path) => path.startsWith('/0.3.0/')), isEmpty);
    // The folder is the person's own.
    expect(update.file.parent.statSync().mode & 0x3F, 0);
    // Another file under the same name changes nothing.
    final swapped = File('${home.path}/swap')..writeAsStringSync('bad');
    swapped.renameSync(update.file.path);
    expect([await for (final part in update.read()) ...part], content);
    await update.delete();
    expect(home.listSync(), isEmpty);
  }, testOn: '!windows');

  test('never takes the installed version or an older one', () async {
    publish('0.2.0');
    publish('0.1.0');
    await expectRefused(fetch(['0.2.0', '0.1.0']), 'No newer version');
    expect(asked, isEmpty);
  });

  test('refuses an older signed list under a newer version', () async {
    publish('0.9.0', listed: '0.1.0');
    await expectRefused(fetch(['0.9.0']), 'signature');
  });

  test('refuses a release that is not signed with a known key', () async {
    publish('0.3.0', key: 'stranger');
    publish('0.4.0');
    pages.remove('/0.4.0/null9-update.json.minisig');
    publish('0.5.0');
    pages['/0.5.0/null9-update.json'] = utf8.encode('{}');
    await expectRefused(fetch(['0.5.0', '0.4.0', '0.3.0']), 'signature');
    expect(asked.where((path) => path.endsWith(_file)), isEmpty);
  });

  test('takes each kind of version only with the key for its kind', () async {
    publish('0.3.0-test.2', key: 'test');
    final update = await fetch(['0.3.0-test.2']);
    expect(update.version, _v('0.3.0-test.2'));
    await update.delete();
    // Whoever has the test key, which GitHub holds, can't make a stable version.
    publish('0.3.0', key: 'test');
    await expectRefused(fetch(['0.3.0']), 'signature');
    for (final key in ['main', 'backup']) {
      publish('0.3.0-test.3', key: key);
      await expectRefused(fetch(['0.3.0-test.3']), 'signature');
    }
    // Nor pass one kind off as the other.
    publish('0.3.0', key: 'test', listed: '0.3.0-test.2');
    await expectRefused(fetch(['0.3.0']), 'signature');
    publish('0.3.0-test.4', key: 'test', listed: '0.3.0');
    await expectRefused(fetch(['0.3.0-test.4']), 'signature');
  });

  test('goes back only from a test version, and only so far', () async {
    for (final version in ['0.2.0', '0.3.0', '0.3.1']) {
      publish(version);
    }
    publish('0.4.0-test.1', key: 'test');
    Future<CheckedUpdate> goBack(
      List<String> releases, {
      String installed = '0.4.0-test.2',
    }) => download().fetch(
      [for (final version in releases) _v(version)],
      installed: _v(installed),
      backTo: _v('0.3.0'),
    );
    final update = await goBack(['0.4.0-test.1', '0.3.1', '0.3.0', '0.2.0']);
    expect(update.version, _v('0.3.1'));
    await update.delete();
    await expectRefused(goBack(['0.4.0-test.1', '0.2.0']), 'No newer version');
    await expectRefused(
      goBack(['0.3.1', '0.3.0'], installed: '0.4.0'),
      'No newer version',
    );
  });

  test('gets past a replaced key, even after skipping a release', () async {
    // 0.3.0 brought the new keys, and an app from before knows only the old.
    publish('0.3.0', key: 'backup');
    publish('0.4.0', key: 'new main');
    final first = await fetch(['0.4.0', '0.3.0']);
    expect(first.version, _v('0.3.0'));
    await first.delete();
    knownKeys = {'new main', 'new backup'};
    final second = await download().fetch([
      _v('0.4.0'),
      _v('0.3.0'),
    ], installed: _v('0.3.0'));
    expect(second.version, _v('0.4.0'));
    await second.delete();
  });

  test('deletes a file with another content or size', () async {
    final other = [...content]..[5] ^= 1;
    for (final file in [
      other,
      content.sublist(1),
      [...content, 0],
      <int>[],
    ]) {
      publish('0.3.0', file: file);
      await expectRefused(fetch(['0.3.0']), 'not the one that was signed');
    }
    publish('0.3.0', size: content.length - 1);
    await expectRefused(fetch(['0.3.0']), 'not the one that was signed');
  });

  test('goes only to known addresses', () async {
    publish('0.3.0');
    pages['/files/here'] = content;
    pages['/0.3.0/$_file'] = '/files/here';
    await (await fetch(['0.3.0'])).delete();
    for (final elsewhere in [
      'http://localhost:${server.port}/files/here',
      'https://127.0.0.1:${server.port}/files/here',
      'file:///etc/passwd',
      '/0.3.0/$_file',
    ]) {
      pages['/0.3.0/$_file'] = elsewhere;
      await expectRefused(fetch(['0.3.0']), 'Check your connection');
    }
  });

  test('gives up when the file stops coming', () async {
    publish('0.3.0');
    stalls = true;
    await expectRefused(fetch(['0.3.0']), 'Check your connection');
  });

  test('does not settle for less when a release cannot be reached', () async {
    publish('0.3.0');
    publish('0.4.0');
    pages['/0.4.0/null9-update.json'] = 'https://elsewhere.example/';
    await expectRefused(fetch(['0.4.0', '0.3.0']), 'Check your connection');
  });

  test('deletes only what an earlier start left', () async {
    publish('0.3.0');
    await fetch(['0.3.0']);
    File('${home.path}/other').writeAsStringSync('x');
    Directory('${home.path}/more').createSync();
    await download().cleanUp();
    expect(
      home.listSync().map(
        (entry) => entry.uri.pathSegments.lastWhere((p) => p.isNotEmpty),
      ),
      unorderedEquals(['other', 'more']),
    );
    // Windows would not let go of a file that this test still has open.
  }, testOn: '!windows');
}
