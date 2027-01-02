import 'dart:io';
import 'dart:isolate';

import 'package:file_selector/file_selector.dart' show XTypeGroup, openFile;

import '../call/covering_app.dart';
import 'windows_apps.dart';

/// Finds apps for the list of those that cover a shared screen.
abstract interface class AppFinder {
  /// Those with an open window now. Only looked for when the person wants to add one.
  Future<List<CoveringApp>> open();

  /// Lets the person look for the file of a program. Null if they chose none. Throws a
  /// [FormatException] for a program that can't be on the list.
  Future<CoveringApp?> pick();

  /// The file of the program whose window [id] is, as in a share's source. Null if nobody
  /// can tell.
  Future<String?> fileOf(String id);
}

class SystemAppFinder implements AppFinder {
  const SystemAppFinder();

  @override
  Future<List<CoveringApp>> open() async => Platform.isWindows
      ? [
          for (final app in await Isolate.run(openWindowsApps))
            if (!_isOurs(app.file)) app,
        ]
      : const [];

  @override
  Future<CoveringApp?> pick() async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Programs', extensions: ['exe']),
      ],
    );
    if (file == null) return null;
    final app = windowsApp(file.path.replaceAll('/', r'\'));
    if (app == null || _isOurs(app.file)) throw const FormatException();
    return app;
  }

  @override
  Future<String?> fileOf(String id) async {
    final window = int.tryParse(id);
    if (window == null || !Platform.isWindows) return null;
    return Isolate.run(() => fileOfWindow(window));
  }

  /// Null9 stays open while someone shares, so nobody would see anything.
  static bool _isOurs(String file) =>
      file.toLowerCase() ==
      Platform.resolvedExecutable
          .substring(Platform.resolvedExecutable.lastIndexOf(r'\') + 1)
          .toLowerCase();
}
