import 'dart:io';

import 'package:call_recorder/call_recorder.dart';
import 'package:file_selector/file_selector.dart';
import 'package:path/path.dart' as p;

/// The folder that recordings go to can't be used.
class RecordingFolderException implements Exception {
  const RecordingFolderException();

  String get message =>
      'That folder can\'t be used. Choose another one for the recording.';
}

/// Where recordings go on this device.
abstract interface class RecordingFiles {
  /// Used until the person chooses another. Null if this system names none.
  String? get usualFolder;

  /// Null if the person picks none.
  Future<String?> pickFolder();

  /// The bytes that are free there, or null if nobody knows.
  int? freeSpace(String folder);

  /// A file in [folder] that does not exist yet, and makes the folder if it is not there.
  /// Its name says when, and never where or with whom. Throws a [RecordingFolderException]
  /// if there can be none.
  Future<String> newFile(String folder, DateTime now);
}

class SystemRecordingFiles implements RecordingFiles {
  const SystemRecordingFiles([
    this._environment,
    this._recorder = const CallRecorder(),
  ]);

  final Map<String, String>? _environment;
  final CallRecorder _recorder;

  @override
  String? get usualFolder {
    final environment = _environment ?? Platform.environment;
    final music = Platform.isWindows
        ? switch (environment['USERPROFILE']) {
            final home? => p.join(home, 'Music'),
            null => null,
          }
        : _linuxMusic(environment);
    return music == null ? null : p.join(music, 'Null9');
  }

  /// Desktops translate the name of the folder, and write down which one it is.
  static String? _linuxMusic(Map<String, String> environment) {
    final home = environment['HOME'];
    if (home == null || home.isEmpty) return null;
    final settings = switch (environment['XDG_CONFIG_HOME']) {
      final folder? when folder.isNotEmpty => folder,
      _ => p.join(home, '.config'),
    };
    try {
      final line = RegExp(r'^\s*XDG_MUSIC_DIR="(.+)"\s*$', multiLine: true);
      final text = File(p.join(settings, 'user-dirs.dirs')).readAsStringSync();
      final named = line.firstMatch(text)?[1];
      if (named != null) {
        final folder = named.replaceFirst(RegExp(r'^\$HOME(?=/|$)'), home);
        // It is the home folder itself where someone switched it off.
        if (p.isAbsolute(folder) && !p.equals(folder, home)) return folder;
      }
    } on Exception {
      // Not every desktop has it.
    }
    return p.join(home, 'Music');
  }

  @override
  Future<String?> pickFolder() => getDirectoryPath();

  @override
  int? freeSpace(String folder) {
    // It may not be there before the first recording.
    var place = folder;
    while (!Directory(place).existsSync()) {
      final above = p.dirname(place);
      if (above == place) return null;
      place = above;
    }
    return _recorder.freeSpace(place);
  }

  @override
  Future<String> newFile(String folder, DateTime now) async {
    String two(int number) => '$number'.padLeft(2, '0');
    final name =
        'Null9 ${now.year}-${two(now.month)}-${two(now.day)} '
        '${two(now.hour)}.${two(now.minute)}';
    try {
      await Directory(folder).create(recursive: true);
      for (var number = 1; ; number++) {
        final path = p.join(
          folder,
          '$name${number == 1 ? '' : ' ($number)'}${CallRecorder.extension}',
        );
        if (await FileSystemEntity.type(path, followLinks: false) ==
            FileSystemEntityType.notFound) {
          return path;
        }
      }
    } on FileSystemException {
      throw const RecordingFolderException();
    }
  }
}
