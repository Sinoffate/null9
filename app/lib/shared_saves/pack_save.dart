import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;

import 'folder_rules.dart';
import 'save_archive.dart';
import 'save_exception.dart';
import 'save_names.dart';
import 'unpack_save.dart' show realWorldFolder;

/// Something in the folder changed while Null9 read it, or can't be read now. Most likely the
/// game still runs.
class FolderBusy implements Exception {
  const FolderBusy();
}

/// There is nothing in the folder to send.
class EmptyFolder implements Exception {
  const EmptyFolder();
}

/// A file of a world. [path] has "/" between its parts on every system.
typedef WorldFile = ({String path, int size});

/// What is in the folder of a world now.
class FolderLook {
  const FolderLook({
    required this.files,
    required this.size,
    required this.print,
    required this.changedAt,
    this.emptyFolders = const [],
    this.leftOut = const [],
  });

  /// The largest first.
  final List<WorldFile> files;
  final List<String> emptyFolders;

  /// Of all files, in bytes.
  final int size;

  /// The same as long as no file was written, added or removed.
  final String print;

  /// When the newest file was written. Null without files.
  final DateTime? changedAt;

  /// Shortcuts, links and the like, which don't go along.
  final List<String> leftOut;
}

/// A save that is ready to go to the server.
class PackedSave {
  const PackedSave({
    required this.size,
    required this.sha256,
    required this.print,
  });

  /// Of the zip file.
  final int size;
  final String sha256;

  /// Of the folder that it was made from, as in [FolderLook.print].
  final String print;
}

/// Looks at all that would go to the server, and reads no file.
///
/// Throws a [SaveFolderException] if the folder is gone or not for a world, and a [SaveRefused]
/// for what nobody else could unpack, or for a link that leads out of the folder.
Future<FolderLook> lookAtFolder(
  String folder, {
  required FolderRules rules,
  SaveLimits limits = const SaveLimits(),
}) => Isolate.run(() => _look(realWorldFolder(folder, rules), limits));

/// How many files are in a folder, whatever they are. Null if it can't be read.
Future<int?> countFiles(String folder) => Isolate.run(() {
  try {
    return Directory(folder)
        .listSync(recursive: true, followLinks: false)
        .where((found) => found is! Directory)
        .length;
  } on FileSystemException {
    return Directory(folder).existsSync() ? null : 0;
  }
});

/// Packs the folder of a world into [target], the way that [SaveArchive] reads it. Throws the
/// same as [lookAtFolder], and an [EmptyFolder] or a [FolderBusy]. Then there is no [target].
Future<PackedSave> packSave(
  String folder,
  File target, {
  required FolderRules rules,
  SaveLimits limits = const SaveLimits(),
  @visibleForTesting void Function()? afterwards,
}) => Isolate.run(() {
  var isDone = false;
  try {
    final packed = _pack(folder, target, rules, limits, afterwards);
    isDone = true;
    return packed;
  } finally {
    if (!isDone && target.existsSync()) target.deleteSync();
  }
});

/// The files in a save, the largest first. Throws a [SaveRefused].
Future<List<WorldFile>> filesOfSave(
  File save, {
  SaveLimits limits = const SaveLimits(),
}) => Isolate.run(() {
  final file = save.openSync();
  try {
    return _largestFirst([
      for (final entry in SaveArchive.read(file, limits).entries)
        if (!entry.isFolder) (path: entry.parts.join('/'), size: entry.size),
    ]);
  } finally {
    file.closeSync();
  }
});

List<WorldFile> _largestFirst(List<WorldFile> files) => files
  ..sort(
    (a, b) => switch (b.size.compareTo(a.size)) {
      0 => a.path.compareTo(b.path),
      final order => order,
    },
  );

PackedSave _pack(
  String picked,
  File target,
  FolderRules rules,
  SaveLimits limits,
  void Function()? afterwards,
) {
  final folder = realWorldFolder(picked, rules);
  final look = _look(folder, limits);
  if (look.files.isEmpty) throw const EmptyFolder();
  _write(folder, look, target);
  if (look.size > limits.packedFrom &&
      look.size > target.lengthSync() * limits.packedTimes) {
    // It packs so well that the others would take it for a trap.
    _write(folder, look, target, isPacked: false);
  }
  afterwards?.call();
  final String now;
  try {
    now = _look(realWorldFolder(picked, rules), limits).print;
  } on SaveRefused {
    throw const FolderBusy();
  }
  if (now != look.print) throw const FolderBusy();

  // What nobody could unpack must not become the newest save.
  final file = target.openSync();
  final digest = _DigestSink();
  final sum = sha256.startChunkedConversion(digest);
  final int size;
  try {
    SaveArchive.read(file, limits);
    size = file.lengthSync();
    file.setPositionSync(0);
    for (
      var piece = file.readSync(_pieceSize);
      piece.isNotEmpty;
      piece = file.readSync(_pieceSize)
    ) {
      sum.add(piece);
    }
  } finally {
    file.closeSync();
  }
  sum.close();
  return PackedSave(size: size, sha256: '${digest.value}', print: look.print);
}

class _DigestSink implements Sink<Digest> {
  late final Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}

const _pieceSize = 1 << 16;

FolderLook _look(Directory folder, SaveLimits limits) {
  if (!folder.existsSync()) throw const SaveFolderException();
  final found = _Finder(folder.path, limits);
  try {
    found.look(folder, const []);
  } on FileSystemException {
    throw const FolderBusy();
  }
  final marks = found.marks..sort();
  return FolderLook(
    files: _largestFirst(found.files),
    emptyFolders: found.emptyFolders..sort(),
    size: found.size,
    leftOut: found.leftOut..sort(),
    changedAt: found.changedAt,
    print: '${sha256.convert(utf8.encode(marks.join('\n')))}',
  );
}

/// Names that are in a home folder or on a whole drive. The server refuses them too, in case
/// that someone picked the wrong folder.
const _homeNames = {
  '.ssh',
  '.gnupg',
  '.aws',
  '.kube',
  '.bash_history',
  '.zsh_history',
  'ntuser.dat',
  'pagefile.sys',
  'hiberfil.sys',
  r'$recycle.bin',
  'system volume information',
};

class _Finder {
  _Finder(this._root, this._limits);

  final String _root;
  final SaveLimits _limits;
  final files = <WorldFile>[];
  final emptyFolders = <String>[];
  final leftOut = <String>[];
  final marks = <String>[];
  int size = 0;
  DateTime? changedAt;
  int _places = 0;

  void look(Directory folder, List<String> above) {
    final names = <String>{};
    final all = folder.listSync(followLinks: false)
      ..sort((a, b) => a.path.compareTo(b.path));
    if (all.isEmpty && above.isNotEmpty) emptyFolders.add(above.join('/'));
    var isAnyIn = false;
    for (final found in all) {
      final parts = [...above, p.basename(found.path)];
      final path = parts.join('/');
      if (parts.length <= 3 && _homeNames.contains(parts.last.toLowerCase())) {
        throw const SaveFolderException();
      }
      if (found is Link) {
        _checkLink(found, path);
        leftOut.add(path);
        continue;
      }
      try {
        partsOfSavePath(path);
      } on SaveRefused catch (refusal) {
        if (refusal.problem != SaveProblem.actsByItself) rethrow;
        leftOut.add(path);
        continue;
      }
      // Windows would write both into the same file.
      if (!names.add(parts.last.toUpperCase().toLowerCase())) {
        throw SaveRefused(SaveProblem.badName, path);
      }
      if (++_places > _limits.files) {
        throw const SaveRefused(SaveProblem.tooLarge);
      }
      isAnyIn = true;
      if (found is Directory) {
        look(found, parts);
      } else {
        _take(found, path);
      }
    }
    if (!isAnyIn && all.isNotEmpty && above.isNotEmpty) {
      emptyFolders.add(above.join('/'));
    }
  }

  void _checkLink(Link link, String path) {
    final String target;
    try {
      target = link.resolveSymbolicLinksSync();
    } on FileSystemException {
      // It leads nowhere, or nobody can tell where.
      throw SaveRefused(SaveProblem.leadsElsewhere, path);
    }
    if (!p.equals(target, _root) && !p.isWithin(_root, target)) {
      throw SaveRefused(SaveProblem.leadsElsewhere, path);
    }
  }

  void _take(FileSystemEntity found, String path) {
    final stat = found.statSync();
    // A device or a pipe has no content that could go along.
    if (stat.type != FileSystemEntityType.file) {
      leftOut.add(path);
      return;
    }
    if (stat.size > _limits.oneFile) {
      throw SaveRefused(SaveProblem.tooLarge, path);
    }
    size += stat.size;
    if (size > _limits.all) throw const SaveRefused(SaveProblem.tooLarge);
    files.add((path: path, size: stat.size));
    marks.add('$path/${stat.size}/${stat.modified.microsecondsSinceEpoch}');
    if (changedAt == null || stat.modified.isAfter(changedAt!)) {
      changedAt = stat.modified;
    }
  }
}

void _write(
  Directory folder,
  FolderLook look,
  File target, {
  bool isPacked = true,
}) {
  final out = target.openSync(mode: FileMode.writeOnly);
  try {
    final writer = _Writer(out);
    final files = [...look.files]..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      writer.file(
        file.path,
        _contentOf(folder, file),
        isPacked: isPacked && file.size > 0,
      );
    }
    for (final path in look.emptyFolders) {
      writer.file('$path/', const [], isPacked: false);
    }
    writer.end();
  } finally {
    out.closeSync();
  }
}

/// Exactly as much as there was before, or a [FolderBusy].
Iterable<Uint8List> _contentOf(Directory folder, WorldFile file) sync* {
  final path = p.joinAll([folder.path, ...file.path.split('/')]);
  final RandomAccessFile input;
  try {
    // Someone could have put a link there meanwhile.
    if (!p.equals(File(path).resolveSymbolicLinksSync(), path)) {
      throw const FolderBusy();
    }
    input = File(path).openSync();
  } on FileSystemException {
    throw const FolderBusy();
  }
  try {
    var left = file.size;
    while (left > 0) {
      final Uint8List piece;
      try {
        piece = input.readSync(min(_pieceSize, left));
      } on FileSystemException {
        throw const FolderBusy();
      }
      if (piece.isEmpty) throw const FolderBusy();
      left -= piece.length;
      yield piece;
    }
  } finally {
    input.closeSync();
  }
}

/// Writes the plain kind of zip file that [SaveArchive] reads. The first day that a zip file can
/// name stands for every time, because it is nobody's business when someone played.
class _Writer {
  _Writer(this._out);

  static const _fileHead = 30;
  static const _listHead = 46;
  static const _firstDay = 0x21;

  final RandomAccessFile _out;
  final _list = BytesBuilder();
  int _count = 0;
  int _place = 0;

  void file(
    String path,
    Iterable<Uint8List> content, {
    required bool isPacked,
  }) {
    final name = utf8.encode(path);
    final start = _place;
    _put(Uint8List(_fileHead + name.length));
    var crc = 0xFFFFFFFF;
    var size = 0;
    final filter = isPacked ? RawZLibFilter.deflateFilter(raw: true) : null;
    void drain({bool end = false}) {
      for (
        var piece = filter!.processed(flush: end, end: end);
        piece != null && piece.isNotEmpty;
        piece = filter.processed(flush: end, end: end)
      ) {
        _put(piece);
      }
    }

    for (final piece in content) {
      crc = addToCrc(crc, piece);
      size += piece.length;
      if (filter == null) {
        _put(piece);
      } else {
        filter.process(piece, 0, piece.length);
        drain();
      }
    }
    if (filter != null) drain(end: true);
    final end = _place;
    final packed = end - start - _fileHead - name.length;

    // The version that it takes, that names are UTF-8, how it is packed, the time and so on, the
    // same in both places.
    final about = ByteData(26)
      ..setUint16(0, 20, Endian.little)
      ..setUint16(2, 0x0800, Endian.little)
      ..setUint16(4, isPacked ? 8 : 0, Endian.little)
      ..setUint16(8, _firstDay, Endian.little)
      ..setUint32(10, crc ^ 0xFFFFFFFF, Endian.little)
      ..setUint32(14, packed, Endian.little)
      ..setUint32(18, size, Endian.little)
      ..setUint16(22, name.length, Endian.little);
    _out
      ..setPositionSync(start)
      ..writeFromSync(
        (BytesBuilder()
              ..add(const [0x50, 0x4B, 3, 4])
              ..add(about.buffer.asUint8List())
              ..add(name))
            .takeBytes(),
      )
      ..setPositionSync(end);
    _list
      ..add(const [0x50, 0x4B, 1, 2, 20, 0])
      ..add(about.buffer.asUint8List())
      // No comment, in one part, and no kind of file.
      ..add(Uint8List(10))
      ..add(_four(start))
      ..add(name);
    assert(_listHead == 6 + 26 + 10 + 4);
    _count++;
  }

  void end() {
    final list = _list.takeBytes();
    final start = _place;
    _put(list);
    final count = (ByteData(
      2,
    )..setUint16(0, _count, Endian.little)).buffer.asUint8List();
    _put([
      ...const [0x50, 0x4B, 5, 6, 0, 0, 0, 0],
      ...count,
      ...count,
      ..._four(list.length),
      ..._four(start),
      0,
      0,
    ]);
  }

  static Uint8List _four(int number) =>
      (ByteData(4)..setUint32(0, number, Endian.little)).buffer.asUint8List();

  void _put(List<int> bytes) {
    _out.writeFromSync(bytes);
    _place += bytes.length;
  }
}
