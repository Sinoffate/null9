import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import 'keys/frb_generated.dart';

/// Loads the call key library, once, before any call.
///
/// The bridge's own loader also looks in the folder that the app was started from, where
/// someone could put another library. This opens only the one that came with the app.
Future<void> loadCallKeyLibrary() => _loading ??= RustLib.init(
  externalLibrary: ExternalLibrary.open(
    libraryPath(Platform.operatingSystem, Platform.resolvedExecutable),
  ),
);

Future<void>? _loading;

/// Where the library is, for an app whose program is at [program].
@visibleForTesting
String libraryPath(String system, String program) {
  // Only the name on Android, which keeps an app's libraries where no other app can write.
  if (system == 'android') return 'lib$_name.so';
  final isWindows = system == 'windows';
  final folder = program.substring(
    0,
    program.lastIndexOf(isWindows ? r'\' : '/'),
  );
  return isWindows ? '$folder\\$_name.dll' : '$folder/lib/lib$_name.so';
}

const _name = 'null9_call_keys_bridge';
