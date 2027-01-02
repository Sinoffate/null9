import 'dart:convert';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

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
  ModList({
    required Iterable<Mod> mods,
    required Iterable<String> unread,
    required this.isComplete,
  }) : mods = List.unmodifiable(mods.toList()..sort(_compare)),
       unread = List.unmodifiable(unread);

  static int _compare(Mod a, Mod b) {
    final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    return byName != 0 ? byName : a.id.compareTo(b.id);
  }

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
  ModFile._(this.path, this._file, this._budget, this.limits)
    : length = _file.lengthSync();

  final String path;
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

  /// All of it, as text. Throws a [ModFileException] if it is longer than a text may be.
  String text() {
    if (length > limits.oneText) throw const ModFileException();
    return utf8.decode(read(0, length), allowMalformed: true);
  }

  /// Unpacks "deflate" in memory. Throws a [ModFileException] if it is not [size] long.
  Uint8List unpack(Uint8List packed, int size) {
    count(size);
    final filter = RawZLibFilter.inflateFilter(raw: true);
    final out = BytesBuilder(copy: false);
    filter.process(packed, 0, packed.length);
    // It comes in pieces, so this stops soon after a file that is longer than it says.
    for (
      var piece = filter.processed(end: true);
      piece != null;
      piece = filter.processed(end: true)
    ) {
      out.add(piece);
      if (out.length > size) break;
    }
    if (out.length != size) throw const ModFileException();
    return out.takeBytes();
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

/// A file to read for an entry in a folder of mods, which is often the same.
typedef ModPlace = ({String entry, String file});

/// Reads the mods right in [folder]. For each entry there, [fileFor] says which file to
/// read, or null if it is no mod. For [modsIn], see [readModFiles]. Null if the folder can't
/// be read.
ModList? readModFolder(
  String folder, {
  required ModLimits limits,
  required String? Function(FileSystemEntity entry) fileFor,
  required List<Mod> Function(ModFile file) modsIn,
}) {
  try {
    return readModFiles(
      [
        for (final entry in Directory(folder).listSync())
          if (fileFor(entry) case final file?) (entry: entry.path, file: file),
      ],
      limits: limits,
      modsIn: modsIn,
    );
  } on FileSystemException {
    return null;
  }
}

/// The files under [folder] that end with [ending], in lower case. Null if [folder] can't be
/// read. [isAll] is false if there are too many folders, or one of them can't be read. It
/// follows links, because people and mod managers keep mods in other places with them.
({List<ModPlace> files, bool isAll})? findModFiles(
  String folder,
  String ending,
) {
  const mostFolders = 10000;
  const deepest = 16;
  final files = <ModPlace>[];
  // Links can lead back to a folder above them.
  final seen = <String>{};
  final waiting = [(folder, 0)];
  var isAll = true;
  while (waiting.isNotEmpty) {
    final (path, depth) = waiting.removeLast();
    try {
      if (!seen.add(Directory(path).resolveSymbolicLinksSync())) continue;
      if (seen.length > mostFolders || depth > deepest) {
        return (files: files, isAll: false);
      }
      for (final entry in Directory(path).listSync()) {
        if (entry is Directory) {
          waiting.add((entry.path, depth + 1));
        } else if (entry.path.toLowerCase().endsWith(ending)) {
          files.add((entry: entry.path, file: entry.path));
        }
      }
    } on FileSystemException {
      if (depth == 0) return null;
      isAll = false;
    }
  }
  return (files: files, isAll: isAll);
}

/// Reads the mods in [places]. [modsIn] throws a [ModFileException] or [FormatException] for
/// a file that it can't read.
ModList readModFiles(
  Iterable<ModPlace> places, {
  required ModLimits limits,
  required List<Mod> Function(ModFile file) modsIn,
}) {
  final found = [
    for (final place in places)
      // Opening a pipe would wait forever.
      if (FileSystemEntity.isFileSync(place.file)) place,
  ]..sort((a, b) => a.entry.compareTo(b.entry));

  final budget = _Budget(limits.all);
  final mods = <Mod>[];
  final unread = <String>[];
  var isComplete = found.length <= limits.mods;
  for (final (:entry, :file) in found.take(limits.mods)) {
    try {
      mods.addAll(_read(file, budget, limits, modsIn));
    } on ModLimitReached {
      isComplete = false;
      break;
    } on Exception catch (error) {
      if (error is! ModFileException &&
          error is! FormatException &&
          error is! FileSystemException) {
        rethrow;
      }
      unread.add(_clean(p.basename(entry), 100));
    }
    if (mods.length > limits.mods) {
      mods.length = limits.mods;
      isComplete = false;
      break;
    }
  }
  return ModList(mods: mods, unread: unread, isComplete: isComplete);
}

/// The text in a small file next to the mods. Null if it is not there. Throws a
/// [ModFileException] if it can't be read.
String? readModText(String path, ModLimits limits) {
  if (!FileSystemEntity.isFileSync(path)) return null;
  try {
    return _read(path, _Budget(limits.oneText), limits, (file) => file.text());
  } on FileSystemException {
    throw const ModFileException();
  }
}

T _read<T>(
  String path,
  _Budget budget,
  ModLimits limits,
  T Function(ModFile file) read,
) {
  final file = File(path).openSync();
  try {
    return read(ModFile._(path, file, budget, limits));
  } finally {
    file.closeSync();
  }
}

/// Cleaning looks at each character, so a text of a megabyte is cut first.
String _clean(String text, int longest) => cleanLine(
  text.length > longest * 10 ? text.substring(0, longest * 10) : text,
  longest,
);
