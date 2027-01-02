import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:null9/updates/installed_by.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('on Android, an app that is a store updates Null9', () async {
    const channel = MethodChannel('null9/installed-by');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    for (final (installer, manager) in [
      (['org.fdroid.fdroid', 'F-Droid'], 'F-Droid'),
      (['com.looper.droidify', 'Droid-ify'], 'Droid-ify'),
      (['io.github.sinoffate.null9', 'Null9'], null),
      (['com.google.android.packageinstaller', 'Package installer'], null),
      (['com.miui.packageinstaller', 'Installer'], null),
      (null, null),
    ]) {
      messenger.setMockMethodCallHandler(channel, (call) async => installer);
      expect(await androidPackageManager(), manager, reason: '$installer');
    }
  });

  test('on a computer, the file beside the app says it', () async {
    final folder = await Directory.systemTemp.createTemp('null9-test-');
    addTearDown(() => folder.delete(recursive: true));
    final app = '${folder.path}${Platform.pathSeparator}null9';
    final file = File('${folder.path}/installed-by');

    expect(desktopPackageManager(app), isNull);
    await File('../release/installed-by/winget').copy(file.path);
    expect(desktopPackageManager(app), 'winget');
    await file.writeAsString('pacman');
    expect(desktopPackageManager(app), 'pacman');
    // Something installed it, even if it says so badly.
    for (final odd in <List<int>>[
      [],
      '<b>\n${'x' * 99}'.codeUnits,
      [0xff, 0xfe, 0x00],
    ]) {
      await file.writeAsBytes(odd);
      expect(desktopPackageManager(app), 'your package manager');
    }
  });
}
