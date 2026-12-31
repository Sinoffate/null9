import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

import '../theme/theme_file.dart' show ThemeFileException, readThemeBytes;
import 'sound_pack.dart';

/// Gets sound packs in and out of the app.
abstract interface class SoundPackFiles {
  /// The file that the person picks, or null if they pick none. Throws a
  /// [SoundPackException] if it can't be read.
  Future<List<int>?> open();

  /// Answers whether the person picked a place. Throws a [SoundPackException] if the file
  /// can't be written there.
  Future<bool> save(String name, Uint8List file);
}

/// Uses the system's own file windows. Only computers have the pages that need them.
class SystemSoundPackFiles implements SoundPackFiles {
  const SystemSoundPackFiles();

  static const _types = [
    XTypeGroup(label: 'Null9 sound packs', extensions: [soundPackEnding]),
  ];

  @override
  Future<List<int>?> open() async {
    try {
      final file = await openFile(acceptedTypeGroups: _types);
      // Both kinds of files have the same limit.
      return file == null ? null : await readThemeBytes(file.openRead());
    } on ThemeFileException {
      throw const SoundPackException(
        'This file is too large for a sound pack.',
      );
    } on Exception {
      throw const SoundPackException('The file could not be read.');
    }
  }

  @override
  Future<bool> save(String name, Uint8List file) async {
    try {
      final place = await getSaveLocation(
        acceptedTypeGroups: _types,
        suggestedName: name,
      );
      if (place == null) return false;
      await XFile.fromData(file).saveTo(place.path);
      return true;
    } on Exception {
      throw const SoundPackException('The file could not be saved there.');
    }
  }
}
