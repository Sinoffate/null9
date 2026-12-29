// The rules are tested in call-keys/bridge. This tests that Dart can use them.
@TestOn('linux')
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/call/keys/frb_generated.dart';
import 'package:null9/call/keys/updates.dart';
import 'package:null9/updates/make_updater.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  File data(String name) => File('../call-keys/bridge/testdata/$name');

  setUpAll(
    () => RustLib.init(
      externalLibrary: ExternalLibrary.open(
        'build/native_assets/linux/libnull9_call_keys_bridge.so',
      ),
    ),
  );

  test('checks a signature that minisign made', () async {
    final list = data('list.json').readAsBytesSync();
    Future<bool> check(String signature, Uint8List list) => isReleaseSigned(
      publicKeys: [
        for (final key in ['main.pub', 'backup.pub'])
          data(key).readAsStringSync(),
      ],
      signature: data(signature).readAsStringSync(),
      list: list,
    );
    expect(await check('main.minisig', list), isTrue);
    expect(await check('backup.minisig', list), isTrue);
    expect(await check('stranger.minisig', list), isFalse);
    expect(
      await check('main.minisig', Uint8List.fromList([...list, 0])),
      isFalse,
    );
  });

  test('keeps the test key apart from the others', () async {
    final keys = await loadReleaseKeys(rootBundle);
    final testKeys = await loadReleaseKeys(rootBundle, forTests: true);
    expect(testKeys.length, lessThanOrEqualTo(1));
    expect(keys, isNot(contains(testKeys.firstOrNull)));
  });

  test('uses exactly the update keys that are in release-keys', () async {
    final keys = await loadReleaseKeys(rootBundle);
    final files = Directory('release-keys')
        .listSync()
        .whereType<File>()
        .where((file) => file.path.endsWith('.pub'))
        .map((file) => file.readAsStringSync());
    final testKeys = await loadReleaseKeys(rootBundle, forTests: true);
    expect([...keys, ...testKeys], unorderedEquals(files));
  });
}
