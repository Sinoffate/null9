import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../move_in/clean_text.dart';

/// How much Null9 reads. Mods come from strangers.
class ModLimits {
  const ModLimits({
    this.mods = 1000,
    this.oneText = 1 << 20,
    this.oneList = 16 << 20,
    this.all = 512 << 20,
  });

  /// Mods, and also files that may hold some.
  final int mods;

  /// In bytes: a file with facts about a mod, packed and unpacked.
  final int oneText;

  /// In bytes: the list of files in one zip file.
  final int oneList;

  /// In bytes: everything read and unpacked for one folder.
  final int all;
}

/// A mod on this computer. Its texts are clean and short, so they can be shown and sent.
@immutable
class Mod {
  const Mod._(this.id, this.name, this.version);

  /// Null if nothing of the [id] can be seen.
  static Mod? from({required String id, String? name, String? version}) {
    final cleanId = _clean(id, 100);
    if (cleanId.isEmpty) return null;
    final cleanName = _clean(name ?? '', 100);
    final cleanVersion = _clean(version ?? '', 60);
    return Mod._(
      cleanId,
      cleanName.isEmpty ? cleanId : cleanName,
      cleanVersion.isEmpty ? null : cleanVersion,
    );
  }

  /// What the game calls it. The same on every computer.
  final String id;
  final String name;

  /// Null if the mod does not say.
  final String? version;
}

/// The mods in a folder, by name.
@immutable
class ModList {
  const ModList({
    required this.mods,
    required this.unread,
    required this.isComplete,
  });

  final List<Mod> mods;

  /// The clean names of files that are damaged, or don't say which mod they are.
  final List<String> unread;

  /// False if there is more than [ModLimits] allow.
  final bool isComplete;
}

/// A file that is damaged, or doesn't say which mod it is.
class ModFileException implements Exception {
  const ModFileException();
}

/// Everything that may be read of a folder has been read.
class ModLimitReached implements Exception {
  const ModLimitReached();
}

/// A file with a mod, which someone else made. Counts what is read of it.
class ModFile {
  ModFile._(this._file, this._budget, this.limits)
    : length = _file.lengthSync();

  final RandomAccessFile _file;
  final _Budget _budget;
  final ModLimits limits;
  final int length;

  /// Throws a [ModFileException] if the file is shorter than that.
  Uint8List read(int place, int size) {
    if (place < 0 || size < 0 || place + size > length) {
      throw const ModFileException();
    }
    count(size);
    _file.setPositionSync(place);
    final bytes = _file.readSync(size);
    if (bytes.length != size) throw const ModFileException();
    return bytes;
  }

  /// Call it for bytes that were unpacked, too.
  void count(int bytes) {
    _budget.left -= bytes;
    if (_budget.left < 0) throw const ModLimitReached();
  }
}

class _Budget {
  _Budget(this.left);
  int left;
}

/// Reads every file right in [folder] whose name [isMod] takes. [modsIn] throws a
/// [ModFileException] or [FormatException] for one that it can't read. Null if the folder
/// can't be read.
ModList? readModFolder(
  String folder, {
  required ModLimits limits,
  required bool Function(String name) isMod,
  required List<Mod> Function(ModFile file) modsIn,
}) {
  final List<String> paths;
  try {
    paths = [
      for (final entry in Directory(folder).listSync())
        if (isMod(p.basename(entry.path)) &&
            // Opening a pipe would wait forever.
            FileSystemEntity.isFileSync(entry.path))
          entry.path,
    ]..sort();
  } on FileSystemException {
    return null;
  }

  final budget = _Budget(limits.all);
  final mods = <Mod>[];
  final unread = <String>[];
  var isComplete = paths.length <= limits.mods;
  for (final path in paths.take(limits.mods)) {
    try {
      mods.addAll(_modsIn(path, budget, limits, modsIn));
    } on ModLimitReached {
      isComplete = false;
      break;
    } on Exception catch (error) {
      if (error is! ModFileException &&
          error is! FormatException &&
          error is! FileSystemException) {
        rethrow;
      }
      unread.add(_clean(p.basename(path), 100));
    }
    if (mods.length > limits.mods) {
      mods.length = limits.mods;
      isComplete = false;
      break;
    }
  }
  int compare(Mod a, Mod b) {
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    return byName != 0 ? byName : a.id.compareTo(b.id);
  }

  return ModList(
    mods: List.unmodifiable(mods..sort(compare)),
    unread: List.unmodifiable(unread),
    isComplete: isComplete,
  );
}

List<Mod> _modsIn(
  String path,
  _Budget budget,
  ModLimits limits,
  List<Mod> Function(ModFile file) modsIn,
) {
  final file = File(path).openSync();
  try {
    return modsIn(ModFile._(file, budget, limits));
  } finally {
    file.closeSync();
  }
}

/// Cleaning looks at each character, so a text of a megabyte is cut first.
String _clean(String text, int longest) => cleanLine(
  text.length > longest * 10 ? text.substring(0, longest * 10) : text,
  longest,
);
