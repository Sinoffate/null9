import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('null9/installed-by');

/// The name of what installed this copy of Null9 and also updates it, such as "F-Droid" or
/// "winget". Null if the app updates itself.
///
/// The two must never both replace the same files.
Future<String?> findPackageManager() async => Platform.isAndroid
    ? await androidPackageManager()
    : desktopPackageManager(Platform.resolvedExecutable);

/// On Android, every app but those that only open a file that the person downloaded.
Future<String?> androidPackageManager() async {
  final List<String>? installer;
  try {
    installer = await _channel.invokeListMethod<String>('installer');
  } on PlatformException {
    return null;
  }
  return switch (installer) {
    // The app itself, after an update from its own page.
    ['io.github.sinoffate.null9', _] => null,
    // Android's own window for such files, which some brands replace.
    [final package, _] when package.endsWith('.packageinstaller') => null,
    [_, final name] => name,
    _ => null,
  };
}

/// On a computer, a package says it with the file `installed-by` beside the app. Our own
/// installers leave it out, and the Windows one writes it when winget starts it.
String? desktopPackageManager(String executable) {
  try {
    final file = File('${File(executable).parent.path}/installed-by');
    if (!file.existsSync()) return null;
    final name = file.readAsStringSync().trim();
    return RegExp(r'^[A-Za-z0-9 -]{1,30}$').hasMatch(name)
        ? name
        : 'your package manager';
  } on FileSystemException {
    // It is there, so something did install the app.
    return 'your package manager';
  }
}
