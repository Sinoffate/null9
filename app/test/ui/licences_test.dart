import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the licence page has the notices of the Rust code', () async {
    // The app's own, because the one for widget tests leaves out all notices.
    WidgetsFlutterBinding.ensureInitialized();
    final entries = await LicenseRegistry.licenses.toList();
    String notices(String package) => entries
        .where((entry) => entry.packages.contains(package))
        .expand((entry) => entry.paragraphs)
        .map((paragraph) => paragraph.text)
        .join(' ');

    expect(notices('openmls'), contains('OpenMLS Authors'));
    expect(notices('hpke-rs'), contains('https://crates.io/crates/hpke-rs/'));
    expect(notices('tract-core'), contains('Permission is hereby granted'));
    expect(
      notices('Rust standard library'),
      contains('The Rust Project Contributors'),
    );
    expect(notices('WebRTC'), contains('The WebRTC project authors'));
    expect(notices('FFmpeg'), contains('LESSER GENERAL PUBLIC LICENSE'));
    expect(notices('Tesseract'), contains('Hewlett-Packard'));
    expect(notices('Leptonica'), contains('Redistributions of source code'));
    // Those of the Dart packages are still there.
    expect(
      notices('DeepFilterNet') + notices('voice_cleaner'),
      contains('Hendrik Schr'),
    );
    expect(notices('livekit_client'), isNotEmpty);
  });

  // A new version can have other parts in it. Then check those, and update
  // licenses/webrtc.txt. docs/dependencies.md says how.
  test('the notices are those of the WebRTC version in the app', () {
    final config = File('.dart_tool/package_config.json').absolute;
    final packages = jsonDecode(config.readAsStringSync())['packages'] as List;
    final entry = packages.singleWhere((it) => it['name'] == 'flutter_webrtc');
    // Without the slash, the last folder of the address would be replaced.
    final plugin = config.uri.resolve('${entry['rootUri']}/');
    String read(String path) =>
        File.fromUri(plugin.resolve(path)).readAsStringSync();
    final notices = File('licenses/webrtc.txt').readAsStringSync();

    final computers = RegExp(
      r'^binary_version *= *(\S+)',
      multiLine: true,
    ).firstMatch(read('third_party/libwebrtc_version.ini'))![1]!;
    final phones = RegExp(r"'io\.github\.webrtc-sdk:android:([^']+)'")
        .firstMatch(read('android/build.gradle'))![1]!;

    expect(computers, 'm$phones');
    expect(notices, contains('Null9 uses WebRTC $computers,'));
  });
}
