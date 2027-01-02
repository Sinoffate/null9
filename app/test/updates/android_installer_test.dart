import 'dart:ffi' show Abi;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/updates/update_download.dart';
import 'package:null9/updates/update_file.dart';
import 'package:null9/updates/update_installer.dart';

import '../fake_updates.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('null9/updates');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  Future<bool> install(Object? Function(MethodCall call) answer) {
    messenger.setMockMethodCallHandler(channel, (call) async => answer(call));
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    return AndroidInstaller().start(FakeUpdate());
  }

  test('hands over the checked file and passes on the answer', () async {
    late MethodCall asked;
    expect(
      await install((call) {
        asked = call;
        return true;
      }),
      isTrue,
    );
    expect(
      (asked.method, asked.arguments),
      ('install', '/private/null9-android.apk'),
    );
    expect(await install((_) => false), isFalse);
  });

  test('asks for the small file only where it runs', () {
    for (final (abi, system) in [
      (Abi.androidArm64, UpdateSystem.androidArm64),
      (Abi.androidArm, UpdateSystem.android),
      (Abi.androidX64, UpdateSystem.android),
    ]) {
      expect(AndroidInstaller(abi: abi).system, system);
      expect(system.isAndroid, isTrue);
    }
  });

  test('says why Android refused', () async {
    for (final (code, words) in [
      ('storage', 'free space'),
      ('conflict', 'another key'),
      ('failed', 'could not be installed'),
    ]) {
      await expectLater(
        install((_) => throw PlatformException(code: code)),
        throwsA(
          isA<UpdateException>().having(
            (error) => error.message,
            'message',
            contains(words),
          ),
        ),
      );
    }
  });
}
