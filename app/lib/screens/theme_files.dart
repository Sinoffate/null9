import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../theme/theme_file.dart';

/// Gets themes in and out of the app.
abstract interface class ThemeFiles {
  /// Whether [save] works here.
  bool get canSave;

  /// The file that the person picks, or null if they pick none. Throws a
  /// [ThemeFileException] if it can't be a theme.
  Future<List<int>?> open();

  /// Answers whether the person picked a place. Throws a [ThemeFileException]
  /// if the file can't be written there.
  Future<bool> save(String name, String text);
}

/// Uses the system's own file windows.
class SystemThemeFiles implements ThemeFiles {
  const SystemThemeFiles();

  static const _types = [
    XTypeGroup(label: 'Null9 themes', extensions: [themeEnding, 'json']),
  ];

  /// Android has no window for saving in the library we use.
  @override
  bool get canSave => defaultTargetPlatform != TargetPlatform.android;

  @override
  Future<List<int>?> open() async {
    try {
      final file = await openFile(
        // Android does not know the ending, and would not let anyone pick such a file.
        acceptedTypeGroups: defaultTargetPlatform == TargetPlatform.android
            ? const []
            : _types,
      );
      return file == null ? null : await readThemeBytes(file.openRead());
    } on ThemeFileException {
      rethrow;
    } on Exception {
      throw const ThemeFileException('The file could not be read.');
    }
  }

  @override
  Future<bool> save(String name, String text) async {
    try {
      final place = await getSaveLocation(
        acceptedTypeGroups: _types,
        suggestedName: '$name.$themeEnding',
      );
      if (place == null) return false;
      await XFile.fromData(Uint8List.fromList(utf8.encode(text)))
          .saveTo(place.path);
      return true;
    } on Exception {
      throw const ThemeFileException('The file could not be saved there.');
    }
  }
}

/// The text on the clipboard, as a theme file. Null if there is none.
Future<List<int>?> themeFromClipboard() async {
  final data = await Clipboard.getData(Clipboard.kTextPlain);
  final text = data?.text;
  return text == null || text.isEmpty ? null : utf8.encode(text);
}
